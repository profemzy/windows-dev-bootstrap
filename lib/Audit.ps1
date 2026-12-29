# The read-only report behind -Mode audit. Loaded by Common.ps1.

function Get-WslInfo {
    <#
    .SYNOPSIS
        { available; virtualization; policyBlocked; defaultUser; passwordSet; systemd; distros }, starting wsl.exe only when the
        real one is installed.
    .DESCRIPTION
        defaultUser, passwordSet and systemd are about the distribution in the config. They stay $null unless it is
        running, or its tools are wanted, because asking starts it.
    #>
    param([Parameter(Mandatory = $true)][PSCustomObject]$Config)
    $info = [ordered]@{ available = $false; virtualization = $null; policyBlocked = $null; defaultUser = $null; passwordSet = $null; systemd = $null; distros = @() }
    if (-not (Test-IsWindows)) { return $info }
    $info.virtualization = Test-VirtualizationEnabled
    $info.policyBlocked = Test-WslPolicyBlocked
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
            [ordered]@{ name = $distro.Name; state = $state; version = $distro.Version; isDefault = $distro.IsDefault; isUbuntu = $distro.IsUbuntu }
        })
    $chosen = @($info.distros | Where-Object { $_.name -eq $Config.distroName })
    if ($package -and $info.policyBlocked -ne $true -and $chosen.Count -gt 0 -and ($chosen[0].state -eq 'Running' -or $Config.toolsIn -eq 'wsl')) {
        $fact = Get-WslDistroFact -Distro $chosen[0].name
        $info.defaultUser = $fact.DefaultUser
        $info.passwordSet = $fact.PasswordSet
        $info.systemd = $fact.Systemd
    }
    return $info
}

function Test-VirtualizationEnabled {
    <#
    .SYNOPSIS
        Whether this PC can run virtual machines now. $null when Windows does not say.
    .DESCRIPTION
        Once a hypervisor runs, Windows no longer reports what the firmware offers. On ARM64 it never does.
    #>
    try {
        if ((Get-CimInstance -ClassName Win32_ComputerSystem -Property HypervisorPresent -ErrorAction Stop).HypervisorPresent) { return $true }
        if ((Get-SystemArchitecture) -eq 'arm64') { return $null }
        $firmware = @(Get-CimInstance -ClassName Win32_Processor -Property VirtualizationFirmwareEnabled -ErrorAction Stop)[0].VirtualizationFirmwareEnabled
        if ($null -eq $firmware) { return $null }
        return [bool]$firmware
    } catch {
        return $null
    }
}

function Get-SystemReport {
    <# .SYNOPSIS The 'system' part of the audit document. A probe that fails gives $null. #>
    param([Parameter(Mandatory = $true)][PSCustomObject]$Config)
    $probe = {
        param([scriptblock]$Block)
        try { & $Block } catch { $null }
    }
    $currentVersion = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'
    $osName = & $probe { if (Test-IsWindows) { (Get-CimInstance -ClassName Win32_OperatingSystem -Property Caption -ErrorAction Stop).Caption.Trim() } }
    if (-not $osName) { $osName = [string](Get-RegistryValue -Path $currentVersion -Name 'ProductName') }
    if (-not $osName) { $osName = [Environment]::OSVersion.Platform.ToString() }
    $memory = & $probe { if (Test-IsWindows) { [math]::Round((Get-CimInstance -ClassName Win32_ComputerSystem -Property TotalPhysicalMemory -ErrorAction Stop).TotalPhysicalMemory / 1GB, 1) } }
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
        memoryGb          = $memory
        hostname          = [Environment]::MachineName
        username          = [Environment]::UserName
        isAdmin           = Test-IsAdmin
        elevatedAsOtherUser = & $probe { Test-ElevatedAsOtherUser }
        powershellVersion = $PSVersionTable.PSVersion.ToString()
        wingetVersion     = $(if ($null -ne $winget) { $winget.ToString() } else { $null })
        wingetFound       = (Test-CommandExists -Name 'winget')
        developerMode     = & $asFlag 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\AppModelUnlock' 'AllowDevelopmentWithoutDevLicense'
        longPaths         = & $asFlag 'HKLM:\SYSTEM\CurrentControlSet\Control\FileSystem' 'LongPathsEnabled'
        sshAgentRunning   = $sshAgent
        rebootPending     = Test-RebootPending
        drives            = @(Get-FixedDriveInfo)
        wsl               = Get-WslInfo -Config $Config
    }
}

function Get-ItemReport {
    <#
    .SYNOPSIS
        The state of every item that this mode offers, once for each side it lives on. On Windows by running each
        component script in audit mode. An item its script did not report, for example because the script failed,
        falls back to the catalog check.
    #>
    param(
        [Parameter(Mandatory = $true)][PSCustomObject]$Catalog,
        [Parameter(Mandatory = $true)][PSCustomObject]$Context
    )
    $toolsIn = [string]$Context.Config.toolsIn
    $onWindows = @($Catalog.items | Where-Object { @(Get-ItemSide -Item $_ -ToolsIn $toolsIn) -contains 'windows' })
    $inLinux = @($Catalog.items | Where-Object { @(Get-ItemSide -Item $_ -ToolsIn $toolsIn) -contains 'wsl' })
    foreach ($component in $Catalog.components) {
        $Context.Component = $component
        $Context.Items = @($onWindows | Where-Object { $_.component -eq $component.id })
        if ($Context.Items.Count -eq 0) { continue }
        try {
            & (Join-Path $Context.RepoRoot $component.script) -Context $Context 3>$null 6>$null | Out-Null
        } catch {
            [Console]::Error.WriteLine("audit: $($component.script): $($_.Exception.Message)")
        }
    }
    $reported = @{}
    foreach ($entry in (Get-RunState -Context $Context).Results) { $reported[$entry.id] = $entry }
    foreach ($item in $onWindows) {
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
            $reported[$item.id] = [PSCustomObject][ordered]@{ id = $item.id; side = 'windows'; status = $status; version = $version; path = $path }
        }
        $reported[$item.id]
    }
    Get-LinuxItemReport -Context $Context -Items $inLinux
}

function Write-AuditText {
    # The human-readable form of the audit.
    param([Parameter(Mandatory = $true)]$Report, [Parameter(Mandatory = $true)][PSCustomObject]$Catalog)
    $system = $Report.system
    Write-Host "$($system.osName) $($system.osVersion) (build $($system.build), $($system.architecture)), PowerShell $($system.powershellVersion)"
    Write-Host "Administrator: $($system.isAdmin)   WinGet: $(if ($system.wingetVersion) { $system.wingetVersion } elseif ($system.wingetFound) { 'found, but it did not start' } else { 'not available' })   Restart pending: $($system.rebootPending)"
    if ($system.elevatedAsOtherUser) { Write-Host 'Elevated with another account: items that belong to your own account are shown as unknown.' -ForegroundColor Yellow }
    foreach ($drive in $system.drives) {
        $kind = ''
        if ($drive.isDevDrive) { $kind = ', Dev Drive' }
        Write-Host "Drive $($drive.letter): $($drive.fileSystem)$kind, $($drive.freeGb) GB free of $($drive.sizeGb) GB"
    }
    foreach ($component in $Catalog.components) {
        Write-Host ''
        Write-Host $component.name -ForegroundColor White
        foreach ($item in @($Catalog.items | Where-Object { $_.component -eq $component.id })) {
            foreach ($entry in @($Report.items | Where-Object { $_.id -eq $item.id })) {
                $where = ''
                if ($entry.side -eq 'wsl') { $where = ' (Linux)' }
                Write-Host ('  {0,-10} {1,-28} {2}' -f $entry.status, ($item.id + $where), $entry.version)
            }
        }
    }
}
