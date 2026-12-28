<#
.SYNOPSIS
    Installs the selected Git clients.
#>
param([Parameter(Mandatory = $true)][PSCustomObject]$Context)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
. (Join-Path (Split-Path -Parent $PSScriptRoot) 'lib/Common.ps1')

foreach ($item in $Context.Items) {
    Invoke-CatalogItem -Context $Context -Item $item
}
