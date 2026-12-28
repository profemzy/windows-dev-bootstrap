<#
.SYNOPSIS
    Installs the selected diagnostics, network, load testing and observability tools.
#>
param([Parameter(Mandatory = $true)][PSCustomObject]$Context)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
. (Join-Path (Split-Path -Parent $PSScriptRoot) 'lib/Common.ps1')

# These installers do not put their command-line programs on PATH.
$programFolders = @{ 'wireshark' = @("$env:ProgramFiles/Wireshark"); 'nmap' = @("${env:ProgramFiles(x86)}/Nmap") }

foreach ($item in $Context.Items) {
    if (-not $programFolders.ContainsKey($item.id)) {
        Invoke-CatalogItem -Context $Context -Item $item
        continue
    }
    Invoke-CatalogItem -Context $Context -Item $item -Install {
        $result = Install-WinGetPackage -Context $Context -Id $item.install.id
        foreach ($folder in $programFolders[$item.id]) {
            if (Test-Path -LiteralPath $folder) {
                [void](Add-UserPathEntry -Context $Context -Entry (Get-Item -LiteralPath $folder).FullName)
            }
        }
        return $result
    } -Update {
        Install-WinGetPackage -Context $Context -Id $item.install.id -Update
    }
}
