# WinGet, GitHub releases, vendor scripts and npm. Loaded by Common.ps1.
# Every Install-* function returns exactly one { Status; Message } object.

function New-ItemResult {
    <# .SYNOPSIS Builds the { Status; Message } object that installers return. #>
    param(
        [Parameter(Mandatory = $true)]
        [ValidateSet('installed', 'updated', 'already-present', 'planned', 'needs-admin', 'skipped', 'failed')]
        [string]$Status,
        [AllowEmptyString()][string]$Message = ''
    )
    return [PSCustomObject]@{ Status = $Status; Message = $Message }
}

# --- Downloads -------------------------------------------------------------------------------------------

function Enable-ModernTls {
    # Windows PowerShell 5.1 may still default to TLS 1.0, which most hosts refuse.
    if ($PSVersionTable.PSVersion.Major -lt 6) {
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    }
}

function Save-WebFile {
    <# .SYNOPSIS Downloads an HTTPS URL to a file, trying three times. Throws on failure. #>
    param(
        [Parameter(Mandatory = $true)][string]$Uri,
        [Parameter(Mandatory = $true)][string]$OutFile
    )
    if ($Uri -notmatch '^https://') { throw "Refusing to download over an insecure connection: $Uri" }
    Enable-ModernTls
    $ProgressPreference = 'SilentlyContinue'   # The 5.1 progress bar slows downloads down enormously.
    for ($attempt = 1; $true; $attempt++) {
        try {
            Invoke-WebRequest -Uri $Uri -OutFile $OutFile -UseBasicParsing -ErrorAction Stop
            return
        } catch {
            if ($attempt -ge 3) { throw "Could not download ${Uri}: $($_.Exception.Message)" }
            Write-LogWarn "Download failed, trying again: $($_.Exception.Message)"
            Start-Sleep -Seconds (2 * $attempt)
        }
    }
}

function New-TempFolder {
    $path = Join-Path ([System.IO.Path]::GetTempPath()) ('windev-' + [guid]::NewGuid().ToString('N'))
    [void](New-Item -ItemType Directory -Path $path -Force)
    return $path
}

# --- WinGet ----------------------------------------------------------------------------------------------

# https://github.com/microsoft/winget-cli/blob/master/doc/windows/package-manager/winget/returnCodes.md
$script:WinGetCodes = @{
    '0'           = @('ok', '')
    '3010'        = @('reboot', 'Restart Windows to finish.')
    '1641'        = @('reboot', 'The installer started a restart.')
    '-1978335189' = @('current', 'No newer version is available.')
    '-1978335135' = @('current', 'Already installed.')
    '-1978334963' = @('current', 'Already installed.')
    '-1978334962' = @('current', 'A newer version is already installed.')
    '-1978335128' = @('current', 'The package is pinned, so it was not upgraded.')
    '-1978334967' = @('reboot', 'Restart Windows to finish.')
    '-1978334965' = @('reboot', 'The installer started a restart.')
    '-1978334966' = @('reboot-first', 'Restart Windows, then run again: the installer cannot continue until then.')
    '-1978335212' = @('not-found', 'WinGet does not know this package.')
    '-1978335216' = @('no-installer', 'There is no installer for this PC''s architecture or the requested scope.')
    '-1978335217' = @('source', 'The WinGet package source is not available.')
    '-1978335221' = @('source', 'The WinGet source list is corrupt.')
    '-1978335222' = @('source', 'The WinGet index is corrupt.')
    '-1978335169' = @('source', 'The WinGet source data failed its integrity check.')
    '-1978335163' = @('source', 'WinGet could not open its package source.')
    '-1978335157' = @('source', 'WinGet could not open its package sources.')
    '-1978335224' = @('failed', 'The installer could not be downloaded. Check the network or proxy.')
    '-1978334969' = @('failed', 'The installer needs a network connection.')
    '-1978335215' = @('failed', 'The installer does not match its published hash, so WinGet refused it. Try again later.')
    '-1978335207' = @('failed', 'This package needs administrator rights.')
    '-1978335146' = @('failed', 'This installer refuses to run as administrator. Install it from a normal terminal.')
    '-1978335174' = @('failed', 'Group policy blocks this installation.')
    '-1978334961' = @('failed', 'Your organization''s policy blocks this installation.')
    '-1978334964' = @('failed', 'The installation was cancelled.')
    '-1978334971' = @('failed', 'The disk is full.')
    '-1978334974' = @('failed', 'Another installation is in progress. Wait for it, then run again.')
    '-1978334975' = @('failed', 'The application is running. Close it, then run again.')
    '-1978334973' = @('failed', 'A file is in use. Close the application, then run again.')
    '-1978334959' = @('failed', 'The application is in use. Close it, then run again.')
    '-1978334957' = @('failed', 'This version of Windows is not supported by the package.')
}

function Resolve-WinGetExitCode {
    <# .SYNOPSIS Turns a WinGet exit code into { Kind; Message }. #>
    param([Parameter(Mandatory = $true)][int]$ExitCode)
    $known = $script:WinGetCodes["$ExitCode"]
    if ($null -ne $known) { return [PSCustomObject]@{ Kind = $known[0]; Message = $known[1] } }
    return [PSCustomObject]@{ Kind = 'failed'; Message = ('WinGet failed with exit code {0} (0x{0:X8}). See the log above.' -f $ExitCode) }
}

function Get-WinGetVersion {
    <# .SYNOPSIS The installed WinGet version, or $null when it is missing or does not run. #>
    if (-not (Test-CommandExists -Name 'winget')) { return $null }
    try {
        $probe = Invoke-Native -FilePath 'winget' -ArgumentList @('--version') -Quiet
    } catch {
        return $null
    }
    if ($probe.ExitCode -eq 0 -and $probe.Output -match '(\d+\.\d+(\.\d+)*)') { return [version]$Matches[1] }
    return $null
}

function Repair-WinGet {
    # The two repairs Microsoft documents: re-register App Installer, which a new profile may not have done yet,
    # then the Microsoft.WinGet.Client module. Both run in Windows PowerShell, where the Appx module works.
    $steps = @(
        "Add-AppxPackage -RegisterByFamilyName -MainPackage Microsoft.DesktopAppInstaller_8wekyb3d8bbwe",
        "[Net.ServicePointManager]::SecurityProtocol = 'Tls12'; Install-PackageProvider -Name NuGet -Force -Scope CurrentUser | Out-Null; Install-Module -Name Microsoft.WinGet.Client -Repository PSGallery -Scope CurrentUser -Force; Import-Module Microsoft.WinGet.Client; Repair-WinGetPackageManager -Latest"
    )
    foreach ($step in $steps) {
        $command = "`$ErrorActionPreference = 'Stop'; `$ProgressPreference = 'SilentlyContinue'; $step"
        $encoded = [Convert]::ToBase64String([System.Text.Encoding]::Unicode.GetBytes($command))
        # PowerShell 7 exports its own module path, which hides the modules Windows PowerShell needs.
        $savedModulePath = $env:PSModulePath
        try {
            if ($PSVersionTable.PSVersion.Major -ge 6) { $env:PSModulePath = $null }
            [void](Invoke-Native -FilePath 'powershell.exe' -ArgumentList @('-NoProfile', '-NonInteractive', '-OutputFormat', 'Text', '-ExecutionPolicy', 'Bypass', '-EncodedCommand', $encoded))
        } catch {
            Write-LogWarn "WinGet repair step failed: $($_.Exception.Message)"
        } finally {
            $env:PSModulePath = $savedModulePath
        }
        Update-SessionPath
        $version = Get-WinGetVersion
        if ($null -ne $version -and $version -ge [version]'1.6') { return }
    }
}

function Initialize-WinGet {
    <#
    .SYNOPSIS
        Checks WinGet once per run and repairs it when missing or too old. Returns { Available; Version; Message }.
    .DESCRIPTION
        A new PC can start without WinGet, or with one too old to read today's package source. Dry runs and
        audits only look.
    #>
    param([Parameter(Mandatory = $true)][PSCustomObject]$Context)
    if ($null -ne $global:WinDevState.WinGet) { return $global:WinDevState.WinGet }

    $version = Get-WinGetVersion
    $isStale = ($null -eq $version -or $version -lt [version]'1.6')
    if ($isStale -and -not $Context.DryRun -and (Test-IsWindows)) {
        if ($null -eq $version) { Write-LogWarn 'WinGet is not available. Trying to set it up...' }
        else { Write-LogWarn "WinGet $version is too old for the current package source. Trying to update it..." }
        Repair-WinGet
        $version = Get-WinGetVersion
    }

    $state = [PSCustomObject]@{ Available = ($null -ne $version); Version = $version; Message = '' }
    if (-not $state.Available) {
        $state.Message = "WinGet is not available. Install or update 'App Installer' from the Microsoft Store (or https://aka.ms/getwinget), open a new terminal, then run again."
        if ($Context.DryRun) { Write-LogWarn $state.Message } else { Write-LogError $state.Message }
    } elseif ($version -lt [version]'1.6') {
        Write-LogWarn "WinGet $version is old and could not be updated automatically. If installs fail, update 'App Installer' from the Microsoft Store."
    }
    $global:WinDevState.WinGet = $state
    return $state
}

function Get-WinGetQueryArgument {
    <#
    .SYNOPSIS
        The arguments that keep a WinGet query from asking a question, or $null when that cannot be ensured.
    .DESCRIPTION
        Agreements are accepted only in a run that installs something. In a dry run or an audit WinGet fails
        instead of asking, and the answer is then unknown.
    #>
    param(
        [Parameter(Mandatory = $true)][PSCustomObject]$Context,
        [Parameter(Mandatory = $true)][version]$Version
    )
    $arguments = @()
    if ($Version -ge [version]'1.4') { $arguments += '--disable-interactivity' }
    elseif ($Context.DryRun) { return $null }
    if (-not $Context.DryRun) { $arguments += '--accept-source-agreements' }
    return $arguments
}

function Get-WinGetInstalledPackage {
    <#
    .SYNOPSIS
        Every installed package WinGet recognises, as a hashtable of id to version, or $null when unknown.
    .DESCRIPTION
        One 'winget export' replaces a slow 'winget list' per item, and its JSON does not depend on the
        display language. The result is cached for the run; installs add to it.
    #>
    param([Parameter(Mandatory = $true)][PSCustomObject]$Context)
    if ($null -ne $global:WinDevState.WinGetInstalled) { return $global:WinDevState.WinGetInstalled }
    $winget = Initialize-WinGet -Context $Context
    if (-not $winget.Available -or $global:WinDevState.WinGetNoExport) { return $null }
    $quiet = Get-WinGetQueryArgument -Context $Context -Version $winget.Version
    if ($null -eq $quiet) { return $null }
    $global:WinDevState.WinGetNoExport = $true   # Until it works once: a broken export must not be retried per item.
    $folder = New-TempFolder
    try {
        $file = Join-Path $folder 'installed.json'
        # Only the 'winget' source: the Store's has terms of its own and would add nothing here.
        $arguments = @('export', '--output', $file, '--include-versions', '--source', 'winget') + $quiet
        [void](Invoke-Native -FilePath 'winget' -ArgumentList $arguments -Quiet)
        if (-not (Test-Path -LiteralPath $file)) { return $null }
        $export = ConvertFrom-Json -InputObject (Read-TextFile -Path $file)
        $map = @{}
        foreach ($source in $export.Sources) {
            foreach ($package in $source.Packages) {
                $version = $null
                if ($package.PSObject.Properties['Version']) { $version = [string]$package.Version }
                $map[[string]$package.PackageIdentifier] = $version
            }
        }
        $global:WinDevState.WinGetInstalled = $map
        return $map
    } catch {
        Write-LogWarn "Could not read the list of installed WinGet packages: $($_.Exception.Message)"
        return $null
    } finally {
        Remove-Item -LiteralPath $folder -Recurse -Force -ErrorAction SilentlyContinue
    }
}

function Test-WinGetPackageInstalled {
    <# .SYNOPSIS $true, $false, or $null when WinGet cannot say. #>
    param(
        [Parameter(Mandatory = $true)][PSCustomObject]$Context,
        [Parameter(Mandatory = $true)][string]$Id,
        [AllowEmptyString()][string]$Source = 'winget',
        [switch]$Fresh
    )
    if (-not $Source) { $Source = 'winget' }
    if (-not $Fresh) {
        $map = Get-WinGetInstalledPackage -Context $Context
        if ($null -ne $map) { return $map.ContainsKey($Id) }
    }
    $winget = Initialize-WinGet -Context $Context
    if (-not $winget.Available) { return $null }
    # When one export fails in a preview, asking again for each of 150 packages only takes time.
    if ($Context.DryRun -and $global:WinDevState.WinGetNoExport) { return $null }
    $quiet = Get-WinGetQueryArgument -Context $Context -Version $winget.Version
    if ($null -eq $quiet) { return $null }
    $list = Invoke-Native -FilePath 'winget' -ArgumentList (@('list', '--exact', '--id', $Id, '--source', $Source) + $quiet) -Quiet
    if ($list.ExitCode -eq 0) { return $true }
    if ((Resolve-WinGetExitCode -ExitCode $list.ExitCode).Kind -eq 'not-found') { return $false }
    return $null
}

function Install-WinGetPackage {
    <#
    .SYNOPSIS
        Installs (or with -Update, upgrades) one WinGet package. Returns { Status; Message }.
    .EXAMPLE
        $result = Install-WinGetPackage -Context $Context -Id 'Git.Git'
    #>
    param(
        [Parameter(Mandatory = $true)][PSCustomObject]$Context,
        [Parameter(Mandatory = $true)][string]$Id,
        [AllowEmptyString()][string]$Source = 'winget',
        [AllowEmptyString()][string]$Scope = '',
        [AllowEmptyString()][string]$Override = '',
        [switch]$Update
    )
    if (-not $Source) { $Source = 'winget' }
    $verb = 'install'
    if ($Update) { $verb = 'upgrade' }
    if ($Context.DryRun) { return (New-ItemResult -Status planned -Message "Would run: winget $verb --exact --id $Id") }
    $winget = Initialize-WinGet -Context $Context
    if (-not $winget.Available) { return (New-ItemResult -Status failed -Message $winget.Message) }

    $arguments = @($verb, '--exact', '--id', $Id, '--source', $Source, '--accept-package-agreements', '--accept-source-agreements', '--silent')
    if ($winget.Version -ge [version]'1.4') {
        $arguments += '--disable-interactivity'
        if (-not $Update) { $arguments += '--no-upgrade' }
    }
    if ($Override) { $arguments += @('--override', $Override) }
    $scopeArguments = @()
    if ($Scope) { $scopeArguments = @('--scope', $Scope) }

    Write-LogInfo "Running: winget $verb --id $Id"
    $sourceRefreshed = $false
    while ($true) {
        $run = Invoke-Native -FilePath 'winget' -ArgumentList ($arguments + $scopeArguments)
        $outcome = Resolve-WinGetExitCode -ExitCode $run.ExitCode
        if ($outcome.Kind -eq 'no-installer' -and $scopeArguments.Count -gt 0) {
            Write-LogInfo "$Id has no '$Scope' installer. Using the package's default scope."
            $scopeArguments = @()
            continue
        }
        if ($outcome.Kind -eq 'source' -and -not $sourceRefreshed) {
            Write-LogWarn "$($outcome.Message) Refreshing it and trying again."
            [void](Invoke-Native -FilePath 'winget' -ArgumentList @('source', 'update'))
            $sourceRefreshed = $true
            continue
        }
        break
    }
    Update-SessionPath
    if ($outcome.Kind -in @('ok', 'current', 'reboot') -and $null -ne $global:WinDevState.WinGetInstalled) {
        $global:WinDevState.WinGetInstalled[$Id] = $null
    }

    $done = 'installed'
    if ($Update) { $done = 'updated' }
    switch ($outcome.Kind) {
        'ok' { return (New-ItemResult -Status $done -Message '') }
        'current' { return (New-ItemResult -Status 'already-present' -Message $outcome.Message) }
        'reboot' {
            Set-RebootRequired -Context $Context -Reason $Id
            return (New-ItemResult -Status $done -Message $outcome.Message)
        }
        'reboot-first' {
            Set-RebootRequired -Context $Context -Reason $Id
            return (New-ItemResult -Status failed -Message $outcome.Message)
        }
        'not-found' {
            if ($Update) { return (New-ItemResult -Status skipped -Message 'Not installed through WinGet. Update it the way you installed it.') }
        }
    }
    return (New-ItemResult -Status failed -Message $outcome.Message)
}

# --- GitHub releases -------------------------------------------------------------------------------------

function Get-GitHubLatestRelease {
    <# .SYNOPSIS The latest release of a repository, from the GitHub API. #>
    param([Parameter(Mandatory = $true)][string]$Repo)
    Enable-ModernTls
    $headers = @{ 'Accept' = 'application/vnd.github+json'; 'User-Agent' = 'windev-bootstrap' }
    # A token only lifts the limit of 60 requests an hour, which shared office addresses run into.
    if ($env:GITHUB_TOKEN) { $headers['Authorization'] = "Bearer $($env:GITHUB_TOKEN)" }
    try {
        return (Invoke-RestMethod -Uri "https://api.github.com/repos/$Repo/releases/latest" -Headers $headers -UseBasicParsing -ErrorAction Stop)
    } catch {
        throw "Could not read the latest release of ${Repo}: $($_.Exception.Message). If this is a rate limit, set GITHUB_TOKEN or try again in an hour."
    }
}

function Get-ExpectedChecksum {
    <#
    .SYNOPSIS
        Finds a file's SHA-256 or SHA-512 in a published checksum file, or $null.
    .DESCRIPTION
        Understands "hash  name", "hash *name", "SHA256 (name) = hash" and a file holding one bare hash.
        A bare hash is accepted only when the checksum asset is named after the file it belongs to.
    #>
    param(
        [Parameter(Mandatory = $true)][AllowEmptyString()][string]$Text,
        [Parameter(Mandatory = $true)][string]$FileName,
        [string]$ChecksumFileName = ''
    )
    $hash = '(?<hash>[0-9a-fA-F]{128}|[0-9a-fA-F]{64})'
    $name = [regex]::Escape($FileName)
    foreach ($line in ($Text -split '\r?\n')) {
        if ($line -match "^\s*$hash\s+\*?(?:\S*[\\/])?$name\s*$" -or $line -match "^\s*SHA(?:256|512)\s*\((?:\S*[\\/])?$name\)\s*=\s*$hash\s*$") {
            return $Matches['hash'].ToLowerInvariant()
        }
    }
    if ($ChecksumFileName.StartsWith($FileName) -and $Text.Trim() -match "^$hash$") {
        return $Matches['hash'].ToLowerInvariant()
    }
    return $null
}

function Expand-ReleaseArchive {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)][string]$Destination
    )
    if ($Path -match '\.zip$') {
        $ProgressPreference = 'SilentlyContinue'
        Expand-Archive -LiteralPath $Path -DestinationPath $Destination -Force
        return
    }
    [void](New-Item -ItemType Directory -Path $Destination -Force)
    $tar = 'tar'
    # Name the Windows tar explicitly: Git's tar reads "C:" as a remote host.
    if (Test-IsWindows) { $tar = Join-Path $env:SystemRoot 'System32\tar.exe' }
    [void](Invoke-Native -FilePath $tar -ArgumentList @('-xf', $Path, '-C', $Destination) -AllowedExitCodes 0 -Quiet)
}

function Get-ToolBinaryPath {
    # Where Install-GitHubBinary puts a tool.
    param(
        [Parameter(Mandatory = $true)][PSCustomObject]$Context,
        [Parameter(Mandatory = $true)][string]$Binary
    )
    return (Join-Path $Context.ToolsBin (($Binary -replace '\.exe$', '') + '.exe'))
}

function Save-GitHubReleaseAsset {
    <#
    .SYNOPSIS
        Downloads one asset of a project's latest release and verifies it against the release's published
        checksum file. Returns { Path; Name; Tag }. Throws when anything is missing or does not match.
    .PARAMETER Pattern
        Regexes for the asset name, in order of preference.
    #>
    param(
        [Parameter(Mandatory = $true)][string]$Repo,
        [Parameter(Mandatory = $true)][string[]]$Pattern,
        [Parameter(Mandatory = $true)][string]$Checksums,
        [Parameter(Mandatory = $true)][string]$Folder
    )
    $release = Get-GitHubLatestRelease -Repo $Repo
    $releaseAssets = @($release.assets | ForEach-Object { $_ })
    $asset = $null
    foreach ($candidate in $Pattern) {
        $asset = $releaseAssets | Where-Object { $_.name -match $candidate } | Select-Object -First 1
        if ($null -ne $asset) { break }
    }
    if ($null -eq $asset) { throw "Release $($release.tag_name) of $Repo has no Windows download for this PC." }
    # With one checksum file per asset, prefer the one named after ours.
    $checksumAsset = $releaseAssets | Where-Object { $_.name -match $Checksums -and $_.name -ne $asset.name } |
        Sort-Object -Property @{ Expression = { -not $_.name.StartsWith($asset.name) } } | Select-Object -First 1
    if ($null -eq $checksumAsset) { throw "Release $($release.tag_name) of $Repo has no checksum file, so the download cannot be verified." }

    Write-LogInfo "Downloading $($asset.name) ($($release.tag_name)) from $Repo"
    $download = Join-Path $Folder $asset.name
    $checksumFile = Join-Path $Folder 'published-checksums'
    Save-WebFile -Uri $asset.browser_download_url -OutFile $download
    Save-WebFile -Uri $checksumAsset.browser_download_url -OutFile $checksumFile
    $expected = Get-ExpectedChecksum -Text (Read-TextFile -Path $checksumFile) -FileName $asset.name -ChecksumFileName $checksumAsset.name
    if (-not $expected) { throw "$($checksumAsset.name) does not list $($asset.name), so the download cannot be verified." }
    $algorithm = 'SHA256'
    if ($expected.Length -eq 128) { $algorithm = 'SHA512' }
    $actual = (Get-FileHash -LiteralPath $download -Algorithm $algorithm).Hash.ToLowerInvariant()
    if ($actual -cne $expected) {
        Remove-Item -LiteralPath $download -Force
        throw "Checksum mismatch for $($asset.name), so it was discarded. Expected $expected, got $actual."
    }
    Write-LogInfo "$algorithm checksum verified."
    return [PSCustomObject]@{ Path = $download; Name = $asset.name; Tag = $release.tag_name }
}

function Copy-ToolBinary {
    # Puts a program in place, also when the old one is running: Windows allows renaming it, not overwriting it.
    param([Parameter(Mandatory = $true)][string]$Source, [Parameter(Mandatory = $true)][string]$Target)
    if (-not (Test-Path -LiteralPath $Target)) {
        Copy-Item -LiteralPath $Source -Destination $Target -Force
        return
    }
    $old = "$Target.old"
    Remove-Item -LiteralPath $old -Force -ErrorAction SilentlyContinue
    Move-Item -LiteralPath $Target -Destination $old -Force
    try {
        Copy-Item -LiteralPath $Source -Destination $Target -Force
    } catch {
        Move-Item -LiteralPath $old -Destination $Target -Force
        throw
    }
    Remove-Item -LiteralPath $old -Force -ErrorAction SilentlyContinue
}

function Install-GitHubBinary {
    <#
    .SYNOPSIS
        Installs one program from a project's latest GitHub release into ToolsBin. Returns { Status; Message }.
    .DESCRIPTION
        The download must match the release's published checksum file; a missing or different checksum fails.
        On ARM64 the x64 build is used when there is no native one, since Windows on ARM can run it.
    .PARAMETER Assets
        An object or hashtable with x64 and arm64 regexes for the asset name.
    .PARAMETER Checksums
        A regex for the checksum asset's name.
    #>
    param(
        [Parameter(Mandatory = $true)][PSCustomObject]$Context,
        [Parameter(Mandatory = $true)][string]$Repo,
        [Parameter(Mandatory = $true)][string]$Binary,
        [Parameter(Mandatory = $true)]$Assets,
        [Parameter(Mandatory = $true)][string]$Checksums,
        [switch]$Update
    )
    $target = Get-ToolBinaryPath -Context $Context -Binary $Binary
    if ($Context.DryRun) { return (New-ItemResult -Status planned -Message "Would install the latest $Repo release to $target") }
    if ($Update -and -not (Test-Path -LiteralPath $target)) {
        return (New-ItemResult -Status skipped -Message 'Not installed by this tool. Update it the way you installed it.')
    }
    $patterns = @(Get-OptionalValue -InputObject $Assets -Name 'x64')
    if ($Context.Architecture -eq 'arm64') { $patterns = @(Get-OptionalValue -InputObject $Assets -Name 'arm64') + $patterns }

    $folder = New-TempFolder
    try {
        $asset = Save-GitHubReleaseAsset -Repo $Repo -Pattern @($patterns | Where-Object { $_ }) -Checksums $Checksums -Folder $folder
        $source = $asset.Path
        if ($asset.Name -match '\.(zip|tar\.gz|tgz|tar\.xz)$') {
            $extracted = Join-Path $folder 'extracted'
            Expand-ReleaseArchive -Path $asset.Path -Destination $extracted
            $wanted = Split-Path -Leaf $target
            $programs = @(Get-ChildItem -LiteralPath $extracted -Recurse -File | Where-Object { $_.Extension -eq '.exe' })
            # Some projects ship "tool-windows-amd64.exe" inside the archive.
            $found = @($programs | Where-Object { $_.Name -eq $wanted })
            if ($found.Count -eq 0) { $found = @($programs | Where-Object { $_.BaseName -like ($wanted -replace '\.exe$', '-*') }) }
            if ($found.Count -ne 1) { return (New-ItemResult -Status failed -Message "$($asset.Name) does not contain $wanted.") }
            $source = $found[0].FullName
        }

        $status = 'installed'
        if ($Update) { $status = 'updated' }
        $message = "$($asset.Tag) from $Repo"
        if ((Test-Path -LiteralPath $target) -and (Get-FileHash -LiteralPath $target).Hash -eq (Get-FileHash -LiteralPath $source).Hash) {
            $status = 'already-present'
            $message = "Already at $($asset.Tag)."
        } else {
            [void](New-DirectoryIfMissing -Context $Context -Path $Context.ToolsBin)
            Copy-ToolBinary -Source $source -Target $target
        }
        [void](Add-UserPathEntry -Context $Context -Entry $Context.ToolsBin)
        return (New-ItemResult -Status $status -Message $message)
    } catch {
        return (New-ItemResult -Status failed -Message $_.Exception.Message)
    } finally {
        Remove-Item -LiteralPath $folder -Recurse -Force -ErrorAction SilentlyContinue
    }
}

# --- Vendor scripts and npm ------------------------------------------------------------------------------

function Install-FromScriptUrl {
    <#
    .SYNOPSIS
        Downloads a vendor's PowerShell install script and runs it in its own process. Returns { Status; Message }.
    #>
    param(
        [Parameter(Mandatory = $true)][PSCustomObject]$Context,
        [Parameter(Mandatory = $true)][string]$Url,
        [string[]]$ArgumentList = @(),
        [switch]$Update
    )
    if ($Context.DryRun) { return (New-ItemResult -Status planned -Message "Would run the vendor's install script from $Url") }
    Write-LogWarn "Running the vendor's install script from $Url. Unlike WinGet packages, it has no published hash to check."
    $folder = New-TempFolder
    try {
        $raw = Join-Path $folder 'download.txt'
        Save-WebFile -Uri $Url -OutFile $raw
        $text = Read-TextFile -Path $raw
        if ([string]::IsNullOrWhiteSpace($text) -or $text -match '^\s*<(!doctype|html)') {
            return (New-ItemResult -Status failed -Message "$Url did not return a PowerShell script.")
        }
        # Windows PowerShell reads a script without a BOM as ANSI and can choke on it.
        $scriptPath = Join-Path $folder 'install.ps1'
        [System.IO.File]::WriteAllText($scriptPath, $text, (New-Object System.Text.UTF8Encoding($true)))
        $powershell = (Get-Process -Id $PID).Path
        $run = Invoke-Native -FilePath $powershell -ArgumentList (@('-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-File', $scriptPath) + $ArgumentList)
        Update-SessionPath
        if ($run.ExitCode -ne 0) {
            return (New-ItemResult -Status failed -Message "The vendor's install script exited with code $($run.ExitCode).")
        }
        $status = 'installed'
        if ($Update) { $status = 'updated' }
        return (New-ItemResult -Status $status -Message "Vendor script: $Url")
    } catch {
        return (New-ItemResult -Status failed -Message $_.Exception.Message)
    } finally {
        Remove-Item -LiteralPath $folder -Recurse -Force -ErrorAction SilentlyContinue
    }
}

function Get-NpmCommand {
    # npm.ps1 is blocked by the default execution policy, and PowerShell would pick it first.
    foreach ($name in @('npm.cmd', 'npm')) {
        if (Test-CommandExists -Name $name) { return $name }
    }
    return $null
}

function Get-NpmPackageVersion {
    <# .SYNOPSIS The globally installed version of an npm package, or $null. #>
    param([Parameter(Mandatory = $true)][string]$Package)
    $npm = Get-NpmCommand
    if (-not $npm) { return $null }
    $list = Invoke-Native -FilePath $npm -ArgumentList @('ls', '--global', '--depth=0', '--json', $Package) -Quiet
    if ($list.Output -match '"version":\s*"([^"]+)"') { return $Matches[1] }
    return $null
}

function Install-NpmPackage {
    <# .SYNOPSIS Installs (or with -Update, updates) a global npm package. Returns { Status; Message }. #>
    param(
        [Parameter(Mandatory = $true)][PSCustomObject]$Context,
        [Parameter(Mandatory = $true)][string]$Package,
        [switch]$Update
    )
    if ($Context.DryRun) { return (New-ItemResult -Status planned -Message "Would run: npm install --global $Package") }
    $npm = Get-NpmCommand
    if (-not $npm) { return (New-ItemResult -Status failed -Message 'npm is not available. Install Node.js first, then run again.') }
    $before = $null
    if ($Update) { $before = Get-NpmPackageVersion -Package $Package }
    Write-LogInfo "Running: npm install --global $Package@latest"
    $run = Invoke-Native -FilePath $npm -ArgumentList @('install', '--global', '--no-fund', '--no-audit', "$Package@latest")
    if ($run.ExitCode -ne 0) { return (New-ItemResult -Status failed -Message "npm exited with code $($run.ExitCode).") }
    Update-SessionPath
    $after = Get-NpmPackageVersion -Package $Package
    if (-not $Update) { return (New-ItemResult -Status installed -Message "Version $after") }
    if ($before -and $before -eq $after) { return (New-ItemResult -Status 'already-present' -Message 'No newer version is available.') }
    return (New-ItemResult -Status updated -Message "Version $after")
}
