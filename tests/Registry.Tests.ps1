# Changes the real user environment and puts it back. Only for disposable CI machines.
BeforeDiscovery { $skip = -not ($env:GITHUB_ACTIONS -eq 'true' -and $env:OS -eq 'Windows_NT') }
BeforeAll {
    . (Join-Path $PSScriptRoot 'TestHelpers.ps1')
    Reset-TestState
}

Describe 'The real user PATH' -Skip:$skip {
    BeforeAll {
        $original = Get-EnvRegistryEntry -Name 'Path'
        $savedPath = $env:PATH
    }
    AfterAll {
        $env:PATH = $savedPath
        $key = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey('Environment', $true)
        try {
            if ($null -eq $original) { $key.DeleteValue('Path', $false) }
            else { $key.SetValue('Path', $original.Value, [Microsoft.Win32.RegistryValueKind]$original.Kind) }
            $key.DeleteValue('WINDEV_TEST', $false)
        } finally { $key.Close() }
        $restored = Get-EnvRegistryEntry -Name 'Path'
        if ("$($restored.Value)|$($restored.Kind)" -cne "$($original.Value)|$($original.Kind)") { throw 'PATH was not restored.' }
    }

    It 'keeps %VAR% entries and the value type through a round trip' {
        $context = Get-TestContext
        Set-EnvRegistryEntry -Name 'Path' -Value '%USERPROFILE%\windev-a;C:\windev-b' -Kind ExpandString
        Add-UserPathEntry -Context $context -Entry 'C:\windev-c' | Should -BeTrue
        $entry = Get-EnvRegistryEntry -Name 'Path'
        $entry.Value | Should -BeExactly '%USERPROFILE%\windev-a;C:\windev-b;C:\windev-c'
        $entry.Kind | Should -Be 'ExpandString'
        Add-UserPathEntry -Context $context -Entry "$env:USERPROFILE\windev-a" | Should -BeFalse
        [Environment]::GetEnvironmentVariable('Path', 'User') | Should -Be "$env:USERPROFILE\windev-a;C:\windev-b;C:\windev-c"
        $env:PATH | Should -Match 'C:\\windev-c'
    }

    It 'gives a new session the variables an earlier run saved' {
        [void](Set-UserEnvVar -Context (Get-TestContext) -Name 'WINDEV_TEST' -Value 'saved')
        Remove-Item Env:WINDEV_TEST
        Update-SessionEnvironment
        $env:WINDEV_TEST | Should -Be 'saved'
        Remove-Item Env:WINDEV_TEST
    }
}
