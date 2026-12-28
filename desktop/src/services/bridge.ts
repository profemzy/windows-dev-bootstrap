import { invoke } from '@tauri-apps/api/core';
import { listen, type UnlistenFn } from '@tauri-apps/api/event';
import { open as openDialog } from '@tauri-apps/plugin-dialog';
import { COMPONENTS } from '../data/catalog';
import type {
  AgentsOverview,
  BootstrapRunConfig,
  CommandResult,
  ComponentId,
  DockerContextInfo,
  LogEvent,
  PromptEvent,
  RunFinishedEvent,
  StepEvent,
  SystemAudit,
  WslConfigPayload,
} from '../types/bootstrap';

export function isTauriRuntime(): boolean {
  return typeof window !== 'undefined' && '__TAURI_INTERNALS__' in window;
}

export interface RunnerCallbacks {
  onLog: (event: LogEvent) => void;
  onStep: (event: StepEvent) => void;
  onPrompt: (event: PromptEvent) => void;
  onFinished: (event: RunFinishedEvent) => void;
}

// ============================================================================
// Realistic Browser Preview State (used ONLY outside Tauri desktop runtime)
// ============================================================================

let demoWslConfig = `[wsl2]
networkingMode=mirrored
dnsTunneling=true
autoProxy=true

[experimental]
autoMemoryReclaim=gradual
`;

let demoAgentsMd = `# Global Agent Instructions

Single source of truth loaded by Claude Code, Antigravity (agy), and OpenCode.

## Workstation Conventions
- Native Windows 11 Pro with ReFS Dev Drive (\`D:\\Projects\`)
- Prefer native Windows CLIs; use WSL 2 (\`Ubuntu-26.04\`) strictly for \`ansible\` and \`rsync\`
- Never commit secrets, API tokens, SSH keys, or \`~/.claude/settings.json\`
`;

let demoClaudeSettingsExists = false;

let demoDockerContexts: DockerContextInfo[] = [
  {
    name: 'default',
    description: 'Current DOCKER_HOST based configuration',
    endpoint: 'npipe:////./pipe/docker_engine',
    current: false,
  },
  {
    name: 'homelab',
    description: 'Remote Linux container host over OpenSSH',
    endpoint: 'ssh://ops@homelab.lan',
    current: true,
  },
];

let demoActiveCancel: (() => void) | null = null;
let demoPendingPromptResolve: ((accepted: boolean) => void) | null = null;

function createDemoAudit(): SystemAudit {
  const installedIds = new Set([
    'wt',
    'pwsh',
    'git',
    'starship',
    'zoxide',
    'fzf',
    'rg',
    'fd',
    'bat',
    'eza',
    'delta',
    'jq',
    'mise',
    'rustup',
    'rustc',
    'go',
    'uv',
    'node',
    'bun',
    'gh',
    'lazygit',
    'kubectl',
    'helm',
    'k9s',
    'terraform',
    'aws',
    'nvim',
    'zed',
    'claude',
    'agy',
    'docker',
  ]);

  const tools = COMPONENTS.flatMap((comp) =>
    comp.tools.map((t) => ({
      id: t.id,
      command: t.label,
      componentId: comp.id,
      installed: installedIds.has(t.id),
      path: installedIds.has(t.id)
        ? comp.id === 'devops' || comp.id === 'sre'
          ? `D:\\Tools\\bin\\${t.label}.exe`
          : `C:\\Users\\dev\\AppData\\Local\\Programs\\${t.label}.exe`
        : null,
      version: null,
    })),
  );

  return {
    isWindows: true,
    osName: 'Microsoft Windows 11 Pro',
    osVersion: '10.0.26100 (Build 26100)',
    hostname: 'DEV-WORKSTATION',
    username: 'dev',
    isAdmin: true,
    powershellPath: 'C:\\Program Files\\PowerShell\\7\\pwsh.exe',
    powershellVersion: '7.5.0',
    wingetAvailable: true,
    wingetVersion: 'v1.10.340',
    developerMode: true,
    longPathsEnabled: true,
    sshAgentRunning: true,
    devDriveRootEnv: 'D:',
    drives: [
      {
        letter: 'C',
        label: 'Windows',
        fileSystem: 'NTFS',
        sizeGb: 476.0,
        freeGb: 268.4,
        isRefs: false,
        isDevDrive: false,
        isTrusted: false,
      },
      {
        letter: 'D',
        label: 'DevDrive',
        fileSystem: 'ReFS',
        sizeGb: 1000.0,
        freeGb: 814.6,
        isRefs: true,
        isDevDrive: true,
        isTrusted: true,
      },
    ],
    wslAvailable: true,
    wslDistros: [
      {
        name: 'Ubuntu-26.04',
        state: 'Stopped',
        version: 2,
        isDefault: true,
      },
    ],
    tools,
    agentsMdExists: true,
    skillsCount: 4,
    bootstrapRoot: 'D:\\Tools\\windows-dev-bootstrap',
    auditedAt: new Date().toISOString(),
  };
}

function nowStamp(): string {
  return new Date().toTimeString().slice(0, 8);
}

// ============================================================================
// Public Unified Bridge API
// ============================================================================

export async function auditSystem(scriptRootOverride: string | null): Promise<SystemAudit> {
  if (isTauriRuntime()) {
    return invoke<SystemAudit>('audit_system', { scriptRootOverride });
  }
  await new Promise((r) => setTimeout(r, 260));
  return createDemoAudit();
}

export async function validateBootstrapRoot(path: string): Promise<boolean> {
  if (isTauriRuntime()) {
    return invoke<boolean>('validate_bootstrap_root', { path });
  }
  return path.trim().length > 0;
}

export async function relaunchAsAdmin(): Promise<void> {
  if (isTauriRuntime()) {
    await invoke<void>('relaunch_as_admin');
    return;
  }
  throw new Error('UAC elevation is only available when running the native Windows .exe.');
}

export async function pickFileOrFolder(options: {
  directory?: boolean;
  title: string;
}): Promise<string | null> {
  if (!isTauriRuntime()) {
    return options.directory
      ? 'D:\\Tools\\windows-dev-bootstrap'
      : 'D:\\Tools\\agent-migration-bundle.tar.gz';
  }
  const selected = await openDialog({
    directory: Boolean(options.directory),
    multiple: false,
    title: options.title,
  });
  return typeof selected === 'string' ? selected : null;
}

export async function subscribeRunnerEvents(callbacks: RunnerCallbacks): Promise<UnlistenFn> {
  if (!isTauriRuntime()) {
    return () => {};
  }
  const unlisteners = await Promise.all([
    listen<LogEvent>('bootstrap:log', (e) => callbacks.onLog(e.payload)),
    listen<StepEvent>('bootstrap:step', (e) => callbacks.onStep(e.payload)),
    listen<PromptEvent>('bootstrap:prompt', (e) => callbacks.onPrompt(e.payload)),
    listen<RunFinishedEvent>('bootstrap:finished', (e) => callbacks.onFinished(e.payload)),
  ]);
  return () => {
    for (const unlisten of unlisteners) {
      unlisten();
    }
  };
}

export async function startBootstrap(
  config: BootstrapRunConfig,
  previewCallbacks?: RunnerCallbacks,
): Promise<void> {
  if (isTauriRuntime()) {
    await invoke<void>('start_bootstrap', { config });
    return;
  }

  // Interactive preview simulation when running in browser
  if (!previewCallbacks) return;

  let cancelled = false;
  demoActiveCancel = () => {
    cancelled = true;
    if (demoPendingPromptResolve) {
      demoPendingPromptResolve(false);
      demoPendingPromptResolve = null;
    }
  };

  const startedAt = Date.now();
  const activeSet = new Set<ComponentId>(config.components);
  const skipSet = new Set<ComponentId>(config.skip);

  const sleep = (ms: number) => new Promise((r) => setTimeout(r, ms));

  previewCallbacks.onLog({
    timestamp: nowStamp(),
    level: config.dryRun ? 'dryrun' : 'info',
    line: `Launching Install-All.ps1 -Profile ${config.profile} -DevDrive ${config.devDrive} -WslVersion ${config.wslVersion}${config.dryRun ? ' -DryRun' : ''}`,
    stepId: null,
  });

  (async () => {
    for (const comp of COMPONENTS) {
      if (cancelled) break;

      if (!activeSet.has(comp.id)) {
        previewCallbacks.onStep({
          stepId: comp.id,
          name: comp.name,
          status: 'skipped',
          message: 'profile',
          dryRun: config.dryRun,
        });
        continue;
      }

      if (skipSet.has(comp.id)) {
        previewCallbacks.onStep({
          stepId: comp.id,
          name: comp.name,
          status: 'skipped',
          message: 'skipped',
          dryRun: config.dryRun,
        });
        continue;
      }

      previewCallbacks.onStep({
        stepId: comp.id,
        name: comp.name,
        status: 'running',
        message: null,
        dryRun: config.dryRun,
      });

      previewCallbacks.onLog({
        timestamp: nowStamp(),
        level: 'info',
        line: `[${comp.stepNumber}/12] Executing ${comp.script}...`,
        stepId: comp.id,
      });
      await sleep(220);

      // Demonstrate interactive prompt bridge in Apply mode when VC++ Build Tools not skipped
      if (comp.id === 'runtimes' && !config.dryRun && !config.nonInteractive && !config.skipVcBuildTools) {
        const accepted = await new Promise<boolean>((resolve) => {
          demoPendingPromptResolve = resolve;
          previewCallbacks.onPrompt({
            prompt:
              'Install Visual Studio 2022 C++ Build Tools via WinGet (~2-3 GB) for Rust MSVC compilation?',
            defaultYes: true,
          });
        });
        demoPendingPromptResolve = null;
        if (cancelled) break;
        previewCallbacks.onLog({
          timestamp: nowStamp(),
          level: accepted ? 'success' : 'warn',
          line: accepted
            ? '[OK]      Confirmed Visual Studio 2022 C++ Build Tools installation.'
            : '[WARN]    Skipped VS C++ Build Tools (user declined).',
          stepId: comp.id,
        });
      }

      previewCallbacks.onLog({
        timestamp: nowStamp(),
        level: config.dryRun ? 'dryrun' : 'success',
        line: config.dryRun
          ? `[DRY-RUN] Verified planned actions for ${comp.name} on ${config.devDrive}:\\`
          : `[OK]      ${comp.name} verified and configured.`,
        stepId: comp.id,
      });
      await sleep(200);

      if (cancelled) break;

      previewCallbacks.onStep({
        stepId: comp.id,
        name: comp.name,
        status: 'done',
        message: null,
        dryRun: config.dryRun,
      });
    }

    demoActiveCancel = null;
    previewCallbacks.onFinished({
      success: !cancelled,
      exitCode: cancelled ? 130 : 0,
      cancelled,
      dryRun: config.dryRun,
      durationMs: Date.now() - startedAt,
    });
  })();
}

export async function respondToPrompt(accepted: boolean): Promise<void> {
  if (isTauriRuntime()) {
    await invoke<void>('respond_to_prompt', { accepted });
    return;
  }
  if (demoPendingPromptResolve) {
    demoPendingPromptResolve(accepted);
  }
}

export async function cancelBootstrap(): Promise<void> {
  if (isTauriRuntime()) {
    await invoke<void>('cancel_bootstrap');
    return;
  }
  if (demoActiveCancel) {
    demoActiveCancel();
  }
}

export async function readWslConfig(): Promise<WslConfigPayload> {
  if (isTauriRuntime()) {
    return invoke<WslConfigPayload>('read_wsl_config');
  }
  return {
    path: 'C:\\Users\\dev\\.wslconfig',
    exists: true,
    content: demoWslConfig,
  };
}

export async function writeWslConfig(content: string): Promise<WslConfigPayload> {
  if (isTauriRuntime()) {
    return invoke<WslConfigPayload>('write_wsl_config', { content });
  }
  demoWslConfig = content;
  return {
    path: 'C:\\Users\\dev\\.wslconfig',
    exists: true,
    content: demoWslConfig,
  };
}

export async function listDockerContexts(): Promise<DockerContextInfo[]> {
  if (isTauriRuntime()) {
    return invoke<DockerContextInfo[]>('list_docker_contexts');
  }
  return [...demoDockerContexts];
}

export async function createDockerContext(
  name: string,
  sshTarget: string,
  description: string | null,
  setActive: boolean,
): Promise<CommandResult> {
  if (isTauriRuntime()) {
    return invoke<CommandResult>('create_docker_context', {
      name,
      sshTarget,
      description,
      setActive,
    });
  }
  const endpoint = sshTarget.startsWith('ssh://') ? sshTarget : `ssh://${sshTarget}`;
  if (setActive) {
    demoDockerContexts = demoDockerContexts.map((c) => ({ ...c, current: false }));
  }
  demoDockerContexts = [
    ...demoDockerContexts.filter((c) => c.name !== name),
    {
      name,
      description: description || 'Remote SSH Docker host',
      endpoint,
      current: setActive,
    },
  ];
  return { ok: true, stdout: `Successfully created context "${name}"`, stderr: '', exitCode: 0 };
}

export async function useDockerContext(name: string): Promise<CommandResult> {
  if (isTauriRuntime()) {
    return invoke<CommandResult>('use_docker_context', { name });
  }
  demoDockerContexts = demoDockerContexts.map((c) => ({ ...c, current: c.name === name }));
  return { ok: true, stdout: `Current context is now "${name}"`, stderr: '', exitCode: 0 };
}

export async function removeDockerContext(name: string): Promise<CommandResult> {
  if (isTauriRuntime()) {
    return invoke<CommandResult>('remove_docker_context', { name });
  }
  demoDockerContexts = demoDockerContexts.filter((c) => c.name !== name);
  return { ok: true, stdout: name, stderr: '', exitCode: 0 };
}

export async function getAgentsOverview(): Promise<AgentsOverview> {
  if (isTauriRuntime()) {
    return invoke<AgentsOverview>('get_agents_overview');
  }
  return {
    agentsMdPath: 'C:\\Users\\dev\\AGENTS.md',
    agentsMdExists: true,
    agentsMdContent: demoAgentsMd,
    claudeWrapperOk: true,
    geminiWrapperOk: true,
    opencodeWrapperOk: true,
    claudeSettingsExists: demoClaudeSettingsExists,
    claudeExampleExists: true,
    skillsDir: 'C:\\Users\\dev\\.agents\\skills',
    skills: [
      {
        name: 'kubernetes-ops',
        path: 'C:\\Users\\dev\\.agents\\skills\\kubernetes-ops',
        hasSkillMd: true,
        linkedInClaude: true,
        claudeLinkValid: true,
      },
      {
        name: 'terraform-review',
        path: 'C:\\Users\\dev\\.agents\\skills\\terraform-review',
        hasSkillMd: true,
        linkedInClaude: true,
        claudeLinkValid: true,
      },
      {
        name: 'incident-triage',
        path: 'C:\\Users\\dev\\.agents\\skills\\incident-triage',
        hasSkillMd: true,
        linkedInClaude: true,
        claudeLinkValid: true,
      },
      {
        name: 'rust-workspace',
        path: 'C:\\Users\\dev\\.agents\\skills\\rust-workspace',
        hasSkillMd: true,
        linkedInClaude: true,
        claudeLinkValid: true,
      },
    ],
  };
}

export async function saveAgentsMd(content: string): Promise<AgentsOverview> {
  if (isTauriRuntime()) {
    return invoke<AgentsOverview>('save_agents_md', { content });
  }
  demoAgentsMd = content;
  return getAgentsOverview();
}

export async function createClaudeSettingsFromTemplate(): Promise<string> {
  if (isTauriRuntime()) {
    return invoke<string>('create_claude_settings_from_template');
  }
  demoClaudeSettingsExists = true;
  return 'C:\\Users\\dev\\.claude\\settings.json';
}

export async function launchInteractiveTerminal(commandText: string): Promise<void> {
  if (isTauriRuntime()) {
    await invoke<void>('launch_interactive_terminal', { commandText });
    return;
  }
  if (navigator.clipboard) {
    await navigator.clipboard.writeText(commandText);
  }
}

export function buildCliCommandPreview(config: BootstrapRunConfig): string {
  const parts: string[] = ['.\\Install-All.ps1'];
  if (config.components.length > 0 && config.components.length < COMPONENTS.length) {
    parts.push(`-Components ${config.components.join(',')}`);
  } else {
    parts.push(`-Profile ${config.profile}`);
  }
  parts.push(`-DevDrive ${config.devDrive}`);
  if (config.wslVersion !== 2) {
    parts.push(`-WslVersion ${config.wslVersion}`);
  }
  if (config.distroName && config.distroName !== 'Ubuntu-26.04') {
    parts.push(`-DistroName ${config.distroName}`);
  }
  if (config.nodeVersion && config.nodeVersion !== 'lts') {
    parts.push(`-NodeVersion ${config.nodeVersion}`);
  }
  if (config.pythonVersion && config.pythonVersion !== '3.12') {
    parts.push(`-PythonVersion ${config.pythonVersion}`);
  }
  if (config.skipVcBuildTools) {
    parts.push('-SkipVcBuildTools');
  }
  if (config.bundlePath.trim()) {
    parts.push(`-BundlePath "${config.bundlePath.trim()}"`);
  }
  if (config.skip.length > 0) {
    parts.push(`-Skip ${config.skip.join(',')}`);
  }
  if (config.dryRun) {
    parts.push('-DryRun');
  }
  if (config.nonInteractive) {
    parts.push('-NonInteractive');
  }
  return parts.join(' ');
}
