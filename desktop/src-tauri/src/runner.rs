use std::process::Stdio;
use std::sync::Arc;
use std::time::Instant;

use chrono::Utc;
use tauri::{AppHandle, Emitter};
use tokio::io::{AsyncBufReadExt, AsyncWriteExt, BufReader};
use tokio::process::{ChildStdin, Command};
use tokio::sync::Mutex;

use crate::models::{
    BootstrapRunConfig, LogEvent, PromptEvent, RunFinishedEvent, StepEvent,
};
use crate::system::{resolve_bootstrap_root, resolve_powershell, validate_drive_letter};

#[cfg(target_os = "windows")]
use crate::system::CREATE_NO_WINDOW;

pub struct ActiveRun {
    pub pid: Option<u32>,
    pub stdin: Option<ChildStdin>,
    pub cancelled: bool,
}

#[derive(Default)]
pub struct RunnerState {
    pub active: Arc<Mutex<Option<ActiveRun>>>,
}

fn classify_log_level(line: &str) -> &'static str {
    let trimmed = line.trim_start();
    if trimmed.starts_with("[ERROR]") {
        "error"
    } else if trimmed.starts_with("[WARN]") {
        "warn"
    } else if trimmed.starts_with("[OK]") {
        "success"
    } else if trimmed.starts_with("[DRY-RUN]") {
        "dryrun"
    } else if trimmed.starts_with("[INFO]") {
        "info"
    } else {
        "plain"
    }
}

fn emit_log(app: &AppHandle, level: &str, line: String, step_id: Option<String>) {
    let _ = app.emit(
        "bootstrap:log",
        LogEvent {
            timestamp: Utc::now().format("%H:%M:%S").to_string(),
            level: level.to_string(),
            line,
            step_id,
        },
    );
}

pub async fn start_bootstrap_run(
    app: AppHandle,
    state: Arc<Mutex<Option<ActiveRun>>>,
    config: BootstrapRunConfig,
) -> Result<(), String> {
    {
        let guard = state.lock().await;
        if guard.is_some() {
            return Err("A bootstrap run is already in progress.".to_string());
        }
    }

    let drive_letter = validate_drive_letter(&config.dev_drive)?;
    let ps_bin = resolve_powershell()
        .ok_or_else(|| "PowerShell (pwsh.exe or powershell.exe) was not found on PATH.".to_string())?;
    let bootstrap_root = resolve_bootstrap_root(&app, config.script_root_override.as_deref())
        .ok_or_else(|| {
            "Could not locate Install-All.ps1. Set the Bootstrap Script Root in Settings.".to_string()
        })?;

    let install_script = bootstrap_root.join("Install-All.ps1");

    let mut args: Vec<String> = vec![
        "-NoProfile".to_string(),
        "-ExecutionPolicy".to_string(),
        "Bypass".to_string(),
        "-File".to_string(),
        install_script.to_string_lossy().to_string(),
        "-Profile".to_string(),
        config.profile.clone(),
        "-DevDrive".to_string(),
        drive_letter,
        "-WslVersion".to_string(),
        config.wsl_version.to_string(),
    ];

    if !config.distro_name.trim().is_empty() {
        args.push("-DistroName".to_string());
        args.push(config.distro_name.trim().to_string());
    }
    if !config.node_version.trim().is_empty() {
        args.push("-NodeVersion".to_string());
        args.push(config.node_version.trim().to_string());
    }
    if !config.python_version.trim().is_empty() {
        args.push("-PythonVersion".to_string());
        args.push(config.python_version.trim().to_string());
    }
    if !config.bundle_path.trim().is_empty() {
        args.push("-BundlePath".to_string());
        args.push(config.bundle_path.trim().to_string());
    }
    if !config.components.is_empty() {
        args.push("-Components".to_string());
        args.push(config.components.join(","));
    }
    if !config.skip.is_empty() {
        args.push("-Skip".to_string());
        args.push(config.skip.join(","));
    }
    if config.skip_vc_build_tools {
        args.push("-SkipVcBuildTools".to_string());
    }
    if config.dry_run {
        args.push("-DryRun".to_string());
    }
    if config.non_interactive {
        args.push("-NonInteractive".to_string());
    }

    let mut cmd = Command::new(&ps_bin);
    cmd.args(&args)
        .current_dir(&bootstrap_root)
        .env("WINDEV_GUI_MODE", "1")
        .env("NO_COLOR", "1")
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped());

    #[cfg(target_os = "windows")]
    {
        cmd.creation_flags(CREATE_NO_WINDOW);
    }

    let mut child = cmd
        .spawn()
        .map_err(|e| format!("Failed to start bootstrap process: {e}"))?;

    let pid = child.id();
    let stdin = child.stdin.take();
    let stdout = child
        .stdout
        .take()
        .ok_or_else(|| "Failed to attach stdout pipe.".to_string())?;
    let stderr = child
        .stderr
        .take()
        .ok_or_else(|| "Failed to attach stderr pipe.".to_string())?;

    {
        let mut guard = state.lock().await;
        *guard = Some(ActiveRun {
            pid,
            stdin,
            cancelled: false,
        });
    }

    let started = Instant::now();
    let dry_run = config.dry_run;
    let current_step: Arc<Mutex<Option<String>>> = Arc::new(Mutex::new(None));

    // Spawn stdout reader
    let app_out = app.clone();
    let step_out = current_step.clone();
    let stdout_task = tokio::spawn(async move {
        let mut lines = BufReader::new(stdout).lines();
        while let Ok(Some(line)) = lines.next_line().await {
            if let Some(json_str) = line.strip_prefix("@@WINDEV_STEP_START@@") {
                if let Ok(v) = serde_json::from_str::<serde_json::Value>(json_str) {
                    let id = v["id"].as_str().unwrap_or_default().to_string();
                    let name = v["name"].as_str().unwrap_or_default().to_string();
                    let is_dry = v["dryRun"].as_bool().unwrap_or(dry_run);
                    *step_out.lock().await = Some(id.clone());
                    let _ = app_out.emit(
                        "bootstrap:step",
                        StepEvent {
                            step_id: id,
                            name,
                            status: "running".to_string(),
                            message: None,
                            dry_run: is_dry,
                        },
                    );
                }
                continue;
            }
            if let Some(json_str) = line.strip_prefix("@@WINDEV_STEP_DONE@@") {
                if let Ok(v) = serde_json::from_str::<serde_json::Value>(json_str) {
                    let id = v["id"].as_str().unwrap_or_default().to_string();
                    let name = v["name"].as_str().unwrap_or_default().to_string();
                    let is_dry = v["dryRun"].as_bool().unwrap_or(dry_run);
                    let _ = app_out.emit(
                        "bootstrap:step",
                        StepEvent {
                            step_id: id,
                            name,
                            status: "done".to_string(),
                            message: None,
                            dry_run: is_dry,
                        },
                    );
                }
                continue;
            }
            if let Some(json_str) = line.strip_prefix("@@WINDEV_STEP_SKIP@@") {
                if let Ok(v) = serde_json::from_str::<serde_json::Value>(json_str) {
                    let id = v["id"].as_str().unwrap_or_default().to_string();
                    let name = v["name"].as_str().unwrap_or_default().to_string();
                    let reason = v["reason"].as_str().map(|s| s.to_string());
                    let _ = app_out.emit(
                        "bootstrap:step",
                        StepEvent {
                            step_id: id,
                            name,
                            status: "skipped".to_string(),
                            message: reason,
                            dry_run,
                        },
                    );
                }
                continue;
            }
            if let Some(json_str) = line.strip_prefix("@@WINDEV_STEP_FAIL@@") {
                if let Ok(v) = serde_json::from_str::<serde_json::Value>(json_str) {
                    let id = v["id"].as_str().unwrap_or_default().to_string();
                    let name = v["name"].as_str().unwrap_or_default().to_string();
                    let error = v["error"].as_str().map(|s| s.to_string());
                    let _ = app_out.emit(
                        "bootstrap:step",
                        StepEvent {
                            step_id: id,
                            name,
                            status: "failed".to_string(),
                            message: error,
                            dry_run,
                        },
                    );
                }
                continue;
            }
            if let Some(json_str) = line.strip_prefix("@@WINDEV_PROMPT@@") {
                if let Ok(v) = serde_json::from_str::<serde_json::Value>(json_str) {
                    let prompt = v["prompt"].as_str().unwrap_or("Continue?").to_string();
                    let default_yes = v["defaultYes"].as_bool().unwrap_or(false);
                    let _ = app_out.emit("bootstrap:prompt", PromptEvent { prompt, default_yes });
                }
                continue;
            }

            let level = classify_log_level(&line);
            let step = step_out.lock().await.clone();
            emit_log(&app_out, level, line, step);
        }
    });

    // Spawn stderr reader
    let app_err = app.clone();
    let step_err = current_step.clone();
    let stderr_task = tokio::spawn(async move {
        let mut lines = BufReader::new(stderr).lines();
        while let Ok(Some(line)) = lines.next_line().await {
            if line.trim().is_empty() {
                continue;
            }
            let step = step_err.lock().await.clone();
            emit_log(&app_err, "error", line, step);
        }
    });

    // Wait for completion in background task so invoke returns immediately
    let app_wait = app.clone();
    let state_wait = state.clone();
    tokio::spawn(async move {
        let status = child.wait().await;
        let _ = stdout_task.await;
        let _ = stderr_task.await;

        let cancelled = {
            let mut guard = state_wait.lock().await;
            let was_cancelled = guard.as_ref().map(|r| r.cancelled).unwrap_or(false);
            *guard = None;
            was_cancelled
        };

        let exit_code = status.ok().and_then(|s| s.code()).unwrap_or(-1);
        let _ = app_wait.emit(
            "bootstrap:finished",
            RunFinishedEvent {
                success: !cancelled && exit_code == 0,
                exit_code,
                cancelled,
                dry_run,
                duration_ms: started.elapsed().as_millis(),
            },
        );
    });

    Ok(())
}

pub async fn respond_to_active_prompt(
    state: Arc<Mutex<Option<ActiveRun>>>,
    accepted: bool,
) -> Result<(), String> {
    let mut guard = state.lock().await;
    let active = guard
        .as_mut()
        .ok_or_else(|| "No bootstrap process is currently active.".to_string())?;
    let stdin = active
        .stdin
        .as_mut()
        .ok_or_else(|| "Bootstrap stdin pipe is closed.".to_string())?;
    let reply = if accepted { b"y\n" } else { b"n\n" };
    stdin
        .write_all(reply)
        .await
        .map_err(|e| format!("Failed writing response to PowerShell stdin: {e}"))?;
    stdin
        .flush()
        .await
        .map_err(|e| format!("Failed flushing PowerShell stdin: {e}"))?;
    Ok(())
}

pub async fn cancel_active_run(state: Arc<Mutex<Option<ActiveRun>>>) -> Result<(), String> {
    let pid = {
        let mut guard = state.lock().await;
        let active = guard
            .as_mut()
            .ok_or_else(|| "No active bootstrap run to cancel.".to_string())?;
        active.cancelled = true;
        active.pid
    };

    if let Some(pid) = pid {
        #[cfg(target_os = "windows")]
        {
            let mut kill_cmd = std::process::Command::new("taskkill");
            kill_cmd.args(["/F", "/T", "/PID", &pid.to_string()]);
            crate::system::configure_hidden_command(&mut kill_cmd);
            let _ = kill_cmd.status();
        }
        #[cfg(not(target_os = "windows"))]
        {
            let _ = std::process::Command::new("kill")
                .args(["-TERM", &pid.to_string()])
                .status();
        }
    }

    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn classifies_powershell_log_prefixes() {
        assert_eq!(classify_log_level("[OK]      Installed Zed"), "success");
        assert_eq!(classify_log_level("[INFO]    Checking winget"), "info");
        assert_eq!(classify_log_level("[WARN]    Reboot required"), "warn");
        assert_eq!(classify_log_level("[ERROR]   Failed"), "error");
        assert_eq!(classify_log_level("[DRY-RUN] Would create D:\\Cache"), "dryrun");
        assert_eq!(classify_log_level("Plain line"), "plain");
    }
}

