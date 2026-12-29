# Shared by the test files. Dot-source in BeforeAll.
$RepoRoot = Split-Path -Parent $PSScriptRoot
. (Join-Path $RepoRoot 'lib/Common.ps1')
$PowerShellPath = (Get-Process -Id $PID).Path

function Get-TestContext {
    # A context whose files all live under TestDrive.
    param([hashtable]$Override = @{})
    $values = [ordered]@{
        RepoRoot = $RepoRoot; Component = $null; Items = @(); Config = [PSCustomObject](Get-DefaultConfig); Mode = 'install'
        DryRun = $false; NonInteractive = $false; IsAdmin = $false; ElevatedAsOtherUser = $false; Architecture = 'x64'; DevDriveRoot = $null
        LinuxItems = @(); ToolsBin = (Join-Path $TestDrive 'tools'); ProjectsDir = (Join-Path $TestDrive 'Projects')
        BackupDir = (Join-Path $TestDrive ('backup-' + [guid]::NewGuid().ToString('N')))
        State = @{ Results = (New-Object System.Collections.ArrayList); RebootRequired = $false }
    }
    # A run settles this before its first step.
    $values.Config.distroName = 'Ubuntu'
    foreach ($key in $Override.Keys) { $values[$key] = $Override[$key] }
    return [PSCustomObject]$values
}

function Get-TestItem {
    param([hashtable]$Override = @{})
    $values = [ordered]@{
        id = 'demo'; component = 'shelltools'; kind = 'setting'; name = 'Demo'; description = 'Demo.'; group = 'Demo'; default = $true
        requiresAdmin = $false; check = $null; install = [PSCustomObject]@{ method = 'builtin' }; homepage = $null
        exclusiveGroup = $null; requires = @(); place = 'windows'; wslRequires = @(); auth = $null
    }
    foreach ($key in $Override.Keys) { $values[$key] = $Override[$key] }
    return [PSCustomObject]$values
}

function Reset-TestState {
    $global:WinDevState.LogPath = $null
    $global:WinDevState.Quiet = $true
    $global:WinDevState.PromptCounter = 0
    $global:WinDevState.WinGet = $null
    $global:WinDevState.WinGetInstalled = $null
    $global:WinDevState.WinGetNoExport = $false
    $global:WinDevState.EngineActive = $false
}

function Write-TestFile {
    param([string]$Path, [string]$Text, [System.Text.Encoding]$Encoding = (New-Object System.Text.UTF8Encoding($false)))
    [System.IO.File]::WriteAllText($Path, $Text, $Encoding)
}

function Get-ScriptBody {
    # A component script without the line that loads the library, so that mocks of library functions stay in effect.
    param([string]$Name)
    $text = Read-TextFile (Join-Path $RepoRoot "scripts/$Name")
    $body = $text -replace '(?m)^\. \(Join-Path \(Split-Path -Parent \$PSScriptRoot\) ''lib/Common\.ps1''\)\r?$', ''
    if ($body -eq $text) { throw "$Name does not load the library in the expected way." }
    return [scriptblock]::Create($body)
}

function New-StubInstaller {
    # A folder like linux/, with the stub that stands in for the Linux installer.
    param([string]$Path)
    [void](New-Item -ItemType Directory -Path (Join-Path $Path 'lib') -Force)
    $files = [ordered]@{}
    foreach ($name in 'apply.sh', 'lib/items.conf') {
        $text = (Read-TextFile (Join-Path $PSScriptRoot "fixtures/linux-stub/$name")) -replace "`r`n", "`n"
        Write-TestFile (Join-Path $Path $name) $text
        $files[$name] = Get-FileSha256 -Bytes ([System.IO.File]::ReadAllBytes((Join-Path $Path $name)))
    }
    Write-TestFile (Join-Path $Path 'SOURCE.json') (ConvertTo-Json ([ordered]@{ schemaVersion = 1; repository = 'stub'; commit = '0' * 40; files = $files }))
}
