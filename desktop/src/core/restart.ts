/** Remembers, across runs and launches, that Windows has to restart and what is left to do after that. */
import type { ItemStatus, RunState } from './run';

export interface PendingRestart {
  /** When it was asked for, and how long Windows had been running. */
  at: number;
  uptimeMs: number;
  /** True once Windows has restarted. */
  restarted: boolean;
  /** Items that did not get done in the run that asked for it. */
  items: string[];
}

export interface Boot {
  now: number;
  uptimeMs: number;
}

const DONE: ReadonlySet<ItemStatus> = new Set<ItemStatus>(['installed', 'updated', 'already-present']);

/** Reads what the last launch saved, and finds out whether Windows has restarted since. */
export function restorePending(raw: unknown, boot: Boot): PendingRestart | null {
  const saved = (typeof raw === 'object' && raw !== null ? raw : {}) as Partial<PendingRestart>;
  if (typeof saved.at !== 'number' || typeof saved.uptimeMs !== 'number' || !Array.isArray(saved.items)) return null;
  // Either alone can miss a restart: the clock of a new PC may jump when it is first synchronised.
  const restarted = saved.restarted === true || boot.uptimeMs < saved.uptimeMs || boot.now - boot.uptimeMs > saved.at;
  const items = saved.items.filter((id) => typeof id === 'string');
  return restarted && items.length === 0 ? null : { at: saved.at, uptimeMs: saved.uptimeMs, restarted, items };
}

/** What is pending after `run` has finished. Applying the same run twice changes nothing. */
export function afterRun(pending: PendingRestart | null, run: RunState, boot: Boot): PendingRestart | null {
  if (run.phase !== 'finished' || run.dryRun) return pending;
  // After the restart, an install that got to an item is its second try, whatever came of it.
  const secondTry = pending?.restarted === true && run.mode !== 'update';
  const isCovered = (i: RunState['items'][number]) => DONE.has(i.status) || (secondTry && i.status !== 'not-run');
  // An item on both sides is only done when both are.
  const open = new Set(run.items.filter((i) => !isCovered(i)).map((i) => i.id));
  const covered = new Set(run.items.map((i) => i.id).filter((id) => !open.has(id)));
  const left = (pending?.items ?? []).filter((id) => !covered.has(id));

  if (run.summary?.rebootRequired) {
    const undone = run.items.filter((i) => ['skipped', 'failed', 'not-run'].includes(i.status)).map((i) => i.id);
    return { at: boot.now, uptimeMs: boot.uptimeMs, restarted: false, items: [...new Set([...left, ...undone])] };
  }
  return pending && (!pending.restarted || left.length > 0) ? { ...pending, items: left } : null;
}

/** Nothing is left once the user no longer wants the remaining items. */
export function stillPending(pending: PendingRestart | null, selected: readonly string[]): PendingRestart | null {
  return pending && (!pending.restarted || pending.items.some((id) => selected.includes(id))) ? pending : null;
}
