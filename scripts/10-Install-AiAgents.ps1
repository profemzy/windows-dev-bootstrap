<#
.SYNOPSIS
    Install 100% native Windows AI coding agents: Claude Code, Antigravity (agy), and OpenCode.

.DESCRIPTION
    Native Windows installation with direct access to Windows UI Automation,
    real Windows Chrome profiles, and D:\Projects paths:
      - Claude Code: irm https://claude.ai/install.ps1 | iex (WinGet fallback Anthropic.ClaudeCode)
      - Antigravity CLI (agy): irm https://antigravity.google/cli/install.ps1 | iex
      - OpenCode: bun install -g --trust @opencode/cli (fallback npm install -g @opencode/cli)
    Never writes real API keys or tokens; configure credentials locally after install.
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

$localBin = Join-Path $env:USERPROFILE '.local\bin'
[void](Ensure-UserPathEntry -Entry $localBin -DryRun:$DryRun)
[void](Ensure-UserPathEntry -Entry (Join-Path $env:USERPROFILE '.bun\bin') -DryRun:$DryRun)

# ============================================================================
# 1. Claude Code CLI (native Windows binary)
# ============================================================================
if (Test-CommandExists 'claude') {
    Write-LogSuccess "Claude Code is already installed ($(& claude --version 2>$null | Select-Object -First 1))."
} elseif ($DryRun) {
    Write-LogDryRun "Would install native Windows Claude Code via: irm https://claude.ai/install.ps1 | iex (WinGet fallback: Anthropic.ClaudeCode)"
} else {
    Write-LogInfo "Installing native Windows Claude Code via official installer..."
    $claudeOk = $false
    try {
        $scriptBody = Invoke-RestMethod -Uri 'https://claude.ai/install.ps1'
        Invoke-Expression $scriptBody
        Refresh-SessionPath
        if (Test-CommandExists 'claude') { $claudeOk = $true }
    } catch {
        Write-LogWarn "Official Claude Code script failed ($($_.Exception.Message)); trying WinGet fallback..."
    }

    if (-not $claudeOk) {
        $claudeOk = Install-WinGetPackage -Id 'Anthropic.ClaudeCode' -DisplayName 'Claude Code' -CommandCheck 'claude' -DryRun:$DryRun
    }

    if ($claudeOk) {
        Write-LogSuccess "Claude Code installed successfully ($(& claude --version 2>$null | Select-Object -First 1))."
    } else {
        Write-LogWarn "Claude Code did not complete cleanly. Retry manually: irm https://claude.ai/install.ps1 | iex"
    }
}

# ============================================================================
# 2. Google Antigravity CLI (agy) (native Windows binary)
# ============================================================================
if (Test-CommandExists 'agy') {
    Write-LogSuccess "Antigravity CLI (agy) is already installed ($(& agy --version 2>$null | Select-Object -First 1))."
} elseif ($DryRun) {
    Write-LogDryRun "Would install native Windows Antigravity CLI (agy) via: irm https://antigravity.google/cli/install.ps1 | iex"
} else {
    Write-LogInfo "Installing native Windows Google Antigravity CLI (agy)..."
    try {
        $agyScript = Invoke-RestMethod -Uri 'https://antigravity.google/cli/install.ps1'
        Invoke-Expression $agyScript
        Refresh-SessionPath
        if (Test-CommandExists 'agy') {
            Write-LogSuccess "Antigravity CLI (agy) installed successfully ($(& agy --version 2>$null | Select-Object -First 1))."
        } else {
            Write-LogWarn "Antigravity installer finished; restart Windows Terminal to pick up 'agy' in PATH."
        }
    } catch {
        Write-LogWarn "Antigravity CLI installer failed: $($_.Exception.Message)"
        Write-LogInfo "Manual retry: irm https://antigravity.google/cli/install.ps1 | iex"
    }
}

# ============================================================================
# 3. OpenCode CLI (native Windows via Bun or npm)
# ============================================================================
if (Test-CommandExists 'opencode') {
    Write-LogSuccess "OpenCode is already installed ($(& opencode --version 2>$null | Select-Object -First 1))."
} elseif ($DryRun) {
    Write-LogDryRun "Would install native Windows OpenCode via 'bun install -g --trust @opencode/cli' (fallback: 'npm install -g @opencode/cli') and verify 'opencode --version'."
} else {
    $opencodeOk = $false
    if (Test-CommandExists 'bun') {
        Write-LogInfo "Installing native Windows OpenCode globally via Bun..."
        & bun install -g --trust '@opencode/cli'
        if ($LASTEXITCODE -eq 0) { $opencodeOk = $true }
    }

    if (-not $opencodeOk -and (Test-CommandExists 'npm')) {
        Write-LogInfo "Installing native Windows OpenCode globally via npm..."
        & npm install -g '@opencode/cli'
        if ($LASTEXITCODE -eq 0) { $opencodeOk = $true }
    }

    Refresh-SessionPath
    if ($opencodeOk -and (Test-CommandExists 'opencode')) {
        Write-LogSuccess "OpenCode installed on native Windows ($(& opencode --version 2>$null | Select-Object -First 1))."
    } elseif ($opencodeOk) {
        Write-LogWarn "OpenCode package installed; restart Windows Terminal and verify with: opencode --version"
    } else {
        Write-LogWarn "OpenCode could not be installed automatically. Ensure Bun or Node.js is installed (05-Install-Runtimes.ps1) and run: bun install -g --trust @opencode/cli"
    }
}

Write-LogSuccess "Native Windows AI coding agent installation complete (Claude Code, Antigravity, OpenCode)."
