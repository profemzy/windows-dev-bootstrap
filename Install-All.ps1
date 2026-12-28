<#
.SYNOPSIS
    Native Windows 11 Pro Developer / DevOps / SRE Workstation Bootstrap Orchestrator.

.DESCRIPTION
    Native-first Windows 11 Pro workstation setup without Docker Desktop.
    Configures a dedicated ReFS Dev Drive (default: D:) for repositories, standalone
    tools, and build caches, uses WSL 2 (Ubuntu-26.04) strictly for Bash and Linux-only
    tools (ansible, rsync), and installs lightweight native Docker CLI for remote SSH contexts.

.EXAMPLE
    .\Install-All.ps1 -DryRun
    .\Install-All.ps1 -Profile dev -DevDrive D
    .\Install-All.ps1 -Profile sre -NonInteractive
    .\Install-All.ps1 -Profile full -BundlePath D:\Tools\agent-migration-bundle.tar.gz -Skip editors
#>

[CmdletBinding()]
param(
    [ValidateSet('minimal', 'dev', 'devops', 'sre', 'full')]
    [string]$Profile = 'full',

    [string]$DevDrive = 'D',

    [string]$BundlePath = '',

    [ValidateSet(1, 2)]
    [int]$WslVersion = 2,

    [string]$DistroName = 'Ubuntu-26.04',

    [string]$NodeVersion = 'lts',

    [string]$PythonVersion = '3.12',

    [switch]$SkipVcBuildTools,

    [string[]]$Components = @(),

    [string[]]$Skip = @(),

    [switch]$DryRun,

    [switch]$NonInteractive,

    [switch]$Help
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$ScriptRoot = $PSScriptRoot
. (Join-Path $ScriptRoot 'lib\Common.ps1')

$AvailableComponents = @(
    'devdrive',
    'windows',
    'shelltools',
    'shells',
    'runtimes',
    'git-clis',
    'devops',
    'sre',
    'editors',
    'ai-agents',
    'wsl-docker-cli',
    'agents-migrate'
)

function Show-Usage {
    $usageText = @'
Usage: .\Install-All.ps1 [OPTIONS]

Native Windows 11 Pro Developer / DevOps / SRE Workstation Bootstrap Orchestrator
Native-first Windows architecture (no Docker Desktop), with WSL 2 (Ubuntu-26.04)
strictly for Bash/ansible/rsync, lightweight Docker CLI for remote SSH contexts,
and a dedicated ReFS Dev Drive (configurable via -DevDrive).

OPTIONS:
  -Profile <name>       minimal | dev | devops | sre (alias for devops) | full (default: full)
  -Components <ids>     Explicit list of component IDs to run (overrides -Profile selection)
  -DevDrive <letter>    Target Dev Drive letter (default: D)
  -BundlePath <path>    Path to agent-migration-bundle.tar.gz or extracted directory
  -WslVersion <1|2>     WSL mode: 2 (default, full Linux kernel + systemd) or 1 (legacy syscall translation)
  -DistroName <name>    WSL distribution name (default: Ubuntu-26.04)
  -NodeVersion <ver>    Node.js version for mise (default: lts)
  -PythonVersion <ver>  Python version for uv (default: 3.12)
  -SkipVcBuildTools     Skip installing Visual Studio 2022 C++ Build Tools
  -Skip <id[,id...]>    Skip one or more component IDs (comma-separated or array)
  -DryRun               Preview actions without modifying the machine
  -NonInteractive       Skip confirmation prompts and use safe defaults
  -Verbose              Show detailed verbose output
  -Help                 Show this help message

PROFILES:
  minimal               devdrive, windows, shelltools, shells
  dev                   minimal + runtimes (Rust/Go/Python-uv/Node/Bun), git-clis, editors, ai-agents, agents-migrate
  devops (alias: sre)   minimal + git-clis, devops, sre, ai-agents, wsl-docker-cli, agents-migrate
  full (default)        All 12 components

COMPONENT IDS (for -Components / -Skip):
  devdrive              01-Setup-DevDrive.ps1           Trust ReFS Dev Drive, dirs, cache env vars
  windows               02-Configure-Windows.ps1        Dev Mode, LongPaths, Terminal, pwsh 7, Git, Nerd Font
  shelltools            03-Install-ShellTools.ps1       starship, zoxide, fzf, rg, fd, bat, eza, delta, jq, yq, btop, direnv, fastfetch
  shells                04-Configure-Shells.ps1         PowerShell 7 profile, Git Bash ~/.bashrc.d, starship.toml
  runtimes              05-Install-Runtimes.ps1         Rust, Go, Python (uv), Node.js (mise), Bun (NO Ruby)
  git-clis              06-Install-GitClis.ps1          gh, glab, lazygit
  devops                07-Install-DevOpsTools.ps1      kubectl, kubectx, kubens, stern, kubeseal, helm, k9s, kustomize, argocd, flux, terraform, aws, gcloud, az, age, sops, trivy, httpie, lazydocker, neovim
  sre                   08-Install-SreTools.ps1         Sysinternals Suite, Wireshark/tshark, Nmap/ncat, Trippy, WireGuard, doggo
  editors               09-Install-Editors.ps1          Zed (+ JetBrainsMono Nerd Font & PowerShell 7 settings)
  ai-agents             10-Install-AiAgents.ps1         Native Windows Claude Code, Antigravity (agy), OpenCode
  wsl-docker-cli        11-Setup-DockerCli-WSL.ps1      Lightweight Docker CLI (remote contexts) + WSL 2 (Ubuntu-26.04) for Bash, ansible, rsync
  agents-migrate        12-Migrate-AgentsAndSkills.ps1  Wire central AGENTS.md and shared ~/.agents/skills across AI agents

EXAMPLES:
  .\Install-All.ps1 -DryRun
  .\Install-All.ps1 -Profile dev -NonInteractive
  .\Install-All.ps1 -Profile sre -Skip wsl-docker-cli
  .\Install-All.ps1 -Components devdrive,windows,shelltools,shells
  .\Install-All.ps1 -Profile full -BundlePath D:\Tools\agent-migration-bundle.tar.gz
'@
    Write-Host $usageText
}

if ($Help) {
    Show-Usage
    exit 0
}

# Normalize profile alias
$NormalizedProfile = if ($Profile -eq 'sre') { 'devops' } else { $Profile }
$ProfileDisplay    = if ($Profile -eq 'sre') { 'sre (devops)' } else { $Profile }

function Resolve-ComponentList {
    param(
        [string[]]$RawList,
        [string]$ParamName
    )
    $resolved = @()
    foreach ($entry in $RawList) {
        foreach ($part in ($entry -split ',')) {
            $trimmed = $part.Trim().ToLowerInvariant()
            if (-not [string]::IsNullOrWhiteSpace($trimmed)) {
                if ($AvailableComponents -notcontains $trimmed) {
                    Write-LogError "Unknown component ID in -${ParamName}: '$trimmed'"
                    Write-Host "Valid component IDs: $($AvailableComponents -join ', ')"
                    exit 1
                }
                if ($resolved -notcontains $trimmed) {
                    $resolved += $trimmed
                }
            }
        }
    }
    return $resolved
}

$NormalizedSkip       = @(Resolve-ComponentList -RawList $Skip -ParamName 'Skip')
$NormalizedComponents = @(Resolve-ComponentList -RawList $Components -ParamName 'Components')

$DevDriveLetter = Normalize-DriveLetter -Drive $DevDrive

$ProfileMap = @{
    'minimal' = @('devdrive', 'windows', 'shelltools', 'shells')
    'dev'     = @('devdrive', 'windows', 'shelltools', 'shells', 'runtimes', 'git-clis', 'editors', 'ai-agents', 'agents-migrate')
    'devops'  = @('devdrive', 'windows', 'shelltools', 'shells', 'git-clis', 'devops', 'sre', 'ai-agents', 'wsl-docker-cli', 'agents-migrate')
    'full'    = $AvailableComponents
}

if ($NormalizedComponents.Count -gt 0) {
    $SelectedComponents = $NormalizedComponents
    $ProfileDisplay     = "custom ($($NormalizedComponents.Count) selected)"
} else {
    $SelectedComponents = $ProfileMap[$NormalizedProfile]
}

Write-Host "========================================================================" -ForegroundColor Cyan
if ($DryRun) {
    Write-Host " Native Windows 11 Pro Dev / DevOps / SRE Bootstrap - DRY RUN" -ForegroundColor Magenta
    Write-Host " No changes will be made to your system." -ForegroundColor Magenta
} else {
    Write-Host " Native Windows 11 Pro Dev / DevOps / SRE Bootstrap" -ForegroundColor Cyan
}
Write-Host "========================================================================" -ForegroundColor Cyan
Write-Host " Architecture: Native Windows First (No Docker Desktop)"
Write-Host " Profile:      $ProfileDisplay"
Write-Host " Dev Drive:    ${DevDriveLetter}:\"
Write-Host " WSL Mode:     WSL $WslVersion $(if ($WslVersion -eq 2) { "($DistroName for Bash/ansible/rsync)" } else { "($DistroName, legacy WSL 1)" })"
Write-Host " Admin Mode:   $(Test-IsAdmin)"
if (-not [string]::IsNullOrWhiteSpace($BundlePath)) {
    Write-Host " Bundle:       $BundlePath"
} else {
    Write-Host " Bundle:       (wire existing %USERPROFILE%\AGENTS.md & skills)"
}
if ($NormalizedSkip.Count -gt 0) {
    Write-Host " Skipping:     $($NormalizedSkip -join ', ')"
}
Write-Host "========================================================================" -ForegroundColor Cyan

if (-not $DryRun) {
    Assert-WindowsOS
    if (-not (Test-IsAdmin)) {
        Write-LogWarn "Not running as Administrator. Dev Drive trust, Developer Mode, LongPaths, and WSL $WslVersion enablement require an elevated terminal."
        if (-not (Confirm-Action -Prompt "Continue without Administrator privileges?" -DefaultYes $false -NonInteractive:$NonInteractive)) {
            Write-LogInfo "Aborted. Re-run from an elevated PowerShell 7 / Windows Terminal window."
            exit 1
        }
    }
}

$Installed = New-Object System.Collections.ArrayList
$Skipped   = New-Object System.Collections.ArrayList
$Failed    = New-Object System.Collections.ArrayList

$runtimeParams = @{
    DevDrive      = $DevDriveLetter
    NodeVersion   = $NodeVersion
    PythonVersion = $PythonVersion
}
if ($SkipVcBuildTools) {
    $runtimeParams['SkipVcBuildTools'] = $true
}

$Steps = @(
    @{ Num = '01/12'; Name = 'Dev Drive & Build Caches';           Id = 'devdrive';       Script = 'scripts\01-Setup-DevDrive.ps1';          Params = @{ DevDrive = $DevDriveLetter } },
    @{ Num = '02/12'; Name = 'Windows 11 Workstation Core';        Id = 'windows';        Script = 'scripts\02-Configure-Windows.ps1';       Params = @{} },
    @{ Num = '03/12'; Name = 'Modern Shell & CLI Tools';           Id = 'shelltools';     Script = 'scripts\03-Install-ShellTools.ps1';      Params = @{} },
    @{ Num = '04/12'; Name = 'PowerShell 7 & Git Bash Config';     Id = 'shells';         Script = 'scripts\04-Configure-Shells.ps1';        Params = @{ DevDrive = $DevDriveLetter } },
    @{ Num = '05/12'; Name = 'Language Runtimes (5 Toolchains)';   Id = 'runtimes';       Script = 'scripts\05-Install-Runtimes.ps1';        Params = $runtimeParams },
    @{ Num = '06/12'; Name = 'Git Platform CLIs & Lazygit';        Id = 'git-clis';       Script = 'scripts\06-Install-GitClis.ps1';         Params = @{} },
    @{ Num = '07/12'; Name = 'DevOps, Kubernetes & Cloud CLIs';    Id = 'devops';         Script = 'scripts\07-Install-DevOpsTools.ps1';     Params = @{ DevDrive = $DevDriveLetter } },
    @{ Num = '08/12'; Name = 'Native Windows SRE Diagnostics';     Id = 'sre';            Script = 'scripts\08-Install-SreTools.ps1';        Params = @{ DevDrive = $DevDriveLetter } },
    @{ Num = '09/12'; Name = 'Native Editor (Zed)';                Id = 'editors';        Script = 'scripts\09-Install-Editors.ps1';         Params = @{} },
    @{ Num = '10/12'; Name = 'Native AI Coding Agents';            Id = 'ai-agents';      Script = 'scripts\10-Install-AiAgents.ps1';        Params = @{} },
    @{ Num = '11/12'; Name = 'Docker CLI (Remote) & WSL 2';        Id = 'wsl-docker-cli'; Script = 'scripts\11-Setup-DockerCli-WSL.ps1';     Params = @{ WslVersion = $WslVersion; DistroName = $DistroName } },
    @{ Num = '12/12'; Name = 'Shared Agents & Skills Wiring';      Id = 'agents-migrate'; Script = 'scripts\12-Migrate-AgentsAndSkills.ps1'; Params = @{ BundlePath = $BundlePath } }
)

foreach ($step in $Steps) {
    $fullScriptPath = Join-Path $ScriptRoot $step.Script
    $ok = Invoke-Step `
        -StepNumber $step.Num `
        -Name $step.Name `
        -ComponentId $step.Id `
        -ScriptPath $fullScriptPath `
        -ProfileComponents $SelectedComponents `
        -SkipList $NormalizedSkip `
        -ExtraParams $step.Params `
        -DryRun:$DryRun `
        -NonInteractive:$NonInteractive `
        -InstalledTracker $Installed `
        -SkippedTracker $Skipped `
        -FailedTracker $Failed

    if (-not $ok) {
        Write-LogWarn "Continuing after failure in '$($step.Name)'. Review summary at end and re-run idempotently."
    }
}

Write-Host ""
Write-Host "========================================================================" -ForegroundColor Cyan
if ($DryRun) {
    Write-Host " DRY RUN SUMMARY" -ForegroundColor Magenta
} elseif ($Failed.Count -eq 0) {
    Write-Host " Native Windows 11 Workstation Bootstrap Complete" -ForegroundColor Green
} else {
    Write-Host " Native Windows 11 Workstation Bootstrap Completed with Warnings/Errors" -ForegroundColor Yellow
}
Write-Host "========================================================================" -ForegroundColor Cyan

if ($Installed.Count -gt 0) {
    Write-Host "Executed / Verified:" -ForegroundColor Green
    foreach ($item in $Installed) { Write-Host "  - $item" }
}
if ($Skipped.Count -gt 0) {
    Write-Host "Skipped:" -ForegroundColor Yellow
    foreach ($item in $Skipped) { Write-Host "  - $item" }
}
if ($Failed.Count -gt 0) {
    Write-Host "Failed:" -ForegroundColor Red
    foreach ($item in $Failed) { Write-Host "  - $item" }
}

Write-Host ""
Write-Host "Next Steps:" -ForegroundColor Cyan
Write-Host "  1. Restart Windows Terminal (or reboot once if WSL 2 or Developer Mode were newly enabled)."
Write-Host "  2. Set Windows Terminal font to 'JetBrainsMono Nerd Font' (Settings -> Defaults -> Appearance)."
Write-Host "  3. Authenticate CLIs: gh auth login | glab auth login | aws configure | gcloud init | az login"
Write-Host "  4. Point Docker CLI to your remote Linux host: docker context create homelab --docker `"host=ssh://user@host`" && docker context use homelab"
Write-Host "  5. Inside WSL 2 Ubuntu-26.04, configure /etc/wsl.conf, symlink ~/.ssh, and install ansible/rsync/python3-venv."
Write-Host "  6. Create or edit %USERPROFILE%\AGENTS.md and configure your Claude/OpenCode API keys locally."

if ($Failed.Count -gt 0) {
    exit 1
}
exit 0
