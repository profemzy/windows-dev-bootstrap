# The read-only report behind -Mode audit. Loaded by Common.ps1.

function Get-WslInfo {
    <# .SYNOPSIS { available; distros }, starting wsl.exe only when the real one is installed. #>
    $info = [ordered]@{ available = $false; distros = @() }
    if (-not (Test-IsWindows)) { return $info }
    $package = Test-WslPackageInstalled
    # LxssManager is the older WSL that is part of Windows.
    $info.available = ($package -or $null -ne (Get-Service -Name 'LxssManager' -ErrorAction SilentlyContinue))
    $distros = @(Get-WslDistro)
    if ($distros.Count -eq 0) { return $info }

    $running = $null
    if ($package) {
        $env:WSL_UTF8 = '1'
        try {
            $list = Invoke-Native -FilePath 'wsl.exe' -ArgumentList @('--list', '--running', '--quiet') -Quiet
            $running = @()
            if ($list.ExitCode -eq 0) { $running = @($list.Output -split '\n' | ForEach-Object { $_.Trim() }) }
        } catch {
            $running = $null
        }
    }
    $info.distros = @(foreach ($distro in $distros) {
            $state = $null
            if ($null -ne $running) { $state = 'Stopped'; if ($running -contains $distro.Name) { $state = 'Running' } }
            [ordered]@{ name = $distro.Name; state = $state; version = $distro.Version; isDefault = $distro.IsDefault }
        })
    return $info
}

function Get-SystemReport {
    <# .SYNOPSIS The 'system' part of the audit document. A probe that fails gives $null. #>
    $probe = {
        param([scriptblock]$Block)
        try { & $Block } catch { $null }
    }
    $currentVersion = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'
    $osName = & $probe { if (Test-IsWindows) { (Get-CimInstance -ClassName Win32_OperatingSystem -Property Caption -ErrorAction Stop).Caption.Trim() } }
    if (-not $osName) { $osName = [string](Get-RegistryValue -Path $currentVersion -Name 'ProductName') }
    if (-not $osName) { $osName = [Environment]::OSVersion.Platform.ToString() }
    $winget = Get-WinGetVersion
    $sshAgent = & $probe { if (Test-IsWindows) { @(Get-Service -Name 'ssh-agent' -ErrorAction SilentlyContinue | Where-Object { $_.Status -eq 'Running' }).Count -gt 0 } }
    $asFlag = {
        param($Path, $Name)
        if (Test-IsWindows) { (Get-RegistryValue -Path $Path -Name $Name) -eq 1 } else { $null }
    }
    return [ordered]@{
        osName            = $osName
        osVersion         = [string](Get-RegistryValue -Path $currentVersion -Name 'DisplayVersion')
        build             = [Environment]::OSVersion.Version.Build
        architecture      = Get-SystemArchitecture
        hostname          = [Environment]::MachineName
        username          = [Environment]::UserName
        isAdmin           = Test-IsAdmin
        elevatedAsOtherUser = & $probe { Test-ElevatedAsOtherUser }
        powershellVersion = $PSVersionTable.PSVersion.ToString()
        wingetVersion     = $(if ($null -ne $winget) { $winget.ToString() } else { $null })
        developerMode     = & $asFlag 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\AppModelUnlock' 'AllowDevelopmentWithoutDevLicense'
        longPaths         = & $asFlag 'HKLM:\SYSTEM\CurrentControlSet\Control\FileSystem' 'LongPathsEnabled'
        sshAgentRunning   = $sshAgent
        rebootPending     = Test-RebootPending
        drives            = @(Get-FixedDriveInfo)
        wsl               = Get-WslInfo
    }
}

function Get-ItemReport {
    <#
    .SYNOPSIS
        The state of every catalog item, by running each component script in audit mode. An item its script did
        not report, for example because the script failed, falls back to the catalog check.
    #>
    param(
        [Parameter(Mandatory = $true)][PSCustomObject]$Catalog,
        [Parameter(Mandatory = $true)][PSCustomObject]$Context
    )
    foreach ($component in $Catalog.components) {
        $Context.Component = $component
        $Context.Items = @($Catalog.items | Where-Object { $_.component -eq $component.id })
        if ($Context.Items.Count -eq 0) { continue }
        try {
            & (Join-Path $Context.RepoRoot $component.script) -Context $Context 3>$null 6>$null | Out-Null
        } catch {
            [Console]::Error.WriteLine("audit: $($component.script): $($_.Exception.Message)")
        }
    }
    $reported = @{}
    foreach ($entry in (Get-RunState -Context $Context).Results) { $reported[$entry.id] = $entry }
    foreach ($item in $Catalog.items) {
        if (-not $reported.ContainsKey($item.id)) {
            $status = 'unknown'; $version = $null; $path = $null
            try {
                if ((Test-OtherUserContext -Context $Context) -and -not $item.requiresAdmin) { throw 'it belongs to another account' }
                $seen = Get-ItemPresence -Context $Context -Item $item
                $version = $seen.Version; $path = $seen.Path
                if ($seen.Present -eq $true) { $status = 'installed' }
                if ($seen.Present -eq $false) { $status = 'missing' }
            } catch {
                [Console]::Error.WriteLine("audit: $($item.id): $($_.Exception.Message)")
            }
            $reported[$item.id] = [PSCustomObject][ordered]@{ id = $item.id; status = $status; version = $version; path = $path }
        }
        $reported[$item.id]
    }
}

function Write-AuditText {
    # The human-readable form of the audit.
    param([Parameter(Mandatory = $true)]$Report, [Parameter(Mandatory = $true)][PSCustomObject]$Catalog)
    $system = $Report.system
    Write-Host "$($system.osName) $($system.osVersion) (build $($system.build), $($system.architecture)), PowerShell $($system.powershellVersion)"
    Write-Host "Administrator: $($system.isAdmin)   WinGet: $(if ($system.wingetVersion) { $system.wingetVersion } else { 'not available' })   Restart pending: $($system.rebootPending)"
    if ($system.elevatedAsOtherUser) { Write-Host 'Elevated with another account: items that belong to your own account are shown as unknown.' -ForegroundColor Yellow }
    foreach ($drive in $system.drives) {
        $kind = ''
        if ($drive.isDevDrive) { $kind = ', Dev Drive' }
        Write-Host "Drive $($drive.letter): $($drive.fileSystem)$kind, $($drive.freeGb) GB free of $($drive.sizeGb) GB"
    }
    $byId = @{}
    foreach ($entry in $Report.items) { $byId[$entry.id] = $entry }
    foreach ($component in $Catalog.components) {
        Write-Host ''
        Write-Host $component.name -ForegroundColor White
        foreach ($item in @($Catalog.items | Where-Object { $_.component -eq $component.id })) {
            $entry = $byId[$item.id]
            Write-Host ('  {0,-10} {1,-28} {2}' -f $entry.status, $item.id, $entry.version)
        }
    }
}
