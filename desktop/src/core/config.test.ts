import { describe, expect, it } from 'vitest';
import { buildCommand } from './command';
import { DEFAULT_CONFIG, normalise, parseSetup, restoreSetup, validateOptions, type SetupConfig } from './config';
import { real, small } from './test-catalog';

const setup = (partial: Partial<SetupConfig> = {}): SetupConfig => ({ ...DEFAULT_CONFIG, ...partial });
const run = { mode: 'install', dryRun: false, unattended: false } as const;
const START = 'powershell -NoProfile -ExecutionPolicy Bypass -File .\\Install-All.ps1';

describe('importing a setup', () => {
  const read = (value: unknown) => parseSetup(JSON.stringify(value), small);

  it('reads back what it exports', () => {
    const config = setup({ profile: 'devops', includeItems: ['zed'], devDrive: 'D', gitUserName: 'Zoë', wslVersion: 1 });
    expect(read(config)).toEqual({ ok: true, config, warnings: [] });
  });

  it('fills in defaults and cleans up', () => {
    expect(read({})).toEqual({ ok: true, config: setup(), warnings: [] });
    const result = read({ profile: ' DevOps ', skip: 'windows, shelltools', devDrive: 'd:', projectsDir: 'D:\\Code\\', pythonVersion: 3.12, distroName: '' });
    expect(result).toMatchObject({
      ok: true,
      config: { profile: 'devops', skip: ['windows', 'shelltools'], devDrive: 'D', projectsDir: 'D:\\Code', pythonVersion: '3.12', distroName: 'auto' },
    });
  });

  it('ignores what it does not know, and says so', () => {
    const result = read({ dryRun: true, colour: 'red' });
    expect(result.ok && result.warnings).toHaveLength(2);
  });

  it.each([
    ['not JSON', '{'],
    ['a list', '[]'],
    ['a newer version', '{"schemaVersion":2}'],
    ['an unknown role', '{"profile":"wizard"}'],
    ['an unknown item', '{"includeItems":["nope"]}'],
    ['two container engines', '{"includeItems":["podman","docker-desktop"]}'],
    ['wrong types', '{"skip":[1]}'],
    ['an object as text', '{"distroName":{}}'],
    ['a command in a name', '{"distroName":"Ubuntu; calc"}'],
    ['an option as a name', '{"gitUserName":"-x"}'],
    ['a bad drive', '{"devDrive":"Data"}'],
    ['a relative path', '{"projectsDir":"code"}'],
    ['a bad WSL version', '{"wslVersion":3}'],
  ])('refuses %s', (_, text) => {
    const result = parseSetup(text, small);
    expect(result.ok).toBe(false);
    expect(!result.ok && result.errors.length).toBeGreaterThan(0);
  });
});

describe('options', () => {
  it('accepts normal values', () => {
    expect(validateOptions(setup())).toEqual({});
    expect(validateOptions(setup({ projectsDir: '%USERPROFILE%\\code', gitUserEmail: 'a@b.c', devDrive: 'none' }))).toEqual({});
  });

  it('keeps a drive root but no other trailing backslash', () => {
    expect(normalise(setup({ projectsDir: 'D:\\' })).projectsDir).toBe('D:\\');
    expect(normalise(setup({ projectsDir: 'D:\\My Code\\\\' })).projectsDir).toBe('D:\\My Code');
  });
});

describe('the command', () => {
  it('is short for a plain role', () => {
    expect(buildCommand(setup(), run)).toBe(`${START} -Profile dev`);
    expect(buildCommand(setup({ profile: 'sre' }), { mode: 'update', dryRun: true, unattended: true })).toBe(
      `${START} -Mode update -Profile sre -DryRun -NonInteractive`,
    );
  });

  it('carries every setting, quoted for PowerShell', () => {
    const config = setup({
      components: ['windows', 'devops'],
      skip: ['shelltools'],
      includeItems: ['zed'],
      excludeItems: ['git', 'long-paths'],
      devDrive: 'E',
      projectsDir: 'E:\\My Code',
      wslVersion: 1,
      distroName: 'Debian',
      nodeVersion: '22',
      pythonVersion: '3.12',
      gitUserName: "Ann O'Neil $x",
      gitUserEmail: 'ann@example.com',
      bundlePath: 'C:\\b.zip',
    });
    expect(buildCommand(config, run)).toBe(
      `${START} -Components 'windows,devops' -Skip shelltools -IncludeItems zed -ExcludeItems 'git,long-paths' -DevDrive E ` +
        "-ProjectsDir 'E:\\My Code' -WslVersion 1 -DistroName Debian -NodeVersion 22 -PythonVersion 3.12 " +
        "-GitUserName 'Ann O''Neil $x' -GitUserEmail 'ann@example.com' -BundlePath 'C:\\b.zip'",
    );
  });
});

describe('restoring the draft', () => {
  it('keeps everything that still exists', () => {
    const draft = setup({ profile: 'devops', includeItems: ['zed', 'gone'], skip: ['windows', 'old-part'], projectsDir: 'D:\\Code' });
    expect(restoreSetup(draft, small)).toEqual({
      config: { ...draft, includeItems: ['zed'], skip: ['windows'] },
      dropped: ['old-part', 'gone'],
    });
  });

  it('survives half-typed options, a removed role, rivals and junk', () => {
    expect(restoreSetup(setup({ projectsDir: 'co', gitUserEmail: 'me' }), small)).toEqual({ config: setup({ projectsDir: 'co', gitUserEmail: 'me' }), dropped: [] });
    expect(restoreSetup(setup({ profile: 'wizard', includeItems: ['zed'] }), small)).toEqual({ config: setup({ includeItems: ['zed'] }), dropped: ['wizard'] });
    expect(restoreSetup(setup({ includeItems: ['podman', 'zed', 'docker-desktop'] }), small).config.includeItems).toEqual(['zed']);
    for (const junk of [null, 'x', { skip: 3, profile: {}, includeItems: [1] }]) expect(restoreSetup(junk, small)).toEqual({ config: setup(), dropped: [] });
  });
});

describe('a setup for tools in Linux', () => {
  it('is refused, because ignoring it would install everything on Windows', () => {
    const result = parseSetup('{"toolsIn":"WSL"}', real);
    expect(result).toMatchObject({ ok: false, errors: [expect.stringContaining('Install-All.ps1')] });
    expect(parseSetup('{"toolsIn":"macos"}', real).ok).toBe(false);
  });

  it('may name tools of both modes when it is for Windows', () => {
    const text = '{"toolsIn":"windows","includeItems":["docker-engine","docker-cli"]}';
    const result = parseSetup(text, real);
    expect(result).toMatchObject({ ok: true, warnings: [] });
    if (result.ok) expect(restoreSetup(result.config, real)).toEqual({ config: result.config, dropped: [] });
  });
});
