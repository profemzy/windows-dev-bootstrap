# Facts about the machine, environment variables, PATH and registry. Loaded by Common.ps1.

function Test-IsWindows {
    <# .SYNOPSIS True on Windows, in both PowerShell editions. #>
    return ($env:OS -eq 'Windows_NT')
}

function Test-IsAdmin {
    <# .SYNOPSIS True when the process is elevated. #>
    if (-not (Test-IsWindows)) { return $false }
    try {
        $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
        $principal = New-Object Security.Principal.WindowsPrincipal($identity)
        return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    } catch {
        return $false
    }
}

function Get-SessionUser {
    <#
    .SYNOPSIS
        Who is signed in to this desktop session, as { Name; Sid }, or $null when Windows cannot say
        (a service, an SSH session, or an account that cannot be resolved).
    #>
    if (-not (Test-IsWindows)) { return $null }
    try {
        if (-not ('WinDevBootstrap.Session' -as [type])) {
            Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
namespace WinDevBootstrap {
    public static class Session {
        [DllImport("wtsapi32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        static extern bool WTSQuerySessionInformationW(IntPtr server, int session, int infoClass, out IntPtr buffer, out int bytes);
        [DllImport("wtsapi32.dll")]
        static extern void WTSFreeMemory(IntPtr memory);
        // 5 is WTSUserName and 7 is WTSDomainName; session -1 is the current one.
        public static string Query(int infoClass) {
            IntPtr buffer; int bytes;
            if (!WTSQuerySessionInformationW(IntPtr.Zero, -1, infoClass, out buffer, out bytes)) { return null; }
            try { return Marshal.PtrToStringUni(buffer); } finally { WTSFreeMemory(buffer); }
        }
    }
}
'@
        }
        $user = [WinDevBootstrap.Session]::Query(5)
        if (-not $user) { return $null }
        $account = New-Object Security.Principal.NTAccount([WinDevBootstrap.Session]::Query(7), $user)
        return [PSCustomObject]@{ Name = $account.Value; Sid = $account.Translate([Security.Principal.SecurityIdentifier]).Value }
    } catch {
        return $null
    }
}

function Get-ProcessUserSid {
    <# .SYNOPSIS The SID this process runs as, or $null off Windows. #>
    if (-not (Test-IsWindows)) { return $null }
    return [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
}

function Test-ElevatedAsOtherUser {
    <#
    .SYNOPSIS
        True when a standard user elevated with someone else's administrator account. $null when unknown.
    .DESCRIPTION
        HKCU, the profile folders and the user's PATH then all belong to the administrator, not to the person
        who will use the PC.
    #>
    if (-not (Test-IsWindows)) { return $null }
    if (-not (Test-IsAdmin)) { return $false }
    $session = Get-SessionUser
    if ($null -eq $session) { return $null }
    return ($session.Sid -ne (Get-ProcessUserSid))
}

function Test-OtherUserContext {
    # True when user-level changes would land in the wrong account.
    param([Parameter(Mandatory = $true)][PSCustomObject]$Context)
    return ((Get-OptionalValue -InputObject $Context -Name 'ElevatedAsOtherUser') -eq $true)
}

function Get-UserHome {
    <# .SYNOPSIS The user's profile directory. #>
    if ($env:USERPROFILE) { return $env:USERPROFILE }
    return $HOME
}

function Get-GitHome {
    <#
    .SYNOPSIS
        The home folder as Git and Git Bash see it, in Git's own order: HOME, then HOMEDRIVE and HOMEPATH when
        that folder exists, then USERPROFILE.
    .DESCRIPTION
        On managed PCs the second is often a network share. Use this for .gitconfig, .bashrc and other files
        that only Git or Bash reads, and Get-UserHome for everything else.
    #>
    if ($env:HOME) { return $env:HOME }
    if ($env:HOMEDRIVE -and $env:HOMEPATH) {
        $path = $env:HOMEDRIVE + $env:HOMEPATH
        if (Test-Path -LiteralPath $path -PathType Container) { return $path }
    }
    return (Get-UserHome)
}

function Get-GitConfigPath {
    <# .SYNOPSIS The file that 'git config --global' writes to. #>
    if ($env:GIT_CONFIG_GLOBAL) { return $env:GIT_CONFIG_GLOBAL }
    $main = Join-Path (Get-GitHome) '.gitconfig'
    if (Test-Path -LiteralPath $main) { return $main }
    $base = $env:XDG_CONFIG_HOME
    if (-not $base) { $base = Join-Path (Get-GitHome) '.config' }
    $alternative = Join-Path $base 'git/config'
    if (Test-Path -LiteralPath $alternative) { return $alternative }
    return $main
}

function Get-LocalAppData {
    <# .SYNOPSIS The user's local application data directory. #>
    if ($env:LOCALAPPDATA) { return $env:LOCALAPPDATA }
    return (Join-Path (Get-UserHome) '.local/share')
}

function Get-RegistryValue {
    <# .SYNOPSIS Reads a registry value, or $null when the key or value is absent or unreadable. #>
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)][string]$Name
    )
    if (-not (Test-IsWindows)) { return $null }
    $property = Get-ItemProperty -LiteralPath $Path -Name $Name -ErrorAction SilentlyContinue
    if ($null -eq $property) { return $null }
    return $property.$Name
}

function Set-RegistryValueIfChanged {
    <#
    .SYNOPSIS
        Sets a registry value when it differs. Returns $true when it changed (or would, in a dry run).
    #>
    param(
        [Parameter(Mandatory = $true)][PSCustomObject]$Context,
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)][string]$Name,
        [Parameter(Mandatory = $true)]$Value,
        [string]$Type = 'DWord'
    )
    if ((Get-RegistryValue -Path $Path -Name $Name) -eq $Value) { return $false }
    if ($Context.DryRun) {
        Write-LogDryRun "Would set $Path\$Name to $Value"
        return $true
    }
    if (-not (Test-Path -LiteralPath $Path)) { [void](New-Item -Path $Path -Force) }
    [void](New-ItemProperty -LiteralPath $Path -Name $Name -Value $Value -PropertyType $Type -Force)
    return $true
}

function Get-SystemArchitecture {
    <#
    .SYNOPSIS
        x64 or arm64: the machine's architecture, not that of a possibly emulated process.
    #>
    $arch = Get-RegistryValue -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Environment' -Name 'PROCESSOR_ARCHITECTURE'
    if (-not $arch) { $arch = $env:PROCESSOR_ARCHITEW6432 }
    if (-not $arch) { $arch = $env:PROCESSOR_ARCHITECTURE }
    if ($arch -eq 'ARM64') { return 'arm64' }
    return 'x64'
}

function Get-CommandPath {
    <#
    .SYNOPSIS
        The path of a program, or $null. Ignores PowerShell aliases and the Microsoft Store's python stubs.
    #>
    param([Parameter(Mandatory = $true)][string]$Name)
    $found = @(Get-Command -Name $Name -All -ErrorAction SilentlyContinue | Where-Object { $_.CommandType -ne 'Alias' })
    foreach ($command in $found) {
        $path = [string]$command.Source
        if ($command.CommandType -eq 'Function') { return $command.Name }
        if ($Name -match '^python3?(\.exe)?$' -and $path -match '\\WindowsApps\\') {
            # The same path is either the real Store Python or a stub that only opens the Store.
            $probe = Invoke-Native -FilePath $path -ArgumentList @('--version') -Quiet
            if ($probe.ExitCode -ne 0) { continue }
        }
        return $path
    }
    return $null
}

function Test-CommandExists {
    <# .SYNOPSIS True when a program is available on this session's PATH. #>
    param([Parameter(Mandatory = $true)][string]$Name)
    return ($null -ne (Get-CommandPath -Name $Name))
}

# --- Environment variables -------------------------------------------------------------------------------

function Get-EnvRegistryEntry {
    <# .SYNOPSIS Reads a persisted variable without expanding it: { Value; Kind }, or $null when not set. #>
    param(
        [Parameter(Mandatory = $true)][string]$Name,
        [ValidateSet('User', 'Machine')][string]$Target = 'User'
    )
    if (-not (Test-IsWindows)) { return $null }
    if ($Target -eq 'User') {
        $key = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey('Environment')
    } else {
        $key = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey('SYSTEM\CurrentControlSet\Control\Session Manager\Environment')
    }
    if ($null -eq $key) { return $null }
    try {
        $value = $key.GetValue($Name, $null, [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
        if ($null -eq $value) { return $null }
        return [PSCustomObject]@{ Value = [string]$value; Kind = [string]$key.GetValueKind($Name) }
    } finally {
        $key.Close()
    }
}

function Set-EnvRegistryEntry {
    <# .SYNOPSIS Writes a user variable with an explicit registry kind and tells running programs about it. #>
    param(
        [Parameter(Mandatory = $true)][string]$Name,
        [Parameter(Mandatory = $true)][AllowEmptyString()][string]$Value,
        [ValidateSet('String', 'ExpandString')][string]$Kind = 'String'
    )
    $key = [Microsoft.Win32.Registry]::CurrentUser.CreateSubKey('Environment')
    try {
        $key.SetValue($Name, $Value, [Microsoft.Win32.RegistryValueKind]$Kind)
    } finally {
        $key.Close()
    }
    # .NET broadcasts WM_SETTINGCHANGE after any user-variable write, including removing one that is not there.
    # That avoids compiling a P/Invoke helper, which is blocked on some locked-down machines.
    [Environment]::SetEnvironmentVariable('WINDEV_BOOTSTRAP_NOTIFY', $null, 'User')
}

function Get-UserEnvVar {
    <#
    .SYNOPSIS
        The persisted user-level value of a variable, or $null.
    .PARAMETER Raw
        Leave %VAR% references unexpanded.
    #>
    param(
        [Parameter(Mandatory = $true)][string]$Name,
        [switch]$Raw
    )
    $entry = Get-EnvRegistryEntry -Name $Name
    if ($null -eq $entry) { return $null }
    if ($Raw) { return $entry.Value }
    return [Environment]::ExpandEnvironmentVariables($entry.Value)
}

function Set-UserEnvVar {
    <#
    .SYNOPSIS
        Persists a user environment variable and sets it in this session. Returns $true when it changed.
    .PARAMETER PreserveExisting
        Leave the variable alone when the user or the machine already defines it, whatever its value.
    #>
    param(
        [Parameter(Mandatory = $true)][PSCustomObject]$Context,
        [Parameter(Mandatory = $true)][string]$Name,
        [Parameter(Mandatory = $true)][string]$Value,
        [switch]$PreserveExisting
    )
    if (Test-OtherUserContext -Context $Context) {
        Write-LogInfo "Left $Name unset, because this run uses another account."
        return $false
    }
    $entry = Get-EnvRegistryEntry -Name $Name
    if ($PreserveExisting) {
        $existing = $entry
        if ($null -eq $existing) { $existing = Get-EnvRegistryEntry -Name $Name -Target Machine }
        if ($null -ne $existing -and $existing.Value -ne '') {
            if ($existing.Value -cne $Value) { Write-LogInfo "Keeping your existing $Name=$($existing.Value)" }
            return $false
        }
    }
    if ($null -ne $entry -and $entry.Value -ceq $Value) {
        if (-not $Context.DryRun) { Set-Item -Path "Env:$Name" -Value ([Environment]::ExpandEnvironmentVariables($Value)) }
        return $false
    }
    if ($Context.DryRun) {
        Write-LogDryRun "Would set user environment variable $Name=$Value"
        return $true
    }
    $kind = 'String'
    if ($Value -match '%[^%]+%') { $kind = 'ExpandString' }
    Set-EnvRegistryEntry -Name $Name -Value $Value -Kind $kind
    Set-Item -Path "Env:$Name" -Value ([Environment]::ExpandEnvironmentVariables($Value))
    Write-LogSuccess "Set user environment variable $Name=$Value"
    return $true
}

function ConvertTo-ComparablePath {
    param([Parameter(Mandatory = $true)][AllowEmptyString()][string]$Path)
    return [Environment]::ExpandEnvironmentVariables($Path).Trim().Trim('"').TrimEnd('\', '/').ToLowerInvariant()
}

function Split-PathList {
    param(
        [AllowNull()][AllowEmptyString()][string]$Value,
        [char]$Separator = ';'
    )
    if ([string]::IsNullOrWhiteSpace($Value)) { return }
    foreach ($entry in $Value.Split($Separator)) {
        if (-not [string]::IsNullOrWhiteSpace($entry)) { $entry }
    }
}

function Update-SessionPath {
    <#
    .SYNOPSIS
        Picks up PATH changes made by installers, keeping entries that exist only in this session.
    #>
    $sources = @()
    foreach ($target in @('Machine', 'User')) {
        $entry = Get-EnvRegistryEntry -Name 'Path' -Target $target
        if ($null -ne $entry) { $sources += @(Split-PathList -Value $entry.Value) }
    }
    if ($sources.Count -eq 0) { return }
    $sources += @(Split-PathList -Value $env:PATH -Separator ([System.IO.Path]::PathSeparator))
    $seen = @{}
    $merged = New-Object System.Collections.Generic.List[string]
    foreach ($entry in $sources) {
        $key = ConvertTo-ComparablePath -Path $entry
        if ($key -eq '' -or $seen.ContainsKey($key)) { continue }
        $seen[$key] = $true
        $merged.Add([Environment]::ExpandEnvironmentVariables($entry))
    }
    $env:PATH = $merged -join [System.IO.Path]::PathSeparator
}

function Get-UserEnvName {
    # The names of all persisted user variables.
    if (-not (Test-IsWindows)) { return }
    $key = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey('Environment')
    if ($null -eq $key) { return }
    try { $key.GetValueNames() } finally { $key.Close() }
}

function Update-SessionEnvironment {
    <#
    .SYNOPSIS
        Brings a session that started before an earlier run up to date: PATH, and user variables it lacks.
    .DESCRIPTION
        Without this, a second run from the same terminal cannot find what the first one installed, and tools
        such as mise would use a different data folder than the one that was configured. Changes this process
        only, and never a variable it already has.
    #>
    Update-SessionPath
    foreach ($name in @(Get-UserEnvName)) {
        if (-not $name -or $name -eq 'Path' -or (Test-Path -LiteralPath "Env:$name")) { continue }
        $value = Get-UserEnvVar -Name $name
        if ($value) { Set-Item -LiteralPath "Env:$name" -Value $value }
    }
}

function Add-UserPathEntry {
    <#
    .SYNOPSIS
        Adds a directory to the user's PATH and to this session. Returns $true when the saved PATH changed.
    .DESCRIPTION
        Works on the unexpanded registry value, so existing %VAR% entries and the value's type survive.
    #>
    param(
        [Parameter(Mandatory = $true)][PSCustomObject]$Context,
        [Parameter(Mandatory = $true)][string]$Entry,
        [switch]$Prepend
    )
    $wanted = $Entry.Trim()
    if ($wanted -eq '') { return $false }
    if (Test-OtherUserContext -Context $Context) {
        Write-LogInfo "Left $wanted off PATH, because this run uses another account."
        return $false
    }
    if ($wanted -notmatch '^[A-Za-z]:\\$') { $wanted = $wanted.TrimEnd('\', '/') }
    $wantedKey = ConvertTo-ComparablePath -Path $wanted

    $current = Get-EnvRegistryEntry -Name 'Path'
    $kind = 'ExpandString'
    $entries = @()
    if ($null -ne $current) {
        $kind = $current.Kind
        $entries = @(Split-PathList -Value $current.Value)
    }
    $known = @($entries | ForEach-Object { ConvertTo-ComparablePath -Path $_ })
    $machine = Get-EnvRegistryEntry -Name 'Path' -Target Machine
    if ($null -ne $machine) {
        $known += @(Split-PathList -Value $machine.Value | ForEach-Object { ConvertTo-ComparablePath -Path $_ })
    }

    if ($known -contains $wantedKey) {
        if (-not $Context.DryRun) { Update-SessionPath }
        return $false
    }
    if ($Context.DryRun) {
        Write-LogDryRun "Would add to your PATH: $wanted"
        return $true
    }
    if ($Prepend) { $updated = @($wanted) + $entries } else { $updated = $entries + @($wanted) }
    if ($wanted -match '%[^%]+%') { $kind = 'ExpandString' }
    Set-EnvRegistryEntry -Name 'Path' -Value ($updated -join ';') -Kind $kind

    $expanded = [Environment]::ExpandEnvironmentVariables($wanted)
    if ($Prepend) {
        $env:PATH = $expanded + [System.IO.Path]::PathSeparator + $env:PATH
    } else {
        $env:PATH = $env:PATH + [System.IO.Path]::PathSeparator + $expanded
    }
    Write-LogSuccess "Added to your PATH: $wanted"
    return $true
}

# --- Drives ----------------------------------------------------------------------------------------------

function ConvertTo-DriveLetter {
    <# .SYNOPSIS Normalises 'd', 'D:' or 'D:\' to 'D'; throws on anything else. #>
    param([Parameter(Mandatory = $true)][AllowEmptyString()][string]$Drive)
    if ($Drive.Trim() -notmatch '^([A-Za-z])(:[\\/]?)?$') {
        throw "Invalid drive '$Drive'. Use a single letter such as D."
    }
    return $Matches[1].ToUpperInvariant()
}

function Get-VolumeStateFlag {
    <#
    .SYNOPSIS
        Asks the file system for the Dev Drive (0x2000) and trusted (0x4000) flags. $null when it cannot say.
    .DESCRIPTION
        FSCTL_QUERY_PERSISTENT_VOLUME_STATE is what fsutil itself uses, without its translated text.
    #>
    param([Parameter(Mandatory = $true)][string]$DriveLetter)
    if (-not (Test-IsWindows)) { return $null }
    try {
        if (-not ('WinDevBootstrap.Volume' -as [type])) {
            Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
using Microsoft.Win32.SafeHandles;
namespace WinDevBootstrap {
    public static class Volume {
        [StructLayout(LayoutKind.Sequential)]
        struct Info { public uint VolumeFlags; public uint FlagMask; public uint Version; public uint Reserved; }
        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        static extern SafeFileHandle CreateFileW(string name, uint access, uint share, IntPtr security, uint disposition, uint flags, IntPtr template);
        [DllImport("kernel32.dll", SetLastError = true)]
        static extern bool DeviceIoControl(SafeFileHandle device, uint code, ref Info input, int inputSize, out Info output, int outputSize, out int returned, IntPtr overlapped);
        // Returns the requested flags, or -1 when the volume cannot answer.
        public static long Query(string root, uint mask) {
            // FILE_READ_ATTRIBUTES; share read, write and delete; OPEN_EXISTING; FILE_FLAG_BACKUP_SEMANTICS.
            using (SafeFileHandle handle = CreateFileW(root, 0x80, 7, IntPtr.Zero, 3, 0x02000000, IntPtr.Zero)) {
                if (handle.IsInvalid) { return -1; }
                Info input = new Info(); input.FlagMask = mask; input.Version = 1;
                Info output; int returned; int size = Marshal.SizeOf(typeof(Info));
                if (!DeviceIoControl(handle, 0x0009023C, ref input, size, out output, size, out returned, IntPtr.Zero)) { return -1; }
                return output.VolumeFlags & mask;
            }
        }
    }
}
'@
        }
        $flags = [WinDevBootstrap.Volume]::Query("${DriveLetter}:\", 0x6000)
        if ($flags -lt 0) { return $null }
        return $flags
    } catch {
        return $null
    }
}

function Get-DevDriveInfo {
    <#
    .SYNOPSIS
        { DriveLetter; RootPath; Exists; FileSystem; IsDevDrive; IsTrusted }. The last two are $null when unknown.
    #>
    param([Parameter(Mandatory = $true)][string]$DriveLetter)
    $letter = ConvertTo-DriveLetter -Drive $DriveLetter
    $info = [PSCustomObject]@{
        DriveLetter = $letter; RootPath = "${letter}:\"; Exists = $false
        FileSystem = $null; IsDevDrive = $null; IsTrusted = $null
    }
    if (-not (Test-IsWindows)) { return $info }
    try {
        $drive = New-Object System.IO.DriveInfo($letter)
        $info.Exists = $drive.IsReady
        if (-not $drive.IsReady) { return $info }
        $info.FileSystem = $drive.DriveFormat
    } catch {
        return $info
    }
    if ($info.FileSystem -ne 'ReFS') {
        # Every Dev Drive is ReFS.
        $info.IsDevDrive = $false
        $info.IsTrusted = $false
        return $info
    }
    $flags = Get-VolumeStateFlag -DriveLetter $letter
    if ($null -ne $flags) {
        $info.IsDevDrive = (($flags -band 0x2000) -ne 0)
        $info.IsTrusted = ($info.IsDevDrive -and ($flags -band 0x4000) -ne 0)
    }
    return $info
}

function Get-FixedDriveInfo {
    <# .SYNOPSIS Every ready fixed drive with its size and Dev Drive status. #>
    if (-not (Test-IsWindows)) { return }
    foreach ($drive in [System.IO.DriveInfo]::GetDrives()) {
        if ($drive.DriveType -ne 'Fixed' -or -not $drive.IsReady) { continue }
        $dev = Get-DevDriveInfo -DriveLetter $drive.Name
        [PSCustomObject][ordered]@{
            letter     = $dev.DriveLetter
            label      = $drive.VolumeLabel
            fileSystem = $drive.DriveFormat
            sizeGb     = [math]::Round($drive.TotalSize / 1GB, 1)
            freeGb     = [math]::Round($drive.AvailableFreeSpace / 1GB, 1)
            isDevDrive = $dev.IsDevDrive
            isTrusted  = $dev.IsTrusted
        }
    }
}

function Test-WslPackageInstalled {
    <#
    .SYNOPSIS
        True when the real WSL is installed, so that running wsl.exe is safe.
    .DESCRIPTION
        Windows ships a placeholder wsl.exe that answers almost any command with "Press any key to install",
        which stalls for a minute or installs WSL. Always check this before starting wsl.exe.
    #>
    if (-not (Test-IsWindows)) { return $false }
    if ($env:ProgramFiles -and (Test-Path -LiteralPath (Join-Path $env:ProgramFiles 'WSL\wsl.exe'))) { return $true }
    return ($null -ne (Get-Service -Name 'WSLService' -ErrorAction SilentlyContinue))
}

function Get-WslDistro {
    <#
    .SYNOPSIS
        The user's registered distributions as { Name; Version; IsDefault; IsUbuntu }, read from the registry so that
        wsl.exe is never started.
    #>
    $root = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Lxss'
    if (-not (Test-IsWindows) -or -not (Test-Path -LiteralPath $root)) { return }
    $default = Get-RegistryValue -Path $root -Name 'DefaultDistribution'
    foreach ($key in @(Get-ChildItem -LiteralPath $root -ErrorAction SilentlyContinue)) {
        $name = [string]$key.GetValue('DistributionName')
        # State 1 is installed; others are being installed or removed.
        if (-not $name -or $key.GetValue('State', 1) -ne 1) { continue }
        # The 'Version' value is the format of the file system. This flag is what makes it WSL 2.
        $version = 1
        if ([int]$key.GetValue('Flags', 0) -band 8) { $version = 2 }
        # Newer versions of WSL record what a distribution is, which still holds after it got another name.
        $ubuntu = ([string]$key.GetValue('Flavor') -eq 'ubuntu' -or $name -match '\AUbuntu(-\d+\.\d+)?\z')
        [PSCustomObject]@{ Name = $name; Version = $version; IsDefault = ($key.PSChildName -eq $default); IsUbuntu = $ubuntu }
    }
}

function Get-DistroCandidate {
    <#
    .SYNOPSIS
        The distributions on this PC that 'auto' can stand for: every Ubuntu, whatever its name, with the default
        one first. When some run as the wanted WSL version, only those.
    #>
    param([Parameter(Mandatory = $true)][int]$WslVersion)
    $ubuntu = @(Get-WslDistro | Where-Object { $_.IsUbuntu })
    $fitting = @($ubuntu | Where-Object { $_.Version -eq $WslVersion })
    if ($fitting.Count -gt 0) { $ubuntu = $fitting }
    @($ubuntu | Where-Object { $_.IsDefault }) + @($ubuntu | Where-Object { -not $_.IsDefault } | Sort-Object -Property Name)
}

function Select-RunDistro {
    <#
    .SYNOPSIS
        Puts the name of the distribution to use into the config. 'auto' takes the Ubuntu of this PC, asks when
        there are several, and stands for a new Ubuntu when there is none.
    .DESCRIPTION
        'Ubuntu' is what older setup files say for the same thing, unless a distribution has exactly that name.
        Any other name is followed as it is. It only asks when the run puts something into the distribution.
        Without anybody to ask it stops, because a guess could change the wrong system.
    #>
    param(
        [Parameter(Mandatory = $true)][PSCustomObject]$Context,
        [Parameter(Mandatory = $true)][PSCustomObject]$Selection
    )
    $config = $Context.Config
    if ($config.distroName -notin @('auto', 'Ubuntu')) { return }
    if ($config.distroName -eq 'Ubuntu' -and @(Get-WslDistro | Where-Object { $_.Name -eq 'Ubuntu' }).Count -gt 0) { return }
    $names = @(Get-DistroCandidate -WslVersion $config.wslVersion | ForEach-Object { $_.Name })
    if ($names.Count -eq 0) { $config.distroName = 'Ubuntu'; return }
    $needed = ($Context.Mode -ne 'audit' -and @($Selection.Sides | Where-Object { $_.Side -eq 'wsl' -or $_.Id -eq 'wsl-toolset' }).Count -gt 0)
    if ($names.Count -eq 1 -or -not $needed) {
        $config.distroName = $names[0]
    } elseif ($Context.NonInteractive -or (Test-GuiMode)) {
        throw "This PC has several Ubuntu systems: $($names -join ', '). Choose one with -DistroName, or with distroName in the setup file."
    } else {
        $config.distroName = Read-Choice -Prompt 'This PC has several Ubuntu systems. Which one should be set up?' -Option $names
    }
    Write-LogInfo "Using $($config.distroName), which is already on this PC."
}

function Test-WslDistroUnfinished {
    <#
    .SYNOPSIS
        True when WSL has the name of a distribution, but is still installing or removing it, or was interrupted.
    #>
    param([Parameter(Mandatory = $true)][string]$Name)
    $root = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Lxss'
    if (-not (Test-IsWindows) -or -not (Test-Path -LiteralPath $root)) { return $false }
    foreach ($key in @(Get-ChildItem -LiteralPath $root -ErrorAction SilentlyContinue)) {
        if ([string]$key.GetValue('DistributionName') -eq $Name -and $key.GetValue('State', 1) -ne 1) { return $true }
    }
    return $false
}

function Test-RebootPending {
    <# .SYNOPSIS True when Windows servicing or Windows Update is waiting for a restart. $null off Windows. #>
    if (-not (Test-IsWindows)) { return $null }
    return ((Test-Path -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending') -or
        (Test-Path -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired'))
}
