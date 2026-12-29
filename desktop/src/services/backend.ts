import type { Question, Reply } from '../core/assistant/model';
import type { PromptSize } from '../core/assistant/prompt';
import type { ToolsIn } from '../core/catalog';
import type { RunOptions } from '../core/command';
import type { SetupConfig } from '../core/config';
import type { RunEvent } from '../core/run';

export interface Startup {
  version: string;
  isWindows: boolean;
  isAdmin: boolean;
  /** How long Windows had been running when the app started. */
  uptimeMs: number;
  user: string;
  /** Set when another user started the app before it was elevated. */
  previousUser: string | null;
  /** True right after restarting as administrator. */
  resumed: boolean;
  draft: unknown;
}

export interface Source {
  root: string | null;
  custom: boolean;
  catalog: unknown;
  error: string | null;
}

export interface UserFile {
  path: string;
  exists: boolean;
  content: string;
  /** Why the file cannot be read. It must not be saved over. */
  error: string | null;
}

export interface DockerContext {
  name: string;
  description: string;
  endpoint: string;
  current: boolean;
}

export interface SshKey {
  file: string;
  kind: string;
  comment: string;
  publicKey: string;
}

export interface AgentsOverview {
  file: UserFile;
  agents: { name: string; path: string; found: boolean; linked: boolean }[];
}

/** What may run in a terminal. The commands themselves are looked up in Rust. */
export type TerminalAction =
  | { kind: 'signIn'; itemId: string; values: Record<string, string>; distro?: string }
  | { kind: 'createSshKey'; comment: string }
  | { kind: 'openDistro'; name: string }
  | { kind: 'setLinuxPassword'; distro: string; user: string };

/** What a check of this PC looks at. With tools in Linux, it starts the distribution. */
export interface AuditTarget {
  toolsIn: ToolsIn;
  distroName: string;
}

/** The user's own model. The key never comes back to the page. */
export interface Connection {
  address: string;
  host: string;
  model: string;
  size: PromptSize;
  hasKey: boolean;
}

export interface LocalServer {
  name: string;
  address: string;
  models: string[];
}

/** Everything the app can ask of the system. Implemented by the desktop app and by the browser preview. */
export interface Backend {
  startup(): Promise<Startup>;
  saveDraft(draft: unknown): Promise<void>;
  /** False when the user declined. */
  restartAsAdmin(draft: unknown): Promise<boolean>;
  setTheme(theme: 'light' | 'dark' | null): Promise<void>;

  loadCatalog(): Promise<Source>;
  chooseScriptFolder(): Promise<Source | null>;
  useBuiltInScripts(): Promise<Source>;
  audit(target: AuditTarget): Promise<unknown>;

  startRun(config: SetupConfig, options: RunOptions): Promise<void>;
  /** Replays the current or last run, then follows it. */
  followRun(onEvents: (events: RunEvent[]) => void): Promise<void>;
  answerPrompt(promptId: string, accepted: boolean): Promise<void>;
  stopRun(): Promise<void>;
  openRunFile(file: 'log' | 'report' | 'backups'): Promise<void>;

  importSetup(): Promise<string | null>;
  exportSetup(config: SetupConfig): Promise<string | null>;
  pickPath(pick: 'projectsFolder' | 'bundle'): Promise<string | null>;
  openUrl(url: string): Promise<void>;

  openTerminal(action: TerminalAction): Promise<void>;
  sshKeys(): Promise<SshKey[]>;
  readWslConfig(): Promise<UserFile>;
  saveWslConfig(content: string, expected: string): Promise<UserFile>;
  restartWsl(): Promise<void>;
  /** Null when Docker is not installed. */
  dockerContexts(): Promise<DockerContext[] | null>;
  createDockerContext(name: string, host: string, description: string, activate: boolean): Promise<void>;
  useDockerContext(name: string): Promise<void>;
  removeDockerContext(name: string): Promise<void>;
  agents(): Promise<AgentsOverview>;
  saveAgentsFile(content: string, expected: string): Promise<AgentsOverview>;

  /** Null when no model is connected. Each request has a higher number than the one before. */
  assistantStatus(): Promise<Connection | null>;
  /** Looks for model servers on this PC. */
  assistantFindLocal(request: number): Promise<LocalServer[]>;
  /** For a new address, the user first agrees in a native dialog. An empty key means the saved one, if it is for this address. */
  assistantModels(request: number, address: string, key: string): Promise<string[]>;
  /** Holds a connection for the test. */
  assistantPrepare(request: number, address: string, key: string, model: string): Promise<void>;
  assistantAsk(request: number, question: Question, testing: boolean): Promise<Reply>;
  /** Stops this request and those before it, and drops a connection that was being tested. */
  assistantCancel(request: number): Promise<void>;
  /** Saves the connection that was tested. */
  assistantSave(size: PromptSize): Promise<Connection>;
  assistantForget(): Promise<void>;
}
