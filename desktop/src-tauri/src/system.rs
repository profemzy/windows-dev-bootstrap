use std::path::{Path, PathBuf};
use std::process::Command;

use chrono::Utc;
use tauri::{AppHandle, Manager};

use crate::models::{DriveInfo, SystemAudit, ToolStatus, WslDistroInfo};

#[cfg(target_os = "windows")]
use std::os::windows::process::CommandExt;

#[cfg(target_os = "windows")]
pub const CREATE_NO_WINDOW: u32 = 0x0800_0000;

pub fn configure_hidden_command(cmd: &mut Command) {
    #[cfg(target_os = "windows")]
    {
        cmd.creation_flags(CREATE_NO_WINDOW);
    }
    #[cfg(not(target_os = "windows"))]
    {
        let _ = cmd;
    }
}

pub fn resolve_powershell() -> Option<String> {
    #[cfg(target_os = "windows")]
    let candidates = ["pwsh.exe", "powershell.exe"];
    #[cfg(not(target_os = "windows"))]
    let candidates = ["pwsh"];

    for bin in candidates {
        let mut cmd = Command::new(bin);
        cmd.args(["-NoProfile", "-Command", "$PSVersionTable.PSVersion.ToString()"]);
        configure_hidden_command(&mut cmd);
        if let Ok(output) = cmd.output() {
            if output.status.success() {
                return Some(bin.to_string());
            }
        }
    }
    None
}

pub fn resolve_bootstrap_root(app: &AppHandle, override_path: Option<&str>) -> Option<PathBuf> {
    if let Some(raw) = override_path {
        let trimmed = raw.trim();
        if !trimmed.is_empty() {
            let candidate = PathBuf::from(trimmed);
            if candidate.join("Install-All.ps1").is_file() {
                return Some(candidate);
            }
        }
    }

    // 1. Tauri bundled resource directory (production Windows install)
    if let Ok(resource_dir) = app.path().resource_dir() {
        let bundled = resource_dir.join("resources").join("bootstrap");
        if bundled.join("Install-All.ps1").is_file() {
            return Some(bundled);
        }
        let direct = resource_dir.join("bootstrap");
        if direct.join("Install-All.ps1").is_file() {
            return Some(direct);
        }
    }

    // 2. Development workspace relative to current working directory or executable
    let mut search_roots: Vec<PathBuf> = Vec::new();
    if let Ok(cwd) = std::env::current_dir() {
        search_roots.push(cwd.clone());
        if let Some(p1) = cwd.parent() {
            search_roots.push(p1.to_path_buf());
            if let Some(p2) = p1.parent() {
                search_roots.push(p2.to_path_buf());
            }
        }
    }
    if let Ok(exe) = std::env::current_exe() {
        for ancestor in exe.ancestors().take(6) {
            search_roots.push(ancestor.to_path_buf());
        }
    }

    for dir in search_roots {
        if dir.join("Install-All.ps1").is_file() {
            return Some(dir);
        }
    }

    None
}

pub fn validate_drive_letter(raw: &str) -> Result<String, String> {
    let clean = raw.trim().trim_end_matches('\\').trim_end_matches(':');
    let bytes = clean.as_bytes();
    if bytes.len() == 1 && bytes[0].is_ascii_alphabetic() {
        Ok(clean.to_ascii_uppercase())
    } else {
        Err(format!(
            "Invalid drive letter '{raw}'. Expected a single letter such as 'D'."
        ))
    }
}

/// Batched Windows 11 preflight inspection executed in a single PowerShell invocation.
#[cfg(target_os = "windows")]
pub fn audit_system_native(app: &AppHandle, override_root: Option<&str>) -> Result<SystemAudit, String> {
    let ps_bin = resolve_powershell()
        .ok_or_else(|| "Neither pwsh.exe nor powershell.exe was found on PATH.".to_string())?;

    let bootstrap_root = resolve_bootstrap_root(app, override_root)
        .map(|p| p.to_string_lossy().to_string());

    let probe_script = r#"
$ErrorActionPreference = 'SilentlyContinue'
[Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)

$identity  = [Security.Principal.WindowsIdentity]::GetCurrent()
$principal = New-Object Security.Principal.WindowsPrincipal($identity)
$isAdmin   = $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)

$os = Get-CimInstance Win32_OperatingSystem
$osName = if ($os) { $os.Caption.Trim() } else { 'Windows 11' }
$osVer  = if ($os) { "$($os.Version) (Build $($os.BuildNumber))" } else { [Environment]::OSVersion.VersionString }

$devModeVal = (Get-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\AppModelUnlock' -Name 'AllowDevelopmentWithoutDevLicense').AllowDevelopmentWithoutDevLicense
$longPathVal = (Get-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\FileSystem' -Name 'LongPathsEnabled').LongPathsEnabled
$sshSvc = Get-Service -Name 'ssh-agent'

$wingetCmd = Get-Command winget
$wingetVer = $null
if ($wingetCmd) {
    $wingetVer = (& winget --version 2>$null | Select-Object -First 1)
    if ($wingetVer) { $wingetVer = $wingetVer.Trim() }
}

$drives = @()
foreach ($vol in (Get-Volume | Where-Object { $_.DriveLetter -and $_.DriveType -eq 'Fixed' } | Sort-Object DriveLetter)) {
    $dl = [string]$vol.DriveLetter
    $isRefs = ($vol.FileSystem -eq 'ReFS')
    $isDev = $false
    $isTrusted = $false
    if (Get-Command fsutil) {
        $q = (& fsutil devdrv query "${dl}:" 2>&1 | Out-String)
        if ($q -match 'developer volume') { $isDev = $true }
        if ($q -match 'trusted' -and $q -notmatch 'not trusted|untrusted') { $isTrusted = $true }
    }
    $drives += [ordered]@{
        letter     = $dl
        label      = if ($vol.FileSystemLabel) { [string]$vol.FileSystemLabel } else { '' }
        fileSystem = if ($vol.FileSystem) { [string]$vol.FileSystem } else { 'Unknown' }
        sizeGb     = [math]::Round(($vol.Size / 1GB), 1)
        freeGb     = [math]::Round(($vol.SizeRemaining / 1GB), 1)
        isRefs     = $isRefs
        isDevDrive = $isDev
        isTrusted  = $isTrusted
    }
}

$wslCmd = Get-Command wsl
$wslDistros = @()
if ($wslCmd) {
    $rawWsl = (& wsl -l -v 2>$null)
    foreach ($line in $rawWsl) {
        $clean = ($line -replace "`0", '').Trim()
        if ([string]::IsNullOrWhiteSpace($clean) -or $clean -match '^NAME\s+STATE') { continue }
        $isDef = $clean.StartsWith('*')
        $cleanNoStar = $clean.TrimStart('*').Trim()
        if ($cleanNoStar -match '^(.+?)\s+(Running|Stopped|Installing|Uninstalling)\s+(\d+)$') {
            $wslDistros += [ordered]@{
                name      = $Matches[1].Trim()
                state     = $Matches[2].Trim()
                version   = [int]$Matches[3]
                isDefault = $isDef
            }
        }
    }
}

$toolDefs = @(
    @{ id = 'wt'; cmd = 'wt'; comp = 'windows' },
    @{ id = 'pwsh'; cmd = 'pwsh'; comp = 'windows' },
    @{ id = 'git'; cmd = 'git'; comp = 'windows' },
    @{ id = 'starship'; cmd = 'starship'; comp = 'shelltools' },
    @{ id = 'zoxide'; cmd = 'zoxide'; comp = 'shelltools' },
    @{ id = 'fzf'; cmd = 'fzf'; comp = 'shelltools' },
    @{ id = 'rg'; cmd = 'rg'; comp = 'shelltools' },
    @{ id = 'fd'; cmd = 'fd'; comp = 'shelltools' },
    @{ id = 'bat'; cmd = 'bat'; comp = 'shelltools' },
    @{ id = 'eza'; cmd = 'eza'; comp = 'shelltools' },
    @{ id = 'delta'; cmd = 'delta'; comp = 'shelltools' },
    @{ id = 'jq'; cmd = 'jq'; comp = 'shelltools' },
    @{ id = 'yq'; cmd = 'yq'; comp = 'shelltools' },
    @{ id = 'btm'; cmd = 'btm'; comp = 'shelltools' },
    @{ id = 'btop'; cmd = 'btop'; comp = 'shelltools' },
    @{ id = 'direnv'; cmd = 'direnv'; comp = 'shelltools' },
    @{ id = 'fastfetch'; cmd = 'fastfetch'; comp = 'shelltools' },
    @{ id = 'mise'; cmd = 'mise'; comp = 'runtimes' },
    @{ id = 'rustup'; cmd = 'rustup'; comp = 'runtimes' },
    @{ id = 'rustc'; cmd = 'rustc'; comp = 'runtimes' },
    @{ id = 'go'; cmd = 'go'; comp = 'runtimes' },
    @{ id = 'uv'; cmd = 'uv'; comp = 'runtimes' },
    @{ id = 'node'; cmd = 'node'; comp = 'runtimes' },
    @{ id = 'bun'; cmd = 'bun'; comp = 'runtimes' },
    @{ id = 'gh'; cmd = 'gh'; comp = 'git-clis' },
    @{ id = 'glab'; cmd = 'glab'; comp = 'git-clis' },
    @{ id = 'lazygit'; cmd = 'lazygit'; comp = 'git-clis' },
    @{ id = 'kubectl'; cmd = 'kubectl'; comp = 'devops' },
    @{ id = 'kubectx'; cmd = 'kubectx'; comp = 'devops' },
    @{ id = 'kubens'; cmd = 'kubens'; comp = 'devops' },
    @{ id = 'stern'; cmd = 'stern'; comp = 'devops' },
    @{ id = 'kubeseal'; cmd = 'kubeseal'; comp = 'devops' },
    @{ id = 'helm'; cmd = 'helm'; comp = 'devops' },
    @{ id = 'k9s'; cmd = 'k9s'; comp = 'devops' },
    @{ id = 'kustomize'; cmd = 'kustomize'; comp = 'devops' },
    @{ id = 'argocd'; cmd = 'argocd'; comp = 'devops' },
    @{ id = 'flux'; cmd = 'flux'; comp = 'devops' },
    @{ id = 'terraform'; cmd = 'terraform'; comp = 'devops' },
    @{ id = 'aws'; cmd = 'aws'; comp = 'devops' },
    @{ id = 'gcloud'; cmd = 'gcloud'; comp = 'devops' },
    @{ id = 'az'; cmd = 'az'; comp = 'devops' },
    @{ id = 'age'; cmd = 'age'; comp = 'devops' },
    @{ id = 'sops'; cmd = 'sops'; comp = 'devops' },
    @{ id = 'trivy'; cmd = 'trivy'; comp = 'devops' },
    @{ id = 'http'; cmd = 'http'; comp = 'devops' },
    @{ id = 'lazydocker'; cmd = 'lazydocker'; comp = 'devops' },
    @{ id = 'nvim'; cmd = 'nvim'; comp = 'devops' },
    @{ id = 'procmon'; cmd = 'procmon'; comp = 'sre' },
    @{ id = 'tshark'; cmd = 'tshark'; comp = 'sre' },
    @{ id = 'nmap'; cmd = 'nmap'; comp = 'sre' },
    @{ id = 'trip'; cmd = 'trip'; comp = 'sre' },
    @{ id = 'doggo'; cmd = 'doggo'; comp = 'sre' },
    @{ id = 'wireguard'; cmd = 'wireguard'; comp = 'sre' },
    @{ id = 'zed'; cmd = 'zed'; comp = 'editors' },
    @{ id = 'claude'; cmd = 'claude'; comp = 'ai-agents' },
    @{ id = 'agy'; cmd = 'agy'; comp = 'ai-agents' },
    @{ id = 'opencode'; cmd = 'opencode'; comp = 'ai-agents' },
    @{ id = 'docker'; cmd = 'docker'; comp = 'wsl-docker-cli' }
)

$toolsOut = @()
foreach ($t in $toolDefs) {
    $found = Get-Command -Name $t.cmd -ErrorAction SilentlyContinue | Select-Object -First 1
    $toolsOut += [ordered]@{
        id          = $t.id
        command     = $t.cmd
        componentId = $t.comp
        installed   = ($null -ne $found)
        path        = if ($found) { [string]$found.Source } else { $null }
        version     = $null
    }
}

$agentsMdPath = Join-Path $env:USERPROFILE 'AGENTS.md'
$skillsPath   = Join-Path $env:USERPROFILE '.agents\skills'
$skillsCount  = 0
if (Test-Path -LiteralPath $skillsPath) {
    $skillsCount = @(Get-ChildItem -Path $skillsPath -Directory).Count
}

$payload = [ordered]@{
    isWindows         = $true
    osName            = $osName
    osVersion         = $osVer
    hostname          = $env:COMPUTERNAME
    username          = $env:USERNAME
    isAdmin           = [bool]$isAdmin
    powershellPath    = (Get-Command $PSHOME\pwsh.exe, $PSHOME\powershell.exe | Select-Object -First 1 -ExpandProperty Source)
    powershellVersion = $PSVersionTable.PSVersion.ToString()
    wingetAvailable   = ($null -ne $wingetCmd)
    wingetVersion     = $wingetVer
    developerMode     = ($devModeVal -eq 1)
    longPathsEnabled  = ($longPathVal -eq 1)
    sshAgentRunning   = ($null -ne $sshSvc -and $sshSvc.Status -eq 'Running')
    devDriveRootEnv   = [Environment]::GetEnvironmentVariable('DEV_DRIVE_ROOT', 'User')
    drives            = $drives
    wslAvailable      = ($null -ne $wslCmd)
    wslDistros        = $wslDistros
    tools             = $toolsOut
    agentsMdExists    = (Test-Path -LiteralPath $agentsMdPath)
    skillsCount       = $skillsCount
}

$payload | ConvertTo-Json -Depth 6 -Compress
"#;

    let mut cmd = Command::new(&ps_bin);
    cmd.args(["-NoProfile", "-ExecutionPolicy", "Bypass", "-Command", probe_script]);
    configure_hidden_command(&mut cmd);

    let output = cmd
        .output()
        .map_err(|e| format!("Failed to invoke PowerShell for system audit: {e}"))?;

    if !output.status.success() {
        let stderr = String::from_utf8_lossy(&output.stderr);
        return Err(format!("System audit probe failed: {stderr}"));
    }

    let stdout = String::from_utf8_lossy(&output.stdout);
    let trimmed = stdout.trim();
    let mut parsed: serde_json::Value = serde_json::from_str(trimmed)
        .map_err(|e| format!("Failed to parse system audit JSON: {e}"))?;

    if let Some(obj) = parsed.as_object_mut() {
        obj.insert(
            "bootstrapRoot".to_string(),
            match bootstrap_root {
                Some(r) => serde_json::Value::String(r),
                None => serde_json::Value::Null,
            },
        );
        obj.insert(
            "auditedAt".to_string(),
            serde_json::Value::String(Utc::now().to_rfc3339()),
        );
    }

    serde_json::from_value(parsed)
        .map_err(|e| format!("Failed to deserialize SystemAudit: {e}"))
}

/// Non-Windows fallback audit so developers inspecting the Tauri binary on Linux/macOS get clean data.
#[cfg(not(target_os = "windows"))]
pub fn audit_system_native(app: &AppHandle, override_root: Option<&str>) -> Result<SystemAudit, String> {
    let bootstrap_root = resolve_bootstrap_root(app, override_root)
        .map(|p| p.to_string_lossy().to_string());
    let home = dirs::home_dir().unwrap_or_else(|| PathBuf::from("."));
    let agents_md = home.join("AGENTS.md").is_file();
    let skills_count = std::fs::read_dir(home.join(".agents").join("skills"))
        .map(|rd| rd.filter_map(|e| e.ok()).filter(|e| e.path().is_dir()).count())
        .unwrap_or(0);

    Ok(SystemAudit {
        is_windows: false,
        os_name: format!("{} (Preview / Non-Windows Host)", std::env::consts::OS),
        os_version: std::env::consts::ARCH.to_string(),
        hostname: std::env::var("HOSTNAME").unwrap_or_else(|_| "devbox".to_string()),
        username: std::env::var("USER").unwrap_or_else(|_| "developer".to_string()),
        is_admin: false,
        powershell_path: resolve_powershell(),
        powershell_version: None,
        winget_available: false,
        winget_version: None,
        developer_mode: false,
        long_paths_enabled: false,
        ssh_agent_running: false,
        dev_drive_root_env: None,
        drives: vec![DriveInfo {
            letter: "D".to_string(),
            label: "DevDrive (Simulated)".to_string(),
            file_system: "ReFS".to_string(),
            size_gb: 512.0,
            free_gb: 384.2,
            is_refs: true,
            is_dev_drive: true,
            is_trusted: true,
        }],
        wsl_available: false,
        wsl_distros: vec![WslDistroInfo {
            name: "Ubuntu-26.04".to_string(),
            state: "Stopped".to_string(),
            version: 2,
            is_default: true,
        }],
        tools: Vec::<ToolStatus>::new(),
        agents_md_exists: agents_md,
        skills_count,
        bootstrap_root,
        audited_at: Utc::now().to_rfc3339(),
    })
}

pub fn relaunch_as_admin(app: &AppHandle) -> Result<(), String> {
    #[cfg(target_os = "windows")]
    {
        let exe = std::env::current_exe()
            .map_err(|e| format!("Could not resolve current executable path: {e}"))?;
        let exe_str = exe.to_string_lossy().replace('\'', "''");
        let ps = resolve_powershell().unwrap_or_else(|| "powershell.exe".to_string());
        let mut cmd = Command::new(ps);
        cmd.args([
            "-NoProfile",
            "-Command",
            &format!("Start-Process -FilePath '{exe_str}' -Verb RunAs"),
        ]);
        configure_hidden_command(&mut cmd);
        cmd.spawn()
            .map_err(|e| format!("Failed to trigger UAC elevation: {e}"))?;
        app.exit(0);
        Ok(())
    }
    #[cfg(not(target_os = "windows"))]
    {
        let _ = app;
        Err("UAC Administrator relaunch is only available on Windows 11.".to_string())
    }
}

pub fn path_is_valid_bootstrap_root(path: &Path) -> bool {
    path.join("Install-All.ps1").is_file() && path.join("lib").join("Common.ps1").is_file()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn validates_and_normalizes_drive_letters() {
        assert_eq!(validate_drive_letter("d").unwrap(), "D");
        assert_eq!(validate_drive_letter("E:\\").unwrap(), "E");
        assert_eq!(validate_drive_letter(" c: ").unwrap(), "C");
        assert!(validate_drive_letter("DD").is_err());
        assert!(validate_drive_letter("1:").is_err());
        assert!(validate_drive_letter("").is_err());
    }
}

