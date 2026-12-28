# The catalog, the config file, and resolving a selection from both. Loaded by Common.ps1.
# The rules are in docs/ARCHITECTURE.md. The desktop app implements them too; tests/fixtures/ keeps them equal.

function Add-MissingProperty {
    param(
        [Parameter(Mandatory = $true)][PSCustomObject]$InputObject,
        [Parameter(Mandatory = $true)][System.Collections.IDictionary]$Defaults
    )
    foreach ($name in $Defaults.Keys) {
        $property = $InputObject.PSObject.Properties[$name]
        if ($null -eq $property) {
            $InputObject | Add-Member -MemberType NoteProperty -Name $name -Value $Defaults[$name]
        } elseif ($null -eq $property.Value -and $Defaults[$name] -is [array]) {
            $property.Value = $Defaults[$name]
        }
    }
}

function Import-Catalog {
    <#
    .SYNOPSIS
        Reads the catalog, puts components in order, and fills in optional fields so StrictMode code is safe.
    #>
    param([Parameter(Mandatory = $true)][string]$Path)
    $text = Read-TextFile -Path $Path
    if ($null -eq $text) { throw "The catalog is missing: $Path. Download the complete repository or reinstall the app." }
    try {
        $catalog = ConvertFrom-Json -InputObject $text
    } catch {
        throw "The catalog is not valid JSON ($Path): $($_.Exception.Message)"
    }
    if ((Get-OptionalValue -InputObject $catalog -Name 'schemaVersion') -ne 1) {
        throw "This version of the tool cannot read the catalog at $Path (it expects schemaVersion 1)."
    }
    foreach ($item in $catalog.items) {
        Add-MissingProperty -InputObject $item -Defaults ([ordered]@{
                kind = 'tool'; description = ''; group = ''; default = $false; requiresAdmin = $false; check = $null
                homepage = $null; exclusiveGroup = $null; requires = @(); auth = $null
            })
        Add-MissingProperty -InputObject $item.install -Defaults ([ordered]@{
                id = $null; source = $null; scope = $null; override = $null; repo = $null; binary = $null
                assets = $null; checksums = $null; url = $null; package = $null; fallback = $null
            })
    }
    foreach ($catalogProfile in $catalog.profiles) {
        Add-MissingProperty -InputObject $catalogProfile -Defaults @{ items = @(); excludeItems = @() }
    }
    $catalog.components = @($catalog.components | Sort-Object -Property order)
    return $catalog
}

function Get-InstallSpecProblem {
    param([Parameter(Mandatory = $true)][string]$Label, [AllowNull()]$Spec)
    $required = @{
        winget = @('id'); github = @('repo', 'binary', 'assets', 'checksums'); script = @('url'); npm = @('package'); builtin = @()
    }
    $method = Get-OptionalValue -InputObject $Spec -Name 'method'
    if (-not $method -or -not $required.ContainsKey($method)) { return "${Label}: unknown install method '$method'" }
    foreach ($field in $required[$method]) {
        if (-not (Get-OptionalValue -InputObject $Spec -Name $field)) { "${Label}: $method install needs '$field'" }
    }
    $patterns = @(Get-OptionalValue -InputObject $Spec -Name 'checksums')
    $assets = Get-OptionalValue -InputObject $Spec -Name 'assets'
    if ($method -eq 'github') {
        if (-not (Get-OptionalValue -InputObject $assets -Name 'x64')) { "${Label}: github install needs an x64 asset pattern" }
        $patterns += @(Get-OptionalValue -InputObject $assets -Name 'x64') + @(Get-OptionalValue -InputObject $assets -Name 'arm64')
    }
    foreach ($pattern in ($patterns | Where-Object { $_ })) {
        try { [void](New-Object regex $pattern) } catch { "${Label}: invalid regex '$pattern'" }
    }
    $url = Get-OptionalValue -InputObject $Spec -Name 'url'
    if ($url -and $url -notmatch '^https://') { "${Label}: url must use https" }
    $fallback = Get-OptionalValue -InputObject $Spec -Name 'fallback'
    if ($null -ne $fallback) { Get-InstallSpecProblem -Label "$Label fallback" -Spec $fallback }
}

function Get-CatalogProblem {
    <#
    .SYNOPSIS
        Checks an imported catalog against the schema. Returns one string per problem, nothing when it is sound.
    #>
    param([Parameter(Mandatory = $true)][PSCustomObject]$Catalog)
    $componentIds = @($Catalog.components | ForEach-Object { $_.id })
    $itemIds = @($Catalog.items | ForEach-Object { $_.id })
    foreach ($set in @(@('component', $componentIds), @('item', $itemIds), @('profile', @($Catalog.profiles | ForEach-Object { $_.id })))) {
        foreach ($group in @($set[1] | Group-Object | Where-Object { $_.Count -gt 1 })) { "duplicate $($set[0]) id '$($group.Name)'" }
        foreach ($id in $set[1]) { if ($id -cnotmatch '^[a-z0-9-]+$') { "$($set[0]) id '$id' must use only a-z, 0-9 and -" } }
    }
    foreach ($group in @($Catalog.components | Group-Object -Property order | Where-Object { $_.Count -gt 1 })) { "components share order $($group.Name)" }
    foreach ($component in $Catalog.components) {
        foreach ($field in @('name', 'category', 'description', 'script')) {
            if (-not (Get-OptionalValue -InputObject $component -Name $field)) { "component $($component.id): missing '$field'" }
        }
        if ($component.category -notin @('Core', 'Languages', 'DevOps & SRE', 'Editors & AI')) { "component $($component.id): unknown category '$($component.category)'" }
    }
    foreach ($item in $Catalog.items) {
        $label = "item $($item.id)"
        if ($componentIds -notcontains $item.component) { "${label}: unknown component '$($item.component)'" }
        if ($item.kind -notin @('tool', 'setting')) { "${label}: unknown kind '$($item.kind)'" }
        foreach ($field in @('name', 'description', 'group')) { if (-not $item.$field) { "${label}: missing '$field'" } }
        foreach ($required in $item.requires) { if ($itemIds -notcontains $required) { "${label}: requires unknown item '$required'" } }
        foreach ($path in @(Get-OptionalValue -InputObject $item.check -Name 'paths' | Where-Object { $_ })) {
            if ($path -match '\$env:') { "${label}: check path must use %VAR%: $path" }
        }
        if ($null -ne $item.auth -and -not (Get-OptionalValue -InputObject $item.auth -Name 'command')) { "${label}: auth needs a command" }
        Get-InstallSpecProblem -Label $label -Spec $item.install
    }
    foreach ($group in @($Catalog.items | Where-Object { $_.exclusiveGroup -and $_.default } | Group-Object -Property exclusiveGroup | Where-Object { $_.Count -gt 1 })) {
        "exclusive group '$($group.Name)' has more than one default"
    }
    foreach ($catalogProfile in $Catalog.profiles) {
        foreach ($id in $catalogProfile.components) { if ($componentIds -notcontains $id) { "profile $($catalogProfile.id): unknown component '$id'" } }
        foreach ($id in (@($catalogProfile.items) + @($catalogProfile.excludeItems))) { if ($itemIds -notcontains $id) { "profile $($catalogProfile.id): unknown item '$id'" } }
    }
}

function Get-DefaultConfig {
    <# .SYNOPSIS The config used when neither the file nor the command line says otherwise. #>
    return [ordered]@{
        schemaVersion = 1; profile = 'dev'; components = @(); skip = @(); includeItems = @(); excludeItems = @()
        devDrive = 'auto'; projectsDir = ''; wslVersion = 2; distroName = 'Ubuntu'; nodeVersion = 'lts'
        pythonVersion = '3.13'; gitUserName = ''; gitUserEmail = ''; bundlePath = ''
    }
}

function ConvertTo-IdList {
    # Accepts 'a,b', @('a', 'b') and @('a,b'): "powershell -File" passes arrays as one string.
    param([AllowNull()]$Value)
    $ids = New-Object System.Collections.Generic.List[string]
    foreach ($entry in @($Value)) {
        foreach ($part in ([string]$entry -split ',')) {
            $id = $part.Trim().ToLowerInvariant()
            if ($id -and -not $ids.Contains($id)) { $ids.Add($id) }
        }
    }
    return , [string[]]$ids.ToArray()
}

function Resolve-Config {
    <#
    .SYNOPSIS
        Combines defaults, an optional config file and explicit parameters, in rising precedence. Throws on
        invalid values; warns about unknown fields.
    .PARAMETER Explicit
        Only the settings given on the command line, keyed by contract field name.
    #>
    param(
        [AllowEmptyString()][string]$ConfigFile = '',
        [System.Collections.IDictionary]$Explicit = @{}
    )
    $config = Get-DefaultConfig
    $sources = @()
    if ($ConfigFile) {
        $ConfigFile = ConvertTo-FullPath -Path $ConfigFile
        $text = Read-TextFile -Path $ConfigFile
        if ($null -eq $text) { throw "Config file not found: $ConfigFile" }
        try { $parsed = ConvertFrom-Json -InputObject $text } catch { throw "Config file is not valid JSON ($ConfigFile): $($_.Exception.Message)" }
        if ($text.TrimStart() -notmatch '^\{') { throw "Config file must hold one JSON object: $ConfigFile" }
        $fromFile = [ordered]@{}
        foreach ($property in $parsed.PSObject.Properties) {
            if (-not $config.Contains($property.Name)) {
                Write-LogWarn "Ignoring unknown setting '$($property.Name)' in $ConfigFile"
            } elseif ($null -ne $property.Value) {
                $fromFile[$property.Name] = $property.Value
            }
        }
        if ($fromFile.Contains('schemaVersion') -and $fromFile['schemaVersion'] -ne 1) {
            throw "Config file has schemaVersion $($fromFile['schemaVersion']), but this version of the tool reads 1: $ConfigFile"
        }
        # An explicit -Profile means that profile, not the component list saved in the file.
        if ($Explicit.Contains('profile') -and -not $Explicit.Contains('components')) { $fromFile.Remove('components') }
        # A bundle named in a shared file is found next to that file.
        if ($fromFile.Contains('bundlePath') -and $fromFile['bundlePath'] -is [string] -and $fromFile['bundlePath'].Trim()) {
            $fromFile['bundlePath'] = ConvertTo-FullPath -Path $fromFile['bundlePath'].Trim() -Base (Split-Path -Parent $ConfigFile)
        }
        $sources += $fromFile
    }
    $sources += $Explicit

    foreach ($source in $sources) {
        foreach ($name in @($source.Keys)) {
            $value = $source[$name]
            if ($name -in @('components', 'skip', 'includeItems', 'excludeItems')) {
                $config[$name] = ConvertTo-IdList -Value $value
            } elseif ($name -in @('schemaVersion', 'wslVersion')) {
                $number = 0
                if (-not [int]::TryParse([string]$value, [ref]$number)) { throw "Setting '$name' must be a number, not '$value'." }
                $config[$name] = $number
            } else {
                if ($value -isnot [string] -and $value -isnot [ValueType]) { throw "Setting '$name' must be text." }
                $config[$name] = ([string]$value).Trim()
            }
        }
    }

    $defaults = Get-DefaultConfig
    foreach ($name in @('profile', 'devDrive', 'distroName', 'nodeVersion', 'pythonVersion')) {
        if (-not $config[$name]) { $config[$name] = $defaults[$name] }
    }
    $config['profile'] = $config['profile'].ToLowerInvariant()
    if ($config['wslVersion'] -notin @(1, 2)) { throw "Setting 'wslVersion' must be 1 or 2, not '$($config['wslVersion'])'." }
    if ($config['devDrive'] -in @('auto', 'none')) { $config['devDrive'] = $config['devDrive'].ToLowerInvariant() }
    else { $config['devDrive'] = ConvertTo-DriveLetter -Drive $config['devDrive'] }
    foreach ($name in @('distroName', 'nodeVersion', 'pythonVersion')) {
        # These end up as program arguments.
        if ($config[$name] -notmatch '^[A-Za-z0-9][A-Za-z0-9._+-]*$') { throw "Setting '$name' is not valid: '$($config[$name])'." }
    }
    if ($config['bundlePath']) { $config['bundlePath'] = ConvertTo-FullPath -Path $config['bundlePath'] }
    if ($config['projectsDir']) {
        $config['projectsDir'] = [Environment]::ExpandEnvironmentVariables($config['projectsDir'])
        if (-not [System.IO.Path]::IsPathRooted($config['projectsDir'])) { throw "Setting 'projectsDir' must be a full path, not '$($config['projectsDir'])'." }
    }
    return [PSCustomObject]$config
}

function Resolve-Selection {
    <#
    .SYNOPSIS
        Applies a config to the catalog. Returns { Components; Items } in catalog order; throws on unknown ids
        and on two explicitly included items of one exclusive group.
    .PARAMETER Config
        Needs profile, components, skip, includeItems and excludeItems.
    #>
    param(
        [Parameter(Mandatory = $true)][PSCustomObject]$Catalog,
        [Parameter(Mandatory = $true)][PSCustomObject]$Config
    )
    $componentIds = @($Catalog.components | ForEach-Object { $_.id })
    $itemsById = @{}
    foreach ($item in $Catalog.items) { $itemsById[$item.id] = $item }

    foreach ($name in @('components', 'skip')) {
        foreach ($id in $Config.$name) {
            if ($componentIds -notcontains $id) { throw "Unknown component '$id' in '$name'. Valid ids: $($componentIds -join ', ')" }
        }
    }
    foreach ($name in @('includeItems', 'excludeItems')) {
        foreach ($id in $Config.$name) {
            if (-not $itemsById.ContainsKey($id)) { throw "Unknown item '$id' in '$name'. Run Install-All.ps1 -ListItems to see every id." }
        }
    }
    $catalogProfile = $Catalog.profiles | Where-Object { $_.id -eq $Config.profile } | Select-Object -First 1
    if ($null -eq $catalogProfile) { throw "Unknown profile '$($Config.profile)'. Valid profiles: $(($Catalog.profiles | ForEach-Object { $_.id }) -join ', ')" }

    # 1. Components.
    $fromProfile = (@($Config.components).Count -eq 0)
    $wanted = @($Config.components)
    if ($fromProfile) { $wanted = @($catalogProfile.components) }
    $components = @{}
    foreach ($id in $wanted) { if ($Config.skip -notcontains $id) { $components[$id] = $true } }

    # 2. Default items, and the profile's own list. A skipped component stays skipped.
    $selected = @{}
    foreach ($item in $Catalog.items) { if ($item.default -and $components.ContainsKey($item.component)) { $selected[$item.id] = $true } }
    if ($fromProfile) {
        foreach ($id in $catalogProfile.items) { if ($Config.skip -notcontains $itemsById[$id].component) { $selected[$id] = $true } }
        foreach ($id in $catalogProfile.excludeItems) { $selected.Remove($id) }
    }

    # 3. The user's own choices.
    foreach ($id in $Config.includeItems) { $selected[$id] = $true }
    foreach ($id in $Config.excludeItems) { $selected.Remove($id) }
    $explicit = @($Config.includeItems | Where-Object { $Config.excludeItems -notcontains $_ })

    # 4. Exclusive groups, then requirements, then the groups again in case a requirement joined one.
    foreach ($pass in 1, 2) {
        $grouped = @($Catalog.items | Where-Object { $_.exclusiveGroup -and $selected.ContainsKey($_.id) } | Group-Object -Property exclusiveGroup)
        foreach ($group in $grouped) {
            $chosen = @($group.Group | Where-Object { $explicit -contains $_.id })
            if ($chosen.Count -gt 1) { throw "Choose only one of: $(($chosen | ForEach-Object { $_.id }) -join ', ')" }
            if ($chosen.Count -eq 0) { $chosen = @($group.Group[0]) }
            foreach ($item in $group.Group) { if ($item.id -ne $chosen[0].id) { $selected.Remove($item.id) } }
        }
        if ($pass -eq 2) { break }
        $queue = New-Object System.Collections.Queue
        foreach ($id in @($selected.Keys)) { $queue.Enqueue($id) }
        while ($queue.Count -gt 0) {
            foreach ($id in $itemsById[$queue.Dequeue()].requires) {
                if (-not $selected.ContainsKey($id)) { $selected[$id] = $true; $queue.Enqueue($id) }
            }
        }
    }

    $items = @($Catalog.items | Where-Object { $selected.ContainsKey($_.id) })
    foreach ($item in $items) { $components[$item.component] = $true }
    return [PSCustomObject]@{
        Components = @($Catalog.components | Where-Object { $components.ContainsKey($_.id) })
        Items      = $items
    }
}
