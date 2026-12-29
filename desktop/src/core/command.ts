import { DEFAULT_CONFIG, type SetupConfig } from './config';

export interface RunOptions {
  mode: 'install' | 'update';
  dryRun: boolean;
  /** Prompts take their default answer instead of being shown. */
  unattended: boolean;
}

/**
 * The PowerShell command that does what this app is about to do. Values are quoted for PowerShell, and lists
 * too: unquoted, PowerShell would split them into separate arguments.
 */
export function buildCommand(config: SetupConfig, options: RunOptions): string {
  const parts = ['powershell -NoProfile -ExecutionPolicy Bypass -File .\\Install-All.ps1'];
  const add = (name: string, value: string | number) => parts.push(`-${name} ${quote(String(value))}`);

  if (options.mode !== 'install') add('Mode', options.mode);
  if (config.components.length === 0) add('Profile', config.profile);
  else add('Components', config.components.join(','));
  if (config.skip.length > 0) add('Skip', config.skip.join(','));
  if (config.includeItems.length > 0) add('IncludeItems', config.includeItems.join(','));
  if (config.excludeItems.length > 0) add('ExcludeItems', config.excludeItems.join(','));

  const optional = [
    ['DevDrive', 'devDrive'],
    ['ProjectsDir', 'projectsDir'],
    ['ToolsIn', 'toolsIn'],
    ['LinuxUser', 'linuxUser'],
    ['WslVersion', 'wslVersion'],
    ['DistroName', 'distroName'],
    ['NodeVersion', 'nodeVersion'],
    ['PythonVersion', 'pythonVersion'],
    ['GitUserName', 'gitUserName'],
    ['GitUserEmail', 'gitUserEmail'],
    ['BundlePath', 'bundlePath'],
  ] as const;
  for (const [name, field] of optional) {
    if (config[field] !== DEFAULT_CONFIG[field] && config[field] !== '') add(name, config[field]);
  }
  if (options.dryRun) parts.push('-DryRun');
  if (options.unattended) parts.push('-NonInteractive');
  return parts.join(' ');
}

function quote(value: string): string {
  return /^[A-Za-z0-9._-]+$/.test(value) ? value : `'${value.replace(/['\u2018\u2019\u201a\u201b]/g, '$&$&')}'`;
}
