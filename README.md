<img src="desktop/src-tauri/icons/128x128.png" width="72" height="72" alt="">

# WackOps

**Your PC, ready for work.**

WackOps sets up a Windows PC for software development, DevOps and SRE work.
Pick a role, adjust the list of tools, preview the changes, then install.
There is a desktop app and a command line, and both run the same scripts.

Up to version 2.0 the app was called WinDev Bootstrap.

[![WackOps desktop app on the Tools step, with Linux WSL selected, a category list on the left, and DevOps tools showing Installed badges on the right](docs/images/wackops-tools.png)](docs/images/wackops-tools.png)

*The desktop app's Tools step: choose where command-line tools run, pick individual tools by category, and see what is already installed.*

- **Choose what you need.** About 175 tools and settings, selected by role, by group or one at a time.
- **Safe to run again.** Anything already in place is left alone, and changed files are backed up first.
- **Clear results.** Every item is checked after installing and reported as installed, failed or needing admin rights.
- **Starts from nothing.** Runs in the Windows PowerShell 5.1 that comes with a new PC.

Made for Windows 11 on x64 or ARM64. Windows 10 22H2 should mostly work, without Dev Drive support.

## Desktop app

Run the installer (`.exe` or `.msi`) from the [latest release](https://github.com/profemzy/wackops/releases/latest).
The installers are not code-signed, so Windows SmartScreen may warn about them.

To build it yourself you need Node.js 22, pnpm and Rust with the MSVC toolchain:

```powershell
cd desktop
pnpm install
pnpm tauri:dev      # run it
pnpm tauri:build    # create the installers
```

## Command line

Open PowerShell **as administrator** in this folder. Without administrator rights, everything that doesn't need
them still runs, and the rest is reported as `needs-admin`.

If your own account is not an administrator and you elevate with someone else's, run it twice: once elevated, for the
items that need administrator rights, and once normally, for everything that belongs to your account.

```powershell
# Preview. Changes nothing.
powershell -ExecutionPolicy Bypass -File .\Install-All.ps1 -Profile dev -DryRun

# Install
powershell -ExecutionPolicy Bypass -File .\Install-All.ps1 -Profile dev
```

More examples, leaving out the `powershell -ExecutionPolicy Bypass -File` prefix:

```powershell
.\Install-All.ps1 -ListItems                                              # everything available
.\Install-All.ps1 -Profile devops -IncludeItems aws-cli,azure-cli         # a role plus extras
.\Install-All.ps1 -Profile dev -ExcludeItems vscode -IncludeItems zed     # swap a tool
.\Install-All.ps1 -Components shelltools,git-clis                         # only these groups
.\Install-All.ps1 -ConfigFile .\team.json                                 # a shared setup
.\Install-All.ps1 -Mode update -Profile dev                               # upgrade what is installed
.\Install-All.ps1 -Mode audit                                             # check, change nothing
```

`-Help` lists every option.

| Exit code | Meaning |
|---|---|
| 0 | Success |
| 1 | Bad input, or a fatal error |
| 2 | Finished, but at least one item failed |
| 3010 | Success, restart required |

## Roles

| Role | Contents |
|---|---|
| `minimal` | Windows settings, Windows Terminal, PowerShell 7, Git and everyday command-line tools |
| `dev` (default) | `minimal`, Node.js, Python, Git tools, VS Code, WSL and the Docker command line |
| `devops` | `dev` plus Kubernetes, Terraform, GitOps, CI and security tools |
| `sre` | Cluster access, diagnostics, network, load-testing and observability tools |
| `full` | All of the above, more languages, and the AWS, Azure and Google Cloud CLIs |

Some things are always your choice:

- **Cloud CLIs** are only in `full`. Elsewhere, add the ones you use.
- **AI coding agents** are in no role.
- **Container engine:** the default is the Docker command line without a local engine, for use with remote hosts.
  Choose `docker-desktop`, `podman` or `rancher-desktop` to run containers on the PC. Docker Desktop needs a paid
  subscription in larger companies.

## Tools in Linux (beta)

Many developers prefer their tools in Linux.
Choose **Linux (WSL)** on the Tools step of the app, or add `-ToolsIn wsl` on the command line.

- Command-line tools and terminal agents go into Ubuntu under WSL 2.
  Editors, browsers and other apps stay on Windows.
- Setup uses the Ubuntu that is already on the PC and keeps what is in it, or installs one.
  If there are several, it asks which to use.
- Docker then means Docker Engine in Linux, without Docker Desktop.
- Bash stays the shell in Linux.
  Zsh is a choice on the Tools step.
- `code .` in Linux opens the folder in VS Code on Windows.
  Setup adds the WSL extension to VS Code for this.
- A new Linux user has no password.
  The app offers to set one in a terminal, and does not see it.

Without this choice, everything goes into Windows.

## Sharing a setup

Export a file from the app, or write one, and give it to your team. Every field is optional.

```json
{
  "schemaVersion": 1,
  "profile": "devops",
  "includeItems": ["aws-cli", "docker-desktop"],
  "excludeItems": ["lazygit"],
  "devDrive": "auto",
  "toolsIn": "windows",
  "distroName": "auto",
  "nodeVersion": "lts",
  "pythonVersion": "3.13"
}
```

## Your own AI model (optional)

"Describe your work" suggests a setup from your own words.
It works offline and without AI.
For suggestions from a model, open **Settings > AI model** and enter the address, key and model name of any service with an OpenAI-compatible API, such as OpenAI, LiteLLM or Ollama.

- WackOps includes no model and no key, and contacts nobody until you connect one.
- It sends your text and the list of tools, and your current choices when you change something. **See what is sent** shows it.
- The model can only pick from the list. It never writes anything that runs, and you check its suggestions before you install.
- The key is kept in Windows Credential Manager, for that address only. Other programs that you run could read it there, so use a key with a spending limit.

## Where things go

| What | Where |
|---|---|
| Reports and logs | `%LOCALAPPDATA%\WinDevBootstrap\runs\` |
| Originals of changed files | `%LOCALAPPDATA%\WinDevBootstrap\backups\` |
| Your PowerShell additions | `~\.config\windev-bootstrap\profile.local.ps1` |
| Your Git Bash additions | `~/.bashrc.d/*.bash` |

WackOps never writes to the last two, so put your own changes there.
Some folders keep the app's first name, WinDev Bootstrap, so that an update loses nothing.

## Security

- Most tools come from WinGet, which checks each download's hash. GitHub binaries are checked against the
  checksums published with the release.
- Versions are the latest available, not pinned.
- Never put passwords or tokens in a settings file. Sign in to each tool after installing it.

## Privacy

WackOps has no account, no telemetry and no advertising, and it sends nothing about you to its authors.
It goes online to look up and download the tools you choose, from WinGet, GitHub, Ubuntu and the makers of the tools.
These services see your IP address, as with any download.
"Describe your work" runs on your PC.
Its text leaves the PC only if you copy it into an AI chat yourself, or connect your own AI model.
The tools you install have their own privacy policies.

## Uninstall

Remove the app under **Settings > Apps > Installed apps**.
The tools it installed stay.
The [setup guide](WINDOWS_SETUP_GUIDE.md#10-undo) explains how to undo the rest.

## More

- [Setup guide](WINDOWS_SETUP_GUIDE.md): Dev Drive, WSL, containers, sign-in, troubleshooting and undoing changes
- [Architecture](docs/ARCHITECTURE.md): the catalog, settings file and event formats, and how to add a tool

## Licence

[MIT](LICENSE). The licences of the libraries in the app are in `resources\THIRD-PARTY-NOTICES.txt` where it is
installed. The tools it installs have their own licences, and some, such as Docker Desktop, need a paid
subscription in larger companies.
