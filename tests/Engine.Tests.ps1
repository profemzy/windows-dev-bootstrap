BeforeAll {
    . (Join-Path $PSScriptRoot 'TestHelpers.ps1')
    $savedEnvironment = @{ LOCALAPPDATA = $env:LOCALAPPDATA; USERPROFILE = $env:USERPROFILE; HOME = $env:HOME }

    # A miniature copy of the repository whose items succeed, fail or misbehave on demand.
    $repo = Join-Path $TestDrive 'repo'
    foreach ($folder in 'config', 'scripts') { [void](New-Item -ItemType Directory -Path "$repo/$folder" -Force) }
    Copy-Item (Join-Path $RepoRoot 'lib') $repo -Recurse
    Copy-Item (Join-Path $RepoRoot 'Install-All.ps1') $repo
    function Get-FakeItem {
        param($Id, $Component, $Admin = $false)
        @{ id = $Id; component = $Component; kind = 'setting'; name = $Id; description = 'x'; group = 'x'; default = $true; requiresAdmin = $Admin; install = @{ method = 'builtin' } }
    }
    $fake = @{
        schemaVersion = 1
        components    = @(
            @{ id = 'one'; order = 1; name = 'Premi' + [char]0xE8 + 're'; category = 'Core'; description = 'x'; script = 'scripts/one.ps1' }
            @{ id = 'two'; order = 2; name = 'Two'; category = 'Core'; description = 'x'; script = 'scripts/two.ps1' }
            @{ id = 'crash'; order = 3; name = 'Crash'; category = 'Core'; description = 'x'; script = 'scripts/crash.ps1' }
            @{ id = 'reboot'; order = 4; name = 'Reboot'; category = 'Core'; description = 'x'; script = 'scripts/reboot.ps1' }
        )
        items         = @(
            (Get-FakeItem 'good' 'one'), (Get-FakeItem 'admin' 'one' $true), (Get-FakeItem 'bad' 'two'), (Get-FakeItem 'after-bad' 'two')
            (Get-FakeItem 'crash-first' 'crash'), (Get-FakeItem 'crash-second' 'crash'), (Get-FakeItem 'restart' 'reboot')
        )
        profiles      = @(@{ id = 'dev'; name = 'Dev'; description = 'x'; components = @('one') })
    }
    Write-TestFile "$repo/config/catalog.json" (ConvertTo-AsciiJson -InputObject $fake)
    $head = "param([PSCustomObject]`$Context)`n. (Join-Path (Split-Path -Parent `$PSScriptRoot) 'lib/Common.ps1')`n`$Base = Join-Path (Get-LocalAppData) 'made'`n"
    $each = "foreach (`$item in `$Context.Items) { `$f = `"`$Base-`$(`$item.id)`"; Invoke-CatalogItem -Context `$Context -Item `$item -Test { Test-Path `$f } -Install { if (`$item.id -eq 'bad') { throw 'broken' }; [System.IO.File]::WriteAllText(`$f, 'x') } }"
    Write-TestFile "$repo/scripts/one.ps1" "$head'stray output'; $each"
    Write-TestFile "$repo/scripts/two.ps1" "$head$each"
    Write-TestFile "$repo/scripts/crash.ps1" "$head Invoke-CatalogItem -Context `$Context -Item `$Context.Items[0] -Test { `$true }; throw 'script exploded'"
    Write-TestFile "$repo/scripts/reboot.ps1" "$head Invoke-CatalogItem -Context `$Context -Item `$Context.Items[0] -Test { `$false } -Install { Set-RebootRequired -Context `$Context }"

    function Invoke-Engine {
        # Runs Install-All.ps1 as the desktop app does: a separate process with its output captured.
        param([string[]]$Arguments, [string]$Script = "$repo/Install-All.ps1", [switch]$Gui)
        $env:WINDEV_GUI_MODE = $null
        if ($Gui) { $env:WINDEV_GUI_MODE = '1' }
        $errorFile = Join-Path $TestDrive 'stderr.txt'
        try {
            $ErrorActionPreference = 'Continue'
            $lines = @(& $PowerShellPath -NoProfile -ExecutionPolicy Bypass -File $Script @Arguments 2>$errorFile)
            return [PSCustomObject]@{ Lines = $lines; ExitCode = $LASTEXITCODE; Text = $lines -join "`n"; Error = [string](Get-Content $errorFile -Raw) }
        } finally { $env:WINDEV_GUI_MODE = $null }
    }
    function Get-EngineEvent {
        param($Run, [string]$Type)
        $Run.Lines | Where-Object { $_ -match "^@@WINDEV_$Type@@" } | ForEach-Object { ConvertFrom-Json ($_ -replace '^@@WINDEV_[A-Z_]+@@') }
    }
    function New-Home {
        $folder = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        [void](New-Item -ItemType Directory -Path $folder)
        $env:LOCALAPPDATA = $folder; $env:USERPROFILE = $folder
        return $folder
    }
}
AfterAll {
    foreach ($name in $savedEnvironment.Keys) { [Environment]::SetEnvironmentVariable($name, $savedEnvironment[$name]) }
    Reset-TestState
}

Describe 'Invoke-BootstrapRun' {
    BeforeEach {
        Reset-TestState
        $folder = New-Home
        $catalog = Import-Catalog "$repo/config/catalog.json"
        function Invoke-Run {
            param([string]$Components, [switch]$DryRun)
            $config = Resolve-Config -Explicit @{ components = $Components; devDrive = 'none' }
            $script:context = New-BootstrapContext -RepoRoot $repo -Config $config -DryRun:$DryRun -NonInteractive
            $script:context.IsAdmin = $false
            $script:context.ElevatedAsOtherUser = $false
            Invoke-BootstrapRun -Context $script:context -Selection (Resolve-Selection -Catalog $catalog -Config $config)
        }
        function Get-Status { param($Id) @($script:context.State.Results | Where-Object { $_.id -eq $Id })[0].status }
    }

    It 'returns only the exit code: 0, needing admin included' {
        $code = @(Invoke-Run 'one')
        $code | Should -Be @(0)
        Get-Status 'good' | Should -Be 'installed'
        Get-Status 'admin' | Should -Be 'needs-admin'
    }

    It 'returns 2 when an item fails, and still runs the rest' {
        Invoke-Run 'two' | Should -Be 2
        Get-Status 'after-bad' | Should -Be 'installed'
    }

    It 'fails the items a crashed script never reached, and keeps those it finished' {
        Invoke-Run 'crash' | Should -Be 2
        Get-Status 'crash-first' | Should -Be 'already-present'
        Get-Status 'crash-second' | Should -Be 'failed'
    }

    It 'returns 3010 for a restart, but 2 when something also failed' {
        Invoke-Run 'reboot' | Should -Be 3010
        Invoke-Run 'reboot,two' | Should -Be 2
    }

    It 'changes nothing the second time' {
        [void](Invoke-Run 'one')
        [void](Invoke-Run 'one')
        Get-Status 'good' | Should -Be 'already-present'
    }

    It 'writes a report and a log' {
        [void](Invoke-Run 'two')
        $run = Get-ChildItem (Join-Path $folder 'WinDevBootstrap/runs') | Select-Object -First 1
        $report = ConvertFrom-Json (Read-TextFile (Join-Path $run.FullName 'report.json'))
        $report.exitCode | Should -Be 2
        $report.counts.failed | Should -Be 1
        @($report.items).Count | Should -Be 2
        Read-TextFile (Join-Path $run.FullName 'run.log') | Should -Match 'broken'
    }

    It 'writes nothing at all in a dry run' {
        Invoke-Run 'one,two,reboot' -DryRun | Should -Be 0
        Get-Status 'bad' | Should -Be 'planned'
        @(Get-ChildItem $folder -Recurse -Force).Count | Should -Be 0
    }
}

Describe 'Install-All.ps1 as a process' {
    BeforeEach { $folder = New-Home }

    It 'speaks the event protocol, in ASCII, once per event' {
        $run = Invoke-Engine -Gui -Arguments @('-Components', 'one,two', '-DevDrive', 'none', '-DryRun', '-NonInteractive')
        $run.ExitCode | Should -Be 0
        $events = @($run.Lines | Where-Object { $_ -like '@@WINDEV_*' })
        ($events -join '') | Should -Not -Match '[^\x00-\x7E]'
        $events | ForEach-Object { ($_ -split '@@')[1] -replace '^WINDEV_' } | Should -Be @(
            'PLAN', 'STEP_START', 'ITEM_START', 'ITEM_DONE', 'ITEM_START', 'ITEM_DONE', 'STEP_DONE',
            'STEP_START', 'ITEM_START', 'ITEM_DONE', 'ITEM_START', 'ITEM_DONE', 'STEP_DONE', 'SUMMARY')
        $plan = Get-EngineEvent $run 'PLAN'
        $plan.components | Should -Be @('one', 'two')
        @($plan.items).Count | Should -Be 4
        $plan.dryRun | Should -BeTrue
        $step = @(Get-EngineEvent $run 'STEP_START')[0]
        $step.name | Should -BeExactly "Premi$([char]0xE8)re"
        $step.index | Should -Be 1
        $step.total | Should -Be 2
        $summary = Get-EngineEvent $run 'SUMMARY'
        $summary.exitCode | Should -Be 0
        $summary.reportPath | Should -BeNullOrEmpty
    }

    It 'exits 1 on <problem>, still ending with a SUMMARY' -ForEach @(
        @{ problem = 'an unknown component'; arguments = @('-Components', 'nope', '-DryRun') }
        @{ problem = 'an unknown profile'; arguments = @('-Profile', 'nope', '-DryRun') }
        @{ problem = 'a missing config file'; arguments = @('-ConfigFile', 'nope.json', '-DryRun') }
        @{ problem = '-Json without audit'; arguments = @('-Json') }
    ) {
        $run = Invoke-Engine -Arguments $arguments -Gui
        $run.ExitCode | Should -Be 1
        (Get-EngineEvent $run 'SUMMARY').exitCode | Should -Be 1
    }

    It 'reads prompt replies from a real pipe' {
        $ask = Join-Path $TestDrive 'ask.ps1'
        Write-TestFile $ask ". '$RepoRoot/lib/Common.ps1'; `$c = [PSCustomObject]@{ NonInteractive = `$false; DryRun = `$false }; foreach (`$i in 1..3) { `"answer=`$(Confirm-Action -Context `$c -Prompt 'q' -DefaultYes)`" }"
        $env:WINDEV_GUI_MODE = '1'
        try { $lines = @('p7 n', 'p1 y', 'p2 n' | & $PowerShellPath -NoProfile -ExecutionPolicy Bypass -File $ask) } finally { $env:WINDEV_GUI_MODE = $null }
        @($lines | Where-Object { $_ -like 'answer=*' }) | Should -Be @('answer=True', 'answer=False', 'answer=False')
    }

    It 'prints exactly one JSON document for an audit, and writes nothing' {
        $run = Invoke-Engine -Arguments @('-Mode', 'audit', '-Json')
        $run.ExitCode | Should -Be 0
        $run.Lines.Count | Should -Be 1
        $audit = ConvertFrom-Json $run.Lines[0]
        $audit.schemaVersion | Should -Be 1
        ($audit.items | Where-Object { $_.id -eq 'crash-second' }).status | Should -Be 'unknown'
        if (-not $audit.system.elevatedAsOtherUser) {
            ($audit.items | Where-Object { $_.id -eq 'crash-first' }).status | Should -Be 'installed'
            ($audit.items | Where-Object { $_.id -eq 'good' }).status | Should -Be 'missing'
        }
        foreach ($name in 'osName', 'osVersion', 'build', 'architecture', 'memoryGb', 'hostname', 'username', 'isAdmin', 'elevatedAsOtherUser', 'powershellVersion', 'wingetVersion', 'wingetFound', 'developerMode', 'longPaths', 'sshAgentRunning', 'rebootPending', 'drives', 'wsl') {
            $audit.system.PSObject.Properties.Name | Should -Contain $name
        }
        Test-Path (Join-Path $folder 'WinDevBootstrap') | Should -BeFalse
    }
}

Describe 'The real repository' {
    BeforeEach { $folder = New-Home; $env:HOME = $folder }

    It 'previews the <name> profile without errors or changes' -ForEach @(@{ name = 'minimal' }, @{ name = 'full' }) {
        $run = Invoke-Engine -Script (Join-Path $RepoRoot 'Install-All.ps1') -Gui -Arguments @('-Profile', $name, '-DryRun', '-NonInteractive')
        $run.ExitCode | Should -Be 0 -Because $run.Text
        @(Get-EngineEvent $run 'ITEM_DONE' | Where-Object { $_.status -eq 'failed' }).Count | Should -Be 0
        $planned = @((Get-EngineEvent $run 'PLAN').items | ForEach-Object { $_.id })
        @(Get-EngineEvent $run 'ITEM_DONE' | ForEach-Object { $_.id }) | Should -Be $planned
        # PowerShell and WinGet keep caches of their own here, so look for what the engine would write.
        foreach ($path in 'WinDevBootstrap', 'Programs', 'Projects', '.bashrc', '.bash_profile', '.gitconfig', '.wslconfig', '.config/windev-bootstrap', '.config/starship.toml') {
            Join-Path $folder $path | Should -Not -Exist
        }
    }

    It 'audits every catalog item' {
        $run = Invoke-Engine -Script (Join-Path $RepoRoot 'Install-All.ps1') -Arguments @('-Mode', 'audit', '-Json')
        $run.ExitCode | Should -Be 0
        $catalog = Import-Catalog (Join-Path $RepoRoot 'config/catalog.json')
        $items = @((ConvertFrom-Json $run.Text).items)
        $items | ForEach-Object { $_.id } | Should -Be @($catalog.items | Where-Object { $_.place -ne 'wsl-mode' } | ForEach-Object { $_.id })
        $items | ForEach-Object { $_.side } | Select-Object -Unique | Should -Be 'windows'
    }
}
