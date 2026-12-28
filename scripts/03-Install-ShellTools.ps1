<#
.SYNOPSIS
    Installs the selected shell and command-line tools.
#>
param([Parameter(Mandatory = $true)][PSCustomObject]$Context)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
. (Join-Path (Split-Path -Parent $PSScriptRoot) 'lib/Common.ps1')

foreach ($item in $Context.Items) {
    if ($item.id -ne 'git-delta-pager') {
        Invoke-CatalogItem -Context $Context -Item $item
        continue
    }
    Invoke-CatalogItem -Context $Context -Item $item -Test {
        # Any pager counts: the user's own choice is left alone.
        if (-not (Test-CommandExists -Name 'git')) { return $false }
        $pager = Invoke-Native -FilePath 'git' -ArgumentList @('config', '--global', '--get', 'core.pager') -Quiet
        return ($pager.ExitCode -eq 0 -and $pager.Output.Trim() -ne '')
    } -Install {
        foreach ($program in @('git', 'delta')) {
            if (-not (Test-CommandExists -Name $program)) { throw "$program is not installed, so delta cannot be set as the Git pager." }
        }
        [void](Backup-UserFile -Context $Context -Path (Get-GitConfigPath))
        $settings = [ordered]@{
            'core.pager' = 'delta'; 'interactive.diffFilter' = 'delta --color-only'; 'delta.navigate' = 'true'; 'merge.conflictStyle' = 'zdiff3'
        }
        foreach ($name in $settings.Keys) {
            $current = Invoke-Native -FilePath 'git' -ArgumentList @('config', '--global', '--get', $name) -Quiet
            if ($current.ExitCode -eq 0) { continue }
            [void](Invoke-Native -FilePath 'git' -ArgumentList @('config', '--global', $name, $settings[$name]) -AllowedExitCodes 0)
        }
    }
}
