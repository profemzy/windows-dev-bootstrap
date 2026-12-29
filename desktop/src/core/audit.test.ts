import { describe, expect, it } from 'vitest';
import { healthChecks, itemState, readAudit, isOtherUser, linuxProblem, sideState, withoutLinux } from './audit';
import type { ToolsIn } from './catalog';

const check = (raw: unknown, id: string) => healthChecks(readAudit(raw)).find((c) => c.id === id)!;

const on = (id: string, ...sides: ToolsIn[]) => ({ id, sides: sides.length > 0 ? sides : (['windows'] as ToolsIn[]) });

describe('the audit', () => {
  it('never turns unknown into missing', () => {
    const empty = readAudit({ schemaVersion: 1, system: {}, items: [{ id: 'git', status: 'unknown' }, { id: 'gh', status: 'broken' }] });
    expect([itemState(empty, on('git')), itemState(empty, on('gh')), itemState(empty, on('other')), itemState(null, on('git'))]).toEqual(Array(4).fill('unknown'));
    for (const c of healthChecks(empty)) expect(c.state, c.id).toBe('unknown');
  });

  it('tells off from on', () => {
    expect(check({ system: { developerMode: false } }, 'developer-mode')).toMatchObject({ value: 'Off', state: 'attention' });
    expect(check({ system: { longPaths: true } }, 'long-paths')).toMatchObject({ value: 'On', state: 'ok' });
    expect(check({ system: { wsl: { available: false } } }, 'wsl')).toMatchObject({ value: 'Not installed', state: 'info' });
  });

  it('tells a WinGet that does not start from one that is missing', () => {
    expect(check({ system: { wingetVersion: '1.30.320', wingetFound: true } }, 'winget')).toMatchObject({ value: '1.30.320', state: 'ok' });
    expect(check({ system: { wingetVersion: null, wingetFound: true } }, 'winget')).toMatchObject({ value: 'Did not start', state: 'unknown' });
    expect(check({ system: { wingetVersion: null, wingetFound: false } }, 'winget')).toMatchObject({ value: 'Not detected', state: 'unknown' });
  });

  it('describes the Dev Drive', () => {
    const drives = (isDevDrive: boolean | null, isTrusted: boolean | null) => ({ system: { drives: [{ letter: 'D', isDevDrive, isTrusted }] } });
    expect(check(drives(true, true), 'dev-drive')).toMatchObject({ value: 'D:, trusted', state: 'ok' });
    expect(check(drives(true, false), 'dev-drive').state).toBe('attention');
    expect(check(drives(false, false), 'dev-drive')).toMatchObject({ value: 'None', state: 'info' });
    expect(check(drives(null, null), 'dev-drive').state).toBe('unknown');
  });
});

describe('Linux', () => {
  const audit = readAudit({
    system: { wsl: { available: true, defaultUser: 'sam', passwordSet: false, distros: [] } },
    items: [
      { id: 'git', status: 'installed' },
      { id: 'git', side: 'wsl', status: 'missing' },
      { id: 'jq', side: 'wsl', status: 'installed' },
    ],
  });

  it('counts an item on both sides only when both have it', () => {
    expect([sideState(audit, 'git', 'windows'), sideState(audit, 'git', 'wsl')]).toEqual(['installed', 'missing']);
    expect(itemState(audit, on('git', 'windows', 'wsl'))).toBe('missing');
    expect(itemState(audit, on('jq', 'wsl'))).toBe('installed');
    expect(itemState(audit, on('jq'))).toBe('unknown');
  });

  it('forgets what was in another distribution', () => {
    const next = withoutLinux(audit);
    expect(itemState(next, on('jq', 'wsl'))).toBe('unknown');
    expect(itemState(next, on('git'))).toBe('installed');
    expect(next.wsl).toMatchObject({ defaultUser: null, passwordSet: null });
  });

  it('says why it cannot run, and never guesses', () => {
    expect(linuxProblem(audit)).toBeNull();
    expect(linuxProblem(readAudit({ system: { wsl: { virtualization: false } } }))).toContain('virtualization');
    expect(linuxProblem(readAudit({ system: { wsl: { virtualization: false, policyBlocked: true } } }))).toContain('organization');
    expect(check({ system: { wsl: { available: false, virtualization: false } } }, 'wsl').value).toBe('Needs virtualization');
  });
});

describe('another account', () => {
  const audit = (value: unknown) => readAudit({ system: { elevatedAsOtherUser: value } });
  it('believes the engine first, then the name from before the restart', () => {
    expect(isOtherUser(audit(true), null)).toBe(true);
    expect(isOtherUser(audit(false), 'zoe')).toBe(false);
    expect(isOtherUser(audit(null), 'zoe')).toBe(true);
    expect(isOtherUser(audit(undefined), null)).toBe(false);
    expect(isOtherUser(null, 'zoe')).toBe(true);
  });
});
