<#
.SYNOPSIS
    Configure, trust, and prepare the dedicated ReFS Dev Drive (default: D:).

.DESCRIPTION
    Verifies and trusts a Windows 11 ReFS Dev Drive (separate SSD, partition, or VHDX),
    creates developer workspace directories, and redirects all language/build caches
    (Cargo, Rustup, Go, uv, pip, npm, Bun, mise, NuGet) onto the Dev Drive.
    Disk initialization/formatting is strictly opt-in via -InitializeDisk.
#>

[CmdletBinding()]
param(
    [string]$DevDrive = 'D',

    [int]$InitializeDisk = -1,

    [int]$PartitionSizeGB = 0,

    [switch]$Force,

    [switch]$DryRun,

    [switch]$NonInteractive
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$RepoRoot = Split-Path -Parent $PSScriptRoot
. (Join-Path $RepoRoot 'lib\Common.ps1')

$letter = Normalize-DriveLetter -Drive $DevDrive
$root   = "${letter}:"

Write-LogInfo "Inspecting target Dev Drive ${root}\ ..."
$status = Test-DevDrive -DriveLetter $letter

# Optional explicit disk initialization / Dev Drive creation
if (-not $status.Exists -and $InitializeDisk -ge 0) {
    if (-not (Test-IsAdmin) -and -not $DryRun) {
        throw "Administrator privileges are required to initialize and format Disk $InitializeDisk."
    }

    if ($DryRun) {
        $sizeDesc = if ($PartitionSizeGB -gt 0) { "${PartitionSizeGB} GB" } else { 'maximum available size' }
        Write-LogDryRun "Would initialize Disk $InitializeDisk as GPT, create a $sizeDesc partition as ${letter}:, and format it as ReFS Dev Drive."
    } else {
        $disk = Get-Disk -Number $InitializeDisk -ErrorAction Stop
        Write-LogWarn "TARGET DISK: Disk $($disk.Number) - $($disk.FriendlyName) ($([math]::Round($disk.Size / 1GB, 1)) GB) - PartitionStyle: $($disk.PartitionStyle)"
        if ($disk.IsBoot -or $disk.IsSystem) {
            throw "REFUSING to format Disk $($disk.Number) because it is marked as a Boot/System disk."
        }

        if (-not $Force) {
            $confirmed = Confirm-Action -Prompt "DESTRUCTIVE: Format Disk $($disk.Number) ($($disk.FriendlyName)) and create Dev Drive ${root}?" -DefaultYes $false -NonInteractive:$NonInteractive
            if (-not $confirmed) {
                throw "Disk initialization cancelled by user."
            }
        }

        if ($disk.PartitionStyle -eq 'RAW') {
            Write-LogInfo "Initializing Disk $InitializeDisk with GPT..."
            Initialize-Disk -Number $InitializeDisk -PartitionStyle GPT -Confirm:$false | Out-Null
        }

        Write-LogInfo "Creating partition ${root} on Disk $InitializeDisk..."
        if ($PartitionSizeGB -gt 0) {
            $part = New-Partition -DiskNumber $InitializeDisk -Size ($PartitionSizeGB * 1GB) -DriveLetter $letter
        } else {
            $part = New-Partition -DiskNumber $InitializeDisk -UseMaximumSize -DriveLetter $letter
        }

        Write-LogInfo "Formatting ${root} as ReFS Dev Drive (Label: DevDrive)..."
        Format-Volume -Partition $part -DevDrive -FileSystem ReFS -NewFileSystemLabel 'DevDrive' -Confirm:$false | Out-Null
        $status = Test-DevDrive -DriveLetter $letter
    }
}

if (-not $status.Exists) {
    if ($DryRun) {
        Write-LogDryRun "Drive ${root}\ does not currently exist. Dry-run will preview directory and environment variable setup for ${root}\."
    } else {
        Write-LogWarn "Drive ${root}\ was not found."
        Write-LogInfo "Create it first via Settings -> System -> Storage -> Advanced storage settings -> Disks & volumes -> Create a Dev Drive, or re-run:"
        Write-LogInfo "  .\scripts\01-Setup-DevDrive.ps1 -DevDrive $letter -InitializeDisk <DiskNumber>"
        Write-LogInfo "Falling back to skipping disk operations until ${root}\ exists."
        exit 0
    }
} else {
    Write-LogInfo "Drive ${root}\ detected (FileSystem: $($status.FileSystem), IsDevDrive: $($status.IsDevDrive), IsTrusted: $($status.IsTrusted))"
    if (-not $status.IsReFS) {
        Write-LogWarn "Drive ${root}\ is formatted as $($status.FileSystem), not ReFS Dev Drive. Directories and caches will still be configured, but Defender asynchronous performance mode requires ReFS Dev Drive."
    }
}

# Trust Dev Drive for Microsoft Defender Asynchronous Performance Mode
if ($status.Exists -and $status.IsDevDrive) {
    if ($status.IsTrusted) {
        Write-LogSuccess "Dev Drive ${root} is already trusted."
    } elseif ($DryRun) {
        Write-LogDryRun "Would run: fsutil devdrv trust ${root}"
    } elseif (-not (Test-IsAdmin)) {
        Write-LogWarn "Administrator privileges required to trust Dev Drive. Run manually in elevated PowerShell: fsutil devdrv trust ${root}"
    } else {
        Write-LogInfo "Trusting Dev Drive ${root} via fsutil..."
        & fsutil devdrv trust "${root}"
        if ($LASTEXITCODE -eq 0) {
            Write-LogSuccess "Dev Drive ${root} is now trusted (Microsoft Defender async mode active)."
        } else {
            Write-LogWarn "fsutil devdrv trust returned exit code $LASTEXITCODE. Verify with: fsutil devdrv query ${root}"
        }
    }
} elseif ($DryRun) {
    Write-LogDryRun "Would verify and trust Dev Drive via: fsutil devdrv trust ${root}"
}

# Standard native Windows developer and build cache directory tree on Dev Drive
$directories = @(
    "${root}\Projects",
    "${root}\Tools",
    "${root}\Tools\bin",
    "${root}\Cache",
    "${root}\Cache\cargo",
    "${root}\Cache\rustup",
    "${root}\Cache\go",
    "${root}\Cache\go-build",
    "${root}\Cache\uv",
    "${root}\Cache\pip",
    "${root}\Cache\npm",
    "${root}\Cache\bun",
    "${root}\Cache\mise",
    "${root}\Cache\mise\data",
    "${root}\Cache\mise\cache",
    "${root}\Cache\nuget"
)

foreach ($dir in $directories) {
    [void](New-DirectorySafe -Path $dir -DryRun:$DryRun)
}

# Redirect package and build caches to Dev Drive (User scope)
$envVars = [ordered]@{
    'DEV_DRIVE_ROOT'        = $root
    'CARGO_HOME'            = "${root}\Cache\cargo"
    'RUSTUP_HOME'           = "${root}\Cache\rustup"
    'GOPATH'                = "${root}\Cache\go"
    'GOCACHE'               = "${root}\Cache\go-build"
    'UV_CACHE_DIR'          = "${root}\Cache\uv"
    'PIP_CACHE_DIR'         = "${root}\Cache\pip"
    'NPM_CONFIG_CACHE'      = "${root}\Cache\npm"
    'BUN_INSTALL_CACHE_DIR' = "${root}\Cache\bun"
    'MISE_DATA_DIR'         = "${root}\Cache\mise\data"
    'MISE_CACHE_DIR'        = "${root}\Cache\mise\cache"
    'NUGET_PACKAGES'        = "${root}\Cache\nuget"
}

foreach ($kv in $envVars.GetEnumerator()) {
    [void](Set-UserEnvVar -Name $kv.Key -Value $kv.Value -DryRun:$DryRun)
}

# Ensure tool bin folders on Dev Drive are in User PATH
[void](Ensure-UserPathEntry -Entry "${root}\Tools\bin" -DryRun:$DryRun)
[void](Ensure-UserPathEntry -Entry "${root}\Cache\cargo\bin" -DryRun:$DryRun)
[void](Ensure-UserPathEntry -Entry "${root}\Cache\go\bin" -DryRun:$DryRun)

Write-LogSuccess "Dev Drive (${root}\) setup and build cache redirection complete."
