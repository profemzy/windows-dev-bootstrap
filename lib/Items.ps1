# The life of one catalog item: detect, install or update, verify, record. Loaded by Common.ps1.

function Get-OptionalValue {
    <# .SYNOPSIS A property or key, or $null when it does not exist. Safe under StrictMode. #>
    param(
        [AllowNull()]$InputObject,
        [Parameter(Mandatory = $true)][string]$Name
    )
    if ($null -eq $InputObject) { return $null }
    if ($InputObject -is [System.Collections.IDictionary]) {
        if ($InputObject.Contains($Name)) { return $InputObject[$Name] }
        return $null
    }
    $property = $InputObject.PSObject.Properties[$Name]
    if ($null -eq $property) { return $null }
    return $property.Value
}

function Get-RunState {
    # The part of the context that collects results. Created on demand so a hand-made context also works.
    param([Parameter(Mandatory = $true)][PSCustomObject]$Context)
    if ($null -eq (Get-OptionalValue -InputObject $Context -Name 'State')) {
        $state = @{ Results = (New-Object System.Collections.ArrayList); RebootRequired = $false }
        $Context | Add-Member -MemberType NoteProperty -Name 'State' -Value $state -Force
    }
    return $Context.State
}

function Set-RebootRequired {
    <# .SYNOPSIS Records that Windows must restart before the current work is complete. #>
    param(
        [Parameter(Mandatory = $true)][PSCustomObject]$Context,
        [string]$Reason = ''
    )
    (Get-RunState -Context $Context).RebootRequired = $true
    $suffix = ''
    if ($Reason) { $suffix = " ($Reason)" }
    Write-LogWarn "Windows needs a restart$suffix."
}

function Get-ItemPresence {
    <#
    .SYNOPSIS
        Looks for an item using its catalog check, then its install method. Returns { Present; Path; Version }.
        Present is $null when there is no way to tell.
    #>
    param(
        [Parameter(Mandatory = $true)][PSCustomObject]$Context,
        [Parameter(Mandatory = $true)][PSCustomObject]$Item,
        [switch]$Fresh
    )
    $result = [PSCustomObject]@{ Present = $null; Path = $null; Version = $null }
    $command = Get-OptionalValue -InputObject $Item.check -Name 'command'
    $paths = @(Get-OptionalValue -InputObject $Item.check -Name 'paths' | Where-Object { $_ })
    $method = Get-OptionalValue -InputObject $Item.install -Name 'method'

    if ($command) {
        $result.Present = $false
        $found = Get-CommandPath -Name $command
        if ($found) { $result.Present = $true; $result.Path = $found }
    }
    if (-not $result.Present) {
        foreach ($path in $paths) {
            $result.Present = $false
            $expanded = [Environment]::ExpandEnvironmentVariables($path)
            # A variable that is not defined on this PC stays as %NAME%.
            if ($expanded -notmatch '%[^%\\]+%' -and (Test-Path -LiteralPath $expanded)) {
                $result.Present = $true; $result.Path = $expanded
                break
            }
        }
    }
    if ($method -eq 'github' -and -not $result.Present) {
        $target = Get-ToolBinaryPath -Context $Context -Binary $Item.install.binary
        $result.Present = [bool](Test-Path -LiteralPath $target)
        if ($result.Present) { $result.Path = $target }
    }
    if ($method -eq 'winget') {
        if (-not $result.Present) {
            # Installed but not on PATH still counts, and WinGet would refuse to install it again anyway.
            $listed = Test-WinGetPackageInstalled -Context $Context -Id $Item.install.id -Source (Get-OptionalValue -InputObject $Item.install -Name 'source') -Fresh:$Fresh
            # A WinGet that is there but gives no answer leaves the question open. Without WinGet, it is not installed.
            if ($null -ne $listed) { $result.Present = $listed }
            elseif ((Initialize-WinGet -Context $Context).Available) { $result.Present = $null }
        }
        if ($result.Present -and -not $Fresh) {
            $map = Get-WinGetInstalledPackage -Context $Context
            if ($null -ne $map -and $map.ContainsKey($Item.install.id)) { $result.Version = $map[$Item.install.id] }
        }
    }
    if ($method -eq 'npm' -and $null -eq $result.Present) {
        $result.Present = ($null -ne (Get-NpmPackageVersion -Package $Item.install.package))
    }
    if ($result.Path -and -not $result.Version -and $result.Path -match '\.exe$' -and (Test-Path -LiteralPath $result.Path)) {
        $fileVersion = [System.Diagnostics.FileVersionInfo]::GetVersionInfo($result.Path).ProductVersion
        if ($fileVersion -and $fileVersion -notmatch '^0(\.0)*$') { $result.Version = $fileVersion.Trim() }
    }
    return $result
}

function Invoke-InstallSpec {
    # Runs a catalog 'install' object, then its fallback when it fails.
    param(
        [Parameter(Mandatory = $true)][PSCustomObject]$Context,
        [Parameter(Mandatory = $true)]$Spec,
        [switch]$Update
    )
    $get = { param($name) [string](Get-OptionalValue -InputObject $Spec -Name $name) }
    $method = & $get 'method'
    try {
        switch ($method) {
            'winget' {
                $result = Install-WinGetPackage -Context $Context -Id $Spec.id -Source (& $get 'source') -Scope (& $get 'scope') -Override (& $get 'override') -Update:$Update
            }
            'github' {
                $result = Install-GitHubBinary -Context $Context -Repo $Spec.repo -Binary $Spec.binary -Assets $Spec.assets -Checksums $Spec.checksums -Update:$Update
            }
            'script' { $result = Install-FromScriptUrl -Context $Context -Url $Spec.url -Update:$Update }
            'npm' { $result = Install-NpmPackage -Context $Context -Package $Spec.package -Update:$Update }
            default { throw "Install method '$method' needs an -Install block in the component's script." }
        }
    } catch {
        $result = New-ItemResult -Status failed -Message $_.Exception.Message
    }
    $fallback = Get-OptionalValue -InputObject $Spec -Name 'fallback'
    if ($result.Status -eq 'failed' -and $null -ne $fallback) {
        Write-LogWarn "$($result.Message) Trying the fallback ($($fallback.method))."
        return (Invoke-InstallSpec -Context $Context -Spec $fallback -Update:$Update)
    }
    return $result
}

function Invoke-ItemBlock {
    # Runs a component script's block. Logs any text it emits, and returns the last { Status } object, else the
    # last value. The odd names matter: blocks see their callers' variables, and must not see ours instead.
    param([Parameter(Mandatory = $true)][scriptblock]$WinDevBlock)
    $windevOutput = @(& $WinDevBlock)
    $windevLast = $null
    foreach ($windevValue in $windevOutput) {
        if ($windevValue -is [string]) { Write-LogLine -Line "    $windevValue" }
        if ($null -ne (Get-OptionalValue -InputObject $windevValue -Name 'Status')) { return $windevValue }
        $windevLast = $windevValue
    }
    return $windevLast
}

function Complete-CatalogItem {
    # Records one result, logs it and tells the app.
    param(
        [Parameter(Mandatory = $true)][PSCustomObject]$Context,
        [Parameter(Mandatory = $true)][PSCustomObject]$Item,
        [Parameter(Mandatory = $true)][string]$Status,
        [AllowNull()][AllowEmptyString()][string]$Message = '',
        [ValidateSet('windows', 'wsl')][string]$Side = 'windows'
    )
    [void](Get-RunState -Context $Context).Results.Add([PSCustomObject][ordered]@{
            id = $Item.id; component = $Item.component; side = $Side; status = $Status; message = $Message
        })
    # The id is what the lines of the Linux installer around it say.
    $label = $Item.name
    if ($Side -eq 'wsl') { $label = "$($Item.id) (Linux)" }
    $detail = ''
    if ($Message) { $detail = " - $Message" }
    switch ($Status) {
        'failed' { Write-LogError "${label}: failed$detail" }
        'needs-admin' { Write-LogWarn "${label}: needs administrator rights$detail" }
        'planned' { Write-LogDryRun "$label$detail" }
        'skipped' { Write-LogInfo "${label}: skipped$detail" }
        default { Write-LogSuccess "${label}: $($Status -replace '-', ' ')$detail" }
    }
    Write-GuiEvent -Type 'ITEM_DONE' -Payload ([ordered]@{ id = $Item.id; component = $Item.component; side = $Side; status = $Status; message = $Message })
}

function Invoke-CatalogItem {
    <#
    .SYNOPSIS
        Runs one item from start to finish and records exactly one result. Never throws, returns nothing.
    .DESCRIPTION
        1. Detect. Already there: 'already-present' (or go on to update it, in update mode).
        2. Needs admin rights this run does not have: 'needs-admin'. Dry run: 'planned'.
        3. Install or update. A throw, or a returned { Status = 'failed' }, becomes 'failed'.
        4. Detect again. 'installed' is reported only when the item is really there, or when the block called
           Set-RebootRequired and it cannot be there yet.
    .PARAMETER Install
        How to install a builtin item. Overrides the catalog method when both exist. It may return
        New-ItemResult to choose the status itself, for example 'skipped' with a reason. Any other output is
        ignored, including the booleans the file helpers return.
    .PARAMETER Test
        Read-only check for whether the item is already in place. Replaces the catalog check. Returns a
        boolean, or New-ItemResult 'skipped' "why" when the item does not apply to this PC or configuration.
        Every setting needs one, since that is also how an audit sees it.
    .PARAMETER Update
        How to update an item that is already there. Without it, catalog methods upgrade themselves and
        builtin items are left as they are.
    .EXAMPLE
        Invoke-CatalogItem -Context $Context -Item $item
    #>
    param(
        [Parameter(Mandatory = $true)][PSCustomObject]$Context,
        [Parameter(Mandatory = $true)][PSCustomObject]$Item,
        [scriptblock]$Install,
        [scriptblock]$Test,
        [scriptblock]$Update
    )
    # Locals start with 'windev' because the blocks can see them. See Invoke-ItemBlock.
    $ErrorActionPreference = 'Stop'
    $windevAudit = ($Context.Mode -eq 'audit')
    if (-not $windevAudit) {
        Write-GuiEvent -Type 'ITEM_START' -Payload ([ordered]@{ id = $Item.id; component = $Item.component; side = 'windows' })
        Write-LogLine -Line ''
        Write-LogInfo $Item.name
    }

    $windevSeen = [PSCustomObject]@{ Present = $null; Path = $null; Version = $null }
    $windevVerdict = $null
    # Every probe and change below would read and write the administrator's profile instead of the user's.
    $windevWrongAccount = ((Test-OtherUserContext -Context $Context) -and -not $Item.requiresAdmin)
    try {
        if ($windevWrongAccount) {
            $windevVerdict = New-ItemResult -Status skipped -Message 'This belongs to your own account, but the run is elevated with a different one. Run again without administrator rights to set it up.'
        } elseif ($Test) {
            $windevAnswer = Invoke-ItemBlock -WinDevBlock $Test
            if ($null -ne (Get-OptionalValue -InputObject $windevAnswer -Name 'Status')) { $windevVerdict = $windevAnswer }
            else { $windevSeen.Present = [bool]$windevAnswer }
        } else {
            $windevSeen = Get-ItemPresence -Context $Context -Item $Item
        }
    } catch {
        Write-LogWarn "Could not check $($Item.name): $($_.Exception.Message)"
    }

    if ($windevAudit) {
        $windevStatus = 'unknown'
        if ($windevSeen.Present -eq $true) { $windevStatus = 'installed' }
        if ($windevSeen.Present -eq $false) { $windevStatus = 'missing' }
        [void](Get-RunState -Context $Context).Results.Add([PSCustomObject][ordered]@{
                id = $Item.id; side = 'windows'; status = $windevStatus; version = $windevSeen.Version; path = $windevSeen.Path
            })
        return
    }
    if ($null -ne $windevVerdict) {
        Complete-CatalogItem -Context $Context -Item $Item -Status $windevVerdict.Status -Message $windevVerdict.Message
        return
    }

    $windevUpdating = ($Context.Mode -eq 'update')
    $windevBuiltin = ((Get-OptionalValue -InputObject $Item.install -Name 'method') -eq 'builtin')
    if ($windevSeen.Present -and (-not $windevUpdating -or (-not $Update -and $windevBuiltin))) {
        Complete-CatalogItem -Context $Context -Item $Item -Status 'already-present' -Message $windevSeen.Version
        return
    }
    if ($windevUpdating -and -not $windevSeen.Present) {
        Complete-CatalogItem -Context $Context -Item $Item -Status 'skipped' -Message 'Not found, so there is nothing to update.'
        return
    }
    if ($Item.requiresAdmin -and -not $Context.IsAdmin) {
        Complete-CatalogItem -Context $Context -Item $Item -Status 'needs-admin' -Message 'Run again as administrator to complete this.'
        return
    }

    $windevWork = $Install
    if ($windevUpdating) { $windevWork = $Update }
    if ($Context.DryRun) {
        if ($windevWork -or $windevBuiltin) {
            $windevPlan = New-ItemResult -Status planned -Message $(if ($windevUpdating) { 'Would update.' } else { 'Would set up.' })
        } else {
            $windevPlan = Invoke-InstallSpec -Context $Context -Spec $Item.install -Update:$windevUpdating
        }
        Complete-CatalogItem -Context $Context -Item $Item -Status $windevPlan.Status -Message $windevPlan.Message
        return
    }

    $windevRunState = Get-RunState -Context $Context
    $windevRebootBefore = $windevRunState.RebootRequired
    $windevRunState.RebootRequired = $false
    $windevResult = $null
    try {
        if ($windevWork) {
            $windevReturned = Invoke-ItemBlock -WinDevBlock $windevWork
            if ($null -ne (Get-OptionalValue -InputObject $windevReturned -Name 'Status')) { $windevResult = $windevReturned }
        } else {
            $windevResult = Invoke-InstallSpec -Context $Context -Spec $Item.install -Update:$windevUpdating
        }
        if ($null -eq $windevResult) {
            $windevResult = New-ItemResult -Status $(if ($windevUpdating) { 'updated' } else { 'installed' })
        }
        if ($windevResult.Status -in @('installed', 'updated', 'already-present') -and -not $windevRunState.RebootRequired) {
            Update-SessionPath
            $windevConfirmed = $null
            if ($Test) {
                $windevAnswer = Invoke-ItemBlock -WinDevBlock $Test
                $windevConfirmed = [bool]$windevAnswer -and $null -eq (Get-OptionalValue -InputObject $windevAnswer -Name 'Status')
            } else {
                $windevConfirmed = (Get-ItemPresence -Context $Context -Item $Item -Fresh).Present
            }
            if ($windevConfirmed -ne $true) {
                $windevResult = New-ItemResult -Status failed -Message 'The installation reported success, but the item could not be found afterwards. Open a new terminal and run again to check.'
            }
        }
    } catch {
        $windevResult = New-ItemResult -Status failed -Message $_.Exception.Message
    } finally {
        $windevRunState.RebootRequired = ($windevRunState.RebootRequired -or $windevRebootBefore)
    }
    Complete-CatalogItem -Context $Context -Item $Item -Status $windevResult.Status -Message $windevResult.Message
}
