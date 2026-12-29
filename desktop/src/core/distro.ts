import type { Audit, Distro } from './audit';
import type { SetupConfig } from './config';
import type { Selection } from './selection';

/** Made and managed by a container app, so nothing should be installed in them. */
const INTERNAL = /^(?:docker-desktop|rancher-desktop|podman-)/;

export interface DistroChoice {
  /** The name that was chosen, or `auto`. */
  value: string;
  /** What can be chosen on this PC. */
  installed: Distro[];
  /** What `auto` can stand for, the default one first. */
  candidates: Distro[];
  /** Why the setup cannot start yet. */
  problem: string | null;
}

/** Which Linux distribution a setup uses. Select-RunDistro in lib/System.ps1 has the same rules. */
export function distroChoice(audit: Audit | null, config: SetupConfig, selection: Selection): DistroChoice {
  const installed = (audit?.wsl.distros ?? []).filter((d) => !INTERNAL.test(d.name));
  const ubuntu = installed.filter((d) => d.isUbuntu);
  const fitting = ubuntu.filter((d) => d.version === config.wslVersion);
  const candidates = (fitting.length > 0 ? fitting : ubuntu).sort((a, b) => Number(b.isDefault) - Number(a.isDefault) || a.name.localeCompare(b.name));
  // Older setups say Ubuntu for the same thing.
  const older = config.distroName === 'Ubuntu' && !installed.some((d) => d.name === 'Ubuntu');
  const value = older ? 'auto' : config.distroName;
  const unclear = value === 'auto' && candidates.length > 1 && selection.has('wsl-toolset');
  return { value, installed, candidates, problem: unclear ? 'This PC has several Ubuntu systems. Choose the one to use.' : null };
}
