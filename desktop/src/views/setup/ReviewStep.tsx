import { FileUp, LoaderCircle, ShieldCheck } from 'lucide-react';
import { useApp, useCatalog } from '../../app-state';
import { Bar, Command, plural, shortList, Switch } from '../../components/ui';
import { linuxProblem, sideState } from '../../core/audit';
import type { CatalogItem, ToolsIn } from '../../core/catalog';
import { buildCommand } from '../../core/command';
import { normalise, validateOptions } from '../../core/config';
import { distroChoice } from '../../core/distro';
import { itemKey } from '../../core/run';
import { neededBy } from '../../core/selection';

export interface ReviewProps {
  unattended: boolean;
  onUnattended: (on: boolean) => void;
}

interface Entry {
  item: CatalogItem;
  side: ToolsIn;
}

const needsAdmin = ({ item, side }: Entry) => side === 'windows' && item.requiresAdmin === true;
const kind = (list: Entry[], of: CatalogItem['kind']) => list.filter((e) => e.item.kind === of);

export function ReviewStep({ unattended, onUnattended }: ReviewProps) {
  const { audit, auditing, backend, config, attempt, notify, go, startup, restartAsAdmin, run, restart, otherUser } = useApp();
  const { catalog, selection } = useCatalog();

  // An item on both sides is listed on each.
  const entries: Entry[] = selection.items.flatMap((id) => catalog.item.get(id)!.sides.map((side) => ({ item: catalog.item.get(id)!, side })));
  const present = entries.filter(({ item, side }) => sideState(audit, item.id, side) === 'installed');
  const missing = entries.filter((e) => !present.includes(e));
  // Elevated with another account, the engine leaves everything that belongs to the user, and so all of Linux.
  const pending = missing.filter((e) => !otherUser || needsAdmin(e));
  const later = missing.filter((e) => !pending.includes(e));
  const inWindows = pending.filter((e) => e.side === 'windows');
  const inLinux = pending.filter((e) => e.side === 'wsl');
  const admin = pending.filter(needsAdmin).map((e) => e.item);
  const added = selection.added.map((id) => catalog.item.get(id)!).filter((i) => missing.some((e) => e.item === i));
  const linux = config.toolsIn === 'wsl';
  const distro = distroChoice(audit, config, selection);
  const blocked = selection.inLinux.length > 0 ? linuxProblem(audit) : null;

  const problems = [...Object.values(validateOptions(config)), distro.problem].filter((p) => p !== null);
  const running = run.phase === 'running';
  const checking = auditing && missing.some((e) => sideState(audit, e.item.id, e.side) === 'unknown');

  const exportSetup = () =>
    attempt('The setup could not be exported', async () => {
      const path = await backend.exportSetup(normalise(config));
      if (path) notify('success', 'Setup exported', path);
    });

  return (
    <div className="stack stack--loose">
      <div className="stack">
        {entries.length === 0 && (
          <Bar tone="warning" title="Nothing is selected" actions={<button type="button" className="btn" onClick={() => go('setup', 'tools')}>Choose tools</button>} />
        )}
        {problems.length > 0 && (
          <Bar tone="danger" title="An option needs your attention" actions={<button type="button" className="btn" onClick={() => go('setup', 'options')}>Go to options</button>}>
            {problems[0]}
          </Bar>
        )}
        {blocked && (
          <Bar tone="warning" title="Linux cannot run on this PC yet">
            {blocked}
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
                  <strong>{i.name}</strong>, needed by {shortList(neededBy(catalog, selection, i.id))}. {i.description}
                </li>
              ))}
            </ul>
          </Bar>
        )}
        {!restart && pending.some((e) => e.item.id === 'wsl') && (
          <Bar tone="info" title="Turning on WSL usually needs a restart">
            If it does, restart Windows and run setup again to add {linux ? 'Linux and the tools in it' : 'the Linux distribution'}. Your choices are saved.
          </Bar>
        )}
      </div>

      <div className="stack">
        {checking && (
          <p className="row muted" role="status">
            <LoaderCircle size={16} className="icon spin" aria-hidden />
            Checking what is already in place. These lists can still change.
          </p>
        )}
        <ItemList title={linux ? 'Install in Windows' : 'Install'} entries={kind(inWindows, 'tool')} />
        <ItemList title={linux ? 'Set up in Windows' : 'Set up'} entries={kind(inWindows, 'setting')} />
        <ItemList title={`Install in ${distro.target?.name ?? 'Linux'}`} entries={kind(inLinux, 'tool')} />
        <ItemList title={`Set up in ${distro.target?.name ?? 'Linux'}`} entries={kind(inLinux, 'setting')} />
        <ItemList title="Not in this run" note="These belong to your own account. Open the app normally to set them up." entries={later.filter((e, i) => later.findIndex((other) => other.item === e.item) === i)} />
        <ItemList title={linux ? 'Already in Windows' : 'Already in place'} note="Setup leaves these as they are." entries={present.filter((e) => e.side === 'windows')} />
        <ItemList title={`Already in ${distro.target?.name ?? 'Linux'}`} note="Setup leaves these as they are." entries={present.filter((e) => e.side === 'wsl')} />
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

function ItemList({ title, note, entries }: { title: string; note?: string; entries: Entry[] }) {
  if (entries.length === 0) return null;
  return (
    <section className="card stack stack--tight">
      <h3>
        {title} ({entries.length})
      </h3>
      {note && <p className="muted">{note}</p>}
      <ul className="review-items">
        {entries.map((e) => (
          <li key={itemKey({ id: e.item.id, side: e.side })}>
            {e.item.name}
            {needsAdmin(e) && note === undefined && <ShieldCheck size={14} className="icon icon--muted" role="img" aria-label="Needs administrator" style={{ marginLeft: 6, verticalAlign: -2 }} />}
          </li>
        ))}
      </ul>
    </section>
  );
}
