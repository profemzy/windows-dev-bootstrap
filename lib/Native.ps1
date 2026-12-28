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
