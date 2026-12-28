<#
.SYNOPSIS
    Install lightweight native Docker CLI (no local VM) and enable WSL 2 (Ubuntu-26.04).

.DESCRIPTION
    Native Windows 11 Pro setup without Docker Desktop:
      1. Installs native Docker CLI (Docker.DockerCLI via WinGet) so 'docker' and 'lazydocker'
         connect directly to remote Linux / homelab Docker daemons via SSH contexts
         (for example: docker context create homelab --docker "host=ssh://user@host").
      2. Enables WSL 2 by default (Ubuntu-26.04) strictly for Bash and Linux-only utilities
         (ansible, rsync, POSIX validation scripts) while keeping primary dev work native on Windows.
      3. Supports -WslVersion 1 if explicitly requested.
#>

[CmdletBinding()]
param(
    [ValidateSet(1, 2)]
    [int]$WslVersion = 2,

    [string]$DistroName = 'Ubuntu-26.04',

    [switch]$SkipDockerCli,

    [switch]$SkipWsl,

    [switch]$DryRun,

    [switch]$NonInteractive
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$RepoRoot = Split-Path -Parent $PSScriptRoot
. (Join-Path $RepoRoot 'lib\Common.ps1')

# ============================================================================
# 1. Lightweight Native Docker CLI (Zero Local VM / Zero Hyper-V)
# ============================================================================
if (-not $SkipDockerCli) {
    [void](Install-WinGetPackage -Id 'Docker.DockerCLI' -DisplayName 'Docker CLI (Lightweight, No VM)' -CommandCheck 'docker' -DryRun:$DryRun)

    Write-LogInfo "Connect native Docker CLI to remote Linux/homelab hosts with zero local VM:"
    Write-LogInfo "  docker context create homelab --docker `"host=ssh://user@your-homelab-host`""
    Write-LogInfo "  docker context use homelab"
    Write-LogInfo "  docker ps"
}

# ============================================================================
# 2. Enable WSL 2 by Default (Ubuntu-26.04 for Bash, ansible, rsync)
#    Supports -WslVersion 1 if explicitly requested.
# ============================================================================
$rebootNeeded = $false

if (-not $SkipWsl) {
    if ($WslVersion -eq 2) {
        Write-LogInfo "Configuring WSL 2 ($DistroName) strictly for Bash and Linux-only tools (ansible, rsync, POSIX validation scripts)."
    } else {
        Write-LogInfo "Configuring WSL 1 ($DistroName) without VirtualMachinePlatform."
    }

    if ($DryRun) {
        Write-LogDryRun "Would enable Windows optional feature: Microsoft-Windows-Subsystem-Linux (NoRestart)"
        if ($WslVersion -eq 2) {
            Write-LogDryRun "Would also enable opt-in feature: VirtualMachinePlatform (NoRestart)"
        }
        Write-LogDryRun "Would run: wsl --set-default-version $WslVersion"
        Write-LogDryRun "Would check/install '$DistroName' for Linux shell utilities (ansible, rsync, ssh, bash)"
    } elseif (-not (Test-IsAdmin)) {
        Write-LogWarn "Administrator privileges are required to enable Microsoft-Windows-Subsystem-Linux. Re-run in elevated PowerShell."
    } else {
        # Enable Microsoft-Windows-Subsystem-Linux
        $wslFeature = Get-WindowsOptionalFeature -Online -FeatureName 'Microsoft-Windows-Subsystem-Linux' -ErrorAction SilentlyContinue
        if ($null -eq $wslFeature) {
            Write-LogWarn "Windows optional feature 'Microsoft-Windows-Subsystem-Linux' was not found."
        } elseif ($wslFeature.State -eq 'Enabled') {
            Write-LogSuccess "Microsoft-Windows-Subsystem-Linux is already enabled."
        } else {
            Write-LogInfo "Enabling Microsoft-Windows-Subsystem-Linux..."
            $res = Enable-WindowsOptionalFeature -Online -FeatureName 'Microsoft-Windows-Subsystem-Linux' -NoRestart
            if ($res.RestartNeeded) {
                $rebootNeeded = $true
            }
            Write-LogSuccess "Enabled Microsoft-Windows-Subsystem-Linux."
        }

        if ($WslVersion -eq 2) {
            $vmpFeature = Get-WindowsOptionalFeature -Online -FeatureName 'VirtualMachinePlatform' -ErrorAction SilentlyContinue
            if ($null -ne $vmpFeature -and $vmpFeature.State -ne 'Enabled') {
                Write-LogInfo "Enabling VirtualMachinePlatform for WSL 2..."
                $res2 = Enable-WindowsOptionalFeature -Online -FeatureName 'VirtualMachinePlatform' -NoRestart
                if ($res2.RestartNeeded) {
                    $rebootNeeded = $true
                }
                Write-LogSuccess "Enabled VirtualMachinePlatform."
            }
        }

        if ($rebootNeeded) {
            Write-LogWarn "A Windows REBOOT is required to finish enabling WSL. After rebooting, re-run this script to set WSL default version $WslVersion and install '$DistroName'."
        } elseif (Test-CommandExists 'wsl') {
            Write-LogInfo "Setting default WSL version to $WslVersion..."
            & wsl --set-default-version $WslVersion
            if ($LASTEXITCODE -eq 0) {
                Write-LogSuccess "Default WSL version set to $WslVersion."
            }

            $existingDistros = @(& wsl --list --quiet 2>$null | ForEach-Object { ($_ -replace "`0", '').Trim() } | Where-Object { $_ -ne '' })
            if ($existingDistros -contains $DistroName) {
                Write-LogSuccess "WSL distro '$DistroName' is already installed."
            } else {
                Write-LogInfo "Installing '$DistroName' (--no-launch) for lightweight Linux utilities (ansible, rsync, ssh, bash)..."
                & wsl --install -d $DistroName --version $WslVersion --no-launch
                if ($WslVersion -eq 1) {
                    Write-LogInfo "Ensure '$DistroName' runs in WSL 1 mode after initial user creation: wsl --set-version $DistroName 1"
                }
            }
        }
    }

    # Record distro name so PowerShell & Git Bash wrappers target the chosen distro
    [void](Set-UserEnvVar -Name 'WINDEV_WSL_DISTRO' -Value $DistroName -DryRun:$DryRun)

    # Create recommended zero-duplication %USERPROFILE%\.wslconfig if not already present (WSL 2)
    if ($WslVersion -eq 2) {
        $wslConfigPath = Join-Path $env:USERPROFILE '.wslconfig'
        if (Test-Path -LiteralPath $wslConfigPath) {
            Write-LogInfo "Existing $wslConfigPath found; preserving user configuration."
        } elseif ($DryRun) {
            Write-LogDryRun "Would create recommended mirrored-networking WSL 2 config at $wslConfigPath"
        } else {
            $wslConfigBody = @"
[wsl2]
networkingMode=mirrored
dnsTunneling=true
autoProxy=true

[experimental]
autoMemoryReclaim=gradual
"@
            $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
            [System.IO.File]::WriteAllText($wslConfigPath, $wslConfigBody, $utf8NoBom)
            Write-LogSuccess "Created recommended WSL 2 config at $wslConfigPath"
        }
    }

    Write-LogInfo "Tip: Inside WSL $WslVersion ($DistroName), configure /etc/wsl.conf (metadata,umask=022 + appendWindowsPath=false), symlink ~/.ssh -> /mnt/c/Users/<user>/.ssh, and install ansible/rsync."
}

Write-LogSuccess "Lightweight Docker CLI and WSL $WslVersion configuration step complete."
