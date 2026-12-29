# Runs a selection: plan, steps, report. Loaded by Common.ps1 and driven by Install-All.ps1.

function New-BootstrapContext {
    <#
    .SYNOPSIS
        Builds the object every component script receives. See Common.ps1 for its fields.
    #>
    param(
        [Parameter(Mandatory = $true)][string]$RepoRoot,
        [Parameter(Mandatory = $true)][PSCustomObject]$Config,
        [ValidateSet('install', 'update', 'audit')][string]$Mode = 'install',
        [switch]$DryRun,
        [switch]$NonInteractive,
        [string]$RunId = (Get-Date).ToString('yyyyMMdd-HHmmss')
    )
    # This terminal or app may have been open since before an earlier run installed something.
    Update-SessionEnvironment
    $driveRoot = Resolve-DevDriveRoot -DevDrive $Config.devDrive
    $toolsBin = Join-Path (Get-LocalAppData) 'Programs\WinDevBootstrap\bin'
    $projects = Join-Path (Get-UserHome) 'Projects'
    if ($driveRoot) {
        # Plain concatenation: Join-Path refuses drives that PowerShell does not know yet.
        $toolsBin = $driveRoot + 'Tools\bin'
        $projects = $driveRoot + 'Projects'
    }
    if ($Config.projectsDir) { $projects = $Config.projectsDir }
    return [PSCustomObject]@{
        RepoRoot       = $RepoRoot
        Component      = $null
        Items          = @()
        Config         = $Config
        Mode           = $Mode
        DryRun         = ([bool]$DryRun -or $Mode -eq 'audit')
        NonInteractive = [bool]$NonInteractive
        IsAdmin        = Test-IsAdmin
        ElevatedAsOtherUser = Test-ElevatedAsOtherUser
        Architecture   = Get-SystemArchitecture
        DevDriveRoot   = $driveRoot
        ToolsBin       = $toolsBin
        ProjectsDir    = $projects
        LinuxItems     = @()
        BackupDir      = (Join-Path (Get-LocalAppData) "WinDevBootstrap\backups\$RunId")
        State          = @{ Results = (New-Object System.Collections.ArrayList); RebootRequired = $false }
    }
}

function Resolve-DevDriveRoot {
    <# .SYNOPSIS 'D:\' for the drive to use, or $null for none. Throws when a named drive does not exist. #>
    param([Parameter(Mandatory = $true)][string]$DevDrive)
    if ($DevDrive -eq 'none') { return $null }
    if ($DevDrive -eq 'auto') {
        $found = Get-FixedDriveInfo | Where-Object { $_.isDevDrive } | Select-Object -First 1
        if ($null -eq $found) { return $null }
        return "$($found.letter):\"
    }
    $info = Get-DevDriveInfo -DriveLetter $DevDrive
    if (-not $info.Exists) {
        throw "Drive ${DevDrive}: does not exist or is not ready. Create it first (Settings > System > Storage > Advanced storage settings > Disks & volumes), or use -DevDrive auto or none."
    }
    if ($info.IsDevDrive -eq $false) { Write-LogInfo "Drive ${DevDrive}: is an ordinary $($info.FileSystem) drive. It will be used as the workspace all the same." }
    return $info.RootPath
}

function Invoke-ComponentStep {
    <#
    .SYNOPSIS
        Runs one component script and makes sure every one of its items ends up with a result.
        Returns 'done', 'failed' or 'skipped'.
    #>
    param(
        [Parameter(Mandatory = $true)][PSCustomObject]$Context,
        [Parameter(Mandatory = $true)][int]$Index,
        [Parameter(Mandatory = $true)][int]$Total
    )
    $component = $Context.Component
    $state = Get-RunState -Context $Context
    Write-LogLine -Line ''
    Write-LogLine -Line "=== [$Index/$Total] $($component.name) ===" -Color White
    Write-GuiEvent -Type 'STEP_START' -Payload ([ordered]@{ id = $component.id; name = $component.name; index = $Index; total = $Total })

    $status = 'done'
    $message = ''
    if (@($Context.Items).Count -eq 0) {
        $status = 'skipped'
        $message = 'No items selected.'
        Write-LogInfo $message
    } else {
        $problem = 'The component script did not handle this item.'
        try {
            # Output is logged as it arrives; assigning it to a variable would hide a long install until its end.
            & (Join-Path $Context.RepoRoot $component.script) -Context $Context | ForEach-Object {
                if ($_ -is [string]) { Write-LogLine -Line "    $_" }
            }
        } catch {
            $problem = $_.Exception.Message
            $status = 'failed'
            $message = $problem
            Write-LogError "$($component.name) stopped: $problem"
        }
        $reported = @($state.Results | ForEach-Object { $_.id })
        foreach ($item in $Context.Items) {
            if ($reported -notcontains $item.id) { Complete-CatalogItem -Context $Context -Item $item -Status 'failed' -Message $problem }
        }
        $failed = @($state.Results | Where-Object { $_.component -eq $component.id -and $_.side -eq 'windows' -and $_.status -eq 'failed' })
        if ($failed.Count -gt 0) {
            $status = 'failed'
            if (-not $message) { $message = "$($failed.Count) of $(@($Context.Items).Count) items failed." }
        }
    }
    Write-GuiEvent -Type 'STEP_DONE' -Payload ([ordered]@{ id = $component.id; status = $status; message = $message })
    return $status
}

function Get-RunExitCode {
    <#
    .SYNOPSIS
        0, 2 (an item failed) or 3010 (restart required). A failure takes precedence.
    .PARAMETER StepFailed
        Something failed that is not an item of the plan, such as a tool that others need in Linux.
    #>
    param([Parameter(Mandatory = $true)][AllowEmptyCollection()][object[]]$Results, [bool]$RebootRequired, [bool]$StepFailed)
    if ($StepFailed) { return 2 }
    if (@($Results | Where-Object { $_.status -eq 'failed' }).Count -gt 0) { return 2 }
    if ($RebootRequired) { return 3010 }
    return 0
}

function Get-StatusCount {
    param([Parameter(Mandatory = $true)][AllowEmptyCollection()][object[]]$Results)
    $counts = [ordered]@{}
    foreach ($status in @('installed', 'updated', 'already-present', 'planned', 'needs-admin', 'skipped', 'failed')) {
        $count = @($Results | Where-Object { $_.status -eq $status }).Count
        if ($count -gt 0) { $counts[$status] = $count }
    }
    return $counts
}

function Write-RunSummary {
    param(
        [Parameter(Mandatory = $true)][PSCustomObject]$Context,
        [Parameter(Mandatory = $true)][PSCustomObject]$Selection,
        [string]$ReportPath
    )
    $state = Get-RunState -Context $Context
    $counts = Get-StatusCount -Results @($state.Results)
    Write-LogLine -Line ''
    Write-LogLine -Line '=== Summary ===' -Color White
    foreach ($status in $counts.Keys) { Write-LogLine -Line ('  {0,-16} {1}' -f $status, $counts[$status]) }
    foreach ($entry in @($state.Results | Where-Object { $_.status -eq 'failed' })) {
        $where = ''
        if ($entry.side -eq 'wsl') { $where = ' (Linux)' }
        Write-LogError "$($entry.id)${where}: $($entry.message)"
    }

    $needsAdmin = @($state.Results | Where-Object { $_.status -eq 'needs-admin' } | ForEach-Object { $_.id })
    if ($needsAdmin.Count -gt 0) {
        Write-LogWarn "Run again as administrator to complete: $($needsAdmin -join ', ')"
    }
    if ($Context.DryRun) { Write-LogDryRun 'Nothing was changed.'; return }
    $usable = @($state.Results | Where-Object { $_.status -in @('installed', 'updated') })
    foreach ($item in @($Selection.Items | Where-Object { $_.auth })) {
        foreach ($entry in @($usable | Where-Object { $_.id -eq $item.id })) {
            $where = ''
            if ($entry.side -eq 'wsl') { $where = " in $($Context.Config.distroName)" }
            Write-LogInfo "Next: sign in to $($item.name)$where with: $($item.auth.command)"
        }
    }
    if ($usable.Count -gt 0) { Write-LogInfo 'Open a new terminal to pick up PATH and profile changes.' }
    if ($state.RebootRequired) { Write-LogWarn 'Restart Windows to finish.' }
    if ($ReportPath) { Write-LogInfo "Report: $ReportPath" }
}

function Invoke-BootstrapRun {
    <#
    .SYNOPSIS
        Executes an install, update or dry run and returns the exit code. Everything else goes to the log.
    #>
    param(
        [Parameter(Mandatory = $true)][PSCustomObject]$Context,
        [Parameter(Mandatory = $true)][PSCustomObject]$Selection
    )
    $started = (Get-Date).ToUniversalTime()
    $state = Get-RunState -Context $Context
    $reportPath = $null
    $logPath = $null
    if (-not $Context.DryRun) {
        # Shares its timestamp with the backup folder.
        $runDir = Join-Path (Get-LocalAppData) ('WinDevBootstrap\runs\' + (Split-Path -Leaf $Context.BackupDir))
        [void](New-Item -ItemType Directory -Path $runDir -Force)
        $reportPath = Join-Path $runDir 'report.json'
        $logPath = Join-Path $runDir 'run.log'
        $global:WinDevState.LogPath = $logPath
    }
    $windowsIds = @($Selection.Sides | Where-Object { $_.Side -eq 'windows' } | ForEach-Object { $_.Id })
    $linuxIds = @($Selection.Sides | Where-Object { $_.Side -eq 'wsl' } | ForEach-Object { $_.Id })
    $Context | Add-Member -MemberType NoteProperty -Name 'LinuxItems' -Value $linuxIds -Force
    $components = @($Selection.Components)
    # With tools in Linux, a component may have nothing left on Windows, and is then not a step.
    if ($Context.Config.toolsIn -eq 'wsl') {
        $busy = @($Selection.Sides | Where-Object { $_.Side -eq 'windows' } | ForEach-Object { $_.Component })
        $components = @($components | Where-Object { $busy -contains $_.id })
    }
    $stepIds = @($components | ForEach-Object { $_.id })
    if ($linuxIds.Count -gt 0) { $stepIds += 'linux' }
    $global:WinDevState.EngineActive = $true
    try {
        $planned = @($Selection.Sides | ForEach-Object { [ordered]@{ id = $_.Id; component = $_.Component; side = $_.Side } })
        Write-GuiEvent -Type 'PLAN' -Payload ([ordered]@{
                components = $stepIds; items = $planned; mode = $Context.Mode; dryRun = $Context.DryRun
            })
        $label = $Context.Mode
        if ($Context.DryRun) { $label += ', dry run' }
        Write-LogInfo "WinDev Bootstrap ($label): $($planned.Count) items in $($stepIds.Count) steps"
        Write-LogInfo "Projects: $($Context.ProjectsDir)   Tools: $($Context.ToolsBin)   Architecture: $($Context.Architecture)"
        if (-not $Context.IsAdmin -and @($Selection.Items | Where-Object { $_.requiresAdmin -and $windowsIds -contains $_.id }).Count -gt 0) {
            Write-LogWarn 'Not running as administrator. Items that need it will be reported and left alone.'
        }

        if (Test-OtherUserContext -Context $Context) {
            $owner = Get-SessionUser
            $name = 'the signed-in user'
            if ($null -ne $owner) { $name = $owner.Name }
            Write-LogWarn "This run is elevated as $([Environment]::UserName), not as $name. Only items that need administrator rights will be done. For the rest, run again without administrator rights."
        }
        $homePath = "$($env:HOMEDRIVE)$($env:HOMEPATH)"
        if ((Test-IsWindows) -and -not $env:HOME -and $homePath -and -not (Test-Path -LiteralPath $homePath)) {
            Write-LogWarn "Your home folder $homePath cannot be reached from this terminal, which is common when running as administrator. Git settings will go to $(Get-GitHome) instead."
        }

        $index = 0
        $steps = @()
        foreach ($component in $components) {
            $index++
            $Context.Component = $component
            $Context.Items = @($Selection.Items | Where-Object { $_.component -eq $component.id -and $windowsIds -contains $_.id })
            $status = Invoke-ComponentStep -Context $Context -Index $index -Total $stepIds.Count
            $steps += [ordered]@{ id = $component.id; status = $status }
        }
        $linuxStatus = ''
        if ($linuxIds.Count -gt 0) {
            $linuxStatus = Invoke-LinuxStep -Context $Context -Items @($Selection.Items | Where-Object { $linuxIds -contains $_.id }) -Index $stepIds.Count -Total $stepIds.Count
            $steps += [ordered]@{ id = 'linux'; status = $linuxStatus }
        }

        $results = @($state.Results)
        $exitCode = Get-RunExitCode -Results $results -RebootRequired $state.RebootRequired -StepFailed ($linuxStatus -eq 'failed')
        $backupDir = $null
        if (-not $Context.DryRun -and (Test-Path -LiteralPath $Context.BackupDir)) { $backupDir = $Context.BackupDir }
        if ($reportPath) {
            $report = [ordered]@{
                schemaVersion = 1; startedAt = $started.ToString('o'); finishedAt = (Get-Date).ToUniversalTime().ToString('o')
                mode = $Context.Mode; exitCode = $exitCode; rebootRequired = $state.RebootRequired; config = $Context.Config
                counts = Get-StatusCount -Results $results; components = $steps; items = $results; logPath = $logPath; backupDir = $backupDir
                changes = Get-RunChange -Context $Context; linux = $state['Linux']
            }
            [System.IO.File]::WriteAllText($reportPath, (ConvertTo-AsciiJson -InputObject $report))
        }
        Write-RunSummary -Context $Context -Selection $Selection -ReportPath $reportPath
        Write-GuiEvent -Type 'SUMMARY' -Payload ([ordered]@{
                exitCode = $exitCode; rebootRequired = $state.RebootRequired; counts = Get-StatusCount -Results $results
                reportPath = $reportPath; logPath = $logPath; backupDir = $backupDir
            })
        return $exitCode
    } finally {
        $global:WinDevState.EngineActive = $false
        $global:WinDevState.LogPath = $null
    }
}

function Write-CatalogListing {
    <# .SYNOPSIS Prints every component, item and profile for -ListItems. #>
    param([Parameter(Mandatory = $true)][PSCustomObject]$Catalog)
    foreach ($component in $Catalog.components) {
        Write-Host ''
        Write-Host "$($component.id) - $($component.name)" -ForegroundColor White
        foreach ($item in @($Catalog.items | Where-Object { $_.component -eq $component.id })) {
            $mark = ' '
            if ($item.default) { $mark = '*' }
            $place = ''
            if ($item.place -eq 'wsl-mode') { $place = ' (only with -ToolsIn wsl)' }
            if ($item.place -eq 'windows-mode') { $place = ' (not with -ToolsIn wsl)' }
            Write-Host ('  {0} {1,-22} {2}{3}' -f $mark, $item.id, $item.description, $place)
        }
    }
    Write-Host ''
    Write-Host '* selected when its component is selected. Add others with -IncludeItems.'
    Write-Host ''
    Write-Host 'Profiles' -ForegroundColor White
    foreach ($catalogProfile in $Catalog.profiles) {
        Write-Host ('  {0,-10} {1}' -f $catalogProfile.id, $catalogProfile.description)
        Write-Host ('  {0,-10} {1}' -f '', ($catalogProfile.components -join ', '))
    }
}
