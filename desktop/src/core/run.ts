/** What a run looks like, built only from the engine's events. */
import type { ToolsIn } from './catalog';

export interface PlannedItem {
  id: string;
  component: string;
  side: ToolsIn;
}

/** The step in which the Linux installer handles every item in Linux. */
export const LINUX_STEP = 'linux';

/** An item can be on both sides, so its id alone does not identify it. */
export const itemKey = ({ id, side }: { id: string; side: ToolsIn }) => (side === 'wsl' ? `${id}@linux` : id);
export const stepOf = ({ component, side }: PlannedItem) => (side === 'wsl' ? LINUX_STEP : component);

export interface Summary {
  exitCode: number;
  rebootRequired: boolean;
  counts: Record<string, number>;
  reportPath: string | null;
  logPath: string | null;
  backupDir: string | null;
}

export type LogLevel = 'info' | 'success' | 'warn' | 'error' | 'dryrun' | 'plain';

export type RunEvent =
  | { type: 'started'; mode: string; dryRun: boolean; startedAt: number }
  | { type: 'plan'; components: string[]; items: PlannedItem[]; mode: string; dryRun: boolean }
  | { type: 'stepStart'; id: string; name: string; index: number; total: number }
  | { type: 'stepDone'; id: string; status: string; message: string | null }
  | ({ type: 'itemStart' } & PlannedItem)
  | ({ type: 'itemDone'; status: string; message: string | null } & PlannedItem)
  | { type: 'prompt'; promptId: string; prompt: string; defaultYes: boolean }
  | { type: 'promptAnswered'; promptId: string; accepted: boolean }
  | ({ type: 'summary' } & Summary)
  | { type: 'log'; level: LogLevel; text: string }
  | { type: 'finished'; exitCode: number | null; cancelled: boolean; durationMs: number };

/** `waiting` and `running` during a run; `not-run` when it ended before the item had a result. */
export type ItemStatus =
  | 'waiting'
  | 'running'
  | 'installed'
  | 'updated'
  | 'already-present'
  | 'planned'
  | 'needs-admin'
  | 'skipped'
  | 'failed'
  | 'not-run';

export interface RunItem extends PlannedItem {
  status: ItemStatus;
  message: string | null;
}

export interface RunStep {
  id: string;
  name: string | null;
  status: 'waiting' | 'running' | 'done' | 'failed' | 'skipped' | 'not-run';
  message: string | null;
}

export interface Prompt {
  id: string;
  text: string;
  defaultYes: boolean;
}

export interface RunState {
  phase: 'idle' | 'running' | 'finished';
  mode: string;
  dryRun: boolean;
  startedAt: number;
  planned: boolean;
  steps: RunStep[];
  items: RunItem[];
  prompt: Prompt | null;
  summary: Summary | null;
  result: { exitCode: number | null; cancelled: boolean; durationMs: number } | null;
}

export const NO_RUN: RunState = {
  phase: 'idle',
  mode: 'install',
  dryRun: false,
  startedAt: 0,
  planned: false,
  steps: [],
  items: [],
  prompt: null,
  summary: null,
  result: null,
};

const stepKey = (step: RunStep) => step.id;

const FINAL: ReadonlySet<string> = new Set<ItemStatus>([
  'installed',
  'updated',
  'already-present',
  'planned',
  'needs-admin',
  'skipped',
  'failed',
]);

export function reduceRun(state: RunState, events: RunEvent[]): RunState {
  return events.reduce(apply, state);
}

function apply(state: RunState, event: RunEvent): RunState {
  switch (event.type) {
    case 'started':
      return { ...NO_RUN, phase: 'running', mode: event.mode, dryRun: event.dryRun, startedAt: event.startedAt };
    case 'plan':
      return {
        ...state,
        planned: true,
        mode: event.mode || state.mode,
        dryRun: event.dryRun,
        steps: event.components.map((id) => ({ id, name: null, status: 'waiting', message: null })),
        items: event.items.map((i) => ({ ...i, status: 'waiting', message: null })),
      };
    case 'stepStart':
      return { ...state, steps: put(state.steps, { id: event.id, name: event.name, status: 'running', message: null }, stepKey) };
    case 'stepDone': {
      const status = event.status === 'failed' || event.status === 'skipped' ? event.status : 'done';
      const name = state.steps.find((s) => s.id === event.id)?.name ?? null;
      return {
        ...state,
        prompt: null,
        steps: put(state.steps, { id: event.id, name, status, message: event.message }, stepKey),
        items: close(state.items, (i) => stepOf(i) === event.id),
      };
    }
    case 'itemStart':
      return { ...state, items: put(state.items, { id: event.id, component: event.component, side: event.side, status: 'running', message: null }, itemKey) };
    case 'itemDone': {
      const status = (FINAL.has(event.status) ? event.status : 'failed') as ItemStatus;
      return { ...state, items: put(state.items, { id: event.id, component: event.component, side: event.side, status, message: event.message }, itemKey) };
    }
    case 'prompt':
      return { ...state, prompt: { id: event.promptId, text: event.prompt, defaultYes: event.defaultYes } };
    case 'promptAnswered':
      return state.prompt?.id === event.promptId ? { ...state, prompt: null } : state;
    case 'summary': {
      const { type: _, ...summary } = event;
      return { ...state, prompt: null, summary };
    }
    case 'finished': {
      const { type: _, ...result } = event;
      return {
        ...state,
        phase: 'finished',
        prompt: null,
        result,
        steps: state.steps.map((s) => (s.status === 'waiting' || s.status === 'running' ? { ...s, status: 'not-run' } : s)),
        items: close(state.items, () => true),
      };
    }
    case 'log':
      return state;
  }
}

/** Replaces the entry with the same key, or adds it if the plan did not mention it. */
function put<T>(list: T[], entry: T, key: (entry: T) => string): T[] {
  const at = list.findIndex((e) => key(e) === key(entry));
  if (at < 0) return [...list, entry];
  const next = [...list];
  next[at] = entry;
  return next;
}

/** Items that never got a result do not stay waiting or spinning. */
function close(items: RunItem[], match: (item: RunItem) => boolean): RunItem[] {
  return items.map((i) => (match(i) && !isDone(i) ? { ...i, status: 'not-run' } : i));
}

export const isDone = (item: RunItem) => item.status !== 'waiting' && item.status !== 'running';

export interface Progress {
  done: number;
  total: number;
}

export function progress(state: RunState): Progress {
  const list = state.items.length > 0 ? state.items.map(isDone) : state.steps.map((s) => s.status !== 'waiting' && s.status !== 'running');
  return { done: list.filter(Boolean).length, total: list.length };
}

/** Items worth another try: failed, or cut off by a failure or a stop. */
export function unfinished(state: RunState): RunItem[] {
  return state.items.filter((i) => i.status === 'failed' || i.status === 'not-run');
}

export type Tone = 'success' | 'info' | 'warning' | 'danger';

export interface Outcome {
  tone: Tone;
  title: string;
  detail: string;
}

/** What else decides how a run ended for the user. */
export interface Situation {
  /** Windows has to restart, because of this run or an earlier one. */
  restart: boolean;
  isAdmin: boolean;
  /** Elevated with another account, which only sets up items that need an administrator. */
  otherUser: boolean;
}

const items = (n: number) => `${n} ${n === 1 ? 'item' : 'items'}`;

export function outcome(state: RunState, { restart, otherUser }: Pick<Situation, 'restart' | 'otherUser'>): Outcome | null {
  if (!state.result) return null;
  const count = (status: ItemStatus) => state.items.filter((i) => i.status === status).length;
  const failed = count('failed');
  const admin = count('needs-admin');
  const skipped = count('skipped');
  const code = state.summary?.exitCode ?? state.result.exitCode;
  const noun = state.dryRun ? 'Preview' : state.mode === 'update' ? 'Update' : 'Setup';

  if (state.result.cancelled) {
    return state.dryRun
      ? { tone: 'warning', title: 'Preview stopped', detail: 'Nothing was changed.' }
      : {
          tone: 'warning',
          title: `${noun} stopped`,
          detail: 'Finished items stay in place. An installer that was already open may still be working: let it finish before you try again.',
        };
  }
  if (!state.planned) {
    return { tone: 'danger', title: `${noun} could not start`, detail: 'Nothing was changed.' };
  }
  if (code === 1 || (code !== 0 && code !== 2 && code !== 3010)) {
    return { tone: 'danger', title: `${noun} ended early`, detail: 'Something went wrong before every item was handled. The log has the details.' };
  }
  const failedSteps = state.steps.filter((s) => s.status === 'failed').length;
  const anyFailed = code === 2 || failed > 0 || failedSteps > 0;
  const what = failed > 0 ? `${items(failed)} failed` : 'a part of it failed';
  if (restart && !state.dryRun) {
    return {
      tone: 'warning',
      title: 'Restart Windows to finish',
      detail: anyFailed ? `The run is over, but ${what}. That may be solved by the restart.` : 'The run is over, but not everything works until Windows has restarted.',
    };
  }
  if (anyFailed) {
    return { tone: 'danger', title: `${noun} finished, but ${what}`, detail: 'The reasons are below.' };
  }
  if (state.dryRun) {
    return count('planned') + admin + skipped === 0
      ? { tone: 'success', title: 'Nothing to do', detail: 'Everything you selected is already in place.' }
      : { tone: 'success', title: 'Preview finished', detail: 'Nothing was changed.' };
  }
  if (admin > 0) {
    return { tone: 'warning', title: `${noun} finished without ${items(admin)}`, detail: 'They need administrator rights.' };
  }
  if (skipped > 0) {
    return otherUser
      ? { tone: 'warning', title: `${noun} finished without ${items(skipped)}`, detail: 'They belong to your own account.' }
      : { tone: 'info', title: `${noun} finished, ${items(skipped)} skipped`, detail: 'The reasons are below.' };
  }
  return { tone: 'success', title: `${noun} finished`, detail: state.mode === 'update' ? 'The tools in this run are up to date.' : 'Every item in this run is in place.' };
}

/** The one thing to do next. Everything else on the results page is secondary. */
export type NextStep = 'review' | 'install' | 'restart' | 'admin' | 'retry' | 'own-account' | 'sign-in';

export function nextStep(state: RunState, { restart, isAdmin, otherUser }: Situation): NextStep {
  const has = (status: ItemStatus) => state.items.some((i) => i.status === status);
  if (!state.planned) return 'review';
  if (state.dryRun) return state.result?.cancelled ? 'review' : 'install';
  // Someone who stopped a run is not done with it.
  if (state.result?.cancelled && unfinished(state).length > 0) return 'retry';
  if (restart) return 'restart';
  // The elevated run includes what failed.
  if (has('needs-admin') && !isAdmin) return 'admin';
  if (unfinished(state).length > 0) return 'retry';
  if (otherUser && has('skipped')) return 'own-account';
  return 'sign-in';
}

/** Why items were skipped. Many share a reason, so each is given once. */
export function skipReasons(state: RunState): { reason: string; items: RunItem[] }[] {
  const byReason = new Map<string, RunItem[]>();
  for (const item of state.items) {
    if (item.status !== 'skipped') continue;
    const reason = item.message ?? 'No reason was given.';
    byReason.set(reason, [...(byReason.get(reason) ?? []), item]);
  }
  return [...byReason].map(([reason, list]) => ({ reason, items: list }));
}
