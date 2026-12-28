<#
.SYNOPSIS
    Install modern shell and developer CLI utilities via WinGet.

.DESCRIPTION
    Installs modern terminal and CLI developer utilities via WinGet:
    starship, zoxide, fzf, ripgrep, fd, bat, eza, delta, jq, yq, btop/bottom, direnv, fastfetch.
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

$tools = @(
    @{ Id = 'Starship.Starship';       Name = 'Starship Prompt';   Check = 'starship' },
    @{ Id = 'ajeetdsouza.zoxide';      Name = 'zoxide';            Check = 'zoxide' },
    @{ Id = 'junegunn.fzf';            Name = 'fzf';               Check = 'fzf' },
    @{ Id = 'BurntSushi.ripgrep.MSVC'; Name = 'ripgrep (rg)';      Check = 'rg' },
    @{ Id = 'sharkdp.fd';              Name = 'fd';                Check = 'fd' },
    @{ Id = 'sharkdp.bat';             Name = 'bat';               Check = 'bat' },
    @{ Id = 'eza-community.eza';       Name = 'eza';               Check = 'eza' },
    @{ Id = 'dandavison.delta';        Name = 'git-delta';         Check = 'delta' },
    @{ Id = 'jqlang.jq';               Name = 'jq';                Check = 'jq' },
    @{ Id = 'MikeFarah.yq';            Name = 'yq';                Check = 'yq' },
    @{ Id = 'Clement.bottom';          Name = 'bottom (btm)';      Check = 'btm' },
    @{ Id = 'aristocratos.btop4win';   Name = 'btop4win';          Check = 'btop' },
    @{ Id = 'direnv.direnv';           Name = 'direnv';            Check = 'direnv' },
    @{ Id = 'Fastfetch-cli.Fastfetch'; Name = 'fastfetch';         Check = 'fastfetch' }
)

$failures = @()
foreach ($tool in $tools) {
    $ok = Install-WinGetPackage -Id $tool.Id -DisplayName $tool.Name -CommandCheck $tool.Check -DryRun:$DryRun
    if (-not $ok) {
        $failures += $tool.Name
    }
}

# Configure git-delta as default git pager if installed and not already customized
if ((Test-CommandExists 'git') -and (Test-CommandExists 'delta')) {
    $pager = (& git config --global --get core.pager 2>$null)
    if ([string]::IsNullOrWhiteSpace($pager)) {
        if ($DryRun) {
            Write-LogDryRun "Would configure git-delta as global git pager."
        } else {
            & git config --global core.pager delta
            & git config --global interactive.diffFilter 'delta --color-only'
            & git config --global delta.navigate true
            & git config --global merge.conflictstyle zdiff3
            Write-LogSuccess "Configured git-delta as global Git pager."
        }
    }
}

if ($failures.Count -gt 0) {
    Write-LogWarn "Some shell tools reported warnings during WinGet install: $($failures -join ', ')"
} else {
    Write-LogSuccess "All modern shell and CLI utilities are installed."
}
