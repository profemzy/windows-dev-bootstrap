//! One engine run at a time: start it, stream its events, answer its prompts, stop it.

use std::collections::VecDeque;
use std::io::Write;
use std::path::Path;
use std::process::{ChildStdin, Command, ExitStatus, Stdio};
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::mpsc::{self, RecvTimeoutError, Sender};
use std::sync::{Arc, Condvar, Mutex, MutexGuard};
use std::thread;
use std::time::{Duration, Instant};

use crate::config::SetupConfig;
use crate::events::{log, parse_line, prompt_reply, Level, RunEvent, Summary};
use crate::lock::MachineLock;
use crate::process::ProcessTree;
use crate::text::for_each_line;

/// Enough for any real run; the full log is on disk.
const MAX_LOG_LINES: usize = 50_000;
/// How often the UI is updated.
const BATCH_WAIT: Duration = Duration::from_millis(50);
/// After the engine has exited, a leftover grandchild may keep a pipe open. Stop reading once it is quiet.
const QUIET_AFTER_EXIT: Duration = Duration::from_secs(1);
const DRAIN_LIMIT: Duration = Duration::from_secs(10);

/// Two installs at once would fight over the same installers and files.
const RUN_LOCK: &str = "WinDevBootstrap.Run";

type Listener = Box<dyn Fn(&[RunEvent]) + Send>;

#[derive(Clone, Default)]
pub struct Runner {
    shared: Arc<(Mutex<State>, Condvar)>,
    /// Apart from the state, so a blocked write can never delay a stop.
    stdin: Arc<Mutex<Option<ChildStdin>>>,
}

#[derive(Default)]
struct State {
    phase: Phase,
    cancelled: bool,
    prompt: Option<String>,
    history: History,
    listener: Option<Listener>,
}

#[derive(Default)]
enum Phase {
    #[default]
    Idle,
    Reserved,
    Running(Arc<ProcessTree>),
}

/// Holds the only run slot until the run ends, or until it is dropped because starting failed.
pub struct Reservation {
    runner: Runner,
    used: bool,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, serde::Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum Mode {
    Install,
    Update,
}

#[derive(Debug, Clone, Copy, serde::Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct RunOptions {
    pub mode: Mode,
    pub dry_run: bool,
    /// Prompts take their default answer instead of being shown.
    #[serde(default)]
    pub unattended: bool,
}

impl Mode {
    fn name(self) -> &'static str {
        match self {
            Mode::Install => "install",
            Mode::Update => "update",
        }
    }
}

fn run_lock(name: &str) -> crate::Result<MachineLock> {
    MachineLock::take(name)
        .map_err(|e| format!("Windows could not reserve this PC for the run. {e}"))?
        .ok_or_else(|| {
            "Another WinDev Bootstrap window is already changing this PC, maybe under another account. Wait until it has finished."
                .into()
        })
}

/// Writes the setup to a new file that no other run uses.
fn write_setup_file(config: &SetupConfig) -> std::io::Result<std::path::PathBuf> {
    static COUNT: AtomicU64 = AtomicU64::new(0);
    let count = COUNT.fetch_add(1, Ordering::Relaxed);
    let time = chrono::Utc::now().timestamp_micros();
    let path = std::env::temp_dir().join(format!(
        "windev-setup-{}-{time}-{count}.json",
        std::process::id()
    ));
    std::fs::File::create_new(&path)?.write_all(config.to_ascii_json().as_bytes())?;
    Ok(path)
}

impl Runner {
    fn state(&self) -> MutexGuard<'_, State> {
        self.shared.0.lock().unwrap_or_else(|e| e.into_inner())
    }

    /// Takes the run slot. Two quick clicks cannot both succeed.
    pub fn reserve(&self) -> crate::Result<Reservation> {
        let mut state = self.state();
        if !matches!(state.phase, Phase::Idle) {
            return Err("A run is already in progress.".into());
        }
        state.phase = Phase::Reserved;
        state.cancelled = false;
        Ok(Reservation {
            runner: self.clone(),
            used: false,
        })
    }

    /// Starts `Install-All.ps1` with `config`, passed as a file that is deleted afterwards.
    pub fn start_engine(
        &self,
        root: &Path,
        config: &SetupConfig,
        options: RunOptions,
    ) -> crate::Result<()> {
        config.validate()?;
        if cfg!(not(windows)) && !options.dry_run {
            return Err("Tools can only be installed on Windows.".into());
        }
        let slot = self.reserve()?;
        // A preview changes nothing, so it never has to wait.
        let lock = if options.dry_run {
            None
        } else {
            Some(run_lock(RUN_LOCK)?)
        };
        let file = write_setup_file(config)
            .map_err(|e| format!("The setup file could not be written. {e}"))?;

        let mut cmd = crate::root::engine(root, ["-ConfigFile"]);
        cmd.arg(&file)
            .args(["-Mode", options.mode.name()])
            .env("WINDEV_GUI_MODE", "1");
        if options.dry_run {
            cmd.arg("-DryRun");
        }
        if options.unattended {
            cmd.arg("-NonInteractive");
        }
        slot.launch(cmd, options, move || {
            let _ = std::fs::remove_file(file);
            drop(lock);
        })
    }

    /// The files the last run reported, if it got that far.
    pub fn summary(&self) -> Option<Summary> {
        self.state()
            .history
            .events
            .iter()
            .rev()
            .find_map(|(_, e)| match e {
                RunEvent::Summary(s) => Some(s.clone()),
                _ => None,
            })
    }

    pub fn is_active(&self) -> bool {
        !matches!(self.state().phase, Phase::Idle)
    }

    /// Replays the current or last run to `listener`, then keeps it updated. Replaces the previous listener.
    pub fn listen(&self, listener: Listener) {
        let mut state = self.state();
        let past = state.history.replay();
        if !past.is_empty() {
            listener(&past);
        }
        state.listener = Some(listener);
    }

    /// Ends the run and everything it started. The `Finished` event follows.
    pub fn stop(&self) {
        let tree = {
            let mut state = self.state();
            state.cancelled = true;
            match &state.phase {
                Phase::Running(tree) => Some(tree.clone()),
                _ => None,
            }
        };
        if let Some(tree) = tree {
            tree.kill();
        }
    }

    /// Waits for the run to end. Returns false if it did not in time.
    pub fn wait_idle(&self, timeout: Duration) -> bool {
        let (_guard, result) = self
            .shared
            .1
            .wait_timeout_while(self.state(), timeout, |s| !matches!(s.phase, Phase::Idle))
            .unwrap_or_else(|e| e.into_inner());
        !result.timed_out()
    }

    /// Answers the open prompt. An answer to any other prompt is refused.
    pub fn answer(&self, prompt_id: &str, accepted: bool) -> crate::Result<()> {
        {
            let mut state = self.state();
            if state.prompt.as_deref() != Some(prompt_id) {
                return Err("That question is no longer open.".into());
            }
            state.prompt = None;
        }
        let sent = match self
            .stdin
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .as_mut()
        {
            Some(stdin) => stdin
                .write_all(prompt_reply(prompt_id, accepted).as_bytes())
                .and_then(|()| stdin.flush()),
            None => return Err("The run has ended.".into()),
        };
        sent.map_err(|e| format!("The answer could not be sent. {e}"))?;
        self.publish(vec![RunEvent::PromptAnswered {
            prompt_id: prompt_id.into(),
            accepted,
        }]);
        Ok(())
    }

    fn publish(&self, events: Vec<RunEvent>) {
        self.state().publish(events);
    }
}

impl State {
    fn publish(&mut self, events: Vec<RunEvent>) {
        for event in &events {
            match event {
                RunEvent::Prompt { prompt_id, .. } => self.prompt = Some(prompt_id.clone()),
                RunEvent::StepDone { .. } | RunEvent::Summary(_) | RunEvent::Finished { .. } => {
                    self.prompt = None
                }
                _ => {}
            }
        }
        if let Some(listener) = &self.listener {
            listener(&events);
        }
        self.history.extend(events);
    }
}

impl Drop for Reservation {
    fn drop(&mut self) {
        if !self.used {
            self.runner.state().phase = Phase::Idle;
            self.runner.shared.1.notify_all();
        }
    }
}

enum Message {
    Out(String),
    Err(String),
    Exited(Option<ExitStatus>),
}

impl Reservation {
    /// Starts the prepared command. `cleanup` runs when it has ended, or if it could not start.
    pub fn launch(
        mut self,
        mut cmd: Command,
        options: RunOptions,
        cleanup: impl FnOnce() + Send + 'static,
    ) -> crate::Result<()> {
        cmd.stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .stderr(Stdio::piped());
        let (mut child, tree) = match ProcessTree::spawn(&mut cmd) {
            Ok(started) => started,
            Err(e) => {
                cleanup();
                return Err(format!("PowerShell could not be started. {e}"));
            }
        };
        self.used = true;
        let runner = self.runner.clone();
        let started = Instant::now();
        let tree = Arc::new(tree);
        let (stdout, stderr) = (child.stdout.take(), child.stderr.take());
        *runner.stdin.lock().unwrap_or_else(|e| e.into_inner()) = child.stdin.take();

        let stop_now = {
            let mut state = runner.state();
            state.phase = Phase::Running(tree.clone());
            state.prompt = None;
            state.history = History::default();
            state.publish(vec![RunEvent::Started {
                mode: options.mode.name().into(),
                dry_run: options.dry_run,
                started_at: chrono::Utc::now().timestamp_millis(),
            }]);
            state.cancelled
        };
        if stop_now {
            tree.kill();
        }

        let (tx, rx) = mpsc::channel();
        spawn_reader(stdout, tx.clone(), Message::Out);
        spawn_reader(stderr, tx.clone(), Message::Err);
        thread::spawn(move || {
            let _ = tx.send(Message::Exited(child.wait().ok()));
        });

        thread::spawn(move || {
            let status = pump(&runner, &rx);
            *runner.stdin.lock().unwrap_or_else(|e| e.into_inner()) = None;
            cleanup();
            let mut state = runner.state();
            let cancelled = state.cancelled;
            if !cancelled {
                tree.release();
            }
            state.phase = Phase::Idle;
            state.publish(vec![RunEvent::Finished {
                exit_code: status.and_then(|s| s.code()),
                cancelled,
                duration_ms: started.elapsed().as_millis() as u64,
            }]);
            drop(state);
            runner.shared.1.notify_all();
        });
        Ok(())
    }
}

fn spawn_reader(
    source: Option<impl std::io::Read + Send + 'static>,
    tx: Sender<Message>,
    wrap: fn(String) -> Message,
) {
    if let Some(source) = source {
        thread::spawn(move || {
            for_each_line(source, |line| {
                let _ = tx.send(wrap(line));
            })
        });
    }
}

/// Publishes output in batches until the process has exited and its output is read.
fn pump(runner: &Runner, rx: &mpsc::Receiver<Message>) -> Option<ExitStatus> {
    let mut batch = Vec::new();
    let mut exit: Option<(Option<ExitStatus>, Instant)> = None;
    let mut last_flush = Instant::now();
    let mut last_line = Instant::now();
    loop {
        let message = rx.recv_timeout(BATCH_WAIT);
        let mut ended = false;
        match message {
            Ok(Message::Out(line)) => {
                last_line = Instant::now();
                batch.push(parse_line(line));
            }
            Ok(Message::Err(line)) => {
                last_line = Instant::now();
                if !line.trim().is_empty() {
                    batch.push(match log(line) {
                        RunEvent::Log {
                            level: Level::Plain,
                            text,
                        } => RunEvent::Log {
                            level: Level::Error,
                            text,
                        },
                        event => event,
                    });
                }
            }
            Ok(Message::Exited(status)) => {
                last_line = Instant::now();
                exit = Some((status, Instant::now()));
            }
            Err(RecvTimeoutError::Timeout) => {}
            Err(RecvTimeoutError::Disconnected) => ended = true,
        }
        if let Some((_, at)) = &exit {
            ended |= last_line.elapsed() > QUIET_AFTER_EXIT || at.elapsed() > DRAIN_LIMIT;
        }
        if !batch.is_empty() && (ended || batch.len() >= 1000 || last_flush.elapsed() >= BATCH_WAIT)
        {
            runner.publish(std::mem::take(&mut batch));
            last_flush = Instant::now();
        }
        if ended {
            return exit.and_then(|(status, _)| status);
        }
    }
}

/// Everything a window needs to show the run again after a reload. Old log lines go first.
#[derive(Default)]
struct History {
    events: VecDeque<(u64, RunEvent)>,
    logs: VecDeque<(u64, RunEvent)>,
    next: u64,
}

impl History {
    fn extend(&mut self, events: Vec<RunEvent>) {
        for event in events {
            let queue = if matches!(event, RunEvent::Log { .. }) {
                &mut self.logs
            } else {
                &mut self.events
            };
            queue.push_back((self.next, event));
            self.next += 1;
        }
        let excess = self.logs.len().saturating_sub(MAX_LOG_LINES);
        self.logs.drain(..excess);
    }

    fn replay(&self) -> Vec<RunEvent> {
        let mut all: Vec<_> = self.events.iter().chain(&self.logs).collect();
        all.sort_by_key(|(n, _)| *n);
        all.into_iter().map(|(_, e)| e.clone()).collect()
    }
}

#[cfg(all(test, unix))]
mod tests {
    use super::*;
    use std::sync::atomic::AtomicBool;

    const OPTIONS: RunOptions = RunOptions {
        mode: Mode::Install,
        dry_run: true,
        unattended: false,
    };

    fn start(runner: &Runner, script: &str) -> crate::Result<()> {
        let mut cmd = crate::process::command("sh");
        cmd.args(["-c", script]);
        runner.reserve()?.launch(cmd, OPTIONS, || {})
    }

    fn events(runner: &Runner) -> Vec<RunEvent> {
        runner.state().history.replay()
    }

    fn until(what: &str, mut check: impl FnMut() -> bool) {
        let deadline = Instant::now() + Duration::from_secs(5);
        while !check() {
            assert!(Instant::now() < deadline, "timed out waiting for {what}");
            thread::sleep(Duration::from_millis(10));
        }
    }

    fn texts(events: &[RunEvent]) -> Vec<&str> {
        events
            .iter()
            .filter_map(|e| {
                if let RunEvent::Log { text, .. } = e {
                    Some(text.as_str())
                } else {
                    None
                }
            })
            .collect()
    }

    #[test]
    fn only_one_run_at_a_time() {
        let runner = Runner::default();
        let first = runner.reserve().unwrap();
        assert!(runner.reserve().is_err());
        drop(first);
        assert!(runner.reserve().is_ok(), "a failed start frees the slot");
    }

    #[test]
    fn a_second_copy_of_the_app_cannot_change_the_pc_during_a_run() {
        let name = format!("windev-run-test-{}", std::process::id());
        let lock = run_lock(&name).unwrap();
        assert!(run_lock(&name).err().unwrap().contains("Another"));
        let runner = Runner::default();
        let mut cmd = crate::process::command("sh");
        cmd.args(["-c", "sleep 0.2"]);
        runner
            .reserve()
            .unwrap()
            .launch(cmd, OPTIONS, move || drop(lock))
            .unwrap();
        assert!(run_lock(&name).is_err(), "held while the run lasts");
        assert!(runner.wait_idle(Duration::from_secs(5)));
        // On Linux a program that another test is starting can hold a copy of the file for a moment.
        let end = std::time::Instant::now() + Duration::from_secs(2);
        while run_lock(&name).is_err() {
            assert!(std::time::Instant::now() < end, "free afterwards");
            std::thread::sleep(Duration::from_millis(5));
        }
        let _ = std::fs::remove_file(std::env::temp_dir().join(format!("{name}.lock")));
    }

    #[test]
    fn a_program_that_cannot_start_frees_the_slot_and_cleans_up() {
        let runner = Runner::default();
        let cleaned = Arc::new(AtomicBool::new(false));
        let flag = cleaned.clone();
        let result = runner.reserve().unwrap().launch(
            Command::new("/no/such/program"),
            OPTIONS,
            move || flag.store(true, Ordering::SeqCst),
        );
        assert!(result.is_err() && cleaned.load(Ordering::SeqCst) && !runner.is_active());
    }

    #[test]
    fn output_survives_bytes_that_are_not_utf8() {
        let runner = Runner::default();
        start(
            &runner,
            r#"printf 'a\nbad \351\nc\n'; echo oops >&2; exit 2"#,
        )
        .unwrap();
        assert!(runner.wait_idle(Duration::from_secs(5)));
        let all = events(&runner);
        let logs = texts(&all);
        for line in ["a", "bad \u{fffd}", "c", "oops"] {
            assert!(logs.contains(&line), "{line} missing from {logs:?}");
        }
        assert!(matches!(
            all.last(),
            Some(RunEvent::Finished {
                exit_code: Some(2),
                cancelled: false,
                ..
            })
        ));
    }

    #[test]
    fn prompts_are_answered_by_id() {
        let runner = Runner::default();
        let script = r#"echo '@@WINDEV_PROMPT@@{"promptId":"p1","prompt":"Go?","defaultYes":true}'; read reply; echo "got $reply""#;
        start(&runner, script).unwrap();
        until("the prompt", || runner.state().prompt.is_some());
        assert!(runner.answer("p0", true).is_err());
        runner.answer("p1", false).unwrap();
        assert!(runner.answer("p1", true).is_err(), "answered once only");
        assert!(runner.wait_idle(Duration::from_secs(5)));
        assert!(texts(&events(&runner)).contains(&"got p1 n"));
    }

    #[test]
    fn stop_ends_the_whole_tree_even_at_a_prompt() {
        let runner = Runner::default();
        start(&runner, r#"sleep 60 & echo "child $!"; echo '@@WINDEV_PROMPT@@{"promptId":"p1","prompt":"Go?"}'; read reply"#).unwrap();
        until("the prompt", || runner.state().prompt.is_some());
        let started = Instant::now();
        runner.stop();
        assert!(runner.wait_idle(Duration::from_secs(5)));
        assert!(started.elapsed() < Duration::from_secs(2));
        let all = events(&runner);
        assert!(matches!(
            all.last(),
            Some(RunEvent::Finished {
                cancelled: true,
                ..
            })
        ));
        let pid = texts(&all)
            .iter()
            .find_map(|t| t.strip_prefix("child "))
            .unwrap()
            .to_string();
        until("the child to end", || {
            std::fs::read_to_string(format!("/proc/{pid}/stat")).map_or(true, |s| s.contains(") Z"))
        });
    }

    #[test]
    fn finishes_although_a_grandchild_holds_the_pipe() {
        let runner = Runner::default();
        let started = Instant::now();
        start(&runner, "sleep 20 & echo done").unwrap();
        assert!(runner.wait_idle(Duration::from_secs(6)));
        assert!(started.elapsed() < Duration::from_secs(5));
        assert!(texts(&events(&runner)).contains(&"done"));
    }

    #[test]
    fn a_new_listener_sees_the_run_so_far_in_order() {
        let runner = Runner::default();
        start(&runner, r#"for i in 1 2 3; do echo "line $i"; done; echo '@@WINDEV_STEP_START@@{"id":"a","name":"A","index":1,"total":1}'; echo last"#).unwrap();
        assert!(runner.wait_idle(Duration::from_secs(5)));
        let seen = Arc::new(Mutex::new(Vec::new()));
        let sink = seen.clone();
        runner.listen(Box::new(move |e| sink.lock().unwrap().extend_from_slice(e)));
        let seen = seen.lock().unwrap();
        assert!(matches!(seen[0], RunEvent::Started { .. }));
        assert_eq!(texts(&seen), ["line 1", "line 2", "line 3", "last"]);
        assert!(matches!(seen[4], RunEvent::StepStart { .. }));
        assert!(matches!(
            seen.last(),
            Some(RunEvent::Finished {
                exit_code: Some(0),
                ..
            })
        ));
    }

    #[test]
    fn a_new_run_forgets_the_last_one() {
        let runner = Runner::default();
        start(
            &runner,
            r#"echo old; echo '@@WINDEV_SUMMARY@@{"exitCode":0,"logPath":"x"}'"#,
        )
        .unwrap();
        assert!(runner.wait_idle(Duration::from_secs(5)));
        assert_eq!(runner.summary().unwrap().log_path.as_deref(), Some("x"));
        start(&runner, "echo new").unwrap();
        assert!(runner.wait_idle(Duration::from_secs(5)));
        assert_eq!(texts(&events(&runner)), ["new"]);
        assert!(runner.summary().is_none());
    }

    #[test]
    fn keeps_every_event_but_only_recent_logs() {
        let mut history = History::default();
        history.extend(vec![RunEvent::PromptAnswered {
            prompt_id: "p".into(),
            accepted: true,
        }]);
        history.extend(
            (0..MAX_LOG_LINES + 10)
                .map(|i| log(i.to_string()))
                .collect(),
        );
        let all = history.replay();
        assert_eq!(all.len(), MAX_LOG_LINES + 1);
        assert_eq!(texts(&all)[0], "10");
    }
}
