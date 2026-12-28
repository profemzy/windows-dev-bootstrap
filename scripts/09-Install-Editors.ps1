<#
.SYNOPSIS
    Install native GPU-accelerated Zed editor on Windows 11.

.DESCRIPTION
    - Installs Zed via WinGet (ZedIndustries.Zed).
    - Non-destructively configures %APPDATA%\Zed\settings.json for JetBrainsMono Nerd Font
      and PowerShell 7 (pwsh) as the integrated terminal shell.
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

# ============================================================================
# Zed Editor + non-destructive %APPDATA%\Zed\settings.json
# ============================================================================
[void](Install-WinGetPackage -Id 'ZedIndustries.Zed' -DisplayName 'Zed Editor' -CommandCheck 'zed' -DryRun:$DryRun)

$zedConfigDir = Join-Path $env:APPDATA 'Zed'
$zedSettings  = Join-Path $zedConfigDir 'settings.json'

if ($DryRun) {
    Write-LogDryRun "Would ensure buffer_font_family='JetBrainsMono Nerd Font' and terminal.shell='pwsh' in $zedSettings"
} else {
    [void](New-DirectorySafe -Path $zedConfigDir)

    if (-not (Test-Path -LiteralPath $zedSettings)) {
        $defaultZed = [ordered]@{
            buffer_font_family = 'JetBrainsMono Nerd Font'
            terminal           = [ordered]@{
                font_family = 'JetBrainsMono Nerd Font'
                shell       = [ordered]@{
                    program = 'pwsh'
                }
            }
        }
        $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
        [System.IO.File]::WriteAllText($zedSettings, ($defaultZed | ConvertTo-Json -Depth 6), $utf8NoBom)
        Write-LogSuccess "Created $zedSettings"
    } else {
        try {
            $raw = [System.IO.File]::ReadAllText($zedSettings)
            $cleaned = [regex]::Replace($raw, '/\*[\s\S]*?\*/', '')
            $cleaned = [regex]::Replace($cleaned, '(?m)^\s*//.*$', '')
            $cleaned = [regex]::Replace($cleaned, ',(\s*[}\]])', '$1')
            $data = if ([string]::IsNullOrWhiteSpace($cleaned)) { [PSCustomObject]@{} } else { $cleaned | ConvertFrom-Json }

            $changed = $false
            if (-not ($data.PSObject.Properties.Name -contains 'buffer_font_family')) {
                $data | Add-Member -MemberType NoteProperty -Name 'buffer_font_family' -Value 'JetBrainsMono Nerd Font'
                $changed = $true
            }
            if (-not ($data.PSObject.Properties.Name -contains 'terminal') -or $null -eq $data.terminal) {
                $data | Add-Member -MemberType NoteProperty -Name 'terminal' -Value ([PSCustomObject]@{})
                $changed = $true
            }
            if (-not ($data.terminal.PSObject.Properties.Name -contains 'font_family')) {
                $data.terminal | Add-Member -MemberType NoteProperty -Name 'font_family' -Value 'JetBrainsMono Nerd Font'
                $changed = $true
            }
            if (-not ($data.terminal.PSObject.Properties.Name -contains 'shell')) {
                $data.terminal | Add-Member -MemberType NoteProperty -Name 'shell' -Value ([PSCustomObject]@{ program = 'pwsh' })
                $changed = $true
            }

            if ($changed) {
                $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
                [System.IO.File]::WriteAllText($zedSettings, ($data | ConvertTo-Json -Depth 10), $utf8NoBom)
                Write-LogSuccess "Merged default font and terminal shell into $zedSettings (existing keys preserved)."
            } else {
                Write-LogInfo "Existing $zedSettings already contains buffer_font_family, terminal.font_family, and terminal.shell; preserving."
            }
        } catch {
            Write-LogWarn "Could not parse existing $zedSettings cleanly; leaving untouched to preserve custom JSONC."
        }
    }
}

Write-LogSuccess "Native Windows editor installation and configuration complete (Zed)."
