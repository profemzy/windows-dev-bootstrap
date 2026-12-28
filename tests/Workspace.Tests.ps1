BeforeAll {
    . (Join-Path $PSScriptRoot 'TestHelpers.ps1')
    Reset-TestState
    $script01 = Join-Path $RepoRoot 'scripts/01-Setup-DevDrive.ps1'
    $catalog = Import-Catalog (Join-Path $RepoRoot 'config/catalog.json')
}

Describe '01-Setup-DevDrive.ps1' {
    BeforeEach {
        $saved = @{ USERPROFILE = $env:USERPROFILE; LOCALAPPDATA = $env:LOCALAPPDATA }
        $folder = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        [void](New-Item -ItemType Directory -Path $folder)
        $env:USERPROFILE = $folder; $env:LOCALAPPDATA = $folder
        $context = Get-TestContext @{ DryRun = $true; Items = @($catalog.items | Where-Object { $_.component -eq 'devdrive' }) }
    }
    AfterEach { foreach ($name in $saved.Keys) { [Environment]::SetEnvironmentVariable($name, $saved[$name]) } }

    It 'skips trust and caches when there is no drive' {
        & $script01 -Context $context
        $status = @{}
        foreach ($entry in $context.State.Results) { $status[$entry.id] = $entry.status }
        $status['dev-drive-trust'] | Should -Be 'skipped'
        $status['package-caches'] | Should -Be 'skipped'
        $status['workspace-dirs'] | Should -Be 'planned'
    }

    It 'plans no variable the user configured, and none that would strand installed toolchains' {
        # Pull the one function out of the script; running the script itself would need a real drive.
        $ast = [System.Management.Automation.Language.Parser]::ParseFile($script01, [ref]$null, [ref]$null)
        foreach ($name in 'Test-ConfigSetting', 'Get-CachePlan') {
            $definition = $ast.Find({ param($node) $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq $name }, $true)
            . ([scriptblock]::Create($definition.Extent.Text))
        }
        Mock Get-EnvRegistryEntry { if ($Name -eq 'GOPATH') { [PSCustomObject]@{ Value = 'E:\go'; Kind = 'String' } } }
        [void](New-Item -ItemType Directory -Path (Join-Path $folder '.cargo'))
        Write-TestFile (Join-Path $folder '.npmrc') "cache=E:\npm`n"
        $Context = Get-TestContext @{ DevDriveRoot = 'D:\' }
        $plan = @{}
        foreach ($entry in Get-CachePlan) { $plan[$entry.Name] = $entry.Path }
        $plan.ContainsKey('GOPATH') | Should -BeFalse
        $plan.ContainsKey('CARGO_HOME') | Should -BeFalse
        $plan.ContainsKey('NPM_CONFIG_CACHE') | Should -BeFalse
        $plan['UV_CACHE_DIR'] | Should -Be 'D:\Cache\uv'
        $plan['MISE_DATA_DIR'] | Should -Be 'D:\Cache\mise\data'
    }

    It 'keeps disk creation out of reach of the engine and the app' {
        foreach ($file in @('Install-All.ps1') + @(Get-ChildItem (Join-Path $RepoRoot 'lib') -Name | ForEach-Object { "lib/$_" })) {
            Read-TextFile (Join-Path $RepoRoot $file) | Should -Not -Match 'InitializeDisk|New-Partition|Format-Volume|Initialize-Disk'
        }
        { & $script01 -Context $context -InitializeDisk 1 -DriveLetter D } | Should -Throw
        $global:WinDevState.EngineActive = $true
        try { { & $script01 -InitializeDisk 1 -DriveLetter D } | Should -Throw '*running this script directly*' } finally { $global:WinDevState.EngineActive = $false }
        $env:WINDEV_GUI_MODE = '1'
        try { { & $script01 -InitializeDisk 1 -DriveLetter D } | Should -Throw '*running this script directly*' } finally { $env:WINDEV_GUI_MODE = $null }
    }
}
