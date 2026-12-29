<#
.SYNOPSIS
    Upgrades the published 2.0.0, which was called WinDev Bootstrap, with the installers that were just built.

.DESCRIPTION
    For a throwaway Windows machine only, such as a GitHub runner. It installs and removes the app several times.

.PARAMETER OldFolder
    Folder with the two installers of the 2.0.0 release.

.PARAMETER BundleFolder
    The folder "bundle" that the Tauri build made.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$OldFolder,
    [Parameter(Mandatory)][string]$BundleFolder
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

if (-not $env:CI) { throw 'This test installs and removes the app. Run it only on a throwaway machine, with CI=true.' }

$oldName = 'WinDev Bootstrap'
$newName = 'WackOps'
$oldExe = (Get-Item "$OldFolder/*-setup.exe").FullName
$oldMsi = (Get-Item "$OldFolder/*.msi").FullName
$newExe = (Get-Item "$BundleFolder/nsis/*-setup.exe").FullName
$newMsi = (Get-Item "$BundleFolder/msi/*.msi").FullName
$startMenu = Join-Path $env:ProgramData 'Microsoft\Windows\Start Menu\Programs'
$desktop = [Environment]::GetFolderPath('CommonDesktopDirectory')
$log = Join-Path ([IO.Path]::GetTempPath()) 'upgrade-test-msi.log'

# What a person must not lose: a report, a backup's list, settings and their own shell additions.
$kept = @(
    "$env:LOCALAPPDATA\WinDevBootstrap\runs\upgrade-test\report.json"
    "$env:LOCALAPPDATA\WinDevBootstrap\backups\upgrade-test\manifest.json"
    "$env:APPDATA\dev.profemzy.windevbootstrap\upgrade-test.json"
    "$env:LOCALAPPDATA\dev.profemzy.windevbootstrap\upgrade-test.json"
    "$env:USERPROFILE\.config\windev-bootstrap\upgrade-test.ps1"
)

function Start-Installer([string]$File, [string]$Folder) {
    if ($File -like '*.msi') {
        $run = Start-Process msiexec.exe "/i `"$File`" /qn /norestart /l*v `"$log`"" -Wait -PassThru
    } else {
        # /D has to be last and has no quotes, also when the folder contains spaces.
        $arguments = if ($Folder) { "/S /D=$Folder" } else { '/S' }
        $run = Start-Process $File $arguments -Wait -PassThru
    }
    if ($run.ExitCode -ne 0) {
        if ($File -like '*.msi') { Get-Content $log -Tail 80 | Out-Host }
        throw "$(Split-Path $File -Leaf) ended with code $($run.ExitCode)"
    }
}

function Get-InstalledApp {
    Get-ItemProperty 'HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*' |
        Where-Object { $_.PSObject.Properties['DisplayName'] -and $_.DisplayName -in $oldName, $newName }
}

function Get-AppShortcut {
    Get-ChildItem $startMenu, $desktop, $env:ProgramFiles -Recurse -Filter '*.lnk' -ErrorAction SilentlyContinue |
        Where-Object { $_.BaseName -like "*$oldName" -or $_.BaseName -like "*$newName" }
}

function Assert-That([bool]$Condition, [string]$Message) {
    if ($Condition) { return }
    Get-InstalledApp | Format-List PSChildName, DisplayName, DisplayVersion, UninstallString | Out-Host
    Get-AppShortcut | Select-Object -ExpandProperty FullName | Out-Host
    throw $Message
}

function Test-Upgrade([string]$Case, [string]$From, [string]$To, [string]$OldPath = "$env:ProgramFiles\$oldName", [string]$NewPath = "$env:ProgramFiles\$newName") {
    Write-Host "== $Case"
    Assert-That (@(Get-InstalledApp).Count -eq 0) 'The app is already installed'
    $customOld = if ($OldPath -ne "$env:ProgramFiles\$oldName") { $OldPath }
    $customNew = if ($NewPath -ne "$env:ProgramFiles\$newName") { $NewPath }

    Start-Installer $From $customOld
    Assert-That (Test-Path "$OldPath\windev-bootstrap.exe") '2.0.0 was not installed, so this test proves nothing'
    $hadDesktopShortcut = Test-Path "$desktop\$oldName.lnk"

    Start-Installer $To $customNew
    $apps = @(Get-InstalledApp)
    Assert-That ($apps.Count -eq 1 -and $apps[0].DisplayName -eq $newName) "Expected only $newName under installed apps"
    Assert-That (Test-Path "$NewPath\wackops.exe") 'The new program is missing'
    Assert-That (Test-Path "$NewPath\resources\bootstrap\Install-All.ps1") 'The new scripts are missing'
    Assert-That (-not (Test-Path "$OldPath\windev-bootstrap.exe")) 'The old program is still there'
    if ($OldPath -ne $NewPath) { Assert-That (-not (Test-Path $OldPath)) 'The old folder is still there' }
    $links = @(Get-AppShortcut)
    Assert-That (@($links | Where-Object BaseName -like "*$oldName").Count -eq 0) 'A shortcut of the old app is left'
    Assert-That (-not (Test-Path "$startMenu\$oldName")) 'The old Start menu folder is left'
    Assert-That (@($links | Where-Object { $_.FullName.StartsWith($startMenu) }).Count -eq 1) 'The Start menu entry is missing'
    if ($hadDesktopShortcut) { Assert-That (Test-Path "$desktop\$newName.lnk") 'The desktop shortcut was not replaced' }
    foreach ($file in $kept) { Assert-That (Test-Path $file) "The upgrade removed $file" }

    if ($To -like '*.msi') {
        $run = Start-Process msiexec.exe "/x $($apps[0].PSChildName) /qn /norestart" -Wait -PassThru
        Assert-That ($run.ExitCode -eq 0) "Uninstalling ended with code $($run.ExitCode)"
    } else {
        Start-Process "$NewPath\uninstall.exe" '/S' -Wait
        # The uninstaller continues as a copy of itself.
        for ($i = 0; $i -lt 60 -and (Test-Path $NewPath); $i++) { Start-Sleep -Seconds 1 }
    }
    Assert-That (-not (Test-Path $NewPath)) 'Files are left after uninstalling'
    Assert-That (@(Get-InstalledApp).Count -eq 0) 'The app is still listed after uninstalling'
    Assert-That (@(Get-AppShortcut).Count -eq 0) 'A shortcut is left after uninstalling'
    foreach ($file in $kept) { Assert-That (Test-Path $file) "Uninstalling removed $file" }
}

foreach ($file in $kept) { New-Item $file -ItemType File -Force | Out-Null }

Test-Upgrade '.exe to .exe' $oldExe $newExe
Test-Upgrade '.msi to .msi' $oldMsi $newMsi
Test-Upgrade '.msi to .exe' $oldMsi $newExe
Test-Upgrade '.exe in a chosen folder to .exe' $oldExe $newExe -OldPath 'C:\My Tools\Setup App'
Test-Upgrade '.exe to .exe in the same chosen folder' $oldExe $newExe -OldPath 'C:\My Tools\Setup App' -NewPath 'C:\My Tools\Setup App'

foreach ($file in $kept) { Remove-Item $file }
Write-Host 'All upgrades passed'
