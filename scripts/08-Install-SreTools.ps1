<#
.SYNOPSIS
    Install 100% native Windows SRE, Process, and Network Diagnostics tools.

.DESCRIPTION
    Provides native Windows SRE parity without WSL:
      - Microsoft Sysinternals Suite (procmon, procexp, handle, tcpview, psping -> replaces strace & lsof)
      - Wireshark + tshark CLI (replaces tcpdump)
      - Nmap + Ncat (replaces nmap & nc)
      - Trippy (native Rust TUI traceroute/ping replacing mtr)
      - WireGuard for Windows
      - doggo (native Windows DNS CLI from mr-karan/doggo replacing dig)
    Notes:
      - iperf3 portable Windows binaries can optionally be dropped into D:\Tools\bin.
      - Ansible and rsync run via minimal WSL 2 Ubuntu-26.04 helpers (11-Setup-DockerCli-WSL.ps1).
      - Windows Terminal native splits replace tmux (Alt+Shift+D, Alt+Shift+-, Alt+Shift++).
#>

[CmdletBinding()]
param(
    [string]$DevDrive = 'D',
    [switch]$DryRun,
    [switch]$NonInteractive
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$RepoRoot = Split-Path -Parent $PSScriptRoot
. (Join-Path $RepoRoot 'lib\Common.ps1')

$letter    = Normalize-DriveLetter -Drive $DevDrive
$driveRoot = "${letter}:\"
if (Test-Path -LiteralPath $driveRoot) {
    $toolsBin = "${letter}:\Tools\bin"
} else {
    $toolsBin = Join-Path $env:LOCALAPPDATA 'Programs\WinDevBootstrap\bin'
    Write-LogWarn "Dev Drive $driveRoot not found; placing standalone SRE binaries in $toolsBin instead."
}
[void](New-DirectorySafe -Path $toolsBin -DryRun:$DryRun)
[void](Ensure-UserPathEntry -Entry $toolsBin -DryRun:$DryRun)

# 1. Native Windows SRE packages via WinGet
$srePackages = @(
    @{ Id = 'Microsoft.Sysinternals.Suite';  Name = 'Microsoft Sysinternals Suite (procmon, procexp, handle, tcpview, psping)'; Check = 'procmon' },
    @{ Id = 'WiresharkFoundation.Wireshark'; Name = 'Wireshark & tshark (replaces tcpdump)';                                     Check = 'tshark' },
    @{ Id = 'Insecure.Nmap';                 Name = 'Nmap & Ncat (replaces nmap & nc)';                                          Check = 'nmap' },
    @{ Id = 'FujiApple.Trippy';              Name = 'Trippy (native Rust TUI replacing mtr)';                                    Check = 'trip' },
    @{ Id = 'WireGuard.WireGuard';           Name = 'WireGuard for Windows';                                                     Check = 'wireguard' }
)

$warnings = @()
foreach ($pkg in $srePackages) {
    $ok = Install-WinGetPackage -Id $pkg.Id -DisplayName $pkg.Name -CommandCheck $pkg.Check -DryRun:$DryRun
    if (-not $ok) {
        $warnings += $pkg.Name
    }
}

# Ensure Wireshark & Nmap directories are on User PATH when installed
foreach ($dir in @('C:\Program Files\Wireshark', 'C:\Program Files (x86)\Nmap')) {
    if (Test-Path -LiteralPath $dir) {
        [void](Ensure-UserPathEntry -Entry $dir -DryRun:$DryRun)
    }
}

# 2. Native Windows doggo DNS CLI (replaces dig) from GitHub releases -> D:\Tools\bin\doggo.exe
$doggoExe = Join-Path $toolsBin 'doggo.exe'
if ((Test-CommandExists 'doggo') -or (Test-Path -LiteralPath $doggoExe)) {
    Write-LogSuccess "doggo (native DNS CLI) is already installed."
} elseif ($DryRun) {
    Write-LogDryRun "Would download latest native Windows doggo from GitHub (mr-karan/doggo) into $doggoExe"
} else {
    $tempDir = Join-Path $env:TEMP ("ghbin-doggo-" + [guid]::NewGuid().ToString('N'))
    try {
        New-Item -ItemType Directory -Path $tempDir -Force | Out-Null
        $headers = @{ 'User-Agent' = 'windows-dev-bootstrap' }
        $release = Invoke-RestMethod -Uri 'https://api.github.com/repos/mr-karan/doggo/releases/latest' -Headers $headers
        $asset   = $release.assets | Where-Object { $_.name -match 'doggo[_-].*[Ww]indows[_-]x86_64\.zip$' } | Select-Object -First 1
        if ($null -eq $asset) {
            throw "No Windows x86_64 zip asset found for mr-karan/doggo $($release.tag_name)"
        }

        $zipPath = Join-Path $tempDir $asset.name
        Write-LogInfo "Downloading doggo ($($release.tag_name))..."
        Invoke-WebRequest -Uri $asset.browser_download_url -OutFile $zipPath -UseBasicParsing
        Expand-Archive -Path $zipPath -DestinationPath $tempDir -Force

        $found = Get-ChildItem -Path $tempDir -Filter 'doggo.exe' -Recurse | Select-Object -First 1
        if ($null -eq $found) {
            throw "doggo.exe not found inside $($asset.name)"
        }
        Copy-Item -LiteralPath $found.FullName -Destination $doggoExe -Force
        Write-LogSuccess "Installed native Windows doggo ($($release.tag_name)) to $doggoExe"
    } catch {
        Write-LogWarn "Failed to install doggo automatically: $($_.Exception.Message)"
        $warnings += 'doggo'
    } finally {
        if (Test-Path -LiteralPath $tempDir) {
            Remove-Item -LiteralPath $tempDir -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}

Write-LogInfo "Optional bandwidth testing (iperf3): download Windows portable zip from https://github.com/ar51an/iperf3-win-builds/releases into $toolsBin."
Write-LogInfo "Note: Wireshark/Nmap packet capture uses Npcap; approve the Npcap driver prompt on first install if needed."

if ($warnings.Count -gt 0) {
    Write-LogWarn "Some SRE tools reported warnings: $($warnings -join ', ')"
} else {
    Write-LogSuccess "All native Windows SRE & network diagnostics tools installed."
}
