<#
.SYNOPSIS
    Installs the selected AI coding agents. Never writes keys or tokens.
#>
param([Parameter(Mandatory = $true)][PSCustomObject]$Context)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
. (Join-Path (Split-Path -Parent $PSScriptRoot) 'lib/Common.ps1')

foreach ($item in $Context.Items) {
    if ($item.install.method -ne 'npm') {
        Invoke-CatalogItem -Context $Context -Item $item
        continue
    }
    Invoke-CatalogItem -Context $Context -Item $item -Install {
        $result = Install-NpmPackage -Context $Context -Package $item.install.package
        # With Node.js from mise, a new global command appears only once mise creates its shim.
        if (Test-CommandExists -Name 'mise') { [void](Invoke-Native -FilePath 'mise' -ArgumentList @('reshim') -Quiet) }
        return $result
    } -Update {
        Install-NpmPackage -Context $Context -Package $item.install.package -Update
    }
}
