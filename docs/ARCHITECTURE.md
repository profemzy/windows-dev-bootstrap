# Architecture and contracts

WackOps sets up a fresh Windows PC for developers, DevOps engineers and SREs.
It has three layers, joined by the contracts in this document:

1. **Catalog** (`config/catalog.json`): the single source of truth for components, items and profiles.
2. **Engine** (`Install-All.ps1`, `lib/`, `scripts/`): reads the catalog and changes the machine.
3. **Desktop app** (`desktop/`): renders the catalog, writes a config file, runs the engine, shows events.

## Principles

- **Generic.** No assumed drive letter, username, distro release, editor, cloud, container engine or AI agent.
  Opinionated items are opt-in. Works on Windows 11 (any edition) and best-effort on Windows 10 22H2, x64 and ARM64.
- **Works on a fresh PC.** Everything the engine runs must work in Windows PowerShell 5.1, since that is all a new PC has.
  Keep `.ps1` files ASCII.
- **Never destroy user data.** Back up any existing user file before changing it. Never replace a file the user wrote
  when a managed block or merge will do. Re-running is safe and changes nothing when nothing needs to change.
- **Tell the truth.** An item is `installed` only when that was verified. Failures are reported per item and
  reach the exit code.
- **A model never writes anything that runs.** This is permanent. The model picks from our list, the user decides, the
  engine installs. No command, URL, package id, path or script from a model is run, or offered for copying. Its answer
  can only change the draft selection, which the user reviews before pressing Install.
- **A dry run changes nothing** and exits 0 on a healthy machine.

## The old name

The app was called WinDev Bootstrap up to 2.0.x.
Names that people see are WackOps.
Names that hold a user's data, or that an earlier version left on a PC, never change:

- the identifier `dev.profemzy.windevbootstrap`, which names the folders with settings
- `%LOCALAPPDATA%\WinDevBootstrap` and `%LOCALAPPDATA%\Programs\WinDevBootstrap\bin`
- `~\.config\windev-bootstrap` and the `windows-dev-bootstrap` markers in profiles
- `WINDEV_*` variables, the run lock, and `/var/lib/windev-bootstrap*` in Linux
- the MSI upgrade code in `tauri.conf.json`

The `.exe` installer removes the old app itself (`windows/hooks.nsh`).
The `.msi` does it through the upgrade code, and `windows/old-name.wxs` removes the old shortcuts.
`tools/Test-Upgrade.ps1` checks both in CI against the published 2.0.0.
An `.msi` does not notice an installation made by the `.exe`.

## Catalog schema (`config/catalog.json`)

```jsonc
{
  "schemaVersion": 1,
  "components": [
    {
      "id": "shelltools",
      "order": 3,
      "name": "Shell & CLI tools",
      "category": "Core",               // Core | Languages | DevOps & SRE | Editors & AI
      "description": "One or two plain sentences.",
      "script": "scripts/03-Install-ShellTools.ps1"
    }
  ],
  "items": [
    {
      "id": "kubectl",                  // unique, [a-z0-9-]+
      "component": "devops",
      "kind": "tool",                   // tool | setting
      "name": "kubectl",
      "description": "Kubernetes command-line client.",
      "aliases": ["k8s", "AKS"],        // optional: other words for it, see "Describe your work"
      "group": "Kubernetes",            // heading within the component
      "default": true,                  // selected when its component is selected
      "requiresAdmin": false,
      "check": { "command": "kubectl" },
      "install": { "method": "winget", "id": "Kubernetes.kubectl" },
      "homepage": "https://kubernetes.io/docs/reference/kubectl/",
      "exclusiveGroup": null,           // optional: at most one selected item per value
      "requires": [],                   // optional: item ids that are selected along with this one
      "place": "follows",               // optional: where it lives, see "Tools in Linux". Default "windows"
      "wslRequires": [],                // optional: replaces "requires" when the item is only in Linux
      "auth": null                      // optional: { "command": "gh auth login", "description": "..." }
    }
  ],
  "profiles": [
    {
      "id": "devops",
      "name": "DevOps Engineer",
      "description": "...",
      "components": ["windows", "shelltools"],
      "items": ["terraform"],           // optional: extra items beyond component defaults
      "excludeItems": []                // optional
    }
  ]
}
```

`check` holds `command` (string) and/or `paths` (array; environment variables in `%VAR%` form).

`install.method` is one of:

| Method | Fields |
|---|---|
| `winget` | `id`, optional `source` (default `winget`), `scope`, `override` |
| `github` | `repo`, `binary`, `assets` `{ "x64": regex, "arm64": regex }`, `checksums` (regex for the checksum asset) |
| `script` | `url`, optional `fallback` (another install object) |
| `npm` | `package` |
| `builtin` | none; the component's script implements it (settings, WSL features, mise runtimes) |

**Component ids:** `devdrive`, `windows`, `shelltools`, `shells`, `runtimes`, `git-clis`, `devops`, `sre`,
`editors`, `ai-agents`, `wsl-docker-cli` (shown as "Containers & WSL"), `agents-migrate` (shown as
"Shared AI agent instructions"; opt-in, in no profile).

**Profile ids:** `minimal`, `dev`, `devops`, `sre`, `full`. The default is `dev`.

### Resolving a selection

1. Components come from `components` if non-empty, otherwise from the profile. Remove `skip`.
2. Items are the `default: true` items of those components, plus the profile's `items`, minus its `excludeItems`
   (the profile's lists apply only when the profile supplied the components).
3. Add `includeItems`, remove `excludeItems`. An included item brings in its component.
4. Add `requires` transitively. In an `exclusiveGroup`, an explicitly included item beats a default one;
   two explicit ones are an error.

Unknown ids are an error (exit 1). Components always run in catalog order. The engine (PowerShell) and the app
(TypeScript) both implement this; both are tested against `tests/fixtures/selection-cases.json`:
an array of `{ "name", "config", "expectComponents", "expectItems" }` (or `"expectError": true`), order-insensitive.
Each case names the small catalog it uses in `catalog`, so editing the real one does not break the cases. They also
settle the corners: `skip` drops the profile's extra items of that component, `excludeItems` beats `includeItems`, and
`requires` beats `excludeItems`.

## Config file

Same shape in the CLI (`-ConfigFile path.json`) and in the app (import/export, and how it starts every run).
All fields are optional; explicit CLI parameters override it. Unknown fields are ignored with a warning.

```jsonc
{
  "schemaVersion": 1,
  "profile": "dev",
  "components": [],
  "skip": [],
  "includeItems": [],
  "excludeItems": [],
  "devDrive": "auto",          // auto | none | a drive letter
  "projectsDir": "",           // empty: <dev drive>:\Projects, or %USERPROFILE%\Projects without one
  "toolsIn": "windows",        // windows | wsl, see "Tools in Linux"
  "linuxUser": "",             // empty: the distribution's default user, or one named after the Windows user
  "wslVersion": 2,
  "distroName": "auto",
  "nodeVersion": "lts",
  "pythonVersion": "3.13",
  "gitUserName": "",
  "gitUserEmail": "",
  "bundlePath": ""
}
```

`dryRun` and `nonInteractive` are never stored; they are always switches.
An explicit `-Profile` clears `components` read from the file. A relative `bundlePath` is relative to the config file
that holds it, or to the current folder when given on the command line.
A drive letter that does not exist is an error (exit 1).
`devDrive: auto` uses the first real Dev Drive found, else behaves as `none`. With `none`, standalone binaries go to
`%LOCALAPPDATA%\Programs\WinDevBootstrap\bin` and package caches are left where they are. An ordinary drive letter
is accepted as a workspace. Cache variables the user already set are preserved.

## Engine CLI

`Install-All.ps1 [-Mode install|update|audit] [-ConfigFile] [-Profile] [-Components] [-Skip] [-IncludeItems]
[-ExcludeItems] [-ToolsIn] [-LinuxUser] [-DevDrive] [-ProjectsDir] [-WslVersion] [-DistroName] [-NodeVersion] [-PythonVersion]
[-GitUserName] [-GitUserEmail] [-BundlePath] [-DryRun] [-NonInteractive] [-Json] [-ListItems] [-Help]`

- `install`: installs what is missing. `update`: upgrades selected items that are already installed.
- `audit`: read-only. With `-Json`, stdout is exactly one JSON document (below) and nothing else.
- Without admin rights the run continues; items with `requiresAdmin` are reported as `needs-admin`. It never blocks.
- When a standard user elevates with another person's administrator account, the user profile, HKCU and PATH in that
  process belong to the administrator. Items without `requiresAdmin` are then `skipped` with the reason (`unknown` in
  an audit), and the rest run without touching user variables. If the engine cannot tell, it carries on as usual.
- An audit runs the component scripts with `Mode` `audit` and `DryRun` set, so `-Test` blocks must be read-only.
- Dry runs and audits never accept WinGet source agreements. What WinGet then refuses to say is `unknown`.
- `-NonInteractive` takes each prompt's default.

**Exit codes:** `0` success; `1` bad input or fatal error; `2` finished, but at least one item failed;
`3010` success, restart required. A failure takes precedence over a restart.

**Audit JSON:**

```jsonc
{
  "schemaVersion": 1,
  "system": {
    "osName": "", "osVersion": "", "build": 26100, "architecture": "x64", "hostname": "", "username": "",
    "isAdmin": false, "elevatedAsOtherUser": false, "powershellVersion": "", "wingetVersion": null, "wingetFound": false,
    "developerMode": false, "longPaths": false, "sshAgentRunning": false, "rebootPending": false,
    "drives": [{ "letter": "C", "label": "", "fileSystem": "NTFS", "sizeGb": 0, "freeGb": 0,
                 "isDevDrive": false, "isTrusted": false }],
    "wsl": { "available": false, "distros": [{ "name": "", "state": "", "version": 2, "isDefault": true }] }
  },
  "items": [{ "id": "kubectl", "status": "installed", "version": null, "path": null }]
}
```

Audit item `status` is `installed`, `missing` or `unknown`. A probe that fails gives `unknown`/`null`, never a guess.
So the flags in `system`, `isDevDrive`, `isTrusted` and a distribution's `state` can be `null`.
`elevatedAsOtherUser` is `true`, `false`, or `null` when Windows cannot say who is signed in.

## Event protocol (engine to app)

Active when `WINDEV_GUI_MODE=1`. The engine sets UTF-8 console output. Each event is one stdout line,
`@@WINDEV_<TYPE>@@<compressed JSON>`; every other line is log text.

| Type | Payload |
|---|---|
| `PLAN` | `{ components: [id], items: [{ id, component }], mode, dryRun }`, once, before any step |
| `STEP_START` | `{ id, name, index, total }` |
| `STEP_DONE` | `{ id, status }`, status `done`, `failed` or `skipped`, optional `message` |
| `ITEM_START` | `{ id, component }` |
| `ITEM_DONE` | `{ id, component, status, message }` |
| `PROMPT` | `{ promptId, prompt, defaultYes }` |
| `SUMMARY` | `{ exitCode, rebootRequired, counts: { <status>: n }, reportPath, logPath, backupDir }`, once, at the end |

Item `status` is `installed`, `updated`, `already-present`, `planned` (dry run), `needs-admin`, `skipped` or `failed`.

The app answers a prompt on stdin with `<promptId> y` or `<promptId> n`. Replies with another id are ignored.
End of input answers **no**, never the default.

## Tools in Linux

With `toolsIn: "wsl"`, command-line tools and terminal agents go into Ubuntu under WSL 2, and apps with windows stay on Windows.
A missing `toolsIn` means `windows`, and then everything in this document works as it did before.
The reasons are in `docs/design/wsl-first.md`. Where that plan and this section differ, this section wins.

### Where an item lives

| `place` | `toolsIn: windows` | `toolsIn: wsl` | Example |
|---|---|---|---|
| `windows` (default) | Windows | Windows | `vscode` |
| `follows` | Windows | Linux | `kubectl` |
| `both` | Windows | Windows and Linux | `git` |
| `windows-mode` | Windows | not offered | `docker-cli` |
| `wsl-mode` | not offered | Linux | `docker-engine` |

An item in Linux has the same id in `linux/apply.sh`. The catalog does not say how Linux installs it.

### Selection

The rules under "Resolving a selection" hold, with these additions:

- An item that is not offered is never a default. If it was asked for by name, it is dropped with a warning, so that one file works in both modes.
- An item that is only in Linux follows `wslRequires` and not `requires`. An item on both sides follows both.
- Any item in Linux brings in `wsl` and `wsl-distro`.
- `toolsIn: "wsl"` with `wslVersion: 1` is an error.

The result is a list of pairs of item and side. Both implementations are tested with the shared fixtures, which gain `toolsIn` and `expectSides`.

### The Linux installer

`linux/` holds a copy of one commit of https://github.com/profemzy/ubuntu-dev-bootstrap.
`linux/SOURCE.json` names the commit and the SHA-256 of every file, and a test compares them.
`tools/Update-LinuxInstaller.ps1` is the only way to change the copy. Never edit it by hand.

The engine copies the folder into a new folder that only root can write to, runs it from there, and removes it afterwards:

```text
wsl.exe --distribution <name> --user root --exec bash <copy>/apply.sh --user <user> --items <ids> --events
        [--node-version <v>] [--python-version <v>] [--dry-run | --check | --update]
```

It prints `@@BOOTSTRAP_PLAN@@`, `@@BOOTSTRAP_ITEM_START@@` and `@@BOOTSTRAP_ITEM_DONE@@` lines, with the item statuses of this document.
The engine turns them into its own events as they arrive. Every other line is log text.
An item without a `DONE` line is `failed`. Ids that the Linux side adds by itself are logged, not reported.

### Order of a run

1. The Windows items of each component, in catalog order. A component with none is not a step.
2. One last step with the id `linux`, for all Linux items. Each item keeps its own component.

If Windows must restart first, or the engine runs as another person's administrator, all Linux items are `skipped` with the reason.
A dry run or an audit never installs or creates a distribution. Without one, Linux items are `planned` or `missing`.

### The Linux user

- `distroName: "auto"` uses the Ubuntu on this PC, whatever its name, and stands for a new `Ubuntu` when there is none.
  With several, the command line asks, and the app makes the user choose.
  Without anybody to ask, the run stops before it changes anything.
  It only asks when something goes into the distribution, which is an item in Linux or `wsl-toolset`.
  `"Ubuntu"` means the same, for older setup files, unless a distribution has exactly that name.
  Any other name is followed exactly.
- The audit gives each distribution `isUbuntu`.
- An existing distribution keeps its default user. It is never changed, unless that user is root.
- A new one gets `linuxUser`, or a valid name made from the Windows user name, without a question and without a password.
- The app then offers a step that sets the password in a terminal, for as long as `passwordSet` is `false`.
  Neither the app nor the engine ever sees a password.
- systemd is turned on in `/etc/wsl.conf` when the file does not mention it.
  An explicit `systemd=false` is kept, with a warning.
  Other settings in that file are kept, and the file is backed up.
- A distribution that was already in use is not restarted.
  The log then gives the command that does it.

### Networking

`wsl-config` no longer sets `networkingMode=mirrored`, except when `chrome-link` is selected, which needs it.
An existing `.wslconfig` is never replaced.

### Events and audit

- `PLAN` items, `ITEM_START`, `ITEM_DONE` and audit items gain `side`: `windows` or `wsl`. Missing means `windows`.
  An item on both sides appears twice, so `id` plus `side` is the key.
- `system` gains `memoryGb`. `system.wsl` gains `virtualization`, `policyBlocked`, `defaultUser`, `passwordSet` and `systemd`, each `null` when unknown.
  The last three are about the chosen distribution, and are only read when it is already running or `toolsIn` is `wsl`.
- An audit looks inside Linux only with `toolsIn: "wsl"`, because that starts the distribution.
- `report.json` gains `side` on each item, `linux` and `changes`.
  `linux` holds the distribution, WSL version, installer commit, user, exact command and exit code.
- `changes` lists changed files with their backups, and a distribution or user that the run created.
  It is also written to `changes.json` during the run, so that a stopped run leaves it behind.
  For Linux it comes from two log lines of `apply.sh`: `Backed up <path> to <path>` and `Created <path>`.
- If something that other tools need fails, such as `mise`, the run exits with 2 even when no planned item failed.

### In the app

- The choice is on the Tools step. Windows is the default.
- Changing it keeps the selection.
  Items that only the other mode offers stay in the setup and are shown as left out.
- The audit runs again when the choice or the distribution changes, because each audit looks at one distribution.
- Nothing can be installed while it is unclear which of several Ubuntu systems is meant.
- Sign-in commands of tools in Linux run there, through `bash -lic`, which reads the PATH from `.bashrc`.
- The installer of the app contains `linux/`.
  The build stops when that folder does not match `linux/SOURCE.json`.

## Describe your work (app)

The box on the Role step turns a description into a proposal.
Without it, the app works as before.
The engine knows nothing about it.
The code is in `desktop/src/core/assistant/`, and the reasons are in `docs/design/ai-assisted-setup.md`.

| Function | Does |
|---|---|
| `matchWords` | Finds items and a role in the user's text. No model, no network |
| `buildPrompt` | Writes the request to copy: fixed rules, roles, tool list, the user's text. Nothing about the PC |
| `suggestWithModel` | Asks the user's own model the same, and once more if the answer cannot be read |
| `testModel` | Tries a connection with made-up tools at the start, middle and end of the list, to see how much the model reads |
| `readProposal` | Checks an answer. Returns a proposal, or problems in plain words |
| `applyProposal` | Changes the draft, through the same functions as the Tools step. If that fails, nothing changes |

**Aliases** are optional on items and profiles, in lower or normal case, ASCII.

- They match whole words, ignoring case, hyphens and a plural `s`.
  The longest match wins.
  The id and name of a tool, and the name of a role, always match, so do not repeat them.
- Two items may share an alias when the word calls for both: "AKS" stands for `azure-cli` and `kubelogin`.
- An alias that ends in `?` only suggests the item, unticked.
  Use it where the word does not settle the choice.
- A tool named after an everyday word (`act`, `just`, `go`) only counts where the text shows that the tool is meant.
  Such words are listed in `EVERYDAY` in `words.ts`.

**What an answer can do.**
The format is in `prompt.ts`.
These rules hold for every source of an answer:

- It can set the role, tick or untick catalog items, and set the Node.js and Python versions if the user wrote them.
  Every other field is ignored: drive, folders, `toolsIn`, Linux user, WSL, distribution, Git identity and `bundlePath`.
- Unknown ids are dropped, never guessed.
  An item whose quote is not in the user's text starts unticked, and so do `tailscale`, `wireguard`, `cloudflared` and `rclone`, which open a network path or copy data out.
- If two container engines are wanted, neither is chosen and the app asks.
  All questions are written by us.
- Its text is shown as plain text.
  A reason with a link or something like a command is discarded.

**The user's own model.**
Optional, and off until the user connects one in Settings.
The code is in `desktop/src-tauri/core/src/assistant/`.

- The request goes out from Rust, as one Chat Completions call without streaming or tools.
  The page cannot reach the network, and supplies text, never a destination.
- A new address needs the user's agreement in a native dialog, after the key and the model name were checked.
  Only `localhost` and loopback addresses written as numbers need none, because any other name can lead elsewhere later.
- When the app runs with another account than the one signed in, it does not use that account's connection.
- `https` is allowed everywhere, and `http` only on this PC or a private network.
  A key is never sent over `http` on a network.
  Redirects are not followed.
- The key is in Windows Credential Manager, for one scheme, host and port.
  It is never in a file, a setup, a log or an error, and it does not go back to the page.
- `assistant.json` holds the address, the model, the format that worked (`jsonSchema`, `jsonObject` or `text`) and the size of the list (`full` or `short`).
  It is never part of a shared setup.
- If the model does not help, the app says why and offers to match words instead.

`desktop/src/core/assistant/score.test.ts` runs `tests/fixtures/assistant-cases.json` through `matchWords` and prints the result by group.
Do not add aliases for single cases: the cases stand for people we have not met.

## Files the engine writes

Under `%LOCALAPPDATA%\WinDevBootstrap\`: `runs\<yyyyMMdd-HHmmss>\report.json`, `run.log` and `changes.json`, and
`backups\<yyyyMMdd-HHmmss>\` holding originals of changed user files with a `manifest.json` of
`{ original, backup }`. Dry runs and audits write none of these.

## Supply chain

Prefer WinGet, which verifies hashes. GitHub binaries must be checked against the release's published checksum file;
a missing or mismatched checksum fails the item. Vendor install scripts are used only when no WinGet package exists
or as a declared fallback, always over HTTPS, and the log says so.

The app ships the licence texts of its libraries. `desktop/scripts/third-party-notices.mjs` collects them on every
build and fails for a licence that is not on its list, or a library without a text.

## Adding a tool

1. Find its exact WinGet id: `winget search <name>`, then `winget show --exact --id <id>`.
2. Add an entry to `items` in `config/catalog.json`, next to its group. With the `winget`, `github` or `npm` method
   no script change is needed, and the app picks it up from the catalog. Leave `default` as `false` unless almost
   everyone who selects the component wants it.
3. To put it in a role without making it a default, add its id to that profile's `items`.
4. Add `aliases` if people use other words for it.
5. Run the tests: `pwsh -Command "Invoke-Pester ./tests"`. They check the catalog too.

## Making a release

1. Set the same version in `desktop/package.json`, `desktop/src-tauri/tauri.conf.json` and
   `desktop/src-tauri/Cargo.toml`.
2. Write the notes in `docs/releases/v<version>.md` and merge them.
3. Push the tag `v<version>` on `main`. CI runs all tests, builds the installers and creates a draft release with
   the notes and `SHA256SUMS.txt`.
4. Read the draft, try its installer, and publish it on GitHub. CI never publishes, and never replaces the files of
   a published release.

## Clarifications

- **Audit:** component scripts run with `Mode = 'audit'` and `DryRun = true`, so `-Test` blocks must be read-only.
  Fields that cannot be determined are `null`, including `isDevDrive` and a distro's `state`. Items that do not apply
  to the PC are `unknown`.
- **Precedence:** an explicit `-Profile` clears `components` saved in a config file.
- **Selection:** `skip` also drops the profile's extra items from that component; `excludeItems` beats `includeItems`;
  `requires` beats `excludeItems`. The fixtures use `tests/fixtures/selection-catalog.json`, not the real catalog.
- **Bad input** emits `SUMMARY` with exit code 1 and no `PLAN`. A named drive that does not exist is bad input.
- **Prompts:** `-NonInteractive` takes each prompt's default. End of input always answers no.
