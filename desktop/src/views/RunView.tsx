import { Ban, CheckCircle2, Circle, CircleDashed, FolderOpen, LoaderCircle, ShieldAlert, XCircle } from 'lucide-react';
import { useEffect, useRef, useState } from 'react';
import { useApp, useCatalog } from '../app-state';
import { LinuxPassword } from '../components/LinuxPassword';
import { LogPanel } from '../components/LogPanel';
import { Bar, Confirm, plural, shortList, ToneIcon } from '../components/ui';
import { itemName, type Catalog } from '../core/catalog';
import { itemKey, LINUX_STEP, nextStep, outcome, progress, skipReasons, stepOf, unfinished, type ItemStatus, type NextStep, type Prompt, type RunItem, type RunStep } from '../core/run';
import { exactSetup } from '../core/selection';

const STATUS = {
  waiting: [Circle, 'muted', 'Waiting'],
  running: [LoaderCircle, 'info', 'In progress'],
  installed: [CheckCircle2, 'success', 'Installed'],
  updated: [CheckCircle2, 'success', 'Updated'],
  'already-present': [CheckCircle2, 'success', 'Already in place'],
  planned: [CircleDashed, 'info', 'Would change'],
  'needs-admin': [ShieldAlert, 'warning', 'Needs administrator'],
  skipped: [Ban, 'muted', 'Skipped'],
  failed: [XCircle, 'danger', 'Failed'],
  'not-run': [Circle, 'muted', 'Not done'],
} as const satisfies Record<ItemStatus, readonly unknown[]>;

/** With the place, because the same tool can be on both sides. */
function nameOf(catalog: Catalog, item: RunItem): string {
  const name = itemName(catalog, item.id);
  return item.side === 'wsl' && !name.includes('Linux') ? `${name} in Linux` : name;
}
const stepName = (catalog: Catalog, step: RunStep) => catalog.component.get(step.id)?.name ?? step.name ?? (step.id === LINUX_STEP ? 'Tools in Linux' : step.id);

export function RunView() {
  const { run, go } = useApp();
  if (run.phase === 'idle') {
    return (
      <div className="page__scroll">
        <div className="page__inner stack">
          <h1>Progress</h1>
          <p className="muted">Nothing has run yet. Choose your tools first.</p>
          <div>
            <button type="button" className="btn btn--primary" onClick={() => go('setup')}>
              Go to set up
            </button>
          </div>
        </div>
      </div>
    );
  }
  return (
    <div className="page__scroll">
      <div className="run-page">
        {run.phase === 'running' ? <Running /> : <Finished />}
        <Details />
      </div>
    </div>
  );
}

function Running() {
  const { run, backend, attempt } = useApp();
  const { catalog } = useCatalog();
  const [confirmStop, setConfirmStop] = useState(false);
  const [stopping, setStopping] = useState(false);
  const { done, total } = progress(run);
  const item = run.items.find((i) => i.status === 'running');
  const step = run.steps.find((s) => s.status === 'running');
  const now = item ? nameOf(catalog, item) : step ? stepName(catalog, step) : 'Getting ready';
  const title = run.dryRun ? 'Previewing' : run.mode === 'update' ? 'Updating' : 'Setting up';

  const stop = async () => {
    setStopping(true);
    if (!(await attempt('Setup could not be stopped', () => backend.stopRun()))) setStopping(false);
  };

  return (
    <section className="stack">
      <div className="row row--between" style={{ alignItems: 'flex-start' }}>
        <div>
          <h1>{stopping ? 'Stopping' : title}</h1>
          <p aria-live="polite">{now}</p>
        </div>
        <div className="row">
          <span className="muted">
            {total > 0 && `${done} of ${total}, `}
            <Elapsed since={run.startedAt} />
          </span>
          <button type="button" className="btn" disabled={stopping} onClick={() => setConfirmStop(true)}>
            Stop
          </button>
        </div>
      </div>
      <progress aria-label="Overall progress" value={done} max={total || 1} />
      {run.prompt && !stopping && <Question key={run.prompt.id} prompt={run.prompt} />}
      {confirmStop && (
        <Confirm title="Stop now?" action="Stop" cancel="Keep running" onClose={() => setConfirmStop(false)} onConfirm={() => void stop()}>
          <p>The item in progress is interrupted and may need to be installed again. Finished items stay in place.</p>
          <p>An installer that is already open may still finish. Wait for it before you start again.</p>
        </Confirm>
      )}
    </section>
  );
}

function Question({ prompt }: { prompt: Prompt }) {
  const { backend, attempt } = useApp();
  const [sent, setSent] = useState(false);
  const suggested = useRef<HTMLButtonElement>(null);
  useEffect(() => suggested.current?.focus(), []);
  const answer = async (accepted: boolean) => {
    setSent(true);
    if (!(await attempt('The answer could not be sent', () => backend.answerPrompt(prompt.id, accepted)))) setSent(false);
  };
  const button = (accepted: boolean) => {
    const isSuggested = accepted === prompt.defaultYes;
    return (
      <button
        key={String(accepted)}
        ref={isSuggested ? suggested : undefined}
        type="button"
        className={`btn ${isSuggested ? 'btn--primary' : ''}`}
        disabled={sent}
        onClick={() => void answer(accepted)}
      >
        {accepted ? 'Yes' : 'No'}
      </button>
    );
  };
  return (
    <div role="alertdialog" aria-label="Setup has a question">
      <Bar tone="info" title="Setup has a question" actions={[button(true), button(false)]}>
        {prompt.text}
      </Bar>
    </div>
  );
}

function Finished() {
  const { run, runConfig, config, backend, startup, startRun, restartAsAdmin, attempt, go, logs, restart: pending, otherUser } = useApp();
  const { catalog, catalogs } = useCatalog();
  const situation = { restart: pending?.restarted === false, isAdmin: startup.isAdmin, otherUser };
  const result = outcome(run, situation)!;
  const next = nextStep(run, situation);
  const failed = run.items.filter((i) => i.status === 'failed');
  const failedSteps = run.steps.filter((s) => s.status === 'failed' && s.message);
  const retry = run.dryRun ? [] : unfinished(run);
  const admin = run.items.filter((i) => i.status === 'needs-admin');
  const skipped = skipReasons(run);
  const base = runConfig ?? config;
  const mode = run.mode === 'update' ? 'update' : 'install';
  const names = (list: RunItem[]) => list.map((i) => nameOf(catalog, i)).join(', ');
  // Without a restart, all of Linux waits for the same reason.
  const group = (list: RunItem[]) =>
    list.length > 4 && list.every((i) => i.side === 'wsl') ? `${list.length} items in Linux` : shortList(list.map((i) => nameOf(catalog, i)), 8);
  const open = (file: 'log' | 'report' | 'backups') => void attempt('The file could not be opened', () => backend.openRunFile(file));
  const counts = Object.entries(STATUS)
    .map(([status, [, , label]]) => ({ label, n: run.items.filter((i) => i.status === status).length }))
    .filter(({ n }) => n > 0);
  // Without a plan, the last error is the reason that nothing ran.
  const reason = run.planned || run.result?.cancelled ? undefined : logs.filter({ problems: true }).findLast((l) => l.level === 'error')?.text;

  // Only the next step gets the accent colour.
  const look = (step: NextStep) => `btn ${next === step ? 'btn--primary' : ''}`;
  const retryButton = (
    <button
      type="button"
      className={look('retry')}
      onClick={() => void startRun(exactSetup(catalogs[base.toolsIn], base, retry.map((i) => i.id)), { mode, dryRun: false, unattended: false })}
    >
      {failed.length === retry.length ? `Retry ${plural(retry.length, 'failed item')}` : `Run the remaining ${plural(retry.length, 'item')}`}
    </button>
  );
  const retryInBar = retry.length > 0 && next !== 'retry' && (failed.length > 0 || failedSteps.length > 0);

  return (
    <section className="stack">
      <div className="row row--between row--wrap" style={{ alignItems: 'flex-start' }}>
        <div className="row grow" style={{ alignItems: 'flex-start', gap: 12, minWidth: 320 }}>
          <span style={{ paddingTop: 6 }}>
            <ToneIcon tone={result.tone} size={24} />
          </span>
          <div role="status">
            <h1>{result.title}</h1>
            <p className="muted">{result.detail}</p>
          </div>
        </div>
        {next === 'install' && (
          <button type="button" className={look('install')} onClick={() => void startRun(base, { mode, dryRun: false, unattended: false })}>
            Install now
          </button>
        )}
        {next === 'retry' && retryButton}
        {next === 'review' && (
          <button type="button" className={look('review')} onClick={() => go('setup', 'review')}>
            Back to review
          </button>
        )}
        {next === 'sign-in' && (
          <button type="button" className={look('sign-in')} onClick={() => go('next')}>
            Next: sign in to your tools
          </button>
        )}
      </div>

      {next === 'restart' && (
        <Bar tone="warning" title="What to do now">
          <ol>
            <li>Save your work and restart Windows.</li>
            <li>Open this app again and choose Continue setup. Your choices are saved, and what is already in place is left alone.</li>
          </ol>
        </Bar>
      )}
      {next === 'own-account' && (
        <Bar tone="warning" title="What to do now">
          Close this app and open it normally, without administrator rights. Then run setup again for the items of your own account.
        </Bar>
      )}
      {admin.length > 0 && (
        <Bar
          tone="warning"
          title={`${plural(admin.length, 'item needs', 'items need')} administrator rights`}
          actions={
            !startup.isAdmin && (
              <button type="button" className={look('admin')} onClick={() => void restartAsAdmin()}>
                Restart as administrator
              </button>
            )
          }
        >
          <p>{names(admin)}.</p>
          {next === 'admin' && <p>Restart the app as administrator, then run setup again. {retry.length > 0 && 'It also tries again what failed. '}Your choices are kept.</p>}
        </Bar>
      )}
      {reason && (
        <Bar tone="danger" title="Why nothing ran">
          {reason.replace(/^\s*\[ERROR\]\s*/, '')}
        </Bar>
      )}
      {(failed.length > 0 || failedSteps.length > 0) && (
        <Bar tone="danger" title={failed.length > 0 ? `${plural(failed.length, 'item')} failed` : 'A part of setup failed'} actions={retryInBar && retryButton}>
          <ul>
            {failed.map((i) => (
              <li key={itemKey(i)}>
                <strong>{nameOf(catalog, i)}</strong>: {i.message ?? 'No reason was given. See the log.'}
              </li>
            ))}
            {failedSteps.map((s) => (
              <li key={s.id}>
                <strong>{stepName(catalog, s)}</strong>: {s.message}
              </li>
            ))}
          </ul>
        </Bar>
      )}
      {skipped.length > 0 && (
        <Bar tone="info" title={`${plural(skipped.reduce((n, s) => n + s.items.length, 0), 'item was', 'items were')} skipped`}>
          <ul>
            {skipped.map(({ reason: why, items }) => (
              <li key={why}>
                <strong>{group(items)}</strong>: {why}
              </li>
            ))}
          </ul>
        </Bar>
      )}

      {!run.dryRun && <LinuxPassword />}

      {counts.length > 0 && (
        <div className="row row--wrap row--between">
          <ul className="row row--wrap" style={{ gap: 20 }}>
            {counts.map(({ label, n }) => (
              <li key={label}>
                <strong>{n}</strong> <span className="muted">{label.toLowerCase()}</span>
              </li>
            ))}
          </ul>
          <div className="row">
            {run.summary?.logPath && (
              <button type="button" className="btn btn--small" onClick={() => open('log')}>
                Open log
              </button>
            )}
            {run.summary?.reportPath && (
              <button type="button" className="btn btn--small" onClick={() => open('report')}>
                Open report
              </button>
            )}
            {run.summary?.backupDir && (
              <button type="button" className="btn btn--small" onClick={() => open('backups')}>
                <FolderOpen size={14} aria-hidden />
                Backups
              </button>
            )}
          </div>
        </div>
      )}
    </section>
  );
}

/** Every planned item next to the log. Choosing an item shows only its lines. */
function Details() {
  const { run } = useApp();
  const { catalog } = useCatalog();
  const [chosen, setChosen] = useState<{ run: number; id: string } | null>(null);
  const item = chosen?.run === run.startedAt ? chosen.id : null;
  const running = run.items.find((i) => i.status === 'running');
  const current = running && itemKey(running);
  const chosenItem = run.items.find((i) => itemKey(i) === item);
  const list = useRef<HTMLDivElement>(null);
  const hovered = useRef(false);

  // Keep the current item in view, unless the user is looking around.
  useEffect(() => {
    const container = list.current;
    if (!container || !current || hovered.current || container.contains(document.activeElement)) return;
    const row = container.querySelector<HTMLElement>(`[data-item="${current}"]`);
    if (row) {
      container.scrollTop = row.offsetTop - container.clientHeight / 2;
    }
  }, [current]);

  return (
    <div className="run">
      <div className="card card--flush run__panel">
        <div
          ref={list}
          className="run__items"
          onPointerEnter={() => (hovered.current = true)}
          onPointerLeave={() => (hovered.current = false)}
        >
          {run.steps.length === 0 && <p style={{ padding: 12 }}>{run.phase === 'running' ? 'Making a plan' : 'Nothing was planned.'}</p>}
          {run.steps.map((step) => (
            <section key={step.id} aria-label={stepName(catalog, step)}>
              <h3 className="run__step">{stepName(catalog, step)}</h3>
              {run.items
                .filter((i) => stepOf(i) === step.id)
                .map((i) => {
                  const [Icon, tone, label] = STATUS[i.status];
                  const key = itemKey(i);
                  return (
                    <button
                      key={key}
                      type="button"
                      data-item={key}
                      className="run__item"
                      aria-pressed={item === key}
                      title={i.message ?? undefined}
                      onClick={() => setChosen(item === key ? null : { run: run.startedAt, id: key })}
                    >
                      <Icon size={16} className={`icon icon--${tone} ${i.status === 'running' ? 'spin' : ''}`} aria-hidden />
                      <span className="grow">{itemName(catalog, i.id)}</span>
                      <span className="small muted">{i.status === 'waiting' ? '' : label}</span>
                    </button>
                  );
                })}
            </section>
          ))}
        </div>
      </div>
      <LogPanel item={item} name={chosenItem ? nameOf(catalog, chosenItem) : null} onClearItem={() => setChosen(null)} />
    </div>
  );
}

function Elapsed({ since }: { since: number }) {
  const [now, setNow] = useState(() => Date.now());
  useEffect(() => {
    const timer = setInterval(() => setNow(Date.now()), 1000);
    return () => clearInterval(timer);
  }, []);
  const seconds = Math.max(0, Math.floor((now - since) / 1000));
  return <>{`${Math.floor(seconds / 60)}:${String(seconds % 60).padStart(2, '0')}`}</>;
}
