import type { Catalogs, ToolsIn } from './catalog';
import { resolveSelection } from './selection';

/** The setup file: what the CLI reads, what is shared, and how this app starts every run. */
export interface SetupConfig {
  schemaVersion: 1;
  profile: string;
  components: string[];
  skip: string[];
  includeItems: string[];
  excludeItems: string[];
  devDrive: string;
  projectsDir: string;
  /** Where command-line tools go. */
  toolsIn: ToolsIn;
  /** For a Linux distribution that setup creates. Empty means a name made from the Windows one. */
  linuxUser: string;
  wslVersion: 1 | 2;
  distroName: string;
  nodeVersion: string;
  pythonVersion: string;
  gitUserName: string;
  gitUserEmail: string;
  bundlePath: string;
}

export const DEFAULT_CONFIG: Readonly<SetupConfig> = {
  schemaVersion: 1,
  profile: 'dev',
  components: [],
  skip: [],
  includeItems: [],
  excludeItems: [],
  devDrive: 'auto',
  projectsDir: '',
  toolsIn: 'windows',
  linuxUser: '',
  wslVersion: 2,
  distroName: 'auto',
  nodeVersion: 'lts',
  pythonVersion: '3.13',
  gitUserName: '',
  gitUserEmail: '',
  bundlePath: '',
};

const LISTS = ['components', 'skip', 'includeItems', 'excludeItems'] as const;
const TEXTS = [
  'profile',
  'devDrive',
  'projectsDir',
  'linuxUser',
  'distroName',
  'nodeVersion',
  'pythonVersion',
  'gitUserName',
  'gitUserEmail',
  'bundlePath',
] as const;
/** The engine uses the default for these when they are empty. */
const NEVER_EMPTY = ['profile', 'devDrive', 'distroName', 'nodeVersion', 'pythonVersion'] as const;

const NAME = /^[A-Za-z0-9][A-Za-z0-9._+-]{0,63}$/;
/** What lib/Linux.ps1 accepts, and mise and uv understand. The assistant follows the same rule. */
export function isVersion(version: string, runtime: 'node' | 'python'): boolean {
  return (runtime === 'node' ? /^(?:lts|latest|[1-9]\d{0,2}(?:\.\d{1,4}){0,2})$/ : /^3\.\d{1,2}(?:\.\d{1,2})?$/).test(version);
}
/** What Test-LinuxUserName in lib/Linux.ps1 accepts. */
const LINUX_USER = /^(?!root$)[a-z_][a-z0-9_-]{0,31}$/;
const FULL_PATH = /^(?:[A-Za-z]:[\\/]|\\\\|%[A-Za-z_][A-Za-z0-9_()]*%)/;

export type ConfigErrors = Partial<Record<keyof SetupConfig, string>>;

/** Problems with the option values. The selection is checked by `resolveSelection`. */
export function validateOptions(config: SetupConfig): ConfigErrors {
  const errors: ConfigErrors = {};
  if (!/^(?:auto|none|[A-Za-z])$/.test(config.devDrive)) errors.devDrive = 'Use auto, none or one drive letter.';
  if (!NAME.test(config.distroName)) errors.distroName = 'Use letters, digits, dots and dashes, without spaces.';
  if (!isVersion(config.nodeVersion, 'node')) errors.nodeVersion = 'Use lts, latest or a number, such as 22 or 22.11.0.';
  // uv has no name for the newest Python. The installer for Linux has one.
  if (!isVersion(config.pythonVersion, 'python') && !(config.toolsIn === 'wsl' && config.pythonVersion === 'latest')) {
    errors.pythonVersion = 'Use a Python 3 version, such as 3.13 or 3.13.1.';
  }
  for (const field of ['projectsDir', 'bundlePath'] as const) {
    if (config[field] && !FULL_PATH.test(config[field])) errors[field] = 'Enter a full path, such as D:\\Projects.';
  }
  if (config.linuxUser && !LINUX_USER.test(config.linuxUser)) {
    errors.linuxUser = 'Use lowercase letters, digits, - and _, starting with a letter. It cannot be root.';
  }
  if (config.toolsIn === 'wsl' && config.wslVersion === 1) errors.wslVersion = 'Tools in Linux need WSL 2.';
  if (config.gitUserEmail && !/^[^\s@"]+@[^\s@"]+$/.test(config.gitUserEmail)) {
    errors.gitUserEmail = 'Enter an email address, such as you@example.com.';
  }
  for (const field of ['projectsDir', 'bundlePath', 'gitUserName', 'gitUserEmail'] as const) {
    if (/^-|["\u0000-\u001f\u007f]/.test(config[field])) errors[field] = 'Remove quotes, and do not start with a dash.';
  }
  return errors;
}

/** Removes differences that mean nothing, so the command and the setup file always agree. */
export function normalise(config: SetupConfig): SetupConfig {
  const out = { ...config };
  for (const field of TEXTS) out[field] = out[field].trim();
  for (const field of NEVER_EMPTY) out[field] ||= DEFAULT_CONFIG[field];
  out.profile = out.profile.toLowerCase();
  const drive = out.devDrive.replace(/:?\\?$/, '');
  out.devDrive = drive.length === 1 ? drive.toUpperCase() : drive.toLowerCase();
  // A trailing backslash would escape the closing quote on a command line. Keep it for a drive root.
  out.projectsDir = out.projectsDir.replace(/(?<!^[A-Za-z]:)[\\/]+$/, '');
  return out;
}

export type ImportResult =
  | { ok: true; config: SetupConfig; warnings: string[] }
  | { ok: false; errors: string[] };

/** Reads a setup file written by this app, the CLI's user, or a colleague. Trusts nothing in it. */
export function parseSetup(text: string, catalogs: Catalogs): ImportResult {
  let raw: unknown;
  try {
    raw = JSON.parse(text);
  } catch {
    return { ok: false, errors: ['The file is not valid JSON.'] };
  }
  if (typeof raw !== 'object' || raw === null || Array.isArray(raw)) {
    return { ok: false, errors: ['The file does not contain a setup.'] };
  }
  const file = raw as Record<string, unknown>;
  const errors: string[] = [];
  const warnings: string[] = [];

  if (file.schemaVersion != null && file.schemaVersion !== 1) {
    return { ok: false, errors: ['The file was made for another version of WinDev Bootstrap.'] };
  }
  const draft: SetupConfig = { ...DEFAULT_CONFIG };
  for (const [key, value] of Object.entries(file)) {
    if (value == null || key === 'schemaVersion') continue;
    if (LISTS.includes(key as (typeof LISTS)[number])) {
      const ids = typeof value === 'string' ? value.split(',') : value;
      if (Array.isArray(ids) && ids.every((id): id is string => typeof id === 'string')) {
        const clean = ids.map((id) => id.trim().toLowerCase()).filter(Boolean);
        draft[key as (typeof LISTS)[number]] = [...new Set(clean)];
      } else {
        errors.push(`"${key}" must be a list of ids.`);
      }
    } else if (key === 'toolsIn') {
      const place = typeof value === 'string' ? value.trim().toLowerCase() : value;
      if (place === 'wsl' || place === 'windows') draft.toolsIn = place;
      else if (place !== '') errors.push('"toolsIn" must be windows or wsl.');
    } else if (key === 'wslVersion') {
      if (value === 1 || value === 2) draft.wslVersion = value;
      else errors.push('"wslVersion" must be 1 or 2.');
    } else if (TEXTS.includes(key as (typeof TEXTS)[number])) {
      if (typeof value === 'string') draft[key as (typeof TEXTS)[number]] = value;
      else if (typeof value === 'number' && key.endsWith('Version')) draft[key as 'nodeVersion'] = String(value);
      else errors.push(`"${key}" must be text.`);
    } else {
      warnings.push(`"${key}" is not a known setting and was ignored.`);
    }
  }

  const config = normalise(draft);
  for (const [field, message] of Object.entries(validateOptions(config))) errors.push(`"${field}": ${message}`);
  if (errors.length === 0) {
    try {
      resolveSelection(catalogs[config.toolsIn], config);
    } catch (e) {
      errors.push((e as Error).message);
    }
  }
  return errors.length > 0 ? { ok: false, errors } : { ok: true, config, warnings };
}

/** Moves the command-line tools. The choices stay, and those that only the other place offers wait there. */
export function moveTools(config: SetupConfig, toolsIn: ToolsIn): SetupConfig {
  return { ...config, toolsIn, wslVersion: toolsIn === 'wsl' ? 2 : config.wslVersion };
}

/**
 * Restores the app's own draft. Unlike an import, it never gives up: the catalog may have changed since, and
 * an option may be half typed. `dropped` lists the ids that no longer exist.
 */
export function restoreSetup(raw: unknown, catalogs: Catalogs): { config: SetupConfig; dropped: string[] } {
  const saved = (typeof raw === 'object' && raw !== null ? raw : {}) as Record<string, unknown>;
  const draft: SetupConfig = { ...DEFAULT_CONFIG };
  const dropped: string[] = [];
  for (const field of TEXTS) {
    const value = saved[field];
    if (typeof value === 'string') draft[field] = value;
  }
  if (saved.toolsIn === 'wsl') draft.toolsIn = 'wsl';
  else if (saved.wslVersion === 1) draft.wslVersion = 1;
  const catalog = catalogs[draft.toolsIn];
  for (const field of LISTS) {
    const parts = field === 'components' || field === 'skip';
    const known = { has: (id: string) => (parts ? catalog.component.has(id) : catalog.item.has(id) || catalog.elsewhere.has(id)) };
    const ids = (Array.isArray(saved[field]) ? saved[field] : []).filter((id): id is string => typeof id === 'string');
    draft[field] = [...new Set(ids.filter((id) => known.has(id)))];
    dropped.push(...ids.filter((id) => !known.has(id)));
  }
  if (!catalog.profiles.some((p) => p.id === draft.profile)) {
    dropped.push(draft.profile);
    draft.profile = DEFAULT_CONFIG.profile;
  }
  try {
    resolveSelection(catalog, draft);
  } catch {
    // Items that did not exclude each other before do now. The role decides again.
    const clash = draft.includeItems.filter((id) => catalog.item.get(id)?.exclusiveGroup);
    dropped.push(...clash);
    draft.includeItems = draft.includeItems.filter((id) => !clash.includes(id));
  }
  return { config: draft, dropped: [...new Set(dropped)] };
}
