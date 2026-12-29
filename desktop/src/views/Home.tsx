import { CheckCircle2, CircleAlert, CircleHelp, Info, RefreshCw } from 'lucide-react';
import { useState } from 'react';
import { useApp, useCatalog } from '../app-state';
import { Bar, Confirm, plural } from '../components/ui';
import { healthChecks, itemState, type Check } from '../core/audit';
import { exactSetup } from '../core/selection';

const CHECK_ICONS = {
  ok: [CheckCircle2, 'success', 'Good'],
  attention: [CircleAlert, 'warning', 'Needs attention'],
  info: [Info, 'muted', 'Information'],
  unknown: [CircleHelp, 'muted', 'Unknown'],
} as const;

function CheckIcon({ state }: { state: Check['state'] }) {
  const [Icon, tone, label] = CHECK_ICONS[state];
  return <Icon size={16} className={`icon icon--${tone}`} role="img" aria-label={label} style={{ marginTop: 2 }} />;
}

export function Home() {
  const { audit, auditing, auditError, refreshAudit, go, run, startRun, restart, config } = useApp();
  const { catalog } = useCatalog();
  const [confirmUpdate, setConfirmUpdate] = useState(false);

  const tools = catalog.items.filter((i) => i.kind === 'tool');
  const byState = (state: string) => tools.filter((i) => itemState(audit, i) === state);
  const installed = byState('installed');
  const unknown = byState('unknown');
  const running = run.phase === 'running';

  return (
    <div className="page__scroll">
      <div className="page__inner stack stack--loose">
        <section className="card hero">
          <div className="grow stack stack--tight">
            {restart && !running ? (
              <>
                <h1>{restart.restarted ? 'Finish setting up' : 'Restart Windows to finish'}</h1>
                <p className="muted">
                  {restart.restarted
                    ? 'Windows has restarted. Run setup again to do what was left. Your choices are saved, and items that are already in place are left alone.'
                    : 'Setup needs a restart before it can go on. Save your work, restart Windows, then open this app again. Your choices are saved.'}
                </p>
              </>
            ) : (
              <>
                <h1>Set up this PC</h1>
                <p className="muted">
                  Choose what you work on and adjust the tools. You see the full list before anything is installed, and can preview the run.
                </p>
              </>
            )}
          </div>
          {running ? (
            <button type="button" className="btn btn--primary" onClick={() => go('run')}>
              Show progress
            </button>
          ) : restart ? (
            <button type="button" className={`btn ${restart.restarted ? 'btn--primary' : ''}`} onClick={() => go('setup', 'review')}>
              {restart.restarted ? 'Continue setup' : 'Review setup'}
            </button>
          ) : (
            <button type="button" className="btn btn--primary" onClick={() => go('setup', 'role')}>
              Get started
            </button>
          )}
        </section>

        {auditError && (
          <Bar
            tone="danger"
            title="This PC could not be checked"
            actions={
              <button type="button" className="btn" onClick={refreshAudit} disabled={auditing}>
                Try again
              </button>
            }
          >
            <p style={{ whiteSpace: 'pre-line' }}>{auditError}</p>
            <p>You can still run setup. It checks each item again before it installs anything.</p>
          </Bar>
        )}

        <div className="columns">
          <section className="stack stack--tight" aria-labelledby="health">
            <div className="row row--between">
              <h2 id="health">This PC</h2>
              <button type="button" className="btn btn--quiet" onClick={refreshAudit} disabled={auditing || running}>
                <RefreshCw size={14} aria-hidden className={auditing ? 'spin' : ''} />
                {auditing ? 'Checking' : 'Check again'}
              </button>
            </div>
            {audit ? (
              <ul className="card card--flush list">
                {healthChecks(audit).map((check) => (
                  <li key={check.id} className="list__row">
                    <CheckIcon state={check.state} />
                    <div className="grow">
                      <div className="row row--between row--wrap">
                        <span>{check.label}</span>
                        <span className="muted selectable">{check.value}</span>
                      </div>
                      {check.hint && <p className="small muted">{check.hint}</p>}
                    </div>
                  </li>
                ))}
              </ul>
            ) : (
              <p className="card muted">{auditing ? 'Checking this PC. This can take a minute.' : 'No information yet.'}</p>
            )}
          </section>

          <section className="stack stack--tight" aria-labelledby="tools">
            <div className="row row--between" style={{ minHeight: 32 }}>
              <h2 id="tools">Tools</h2>
            </div>
            {audit ? (
              <>
                <div className="card stack stack--tight">
                  <p>
                    <strong>{plural(installed.length, 'tool')} installed</strong>
                    <span className="muted">
                      {' '}
                      of {tools.length} that setup knows{config.toolsIn === 'wsl' && ' with tools in Linux'}
                      {unknown.length > 0 && `, ${unknown.length} could not be checked`}
                    </span>
                  </p>
                  <div>
                    <button type="button" className="btn" disabled={installed.length === 0 || running} onClick={() => setConfirmUpdate(true)}>
                      Update installed tools
                    </button>
                  </div>
                </div>
                <div className="card card--flush list">
                  {catalog.components.map((component) => {
                    const own = tools.filter((i) => i.component === component.id);
                    if (own.length === 0) return null;
                    const have = own.filter((i) => itemState(audit, i) === 'installed');
                    return (
                      <details key={component.id}>
                        <summary className="list__row">
                          <span className="grow">{component.name}</span>
                          <span className="muted">
                            {have.length} of {own.length}
                          </span>
                        </summary>
                        <ul style={{ padding: '0 16px 12px' }}>
                          {own.map((item) => {
                            const state = itemState(audit, item);
                            return (
                              <li key={item.id} className="row row--between">
                                <span className={state === 'installed' ? '' : 'muted'}>{item.name}</span>
                                <span className={`tag ${state === 'installed' ? 'tag--success' : ''}`}>
                                  {{ installed: 'Installed', missing: 'Not installed', unknown: 'Unknown' }[state]}
                                </span>
                              </li>
                            );
                          })}
                        </ul>
                      </details>
                    );
                  })}
                </div>
              </>
            ) : (
              <p className="card muted">{auditing ? 'Looking for installed tools.' : 'No information yet.'}</p>
            )}
          </section>
        </div>
      </div>

      {confirmUpdate && (
        <Confirm
          title="Update installed tools?"
          action="Update"
          onClose={() => setConfirmUpdate(false)}
          onConfirm={() =>
            void startRun(exactSetup(catalog, config, installed.map((i) => i.id)), { mode: 'update', dryRun: false, unattended: false })
          }
        >
          <p>
            Setup looks for newer versions of the {plural(installed.length, 'tool')} it found and installs them. Close your editors and
            terminals first.
          </p>
        </Confirm>
      )}
    </div>
  );
}
