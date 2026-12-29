<#
.SYNOPSIS
    Sets up WSL, a Linux distribution, a container engine or client, and container utilities.
#>
param([Parameter(Mandatory = $true)][PSCustomObject]$Context)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
. (Join-Path (Split-Path -Parent $PSScriptRoot) 'lib/Common.ps1')

$distro = [string]$Context.Config.distroName
$wslVersion = [int]$Context.Config.wslVersion
# Store WSL runs version 2 on this feature alone; version 1 needs the older one.
$wslFeature = 'VirtualMachinePlatform'
if ($wslVersion -eq 1) { $wslFeature = 'Microsoft-Windows-Subsystem-Linux' }
# An audit lists every item, which says nothing about the engine the user chose.
$selected = @()
if ($Context.Mode -ne 'audit') { $selected = @($Context.Items | ForEach-Object { $_.id }) }
$needsMirrored = (@($Context.LinuxItems) -contains 'chrome-link')
$state = @{ RestartNeeded = $false }

# wsl.exe writes UTF-16 unless told otherwise.
$env:WSL_UTF8 = '1'

function Test-WslFeature {
    # Unlike Get-WindowsOptionalFeature, this works without administrator rights. 1 means enabled.
    $feature = Get-CimInstance -ClassName Win32_OptionalFeature -Filter "Name='$wslFeature'" -ErrorAction SilentlyContinue
    return ($null -ne $feature -and $feature.InstallState -eq 1)
}

function Test-WslReady {
    if (-not (Test-WslPackageInstalled) -or -not (Test-WslFeature)) { return $false }
    return ((Invoke-Native -FilePath 'wsl.exe' -ArgumentList @('--version') -Quiet).ExitCode -eq 0)
}

function Test-DistroInstalled {
    return (@(Get-WslDistro | Where-Object { $_.Name -eq $distro }).Count -gt 0)
}

function Test-OtherWslVersion {
    # True when the distribution runs on the WSL version that was not chosen.
    return (@(Get-WslDistro | Where-Object { $_.Name -eq $distro -and $_.Version -ne $wslVersion }).Count -gt 0)
}

function Get-ConvertHint {
    # Converting takes a while and needs free disk space, so it is left to the user.
    return "$distro is installed, but not as WSL $wslVersion. To convert it, back it up and run: wsl --set-version $distro $wslVersion"
}

function Assert-WslAllowed {
    if (Test-WslPolicyBlocked) { throw 'A policy of your organisation does not allow WSL. Ask your administrator.' }
}

function Enable-Wsl {
    Assert-WslAllowed
    $feature = Get-WindowsOptionalFeature -Online -FeatureName $wslFeature
    if ($null -eq $feature) { throw "This edition of Windows does not offer the '$wslFeature' feature." }
    if ([string]$feature.State -eq 'EnablePending') {
        $state.RestartNeeded = $true
    } elseif ([string]$feature.State -ne 'Enabled') {
        $change = Enable-WindowsOptionalFeature -Online -FeatureName $wslFeature -All -NoRestart
        $state.RestartNeeded = [bool]$change.RestartNeeded
    }

    # Said before anything below can fail: the feature change alone already needs the restart.
    if ($state.RestartNeeded) { Set-RebootRequired -Context $Context -Reason 'to finish enabling WSL' }

    $package = Install-WinGetPackage -Context $Context -Id 'Microsoft.WSL'
    if ($package.Status -notin @('installed', 'updated', 'already-present')) { return $package }

    if ($state.RestartNeeded) {
        return (New-ItemResult 'installed' 'Restart Windows, then run this again to install the Linux distribution.')
    }
    if (-not (Test-WslPackageInstalled)) { throw 'The WSL package was installed but cannot be found. Restart Windows, then run this again.' }
}

function Install-Distro {
    Assert-WslAllowed
    if ($state.RestartNeeded) { return (New-ItemResult 'skipped' "Restart Windows, then run this again to install $distro.") }
    if (-not (Test-WslReady)) {
        if (-not $Context.IsAdmin) { return (New-ItemResult 'needs-admin' 'WSL is not enabled yet, and enabling it needs administrator rights.') }
        return (New-ItemResult 'failed' 'WSL is not ready, so the distribution cannot be installed.')
    }
    if (Test-WslDistroUnfinished -Name $distro) {
        return (New-ItemResult 'failed' "Windows is still installing $distro, or was interrupted. Wait a few minutes and run this again. If it stays like this, nothing in it can be used, and 'wsl --unregister $distro' clears it.")
    }
    # Set here and not when WSL is enabled, because WSL may have been on this PC already, with 1 as its default.
    # Some distributions refuse '--install --version'.
    [void](Invoke-Native -FilePath 'wsl.exe' -ArgumentList @('--set-default-version', "$wslVersion") -AllowedExitCodes 0)
    # Recorded first: a run that is stopped now may leave the distribution behind.
    $changes = Get-RunChange -Context $Context
    $changes.createdDistribution = $distro
    Save-RunChange -Context $Context
    $install = Invoke-Native -FilePath 'wsl.exe' -ArgumentList @('--install', '--distribution', $distro, '--no-launch')
    if ($install.ExitCode -ne 0) {
        if (-not (Test-DistroInstalled)) { $changes.createdDistribution = $null; Save-RunChange -Context $Context }
        throw "Could not install '$distro' (code $($install.ExitCode)). 'wsl --list --online' shows the available names. WSL 2 also needs virtualization enabled in the PC's firmware."
    }
    if (Test-OtherWslVersion) { return (New-ItemResult 'failed' (Get-ConvertHint)) }
    if ($Context.Config.toolsIn -eq 'wsl') {
        $copy = Copy-LinuxFile -Distro $distro
        try {
            $user = Initialize-LinuxSystem -Context $Context -Distro $distro -Copy $copy
        } finally { Remove-LinuxFile -Distro $distro -Path $copy }
        return (New-ItemResult 'installed' "Your Linux user is $user.")
    }
    return (New-ItemResult 'installed' "Run 'wsl --distribution $distro' once to create your Linux user.")
}

function Test-WslToolset {
    if ((Get-UserEnvVar -Name 'WINDEV_WSL_DISTRO') -ne $distro -or -not (Test-WslPackageInstalled) -or -not (Test-DistroInstalled)) { return $false }
    foreach ($tool in @('ansible', 'rsync')) {
        $probe = Invoke-Native -FilePath 'wsl.exe' -ArgumentList @('--distribution', $distro, '--exec', $tool, '--version') -Quiet
        if ($probe.ExitCode -ne 0) { return $false }
    }
    return $true
}

function Install-WslToolset {
    if ($state.RestartNeeded) { return (New-ItemResult 'skipped' 'Restart Windows, then run this again.') }
    if (-not (Test-WslPackageInstalled) -or -not (Test-DistroInstalled)) { return (New-ItemResult 'skipped' "$distro is not installed yet.") }
    $run = @('--distribution', $distro, '--user', 'root', '--exec')
    if ((Invoke-Native -FilePath 'wsl.exe' -ArgumentList ($run + @('apt-get', '--version')) -Quiet).ExitCode -eq 0) {
        [void](Invoke-Native -FilePath 'wsl.exe' -ArgumentList ($run + @('apt-get', 'update')) -AllowedExitCodes 0)
        $install = @('env', 'DEBIAN_FRONTEND=noninteractive', 'apt-get', 'install', '--yes', 'ansible', 'rsync', 'openssh-client')
    } elseif ((Invoke-Native -FilePath 'wsl.exe' -ArgumentList ($run + @('dnf', '--version')) -Quiet).ExitCode -eq 0) {
        $install = @('dnf', 'install', '--assumeyes', 'ansible', 'rsync', 'openssh-clients')
    } else {
        throw "$distro uses neither apt nor dnf. Install ansible and rsync in it yourself, then run this again."
    }
    [void](Invoke-Native -FilePath 'wsl.exe' -ArgumentList ($run + $install) -AllowedExitCodes 0)
    # Tells the shell profiles which distribution has the tools.
    [void](Set-UserEnvVar -Context $Context -Name 'WINDEV_WSL_DISTRO' -Value $distro)
}

function Get-WslConfigText {
    # DNS tunnelling, proxy detection and mirrored networking need Windows 11 22H2 and WSL 2.
    if ($wslVersion -ne 2 -or [Environment]::OSVersion.Version.Build -lt 22621) { return $null }
    # Mirrored networking has open reports of stalled Docker traffic and VPN trouble, so only the item that cannot
    # work without it turns it on.
    $networking = ''
    if ($needsMirrored) { $networking = "networkingMode=mirrored`n" }
    return "[wsl2]`n${networking}dnsTunneling=true`nautoProxy=true`n"
}

function Test-MirroredNetworking {
    param([string]$Path)
    return ((Read-TextFile -Path $Path) -match '(?im)^[ \t]*networkingMode[ \t]*=[ \t]*"?mirrored')
}

function Add-DockerPlugin {
    # The Docker CLI looks for 'docker compose' and 'docker buildx' here, not on PATH.
    param([string]$Name)
    $source = Get-CommandPath -Name $Name
    if (-not $source) { throw "$Name was installed but cannot be found. Open a new terminal and run this again." }
    $file = Get-Item -LiteralPath $source
    if ($file.LinkType -and $file.Target) { $source = [string]@($file.Target)[0] }
    $folder = Join-Path (Get-UserHome) '.docker/cli-plugins'
    [void](New-DirectoryIfMissing -Context $Context -Path $folder)
    $target = Join-Path $folder "$Name.exe"
    if (Test-Path -LiteralPath $target) {
        if ((Get-FileHash -LiteralPath $target).Hash -eq (Get-FileHash -LiteralPath $source).Hash) { return }
        [void](Backup-UserFile -Context $Context -Path $target)
    }
    Copy-Item -LiteralPath $source -Destination $target -Force
}

foreach ($item in $Context.Items) {
    switch ($item.id) {
        'wsl' {
            Invoke-CatalogItem -Context $Context -Item $item -Test { Test-WslReady } -Install { Enable-Wsl } -Update {
                Install-WinGetPackage -Context $Context -Id 'Microsoft.WSL' -Update
            }
        }
        'wsl-distro' {
            Invoke-CatalogItem -Context $Context -Item $item -Test {
                if ($Context.Mode -ne 'audit' -and (Test-OtherWslVersion)) { return (New-ItemResult 'skipped' (Get-ConvertHint)) }
                Test-DistroInstalled
            } -Install { Install-Distro } -Update {
                New-ItemResult 'already-present' "Update packages inside $distro with its own package manager."
            }
        }
        'wsl-config' {
            $wslConfigPath = Join-Path (Get-UserHome) '.wslconfig'
            Invoke-CatalogItem -Context $Context -Item $item -Test {
                if (Test-Path -LiteralPath $wslConfigPath) {
                    if ($needsMirrored -and -not (Test-MirroredNetworking -Path $wslConfigPath)) {
                        return (New-ItemResult 'skipped' "Your $wslConfigPath was left alone. For the Chrome link, add networkingMode=mirrored under [wsl2] and run: wsl --shutdown")
                    }
                    return $true
                }
                if ($null -eq (Get-WslConfigText)) { return (New-ItemResult 'skipped' 'The WSL defaults suit this Windows build and WSL version.') }
                return $false
            } -Install {
                [void](Write-TextFileIfChanged -Context $Context -Path $wslConfigPath -Content (Get-WslConfigText))
                if (@(Get-WslDistro).Count -gt 0) { Write-LogInfo 'If Linux is running, save your work in it and run: wsl --shutdown. The new settings apply after that.' }
            }
        }
        'wsl-toolset' {
            Invoke-CatalogItem -Context $Context -Item $item -Test { Test-WslToolset } -Install { Install-WslToolset } -Update { Install-WslToolset }
        }
        { $_ -in @('docker-compose', 'docker-buildx') } {
            $plugin = $item.id
            Invoke-CatalogItem -Context $Context -Item $item -Test {
                foreach ($engine in @('docker-desktop', 'rancher-desktop', 'podman')) {
                    if ($selected -contains $engine) { return (New-ItemResult 'skipped' "Not needed with $engine.") }
                }
                if (-not (Test-CommandExists -Name 'docker')) { return $false }
                (Invoke-Native -FilePath 'docker' -ArgumentList @(($plugin -replace '^docker-', ''), 'version') -Quiet).ExitCode -eq 0
            } -Install {
                $result = Install-WinGetPackage -Context $Context -Id $item.install.id
                if ($result.Status -in @('installed', 'already-present')) { Add-DockerPlugin -Name $plugin }
                return $result
            } -Update {
                $result = Install-WinGetPackage -Context $Context -Id $item.install.id -Update
                if ($result.Status -eq 'updated') { Add-DockerPlugin -Name $plugin }
                return $result
            }
        }
        default { Invoke-CatalogItem -Context $Context -Item $item }
    }
}
