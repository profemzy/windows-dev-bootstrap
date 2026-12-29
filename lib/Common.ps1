<#
.SYNOPSIS
    Shared library for WinDev Bootstrap. Dot-source this file; it loads the rest of lib/.

.DESCRIPTION
    Works in Windows PowerShell 5.1 and PowerShell 7. ASCII only. Each function carries its own help.

    PUBLIC API FOR scripts/NN-*.ps1
    -------------------------------
    A component script has one parameter and one job: call Invoke-CatalogItem for every item in
    $Context.Items. It must handle every item it is given (an unreported item counts as failed).

        param([Parameter(Mandatory = $true)][PSCustomObject]$Context)
        Set-StrictMode -Version Latest
        $ErrorActionPreference = 'Stop'
        . (Join-Path (Split-Path -Parent $PSScriptRoot) 'lib/Common.ps1')

        foreach ($item in $Context.Items) {
            switch ($item.id) {
                'my-setting' {
                    Invoke-CatalogItem -Context $Context -Item $item `
                        -Test    { Test-Path -LiteralPath $target } `
                        -Install { [void](Write-TextFileIfChanged -Context $Context -Path $target -Content $text) }
                }
                default { Invoke-CatalogItem -Context $Context -Item $item }
            }
        }

    $Context: RepoRoot, Component, Items, Config, Mode, DryRun, NonInteractive, IsAdmin, Architecture,
    ElevatedAsOtherUser, DevDriveRoot, ToolsBin, ProjectsDir, BackupDir,
    LinuxItems (ids that go into Linux in this run) (and State, private to the library).

    Mode is install or update, and also 'audit': the engine then runs the same scripts with DryRun = $true,
    and Invoke-CatalogItem only evaluates -Test (or the catalog check). So -Test must be read-only, and
    nothing outside Invoke-CatalogItem may change the machine.

    Every catalog item has all optional fields present ($null, $false or @()), so StrictMode is safe.

    ITEMS
      Invoke-CatalogItem     -Context -Item [-Install {}] [-Test {}] [-Update {}]
      New-ItemResult         -Status [-Message]              return it from -Install, or 'skipped' from -Test when an item
                                                             does not apply to this PC or configuration
      Set-RebootRequired     -Context [-Reason]              call inside -Install when a restart is needed

    INSTALLERS (each returns ONE object { Status; Message }; Status is a contract item status)
      Install-WinGetPackage  -Context -Id [-Source] [-Scope] [-Override] [-Update]
      Install-GitHubBinary   -Context -Repo -Binary -Assets -Checksums [-Update]
      Install-FromScriptUrl  -Context -Url [-ArgumentList] [-Update]
      Install-NpmPackage     -Context -Package [-Update]
      Save-WebFile           -Uri -OutFile                   HTTPS download with retries; throws
      Save-GitHubReleaseAsset -Repo -Pattern -Checksums -Folder   verified download; returns { Path; Name; Tag }; throws

    PROCESSES
      Invoke-Native          -FilePath [-ArgumentList] [-AllowedExitCodes] [-Quiet]
                             Returns { ExitCode; Output }. Throws on other codes only if -AllowedExitCodes is given.
      Invoke-NativeStream    -FilePath [-ArgumentList] [-OnLine {}] [-StandardInput] [-TimeoutSeconds]
                             For output that must be read exactly, line by line, as UTF-8.
      Invoke-Wsl             -Distro -ArgumentList [-User] [-Quiet]   one program in Linux, without a shell

    FILES AND SETTINGS (dry-run aware, no-op when unchanged, back up first; return $true when changed)
      Backup-UserFile            -Context -Path              returns the backup path or $null
      Set-ManagedFileBlock       -Context -Path -MarkerName -Content [-CommentPrefix '#']
      Test-ManagedFileBlock      -Path -MarkerName -Content [-CommentPrefix '#']   (read-only, for -Test)
      Write-TextFileIfChanged    -Context -Path -Content
      Read-TextFile              -Path                       returns $null when absent
      New-DirectoryIfMissing     -Context -Path
      Set-UserEnvVar             -Context -Name -Value [-PreserveExisting]
      Get-UserEnvVar             -Name [-Raw]
      Add-UserPathEntry          -Context -Entry [-Prepend]
      Set-RegistryValueIfChanged -Context -Path -Name -Value [-Type DWord]

    SYSTEM
      Update-SessionPath, Test-CommandExists -Name, Test-IsAdmin, Get-DevDriveInfo -DriveLetter,
      Get-SystemArchitecture, Test-IsWindows, Get-UserHome, Get-LocalAppData,
      Get-GitHome and Get-GitConfigPath (for files only Git or Bash reads), Test-WslPackageInstalled (check it
      before ever starting wsl.exe), Get-WslDistro, ConvertTo-FullPath

    INTERACTION
      Confirm-Action         -Context -Prompt [-DefaultYes]  end of input always answers no
      Write-LogInfo / Write-LogSuccess / Write-LogWarn / Write-LogError / Write-LogDryRun  -Message
#>

Set-StrictMode -Version Latest

$windevLibParts = @('Log.ps1', 'System.ps1', 'Native.ps1', 'Files.ps1', 'Packages.ps1', 'Items.ps1', 'Catalog.ps1', 'Linux.ps1', 'Audit.ps1', 'Engine.ps1')
foreach ($windevLibPart in $windevLibParts) {
    . (Join-Path $PSScriptRoot $windevLibPart)
}
