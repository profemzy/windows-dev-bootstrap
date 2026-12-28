mod models;
mod post_install;
mod runner;
mod system;

use std::path::Path;
use tauri::{AppHandle, Manager, State};

use models::{
    AgentsOverview, BootstrapRunConfig, CommandResult, DockerContextInfo, SystemAudit,
    WslConfigPayload,
};
use runner::RunnerState;

#[tauri::command]
async fn audit_system(
    app: AppHandle,
    script_root_override: Option<String>,
) -> Result<SystemAudit, String> {
    tokio::task::spawn_blocking(move || {
        system::audit_system_native(&app, script_root_override.as_deref())
    })
    .await
    .map_err(|e| format!("System audit task panicked: {e}"))?
}

#[tauri::command]
fn validate_bootstrap_root(path: String) -> bool {
    system::path_is_valid_bootstrap_root(Path::new(&path))
}

#[tauri::command]
fn relaunch_as_admin(app: AppHandle) -> Result<(), String> {
    system::relaunch_as_admin(&app)
}

#[tauri::command]
async fn start_bootstrap(
    app: AppHandle,
    state: State<'_, RunnerState>,
    config: BootstrapRunConfig,
) -> Result<(), String> {
    runner::start_bootstrap_run(app, state.active.clone(), config).await
}

#[tauri::command]
async fn respond_to_prompt(
    state: State<'_, RunnerState>,
    accepted: bool,
) -> Result<(), String> {
    runner::respond_to_active_prompt(state.active.clone(), accepted).await
}

#[tauri::command]
async fn cancel_bootstrap(state: State<'_, RunnerState>) -> Result<(), String> {
    runner::cancel_active_run(state.active.clone()).await
}

#[tauri::command]
fn read_wsl_config() -> Result<WslConfigPayload, String> {
    post_install::read_wsl_config_file()
}

#[tauri::command]
fn write_wsl_config(content: String) -> Result<WslConfigPayload, String> {
    post_install::write_wsl_config_file(&content)
}

#[tauri::command]
async fn list_docker_contexts() -> Result<Vec<DockerContextInfo>, String> {
    tokio::task::spawn_blocking(post_install::list_docker_contexts)
        .await
        .map_err(|e| format!("Docker context listing task failed: {e}"))?
}

#[tauri::command]
async fn create_docker_context(
    name: String,
    ssh_target: String,
    description: Option<String>,
    set_active: bool,
) -> Result<CommandResult, String> {
    tokio::task::spawn_blocking(move || {
        post_install::create_docker_context(&name, &ssh_target, description.as_deref(), set_active)
    })
    .await
    .map_err(|e| format!("Docker context creation failed: {e}"))?
}

#[tauri::command]
async fn use_docker_context(name: String) -> Result<CommandResult, String> {
    tokio::task::spawn_blocking(move || post_install::use_docker_context(&name))
        .await
        .map_err(|e| format!("Docker context switch failed: {e}"))?
}

#[tauri::command]
async fn remove_docker_context(name: String) -> Result<CommandResult, String> {
    tokio::task::spawn_blocking(move || post_install::remove_docker_context(&name))
        .await
        .map_err(|e| format!("Docker context removal failed: {e}"))?
}

#[tauri::command]
fn get_agents_overview() -> Result<AgentsOverview, String> {
    post_install::get_agents_overview()
}

#[tauri::command]
fn save_agents_md(content: String) -> Result<AgentsOverview, String> {
    post_install::save_agents_md(&content)
}

#[tauri::command]
fn create_claude_settings_from_template(app: AppHandle) -> Result<String, String> {
    post_install::create_claude_settings_from_template(&app)
}

#[tauri::command]
fn launch_interactive_terminal(command_text: String) -> Result<(), String> {
    post_install::launch_interactive_terminal(&command_text)
}

#[cfg_attr(mobile, tauri::mobile_entry_point)]
pub fn run() {
    tauri::Builder::default()
        .plugin(tauri_plugin_dialog::init())
        .plugin(tauri_plugin_opener::init())
        .manage(RunnerState::default())
        .setup(|app| {
            #[cfg(target_os = "windows")]
            if let Some(window) = app.get_webview_window("main") {
                use tauri::window::{Effect, EffectsBuilder};
                let _ = window.set_effects(
                    EffectsBuilder::new()
                        .effects([Effect::Mica])
                        .build(),
                );
            }
            let _ = app.get_webview_window("main");
            Ok(())
        })
        .invoke_handler(tauri::generate_handler![
            audit_system,
            validate_bootstrap_root,
            relaunch_as_admin,
            start_bootstrap,
            respond_to_prompt,
            cancel_bootstrap,
            read_wsl_config,
            write_wsl_config,
            list_docker_contexts,
            create_docker_context,
            use_docker_context,
            remove_docker_context,
            get_agents_overview,
            save_agents_md,
            create_claude_settings_from_template,
            launch_interactive_terminal,
        ])
        .run(tauri::generate_context!())
        .expect("error while running WinDev Bootstrap desktop application");
}
