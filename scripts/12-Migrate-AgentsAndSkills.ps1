<#
.SYNOPSIS
    Shares one AGENTS.md and one skills folder between the AI coding agents on this PC.
.DESCRIPTION
    Adds to existing instruction files and never replaces them. Never touches settings, keys or tokens.
#>
param([Parameter(Mandatory = $true)][PSCustomObject]$Context)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
. (Join-Path (Split-Path -Parent $PSScriptRoot) 'lib/Common.ps1')

$userHome = Get-UserHome
$sharedFile = Join-Path $userHome 'AGENTS.md'
$sharedSkills = Join-Path $userHome '.agents/skills'
$claudeSkills = Join-Path $userHome '.claude/skills'
$bundlePath = [string]$Context.Config.bundlePath
# A bundle has to be opened to know whether it adds anything, so its items are never 'already present' at first.
$pendingBundle = @{ File = ($bundlePath -ne '' -and $Context.Mode -ne 'audit'); Skills = ($bundlePath -ne '' -and $Context.Mode -ne 'audit') }

# How each agent is pointed at the shared file. Claude Code and Gemini CLI can import another file;
# the others are told in words to read it.
$pointer = 'Read and follow the shared instructions in ~/AGENTS.md before you start.'
$agents = @(
    @{ Name = 'Claude Code'; Command = 'claude'; Folder = '.claude'; File = 'CLAUDE.md'; Line = '@~/AGENTS.md' }
    @{ Name = 'Gemini CLI and Antigravity'; Command = 'gemini', 'agy'; Folder = '.gemini'; File = 'GEMINI.md'; Line = '@../AGENTS.md' }
    @{ Name = 'Codex CLI'; Command = 'codex'; Folder = '.codex'; File = 'AGENTS.md'; Line = $pointer }
    @{ Name = 'OpenCode'; Command = 'opencode'; Folder = '.config/opencode'; File = 'AGENTS.md'; Line = $pointer }
)

function Get-LinkedPath {
    # Follows symbolic links to the file they end at.
    param([string]$Path)
    for ($i = 0; $i -lt 10; $i++) {
        $file = Get-Item -LiteralPath $Path -Force -ErrorAction SilentlyContinue
        if ($null -eq $file) { break }
        $Path = $file.FullName
        if ($file.LinkType -ne 'SymbolicLink') { break }
        $target = [string]@($file.Target)[0]
        if (-not [System.IO.Path]::IsPathRooted($target)) { $target = Join-Path (Split-Path -Parent $Path) $target }
        $Path = [System.IO.Path]::GetFullPath($target)
    }
    return $Path
}

function Get-PresentAgent {
    foreach ($agent in $agents) {
        $present = Test-Path -LiteralPath (Join-Path $userHome $agent.Folder)
        foreach ($command in @($agent.Command)) { $present = $present -or (Test-CommandExists -Name $command) }
        if ($present) { $agent }
    }
}

function Test-AgentWired {
    param([hashtable]$Agent)
    $path = Join-Path (Join-Path $userHome $Agent.Folder) $Agent.File
    $text = Read-TextFile -Path $path
    if ($null -eq $text) { return $false }
    # The same file under two names, by link or copy: an import would make it include itself.
    if ((Get-LinkedPath -Path $path) -eq (Get-LinkedPath -Path $sharedFile)) { return $true }
    if ($text.Trim() -and $text -ceq (Read-TextFile -Path $sharedFile)) { return $true }
    foreach ($line in ($text -split '\r?\n')) {
        if ($line.Trim() -eq $Agent.Line) { return $true }
    }
    return $false
}

function Set-AgentWiring {
    param([hashtable]$Agent)
    $path = Join-Path (Join-Path $userHome $Agent.Folder) $Agent.File
    $text = Read-TextFile -Path $path
    $newline = "`n"
    if ($text -match '\r\n') { $newline = "`r`n" }
    $updated = $Agent.Line + $newline
    if ($text) { $updated = $text.TrimEnd("`r", "`n") + $newline + $newline + $updated }
    [void](Write-TextFileIfChanged -Context $Context -Path $path -Content $updated)
    Write-LogSuccess "$($Agent.Name) now loads $sharedFile."
}

function Get-UnlinkedSkill {
    if (-not (Test-Path -LiteralPath $sharedSkills)) { return }
    foreach ($skill in (Get-ChildItem -LiteralPath $sharedSkills -Directory | Sort-Object -Property Name)) {
        if (-not (Test-Path -LiteralPath (Join-Path $skill.FullName 'SKILL.md'))) { continue }
        # Get-Item also sees a link whose target is gone, which Test-Path does not.
        if ($null -eq (Get-Item -LiteralPath (Join-Path $claudeSkills $skill.Name) -Force -ErrorAction SilentlyContinue)) { $skill }
    }
}

function Add-SkillLink {
    param([System.IO.DirectoryInfo]$Skill)
    $link = Join-Path $claudeSkills $Skill.Name
    try {
        [void](New-Item -ItemType SymbolicLink -Path $link -Target $Skill.FullName -ErrorAction Stop)
    } catch {
        # Symbolic links need Developer Mode or administrator rights; junctions need neither.
        [void](New-Item -ItemType Junction -Path $link -Target $Skill.FullName -ErrorAction Stop)
    }
}

function Expand-Bundle {
    # The bundle's folder: itself, or a temporary copy that the caller removes.
    if (-not $bundlePath) { return $null }
    if (-not (Test-Path -LiteralPath $bundlePath)) { throw "The bundle '$bundlePath' does not exist." }
    if (Test-Path -LiteralPath $bundlePath -PathType Container) { return [PSCustomObject]@{ Root = $bundlePath; Temporary = $null } }
    $temporary = Join-Path ([System.IO.Path]::GetTempPath()) ('windev-bundle-' + [guid]::NewGuid().ToString('N'))
    [void](New-Item -ItemType Directory -Path $temporary)
    try {
        if ($bundlePath -match '\.zip$') { Expand-Archive -LiteralPath $bundlePath -DestinationPath $temporary }
        else { [void](Invoke-Native -FilePath 'tar' -ArgumentList @('-xf', $bundlePath, '-C', $temporary) -Quiet -AllowedExitCodes 0) }
    } catch {
        Remove-Item -LiteralPath $temporary -Recurse -Force
        throw "Could not unpack '$bundlePath': $($_.Exception.Message)"
    }
    $root = $temporary
    $entries = @(Get-ChildItem -LiteralPath $temporary -Force)
    if ($entries.Count -eq 1 -and $entries[0].PSIsContainer -and $entries[0].Name -ne '.agents') { $root = $entries[0].FullName }
    return [PSCustomObject]@{ Root = $root; Temporary = $temporary }
}

function Install-SharedFile {
    $wanted = $null
    $bundle = Expand-Bundle
    if ($null -ne $bundle) {
        try {
            $wanted = Read-TextFile -Path (Join-Path $bundle.Root 'AGENTS.md')
        } finally {
            if ($bundle.Temporary) { Remove-Item -LiteralPath $bundle.Temporary -Recurse -Force }
        }
    }
    $current = Read-TextFile -Path $sharedFile
    if ($null -ne $current) {
        if ($null -eq $wanted -or $wanted -ceq $current) { return (New-ItemResult -Status 'already-present') }
        if (-not (Confirm-Action -Context $Context -Prompt "Replace $sharedFile with the one from the bundle? The current file is backed up.")) {
            return (New-ItemResult -Status skipped -Message "Kept your $sharedFile, which differs from the bundle.")
        }
    }
    if ($null -eq $wanted) { $wanted = Read-TextFile -Path (Join-Path $Context.RepoRoot 'config/agents/AGENTS.md') }
    [void](Write-TextFileIfChanged -Context $Context -Path $sharedFile -Content $wanted)
}

function Install-SharedSkill {
    [void](New-DirectoryIfMissing -Context $Context -Path $sharedSkills)
    $bundle = Expand-Bundle
    if ($null -ne $bundle) {
        try {
            $source = Join-Path $bundle.Root '.agents/skills'
            if (Test-Path -LiteralPath $source) {
                foreach ($skill in (Get-ChildItem -LiteralPath $source -Directory)) {
                    $target = Join-Path $sharedSkills $skill.Name
                    if (Test-Path -LiteralPath $target) { Write-LogInfo "Kept your existing skill '$($skill.Name)'."; continue }
                    Copy-Item -LiteralPath $skill.FullName -Destination $target -Recurse
                }
            }
        } finally {
            if ($bundle.Temporary) { Remove-Item -LiteralPath $bundle.Temporary -Recurse -Force }
        }
    }
    $pending = @(Get-UnlinkedSkill)
    if ($pending.Count -gt 0) { [void](New-DirectoryIfMissing -Context $Context -Path $claudeSkills) }
    foreach ($skill in $pending) { Add-SkillLink -Skill $skill }
    return (New-ItemResult -Status installed -Message "Linked $($pending.Count) skill(s) from $sharedSkills.")
}

foreach ($item in $Context.Items) {
    switch ($item.id) {
        'agents-md' {
            Invoke-CatalogItem -Context $Context -Item $item -Test {
                (-not $pendingBundle.File) -and (Test-Path -LiteralPath $sharedFile)
            } -Install {
                Install-SharedFile
                $pendingBundle.File = $false
            }
        }
        'agents-wiring' {
            Invoke-CatalogItem -Context $Context -Item $item -Test {
                $present = @(Get-PresentAgent)
                if ($present.Count -eq 0) { return (New-ItemResult -Status skipped -Message 'No supported AI agent was found on this PC.') }
                @($present | Where-Object { -not (Test-AgentWired -Agent $_) }).Count -eq 0
            } -Install {
                foreach ($agent in @(Get-PresentAgent)) {
                    if (-not (Test-AgentWired -Agent $agent)) { Set-AgentWiring -Agent $agent }
                }
            }
        }
        'agents-skills' {
            Invoke-CatalogItem -Context $Context -Item $item -Test {
                (-not $pendingBundle.Skills) -and (Test-Path -LiteralPath $sharedSkills) -and @(Get-UnlinkedSkill).Count -eq 0
            } -Install {
                Install-SharedSkill
                $pendingBundle.Skills = $false
            }
        }
        default { Invoke-CatalogItem -Context $Context -Item $item }
    }
}
