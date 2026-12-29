import { expect, it } from 'vitest';
import { readAudit } from './audit';
import { DEFAULT_CONFIG } from './config';
import { auditTarget, distroChoice } from './distro';
import { resolveSelection } from './selection';
import { real, realBoth } from './test-catalog';

const choose = (names: string[], distroName = 'auto', includeItems = ['wsl-toolset']) => {
  const distros = names.map((n) => ({ name: n.replace(/[*!]/g, ''), version: n.includes('!') ? 1 : 2, isDefault: n.includes('*'), isUbuntu: /Ubuntu|work/.test(n) }));
  const config = { ...DEFAULT_CONFIG, distroName, includeItems };
  const choice = distroChoice(readAudit({ system: { wsl: { available: true, distros } } }), config, resolveSelection(real, config));
  return { value: choice.value, candidates: choice.candidates.map((d) => d.name), asks: choice.problem !== null };
};

it.each([
  ['nothing is installed', [], 'auto', 'auto', [], false],
  ['one Ubuntu, whatever its name', ['work', 'Debian*', 'docker-desktop'], 'auto', 'auto', ['work'], false],
  ['several, the default one first', ['Ubuntu-24.04', 'Ubuntu-26.04*'], 'auto', 'auto', ['Ubuntu-26.04', 'Ubuntu-24.04'], true],
  ['only one with the wanted WSL version', ['Ubuntu-22.04!*', 'Ubuntu-26.04'], 'auto', 'auto', ['Ubuntu-26.04'], false],
  ['one was chosen', ['Ubuntu-24.04', 'Ubuntu-26.04*'], 'Ubuntu-24.04', 'Ubuntu-24.04', ['Ubuntu-26.04', 'Ubuntu-24.04'], false],
  ['an older setup', ['Ubuntu-26.04*'], 'Ubuntu', 'auto', ['Ubuntu-26.04'], false],
  ['one is really named Ubuntu', ['Ubuntu-26.04*', 'Ubuntu'], 'Ubuntu', 'Ubuntu', ['Ubuntu-26.04', 'Ubuntu'], false],
])('%s', (_, names, asked, value, candidates, asks) => {
  expect(choose(names, asked)).toEqual({ value, candidates, asks });
});

it('does not ask when nothing goes into Linux, or before the scan', () => {
  expect(choose(['Ubuntu-24.04', 'Ubuntu-26.04*'], 'auto', []).asks).toBe(false);
  expect(distroChoice(null, DEFAULT_CONFIG, resolveSelection(real, DEFAULT_CONFIG))).toMatchObject({ value: 'auto', installed: [], problem: null });
});

it('asks as soon as any tool goes into Linux, and names the one it will use', () => {
  const pc = (names: string[]) => readAudit({ system: { wsl: { distros: names.map((name) => ({ name, version: 2, isUbuntu: true })) } } });
  const config = { ...DEFAULT_CONFIG, toolsIn: 'wsl' as const };
  const selection = resolveSelection(realBoth.wsl, config);
  expect(selection.inLinux).toContain('git');
  expect(distroChoice(pc(['a', 'b']), config, selection)).toMatchObject({ target: null, problem: expect.stringContaining('several') });
  expect(distroChoice(pc(['a']), config, selection).target?.name).toBe('a');
  expect(distroChoice(pc(['a', 'b']), { ...config, distroName: 'b' }, selection).target?.name).toBe('b');
  expect(distroChoice(pc(['a']), { ...config, distroName: 'new' }, selection).target).toBeNull();
});

it('checks the chosen distribution, but not a name that is half typed', () => {
  const wsl = { ...DEFAULT_CONFIG, toolsIn: 'wsl' as const };
  expect(auditTarget({ ...DEFAULT_CONFIG, distroName: 'work' })).toEqual({ toolsIn: 'windows', distroName: 'auto' });
  expect(auditTarget({ ...wsl, distroName: 'work' })).toEqual({ toolsIn: 'wsl', distroName: 'work' });
  expect(auditTarget({ ...wsl, distroName: '' })).toBeNull();
});
