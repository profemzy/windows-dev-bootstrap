use std::fs;
use std::path::PathBuf;
use std::process::Command;

use tauri::AppHandle;

use crate::models::{
    AgentsOverview, CommandResult, DockerContextInfo, SkillInfo, WslConfigPayload,
};
use crate::system::{configure_hidden_command, resolve_bootstrap_root};
#[cfg(target_os = "windows")]
use crate::system::resolve_powershell;

fn user_home() -> Result<PathBuf, String> {
    dirs::home_dir().ok_or_else(|| "Could not resolve user home directory.".to_string())
}

pub fn read_wsl_config_file() -> Result<WslConfigPayload, String> {
    let path = user_home()?.join(".wslconfig");
    let exists = path.is_file();
    let content = if exists {
        fs::read_to_string(&path).map_err(|e| format!("Failed reading .wslconfig: {e}"))?
    } else {
        "[wsl2]\nnetworkingMode=mirrored\ndnsTunneling=true\nautoProxy=true\n\n[experimental]\nautoMemoryReclaim=gradual\n"
            .to_string()
    };

    Ok(WslConfigPayload {
        path: path.to_string_lossy().to_string(),
        exists,
        content,
    })
}

pub fn write_wsl_config_file(content: &str) -> Result<WslConfigPayload, String> {
    let path = user_home()?.join(".wslconfig");
    if path.is_file() {
        let backup = user_home()?.join(".wslconfig.bak");
        if !backup.exists() {
            let _ = fs::copy(&path, &backup);
        }
    }
    fs::write(&path, content.as_bytes())
        .map_err(|e| format!("Failed writing .wslconfig: {e}"))?;

    Ok(WslConfigPayload {
        path: path.to_string_lossy().to_string(),
        exists: true,
        content: content.to_string(),
    })
}

fn validate_context_name(name: &str) -> Result<(), String> {
    if name.is_empty()
        || name.len() > 64
        || !name
            .chars()
            .all(|c| c.is_ascii_alphanumeric() || matches!(c, '-' | '_' | '.'))
    {
        return Err("Context name may only contain letters, digits, '.', '-', and '_'.".to_string());
    }
    Ok(())
}

fn validate_ssh_host(host: &str) -> Result<String, String> {
    let trimmed = host.trim();
    if trimmed.is_empty() || trimmed.contains(char::is_whitespace) {
        return Err("SSH endpoint cannot be empty or contain whitespace.".to_string());
    }
    if trimmed.starts_with("ssh://") {
        Ok(trimmed.to_string())
    } else {
        Ok(format!("ssh://{trimmed}"))
    }
}

pub fn list_docker_contexts() -> Result<Vec<DockerContextInfo>, String> {
    let mut cmd = Command::new("docker");
    cmd.args(["context", "ls", "--format", "{{json .}}"]);
    configure_hidden_command(&mut cmd);

    let output = match cmd.output() {
        Ok(out) => out,
        Err(_) => return Ok(Vec::new()),
    };

    if !output.status.success() {
        return Ok(Vec::new());
    }

    let stdout = String::from_utf8_lossy(&output.stdout);
    let mut contexts = Vec::new();
    for line in stdout.lines() {
        let trimmed = line.trim();
        if trimmed.is_empty() {
            continue;
        }
        if let Ok(v) = serde_json::from_str::<serde_json::Value>(trimmed) {
            contexts.push(DockerContextInfo {
                name: v["Name"].as_str().unwrap_or_default().to_string(),
                description: v["Description"].as_str().unwrap_or_default().to_string(),
                endpoint: v["DockerEndpoint"].as_str().unwrap_or_default().to_string(),
                current: v["Current"].as_bool().unwrap_or(false),
            });
        }
    }
    Ok(contexts)
}

pub fn create_docker_context(
    name: &str,
    ssh_target: &str,
    description: Option<&str>,
    set_active: bool,
) -> Result<CommandResult, String> {
    validate_context_name(name)?;
    let endpoint = validate_ssh_host(ssh_target)?;

    let mut args = vec![
        "context".to_string(),
        "create".to_string(),
        name.to_string(),
        "--docker".to_string(),
        format!("host={endpoint}"),
    ];
    if let Some(desc) = description {
        let d = desc.trim();
        if !d.is_empty() {
            args.push("--description".to_string());
            args.push(d.to_string());
        }
    }

    let mut cmd = Command::new("docker");
    cmd.args(&args);
    configure_hidden_command(&mut cmd);
    let output = cmd
        .output()
        .map_err(|e| format!("Failed invoking docker CLI: {e}"))?;

    let mut combined_stdout = String::from_utf8_lossy(&output.stdout).to_string();
    let mut combined_stderr = String::from_utf8_lossy(&output.stderr).to_string();
    let mut ok = output.status.success();
    let mut code = output.status.code().unwrap_or(-1);

    if ok && set_active {
        let mut use_cmd = Command::new("docker");
        use_cmd.args(["context", "use", name]);
        configure_hidden_command(&mut use_cmd);
        if let Ok(use_out) = use_cmd.output() {
            combined_stdout.push_str(&String::from_utf8_lossy(&use_out.stdout));
            combined_stderr.push_str(&String::from_utf8_lossy(&use_out.stderr));
            ok = use_out.status.success();
            code = use_out.status.code().unwrap_or(code);
        }
    }

    Ok(CommandResult {
        ok,
        stdout: combined_stdout.trim().to_string(),
        stderr: combined_stderr.trim().to_string(),
        exit_code: code,
    })
}

pub fn use_docker_context(name: &str) -> Result<CommandResult, String> {
    validate_context_name(name)?;
    let mut cmd = Command::new("docker");
    cmd.args(["context", "use", name]);
    configure_hidden_command(&mut cmd);
    let output = cmd
        .output()
        .map_err(|e| format!("Failed invoking docker CLI: {e}"))?;
    Ok(CommandResult {
        ok: output.status.success(),
        stdout: String::from_utf8_lossy(&output.stdout).trim().to_string(),
        stderr: String::from_utf8_lossy(&output.stderr).trim().to_string(),
        exit_code: output.status.code().unwrap_or(-1),
    })
}

pub fn remove_docker_context(name: &str) -> Result<CommandResult, String> {
    validate_context_name(name)?;
    if name == "default" {
        return Err("Cannot remove the built-in 'default' Docker context.".to_string());
    }
    let mut cmd = Command::new("docker");
    cmd.args(["context", "rm", name]);
    configure_hidden_command(&mut cmd);
    let output = cmd
        .output()
        .map_err(|e| format!("Failed invoking docker CLI: {e}"))?;
    Ok(CommandResult {
        ok: output.status.success(),
        stdout: String::from_utf8_lossy(&output.stdout).trim().to_string(),
        stderr: String::from_utf8_lossy(&output.stderr).trim().to_string(),
        exit_code: output.status.code().unwrap_or(-1),
    })
}

pub fn get_agents_overview() -> Result<AgentsOverview, String> {
    let home = user_home()?;
    let agents_md = home.join("AGENTS.md");
    let agents_md_exists = agents_md.is_file();
    let agents_md_content = if agents_md_exists {
        fs::read_to_string(&agents_md).unwrap_or_default()
    } else {
        "# Global Agent Instructions\n\nSingle source of truth loaded by Claude Code, Antigravity (agy), and OpenCode.\n\n## Workstation Conventions\n- Native Windows 11 Pro with ReFS Dev Drive (`D:\\Projects`)\n- Prefer native Windows CLIs; use WSL 2 (`Ubuntu-26.04`) for `ansible` and `rsync`\n- Never commit secrets, API tokens, or `~/.claude/settings.json`\n".to_string()
    };

    let claude_md = home.join(".claude").join("CLAUDE.md");
    let claude_wrapper_ok = fs::read_to_string(&claude_md)
        .map(|s| s.contains("@~/AGENTS.md"))
        .unwrap_or(false);

    let gemini_md = home.join(".gemini").join("AGENTS.md");
    let gemini_wrapper_ok = fs::read_to_string(&gemini_md)
        .map(|s| s.contains("~/AGENTS.md"))
        .unwrap_or(false);

    let opencode_json = home.join(".config").join("opencode").join("opencode.json");
    let opencode_wrapper_ok = fs::read_to_string(&opencode_json)
        .map(|s| s.contains("~/AGENTS.md"))
        .unwrap_or(false);

    let claude_settings_exists = home.join(".claude").join("settings.json").is_file();
    let claude_example_exists = home.join(".claude").join("settings.example.json").is_file();

    let skills_dir = home.join(".agents").join("skills");
    let claude_skills_dir = home.join(".claude").join("skills");
    let mut skills = Vec::new();

    if let Ok(entries) = fs::read_dir(&skills_dir) {
        for entry in entries.flatten() {
            let path = entry.path();
            if !path.is_dir() {
                continue;
            }
            let name = entry.file_name().to_string_lossy().to_string();
            let has_skill_md = path.join("SKILL.md").is_file();
            let claude_link = claude_skills_dir.join(&name);
            let linked_in_claude = claude_link.exists();
            let claude_link_valid = claude_link.join("SKILL.md").is_file();
            skills.push(SkillInfo {
                name,
                path: path.to_string_lossy().to_string(),
                has_skill_md,
                linked_in_claude,
                claude_link_valid,
            });
        }
        skills.sort_by(|a, b| a.name.cmp(&b.name));
    }

    Ok(AgentsOverview {
        agents_md_path: agents_md.to_string_lossy().to_string(),
        agents_md_exists,
        agents_md_content,
        claude_wrapper_ok,
        gemini_wrapper_ok,
        opencode_wrapper_ok,
        claude_settings_exists,
        claude_example_exists,
        skills_dir: skills_dir.to_string_lossy().to_string(),
        skills,
    })
}

pub fn save_agents_md(content: &str) -> Result<AgentsOverview, String> {
    let home = user_home()?;
    let agents_md = home.join("AGENTS.md");
    fs::write(&agents_md, content.as_bytes())
        .map_err(|e| format!("Failed saving AGENTS.md: {e}"))?;
    get_agents_overview()
}

pub fn create_claude_settings_from_template(app: &AppHandle) -> Result<String, String> {
    let home = user_home()?;
    let claude_dir = home.join(".claude");
    fs::create_dir_all(&claude_dir)
        .map_err(|e| format!("Failed creating .claude directory: {e}"))?;
    let target = claude_dir.join("settings.json");
    if target.is_file() {
        return Err(format!("{} already exists; leaving untouched.", target.display()));
    }

    let existing_example = claude_dir.join("settings.example.json");
    let source = if existing_example.is_file() {
        existing_example
    } else if let Some(root) = resolve_bootstrap_root(app, None) {
        root.join("config")
            .join("agents")
            .join("claude-settings.example.json")
    } else {
        return Err("Could not locate claude-settings.example.json template.".to_string());
    };

    fs::copy(&source, &target)
        .map_err(|e| format!("Failed copying template to settings.json: {e}"))?;
    Ok(target.to_string_lossy().to_string())
}

/// Launch an interactive Windows Terminal (or PowerShell) window for OAuth / TTY setup tasks.
pub fn launch_interactive_terminal(command_text: &str) -> Result<(), String> {
    #[cfg(target_os = "windows")]
    {
        let ps = resolve_powershell().unwrap_or_else(|| "powershell.exe".to_string());
        // Prefer Windows Terminal if available
        let wt_attempt = Command::new("wt.exe")
            .args([&ps, "-NoExit", "-Command", command_text])
            .spawn();
        if wt_attempt.is_ok() {
            return Ok(());
        }
        Command::new(&ps)
            .args(["-NoExit", "-Command", command_text])
            .spawn()
            .map_err(|e| format!("Failed opening interactive PowerShell terminal: {e}"))?;
        Ok(())
    }
    #[cfg(not(target_os = "windows"))]
    {
        let _ = command_text;
        Err("Interactive Windows Terminal launch is available on Windows 11.".to_string())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn validates_docker_context_names() {
        assert!(validate_context_name("homelab").is_ok());
        assert!(validate_context_name("prod_eu-01.lan").is_ok());
        assert!(validate_context_name("").is_err());
        assert!(validate_context_name("bad name").is_err());
        assert!(validate_context_name("bad;rm").is_err());
    }

    #[test]
    fn normalizes_and_validates_ssh_endpoints() {
        assert_eq!(
            validate_ssh_host("ops@homelab.lan").unwrap(),
            "ssh://ops@homelab.lan"
        );
        assert_eq!(
            validate_ssh_host("ssh://ops@192.168.1.50").unwrap(),
            "ssh://ops@192.168.1.50"
        );
        assert!(validate_ssh_host("ops@host --evil").is_err());
        assert!(validate_ssh_host("   ").is_err());
    }
}

