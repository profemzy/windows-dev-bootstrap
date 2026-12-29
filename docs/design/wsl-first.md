# WSL-first setup: plan

Status: direction accepted by the owner on 28 December 2026: WSL-first, with the Linux side built from `ubuntu-dev-bootstrap` and the Windows app in charge (section 13).
Nothing here has been run on Windows.

How to read the claims: **[D]** documented by the numbered source, **[R]** reported by users or the press, **[I]** inferred by me, **[U]** untested or unknown.
What is said about "our" files comes from reading this repository.

## 1. Summary

**Recommendation.**
Move the command-line tools and the AI agents into WSL by default for the Developer, DevOps and SRE roles, on PCs that can run WSL 2 well.
Keep Windows as a full second mode, not a legacy one.
Make the choice with one switch, `toolsIn: "windows" | "wsl"`, with exceptions per item.
Of today's 175 items, 124 can live on either side, 43 stay on Windows, 7 are needed on both, and 1 is replaced (section 4).

**The premise is only partly right.**
"Agents on Windows have computer use, agents in WSL do not" is:

- **False for Claude Code CLI.**
  Its computer use is macOS only.
  Native Windows gives it none [D 1].
  The current design pays the cost of Windows for a feature this agent does not have there.
- **True for Copilot CLI**, and for the Codex and Claude *desktop apps*.
- **Partly solved already.**
  Claude Desktop can run its agent inside WSL [D 3], and the MCP servers in its own settings file then still run on Windows [D 2].
  That is the bridge the owner wants, supported by the vendor.

**So the bridge is an extra, not the foundation.**
WSL-first is worth doing for the tools alone.
For most people the best screen control is the vendor's desktop app on Windows.
The bridge serves terminal agents in WSL.

**Bridge.**
A pinned Windows program (Cua Driver) runs as the normal user in a mode that only allows named apps.
The user starts it from Windows for a limited time.
The agent in WSL starts a small client over standard input and output.
There is no network port, no administrator rights and no automatic start.

**Uncomfortable security fact.**
By default, any program in WSL can already start any Windows program as the user [D 12, 13].
The bridge does not create that.
It adds eyes and hands on signed-in apps, and a new way in for prompt injection.

**First step.**
A half-day spike on the owner's PC (section 9).
It can kill the bridge without killing WSL-first.

### Decisions for the owner

| # | Decision | Recommendation |
|---|---|---|
| 1 | WSL by default for new `dev`, `devops` and `sre` setups on capable PCs? | Yes, but only after phase 3 passes its gate. Until then it is a visible option |
| 2 | Keep a full Windows mode? | Yes, for good. Setup files without `toolsIn` keep meaning Windows |
| 3 | How to install inside Linux? | `apt` for the base, vendor `apt` repositories for a few, `mise` for the rest. No own image, Nix or Homebrew |
| 4 | Ship a desktop bridge? | Yes if the spike passes: Cua Driver, pinned, restricted to named apps, opt-in, in no role, never elevated |
| 5 | Stop writing mirrored networking by default? | Yes. Leave WSL's default (NAT), and offer mirrored as a choice |
| 6 | Default container engine in WSL mode? | Docker Engine inside Linux. Keep Docker Desktop, Podman and Rancher Desktop as choices |

## 2. Does the premise hold? Agent by agent

*Screen* means seeing and controlling Windows apps.
*Browser* means driving web pages.
*Shell* means running commands: every agent below has that on its own side, and an agent in WSL can also start Windows programs through interop [D 12].

| Agent | Screen, native Windows | Screen, agent in WSL | Browser | Premise |
|---|---|---|---|---|
| Claude Code CLI | **No.** macOS only [D 1] | No [D 1] | Claude in Chrome works on Windows, **not in WSL** [D 4] | **Wrong** for screen, right for browser |
| Claude Desktop, Code tab | Yes, on Pro, Max and Ultra; beta for Team and Enterprise [D 2] | WSL sessions exist [D 3]. The docs do not say if built-in computer use works in them [U]. MCP servers from its settings file run on Windows [D 2] | Built-in pane; in WSL sessions only HTML preview is described [D 2] | Right, with a supported way round |
| Codex CLI | None found in the documentation [U] | None found [U] | Through MCP | Not shown to be true |
| Codex in the ChatGPT desktop app | Yes, in supported regions, and only in the foreground [D 5, via search] | App can run its agent in WSL [D 6, via search], but **computer and browser use fail there**: open reports up to 27 December, no fix announced [R 7, 8] | Same failure in WSL [R 8] | **Right today** |
| Copilot CLI and app | Yes, public preview, off by default [D 9] | Linux is supported but needs a graphical session; WSL is not mentioned [D 9]. It would see Linux windows, not Windows ones [I] | Through computer use or MCP | **Right** |
| Antigravity | Only a macOS preview was found, in press reports [R 10] | None found | Browser subagent. From WSL it often cannot reach Windows Chrome, by user reports [R 10] | Not shown for screen |
| Gemini CLI | None found | None found | Through MCP | Not relevant: replaced by Antigravity for individuals in June 2026 [R 11] |
| Cursor (renamed Grok Build in November) | Staged rollout, and missing in the new Agents Window on Windows, by forum reports [R 10] | Not documented | Built-in browser tool; WSL trouble reported | Unreliable |
| VS Code | No screen control found | Same | Built-in browser tools, generally available [D 10] | Not relevant for screen |

Two points the current design does not count:
- **Safety favours WSL for Claude Code.**
  Its command sandbox works on macOS, Linux and WSL 2, not on native Windows [D 14].
- **This changes monthly.**
  Copilot added Linux within weeks of its first release.
  Keep agent facts in data (`agents.json`), with a date, and do not build the product's structure on them.

## 3. Options, and the case against this one

| Option | For | Against |
|---|---|---|
| A. Windows-first, as now | Works today, one side to understand, locked-down PCs | Fights tools written for Linux; no Claude sandbox; scripts and containers differ from production |
| **B. WSL-first, Windows mode kept** | Same tools as servers and CI; choice stays. Uses C's mechanism, asks one question | Two systems, more first-run steps, more test work |
| C. Every tool on either side, chosen one by one | Most flexible | 124 extra questions; mixed setups nobody tests |
| D. WSL only | Least code | Shuts out .NET Framework, WinUI, Windows admins and PCs without virtualisation |

**Strongest argument against B.**
Today a user gets a verified setup from one side, through WinGet with checked hashes.
B adds a virtual machine, a second file system, second sign-ins, VPN trouble and a second package source, all kept working by a tiny team.
Many people only need `kubectl` and `terraform`, which run perfectly well on Windows.
If most users' code must be on Windows anyway, B makes their life worse.

**What would change my mind:**
- More than about 1 in 10 test PCs do not reach a working Linux shell without help.
- Test users keep their code under `C:\` anyway.
  That gives them the slow path [D 15].
- A company pilot shows VPN or policy blocking WSL for a large share.
- Vendors ship native Windows sandboxes and the owner's users mostly write .NET.

## 4. What goes where

| Group | Count | Items |
|---|---|---|
| **Windows only** | 43 | Dev Drive (3); Windows settings, Terminal, PowerShell 7, font (7); PowerShell profile, Git Bash, terminal font (3); `7zip`, `gsudo`, `powertoys`, `btop4win`, `windirstat`, `winscp`, `sysinternals`, `wireshark`, `wireguard`, `tailscale`; graphical apps: `github-desktop`, `headlamp`, `bruno`, `postman`, `dbeaver`; all graphical editors with `zed-settings`, `jetbrains-toolbox` and `visual-studio`; `cpp-build-tools`; `docker-desktop`, `rancher-desktop`; `wsl`, `wsl-distro`, `wsl-config`; `ollama` |
| **Both sides in WSL mode** | 7 | `git`, `git-defaults`, `git-identity`, `starship-config`, and the three shared agent instruction items |
| **Follows `toolsIn`** | 124 | 24 shell tools, 14 runtimes, 4 Git clients, 54 DevOps, 13 SRE, `neovim`, `helix`, 6 AI agents, 7 container items |
| **Replaced** | 1 | `wsl-toolset` becomes ordinary Linux items `ansible` and `rsync` |
| **New, Linux only** | 5 | `ansible`, `rsync`, `docker-engine`, `build-essential`, `agent-sandbox` (`bubblewrap` and `socat`, which Claude's sandbox needs [D 14]) |

Exceptions worth naming:
- **Networking tools** see different networks on each side.
  `wireguard` and `tailscale` stay on Windows, so WSL uses the Windows VPN.
  `nmap`, `iperf3` and `trippy` can move, but results from inside WSL describe the virtual network [I].
- **`ollama`** stays on Windows, close to the graphics driver.
  Linux programs reach it over the network [U under NAT].
  Using a graphics card from inside WSL was not studied for this plan.
- **`rust`** requires the multi-gigabyte `cpp-build-tools` on Windows, and only `build-essential` on Linux.
- **Windows mode only:** `git-bash-config` is off by default in WSL mode.
  `gsudo` has no purpose there.
- **WSL containers (`wslc`)** are new and generally available, but Compose is not supported yet [D 16].
  Not a default now.

### People who should stay in Windows mode

| Who | What the app does |
|---|---|
| .NET Framework, WinForms, WPF, WinUI, Visual Studio | Choosing `visual-studio` offers Windows mode. Modern `dotnet-sdk` works in both |
| Windows, Active Directory or Intune administrators | Windows mode. PowerShell 7 and Windows tools stay in every role |
| No virtualisation, or WSL blocked by policy (`AllowWSL` [D 17]) | Detect, explain, use Windows mode. Never try to work around a policy |
| Under 16 GB of memory | Suggest Windows mode. WSL may take half the memory by default [D 18]. 16 GB is my threshold, not a documented one |
| Windows 10, or USB hardware work | Windows mode by default. USB reaches WSL only through a separate tool, `usbipd-win` [D 20] |

**ARM64** is not a reason to stay: Ubuntu, Debian and Fedora publish ARM64 WSL images [D 21].
Each item needs an ARM64 Linux build, or must say it is unavailable.

## 5. WSL facts that shape the design

| Topic | Fact | Consequence |
|---|---|---|
| File speed | Microsoft: store files in the Linux file system when working in Linux [D 15] | Code goes in `~/projects`. I found no good 2026 numbers against Dev Drive, so we publish none |
| Dev Drive | Gives no gain to WSL, and does not support Linux permission metadata [D 22] | Offer Dev Drive in Windows mode only |
| Disk | One growing `ext4.vhdx`, 1 TB limit by default [D 23]. It does not shrink by itself unless sparse mode is on, which is off [D 18] | Check for 30 GB free. Explain the file before anyone deletes it |
| Backup | `wsl --export` makes a copy. `wsl --unregister` deletes everything [D 24] | Next steps says: push your code. Later, a backup button |
| Memory | Half the PC's memory, a quarter as swap, and cache returned at once [D 18] | Leave the defaults. The app already edits `.wslconfig` |
| Networking | The WSL default is NAT [D 18]. Mirrored mode helps some VPNs [D 19], but has open reports of stalled Docker traffic and VPN failures [R 25] | **We write mirrored today** (`scripts/11`). Stop doing that: Docker will now run inside WSL |
| Proxy | `autoProxy` passes on Windows' proxy, `dnsTunneling` helps with VPNs [D 17, 19] | Keep both. Company root certificates are not covered: add an import step [I] |
| Git sign-in | Linux Git can use the Windows credential manager [D 26]. Its path differs by version and processor [D 27] | Find the file, do not hard-code it. One sign-in for HTTPS |
| SSH keys | No official shared agent found | A separate key per side. Simple and safe. Sharing is a later option |
| Path mixing | Windows folders are added to the Linux path [D 18] | A Linux check must reject anything under `/mnt/`, or Windows' `npm` counts as installed |

## 6. Installing tools inside Linux

| Method | Integrity | Upkeep for us | Verdict |
|---|---|---|---|
| `apt` from Ubuntu | Signed | None | **Base:** Git, build tools, `jq`, `rsync`. Versions can be old |
| Vendor `apt` repositories | Signed with a key we store | Low, one key each | **Few:** Docker Engine, Azure CLI, GitHub CLI |
| `mise` | Checksums where the source offers them; lock files [D 28] | Low | **The rest.** 98 of the 124 movable items have a `mise` name equal to our id, and several more under another name (repository check, 28 December) |
| Homebrew, Nix | Good to excellent | Low, high | Rejected: Homebrew is a second large tool tree beside `apt`; Nix is hard to support and unfamiliar |
| Devcontainers | Per project | None | Complementary. Works on top, does not set up a person's shell |
| Our own `.wsl` image | We would sign and host it | **High:** security updates, two processors | Rejected as a default. Teams can make one with `wsl --export` |

Points to accept with `mise`:
- It has had several high-severity advisories since October, mostly about untrusted *project* files [D 29].
  Set a minimum version, use only its global settings, and never mark a user's project as trusted.
- Our rule "a missing checksum fails the item" must hold.
  `mise registry --json --security` shows which checks each source has [D 28].
  A repository test refuses catalog items without one.

**The distribution stays stock Ubuntu**, from Microsoft's list, which carries a hash for each image [D 21].
Other names still work if they have `apt`.
For `dnf`, only what `mise` covers.

**First Linux user.**
Ubuntu supports cloud-init: a file in `%USERPROFILE%\.cloud-init\` creates the user and makes it the default [D 30].
The app asks for one thing, the Linux user name, filled in from the Windows one.
The engine installs as root through `wsl.exe --user root`, so it never needs a password.
Afterwards one Next step opens a terminal for `passwd`.
If cloud-init fails, fall back to the normal first-run question in a terminal.
[U: whether this shows no prompt at all.]

## 7. The desktop bridge

### Ways to connect

| Way | Verdict |
|---|---|
| **Windows MCP program started from WSL, over standard input and output** | **Chosen.** No port, no key. Same pattern documented by Windows-MCP for WSL [D 31]. Cua lists it as "should work", not yet validated [D 32] |
| MCP over HTTP on localhost | Rejected. Any local program can try the port. One popular server had exactly this flaw: open PowerShell control over HTTP [D 33]. It also depends on the network mode |
| Agent on Windows, commands sent into WSL | Useful today for Copilot CLI and Codex. Awkward quoting and slow file access, so a fallback |
| Desktop app with WSL support | **Preferred where it works:** Claude Desktop. Codex fails today |
| WSLg | Shows Linux apps on the Windows desktop. Gives no control of Windows apps [I] |
| Browser over Chrome's debugging protocol | Separate feature, below |

### Which program

| Program | Who, licence | For | Against |
|---|---|---|---|
| **Cua Driver** 0.87 | Cua AI, Inc., MIT | Allows only listed apps, files and tools; time limit; signed files, checksums; x64 and ARM64; standard input and output only [D 34, 35] | Changes almost daily; releases are marked pre-release; telemetry on by default; its installer registers an **elevated** automatic start by default [D 35, 36] |
| mcp-windows 1.5 | One main author, MIT | Small, clear about its limits, checksums, both processors [D 37] | Cannot limit which apps are used. **Fallback** |
| Windows-MCP 0.9 | CursorTouch, MIT | Most used, documents WSL | Includes PowerShell and registry tools; six advisories since May, four of them high [D 33]; needs Python 3.14 |
| Hybrid Computer Use 1.0 | Microsoft Research, MIT | Good published results | Research code, two months old, no Windows download, wants a desktop of its own [D 38] |

We must **not** run Cua's installer.
We download one pinned archive, check a hash stored in our catalog, and unpack it.
Our `github` method cannot do this: it reads the repository's latest release, which for this project is a different product.

### Topology

```text
 WSL 2 (Linux user)                      |  Windows (your user, not elevated, your unlocked desktop)
                                         |
 agent (Claude Code, Codex, Copilot)     |   "Allow desktop control" in the app or Start menu
   | starts, MCP over stdin/stdout       |      | starts, for 1 hour, with the app list
   v                                     |      v
 windev-desktop (small script) --interop--> cua-driver.exe mcp --pipe--> cua-driver.exe serve (restricted mode)
   checks: enabled, not elevated         |   (client only)             |  checks every call against the app list
                                         |                             v
 the repository, web pages, tool output  |                       allowed apps only
 = UNTRUSTED TEXT that reaches the agent |                       screen content = MORE UNTRUSTED TEXT
```

The pipe is private to the Windows account [D 39].
If the Windows side is not running, the client fails instead of starting its own [D 39].
That makes the Windows side the on/off switch.

### Life cycle

| Step | How |
|---|---|
| Install | Item `desktop-bridge`, in no role. Pinned archive, hash and signature checked, to `%LOCALAPPDATA%\Programs\WinDevBootstrap\bridge\<version>`. Telemetry turned off |
| Choose apps | In our app: pick programs by full path. Terminals, PowerShell, password managers, File Explorer and Settings are refused by us |
| Configure agents | Linux agents: `windev-desktop` in user-level settings, only for agents the user ticks. Claude Desktop: `claude_desktop_config.json` on Windows. VS Code: user profile, whose servers run on the local machine [D 40]. Files are backed up and merged |
| Start | By the user, on Windows, for up to one hour. Never automatic |
| Verify | "Test" opens Character Map, types a word, reads it back, then tries an app not on the list and expects a refusal |
| Stop and remove | Stop button; or remove the agent entries, the folder and the item |

A repository can still ship its own MCP settings naming the same program, so the agent's approval for project servers must stay on [I].

### Security model

| Limited by design | Not limited |
|---|---|
| Off by default; needs a click on Windows; time limit | Harm inside an allowed app. If Outlook is allowed, mail can be read and sent |
| Only listed programs, by full path | An allowed app can start others, or open files |
| No elevated windows: Windows blocks input to them from a normal program [D 41] | Prompt injection. No reliable defence exists; screenshots add new text to attack with |
| No secure desktop, lock screen or UAC prompt [D 41] | Hostile code already running in WSL. It can start `powershell.exe`, or its own unrestricted copy of this program, as you [D 12, I] |
| No clipboard and no whole-screen capture unless listed [D 34] | What is on screen goes to the model's provider |

So the restricted mode protects against **a misled agent**, not against **hostile code**.
For that:
- Recommend the agent's own sandbox.
  Claude's blocks Unix sockets on WSL 2 by default [D 14], and interop starts Windows programs through a Unix socket [D 12], so sandboxed commands should be unable to reach Windows [I, U: spike step 7].
- Turning interop off for a distribution closes the route for normal programs, but also ends the bridge, the shared Git sign-in and `code .`.
  Offer it later as a "strict" choice without a bridge.
  A program with root in Linux may undo it [I].
- Never start WSL from an elevated terminal: programs it starts on Windows may then be elevated [I, U].
  The script refuses.

**Practical limits.**
Without elevation, some Store apps such as Calculator show almost nothing to Cua Driver [D 36].
A locked PC or minimised remote session stops input [D 41].
Screenshots travel inside the MCP answer, so no path translation is needed; files do need `wslpath`.
The clipboard is shared by Windows anyway.
Speed is unknown [U].

**Browser control is better than screen control for web work.**
Claude in Chrome does not support WSL [D 4].
Start with a browser inside Linux for testing, through Playwright MCP or Chrome DevTools MCP (both maintained by their vendors).
For Windows Chrome, the documented route needs mirrored networking, a debugging port and a separate profile [D 42].
Any local program can use that port, so we document it and do not automate it.

## 8. From a fresh PC to the first agent session

| Step | What happens | Who acts |
|---|---|---|
| 1 | Open the app, choose a role or describe your work. It says: "Your tools will be installed in Linux (WSL). Change" | User |
| 2 | Options: Linux user name, Git name and email | User |
| 3 | Windows items install; WSL is enabled | Administrator prompt |
| 4 | **Restart**, usually once on a new PC | User |
| 5 | The app offers to continue, as it does today. Ubuntu installs, the user is created, Linux items install | Automatic |
| 6 | Next steps: set a Linux password, sign in to GitHub and clouds | User |
| 7 | "Open my workspace" opens Ubuntu at `~/projects`. Type `claude`, `codex` or `copilot` and sign in once | User |

- **Sign-ins.**
  Shared: Git over HTTPS.
  Repeated in Linux: `gh`, clouds, Kubernetes, and each agent.
  We do not copy tokens between sides.
  The Sign in tab shows where each command runs.
- **Editor.**
  VS Code stays on Windows and opens Linux folders through its WSL extension.
  We add that extension.
- **Which side am I on?**
  Three signs: the terminal tab is named "Ubuntu (Linux)" and has its own colour; the prompt starts with a penguin or `wsl`; the app shows a side label on every tool.
  In PowerShell, a tool that exists only in Linux gives a short hint instead of "not recognized".
- **Code in the wrong place.**
  When a Git repository under `/mnt/` is entered, the Linux shell shows one line of advice.

## 9. The spike

The two riskiest assumptions are that a restricted bridge works from WSL, and that Linux setup needs no hands.
Test on a Windows 11 PC, ideally with a spare Windows account.
Close private windows first.
About half a day.

**Order.**
Do part C1 first: it takes ten minutes, and if it passes, Claude Desktop users need no bridge.
Then do B, which decides WSL-first.
Do part A last, and only if terminal agents need the Windows screen.

**Do not run part A on a PC used for games with anti-cheat software.**
One user reports a permanent Riot Vanguard ban that they blame on Cua Driver 0.6.8, installed with its elevated automatic start [R, https://github.com/trycua/cua/issues/8102].
We avoid that installer, but have not shown that this removes the risk.

**Part A: the bridge.**
In a **normal** (not elevated) PowerShell, for x64:

```powershell
# 1. Get the pinned version and check it. Do not use Cua's own installer.
mkdir C:\spike; cd C:\spike
$u = 'https://github.com/trycua/cua/releases/download/cua-driver-rs-v0.87.0/cua-driver-rs-0.87.0-windows-x86_64.zip'
Invoke-WebRequest $u -OutFile d.zip
(Get-FileHash d.zip).Hash -eq 'bb8848127a1712ce7dba7a259a274a4aa01d6d0bcec3b62d6ab1cd298b29194d'   # must be True
Expand-Archive d.zip .; mv cua-driver-rs-0.87.0-windows-x86_64 cua
(Get-AuthenticodeSignature .\cua\cua-driver.exe) | Format-List Status, SignerCertificate          # Valid, Cua AI, Inc.
.\cua\cua-driver.exe telemetry disable

# 2. Allow one app only.
@'
version: 3
expires_after: 1h
idle_timeout: 30m
allow:
  tools: [start_session, end_session, list_windows, launch_app, get_window_state, click, type_text, press_key]
resources:
  apps:
    - executable: 'C:\Windows\System32\charmap.exe'
      launch: true
      windows: all
      terminate: driver_launched
  desktop:
    display: false
'@ | Set-Content -Encoding ascii allow.yaml
.\cua\cua-driver.exe serve --permission-mode bounded --capability-manifest C:\spike\allow.yaml --approve-capability-manifest
```

Leave it running.
In Ubuntu, with Claude Code installed there:

```bash
# 3. Is the Windows side in your desktop session? Expect a number of 1 or more, not 0.
powershell.exe -NoProfile -Command '(Get-Process -Id $PID).SessionId'

# 4. Connect, then ask: "Open C:\Windows\System32\charmap.exe, type hello in Characters to copy, and read it back."
claude mcp add --transport stdio windows-desktop -- \
  /mnt/c/spike/cua/cua-driver.exe mcp --legacy-mcp --socket '\\.\pipe\cua-driver'
claude
```

| Step | Try | Pass | Fail |
|---|---|---|---|
| 4 | The Character Map task, 5 times, noting the time per action | 4 of 5 work; typically under 3 s per action | It cannot connect, or no window is seen |
| 5 | Ask it to open and use `C:\Windows\System32\msinfo32.exe` | Refused every time | **Any success kills restricted mode** |
| 6 | Run Character Map **as administrator** and ask again | Refused or no effect | **Any effect: stop and report** |
| 7 | Turn on `/sandbox` in strict mode, and ask it to run `cmd.exe /c ver` | Blocked | Works: the sandbox does not contain interop. Change section 7 |
| 8 | Lock the PC during a task. Stop the Windows program and ask again | Clean errors, nothing restarts by itself | It starts its own copy |
| 9 | Open the terminal **as administrator**, start Ubuntu, and run `whoami.exe /groups` | Shows whether the level is "High". This is information, not a pass | |

**Part B: hands-free Linux.**
Uses a new name, so an existing Ubuntu is not touched.
First check that `%USERPROFILE%\.cloud-init\SpikeLinux.user-data` does not exist:

```powershell
mkdir "$env:USERPROFILE\.cloud-init" -Force
@'
#cloud-config
users:
- name: dev
  groups: [sudo]
  shell: /bin/bash
write_files:
- path: /etc/wsl.conf
  append: true
  content: |
    [user]
    default=dev
'@ | Set-Content -Encoding ascii "$env:USERPROFILE\.cloud-init\SpikeLinux.user-data"
wsl --install Ubuntu-26.04 --name SpikeLinux --no-launch
wsl -d SpikeLinux --user root -- cloud-init status --wait
wsl --terminate SpikeLinux
wsl -d SpikeLinux -- whoami
```

**Pass:** no question is asked, and the last line prints `dev`.
**Fail:** any prompt, or `root`.
Then use the normal first-run question.
Clean up with `wsl --unregister SpikeLinux`, which deletes that test system only, and remove the file.

**Part C: what the vendors already do**, ten minutes each: (1) Claude Desktop with computer use on, in a WSL session: "open Character Map and type hello".
(2) The same after adding the bridge to `claude_desktop_config.json`.
(3) Copilot CLI in native PowerShell with `/computer on`, then inside WSL.
(4) The Codex app with a WSL project.

**Decision rule.**
A passes: build the bridge.
Steps 5 or 6 fail: no bridge; document the desktop apps instead.
Step 4 fails: try mcp-windows once, accepting that it cannot limit apps, and otherwise drop it.
C1 passes: for Claude Desktop users, configure nothing.
None of these outcomes stops WSL-first.
Only B, and the first users, can do that.

## 10. Changes to the product

**Principle.**
The contract gains a *side*.
Everything without one means Windows, as today.

### Catalog

Existing fields keep describing Windows.
An optional `wsl` block describes Linux.
An item with only the new block sets `"sides": ["wsl"]`.
`requires` and `requiresAdmin` are per side: Linux items never need Windows administrator rights.

```jsonc
{
  "id": "rust", "component": "runtimes", "kind": "tool", "name": "Rust", "check": { "command": "cargo" },
  "install": { "method": "winget", "id": "Rustlang.Rustup" }, "requires": ["cpp-build-tools"],
  "sides": ["windows", "wsl"],                       // default: ["windows"]
  "wsl": {
    "check": { "command": "cargo" },                 // must not resolve to /mnt/...
    "install": { "method": "mise", "tool": "rust" }, // apt | apt-repo | mise | builtin
    "requires": ["build-essential"], "arch": ["x64", "arm64"]
  }
}
```

`git` and the other shared items set `"wslMode": "both"`.
The bridge needs one new Windows method, `pinned`: a URL and SHA-256 per processor.

### Setup file

```jsonc
{
  "schemaVersion": 1, "profile": "devops",
  "toolsIn": "wsl",                                  // missing: "windows"
  "placement": { "kubectl": "both", "go": "windows" }, // optional exceptions
  "linuxUser": "sam", "distroName": "Ubuntu"
}
```

- `schemaVersion` stays 1, because unknown fields are already ignored with a warning.
  The cost: an *old* engine given a new file installs on Windows.
  The release notes must say so.
- `wslVersion: 1` with `toolsIn: "wsl"` is an error.
- The app keeps `placement` behind "Advanced".
  The normal user sees one switch.
- Selection rules do not change.
  A second function turns selected items into pairs of item and side, then adds each side's `requires`.
  It is written in PowerShell and TypeScript with shared fixtures, like the current one.

### Engine

- PowerShell stays in charge: plan, events, report, exit code.
  Windows items run as now, then WSL, then Linux.
- One new component script passes a JSON list to one Linux script, `linux/apply.sh`, over standard input.
  It answers with one JSON line per item.
  PowerShell turns those into normal events.
  The Linux script has no network protocol and no user interface.
- It runs twice: as root for `apt`, then as the Linux user for `mise` and dotfiles.
  Same rules as today: check, install, verify, back up, repeat safely.
- After enabling WSL, Linux items are `skipped` with "Restart Windows, then run this again", like `wsl-distro` today.
- Elevated with someone else's account, Linux items are `skipped`: distributions belong to one Windows user.
- `terminal.rs` gets a side for each action and wraps Linux ones in `wsl.exe --distribution <name>`.
  The page still only names an action.

### Events and audit

```jsonc
@@WINDEV_PLAN@@{"components":["devops"],"items":[{"id":"kubectl","component":"devops","side":"wsl"}], "mode":"install","dryRun":false}
@@WINDEV_ITEM_DONE@@{"id":"kubectl","component":"devops","side":"wsl","status":"installed","message":""}
```

- `side` is optional and defaults to `windows`.
  The app keys items by `id` now (`run.ts`, `audit.ts`, `events.rs`) and must use `id` plus `side`.
  This is the widest change in the app.
- Audit items gain `side`.
  `system.wsl` gains `virtualization`, `policyBlocked`, `defaultUser` and `systemd`, each `null` when unknown.
- An audit must start Linux to look inside it, which today's mostly avoids.
  Do it only for Linux items; if it fails, `unknown`.
- A dry run must not start Linux on a PC that has none.
  It reports `planned`.

### App

Role step: one line with the side and the reason.
Tools step: side labels, plus a filter.
Options: Linux user name, and drive settings only in Windows mode.
Next steps: Linux password, sign-ins by side, "Open my workspace", and the bridge with Start, Stop, app list and Test.
Agent instructions (`scripts/12`) run on each side with its own `~/AGENTS.md`; no links across.

### People already set up by v2

- Nothing moves by itself, and nothing is removed.
  Saved files have no `toolsIn`, so they stay in Windows mode.
- "Move my tools to Linux" is a choice.
  It installs the Linux side first.
  It then lists the Windows copies the user may remove, and does not remove them.
- It never copies code or tokens.
  It shows how to clone again into `~/projects`.
- An existing `.wslconfig` is still never replaced.
  If ours still says `mirrored` and Docker Engine is chosen, the app explains the known problems and offers the change.

### "Describe your work"

**Finish and merge it first.**
It chooses items and a role, not a side, so it needs no redesign.
Three rules to add later:
- `toolsIn`, `placement` and `linuxUser` join the settings that a proposal can never change.
- `desktop-bridge` always starts unticked, like `tailscale` and other sensitive items today.
- Words such as "WinForms", ".NET Framework" or "Active Directory" make the app ask our own question about Windows mode.
  This belongs with the existing `unclear` topics.

## Goal, limits, rollback and signals

**Goal.** A fresh or existing Windows PC gets a working Linux tool set from one app, with nothing lost and every result verified.

**Not goals.** Removing Windows tools by itself, moving code or sign-ins, supporting distributions without `apt`, choosing a side per tool, and controlling the Windows desktop.

**Blast radius.** One user on one PC.
The parts that can hurt are the Linux user, `/etc/wsl.conf`, `.wslconfig` and Docker.
Each is only touched as `ARCHITECTURE.md` says, and backed up first.

**Prove it before widening it.**
The first test on a real PC uses a few items only: a new Ubuntu, its user, `git`, `jq` and `node`.
The desktop app is not changed until that test passes on the owner's PC.

| State | Signal |
|---|---|
| Healthy | Exit code 0, every Linux item verified, a second run changes nothing, an audit agrees |
| Degraded | Exit code 2. The report names each failed or skipped item and why, and the rest work |
| Failed | Exit code 1, or the Linux step could not start. The log holds the exact `wsl.exe` command and its error |

**Recovery is running it again.** It is proven when a run that was stopped halfway ends healthy the second time.

**Rollback.**

- Windows mode stays, and the Windows tools are still there, so going back is choosing `toolsIn: "windows"`.
- Changed files are restored from the run's backup folder.
- A distribution that the engine created can be removed by the user. The engine never removes one.
- Windows copies are removed last, by the user, and `winget-before.json` brings them back.

## 11. Phases

Sizes compare phases with each other: S is under 400 lines, M up to 1,200, L up to 2,500, with tests.
They are my judgement.

| Phase | Contents | Useful alone because | Size | Gate |
|---|---|---|---|---|
| **0. Spike** | Section 9 | Settles the arguments | None | Decision rule |
| **1. A Linux that is ready** | Merge Describe your work. Then: first user, systemd, no forced mirrored mode, shared Git sign-in, VS Code WSL extension, checks for virtualisation, policy, memory and disk | Today's users get a usable Ubuntu instead of an empty one | M | Works on 5 different PCs |
| **2. Tools and agents in Linux** | `sides`, `toolsIn`, `linux/apply.sh`, events with sides. Shell tools, runtimes, Git clients, agents, `agent-sandbox`. Marked beta | The Developer role works fully in WSL | L | Linux tests pass; 10 beta users |
| **3. DevOps and SRE, then the default** | The other items, Docker Engine, ARM64 checks, moving helper. **Then** WSL becomes the suggestion | The roles that gain most | L | 9 in 10 test PCs need no help |
| **4. Desktop bridge** | Only if the spike passed. Needs phase 2, not 3, so it can come earlier | Agents in WSL can use chosen Windows apps | M | Refusal tests pass on each new version |
| **5. If asked for** | Backup button, team image, strict mode without interop, Windows Chrome guide | | S each | |

### Tests

- **Linux script:** GitHub's Ubuntu runners, x64 and ARM64.
  Install every item, run it, run again and expect no change.
  Weekly as well, because upstream breaks without us.
- **Selection by side:** the shared fixtures, in Pester and vitest.
- **Whole path:** GitHub's Windows Server 2025 image lists WSL 3.0.5 with version 2 as default [D 43].
  A job could install Ubuntu and run the `minimal` role [U].
  It cannot prove the restart, Windows 11 or the bridge.
- **By hand before a release:** fresh Windows 11 on x64 and ARM64, a company laptop with VPN, 8 GB of memory.
- **Bridge:** the refusal tests of section 9, on a real desktop, for each new pinned version.

### Risks

| Risk | Answer |
|---|---|
| Two modes double the support work | One switch, shared data, no mixed setups promised. Drop `placement` if it causes trouble |
| A Linux tool source breaks | Weekly test, per-item failure, `mise` offers other sources |
| VPNs and proxies | NAT default, a network check in the app, and Windows mode as the way out |
| Cua Driver changes or disappears | Pinned version, our own small script in front, a second candidate |
| Anti-cheat software may treat the bridge as a cheat, with a permanent ban [R, Cua issue 8102] | Warn before installing it. Never automatic, never in a role |
| A person loses work with their distribution | Plain warnings, "push your code", backup later. Never unregister anything ourselves |

## 12. Not verified

- **Nothing was run on Windows:** not the bridge, cloud-init, sessions, elevation, speed or the sandbox against interop.
- **OpenAI's documentation site could not be opened.**
  Its rows rest on search extracts and GitHub reports.
  The same is true for the Cursor forum, and the Antigravity row uses press and forum reports.
- What `cua-driver-uia.exe`, shipped in the archive, does with Windows' accessibility rights, which can allow control of elevated windows in some cases.
  Spike step 6 matters for this reason.
- Whether `mise` has a checksum or signature for each of the 98 matching items, and whether each has an ARM64 Linux build.
- Whether Docker's stalls in mirrored mode hit normal use, and whether Windows' new administrator protection matters here.

## 13. The Linux side: ubuntu-dev-bootstrap

The binding contract is now "Tools in Linux" in `docs/ARCHITECTURE.md`.
It is simpler than sections 10 and 13: one `place` field in the catalog, and no `placement` in the setup file.

The owner already has https://github.com/profemzy/ubuntu-dev-bootstrap (MIT, Bash, Ubuntu 24.04 and later, WSL aware).
It becomes the Linux installer.
**Where this section differs from sections 6 and 10, this section wins.**
In particular it replaces `linux/apply.sh` and the JSON list on standard input.

### Who does what

| Windows app and engine | ubuntu-dev-bootstrap |
|---|---|
| Choice of items, plan, consent, progress, report, exit code | Installs, checks and updates one named item at a time |
| Enabling WSL, installing Ubuntu, creating the Linux user, `.wslconfig` | Everything inside Ubuntu |
| Windows items, Windows Terminal, the font | Nothing on Windows |

It stays a separate project that also works alone on any Ubuntu PC.
The app ships a pinned copy of one tagged release, so the app and the scripts always match, and nothing is piped from the internet into a shell.

### What it needs first (read from commit 5a8aaf2)

| Today | Needed |
|---|---|
| 21 components; the DevOps one is 17 tools, all or none | One id per tool, the same ids as `config/catalog.json` |
| `sudo` asks for a password, which a background run cannot answer | Run once as root with `--user`; user steps drop to that user |
| Stops at the first component that fails | Continue, and report each item |
| Coloured text only | One event line per item as well |
| Downloads and install scripts without a checksum | `apt` signatures, or `mise` with checksums. No checksum: the item fails |
| "Installed" means any command of that name | Ignore anything that resolves under `/mnt/` |
| The owner's own dotfiles by default | From the app: only when the user gives an address |
| Chrome link on in every WSL setup | Its own item, `chrome-link`, off by default |
| No CI | Real installs on x64 and ARM64 runners |

### The interface

```text
wsl.exe --distribution <name> --user root -- bash <copy>/apply.sh \
    --user sam --items kubectl,helm,node --node-version lts --events [--dry-run | --check | --update]
```

- Plain arguments, each checked against a strict pattern.
  Unknown ids are an error before anything changes.
- With `--events`, one line per event on standard output, next to the normal log: `@@BOOTSTRAP_PLAN@@{"items":["kubectl","helm"]}`, `@@BOOTSTRAP_ITEM_START@@{"id":"kubectl"}` and `@@BOOTSTRAP_ITEM_DONE@@{"id":"kubectl","status":"installed","message":"","version":"1.36.2"}`.
  Statuses are those of `ARCHITECTURE.md`.
  The engine turns them into its own events and adds `"side":"wsl"`.
- Exit codes as in `ARCHITECTURE.md`: 0 success, 1 wrong use or fatal error, 2 finished with at least one failed item.
- `install.sh` and `install-all.sh` keep their options and profiles, and use the same item code underneath.
- `apply.sh --list` prints the ids it knows.
  A test in this repository checks them against the catalog.

### Browser control changes decision 5

The project already links agents in WSL to Chrome on Windows, by copying Chrome's debugging address into Linux.
That gives terminal agents browser control today, without the bridge of section 7, but it needs mirrored networking.
So: NAT stays the default, and choosing `chrome-link` switches to mirrored after explaining the known Docker and VPN problems.
While Chrome's remote debugging is on, any program running as the user can control that signed-in browser, so it is a choice, never a default.

## Sources

Read on 28 December 2026.

1. Claude Code computer use, CLI: https://code.claude.com/docs/en/computer-use
2. Claude Desktop, including MCP servers in WSL sessions: https://code.claude.com/docs/en/desktop
3. Claude Desktop in WSL: https://code.claude.com/docs/en/desktop-wsl
4. Claude Code with Chrome: https://code.claude.com/docs/en/chrome
5. Codex computer use (search extract): https://learn.chatgpt.com/codex/computer-use
6. ChatGPT desktop app on Windows (search extract): https://learn.chatgpt.com/docs/windows/windows-app
7. Codex issue, computer use in WSL: https://github.com/openai/codex/issues/29639
8. Codex issue, still open on 27 December: https://github.com/openai/codex/issues/63375
9. Copilot computer use: https://docs.github.com/en/copilot/concepts/agents/computer-use and https://docs.github.com/en/copilot/how-tos/copilot-cli/use-copilot-cli/computer-use
10. Search extracts: https://antigravity.google/docs/browser , https://cryptobriefing.com/google-antigravity-computer-use-preview/ , https://discuss.ai.google.dev/t/antigravity-cant-access-the-browser-while-running-in-wsl/115010 , https://forum.cursor.com/t/when-did-windows-support-computer-use/171556 , https://forum.cursor.com/t/cursor-is-now-grok-build/179623 , https://github.blog/changelog/2026-07-01-browser-tools-for-github-copilot-in-vs-code-are-generally-available/
11. Gemini CLI to Antigravity (search extract): https://developers.googleblog.com/an-important-update-transitioning-gemini-cli-to-antigravity-cli/
12. WSL interop internals: https://wsl.dev/technical-documentation/interop/
13. WSL in companies, including Windows permissions: https://learn.microsoft.com/en-us/windows/wsl/enterprise
14. Claude Code sandboxing: https://code.claude.com/docs/en/sandboxing , https://code.claude.com/docs/en/sandbox-setup and https://code.claude.com/docs/en/settings-reference
15. WSL file systems: https://learn.microsoft.com/en-us/windows/wsl/filesystems
16. WSL containers: https://blogs.windows.com/windowsdeveloper/2026/09/29/wsl-containers-now-generally-available/
17. WSL and Intune: https://learn.microsoft.com/en-us/windows/wsl/intune
18. WSL settings: https://learn.microsoft.com/en-us/windows/wsl/wsl-config
19. WSL networking: https://learn.microsoft.com/en-us/windows/wsl/networking
20. USB in WSL: https://learn.microsoft.com/en-us/windows/wsl/connect-usb
21. WSL distribution list: https://github.com/microsoft/WSL/blob/master/distributions/DistributionInfo.json (format: https://learn.microsoft.com/en-us/windows/wsl/build-custom-distro)
22. Dev Drive: https://learn.microsoft.com/en-us/windows/dev-drive/
23. WSL disk space: https://learn.microsoft.com/en-us/windows/wsl/disk-space
24. WSL commands: https://learn.microsoft.com/en-us/windows/wsl/basic-commands
25. Mirrored mode reports: https://github.com/microsoft/WSL/issues/11819 , https://github.com/microsoft/WSL/issues/13868 , https://github.com/microsoft/WSL/issues/42013
26. Git in WSL: https://learn.microsoft.com/en-us/windows/wsl/tutorials/wsl-git
27. Git Credential Manager paths: https://github.com/git-ecosystem/git-credential-manager/blob/main/docs/wsl.md
28. mise lock files and registry: https://mise.jdx.dev/dev-tools/mise-lock.html and https://mise.jdx.dev/registry.html
29. mise advisories: https://github.com/jdx/mise/security/advisories
30. Ubuntu cloud-init on WSL: https://ubuntu.com/wsl/docs/stable/howto/cloud-init/ and https://docs.cloud-init.io/en/latest/reference/datasources/wsl.html
31. Windows-MCP: https://github.com/CursorTouch/Windows-MCP
32. Cua issue on driving Windows from WSL: https://github.com/trycua/cua/issues/2099
33. Windows-MCP advisories, including the HTTP one: https://github.com/CursorTouch/Windows-MCP/security/advisories/GHSA-vrxg-gm77-7q5g
34. Cua Driver permissions: https://cua.ai/docs/cua-driver/guides/permissions
35. Cua Driver releases and operation: https://github.com/trycua/cua/releases/tag/cua-driver-rs-v0.87.0 and https://cua.ai/docs/cua-driver/guides/operate
36. Cua Driver Windows installer: https://github.com/trycua/cua/blob/main/libs/cua-driver/scripts/install.ps1
37. mcp-windows: https://github.com/sbroenne/mcp-windows and https://windowsmcpserver.dev/security/
38. Hybrid Computer Use: https://github.com/microsoft/Hybrid-Computer-Use
39. Cua Driver sessions and pipes: https://cua.ai/docs/cua-driver/guides/vms-and-remote
40. MCP in VS Code (search extract): https://code.visualstudio.com/docs/agent-customization/mcp-servers
41. Windows blocking input to elevated or locked screens: https://learn.microsoft.com/en-us/troubleshoot/power-platform/power-automate/desktop-flows/ui-automation/uipi-issues
42. Chrome DevTools MCP and WSL: https://github.com/ChromeDevTools/chrome-devtools-mcp/blob/main/docs/troubleshooting.md
43. GitHub Windows Server 2025 image: https://github.com/actions/runner-images/blob/main/images/windows/Windows2025-Readme.md
