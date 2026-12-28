# Runs the real component scripts against a throwaway home folder.
# The PowerShell profile item is left out: Windows resolves Documents through the shell, not the environment,
# so it would edit the real profile. ProjectsDir is empty for the same reason: it would set a real variable.
BeforeAll {
    . (Join-Path $PSScriptRoot 'TestHelpers.ps1')
    $catalog = Import-Catalog (Join-Path $RepoRoot 'config/catalog.json')
    $saved = @{ USERPROFILE = $env:USERPROFILE; LOCALAPPDATA = $env:LOCALAPPDATA; HOME = $env:HOME }

    function Invoke-Component {
        # Returns a hashtable of item id to status.
        param([string]$Script, [string[]]$Id, [switch]$DryRun)
        Reset-TestState
        $context = Get-TestContext @{ ProjectsDir = ''; NonInteractive = $true; DryRun = [bool]$DryRun; Items = @($catalog.items | Where-Object { $Id -contains $_.id }) }
        & (Join-Path $RepoRoot "scripts/$Script") -Context $context | Out-Null
        $status = @{}
        foreach ($entry in $context.State.Results) { $status[$entry.id] = $entry.status }
        return $status
    }
    function Get-Snapshot {
        # Every file under the home folder with its bytes and timestamp.
        (Get-ChildItem -LiteralPath $folder -Recurse -Force -File | Sort-Object FullName | ForEach-Object {
                '{0}|{1}|{2}' -f $_.FullName, $_.LastWriteTimeUtc.Ticks, (Get-FileHash -LiteralPath $_.FullName).Hash
            }) -join "`n"
    }
    function New-TestFile {
        param([string]$Path, [string]$Text)
        $full = Join-Path $folder $Path
        [void](New-Item -ItemType Directory -Path (Split-Path -Parent $full) -Force)
        Write-TestFile $full $Text
        return $full
    }
}
Describe 'Component scripts and the files in a home folder' {
    BeforeEach {
        $folder = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        [void](New-Item -ItemType Directory -Path $folder)
        $env:USERPROFILE = $folder
        $env:HOME = $folder
        $env:LOCALAPPDATA = Join-Path $folder 'Local'
    }
    AfterAll { foreach ($name in $saved.Keys) { [Environment]::SetEnvironmentVariable($name, $saved[$name]) } }

    Context '04: Git Bash' {
        It 'survives three runs, keeps what the user wrote, and changes nothing after the first' {
            $bashrc = New-TestFile '.bashrc' "export MINE=1`nalias x='echo `$_'`n"
            (Invoke-Component '04-Configure-Shells.ps1' 'git-bash-config')['git-bash-config'] | Should -Be 'installed'
            $first = Get-Snapshot
            Read-TextFile $bashrc | Should -BeLike "export MINE=1`nalias x='echo `$_'`n`n# >>> windows-dev-bootstrap >>>`n*"
            foreach ($run in 2, 3) {
                (Invoke-Component '04-Configure-Shells.ps1' 'git-bash-config')['git-bash-config'] | Should -Be 'already-present'
                Get-Snapshot | Should -BeExactly $first
            }
        }

        It 'repairs a .bashrc that 1.0.0 damaged' {
            $old = "# >>> windows-dev-bootstrap >>>`nif [ -d `"`$HOME/.bashrc.d`" ]; then`n    for _win_rc in `"`$HOME/.bashrc.d/`"*.bash; do`n        [ -r `"`$_win_rc`" ] && source `"`$_win_rc`"`n    done`n    unset _win_rc`nfi`n# <<< windows-dev-bootstrap <<<"
            $good = "export MINE=1`n`n$old`n"
            $bashrc = New-TestFile '.bashrc' ([regex]::Replace($good, '(?ms)^# >>>.*?<<<\n', "$old`n"))
            (Read-TextFile $bashrc).Length | Should -BeGreaterThan ($good.Length * 2)
            (Invoke-Component '04-Configure-Shells.ps1' 'git-bash-config')['git-bash-config'] | Should -Be 'installed'
            $text = Read-TextFile $bashrc
            [regex]::Matches($text, 'export MINE=1').Count | Should -Be 1
            [regex]::Matches($text, '>>> windows-dev-bootstrap >>>').Count | Should -Be 1
            $text | Should -Not -Match '_win_rc'
        }

        It 'adds to an existing .profile instead of hiding it behind a new .bash_profile' {
            $login = New-TestFile '.profile' "export LOGIN=1`n"
            [void](Invoke-Component '04-Configure-Shells.ps1' 'git-bash-config')
            Read-TextFile $login | Should -BeLike "export LOGIN=1*.bashrc*"
            Test-Path (Join-Path $folder '.bash_profile') | Should -BeFalse
        }

        It 'uses the home folder Git Bash uses, not USERPROFILE, when they differ' {
            $env:HOME = Join-Path $folder 'network-home'
            [void](New-Item -ItemType Directory -Path $env:HOME)
            [void](Invoke-Component '04-Configure-Shells.ps1' 'git-bash-config')
            Join-Path $env:HOME '.bashrc' | Should -Exist
            Join-Path $env:HOME '.config/windev-bootstrap/bash/init.bash' | Should -Exist
            Join-Path $folder '.bashrc' | Should -Not -Exist
        }

        It 'writes nothing in a dry run' {
            [void](New-TestFile '.bashrc' "export MINE=1`n")
            $before = Get-Snapshot
            (Invoke-Component '04-Configure-Shells.ps1' 'git-bash-config' -DryRun)['git-bash-config'] | Should -Be 'planned'
            Get-Snapshot | Should -BeExactly $before
        }
    }

    Context '04: Windows Terminal font' {
        BeforeAll {
            $relative = 'Local/Packages/Microsoft.WindowsTerminal_8wekyb3d8bbwe/LocalState/settings.json'
            $face = '"face": "JetBrainsMono Nerd Font"'
        }
        BeforeEach { [void](New-TestFile 'Local/Microsoft/Windows/Fonts/JetBrainsMonoNerdFont-Regular.ttf' 'font') }

        It 'inserts the font and leaves every other character alone: <name>' -ForEach @(
            @{ name = 'comments, trailing commas and tricky strings'
                before = "// top `"profiles`": {}`r`n{`r`n  /* block } */`r`n  `"a`": `"x } \`" // no`",`r`n  `"profiles`": {`r`n    `"list`": [ { `"font`": { `"face`": `"Other`" } }, ],`r`n    `"defaults`": {"
                after = " // mine`r`n      `"opacity`": 90,`r`n    },`r`n  },`r`n}`r`n"
                insert = ' "font": { "face": "JetBrainsMono Nerd Font" },'
            }
            @{ name = 'empty defaults'; before = '{ "profiles": { "defaults": {'; after = '}, "list": [] } }'; insert = ' "font": { "face": "JetBrainsMono Nerd Font" }' }
            @{ name = 'a font without a face'; before = '{"profiles":{"defaults":{"font":{'; after = '"size":11}}}}'; insert = ' "face": "JetBrainsMono Nerd Font",' }
            @{ name = 'no profiles at all'; before = '{'; after = ' "theme": "dark" }'; insert = ' "profiles": { "defaults": { "font": { "face": "JetBrainsMono Nerd Font" } } },' }
        ) {
            $file = New-TestFile $relative ($before + $after)
            (Invoke-Component '04-Configure-Shells.ps1' 'terminal-font')['terminal-font'] | Should -Be 'installed'
            Read-TextFile $file | Should -BeExactly ($before + $insert + $after)

            $first = Get-Snapshot
            (Invoke-Component '04-Configure-Shells.ps1' 'terminal-font')['terminal-font'] | Should -Be 'already-present'
            Get-Snapshot | Should -BeExactly $first
        }

        It 'keeps a font the user chose' -ForEach @(
            @{ text = '{ "profiles": { "defaults": { "font": { "face": "Consolas" } } } }' }
            @{ text = '{ "profiles": { "defaults": { "fontFace": "Consolas" } } }' }
        ) {
            $file = New-TestFile $relative $text
            (Invoke-Component '04-Configure-Shells.ps1' 'terminal-font')['terminal-font'] | Should -Be 'already-present'
            Read-TextFile $file | Should -BeExactly $text
        }

        It 'leaves a layout it does not understand alone: <text>' -ForEach @(
            @{ text = '{ "profiles": [ { "name": "old layout" } ] }' }, @{ text = '{ "profiles": { "defaults": ' }, @{ text = '[]' }, @{ text = '' }, @{ text = '{ broken' }
        ) {
            $file = New-TestFile $relative $text
            (Invoke-Component '04-Configure-Shells.ps1' 'terminal-font')['terminal-font'] | Should -Be 'skipped'
            [string](Read-TextFile $file) | Should -BeExactly $text
        }

        It 'does not select a font that is not installed' {
            Remove-Item (Join-Path $folder 'Local/Microsoft') -Recurse
            $file = New-TestFile $relative '{}'
            # The runner itself could have the font in C:\Windows\Fonts.
            if ($env:WINDIR -and (Test-Path (Join-Path $env:WINDIR 'Fonts/JetBrainsMonoNerdFont-*.ttf'))) { Set-ItResult -Skipped -Because 'the font is installed on this PC'; return }
            (Invoke-Component '04-Configure-Shells.ps1' 'terminal-font')['terminal-font'] | Should -Be 'skipped'
            Read-TextFile $file | Should -BeExactly '{}'
        }
    }

    Context '12: shared agent instructions' {
        BeforeAll { $all = @('agents-md', 'agents-wiring', 'agents-skills') }

        It 'keeps existing AGENTS.md and CLAUDE.md content, and changes nothing the second time' {
            $shared = New-TestFile 'AGENTS.md' "# My rules`n"
            $claude = New-TestFile '.claude/CLAUDE.md' "# Claude only`r`nBe brief.`r`n"
            [void](New-TestFile '.agents/skills/deploy/SKILL.md' 'skill')
            $status = Invoke-Component '12-Migrate-AgentsAndSkills.ps1' $all
            $status['agents-md'] | Should -Be 'already-present'
            $status['agents-wiring'] | Should -Be 'installed'
            $status['agents-skills'] | Should -Be 'installed'
            Read-TextFile $shared | Should -BeExactly "# My rules`n"
            Read-TextFile $claude | Should -BeExactly "# Claude only`r`nBe brief.`r`n`r`n@~/AGENTS.md`r`n"
            Read-TextFile (Join-Path $folder '.claude/skills/deploy/SKILL.md') | Should -Be 'skill'

            $first = Get-Snapshot
            $again = Invoke-Component '12-Migrate-AgentsAndSkills.ps1' $all
            foreach ($id in $all) { $again[$id] | Should -Be 'already-present' }
            Get-Snapshot | Should -BeExactly $first
        }

        It 'connects every agent in the list that is on this PC, and no other' {
            [void](New-TestFile 'AGENTS.md' "# My rules`n")
            $agents = @((Read-TextFile (Join-Path $RepoRoot 'config/agents/agents.json') | ConvertFrom-Json).agents)
            $agents.Count | Should -BeGreaterThan 5
            Mock Test-CommandExists { $false }
            $absent = $agents[-1]
            foreach ($agent in $agents) {
                if ($agent.name -ne $absent.name) { [void](New-Item -ItemType Directory -Force -Path (Join-Path $folder $agent.folders[0])) }
            }
            [void](Invoke-Component '12-Migrate-AgentsAndSkills.ps1' 'agents-wiring')
            foreach ($agent in $agents) {
                $expected = "$($agent.line)`n"
                if ($agent.name -eq $absent.name) { $expected = $null }
                Read-TextFile (Join-Path $folder $agent.file) | Should -BeExactly $expected -Because $agent.name
            }
        }

        It 'leaves a CLAUDE.md that is a symbolic link to AGENTS.md alone' {
            $shared = New-TestFile 'AGENTS.md' "# My rules`n"
            [void](New-Item -ItemType Directory -Path (Join-Path $folder '.claude'))
            $link = Join-Path $folder '.claude/CLAUDE.md'
            try { [void](New-Item -ItemType SymbolicLink -Path $link -Target $shared -ErrorAction Stop) }
            catch { Set-ItResult -Skipped -Because 'this account may not create symbolic links'; return }
            foreach ($run in 1, 2) { [void](Invoke-Component '12-Migrate-AgentsAndSkills.ps1' $all) }
            Read-TextFile $shared | Should -BeExactly "# My rules`n"
            (Get-Item -LiteralPath $link).LinkType | Should -Be 'SymbolicLink'
        }

        It 'does not add an import to a plain copy of AGENTS.md' {
            [void](New-TestFile 'AGENTS.md' "# My rules`n")
            $claude = New-TestFile '.claude/CLAUDE.md' "# My rules`n"
            [void](Invoke-Component '12-Migrate-AgentsAndSkills.ps1' $all)
            Read-TextFile $claude | Should -BeExactly "# My rules`n"
        }

        It 'never replaces a skill, and never replaces AGENTS.md from a bundle without being told to' {
            $shared = New-TestFile 'AGENTS.md' "# My rules`n"
            $skill = New-TestFile '.agents/skills/deploy/SKILL.md' 'mine'
            [void](New-TestFile 'bundle/AGENTS.md' '# Bundle')
            [void](New-TestFile 'bundle/.agents/skills/deploy/SKILL.md' 'theirs')
            [void](New-TestFile 'bundle/.agents/skills/extra/SKILL.md' 'extra')
            Reset-TestState
            $config = Resolve-Config -Explicit @{ bundlePath = (Join-Path $folder 'bundle') }
            $context = Get-TestContext @{ ProjectsDir = ''; NonInteractive = $true; Config = $config; Items = @($catalog.items | Where-Object { $all -contains $_.id }) }
            & (Join-Path $RepoRoot 'scripts/12-Migrate-AgentsAndSkills.ps1') -Context $context | Out-Null
            @($context.State.Results | Where-Object { $_.status -eq 'failed' }).Count | Should -Be 0
            Read-TextFile $shared | Should -BeExactly "# My rules`n"
            Read-TextFile $skill | Should -Be 'mine'
            Read-TextFile (Join-Path $folder '.agents/skills/extra/SKILL.md') | Should -Be 'extra'
        }

        It 'writes nothing in a dry run' {
            [void](New-TestFile '.claude/CLAUDE.md' 'x')
            $before = Get-Snapshot
            [void](Invoke-Component '12-Migrate-AgentsAndSkills.ps1' $all -DryRun)
            Get-Snapshot | Should -BeExactly $before
        }
    }
}
