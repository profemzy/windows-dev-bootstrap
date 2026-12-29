# Tools in Linux. The last part runs the real shell code against a fake distribution, which needs a Linux host.
BeforeDiscovery { $noLinux = -not ((Get-Variable -Name IsLinux -ValueOnly -ErrorAction SilentlyContinue) -eq $true) }

BeforeAll {
    . (Join-Path $PSScriptRoot 'TestHelpers.ps1')
    Reset-TestState
    $catalog = Import-Catalog (Join-Path $RepoRoot 'config/catalog.json')
    function New-TestRun {
        param([string[]]$Id = @('ripgrep', 'jq'), [string]$Mode = 'install')
        $script:log = New-Object System.Collections.ArrayList
        New-LinuxRun -Mode $Mode -Id $Id -OnStart { param($Id) [void]$script:log.Add("start $Id") } -OnDone {
            param($Id, $Status, $Message, $Version)
            [void]$script:log.Add("$Id|$Status|$Message|$Version")
        }
    }
}
AfterAll { Reset-TestState }

Describe 'Linux user names' {
    It 'makes <expected> from <windows>' -ForEach @(
        @{ windows = 'Sam'; expected = 'sam' }, @{ windows = 'Sam Doe'; expected = 'sam_doe' }, @{ windows = '1st.User'; expected = 'stuser' }
        @{ windows = ([string][char]0x5F20); expected = 'dev' }, @{ windows = 'root'; expected = 'dev' }
        @{ windows = ''; expected = 'dev' }, @{ windows = ('a' * 40); expected = ('a' * 32) }, @{ windows = '$(reboot);'; expected = 'reboot' }
    ) {
        ConvertTo-LinuxUserName -WindowsName $windows | Should -BeExactly $expected
    }

    It 'keeps the letter of an accented one' {
        # .NET without its language data, as in a small container, drops the letter instead.
        $expected = 'jose'
        if (([string][char]0xE9).Normalize([System.Text.NormalizationForm]::FormD).Length -eq 1) { $expected = 'jos' }
        ConvertTo-LinuxUserName -WindowsName ('Jos' + [char]0xE9) | Should -BeExactly $expected
    }

    It 'accepts <name>: <valid>' -ForEach @(
        @{ name = 'sam'; valid = $true }, @{ name = '_x-1'; valid = $true }, @{ name = 'Sam'; valid = $false }, @{ name = 'root'; valid = $false }
        @{ name = "sam`n"; valid = $false }, @{ name = '-sam'; valid = $false }, @{ name = 'a b'; valid = $false }, @{ name = ''; valid = $false }
    ) {
        Test-LinuxUserName -Name $name | Should -Be $valid
    }
}

Describe 'Read-LinuxLine' {
    BeforeEach { Mock Write-LogLine { [void]$script:lines.Add($Line) }; $script:lines = New-Object System.Collections.ArrayList }

    It 'passes on the start and the result of an item, once each' {
        $run = New-TestRun
        foreach ($line in '@@BOOTSTRAP_ITEM_START@@{"id":"jq"}', '@@BOOTSTRAP_ITEM_START@@{"id":"jq"}', '@@BOOTSTRAP_ITEM_DONE@@{"id":"jq","status":"installed","message":"","version":"1.7"}', '@@BOOTSTRAP_ITEM_DONE@@{"id":"jq","status":"failed","message":"x","version":null}') {
            Read-LinuxLine -Run $run -Line $line
        }
        $script:log | Should -Be @('start jq', 'jq|installed||1.7')
    }

    It 'takes no result from <case>' -ForEach @(
        @{ case = 'an id outside the plan'; line = '@@BOOTSTRAP_ITEM_DONE@@{"id":"vscode","status":"installed","message":""}' }
        @{ case = 'an unknown status'; line = '@@BOOTSTRAP_ITEM_DONE@@{"id":"jq","status":"great","message":""}' }
        @{ case = 'a status of another mode'; line = '@@BOOTSTRAP_ITEM_DONE@@{"id":"jq","status":"missing","message":""}' }
        @{ case = 'an id with odd characters'; line = '@@BOOTSTRAP_ITEM_DONE@@{"id":"jq;x","status":"installed"}' }
        @{ case = 'broken JSON'; line = '@@BOOTSTRAP_ITEM_DONE@@{"id":"jq","status"' }
        @{ case = 'JSON that is not an object'; line = '@@BOOTSTRAP_ITEM_DONE@@["jq"]' }
        @{ case = 'an indented line'; line = ' @@BOOTSTRAP_ITEM_DONE@@{"id":"jq","status":"installed","message":""}' }
        @{ case = 'an event of our own'; line = '@@WINDEV_ITEM_DONE@@{"id":"jq","status":"installed"}' }
    ) {
        $run = New-TestRun
        Read-LinuxLine -Run $run -Line $line
        $script:log.Count | Should -Be 0
        $script:lines.Count | Should -Be 1
        $script:lines[0] | Should -Not -Match '^@@|@@WINDEV_'
    }

    It 'takes no event from the error stream' {
        Read-LinuxLine -Run (New-TestRun) -Line '@@BOOTSTRAP_ITEM_DONE@@{"id":"jq","status":"installed"}' -IsError $true
        $script:log.Count | Should -Be 0
    }

    It 'cleans the message, and shortens it' {
        $message = 'a\u001b[31mb\u202e\nc@@WINDEV_X@@' + ('z' * 900)
        Read-LinuxLine -Run (New-TestRun) -Line ('@@BOOTSTRAP_ITEM_DONE@@{"id":"jq","status":"failed","message":"' + $message + '"}')
        $script:log[0] | Should -Match '^jq\|failed\|abc@ @WINDEV_X@@z+\.\.\.\|$'
        $script:log[0].Length | Should -BeLessThan 530
    }

    It 'remembers a failure of something that an item needs, and the last error' {
        $run = New-TestRun
        Read-LinuxLine -Run $run -Line '@@BOOTSTRAP_ITEM_DONE@@{"id":"mise","status":"failed","message":"no network"}'
        Read-LinuxLine -Run $run -Line '[ERROR] Out of disk space' -IsError $true
        $run.ExtraFailures | Should -Be @('mise: no network')
        $run.LastError | Should -Be 'Out of disk space'
        $script:log.Count | Should -Be 0
    }
}

Describe 'Get-LinuxArgument' {
    BeforeEach { $config = [PSCustomObject](Get-DefaultConfig) }

    It 'gives only the options that the chosen items need' {
        $config.gitUserName = "Sam O'Neil `"x`" `$(id)"; $config.gitUserEmail = 'sam@example.com'
        (Get-LinuxArgument -Config $config -Id @('jq')).Arguments | Should -BeNullOrEmpty
        (Get-LinuxArgument -Config $config -Id @('node', 'python', 'git-identity')).Arguments |
            Should -Be @('--node-version', 'lts', '--python-version', '3.13', '--git-user-name', "Sam O'Neil `"x`" `$(id)", '--git-user-email', 'sam@example.com')
    }

    It 'fails only the item whose setting cannot be used' {
        $config.nodeVersion = '22; reboot'; $config.gitUserEmail = 'nobody'
        $result = Get-LinuxArgument -Config $config -Id @('node', 'python', 'git-identity')
        @($result.Problems.Keys | Sort-Object) | Should -Be @('git-identity', 'node')
        $result.Arguments | Should -Be @('--python-version', '3.13')
    }
}

Describe 'Get-LinuxInstaller' {
    BeforeEach { $folder = Join-Path $TestDrive ([guid]::NewGuid().ToString('N')); New-StubInstaller -Path $folder }

    It 'reads the reviewed files' {
        $installer = Get-LinuxInstaller -Path $folder
        $installer.Files | ForEach-Object { $_.Name } | Should -Be @('apply.sh', 'lib/items.conf')
        $installer.Items | Should -Contain 'ripgrep'
    }

    It 'explains a missing folder' {
        { Get-LinuxInstaller -Path (Join-Path $TestDrive 'nothing') } | Should -Throw "*does not include the Linux installer*"
    }

    It 'refuses <case>' -ForEach @(
        @{ case = 'a changed file'; change = { Write-TestFile "$folder/apply.sh" 'echo changed' }; expected = '*was changed: apply.sh*' }
        @{ case = 'a missing file'; change = { Remove-Item "$folder/lib/items.conf" }; expected = '*items.conf is missing*' }
        @{ case = 'no SOURCE.json'; change = { Remove-Item "$folder/SOURCE.json" }; expected = '*SOURCE.json*' }
        @{ case = 'a path outside the folder'; change = { Write-TestFile "$folder/SOURCE.json" '{"schemaVersion":1,"files":{"../x":"0"}}' }; expected = '*not allowed*' }
        @{ case = 'no apply.sh'; change = { Write-TestFile "$folder/SOURCE.json" '{"schemaVersion":1,"files":{}}' }; expected = '*apply.sh is missing*' }
    ) {
        . $change
        { Get-LinuxInstaller -Path $folder } | Should -Throw $expected
    }
}

Describe 'Invoke-LinuxStep, before Linux is touched' {
    BeforeEach {
        $repo = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        New-StubInstaller -Path "$repo/linux"
        $items = @($catalog.items | Where-Object { $_.id -in 'ripgrep', 'jq' })
        $script:distros = @([PSCustomObject]@{ Name = 'Ubuntu'; Version = 2; IsDefault = $true })
        $script:rootAnswer = [PSCustomObject]@{ ExitCode = 0; TimedOut = $false; Lines = @('0') }
        Mock Test-WslPackageInstalled { $true }
        Mock Test-WslPolicyBlocked { $false }
        Mock Test-WslDistroRunning { $false }
        Mock Get-WslVersion { '3.0.5.0' }
        Mock Get-WslDistro { $script:distros }
        Mock Invoke-Wsl { $script:rootAnswer }
        Mock Copy-LinuxFile { throw 'Linux was touched.' }
        function Invoke-Step {
            param([hashtable]$Override = @{}, [hashtable]$Before = @{}, [switch]$Restart)
            $script:context = Get-TestContext (@{ RepoRoot = $repo } + $Override)
            foreach ($id in $Before.Keys) { [void]$script:context.State.Results.Add([PSCustomObject]@{ id = $id; component = 'wsl-docker-cli'; side = 'windows'; status = $Before[$id]; message = '' }) }
            $script:context.State.RebootRequired = [bool]$Restart
            $script:step = Invoke-LinuxStep -Context $script:context -Items $items -Index 1 -Total 1
            $results = @($script:context.State.Results | Where-Object { $_.side -eq 'wsl' })
            $results.Count | Should -Be 2
            $results | ForEach-Object { $_.component } | Select-Object -Unique | Should -Be 'shelltools'
            return $results[0]
        }
    }

    It 'fails with a clear message without the installer, in a dry run too' {
        Remove-Item "$repo/linux" -Recurse
        foreach ($dry in $true, $false) {
            $result = Invoke-Step @{ DryRun = $dry }
            $result.status | Should -Be 'failed'
            $result.message | Should -Match 'does not include the Linux installer'
            $script:step | Should -Be 'failed'
        }
    }

    It 'skips everything for another administrator' {
        $result = Invoke-Step @{ ElevatedAsOtherUser = $true }
        $result.status | Should -Be 'skipped'
        $script:step | Should -Be 'skipped'
        Should -Invoke Invoke-Wsl -Times 0 -Exactly
    }

    It 'fails when a policy forbids WSL' {
        Mock Test-WslPolicyBlocked { $true }
        (Invoke-Step).message | Should -Match 'policy'
        Should -Invoke Invoke-Wsl -Times 0 -Exactly
    }

    It 'without a distribution: <status> <case>' -ForEach @(
        @{ case = 'in a dry run'; override = @{ DryRun = $true }; before = @{ 'wsl-distro' = 'planned' }; restart = $false; status = 'planned'; message = 'Ubuntu' }
        @{ case = 'before a restart'; override = @{}; before = @{ 'wsl-distro' = 'skipped' }; restart = $true; status = 'skipped'; message = 'Restart Windows' }
        @{ case = 'without administrator rights'; override = @{}; before = @{ wsl = 'needs-admin' }; restart = $false; status = 'skipped'; message = 'result of wsl' }
        @{ case = 'in an update'; override = @{ Mode = 'update' }; before = @{}; restart = $false; status = 'skipped'; message = 'nothing to update' }
        @{ case = 'for no known reason'; override = @{}; before = @{}; restart = $false; status = 'failed'; message = 'not installed' }
    ) {
        $script:distros = @()
        $result = Invoke-Step $override $before -Restart:$restart
        $result.status | Should -Be $status
        $result.message | Should -Match $message
    }

    It 'skips a WSL 1 distribution and says how to convert it' {
        $script:distros[0].Version = 1
        (Invoke-Step).message | Should -Match 'wsl --set-version Ubuntu 2'
    }

    It 'fails when the distribution does not start, but skips when a restart may fix it' {
        $script:rootAnswer = [PSCustomObject]@{ ExitCode = -1; TimedOut = $false; Lines = @('Virtualization is not enabled.') }
        $result = Invoke-Step
        $result.status | Should -Be 'failed'
        $result.message | Should -Match 'does not start: Virtualization'
        (Invoke-Step -Restart).status | Should -Be 'skipped'
    }
}

Describe 'Get-LinuxItemReport' {
    It 'says <expected> <case>, without starting Linux' -ForEach @(
        @{ case = 'without a distribution'; distros = @(); other = $false; expected = 'missing' }
        @{ case = 'for another administrator'; distros = @(); other = $true; expected = 'unknown' }
        @{ case = 'for WSL 1'; distros = @(@{ Name = 'Ubuntu'; Version = 1 }); other = $false; expected = 'unknown' }
        @{ case = 'without the installer'; distros = @(@{ Name = 'Ubuntu'; Version = 2 }); other = $false; expected = 'unknown' }
    ) {
        Mock Get-WslDistro { $distros | ForEach-Object { [PSCustomObject]$_ } }
        Mock Test-WslPackageInstalled { $true }
        Mock Test-WslPolicyBlocked { $false }
        Mock Invoke-Wsl { throw 'started' }
        $context = Get-TestContext @{ RepoRoot = (Join-Path $TestDrive 'nothing'); ElevatedAsOtherUser = $other; Mode = 'audit'; DryRun = $true }
        $report = @(Get-LinuxItemReport -Context $context -Items @($catalog.items | Where-Object { $_.id -eq 'jq' }))
        $report.Count | Should -Be 1
        $report[0].status | Should -Be $expected
        $report[0].side | Should -Be 'wsl'
    }
}

Describe 'A fake distribution' -Skip:$noLinux {
    BeforeEach {
        $savedPath = $env:PATH
        $savedMode = $env:WINDEV_GUI_MODE
        $root = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        foreach ($folder in 'etc', 'bin', 'home', 'var/lib', 'run', 'windows') { [void](New-Item -ItemType Directory -Path "$root/$folder" -Force) }
        Copy-Item (Join-Path $PSScriptRoot 'fixtures/fake-wsl/wsl.exe') "$root/windows/wsl.exe"
        foreach ($name in 'getent', 'adduser', 'usermod', 'passwd', 'cloud-init', 'systemctl') { Copy-Item (Join-Path $PSScriptRoot 'fixtures/fake-wsl/account') "$root/bin/$name" }
        Get-ChildItem "$root/windows", "$root/bin" | ForEach-Object { & chmod 755 $_.FullName }
        Write-TestFile "$root/etc/passwd" "root:x:0:0::$root/root:/bin/bash`nnobody:x:65534:65534::/:/usr/sbin/nologin`n"
        Write-TestFile "$root/etc/group" "root:x:0:`nadm:x:4:`nsudo:x:27:`ndocker:x:999:`n"
        Write-TestFile "$root/calls" ''
        $env:FAKE_WSL = $root
        $env:PATH = "$root/windows:$env:PATH"

        $repo = "$root/repo"
        New-StubInstaller -Path "$repo/linux"
        Mock Test-WslPackageInstalled { $true }
        Mock Test-WslPolicyBlocked { $false }
        Mock Get-WslDistro { [PSCustomObject]@{ Name = 'Ubuntu'; Version = 2; IsDefault = $true } }
        Mock Write-LogWarn { [void]$script:warnings.Add($Message) }
        Mock Write-StdoutLine { [void]$global:WinDevState.TestEvents.Add($Line) }
        $script:warnings = New-Object System.Collections.ArrayList
        $global:WinDevState.TestEvents = New-Object System.Collections.ArrayList
        $script:leftover = $null

        function Stop-Leftover {
            # A whole tree, or its sleep would keep the test run waiting.
            if ($null -ne $script:leftover -and -not $script:leftover.HasExited) { $script:leftover.Kill($true); [void]$script:leftover.WaitForExit(5000) }
        }
        function Add-Person { param([string]$Name, [int]$Id = 1000) [System.IO.File]::AppendAllText("$root/etc/passwd", "${Name}:x:${Id}:${Id}::$root/home/${Name}:/bin/bash`n"); [void](New-Item -ItemType Directory "$root/home/$Name") }
        function Set-DefaultUser { param([string]$Name) Write-TestFile "$root/default" "$Name`n" }
        function Get-Config { if (Test-Path "$root/etc/wsl.conf") { [System.IO.File]::ReadAllText("$root/etc/wsl.conf") } }
        function Invoke-Step {
            param([string[]]$Id, [hashtable]$Override = @{}, [hashtable]$Config = @{})
            $values = Get-DefaultConfig
            $values.distroName = 'Ubuntu'
            $values['toolsIn'] = 'wsl'
            foreach ($key in $Config.Keys) { $values[$key] = $Config[$key] }
            $script:context = Get-TestContext (@{ RepoRoot = $repo; Config = [PSCustomObject]$values } + $Override)
            $script:step = Invoke-LinuxStep -Context $script:context -Items @($catalog.items | Where-Object { $Id -contains $_.id }) -Index 1 -Total 1
            $status = @{}
            foreach ($entry in $script:context.State.Results) { $status[$entry.id] = $entry.status }
            return $status
        }
        function Get-Message { param([string]$Id) ($script:context.State.Results | Where-Object { $_.id -eq $Id }).message }
        function Get-Copy { @(Get-ChildItem "$root/var/lib") }
    }
    AfterEach {
        Stop-Leftover
        $env:PATH = $savedPath
        $env:FAKE_WSL = $null
        $env:WINDEV_GUI_MODE = $savedMode
    }

    It 'creates the user, turns on systemd, installs, and finds everything the second time' {
        $config = @{ linuxUser = 'sam'; nodeVersion = '22'; gitUserName = "Sam O'Neil `$(id) \ x"; gitUserEmail = 'sam@example.com' }
        $status = Invoke-Step 'jq', 'node', 'git-identity' -Config $config
        $status.Values | Select-Object -Unique | Should -Be 'installed'
        $script:step | Should -Be 'done'
        Get-Message 'node' | Should -Be 'node=22'
        Get-Message 'jq' | Should -Be '1.0'
        "$root/home/sam/.windev-stub/jq" | Should -Exist
        Get-Config | Should -Be "[user]`ndefault=sam`n`n[boot]`nsystemd=true`n"
        [System.IO.File]::ReadAllText("$root/groups") | Should -Be "adm sam`nsudo sam`n"
        [System.IO.File]::ReadAllText("$root/calls") | Should -Match '--terminate Ubuntu'
        Get-Copy | Should -BeNullOrEmpty

        Write-TestFile "$root/calls" ''
        [void](New-Item -ItemType Directory "$root/run/systemd/system" -Force)
        (Invoke-Step 'jq', 'node' -Config $config).Values | Select-Object -Unique | Should -Be 'already-present'
        [System.IO.File]::ReadAllText("$root/calls") | Should -Not -Match '--terminate'
        @(Get-ChildItem "$root/etc" -Filter 'wsl.conf*').Count | Should -Be 1
    }

    It 'passes a name with quotes and dollar signs through unchanged' {
        [void](Invoke-Step 'git-identity' -Config @{ linuxUser = 'sam'; gitUserName = "O'Neil `$(id) %PATH% `$HOME" })
        Get-Message 'git-identity' | Should -BeExactly "name=O'Neil `$(id) %PATH% `$HOME"
    }

    It 'keeps the default user and the settings of an existing distribution' {
        Add-Person 'alex'; Set-DefaultUser 'alex'
        $before = "# mine`n[network]`ngenerateHosts = false`n`n[Boot]`ncommand = service x start`n"
        Write-TestFile "$root/etc/wsl.conf" $before
        [void](Invoke-Step 'jq' -Config @{ linuxUser = 'sam' })
        "$root/home/alex/.windev-stub/jq" | Should -Exist
        [System.IO.File]::ReadAllText("$root/etc/passwd") | Should -Not -Match 'sam'
        Get-Config | Should -Be ($before + "systemd=true`n")
        $backup = @(Get-ChildItem "$root/etc" -Filter 'wsl.conf.windev-*')
        $backup.Count | Should -Be 1
        [System.IO.File]::ReadAllText($backup[0].FullName) | Should -Be $before
        $script:warnings -join "`n" | Should -Match 'already has the default user alex'
    }

    It 'respects systemd that was turned off on purpose' {
        Add-Person 'alex'; Set-DefaultUser 'alex'
        Write-TestFile "$root/etc/wsl.conf" "[boot]`nsystemd=false`n"
        (Invoke-Step 'jq')['jq'] | Should -Be 'installed'
        Get-Config | Should -Be "[boot]`nsystemd=false`n"
    }

    It 'replaces a default of root in place' {
        Write-TestFile "$root/etc/wsl.conf" "[user]`nDefault = root`n`n[boot]`nsystemd=true`n"
        [void](Invoke-Step 'jq' -Config @{ linuxUser = 'sam' })
        Get-Config | Should -Be "[user]`ndefault=sam`n`n[boot]`nsystemd=true`n"
    }

    It 'uses the user that exists or that cloud-init makes, instead of a name of its own' {
        [void](New-Item -ItemType Directory "$root/run/systemd/system" -Force)
        [void](New-Item -ItemType Directory "$root/home/casey")
        Write-TestFile "$root/cloud-user" "casey:x:1000:1000::$root/home/casey:/bin/bash`n"
        [void](Invoke-Step 'jq')
        Get-Config | Should -Match 'default=casey'
        "$root/home/casey/.windev-stub/jq" | Should -Exist
    }

    It 'fails for a chosen name that Linux uses for something else' {
        $status = Invoke-Step 'jq' -Config @{ linuxUser = 'docker' }
        $status['jq'] | Should -Be 'failed'
        Get-Message 'jq' | Should -Match 'Choose another Linux user name'
        Get-Copy | Should -BeNullOrEmpty
    }

    It 'does not stop a distribution that was in use' {
        Write-TestFile "$root/running" "Ubuntu`n"
        [void](Invoke-Step 'jq' -Config @{ linuxUser = 'sam' })
        [System.IO.File]::ReadAllText("$root/calls") | Should -Not -Match '--terminate'
        $script:warnings -join "`n" | Should -Match 'wsl.exe --terminate Ubuntu'
    }

    It 'gives every item one result, whatever Linux prints' {
        $env:WINDEV_GUI_MODE = '1'
        $status = Invoke-Step 'jq', 'kubectl', 'helm', 'k9s' -Config @{ linuxUser = 'sam' }
        $status['jq'] | Should -Be 'installed'
        $status['kubectl'] | Should -Be 'failed'
        Get-Message 'kubectl' | Should -BeExactly ('The download of caf' + [char]0xE9 + ' failed')
        $status['helm'] | Should -Be 'failed'
        Get-Message 'helm' | Should -Match 'did not report a result'
        $status['k9s'] | Should -Be 'installed'
        Get-Message 'k9s' | Should -Not -Match '@@WINDEV_|\x1b'
        $script:context.State.Results.Count | Should -Be 4
        $script:step | Should -Be 'failed'
        @($global:WinDevState.TestEvents | Where-Object { $_ -match '^@@WINDEV_ITEM_START@@' }).Count | Should -Be 4
        $done = @($global:WinDevState.TestEvents | Where-Object { $_ -match '^@@WINDEV_ITEM_DONE@@' } | ForEach-Object { ConvertFrom-Json ($_ -replace '^@@WINDEV_ITEM_DONE@@') })
        $done.Count | Should -Be 4
        $done | ForEach-Object { $_.side } | Select-Object -Unique | Should -Be 'wsl'
        $global:WinDevState.TestEvents[0] | Should -Match '^@@WINDEV_STEP_START@@\{"id":"linux","name":"Tools in Linux \(Ubuntu\)"'
        $global:WinDevState.TestEvents[$global:WinDevState.TestEvents.Count - 1] | Should -Match '^@@WINDEV_STEP_DONE@@\{"id":"linux","status":"failed"'
    }

    It 'explains a run that stopped half way' {
        $status = Invoke-Step 'jq', 'terraform', 'tflint' -Config @{ linuxUser = 'sam' }
        $status['jq'] | Should -Be 'installed'
        $status['terraform'] | Should -Be 'failed'
        Get-Message 'terraform' | Should -Match 'Out of disk space'
        Get-Copy | Should -BeNullOrEmpty
    }

    It 'fails the step when only something that an item needs failed' {
        (Invoke-Step 'tflint' -Config @{ linuxUser = 'sam' })['tflint'] | Should -Be 'skipped'
        $script:step | Should -Be 'failed'
        ($script:context.State.Results | Where-Object { $_.status -eq 'failed' }) | Should -BeNullOrEmpty
    }

    It 'fails only an item that this installer does not know' {
        $status = Invoke-Step 'jq', 'zellij', 'eza' -Config @{ linuxUser = 'sam' }
        $status['jq'] | Should -Be 'installed'
        $status['eza'] | Should -Be 'failed'
        Get-Message 'eza' | Should -Match 'does not know this item'
    }

    It 'leaves out the Docker plugins next to podman' {
        $status = Invoke-Step 'podman', 'docker-compose' -Config @{ linuxUser = 'sam' }
        $status['docker-compose'] | Should -Be 'skipped'
        $status['podman'] | Should -Be 'installed'
    }

    It 'changes nothing in a dry run' {
        (Invoke-Step 'jq' @{ DryRun = $true } @{ linuxUser = 'sam' })['jq'] | Should -Be 'planned'
        [System.IO.File]::ReadAllText("$root/etc/passwd") | Should -Not -Match 'sam'
        Add-Person 'alex'; Set-DefaultUser 'alex'
        (Invoke-Step 'jq' @{ DryRun = $true })['jq'] | Should -Be 'planned'
        "$root/etc/wsl.conf" | Should -Not -Exist
        "$root/home/alex/.windev-stub" | Should -Not -Exist
        Get-Copy | Should -BeNullOrEmpty
    }

    It 'updates only what is there' {
        Add-Person 'alex'; Set-DefaultUser 'alex'
        [void](Invoke-Step 'jq')
        $status = Invoke-Step 'jq', 'ripgrep' @{ Mode = 'update' }
        $status['jq'] | Should -Be 'updated'
        $status['ripgrep'] | Should -Be 'skipped'
    }

    It 'audits without changing anything' {
        Add-Person 'alex'; Set-DefaultUser 'alex'
        [void](New-Item -ItemType Directory "$root/home/alex/.windev-stub"); Write-TestFile "$root/home/alex/.windev-stub/jq" ''
        $context = Get-TestContext @{ RepoRoot = $repo; Mode = 'audit'; DryRun = $true }
        $report = @(Get-LinuxItemReport -Context $context -Items @($catalog.items | Where-Object { $_.id -in 'jq', 'ripgrep', 'eza' }))
        $answer = @{}; foreach ($entry in $report) { $answer[$entry.id] = $entry }
        $answer['jq'].status | Should -Be 'installed'
        $answer['jq'].version | Should -Be '1.0'
        $answer['ripgrep'].status | Should -Be 'missing'
        $answer['eza'].status | Should -Be 'unknown'
        "$root/etc/wsl.conf" | Should -Not -Exist
        (Get-WslDistroFact -Distro 'Ubuntu').DefaultUser | Should -Be 'alex'
        (Get-WslDistroFact -Distro 'Ubuntu').Systemd | Should -BeFalse
    }

    It 'knows the new user before a running distribution has restarted' {
        Write-TestFile "$root/running" "Ubuntu`n"
        (Invoke-Step 'jq' -Config @{ linuxUser = 'sam' })['jq'] | Should -Be 'installed'
        [System.IO.File]::ReadAllText("$root/calls") | Should -Not -Match '--terminate'
        $fact = Get-WslDistroFact -Distro 'Ubuntu'
        $fact.DefaultUser | Should -Be 'sam'
        $fact.PasswordSet | Should -BeFalse
        (Invoke-Step 'jq')['jq'] | Should -Be 'already-present'

        Write-TestFile "$root/etc/wsl.conf" "[user]`ndefault=nobody-here`n"
        Get-LinuxDefaultUser -Distro 'Ubuntu' | Should -Be 'root'
    }

    It 'says whether the user has a password, and only that' {
        (Get-WslDistroFact -Distro 'Ubuntu').PasswordSet | Should -BeNullOrEmpty -Because 'root is not a user that setup leaves behind'
        Add-Person 'alex'; Set-DefaultUser 'alex'
        foreach ($case in @(@('L', $false), @('NP', $false), @('P', $true))) {
            Write-TestFile "$root/password-state" $case[0]
            (Get-WslDistroFact -Distro 'Ubuntu').PasswordSet | Should -Be $case[1]
        }
        Write-TestFile "$root/password-state" 'something else'
        $null -eq (Get-WslDistroFact -Distro 'Ubuntu').PasswordSet | Should -BeTrue
    }

    It 'says what WSL said when Linux does not start' {
        Write-TestFile "$root/broken" ''
        (Invoke-Step 'jq')['jq'] | Should -Be 'failed'
        Get-Message 'jq' | Should -Match 'Virtualization is not enabled'
        (Get-WslDistroFact -Distro 'Ubuntu').DefaultUser | Should -BeNullOrEmpty
    }

    It 'stops the installer and removes the copy' {
        Add-Person 'alex'; Set-DefaultUser 'alex'
        $copy = Copy-LinuxFile -Distro 'Ubuntu' -File (Get-LinuxInstaller -Path "$repo/linux").Files
        $copy | Should -Match '^/var/lib/windev-bootstrap\.[A-Za-z0-9]{8}$'
        $real = "$root$copy"
        [System.IO.File]::ReadAllText("$real/lib/items.conf") | Should -Be ([System.IO.File]::ReadAllText("$repo/linux/lib/items.conf"))
        & stat -c '%a' "$real" "$real/lib" "$real/apply.sh" "$real/lib/items.conf" | Should -Be @('755', '755', '755', '644')
        $env:PATH = "$root/bin:$env:PATH"
        $process = Start-Process -FilePath 'bash' -ArgumentList @("$real/apply.sh", '--user', 'alex', '--items', 'packer') -PassThru -RedirectStandardOutput "$root/out"
        $script:leftover = $process
        Start-Sleep -Milliseconds 500
        $process.HasExited | Should -BeFalse
        Remove-LinuxFile -Distro 'Ubuntu' -Path $copy
        $process.WaitForExit(5000) | Should -BeTrue
        $real | Should -Not -Exist
    }

    It 'finishes a user that a stopped run had started, <case>' -ForEach @(
        @{ case = 'before its home folder'; made = $false }, @{ case = 'before its groups'; made = $true }
    ) {
        [System.IO.File]::AppendAllText("$root/etc/passwd", "sam:x:1000:1000::$root/home/sam:/bin/bash`n")
        [void](New-Item -ItemType Directory "$root/etc/skel")
        Write-TestFile "$root/etc/skel/.profile" 'x'
        Write-TestFile "$root/bin/chown" "#!/bin/sh`necho `"`$@`" >> $root/groups`n"
        & chmod 755 "$root/bin/chown"
        if ($made) { [void](New-Item -ItemType Directory "$root/home/sam") }
        Write-TestFile "$root/var/lib/windev-bootstrap-user" "sam`n"
        (Invoke-Step 'jq')['jq'] | Should -Be 'installed'
        Get-Config | Should -Match 'default=sam'
        [System.IO.File]::ReadAllText("$root/groups") | Should -Match 'sudo sam'
        Test-Path "$root/home/sam/.profile" | Should -Be (-not $made)
        (Get-RunChange -Context $script:context).createdLinuxUser | Should -Be 'sam'
        Get-Copy | Should -BeNullOrEmpty
    }

    It 'gives an existing user no new groups' {
        Add-Person 'alex'
        [void](Invoke-Step 'jq')
        Get-Config | Should -Match 'default=alex'
        "$root/groups" | Should -Not -Exist
        (Get-RunChange -Context $script:context).createdLinuxUser | Should -BeNullOrEmpty
    }

    It 'ends healthy after a run that was stopped between two items' {
        Add-Person 'alex'; Set-DefaultUser 'alex'
        $config = @{ distroName = 'Ubuntu' }
        $copy = Copy-LinuxFile -Distro 'Ubuntu' -File (Get-LinuxInstaller -Path "$repo/linux").Files
        $env:PATH = "$root/bin:$env:PATH"
        $process = Start-Process -FilePath 'bash' -ArgumentList @("$root$copy/apply.sh", '--user', 'alex', '--items', 'jq,packer') -PassThru -RedirectStandardOutput "$root/out"
        $script:leftover = $process
        $clock = [System.Diagnostics.Stopwatch]::StartNew()
        while (-not (Test-Path "$root/home/alex/.windev-stub/jq") -and $clock.Elapsed.TotalSeconds -lt 10) { Start-Sleep -Milliseconds 100 }

        # The app was closed, and Linux is still busy: say so, change nothing.
        (Invoke-Step 'jq', 'node' -Config $config)['node'] | Should -Be 'failed'
        Get-Message 'node' | Should -Match 'earlier run is still busy'

        Stop-Leftover
        $status = Invoke-Step 'jq', 'node' -Config $config
        $status['jq'] | Should -Be 'already-present'
        $status['node'] | Should -Be 'installed'
        $script:step | Should -Be 'done'
    }

    It 'leaves a log and a report that explain a failure, and what to undo' {
        $global:WinDevState.LogPath = "$root/run/run.log"
        try {
            Write-TestFile "$root/etc/wsl.conf" "[network]`ngenerateHosts=false`n"
            [void](Invoke-Step 'git-defaults', 'kubectl', 'terraform' -Config @{ linuxUser = 'sam' })
        } finally { $global:WinDevState.LogPath = $null }
        $facts = $script:context.State['Linux']
        $facts.distribution | Should -Be 'Ubuntu'
        $facts.wslVersion | Should -Be '3.0.5.0'
        $facts.installerCommit | Should -Be ('0' * 40)
        $facts.user | Should -Be 'sam'
        $facts.exitCode | Should -Be 1
        $facts.command | Should -Match '^wsl\.exe --distribution Ubuntu --user root --cd / --exec bash /var/lib/windev-bootstrap\.\w{8}/apply\.sh --user sam --items git-defaults,kubectl,terraform --events$'
        $log = Read-TextFile "$root/run/run.log"
        $log.Contains($facts.command) | Should -BeTrue
        foreach ($text in 'ended with code 1', 'Out of disk space', 'Working on kubectl as sam', ('0' * 40), 'WSL 3.0.5.0', 'Created the Linux user sam') { $log.Contains($text) | Should -BeTrue -Because $text }

        $changes = ConvertFrom-Json (Read-TextFile "$root/run/changes.json")
        $changes.createdLinuxUser | Should -Be 'sam'
        $changes.createdDistribution | Should -BeNullOrEmpty
        $changes.files | ForEach-Object { "$($_.side) $($_.path)" } | Should -Be @('wsl /etc/wsl.conf', 'wsl /home/sam/.bashrc', 'wsl /home/sam/.config/stub.toml')
        $changes.files[2].backup | Should -BeNullOrEmpty
        [System.IO.File]::ReadAllText("$root$($changes.files[0].backup)") | Should -Be "[network]`ngenerateHosts=false`n"
    }

    It 'goes the way of the first test on a real PC: a new system, a second run, an audit' {
        $config = Resolve-Config -ConfigFile (Join-Path $PSScriptRoot 'fixtures/wsl-first-test.json')
        $selection = Resolve-Selection -Catalog $catalog -Config $config
        $selection.Sides | ForEach-Object { "$($_.Id):$($_.Side)" } | Should -Be @('git:windows', 'wsl:windows', 'wsl-distro:windows', 'git:wsl', 'jq:wsl', 'node:wsl')
        Mock Get-WslDistro { [PSCustomObject]@{ Name = 'Ubuntu-24.04'; Version = 2; IsDefault = $true } }
        $ids = @('git', 'jq', 'node')
        $first = Invoke-Step $ids -Config @{ distroName = $config.distroName }
        $ids | ForEach-Object { $first[$_] } | Should -Be @('installed', 'installed', 'installed')
        $second = Invoke-Step $ids -Config @{ distroName = $config.distroName }
        $ids | ForEach-Object { $second[$_] } | Should -Be @('already-present', 'already-present', 'already-present')
        $script:step | Should -Be 'done'
        (Get-RunChange -Context $script:context).files.Count | Should -Be 0
        $context = Get-TestContext @{ RepoRoot = $repo; Mode = 'audit'; DryRun = $true; Config = $config }
        Get-LinuxItemReport -Context $context -Items @($catalog.items | Where-Object { $ids -contains $_.id }) | ForEach-Object { $_.status } | Should -Be @('installed', 'installed', 'installed')
    }

    It 'removes nothing but a copy of its own' {
        { Remove-LinuxFile -Distro 'Ubuntu' -Path '/var/lib/windev-bootstrap.12345678/../x' } | Should -Throw
        { Remove-LinuxFile -Distro 'Ubuntu' -Path '/' } | Should -Throw
    }

    It 'gives a whole run its plan, its steps and its exit code' {
        $env:WINDEV_GUI_MODE = '1'
        $savedLocal = $env:LOCALAPPDATA
        $env:LOCALAPPDATA = "$root/local"
        try {
            foreach ($folder in 'config', 'scripts') { [void](New-Item -ItemType Directory "$repo/$folder") }
            $items = @(
                @{ id = 'git'; component = 'windows'; place = 'both' }, @{ id = 'jq'; component = 'tools'; place = 'follows' }
                @{ id = 'wsl'; component = 'containers' }, @{ id = 'wsl-distro'; component = 'containers' }
            )
            foreach ($item in $items) { $item.kind = 'setting'; $item.name = $item.id; $item.description = 'x'; $item.group = 'x'; $item.default = $true; $item.requiresAdmin = $false; $item.install = @{ method = 'builtin' } }
            $components = @(@{ id = 'windows'; order = 1 }, @{ id = 'tools'; order = 2 }, @{ id = 'containers'; order = 3 })
            foreach ($component in $components) { $component.name = $component.id; $component.category = 'Core'; $component.description = 'x'; $component.script = 'scripts/all.ps1' }
            Write-TestFile "$repo/config/catalog.json" (ConvertTo-AsciiJson @{ schemaVersion = 1; components = $components; items = $items; profiles = @(@{ id = 'dev'; name = 'Dev'; description = 'x'; components = @('windows', 'tools', 'containers') }) })
            Write-TestFile "$repo/scripts/all.ps1" 'param($Context) foreach ($item in $Context.Items) { Complete-CatalogItem -Context $Context -Item $item -Status installed }'
            $small = Import-Catalog "$repo/config/catalog.json"
            $config = Resolve-Config -Explicit @{ toolsIn = 'wsl'; linuxUser = 'sam'; devDrive = 'none'; distroName = 'Ubuntu' }
            $context = New-BootstrapContext -RepoRoot $repo -Config $config -NonInteractive
            $context.ElevatedAsOtherUser = $false
            $code = Invoke-BootstrapRun -Context $context -Selection (Resolve-Selection -Catalog $small -Config $config)
            $code | Should -Be 0
        } finally { $env:LOCALAPPDATA = $savedLocal; Reset-TestState }
        $plan = ConvertFrom-Json (@($global:WinDevState.TestEvents | Where-Object { $_ -match '^@@WINDEV_PLAN@@' })[0] -replace '^@@WINDEV_PLAN@@')
        $plan.components | Should -Be @('windows', 'containers', 'linux')
        $plan.items | ForEach-Object { "$($_.id):$($_.side):$($_.component)" } | Should -Be @('git:windows:windows', 'wsl:windows:containers', 'wsl-distro:windows:containers', 'git:wsl:windows', 'jq:wsl:tools')
        $steps = @($global:WinDevState.TestEvents | Where-Object { $_ -match '^@@WINDEV_STEP_START@@' } | ForEach-Object { ConvertFrom-Json ($_ -replace '^@@WINDEV_STEP_START@@') })
        $steps | ForEach-Object { "$($_.id) $($_.index)/$($_.total)" } | Should -Be @('windows 1/3', 'containers 2/3', 'linux 3/3')
    }
}

Describe 'The distribution that a run uses' {
    BeforeEach {
        Mock Get-WslDistro {
            # A star marks the default one, and (1) one that runs as WSL 1.
            $found | ForEach-Object { [PSCustomObject]@{ Name = ($_ -replace '\*|\(1\)', ''); Version = $(if ($_ -match '\(1\)') { 1 } else { 2 }); IsDefault = ($_ -match '\*'); IsUbuntu = ($_ -match 'Ubuntu|work') } }
        }
        Mock Write-Host { }
        Mock Test-GuiMode { $false }
        function Get-ChosenDistro {
            param([string]$Asked = 'auto', [string]$Side = 'wsl', [string]$Id = 'jq', [hashtable]$With = @{})
            $context = New-BootstrapContext -RepoRoot $RepoRoot -Config (Resolve-Config -Explicit @{ distroName = $Asked }) @With
            Select-RunDistro -Context $context -Selection ([PSCustomObject]@{ Sides = @([PSCustomObject]@{ Id = $Id; Side = $Side }) })
            $context.Config.distroName
        }
    }

    It '<case>' -ForEach @(
        @{ case = 'is a new Ubuntu when there is none'; asked = 'auto'; found = @('Debian*', 'docker-desktop'); expected = 'Ubuntu' }
        @{ case = 'is the only Ubuntu, with a version in its name'; asked = 'auto'; found = @('Debian*', 'Ubuntu-26.04'); expected = 'Ubuntu-26.04' }
        @{ case = 'is the only Ubuntu, with a name of its own'; asked = 'auto'; found = @('work'); expected = 'work' }
        @{ case = 'is the only one that runs as WSL 2'; asked = 'auto'; found = @('Ubuntu-22.04(1)*', 'Ubuntu-26.04'); expected = 'Ubuntu-26.04' }
        @{ case = 'can still be one with WSL 1, which then gets advice'; asked = 'auto'; found = @('Ubuntu(1)*'); expected = 'Ubuntu' }
        @{ case = 'is never a second Ubuntu because of an older setup file'; asked = 'Ubuntu'; found = @('Ubuntu-26.04*'); expected = 'Ubuntu-26.04' }
        @{ case = 'is the one with exactly the given name'; asked = 'Ubuntu'; found = @('Ubuntu-26.04*', 'Ubuntu'); expected = 'Ubuntu' }
        @{ case = 'can be one that is not there yet'; asked = 'Ubuntu-24.04'; found = @('Ubuntu-26.04*'); expected = 'Ubuntu-24.04' }
    ) {
        Mock Read-StdinLine { throw 'It must not ask.' }
        Get-ChosenDistro -Asked $asked | Should -BeExactly $expected
    }

    It 'asks when there are several, with the default one first' -ForEach @(
        @{ answers = @(''); expected = 'work' }, @{ answers = @('2'); expected = 'Ubuntu-24.04' }, @{ answers = @('0', '9', 'x', ' 3 '); expected = 'Ubuntu-26.04' }
    ) {
        $found = @('Ubuntu-26.04', 'Ubuntu-24.04', 'work*')
        $script:answers = [System.Collections.Queue]::new([object[]]$answers)
        Mock Read-StdinLine { $script:answers.Dequeue() }
        Get-ChosenDistro | Should -BeExactly $expected
    }

    It 'stops when nobody can be asked: <case>' -ForEach @(
        @{ case = 'unattended'; with = @{ NonInteractive = $true }; gui = $false }, @{ case = 'the app'; with = @{}; gui = $true }, @{ case = 'closed input'; with = @{}; gui = $false }
    ) {
        $found = @('Ubuntu-26.04*', 'Ubuntu-24.04')
        Mock Read-StdinLine { $null }
        Mock Test-GuiMode { $gui }
        { Get-ChosenDistro -With $with } | Should -Throw
    }

    It 'does not ask when nothing goes into it, or for an audit' {
        $found = @('Ubuntu-24.04', 'Ubuntu-26.04*')
        Mock Read-StdinLine { throw 'It must not ask.' }
        Get-ChosenDistro -Side 'windows' | Should -BeExactly 'Ubuntu-26.04'
        Get-ChosenDistro -With @{ Mode = 'audit' } | Should -BeExactly 'Ubuntu-26.04'
        { Get-ChosenDistro -Side 'windows' -Id 'wsl-toolset' } | Should -Throw
    }
}
