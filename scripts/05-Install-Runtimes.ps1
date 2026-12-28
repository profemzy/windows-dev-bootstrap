<#
.SYNOPSIS
    Install the 5 focused developer language toolchains plus mise (NO Ruby).

.DESCRIPTION
    Installs 5 native Windows language toolchains:
      1. Rust (rustup + clippy, rustfmt, rust-analyzer + MSVC C++ Build Tools check)
      2. Go (official Windows package)
      3. Python (uv + managed Python interpreter)
      4. Node.js (via mise, default: lts)
      5. Bun (WinGet / official installer)
    Respects Dev Drive environment variables set by 01-Setup-DevDrive.ps1.
#>

[CmdletBinding()]
param(
    [string]$DevDrive = 'D',
    [string]$NodeVersion = 'lts',
    [string]$PythonVersion = '3.12',
    [switch]$SkipVcBuildTools,
    [switch]$DryRun,
    [switch]$NonInteractive
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$RepoRoot = Split-Path -Parent $PSScriptRoot
. (Join-Path $RepoRoot 'lib\Common.ps1')

function Test-VcBuildToolsInstalled {
    $vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\vswhere.exe'
    if (-not (Test-Path -LiteralPath $vswhere)) {
        return $false
    }
    try {
        $installPath = (& $vswhere -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath 2>$null)
        return (-not [string]::IsNullOrWhiteSpace($installPath))
    } catch {
        return $false
    }
}

# 0. mise polyglot version manager
[void](Install-WinGetPackage -Id 'jdx.mise' -DisplayName 'mise' -CommandCheck 'mise' -DryRun:$DryRun)
if ($env:MISE_DATA_DIR) {
    [void](Ensure-UserPathEntry -Entry (Join-Path $env:MISE_DATA_DIR 'shims') -DryRun:$DryRun)
} else {
    [void](Ensure-UserPathEntry -Entry (Join-Path $env:LOCALAPPDATA 'mise\shims') -DryRun:$DryRun)
}

# 1. Rust MSVC prerequisite (Visual Studio 2022 C++ Build Tools) + Rustup
if (-not $SkipVcBuildTools) {
    if (Test-VcBuildToolsInstalled) {
        Write-LogSuccess "Visual Studio C++ Build Tools (Rust MSVC linker) detected."
    } elseif ($DryRun) {
        Write-LogDryRun "Would install Microsoft.VisualStudio.2022.BuildTools (VCTools workload) for Rust MSVC compilation."
    } else {
        Write-LogInfo "Visual Studio C++ Build Tools not detected (required by Rust x86_64-pc-windows-msvc linker)."
        $shouldInstallVc = Confirm-Action -Prompt "Install Visual Studio 2022 C++ Build Tools via WinGet (~2-3 GB)?" -DefaultYes $true -NonInteractive:$NonInteractive
        if ($shouldInstallVc) {
            $override = '--quiet --wait --norestart --nocache --add Microsoft.VisualStudio.Workload.VCTools --includeRecommended'
            [void](Install-WinGetPackage -Id 'Microsoft.VisualStudio.2022.BuildTools' -DisplayName 'VS 2022 C++ Build Tools' -Override $override -DryRun:$DryRun)
        } else {
            Write-LogWarn "Skipped VS C++ Build Tools. Rust compilation will fail until MSVC linker (link.exe) is installed."
        }
    }
}

if (Test-CommandExists 'rustup') {
    Write-LogSuccess "Rustup is already installed ($(& rustup --version 2>$null | Select-Object -First 1))."
} else {
    [void](Install-WinGetPackage -Id 'Rustlang.Rustup' -DisplayName 'Rustup' -CommandCheck 'rustup' -DryRun:$DryRun)
}

if ($DryRun) {
    Write-LogDryRun "Would ensure Rust stable toolchain and components: clippy, rustfmt, rust-analyzer"
} elseif (Test-CommandExists 'rustup') {
    Write-LogInfo "Ensuring Rust stable toolchain and components (clippy, rustfmt, rust-analyzer)..."
    & rustup toolchain install stable
    & rustup default stable
    & rustup component add clippy rustfmt rust-analyzer
    Write-LogSuccess "Rust toolchain ready ($(& rustc --version 2>$null))."
} else {
    Write-LogWarn "rustup not found in current PATH yet. Restart terminal and run: rustup component add clippy rustfmt rust-analyzer"
}

# 2. Go
[void](Install-WinGetPackage -Id 'GoLang.Go' -DisplayName 'Go' -CommandCheck 'go' -DryRun:$DryRun)
if ((Test-CommandExists 'go') -and -not $DryRun) {
    Write-LogSuccess "Go toolchain ready ($(& go version 2>$null))."
}

# 3. Python via uv (+ managed Python interpreter)
[void](Install-WinGetPackage -Id 'astral-sh.uv' -DisplayName 'uv (Python toolchain)' -CommandCheck 'uv' -DryRun:$DryRun)
if ($DryRun) {
    Write-LogDryRun "Would install managed Python $PythonVersion via: uv python install $PythonVersion"
} elseif (Test-CommandExists 'uv') {
    Write-LogInfo "Ensuring managed Python $PythonVersion via uv..."
    & uv python install $PythonVersion
    Write-LogSuccess "uv and Python $PythonVersion ready ($(& uv --version 2>$null))."
} else {
    Write-LogWarn "uv not found in current PATH yet. Restart terminal and run: uv python install $PythonVersion"
}

# 4. Node.js via mise
if ($DryRun) {
    Write-LogDryRun "Would install Node.js ($NodeVersion) globally via: mise use --global node@$NodeVersion"
} elseif (Test-CommandExists 'mise') {
    Write-LogInfo "Ensuring Node.js ($NodeVersion) via mise..."
    & mise use --global "node@$NodeVersion"
    Refresh-SessionPath
    Write-LogSuccess "Node.js ($NodeVersion) configured via mise."
} else {
    Write-LogWarn "mise not found in current PATH yet. Restart terminal and run: mise use --global node@$NodeVersion"
}

# 5. Bun
if (Test-CommandExists 'bun') {
    Write-LogSuccess "Bun is already installed ($(& bun --version 2>$null))."
} elseif ($DryRun) {
    Write-LogDryRun "Would install Bun via WinGet (Oven-sh.Bun) with fallback to https://bun.sh/install.ps1"
} else {
    $bunInstalled = Install-WinGetPackage -Id 'Oven-sh.Bun' -DisplayName 'Bun' -CommandCheck 'bun' -DryRun:$DryRun
    if (-not $bunInstalled -and -not (Test-CommandExists 'bun')) {
        Write-LogInfo "Falling back to official Bun Windows installer..."
        try {
            $bunScript = Invoke-RestMethod -Uri 'https://bun.sh/install.ps1'
            Invoke-Expression $bunScript
            Refresh-SessionPath
        } catch {
            Write-LogWarn "Bun installer failed: $($_.Exception.Message)"
        }
    }
    [void](Ensure-UserPathEntry -Entry (Join-Path $env:USERPROFILE '.bun\bin') -DryRun:$DryRun)
}

Write-LogSuccess "Language runtime installation complete (Rust, Go, Python/uv, Node.js/mise, Bun)."
