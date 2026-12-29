# Tools in Linux: the distribution, its user, and the run of linux/apply.sh inside it. Loaded by Common.ps1.
# The contract is "Tools in Linux" in docs/ARCHITECTURE.md. Text that comes out of Linux is never trusted: only
# known ids and statuses are accepted, and everything else is log text.

# --- Names -----------------------------------------------------------------------------------------------

function Test-LinuxUserName {
    <# .SYNOPSIS True for a name that linux/apply.sh accepts and that is not root. #>
    param([Parameter(Mandatory = $true)][AllowEmptyString()][string]$Name)
    return ($Name -cmatch '\A[a-z_][a-z0-9_-]{0,31}\z' -and $Name -cne 'root')
}

function ConvertTo-LinuxUserName {
    <# .SYNOPSIS A valid Linux user name made from a Windows one, as Ubuntu's own setup would suggest it. #>
    param([Parameter(Mandatory = $true)][AllowEmptyString()][string]$WindowsName)
    $name = $WindowsName
    # Keeps the letter of an accented one.
    try { $name = $name.Normalize([System.Text.NormalizationForm]::FormD) } catch { Write-Verbose 'This system cannot normalise text.' }
    $name = $name.ToLowerInvariant() -replace '\s', '_' -creplace '[^a-z0-9_-]', '' -creplace '^[^a-z_]+', ''
    if ($name.Length -gt 32) { $name = $name.Substring(0, 32) }
    if (-not (Test-LinuxUserName -Name $name)) { return 'dev' }
    return $name
}

function ConvertTo-SafeText {
    <# .SYNOPSIS Text from Linux as one plain line, which cannot pass for an event of ours. $null when empty. #>
    param(
        [Parameter(Mandatory = $true)][AllowNull()][AllowEmptyString()][string]$Text,
        [int]$MaxLength = 20000
    )
    $clean = ConvertTo-CleanOutput -Text $Text
    if ($null -eq $clean) { return $null }
    # Other control characters, and the marks that change the direction of text.
    $clean = $clean -replace '\t', '    ' -replace '[\x00-\x1f\x7f-\x9f\u2028\u2029\u200e\u200f\u202a-\u202e\u2066-\u2069]', '' -replace '@@(?=(WINDEV|BOOTSTRAP)_)', '@ @'
    if ($clean.Length -gt $MaxLength) { $clean = $clean.Substring(0, $MaxLength) + '...' }
    if ($clean.Trim() -eq '') { return $null }
    return $clean
}

# --- wsl.exe ---------------------------------------------------------------------------------------------

function Invoke-Wsl {
    <#
    .SYNOPSIS
        Runs one program in a distribution, without a shell in between. Returns { ExitCode; TimedOut; Lines }.
    .PARAMETER User
        Empty for the distribution's default user.
    .PARAMETER Quiet
        Do not log the output. For probes.
    #>
    param(
        [Parameter(Mandatory = $true)][string]$Distro,
        [AllowEmptyString()][string]$User = '',
        [Parameter(Mandatory = $true)][string[]]$ArgumentList,
        [AllowEmptyString()][string]$StandardInput = '',
        [int]$TimeoutSeconds = 180,
        [switch]$Quiet
    )
    $windevLines = New-Object System.Collections.Generic.List[string]
    $windevQuiet = [bool]$Quiet
    $ended = Invoke-WslStream -Distro $Distro -User $User -ArgumentList $ArgumentList -StandardInput $StandardInput -TimeoutSeconds $TimeoutSeconds -OnLine {
        param([string]$Line, [bool]$IsError)
        [void]$IsError
        $windevText = ConvertTo-SafeText -Text $Line
        if ($null -eq $windevText) { return }
        $windevLines.Add($windevText)
        Write-LogLine -Line "    $windevText" -FileOnly:$windevQuiet
    }
    return [PSCustomObject]@{ ExitCode = $ended.ExitCode; TimedOut = $ended.TimedOut; Lines = $windevLines.ToArray() }
}

function Get-WslArgument {
    # What wsl.exe gets. --exec starts the program itself, without a shell that would read the values.
    param([string]$Distro, [AllowEmptyString()][string]$User, [string[]]$ArgumentList)
    $list = @('--distribution', $Distro)
    if ($User) { $list += @('--user', $User) }
    # The current Windows folder may not exist in Linux.
    return ($list + @('--cd', '/', '--exec') + $ArgumentList)
}

function Invoke-WslStream {
    # The only place that starts wsl.exe with a program for Linux.
    param(
        [Parameter(Mandatory = $true)][string]$Distro,
        [AllowEmptyString()][string]$User = '',
        [Parameter(Mandatory = $true)][string[]]$ArgumentList,
        [AllowEmptyString()][string]$StandardInput = '',
        [int]$TimeoutSeconds = 0,
        [Parameter(Mandatory = $true)][scriptblock]$OnLine
    )
    if (-not (Test-WslPackageInstalled)) { throw 'WSL is not installed.' }
    # wsl.exe writes its own messages as UTF-16 unless told otherwise.
    $env:WSL_UTF8 = '1'
    $wslArguments = Get-WslArgument -Distro $Distro -User $User -ArgumentList $ArgumentList
    # The exact command and how it ended, so that the log alone can explain a failure.
    Write-LogLine -Line "    > wsl.exe $(Join-NativeArgument -ArgumentList $wslArguments)" -FileOnly
    $ended = Invoke-NativeStream -FilePath 'wsl.exe' -ArgumentList $wslArguments -StandardInput $StandardInput -TimeoutSeconds $TimeoutSeconds -OnLine $OnLine
    $outcome = "ended with code $($ended.ExitCode)"
    if ($ended.TimedOut) { $outcome = "was stopped after $TimeoutSeconds seconds" }
    Write-LogLine -Line "    > wsl.exe $outcome" -FileOnly
    return $ended
}

function Test-WslDistroRunning {
    <# .SYNOPSIS Whether a distribution is running, without starting it. $null when WSL does not say. #>
    param([Parameter(Mandatory = $true)][string]$Name)
    if (-not (Test-WslPackageInstalled)) { return $null }
    $env:WSL_UTF8 = '1'
    try {
        $list = Invoke-Native -FilePath 'wsl.exe' -ArgumentList @('--list', '--running', '--quiet') -Quiet
    } catch {
        return $null
    }
    # With nothing running, wsl.exe prints a sentence and an error code.
    if ($list.ExitCode -ne 0) { return $false }
    return (@($list.Output -split '\n' | ForEach-Object { $_.Trim() }) -contains $Name)
}

function Get-WslVersion {
    <# .SYNOPSIS The version of WSL itself, such as 3.0.5.0, or $null. #>
    if (-not (Test-WslPackageInstalled)) { return $null }
    $env:WSL_UTF8 = '1'
    try {
        $answer = Invoke-Native -FilePath 'wsl.exe' -ArgumentList @('--version') -Quiet
        # The words around it are translated. WSL comes first.
        if ($answer.ExitCode -eq 0 -and $answer.Output -match '\d+(\.\d+){2,3}') { return $Matches[0] }
    } catch { Write-Verbose $_.Exception.Message }
    return $null
}

function Stop-WslDistro {
    <# .SYNOPSIS Stops one distribution, so that it reads /etc/wsl.conf again. #>
    param([Parameter(Mandatory = $true)][string]$Name)
    if (-not (Test-WslPackageInstalled)) { return }
    $env:WSL_UTF8 = '1'
    [void](Invoke-Native -FilePath 'wsl.exe' -ArgumentList @('--terminate', $Name) -Quiet)
}

function Test-WslPolicyBlocked {
    <# .SYNOPSIS True when a policy of the organisation forbids WSL. $null off Windows. #>
    if (-not (Test-IsWindows)) { return $null }
    return ((Get-RegistryValue -Path 'HKLM:\SOFTWARE\Policies\WSL' -Name 'AllowWSL') -eq 0)
}

function Get-LinuxDefaultUser {
    <#
    .SYNOPSIS
        The default user of a distribution, or $null when it has no usable one. Starts it.
    .DESCRIPTION
        /etc/wsl.conf is only read when a distribution starts. While it runs as root, a user that the file names is
        the one it will have from then on, so that is the answer.
    #>
    param([Parameter(Mandatory = $true)][string]$Distro)
    $answer = Invoke-Wsl -Distro $Distro -ArgumentList @('id', '-un') -Quiet
    if ($answer.ExitCode -ne 0 -or $answer.Lines.Count -eq 0) { return $null }
    # Warnings of WSL itself can come first.
    $name = $answer.Lines[$answer.Lines.Count - 1].Trim()
    if ($name -cnotmatch '\A[A-Za-z_][A-Za-z0-9_.-]{0,31}\z') { return $null }
    if ($name -ceq 'root') {
        $file = Invoke-Wsl -Distro $Distro -User 'root' -ArgumentList @('cat', '/etc/wsl.conf') -Quiet
        $next = ''
        $section = ''
        if ($file.ExitCode -eq 0) {
            foreach ($line in $file.Lines) {
                if ($line -match '\A\s*\[\s*([^\]]+?)\s*\]') { $section = $Matches[1] }
                elseif ($section -eq 'user' -and $line -match '\A\s*default\s*=\s*(\S+)\s*\z') { $next = $Matches[1] }
            }
        }
        if ($next -and (Test-LinuxUserName -Name $next)) {
            $known = Invoke-Wsl -Distro $Distro -User 'root' -ArgumentList @('getent', 'passwd', $next) -Quiet
            if ($known.ExitCode -eq 0) { return $next }
        }
    }
    return $name
}

function Get-WslDistroFact {
    <#
    .SYNOPSIS
        { DefaultUser; PasswordSet; Systemd } of a distribution, each $null when unknown. Starts it.
    .DESCRIPTION
        'passwd --status' only says whether a user has a password. The password itself is never read.
    #>
    param([Parameter(Mandatory = $true)][string]$Distro)
    $fact = [PSCustomObject]@{ DefaultUser = $null; PasswordSet = $null; Systemd = $null }
    try {
        $user = Get-LinuxDefaultUser -Distro $Distro
        $fact.DefaultUser = $user
        if ($user -and $user -cne 'root') {
            $status = Invoke-Wsl -Distro $Distro -User 'root' -ArgumentList @('passwd', '--status', $user) -TimeoutSeconds 60 -Quiet
            foreach ($line in $status.Lines) {
                if ($status.ExitCode -eq 0 -and $line.StartsWith("$user ") -and $line -cmatch '\A\S+ (P|L|NP)( |\z)') { $fact.PasswordSet = ($Matches[1] -ceq 'P') }
            }
        }
        $probe = Invoke-Wsl -Distro $Distro -ArgumentList @('test', '-d', '/run/systemd/system') -TimeoutSeconds 60 -Quiet
        if ($probe.ExitCode -in @(0, 1) -and $probe.Lines.Count -eq 0) { $fact.Systemd = ($probe.ExitCode -eq 0) }
    } catch {
        Write-Verbose "No answer from ${Distro}: $($_.Exception.Message)"
    }
    return $fact
}

# --- The installer ---------------------------------------------------------------------------------------

function Get-LinuxInstallerItem {
    <# .SYNOPSIS The item ids that a copy of the Linux installer knows, from its own list. #>
    param([Parameter(Mandatory = $true)][string]$Path)
    $text = Read-TextFile -Path (Join-Path $Path 'lib/items.conf')
    if ($null -eq $text) { throw "The Linux installer has no list of items: $Path" }
    @($text -split '\r?\n' | ForEach-Object { if ($_ -cmatch '^([a-z0-9-]+)\|') { $Matches[1] } } | Select-Object -Unique)
}

function Get-FileSha256 {
    param([Parameter(Mandatory = $true)][AllowEmptyCollection()][byte[]]$Bytes)
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try { return (([BitConverter]::ToString($sha.ComputeHash($Bytes))) -replace '-', '').ToLowerInvariant() } finally { $sha.Dispose() }
}

function Get-LinuxInstaller {
    <#
    .SYNOPSIS
        Reads linux/ into memory as { Commit; Files; Items } and checks every file against SOURCE.json. Throws
        when anything is missing or differs, so that only the reviewed files ever run as root.
    #>
    param([Parameter(Mandatory = $true)][string]$Path)
    if (-not (Test-Path -LiteralPath $Path -PathType Container)) {
        throw "This copy of WinDev Bootstrap does not include the Linux installer (the folder 'linux'). Download a complete release, or set toolsIn to windows."
    }
    $source = $null
    try { $source = ConvertFrom-Json -InputObject (Read-TextFile -Path (Join-Path $Path 'SOURCE.json')) } catch { Write-Verbose $_.Exception.Message }
    $listed = Get-OptionalValue -InputObject $source -Name 'files'
    if ((Get-OptionalValue -InputObject $source -Name 'schemaVersion') -ne 1 -or $null -eq $listed) {
        throw "The Linux installer in '$Path' has no readable SOURCE.json, so it was not used."
    }
    $files = foreach ($entry in $listed.PSObject.Properties) {
        if ($entry.Name -cnotmatch '\A[A-Za-z0-9_-][A-Za-z0-9._-]*(/[A-Za-z0-9_-][A-Za-z0-9._-]*)*\z') { throw "SOURCE.json of the Linux installer lists a file name that is not allowed: $(ConvertTo-SafeText -Text $entry.Name)" }
        $file = Join-Path $Path $entry.Name
        if (-not (Test-Path -LiteralPath $file -PathType Leaf)) { throw "The Linux installer is incomplete: $($entry.Name) is missing. Download a complete release." }
        $bytes = [System.IO.File]::ReadAllBytes((ConvertTo-FullPath -Path $file))
        if ((Get-FileSha256 -Bytes $bytes) -cne [string]$entry.Value) { throw "The Linux installer was changed: $($entry.Name) is not the file that SOURCE.json names. Download a complete release." }
        [PSCustomObject]@{ Name = $entry.Name; Bytes = $bytes }
    }
    if (@($files | ForEach-Object { $_.Name }) -cnotcontains 'apply.sh') { throw 'The Linux installer is incomplete: apply.sh is missing. Download a complete release.' }
    return [PSCustomObject]@{ Commit = [string](Get-OptionalValue -InputObject $source -Name 'commit'); Files = @($files); Items = @(Get-LinuxInstallerItem -Path $Path) }
}

function ConvertTo-TarArchive {
    <# .SYNOPSIS A ustar archive of { Name; Bytes } files, in memory. #>
    param([Parameter(Mandatory = $true)][object[]]$File)
    $ascii = [System.Text.Encoding]::ASCII
    $archive = New-Object System.IO.MemoryStream
    try {
        foreach ($entry in $File) {
            if ($entry.Name.Length -gt 99) { throw "The path is too long for the archive: $($entry.Name)" }
            $mode = '0000644'
            if ($entry.Name -match '\.sh$') { $mode = '0000755' }
            $header = New-Object byte[] 512
            $fields = @(
                @(0, $entry.Name), @(100, $mode), @(108, '0000000'), @(116, '0000000')
                @(124, [Convert]::ToString($entry.Bytes.Length, 8).PadLeft(11, '0')), @(136, '00000000000')
                @(148, '        '), @(156, '0'), @(257, 'ustar'), @(263, '00')
            )
            foreach ($field in $fields) {
                $value = $ascii.GetBytes([string]$field[1])
                [Array]::Copy($value, 0, $header, $field[0], $value.Length)
            }
            $sum = 0
            foreach ($byte in $header) { $sum += $byte }
            $check = $ascii.GetBytes([Convert]::ToString($sum, 8).PadLeft(6, '0'))
            [Array]::Copy($check, 0, $header, 148, 6)
            $header[154] = 0
            $archive.Write($header, 0, 512)
            $archive.Write($entry.Bytes, 0, $entry.Bytes.Length)
            $padding = (512 - $entry.Bytes.Length % 512) % 512
            if ($padding -gt 0) { $archive.Write((New-Object byte[] $padding), 0, $padding) }
        }
        $archive.Write((New-Object byte[] 1024), 0, 1024)
        return , $archive.ToArray()
    } finally { $archive.Dispose() }
}

function Get-LinuxCopyPattern {
    # What the path of a copy looks like. Anything else is refused.
    return '/var/lib/windev-bootstrap\.[A-Za-z0-9]{8}'
}

function Copy-LinuxFile {
    <#
    .SYNOPSIS
        Puts files into a new folder in Linux that only root can write to, and returns its path.
    .DESCRIPTION
        They travel over standard input. A Windows drive may not be mounted in Linux, and any program of the user
        could change a file there between our check and its use. Base64, because Windows PowerShell 5.1 can put a
        byte order mark in front of what a program reads.
    #>
    param(
        [Parameter(Mandatory = $true)][string]$Distro,
        [AllowEmptyCollection()][object[]]$File = @()
    )
    $helper = [System.IO.File]::ReadAllBytes((Join-Path $PSScriptRoot 'wsl-prepare.sh'))
    # Git may have checked it out with Windows line endings.
    $helper = [System.Text.Encoding]::ASCII.GetBytes(([System.Text.Encoding]::ASCII.GetString($helper) -replace "`r", ''))
    $archive = ConvertTo-TarArchive -File (@([PSCustomObject]@{ Name = 'wsl-prepare.sh'; Bytes = $helper }) + $File)
    # Fixed text: nothing is ever put into it.
    $unpack = 'set -eu -o pipefail; umask 022; d=$(mktemp -d /var/lib/windev-bootstrap.XXXXXXXX); chmod 755 $d; if base64 -di | tar -xf - -C $d --no-same-owner; then echo windev-copy=$d; else rm -rf $d; exit 1; fi'
    $answer = Invoke-Wsl -Distro $Distro -User 'root' -ArgumentList @('bash', '-c', $unpack) -StandardInput ([Convert]::ToBase64String($archive)) -Quiet
    foreach ($line in $answer.Lines) {
        if ($answer.ExitCode -eq 0 -and $line -cmatch "\Awindev-copy=($(Get-LinuxCopyPattern))\z") { return $Matches[1] }
    }
    throw "Could not copy the Linux installer into ${Distro}: $(Get-LinuxFailure -Answer $answer)"
}

function Remove-LinuxFile {
    <# .SYNOPSIS Removes what Copy-LinuxFile made. A run that is still going on is asked to stop first. #>
    param([Parameter(Mandatory = $true)][string]$Distro, [Parameter(Mandatory = $true)][string]$Path)
    if ($Path -cnotmatch "\A$(Get-LinuxCopyPattern)\z") { throw "Refusing to remove $Path." }
    # apply.sh finishes a package that is half installed before it stops. If that takes long, the folder stays, and
    # a run on a later day removes it. The oldest process is apply.sh itself; the others are its steps.
    $remove = 'pkill -TERM -o -f "^[^ ]*bash $1/apply[.]sh" || true; n=0; while pgrep -f "^[^ ]*bash $1/apply[.]sh" >/dev/null && [ $n -lt 30 ]; do sleep 1; n=$((n + 1)); done; pgrep -f "^[^ ]*bash $1/apply[.]sh" >/dev/null || rm -rf -- "$1"'
    try {
        $answer = Invoke-Wsl -Distro $Distro -User 'root' -ArgumentList @('bash', '-c', $remove, 'bash', $Path) -TimeoutSeconds 60 -Quiet
        if ($answer.ExitCode -ne 0) { Write-LogWarn "Could not remove the temporary folder $Path in ${Distro}." }
    } catch {
        Write-LogWarn "Could not remove the temporary folder $Path in ${Distro}: $($_.Exception.Message)"
    }
}

function Get-LinuxFailure {
    # The best explanation for a command that did not work.
    param([Parameter(Mandatory = $true)][PSCustomObject]$Answer)
    if ($Answer.TimedOut) { return 'Linux did not answer in time.' }
    if ($Answer.Lines.Count -gt 0) { return $Answer.Lines[$Answer.Lines.Count - 1].Trim() }
    return "it ended with code $($Answer.ExitCode) and no explanation."
}

# --- The user and systemd --------------------------------------------------------------------------------

function Initialize-LinuxSystem {
    <#
    .SYNOPSIS
        Makes sure that a distribution has a normal default user and systemd. Returns the name of the user.
    .DESCRIPTION
        An existing default user is never changed, except root. Then the name comes from linuxUser, or from the
        Windows user. The user is created as root and without a password, before Ubuntu's own first-run questions,
        which skip that step when a user exists.

        /etc/wsl.conf is only read when a distribution starts. It is stopped here for that, but not when it was
        already in use before this run.
    .PARAMETER WasRunning
        Whether someone may be using the distribution, so that it must not be stopped.
    #>
    param(
        [Parameter(Mandatory = $true)][PSCustomObject]$Context,
        [Parameter(Mandatory = $true)][string]$Distro,
        [Parameter(Mandatory = $true)][string]$Copy,
        [bool]$WasRunning
    )
    $helper = "$Copy/wsl-prepare.sh"
    $asked = [string]$Context.Config.linuxUser
    $user = Get-LinuxDefaultUser -Distro $Distro
    if ($user -and $user -cne 'root') {
        if ($asked -and $asked -cne $user) { Write-LogWarn "$Distro already has the default user $user, so that one is used and not $asked." }
        if (-not (Test-LinuxUserName -Name $user)) { throw "The Linux installer cannot work with the user name '$user'. It needs lowercase letters, digits, - and _." }
        $answer = Invoke-Wsl -Distro $Distro -User 'root' -ArgumentList @('bash', $helper, 'systemd')
    } else {
        $wanted = @('user', $asked, 'chosen')
        if (-not $asked) { $wanted = @('user', (ConvertTo-LinuxUserName -WindowsName ([Environment]::UserName)), 'derived') }
        $answer = Invoke-Wsl -Distro $Distro -User 'root' -ArgumentList (@('bash', $helper) + $wanted) -TimeoutSeconds 300
        $user = $null
    }
    if ($answer.Lines -ccontains 'windev-created=yes') {
        foreach ($line in $answer.Lines) { if ($line -cmatch '\Awindev-user=(.+)\z') { (Get-RunChange -Context $Context).createdLinuxUser = $Matches[1] } }
        Save-RunChange -Context $Context
    }
    if ($answer.ExitCode -ne 0) { throw "Could not prepare ${Distro}: $(Get-LinuxFailure -Answer $answer)" }
    foreach ($line in $answer.Lines) {
        if ($line -cmatch '\Awindev-changed=(/etc/wsl\.conf)(\|/etc/wsl\.conf\.windev-[0-9-]+)?\z') {
            $saved = ''
            if ($Matches.ContainsKey(2)) { $saved = $Matches[2].Substring(1) }
            Add-ChangedFile -Context $Context -Path $Matches[1] -Backup $saved -Side 'wsl'
        }
        if ($line -cmatch '\Awindev-user=(.+)\z' -and (Test-LinuxUserName -Name $Matches[1])) { $user = $Matches[1] }
    }
    if (-not $user) { throw "Could not prepare ${Distro}: it did not say which user to use." }
    if ($answer.Lines -ccontains 'windev-created=yes') {
        Write-LogInfo "To use sudo in Linux, set a password for ${user}: wsl.exe --distribution $Distro --user root --exec passwd $user"
    }
    if ($answer.Lines -ccontains 'windev-restart=yes') {
        if ($WasRunning) {
            Write-LogWarn "$Distro was already running, so it was not restarted. Save your work in it and run: wsl.exe --terminate $Distro"
        } else {
            Stop-WslDistro -Name $Distro
        }
    }
    return $user
}

# --- Running the installer -------------------------------------------------------------------------------

function New-LinuxRun {
    # What Read-LinuxLine needs to know. OnStart and OnDone are called with an accepted id.
    param(
        [Parameter(Mandatory = $true)][string]$Mode,
        [Parameter(Mandatory = $true)][AllowEmptyCollection()][string[]]$Id,
        [Parameter(Mandatory = $true)][scriptblock]$OnStart,
        [Parameter(Mandatory = $true)][scriptblock]$OnDone
    )
    $statuses = @('installed', 'updated', 'already-present', 'planned', 'needs-admin', 'skipped', 'failed')
    if ($Mode -eq 'audit') { $statuses = @('installed', 'missing', 'unknown') }
    return [PSCustomObject]@{
        Ids = $Id; Statuses = $statuses; Started = @{}; Done = @{}; ExtraFailures = (New-Object System.Collections.ArrayList); LastError = $null
        OnStart = $OnStart; OnDone = $OnDone; OnBackup = $null
    }
}

function Read-LinuxLine {
    <# .SYNOPSIS Handles one line of apply.sh: an event for an item of this run, or text for the log. #>
    param(
        [Parameter(Mandatory = $true)][PSCustomObject]$Run,
        [Parameter(Mandatory = $true)][AllowEmptyString()][string]$Line,
        [bool]$IsError
    )
    $data = $null
    $type = ''
    if (-not $IsError -and $Line -cmatch '\A@@BOOTSTRAP_(PLAN|ITEM_START|ITEM_DONE)@@(\{.*\})\s*\z') {
        $type = $Matches[1]
        try { $data = ConvertFrom-Json -InputObject $Matches[2] } catch { $data = $null }
    }
    if ($null -eq $data) {
        $text = ConvertTo-SafeText -Text $Line
        if ($null -eq $text) { return }
        if ($Run.OnBackup -and $text -cmatch '\A\s*Backed up (/.+?) to (/.+)\z') { & $Run.OnBackup $Matches[1] $Matches[2] }
        elseif ($Run.OnBackup -and $text -cmatch '\A\s*Created (/\S+)\z') { & $Run.OnBackup $Matches[1] '' }
        if ($text -match '^\s*\[ERROR\]\s*(.+)$') { $Run.LastError = $Matches[1] }
        Write-LogLine -Line "    $text"
        return
    }
    if ($type -eq 'PLAN') { return }

    $id = [string](Get-OptionalValue -InputObject $data -Name 'id')
    $known = ($id -cmatch '\A[a-z0-9-]{1,64}\z')
    if ($type -eq 'ITEM_START') {
        if ($known -and $Run.Ids -ccontains $id -and -not $Run.Started.ContainsKey($id) -and -not $Run.Done.ContainsKey($id)) {
            $Run.Started[$id] = $true
            & $Run.OnStart $id
        }
        return
    }

    $status = [string](Get-OptionalValue -InputObject $data -Name 'status')
    $message = [string](ConvertTo-SafeText -Text ([string](Get-OptionalValue -InputObject $data -Name 'message')) -MaxLength 500)
    $version = ConvertTo-SafeText -Text ([string](Get-OptionalValue -InputObject $data -Name 'version')) -MaxLength 100
    if (-not $known -or $Run.Statuses -cnotcontains $status) {
        Write-LogWarn "Ignoring a result from Linux that cannot be right: $(ConvertTo-SafeText -Text $Line -MaxLength 200)"
        return
    }
    if ($Run.Ids -cnotcontains $id) {
        # Something that an item needs, such as mise. It has no place in the plan, but its failure must not get lost.
        if ($status -eq 'failed') { [void]$Run.ExtraFailures.Add("${id}: $message"); Write-LogError "$id, which other tools need, failed: $message" }
        else { Write-LogLine -Line "    Also needed in Linux: $id ($status)" }
        return
    }
    if ($Run.Done.ContainsKey($id)) { return }
    $Run.Done[$id] = $status
    & $Run.OnDone $id $status $message $version
}

function Get-LinuxCommand {
    <# .SYNOPSIS The arguments that start linux/apply.sh. -Argument holds the checked values for the items. #>
    param(
        [Parameter(Mandatory = $true)][string]$User,
        [Parameter(Mandatory = $true)][string]$Copy,
        [Parameter(Mandatory = $true)][PSCustomObject]$Run,
        [Parameter(Mandatory = $true)][string]$Mode,
        [switch]$DryRun,
        [AllowEmptyCollection()][string[]]$Argument = @()
    )
    $apply = @('bash', "$Copy/apply.sh", '--user', $User, '--items', ($Run.Ids -join ','), '--events') + $Argument
    if ($Mode -eq 'audit') { $apply += '--check' }
    elseif ($DryRun) { $apply += '--dry-run' }
    elseif ($Mode -eq 'update') { $apply += '--update' }
    return $apply
}

function Invoke-LinuxInstaller {
    <# .SYNOPSIS Runs linux/apply.sh, and passes its results on as they arrive. Returns { ExitCode; TimedOut }. #>
    param(
        [Parameter(Mandatory = $true)][string]$Distro,
        [Parameter(Mandatory = $true)][string[]]$ArgumentList,
        [Parameter(Mandatory = $true)][PSCustomObject]$Run,
        [Parameter(Mandatory = $true)][string]$Mode,
        [switch]$DryRun
    )
    $limit = 0
    # Looking takes seconds per item at most. Installing takes as long as it takes.
    if ($Mode -eq 'audit' -or $DryRun) { $limit = 900 }
    $windevRun = $Run
    return (Invoke-WslStream -Distro $Distro -User 'root' -ArgumentList $ArgumentList -TimeoutSeconds $limit -OnLine {
            param([string]$Line, [bool]$IsError)
            Read-LinuxLine -Run $windevRun -Line $Line -IsError $IsError
        })
}

function Get-LinuxArgument {
    <#
    .SYNOPSIS
        The options of apply.sh for the chosen items, as { Arguments; Problems }. Problems maps an item to the
        reason why its setting cannot be used. apply.sh would refuse the whole run for it.
    #>
    param([Parameter(Mandatory = $true)]$Config, [Parameter(Mandatory = $true)][AllowEmptyCollection()][string[]]$Id)
    $arguments = @()
    $problems = @{}
    if ($Id -contains 'node') {
        if ($Config.nodeVersion -cmatch '\A(lts|latest|[0-9]{1,3}(\.[0-9]{1,4}){0,2})\z') { $arguments += @('--node-version', $Config.nodeVersion) }
        else { $problems['node'] = "Node.js version '$($Config.nodeVersion)' cannot be used in Linux. Use lts, latest or a number such as 22." }
    }
    if ($Id -contains 'python') {
        if ($Config.pythonVersion -cmatch '\A(latest|3\.[0-9]{1,2}(\.[0-9]{1,2})?)\z') { $arguments += @('--python-version', $Config.pythonVersion) }
        else { $problems['python'] = "Python version '$($Config.pythonVersion)' cannot be used in Linux. Use latest or a number such as 3.13." }
    }
    if ($Id -contains 'git-identity') {
        $name = [string]$Config.gitUserName
        $email = [string]$Config.gitUserEmail
        if ($name -and ($name.Length -gt 200 -or $name -match '[\x00-\x1f\x7f-\x9f]')) { $problems['git-identity'] = 'The Git name is too long, or has characters that cannot be used.' }
        elseif ($email -and ($email.Length -gt 200 -or $email -cnotmatch '\A[^\s<>\x00-\x1f\x7f-\x9f]+@[^\s<>\x00-\x1f\x7f-\x9f]+\z')) { $problems['git-identity'] = "'$email' is not an email address." }
        else {
            if ($name) { $arguments += @('--git-user-name', $name) }
            if ($email) { $arguments += @('--git-user-email', $email) }
        }
    }
    return [PSCustomObject]@{ Arguments = $arguments; Problems = $problems }
}

function Get-LinuxBlocker {
    <#
    .SYNOPSIS
        Why nothing can be done in Linux now, as an item result, or $null when the distribution answers. Starts
        it, but never installs anything.
    #>
    param([Parameter(Mandatory = $true)][PSCustomObject]$Context)
    $distro = [string]$Context.Config.distroName
    $state = Get-RunState -Context $Context
    $before = @{}
    foreach ($entry in @($state.Results | Where-Object { $_.id -in @('wsl', 'wsl-distro') })) { $before[$entry.id] = $entry.status }
    $unfinished = @($before.Keys | Where-Object { $before[$_] -in @('failed', 'needs-admin', 'skipped') } | Sort-Object)

    $notReady = {
        param([string]$Reason)
        if ($Context.DryRun -and $Context.Mode -ne 'update') { return (New-ItemResult -Status planned -Message "Would set up in $distro.") }
        if ($state.RebootRequired) { return (New-ItemResult -Status skipped -Message 'Restart Windows, then run this again to set up the tools in Linux.') }
        if ($Context.Mode -eq 'update') { return (New-ItemResult -Status skipped -Message "$distro is not there, so there is nothing to update.") }
        if ($unfinished.Count -gt 0) { return (New-ItemResult -Status skipped -Message "$distro is not ready: see the result of $($unfinished -join ' and ').") }
        return (New-ItemResult -Status failed -Message $Reason)
    }
    if (Test-WslPolicyBlocked) { return (New-ItemResult -Status failed -Message 'A policy of your organisation does not allow WSL. Set toolsIn to windows, or ask your administrator.') }
    $found = @(Get-WslDistro | Where-Object { $_.Name -eq $distro })
    if ($found.Count -eq 0) { return (& $notReady "$distro is not installed.") }
    if ($found[0].Version -ne 2) {
        return (New-ItemResult -Status skipped -Message "$distro runs as WSL 1, and tools in Linux need WSL 2. To convert it, back it up and run: wsl --set-version $distro 2")
    }
    if (-not (Test-WslPackageInstalled)) { return (& $notReady 'The current version of WSL is not installed.') }
    $probe = Invoke-Wsl -Distro $distro -User 'root' -ArgumentList @('id', '-u') -Quiet
    if ($probe.ExitCode -ne 0 -or $probe.Lines -cnotcontains '0') {
        if ($state.RebootRequired -or $before['wsl'] -eq 'planned') { return (& $notReady '') }
        return (New-ItemResult -Status failed -Message "$distro does not start: $(Get-LinuxFailure -Answer $probe)")
    }
    return $null
}

function Invoke-LinuxStep {
    <#
    .SYNOPSIS
        The last step of a run: all items in Linux. Every item ends up with a result. Returns 'done', 'failed' or
        'skipped'.
    #>
    param(
        [Parameter(Mandatory = $true)][PSCustomObject]$Context,
        [Parameter(Mandatory = $true)][object[]]$Items,
        [Parameter(Mandatory = $true)][int]$Index,
        [Parameter(Mandatory = $true)][int]$Total
    )
    $distro = [string]$Context.Config.distroName
    $name = "Tools in Linux ($distro)"
    Write-LogLine -Line ''
    Write-LogLine -Line "=== [$Index/$Total] $name ===" -Color White
    Write-GuiEvent -Type 'STEP_START' -Payload ([ordered]@{ id = 'linux'; name = $name; index = $Index; total = $Total })

    $windevItems = @{}
    foreach ($item in $Items) { $windevItems[$item.id] = $item }
    $windevContext = $Context
    $run = New-LinuxRun -Mode $Context.Mode -Id @($Items | ForEach-Object { $_.id }) -OnStart {
        param($Id)
        Write-GuiEvent -Type 'ITEM_START' -Payload ([ordered]@{ id = $Id; component = $windevItems[$Id].component; side = 'wsl' })
    } -OnDone {
        param($Id, $Status, $Message, $Version)
        $windevMessage = $Message
        if (-not $windevMessage -and $Version -and $Status -in @('installed', 'updated', 'already-present')) { $windevMessage = $Version }
        Complete-CatalogItem -Context $windevContext -Item $windevItems[$Id] -Status $Status -Message $windevMessage -Side 'wsl'
    }
    $run.OnBackup = { param($Path, $Backup) Add-ChangedFile -Context $windevContext -Path $Path -Backup $Backup -Side 'wsl' }
    # For report.json, so that it says what ran where.
    $facts = [PSCustomObject][ordered]@{ distribution = $distro; wslVersion = $null; installerCommit = $null; user = $null; command = $null; exitCode = $null }
    (Get-RunState -Context $Context)['Linux'] = $facts
    $settle = {
        # Gives every item without a result this one.
        param([string]$Status, [string]$Message, [string[]]$Only = $run.Ids)
        foreach ($id in $Only) {
            if ($run.Done.ContainsKey($id)) { continue }
            if (-not $run.Started.ContainsKey($id)) { $run.Started[$id] = $true; & $run.OnStart $id }
            $run.Done[$id] = $Status
            & $run.OnDone $id $Status $Message $null
        }
    }

    $status = 'done'
    $message = ''
    $copy = $null
    try {
        if (Test-OtherUserContext -Context $Context) {
            $message = 'Linux belongs to your own account, but the run is elevated with a different one. Run again without administrator rights to set it up.'
            & $settle 'skipped' $message
            $status = 'skipped'
        } else {
            $installer = Get-LinuxInstaller -Path (Join-Path $Context.RepoRoot 'linux')
            $facts.installerCommit = $installer.Commit
            $facts.wslVersion = Get-WslVersion
            Write-LogInfo "Linux installer $($installer.Commit), WSL $($facts.wslVersion), distribution $distro"
            $wasRunning = [bool](Test-WslDistroRunning -Name $distro)
            $blocker = Get-LinuxBlocker -Context $Context
            if ($null -ne $blocker) {
                $message = $blocker.Message
                & $settle $blocker.Status $message
                if ($blocker.Status -eq 'skipped') { $status = 'skipped' }
            } else {
                $options = Get-LinuxArgument -Config $Context.Config -Id $run.Ids
                foreach ($id in @($options.Problems.Keys)) { & $settle 'failed' $options.Problems[$id] @($id) }
                foreach ($id in @($run.Ids | Where-Object { $installer.Items -cnotcontains $_ })) { & $settle 'failed' 'This version of the Linux installer does not know this item.' @($id) }
                # These engines bring their own, and connect it to the distribution.
                foreach ($engine in @('docker-desktop', 'rancher-desktop')) {
                    if ((Get-RunState -Context $Context).Results | Where-Object { $_.id -eq $engine }) { & $settle 'skipped' "Not needed with $engine." @($run.Ids | Where-Object { $_ -in @('docker-compose', 'docker-buildx') }) }
                }
                if ($run.Ids -contains 'podman') { & $settle 'skipped' 'Not needed with podman.' @($run.Ids | Where-Object { $_ -in @('docker-compose', 'docker-buildx') }) }
                $run.Ids = @($run.Ids | Where-Object { -not $run.Done.ContainsKey($_) })

                if ($run.Ids.Count -gt 0) {
                    $copy = Copy-LinuxFile -Distro $distro -File $installer.Files
                    if ($Context.DryRun -or $Context.Mode -eq 'update') {
                        $user = Get-LinuxDefaultUser -Distro $distro
                        if (-not $user) { $user = 'root' }
                        if ($user -eq 'root' -and $Context.Mode -eq 'install') { Write-LogDryRun "Would create a normal Linux user in $distro." }
                    } else {
                        $free = Invoke-Wsl -Distro $distro -User 'root' -ArgumentList @('bash', "$copy/wsl-prepare.sh", 'wait') -TimeoutSeconds 180
                        if ($free.ExitCode -ne 0) { throw (Get-LinuxFailure -Answer $free) }
                        $user = Initialize-LinuxSystem -Context $Context -Distro $distro -Copy $copy -WasRunning $wasRunning
                    }
                    Write-LogInfo "Setting up $($run.Ids.Count) items in $distro for the user $user"
                    $facts.user = $user
                    $apply = Get-LinuxCommand -User $user -Copy $copy -Run $run -Mode $Context.Mode -DryRun:$Context.DryRun -Argument $options.Arguments
                    $facts.command = 'wsl.exe ' + (Join-NativeArgument -ArgumentList (Get-WslArgument -Distro $distro -User 'root' -ArgumentList $apply))
                    $ended = Invoke-LinuxInstaller -Distro $distro -ArgumentList $apply -Run $run -Mode $Context.Mode -DryRun:$Context.DryRun
                    $facts.exitCode = $ended.ExitCode
                    $reason = 'Linux did not report a result for this item.'
                    if ($ended.TimedOut) { $reason = 'Linux did not answer in time.'; $status = 'failed'; $message = $reason }
                    elseif ($ended.ExitCode -notin @(0, 2)) {
                        $reason = "The Linux installer stopped with code $($ended.ExitCode)."
                        if ($run.LastError) { $reason = "The Linux installer stopped: $($run.LastError)" }
                        Write-LogError $reason
                        # Even when every item had its result before that.
                        $status = 'failed'
                        $message = $reason
                    }
                    & $settle 'failed' $reason
                    if ($run.ExtraFailures.Count -gt 0) {
                        $status = 'failed'
                        $message = "Something that other tools need failed: $($run.ExtraFailures -join '; ')"
                    }
                }
            }
        }
    } catch {
        $status = 'failed'
        $message = $_.Exception.Message
        Write-LogError "$name stopped: $message"
        & $settle 'failed' $message
    } finally {
        if ($copy) { Remove-LinuxFile -Distro $distro -Path $copy }
    }
    $failed = @($run.Done.Keys | Where-Object { $run.Done[$_] -eq 'failed' })
    if ($failed.Count -gt 0) {
        $status = 'failed'
        if (-not $message) { $message = "$($failed.Count) of $($Items.Count) items failed." }
    }
    Write-GuiEvent -Type 'STEP_DONE' -Payload ([ordered]@{ id = 'linux'; status = $status; message = $message })
    return $status
}

function Get-LinuxItemReport {
    <#
    .SYNOPSIS
        The state of the items in Linux for an audit. Changes nothing, but starts the distribution. An item is
        'missing' without a distribution, and 'unknown' when Linux cannot be asked.
    #>
    param(
        [Parameter(Mandatory = $true)][PSCustomObject]$Context,
        [Parameter(Mandatory = $true)][AllowEmptyCollection()][object[]]$Items
    )
    if ($Items.Count -eq 0) { return }
    $distro = [string]$Context.Config.distroName
    $windevSeen = @{}
    $run = New-LinuxRun -Mode 'audit' -Id @($Items | ForEach-Object { $_.id }) -OnStart { } -OnDone {
        param($Id, $Status, $Message, $Version)
        [void]$Message
        $windevSeen[$Id] = @{ Status = $Status; Version = $Version }
    }
    $rest = 'unknown'
    $copy = $null
    try {
        if (-not (Test-OtherUserContext -Context $Context)) {
            $found = @(Get-WslDistro | Where-Object { $_.Name -eq $distro })
            if ($found.Count -eq 0) {
                $rest = 'missing'
            } elseif ($found[0].Version -eq 2 -and (Test-WslPackageInstalled) -and -not (Test-WslPolicyBlocked)) {
                $installer = Get-LinuxInstaller -Path (Join-Path $Context.RepoRoot 'linux')
                $run.Ids = @($run.Ids | Where-Object { $installer.Items -ccontains $_ })
                $copy = Copy-LinuxFile -Distro $distro -File $installer.Files
                $user = Get-LinuxDefaultUser -Distro $distro
                if (-not $user) { $user = 'root' }
                [void](Invoke-LinuxInstaller -Distro $distro -ArgumentList (Get-LinuxCommand -User $user -Copy $copy -Run $run -Mode 'audit') -Run $run -Mode 'audit')
            }
        }
    } catch {
        [Console]::Error.WriteLine("audit: ${distro}: $($_.Exception.Message)")
    } finally {
        if ($copy) { Remove-LinuxFile -Distro $distro -Path $copy }
    }
    foreach ($item in $Items) {
        $status = $rest
        $version = $null
        if ($windevSeen.ContainsKey($item.id)) { $status = $windevSeen[$item.id].Status; $version = $windevSeen[$item.id].Version }
        [PSCustomObject][ordered]@{ id = $item.id; side = 'wsl'; status = $status; version = $version; path = $null }
    }
}
