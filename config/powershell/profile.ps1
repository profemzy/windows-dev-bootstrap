# ============================================================================
# PowerShell 7 Profile - Native Windows 11 Pro Developer / DevOps / SRE
# Managed by windows-dev-bootstrap (Native Windows First)
# ============================================================================

# Ensure UTF-8 output for Starship, eza, git-delta, and CLI tools
[Console]::InputEncoding  = [System.Text.UTF8Encoding]::new($false)
[Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)
$OutputEncoding = [Console]::OutputEncoding

# ============================================================================
# PATH hygiene (idempotent)
# ============================================================================
function Add-SessionPathEntry {
    param([string]$PathEntry)
    if ([string]::IsNullOrWhiteSpace($PathEntry)) { return }
    if (-not (Test-Path -LiteralPath $PathEntry)) { return }
    $parts = $env:Path -split ';'
    if ($parts -notcontains $PathEntry) {
        $env:Path = "$PathEntry;$env:Path"
    }
}

$devDriveRoot = if ($env:DEV_DRIVE_ROOT) { $env:DEV_DRIVE_ROOT } else { 'D:' }

Add-SessionPathEntry (Join-Path $env:USERPROFILE '.local\bin')
Add-SessionPathEntry (Join-Path $env:USERPROFILE '.bun\bin')
Add-SessionPathEntry (Join-Path $env:USERPROFILE '.opencode\bin')
if ($env:MISE_DATA_DIR) {
    Add-SessionPathEntry (Join-Path $env:MISE_DATA_DIR 'shims')
} else {
    Add-SessionPathEntry (Join-Path $env:LOCALAPPDATA 'mise\shims')
}
if ($env:CARGO_HOME) {
    Add-SessionPathEntry (Join-Path $env:CARGO_HOME 'bin')
} else {
    Add-SessionPathEntry (Join-Path $env:USERPROFILE '.cargo\bin')
}
if ($env:GOPATH) {
    Add-SessionPathEntry (Join-Path $env:GOPATH 'bin')
} else {
    Add-SessionPathEntry (Join-Path $env:USERPROFILE 'go\bin')
}
Add-SessionPathEntry (Join-Path $devDriveRoot 'Tools\bin')
Add-SessionPathEntry 'C:\Program Files\Wireshark'
Add-SessionPathEntry 'C:\Program Files (x86)\Nmap'

# Default editor
if (Get-Command nvim -ErrorAction SilentlyContinue) {
    if (-not $env:EDITOR) { $env:EDITOR = 'nvim' }
    if (-not $env:VISUAL) { $env:VISUAL = 'nvim' }
}

# ============================================================================
# PSReadLine predictive history & ergonomic editing
# ============================================================================
if (Get-Module -ListAvailable -Name PSReadLine) {
    Import-Module PSReadLine -ErrorAction SilentlyContinue
    try {
        Set-PSReadLineOption -EditMode Windows
        Set-PSReadLineOption -HistoryNoDuplicates:$true
        Set-PSReadLineOption -HistorySearchCursorMovesToEnd:$true
        Set-PSReadLineOption -MaximumHistoryCount 50000
        Set-PSReadLineOption -BellStyle None
        Set-PSReadLineOption -PredictionSource HistoryAndPlugin -ErrorAction SilentlyContinue
        Set-PSReadLineOption -PredictionViewStyle ListView -ErrorAction SilentlyContinue
        Set-PSReadLineKeyHandler -Key UpArrow -Function HistorySearchBackward
        Set-PSReadLineKeyHandler -Key DownArrow -Function HistorySearchForward
        Set-PSReadLineKeyHandler -Key Tab -Function MenuComplete
    } catch {
        try { Set-PSReadLineOption -PredictionSource History -ErrorAction SilentlyContinue } catch { }
    }
}

# ============================================================================
# Modern CLI integrations (mise, zoxide, fzf, starship)
# ============================================================================
if ((Get-Command mise -ErrorAction SilentlyContinue) -and $PSVersionTable.PSVersion.Major -ge 7) {
    try {
        (& mise activate pwsh) | Out-String | Invoke-Expression
    } catch { }
}

if (Get-Command zoxide -ErrorAction SilentlyContinue) {
    try {
        Invoke-Expression (& { (zoxide init powershell | Out-String) })
    } catch { }
}

if (Get-Command fd -ErrorAction SilentlyContinue) {
    $env:FZF_DEFAULT_COMMAND = 'fd --type f --strip-cwd-prefix --hidden --follow --exclude .git'
    $env:FZF_CTRL_T_COMMAND  = $env:FZF_DEFAULT_COMMAND
    $env:FZF_ALT_C_COMMAND   = 'fd --type d --strip-cwd-prefix --hidden --follow --exclude .git'
}

if ((Get-Command starship -ErrorAction SilentlyContinue) -and $env:TERM -ne 'dumb') {
    if (-not $env:STARSHIP_CONFIG) {
        $starshipCandidate = Join-Path $env:USERPROFILE '.config\starship.toml'
        if (Test-Path -LiteralPath $starshipCandidate) {
            $env:STARSHIP_CONFIG = $starshipCandidate
        }
    }
    Invoke-Expression (& starship init powershell)
}

# ============================================================================
# Developer, Git, Docker, Kubernetes, Terraform, and SRE helpers
# ============================================================================
if (Get-Command eza -ErrorAction SilentlyContinue) {
    function ll { eza -lh --git --group-directories-first --icons=auto @args }
    function la { eza -lah --git --group-directories-first --icons=auto @args }
    function lt { eza --tree --level=2 --icons=auto @args }
} else {
    function ll { Get-ChildItem -Force @args }
    function la { Get-ChildItem -Force @args }
}

function gs  { git status -sb @args }
function gd  { git diff @args }
function gds { git diff --staged @args }
function gl  { git log --oneline --graph --decorate -n 20 @args }

if (Get-Command lazygit -ErrorAction SilentlyContinue) {
    Set-Alias -Name lg -Value lazygit -Scope Global
}
if (Get-Command lazydocker -ErrorAction SilentlyContinue) {
    Set-Alias -Name ld -Value lazydocker -Scope Global
}

function d   { docker @args }
function dc  { docker compose @args }
function dps { docker ps --format "table {{.Names}}`t{{.Image}}`t{{.Status}}`t{{.Ports}}" @args }

if (Get-Command kubectl -ErrorAction SilentlyContinue) {
    Set-Alias -Name k -Value kubectl -Scope Global
    function kgp { kubectl get pods @args }
    function kgs { kubectl get svc @args }
    function kgn { kubectl get nodes -o wide @args }
    function kga { kubectl get all @args }
}
if (Get-Command kubectx -ErrorAction SilentlyContinue) {
    Set-Alias -Name kctx -Value kubectx -Scope Global
}
if (Get-Command kubens -ErrorAction SilentlyContinue) {
    Set-Alias -Name kns -Value kubens -Scope Global
}
if (Get-Command terraform -ErrorAction SilentlyContinue) {
    Set-Alias -Name tf -Value terraform -Scope Global
}

# Native Windows SRE conveniences (Trippy replaces mtr, doggo replaces dig)
if (Get-Command trip -ErrorAction SilentlyContinue) {
    Set-Alias -Name mtr -Value trip -Scope Global
}
if (Get-Command doggo -ErrorAction SilentlyContinue) {
    Set-Alias -Name dig -Value doggo -Scope Global
}

# ============================================================================
# Linux & Bash Utilities via WSL 2 (Ubuntu-26.04: ansible, rsync, bash scripts)
# ============================================================================
function Invoke-WslTool {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$Tool,
        [Parameter(ValueFromRemainingArguments = $true)][string[]]$ToolArgs
    )

    if (-not (Get-Command wsl -ErrorAction SilentlyContinue)) {
        Write-Error "wsl.exe not found. Run 11-Setup-DockerCli-WSL.ps1 to enable WSL 2."
        return
    }

    $distro = if ($env:WINDEV_WSL_DISTRO) { $env:WINDEV_WSL_DISTRO } else { 'Ubuntu-26.04' }
    & wsl -d $distro -- $Tool @ToolArgs
}

function ansible          { Invoke-WslTool -Tool 'ansible'          @args }
function ansible-playbook { Invoke-WslTool -Tool 'ansible-playbook' @args }
function ansible-galaxy   { Invoke-WslTool -Tool 'ansible-galaxy'   @args }
function ansible-vault    { Invoke-WslTool -Tool 'ansible-vault'    @args }
function ansible-lint     { Invoke-WslTool -Tool 'ansible-lint'     @args }
function rsync            { Invoke-WslTool -Tool 'rsync'            @args }

# Navigation & utilities
function dev   { Set-Location (Join-Path $devDriveRoot 'Projects') }
function tools { Set-Location (Join-Path $devDriveRoot 'Tools') }
function ..    { Set-Location .. }
function ...   { Set-Location ..\.. }
function which {
    param([Parameter(Mandatory = $true)][string]$Command)
    Get-Command $Command -ErrorAction SilentlyContinue | Select-Object -ExpandProperty Source
}
