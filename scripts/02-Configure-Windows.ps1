<#
.SYNOPSIS
    Configure core Windows 11 Pro workstation settings and foundational tools.

.DESCRIPTION
    - Enables Windows Developer Mode (enables non-admin symlinks for agent skills).
    - Enables Win32 LongPathsEnabled (>260 chars for Node/Rust/monorepo paths).
    - Installs Windows Terminal, PowerShell 7, and Git for Windows via WinGet.
    - Installs JetBrainsMono Nerd Font cleanly into user fonts.
    - Configures safe Git defaults and OpenSSH Authentication Agent service.
#>

[CmdletBinding()]
param(
    [switch]$DryRun,
    [switch]$NonInteractive
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$RepoRoot = Split-Path -Parent $PSScriptRoot
. (Join-Path $RepoRoot 'lib\Common.ps1')

function Set-RegistryDwordSafe {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)][string]$Name,
        [Parameter(Mandatory = $true)][int]$Value,
        [string]$Description
    )

    $current = $null
    if (Test-Path -LiteralPath $Path) {
        $prop = Get-ItemProperty -Path $Path -Name $Name -ErrorAction SilentlyContinue
        if ($null -ne $prop) {
            $current = $prop.$Name
        }
    }

    if ($current -eq $Value) {
        Write-LogSuccess "$Description is already enabled ($Name=$Value)."
        return
    }

    if ($DryRun) {
        Write-LogDryRun "Would set registry DWORD $Path\$Name = $Value ($Description)"
        return
    }

    if (-not (Test-IsAdmin)) {
        Write-LogWarn "Administrator privileges required for '$Description' ($Path\$Name). Skipping."
        return
    }

    if (-not (Test-Path -LiteralPath $Path)) {
        New-Item -Path $Path -Force | Out-Null
    }
    New-ItemProperty -Path $Path -Name $Name -Value $Value -PropertyType DWord -Force | Out-Null
    Write-LogSuccess "Enabled $Description ($Name=$Value)."
}

# 1. Developer Mode (critical for non-admin symlinks used by Claude/OpenCode/Antigravity skills)
Set-RegistryDwordSafe `
    -Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\AppModelUnlock' `
    -Name 'AllowDevelopmentWithoutDevLicense' `
    -Value 1 `
    -Description 'Windows 11 Developer Mode'

# 2. Win32 Long Paths
Set-RegistryDwordSafe `
    -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\FileSystem' `
    -Name 'LongPathsEnabled' `
    -Value 1 `
    -Description 'Win32 Long Paths Support'

# 3. Safe Explorer QoL: show file extensions
$explorerAdv = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced'
if ($DryRun) {
    Write-LogDryRun "Would ensure Explorer shows known file extensions (HideFileExt=0)."
} else {
    try {
        Set-ItemProperty -Path $explorerAdv -Name 'HideFileExt' -Value 0 -Type DWord -ErrorAction Stop
        Write-LogSuccess "Configured Explorer to show file extensions."
    } catch {
        Write-LogWarn "Could not update Explorer HideFileExt setting: $($_.Exception.Message)"
    }
}

# 4. Foundational WinGet packages
$corePackages = @(
    @{ Id = 'Microsoft.WindowsTerminal'; Name = 'Windows Terminal'; Check = 'wt' },
    @{ Id = 'Microsoft.PowerShell';      Name = 'PowerShell 7';     Check = 'pwsh' },
    @{ Id = 'Git.Git';                   Name = 'Git for Windows';  Check = 'git' }
)

foreach ($pkg in $corePackages) {
    [void](Install-WinGetPackage -Id $pkg.Id -DisplayName $pkg.Name -CommandCheck $pkg.Check -DryRun:$DryRun)
}

# 5. Safe Git global workstation defaults (non-destructive)
if (Test-CommandExists 'git') {
    $gitDefaults = [ordered]@{
        'core.longpaths'     = 'true'
        'core.symlinks'      = 'true'
        'core.autocrlf'      = 'input'
        'init.defaultBranch' = 'main'
        'pull.rebase'        = 'true'
        'fetch.prune'        = 'true'
    }

    foreach ($kv in $gitDefaults.GetEnumerator()) {
        $existing = (& git config --global --get $kv.Key 2>$null)
        if ([string]::IsNullOrWhiteSpace($existing)) {
            if ($DryRun) {
                Write-LogDryRun "Would run: git config --global $($kv.Key) $($kv.Value)"
            } else {
                & git config --global $kv.Key $kv.Value
                Write-LogSuccess "Set git global $($kv.Key)=$($kv.Value)"
            }
        } else {
            Write-LogInfo "Git global $($kv.Key) already set ($existing); preserving."
        }
    }
} elseif ($DryRun) {
    Write-LogDryRun "Would configure safe Git global defaults (core.longpaths, core.symlinks, core.autocrlf=input, init.defaultBranch=main)."
}

# 6. Install JetBrainsMono Nerd Font (user-scoped, no admin required)
function Install-JetBrainsMonoNerdFont {
    $userFontsDir = Join-Path $env:LOCALAPPDATA 'Microsoft\Windows\Fonts'
    $sysFontsDir  = Join-Path $env:WINDIR 'Fonts'
    $alreadyInstalled = $false

    foreach ($dir in @($userFontsDir, $sysFontsDir)) {
        if (Test-Path -LiteralPath $dir) {
            $found = Get-ChildItem -Path $dir -Filter 'JetBrainsMonoNerdFont*.ttf' -ErrorAction SilentlyContinue
            if ($found) {
                $alreadyInstalled = $true
                break
            }
        }
    }

    if ($alreadyInstalled) {
        Write-LogSuccess "JetBrainsMono Nerd Font is already installed."
        return
    }

    if ($DryRun) {
        Write-LogDryRun "Would download and install JetBrainsMono Nerd Font into $userFontsDir"
        return
    }

    Write-LogInfo "Downloading JetBrainsMono Nerd Font from GitHub releases..."
    $tempDir = Join-Path $env:TEMP ("jbmono-nf-" + [guid]::NewGuid().ToString('N'))
    $zipPath = Join-Path $tempDir 'JetBrainsMono.zip'
    $url     = 'https://github.com/ryanoasis/nerd-fonts/releases/latest/download/JetBrainsMono.zip'

    try {
        New-Item -ItemType Directory -Path $tempDir -Force | Out-Null
        New-Item -ItemType Directory -Path $userFontsDir -Force | Out-Null

        Invoke-WebRequest -Uri $url -OutFile $zipPath -UseBasicParsing
        Expand-Archive -Path $zipPath -DestinationPath $tempDir -Force

        $regPath = 'HKCU:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Fonts'
        if (-not (Test-Path -LiteralPath $regPath)) {
            New-Item -Path $regPath -Force | Out-Null
        }

        $ttfFiles = Get-ChildItem -Path $tempDir -Filter 'JetBrainsMonoNerdFont-*.ttf' | Where-Object { $_.Name -notmatch 'Windows Compatible' }
        $count = 0
        foreach ($font in $ttfFiles) {
            $dest = Join-Path $userFontsDir $font.Name
            Copy-Item -LiteralPath $font.FullName -Destination $dest -Force
            $fontTitle = ($font.BaseName -replace '-', ' ') + ' (TrueType)'
            New-ItemProperty -Path $regPath -Name $fontTitle -Value $dest -PropertyType String -Force | Out-Null
            $count++
        }

        Write-LogSuccess "Installed $count JetBrainsMono Nerd Font face(s) into $userFontsDir."
    } catch {
        Write-LogWarn "Failed to download JetBrainsMono Nerd Font automatically: $($_.Exception.Message)"
        Write-LogInfo "Manual fallback: Download JetBrainsMono.zip from https://www.nerdfonts.com/font-downloads and install the .ttf files."
    } finally {
        if (Test-Path -LiteralPath $tempDir) {
            Remove-Item -LiteralPath $tempDir -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}

Install-JetBrainsMonoNerdFont

# 7. Enable OpenSSH Authentication Agent service
$sshAgent = Get-Service -Name 'ssh-agent' -ErrorAction SilentlyContinue
if ($null -ne $sshAgent) {
    if ($sshAgent.Status -eq 'Running' -and $sshAgent.StartType -eq 'Automatic') {
        Write-LogSuccess "Windows OpenSSH Agent (ssh-agent) is already enabled and running."
    } elseif ($DryRun) {
        Write-LogDryRun "Would set ssh-agent service StartupType=Automatic and start it."
    } elseif (Test-IsAdmin) {
        try {
            Set-Service -Name 'ssh-agent' -StartupType Automatic
            Start-Service -Name 'ssh-agent'
            Write-LogSuccess "Enabled and started Windows OpenSSH Agent (ssh-agent)."
        } catch {
            Write-LogWarn "Could not start ssh-agent: $($_.Exception.Message)"
        }
    } else {
        Write-LogWarn "Run as Administrator to enable ssh-agent service automatically."
    }
}

Write-LogSuccess "Core Windows 11 workstation configuration complete."
