import { describe, expect, it } from 'vitest';
import type { ToolsIn } from './catalog';
import { LogStore } from './logs';
import { itemKey, nextStep, NO_RUN, outcome as outcomeIn, progress, reduceRun, skipReasons, unfinished, type RunEvent, type RunState, type Situation } from './run';

const NORMAL: Situation = { restart: false, isAdmin: false, otherUser: false };
const outcome = (state: RunState, situation: Partial<Situation> = {}) => outcomeIn(state, { ...NORMAL, ...situation });
const next = (state: RunState, situation: Partial<Situation> = {}) => nextStep(state, { ...NORMAL, ...situation });

const started: RunEvent = { type: 'started', mode: 'install', dryRun: false, startedAt: 1 };
const plan: RunEvent = {
  type: 'plan',
  mode: 'install',
  dryRun: false,
  components: ['windows', 'devops'],
  items: [
    { id: 'git', component: 'windows', side: 'windows' },
    { id: 'long-paths', component: 'windows', side: 'windows' },
    { id: 'kubectl', component: 'devops', side: 'windows' },
  ],
};
const done = (id: string, component: string, status: string, message: string | null = null, side: ToolsIn = 'windows'): RunEvent => ({
  type: 'itemDone',
  id,
  component,
  side,
  status,
  message,
});
const finished = (exitCode: number | null, cancelled = false): RunEvent => ({ type: 'finished', exitCode, cancelled, durationMs: 5 });
const summary = (exitCode: number, rebootRequired = false): RunEvent => ({
  type: 'summary',
  exitCode,
  rebootRequired,
  counts: {},
  reportPath: null,
  logPath: null,
  backupDir: null,
});
const play = (...events: RunEvent[]) => reduceRun(NO_RUN, [started, plan, ...events]);
const status = (state: ReturnType<typeof play>) => Object.fromEntries(state.items.map((i) => [i.id, i.status]));

describe('a run', () => {
  it('counts finished items', () => {
    const state = play(
      { type: 'stepStart', id: 'windows', name: 'Windows', index: 1, total: 2 },
      { type: 'itemStart', id: 'git', component: 'windows', side: 'windows' },
    );
    expect(progress(state)).toEqual({ done: 0, total: 3 });
    expect(status(state)).toEqual({ git: 'running', 'long-paths': 'waiting', kubectl: 'waiting' });
    expect(progress(reduceRun(state, [done('git', 'windows', 'installed')]))).toEqual({ done: 1, total: 3 });
  });

  it('succeeds', () => {
    const state = play(done('git', 'windows', 'installed'), done('long-paths', 'windows', 'already-present'), done('kubectl', 'devops', 'installed'), summary(0), finished(0));
    expect(outcome(state)).toMatchObject({ tone: 'success', title: 'Setup finished' });
    expect(next(state)).toBe('sign-in');
    expect(unfinished(state)).toEqual([]);
  });

  it('keeps reasons for failures and offers a retry', () => {
    const state = play(
      done('git', 'windows', 'failed', 'No network'),
      { type: 'stepDone', id: 'windows', status: 'failed', message: null },
      done('kubectl', 'devops', 'installed'),
      summary(2),
      finished(2),
    );
    expect(unfinished(state).map((i) => [i.id, i.status, i.message])).toEqual([
      ['git', 'failed', 'No network'],
      ['long-paths', 'not-run', null],
    ]);
    expect(outcome(state)).toMatchObject({ tone: 'danger', title: 'Setup finished, but 1 item failed' });
  });

  it('leaves nothing spinning after a stop', () => {
    const state = play(
      { type: 'stepStart', id: 'windows', name: 'Windows', index: 1, total: 2 },
      { type: 'itemStart', id: 'git', component: 'windows', side: 'windows' },
      finished(1, true),
    );
    expect(status(state)).toEqual({ git: 'not-run', 'long-paths': 'not-run', kubectl: 'not-run' });
    expect(state.steps.every((s) => s.status === 'not-run')).toBe(true);
    expect(outcome(state)).toMatchObject({ tone: 'warning', title: 'Setup stopped' });
  });

  it('reports a crash as one', () => {
    expect(outcome(play(finished(1)))?.title).toBe('Setup ended early');
    expect(outcome(reduceRun(NO_RUN, [started, finished(1)]))?.title).toBe('Setup could not start');
    expect(outcome(play(finished(null)))?.tone).toBe('danger');
  });

  it('says when items need an administrator', () => {
    const state = play(done('long-paths', 'windows', 'needs-admin'), summary(0), finished(0));
    expect(outcome(state)).toMatchObject({ tone: 'warning', title: 'Setup finished without 1 item' });
  });

  it('does not call a run complete while a restart is pending', () => {
    const state = play(done('git', 'windows', 'installed'), done('long-paths', 'windows', 'installed'), done('kubectl', 'devops', 'skipped', 'Restart Windows first.'), summary(3010, true), finished(3010));
    expect(outcome(state, { restart: true })).toMatchObject({ tone: 'warning', title: 'Restart Windows to finish' });
    expect(next(state, { restart: true })).toBe('restart');
    // Also for a later run that did not ask for it itself.
    const retry = play(done('git', 'windows', 'installed'), done('long-paths', 'windows', 'failed'), done('kubectl', 'devops', 'needs-admin'), summary(2), finished(2));
    expect(outcome(retry, { restart: true })?.title).toBe('Restart Windows to finish');
    expect(next(retry, { restart: true })).toBe('restart');
    expect(next(retry)).toBe('admin');
    expect(next(retry, { isAdmin: true })).toBe('retry');
  });

  it('does not call a run complete when items were skipped', () => {
    const state = play(done('git', 'windows', 'skipped', 'Own account'), done('long-paths', 'windows', 'installed'), done('kubectl', 'devops', 'skipped', 'Own account'), summary(0), finished(0));
    expect(outcome(state)).toMatchObject({ tone: 'info', title: 'Setup finished, 2 items skipped' });
    expect(outcome(state, { otherUser: true })).toMatchObject({ tone: 'warning', title: 'Setup finished without 2 items' });
    expect(next(state, { otherUser: true, isAdmin: true })).toBe('own-account');
    expect(skipReasons(state).map((r) => [r.reason, r.items.map((i) => i.id)])).toEqual([['Own account', ['git', 'kubectl']]]);
    expect(outcome({ ...state, dryRun: true })?.title).toBe('Preview finished');
  });

  it('warns that an open installer may outlive a stop', () => {
    const state = play(done('git', 'windows', 'installed'), finished(1, true));
    expect(outcome(state)?.detail).toContain('installer');
    expect(next(state, { restart: true })).toBe('retry');
  });

  it('shows a prompt until it is answered or the engine moves on', () => {
    const asked = play({ type: 'prompt', promptId: 'p1', prompt: 'Go?', defaultYes: true });
    expect(asked.prompt).toEqual({ id: 'p1', text: 'Go?', defaultYes: true });
    expect(reduceRun(asked, [{ type: 'promptAnswered', promptId: 'p0', accepted: true }]).prompt).not.toBeNull();
    expect(reduceRun(asked, [{ type: 'promptAnswered', promptId: 'p1', accepted: true }]).prompt).toBeNull();
    expect(reduceRun(asked, [finished(1, true)]).prompt).toBeNull();
  });

  it('copes with events the plan did not announce, and unknown results', () => {
    const state = play(done('extra', 'devops', 'exploded'));
    expect(state.items.at(-1)).toMatchObject({ id: 'extra', status: 'failed' });
  });

  it('keeps an item that is on both sides apart', () => {
    const both: RunEvent = {
      type: 'plan',
      mode: 'install',
      dryRun: false,
      components: ['windows', 'linux'],
      items: [
        { id: 'git', component: 'windows', side: 'windows' },
        { id: 'git', component: 'windows', side: 'wsl' },
        { id: 'kubectl', component: 'devops', side: 'wsl' },
      ],
    };
    const first = reduceRun(NO_RUN, [started, both, done('git', 'windows', 'installed'), { type: 'stepDone', id: 'windows', status: 'done', message: null }]);
    expect(first.items.map((i) => i.status)).toEqual(['installed', 'waiting', 'waiting']);
    const second = reduceRun(first, [done('git', 'windows', 'failed', 'No network', 'wsl'), { type: 'stepDone', id: 'linux', status: 'failed', message: null }]);
    expect(second.items.map((i) => [itemKey(i), i.status])).toEqual([
      ['git', 'installed'],
      ['git@linux', 'failed'],
      ['kubectl@linux', 'not-run'],
    ]);
    expect(progress(second)).toEqual({ done: 3, total: 3 });
  });

  it('starts clean each time', () => {
    const state = reduceRun(play(done('git', 'windows', 'failed'), finished(2)), [started]);
    expect(state).toEqual({ ...NO_RUN, phase: 'running', startedAt: 1 });
  });
});

describe('logs', () => {
  const log = (text: string, level: 'plain' | 'error' = 'plain'): RunEvent => ({ type: 'log', level, text });

  it('knows which item each line belongs to', () => {
    const store = new LogStore();
    store.push([started, log('intro'), { type: 'itemStart', id: 'git', component: 'w', side: 'windows' }, log('Fetching Git'), log('bad', 'error'), done('git', 'w', 'failed'), log('next')]);
    expect(store.filter({}).map((l) => l.item)).toEqual([null, 'git', 'git', null]);
    expect(store.filter({ item: 'git' })).toHaveLength(2);
    expect(store.filter({ problems: true }).map((l) => l.text)).toEqual(['bad']);
    expect(store.filter({ text: 'GIT' }).map((l) => l.text)).toEqual(['Fetching Git']);
  });

  it('stays quick and bounded with very long logs', () => {
    const store = new LogStore();
    let updates = 0;
    store.subscribe(() => (updates += 1));
    const start = performance.now();
    for (let i = 0; i < 200; i += 1) store.push(Array.from({ length: 1000 }, (_, n) => log(`line ${i * 1000 + n}`)));
    expect(store.filter({ text: 'line 199999' })).toHaveLength(1);
    expect(performance.now() - start).toBeLessThan(2000);
    expect(updates).toBe(200);
    expect(store.filter({}).length).toBeLessThanOrEqual(55_000);
  });
});
