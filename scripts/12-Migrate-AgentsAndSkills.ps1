<#
.SYNOPSIS
    Wire central AGENTS.md and shared skills across native Windows 11 AI coding agents.

.DESCRIPTION
    Configures a single-source-of-truth instruction and skill layout natively on Windows 11:
      - Optionally extracts a user-supplied bundle (-BundlePath) containing AGENTS.md and .agents\skills\*.
      - Wires thin wrappers pointing to %USERPROFILE%\AGENTS.md across:
          * Claude Code: %USERPROFILE%\.claude\CLAUDE.md + %USERPROFILE%\.claude\skills\*
          * Antigravity: %USERPROFILE%\.gemini\AGENTS.md
          * OpenCode:    %USERPROFILE%\.config\opencode\opencode.json
      - Places a sanitized %USERPROFILE%\.claude\settings.example.json template.
      - Links every skill directory in %USERPROFILE%\.agents\skills\* into %USERPROFILE%\.claude\skills\*
        and verifies SKILL.md resolves cleanly.
    NEVER copies or overwrites real API keys or ~/.claude/settings.json.
#>

[CmdletBinding()]
param(
    [string]$BundlePath = '',
    [switch]$Force,
    [switch]$DryRun,
    [switch]$NonInteractive
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$RepoRoot = Split-Path -Parent $PSScriptRoot
. (Join-Path $RepoRoot 'lib\Common.ps1')

$homeDir      = $env:USERPROFILE
$agentsDir    = Join-Path $homeDir '.agents'
$skillsDir    = Join-Path $agentsDir 'skills'
$claudeDir    = Join-Path $homeDir '.claude'
$claudeSkills = Join-Path $claudeDir 'skills'
$geminiDir    = Join-Path $homeDir '.gemini'
$opencodeDir  = Join-Path $homeDir '.config\opencode'

$tempExtract = $null
try {
    # ========================================================================
    # 1. Optional: Extract and copy user-provided bundle contents (-BundlePath)
    # ========================================================================
    if (-not [string]::IsNullOrWhiteSpace($BundlePath)) {
        if (-not (Test-Path -LiteralPath $BundlePath)) {
            throw "Specified -BundlePath does not exist: $BundlePath"
        }

        $sourceDir = $BundlePath
        if (Test-Path -LiteralPath $BundlePath -PathType Leaf) {
            if ($DryRun) {
                Write-LogDryRun "Would extract archive '$BundlePath' and restore AGENTS.md and .agents\skills into $homeDir"
                $sourceDir = $null
            } else {
                $tempExtract = Join-Path $env:TEMP ("agent-migrate-" + [guid]::NewGuid().ToString('N'))
                New-Item -ItemType Directory -Path $tempExtract -Force | Out-Null
                Write-LogInfo "Extracting $BundlePath to $tempExtract..."
                & tar.exe -xzf $BundlePath -C $tempExtract
                if ($LASTEXITCODE -ne 0) {
                    throw "Failed to extract $BundlePath using tar.exe."
                }

                $topEntries = @(Get-ChildItem -Path $tempExtract -Force)
                if ($topEntries.Count -eq 1 -and $topEntries[0].PSIsContainer -and (Test-Path -LiteralPath (Join-Path $topEntries[0].FullName 'AGENTS.md'))) {
                    $sourceDir = $topEntries[0].FullName
                } else {
                    $sourceDir = $tempExtract
                }
            }
        }

        if (-not [string]::IsNullOrWhiteSpace($sourceDir) -and (Test-Path -LiteralPath $sourceDir)) {
            $srcAgentsMd = Join-Path $sourceDir 'AGENTS.md'
            $dstAgentsMd = Join-Path $homeDir 'AGENTS.md'
            if (Test-Path -LiteralPath $srcAgentsMd) {
                if ($DryRun) {
                    Write-LogDryRun "Would copy $srcAgentsMd -> $dstAgentsMd"
                } else {
                    Copy-Item -LiteralPath $srcAgentsMd -Destination $dstAgentsMd -Force
                    Write-LogSuccess "Restored $dstAgentsMd"
                }
            }

            $srcSkills = Join-Path $sourceDir '.agents\skills'
            if (Test-Path -LiteralPath $srcSkills) {
                if ($DryRun) {
                    Write-LogDryRun "Would sync shared skills from $srcSkills -> $skillsDir"
                } else {
                    [void](New-DirectorySafe -Path $skillsDir)
                    Copy-Item -Path (Join-Path $srcSkills '*') -Destination $skillsDir -Recurse -Force
                    $restoredCount = @(Get-ChildItem -Path $skillsDir -Directory).Count
                    Write-LogSuccess "Restored $restoredCount skill directories to $skillsDir"
                }
            }
        }
    } else {
        Write-LogInfo "Wiring existing agent instructions and skills under $homeDir."
    }

    # ========================================================================
    # 2. Wire single-source-of-truth wrappers (Claude Code, Antigravity, OpenCode)
    # ========================================================================
    [void](New-DirectorySafe -Path $agentsDir -DryRun:$DryRun)
    [void](New-DirectorySafe -Path $skillsDir -DryRun:$DryRun)
    [void](New-DirectorySafe -Path $claudeDir -DryRun:$DryRun)
    [void](New-DirectorySafe -Path $claudeSkills -DryRun:$DryRun)
    [void](New-DirectorySafe -Path $geminiDir -DryRun:$DryRun)
    [void](New-DirectorySafe -Path $opencodeDir -DryRun:$DryRun)

    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)

    # 2a. Claude Code thin wrapper
    $claudeMd = Join-Path $claudeDir 'CLAUDE.md'
    if ($DryRun) {
        Write-LogDryRun "Would write thin wrapper '@~/AGENTS.md' to $claudeMd"
    } else {
        [System.IO.File]::WriteAllText($claudeMd, "@~/AGENTS.md`n", $utf8NoBom)
        Write-LogSuccess "Wired Claude Code wrapper: $claudeMd -> @~/AGENTS.md"
    }

    # Place sanitized example template if not already present
    $repoClaudeEx = Join-Path $RepoRoot 'config\agents\claude-settings.example.json'
    $dstClaudeEx  = Join-Path $claudeDir 'settings.example.json'
    if ((Test-Path -LiteralPath $repoClaudeEx) -and -not (Test-Path -LiteralPath $dstClaudeEx)) {
        if ($DryRun) {
            Write-LogDryRun "Would place sanitized template at $dstClaudeEx"
        } else {
            Copy-Item -LiteralPath $repoClaudeEx -Destination $dstClaudeEx -Force
        }
    }

    # 2b. Google Antigravity thin wrapper
    $geminiMd = Join-Path $geminiDir 'AGENTS.md'
    if ($DryRun) {
        Write-LogDryRun "Would write thin wrapper '@[Central agent instructions](~/AGENTS.md)' to $geminiMd"
    } else {
        [System.IO.File]::WriteAllText($geminiMd, "@[Central agent instructions](~/AGENTS.md)`n", $utf8NoBom)
        Write-LogSuccess "Wired Antigravity wrapper: $geminiMd -> ~/AGENTS.md"
    }

    # 2c. OpenCode config (non-destructive merge)
    $opencodeJson = Join-Path $opencodeDir 'opencode.json'
    if ($DryRun) {
        Write-LogDryRun "Would ensure instructions=['~/AGENTS.md'] in $opencodeJson"
    } else {
        if (-not (Test-Path -LiteralPath $opencodeJson)) {
            $repoOpencode = Join-Path $RepoRoot 'config\agents\opencode.json'
            Copy-Item -LiteralPath $repoOpencode -Destination $opencodeJson -Force
            Write-LogSuccess "Created OpenCode config: $opencodeJson"
        } else {
            try {
                $ocData = [System.IO.File]::ReadAllText($opencodeJson) | ConvertFrom-Json
                $instructions = @()
                if ($ocData.PSObject.Properties.Name -contains 'instructions' -and $null -ne $ocData.instructions) {
                    $instructions = @($ocData.instructions)
                }
                if ($instructions -notcontains '~/AGENTS.md') {
                    $instructions += '~/AGENTS.md'
                    $ocData | Add-Member -MemberType NoteProperty -Name 'instructions' -Value $instructions -Force
                    [System.IO.File]::WriteAllText($opencodeJson, ($ocData | ConvertTo-Json -Depth 10), $utf8NoBom)
                    Write-LogSuccess "Merged '~/AGENTS.md' into existing $opencodeJson"
                } else {
                    Write-LogInfo "OpenCode config $opencodeJson already loads '~/AGENTS.md'."
                }
            } catch {
                Write-LogWarn "Could not parse existing $opencodeJson; leaving untouched."
            }
        }
    }

    # ========================================================================
    # 3. Link every skill in ~/.agents/skills/* into ~/.claude/skills/*
    #    Uses SymbolicLink (Developer Mode) with Directory Junction fallback
    # ========================================================================
    $skillDirs = @(Get-ChildItem -Path $skillsDir -Directory -ErrorAction SilentlyContinue | Sort-Object Name)
    if ($skillDirs.Count -gt 0) {
        if ($DryRun) {
            Write-LogDryRun "Would link $($skillDirs.Count) skill(s) from $skillsDir into $claudeSkills and verify SKILL.md."
        } else {
            $linkedCount   = 0
            $verifiedCount = 0
            $brokenSkills  = @()

            foreach ($skill in $skillDirs) {
                $linkPath   = Join-Path $claudeSkills $skill.Name
                $targetPath = $skill.FullName

                if (Test-Path -LiteralPath $linkPath) {
                    $item = Get-Item -LiteralPath $linkPath -Force
                    $isReparse = ($item.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0
                    if ($isReparse) {
                        $resolved = [string](@($item.Target) | Select-Object -First 1)
                        if ($resolved.TrimEnd('\') -ine $targetPath.TrimEnd('\')) {
                            $item.Delete()
                            try {
                                New-Item -ItemType SymbolicLink -Path $linkPath -Target $targetPath -ErrorAction Stop | Out-Null
                            } catch {
                                New-Item -ItemType Junction -Path $linkPath -Target $targetPath | Out-Null
                            }
                        }
                    } elseif ($Force) {
                        Remove-Item -LiteralPath $linkPath -Recurse -Force
                        try {
                            New-Item -ItemType SymbolicLink -Path $linkPath -Target $targetPath -ErrorAction Stop | Out-Null
                        } catch {
                            New-Item -ItemType Junction -Path $linkPath -Target $targetPath | Out-Null
                        }
                    } else {
                        Write-LogWarn "Non-link directory exists at $linkPath; preserving (use -Force to replace with link)."
                    }
                } else {
                    try {
                        New-Item -ItemType SymbolicLink -Path $linkPath -Target $targetPath -ErrorAction Stop | Out-Null
                    } catch {
                        New-Item -ItemType Junction -Path $linkPath -Target $targetPath | Out-Null
                    }
                }

                $linkedCount++
                if (Test-Path -LiteralPath (Join-Path $linkPath 'SKILL.md')) {
                    $verifiedCount++
                } else {
                    $brokenSkills += $skill.Name
                }
            }

            Write-LogSuccess "Linked $linkedCount skill(s) into $claudeSkills; verified SKILL.md in $verifiedCount/$linkedCount."
            if ($brokenSkills.Count -gt 0) {
                Write-LogWarn "Skills missing SKILL.md after linking: $($brokenSkills -join ', ')"
            }
        }
    } else {
        Write-LogInfo "No skills found in $skillsDir yet. Add skill folders containing SKILL.md under $skillsDir and re-run to link them into Claude Code."
    }
} finally {
    if ($tempExtract -and (Test-Path -LiteralPath $tempExtract)) {
        Remove-Item -LiteralPath $tempExtract -Recurse -Force -ErrorAction SilentlyContinue
    }
}

Write-LogInfo "Security reminder: Configure your Claude/OpenCode API credentials locally (see $claudeDir\settings.example.json). Never commit real tokens."
Write-LogSuccess "Shared agent instructions and skills wiring complete."
