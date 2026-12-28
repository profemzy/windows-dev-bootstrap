<#
.SYNOPSIS
    Install 100% native Windows DevOps, Kubernetes, GitOps, Cloud, and Security CLIs.

.DESCRIPTION
    Installs via WinGet:
      kubectl, helm, k9s, kustomize, argocd, flux, terraform, aws, gcloud, az,
      age, sops, trivy, httpie, lazydocker, and neovim.
    Installs native Windows amd64 binaries from official GitHub releases into D:\Tools\bin:
      kubectx, kubens, stern, and kubeseal.
    Note: Native Windows SRE diagnostics are installed by 08-Install-SreTools.ps1.
    Docker CLI (remote contexts) and WSL 2 Ubuntu-26.04 (for Bash, ansible, rsync) are configured by 11-Setup-DockerCli-WSL.ps1.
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

$letter   = Normalize-DriveLetter -Drive $DevDrive
$driveRoot = "${letter}:\"
if (Test-Path -LiteralPath $driveRoot) {
    $toolsBin = "${letter}:\Tools\bin"
} else {
    $toolsBin = Join-Path $env:LOCALAPPDATA 'Programs\WinDevBootstrap\bin'
    Write-LogWarn "Dev Drive $driveRoot not found; placing standalone DevOps binaries in $toolsBin instead."
}
[void](New-DirectorySafe -Path $toolsBin -DryRun:$DryRun)
[void](Ensure-UserPathEntry -Entry $toolsBin -DryRun:$DryRun)

$tools = @(
    @{ Id = 'Kubernetes.kubectl';       Name = 'kubectl';          Check = 'kubectl' },
    @{ Id = 'Helm.Helm';                Name = 'Helm';             Check = 'helm' },
    @{ Id = 'Derailed.k9s';             Name = 'k9s';              Check = 'k9s' },
    @{ Id = 'Kubernetes.kustomize';     Name = 'kustomize';        Check = 'kustomize' },
    @{ Id = 'argoproj.argocd';          Name = 'Argo CD CLI';      Check = 'argocd' },
    @{ Id = 'FluxCD.Flux';              Name = 'Flux CLI';         Check = 'flux' },
    @{ Id = 'Hashicorp.Terraform';      Name = 'Terraform';        Check = 'terraform' },
    @{ Id = 'Amazon.AWSCLI';            Name = 'AWS CLI v2';       Check = 'aws' },
    @{ Id = 'Google.CloudSDK';          Name = 'Google Cloud CLI'; Check = 'gcloud' },
    @{ Id = 'Microsoft.AzureCLI';       Name = 'Azure CLI';        Check = 'az' },
    @{ Id = 'FiloSottile.age';          Name = 'age encryption';   Check = 'age' },
    @{ Id = 'SecretsOPerationS.SOPS';   Name = 'SOPS';             Check = 'sops' },
    @{ Id = 'AquaSecurity.Trivy';       Name = 'Trivy scanner';    Check = 'trivy' },
    @{ Id = 'HTTPie.CLI';               Name = 'HTTPie CLI';       Check = 'http' },
    @{ Id = 'JesseDuffield.Lazydocker'; Name = 'Lazydocker';       Check = 'lazydocker' },
    @{ Id = 'Neovim.Neovim';            Name = 'Neovim';           Check = 'nvim' }
)

$warnings = @()
foreach ($tool in $tools) {
    $ok = Install-WinGetPackage -Id $tool.Id -DisplayName $tool.Name -CommandCheck $tool.Check -DryRun:$DryRun
    if (-not $ok) {
        $warnings += $tool.Name
    }
}

function Install-GitHubWindowsBinary {
    param(
        [Parameter(Mandatory = $true)][string]$Repo,
        [Parameter(Mandatory = $true)][string]$BinaryName,
        [Parameter(Mandatory = $true)][string]$AssetPattern,
        [Parameter(Mandatory = $true)][string]$DestDir,
        [switch]$DryRun
    )

    $destExe = Join-Path $DestDir "$BinaryName.exe"
    if ((Test-CommandExists $BinaryName) -or (Test-Path -LiteralPath $destExe)) {
        Write-LogSuccess "$BinaryName is already installed."
        return $true
    }

    if ($DryRun) {
        Write-LogDryRun "Would download latest native Windows $BinaryName from GitHub ($Repo) into $destExe"
        return $true
    }

    $tempDir = Join-Path $env:TEMP ("ghbin-" + $BinaryName + "-" + [guid]::NewGuid().ToString('N'))
    try {
        New-Item -ItemType Directory -Path $tempDir -Force | Out-Null
        $headers = @{ 'User-Agent' = 'windows-dev-bootstrap' }
        $release = Invoke-RestMethod -Uri "https://api.github.com/repos/$Repo/releases/latest" -Headers $headers
        $asset   = $release.assets | Where-Object { $_.name -match $AssetPattern } | Select-Object -First 1
        if ($null -eq $asset) {
            throw "No matching asset ($AssetPattern) found in $Repo $($release.tag_name)"
        }

        $archivePath = Join-Path $tempDir $asset.name
        Write-LogInfo "Downloading $BinaryName ($($release.tag_name)) from $($asset.browser_download_url)..."
        Invoke-WebRequest -Uri $asset.browser_download_url -OutFile $archivePath -UseBasicParsing

        if ($asset.name -match '\.zip$') {
            Expand-Archive -Path $archivePath -DestinationPath $tempDir -Force
        } elseif ($asset.name -match '\.tar\.gz$|\.tgz$') {
            & tar.exe -xzf $archivePath -C $tempDir
            if ($LASTEXITCODE -ne 0) {
                throw "tar.exe failed to extract $archivePath"
            }
        } else {
            Copy-Item -LiteralPath $archivePath -Destination $destExe -Force
        }

        if (-not (Test-Path -LiteralPath $destExe)) {
            $foundExe = Get-ChildItem -Path $tempDir -Filter "$BinaryName.exe" -Recurse | Select-Object -First 1
            if ($null -eq $foundExe) {
                throw "Could not find $BinaryName.exe inside downloaded archive $($asset.name)"
            }
            Copy-Item -LiteralPath $foundExe.FullName -Destination $destExe -Force
        }

        Write-LogSuccess "Installed native Windows $BinaryName ($($release.tag_name)) to $destExe"
        return $true
    } catch {
        Write-LogWarn "Failed to install $BinaryName from GitHub ($Repo): $($_.Exception.Message)"
        return $false
    } finally {
        if (Test-Path -LiteralPath $tempDir) {
            Remove-Item -LiteralPath $tempDir -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}

# Native Windows Kubernetes tools (kubectx, kubens, stern, kubeseal) into D:\Tools\bin
$ghBins = @(
    @{ Repo = 'ahmetb/kubectx';               Name = 'kubectx';  Pattern = '^kubectx_.*_windows_x86_64\.zip$' },
    @{ Repo = 'ahmetb/kubectx';               Name = 'kubens';   Pattern = '^kubens_.*_windows_x86_64\.zip$' },
    @{ Repo = 'stern/stern';                  Name = 'stern';    Pattern = '^stern_.*_windows_amd64\.tar\.gz$' },
    @{ Repo = 'bitnami-labs/sealed-secrets';  Name = 'kubeseal'; Pattern = '^kubeseal-.*-windows-amd64\.tar\.gz$' }
)

foreach ($bin in $ghBins) {
    $ok = Install-GitHubWindowsBinary -Repo $bin.Repo -BinaryName $bin.Name -AssetPattern $bin.Pattern -DestDir $toolsBin -DryRun:$DryRun
    if (-not $ok) {
        $warnings += $bin.Name
    }
}

Write-LogInfo "Lightweight Docker CLI (remote contexts) and WSL 2 Ubuntu-26.04 (for Bash, ansible, rsync) are configured in 11-Setup-DockerCli-WSL.ps1."

if ($warnings.Count -gt 0) {
    Write-LogWarn "Some DevOps tools had warnings (retry or install manually): $($warnings -join ', ')"
} else {
    Write-LogSuccess "All native Windows DevOps, Kubernetes, Cloud, and Security tools installed."
}
