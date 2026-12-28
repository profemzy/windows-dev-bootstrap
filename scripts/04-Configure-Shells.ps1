<#
.SYNOPSIS
    Sets up PowerShell, Git Bash, Starship and the Windows Terminal font.
#>
param([Parameter(Mandatory = $true)][PSCustomObject]$Context)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
. (Join-Path (Split-Path -Parent $PSScriptRoot) 'lib/Common.ps1')

# Everything this tool owns lives in one folder and is replaced on update. The user's own files only get a
# small loader block. User customisation goes in profile.local.ps1 (PowerShell) and ~/.bashrc.d (Git Bash).
$userHome = Get-UserHome
# Git Bash can have a different home folder, for example on a network share.
$bashHome = Get-GitHome
$ownDir = Join-Path $userHome '.config/windev-bootstrap'
$configDir = Join-Path $Context.RepoRoot 'config'
$fontFace = 'JetBrainsMono Nerd Font'

function Get-SourceText {
    # Git may have checked these files out with Windows line endings, which break Bash.
    param([string]$Path)
    return ((Read-TextFile -Path $Path) -replace "`r`n", "`n")
}

function Test-SameText {
    param([string]$Source, [string]$Destination)
    $text = Read-TextFile -Path $Destination
    return ($null -ne $text -and $text -ceq (Get-SourceText -Path $Source))
}

function Test-ProjectsVariable {
    return (-not $Context.ProjectsDir -or [bool](Get-UserEnvVar -Name 'WINDEV_PROJECTS'))
}

function Set-ProjectsVariable {
    # Read by the 'proj' shorthand in both shells.
    if ($Context.ProjectsDir) {
        [void](Set-UserEnvVar -Context $Context -Name 'WINDEV_PROJECTS' -Value $Context.ProjectsDir -PreserveExisting)
    }
}

# --- PowerShell -------------------------------------------------------------------------------------------
$profileSource = Join-Path $configDir 'powershell/profile.ps1'
$profileTarget = Join-Path $ownDir 'profile.ps1'
$profileMarker = 'windows-dev-bootstrap-pwsh'
# Not $HOME, which in Windows PowerShell 5.1 can be a network share.
$profileBlock = @'
if (Test-Path -LiteralPath "$env:USERPROFILE/.config/windev-bootstrap/profile.ps1") {
    . "$env:USERPROFILE/.config/windev-bootstrap/profile.ps1"
}
'@

function Test-WindowsPowerShellRunsScripts {
    # A new PC does not allow scripts in Windows PowerShell 5.1, and a profile there would only print an
    # error in every window. Changing the policy is the user's decision, so look and do not touch.
    foreach ($key in @('HKLM:\SOFTWARE\Policies\Microsoft\Windows\PowerShell', 'HKCU:\SOFTWARE\Policies\Microsoft\Windows\PowerShell',
            'HKCU:\SOFTWARE\Microsoft\PowerShell\1\ShellIds\Microsoft.PowerShell', 'HKLM:\SOFTWARE\Microsoft\PowerShell\1\ShellIds\Microsoft.PowerShell')) {
        $policy = Get-RegistryValue -Path $key -Name 'ExecutionPolicy'
        if ($policy) { return ($policy -in @('RemoteSigned', 'Unrestricted', 'Bypass')) }
    }
    return $false
}

function Get-ProfilePath {
    $documents = [Environment]::GetFolderPath('MyDocuments')
    if (-not $documents) { $documents = Join-Path $userHome 'Documents' }
    Join-Path $documents 'PowerShell/Microsoft.PowerShell_profile.ps1'
    $legacy = Join-Path $documents 'WindowsPowerShell/Microsoft.PowerShell_profile.ps1'
    $legacyText = Read-TextFile -Path $legacy
    if (($legacyText -and $legacyText.Contains($profileMarker)) -or (Test-WindowsPowerShellRunsScripts)) { $legacy }
}

# --- Git Bash ---------------------------------------------------------------------------------------------
$bashTarget = Join-Path $bashHome '.config/windev-bootstrap/bash'
$bashMarker = 'windows-dev-bootstrap'
$bashFiles = @(Get-Item -LiteralPath (Join-Path $configDir 'gitbash/init.bash'), (Join-Path $configDir 'gitbash/inputrc')) +
    @(Get-ChildItem -LiteralPath (Join-Path $configDir 'gitbash/bashrc.d') -Filter '*.bash' | Sort-Object -Property Name)
$bashBlock = @'
if [ -r "$HOME/.config/windev-bootstrap/bash/init.bash" ]; then
    . "$HOME/.config/windev-bootstrap/bash/init.bash"
fi
'@
$loginBlock = @'
if [ -f "$HOME/.bashrc" ]; then
    . "$HOME/.bashrc"
fi
'@

function Get-BashLoginFile {
    # Bash reads only the first of these. Creating .bash_profile would hide an existing .profile.
    foreach ($name in @('.bash_profile', '.bash_login', '.profile')) {
        $path = Join-Path $bashHome $name
        if (Test-Path -LiteralPath $path) { return $path }
    }
    return (Join-Path $bashHome '.bash_profile')
}

function Test-BashLogin {
    $text = Read-TextFile -Path (Get-BashLoginFile)
    return ($null -ne $text -and $text -match '(?m)^[^#\r\n]*(\.|source)\s+\S*\.bashrc')
}

# --- Windows Terminal -------------------------------------------------------------------------------------
# settings.json may hold comments and trailing commas, which ConvertTo-Json would destroy. So find the one
# spot to change and insert there, leaving every other character alone.

function Skip-JsoncSpace {
    param([string]$Text, [int]$At)
    $match = ([regex]'\G(?:\s+|//[^\n]*|/\*[\s\S]*?\*/)*').Match($Text, $At)
    return $At + $match.Length
}

function Skip-JsoncValue {
    # The position after the value that starts at $At.
    param([string]$Text, [int]$At)
    $token = [regex]'\G(?:"(?:[^"\\]|\\.)*"|//[^\n]*|/\*[\s\S]*?\*/|[^"{}\[\],/\s]+|[\s\S])'
    $depth = 0
    while ($At -lt $Text.Length) {
        $match = $token.Match($Text, $At)
        $At += $match.Length
        if ($match.Value -in @('{', '[')) { $depth++ }
        elseif ($match.Value -in @('}', ']')) { $depth-- }
        if ($depth -le 0) { return $At }
    }
    throw 'The file ends in the middle of a value.'
}

function Find-JsoncMember {
    # Where the value of a member of the object at $At starts, or -1 when the object does not have it.
    param([string]$Text, [int]$At, [string]$Name)
    if ($At -ge $Text.Length -or $Text[$At] -ne '{') { throw 'The file is not laid out as expected.' }
    $string = [regex]'\G"((?:[^"\\]|\\.)*)"'
    $position = Skip-JsoncSpace -Text $Text -At ($At + 1)
    while ($position -lt $Text.Length -and $Text[$position] -ne '}') {
        $key = $string.Match($Text, $position)
        if (-not $key.Success) { throw 'The file is not laid out as expected.' }
        $position = Skip-JsoncSpace -Text $Text -At ($position + $key.Length)
        if ($position -ge $Text.Length -or $Text[$position] -ne ':') { throw 'The file is not laid out as expected.' }
        $position = Skip-JsoncSpace -Text $Text -At ($position + 1)
        if ($key.Groups[1].Value -ceq $Name) { return $position }
        $position = Skip-JsoncSpace -Text $Text -At (Skip-JsoncValue -Text $Text -At $position)
        if ($position -lt $Text.Length -and $Text[$position] -eq ',') { $position = Skip-JsoncSpace -Text $Text -At ($position + 1) }
    }
    if ($position -ge $Text.Length) { throw 'The file ends in the middle of an object.' }
    return -1
}

function Get-TerminalFontEdit {
    # The settings text with the font added, or $null when the user already chose a font.
    param([string]$Text)
    $face = '"face": "' + $fontFace + '"'
    $missing = @(
        @{ Name = 'profiles'; Json = '"profiles": { "defaults": { "font": { ' + $face + ' } } }' }
        @{ Name = 'defaults'; Json = '"defaults": { "font": { ' + $face + ' } }' }
        @{ Name = 'font'; Json = '"font": { ' + $face + ' }' }
        @{ Name = 'face'; Json = $face }
    )
    $object = Skip-JsoncSpace -Text $Text -At 0
    foreach ($step in $missing) {
        if ($step.Name -eq 'font' -and (Find-JsoncMember -Text $Text -At $object -Name 'fontFace') -ge 0) { return $null }
        $value = Find-JsoncMember -Text $Text -At $object -Name $step.Name
        if ($value -ge 0) { $object = $value; continue }
        $next = Skip-JsoncSpace -Text $Text -At ($object + 1)
        $comma = ','
        if ($Text[$next] -eq '}') { $comma = '' }
        return $Text.Insert($object + 1, ' ' + $step.Json + $comma)
    }
    return $null
}

function Get-TerminalSettingsPath {
    foreach ($relative in @('Packages/Microsoft.WindowsTerminal_8wekyb3d8bbwe/LocalState/settings.json',
            'Packages/Microsoft.WindowsTerminalPreview_8wekyb3d8bbwe/LocalState/settings.json', 'Microsoft/Windows Terminal/settings.json')) {
        $path = Join-Path (Get-LocalAppData) $relative
        if (Test-Path -LiteralPath $path) { $path }
    }
}

function Test-NerdFontInstalled {
    $folders = @(Join-Path (Get-LocalAppData) 'Microsoft/Windows/Fonts')
    if ($env:WINDIR) { $folders += Join-Path $env:WINDIR 'Fonts' }
    foreach ($folder in $folders) {
        if (Test-Path -Path (Join-Path $folder 'JetBrainsMonoNerdFont-*.ttf')) { return $true }
    }
    return $false
}

# --- Items ------------------------------------------------------------------------------------------------
foreach ($item in $Context.Items) {
    switch ($item.id) {
        'powershell-profile' {
            Invoke-CatalogItem -Context $Context -Item $item -Test {
                if (-not (Test-SameText -Source $profileSource -Destination $profileTarget)) { return $false }
                foreach ($path in @(Get-ProfilePath)) {
                    if (-not (Test-ManagedFileBlock -Path $path -MarkerName $profileMarker -Content $profileBlock)) { return $false }
                }
                return (Test-ProjectsVariable)
            } -Install {
                [void](Write-TextFileIfChanged -Context $Context -Path $profileTarget -Content (Get-SourceText -Path $profileSource))
                foreach ($path in @(Get-ProfilePath)) {
                    [void](Set-ManagedFileBlock -Context $Context -Path $path -MarkerName $profileMarker -Content $profileBlock)
                }
                Set-ProjectsVariable
                Write-LogInfo "Your own PowerShell settings go in $(Join-Path $ownDir 'profile.local.ps1')."
                if (-not (Test-WindowsPowerShellRunsScripts)) {
                    Write-LogInfo 'Windows PowerShell 5.1 does not allow scripts on this PC, so only PowerShell 7 was set up.'
                }
            }
        }
        'git-bash-config' {
            Invoke-CatalogItem -Context $Context -Item $item -Test {
                foreach ($file in $bashFiles) {
                    if (-not (Test-SameText -Source $file.FullName -Destination (Join-Path $bashTarget $file.Name))) { return $false }
                }
                return ((Test-ManagedFileBlock -Path (Join-Path $bashHome '.bashrc') -MarkerName $bashMarker -Content $bashBlock) -and
                    (Test-BashLogin) -and (Test-ProjectsVariable))
            } -Install {
                foreach ($file in $bashFiles) {
                    [void](Write-TextFileIfChanged -Context $Context -Path (Join-Path $bashTarget $file.Name) -Content (Get-SourceText -Path $file.FullName))
                }
                [void](Set-ManagedFileBlock -Context $Context -Path (Join-Path $bashHome '.bashrc') -MarkerName $bashMarker -Content $bashBlock)
                if (-not (Test-BashLogin)) {
                    [void](Set-ManagedFileBlock -Context $Context -Path (Get-BashLoginFile) -MarkerName $bashMarker -Content $loginBlock)
                }
                Set-ProjectsVariable
                Write-LogInfo "Your own Git Bash settings go in $(Join-Path $bashHome '.bashrc.d'), in files ending in .bash."
            }
        }
        'starship-config' {
            $starshipTarget = Join-Path $userHome '.config/starship.toml'
            Invoke-CatalogItem -Context $Context -Item $item -Test {
                # Any existing file is the user's.
                Test-Path -LiteralPath $starshipTarget
            } -Install {
                $theme = Get-SourceText -Path (Join-Path $configDir 'starship.toml')
                [void](Write-TextFileIfChanged -Context $Context -Path $starshipTarget -Content $theme)
            }
        }
        'terminal-font' {
            Invoke-CatalogItem -Context $Context -Item $item -Test {
                $paths = @(Get-TerminalSettingsPath)
                if ($paths.Count -eq 0) { return $false }
                foreach ($path in $paths) {
                    try {
                        if ($null -ne (Get-TerminalFontEdit -Text (Read-TextFile -Path $path))) { return $false }
                    } catch { return $false }
                }
                return $true
            } -Install {
                $manual = "In Windows Terminal, open Settings, Defaults, Appearance and choose '$fontFace'."
                $paths = @(Get-TerminalSettingsPath)
                if ($paths.Count -eq 0) {
                    return (New-ItemResult -Status skipped -Message 'Windows Terminal has no settings yet. Open it once, then run this again.')
                }
                if (-not (Test-NerdFontInstalled)) {
                    return (New-ItemResult -Status skipped -Message "The font '$fontFace' is not installed.")
                }
                foreach ($path in $paths) {
                    try {
                        $edited = Get-TerminalFontEdit -Text (Read-TextFile -Path $path)
                        # The result must read back as having a font, or it is not written.
                        if ($null -ne $edited -and $null -ne (Get-TerminalFontEdit -Text $edited)) { throw 'The change could not be confirmed.' }
                    } catch {
                        Write-LogWarn "Left $path unchanged: $($_.Exception.Message)"
                        return (New-ItemResult -Status skipped -Message $manual)
                    }
                    if ($null -ne $edited) { [void](Write-TextFileIfChanged -Context $Context -Path $path -Content $edited) }
                }
            }
        }
        default { Invoke-CatalogItem -Context $Context -Item $item }
    }
}
