import { FileUp, ShieldCheck } from 'lucide-react';
import { useApp, useCatalog } from '../../app-state';
import { Bar, Command, plural, Switch } from '../../components/ui';
import { itemState } from '../../core/audit';
import type { CatalogItem } from '../../core/catalog';
import { buildCommand } from '../../core/command';
import { normalise, validateOptions } from '../../core/config';
import { distroChoice } from '../../core/distro';
import { neededBy } from '../../core/selection';

export interface ReviewProps {
  unattended: boolean;
  onUnattended: (on: boolean) => void;
}

export function ReviewStep({ unattended, onUnattended }: ReviewProps) {
  const { audit, backend, config, attempt, notify, go, startup, restartAsAdmin, run, restart, otherUser } = useApp();
  const { catalog, selection } = useCatalog();

  const items = selection.items.map((id) => catalog.item.get(id)!);
  const present = items.filter((i) => itemState(audit, i.id) === 'installed');
  const missing = items.filter((i) => !present.includes(i));
  // Elevated with another account, the engine leaves everything that belongs to the user.
  const pending = missing.filter((i) => !otherUser || i.requiresAdmin);
  const later = missing.filter((i) => !pending.includes(i));
  const tools = pending.filter((i) => i.kind === 'tool');
  const settings = pending.filter((i) => i.kind === 'setting');
  const admin = pending.filter((i) => i.requiresAdmin);
  const added = selection.added.map((id) => catalog.item.get(id)!).filter((i) => !present.includes(i));

  const problems = [...Object.values(validateOptions(config)), distroChoice(audit, config, selection).problem].filter((p) => p !== null);
  const running = run.phase === 'running';

  const exportSetup = () =>
    attempt('The setup could not be exported', async () => {
      const path = await backend.exportSetup(normalise(config));
      if (path) notify('success', 'Setup exported', path);
    });

  return (
    <div className="stack stack--loose">
      <div className="stack">
        {items.length === 0 && (
          <Bar tone="warning" title="Nothing is selected" actions={<button type="button" className="btn" onClick={() => go('setup', 'tools')}>Choose tools</button>} />
        )}
        {problems.length > 0 && (
          <Bar tone="danger" title="An option needs your attention" actions={<button type="button" className="btn" onClick={() => go('setup', 'options')}>Go to options</button>}>
            {problems[0]}
          </Bar>
        )}
        {restart && !restart.restarted && (
          <Bar tone="warning" title="Restart Windows first">
            The last run needs a restart to finish. Your choices are saved.
          </Bar>
        )}
        {admin.length > 0 && !startup.isAdmin && (
          <Bar
            tone="warning"
            title={`${plural(admin.length, 'item needs', 'items need')} administrator rights`}
            actions={
              <button type="button" className="btn" disabled={running} onClick={() => void restartAsAdmin()}>
                <ShieldCheck size={16} aria-hidden />
                Restart as administrator
              </button>
            }
          >
            <p>{admin.map((i) => i.name).join(', ')}.</p>
            <p>Restart the app as administrator to include them. Your choices are kept. If you continue without, setup leaves them out and lists them at the end.</p>
          </Bar>
        )}
        {added.length > 0 && (
          <Bar tone="info" title={`${plural(added.length, 'item was', 'items were')} added because others need ${added.length === 1 ? 'it' : 'them'}`}>
            <ul>
              {added.map((i) => (
                <li key={i.id}>
                  <strong>{i.name}</strong>, needed by {neededBy(catalog, selection, i.id).join(', ')}. {i.description}
                </li>
              ))}
            </ul>
          </Bar>
        )}
        {!restart && pending.some((i) => i.id === 'wsl') && (
          <Bar tone="info" title="Turning on WSL usually needs a restart">
            If it does, restart Windows and run setup again to add the Linux distribution. Your choices are saved.
          </Bar>
        )}
      </div>

      <div className="stack">
        <ItemList title="Install" items={tools} />
        <ItemList title="Set up" items={settings} />
        <ItemList title="Not in this run" note="These belong to your own account. Open the app normally to set them up." items={later} />
        <ItemList title="Already in place" note="Setup leaves these as they are." items={present} />
      </div>

      <section className="stack stack--tight">
        <h2>Use this setup elsewhere</h2>
        <p className="muted">Run this command in PowerShell in the folder with the scripts, or share the setup as a file.</p>
        <Command text={buildCommand(normalise(config), { mode: 'install', dryRun: false, unattended })} />
        <div>
          <button type="button" className="btn" onClick={() => void exportSetup()} disabled={problems.length > 0}>
            <FileUp size={16} aria-hidden />
            Export setup
          </button>
        </div>
      </section>

      <Switch
        label="Run without questions"
        hint="Setup uses the suggested answer to every question."
        checked={unattended}
        onChange={onUnattended}
      />
    </div>
  );
}

function ItemList({ title, note, items }: { title: string; note?: string; items: CatalogItem[] }) {
  if (items.length === 0) return null;
  return (
    <section className="card stack stack--tight">
      <h3>
        {title} ({items.length})
      </h3>
      {note && <p className="muted">{note}</p>}
      <ul className="review-items">
        {items.map((i) => (
          <li key={i.id}>
            {i.name}
            {i.requiresAdmin && note === undefined && <ShieldCheck size={14} className="icon icon--muted" role="img" aria-label="Needs administrator" style={{ marginLeft: 6, verticalAlign: -2 }} />}
          </li>
        ))}
      </ul>
    </section>
  );
}
