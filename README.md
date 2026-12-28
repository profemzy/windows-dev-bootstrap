# Windows 11 Pro Developer / DevOps / SRE Bootstrap

Strictly idempotent **native Windows 11 Pro** developer, DevOps, and SRE workstation bootstrap suite.
It runs your primary dev, DevOps, SRE, editor, and AI coding agent stack **directly on native Windows without Docker Desktop**, while using **WSL 2 (`Ubuntu-26.04`)** strictly for Bash and Linux-only utilities (`ansible`, `rsync`, POSIX validation scripts) and lightweight native **Docker CLI** for remote Linux SSH contexts.

See [`WINDOWS_SETUP_GUIDE.md`](WINDOWS_SETUP_GUIDE.md) for the complete end-to-end ReFS Dev Drive, WSL 2 bridge, native Windows Computer Use, agent migration, and verification walkthrough.

## Highlights

- **Native Windows First (Zero Duplication):** All 5 runtimes, DevOps/SRE CLIs, editors, and AI coding agents run natively on Windows 11 Pro with direct access to Windows Computer Use (UI Automation), your real Windows Chrome profile, and native Dev Drive paths without Docker Desktop.
- **ReFS Dev Drive Layout:** Keeps OS and apps on `C:` while placing `Projects`, `Tools`, and all build/package caches on a dedicated ReFS Dev Drive (default `D:`, configurable via `-DevDrive`) running in Microsoft Defender Asynchronous Performance Mode.
- **Minimal WSL 2 (`Ubuntu-26.04`) + Remote Docker CLI:** Installs lightweight native `Docker.DockerCLI` (connects to remote Linux hosts via `docker context create`) and enables **WSL 2 (`Ubuntu-26.04`)** strictly for Bash, `ansible`, `rsync`, and POSIX validation scripts with mirrored networking (`networkingMode=mirrored`, `dnsTunneling=true`) and zero-duplication `~/.ssh` symlinked from Windows.
- **Dual-Shell Ergonomics & Terminal Splits:** Configures both **PowerShell 7** (PSReadLine predictive history, Starship, zoxide, fzf, DevOps/SRE aliases, `Ubuntu-26.04` WSL wrappers) and **Git Bash** (modular `~/.bashrc.d/*.bash`, `~/.inputrc`, Starship), using Windows Terminal native splits instead of `tmux`.
- **5 Focused Runtimes Only:** Installs **Rust** (`rustup` + `clippy`, `rustfmt`, `rust-analyzer`), **Go**, **Python** (`uv` + managed Python), **Node.js** (`mise`), and **Bun** (no Ruby).
- **Full Native Windows DevOps & SRE Parity:** Includes native `kubectx`, `kubens`, `stern`, `kubeseal`, `kubectl`, `helm`, `k9s`, `kustomize`, `argocd`, `flux`, `terraform`, `aws`, `gcloud`, `az`, `age`, `sops`, `trivy`, `httpie`, `lazydocker`, `neovim`, plus native SRE tools (**Sysinternals Suite**, **Wireshark/tshark**, **Nmap/Ncat**, **Trippy**, **doggo**, **WireGuard**).
- **Native GPUI Editor, AI Agents & Shared Instructions:** Installs **Zed**, **Claude Code**, **Google Antigravity (`agy`)**, and **OpenCode**, and wires a single-source-of-truth `~/AGENTS.md` and `~/.agents/skills/` layout across all three agents (`scripts/12-Migrate-AgentsAndSkills.ps1`).

## Windows 11 Desktop App (Tauri v2)

Prefer a guided GUI over running scripts manually? **WinDev Bootstrap** (`desktop/`) is a lightweight native Windows 11 desktop app built with **Tauri v2 (Rust + React/TypeScript)** using built-in WebView2 and Windows 11 Fluent Design 2 styling. It embeds and drives the exact same `Install-All.ps1`, `lib/`, `scripts/`, and `config/` files so CLI and GUI stay 100% in sync:

- **System Preflight & Audit:** Scans Windows 11 core flags (Developer Mode, Long Paths, `ssh-agent`, WinGet), fixed drives & ReFS Dev Drive trust, WSL 2 distros, and all 55+ native CLI tools before making any changes.
- **Profile & Granular Component Picker:** Pick a profile (`minimal`, `dev`, `devops`/`sre`, `full`) or toggle individual steps, configure Dev Drive letter, WSL 2 distro, Node/Python versions, and migration bundle, and preview the exact equivalent PowerShell CLI command.
- **Real-Time Runner:** Stream live searchable logs, track per-step progress, respond to interactive PowerShell prompts in native modal dialogs, cancel cleanly, and export logs.
- **Post-Install Setup Hub:** Visual `.wslconfig` generator & editor, remote Docker SSH context manager (`docker context create/use/rm`), central `~/AGENTS.md` editor + shared skills link verifier, and interactive Windows Terminal auth launcher.

### Build or Run the Desktop App on Windows 11

```powershell
# Prerequisites: Node.js 22+, pnpm, Rust (MSVC) — or download the prebuilt .exe/.msi from GitHub Actions artifacts
cd desktop
pnpm install
pnpm tauri:dev      # Run desktop app in development mode
pnpm tauri:build    # Produce NSIS .exe and WiX .msi installers in desktop/src-tauri/target/release/bundle/
```

## Quick Start (PowerShell CLI)

Run from an **elevated PowerShell** window:

```powershell
Set-ExecutionPolicy -ExecutionPolicy RemoteSigned -Scope CurrentUser

# Preview everything without making changes
.\Install-All.ps1 -Profile full -DevDrive D -DryRun

# Run full native Windows installation
.\Install-All.ps1 -Profile full -DevDrive D

# Run DevOps / SRE profile non-interactively
.\Install-All.ps1 -Profile sre -DevDrive D -NonInteractive

# Run an explicit subset of components or skip specific ones
.\Install-All.ps1 -Components devdrive,windows,shelltools,shells -DevDrive D
.\Install-All.ps1 -Profile full -Skip editors,wsl-docker-cli
```

## Profile Matrix

| Profile | Alias | Included Component IDs |
| --- | --- | --- |
| `minimal` | - | `devdrive`, `windows`, `shelltools`, `shells` |
| `dev` | - | `minimal` + `runtimes`, `git-clis`, `editors`, `ai-agents`, `agents-migrate` |
| `devops` | `sre` | `minimal` + `git-clis`, `devops`, `sre`, `ai-agents`, `wsl-docker-cli`, `agents-migrate` |
| `full` *(default)* | - | All 12 components (`dev` + `devops`/`sre`) |

## Component Reference

| Component ID | Script | Purpose |
| --- | --- | --- |
| `devdrive` | `scripts/01-Setup-DevDrive.ps1` | Verify/trust ReFS Dev Drive, create `D:\` workspace directories, redirect all language/build caches |
| `windows` | `scripts/02-Configure-Windows.ps1` | Developer Mode, `LongPathsEnabled`, Windows Terminal, PowerShell 7, Git for Windows, JetBrainsMono Nerd Font, `ssh-agent` |
| `shelltools` | `scripts/03-Install-ShellTools.ps1` | `starship`, `zoxide`, `fzf`, `rg`, `fd`, `bat`, `eza`, `delta`, `jq`, `yq`, `bottom`, `btop4win`, `direnv`, `fastfetch` |
| `shells` | `scripts/04-Configure-Shells.ps1` | PowerShell 7 `$PROFILE`, Git Bash `~/.bashrc.d/*.bash` + `~/.inputrc`, shared `starship.toml`, Windows Terminal font merge |
| `runtimes` | `scripts/05-Install-Runtimes.ps1` | `mise`, VS C++ Build Tools check, Rust (`rustup`), Go, Python (`uv`), Node.js (`mise`), Bun (NO Ruby) |
| `git-clis` | `scripts/06-Install-GitClis.ps1` | GitHub CLI (`gh`), GitLab CLI (`glab`), Lazygit |
| `devops` | `scripts/07-Install-DevOpsTools.ps1` | `kubectl`, native `kubectx`, `kubens`, `stern`, `kubeseal`, `helm`, `k9s`, `kustomize`, `argocd`, `flux`, `terraform`, `aws`, `gcloud`, `az`, `age`, `sops`, `trivy`, `httpie`, `lazydocker`, `neovim` |
| `sre` | `scripts/08-Install-SreTools.ps1` | Native Windows SRE suite: Sysinternals (`procmon`, `procexp`, `handle`, `tcpview`, `psping`), Wireshark/`tshark`, Nmap/`ncat`, Trippy (`trip`), WireGuard, `doggo` |
| `editors` | `scripts/09-Install-Editors.ps1` | Zed (`ZedIndustries.Zed`) with non-destructive `%APPDATA%\Zed\settings.json` |
| `ai-agents` | `scripts/10-Install-AiAgents.ps1` | Native Windows Claude Code, Google Antigravity CLI (`agy`), and OpenCode |
| `wsl-docker-cli` | `scripts/11-Setup-DockerCli-WSL.ps1` | Lightweight native Docker CLI (remote SSH contexts) + WSL 2 (`Ubuntu-26.04`) strictly for Bash, `ansible`, and `rsync` |
| `agents-migrate` | `scripts/12-Migrate-AgentsAndSkills.ps1` | Wire single-source-of-truth `~/AGENTS.md` wrappers and `~/.agents/skills` junctions across Claude Code, Antigravity, and OpenCode |

## Post-Install Authentication & Remote Contexts

Never commit real tokens, SSH keys, or `~/.claude/settings.json` to version control.
After running `Install-All.ps1`, authenticate interactively, configure remote Docker SSH contexts, and set up WSL 2 `Ubuntu-26.04` `ansible`/`rsync`:

```powershell
gh auth login
glab auth login --hostname gitlab.com
aws configure
gcloud init
az login

# Remote Docker daemon over SSH (no Docker Desktop)
docker context create homelab --docker "host=ssh://user@your-remote-host"
docker context use homelab

# Minimal WSL 2 Ubuntu-26.04 utilities
wsl -d Ubuntu-26.04 -- sudo apt update
wsl -d Ubuntu-26.04 -- sudo apt install -y ansible rsync python3-venv
```

Copy `%USERPROFILE%\.claude\settings.example.json` to `%USERPROFILE%\.claude\settings.json` and replace the placeholder token values locally.

## Repository Layout

```text
windows-dev-bootstrap/
├── WINDOWS_SETUP_GUIDE.md             # End-to-end setup and verification guide
├── README.md                          # Quick start, desktop app guide, profile matrix, and reference
├── Install-All.ps1                    # Main profile-aware orchestrator
├── .gitignore                         # Ignores bundles, backups, secrets, and desktop build artifacts
├── .github/
│   └── workflows/
│       └── build-desktop.yml          # Automated Windows 11 .exe (NSIS) & .msi (WiX) builds
├── desktop/                           # Native Windows 11 Desktop App (Tauri v2 + React/TypeScript)
│   ├── src/                           # Windows 11 Fluent 2 UI (Preflight, Configure, Runner, Hub, Settings)
│   ├── src-tauri/                     # Rust backend (system audit, streaming runner, WSL/Docker/Agents IPC)
│   └── scripts/stage-bootstrap.mjs    # Embeds Install-All.ps1, lib/, scripts/, and config/ into app bundle
├── lib/
│   └── Common.ps1                     # Shared logging, WinGet, Dev Drive, PATH, GUI bridge, and managed blocks
├── scripts/
│   ├── 01-Setup-DevDrive.ps1
│   ├── 02-Configure-Windows.ps1
│   ├── 03-Install-ShellTools.ps1
│   ├── 04-Configure-Shells.ps1
│   ├── 05-Install-Runtimes.ps1
│   ├── 06-Install-GitClis.ps1
│   ├── 07-Install-DevOpsTools.ps1
│   ├── 08-Install-SreTools.ps1
│   ├── 09-Install-Editors.ps1
│   ├── 10-Install-AiAgents.ps1
│   ├── 11-Setup-DockerCli-WSL.ps1
│   └── 12-Migrate-AgentsAndSkills.ps1
└── config/
    ├── starship.toml
    ├── powershell/
    │   └── profile.ps1
    ├── gitbash/
    │   ├── inputrc
    │   └── bashrc.d/
    │       ├── 10-path.bash
    │       ├── 20-history.bash
    │       ├── 30-tools.bash
    │       ├── 40-completions.bash
    │       └── 50-aliases.bash
    └── agents/
        ├── opencode.json
        └── claude-settings.example.json
```
