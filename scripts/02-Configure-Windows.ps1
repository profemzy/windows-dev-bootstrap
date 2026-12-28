<#
.SYNOPSIS
    Windows settings for development, plus Windows Terminal, PowerShell 7, Git and a programming font.
#>
param([Parameter(Mandatory = $true)][PSCustomObject]$Context)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
. (Join-Path (Split-Path -Parent $PSScriptRoot) 'lib/Common.ps1')

$developerModeKey = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\AppModelUnlock'
$fileSystemKey = 'HKLM:\SYSTEM\CurrentControlSet\Control\FileSystem'
$explorerKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced'

# Applied only where the user has no value of their own. Matters of taste, such as pull.rebase, are left out.
$gitDefaults = [ordered]@{
    'core.longpaths'       = 'true'
    'init.defaultBranch'   = 'main'
    'fetch.prune'          = 'true'
    'push.autoSetupRemote' = 'true'
}
$gitIdentity = [ordered]@{}
if ($Context.Config.gitUserName) { $gitIdentity['user.name'] = $Context.Config.gitUserName }
if ($Context.Config.gitUserEmail) { $gitIdentity['user.email'] = $Context.Config.gitUserEmail }

function Get-GitGlobal {
    param([string]$Name)
    # Exit code 1 just means "not set".
    $probe = Invoke-Native -FilePath 'git' -ArgumentList @('config', '--global', '--includes', '--get', $Name) -Quiet
    if ($probe.ExitCode -eq 0) { return $probe.Output }
    return $null
}

function Set-GitGlobal {
    param([System.Collections.IDictionary]$Settings)
    if (-not (Test-CommandExists -Name 'git')) { throw 'Git is not available. Install it first, or open a new terminal and run this again.' }
    [void](Backup-UserFile -Context $Context -Path (Get-GitConfigPath))
    foreach ($name in $Settings.Keys) {
        [void](Invoke-Native -FilePath 'git' -ArgumentList @('config', '--global', $name, $Settings[$name]) -AllowedExitCodes 0)
        Write-LogSuccess "Set git $name = $($Settings[$name])"
    }
}

function Get-MissingGitDefault {
    $missing = [ordered]@{}
    foreach ($name in $gitDefaults.Keys) {
        if ($null -eq (Get-GitGlobal -Name $name)) { $missing[$name] = $gitDefaults[$name] }
    }
    return $missing
}

function Add-SessionFont {
    # Makes the font usable before the next sign-in. A convenience only: failure is harmless.
    param([string[]]$Path)
    try {
        if (-not ('WinDevBootstrap.Font' -as [type])) {
            Add-Type -Namespace 'WinDevBootstrap' -Name 'Font' -MemberDefinition '[DllImport("gdi32.dll", CharSet = CharSet.Unicode)] public static extern int AddFontResourceW(string path);'
        }
        foreach ($file in $Path) { [void][WinDevBootstrap.Font]::AddFontResourceW($file) }
    } catch {
        Write-LogInfo 'Sign out and back in if your terminal does not list the new font.'
    }
}

function Install-NerdFont {
    $folder = New-TempFolder
    try {
        $asset = Save-GitHubReleaseAsset -Repo 'ryanoasis/nerd-fonts' -Pattern '^JetBrainsMono\.zip$' -Checksums '^SHA-256\.txt$' -Folder $folder
        $extracted = Join-Path $folder 'extracted'
        Expand-ReleaseArchive -Path $asset.Path -Destination $extracted
        # The plain family only; the archive also holds "Mono", "Propo" and ligature-free variants.
        $fonts = @(Get-ChildItem -LiteralPath $extracted -Recurse -File | Where-Object { $_.Name -like 'JetBrainsMonoNerdFont-*.ttf' })
        if ($fonts.Count -eq 0) { throw "$($asset.Name) does not contain the expected font files." }

        # Per-user fonts, so no administrator rights are needed.
        $fontsDir = Join-Path (Get-LocalAppData) 'Microsoft\Windows\Fonts'
        $fontsKey = 'HKCU:\Software\Microsoft\Windows NT\CurrentVersion\Fonts'
        [void](New-DirectoryIfMissing -Context $Context -Path $fontsDir)
        $installed = foreach ($font in $fonts) {
            $target = Join-Path $fontsDir $font.Name
            Copy-Item -LiteralPath $font.FullName -Destination $target -Force
            $title = 'JetBrainsMono Nerd Font ' + ($font.BaseName -replace '^JetBrainsMonoNerdFont-', '') + ' (TrueType)'
            [void](Set-RegistryValueIfChanged -Context $Context -Path $fontsKey -Name $title -Value $target -Type String)
            $target
        }
        Add-SessionFont -Path $installed
        return (New-ItemResult -Status installed -Message "JetBrainsMono Nerd Font $($asset.Tag), $($fonts.Count) styles")
    } finally {
        Remove-Item -LiteralPath $folder -Recurse -Force -ErrorAction SilentlyContinue
    }
}

function Get-SshAgent {
    return (Get-Service -Name 'ssh-agent' -ErrorAction SilentlyContinue)
}

foreach ($item in $Context.Items) {
    switch ($item.id) {
        'developer-mode' {
            Invoke-CatalogItem -Context $Context -Item $item -Test {
                (Get-RegistryValue -Path $developerModeKey -Name 'AllowDevelopmentWithoutDevLicense') -eq 1
            } -Install {
                [void](Set-RegistryValueIfChanged -Context $Context -Path $developerModeKey -Name 'AllowDevelopmentWithoutDevLicense' -Value 1)
            }
        }
        'long-paths' {
            Invoke-CatalogItem -Context $Context -Item $item -Test {
                (Get-RegistryValue -Path $fileSystemKey -Name 'LongPathsEnabled') -eq 1
            } -Install {
                [void](Set-RegistryValueIfChanged -Context $Context -Path $fileSystemKey -Name 'LongPathsEnabled' -Value 1)
            }
        }
        'show-file-extensions' {
            Invoke-CatalogItem -Context $Context -Item $item -Test {
                (Get-RegistryValue -Path $explorerKey -Name 'HideFileExt') -eq 0
            } -Install {
                [void](Set-RegistryValueIfChanged -Context $Context -Path $explorerKey -Name 'HideFileExt' -Value 0)
                New-ItemResult -Status installed -Message 'Applies to File Explorer windows opened after the next sign-in.'
            }
        }
        'ssh-agent' {
            Invoke-CatalogItem -Context $Context -Item $item -Test {
                $service = Get-SshAgent
                if ($null -eq $service) { return (New-ItemResult -Status skipped -Message 'The Windows OpenSSH client is not installed on this PC.') }
                return ($service.Status -eq 'Running' -and $service.StartType -eq 'Automatic')
            } -Install {
                Set-Service -Name 'ssh-agent' -StartupType Automatic
                Start-Service -Name 'ssh-agent'
            }
        }
        'nerd-font' {
            Invoke-CatalogItem -Context $Context -Item $item -Install { Install-NerdFont }
        }
        'git-defaults' {
            Invoke-CatalogItem -Context $Context -Item $item -Test {
                (Test-CommandExists -Name 'git') -and (Get-MissingGitDefault).Count -eq 0
            } -Install {
                Set-GitGlobal -Settings (Get-MissingGitDefault)
            }
        }
        'git-identity' {
            Invoke-CatalogItem -Context $Context -Item $item -Test {
                if ($gitIdentity.Count -eq 0) { return (New-ItemResult -Status skipped -Message 'No Git name or email was given, so yours was left alone.') }
                if (-not (Test-CommandExists -Name 'git')) { return $false }
                return (@($gitIdentity.Keys | Where-Object { (Get-GitGlobal -Name $_) -cne $gitIdentity[$_] }).Count -eq 0)
            } -Install {
                Set-GitGlobal -Settings $gitIdentity
            }
        }
        default { Invoke-CatalogItem -Context $Context -Item $item }
    }
}
