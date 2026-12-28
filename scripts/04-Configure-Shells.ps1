<#
.SYNOPSIS
    Configure PowerShell 7, Git Bash, Starship, and Windows Terminal ergonomics.

.DESCRIPTION
    - Installs shared Starship configuration to %USERPROFILE%\.config\starship.toml.
    - Wires PowerShell 7 $PROFILE non-destructively via managed marker block.
    - Installs modular Git Bash snippets (~/.bashrc.d/*.bash, ~/.inputrc, ~/.bashrc, ~/.bash_profile).
    - Optionally configures JetBrainsMono Nerd Font in Windows Terminal settings.json safely.
#>

[CmdletBinding()]
param(
    [string]$DevDrive = 'D',
    [switch]$Force,
    [switch]$DryRun,
    [switch]$NonInteractive
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$RepoRoot = Split-Path -Parent $PSScriptRoot
. (Join-Path $RepoRoot 'lib\Common.ps1')

$homeDir        = $env:USERPROFILE
$configDir      = Join-Path $homeDir '.config'
$bootstrapCfg   = Join-Path $configDir 'windows-dev-bootstrap'
$starshipDest   = Join-Path $configDir 'starship.toml'
$starshipSrc    = Join-Path $RepoRoot 'config\starship.toml'
$pwshProfileSrc = Join-Path $RepoRoot 'config\powershell\profile.ps1'
$pwshProfileDst = Join-Path $bootstrapCfg 'profile.ps1'

[void](New-DirectorySafe -Path $configDir -DryRun:$DryRun)
[void](New-DirectorySafe -Path $bootstrapCfg -DryRun:$DryRun)

# 1. Shared Starship config
if ((Test-Path -LiteralPath $starshipDest) -and -not $Force) {
    Write-LogInfo "Starship config already exists at $starshipDest (use -Force to overwrite)."
} elseif ($DryRun) {
    Write-LogDryRun "Would copy $starshipSrc to $starshipDest"
} else {
    Copy-Item -LiteralPath $starshipSrc -Destination $starshipDest -Force
    Write-LogSuccess "Installed Starship config at $starshipDest"
}
[void](Set-UserEnvVar -Name 'STARSHIP_CONFIG' -Value $starshipDest -DryRun:$DryRun)

# 2. PowerShell 7 profile (managed block sourcing our standalone profile.ps1)
if ($DryRun) {
    Write-LogDryRun "Would copy $pwshProfileSrc to $pwshProfileDst"
} else {
    Copy-Item -LiteralPath $pwshProfileSrc -Destination $pwshProfileDst -Force
    Write-LogSuccess "Installed managed PowerShell profile helper at $pwshProfileDst"
}

$pwsh7ProfilePath = Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'PowerShell\Microsoft.PowerShell_profile.ps1'
$pwshBlock = @"
if (Test-Path -LiteralPath '$pwshProfileDst') {
    . '$pwshProfileDst'
}
"@
[void](Set-ManagedFileBlock -Path $pwsh7ProfilePath -MarkerName 'windows-dev-bootstrap-pwsh' -Content $pwshBlock -DryRun:$DryRun)

# Also wire Windows PowerShell 5.1 profile minimally if user ever opens legacy powershell.exe
$winPsProfilePath = Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'WindowsPowerShell\Microsoft.PowerShell_profile.ps1'
[void](Set-ManagedFileBlock -Path $winPsProfilePath -MarkerName 'windows-dev-bootstrap-pwsh' -Content $pwshBlock -DryRun:$DryRun)

# 3. Git Bash modular ~/.bashrc.d + ~/.inputrc + ~/.bashrc + ~/.bash_profile
$bashrcDDir = Join-Path $homeDir '.bashrc.d'
[void](New-DirectorySafe -Path $bashrcDDir -DryRun:$DryRun)

$gitBashSrcDir = Join-Path $RepoRoot 'config\gitbash\bashrc.d'
$snippets = Get-ChildItem -Path $gitBashSrcDir -Filter '*.bash' | Sort-Object Name
foreach ($snippet in $snippets) {
    $dest = Join-Path $bashrcDDir $snippet.Name
    if ($DryRun) {
        Write-LogDryRun "Would install Git Bash snippet: $dest"
    } else {
        Copy-Item -LiteralPath $snippet.FullName -Destination $dest -Force
        Write-LogSuccess "Installed Git Bash snippet: $dest"
    }
}

$inputrcSrc  = Join-Path $RepoRoot 'config\gitbash\inputrc'
$inputrcDest = Join-Path $homeDir '.inputrc'
$inputrcBody = [System.IO.File]::ReadAllText($inputrcSrc)
[void](Set-ManagedFileBlock -Path $inputrcDest -MarkerName 'windows-dev-bootstrap-inputrc' -Content $inputrcBody -DryRun:$DryRun)

$bashrcDest = Join-Path $homeDir '.bashrc'
$bashrcLoader = @'
if [ -d "$HOME/.bashrc.d" ]; then
    for _win_rc in "$HOME/.bashrc.d/"*.bash; do
        [ -r "$_win_rc" ] && source "$_win_rc"
    done
    unset _win_rc
fi
'@
[void](Set-ManagedFileBlock -Path $bashrcDest -MarkerName 'windows-dev-bootstrap' -Content $bashrcLoader -DryRun:$DryRun)

$bashProfileDest = Join-Path $homeDir '.bash_profile'
$bashProfileLoader = @'
if [ -f "$HOME/.bashrc" ]; then
    source "$HOME/.bashrc"
fi
'@
[void](Set-ManagedFileBlock -Path $bashProfileDest -MarkerName 'windows-dev-bootstrap' -Content $bashProfileLoader -DryRun:$DryRun)

# 4. Non-destructive Windows Terminal JetBrainsMono Nerd Font configuration
$wtSettingsCandidates = @(
    (Join-Path $env:LOCALAPPDATA 'Packages\Microsoft.WindowsTerminal_8wekyb3d8bbwe\LocalState\settings.json'),
    (Join-Path $env:LOCALAPPDATA 'Packages\Microsoft.WindowsTerminalPreview_8wekyb3d8bbwe\LocalState\settings.json')
)

$wtUpdated = $false
foreach ($wtPath in $wtSettingsCandidates) {
    if (-not (Test-Path -LiteralPath $wtPath)) { continue }
    $wtUpdated = $true

    if ($DryRun) {
        Write-LogDryRun "Would merge profiles.defaults.font.face='JetBrainsMono Nerd Font' into $wtPath"
        continue
    }

    try {
        $raw  = [System.IO.File]::ReadAllText($wtPath)
        $json = $raw | ConvertFrom-Json
        if (-not ($json.PSObject.Properties.Name -contains 'profiles') -or $null -eq $json.profiles) {
            $json | Add-Member -MemberType NoteProperty -Name 'profiles' -Value ([PSCustomObject]@{}) -Force
        }
        if (-not ($json.profiles.PSObject.Properties.Name -contains 'defaults') -or $null -eq $json.profiles.defaults) {
            $json.profiles | Add-Member -MemberType NoteProperty -Name 'defaults' -Value ([PSCustomObject]@{}) -Force
        }
        if (-not ($json.profiles.defaults.PSObject.Properties.Name -contains 'font') -or $null -eq $json.profiles.defaults.font) {
            $json.profiles.defaults | Add-Member -MemberType NoteProperty -Name 'font' -Value ([PSCustomObject]@{}) -Force
        }
        $currentFace = if ($json.profiles.defaults.font.PSObject.Properties.Name -contains 'face') { $json.profiles.defaults.font.face } else { $null }
        if ([string]::IsNullOrWhiteSpace($currentFace)) {
            $json.profiles.defaults.font | Add-Member -MemberType NoteProperty -Name 'face' -Value 'JetBrainsMono Nerd Font' -Force
            $backup = "$wtPath.bak"
            if (-not (Test-Path -LiteralPath $backup)) {
                Copy-Item -LiteralPath $wtPath -Destination $backup -Force
            }
            $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
            [System.IO.File]::WriteAllText($wtPath, ($json | ConvertTo-Json -Depth 12), $utf8NoBom)
            Write-LogSuccess "Configured JetBrainsMono Nerd Font in Windows Terminal ($wtPath)."
        } else {
            Write-LogInfo "Windows Terminal default font already set to '$currentFace'; preserving."
        }
    } catch {
        Write-LogWarn "Skipped automatic Windows Terminal JSON edit ($wtPath): $($_.Exception.Message)"
        Write-LogInfo "Set font manually in Windows Terminal: Settings -> Defaults -> Appearance -> Font face -> JetBrainsMono Nerd Font."
    }
}

if (-not $wtUpdated) {
    Write-LogInfo "Windows Terminal settings.json not created yet. Open Windows Terminal once, then set Font face to 'JetBrainsMono Nerd Font'."
}

Write-LogInfo "Windows Terminal native splits (replaces tmux): Alt+Shift+D (auto), Alt+Shift+- (horizontal), Alt+Shift++ (vertical), Alt+Arrows (move focus)."
Write-LogSuccess "PowerShell 7 and Git Bash shell environments configured."
