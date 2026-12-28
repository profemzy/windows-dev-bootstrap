<#
.SYNOPSIS
    Install Git platform CLIs (gh, glab) and Lazygit TUI.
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

$packages = @(
    @{ Id = 'GitHub.cli';            Name = 'GitHub CLI (gh)'; Check = 'gh' },
    @{ Id = 'GLab.GLab';             Name = 'GitLab CLI (glab)'; Check = 'glab' },
    @{ Id = 'JesseDuffield.lazygit'; Name = 'Lazygit';         Check = 'lazygit' }
)

foreach ($pkg in $packages) {
    [void](Install-WinGetPackage -Id $pkg.Id -DisplayName $pkg.Name -CommandCheck $pkg.Check -DryRun:$DryRun)
}

Write-LogSuccess "Git platform CLIs and Lazygit installation complete."
Write-LogInfo "Post-install authentication: run 'gh auth login' and 'glab auth login'."
