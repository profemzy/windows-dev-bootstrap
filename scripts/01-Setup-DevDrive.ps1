<#
.SYNOPSIS
    Prepares the workspace: Dev Drive trust, project and tool folders, and package cache locations.

.DESCRIPTION
    Install-All.ps1 calls this with -Context. It never formats or partitions anything.

    Creating a Dev Drive is a separate, manual command, for a disk that has unallocated space:

        .\scripts\01-Setup-DevDrive.ps1 -InitializeDisk 1 -DriveLetter D [-PartitionSizeGB 200] [-DryRun]

    It only ever uses unallocated space, never touches existing partitions, refuses system disks, and asks you
    to type the disk's serial number or name. Windows Settings can do the same: System > Storage > Advanced
    storage settings > Disks & volumes > Create a Dev Drive.
#>
[CmdletBinding(DefaultParameterSetName = 'Engine')]
param(
    [Parameter(Mandatory = $true, ParameterSetName = 'Engine')][PSCustomObject]$Context,
    [Parameter(Mandatory = $true, ParameterSetName = 'CreateDevDrive')][ValidateRange(0, 255)][int]$InitializeDisk,
    [Parameter(Mandatory = $true, ParameterSetName = 'CreateDevDrive')][string]$DriveLetter,
    [Parameter(ParameterSetName = 'CreateDevDrive')][int]$PartitionSizeGB = 0,
    [Parameter(ParameterSetName = 'CreateDevDrive')][switch]$DryRun
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
. (Join-Path (Split-Path -Parent $PSScriptRoot) 'lib/Common.ps1')

function New-DevDrive {
    param([int]$DiskNumber, [string]$Letter, [int]$SizeGB, [bool]$Preview)

    if ($global:WinDevState.EngineActive -or (Test-GuiMode)) { throw 'A Dev Drive can only be created by running this script directly.' }
    if (-not (Test-IsAdmin)) { throw 'Creating a Dev Drive needs an administrator terminal.' }
    if ([Environment]::OSVersion.Version.Build -lt 22621) { throw 'Dev Drive needs Windows 11 22H2 or later.' }
    $Letter = ConvertTo-DriveLetter -Drive $Letter
    if (Test-Path -LiteralPath "${Letter}:\") { throw "Drive ${Letter}: is already in use." }
    if ($SizeGB -ne 0 -and $SizeGB -lt 50) { throw 'A Dev Drive must be at least 50 GB.' }

    $disk = Get-Disk -Number $DiskNumber
    if ($disk.IsBoot -or $disk.IsSystem) { throw "Disk $DiskNumber holds Windows. Use Windows Settings to shrink it and create a Dev Drive there." }
    if ($disk.IsOffline -or $disk.IsReadOnly) { throw "Disk $DiskNumber is offline or read-only." }
    if ($disk.BusType -eq 'USB') { throw "Disk $DiskNumber is a USB disk, which cannot hold a Dev Drive." }
    $free = $disk.LargestFreeExtent
    if ($disk.PartitionStyle -eq 'RAW') { $free = $disk.Size }
    $wanted = $free
    if ($SizeGB -gt 0) { $wanted = $SizeGB * 1GB }
    if ($free -lt 50GB -or $wanted -gt $free) {
        throw ('Disk {0} has {1:n0} GB of contiguous unallocated space, which is not enough.' -f $DiskNumber, ($free / 1GB))
    }

    Write-LogWarn ('Disk {0}: {1}, {2:n0} GB, {3}, {4} existing partitions' -f $disk.Number, $disk.FriendlyName, ($disk.Size / 1GB), $disk.PartitionStyle, $disk.NumberOfPartitions)
    Write-LogWarn ('A new {0:n0} GB Dev Drive {1}: will be created in its unallocated space.' -f ($wanted / 1GB), $Letter)
    if ($disk.PartitionStyle -eq 'RAW') { Write-LogWarn 'The disk has no partition table that Windows recognises. One will be written, which makes any data on it, for example from Linux, unreadable.' }
    if ($Preview) {
        Write-LogDryRun 'Nothing was changed.'
        return
    }

    $phrase = ([string]$disk.SerialNumber).Trim()
    if (-not $phrase) { $phrase = ([string]$disk.FriendlyName).Trim() }
    if (-not $phrase) { throw 'This disk reports neither a serial number nor a name, so it cannot be confirmed. Use Windows Settings instead.' }
    Write-Host "Type $phrase to continue: " -NoNewline
    $typed = Read-StdinLine
    if ($null -eq $typed -or $typed.Trim() -cne $phrase) { throw 'Not confirmed. Nothing was changed.' }

    if ($disk.PartitionStyle -eq 'RAW') { Initialize-Disk -Number $DiskNumber -PartitionStyle GPT }
    if ($SizeGB -gt 0) {
        $partition = New-Partition -DiskNumber $DiskNumber -Size ($SizeGB * 1GB) -DriveLetter $Letter
    } else {
        $partition = New-Partition -DiskNumber $DiskNumber -UseMaximumSize -DriveLetter $Letter
    }
    [void](Format-Volume -Partition $partition -DevDrive -NewFileSystemLabel 'DevDrive' -Confirm:$false)
    Write-LogSuccess "Created Dev Drive ${Letter}:. Next: .\Install-All.ps1 -DevDrive $Letter"
}

if ($PSCmdlet.ParameterSetName -eq 'CreateDevDrive') {
    New-DevDrive -DiskNumber $InitializeDisk -Letter $DriveLetter -SizeGB $PartitionSizeGB -Preview ([bool]$DryRun)
    return
}

function Test-ConfigSetting {
    # True when a tool's own config file already chooses a cache location. An environment variable would override it.
    param([string]$Path, [string]$Pattern)
    $text = Read-TextFile -Path $Path
    return ($null -ne $text -and $text -match $Pattern)
}

function Get-CachePlan {
    <#
    .SYNOPSIS
        The cache variables still to be set. Leaves out whatever the user has already chosen, and tools that
        keep installed programs (not just a cache) in a default folder that already exists: moving the variable
        would strand them.
    #>
    $cache = $Context.DevDriveRoot + 'Cache\'
    $profileDir = Get-UserHome
    $entries = @(
        @{ Name = 'NPM_CONFIG_CACHE'; Folder = 'npm'; Config = (Join-Path $profileDir '.npmrc'); Pattern = '(?m)^\s*cache\s*=' }
        @{ Name = 'PIP_CACHE_DIR'; Folder = 'pip'; Config = "$($env:APPDATA)\pip\pip.ini"; Pattern = '(?m)^\s*cache-dir\s*=' }
        @{ Name = 'UV_CACHE_DIR'; Folder = 'uv' }
        @{ Name = 'BUN_INSTALL_CACHE_DIR'; Folder = 'bun' }
        @{ Name = 'NUGET_PACKAGES'; Folder = 'nuget' }
        @{ Name = 'GOCACHE'; Folder = 'go-build' }
        @{ Name = 'MISE_CACHE_DIR'; Folder = 'mise\cache' }
        @{ Name = 'GOPATH'; Folder = 'go'; Existing = (Join-Path $profileDir 'go') }
        @{ Name = 'CARGO_HOME'; Folder = 'cargo'; Existing = (Join-Path $profileDir '.cargo') }
        @{ Name = 'RUSTUP_HOME'; Folder = 'rustup'; Existing = (Join-Path $profileDir '.rustup') }
        @{ Name = 'MISE_DATA_DIR'; Folder = 'mise\data'; Existing = (Join-Path (Get-LocalAppData) 'mise') }
    )
    foreach ($entry in $entries) {
        $name = $entry.Name
        if ((Get-EnvRegistryEntry -Name $name) -or (Get-EnvRegistryEntry -Name $name -Target Machine)) { continue }
        if ($entry.ContainsKey('Config') -and (Test-ConfigSetting -Path $entry.Config -Pattern $entry.Pattern)) { continue }
        if ($entry.ContainsKey('Existing') -and (Test-Path -LiteralPath $entry.Existing)) { continue }
        [PSCustomObject]@{ Name = $name; Path = $cache + $entry.Folder }
    }
}

foreach ($item in $Context.Items) {
    switch ($item.id) {
        'dev-drive-trust' {
            Invoke-CatalogItem -Context $Context -Item $item -Test {
                if (-not $Context.DevDriveRoot) { return (New-ItemResult -Status skipped -Message 'This PC has no Dev Drive selected.') }
                $drive = Get-DevDriveInfo -DriveLetter $Context.DevDriveRoot
                if ($drive.IsDevDrive -eq $false) { return (New-ItemResult -Status skipped -Message "$($Context.DevDriveRoot) is an ordinary drive, not a Dev Drive.") }
                if ($null -eq $drive.IsDevDrive) { return (New-ItemResult -Status skipped -Message "Windows could not say whether $($Context.DevDriveRoot) is a Dev Drive.") }
                return $drive.IsTrusted
            } -Install {
                $volume = $Context.DevDriveRoot.TrimEnd('\')
                [void](Invoke-Native -FilePath 'fsutil.exe' -ArgumentList @('devdrv', 'trust', $volume) -AllowedExitCodes 0)
                # A volume in use only picks this up when it is next mounted.
                if (-not (Get-DevDriveInfo -DriveLetter $volume).IsTrusted) { Set-RebootRequired -Context $Context -Reason 'to apply the Dev Drive trust setting' }
            }
        }
        'workspace-dirs' {
            Invoke-CatalogItem -Context $Context -Item $item -Test {
                (Test-Path -LiteralPath $Context.ProjectsDir) -and (Test-Path -LiteralPath $Context.ToolsBin)
            } -Install {
                [void](New-DirectoryIfMissing -Context $Context -Path $Context.ProjectsDir)
                [void](New-DirectoryIfMissing -Context $Context -Path $Context.ToolsBin)
                [void](Add-UserPathEntry -Context $Context -Entry $Context.ToolsBin)
            }
        }
        'package-caches' {
            Invoke-CatalogItem -Context $Context -Item $item -Test {
                if (-not $Context.DevDriveRoot) { return (New-ItemResult -Status skipped -Message 'No Dev Drive or workspace drive is selected, so caches stay where they are.') }
                return (@(Get-CachePlan).Count -eq 0)
            } -Install {
                foreach ($entry in @(Get-CachePlan)) {
                    [void](New-DirectoryIfMissing -Context $Context -Path $entry.Path)
                    [void](Set-UserEnvVar -Context $Context -Name $entry.Name -Value $entry.Path)
                    if ($entry.Name -in @('CARGO_HOME', 'GOPATH')) { [void](Add-UserPathEntry -Context $Context -Entry ($entry.Path + '\bin')) }
                }
            }
        }
        default { Invoke-CatalogItem -Context $Context -Item $item }
    }
}
