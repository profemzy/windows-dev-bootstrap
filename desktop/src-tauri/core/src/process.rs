//! Starting programs so that they, and everything they start, can always be stopped.

use std::ffi::OsStr;
use std::io::{self, Read};
use std::process::{Child, Command, ExitStatus, Stdio};
use std::sync::{Arc, Mutex};
use std::thread;
use std::time::{Duration, Instant};

/// A hidden child process with the current user environment.
pub fn command(program: impl AsRef<OsStr>) -> Command {
    let mut cmd = Command::new(program);
    crate::env::refresh(&mut cmd);
    #[cfg(windows)]
    {
        use std::os::windows::process::CommandExt;
        cmd.creation_flags(windows_sys::Win32::System::Threading::CREATE_NO_WINDOW);
    }
    cmd
}

/// A process and its descendants. On Windows, if this app dies the tree dies with it.
pub struct ProcessTree(imp::Tree);

impl ProcessTree {
    pub fn spawn(cmd: &mut Command) -> io::Result<(Child, ProcessTree)> {
        imp::spawn(cmd).map(|(child, tree)| (child, ProcessTree(tree)))
    }

    /// Ends the whole tree now.
    pub fn kill(&self) {
        self.0.kill();
    }

    /// Lets remaining descendants live on after a normal finish, such as an app an installer opened.
    pub fn release(&self) {
        self.0.release();
    }
}

#[cfg(windows)]
mod imp {
    use super::*;
    use std::mem::{size_of, zeroed};
    use std::os::windows::io::{AsRawHandle, FromRawHandle, OwnedHandle};
    use std::ptr::null;
    use windows_sys::Win32::System::JobObjects::*;

    pub struct Tree(OwnedHandle);

    pub fn spawn(cmd: &mut Command) -> io::Result<(Child, Tree)> {
        // SAFETY: plain Win32 calls; the returned handle is checked and then owned.
        let job = unsafe {
            let handle = CreateJobObjectW(null(), null());
            if handle.is_null() {
                return Err(io::Error::last_os_error());
            }
            Tree(OwnedHandle::from_raw_handle(handle))
        };
        // Some installers insist on leaving the job; refusing would make them fail.
        job.set_limits(JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE | JOB_OBJECT_LIMIT_BREAKAWAY_OK)?;

        let mut child = cmd.spawn()?;
        // SAFETY: both handles are open for the duration of the call.
        let assigned =
            unsafe { AssignProcessToJobObject(job.0.as_raw_handle(), child.as_raw_handle()) };
        if assigned == 0 {
            let error = io::Error::last_os_error();
            // A process that already ended cannot join a job, and does not need to.
            if child.try_wait()?.is_none() {
                let _ = child.kill();
                let _ = child.wait();
                return Err(error);
            }
        }
        Ok((child, job))
    }

    impl Tree {
        fn set_limits(&self, flags: JOB_OBJECT_LIMIT) -> io::Result<()> {
            // SAFETY: the struct is plain data, and its real size is passed along.
            let ok = unsafe {
                let mut info: JOBOBJECT_EXTENDED_LIMIT_INFORMATION = zeroed();
                info.BasicLimitInformation.LimitFlags = flags;
                SetInformationJobObject(
                    self.0.as_raw_handle(),
                    JobObjectExtendedLimitInformation,
                    (&raw const info).cast(),
                    size_of::<JOBOBJECT_EXTENDED_LIMIT_INFORMATION>() as u32,
                )
            };
            if ok == 0 {
                Err(io::Error::last_os_error())
            } else {
                Ok(())
            }
        }

        pub fn kill(&self) {
            // SAFETY: the handle is owned and open.
            unsafe { TerminateJobObject(self.0.as_raw_handle(), 1) };
        }

        pub fn release(&self) {
            let _ = self.set_limits(JOB_OBJECT_LIMIT_BREAKAWAY_OK);
        }
    }
}

/// A process group, so that development and tests on Linux and macOS behave the same way.
#[cfg(unix)]
mod imp {
    use super::*;
    use std::os::unix::process::CommandExt;

    pub struct Tree(u32);

    pub fn spawn(cmd: &mut Command) -> io::Result<(Child, Tree)> {
        let child = cmd.process_group(0).spawn()?;
        let id = child.id();
        Ok((child, Tree(id)))
    }

    impl Tree {
        pub fn kill(&self) {
            let _ = Command::new("kill")
                .args(["-KILL", "--", &format!("-{}", self.0)])
                .stderr(Stdio::null())
                .status();
        }

        pub fn release(&self) {}
    }
}

#[derive(Debug)]
pub struct Output {
    pub status: ExitStatus,
    pub stdout: Vec<u8>,
    pub stderr: Vec<u8>,
}

/// Runs a short command to the end, or stops it and everything it started after `timeout`.
pub fn run(mut cmd: Command, timeout: Duration) -> crate::Result<Output> {
    let name = cmd.get_program().to_string_lossy().into_owned();
    cmd.stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped());
    let (mut child, tree) =
        ProcessTree::spawn(&mut cmd).map_err(|e| format!("{name} could not be started. {e}"))?;

    let stdout = collect(child.stdout.take());
    let stderr = collect(child.stderr.take());
    let deadline = Instant::now() + timeout;
    let status = loop {
        match child.try_wait() {
            Ok(Some(status)) => break status,
            Ok(None) if Instant::now() < deadline => thread::sleep(Duration::from_millis(20)),
            Ok(None) => {
                tree.kill();
                let _ = child.wait();
                return Err(format!(
                    "{name} did not finish within {} seconds.",
                    timeout.as_secs()
                ));
            }
            Err(e) => {
                tree.kill();
                return Err(format!("{name} stopped unexpectedly. {e}"));
            }
        }
    };
    // Whatever is still running would only hold the pipes open.
    tree.kill();
    Ok(Output {
        status,
        stdout: stdout.finish(),
        stderr: stderr.finish(),
    })
}

struct Collector {
    data: Arc<Mutex<Vec<u8>>>,
    reader: thread::JoinHandle<()>,
}

fn collect(source: Option<impl Read + Send + 'static>) -> Collector {
    let data = Arc::new(Mutex::new(Vec::new()));
    let sink = data.clone();
    let reader = thread::spawn(move || {
        let Some(mut source) = source else { return };
        let mut chunk = [0u8; 8192];
        while let Ok(n @ 1..) = source.read(&mut chunk) {
            sink.lock().unwrap().extend_from_slice(&chunk[..n]);
        }
    });
    Collector { data, reader }
}

impl Collector {
    fn finish(self) -> Vec<u8> {
        let deadline = Instant::now() + Duration::from_secs(2);
        while !self.reader.is_finished() && Instant::now() < deadline {
            thread::sleep(Duration::from_millis(5));
        }
        std::mem::take(&mut self.data.lock().unwrap())
    }
}

#[cfg(all(test, unix))]
mod tests {
    use super::*;

    fn sh(script: &str) -> Command {
        let mut cmd = command("sh");
        cmd.args(["-c", script]);
        cmd
    }

    #[test]
    fn captures_both_streams() {
        let out = run(sh("echo out; echo err >&2; exit 3"), Duration::from_secs(5)).unwrap();
        assert_eq!(
            (out.stdout.as_slice(), out.stderr.as_slice()),
            (&b"out\n"[..], &b"err\n"[..])
        );
        assert_eq!(out.status.code(), Some(3));
    }

    #[test]
    fn times_out_and_ignores_lingering_children() {
        let started = Instant::now();
        assert!(run(sh("sleep 30"), Duration::from_millis(200))
            .unwrap_err()
            .contains("did not finish"));
        let out = run(sh("sleep 30 & echo done"), Duration::from_secs(5)).unwrap();
        assert_eq!(out.stdout, b"done\n");
        assert!(started.elapsed() < Duration::from_secs(5));
    }
}
