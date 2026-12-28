import type { ComponentId, ProfileId } from '../types/bootstrap';

export interface ComponentDefinition {
  id: ComponentId;
  stepNumber: string;
  script: string;
  name: string;
  shortName: string;
  category: 'Core' | 'Runtimes' | 'DevOps & SRE' | 'Editor & AI';
  requiresAdmin: boolean;
  description: string;
  tools: { id: string; label: string }[];
}

export interface ProfileDefinition {
  id: Exclude<ProfileId, 'custom'>;
  name: string;
  alias?: string;
  tagline: string;
  components: ComponentId[];
}

export const COMPONENTS: ComponentDefinition[] = [
  {
    id: 'devdrive',
    stepNumber: '01',
    script: 'scripts/01-Setup-DevDrive.ps1',
    name: 'Dev Drive & Build Caches',
    shortName: 'Dev Drive',
    category: 'Core',
    requiresAdmin: true,
    description:
      'Trusts your ReFS Dev Drive for Defender Async Performance Mode, creates Projects/Tools/Cache directories, and redirects 12 package & compiler caches.',
    tools: [],
  },
  {
    id: 'windows',
    stepNumber: '02',
    script: 'scripts/02-Configure-Windows.ps1',
    name: 'Windows 11 Workstation Core',
    shortName: 'Windows Core',
    category: 'Core',
    requiresAdmin: true,
    description:
      'Enables Developer Mode, Win32 Long Paths, file extensions, OpenSSH Agent, JetBrainsMono Nerd Font, Windows Terminal, PowerShell 7, and Git defaults.',
    tools: [
      { id: 'wt', label: 'wt' },
      { id: 'pwsh', label: 'pwsh' },
      { id: 'git', label: 'git' },
    ],
  },
  {
    id: 'shelltools',
    stepNumber: '03',
    script: 'scripts/03-Install-ShellTools.ps1',
    name: 'Modern Shell & CLI Tools',
    shortName: 'Shell CLIs',
    category: 'Core',
    requiresAdmin: false,
    description:
      'Installs 14 high-speed CLI utilities via WinGet and configures git-delta as the global Git pager with zdiff3 conflict markers.',
    tools: [
      { id: 'starship', label: 'starship' },
      { id: 'zoxide', label: 'zoxide' },
      { id: 'fzf', label: 'fzf' },
      { id: 'rg', label: 'rg' },
      { id: 'fd', label: 'fd' },
      { id: 'bat', label: 'bat' },
      { id: 'eza', label: 'eza' },
      { id: 'delta', label: 'delta' },
      { id: 'jq', label: 'jq' },
      { id: 'yq', label: 'yq' },
      { id: 'btm', label: 'btm' },
      { id: 'btop', label: 'btop' },
      { id: 'direnv', label: 'direnv' },
      { id: 'fastfetch', label: 'fastfetch' },
    ],
  },
  {
    id: 'shells',
    stepNumber: '04',
    script: 'scripts/04-Configure-Shells.ps1',
    name: 'PowerShell 7 & Git Bash Config',
    shortName: 'Shell Configs',
    category: 'Core',
    requiresAdmin: false,
    description:
      'Non-destructively wires PowerShell 7 ($PROFILE + PSReadLine + WSL helpers), modular Git Bash (~/.bashrc.d + ~/.inputrc), shared Starship prompt, and Windows Terminal font.',
    tools: [],
  },
  {
    id: 'runtimes',
    stepNumber: '05',
    script: 'scripts/05-Install-Runtimes.ps1',
    name: 'Language Runtimes (5 Toolchains)',
    shortName: 'Runtimes',
    category: 'Runtimes',
    requiresAdmin: false,
    description:
      'Installs Rust (MSVC check + rustup + clippy/rustfmt/rust-analyzer), Go, Python via uv, Node.js via mise, and Bun — with caches rooted on your Dev Drive.',
    tools: [
      { id: 'mise', label: 'mise' },
      { id: 'rustup', label: 'rustup' },
      { id: 'rustc', label: 'rustc' },
      { id: 'go', label: 'go' },
      { id: 'uv', label: 'uv' },
      { id: 'node', label: 'node' },
      { id: 'bun', label: 'bun' },
    ],
  },
  {
    id: 'git-clis',
    stepNumber: '06',
    script: 'scripts/06-Install-GitClis.ps1',
    name: 'Git Platform CLIs & Lazygit',
    shortName: 'Git CLIs',
    category: 'Runtimes',
    requiresAdmin: false,
    description: 'Installs GitHub CLI, GitLab CLI, and Lazygit terminal UI natively via WinGet.',
    tools: [
      { id: 'gh', label: 'gh' },
      { id: 'glab', label: 'glab' },
      { id: 'lazygit', label: 'lazygit' },
    ],
  },
  {
    id: 'devops',
    stepNumber: '07',
    script: 'scripts/07-Install-DevOpsTools.ps1',
    name: 'DevOps, Kubernetes & Cloud CLIs',
    shortName: 'DevOps & Cloud',
    category: 'DevOps & SRE',
    requiresAdmin: false,
    description:
      'Installs 16 WinGet DevOps/Cloud CLIs plus native Windows amd64 binaries for kubectx, kubens, stern, and kubeseal into Tools\\bin.',
    tools: [
      { id: 'kubectl', label: 'kubectl' },
      { id: 'kubectx', label: 'kubectx' },
      { id: 'kubens', label: 'kubens' },
      { id: 'stern', label: 'stern' },
      { id: 'kubeseal', label: 'kubeseal' },
      { id: 'helm', label: 'helm' },
      { id: 'k9s', label: 'k9s' },
      { id: 'kustomize', label: 'kustomize' },
      { id: 'argocd', label: 'argocd' },
      { id: 'flux', label: 'flux' },
      { id: 'terraform', label: 'terraform' },
      { id: 'aws', label: 'aws' },
      { id: 'gcloud', label: 'gcloud' },
      { id: 'az', label: 'az' },
      { id: 'age', label: 'age' },
      { id: 'sops', label: 'sops' },
      { id: 'trivy', label: 'trivy' },
      { id: 'http', label: 'http' },
      { id: 'lazydocker', label: 'lazydocker' },
      { id: 'nvim', label: 'nvim' },
    ],
  },
  {
    id: 'sre',
    stepNumber: '08',
    script: 'scripts/08-Install-SreTools.ps1',
    name: 'Native Windows SRE Diagnostics',
    shortName: 'SRE Tools',
    category: 'DevOps & SRE',
    requiresAdmin: true,
    description:
      'Installs Microsoft Sysinternals Suite, Wireshark/tshark, Nmap/Ncat, Trippy (mtr replacement), WireGuard, and native Windows doggo DNS CLI.',
    tools: [
      { id: 'procmon', label: 'procmon' },
      { id: 'tshark', label: 'tshark' },
      { id: 'nmap', label: 'nmap' },
      { id: 'trip', label: 'trip' },
      { id: 'doggo', label: 'doggo' },
      { id: 'wireguard', label: 'wireguard' },
    ],
  },
  {
    id: 'editors',
    stepNumber: '09',
    script: 'scripts/09-Install-Editors.ps1',
    name: 'Native Editor (Zed)',
    shortName: 'Zed Editor',
    category: 'Editor & AI',
    requiresAdmin: false,
    description:
      'Installs native GPUI-accelerated Zed editor and merges JetBrainsMono Nerd Font + PowerShell 7 integrated terminal defaults into settings.json.',
    tools: [{ id: 'zed', label: 'zed' }],
  },
  {
    id: 'ai-agents',
    stepNumber: '10',
    script: 'scripts/10-Install-AiAgents.ps1',
    name: 'Native AI Coding Agents',
    shortName: 'AI Agents',
    category: 'Editor & AI',
    requiresAdmin: false,
    description:
      'Installs native Windows Claude Code, Google Antigravity CLI (agy), and OpenCode with direct Windows UI Automation and Chrome profile access.',
    tools: [
      { id: 'claude', label: 'claude' },
      { id: 'agy', label: 'agy' },
      { id: 'opencode', label: 'opencode' },
    ],
  },
  {
    id: 'wsl-docker-cli',
    stepNumber: '11',
    script: 'scripts/11-Setup-DockerCli-WSL.ps1',
    name: 'Docker CLI (Remote) & WSL 2',
    shortName: 'Docker CLI + WSL 2',
    category: 'DevOps & SRE',
    requiresAdmin: true,
    description:
      'Installs lightweight Docker CLI (no Docker Desktop) for remote SSH contexts, enables WSL 2 with Ubuntu-26.04, and creates mirrored-network .wslconfig.',
    tools: [{ id: 'docker', label: 'docker' }],
  },
  {
    id: 'agents-migrate',
    stepNumber: '12',
    script: 'scripts/12-Migrate-AgentsAndSkills.ps1',
    name: 'Shared Agents & Skills Wiring',
    shortName: 'Agents & Skills',
    category: 'Editor & AI',
    requiresAdmin: false,
    description:
      'Restores an optional migration bundle, wires ~/AGENTS.md wrappers across Claude/Antigravity/OpenCode, and symlinks ~/.agents/skills/* into Claude Code.',
    tools: [],
  },
];

export const PROFILES: ProfileDefinition[] = [
  {
    id: 'minimal',
    name: 'Minimal',
    tagline: 'Dev Drive, Windows core settings, 14 shell CLIs, PowerShell 7 & Git Bash ergonomics.',
    components: ['devdrive', 'windows', 'shelltools', 'shells'],
  },
  {
    id: 'dev',
    name: 'Developer',
    tagline: 'Minimal plus all 5 runtimes (Rust/Go/Python/Node/Bun), Git CLIs, Zed, and AI agents.',
    components: [
      'devdrive',
      'windows',
      'shelltools',
      'shells',
      'runtimes',
      'git-clis',
      'editors',
      'ai-agents',
      'agents-migrate',
    ],
  },
  {
    id: 'devops',
    name: 'DevOps / SRE',
    alias: 'sre',
    tagline: 'Minimal plus Git CLIs, Kubernetes/Cloud/Security CLIs, SRE diagnostics, Docker CLI, WSL 2, and AI agents.',
    components: [
      'devdrive',
      'windows',
      'shelltools',
      'shells',
      'git-clis',
      'devops',
      'sre',
      'ai-agents',
      'wsl-docker-cli',
      'agents-migrate',
    ],
  },
  {
    id: 'full',
    name: 'Full Workstation',
    tagline: 'All 12 native Windows components: Developer + DevOps + SRE + AI Agents + WSL 2.',
    components: COMPONENTS.map((c) => c.id),
  },
];

export const AUTH_CHECKLIST = [
  {
    id: 'gh',
    title: 'GitHub CLI',
    command: 'gh auth login',
    detail: 'Authenticate GitHub CLI for PRs, Actions, and Git credential helper.',
  },
  {
    id: 'glab',
    title: 'GitLab CLI',
    command: 'glab auth login --hostname gitlab.com',
    detail: 'Authenticate GitLab CLI against gitlab.com or self-hosted instances.',
  },
  {
    id: 'aws',
    title: 'AWS CLI v2',
    command: 'aws configure',
    detail: 'Configure default AWS credentials, region, and SSO profiles.',
  },
  {
    id: 'gcloud',
    title: 'Google Cloud CLI',
    command: 'gcloud init',
    detail: 'Sign in and configure default Google Cloud project and compute zone.',
  },
  {
    id: 'az',
    title: 'Azure CLI',
    command: 'az login',
    detail: 'Sign in interactively to Azure subscriptions.',
  },
  {
    id: 'wsl-tools',
    title: 'WSL 2 Ansible & Rsync',
    command: 'wsl -d Ubuntu-26.04 -- sudo apt update && wsl -d Ubuntu-26.04 -- sudo apt install -y ansible rsync python3-venv',
    detail: 'Install headless Ansible, rsync, and python3-venv inside Ubuntu-26.04.',
  },
];
