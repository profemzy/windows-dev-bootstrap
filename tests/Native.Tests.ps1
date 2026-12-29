BeforeAll {
    . (Join-Path $PSScriptRoot 'TestHelpers.ps1')
    Reset-TestState
    function Invoke-Child { param([string]$Command, [hashtable]$More = @{}) Invoke-Native -FilePath $PowerShellPath -ArgumentList @('-NoProfile', '-Command', $Command) @More }
}

Describe 'Invoke-Native' {
    It 'returns one object, whatever the program prints' {
        $result = @(Invoke-Child "'one'; 'two'; [Console]::Error.WriteLine('three'); exit 5")
        $result.Count | Should -Be 1
        $result[0].ExitCode | Should -Be 5
        $result[0].Output | Should -Match 'one'
        $result[0].Output | Should -Match 'three'
    }

    It 'leaves $LASTEXITCODE alone' {
        $global:LASTEXITCODE = 7
        [void](Invoke-Child 'exit 3')
        $global:LASTEXITCODE | Should -Be 7
        $global:LASTEXITCODE = 0
    }

    It 'does not throw on stderr under ErrorActionPreference Stop' {
        $ErrorActionPreference = 'Stop'
        (Invoke-Child "[Console]::Error.WriteLine('noise'); exit 0").ExitCode | Should -Be 0
    }

    It 'throws on an exit code outside AllowedExitCodes, with the last line' {
        { Invoke-Child "'the reason'; exit 4" @{ AllowedExitCodes = @(0, 3) } } | Should -Throw '*code 4*the reason*'
        (Invoke-Child 'exit 3' @{ AllowedExitCodes = @(0, 3) }).ExitCode | Should -Be 3
    }

    It 'throws when the program does not exist' {
        { Invoke-Native -FilePath 'no-such-program-here' } | Should -Throw
    }

    It 'gives the program no input, so a question cannot hang it' {
        (Invoke-Child "if (`$null -eq [Console]::In.ReadLine()) { 'closed' }").Output | Should -Be 'closed'
    }

    It 'logs lines while the program is still running' {
        $script:seen = New-Object System.Collections.ArrayList
        Mock Write-LogLine { [void]$script:seen.Add([datetime]::UtcNow) }
        [void](Invoke-Child "'first'; Start-Sleep -Milliseconds 900; 'second'")
        ($script:seen[1] - $script:seen[0]).TotalMilliseconds | Should -BeGreaterThan 500
    }

    It 'passes awkward arguments intact' {
        $script = Join-Path $TestDrive 'args.ps1'
        Write-TestFile $script 'foreach ($a in $args) { "[$a]" }'
        $arguments = @('two words', '--add "x y" --z', 'plain')
        (Invoke-Native -FilePath $PowerShellPath -ArgumentList (@('-NoProfile', '-File', $script) + $arguments)).Output |
            Should -BeExactly "[two words]`n[--add `"x y`" --z]`n[plain]"
    }
}

Describe 'ConvertTo-CleanOutput' {
    It 'drops <name>' -ForEach @(
        @{ name = 'a spinner'; text = "`r   - `r   \ `r   | " }
        @{ name = 'a progress bar'; text = "  $([string][char]0x2588 * 5)$([string][char]0x2592 * 5)  1 MB / 2 MB" }
        @{ name = 'blank text'; text = '   ' }
    ) { ConvertTo-CleanOutput $text | Should -BeNullOrEmpty }

    It 'keeps the last frame and strips colour' {
        ConvertTo-CleanOutput "10%`r$([char]27)[32mDone$([char]27)[0m" | Should -BeExactly 'Done'
    }
}

Describe 'Join-NativeArgument' {
    It 'quotes as Windows programs expect' {
        Join-NativeArgument -ArgumentList @('plain', 'two words', '', 'a"b', 'C:\dir with space\', 'C:\x\', 'q\"r', 'tab	x') |
            Should -BeExactly ('plain "two words" "" "a\"b" "C:\dir with space\\" C:\x\ "q\\\"r" "tab	x"' -replace '\\t', '\t')
        Join-NativeArgument -ArgumentList @() | Should -BeExactly ''
    }
}

Describe 'Invoke-NativeStream' {
    BeforeAll {
        function Invoke-Stream {
            param([string]$Command, [hashtable]$More = @{})
            $script:seen = New-Object System.Collections.ArrayList
            Invoke-NativeStream -FilePath $PowerShellPath -ArgumentList @('-NoProfile', '-Command', $Command) @More -OnLine {
                param([string]$Line, [bool]$IsError)
                [void]$script:seen.Add([PSCustomObject]@{ Line = $Line; IsError = $IsError; At = Get-Date })
            }
        }
    }

    It 'gives the lines of both streams as they arrive, and the exit code' {
        $result = Invoke-Stream "[Console]::Out.WriteLine('one'); [Console]::Out.Flush(); Start-Sleep -Milliseconds 1200; [Console]::Error.WriteLine('two'); exit 5"
        $result.ExitCode | Should -Be 5
        $result.TimedOut | Should -BeFalse
        ($script:seen | Where-Object { $_.Line -eq 'one' }).IsError | Should -BeFalse
        ($script:seen | Where-Object { $_.Line -eq 'two' }).IsError | Should -BeTrue
        (($script:seen | Where-Object { $_.Line -eq 'two' }).At - ($script:seen | Where-Object { $_.Line -eq 'one' }).At).TotalMilliseconds | Should -BeGreaterThan 700
    }

    It 'reads UTF-8, whatever the console uses' {
        [void](Invoke-Stream '$b = [byte[]](0x63, 0xC3, 0xA9, 0x0A); $o = [Console]::OpenStandardOutput(); $o.Write($b, 0, 4); $o.Flush()')
        $script:seen[0].Line | Should -BeExactly ('c' + [char]0xE9)
    }

    It 'does not stall on a lot of output, errors and input at once' {
        $command = '$x = "x" * 1000; 1..300 | ForEach-Object { [Console]::Out.WriteLine($x); [Console]::Error.WriteLine($x) }; [Console]::Out.WriteLine(([Console]::In.ReadToEnd() -creplace "[^a]").Length)'
        $result = Invoke-Stream $command @{ StandardInput = ('a' * 400000); TimeoutSeconds = 60 }
        $result.ExitCode | Should -Be 0
        $script:seen.Count | Should -Be 601
        # Only the letters count: Windows PowerShell can put a byte order mark in front, which is one character or three.
        [int]@($script:seen | Where-Object { $_.Line.Length -lt 10 })[0].Line | Should -Be 400000
    }

    It 'stops the program at the time limit' {
        $result = Invoke-Stream '[Console]::Out.WriteLine($PID); [Console]::Out.Flush(); Start-Sleep 60' @{ TimeoutSeconds = 5 }
        $result.TimedOut | Should -BeTrue
        Start-Sleep -Milliseconds 300
        Get-Process -Id ([int]$script:seen[0].Line) -ErrorAction SilentlyContinue | Should -BeNullOrEmpty
    }

    It 'stops the program when a line cannot be handled' {
        $script:child = 0
        { Invoke-NativeStream -FilePath $PowerShellPath -ArgumentList @('-NoProfile', '-Command', '[Console]::Out.WriteLine($PID); [Console]::Out.Flush(); Start-Sleep 60') -OnLine { param($Line) $script:child = [int]$Line; throw 'broken' } } | Should -Throw 'broken'
        Start-Sleep -Milliseconds 300
        Get-Process -Id $script:child -ErrorAction SilentlyContinue | Should -BeNullOrEmpty
    }

    It 'throws when the program does not exist' {
        { Invoke-NativeStream -FilePath 'no-such-program-here' } | Should -Throw
    }
}
