# Reading, backing up and editing the user's files. Loaded by Common.ps1.

function ConvertTo-FullPath {
    <#
    .SYNOPSIS
        Makes a path absolute, relative to -Base or to PowerShell's current location.
    .DESCRIPTION
        .NET resolves relative paths against the process folder, which 'cd' does not change.
    #>
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [string]$Base = ''
    )
    if ($Path -match '^([A-Za-z]:[\\/]|\\\\)') { return $Path }
    if ($Base -and -not [System.IO.Path]::IsPathRooted($Path)) {
        return [System.IO.Path]::GetFullPath([System.IO.Path]::Combine($Base, $Path))
    }
    return $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Path)
}

function Read-TextFileInfo {
    <#
    .SYNOPSIS
        Reads a file as { Text; Encoding }, so it can be written back without changing its encoding.
    .DESCRIPTION
        Bytes that are not valid UTF-8 are read as Latin-1, which round-trips every byte unchanged.
    #>
    param([Parameter(Mandatory = $true)][string]$Path)
    $bytes = [System.IO.File]::ReadAllBytes((ConvertTo-FullPath -Path $Path))
    $skip = 0
    if ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) {
        $encoding = New-Object System.Text.UTF8Encoding($true); $skip = 3
    } elseif ($bytes.Length -ge 2 -and $bytes[0] -eq 0xFF -and $bytes[1] -eq 0xFE) {
        $encoding = New-Object System.Text.UnicodeEncoding($false, $true); $skip = 2
    } elseif ($bytes.Length -ge 2 -and $bytes[0] -eq 0xFE -and $bytes[1] -eq 0xFF) {
        $encoding = New-Object System.Text.UnicodeEncoding($true, $true); $skip = 2
    } else {
        $encoding = New-Object System.Text.UTF8Encoding($false)
        try {
            [void](New-Object System.Text.UTF8Encoding($false, $true)).GetString($bytes)
        } catch {
            $encoding = [System.Text.Encoding]::GetEncoding(28591)
        }
    }
    return [PSCustomObject]@{ Text = $encoding.GetString($bytes, $skip, $bytes.Length - $skip); Encoding = $encoding }
}

function Read-TextFile {
    <# .SYNOPSIS The text of a file, or $null when it does not exist. #>
    param([Parameter(Mandatory = $true)][string]$Path)
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return $null }
    return (Read-TextFileInfo -Path $Path).Text
}

function New-DirectoryIfMissing {
    <# .SYNOPSIS Creates a directory. Returns $true when it was (or would be) created. #>
    param(
        [Parameter(Mandatory = $true)][PSCustomObject]$Context,
        [Parameter(Mandatory = $true)][string]$Path
    )
    if (Test-Path -LiteralPath $Path) { return $false }
    if ($Context.DryRun) {
        Write-LogDryRun "Would create directory $Path"
        return $true
    }
    [void](New-Item -ItemType Directory -Path $Path -Force)
    return $true
}

function Get-RunChange {
    <# .SYNOPSIS What this run changed, for going back: { createdDistribution; createdLinuxUser; files }. #>
    param([Parameter(Mandatory = $true)][PSCustomObject]$Context)
    $state = Get-RunState -Context $Context
    if (-not $state.ContainsKey('Changes')) {
        $state['Changes'] = [PSCustomObject]@{ createdDistribution = $null; createdLinuxUser = $null; files = (New-Object System.Collections.ArrayList) }
    }
    return $state['Changes']
}

function Save-RunChange {
    # Next to the log, after every change and not at the end, so that a run that was stopped leaves it behind.
    param([Parameter(Mandatory = $true)][PSCustomObject]$Context)
    if (-not $global:WinDevState.LogPath) { return }
    $path = Join-Path (Split-Path -Parent $global:WinDevState.LogPath) 'changes.json'
    try {
        [System.IO.File]::WriteAllText($path, (ConvertTo-AsciiJson -InputObject (Get-RunChange -Context $Context)))
    } catch {
        Write-LogWarn "Could not write ${path}: $($_.Exception.Message)"
    }
}

function Add-ChangedFile {
    <# .SYNOPSIS Records a file that this run changed. No backup means that the run created it. #>
    param(
        [Parameter(Mandatory = $true)][PSCustomObject]$Context,
        [Parameter(Mandatory = $true)][string]$Path,
        [AllowNull()][AllowEmptyString()][string]$Backup,
        [ValidateSet('windows', 'wsl')][string]$Side = 'windows'
    )
    if ($Context.DryRun) { return }
    $files = (Get-RunChange -Context $Context).files
    if (@($files | Where-Object { $_.path -ceq $Path -and $_.side -eq $Side }).Count -gt 0) { return }
    $copy = $null
    if ($Backup) { $copy = $Backup }
    [void]$files.Add([PSCustomObject][ordered]@{ side = $Side; path = $Path; backup = $copy })
    Save-RunChange -Context $Context
}

function Backup-UserFile {
    <#
    .SYNOPSIS
        Copies a file to this run's backup folder and records it in manifest.json. Returns the backup path.
    .DESCRIPTION
        Only the first call per file and run copies anything, so the backup is always the original.
        Returns $null when there is nothing to back up, and in a dry run.
    #>
    param(
        [Parameter(Mandatory = $true)][PSCustomObject]$Context,
        [Parameter(Mandatory = $true)][string]$Path
    )
    if ($Context.DryRun -or -not (Test-Path -LiteralPath $Path -PathType Leaf)) { return $null }
    $original = (Resolve-Path -LiteralPath $Path).ProviderPath
    $manifestPath = Join-Path $Context.BackupDir 'manifest.json'
    $entries = @()
    if (Test-Path -LiteralPath $manifestPath) {
        $parsed = ConvertFrom-Json -InputObject (Read-TextFile -Path $manifestPath)
        $entries = @($parsed | ForEach-Object { $_ })
    }
    foreach ($entry in $entries) {
        if ($entry.original -eq $original) { return $entry.backup }
    }
    if (-not (Test-Path -LiteralPath $Context.BackupDir)) { [void](New-Item -ItemType Directory -Path $Context.BackupDir -Force) }
    $backup = Join-Path $Context.BackupDir ('{0:d3}-{1}' -f ($entries.Count + 1), (Split-Path -Leaf $original))
    Copy-Item -LiteralPath $original -Destination $backup -Force
    $entries += [PSCustomObject][ordered]@{ original = $original; backup = $backup }
    [System.IO.File]::WriteAllText($manifestPath, (ConvertTo-Json -InputObject @($entries)), (New-Object System.Text.UTF8Encoding($false)))
    Write-LogInfo "Backed up $original to $backup"
    Add-ChangedFile -Context $Context -Path $original -Backup $backup
    return $backup
}

function Write-UserFileText {
    # Shared tail of the mutators: backs up, creates the folder, writes.
    param(
        [Parameter(Mandatory = $true)][PSCustomObject]$Context,
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)][AllowEmptyString()][string]$Text,
        [System.Text.Encoding]$Encoding = (New-Object System.Text.UTF8Encoding($false))
    )
    if ($Encoding.CodePage -eq 28591 -and $Text -match '[^\x00-\xFF]') {
        throw "$Path uses a legacy text encoding that cannot hold the new content. Convert it to UTF-8 and run again."
    }
    $parent = Split-Path -Parent $Path
    if ($parent) { [void](New-DirectoryIfMissing -Context $Context -Path $parent) }
    [void](Backup-UserFile -Context $Context -Path $Path)
    $full = ConvertTo-FullPath -Path $Path
    if (-not (Test-Path -LiteralPath $Path)) { Add-ChangedFile -Context $Context -Path $full }
    [System.IO.File]::WriteAllText($full, $Text, $Encoding)
}

function Write-TextFileIfChanged {
    <#
    .SYNOPSIS
        Writes a whole file (UTF-8, no BOM) when its text differs, after backing up the original.
        Returns $true when it changed. Use it only for files this tool owns; use a managed block otherwise.
    #>
    param(
        [Parameter(Mandatory = $true)][PSCustomObject]$Context,
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)][AllowEmptyString()][string]$Content
    )
    $existing = Read-TextFile -Path $Path
    if ($null -ne $existing -and $existing -ceq $Content) { return $false }
    if ($Context.DryRun) {
        Write-LogDryRun "Would write $Path"
        return $true
    }
    Write-UserFileText -Context $Context -Path $Path -Text $Content
    Write-LogSuccess "Wrote $Path"
    return $true
}

function Repair-LegacyManagedBlock {
    <#
    .SYNOPSIS
        Undoes the damage version 1.0.0 did to ~/.bashrc when it was run more than once.
    .DESCRIPTION
        1.0.0 used the block as a regex replacement string. "$_" there means "the whole input", so each
        "$_win_rc" in the loader became a copy of the entire file. The user's own text still exists intact
        before the first start marker and after the last end marker; everything between consists of pieces of
        the loader and further copies of that text.

        Returns { State; Text }. State is 'clean', 'healed' (Text holds the repaired file) or 'damaged' when
        the middle holds anything unexplained, in which case nothing may be discarded.
    #>
    param(
        [Parameter(Mandatory = $true)][AllowEmptyString()][string]$Text,
        [Parameter(Mandatory = $true)][string]$StartMarker,
        [Parameter(Mandatory = $true)][string]$EndMarker
    )
    # The loader as 1.0.0 wrote it, split where "$_" stood.
    $pieces = @('[ -r "', 'win_rc" ] && source "', 'win_rc"')
    $isDamaged = $Text -match '\[ -r "(?!\$_win_rc)' -and $Text -match '(?<!\$_)win_rc" \] && source "'
    $first = $Text.IndexOf($StartMarker, [StringComparison]::Ordinal)
    $last = $Text.LastIndexOf($EndMarker, [StringComparison]::Ordinal)
    if (-not $isDamaged -or $first -lt 0 -or $last -lt $first) {
        return [PSCustomObject]@{ State = 'clean'; Text = $Text }
    }

    $before = $Text.Substring(0, $first)
    $after = $Text.Substring($last + $EndMarker.Length)
    $middle = $Text.Substring($first, $last + $EndMarker.Length - $first)

    $known = @{}
    $loader = @(
        $StartMarker, $EndMarker, 'if [ -d "$HOME/.bashrc.d" ]; then', 'for _win_rc in "$HOME/.bashrc.d/"*.bash; do',
        '[ -r "$_win_rc" ] && source "$_win_rc"', 'done', 'unset _win_rc', 'fi', ''
    )
    foreach ($line in ($loader + ($before -split '\r?\n') + ($after -split '\r?\n'))) { $known[$line.Trim()] = $true }

    # Copies were pasted mid-line, so put the loader's pieces on lines of their own first.
    $separated = $middle.Replace('[ -r "$_win_rc" ] && source "$_win_rc"', "`n")
    $separated = $separated.Replace($pieces[1], "`n").Replace($pieces[0], "`n").Replace($pieces[2], "`n")
    foreach ($line in ($separated -split '\r?\n')) {
        if (-not $known.ContainsKey($line.Trim())) {
            return [PSCustomObject]@{ State = 'damaged'; Text = $Text }
        }
    }
    return [PSCustomObject]@{ State = 'healed'; Text = "$before$StartMarker`n$EndMarker$after" }
}

function Get-ManagedFileText {
    # Works out what a file should contain once its managed block is up to date. Reads only.
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)][string]$MarkerName,
        [Parameter(Mandatory = $true)][AllowEmptyString()][string]$Content,
        [string]$CommentPrefix = '#'
    )
    $startMarker = "$CommentPrefix >>> $MarkerName >>>"
    $endMarker = "$CommentPrefix <<< $MarkerName <<<"
    $result = [PSCustomObject]@{ Exists = $false; Original = ''; Updated = ''; Encoding = (New-Object System.Text.UTF8Encoding($false)); Healed = $false }

    if (Test-Path -LiteralPath $Path -PathType Leaf) {
        $file = Read-TextFileInfo -Path $Path
        $result.Exists = $true
        $result.Original = $file.Text
        $result.Encoding = $file.Encoding
    }
    $repair = Repair-LegacyManagedBlock -Text $result.Original -StartMarker $startMarker -EndMarker $endMarker
    if ($repair.State -eq 'damaged') {
        throw "$Path was damaged by an earlier version of this tool and also contains changes that cannot be separated safely. Nothing was changed. Remove everything between the first '$startMarker' and the last '$endMarker', then run again."
    }
    $result.Healed = ($repair.State -eq 'healed')
    $text = $repair.Text

    # Follow the file's own line endings.
    $newline = "`n"
    if ([regex]::Matches($text, '\r\n').Count * 2 -gt [regex]::Matches($text, '\n').Count) { $newline = "`r`n" }
    $body = ($Content -replace '\r\n', "`n").TrimEnd() -replace '\n', $newline
    $block = $startMarker + $newline + $body + $newline + $endMarker

    # Markers count only on a line of their own. Positions, not a replacement string: '$' must stay literal.
    $starts = [regex]::Matches($text, '(?m)^' + [regex]::Escape($startMarker) + '[ \t]*(?=\r?$)')
    if ($starts.Count -eq 0) {
        $kept = $text.TrimEnd("`r", "`n")
        if ($kept -eq '') {
            $result.Updated = $block + $newline
        } else {
            $result.Updated = $kept + $newline + $newline + $block + $newline
        }
        return $result
    }
    if ($starts.Count -gt 1) {
        throw "$Path contains the '$MarkerName' block more than once. Nothing was changed. Remove the extra copies, then run again."
    }
    $from = $starts[0].Index
    $endPattern = New-Object regex ('(?m)^' + [regex]::Escape($endMarker) + '[ \t]*(?=\r?$)')
    $end = $endPattern.Match($text, $from)
    if (-not $end.Success) {
        throw "$Path has the start of the '$MarkerName' block but not its end ('$endMarker'). Nothing was changed. Restore or remove the markers, then run again."
    }
    $result.Updated = $text.Substring(0, $from) + $block + $text.Substring($end.Index + $end.Length)
    return $result
}

function Test-ManagedFileBlock {
    <#
    .SYNOPSIS
        True when the file already holds exactly this block. Read-only, for use in -Test.
    #>
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)][string]$MarkerName,
        [Parameter(Mandatory = $true)][AllowEmptyString()][string]$Content,
        [string]$CommentPrefix = '#'
    )
    try {
        $plan = Get-ManagedFileText -Path $Path -MarkerName $MarkerName -Content $Content -CommentPrefix $CommentPrefix
    } catch {
        return $false
    }
    return ($plan.Exists -and $plan.Original -ceq $plan.Updated)
}

function Set-ManagedFileBlock {
    <#
    .SYNOPSIS
        Adds or updates one marked block in a file and leaves the rest of the file untouched.
        Returns $true when the file changed (or would, in a dry run).
    .DESCRIPTION
        Keeps the file's encoding and line endings, backs it up first, and repairs files damaged by 1.0.0.
        Throws, changing nothing, when the markers are incomplete or duplicated.
    .EXAMPLE
        Set-ManagedFileBlock -Context $Context -Path "$home/.bashrc" -MarkerName 'windows-dev-bootstrap' -Content $loader
    #>
    param(
        [Parameter(Mandatory = $true)][PSCustomObject]$Context,
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)][string]$MarkerName,
        [Parameter(Mandatory = $true)][AllowEmptyString()][string]$Content,
        [string]$CommentPrefix = '#'
    )
    $plan = Get-ManagedFileText -Path $Path -MarkerName $MarkerName -Content $Content -CommentPrefix $CommentPrefix
    if ($plan.Exists -and $plan.Original -ceq $plan.Updated) { return $false }
    if ($Context.DryRun) {
        Write-LogDryRun "Would update the '$MarkerName' block in $Path"
        return $true
    }
    Write-UserFileText -Context $Context -Path $Path -Text $plan.Updated -Encoding $plan.Encoding
    if ($plan.Healed) { Write-LogWarn "Repaired $Path, which an earlier version of this tool had damaged." }
    Write-LogSuccess "Updated the '$MarkerName' block in $Path"
    return $true
}
