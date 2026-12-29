import { describe, expect, it } from 'vitest';
import { afterRun, restorePending, stillPending, type PendingRestart } from './restart';
import { NO_RUN, type ItemStatus, type RunState } from './run';

const HOUR = 3_600_000;
const boot = { now: 100 * HOUR, uptimeMs: 5 * HOUR };
const run = (items: Record<string, ItemStatus>, rebootRequired = false, extra: Partial<RunState> = {}): RunState => ({
  ...NO_RUN,
  phase: 'finished',
  planned: true,
  items: Object.entries(items).map(([id, status]) => ({ id: id.replace('@linux', ''), component: 'c', side: id.endsWith('@linux') ? 'wsl' : 'windows', status, message: null })),
  summary: { exitCode: 0, rebootRequired, counts: {}, reportPath: null, logPath: null, backupDir: null },
  ...extra,
});
const first = afterRun(null, run({ wsl: 'installed', distro: 'skipped', zoxide: 'failed' }, true), boot)!;
const relaunch = (pending: PendingRestart, later: { now: number; uptimeMs: number }) => restorePending(JSON.parse(JSON.stringify(pending)), later);
const restarted = relaunch(first, { now: 101 * HOUR, uptimeMs: HOUR / 2 })!;

describe('a pending restart', () => {
  it('remembers what is left', () => {
    expect(first).toMatchObject({ restarted: false, items: ['distro', 'zoxide'] });
    expect(afterRun(null, run({ git: 'installed' }), boot)).toBeNull();
  });

  it('survives a retry, an update and a preview before the restart', () => {
    const retried = afterRun(first, run({ zoxide: 'installed' }), boot);
    expect(retried).toMatchObject({ restarted: false, items: ['distro'] });
    expect(afterRun(first, run({ git: 'updated' }, false, { mode: 'update' }), boot)).toEqual(first);
    expect(afterRun(first, run({ distro: 'planned' }, false, { dryRun: true }), boot)).toBe(first);
    expect(afterRun(first, run({ distro: 'skipped' }), boot)).toEqual(first);
  });

  it('notices a restart, also when the clock was changed', () => {
    expect(relaunch(first, { now: 101 * HOUR, uptimeMs: 6 * HOUR })?.restarted).toBe(false);
    expect(restarted.restarted).toBe(true);
    expect(relaunch(first, { now: 90 * HOUR, uptimeMs: HOUR })?.restarted).toBe(true);
    expect(relaunch(restarted, { now: 120 * HOUR, uptimeMs: 19 * HOUR })?.restarted).toBe(true);
  });

  it('ends when a run after the restart got to the remaining items', () => {
    expect(afterRun(restarted, run({ zoxide: 'installed' }), boot)?.items).toEqual(['distro']);
    expect(afterRun(restarted, run({ distro: 'not-run', zoxide: 'not-run' }), boot)?.items).toEqual(['distro', 'zoxide']);
    expect(afterRun(restarted, run({ distro: 'skipped' }, false, { mode: 'update' }), boot)?.items).toContain('distro');
    expect(afterRun(restarted, run({ distro: 'installed', zoxide: 'failed' }), boot)).toBeNull();
    expect(afterRun(restarted, run({ distro: 'installed', zoxide: 'installed' }, true), boot)).toMatchObject({ restarted: false, items: [] });
  });

  it('waits for both sides of an item', () => {
    const half = afterRun(null, run({ wsl: 'installed', git: 'installed', 'git@linux': 'skipped' }, true), boot)!;
    expect(half.items).toEqual(['git']);
    const back = relaunch(half, { now: 101 * HOUR, uptimeMs: HOUR / 2 })!;
    expect(afterRun(back, run({ git: 'already-present', 'git@linux': 'not-run' }), boot)?.items).toEqual(['git']);
    expect(afterRun(back, run({ git: 'already-present', 'git@linux': 'installed' }), boot)).toBeNull();
  });

  it('ends with the restart when nothing was left', () => {
    const clean = afterRun(null, run({ wsl: 'installed' }, true), boot)!;
    expect(clean.items).toEqual([]);
    expect(relaunch(clean, { now: 101 * HOUR, uptimeMs: HOUR })).toBeNull();
  });

  it('forgets items that are no longer selected, but not the restart', () => {
    expect(stillPending(restarted, ['git'])).toBeNull();
    expect(stillPending(restarted, ['distro'])).toBe(restarted);
    expect(stillPending(first, [])).toBe(first);
  });

  it('gives the same answer when a page reload replays the run', () => {
    const again = run({ zoxide: 'installed' });
    const once = afterRun(restarted, again, boot);
    expect(afterRun(once, again, boot)).toEqual(once);
    expect(restorePending('junk', boot)).toBeNull();
  });
});
