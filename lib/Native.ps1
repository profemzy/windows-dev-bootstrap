# Running external programs. Loaded by Common.ps1.

function ConvertTo-NativeArgument {
    <#
    .SYNOPSIS
        Compensates for Windows PowerShell 5.1, which neither escapes embedded quotes nor passes empty arguments.
    #>
    param([Parameter(Mandatory = $true)][AllowEmptyString()][string]$Argument)
    if ($PSVersionTable.PSVersion -ge [version]'7.3') { return $Argument }
    if ($Argument -eq '') { return '""' }
    return ($Argument -replace '(\\*)"', '$1$1\"')
}

function ConvertTo-CleanOutput {
    <#
    .SYNOPSIS
        Removes colour codes, spinner frames and progress bars from one line of program output.
        Returns $null when nothing meaningful is left.
    #>
    param([Parameter(Mandatory = $true)][AllowEmptyString()][string]$Text)
    $clean = $Text -replace '\x1b\[[0-9;?]*[ -/]*[@-~]', '' -replace '\x1b\][^\x07]*\x07', '' -replace '\x00', ''
    # Programs redraw a line with carriage returns; only the last non-empty frame matters.
    $frames = @($clean -split '\r' | Where-Object { $_.Trim() -ne '' })
    if ($frames.Count -eq 0) { return $null }
    $last = $frames[$frames.Count - 1].TrimEnd()
    if ($last.Trim() -match '^[-\\|/]$') { return $null }
    if ($last -match '[\u2588-\u2592]') { return $null }
    return $last
}

function Invoke-Native {
    <#
    .SYNOPSIS
        Runs a program, streaming its output live to the log, and returns { ExitCode; Output }.
    .DESCRIPTION
        Nothing else reaches the pipeline and $LASTEXITCODE is left as it was, so a tolerated failure cannot
        be mistaken for the caller's own result.

        Without -AllowedExitCodes the function never throws on an exit code: check .ExitCode yourself.
        With it, any other exit code throws. A program that cannot be started always throws.

        Standard input is closed, so a program that asks a question fails instead of hanging, and cannot
        consume the desktop app's prompt replies.
    .PARAMETER Quiet
        Do not log the output. For probes.
    .EXAMPLE
        $r = Invoke-Native -FilePath 'git' -ArgumentList @('config', '--global', '--get', 'user.name') -Quiet
        if ($r.ExitCode -eq 0) { $r.Output }
    .EXAMPLE
        [void](Invoke-Native -FilePath 'wsl.exe' -ArgumentList @('--update') -AllowedExitCodes 0)
    #>
    param(
        [Parameter(Mandatory = $true)][string]$FilePath,
        [AllowEmptyCollection()][AllowEmptyString()][string[]]$ArgumentList = @(),
        [int[]]$AllowedExitCodes,
        [switch]$Quiet
    )

    $savedExitCode = 0
    if (Get-Variable -Name LASTEXITCODE -Scope Global -ErrorAction SilentlyContinue) {
        if ($null -ne $global:LASTEXITCODE) { $savedExitCode = $global:LASTEXITCODE }
    }
    $nativeArgs = @($ArgumentList | ForEach-Object { ConvertTo-NativeArgument -Argument $_ })
    $lines = New-Object System.Collections.Generic.List[string]
    $exitCode = 0

    # 5.1 turns redirected stderr into error records, which would throw under 'Stop'.
    $ErrorActionPreference = 'Continue'
    $PSNativeCommandUseErrorActionPreference = $false
    [void]$PSNativeCommandUseErrorActionPreference
    try {
        # Resolve first: with 'Continue' above, a missing program would otherwise look like success.
        [void](Get-Command -Name $FilePath -ErrorAction Stop)
        $global:LASTEXITCODE = 0
        @() | & $FilePath @nativeArgs 2>&1 | ForEach-Object {
            $text = if ($_ -is [System.Management.Automation.ErrorRecord]) { $_.Exception.Message } else { [string]$_ }
            foreach ($part in ($text -split '\n')) {
                $clean = ConvertTo-CleanOutput -Text $part
                if ($null -ne $clean) {
                    $lines.Add($clean)
                    if (-not $Quiet) { Write-LogLine -Line "    $clean" }
                }
            }
        }
        $exitCode = [int]$global:LASTEXITCODE
    } finally {
        $global:LASTEXITCODE = $savedExitCode
    }

    if ($PSBoundParameters.ContainsKey('AllowedExitCodes') -and $AllowedExitCodes -notcontains $exitCode) {
        $detail = ''
        if ($lines.Count -gt 0) { $detail = ': ' + $lines[$lines.Count - 1].Trim() }
        throw "'$(Split-Path -Leaf $FilePath)' exited with code $exitCode$detail"
    }
    return [PSCustomObject]@{ ExitCode = $exitCode; Output = ($lines -join "`n") }
}

function Join-NativeArgument {
    <#
    .SYNOPSIS
        One command line that Windows programs split back into exactly these arguments (CommandLineToArgvW).
    #>
    param([AllowEmptyCollection()][AllowEmptyString()][string[]]$ArgumentList = @())
    $quoted = foreach ($argument in $ArgumentList) {
        if ($argument -ne '' -and $argument -notmatch '[\s"]') { $argument; continue }
        # Backslashes are special only in front of a quote, the closing one included.
        '"' + ($argument -replace '(\\*)"', '$1$1\"' -replace '(\\+)$', '$1$1') + '"'
    }
    return (@($quoted) -join ' ')
}

function Invoke-NativeStream {
    <#
    .SYNOPSIS
        Runs a program and calls -OnLine for every line as it arrives. Returns { ExitCode; TimedOut }.
    .DESCRIPTION
        For output that has to be read exactly, which Invoke-Native cannot promise: there, the text goes through
        the console's code page, and Windows PowerShell 5.1 turns errors into error records.

        Output is read as UTF-8. Both streams are read all the time, so neither can fill up and stall the program.
        Standard input is closed after -StandardInput, which must be ASCII. Windows PowerShell 5.1 can put a byte
        order mark in front of it, so the program must be able to ignore one. When the pipeline is stopped or a time
        limit is reached, the program is stopped too. Does not touch $LASTEXITCODE.
    .PARAMETER OnLine
        Called with -Line and -IsError. It runs below this function, so it can see the variables of both. Give the
        ones it needs names of their own.
    .PARAMETER TimeoutSeconds
        0 waits for as long as it takes.
    #>
    param(
        [Parameter(Mandatory = $true)][string]$FilePath,
        [AllowEmptyCollection()][AllowEmptyString()][string[]]$ArgumentList = @(),
        [scriptblock]$OnLine,
        [AllowEmptyString()][string]$StandardInput = '',
        [int]$TimeoutSeconds = 0
    )
    # Looked up here: Process.Start would try the current folder first.
    $command = Get-Command -Name $FilePath -CommandType Application -ErrorAction Stop | Select-Object -First 1
    $start = New-Object System.Diagnostics.ProcessStartInfo
    $start.FileName = $command.Source
    $start.Arguments = Join-NativeArgument -ArgumentList $ArgumentList
    $start.UseShellExecute = $false
    $start.CreateNoWindow = $true
    $start.RedirectStandardInput = $true
    $start.RedirectStandardOutput = $true
    $start.RedirectStandardError = $true
    $start.StandardOutputEncoding = New-Object System.Text.UTF8Encoding($false)
    $start.StandardErrorEncoding = New-Object System.Text.UTF8Encoding($false)

    $process = New-Object System.Diagnostics.Process
    $process.StartInfo = $start
    $clock = [System.Diagnostics.Stopwatch]::StartNew()
    $quiet = [System.Diagnostics.Stopwatch]::StartNew()
    $timedOut = $false
    $finished = $false
    [void]$process.Start()
    try {
        $bytes = [System.Text.Encoding]::ASCII.GetBytes($StandardInput)
        # In the background, because the program may write a lot before it reads all of this.
        $writing = $process.StandardInput.BaseStream.WriteAsync($bytes, 0, $bytes.Length)
        $inputOpen = $true
        $readers = @(
            @{ Stream = $process.StandardOutput; Next = $process.StandardOutput.ReadLineAsync(); IsError = $false }
            @{ Stream = $process.StandardError; Next = $process.StandardError.ReadLineAsync(); IsError = $true }
        )
        while ($readers.Count -gt 0) {
            if ($inputOpen -and $writing.IsCompleted) {
                $inputOpen = $false
                # The program may have ended without reading it all, which its exit code will explain.
                try { $process.StandardInput.Close() } catch { Write-Verbose "Input: $($_.Exception.Message)" }
            }
            $waiting = [System.Threading.Tasks.Task[]]@($readers | ForEach-Object { $_.Next })
            # Short waits, so that Ctrl+C is noticed.
            $ready = [System.Threading.Tasks.Task]::WaitAny($waiting, 200)
            if ($ready -ge 0) {
                $reader = $readers[$ready]
                $line = $null
                if ($reader.Next.Status -eq 'RanToCompletion') { $line = $reader.Next.Result }
                if ($null -eq $line) {
                    $readers = @($readers | Where-Object { $_ -ne $reader })
                } else {
                    $quiet.Restart()
                    $reader.Next = $reader.Stream.ReadLineAsync()
                    if ($OnLine) { & $OnLine -Line $line -IsError $reader.IsError | Out-Null }
                }
            }
            # A program left behind in the background can hold on to the pipes after ours has ended.
            if ($process.HasExited -and $quiet.Elapsed.TotalSeconds -gt 5) { break }
            if ($TimeoutSeconds -gt 0 -and $clock.Elapsed.TotalSeconds -gt $TimeoutSeconds) { $timedOut = $true; break }
        }
        while (-not $timedOut -and -not $process.WaitForExit(200)) {
            if ($TimeoutSeconds -gt 0 -and $clock.Elapsed.TotalSeconds -gt $TimeoutSeconds) { $timedOut = $true }
        }
        $finished = -not $timedOut
        $exitCode = -1
        if ($finished) { $exitCode = $process.ExitCode }
        return [PSCustomObject]@{ ExitCode = $exitCode; TimedOut = $timedOut }
    } finally {
        if (-not $finished) { try { $process.Kill() } catch { Write-Verbose 'The program had already ended.' } }
        $process.Dispose()
    }
}
