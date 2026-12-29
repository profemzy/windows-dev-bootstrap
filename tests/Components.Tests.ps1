# Component scripts with everything around them mocked.
BeforeAll {
    . (Join-Path $PSScriptRoot 'TestHelpers.ps1')
    $catalog = Import-Catalog (Join-Path $RepoRoot 'config/catalog.json')
    # Stand-ins, so the same mocks work where these Windows commands do not exist.
    Set-Item -Path Function:Get-CimInstance -Value { param($ClassName, $Filter) }
    function Get-WindowsOptionalFeature { param([switch]$Online, $FeatureName) }
    function Enable-WindowsOptionalFeature { param([switch]$Online, $FeatureName, [switch]$All, [switch]$NoRestart) }
    function Invoke-Mocked {
        param([string]$Script, [string[]]$Id, [hashtable]$Override = @{})
        $values = @{ IsAdmin = $true; Items = @($catalog.items | Where-Object { $Id -contains $_.id }) }
        foreach ($key in $Override.Keys) { $values[$key] = $Override[$key] }
        $script:context = Get-TestContext $values
        & (Get-ScriptBody $Script) -Context $script:context | Out-Null
        $status = @{}
        foreach ($entry in $script:context.State.Results) { $status[$entry.id] = $entry.status }
        return $status
    }
}

Describe '11: WSL' {
    BeforeEach {
        Reset-TestState
        $wslItems = 'wsl', 'wsl-distro', 'wsl-toolset'
        $script:package = $false; $script:feature = 2; $script:distros = @(); $script:calls = New-Object System.Collections.ArrayList
        $script:installResult = 'installed'; $script:restart = $true; $script:runsAs = 2
        Mock Test-CommandExists { $true }   # The placeholder wsl.exe is on every PC.
        Mock Test-WslPackageInstalled { $script:package }
        Mock Get-WslDistro { $script:distros | ForEach-Object { [PSCustomObject]@{ Name = $_; Version = $script:runsAs; IsDefault = $true } } }
        Mock Get-CimInstance { [PSCustomObject]@{ InstallState = $script:feature } }
        Mock Get-WindowsOptionalFeature { [PSCustomObject]@{ State = $(if ($script:feature -eq 1) { 'Enabled' } else { 'Disabled' }) } }
        Mock Enable-WindowsOptionalFeature { [PSCustomObject]@{ RestartNeeded = $script:restart } }
        Mock Install-WinGetPackage {
            if ($script:installResult -eq 'installed') { $script:package = $true }
            New-ItemResult -Status $script:installResult -Message 'from winget'
        }
        Mock Get-UserEnvVar { 'Ubuntu' }
        Mock Update-SessionPath { }
        Mock Invoke-Native {
            if (-not $script:package) { throw 'The placeholder wsl.exe was started.' }
            [void]$script:calls.Add($ArgumentList -join ' ')
            if ($ArgumentList -contains '--install') { $script:distros = @('Ubuntu') }
            [PSCustomObject]@{ ExitCode = 0; Output = '' }
        }
    }

    It 'never starts the placeholder wsl.exe in a <mode>' -ForEach @(@{ mode = 'audit' }, @{ mode = 'dry run' }) {
        $override = @{ DryRun = $true }
        if ($mode -eq 'audit') { $override.Mode = 'audit' }
        $status = Invoke-Mocked '11-Setup-DockerCli-WSL.ps1' $wslItems $override
        $expected = 'planned'
        if ($mode -eq 'audit') { $expected = 'missing' }
        foreach ($id in $wslItems) { $status[$id] | Should -Be $expected }
        Should -Invoke Invoke-Native -Times 0 -Exactly
    }

    It 'asks for a restart and leaves the distribution for the next run' {
        $status = Invoke-Mocked '11-Setup-DockerCli-WSL.ps1' $wslItems
        $status['wsl'] | Should -Be 'installed'
        $status['wsl-distro'] | Should -Be 'skipped'
        $status['wsl-toolset'] | Should -Be 'skipped'
        $script:context.State.RebootRequired | Should -BeTrue
        Should -Invoke Invoke-Native -Times 0 -Exactly
    }

    It 'still reports the restart when the WSL package then fails' {
        $script:installResult = 'failed'
        $status = Invoke-Mocked '11-Setup-DockerCli-WSL.ps1' 'wsl'
        $status['wsl'] | Should -Be 'failed'
        $script:context.State.RebootRequired | Should -BeTrue
    }

    It 'goes straight on to the distribution when no restart is needed' {
        $script:restart = $false
        Mock Enable-WindowsOptionalFeature { $script:feature = 1; [PSCustomObject]@{ RestartNeeded = $false } }
        $status = Invoke-Mocked '11-Setup-DockerCli-WSL.ps1' 'wsl', 'wsl-distro'
        $status['wsl'] | Should -Be 'installed'
        $status['wsl-distro'] | Should -Be 'installed'
        $script:calls | Should -Contain '--install --distribution Ubuntu --no-launch'
        $script:context.State.RebootRequired | Should -BeFalse
    }

    It 'installs nothing when the distribution is already there' {
        $script:package = $true; $script:feature = 1; $script:distros = @('Debian', 'Ubuntu')
        $status = Invoke-Mocked '11-Setup-DockerCli-WSL.ps1' $wslItems
        foreach ($id in $wslItems) { $status[$id] | Should -Be 'already-present' }
        Should -Invoke Install-WinGetPackage -Times 0
        $script:calls | Where-Object { $_ -match '--install' } | Should -BeNullOrEmpty
    }

    It 'applies WSL <version> when WSL was already on the PC' -ForEach @(@{ version = 1 }, @{ version = 2 }) {
        $script:package = $true; $script:feature = 1; $script:runsAs = $version
        $config = Get-DefaultConfig
        $config['distroName'] = 'Ubuntu'
        $config['wslVersion'] = $version
        $status = Invoke-Mocked '11-Setup-DockerCli-WSL.ps1' 'wsl', 'wsl-distro' @{ Config = [PSCustomObject]$config }
        $status['wsl'] | Should -Be 'already-present'
        $status['wsl-distro'] | Should -Be 'installed'
        $changes = @($script:calls | Where-Object { $_ -match '--set-default|--install' })
        $changes | Should -Be @("--set-default-version $version", '--install --distribution Ubuntu --no-launch')
    }

    It 'waits for a distribution that Windows has not finished installing' {
        $script:package = $true; $script:feature = 1
        Mock Test-WslDistroUnfinished { $true }
        (Invoke-Mocked '11-Setup-DockerCli-WSL.ps1' 'wsl-distro')['wsl-distro'] | Should -Be 'failed'
        ($script:context.State.Results | Where-Object { $_.id -eq 'wsl-distro' }).message | Should -Match 'wsl --unregister Ubuntu'
        $script:calls | Where-Object { $_ -match '--install' } | Should -BeNullOrEmpty
    }

    It 'prepares the user of a new distribution only with tools in Linux: <toolsIn>' -ForEach @(@{ toolsIn = 'windows' }, @{ toolsIn = 'wsl' }) {
        $script:package = $true; $script:feature = 1
        Mock Test-WslPolicyBlocked { $false }
        Mock Copy-LinuxFile { '/var/lib/windev-bootstrap.12345678' }
        Mock Remove-LinuxFile { }
        Mock Initialize-LinuxSystem { 'sam' }
        $config = Get-DefaultConfig
        $config['distroName'] = 'Ubuntu'
        $config['toolsIn'] = $toolsIn
        (Invoke-Mocked '11-Setup-DockerCli-WSL.ps1' 'wsl-distro' @{ Config = [PSCustomObject]$config })['wsl-distro'] | Should -Be 'installed'
        $times = 0
        if ($toolsIn -eq 'wsl') { $times = 1 }
        Should -Invoke Initialize-LinuxSystem -Times $times -Exactly
        Should -Invoke Remove-LinuxFile -Times $times -Exactly
        (Get-RunChange -Context $script:context).createdDistribution | Should -Be 'Ubuntu'
    }

    It 'installs nothing when a policy forbids WSL' {
        Mock Test-WslPolicyBlocked { $true }
        $status = Invoke-Mocked '11-Setup-DockerCli-WSL.ps1' 'wsl', 'wsl-distro'
        $status['wsl'] | Should -Be 'failed'
        Should -Invoke Enable-WindowsOptionalFeature -Times 0 -Exactly
    }

    It 'leaves an existing .wslconfig alone, and asks for mirrored networking only for the Chrome link' {
        $saved = $env:USERPROFILE
        $env:USERPROFILE = $TestDrive
        $file = Join-Path $TestDrive '.wslconfig'
        try {
            Write-TestFile $file "[wsl2]`nmemory=8GB`n"
            (Invoke-Mocked '11-Setup-DockerCli-WSL.ps1' 'wsl-config')['wsl-config'] | Should -Be 'already-present'
            (Invoke-Mocked '11-Setup-DockerCli-WSL.ps1' 'wsl-config' @{ LinuxItems = @('chrome-link') })['wsl-config'] | Should -Be 'skipped'
            Read-TextFile $file | Should -Be "[wsl2]`nmemory=8GB`n"
            Write-TestFile $file "[wsl2]`nnetworkingMode = Mirrored`n"
            (Invoke-Mocked '11-Setup-DockerCli-WSL.ps1' 'wsl-config' @{ LinuxItems = @('chrome-link') })['wsl-config'] | Should -Be 'already-present'
        } finally { $env:USERPROFILE = $saved; Remove-Item $file -Force }
    }

    It 'installs the distribution again after an attempt that did not work, and records only a real one' {
        $script:package = $true; $script:feature = 1; $script:failing = $true
        Mock Invoke-Native -ParameterFilter { $ArgumentList -contains '--install' } {
            if ($script:failing) { return [PSCustomObject]@{ ExitCode = 1; Output = 'No network.' } }
            $script:distros = @('Ubuntu')
            [PSCustomObject]@{ ExitCode = 0; Output = '' }
        }
        (Invoke-Mocked '11-Setup-DockerCli-WSL.ps1' 'wsl-distro')['wsl-distro'] | Should -Be 'failed'
        (Get-RunChange -Context $script:context).createdDistribution | Should -BeNullOrEmpty
        $script:failing = $false
        (Invoke-Mocked '11-Setup-DockerCli-WSL.ps1' 'wsl-distro')['wsl-distro'] | Should -Be 'installed'
        (Get-RunChange -Context $script:context).createdDistribution | Should -Be 'Ubuntu'
    }

    It 'fails when the new distribution ended up on the other WSL version' {
        $script:package = $true; $script:feature = 1; $script:runsAs = 1
        (Invoke-Mocked '11-Setup-DockerCli-WSL.ps1' 'wsl-distro')['wsl-distro'] | Should -Be 'failed'
    }

    It 'leaves an existing WSL 1 distribution alone and says how to convert it' {
        $script:package = $true; $script:feature = 1; $script:runsAs = 1; $script:distros = @('Ubuntu')
        (Invoke-Mocked '11-Setup-DockerCli-WSL.ps1' 'wsl-distro')['wsl-distro'] | Should -Be 'skipped'
        ($script:context.State.Results | Where-Object { $_.id -eq 'wsl-distro' }).message | Should -Match 'wsl --set-version Ubuntu 2'
        $script:calls | Where-Object { $_ -match '--install|--set-version' } | Should -BeNullOrEmpty
    }

    It 'asks for admin rights for the distribution when WSL is not enabled' {
        (Invoke-Mocked '11-Setup-DockerCli-WSL.ps1' 'wsl-distro' @{ IsAdmin = $false })['wsl-distro'] | Should -Be 'needs-admin'
    }

    It 'audits the Docker plugins even though an audit lists every engine' {
        $script:package = $true
        $ids = 'docker-desktop', 'docker-compose', 'docker-buildx'
        $status = Invoke-Mocked '11-Setup-DockerCli-WSL.ps1' $ids @{ Mode = 'audit'; DryRun = $true }
        $status['docker-compose'] | Should -Be 'installed'
        $status['docker-buildx'] | Should -Be 'installed'
        (Invoke-Mocked '11-Setup-DockerCli-WSL.ps1' $ids @{ DryRun = $true })['docker-compose'] | Should -Be 'skipped'
    }
}

Describe 'Get-WslDistro' {
    It 'tells WSL 1 from WSL 2 by the flag, not by the Version value' {
        Mock Test-IsWindows { $true }
        Mock Test-Path { $true }
        Mock Get-RegistryValue { '{b}' }
        Mock Get-ChildItem {
            foreach ($entry in @(@('{a}', 'Old', 7, ''), @('{b}', 'New', 15, 'ubuntu'))) {
                $key = [PSCustomObject]@{ PSChildName = $entry[0]; Values = @{ DistributionName = $entry[1]; Flags = $entry[2]; Version = 2; State = 1; Flavor = $entry[3] } }
                $key | Add-Member -MemberType ScriptMethod -Name GetValue -Value { param($name, $default) if ($this.Values.ContainsKey($name)) { $this.Values[$name] } else { $default } } -PassThru
            }
        }
        $found = @(Get-WslDistro)
        $found.Version | Should -Be @(1, 2)
        $found.IsDefault | Should -Be @($false, $true)
        $found.IsUbuntu | Should -Be @($false, $true)
    }
}

Describe 'Test-WslDistroUnfinished' {
    It 'says <expected> for state <state> of <name>' -ForEach @(
        @{ name = 'Ubuntu'; state = 3; expected = $true }, @{ name = 'Ubuntu'; state = 1; expected = $false }, @{ name = 'Other'; state = 3; expected = $false }
    ) {
        Mock Test-IsWindows { $true }
        Mock Test-Path { $true }
        $key = [PSCustomObject]@{ Values = @{ DistributionName = $name; State = $state } }
        $key | Add-Member -MemberType ScriptMethod -Name GetValue -Value { param($Name, $Default) if ($this.Values.ContainsKey($Name)) { $this.Values[$Name] } else { $Default } }
        Mock Get-ChildItem { $key }
        Test-WslDistroUnfinished -Name 'Ubuntu' | Should -Be $expected
    }
}

Describe 'wsl.exe' {
    It 'is started only by code that first checks for the real one' {
        # Every function that starts it, with where its check is. Add to this list only after making sure.
        $allowed = @('Get-WslInfo', 'Test-WslReady', 'Enable-Wsl', 'Install-Distro', 'Test-WslToolset', 'Install-WslToolset', 'Test-WslDistroRunning', 'Get-WslVersion', 'Stop-WslDistro', 'Invoke-WslStream')
        foreach ($file in @(Get-ChildItem (Join-Path $RepoRoot 'lib'), (Join-Path $RepoRoot 'scripts') -Filter '*.ps1')) {
            $ast = [System.Management.Automation.Language.Parser]::ParseFile($file.FullName, [ref]$null, [ref]$null)
            $uses = $ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.CommandAst] -and $node.GetCommandName() -in @('Invoke-Native', 'Invoke-NativeStream') -and $node.Extent.Text -match 'wsl' }, $true)
            foreach ($use in $uses) {
                $owner = $use.Parent
                while ($null -ne $owner -and $owner -isnot [System.Management.Automation.Language.FunctionDefinitionAst]) { $owner = $owner.Parent }
                $owner.Name | Should -BeIn $allowed
                $owner.Extent.Text | Should -Match 'Test-WslPackageInstalled|Test-WslReady|\$package'
            }
        }
    }
}

Describe '05: Node.js' {
    It 'backs up an existing mise configuration before mise edits it' {
        Reset-TestState
        $saved = @{}
        foreach ($name in 'MISE_GLOBAL_CONFIG_FILE', 'MISE_CONFIG_DIR', 'XDG_CONFIG_HOME', 'USERPROFILE') {
            $saved[$name] = [Environment]::GetEnvironmentVariable($name)
            [Environment]::SetEnvironmentVariable($name, $null)
        }
        try {
            $env:USERPROFILE = Join-Path $TestDrive 'mise-home'
            $config = Join-Path $env:USERPROFILE '.config/mise/config.toml'
            [void](New-Item -ItemType Directory -Path (Split-Path -Parent $config) -Force)
            Write-TestFile $config 'mine'
            $script:node = $false
            Mock Test-CommandExists { if ($Name -eq 'node') { $script:node } else { $true } }
            Mock Add-UserPathEntry { $true }
            Mock Get-UserEnvVar { $null }
            Mock Update-SessionPath { }
            Mock Invoke-Native { Write-TestFile $config 'changed by mise'; $script:node = $true; [PSCustomObject]@{ ExitCode = 0; Output = '' } }
            (Invoke-Mocked '05-Install-Runtimes.ps1' 'node')['node'] | Should -Be 'installed'
        } finally { foreach ($name in $saved.Keys) { [Environment]::SetEnvironmentVariable($name, $saved[$name]) } }
        $manifest = ConvertFrom-Json (Read-TextFile (Join-Path $script:context.BackupDir 'manifest.json'))
        Read-TextFile @($manifest)[0].backup | Should -Be 'mine'
    }
}
