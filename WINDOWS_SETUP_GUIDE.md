# Windows 11 Pro Developer / DevOps / SRE Setup Guide

This guide walks through setting up a **native-first Windows 11 Pro** developer, DevOps, and SRE workstation **without Docker Desktop**.
It installs your 5 language runtimes, editors, DevOps/SRE CLIs, and AI coding agents directly on Windows, configures a trusted Windows 11 **ReFS Dev Drive** for repositories and build caches, uses minimal **WSL 2 (`Ubuntu-26.04`)** strictly for Bash and Linux-only utilities (`ansible`, `rsync`, POSIX validation scripts), and wires secret-free migration for central `AGENTS.md` and shared skills.

---

## 1. Architecture Summary

### Goal

Build a clean, reproducible, **native-first Windows 11 Pro** workstation where primary dev workflows, UI Automation / Computer Use, and your real Windows Chrome profile run directly on Windows with zero duplicated runtimes, SSH keys, or VPNs between Windows and WSL 2.

### Non-Goals

- Do not install Docker Desktop or duplicate language runtimes, editors, Git workflows, or SSH keys inside WSL.
- Do not split your primary dev workflow inside Linux where Windows Computer Use, UI Automation, and your real Windows Chrome profile face cross-OS boundaries.
- Do not install Ruby or unused legacy toolchains.
- Do not store secrets, API tokens, SSH keys, or raw `~/.claude/settings.json` inside this repository or migration archives.

### Key Risks & Mitigations

- **Risk: Accidental secret leakage into Git.**
  Mitigation: `.gitignore` excludes `.env`, `settings.json`, private keys, and kubeconfigs, and Step 12 only copies sanitized `.example.json` templates without touching real credentials.
- **Risk: Slow Windows Defender real-time scanning on Rust/Node/Bun workloads.**
  Mitigation: Place repositories and build caches on a trusted Windows 11 ReFS Dev Drive (`fsutil devdrv trust D:`) so Microsoft Defender operates in Asynchronous Performance Mode.
- **Risk: Duplicating runtimes, SSH keys, or VPNs between Windows and WSL 2.**
  Mitigation: Keep all primary dev tools and VPNs native on Windows, set `networkingMode=mirrored` and `dnsTunneling=true` in `%USERPROFILE%\.wslconfig`, set `metadata,umask=022` and `appendWindowsPath=false` in `/etc/wsl.conf`, and symlink WSL `~/.ssh` to `/mnt/c/Users/<user>/.ssh` so there is one SSH key and zero duplication.

### Rollback Strategy

- Every bootstrap script in `windows-dev-bootstrap` is idempotent and non-destructive, using managed `# >>> ... >>>` blocks and `.bak` backups before modifying existing configs.
- Keeping repositories and caches on a separate Dev Drive lets you reset or reinstall Windows on `C:` without losing `Projects`, `Tools`, or `Cache`.

---

## 2. ReFS Dev Drive & Directory Layout

A Windows 11 **ReFS Dev Drive** (recommended at `D:`, configurable via `-DevDrive`) can be created on a separate SSD, a secondary partition, or a VHDX-backed volume via **Settings -> System -> Storage -> Advanced storage settings -> Disks & volumes -> Create a Dev Drive**.

### Creating & Trusting a Dev Drive via PowerShell (Optional)

If you have an unallocated disk or partition ready, you can format and trust it from an **elevated PowerShell** window:

```powershell
# Inspect disks first (read-only)
Get-Disk | Select-Object Number, FriendlyName, PartitionStyle, @{Name='SizeGB';Expression={[math]::Round($_.Size / 1GB, 1)}}, OperationalStatus

# Trust an existing ReFS Dev Drive so Microsoft Defender switches to Async Performance Mode
fsutil devdrv trust D:
fsutil devdrv query D:
```

Expected output from `fsutil devdrv query D:` includes `This is a trusted developer volume.` with `WdFilter` attached.

### Directory & Cache Layout on the Dev Drive

Running `scripts\01-Setup-DevDrive.ps1` creates this structure and redirects build caches via User environment variables:

```text
D:\
├── Projects\             # Native Windows git repositories (Rust, Go, Node, Bun, Python, IaC)
├── Tools\
│   └── bin\              # Native Windows binaries (kubectx, kubens, stern, kubeseal, doggo)
└── Cache\
    ├── cargo\            # CARGO_HOME (crates registry + compiled cargo binaries)
    ├── rustup\           # RUSTUP_HOME (Rust toolchains)
    ├── go\               # GOPATH (Go module cache + go install binaries)
    ├── go-build\         # GOCACHE (Go compiler build cache)
    ├── uv\               # UV_CACHE_DIR (Python wheels + uv cache)
    ├── pip\              # PIP_CACHE_DIR
    ├── npm\              # NPM_CONFIG_CACHE
    ├── bun\              # BUN_INSTALL_CACHE_DIR
    ├── mise\
    │   ├── data\         # MISE_DATA_DIR (managed Node.js versions)
    │   └── cache\        # MISE_CACHE_DIR
    └── nuget\            # NUGET_PACKAGES
```

---

## 3. Windows 11 Prerequisites

Before running `Install-All.ps1`:

1. **Clean username without spaces:** Prefer a lowercase Windows username with no spaces (such as `dev`, giving `C:\Users\dev`) to prevent quoting issues across Python, Cargo, and CLI tooling.
2. **Windows Update & drivers:** Install cumulative Windows updates and your latest GPU/chipset/network drivers so GPU-accelerated tools (Windows Terminal, Zed) render smoothly.
3. **SSD TRIM check:** Confirm TRIM is enabled (`fsutil behavior query DisableDeleteNotify` should show `0` for NTFS and ReFS).
4. **Developer Mode & Long Paths:** Automatically enabled by `scripts\02-Configure-Windows.ps1` (allows non-admin NTFS/ReFS symlinks for agent skills and paths > 260 characters).

---

## 4. Running `windows-dev-bootstrap` (`Install-All.ps1`)

Clone or copy `windows-dev-bootstrap` to `D:\Tools\windows-dev-bootstrap` (or your preferred Dev Drive path).

### Step 4.1: Preview First (Dry Run)

Open **PowerShell (Run as Administrator)** and allow local scripts for the current user:

```powershell
Set-ExecutionPolicy -ExecutionPolicy RemoteSigned -Scope CurrentUser

cd D:\Tools\windows-dev-bootstrap

# Preview the full profile with zero system changes
.\Install-All.ps1 -Profile full -DevDrive D -DryRun
```

### Step 4.2: Execute Your Chosen Profile

```powershell
# Full native Windows Developer + DevOps + SRE workstation (default)
.\Install-All.ps1 -Profile full -DevDrive D

# Other supported profiles and flags:
# .\Install-All.ps1 -Profile minimal
# .\Install-All.ps1 -Profile dev -DevDrive D
# .\Install-All.ps1 -Profile sre -NonInteractive
# .\Install-All.ps1 -Profile full -Skip editors,wsl-docker-cli
```

### Native Windows Tool Stack

| Layer | Native Windows 11 Pro Components |
| --- | --- |
| Shells & Multiplexer | **PowerShell 7** (`$PROFILE` + PSReadLine) + **Git Bash** (`~/.bashrc.d/`) sharing `starship.toml` + **Windows Terminal native splits** (`Alt+Shift+D`, `Alt+Shift+-`, `Alt+Shift++`) |
| Shell CLI Tools | `starship`, `zoxide`, `fzf`, `rg`, `fd`, `bat`, `eza`, `delta`, `jq`, `yq`, `btm`, `btop`, `direnv`, `fastfetch` (`03-Install-ShellTools.ps1`) |
| Language Runtimes (5) | Rust (`rustup` + `clippy`, `rustfmt`, `rust-analyzer`), Go, Python (`uv`), Node.js (`mise`), Bun with caches on `D:\Cache\*` (`05-Install-Runtimes.ps1`) |
| Git CLIs | `gh`, `glab`, `lazygit` (`06-Install-GitClis.ps1`) |
| DevOps & Cloud CLIs | `kubectl`, `helm`, `k9s`, `kustomize`, `argocd`, `flux`, `terraform`, `aws`, `gcloud`, `az`, `age`, `sops`, `trivy`, `http`, `lazydocker`, `nvim`, plus native `kubectx`, `kubens`, `stern`, and `kubeseal` in `D:\Tools\bin` (`07-Install-DevOpsTools.ps1`) |
| SRE & Network Diagnostics | **Sysinternals** (`procmon`, `procexp`, `handle`, `tcpview`, `psping`), **Wireshark/`tshark`**, **Nmap/`ncat`**, **Trippy** (`trip`), **doggo**, **WireGuard** (`08-Install-SreTools.ps1`) |
| Docker & Linux Utilities | Lightweight native **Docker CLI** for remote SSH contexts + minimal **WSL 2 (`Ubuntu-26.04`)** strictly for Bash, `ansible`, `rsync`, and POSIX validation scripts (`11-Setup-DockerCli-WSL.ps1`) |
| Native Editor | **Zed** (`09-Install-Editors.ps1`) + **Neovim** |
| AI Coding Agents | Native Windows **Claude Code**, **Antigravity (`agy`)**, and **OpenCode** (`10-Install-AiAgents.ps1`) |

---

## 5. Minimal WSL 2 (`Ubuntu-26.04`) & Remote Docker CLI

Running `scripts\11-Setup-DockerCli-WSL.ps1` gives you remote Docker management and real Linux Bash / control utilities (`ansible`, `rsync`, POSIX scripts) **without installing Docker Desktop or duplicating dev runtimes in Linux**.

### Step 5.1: Zero-Duplication WSL 2 Configuration

Keep all primary dev tools, runtimes, editors, Chrome, VPNs, and AI coding agents natively on Windows 11, and treat WSL 2 (`Ubuntu-26.04`) strictly as a headless Bash and Linux tool runner:

- **`%USERPROFILE%\.wslconfig`** (shares Windows networking and DNS cleanly, reclaims idle RAM):
  ```ini
  [wsl2]
  networkingMode=mirrored
  dnsTunneling=true
  autoProxy=true

  [experimental]
  autoMemoryReclaim=gradual
  ```
- **`/etc/wsl.conf`** inside `Ubuntu-26.04` (keeps `/mnt/d/Projects` at `0755` so Ansible loads `./ansible.cfg`, supports NTFS POSIX permissions for zero-duplication `~/.ssh`, and keeps Windows `.exe` clutter out of WSL `PATH`):
  ```ini
  [boot]
  systemd=true

  [user]
  default=<your-linux-username>

  [automount]
  enabled=true
  options="metadata,umask=022"

  [interop]
  enabled=true
  appendWindowsPath=false
  ```

Run `wsl --shutdown` once after writing `.wslconfig` and `/etc/wsl.conf` so the new settings take effect.

### Step 5.2: Zero-Duplication SSH, `ansible`, and `rsync` in WSL 2

Launch **Ubuntu-26.04** once to create your Linux username and password, verify it runs as WSL 2, symlink `~/.ssh` to Windows, and install `ansible` and `rsync`:

```powershell
# Confirm Ubuntu-26.04 is running as VERSION 2
wsl -l -v
# If needed: wsl --set-version Ubuntu-26.04 2

# Symlink ~/.ssh to Windows (zero duplicated private keys; replace <winuser>)
wsl -d Ubuntu-26.04 -- bash -c 'ln -sfn /mnt/c/Users/<winuser>/.ssh ~/.ssh && chmod 700 ~/.ssh && chmod 600 ~/.ssh/id_ed25519 && chmod 644 ~/.ssh/config ~/.ssh/known_hosts ~/.ssh/id_ed25519.pub'

# Install ansible, rsync, and python3-venv inside WSL 2 Ubuntu-26.04
wsl -d Ubuntu-26.04 -- sudo apt update
wsl -d Ubuntu-26.04 -- sudo apt install -y ansible rsync python3-venv
```

Your PowerShell 7 profile (`config/powershell/profile.ps1`) automatically wraps `ansible`, `ansible-playbook`, `ansible-galaxy`, `ansible-vault`, `ansible-lint`, and `rsync` against `Ubuntu-26.04` so you can invoke them directly from PowerShell 7.

### Step 5.3: Pointing Native Docker CLI at Remote Linux Hosts

With `Docker.DockerCLI` installed natively (no Docker Desktop), create an SSH context pointing to a remote Linux host:

```powershell
# Create a remote SSH Docker context (uses your native Windows OpenSSH keys)
docker context create remote --docker "host=ssh://user@your-remote-host"

# Set it as default
docker context use remote

# Manage remote containers natively from PowerShell 7 or Lazydocker
docker ps
lazydocker
```

---

## 6. Native Windows Computer Use & Browser Automation Readiness

Running your stack **directly on native Windows 11 Pro** gives coding agents direct access to desktop apps and your real Chrome profile without WSL X11/Wayland bridging:

- **Direct Win32 & UI Automation (UIA):** Native Windows agents inspect real desktop windows, menus, dialogs, and controls directly via Windows UI Automation.
- **Real Windows Chrome Profile:** Browser automation connects straight to your native Windows Chrome profile on `C:`.
- **Single Filesystem Namespace:** Every agent, editor (Zed, Neovim), shell (PowerShell 7, Git Bash), and browser shares identical `D:\Projects\...` paths.
- **High-DPI Awareness:** On high-DPI displays (125%-200% scaling), prefer UI Automation semantic targets over raw pixel coordinates.
- **Windows Terminal Keyboard Multiplexing (Replaces `tmux`):** `Alt+Shift+D` (auto split), `Alt+Shift+-` (horizontal), `Alt+Shift++` (vertical), `Alt+Arrows` (move focus), `Ctrl+Shift+W` (close pane).

---

## 7. Central `AGENTS.md` & Shared Skills Wiring

Run (or re-run idempotently):

```powershell
cd D:\Tools\windows-dev-bootstrap
.\scripts\12-Migrate-AgentsAndSkills.ps1
```

### Single Source of Truth Architecture (Zero Duplication)

| Canonical File / Directory | Consumer Agent | Thin Wrapper / Link Created |
| --- | --- | --- |
| `%USERPROFILE%\AGENTS.md` | Claude Code | `%USERPROFILE%\.claude\CLAUDE.md` containing `@~/AGENTS.md` |
| `%USERPROFILE%\AGENTS.md` | Google Antigravity (`agy`) | `%USERPROFILE%\.gemini\AGENTS.md` containing `@[Central agent instructions](~/AGENTS.md)` |
| `%USERPROFILE%\AGENTS.md` | OpenCode | `%USERPROFILE%\.config\opencode\opencode.json` with `"instructions": ["~/AGENTS.md"]` |
| `%USERPROFILE%\.agents\skills\*` | OpenCode & Antigravity | Read directly from `%USERPROFILE%\.agents\skills\` |
| `%USERPROFILE%\.agents\skills\*` | Claude Code | Symlinks / Directory Junctions under `%USERPROFILE%\.claude\skills\<skill>` pointing to `%USERPROFILE%\.agents\skills\<skill>` |

### Re-Applying Credentials Safely (Zero Secrets in Git)

1. Copy `%USERPROFILE%\.claude\settings.example.json` to `%USERPROFILE%\.claude\settings.json` (never commit this file).
2. Replace `REPLACE_WITH_YOUR_ANTHROPIC_AUTH_TOKEN` locally or store credentials in Windows User environment variables (`ANTHROPIC_API_KEY`, `ANTHROPIC_AUTH_TOKEN`, `OPENAI_API_KEY`).
3. Authenticate interactive CLIs directly:

```powershell
gh auth login
glab auth login --hostname gitlab.com
aws configure
gcloud init
az login
```

---

## 8. Verification Checklist

Run these commands in a **fresh Windows Terminal (PowerShell 7)** window to verify each layer.

### 8.1: Verify Dev Drive & Cache Environment Variables

```powershell
fsutil devdrv query D:
Get-ChildItem Env: | Where-Object Name -in 'DEV_DRIVE_ROOT','CARGO_HOME','RUSTUP_HOME','GOPATH','GOCACHE','UV_CACHE_DIR','PIP_CACHE_DIR','NPM_CONFIG_CACHE','BUN_INSTALL_CACHE_DIR','MISE_DATA_DIR','MISE_CACHE_DIR' | Sort-Object Name | Format-Table -AutoSize
```

### 8.2: Verify All 5 Runtimes, Git CLIs, DevOps CLIs & Native SRE Tools

```powershell
rustc --version; cargo --version
go version
uv --version; uv python list --only-installed
node --version; mise --version
bun --version

gh --version; glab --version; lazygit --version
kubectl version --client; kubectx --help | Select-Object -First 1; stern --version; kubeseal --version
helm version --short; terraform version | Select-Object -First 1
aws --version; az version --output table | Select-Object -First 3

Get-Command trip, doggo, tshark, nmap, ncat, procmon, docker -ErrorAction SilentlyContinue | Format-Table Name, Source -AutoSize
```

### 8.3: Verify WSL 2 (`Ubuntu-26.04`), Remote Docker Context, Editor & AI Agents

```powershell
# Confirm WSL 2 (VERSION 2) for Ubuntu-26.04
wsl -l -v

# Confirm WSL 2 Ansible works directly from PowerShell 7
ansible --version | Select-Object -First 2

# Confirm lightweight Docker CLI context
docker context ls

# Confirm native Windows editor & AI coding agents
Get-Command zed, claude, agy, opencode -ErrorAction SilentlyContinue | Format-Table Name, Source -AutoSize
opencode --version
```

### 8.4: Verify Central Instructions & Linked Skills

```powershell
Test-Path "$env:USERPROFILE\AGENTS.md"
Get-Content "$env:USERPROFILE\.claude\CLAUDE.md"
Get-Content "$env:USERPROFILE\.gemini\AGENTS.md"
Get-Content "$env:USERPROFILE\.config\opencode\opencode.json"

$skills = Get-ChildItem "$env:USERPROFILE\.claude\skills" -Directory
$valid  = $skills | Where-Object { Test-Path (Join-Path $_.FullName 'SKILL.md') }
Write-Host "Verified skills in Claude Code: $($valid.Count) / $($skills.Count)"
```

### 8.5: Rollback Checklist (If Needed)

- **Revert a shell config edit:** Remove the `# >>> windows-dev-bootstrap* >>>` block from `$PROFILE`, `~/.bashrc`, or `~/.inputrc`, or restore the `.bak` file created automatically.
- **Unregister WSL distro:** Run `wsl --unregister Ubuntu-26.04` in PowerShell.
