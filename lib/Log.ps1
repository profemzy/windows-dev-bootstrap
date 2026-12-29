# Logging, the GUI event protocol, and prompts. Loaded by Common.ps1.

# Process-wide state. Component scripts dot-source the library into their own scope, so anything that must be
# shared between them and the engine (log file, prompt counter, caches) lives in one global object.
if (-not (Get-Variable -Name WinDevState -Scope Global -ErrorAction SilentlyContinue)) {
    $global:WinDevState = @{
        LogPath         = $null
        Quiet           = $false
        PromptCounter   = 0
        WinGet          = $null
        WinGetInstalled = $null
        WinGetNoExport  = $false
        EngineActive    = $false
    }
}

function Write-LogLine {
    <#
    .SYNOPSIS
        Writes one line to the console and to the run log. Never writes to the pipeline.
    .PARAMETER FileOnly
        For details that help to explain a failure later, and that nobody wants to watch.
    #>
    param(
        [Parameter(Mandatory = $true)][AllowEmptyString()][string]$Line,
        [ConsoleColor]$Color,
        [switch]$FileOnly
    )
    if (-not $global:WinDevState.Quiet -and -not $FileOnly) {
        if ($PSBoundParameters.ContainsKey('Color')) {
            Write-Host $Line -ForegroundColor $Color
        } else {
            Write-Host $Line
        }
    }
    if ($global:WinDevState.LogPath) {
        try {
            $stamped = '{0}  {1}{2}' -f (Get-Date).ToString('HH:mm:ss'), $Line, [Environment]::NewLine
            [System.IO.File]::AppendAllText($global:WinDevState.LogPath, $stamped, (New-Object System.Text.UTF8Encoding($false)))
        } catch {
            # Losing the log file must not stop an install. Say so once and carry on.
            $global:WinDevState.LogPath = $null
            Write-Host "[WARN]    Could not write the log file: $($_.Exception.Message)"
        }
    }
}

function Write-LogInfo {
    <# .SYNOPSIS Logs progress. #>
    param([Parameter(Mandatory = $true)][AllowEmptyString()][string]$Message)
    Write-LogLine -Line "[INFO]    $Message" -Color Cyan
}

function Write-LogSuccess {
    <# .SYNOPSIS Logs something that was done or confirmed. #>
    param([Parameter(Mandatory = $true)][AllowEmptyString()][string]$Message)
    Write-LogLine -Line "[OK]      $Message" -Color Green
}

function Write-LogWarn {
    <# .SYNOPSIS Logs something the user should know about. #>
    param([Parameter(Mandatory = $true)][AllowEmptyString()][string]$Message)
    Write-LogLine -Line "[WARN]    $Message" -Color Yellow
}

function Write-LogError {
    <# .SYNOPSIS Logs a failure. #>
    param([Parameter(Mandatory = $true)][AllowEmptyString()][string]$Message)
    Write-LogLine -Line "[ERROR]   $Message" -Color Red
}

function Write-LogDryRun {
    <# .SYNOPSIS Logs what a real run would do. #>
    param([Parameter(Mandatory = $true)][AllowEmptyString()][string]$Message)
    Write-LogLine -Line "[DRY-RUN] $Message" -Color Magenta
}

function ConvertTo-AsciiJson {
    <#
    .SYNOPSIS
        Serialises to JSON with every non-ASCII character escaped, so the bytes survive any console code page.
    #>
    param(
        [Parameter(Mandatory = $true)]$InputObject,
        [switch]$Compress
    )
    $json = ConvertTo-Json -InputObject $InputObject -Depth 10 -Compress:$Compress
    return [regex]::Replace($json, '[^\x00-\x7E]', { param($m) '\u{0:x4}' -f [int][char]$m.Value })
}

function Write-StdoutLine {
    <# .SYNOPSIS Writes a raw line to standard output, bypassing PowerShell formatting. #>
    param([Parameter(Mandatory = $true)][AllowEmptyString()][string]$Line)
    [Console]::Out.WriteLine($Line)
    [Console]::Out.Flush()
}

function Read-StdinLine {
    <# .SYNOPSIS Reads a line from standard input; $null at end of input. #>
    return [Console]::In.ReadLine()
}

function Test-GuiMode {
    <# .SYNOPSIS True when the desktop app is driving the engine. #>
    return ($env:WINDEV_GUI_MODE -eq '1')
}

function Write-GuiEvent {
    <#
    .SYNOPSIS
        Emits one @@WINDEV_<TYPE>@@<json> line when running under the desktop app; otherwise does nothing.
    #>
    param(
        [Parameter(Mandatory = $true)][string]$Type,
        [Parameter(Mandatory = $true)][System.Collections.IDictionary]$Payload
    )
    if (Test-GuiMode) {
        Write-StdoutLine -Line ("@@WINDEV_${Type}@@" + (ConvertTo-AsciiJson -InputObject $Payload -Compress))
    }
}

function Read-Choice {
    <#
    .SYNOPSIS
        Asks which of several names to use, on the console. Enter takes the first. Throws at the end of input.
    #>
    param(
        [Parameter(Mandatory = $true)][string]$Prompt,
        [Parameter(Mandatory = $true)][string[]]$Option
    )
    Write-Host $Prompt
    for ($i = 0; $i -lt $Option.Count; $i++) { Write-Host "  $($i + 1). $($Option[$i])" }
    while ($true) {
        Write-Host "Enter 1 to $($Option.Count) [1] " -NoNewline
        $answer = Read-StdinLine
        if ($null -eq $answer) { Write-Host ''; throw 'No input is available, so nothing was chosen.' }
        $answer = $answer.Trim()
        if (-not $answer) { return $Option[0] }
        if ($answer -match '\A\d{1,3}\z' -and [int]$answer -ge 1 -and [int]$answer -le $Option.Count) { return $Option[[int]$answer - 1] }
    }
}

function Confirm-Action {
    <#
    .SYNOPSIS
        Asks a yes/no question and returns a boolean.
    .DESCRIPTION
        An empty answer takes the default. End of input is always "no", so a closed pipe can never accept
        anything. With NonInteractive or DryRun there is no question and the default is returned.
    #>
    param(
        [Parameter(Mandatory = $true)][PSCustomObject]$Context,
        [Parameter(Mandatory = $true)][string]$Prompt,
        [switch]$DefaultYes
    )
    $default = [bool]$DefaultYes
    if ($Context.NonInteractive -or $Context.DryRun) {
        return $default
    }

    if (Test-GuiMode) {
        $global:WinDevState.PromptCounter++
        $promptId = 'p{0}' -f $global:WinDevState.PromptCounter
        Write-GuiEvent -Type 'PROMPT' -Payload ([ordered]@{ promptId = $promptId; prompt = $Prompt; defaultYes = $default })
        while ($true) {
            $line = Read-StdinLine
            if ($null -eq $line) { return $false }
            $parts = @(([string]$line).Trim([char]0xFEFF, ' ', "`t", "`r") -split '\s+')
            if ($parts.Count -eq 2 -and $parts[0] -ceq $promptId -and $parts[1] -match '^[yYnN]$') {
                return ($parts[1] -ieq 'y')
            }
            # A stale or malformed reply: keep waiting for ours.
        }
    }

    $hint = '[y/N]'
    if ($default) { $hint = '[Y/n]' }
    Write-Host "$Prompt $hint " -NoNewline
    $answer = Read-StdinLine
    if ($null -eq $answer) {
        Write-Host ''
        Write-LogWarn 'No input is available, so the answer is no.'
        return $false
    }
    if ([string]::IsNullOrWhiteSpace($answer)) { return $default }
    return ($answer.Trim() -match '^(y|yes)$')
}
