<#
.SYNOPSIS
    Installs the selected Kubernetes, GitOps, IaC, cloud, security, CI and API tools.
#>
param([Parameter(Mandatory = $true)][PSCustomObject]$Context)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
. (Join-Path (Split-Path -Parent $PSScriptRoot) 'lib/Common.ps1')

# Python programs without a WinGet package. uv gives each its own environment.
$uvTools = @{ 'httpie' = 'http'; 'pgcli' = 'pgcli'; 'pre-commit' = 'pre-commit' }

foreach ($item in $Context.Items) {
    if (-not $uvTools.ContainsKey($item.id)) {
        Invoke-CatalogItem -Context $Context -Item $item
        continue
    }
    Invoke-CatalogItem -Context $Context -Item $item -Test {
        Test-CommandExists -Name $uvTools[$item.id]
    } -Install {
        if (-not (Test-CommandExists -Name 'uv')) { throw 'uv is not available, and this tool is installed through it.' }
        [void](Invoke-Native -FilePath 'uv' -ArgumentList @('tool', 'install', $item.id) -AllowedExitCodes 0)
        [void](Add-UserPathEntry -Context $Context -Entry (Join-Path (Get-UserHome) '.local/bin') -Prepend)
    } -Update {
        [void](Invoke-Native -FilePath 'uv' -ArgumentList @('tool', 'upgrade', $item.id) -AllowedExitCodes 0)
    }
}
