import { describe, expect, it } from 'vitest';
import { buildCommand } from './command';
import { DEFAULT_CONFIG, moveTools, normalise, parseSetup, restoreSetup, validateOptions, type SetupConfig } from './config';
import { realBoth, smallBoth } from './test-catalog';

const setup = (partial: Partial<SetupConfig> = {}): SetupConfig => ({ ...DEFAULT_CONFIG, ...partial });
const run = { mode: 'install', dryRun: false, unattended: false } as const;
const START = 'powershell -NoProfile -ExecutionPolicy Bypass -File .\\Install-All.ps1';

describe('importing a setup', () => {
  const read = (value: unknown) => parseSetup(JSON.stringify(value), smallBoth);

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
    const result = parseSetup(text, smallBoth);
    expect(result.ok).toBe(false);
    expect(!result.ok && result.errors.length).toBeGreaterThan(0);
  });
});

describe('options', () => {
  it('accepts normal values', () => {
    expect(validateOptions(setup())).toEqual({});
    expect(validateOptions(setup({ projectsDir: '%USERPROFILE%\\code', gitUserEmail: 'a@b.c', devDrive: 'none' }))).toEqual({});
  });

  it.each([
    ['nodeVersion', ['lts', 'latest', '22', '22.11', '22.11.0'], ['banana', 'v22', '22.', '0', '22 ', '22.1.2.3', 'not valid!', '']],
    ['pythonVersion', ['3.13', '3.9', '3.13.1'], ['banana', '3', '2.7', 'latest', '3.13t', '3.x', '']],
  ] as const)('checks %s', (field, good, bad) => {
    for (const version of good) expect(validateOptions(setup({ [field]: version })), version).toEqual({});
    for (const version of bad) expect(Object.keys(validateOptions(setup({ [field]: version }))), version).toEqual([field]);
  });

  it('knows the latest Python only in Linux', () => {
    expect(validateOptions(setup({ pythonVersion: 'latest', toolsIn: 'wsl' }))).toEqual({});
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
    expect(restoreSetup(draft, smallBoth)).toEqual({
      config: { ...draft, includeItems: ['zed'], skip: ['windows'] },
      dropped: ['old-part', 'gone'],
    });
  });

  it('survives half-typed options, a removed role, rivals and junk', () => {
    expect(restoreSetup(setup({ projectsDir: 'co', gitUserEmail: 'me' }), smallBoth)).toEqual({ config: setup({ projectsDir: 'co', gitUserEmail: 'me' }), dropped: [] });
    expect(restoreSetup(setup({ profile: 'wizard', includeItems: ['zed'] }), smallBoth)).toEqual({ config: setup({ includeItems: ['zed'] }), dropped: ['wizard'] });
    expect(restoreSetup(setup({ includeItems: ['podman', 'zed', 'docker-desktop'] }), smallBoth).config.includeItems).toEqual(['zed']);
    for (const junk of [null, 'x', { skip: 3, profile: {}, includeItems: [1] }]) expect(restoreSetup(junk, smallBoth)).toEqual({ config: setup(), dropped: [] });
  });
});

describe('a setup for tools in Linux', () => {
  it('is read, exported and restored', () => {
    const config = setup({ toolsIn: 'wsl', linuxUser: 'sam', includeItems: ['zsh'] });
    expect(parseSetup('{"toolsIn":"WSL","linuxUser":"sam","includeItems":["zsh"]}', realBoth)).toEqual({ ok: true, config, warnings: [] });
    expect(parseSetup(JSON.stringify(config), realBoth)).toEqual({ ok: true, config, warnings: [] });
    expect(restoreSetup(config, realBoth)).toEqual({ config, dropped: [] });
    expect(buildCommand(config, run)).toBe(`${START} -Profile dev -IncludeItems zsh -ToolsIn wsl -LinuxUser sam`);
  });

  it.each([
    ['another place', '{"toolsIn":"macos"}'],
    ['WSL 1', '{"toolsIn":"wsl","wslVersion":1}'],
    ['root', '{"linuxUser":"root"}'],
    ['a user name that is an option', '{"linuxUser":"-x"}'],
    ['a Windows user name', '{"linuxUser":"Sam Smith"}'],
  ])('refuses %s', (_, text) => expect(parseSetup(text, realBoth).ok).toBe(false));

  it('keeps every choice when the tools move, and uses WSL 2 in Linux', () => {
    const before = setup({ wslVersion: 1, includeItems: ['podman'], skip: ['shells'] });
    expect(moveTools(before, 'wsl')).toEqual({ ...before, toolsIn: 'wsl', wslVersion: 2 });
    expect(restoreSetup({ toolsIn: 'wsl', wslVersion: 1 }, realBoth).config).toEqual(setup({ toolsIn: 'wsl' }));
  });

  it('may name tools of both modes when it is for Windows', () => {
    const text = '{"toolsIn":"windows","includeItems":["docker-engine","docker-cli"]}';
    const result = parseSetup(text, realBoth);
    expect(result).toMatchObject({ ok: true, warnings: [] });
    if (result.ok) expect(restoreSetup(result.config, realBoth)).toEqual({ config: result.config, dropped: [] });
  });
});
