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
        foreach ($item in $catalog.items) {
            $selection = Resolve-Selection -Catalog $catalog -Config (Resolve-Config -Explicit @{ profile = 'minimal'; includeItems = $item.id })
            @($selection.Items | ForEach-Object { $_.id }) | Should -Contain $item.id
        }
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

    It 'accepts the fixture' { Get-CatalogProblem -Catalog $catalog | Should -BeNullOrEmpty }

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
}
