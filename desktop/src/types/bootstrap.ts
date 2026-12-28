export type ProfileId = 'minimal' | 'dev' | 'devops' | 'full' | 'custom';

export type ComponentId =
  | 'devdrive'
  | 'windows'
  | 'shelltools'
  | 'shells'
  | 'runtimes'
  | 'git-clis'
  | 'devops'
  | 'sre'
  | 'editors'
  | 'ai-agents'
  | 'wsl-docker-cli'
  | 'agents-migrate';

export type NavRoute = 'overview' | 'configure' | 'runner' | 'post-install' | 'settings';

export type ThemePreference = 'system' | 'light' | 'dark';

export interface DriveInfo {
  letter: string;
  label: string;
  fileSystem: string;
  sizeGb: number;
  freeGb: number;
  isRefs: boolean;
  isDevDrive: boolean;
  isTrusted: boolean;
}

export interface WslDistroInfo {
  name: string;
  state: string;
  version: number;
  isDefault: boolean;
}

export interface ToolStatus {
  id: string;
  command: string;
  componentId: ComponentId;
  installed: boolean;
  path: string | null;
  version: string | null;
}

export interface SkillInfo {
  name: string;
  path: string;
  hasSkillMd: boolean;
  linkedInClaude: boolean;
  claudeLinkValid: boolean;
}

export interface AgentsOverview {
  agentsMdPath: string;
  agentsMdExists: boolean;
  agentsMdContent: string;
  claudeWrapperOk: boolean;
  geminiWrapperOk: boolean;
  opencodeWrapperOk: boolean;
  claudeSettingsExists: boolean;
  claudeExampleExists: boolean;
  skillsDir: string;
  skills: SkillInfo[];
}

export interface SystemAudit {
  isWindows: boolean;
  osName: string;
  osVersion: string;
  hostname: string;
  username: string;
  isAdmin: boolean;
  powershellPath: string | null;
  powershellVersion: string | null;
  wingetAvailable: boolean;
  wingetVersion: string | null;
  developerMode: boolean;
  longPathsEnabled: boolean;
  sshAgentRunning: boolean;
  devDriveRootEnv: string | null;
  drives: DriveInfo[];
  wslAvailable: boolean;
  wslDistros: WslDistroInfo[];
  tools: ToolStatus[];
  agentsMdExists: boolean;
  skillsCount: number;
  bootstrapRoot: string | null;
  auditedAt: string;
}

export interface BootstrapRunConfig {
  profile: 'minimal' | 'dev' | 'devops' | 'full';
  components: ComponentId[];
  skip: ComponentId[];
  devDrive: string;
  bundlePath: string;
  wslVersion: 1 | 2;
  distroName: string;
  nodeVersion: string;
  pythonVersion: string;
  skipVcBuildTools: boolean;
  dryRun: boolean;
  nonInteractive: boolean;
  scriptRootOverride: string | null;
}

export type LogLevel = 'info' | 'success' | 'warn' | 'error' | 'dryrun' | 'plain';

export interface LogEvent {
  timestamp: string;
  level: LogLevel;
  line: string;
  stepId: string | null;
}

export type StepStatus = 'pending' | 'running' | 'done' | 'skipped' | 'failed';

export interface StepEvent {
  stepId: ComponentId;
  name: string;
  status: StepStatus;
  message: string | null;
  dryRun: boolean;
}

export interface PromptEvent {
  prompt: string;
  defaultYes: boolean;
}

export interface RunFinishedEvent {
  success: boolean;
  exitCode: number;
  cancelled: boolean;
  dryRun: boolean;
  durationMs: number;
}

export interface WslConfigPayload {
  path: string;
  exists: boolean;
  content: string;
}

export interface DockerContextInfo {
  name: string;
  description: string;
  endpoint: string;
  current: boolean;
}

export interface CommandResult {
  ok: boolean;
  stdout: string;
  stderr: string;
  exitCode: number;
}

export interface ToastMessage {
  id: string;
  tone: 'info' | 'success' | 'warning' | 'danger';
  title: string;
  detail?: string;
}
