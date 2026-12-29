BeforeDiscovery {
    $root = Split-Path -Parent $PSScriptRoot
    $files = @(Get-Item (Join-Path $root 'Install-All.ps1')) + @(Get-ChildItem (Join-Path $root 'lib'), (Join-Path $root 'scripts'), (Join-Path $root 'tests') -Filter '*.ps1')
    $scripts = @($files | ForEach-Object { @{ name = $_.FullName.Substring($root.Length + 1); path = $_.FullName } })
}
BeforeAll {
    . (Join-Path $PSScriptRoot 'TestHelpers.ps1')
    Reset-TestState
}

Describe 'Scripts' {
    It '<name> is ASCII and parses' -ForEach $scripts {
        [System.IO.File]::ReadAllText($path) | Should -Not -Match '[^\x00-\x7F]'
        $errors = $null
        [void][System.Management.Automation.Language.Parser]::ParseFile($path, [ref]$null, [ref]$errors)
        $errors | Should -BeNullOrEmpty
    }
}

Describe 'config/catalog.json' {
    BeforeAll { $catalog = Import-Catalog (Join-Path $RepoRoot 'config/catalog.json') }

    It 'has no schema problems' { Get-CatalogProblem -Catalog $catalog | Should -BeNullOrEmpty }
    It 'names only scripts that exist' { foreach ($component in $catalog.components) { Join-Path $RepoRoot $component.script | Should -Exist } }
    It 'has the component and profile ids of the contract' {
        $catalog.components | ForEach-Object { $_.id } | Should -Be @('devdrive', 'windows', 'shelltools', 'shells', 'runtimes', 'git-clis', 'devops', 'sre', 'editors', 'ai-agents', 'wsl-docker-cli', 'agents-migrate')
        $catalog.profiles | ForEach-Object { $_.id } | Should -Be @('minimal', 'dev', 'devops', 'sre', 'full')
        $catalog.profiles | ForEach-Object { $_.components } | Should -Not -Contain 'agents-migrate'
    }
    It 'resolves every profile' {
        foreach ($id in 'minimal', 'dev', 'devops', 'sre', 'full') {
            (Resolve-Selection -Catalog $catalog -Config (Resolve-Config -Explicit @{ profile = $id })).Items.Count | Should -BeGreaterThan 0
        }
    }
    It 'can select every item on its own' {
        foreach ($toolsIn in 'windows', 'wsl') {
            foreach ($item in $catalog.items) {
                $sides = @(Get-ItemSide -Item $item -ToolsIn $toolsIn)
                if ($sides.Count -eq 0) { continue }
                $selection = Resolve-Selection -Catalog $catalog -Config (Resolve-Config -Explicit @{ profile = 'minimal'; includeItems = $item.id; toolsIn = $toolsIn })
                @($selection.Sides | Where-Object { $_.Id -eq $item.id } | ForEach-Object { $_.Side }) | Should -Be $sides -Because $item.id
            }
        }
    }
    It 'gives exactly the selection of version 0e058de with tools in Windows' {
        # The fixture was written by the code and the catalog of that commit. It is history, so never update it to
        # make this pass: when a role changes on purpose, take that role out of the comparison.
        $baseline = ConvertFrom-Json (Read-TextFile (Join-Path $PSScriptRoot 'fixtures/windows-mode-baseline.json'))
        foreach ($entry in $baseline.profiles.PSObject.Properties) {
            $selection = Resolve-Selection -Catalog $catalog -Config (Resolve-Config -Explicit @{ profile = $entry.Name })
            @($selection.Components | ForEach-Object { $_.id }) | Should -Be @($entry.Value.components) -Because $entry.Name
            @($selection.Items | ForEach-Object { $_.id }) | Should -Be @($entry.Value.items) -Because $entry.Name
            @($selection.Sides | ForEach-Object { "$($_.Id):$($_.Side)" }) | Should -Be @($entry.Value.items | ForEach-Object { "${_}:windows" }) -Because $entry.Name
        }
        foreach ($entry in $baseline.components.PSObject.Properties) {
            $selection = Resolve-Selection -Catalog $catalog -Config (Resolve-Config -Explicit @{ components = $entry.Name })
            @($selection.Items | ForEach-Object { $_.id }) | Should -Be @($entry.Value) -Because $entry.Name
        }
        $minimal = @($baseline.profiles.minimal.items)
        foreach ($entry in $baseline.added.PSObject.Properties) {
            $selection = Resolve-Selection -Catalog $catalog -Config (Resolve-Config -Explicit @{ profile = 'minimal'; includeItems = $entry.Name })
            @($selection.Items | ForEach-Object { $_.id } | Where-Object { $minimal -notcontains $_ }) | Should -Be @($entry.Value) -Because $entry.Name
        }
    }
    It 'gives every role a sensible result with tools in Linux' {
        $sidesOf = {
            param($Name)
            $selection = Resolve-Selection -Catalog $catalog -Config (Resolve-Config -Explicit @{ profile = $Name; toolsIn = 'wsl' })
            @($selection.Sides | ForEach-Object { "$($_.Id):$($_.Side)" })
        }
        foreach ($name in 'minimal', 'dev', 'devops', 'sre', 'full') {
            $sides = @(& $sidesOf $name)
            foreach ($id in 'ripgrep:wsl', 'git:wsl', 'git:windows', 'git-credentials:wsl', 'wsl:windows', 'wsl-distro:windows', 'windows-terminal:windows') { $sides | Should -Contain $id -Because $name }
            foreach ($id in 'chrome-link:wsl', 'docker-cli:windows', 'wsl-toolset:windows', 'dev-drive-trust:windows', 'kubectl:windows') { $sides | Should -Not -Contain $id -Because $name }
        }
        $dev = @(& $sidesOf 'dev')
        foreach ($id in 'node:wsl', 'python:wsl', 'docker-engine:wsl', 'build-essential:wsl', 'vscode:windows') { $dev | Should -Contain $id }
        @(& $sidesOf 'full') | Should -Contain 'ansible:wsl'
        @(& $sidesOf 'full') | Should -Not -Contain 'cpp-build-tools:windows'
    }
    It 'never selects the Chrome link by itself' {
        ($catalog.items | Where-Object { $_.id -eq 'chrome-link' }).default | Should -BeFalse
        $catalog.profiles | ForEach-Object { $_.items } | Should -Not -Contain 'chrome-link'
    }
    It 'says for every item where it lives' {
        foreach ($item in (ConvertFrom-Json (Read-TextFile (Join-Path $RepoRoot 'config/catalog.json'))).items) { $item.PSObject.Properties.Name | Should -Contain 'place' -Because $item.id }
    }
    It 'has well-formed aliases, each once per item' {
        # Items may share an alias: "AKS" stands for azure-cli and kubelogin.
        foreach ($entry in @($catalog.items) + @($catalog.profiles)) {
            if (-not $entry.PSObject.Properties['aliases']) { continue }
            $aliases = @($entry.aliases)
            $aliases | Should -Not -BeNullOrEmpty -Because $entry.id
            foreach ($alias in $aliases) {
                $alias | Should -BeOfType [string] -Because $entry.id
                $alias | Should -Match '^[a-z0-9.](?:[a-z0-9 .+#/&-]{0,38}[a-z0-9+#])?\??$' -Because $entry.id
            }
            $words = @($aliases | ForEach-Object { $_ -replace '\?$' })
            @($words | Sort-Object -Unique).Count | Should -Be $words.Count -Because $entry.id
            # These always match. The id of a role does not, because "full" is an everyday word.
            $own = if ($entry.PSObject.Properties['components']) { @($entry.name) } else { @($entry.id, $entry.name) }
            foreach ($word in $words) { $own | Should -Not -Contain $word -Because "$($entry.id) always matches its own name" }
        }
    }
    It 'is ASCII' { Read-TextFile (Join-Path $RepoRoot 'config/catalog.json') | Should -Not -Match '[^\x00-\x7F]' }
}

Describe 'Get-CatalogProblem' {
    BeforeEach { $catalog = Import-Catalog (Join-Path $PSScriptRoot 'fixtures/selection-catalog.json') }

    It 'accepts the fixtures' {
        Get-CatalogProblem -Catalog $catalog | Should -BeNullOrEmpty
        Get-CatalogProblem -Catalog (Import-Catalog (Join-Path $PSScriptRoot 'fixtures/selection-catalog-wsl.json')) | Should -BeNullOrEmpty
    }

    It 'reports <expected>' -ForEach @(
        @{ expected = 'duplicate item id'; change = { $catalog.items[1].id = $catalog.items[0].id } }
        @{ expected = 'unknown component'; change = { $catalog.items[0].component = 'nope' } }
        @{ expected = 'requires unknown item'; change = { $catalog.items[0].requires = @('nope') } }
        @{ expected = 'more than one default'; change = { foreach ($i in $catalog.items) { if ($i.exclusiveGroup) { $i.default = $true } } } }
        @{ expected = 'unknown install method'; change = { $catalog.items[0].install.method = 'magic' } }
        @{ expected = 'needs ''id'''; change = { $catalog.items[0].install.id = $null } }
        @{ expected = 'must use https'; change = { $catalog.items[0].install.method = 'script'; $catalog.items[0].install.url = 'http://x' } }
        @{ expected = 'invalid regex'; change = { $s = $catalog.items[0].install; $s.method = 'github'; $s.repo = 'a/b'; $s.binary = 'b'; $s.assets = [PSCustomObject]@{ x64 = '(' }; $s.checksums = 'x' } }
        @{ expected = 'unknown item'; change = { $catalog.profiles[0].items = @('nope') } }
    ) {
        . $change
        (Get-CatalogProblem -Catalog $catalog) -join "`n" | Should -BeLike "*$expected*"
    }

    It 'reports <expected> in the catalog with sides' -ForEach @(
        @{ expected = 'unknown place'; change = { $items['git'].place = 'linux' } }
        @{ expected = 'requires unknown item'; change = { $items['rust'].wslRequires = @('nope') } }
        @{ expected = 'wslRequires has no effect'; change = { $items['terminal'].wslRequires = @('git') } }
        @{ expected = 'use wslRequires'; change = { $items['zsh'].requires = @('git') } }
        @{ expected = 'install has no effect'; change = { $items['zsh'].install = [PSCustomObject]@{ method = 'builtin' } } }
        @{ expected = 'never needs Windows administrator rights'; change = { $items['zsh'].requiresAdmin = $true } }
        @{ expected = 'unknown install method'; change = { $items['ripgrep'].install = $null } }
        @{ expected = 'more than one default with toolsIn wsl'; change = { $items['podman'].default = $true; $items['docker-cli'].default = $false } }
        @{ expected = "requires 'docker-cli', which is not offered with toolsIn wsl"; change = { $items['ripgrep'].wslRequires = @('docker-cli') } }
        @{ expected = "requires 'zsh', which is not offered with toolsIn windows"; change = { $items['ripgrep'].requires = @('zsh') } }
        @{ expected = "requires 'wsl-distro', which is not offered"; change = { $catalog.items = @($catalog.items | Where-Object { $_.id -ne 'wsl-distro' }) } }
    ) {
        $catalog = Import-Catalog (Join-Path $PSScriptRoot 'fixtures/selection-catalog-wsl.json')
        $items = @{}
        foreach ($item in $catalog.items) { $items[$item.id] = $item }
        . $change
        (Get-CatalogProblem -Catalog $catalog) -join "`n" | Should -BeLike "*$expected*"
    }
}

Describe 'linux/' {
    BeforeDiscovery { $noCopy = -not (Test-Path (Join-Path (Split-Path -Parent $PSScriptRoot) 'linux')) }

    It 'is exactly the commit that SOURCE.json names, with nothing added' -Skip:$noCopy {
        $folder = Join-Path $RepoRoot 'linux'
        $installer = Get-LinuxInstaller -Path $folder
        $installer.Commit | Should -Match '^[0-9a-f]{40}$'
        $found = @(Get-ChildItem $folder -Recurse -File -Force | ForEach-Object { $_.FullName.Substring($folder.Length + 1) -replace '\\', '/' } | Sort-Object)
        $found | Should -Be @(@($installer.Files | ForEach-Object { $_.Name }) + 'SOURCE.json' | Sort-Object)
        foreach ($file in $installer.Files | Where-Object { $_.Name -match '\.(sh|conf)$' }) { $file.Bytes | Should -Not -Contain 13 -Because $file.Name }
    }

    It 'knows every item that the catalog puts in Linux' -Skip:$noCopy {
        $catalog = Import-Catalog (Join-Path $RepoRoot 'config/catalog.json')
        Get-LinuxItemProblem -Catalog $catalog -InstallerPath (Join-Path $RepoRoot 'linux') | Should -BeNullOrEmpty
    }

    It 'finds an item that the installer does not know' {
        $folder = Join-Path $TestDrive 'stub'
        New-StubInstaller -Path $folder
        $catalog = Import-Catalog (Join-Path $PSScriptRoot 'fixtures/selection-catalog-wsl.json')
        $problems = @(Get-LinuxItemProblem -Catalog $catalog -InstallerPath $folder) -join "`n"
        $problems | Should -Match 'zsh'
        $problems | Should -Not -Match 'ripgrep|vscode'
    }
}

Describe 'Update-LinuxInstaller.ps1' {
    BeforeAll {
        $script = Join-Path $RepoRoot 'tools/Update-LinuxInstaller.ps1'
        $source = Join-Path $TestDrive 'source'
        New-StubInstaller -Path $source
        Remove-Item "$source/SOURCE.json"
        Write-TestFile "$source/LICENSE" "MIT`n"
        Write-TestFile "$source/README.md" "Not needed.`n"
        function Invoke-TestGit { & git -C $source -c user.name=Test -c user.email=test@example.com -c commit.gpgsign=false -c core.autocrlf=false @args 2>&1 | Out-Null }
        Invoke-TestGit init --quiet
        Invoke-TestGit add --all
        Invoke-TestGit commit --quiet --message first
        $commit = [string](& git -C $source rev-parse HEAD)
    }
    BeforeEach { $target = Join-Path $TestDrive ([guid]::NewGuid().ToString('N')) }

    It 'copies the files that are needed at run time, and records them' {
        & $script -Source $source -Commit $commit -Destination $target 6>$null
        $installer = Get-LinuxInstaller -Path $target
        $installer.Commit | Should -Be $commit
        $installer.Files | ForEach-Object { $_.Name } | Should -Be @('LICENSE', 'apply.sh', 'lib/items.conf')
        Join-Path $target 'README.md' | Should -Not -Exist
        Write-TestFile "$target/old.sh" 'x'
        & $script -Source $source -Commit $commit -Destination $target 6>$null
        Join-Path $target 'old.sh' | Should -Not -Exist
    }

    It 'refuses <case>, and changes nothing' -ForEach @(
        @{ case = 'a branch name'; id = 'main'; expected = '*40-character*' }
        @{ case = 'an unknown commit'; id = ('0' * 40); expected = '*is not in*' }
    ) {
        { & $script -Source $source -Commit $id -Destination $target } | Should -Throw $expected
        $target | Should -Not -Exist
    }

    It 'refuses files that are not committed' {
        Write-TestFile "$source/lib/new.sh" 'x'
        try { { & $script -Source $source -Commit $commit -Destination $target } | Should -Throw '*not committed*' } finally { Remove-Item "$source/lib/new.sh" }
    }

    It 'refuses to empty a folder that it did not make' {
        [void](New-Item -ItemType Directory $target)
        Write-TestFile "$target/mine.txt" 'x'
        { & $script -Source $source -Commit $commit -Destination $target } | Should -Throw '*not made by this script*'
        Join-Path $target 'mine.txt' | Should -Exist
    }

    It 'refuses another kind of source' {
        { & $script -Source 'http://example.com/x' -Commit $commit -Destination $target } | Should -Throw '*neither*'
    }
}
