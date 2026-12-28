BeforeAll {
    . (Join-Path $PSScriptRoot 'TestHelpers.ps1')
    Reset-TestState
}

Describe 'User environment' {
    BeforeEach {
        $context = Get-TestContext
        $savedPath = $env:PATH
        $script:registry = @{ User = @{}; Machine = @{} }
        # Mocks do not get the real function's default for -Target.
        Mock Get-EnvRegistryEntry { $script:registry.User[$Name] }
        Mock Get-EnvRegistryEntry { $script:registry.Machine[$Name] } -ParameterFilter { $Target -eq 'Machine' }
        Mock Set-EnvRegistryEntry { $script:registry.User[$Name] = [PSCustomObject]@{ Value = $Value; Kind = $Kind } }
    }
    AfterEach {
        $env:PATH = $savedPath
        Remove-Item Env:WINDEV_TEST -ErrorAction SilentlyContinue
    }

    It 'adds to PATH without expanding %VAR% entries or changing the value type' {
        $script:registry.User.Path = [PSCustomObject]@{ Value = '%USERPROFILE%\bin;C:\Tools'; Kind = 'ExpandString' }
        Add-UserPathEntry -Context $context -Entry 'D:\Tools\bin\' | Should -BeTrue
        $script:registry.User.Path.Value | Should -BeExactly '%USERPROFILE%\bin;C:\Tools;D:\Tools\bin'
        $script:registry.User.Path.Kind | Should -Be 'ExpandString'
        Add-UserPathEntry -Context $context -Entry 'd:\tools\bin' | Should -BeFalse
    }

    It 'keeps a plain string PATH plain, and prepends on request' {
        $script:registry.User.Path = [PSCustomObject]@{ Value = 'C:\Tools'; Kind = 'String' }
        [void](Add-UserPathEntry -Context $context -Entry 'C:\First' -Prepend)
        $script:registry.User.Path.Value | Should -BeExactly 'C:\First;C:\Tools'
        $script:registry.User.Path.Kind | Should -Be 'String'
    }

    It 'sees that an entry is already there through a %VAR%, or in the machine PATH' {
        $env:WINDEV_TEST = 'C:\Base'
        $script:registry.User.Path = [PSCustomObject]@{ Value = '%WINDEV_TEST%\bin'; Kind = 'ExpandString' }
        $script:registry.Machine.Path = [PSCustomObject]@{ Value = 'C:\Windows'; Kind = 'ExpandString' }
        Add-UserPathEntry -Context $context -Entry 'C:\Base\bin' | Should -BeFalse
        Add-UserPathEntry -Context $context -Entry 'C:\Windows' | Should -BeFalse
        Should -Invoke Set-EnvRegistryEntry -Times 0
    }

    It 'Update-SessionPath keeps entries that exist only in this session' {
        $script:registry.User.Path = [PSCustomObject]@{ Value = 'NewFromInstaller'; Kind = 'String' }
        $env:PATH = 'OnlyInSession'
        Update-SessionPath
        $env:PATH -split [regex]::Escape([System.IO.Path]::PathSeparator) | Should -Be @('NewFromInstaller', 'OnlyInSession')
    }

    It 'brings a stale session up to date before a run, keeping what the session already has' {
        $script:registry.User.Path = [PSCustomObject]@{ Value = 'InstalledEarlier'; Kind = 'String' }
        $script:registry.User.WINDEV_TEST = [PSCustomObject]@{ Value = 'D:\Cache\mise'; Kind = 'String' }
        $script:registry.User.WINDEV_TEST_KEPT = [PSCustomObject]@{ Value = 'registry'; Kind = 'String' }
        Mock Get-UserEnvName { 'Path', 'WINDEV_TEST', 'WINDEV_TEST_KEPT' }
        $env:WINDEV_TEST_KEPT = 'session'
        $env:PATH = 'OnlyInSession'
        try {
            [void](New-BootstrapContext -RepoRoot $RepoRoot -Config (Resolve-Config -Explicit @{ devDrive = 'none' }) -DryRun)
            $env:PATH -split [regex]::Escape([System.IO.Path]::PathSeparator) | Should -Be @('InstalledEarlier', 'OnlyInSession')
            $env:WINDEV_TEST | Should -Be 'D:\Cache\mise'
            $env:WINDEV_TEST_KEPT | Should -Be 'session'
        } finally { Remove-Item Env:WINDEV_TEST_KEPT }
    }

    It 'leaves the environment of another account alone' {
        $other = Get-TestContext @{ ElevatedAsOtherUser = $true }
        Add-UserPathEntry -Context $other -Entry 'C:\New' | Should -BeFalse
        Set-UserEnvVar -Context $other -Name WINDEV_TEST -Value 'v' | Should -BeFalse
        Should -Invoke Set-EnvRegistryEntry -Times 0
    }

    It 'PreserveExisting respects a user or machine value' {
        $script:registry.User.CARGO_HOME = [PSCustomObject]@{ Value = 'E:\mine'; Kind = 'String' }
        $script:registry.Machine.GOPATH = [PSCustomObject]@{ Value = 'E:\go'; Kind = 'String' }
        Set-UserEnvVar -Context $context -Name CARGO_HOME -Value 'D:\x' -PreserveExisting | Should -BeFalse
        Set-UserEnvVar -Context $context -Name GOPATH -Value 'D:\x' -PreserveExisting | Should -BeFalse
        Should -Invoke Set-EnvRegistryEntry -Times 0
    }

    It 'sets a variable once, and never in a dry run' {
        Set-UserEnvVar -Context (Get-TestContext @{ DryRun = $true }) -Name WINDEV_TEST -Value 'v' | Should -BeTrue
        Should -Invoke Set-EnvRegistryEntry -Times 0
        $env:WINDEV_TEST | Should -BeNullOrEmpty
        Set-UserEnvVar -Context $context -Name WINDEV_TEST -Value 'v' | Should -BeTrue
        Set-UserEnvVar -Context $context -Name WINDEV_TEST -Value 'v' | Should -BeFalse
        $env:WINDEV_TEST | Should -Be 'v'
    }
}

Describe 'Drives and commands' {
    It 'normalises <text>' -ForEach @(@{ text = 'd' }, @{ text = 'D:' }, @{ text = 'd:\' }) { ConvertTo-DriveLetter $text | Should -BeExactly 'D' }
    It 'rejects <text>' -ForEach @(@{ text = '' }, @{ text = 'DD' }, @{ text = '1' }, @{ text = 'D:\x' }) { { ConvertTo-DriveLetter $text } | Should -Throw }

    It 'does not take an alias for a program' {
        Set-Alias -Name windev-alias -Value Get-Item
        Test-CommandExists 'windev-alias' | Should -BeFalse
    }

    It 'chooses a Dev Drive for auto, nothing for none, and throws for a missing drive' {
        Mock Get-FixedDriveInfo { [PSCustomObject]@{ letter = 'C'; isDevDrive = $false }; [PSCustomObject]@{ letter = 'E'; isDevDrive = $null }; [PSCustomObject]@{ letter = 'F'; isDevDrive = $true } }
        Resolve-DevDriveRoot 'auto' | Should -Be 'F:\'
        Resolve-DevDriveRoot 'none' | Should -BeNullOrEmpty
        Mock Get-DevDriveInfo { [PSCustomObject]@{ Exists = $false } }
        { Resolve-DevDriveRoot 'Q' } | Should -Throw '*does not exist*'
    }

    It 'treats an unknown Dev Drive state as none for auto' {
        Mock Get-FixedDriveInfo { [PSCustomObject]@{ letter = 'E'; isDevDrive = $null } }
        Resolve-DevDriveRoot 'auto' | Should -BeNullOrEmpty
    }
}

Describe 'Confirm-Action' {
    BeforeEach {
        Reset-TestState
        $context = Get-TestContext
        $script:replies = New-Object System.Collections.Queue
        $script:events = New-Object System.Collections.ArrayList
        Mock Read-StdinLine { if ($script:replies.Count) { $script:replies.Dequeue() } else { $null } }
        Mock Write-StdoutLine { [void]$script:events.Add($Line) }
        Mock Write-Host { }
    }
    AfterEach { $env:WINDEV_GUI_MODE = $null }

    It 'answers no at end of input, even when the default is yes' {
        Confirm-Action -Context $context -Prompt 'Big download?' -DefaultYes | Should -BeFalse
        $env:WINDEV_GUI_MODE = '1'
        Confirm-Action -Context $context -Prompt 'Big download?' -DefaultYes | Should -BeFalse
    }

    It 'accepts only the reply that carries its own id' {
        $env:WINDEV_GUI_MODE = '1'
        foreach ($line in 'p99 y', 'y', '', 'p1 maybe', 'p1 n') { $script:replies.Enqueue($line) }
        Confirm-Action -Context $context -Prompt "Continuer l'op$([char]0xE9)ration?" -DefaultYes | Should -BeFalse
        $script:replies.Enqueue('p1 n'); $script:replies.Enqueue('p2 y')
        Confirm-Action -Context $context -Prompt 'Second?' | Should -BeTrue

        $script:events[0] | Should -MatchExactly '^@@WINDEV_PROMPT@@\{'
        $script:events[0] | Should -Not -Match '[^\x00-\x7E]'
        $payload = ConvertFrom-Json ($script:events[0] -replace '^@@WINDEV_PROMPT@@')
        $payload.promptId | Should -Be 'p1'
        $payload.prompt | Should -Be "Continuer l'op$([char]0xE9)ration?"
        $payload.defaultYes | Should -BeTrue
    }

    It 'takes the default for an empty terminal answer, and asks nothing when non-interactive' {
        $script:replies.Enqueue('')
        Confirm-Action -Context $context -Prompt 'x' -DefaultYes | Should -BeTrue
        $quiet = Get-TestContext @{ NonInteractive = $true }
        Confirm-Action -Context $quiet -Prompt 'x' | Should -BeFalse
        Confirm-Action -Context $quiet -Prompt 'x' -DefaultYes | Should -BeTrue
        Should -Invoke Read-StdinLine -Times 1 -Exactly
    }
}

Describe 'Test-ElevatedAsOtherUser' {
    BeforeEach {
        Mock Test-IsWindows { $true }
        Mock Get-ProcessUserSid { 'S-admin' }
    }
    It 'gives <expected> when elevated is <admin> and the session belongs to <session>' -ForEach @(
        @{ admin = $true; session = 'S-user'; expected = $true }
        @{ admin = $true; session = 'S-admin'; expected = $false }
        @{ admin = $true; session = $null; expected = $null }
        @{ admin = $false; session = 'S-user'; expected = $false }
    ) {
        Mock Test-IsAdmin { $admin }
        Mock Get-SessionUser { if ($session) { [PSCustomObject]@{ Name = 'PC\user'; Sid = $session } } }
        Test-ElevatedAsOtherUser | Should -Be $expected
    }
}

Describe 'Git''s home folder' {
    BeforeEach {
        $savedHome = @{}
        foreach ($name in 'HOME', 'HOMEDRIVE', 'HOMEPATH', 'USERPROFILE', 'XDG_CONFIG_HOME', 'GIT_CONFIG_GLOBAL') {
            $savedHome[$name] = [Environment]::GetEnvironmentVariable($name)
            [Environment]::SetEnvironmentVariable($name, $null)
        }
        $env:USERPROFILE = Join-Path $TestDrive 'profile'
        $share = Join-Path $TestDrive 'share'
        [void](New-Item -ItemType Directory -Path $share -Force)
    }
    AfterEach { foreach ($name in $savedHome.Keys) { [Environment]::SetEnvironmentVariable($name, $savedHome[$name]) } }

    It 'follows Git''s order' {
        Get-GitHome | Should -Be $env:USERPROFILE
        $env:HOMEDRIVE = $TestDrive; $env:HOMEPATH = [System.IO.Path]::DirectorySeparatorChar + 'share'
        Get-GitHome | Should -Be $share
        $env:HOMEPATH = [System.IO.Path]::DirectorySeparatorChar + 'unreachable'
        Get-GitHome | Should -Be $env:USERPROFILE
        $env:HOME = 'explicit'
        Get-GitHome | Should -Be 'explicit'
    }

    It 'finds the configuration file Git writes to' {
        $env:HOME = $share
        Get-GitConfigPath | Should -Be (Join-Path $share '.gitconfig')
        $xdg = Join-Path $share '.config/git/config'
        [void](New-Item -ItemType File -Path $xdg -Force)
        (Get-Item (Get-GitConfigPath)).FullName | Should -Be (Get-Item $xdg).FullName
        [void](New-Item -ItemType File -Path (Join-Path $share '.gitconfig'))
        Get-GitConfigPath | Should -Be (Join-Path $share '.gitconfig')
    }

    It 'is used by every script that backs up the Git configuration' {
        foreach ($name in '02-Configure-Windows.ps1', '03-Install-ShellTools.ps1') {
            Read-TextFile (Join-Path $RepoRoot "scripts/$name") | Should -Match 'Backup-UserFile -Context \$Context -Path \(Get-GitConfigPath\)'
        }
    }
}
