# ============================================================================
# lib/Common.ps1 - Shared helpers for windows-dev-bootstrap
# Compatible with PowerShell 7 (recommended) and Windows PowerShell 5.1.
# ============================================================================

Set-StrictMode -Version Latest

if (-not (Get-Variable -Name 'BootstrapDryRun' -Scope Script -ErrorAction SilentlyContinue)) {
    $script:BootstrapDryRun = $false
}
if (-not (Get-Variable -Name 'BootstrapNonInteractive' -Scope Script -ErrorAction SilentlyContinue)) {
    $script:BootstrapNonInteractive = $false
}
if (-not (Get-Variable -Name 'BootstrapVerbose' -Scope Script -ErrorAction SilentlyContinue)) {
    $script:BootstrapVerbose = $false
}

function Write-LogInfo {
    param([Parameter(Mandatory = $true)][string]$Message)
    Write-Host "[INFO]    $Message" -ForegroundColor Cyan
}

function Write-LogSuccess {
    param([Parameter(Mandatory = $true)][string]$Message)
    Write-Host "[OK]      $Message" -ForegroundColor Green
}

function Write-LogWarn {
    param([Parameter(Mandatory = $true)][string]$Message)
    Write-Host "[WARN]    $Message" -ForegroundColor Yellow
}

function Write-LogError {
    param([Parameter(Mandatory = $true)][string]$Message)
    Write-Host "[ERROR]   $Message" -ForegroundColor Red
}

function Write-LogDryRun {
    param([Parameter(Mandatory = $true)][string]$Message)
    Write-Host "[DRY-RUN] $Message" -ForegroundColor Magenta
}

function Write-LogStep {
    param(
        [Parameter(Mandatory = $true)][string]$StepNumber,
        [Parameter(Mandatory = $true)][string]$Title
    )
    Write-Host ""
    Write-Host "[$StepNumber] $Title" -ForegroundColor White
    Write-Host ("-" * 72) -ForegroundColor DarkGray
}

function Test-IsAdmin {
    try {
        $identity  = [Security.Principal.WindowsIdentity]::GetCurrent()
        $principal = New-Object Security.Principal.WindowsPrincipal($identity)
        return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    } catch {
        return $false
    }
}

function Assert-WindowsOS {
    if ($env:OS -ne 'Windows_NT') {
        throw "This script is designed for Windows 11. Detected OS is not Windows_NT."
    }
}

function Test-CommandExists {
    param([Parameter(Mandatory = $true)][string]$Name)
    return ($null -ne (Get-Command -Name $Name -ErrorAction SilentlyContinue))
}

function Refresh-SessionPath {
    $machinePath = [Environment]::GetEnvironmentVariable('Path', 'Machine')
    $userPath    = [Environment]::GetEnvironmentVariable('Path', 'User')
    $combined    = @()
    if (-not [string]::IsNullOrWhiteSpace($machinePath)) { $combined += $machinePath }
    if (-not [string]::IsNullOrWhiteSpace($userPath))    { $combined += $userPath }
    if ($combined.Count -gt 0) {
        $env:Path = ($combined -join ';')
    }
}

function Normalize-DriveLetter {
    param([string]$Drive = 'D')
    $clean = $Drive.Trim().TrimEnd('\').TrimEnd(':')
    if ($clean.Length -ne 1 -or $clean -notmatch '^[A-Za-z]$') {
        throw "Invalid drive letter: '$Drive'. Expected a single drive letter such as 'D' or 'D:'."
    }
    return $clean.ToUpperInvariant()
}

function Test-DevDrive {
    param([string]$DriveLetter = 'D')

    $letter = Normalize-DriveLetter -Drive $DriveLetter
    $root   = "${letter}:\"

    $result = [PSCustomObject]@{
        DriveLetter = $letter
        RootPath    = $root
        Exists      = $false
        FileSystem  = $null
        IsReFS      = $false
        IsDevDrive  = $false
        IsTrusted   = $false
        RawQuery    = ''
    }

    if (-not (Test-Path -LiteralPath $root)) {
        return $result
    }

    $result.Exists = $true

    try {
        $vol = Get-Volume -DriveLetter $letter -ErrorAction Stop
        $result.FileSystem = [string]$vol.FileSystem
        $result.IsReFS     = ($result.FileSystem -eq 'ReFS')
    } catch {
        $result.FileSystem = 'Unknown'
    }

    if (Test-CommandExists 'fsutil') {
        try {
            $queryOutput = (& fsutil devdrv query "${letter}:" 2>&1 | Out-String)
            $result.RawQuery = $queryOutput.Trim()
            if ($queryOutput -match 'developer volume') {
                $result.IsDevDrive = $true
            }
            if ($queryOutput -match 'trusted' -and $queryOutput -notmatch 'not trusted|untrusted') {
                $result.IsTrusted = $true
            }
        } catch {
            # fsutil may fail on non-Dev-Drive or older Windows builds
        }
    }

    return $result
}

function New-DirectorySafe {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [switch]$DryRun
    )

    if (Test-Path -LiteralPath $Path) {
        return $false
    }

    if ($DryRun) {
        Write-LogDryRun "Would create directory: $Path"
        return $true
    }

    New-Item -ItemType Directory -Path $Path -Force | Out-Null
    Write-LogSuccess "Created directory: $Path"
    return $true
}

function Set-UserEnvVar {
    param(
        [Parameter(Mandatory = $true)][string]$Name,
        [Parameter(Mandatory = $true)][string]$Value,
        [switch]$DryRun
    )

    $current = [Environment]::GetEnvironmentVariable($Name, 'User')
    if ($current -ceq $Value) {
        Set-Item -Path "Env:$Name" -Value $Value
        Write-LogInfo "User env already set: $Name=$Value"
        return $false
    }

    if ($DryRun) {
        Write-LogDryRun "Would set user env: $Name=$Value"
        return $true
    }

    [Environment]::SetEnvironmentVariable($Name, $Value, 'User')
    Set-Item -Path "Env:$Name" -Value $Value
    Write-LogSuccess "Set user env: $Name=$Value"
    return $true
}

function Ensure-UserPathEntry {
    param(
        [Parameter(Mandatory = $true)][string]$Entry,
        [switch]$Prepend,
        [switch]$DryRun
    )

    $normalized = $Entry.Trim().TrimEnd('\')
    if ([string]::IsNullOrWhiteSpace($normalized)) {
        return $false
    }

    $currentUserPath = [Environment]::GetEnvironmentVariable('Path', 'User')
    $entries = @()
    if (-not [string]::IsNullOrWhiteSpace($currentUserPath)) {
        $entries = @($currentUserPath -split ';' | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
    }

    foreach ($item in $entries) {
        if ($item.Trim().TrimEnd('\') -ieq $normalized) {
            Refresh-SessionPath
            return $false
        }
    }

    if ($DryRun) {
        Write-LogDryRun "Would add to User PATH: $normalized"
        return $true
    }

    if ($Prepend) {
        $newEntries = @($normalized) + $entries
    } else {
        $newEntries = $entries + @($normalized)
    }

    $newPathValue = ($newEntries -join ';')
    [Environment]::SetEnvironmentVariable('Path', $newPathValue, 'User')
    Refresh-SessionPath
    Write-LogSuccess "Added to User PATH: $normalized"
    return $true
}

function Set-ManagedFileBlock {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)][string]$MarkerName,
        [Parameter(Mandatory = $true)][string]$Content,
        [switch]$DryRun
    )

    $startMarker = "# >>> $MarkerName >>>"
    $endMarker   = "# <<< $MarkerName <<<"
    $block       = "$startMarker`n$($Content.TrimEnd())`n$endMarker"

    if ($DryRun) {
        Write-LogDryRun "Would update managed block '$MarkerName' in $Path"
        return $true
    }

    $parentDir = Split-Path -Parent $Path
    if (-not [string]::IsNullOrWhiteSpace($parentDir) -and -not (Test-Path -LiteralPath $parentDir)) {
        New-Item -ItemType Directory -Path $parentDir -Force | Out-Null
    }

    $existing = ''
    if (Test-Path -LiteralPath $Path) {
        $existing = [System.IO.File]::ReadAllText($Path)
    }

    $pattern = "(?ms)^$([regex]::Escape($startMarker))\r?\n.*?^$([regex]::Escape($endMarker))\r?\n?"
    if ([regex]::IsMatch($existing, $pattern)) {
        $updated = [regex]::Replace($existing, $pattern, "$block`n")
    } else {
        if ([string]::IsNullOrWhiteSpace($existing)) {
            $updated = "$block`n"
        } else {
            $trimmed = $existing.TrimEnd("`r", "`n")
            $updated = "$trimmed`n`n$block`n"
        }
    }

    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText($Path, $updated, $utf8NoBom)
    Write-LogSuccess "Updated managed block '$MarkerName' in $Path"
    return $true
}

function Test-WinGetAvailable {
    return (Test-CommandExists 'winget')
}

function Test-WinGetPackageInstalled {
    param([Parameter(Mandatory = $true)][string]$Id)

    if (-not (Test-WinGetAvailable)) {
        return $false
    }

    try {
        $out = (& winget list --exact --id $Id --accept-source-agreements 2>&1 | Out-String)
        $code = $LASTEXITCODE
        $global:LASTEXITCODE = 0
        if ($code -eq 0 -and $out -match [regex]::Escape($Id)) {
            return $true
        }
    } catch {
        $global:LASTEXITCODE = 0
        return $false
    }

    return $false
}

function Install-WinGetPackage {
    param(
        [Parameter(Mandatory = $true)][string]$Id,
        [string]$DisplayName = '',
        [string]$CommandCheck = '',
        [string]$Source = 'winget',
        [string]$Scope = '',
        [string]$Override = '',
        [switch]$DryRun
    )

    $label = if ([string]::IsNullOrWhiteSpace($DisplayName)) { $Id } else { "$DisplayName ($Id)" }

    if (-not [string]::IsNullOrWhiteSpace($CommandCheck) -and (Test-CommandExists $CommandCheck)) {
        Write-LogSuccess "$label is already available via '$CommandCheck'"
        return $true
    }

    if (Test-WinGetPackageInstalled -Id $Id) {
        Write-LogSuccess "$label is already installed via WinGet"
        return $true
    }

    if ($DryRun) {
        Write-LogDryRun "Would install via WinGet: winget install --exact --id $Id --source $Source"
        return $true
    }

    if (-not (Test-WinGetAvailable)) {
        Write-LogError "WinGet is not available. Install 'App Installer' from Microsoft Store first."
        return $false
    }

    $wingetArgs = @(
        'install',
        '--exact',
        '--id', $Id,
        '--source', $Source,
        '--accept-package-agreements',
        '--accept-source-agreements',
        '--silent'
    )

    if (-not [string]::IsNullOrWhiteSpace($Scope)) {
        $wingetArgs += @('--scope', $Scope)
    }

    if (-not [string]::IsNullOrWhiteSpace($Override)) {
        $wingetArgs += @('--override', $Override)
    }

    Write-LogInfo "Installing $label via WinGet..."
    & winget @wingetArgs
    $exitCode = $LASTEXITCODE
    $global:LASTEXITCODE = 0

    # 0 = success, -1978335189 (0x8A15002B) = already installed with no newer version
    if ($exitCode -eq 0 -or $exitCode -eq -1978335189) {
        Refresh-SessionPath
        Write-LogSuccess "Installed $label"
        return $true
    }

    Write-LogWarn "WinGet returned exit code $exitCode for $label"
    return $false
}

function Write-GuiEvent {
    param(
        [Parameter(Mandatory = $true)][string]$Type,
        [Parameter(Mandatory = $true)][hashtable]$Payload
    )

    if ($env:WINDEV_GUI_MODE -eq '1') {
        $json = ($Payload | ConvertTo-Json -Compress -Depth 6)
        [Console]::Out.WriteLine("@@WINDEV_${Type}@@$json")
        [Console]::Out.Flush()
    }
}

function Confirm-Action {
    param(
        [Parameter(Mandatory = $true)][string]$Prompt,
        [bool]$DefaultYes = $false,
        [switch]$NonInteractive
    )

    if ($NonInteractive) {
        return $DefaultYes
    }

    if ($env:WINDEV_GUI_MODE -eq '1') {
        Write-GuiEvent -Type 'PROMPT' -Payload @{
            prompt     = $Prompt
            defaultYes = $DefaultYes
        }
        $response = [Console]::In.ReadLine()
        if ([string]::IsNullOrWhiteSpace($response)) {
            return $DefaultYes
        }
        return ($response.Trim().ToLowerInvariant() -in @('y', 'yes', 'true', '1'))
    }

    $hint = if ($DefaultYes) { '[Y/n]' } else { '[y/N]' }
    $response = Read-Host "$Prompt $hint"
    if ([string]::IsNullOrWhiteSpace($response)) {
        return $DefaultYes
    }
    return ($response.Trim().ToLowerInvariant() -in @('y', 'yes'))
}

function Invoke-Step {
    param(
        [Parameter(Mandatory = $true)][string]$StepNumber,
        [Parameter(Mandatory = $true)][string]$Name,
        [Parameter(Mandatory = $true)][string]$ComponentId,
        [Parameter(Mandatory = $true)][string]$ScriptPath,
        [string[]]$ProfileComponents,
        [string[]]$SkipList,
        [hashtable]$ExtraParams = @{},
        [switch]$DryRun,
        [switch]$NonInteractive,
        [System.Collections.ArrayList]$InstalledTracker,
        [System.Collections.ArrayList]$SkippedTracker,
        [System.Collections.ArrayList]$FailedTracker
    )

    Write-LogStep -StepNumber $StepNumber -Title $Name

    if ($ProfileComponents -notcontains $ComponentId) {
        Write-LogInfo "Not included in selected profile. Skipping."
        [void]$SkippedTracker.Add("$Name (profile)")
        Write-GuiEvent -Type 'STEP_SKIP' -Payload @{ id = $ComponentId; name = $Name; reason = 'profile' }
        return $true
    }

    if ($SkipList -contains $ComponentId) {
        Write-LogWarn "Skipped by user (-Skip $ComponentId)."
        [void]$SkippedTracker.Add("$Name (skipped)")
        Write-GuiEvent -Type 'STEP_SKIP' -Payload @{ id = $ComponentId; name = $Name; reason = 'skipped' }
        return $true
    }

    if (-not (Test-Path -LiteralPath $ScriptPath)) {
        Write-LogError "Script not found: $ScriptPath"
        [void]$FailedTracker.Add($Name)
        Write-GuiEvent -Type 'STEP_FAIL' -Payload @{ id = $ComponentId; name = $Name; error = "Script not found: $ScriptPath" }
        return $false
    }

    Write-GuiEvent -Type 'STEP_START' -Payload @{ id = $ComponentId; name = $Name; step = $StepNumber; dryRun = [bool]$DryRun }

    $params = @{}
    foreach ($key in $ExtraParams.Keys) {
        $params[$key] = $ExtraParams[$key]
    }
    if ($DryRun)         { $params['DryRun']         = $true }
    if ($NonInteractive) { $params['NonInteractive'] = $true }

    try {
        $global:LASTEXITCODE = 0
        & $ScriptPath @params
        if ($LASTEXITCODE -ne 0 -and $null -ne $LASTEXITCODE) {
            throw "Script exited with code $LASTEXITCODE"
        }
        if ($DryRun) {
            [void]$InstalledTracker.Add("$Name (dry-run)")
        } else {
            [void]$InstalledTracker.Add($Name)
        }
        Write-GuiEvent -Type 'STEP_DONE' -Payload @{ id = $ComponentId; name = $Name; dryRun = [bool]$DryRun }
        return $true
    } catch {
        $errMsg = $_.Exception.Message
        Write-LogError "Step '$Name' failed: $errMsg"
        [void]$FailedTracker.Add($Name)
        Write-GuiEvent -Type 'STEP_FAIL' -Payload @{ id = $ComponentId; name = $Name; error = $errMsg }
        return $false
    }
}
