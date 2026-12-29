BeforeAll { . (Join-Path $PSScriptRoot 'TestHelpers.ps1') }

Describe 'Invoke-CatalogItem' {
    BeforeEach {
        Reset-TestState
        $context = Get-TestContext
        $item = Get-TestItem
        $marker = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        $create = { Write-TestFile $marker 'x' }
        $exists = { Test-Path -LiteralPath $marker }
        function Get-Only { $context.State.Results.Count | Should -Be 1; $context.State.Results[0] }
    }

    It 'installs, verifies, and says nothing on the pipeline' {
        Invoke-CatalogItem -Context $context -Item $item -Install $create -Test $exists | Should -BeNullOrEmpty
        (Get-Only).status | Should -Be 'installed'
    }

    It 'leaves an item that is already there alone' {
        Invoke-CatalogItem -Context $context -Item $item -Test { $true } -Install { throw 'must not run' }
        (Get-Only).status | Should -Be 'already-present'
    }

    It 'turns a throw into a failure and lets the next item run' {
        Invoke-CatalogItem -Context $context -Item $item -Test { $false } -Install { throw 'disk on fire' }
        (Get-Only).status | Should -Be 'failed'
        $context.State.Results[0].message | Should -Be 'disk on fire'
        Invoke-CatalogItem -Context $context -Item $item -Install $create -Test $exists
        $context.State.Results[1].status | Should -Be 'installed'
    }

    It 'does not claim success for something it cannot find afterwards' {
        Invoke-CatalogItem -Context $context -Item $item -Test { $false } -Install { 'done!' }
        (Get-Only).status | Should -Be 'failed'
    }

    It 'accepts an unverifiable result only when a restart is pending' {
        Invoke-CatalogItem -Context $context -Item $item -Test { $false } -Install { Set-RebootRequired -Context $context }
        (Get-Only).status | Should -Be 'installed'
        $context.State.RebootRequired | Should -BeTrue
        Invoke-CatalogItem -Context $context -Item $item -Test { $false } -Install { }
        $context.State.Results[1].status | Should -Be 'failed' -Because 'the restart belongs to the earlier item'
        $context.State.RebootRequired | Should -BeTrue
    }

    It 'ignores booleans from helpers and native output, but honours a returned status' {
        Invoke-CatalogItem -Context $context -Item $item -Test $exists -Install { & $create; 'text'; $false }
        (Get-Only).status | Should -Be 'installed'
        Invoke-CatalogItem -Context $context -Item $item -Test { $false } -Install { New-ItemResult -Status skipped -Message 'why' }
        $context.State.Results[1].status | Should -Be 'skipped'
    }

    It 'reports an item that does not apply, before asking for admin rights' {
        $item.requiresAdmin = $true
        Invoke-CatalogItem -Context $context -Item $item -Test { New-ItemResult -Status skipped -Message 'n/a' } -Install { throw 'no' }
        (Get-Only).status | Should -Be 'skipped'
    }

    It 'neither probes nor changes user-level items when elevated as someone else' {
        $context.ElevatedAsOtherUser = $true; $context.IsAdmin = $true
        Invoke-CatalogItem -Context $context -Item $item -Test { throw 'must not probe' } -Install { throw 'must not run' }
        (Get-Only).status | Should -Be 'skipped'
        $context.State.Results[0].message | Should -Match 'your own account'
        $item.requiresAdmin = $true
        Invoke-CatalogItem -Context $context -Item $item -Test $exists -Install $create
        $context.State.Results[1].status | Should -Be 'installed'
        $context.Mode = 'audit'; $item.requiresAdmin = $false
        Invoke-CatalogItem -Context $context -Item $item -Test { $true }
        $context.State.Results[2].status | Should -Be 'unknown'
    }

    It 'carries on when it cannot tell who is signed in' {
        $context.ElevatedAsOtherUser = $null
        Invoke-CatalogItem -Context $context -Item $item -Install $create -Test $exists
        (Get-Only).status | Should -Be 'installed'
    }

    It 'reports needs-admin without trying' {
        $item.requiresAdmin = $true
        Invoke-CatalogItem -Context $context -Item $item -Test { $false } -Install { throw 'must not run' }
        (Get-Only).status | Should -Be 'needs-admin'
    }

    It 'plans in a dry run without running anything' {
        $context.DryRun = $true
        Invoke-CatalogItem -Context $context -Item $item -Test { $false } -Install { throw 'must not run' }
        (Get-Only).status | Should -Be 'planned'
    }

    It 'updates what is there, and skips what is not' {
        $context.Mode = 'update'
        Invoke-CatalogItem -Context $context -Item $item -Test { $true } -Install { throw 'no' } -Update { }
        Invoke-CatalogItem -Context $context -Item $item -Test { $false } -Install { throw 'no' } -Update { throw 'no' }
        Invoke-CatalogItem -Context $context -Item $item -Test { $true } -Install { throw 'no' }
        $context.State.Results | ForEach-Object { $_.status } | Should -Be @('updated', 'skipped', 'already-present')
    }

    It 'only looks, in audit mode' {
        $context.Mode = 'audit'; $context.DryRun = $true
        Invoke-CatalogItem -Context $context -Item $item -Test { $true } -Install { throw 'no' }
        Invoke-CatalogItem -Context $context -Item $item -Test { $false }
        Invoke-CatalogItem -Context $context -Item $item -Test { throw 'broken probe' }
        $context.State.Results | ForEach-Object { $_.status } | Should -Be @('installed', 'missing', 'unknown')
    }

    It 'uses the declared fallback when the first method fails' {
        $item.install = [PSCustomObject]@{ method = 'winget'; id = 'A.B'; fallback = [PSCustomObject]@{ method = 'npm'; package = 'ab' } }
        $item.check = [PSCustomObject]@{ paths = @('%WINDEV_MARKER%') }
        $env:WINDEV_MARKER = $marker
        Mock Install-WinGetPackage { New-ItemResult -Status failed -Message 'nope' }
        Mock Install-NpmPackage { Write-TestFile $marker 'x'; New-ItemResult -Status installed }
        Mock Test-WinGetPackageInstalled { $false }
        Mock Get-WinGetInstalledPackage { $null }
        Invoke-CatalogItem -Context $context -Item $item
        $env:WINDEV_MARKER = $null
        (Get-Only).status | Should -Be 'installed'
    }

    It 'emits ITEM_START and ITEM_DONE for the app' {
        $script:events = New-Object System.Collections.ArrayList
        Mock Write-StdoutLine { [void]$script:events.Add($Line) }
        $env:WINDEV_GUI_MODE = '1'
        try { Invoke-CatalogItem -Context $context -Item $item -Test { $true } } finally { $env:WINDEV_GUI_MODE = $null }
        $script:events[0] | Should -BeExactly '@@WINDEV_ITEM_START@@{"id":"demo","component":"shelltools","side":"windows"}'
        $done = ConvertFrom-Json ($script:events[1] -replace '^@@WINDEV_ITEM_DONE@@')
        $done.PSObject.Properties.Name | Should -Be @('id', 'component', 'side', 'status', 'message')
    }
}

Describe 'Get-ItemPresence' {
    BeforeEach { Reset-TestState; $context = Get-TestContext }

    It 'does not treat an undefined %VAR% as a match, and says unknown without any check' {
        $item = Get-TestItem @{ check = [PSCustomObject]@{ paths = @('%NO_SUCH_VARIABLE%') } }
        (Get-ItemPresence -Context $context -Item $item).Present | Should -BeFalse
        (Get-ItemPresence -Context $context -Item (Get-TestItem)).Present | Should -BeNullOrEmpty
    }

    It 'says unknown when WinGet is there but gives no answer, and missing when there is no WinGet' {
        $item = Get-TestItem @{ check = [PSCustomObject]@{ command = 'no-such-command' }; install = [PSCustomObject]@{ method = 'winget'; id = 'A.B' } }
        Mock Test-WinGetPackageInstalled { $null }
        Mock Get-WinGetInstalledPackage { $null }
        $global:WinDevState.WinGet = [PSCustomObject]@{ Available = $true; Version = [version]'1.9'; Message = '' }
        (Get-ItemPresence -Context $context -Item $item).Present | Should -Be $null
        $global:WinDevState.WinGet = [PSCustomObject]@{ Available = $false; Version = $null; Message = '' }
        (Get-ItemPresence -Context $context -Item $item).Present | Should -Be $false
    }

    It 'counts a WinGet package that is not on PATH' {
        $item = Get-TestItem @{ check = [PSCustomObject]@{ command = 'no-such-command' }; install = [PSCustomObject]@{ method = 'winget'; id = 'A.B' } }
        $global:WinDevState.WinGetInstalled = @{ 'A.B' = '1.2' }
        $seen = Get-ItemPresence -Context $context -Item $item
        $seen.Present | Should -BeTrue
        $seen.Version | Should -Be '1.2'
    }
}
