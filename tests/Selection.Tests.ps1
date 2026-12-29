BeforeDiscovery {
    $parsed = ConvertFrom-Json ([System.IO.File]::ReadAllText((Join-Path $PSScriptRoot 'fixtures/selection-cases.json')))
    $cases = @($parsed | ForEach-Object { @{ name = $_.name; case = $_ } })
}
BeforeAll {
    . (Join-Path $PSScriptRoot 'TestHelpers.ps1')
    Reset-TestState
    $catalog = Import-Catalog -Path (Join-Path $PSScriptRoot 'fixtures/selection-catalog.json')
    $catalogs = @{}
    foreach ($name in 'selection-catalog.json', 'selection-catalog-wsl.json') { $catalogs[$name] = Import-Catalog -Path (Join-Path $PSScriptRoot "fixtures/$name") }
}

Describe 'Resolve-Selection (shared with the desktop app)' {
    It '<name>' -ForEach $cases {
        $explicit = @{}
        foreach ($property in $case.config.PSObject.Properties) { $explicit[$property.Name] = $property.Value }
        $catalog = $catalogs[$case.catalog]
        if ($case.PSObject.Properties['expectError']) {
            { Resolve-Selection -Catalog $catalog -Config (Resolve-Config -Explicit $explicit) } | Should -Throw
            return
        }
        $selection = Resolve-Selection -Catalog $catalog -Config (Resolve-Config -Explicit $explicit)
        (@($selection.Components | ForEach-Object { $_.id }) | Sort-Object) -join ',' | Should -Be ((@($case.expectComponents) | Sort-Object) -join ',')
        (@($selection.Items | ForEach-Object { $_.id }) | Sort-Object) -join ',' | Should -Be ((@($case.expectItems) | Sort-Object) -join ',')
        # Without expectSides, everything is on Windows.
        $sides = @($case.expectItems | ForEach-Object { "${_}:windows" })
        if ($case.PSObject.Properties['expectSides']) { $sides = @($case.expectSides) }
        (@($selection.Sides | ForEach-Object { "$($_.Id):$($_.Side)" }) | Sort-Object) -join ',' | Should -Be (($sides | Sort-Object) -join ',')
    }

    It 'returns components in catalog order, whatever order was asked for' {
        $selection = Resolve-Selection -Catalog $catalog -Config (Resolve-Config -Explicit @{ components = 'editors,windows,shelltools' })
        $selection.Components | ForEach-Object { $_.id } | Should -Be @('windows', 'shelltools', 'editors')
    }
}

Describe 'Resolve-Selection with sides' {
    BeforeEach { $catalog = $catalogs['selection-catalog-wsl.json'] }

    It 'lists the Windows side first, then Linux, each in catalog order' {
        $selection = Resolve-Selection -Catalog $catalog -Config (Resolve-Config -Explicit @{ toolsIn = 'wsl'; components = 'windows,shelltools' })
        $selection.Sides | ForEach-Object { "$($_.Id):$($_.Side)" } | Should -Be @('terminal:windows', 'git:windows', 'wsl:windows', 'wsl-distro:windows', 'git:wsl', 'git-credentials:wsl', 'ripgrep:wsl')
        $selection.Sides[0].Component | Should -Be 'windows'
    }

    It 'warns about an item that was asked for by name, but not about one from a profile' {
        Mock Write-LogWarn { }
        [void](Resolve-Selection -Catalog $catalog -Config (Resolve-Config -Explicit @{ includeItems = 'zsh' }))
        Should -Invoke Write-LogWarn -Times 1 -Exactly
        Should -Invoke Write-LogWarn -Times 1 -Exactly -ParameterFilter { $Message -match "'zsh'.*toolsIn windows" }
    }

    It 'says nothing about an item that is also excluded' {
        Mock Write-LogWarn { }
        [void](Resolve-Selection -Catalog $catalog -Config (Resolve-Config -Explicit @{ includeItems = 'zsh'; excludeItems = 'zsh' }))
        Should -Invoke Write-LogWarn -Times 0 -Exactly
    }

    It 'takes a config without toolsIn, as the app may build one' {
        $config = [PSCustomObject]@{ profile = 'dev'; components = @(); skip = @(); includeItems = @(); excludeItems = @() }
        (Resolve-Selection -Catalog $catalog -Config $config).Sides | ForEach-Object { $_.Side } | Should -Not -Contain 'wsl'
    }
}

Describe 'Resolve-Config' {
    BeforeEach { $file = Join-Path $TestDrive 'config.json' }

    It 'ranks explicit parameters over the file, and the file over defaults' {
        Write-TestFile $file '{"profile":"sre","nodeVersion":"22","wslVersion":1,"gitUserName":"Zo\u00eb"}'
        $config = Resolve-Config -ConfigFile $file -Explicit @{ nodeVersion = '24' }
        $config.profile | Should -Be 'sre'
        $config.nodeVersion | Should -Be '24'
        $config.wslVersion | Should -Be 1
        $config.pythonVersion | Should -Be '3.13'
        $config.gitUserName | Should -BeExactly "Zo$([char]0xEB)"
    }

    It 'lets an explicit -Profile replace the components saved in a file' {
        Write-TestFile $file '{"components":["editors"],"skip":["windows"]}'
        $config = Resolve-Config -ConfigFile $file -Explicit @{ profile = 'minimal' }
        @($config.components).Count | Should -Be 0
        $config.skip | Should -Be @('windows')
    }

    It 'splits lists that arrive as one string, and reads a BOM' {
        (Resolve-Config -Explicit @{ skip = @('a, B', 'c') }).skip | Should -Be @('a', 'b', 'c')
        Write-TestFile $file '{"skip":["sre"]}' (New-Object System.Text.UTF8Encoding($true))
        (Resolve-Config -ConfigFile $file).skip | Should -Be @('sre')
    }

    It 'warns about an unknown field and carries on' {
        Mock Write-LogWarn { }
        Write-TestFile $file '{"colour":"red","profile":"dev"}'
        (Resolve-Config -ConfigFile $file).profile | Should -Be 'dev'
        Should -Invoke Write-LogWarn -Times 1 -ParameterFilter { $Message -match 'colour' }
    }

    It 'rejects <json>' -ForEach @(
        @{ json = 'not json' }, @{ json = '[1]' }, @{ json = '{"wslVersion":3}' }, @{ json = '{"wslVersion":"two"}' }, @{ json = '{"devDrive":"DD"}' }
        @{ json = '{"distroName":"x --bad"}' }, @{ json = '{"projectsDir":"relative"}' }, @{ json = '{"schemaVersion":2}' }, @{ json = '{"profile":["dev"]}' }, @{ json = '{"profile":{"id":"dev"}}' }
        @{ json = '{"toolsIn":"linux"}' }, @{ json = '{"toolsIn":"wsl","wslVersion":1}' }, @{ json = '{"linuxUser":"Sam"}' }, @{ json = '{"linuxUser":"root"}' }, @{ json = '{"linuxUser":"a;b"}' }
        @{ json = '{"linuxUser":"-x"}' }, @{ json = '{"linuxUser":"abcdefghijklmnopqrstuvwxyzabcdefg"}' }
    ) {
        Write-TestFile $file $json
        { Resolve-Config -ConfigFile $file } | Should -Throw
    }

    # The same cases as in desktop/src/core/config.test.ts.
    It 'accepts Node.js <_>' -ForEach 'lts', 'latest', '22', '22.11', '22.11.0' {
        (Resolve-Config -Explicit @{ nodeVersion = $_ }).nodeVersion | Should -BeExactly $_
    }

    It 'refuses Node.js "<_>" before anything runs' -ForEach 'banana', 'v22', '22.', '0', '01', '22.1.2.3', 'not valid!' {
        { Resolve-Config -Explicit @{ nodeVersion = $_ } } | Should -Throw "Setting 'nodeVersion' is not valid*"
    }

    It 'accepts Python <_>' -ForEach '3.13', '3.9', '3.13.1' {
        (Resolve-Config -Explicit @{ pythonVersion = $_ }).pythonVersion | Should -BeExactly $_
    }

    It 'refuses Python "<_>" before anything runs' -ForEach 'banana', '3', '2.7', '3.13t', '3.x', 'latest' {
        { Resolve-Config -Explicit @{ pythonVersion = $_ } } | Should -Throw "Setting 'pythonVersion' is not valid*"
    }

    It 'knows the latest Python only in Linux' {
        (Resolve-Config -Explicit @{ pythonVersion = 'latest'; toolsIn = 'wsl' }).pythonVersion | Should -BeExactly 'latest'
    }

    It 'reads toolsIn and linuxUser, with Windows as the default' {
        (Resolve-Config).toolsIn | Should -BeExactly 'windows'
        Write-TestFile $file '{"toolsIn":"WSL","linuxUser":"sam_1-x"}'
        $config = Resolve-Config -ConfigFile $file
        $config.toolsIn | Should -BeExactly 'wsl'
        $config.linuxUser | Should -BeExactly 'sam_1-x'
        (Resolve-Config -ConfigFile $file -Explicit @{ toolsIn = 'windows' }).toolsIn | Should -BeExactly 'windows'
    }

    It 'rejects a missing file' { { Resolve-Config -ConfigFile (Join-Path $TestDrive 'nope.json') } | Should -Throw '*not found*' }
}

Describe 'Relative paths' {
    It 'follow PowerShell''s location, and a bundle named in a file is next to it' {
        $folder = Join-Path $TestDrive 'team'
        [void](New-Item -ItemType Directory -Path $folder)
        Write-TestFile (Join-Path $folder 'my-pc.json') '{"profile":"minimal","bundlePath":"shared/bundle"}'
        Push-Location $folder
        try {
            # What .NET would use instead.
            [Environment]::CurrentDirectory | Should -Not -Be (Get-Location).ProviderPath
            $config = Resolve-Config -ConfigFile './my-pc.json'
            $config.profile | Should -Be 'minimal'
            $config.bundlePath | Should -Be ([System.IO.Path]::GetFullPath((Join-Path $folder 'shared/bundle')))
            (Resolve-Config -Explicit @{ bundlePath = 'mine.zip' }).bundlePath | Should -Be (Join-Path (Get-Location).ProviderPath 'mine.zip')
        } finally { Pop-Location }
        Push-Location $TestDrive
        try { (Resolve-Config -ConfigFile 'team/my-pc.json').bundlePath | Should -Match 'team[\\/]shared[\\/]bundle$' } finally { Pop-Location }
    }
}
