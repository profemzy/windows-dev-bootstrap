/** What the engine found on this PC. A value it could not determine is null and is shown as unknown. */
import type { CatalogItem, ToolsIn } from './catalog';
import { itemKey } from './run';

export type ItemState = 'installed' | 'missing' | 'unknown';

export interface Drive {
  letter: string;
  label: string | null;
  fileSystem: string | null;
  sizeGb: number | null;
  freeGb: number | null;
  isDevDrive: boolean | null;
  isTrusted: boolean | null;
}

export interface Distro {
  name: string;
  state: string | null;
  version: number | null;
  isDefault: boolean;
  isUbuntu: boolean;
}

export interface Audit {
  osName: string | null;
  build: number | null;
  architecture: string | null;
  hostname: string | null;
  isAdmin: boolean | null;
  /** Elevated with an account other than the one that is signed in to Windows. */
  elevatedAsOtherUser: boolean | null;
  powershellVersion: string | null;
  wingetVersion: string | null;
  /** The program is there, whether or not it starts. */
  wingetFound: boolean | null;
  developerMode: boolean | null;
  longPaths: boolean | null;
  sshAgentRunning: boolean | null;
  rebootPending: boolean | null;
  drives: Drive[] | null;
  wsl: {
    available: boolean | null;
    /** False when the PC cannot run WSL 2 as it is set up now. */
    virtualization: boolean | null;
    /** True when the organization does not allow WSL. */
    policyBlocked: boolean | null;
    /** Of the distribution that the tools go into. */
    defaultUser: string | null;
    passwordSet: boolean | null;
    distros: Distro[];
  };
  /** By `itemKey`. */
  items: ReadonlyMap<string, { status: ItemState; version: string | null }>;
}

type Raw = Record<string, unknown>;

const object = (v: unknown): Raw => (typeof v === 'object' && v !== null && !Array.isArray(v) ? (v as Raw) : {});
const list = (v: unknown): Raw[] => (Array.isArray(v) ? v.map(object) : []);
const text = (v: unknown): string | null => (typeof v === 'string' && v.trim() !== '' ? v.trim() : null);
const number = (v: unknown): number | null => {
  const n = typeof v === 'string' && v.trim() !== '' ? Number(v) : v;
  return typeof n === 'number' && Number.isFinite(n) ? n : null;
};
const flag = (v: unknown): boolean | null => (typeof v === 'boolean' ? v : null);

export function readAudit(raw: unknown): Audit {
  const system = object(object(raw).system);
  const wsl = object(system.wsl);
  return {
    osName: text(system.osName),
    build: number(system.build),
    architecture: text(system.architecture),
    hostname: text(system.hostname),
    isAdmin: flag(system.isAdmin),
    elevatedAsOtherUser: flag(system.elevatedAsOtherUser),
    powershellVersion: text(system.powershellVersion),
    wingetVersion: text(system.wingetVersion),
    wingetFound: flag(system.wingetFound),
    developerMode: flag(system.developerMode),
    longPaths: flag(system.longPaths),
    sshAgentRunning: flag(system.sshAgentRunning),
    rebootPending: flag(system.rebootPending),
    drives: Array.isArray(system.drives)
      ? list(system.drives).map((d) => ({
          letter: text(d.letter) ?? '?',
          label: text(d.label),
          fileSystem: text(d.fileSystem),
          sizeGb: number(d.sizeGb),
          freeGb: number(d.freeGb),
          isDevDrive: flag(d.isDevDrive),
          isTrusted: flag(d.isTrusted),
        }))
      : null,
    wsl: {
      available: flag(wsl.available),
      virtualization: flag(wsl.virtualization),
      policyBlocked: flag(wsl.policyBlocked),
      defaultUser: text(wsl.defaultUser),
      passwordSet: flag(wsl.passwordSet),
      distros: list(wsl.distros)
        .map((d) => ({ name: text(d.name) ?? '', state: text(d.state), version: number(d.version), isDefault: d.isDefault === true, isUbuntu: d.isUbuntu === true }))
        .filter((d) => d.name),
    },
    items: new Map(
      list(object(raw).items).map((i) => [
        itemKey({ id: String(i.id), side: i.side === 'wsl' ? 'wsl' : 'windows' }),
        { status: i.status === 'installed' || i.status === 'missing' ? i.status : 'unknown', version: text(i.version) },
      ]),
    ),
  };
}

export function sideState(audit: Audit | null, id: string, side: ToolsIn): ItemState {
  return audit?.items.get(itemKey({ id, side }))?.status ?? 'unknown';
}

/** An item on both sides is only installed when both have it. */
export function itemState(audit: Audit | null, item: Pick<CatalogItem, 'id' | 'sides'>): ItemState {
  const states = item.sides.map((side) => sideState(audit, item.id, side));
  return states.includes('missing') ? 'missing' : states.includes('unknown') ? 'unknown' : 'installed';
}

/** For when the tools go to another distribution: what was found in the last one says nothing about it. */
export function withoutLinux(audit: Audit): Audit {
  return {
    ...audit,
    wsl: { ...audit.wsl, defaultUser: null, passwordSet: null },
    items: new Map([...audit.items].filter(([key]) => !key.endsWith('@linux'))),
  };
}

/** Why Linux cannot be used on this PC yet, in the user's words. */
export function linuxProblem(audit: Audit | null): string | null {
  if (audit?.wsl.policyBlocked) return 'Your organization does not allow WSL on this PC. Ask your administrator, or keep the tools in Windows.';
  if (audit?.wsl.virtualization === false) return 'WSL 2 needs virtualization, which is turned off. Turn it on in the firmware settings (BIOS or UEFI) of this PC, then check it again.';
  return null;
}

/** The engine knows best. Until it has answered, or when it cannot tell, compare the names from before and after. */
export function isOtherUser(audit: Audit | null, previousUser: string | null): boolean {
  return audit?.elevatedAsOtherUser ?? previousUser !== null;
}

export interface Check {
  id: string;
  label: string;
  value: string;
  state: 'ok' | 'attention' | 'info' | 'unknown';
  hint?: string;
}

/** Windows 11 21H2. Older builds are Windows 10, on which setup is best-effort. */
const WINDOWS_11 = 22000;

export function healthChecks(audit: Audit): Check[] {
  const toggle = (id: string, label: string, value: boolean | null, on: string, off: string, hint: string): Check =>
    value === null
      ? { id, label, value: 'Unknown', state: 'unknown' }
      : value
        ? { id, label, value: on, state: 'ok' }
        : { id, label, value: off, state: 'attention', hint };

  const devDrives = audit.drives?.filter((d) => d.isDevDrive) ?? [];
  const drive: Check =
    devDrives.length > 0
      ? {
          id: 'dev-drive',
          label: 'Dev Drive',
          value: devDrives.map((d) => `${d.letter}:${d.isTrusted === true ? ', trusted' : d.isTrusted === false ? ', not trusted' : ''}`).join('; '),
          state: devDrives.some((d) => d.isTrusted === false) ? 'attention' : 'ok',
          hint: devDrives.some((d) => d.isTrusted === false) ? 'Setup can mark it as trusted, which makes virus scanning faster.' : undefined,
        }
      : audit.drives === null || audit.drives.some((d) => d.isDevDrive === null)
        ? { id: 'dev-drive', label: 'Dev Drive', value: 'Unknown', state: 'unknown' }
        : { id: 'dev-drive', label: 'Dev Drive', value: 'None', state: 'info', hint: 'Optional. A Dev Drive makes builds and package installs faster.' };

  const { available, distros } = audit.wsl;
  const blocked = linuxProblem(audit);
  const wsl: Check = blocked
    ? { id: 'wsl', label: 'Windows Subsystem for Linux', value: audit.wsl.policyBlocked ? 'Not allowed' : 'Needs virtualization', state: 'info', hint: blocked }
    : available === null
      ? { id: 'wsl', label: 'Windows Subsystem for Linux', value: 'Unknown', state: 'unknown' }
      : !available
        ? { id: 'wsl', label: 'Windows Subsystem for Linux', value: 'Not installed', state: 'info' }
        : {
            id: 'wsl',
            label: 'Windows Subsystem for Linux',
            value: distros.length > 0 ? distros.map((d) => d.name).join(', ') : 'No Linux distribution',
            state: distros.length > 0 ? 'ok' : 'info',
          };

  return [
    {
      id: 'windows',
      label: 'Windows',
      value: [audit.osName, audit.build && `build ${audit.build}`, audit.architecture].filter(Boolean).join(', ') || 'Unknown',
      state: audit.build === null ? 'unknown' : audit.build >= WINDOWS_11 ? 'ok' : 'info',
      hint: audit.build !== null && audit.build < WINDOWS_11 ? 'Most tools work on Windows 10. Some settings need Windows 11.' : undefined,
    },
    audit.wingetVersion
      ? { id: 'winget', label: 'WinGet', value: audit.wingetVersion, state: 'ok' }
      : {
          id: 'winget',
          label: 'WinGet',
          ...(audit.wingetFound
            ? { value: 'Did not start', hint: 'It is on this PC, but it gave no answer. That happens when a restricted program or terminal started this app. Open the app from the Start menu and check again.' }
            : { value: 'Not detected', hint: 'Most tools are installed with it. If setup cannot find it, update "App Installer" in the Microsoft Store.' }),
          state: 'unknown',
        },
    audit.rebootPending === null
      ? { id: 'reboot', label: 'Restart', value: 'Unknown', state: 'unknown' }
      : audit.rebootPending
        ? { id: 'reboot', label: 'Restart', value: 'Windows is waiting for a restart', state: 'attention', hint: 'Restart before you begin.' }
        : { id: 'reboot', label: 'Restart', value: 'Not needed', state: 'ok' },
    toggle('developer-mode', 'Developer Mode', audit.developerMode, 'On', 'Off', 'Setup can turn it on.'),
    toggle('long-paths', 'Long file paths', audit.longPaths, 'On', 'Off', 'Setup can turn them on.'),
    toggle('ssh-agent', 'SSH agent', audit.sshAgentRunning, 'Running', 'Not running', 'Setup can start it.'),
    drive,
    wsl,
  ];
}
