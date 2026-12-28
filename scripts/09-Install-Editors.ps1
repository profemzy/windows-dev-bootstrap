<#
.SYNOPSIS
    Installs the selected editors and IDEs.
#>
param([Parameter(Mandatory = $true)][PSCustomObject]$Context)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
. (Join-Path (Split-Path -Parent $PSScriptRoot) 'lib/Common.ps1')

foreach ($item in $Context.Items) {
    if ($item.id -ne 'zed-settings') {
        Invoke-CatalogItem -Context $Context -Item $item
        continue
    }
    $roaming = $env:APPDATA
    if (-not $roaming) { $roaming = Join-Path (Get-UserHome) 'AppData/Roaming' }
    $settingsPath = Join-Path $roaming 'Zed/settings.json'
    Invoke-CatalogItem -Context $Context -Item $item -Test {
        # An existing file belongs to the user, comments included, and is never edited.
        Test-Path -LiteralPath $settingsPath
    } -Install {
        $settings = @'
{
  "buffer_font_family": "JetBrainsMono Nerd Font",
  "terminal": {
    "font_family": "JetBrainsMono Nerd Font",
    "shell": { "program": "pwsh" }
  }
}
'@
        [void](Write-TextFileIfChanged -Context $Context -Path $settingsPath -Content (($settings -replace "`r`n", "`n") + "`n"))
    }
}
