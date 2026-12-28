# WinDev Bootstrap: PowerShell profile. Works in PowerShell 7 and Windows PowerShell 5.1.
#
# This file is replaced when the bootstrap updates it. Put your own settings in profile.local.ps1
# in the same folder: it is loaded last, so it wins, and it is never created, changed or removed.
#
# PATH is deliberately not touched here. It is stored once, in your user environment, so PowerShell,
# Git Bash, Command Prompt and editors all resolve the same programs in the same order.

[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingInvokeExpression', '', Justification = 'How Starship and zoxide are designed to be loaded')]
param()

# Do nothing for 'pwsh -Command ...' and 'pwsh -File ...', so scripts start fast and see plain PowerShell.
$windevArgs = @([Environment]::GetCommandLineArgs() | Select-Object -Skip 1)
if (($windevArgs -match '^-(c|command|f|file|e|ec|encodedcommand|noni\w*)$') -and -not ($windevArgs -match '^-noe')) {
    Remove-Variable -Name windevArgs
    return
}
Remove-Variable -Name windevArgs

# Icons and non-English text need UTF-8. There is no console to configure in some hosts.
try {
    [Console]::InputEncoding = New-Object System.Text.UTF8Encoding($false)
    [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false)
    $OutputEncoding = [Console]::OutputEncoding
} catch {
    Write-Debug "Console encoding left as it was: $_"
}

function Test-WindevCommand {
    param([string]$Name)
    return ($null -ne (Get-Command -Name $Name -CommandType Application -ErrorAction Ignore))
}

# Defines a shorthand only when the program behind it exists and the name is free, so nothing you or
# PowerShell already defined (gl and gp, for example) changes meaning.
function Set-WindevShorthand {
    param([string]$Name, [string]$Program, [scriptblock]$Body)
    if (-not (Test-WindevCommand $Program)) { return }
    if (Get-Command -Name $Name -ErrorAction Ignore) { return }
    if ($Body) { Set-Item -Path "Function:global:$Name" -Value $Body }
    else { Set-Alias -Name $Name -Value $Program -Scope Global }
}

# Asking a program for its shell integration costs a process start every time. Keep the answer until
# the program changes.
function Get-WindevToolInit {
    param([string]$Program, [string[]]$Arguments)
    $command = Get-Command -Name $Program -CommandType Application -ErrorAction Ignore | Select-Object -First 1
    if (-not $command) { return $null }
    $file = Get-Item -LiteralPath $command.Source -ErrorAction Ignore
    if ($file -and $file.LinkType -and $file.Target) {
        $target = Get-Item -LiteralPath @($file.Target)[0] -ErrorAction Ignore
        if ($target) { $file = $target }
    }
    if (-not $file) { return $null }
    $stamp = "# $($command.Source)|$($file.LastWriteTimeUtc.Ticks)|$($file.Length)|$($Arguments -join ' ')"
    $base = $env:LOCALAPPDATA
    if (-not $base) { $base = [System.IO.Path]::GetTempPath() }
    $cache = [System.IO.Path]::Combine($base, 'WinDevBootstrap', 'cache', "$Program-ps$($PSVersionTable.PSVersion.Major).ps1")
    if (Test-Path -LiteralPath $cache) {
        $text = [System.IO.File]::ReadAllText($cache)
        if ($text.StartsWith("$stamp`n")) { return $text }
    }
    $text = (& $command.Source @Arguments | Out-String)
    if ($LASTEXITCODE -ne 0 -or -not $text.Trim()) { return $null }
    $text = "$stamp`n$text"
    try {
        [void][System.IO.Directory]::CreateDirectory([System.IO.Path]::GetDirectoryName($cache))
        [System.IO.File]::WriteAllText($cache, $text, (New-Object System.Text.UTF8Encoding($false)))
    } catch {
        Write-Debug "Not cached: $_"
    }
    return $text
}

# --- Prompt and navigation --------------------------------------------------------------------------------
# zoxide wraps the prompt function, so it must come after Starship replaces it.
# mise needs nothing here: its shims are on PATH. For its [env] support, add this to profile.local.ps1:
#   mise activate pwsh | Out-String | Invoke-Expression
if ($env:TERM -ne 'dumb') {
    $windevInit = Get-WindevToolInit -Program 'starship' -Arguments @('init', 'powershell', '--print-full-init')
    if ($windevInit) { Invoke-Expression $windevInit }
}
$windevInit = Get-WindevToolInit -Program 'zoxide' -Arguments @('init', 'powershell')
if ($windevInit) { Invoke-Expression $windevInit }
Remove-Variable -Name windevInit

# --- Line editing -----------------------------------------------------------------------------------------
if (Get-Module -Name PSReadLine) {
    # One at a time: the version that comes with Windows PowerShell lacks some of these.
    foreach ($windevOption in @(
            @{ HistoryNoDuplicates = $true }
            @{ HistorySearchCursorMovesToEnd = $true }
            @{ MaximumHistoryCount = 50000 }
            @{ BellStyle = 'None' }
            @{ PredictionSource = 'HistoryAndPlugin' }
        )) {
        try { Set-PSReadLineOption @windevOption -ErrorAction Stop } catch { Write-Debug "PSReadLine: $_" }
    }
    Remove-Variable -Name windevOption
    Set-PSReadLineKeyHandler -Key UpArrow -Function HistorySearchBackward
    Set-PSReadLineKeyHandler -Key DownArrow -Function HistorySearchForward
    Set-PSReadLineKeyHandler -Key Tab -Function MenuComplete
}

# --- fzf: Ctrl+R history, Ctrl+T files, Alt+C directories --------------------------------------------------
if (Test-WindevCommand 'fzf') {
    if ((Test-WindevCommand 'fd') -and -not $env:FZF_DEFAULT_COMMAND) {
        $env:FZF_DEFAULT_COMMAND = 'fd --type f --strip-cwd-prefix --hidden --exclude .git'
    }

    function Select-WindevHistory {
        $seen = @{}
        $history = @([Microsoft.PowerShell.PSConsoleReadLine]::GetHistoryItems())
        $lines = for ($i = $history.Count - 1; $i -ge 0; $i--) {
            $line = $history[$i].CommandLine
            $key = $line -replace '\s*\r?\n\s*', ' '
            if ($key -and -not $seen.ContainsKey($key)) { $seen[$key] = $line; $key }
        }
        $choice = $lines | fzf --height 40% --reverse --scheme=history --query "$args" | Select-Object -First 1
        if ($choice) { return $seen[$choice] }
    }

    function Select-WindevPath {
        param([string]$Type)
        if (Test-WindevCommand 'fd') {
            $choice = fd --type $Type --strip-cwd-prefix --hidden --exclude .git | fzf --height 40% --reverse
        } else {
            $found = Get-ChildItem -Recurse -Name -Directory:($Type -eq 'd') -File:($Type -eq 'f') -ErrorAction Ignore
            $choice = $found | fzf --height 40% --reverse
        }
        return ($choice | Select-Object -First 1)
    }

    if (Get-Module -Name PSReadLine) {
        Set-PSReadLineKeyHandler -Key Ctrl+r -BriefDescription 'fzf history' -ScriptBlock {
            $line = $null; $cursor = 0
            [Microsoft.PowerShell.PSConsoleReadLine]::GetBufferState([ref]$line, [ref]$cursor)
            $choice = Select-WindevHistory $line
            [Microsoft.PowerShell.PSConsoleReadLine]::InvokePrompt()
            if ($choice) { [Microsoft.PowerShell.PSConsoleReadLine]::Replace(0, $line.Length, $choice) }
        }
        Set-PSReadLineKeyHandler -Key Ctrl+t -BriefDescription 'fzf files' -ScriptBlock {
            $choice = Select-WindevPath -Type f
            [Microsoft.PowerShell.PSConsoleReadLine]::InvokePrompt()
            if ($choice) {
                if ($choice -match "[\s']") { $choice = "'" + $choice.Replace("'", "''") + "'" }
                [Microsoft.PowerShell.PSConsoleReadLine]::Insert($choice)
            }
        }
        Set-PSReadLineKeyHandler -Key Alt+c -BriefDescription 'fzf directories' -ScriptBlock {
            $choice = Select-WindevPath -Type d
            if ($choice) { Set-Location -LiteralPath $choice }
            [Microsoft.PowerShell.PSConsoleReadLine]::InvokePrompt()
        }
    }
}

# --- Tab completion ---------------------------------------------------------------------------------------
# These programs all answer the same hidden '__complete' command, so one completer serves them all and
# nothing runs until you press Tab.
$windevCompleter = {
    param($wordToComplete, $commandAst, $cursorPosition)
    $words = @($commandAst.CommandElements | Where-Object { $_.Extent.EndOffset -lt $cursorPosition } | ForEach-Object { $_.Extent.Text })
    $program = $words[0]
    $arguments = @('__complete') + @($words | Select-Object -Skip 1)
    # Windows PowerShell and PowerShell before 7.3 drop empty arguments.
    $last = $wordToComplete
    if (-not $last -and $PSVersionTable.PSVersion -lt [version]'7.3') { $last = '""' }
    $lines = @(& $program @arguments $last 2>$null)
    if ($lines.Count -lt 2 -or $lines[-1] -notmatch '^:(\d+)$') { return }
    # 1 is an error; 8 and 16 ask for file names, which PowerShell offers when nothing is returned.
    if ([int]$Matches[1] -band 25) { return }
    # For '--output=' the program answers 'json', without the flag.
    $prefix = ''
    if ($wordToComplete -match '^--[^=]+=') { $prefix = $Matches[0] }
    foreach ($line in $lines[0..($lines.Count - 2)]) {
        $value, $help = $line -split "`t", 2
        if ($prefix -and $value -and $value -notlike "$prefix*") { $value = "$prefix$value" }
        if (-not $value -or $value -like '_activeHelp_*' -or $value -notlike "$wordToComplete*") { continue }
        if (-not $help) { $help = $value }
        $text = $value
        if ($text -match '[\s''"`$;&|(){}<>@#]') { $text = "'" + $text.Replace("'", "''") + "'" }
        [System.Management.Automation.CompletionResult]::new($text, $value, 'ParameterValue', $help)
    }
}
Register-ArgumentCompleter -Native -ScriptBlock $windevCompleter -CommandName @(
    'kubectl', 'k', 'helm', 'kustomize', 'k9s', 'stern', 'kind', 'k3d', 'minikube', 'argocd', 'flux', 'eksctl',
    'docker', 'podman', 'gh', 'glab', 'trivy', 'cosign', 'syft', 'grype', 'gitleaks', 'hcloud', 'doctl', 'rclone')
Remove-Variable -Name windevCompleter

if (Test-WindevCommand 'winget') {
    Register-ArgumentCompleter -Native -CommandName winget -ScriptBlock {
        param($wordToComplete, $commandAst, $cursorPosition)
        $word = $wordToComplete.Replace('"', '""')
        $line = $commandAst.ToString().Replace('"', '""')
        winget complete --word="$word" --commandline "$line" --position $cursorPosition | ForEach-Object {
            [System.Management.Automation.CompletionResult]::new($_, $_, 'ParameterValue', $_)
        }
    }
}

# --- Shorthands -------------------------------------------------------------------------------------------
Set-WindevShorthand ll eza { eza -l --git --group-directories-first --icons=auto @args }
Set-WindevShorthand la eza { eza -la --git --group-directories-first --icons=auto @args }
Set-WindevShorthand lt eza { eza --tree --level=2 --icons=auto @args }

Set-WindevShorthand gs git { git status -sb @args }
Set-WindevShorthand gd git { git diff @args }
Set-WindevShorthand gds git { git diff --staged @args }
Set-WindevShorthand glog git { git log --oneline --graph --decorate -n 20 @args }
Set-WindevShorthand lg lazygit
Set-WindevShorthand lzd lazydocker

Set-WindevShorthand d docker
Set-WindevShorthand dc docker { docker compose @args }
Set-WindevShorthand dps docker { docker ps --format 'table {{.Names}}\t{{.Image}}\t{{.Status}}\t{{.Ports}}' @args }

Set-WindevShorthand k kubectl
Set-WindevShorthand kgp kubectl { kubectl get pods @args }
Set-WindevShorthand kgs kubectl { kubectl get services @args }
Set-WindevShorthand kgn kubectl { kubectl get nodes -o wide @args }
Set-WindevShorthand kctx kubectx
Set-WindevShorthand kns kubens
Set-WindevShorthand tf terraform

if (-not (Get-Command -Name which -ErrorAction Ignore)) {
    function global:which {
        param([Parameter(Mandatory = $true)][string]$Name)
        Get-Command -Name $Name -ErrorAction Ignore | ForEach-Object { if ($_.Source) { $_.Source } else { $_.Definition } }
    }
}

if ($env:WINDEV_PROJECTS -and -not (Get-Command -Name proj -ErrorAction Ignore)) {
    function global:proj { Set-Location -LiteralPath $env:WINDEV_PROJECTS }
}

# --- Linux tools in WSL -----------------------------------------------------------------------------------
# WINDEV_WSL_DISTRO is set when the bootstrap installs these tools in a distribution.
# $args rather than declared parameters: '-i' and '-v' belong to the tool, not to PowerShell.
# '--exec' skips the Linux shell, so arguments arrive exactly as given.
if ($env:WINDEV_WSL_DISTRO -and (Test-WindevCommand 'wsl')) {
    foreach ($windevTool in @('ansible', 'ansible-playbook', 'ansible-galaxy', 'ansible-vault', 'ansible-inventory', 'ansible-doc', 'rsync')) {
        if (Get-Command -Name $windevTool -ErrorAction Ignore) { continue }
        Set-Item -Path "Function:global:$windevTool" -Value ([scriptblock]::Create("wsl.exe --distribution `$env:WINDEV_WSL_DISTRO --exec $windevTool @args"))
    }
    Remove-Variable -Name windevTool
}

# --- Your own settings ------------------------------------------------------------------------------------
if (Test-Path -LiteralPath "$PSScriptRoot/profile.local.ps1") { . "$PSScriptRoot/profile.local.ps1" }
