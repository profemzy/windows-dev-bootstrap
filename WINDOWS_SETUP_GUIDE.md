# Setup guide

How to take a new Windows PC to a working setup. For the options and roles, see the [README](README.md).

## 1. Before you start

1. Install all Windows updates and restart.
2. Open Microsoft Store and update **App Installer**, which provides WinGet.
3. Optional: create a Dev Drive (next section). It is easier now than after you have projects.

## 2. Dev Drive (optional)

A Dev Drive is a volume tuned for source code and package caches. It needs Windows 11 22H2 or later and at least 50 GB.

Create one in **Settings > System > Storage > Advanced storage settings > Disks & volumes > Create a Dev Drive**.

The `devDrive` setting decides how it is used:

| Value | Result |
|---|---|
| `auto` (default) | Uses your Dev Drive if you have one, otherwise the same as `none` |
| `none` | Projects go in `%USERPROFILE%\Projects`, and package caches stay where they are |
| A letter, such as `E` | Uses that drive, whether or not it is a Dev Drive |

On a chosen drive you get `Projects`, `Tools\bin` and `Cache`. Package managers are pointed at `Cache` through user
environment variables. Existing choices are kept: a variable you already set, or an existing Rust, Go or mise folder,
is not moved.

## 3. Run it

Preview first, then install, from the app or the command line. The whole run can take a while on a new PC, and the
Visual Studio C++ Build Tools, required by Rust, are several gigabytes.

**Your account is not an administrator?** When Windows asks for another person's administrator account, that run can only
change that person's profile, so it does just the items that need administrator rights and marks the others `skipped`.
Run it again normally, without elevating, to set up your own account.

If the result says **restart required**, restart Windows and run the same setup again. It continues with what is left.

## 4. WSL

Turning on WSL usually needs a restart, so on a new PC expect two runs: the first enables WSL, the second installs the
Linux distribution. Then open the distribution once to create your Linux user.

- With your tools in Linux (`-ToolsIn wsl`, or **Linux (WSL)** in the app), you do not have to open it first.
  Setup creates your Linux user, and the app then offers to set a password.
  On the command line, the log shows the command for that.
- An existing `.wslconfig` is never replaced by the installer. The app has an editor for it.
- `wsl-toolset` is optional. It installs Ansible and rsync in Linux and lets you call them from PowerShell and Git Bash.
- Windows files are under `/mnt/c`. For heavy Linux work, keep the project inside the Linux file system, which is faster.

## 5. Containers

With the default Docker command line, connect to a Docker host over SSH:

```powershell
docker context create my-server --docker "host=ssh://user@server"
docker context use my-server
docker ps
```

To run containers on the PC, choose `docker-desktop`, `podman` or `rancher-desktop` instead.

## 6. Sign in

The app lists the sign-in steps for the tools you have. The common ones:

```powershell
ssh-keygen -t ed25519      # create an SSH key, protected by a passphrase
gh auth login              # GitHub
aws configure sso          # AWS
az login                   # Azure
gcloud init                # Google Cloud
```

If your commits have no name or email yet:

```powershell
git config --global user.name  "Your Name"
git config --global user.email "you@example.com"
```

## 7. Shells

PowerShell and Git Bash get the same shorthands, but only for tools that are installed and names that are free.

| Shorthand | Runs |
|---|---|
| `gs`, `gd`, `glog` | Git status, diff and a compact log |
| `k`, `kctx`, `kns` | `kubectl`, `kubectx`, `kubens` |
| `tf` | `terraform` |
| `lg`, `lzd` | `lazygit`, `lazydocker` |
| `proj` | Goes to your projects folder |

Put your own settings in `~\.config\windev-bootstrap\profile.local.ps1` (PowerShell) and `~/.bashrc.d/*.bash`
(Git Bash). They load last, so they win.

Windows PowerShell 5.1 loads the profile only if its execution policy allows scripts. The tool never changes that policy.

## 8. AI agent instructions (optional)

The `agents-migrate` component keeps shared instructions in `~\AGENTS.md` and points the AI coding agents you have
installed to it. It adds a line to an existing instruction file and never replaces your content.

It supports Claude Code, Codex CLI, GitHub Copilot CLI, Antigravity CLI, Gemini CLI, OpenCode, Qwen Code, Factory Droid,
Kiro and Crush. An agent counts as installed if its command or settings folder exists. To add another, edit
`config/agents/agents.json`.

## 9. Troubleshooting

| Problem | What to do |
|---|---|
| WinGet is missing or fails | Update **App Installer** in Microsoft Store, then run again |
| An item says `needs-admin` | Run again as administrator. Finished items are skipped |
| Items are `skipped` because of a different account | Run again without administrator rights. See section 3 |
| A new command is not found | Open a new terminal, which picks up the updated PATH |
| The terminal font is `skipped` | Open Windows Terminal once, then run again |
| An item `failed` | Read its message in the results, or open the log in `%LOCALAPPDATA%\WinDevBootstrap\runs\` |

## 10. Undo

### Remove the app

Close WackOps, open **Settings > Apps > Installed apps**, find it and choose **Uninstall**.
This removes the app only.
The tools and settings that it installed stay.

Reports, logs and copies of changed files stay in `%LOCALAPPDATA%\WinDevBootstrap`.
The folder keeps the app's first name.
Delete it when you no longer need the copies.

If you used the command line only, delete the folder that you downloaded.

### Remove what it installed

There is no single button for this, because you may rely on some of it by now.

- **Tools:** use **Settings > Apps**, or `winget uninstall --id <id>`.
- **Changed files:** copies are in `%LOCALAPPDATA%\WinDevBootstrap\backups\`. Each folder's `manifest.json` says where
  every file came from.
- **Shell setup:** remove the marked block from your PowerShell profile and `~/.bashrc`.
- **Environment variables:** Start > "Edit environment variables for your account".
- **Tools in Linux:** remove them in Ubuntu, with `sudo apt remove <package>` or `mise uninstall <tool>`.
- **WSL:** `wsl --unregister <name>` deletes the distribution **and all files in it**.
