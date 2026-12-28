BeforeAll {
    . (Join-Path $PSScriptRoot 'TestHelpers.ps1')
    Reset-TestState
    # The loader exactly as 1.0.0 shipped it, and the way 1.0.0 applied it.
    $loader = @(
        'if [ -d "$HOME/.bashrc.d" ]; then', '    for _win_rc in "$HOME/.bashrc.d/"*.bash; do',
        '        [ -r "$_win_rc" ] && source "$_win_rc"', '    done', '    unset _win_rc', 'fi'
    ) -join "`n"
    $start = '# >>> windows-dev-bootstrap >>>'
    $end = '# <<< windows-dev-bootstrap <<<'
    function Invoke-LegacyUpdate {
        param([string]$Text)
        $block = "$start`n$loader`n$end"
        $pattern = "(?ms)^$([regex]::Escape($start))\r?\n.*?^$([regex]::Escape($end))\r?\n?"
        if ([regex]::IsMatch($Text, $pattern)) { return [regex]::Replace($Text, $pattern, "$block`n") }
        if ([string]::IsNullOrWhiteSpace($Text)) { return "$block`n" }
        return $Text.TrimEnd("`r", "`n") + "`n`n$block`n"
    }
}

Describe 'Set-ManagedFileBlock' {
    BeforeEach {
        $context = Get-TestContext
        $path = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
    }

    It 'gives the same file after one, two and three runs, with $ kept literal' {
        Write-TestFile $path "alias ll='ls -l'`n"
        Set-ManagedFileBlock -Context $context -Path $path -MarkerName 'windows-dev-bootstrap' -Content $loader | Should -BeTrue
        $once = Read-TextFile $path
        $once | Should -BeExactly "alias ll='ls -l'`n`n$start`n$loader`n$end`n"
        Set-ManagedFileBlock -Context $context -Path $path -MarkerName 'windows-dev-bootstrap' -Content $loader | Should -BeFalse
        Set-ManagedFileBlock -Context $context -Path $path -MarkerName 'windows-dev-bootstrap' -Content $loader | Should -BeFalse
        Read-TextFile $path | Should -BeExactly $once
    }

    It 'replaces changed content literally: <content>' -ForEach @(
        @{ content = '$_ $& $1 $$ ${name} $` $''' }, @{ content = 'back\slash \n (a|b)*' }, @{ content = '' }
    ) {
        Write-TestFile $path "before`n"
        [void](Set-ManagedFileBlock -Context $context -Path $path -MarkerName 'm' -Content 'old')
        [System.IO.File]::AppendAllText($path, "after`n")
        [void](Set-ManagedFileBlock -Context $context -Path $path -MarkerName 'm' -Content $content)
        Read-TextFile $path | Should -BeExactly "before`n`n# >>> m >>>`n$content`n# <<< m <<<`nafter`n"
    }

    It 'follows CRLF line endings and stays stable' {
        Write-TestFile $path "one`r`ntwo`r`n"
        [void](Set-ManagedFileBlock -Context $context -Path $path -MarkerName 'm' -Content "a`nb")
        Read-TextFile $path | Should -BeExactly "one`r`ntwo`r`n`r`n# >>> m >>>`r`na`r`nb`r`n# <<< m <<<`r`n"
        Set-ManagedFileBlock -Context $context -Path $path -MarkerName 'm' -Content "a`r`nb" | Should -BeFalse
    }

    It 'creates a missing file and its folder' {
        $nested = Join-Path $path 'sub/file.txt'
        [void](Set-ManagedFileBlock -Context $context -Path $nested -MarkerName 'm' -Content 'x' -CommentPrefix '//')
        Read-TextFile $nested | Should -BeExactly "// >>> m >>>`nx`n// <<< m <<<`n"
    }

    It 'keeps the encoding: <name>' -ForEach @(
        @{ name = 'UTF-8 with BOM'; encoding = (New-Object System.Text.UTF8Encoding($true)) }
        @{ name = 'UTF-16'; encoding = [System.Text.Encoding]::Unicode }
        @{ name = 'Latin-1'; encoding = [System.Text.Encoding]::GetEncoding(28591) }
    ) {
        $user = "caf$([char]0xE9)`n"
        Write-TestFile $path $user $encoding
        [void](Set-ManagedFileBlock -Context $context -Path $path -MarkerName 'm' -Content 'x')
        $expected = Join-Path $TestDrive 'expected'
        Write-TestFile $expected "$user`n# >>> m >>>`nx`n# <<< m <<<`n" $encoding
        [System.IO.File]::ReadAllBytes($path) | Should -Be ([System.IO.File]::ReadAllBytes($expected))
    }

    It 'refuses to touch a file whose block has no end, or is there twice' {
        foreach ($text in "# >>> m >>>`nx`nmine`n", "# >>> m >>>`n# <<< m <<<`n# >>> m >>>`n# <<< m <<<`n") {
            Write-TestFile $path $text
            { Set-ManagedFileBlock -Context $context -Path $path -MarkerName 'm' -Content 'y' } | Should -Throw '*Nothing was changed*'
            Read-TextFile $path | Should -BeExactly $text
        }
    }

    It 'backs up the original once and records it' {
        Write-TestFile $path 'original'
        [void](Set-ManagedFileBlock -Context $context -Path $path -MarkerName 'a' -Content '1')
        [void](Set-ManagedFileBlock -Context $context -Path $path -MarkerName 'b' -Content '2')
        $other = "$path.other"
        Write-TestFile $other 'second'
        [void](Write-TextFileIfChanged -Context $context -Path $other -Content 'new')
        $manifest = ConvertFrom-Json (Read-TextFile (Join-Path $context.BackupDir 'manifest.json'))
        @($manifest).Count | Should -Be 2
        Read-TextFile $manifest[0].backup | Should -BeExactly 'original'
        $manifest[1].original | Should -Be (Resolve-Path $other).ProviderPath
    }

    It 'writes nothing in a dry run' {
        $dry = Get-TestContext @{ DryRun = $true }
        Write-TestFile $path 'original'
        Set-ManagedFileBlock -Context $dry -Path $path -MarkerName 'm' -Content 'x' | Should -BeTrue
        Write-TextFileIfChanged -Context $dry -Path $path -Content 'x' | Should -BeTrue
        New-DirectoryIfMissing -Context $dry -Path "$path.dir" | Should -BeTrue
        Backup-UserFile -Context $dry -Path $path | Should -BeNullOrEmpty
        Read-TextFile $path | Should -BeExactly 'original'
        Test-Path "$path.dir" | Should -BeFalse
        Test-Path $dry.BackupDir | Should -BeFalse
    }
}

Describe 'Repair of ~/.bashrc files damaged by 1.0.0' {
    BeforeEach {
        $context = Get-TestContext
        $path = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
    }

    It 'the old code really did corrupt the file on its second run' {
        $first = Invoke-LegacyUpdate "alias a=b`n"
        $second = Invoke-LegacyUpdate $first
        $second | Should -Not -BeExactly $first
        $second.Length | Should -BeGreaterThan ($first.Length * 2)
    }

    It 'restores the file after <runs> old runs (text before: <hasBefore>, after: <hasAfter>)' -ForEach @(
        foreach ($runs in 2, 3, 4) {
            @{ runs = $runs; hasBefore = $true; hasAfter = $true }
            @{ runs = $runs; hasBefore = $true; hasAfter = $false }
            @{ runs = $runs; hasBefore = $false; hasAfter = $true }
            @{ runs = $runs; hasBefore = $false; hasAfter = $false }
        }
    ) {
        $before = ''
        if ($hasBefore) { $before = "export A=1`nif true; then`n    alias g='git'`nfi`n" }
        $after = ''
        if ($hasAfter) { $after = "export PATH=`"`$HOME/bin:`$PATH`"`neval `"`$(tool init)`"`n" }
        $good = (Invoke-LegacyUpdate $before) + $after
        $damaged = $good
        for ($i = 1; $i -lt $runs; $i++) { $damaged = Invoke-LegacyUpdate $damaged }
        Write-TestFile $path $damaged

        [void](Set-ManagedFileBlock -Context $context -Path $path -MarkerName 'windows-dev-bootstrap' -Content $loader)
        Read-TextFile $path | Should -BeExactly $good
        $manifest = ConvertFrom-Json (Read-TextFile (Join-Path $context.BackupDir 'manifest.json'))
        Read-TextFile @($manifest)[0].backup | Should -BeExactly $damaged
    }

    It 'changes nothing when the damaged part holds an edit it cannot place' {
        $damaged = Invoke-LegacyUpdate (Invoke-LegacyUpdate "alias a=b`n")
        $edited = $damaged.Insert($damaged.IndexOf('    done'), "export ONLY_COPY=1`n")
        Write-TestFile $path $edited
        { Set-ManagedFileBlock -Context $context -Path $path -MarkerName 'windows-dev-bootstrap' -Content $loader } | Should -Throw '*damaged by an earlier version*'
        Read-TextFile $path | Should -BeExactly $edited
    }
}
