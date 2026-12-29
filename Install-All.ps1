<#
.SYNOPSIS
    Sets up a Windows PC for development, DevOps and SRE work.

.DESCRIPTION
    Installs and configures the tools selected from config/catalog.json. Safe to run again: whatever is
    already in place is left alone. Works in Windows PowerShell 5.1 and PowerShell 7.

    Run it as administrator to include items that need elevation. Without it, those items are reported as
    needs-admin and everything else still runs.

    Exit codes: 0 success, 1 bad input or fatal error, 2 at least one item failed, 3010 restart required.

.PARAMETER Mode
    install (default) adds what is missing, update upgrades selected items that are installed, and audit
    only reports.
.PARAMETER ConfigFile
    A JSON file with any of the settings below. Explicit parameters override it.
.PARAMETER Profile
    minimal, dev (default), devops, sre or full. See -ListItems.
.PARAMETER Components
    Component ids to use instead of a profile, separated by commas.
.PARAMETER Skip
    Component ids to leave out.
.PARAMETER IncludeItems
    Extra item ids to install.
.PARAMETER ExcludeItems
    Item ids to leave out.
.PARAMETER DevDrive
    auto (default) uses an existing Dev Drive if there is one, none uses your profile folder, or give a drive
    letter to use as the workspace.
.PARAMETER ProjectsDir
    Where to create the projects folder. Default: Projects on the chosen drive, or in your profile.
.PARAMETER ToolsIn
    windows (default), or wsl to install command-line tools and terminal agents in Ubuntu under WSL 2. Apps with
    windows stay on Windows.
.PARAMETER LinuxUser
    The name of the user to create in a new Linux distribution. Default: made from your Windows user name. An
    existing distribution keeps its user.
.PARAMETER WslVersion
    2 (default) or 1.
.PARAMETER DistroName
    The WSL distribution to use. Default: auto, which uses the Ubuntu on this PC, asks when there are several, and
    installs Ubuntu when there is none. Give a name to choose one yourself, or to install it.
.PARAMETER NodeVersion
    Node.js version for mise. Default: lts.
.PARAMETER PythonVersion
    Python version for uv. Default: 3.13.
.PARAMETER GitUserName
    Name for your Git commits. Not touched when empty.
.PARAMETER GitUserEmail
    Email for your Git commits. Not touched when empty.
.PARAMETER BundlePath
    Folder or .tar.gz with shared AI agent instructions, for the agents-migrate component.
.PARAMETER DryRun
    Show what would happen and change nothing.
.PARAMETER NonInteractive
    Never ask a question.
.PARAMETER Json
    With -Mode audit, print one JSON document and nothing else.
.PARAMETER ListItems
    List every component, item and profile, then stop.
.PARAMETER Help
    Show this help, then stop.

.EXAMPLE
    .\Install-All.ps1 -DryRun
.EXAMPLE
    .\Install-All.ps1 -Profile devops -IncludeItems aws-cli,azure-cli
.EXAMPLE
    .\Install-All.ps1 -Profile devops -ToolsIn wsl
.EXAMPLE
    .\Install-All.ps1 -Components shelltools,git-clis -NonInteractive
.EXAMPLE
    .\Install-All.ps1 -Mode update -ConfigFile .\my-pc.json
.EXAMPLE
    powershell -ExecutionPolicy Bypass -File .\Install-All.ps1 -Mode audit -Json
#>
[CmdletBinding()]
param(
    [ValidateSet('install', 'update', 'audit')][string]$Mode = 'install',
    [string]$ConfigFile,
    [string]$Profile,
    [string[]]$Components,
    [string[]]$Skip,
    [string[]]$IncludeItems,
    [string[]]$ExcludeItems,
    [string]$DevDrive,
    [string]$ProjectsDir,
    [string]$ToolsIn,
    [string]$LinuxUser,
    [int]$WslVersion,
    [string]$DistroName,
    [string]$NodeVersion,
    [string]$PythonVersion,
    [string]$GitUserName,
    [string]$GitUserEmail,
    [string]$BundlePath,
    [switch]$DryRun,
    [switch]$NonInteractive,
    [switch]$Json,
    [switch]$ListItems,
    [switch]$Help
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

if ($Help) {
    Get-Help -Name $PSCommandPath -Detailed
    exit 0
}

$savedOutputEncoding = $null
try {
    # The desktop app reads UTF-8, and so do our probes of WinGet and WSL. There may be no console to set it on.
    $savedOutputEncoding = [Console]::OutputEncoding
    [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false)
} catch {
    $savedOutputEncoding = $null
}

$exitCode = 1
try {
    . (Join-Path $PSScriptRoot 'lib/Common.ps1')
    $global:WinDevState.WinGet = $null
    $global:WinDevState.WinGetInstalled = $null
    $global:WinDevState.WinGetNoExport = $false
    $global:WinDevState.Quiet = ($Json -and $Mode -eq 'audit')
    if ($Json -and $Mode -ne 'audit') { throw '-Json works only with -Mode audit.' }

    $catalog = Import-Catalog -Path (Join-Path $PSScriptRoot 'config/catalog.json')
    if ($ListItems) {
        Write-CatalogListing -Catalog $catalog
        $exitCode = 0
    } else {
        $explicit = @{}
        foreach ($name in $PSBoundParameters.Keys) {
            $field = $name.Substring(0, 1).ToLowerInvariant() + $name.Substring(1)
            if ((Get-DefaultConfig).Contains($field)) { $explicit[$field] = $PSBoundParameters[$name] }
        }
        $config = Resolve-Config -ConfigFile $ConfigFile -Explicit $explicit
        $selection = Resolve-Selection -Catalog $catalog -Config $config
        if ($Mode -ne 'audit' -and -not $DryRun -and -not (Test-IsWindows)) { throw 'This tool changes Windows PCs only. Use -DryRun to preview it elsewhere.' }
        $context = New-BootstrapContext -RepoRoot $PSScriptRoot -Config $config -Mode $Mode -DryRun:$DryRun -NonInteractive:$NonInteractive
        Select-RunDistro -Context $context -Selection $selection

        if ($Mode -eq 'audit') {
            $report = [ordered]@{
                schemaVersion = 1
                system        = Get-SystemReport -Config $config
                items         = @(Get-ItemReport -Catalog $catalog -Context $context)
            }
            if ($Json) { Write-StdoutLine -Line (ConvertTo-AsciiJson -InputObject $report -Compress) } else { Write-AuditText -Report $report -Catalog $catalog }
            $exitCode = 0
        } else {
            $exitCode = Invoke-BootstrapRun -Context $context -Selection $selection
        }
    }
} catch {
    $exitCode = 1
    $fatal = $_.Exception.Message
    if ($Json -and $Mode -eq 'audit') {
        [Console]::Error.WriteLine($fatal)
    } elseif (Get-Command -Name Write-LogError -ErrorAction SilentlyContinue) {
        Write-LogError $fatal
        if ($Mode -ne 'audit' -and -not $ListItems) {
            Write-GuiEvent -Type 'SUMMARY' -Payload ([ordered]@{ exitCode = 1; rebootRequired = $false; counts = @{}; reportPath = $null; logPath = $null; backupDir = $null })
        }
    } else {
        Write-Host "[ERROR]   $fatal"
    }
} finally {
    if ($null -ne $savedOutputEncoding) { try { [Console]::OutputEncoding = $savedOutputEncoding } catch { Write-Verbose 'The console encoding could not be restored.' } }
}
exit $exitCode
