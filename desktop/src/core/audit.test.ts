import { describe, expect, it } from 'vitest';
import { healthChecks, itemState, readAudit, isOtherUser } from './audit';

const check = (raw: unknown, id: string) => healthChecks(readAudit(raw)).find((c) => c.id === id)!;

describe('the audit', () => {
  it('never turns unknown into missing', () => {
    const empty = readAudit({ schemaVersion: 1, system: {}, items: [{ id: 'git', status: 'unknown' }, { id: 'gh', status: 'broken' }] });
    expect([itemState(empty, 'git'), itemState(empty, 'gh'), itemState(empty, 'other'), itemState(null, 'git')]).toEqual(Array(4).fill('unknown'));
    for (const c of healthChecks(empty)) expect(c.state, c.id).toBe('unknown');
  });

  it('tells off from on', () => {
    expect(check({ system: { developerMode: false } }, 'developer-mode')).toMatchObject({ value: 'Off', state: 'attention' });
    expect(check({ system: { longPaths: true } }, 'long-paths')).toMatchObject({ value: 'On', state: 'ok' });
    expect(check({ system: { wsl: { available: false } } }, 'wsl')).toMatchObject({ value: 'Not installed', state: 'info' });
  });

  it('describes the Dev Drive', () => {
    const drives = (isDevDrive: boolean | null, isTrusted: boolean | null) => ({ system: { drives: [{ letter: 'D', isDevDrive, isTrusted }] } });
    expect(check(drives(true, true), 'dev-drive')).toMatchObject({ value: 'D:, trusted', state: 'ok' });
    expect(check(drives(true, false), 'dev-drive').state).toBe('attention');
    expect(check(drives(false, false), 'dev-drive')).toMatchObject({ value: 'None', state: 'info' });
    expect(check(drives(null, null), 'dev-drive').state).toBe('unknown');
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
