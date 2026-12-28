<#
.SYNOPSIS
    Installs the selected languages, runtimes and version managers.
#>
param([Parameter(Mandatory = $true)][PSCustomObject]$Context)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
. (Join-Path (Split-Path -Parent $PSScriptRoot) 'lib/Common.ps1')

$localBin = Join-Path (Get-UserHome) '.local/bin'
$nodeVersion = [string]$Context.Config.nodeVersion
$pythonVersion = [string]$Context.Config.pythonVersion

function Assert-Command {
    param([string]$Name)
    if (-not (Test-CommandExists -Name $Name)) { throw "$Name is not available. Install it first, or open a new terminal and run this again." }
}

function Get-MiseConfigPath {
    # The file 'mise use --global' edits.
    if ($env:MISE_GLOBAL_CONFIG_FILE) { return $env:MISE_GLOBAL_CONFIG_FILE }
    if ($env:MISE_CONFIG_DIR) { return (Join-Path $env:MISE_CONFIG_DIR 'config.toml') }
    $base = $env:XDG_CONFIG_HOME
    if (-not $base) { $base = Join-Path (Get-UserHome) '.config' }
    return (Join-Path $base 'mise/config.toml')
}

function Install-Node {
    Assert-Command -Name 'mise'
    # The shims are what every shell and editor finds, so they must be on PATH.
    $dataDir = Get-UserEnvVar -Name 'MISE_DATA_DIR'
    if (-not $dataDir) { $dataDir = Join-Path (Get-LocalAppData) 'mise' }
    [void](Backup-UserFile -Context $Context -Path (Get-MiseConfigPath))
    [void](Invoke-Native -FilePath 'mise' -ArgumentList @('use', '--global', "node@$nodeVersion") -AllowedExitCodes 0)
    [void](Add-UserPathEntry -Context $Context -Entry (Join-Path $dataDir 'shims') -Prepend)
}

function Install-Python {
    Assert-Command -Name 'uv'
    # Ahead of the Microsoft Store's 'python' placeholder.
    [void](Add-UserPathEntry -Context $Context -Entry $localBin -Prepend)
    # --default also creates plain 'python' and 'python3' commands.
    [void](Invoke-Native -FilePath 'uv' -ArgumentList @('python', 'install', '--default', $pythonVersion) -AllowedExitCodes 0)
}

function Install-RustToolchain {
    Assert-Command -Name 'rustup'
    [void](Invoke-Native -FilePath 'rustup' -ArgumentList @('toolchain', 'install', 'stable', '--component', 'clippy,rustfmt,rust-analyzer') -AllowedExitCodes 0)
    $active = Invoke-Native -FilePath 'rustup' -ArgumentList @('default') -Quiet
    if ($active.ExitCode -ne 0) { [void](Invoke-Native -FilePath 'rustup' -ArgumentList @('default', 'stable') -AllowedExitCodes 0) }
}

function Test-CppTool {
    $programFiles = ${env:ProgramFiles(x86)}
    if (-not $programFiles) { return $false }
    $vswhere = Join-Path $programFiles 'Microsoft Visual Studio/Installer/vswhere.exe'
    if (-not (Test-Path -LiteralPath $vswhere)) { return $false }
    $component = 'Microsoft.VisualStudio.Component.VC.Tools.x86.x64'
    if ($Context.Architecture -eq 'arm64') { $component = 'Microsoft.VisualStudio.Component.VC.Tools.ARM64' }
    $found = Invoke-Native -FilePath $vswhere -ArgumentList @('-latest', '-products', '*', '-requires', $component, '-property', 'installationPath') -Quiet
    return ($found.ExitCode -eq 0 -and $found.Output.Trim() -ne '')
}

foreach ($item in $Context.Items) {
    switch ($item.id) {
        'node' {
            Invoke-CatalogItem -Context $Context -Item $item -Test {
                Test-CommandExists -Name 'node'
            } -Install { Install-Node } -Update {
                Assert-Command -Name 'mise'
                [void](Invoke-Native -FilePath 'mise' -ArgumentList @('upgrade', 'node') -AllowedExitCodes 0)
            }
        }
        'python' {
            Invoke-CatalogItem -Context $Context -Item $item -Test {
                if (-not (Test-CommandExists -Name 'uv')) { return $false }
                $managed = Invoke-Native -FilePath 'uv' -ArgumentList @('python', 'find', '--managed-python', '--no-project', $pythonVersion) -Quiet
                return ($managed.ExitCode -eq 0 -and (Test-CommandExists -Name 'python'))
            } -Install { Install-Python } -Update {
                Assert-Command -Name 'uv'
                [void](Invoke-Native -FilePath 'uv' -ArgumentList @('python', 'upgrade', $pythonVersion) -AllowedExitCodes 0)
            }
        }
        'rust' {
            Invoke-CatalogItem -Context $Context -Item $item -Test {
                if (-not (Test-CommandExists -Name 'rustup')) { return $false }
                # rustup alone is not Rust: a toolchain must answer.
                return ((Invoke-Native -FilePath 'rustup' -ArgumentList @('run', 'stable', 'rustc', '--version') -Quiet).ExitCode -eq 0)
            } -Install {
                if (-not (Test-CommandExists -Name 'rustup')) {
                    $result = Install-WinGetPackage -Context $Context -Id $item.install.id
                    if ($result.Status -notin @('installed', 'already-present')) { return $result }
                    $cargoHome = Get-UserEnvVar -Name 'CARGO_HOME'
                    if (-not $cargoHome) { $cargoHome = Join-Path (Get-UserHome) '.cargo' }
                    [void](Add-UserPathEntry -Context $Context -Entry (Join-Path $cargoHome 'bin'))
                }
                Install-RustToolchain
            } -Update {
                Assert-Command -Name 'rustup'
                [void](Invoke-Native -FilePath 'rustup' -ArgumentList @('update', 'stable') -AllowedExitCodes 0)
            }
        }
        'cpp-build-tools' {
            Invoke-CatalogItem -Context $Context -Item $item -Test { Test-CppTool } -Install {
                $override = $item.install.override
                if ($Context.Architecture -eq 'arm64') { $override += ' --add Microsoft.VisualStudio.Component.VC.Tools.ARM64' }
                Write-LogInfo 'Installing the C++ Build Tools. This downloads several gigabytes and can take a while.'
                Install-WinGetPackage -Context $Context -Id $item.install.id -Override $override
            } -Update {
                Install-WinGetPackage -Context $Context -Id $item.install.id -Override '--quiet --wait --norestart --nocache' -Update
            }
        }
        'go' {
            Invoke-CatalogItem -Context $Context -Item $item -Install {
                $result = Install-WinGetPackage -Context $Context -Id $item.install.id
                # Where 'go install' puts programs.
                $goPath = Get-UserEnvVar -Name 'GOPATH'
                if (-not $goPath) { $goPath = Join-Path (Get-UserHome) 'go' }
                [void](Add-UserPathEntry -Context $Context -Entry (Join-Path $goPath 'bin'))
                return $result
            } -Update {
                Install-WinGetPackage -Context $Context -Id $item.install.id -Update
            }
        }
        default { Invoke-CatalogItem -Context $Context -Item $item }
    }
}
