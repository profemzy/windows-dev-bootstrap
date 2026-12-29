//! The window around `wackops_core`: every command the UI may call is in this file.

use std::path::PathBuf;
use std::sync::Mutex;
use std::time::Duration;

use serde::Serialize;
use serde_json::Value;
use tauri::ipc::Channel;
use tauri::{AppHandle, Manager, State, WindowEvent};
use tauri_plugin_dialog::{DialogExt, MessageDialogButtons, MessageDialogKind};

use wackops_core::assistant::{self, Assistant, Checked, Place, Question, Reply, Size};
use wackops_core::config::SetupConfig;
use wackops_core::elevate::{self, Resume};
use wackops_core::events::RunEvent;
use wackops_core::files::{self, UserFile};
use wackops_core::runner::{RunOptions, Runner};
use wackops_core::terminal::{self, Action};
use wackops_core::{agents, audit, docker, process, root, ssh, text, Result};

/// Shared setups are small. Anything bigger is the wrong file.
const MAX_SETUP_BYTES: u64 = 1024 * 1024;

struct App {
    runner: Runner,
    /// The draft to open with, and who saved it before an elevation.
    resume: Mutex<Resume>,
    assistant: Assistant,
}

async fn blocking<T: Send + 'static>(
    work: impl FnOnce() -> Result<T> + Send + 'static,
) -> Result<T> {
    tauri::async_runtime::spawn_blocking(work)
        .await
        .map_err(|e| format!("Something went wrong in the app. {e}"))?
}

// --- App state -----------------------------------------------------------------------------

fn state_file(app: &AppHandle, name: &str) -> Result<PathBuf> {
    let dir = app.path().app_config_dir().map_err(|e| e.to_string())?;
    std::fs::create_dir_all(&dir)
        .map_err(|e| format!("{} could not be created. {e}", dir.display()))?;
    Ok(dir.join(name))
}

fn read_json(path: &std::path::Path) -> Option<Value> {
    serde_json::from_slice(&std::fs::read(path).ok()?).ok()
}

fn write_json(path: &std::path::Path, value: &Value) -> Result<()> {
    std::fs::write(path, value.to_string())
        .map_err(|e| format!("{} could not be saved. {e}", path.display()))
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct Startup {
    version: String,
    is_windows: bool,
    is_admin: bool,
    /// Tells whether Windows has restarted since the last launch.
    uptime_ms: u64,
    user: String,
    /// Set when another user started the app before it was elevated.
    previous_user: Option<String>,
    /// Right after a restart as administrator, until the draft is saved again.
    resumed: bool,
    draft: Option<Value>,
}

#[tauri::command]
fn startup(app: AppHandle, state: State<App>) -> Result<Startup> {
    let user = elevate::current_user();
    let resume = state.resume.lock().unwrap_or_else(|e| e.into_inner());
    let own = state_file(&app, "draft.json")?;
    Ok(Startup {
        version: app.package_info().version.to_string(),
        is_windows: cfg!(windows),
        is_admin: elevate::is_admin(),
        uptime_ms: elevate::uptime_ms(),
        previous_user: resume
            .user
            .clone()
            .filter(|before| !before.eq_ignore_ascii_case(&user)),
        user,
        resumed: resume.draft.is_some(),
        draft: resume
            .draft
            .as_deref()
            .and_then(read_json)
            .or_else(|| read_json(&own)),
    })
}

#[tauri::command]
fn save_draft(app: AppHandle, state: State<App>, draft: Value) -> Result<()> {
    // From now on this user's own draft is the current one, also after a reload.
    state.resume.lock().unwrap_or_else(|e| e.into_inner()).draft = None;
    write_json(&state_file(&app, "draft.json")?, &draft)
}

/// Returns false when the user declines. On success this instance closes.
#[tauri::command]
async fn restart_as_admin(app: AppHandle, state: State<'_, App>, draft: Value) -> Result<bool> {
    // Holding the slot keeps a run from starting while Windows asks for permission.
    let slot = state.runner.reserve()?;
    let file = state_file(&app, "draft.json")?;
    write_json(&file, &draft)?;
    let resume = Resume {
        draft: Some(file),
        wait_for: Some(std::process::id()),
        user: Some(elevate::current_user()),
    };
    let started = blocking(move || elevate::restart(&resume)).await?;
    if started {
        app.exit(0);
    }
    drop(slot);
    Ok(started)
}

// --- Setup scripts and catalog -------------------------------------------------------------

fn chosen_root(app: &AppHandle) -> Option<PathBuf> {
    let settings = read_json(&state_file(app, "settings.json").ok()?)?;
    settings["scriptRoot"].as_str().map(PathBuf::from)
}

fn engine_root(app: &AppHandle) -> Result<PathBuf> {
    let mut candidates = Vec::new();
    if let Ok(resources) = app.path().resource_dir() {
        candidates.push(resources.join("resources").join("bootstrap"));
    }
    // The working tree, only while developing: an installed app must not run scripts it happens to find.
    #[cfg(debug_assertions)]
    candidates.push(
        PathBuf::from(env!("CARGO_MANIFEST_DIR"))
            .join("..")
            .join(".."),
    );
    root::resolve(chosen_root(app).as_deref(), &candidates)
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct Source {
    /// The folder in use, or the one that was chosen but does not work.
    root: Option<String>,
    custom: bool,
    catalog: Option<Value>,
    error: Option<String>,
}

fn source(app: &AppHandle) -> Source {
    let chosen = chosen_root(app);
    let custom = chosen.is_some();
    let found = engine_root(app).and_then(|root| Ok((root::read_catalog(&root)?, root)));
    match found {
        Ok((catalog, root)) => Source {
            root: Some(root::plain_path(&root).display().to_string()),
            custom,
            catalog: Some(catalog),
            error: None,
        },
        Err(error) => Source {
            root: chosen.map(|p| root::plain_path(&p).display().to_string()),
            custom,
            catalog: None,
            error: Some(error),
        },
    }
}

#[tauri::command]
async fn load_catalog(app: AppHandle) -> Result<Source> {
    blocking(move || Ok(source(&app))).await
}

/// Lets the user pick a folder with their own copy of the scripts. `None` when they cancel.
#[tauri::command]
async fn choose_script_folder(app: AppHandle) -> Result<Option<Source>> {
    blocking(move || {
        let Some(folder) = app
            .dialog()
            .file()
            .set_title("Choose the folder with Install-All.ps1")
            .blocking_pick_folder()
        else {
            return Ok(None);
        };
        let folder = folder.into_path().map_err(|e| e.to_string())?;
        root::read_catalog(&root::resolve(Some(&folder), &[])?)?;
        write_json(
            &state_file(&app, "settings.json")?,
            &serde_json::json!({ "scriptRoot": folder }),
        )?;
        Ok(Some(source(&app)))
    })
    .await
}

#[tauri::command]
async fn use_built_in_scripts(app: AppHandle) -> Result<Source> {
    blocking(move || {
        write_json(&state_file(&app, "settings.json")?, &serde_json::json!({}))?;
        Ok(source(&app))
    })
    .await
}

#[tauri::command]
async fn audit_system(app: AppHandle, target: audit::Target) -> Result<Value> {
    blocking(move || audit::audit(&engine_root(&app)?, &target)).await
}

// --- Runs ----------------------------------------------------------------------------------

#[tauri::command]
async fn start_run(
    app: AppHandle,
    state: State<'_, App>,
    config: SetupConfig,
    options: RunOptions,
) -> Result<()> {
    let runner = state.runner.clone();
    blocking(move || runner.start_engine(&engine_root(&app)?, &config, options)).await
}

/// Sends the current or last run from its beginning, then everything that follows.
#[tauri::command]
fn follow_run(state: State<App>, events: Channel<Vec<RunEvent>>) {
    state.runner.listen(Box::new(move |batch| {
        let _ = events.send(batch.to_vec());
    }));
}

#[tauri::command]
async fn answer_prompt(state: State<'_, App>, prompt_id: String, accepted: bool) -> Result<()> {
    let runner = state.runner.clone();
    blocking(move || runner.answer(&prompt_id, accepted)).await
}

#[tauri::command]
async fn stop_run(state: State<'_, App>) -> Result<()> {
    let runner = state.runner.clone();
    blocking(move || {
        runner.stop();
        Ok(())
    })
    .await
}

#[derive(serde::Deserialize)]
#[serde(rename_all = "camelCase")]
enum RunFile {
    Log,
    Report,
    Backups,
}

/// Opens a file of the last run. The path comes from the run itself and must be in the engine's folder.
#[tauri::command]
async fn open_run_file(state: State<'_, App>, file: RunFile) -> Result<()> {
    let summary = state.runner.summary().ok_or("There is no finished run.")?;
    let path = match file {
        RunFile::Log => summary.log_path,
        RunFile::Report => summary.report_path,
        RunFile::Backups => summary.backup_dir,
    };
    blocking(move || {
        let gone = "The file no longer exists.";
        let path = PathBuf::from(path.ok_or(gone)?)
            .canonicalize()
            .map_err(|_| gone)?;
        if !path.starts_with(files::data_dir()?.canonicalize().map_err(|_| gone)?) {
            return Err("The file is not in the WackOps folder.".into());
        }
        tauri_plugin_opener::open_path(root::plain_path(&path), None::<&str>)
            .map_err(|e| e.to_string())
    })
    .await
}

// --- Sharing a setup and picking paths -----------------------------------------------------

#[tauri::command]
async fn import_setup(app: AppHandle) -> Result<Option<String>> {
    blocking(move || {
        let Some(file) = app
            .dialog()
            .file()
            .set_title("Import a setup")
            .add_filter("Setup file", &["json"])
            .blocking_pick_file()
        else {
            return Ok(None);
        };
        let path = file.into_path().map_err(|e| e.to_string())?;
        let size = std::fs::metadata(&path).map_err(|e| e.to_string())?.len();
        if size > MAX_SETUP_BYTES {
            return Err("The file is too large to be a setup file.".into());
        }
        text::decode_file(&std::fs::read(&path).map_err(|e| e.to_string())?).map(Some)
    })
    .await
}

/// Returns where the setup was saved, or `None` when the user cancels.
#[tauri::command]
async fn export_setup(app: AppHandle, config: SetupConfig) -> Result<Option<String>> {
    config.validate()?;
    blocking(move || {
        let dialog = app
            .dialog()
            .file()
            .set_title("Export this setup")
            .set_file_name("wackops-setup.json");
        let Some(file) = dialog
            .add_filter("Setup file", &["json"])
            .blocking_save_file()
        else {
            return Ok(None);
        };
        let path = file.into_path().map_err(|e| e.to_string())?;
        std::fs::write(&path, config.to_ascii_json() + "\n")
            .map_err(|e| format!("The setup could not be saved. {e}"))?;
        Ok(Some(path.display().to_string()))
    })
    .await
}

#[derive(serde::Deserialize)]
#[serde(rename_all = "camelCase")]
enum Pick {
    ProjectsFolder,
    Bundle,
}

#[tauri::command]
async fn pick_path(app: AppHandle, pick: Pick) -> Result<Option<String>> {
    blocking(move || {
        let dialog = app.dialog().file();
        let picked = match pick {
            Pick::ProjectsFolder => dialog
                .set_title("Choose a projects folder")
                .blocking_pick_folder(),
            Pick::Bundle => dialog
                .set_title("Choose an agent bundle")
                .add_filter("Bundle", &["gz", "tgz", "zip"])
                .blocking_pick_file(),
        };
        picked
            .map(|p| {
                p.into_path()
                    .map(|p| p.display().to_string())
                    .map_err(|e| e.to_string())
            })
            .transpose()
    })
    .await
}

// --- After setup ---------------------------------------------------------------------------

#[tauri::command]
async fn open_terminal(app: AppHandle, action: Action) -> Result<()> {
    blocking(move || {
        if matches!(action, Action::CreateSshKey { .. }) {
            ssh::can_create(&files::home()?)?;
        }
        let catalog = root::read_catalog(&engine_root(&app)?)?;
        terminal::open(&terminal::resolve(&action, &catalog)?)
    })
    .await
}

#[tauri::command]
async fn ssh_keys() -> Result<Vec<ssh::SshKey>> {
    blocking(|| Ok(ssh::list(&files::home()?))).await
}

#[tauri::command]
async fn read_wslconfig() -> Result<UserFile> {
    blocking(|| Ok(files::read_user_file(&files::home()?.join(".wslconfig")))).await
}

#[tauri::command]
async fn save_wslconfig(content: String, expected: String) -> Result<UserFile> {
    blocking(move || {
        files::save_user_file(
            &files::home()?.join(".wslconfig"),
            &content,
            &expected,
            &files::data_dir()?.join("backups"),
        )
    })
    .await
}

/// Stops every Linux distribution so that new WSL settings apply.
#[tauri::command]
async fn restart_wsl() -> Result<()> {
    blocking(|| {
        let mut cmd = process::command("wsl.exe");
        cmd.arg("--shutdown").env("WSL_UTF8", "1");
        let out = process::run(cmd, Duration::from_secs(60))?;
        if out.status.success() {
            Ok(())
        } else {
            Err(format!(
                "WSL could not be restarted. {}",
                text::decode_line(&out.stdout)
            ))
        }
    })
    .await
}

#[tauri::command]
async fn docker_contexts() -> Result<Option<Vec<docker::DockerContext>>> {
    blocking(docker::list).await
}

#[tauri::command]
async fn create_docker_context(
    name: String,
    host: String,
    description: String,
    activate: bool,
) -> Result<()> {
    blocking(move || docker::create(&name, &host, &description, activate)).await
}

#[tauri::command]
async fn use_docker_context(name: String) -> Result<()> {
    blocking(move || docker::activate(&name)).await
}

#[tauri::command]
async fn remove_docker_context(name: String) -> Result<()> {
    blocking(move || docker::remove(&name)).await
}

#[tauri::command]
async fn agents_overview(app: AppHandle) -> Result<agents::Agents> {
    blocking(move || agents::overview(&files::home()?, &engine_root(&app)?)).await
}

#[tauri::command]
async fn save_agents_file(
    app: AppHandle,
    content: String,
    expected: String,
) -> Result<agents::Agents> {
    blocking(move || {
        let home = files::home()?;
        files::save_user_file(
            &agents::path(&home),
            &content,
            &expected,
            &files::data_dir()?.join("backups"),
        )?;
        agents::overview(&home, &engine_root(&app)?)
    })
    .await
}

// --- The user's own model ------------------------------------------------------------------

/// Apart from settings.json, which is written as a whole when the script folder changes.
fn connection_file(app: &AppHandle) -> Result<PathBuf> {
    state_file(app, "assistant.json")
}

/// Checks what was typed. The user agrees to a new address in a native dialog, which the page cannot answer.
async fn agreed(
    app: &AppHandle,
    state: &State<'_, App>,
    address: &str,
    key: &str,
) -> Result<Checked> {
    let (checked, new) = state
        .assistant
        .check(&connection_file(app)?, address, key)
        .await?;
    if new {
        let host = assistant::host(&checked.url);
        // A key does not go over http, so the user is not told that it would.
        let (what, warning) = if checked.place == Place::Network {
            ("your descriptions and the list of tools", " This address uses http, so others on the network could read and change what is sent.")
        } else {
            (
                "your descriptions, the list of tools and your key, if you entered one,",
                "",
            )
        };
        let text = format!("WackOps will send {what} to:\n\n{host}\n\nOnly continue if you trust this service.{warning}");
        let app = app.clone();
        let yes = blocking(move || {
            Ok(app
                .dialog()
                .message(text)
                .title("Use this AI service?")
                .kind(MessageDialogKind::Warning)
                .buttons(MessageDialogButtons::OkCancelCustom(
                    "Use it".into(),
                    "Cancel".into(),
                ))
                .blocking_show())
        })
        .await?;
        if !yes {
            return Err("Nothing was sent.".into());
        }
        state.assistant.agree(&checked);
    }
    Ok(checked)
}

#[tauri::command]
async fn assistant_status(app: AppHandle) -> Result<Option<assistant::Status>> {
    blocking(move || Ok(assistant::status(&connection_file(&app)?))).await
}

#[tauri::command]
async fn assistant_find_local(
    state: State<'_, App>,
    request: u64,
) -> Result<Vec<assistant::LocalServer>> {
    state.assistant.find_local(request).await
}

#[tauri::command]
async fn assistant_models(
    app: AppHandle,
    state: State<'_, App>,
    request: u64,
    address: String,
    key: String,
) -> Result<Vec<String>> {
    let checked = agreed(&app, &state, &address, &key).await?;
    let file = connection_file(&app)?;
    state.assistant.models(request, &file, &checked, &key).await
}

#[tauri::command]
async fn assistant_prepare(
    app: AppHandle,
    state: State<'_, App>,
    request: u64,
    address: String,
    key: String,
    model: String,
) -> Result<()> {
    Assistant::check_model(&model)?;
    let checked = agreed(&app, &state, &address, &key).await?;
    let file = connection_file(&app)?;
    state
        .assistant
        .prepare(request, &file, &checked, &key, &model)
}

#[tauri::command]
async fn assistant_ask(
    app: AppHandle,
    state: State<'_, App>,
    request: u64,
    question: Question,
    testing: bool,
) -> Result<Reply> {
    let file = connection_file(&app)?;
    state
        .assistant
        .ask(request, &file, &question, testing)
        .await
}

#[tauri::command]
fn assistant_cancel(state: State<App>, request: u64) {
    state.assistant.cancel(request);
}

#[tauri::command]
async fn assistant_save(app: AppHandle, size: Size) -> Result<assistant::Status> {
    blocking(move || {
        let file = connection_file(&app)?;
        app.state::<App>().assistant.save(&file, size)
    })
    .await
}

#[tauri::command]
async fn assistant_forget(app: AppHandle) -> Result<()> {
    blocking(move || {
        let file = connection_file(&app)?;
        app.state::<App>().assistant.forget(&file)
    })
    .await
}

// --- Window --------------------------------------------------------------------------------

/// A native dialog, so that it works even if the page does not respond.
fn confirm_close(app: &AppHandle) {
    let handle = app.clone();
    app.dialog()
        .message("Setup is still running. Closing stops it. Tools that are already installed stay installed. An installer that is already open may still finish.")
        .title("Stop setup and close?")
        .kind(MessageDialogKind::Warning)
        .buttons(MessageDialogButtons::OkCancelCustom("Stop and close".into(), "Keep running".into()))
        .show(move |close| {
            if close {
                std::thread::spawn(move || {
                    let runner = handle.state::<App>().runner.clone();
                    runner.stop();
                    runner.wait_idle(Duration::from_secs(5));
                    handle.exit(0);
                });
            }
        });
}

#[cfg_attr(mobile, tauri::mobile_entry_point)]
pub fn run() {
    let resume = Resume::from_args(std::env::args());
    let handover_stuck = resume.wait_for.is_some_and(|pid| !elevate::wait_for(pid));
    let mut builder = tauri::Builder::default();
    // The elevated copy replaces the one that started it. If that one is still closing, it must not make
    // this one give way. Runs are guarded separately, because this plugin only sees the same rights and user.
    if !handover_stuck {
        builder = builder.plugin(tauri_plugin_single_instance::init(|app, _, _| {
            if let Some(window) = app.get_webview_window("main") {
                let _ = window.unminimize();
                let _ = window.show();
                let _ = window.set_focus();
            }
        }));
    }
    builder
        .plugin(tauri_plugin_dialog::init())
        .plugin(tauri_plugin_opener::init())
        .manage(App {
            runner: Runner::default(),
            resume: Mutex::new(resume),
            assistant: Assistant::default(),
        })
        .on_window_event(|window, event| {
            if let WindowEvent::CloseRequested { api, .. } = event {
                let app = window.app_handle();
                if app.state::<App>().runner.is_active() {
                    api.prevent_close();
                    confirm_close(app);
                }
            }
        })
        .invoke_handler(tauri::generate_handler![
            startup,
            save_draft,
            restart_as_admin,
            load_catalog,
            choose_script_folder,
            use_built_in_scripts,
            audit_system,
            start_run,
            follow_run,
            answer_prompt,
            stop_run,
            open_run_file,
            import_setup,
            export_setup,
            pick_path,
            open_terminal,
            ssh_keys,
            read_wslconfig,
            save_wslconfig,
            restart_wsl,
            docker_contexts,
            create_docker_context,
            use_docker_context,
            remove_docker_context,
            agents_overview,
            save_agents_file,
            assistant_status,
            assistant_find_local,
            assistant_models,
            assistant_prepare,
            assistant_ask,
            assistant_cancel,
            assistant_save,
            assistant_forget,
        ])
        .run(tauri::generate_context!())
        .expect("error while running WackOps");
}
