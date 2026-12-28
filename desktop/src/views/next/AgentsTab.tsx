import { useApp, useCatalog } from '../../app-state';
import { Bar } from '../../components/ui';
import { setItem } from '../../core/selection';
import type { AgentsOverview } from '../../services/backend';
import { useEditedFile, useLoad } from './useLoad';

export function AgentsTab() {
  const { backend, setConfig, go } = useApp();
  const { catalog } = useCatalog();
  const { data, setData, error, reload } = useLoad(backend.agents);
  const found = data?.agents.filter((a) => a.found) ?? [];
  const canLink = catalog.item.has('agents-wiring');

  return (
    <div className="stack stack--loose">
      <section className="stack">
        <div>
          <h2>Shared instructions</h2>
          <p className="muted">
            Write how you want AI coding agents to work once, in <code>{data?.file.path ?? 'AGENTS.md'}</code>. Do not put secrets in it.
          </p>
        </div>
        {(error || data?.file.error) && (
          <Bar tone="danger" title="AGENTS.md cannot be read" actions={<button type="button" className="btn" onClick={() => void reload()}>Try again</button>}>
            {error ?? data?.file.error} It will not be changed. Save it as UTF-8 in a text editor, then try again.
          </Bar>
        )}
        {data && !data.file.error && <Editor data={data} onSaved={setData} onReload={() => void reload()} />}
      </section>
      {data && (
        <section className="stack stack--tight">
          <h2>Agents on this PC</h2>
          {found.length === 0 ? (
            <p className="muted">No supported agent was found on this PC.</p>
          ) : (
            <ul className="card card--flush list">
              {found.map((agent) => (
                <li key={agent.name} className="list__row">
                  <div className="grow">
                    <h3>{agent.name}</h3>
                    <p className="muted selectable">{agent.path}</p>
                  </div>
                  <span className={`tag ${agent.linked ? 'tag--success' : ''}`}>{agent.linked ? 'Uses AGENTS.md' : 'Does not use AGENTS.md'}</span>
                </li>
              ))}
            </ul>
          )}
          {canLink && found.some((a) => !a.linked) && (
            <div className="row row--wrap">
              <button
                type="button"
                className="btn"
                onClick={() => {
                  setConfig((c) => setItem(catalog, c, 'agents-wiring', true));
                  go('setup', 'review');
                }}
              >
                Add this to my setup
              </button>
              <span className="muted">Setup then points every agent at AGENTS.md and keeps its own instructions.</span>
            </div>
          )}
        </section>
      )}
    </div>
  );
}

function Editor({ data, onSaved, onReload }: { data: AgentsOverview; onSaved: (data: AgentsOverview) => void; onReload: () => void }) {
  const { backend, attempt, notify } = useApp();
  const { file } = data;
  const { text, base, changed, outdated, setText, reset } = useEditedFile(file);
  const save = () =>
    attempt('AGENTS.md was not saved', async () => {
      const saved = await backend.saveAgentsFile(text, base);
      reset(saved.file.content);
      onSaved(saved);
      notify('success', 'AGENTS.md saved');
    });
  return (
    <div className="stack stack--tight">
      {outdated && (
        <Bar tone="warning" title="The file has changed since you started editing">
          Discard your changes to see the new version, then make them again.
        </Bar>
      )}
      <textarea
        className="input input--mono"
        aria-label="AGENTS.md"
        rows={14}
        spellCheck={false}
        placeholder="For example: always run the tests before you say you are done."
        value={text}
        onChange={(e) => setText(e.target.value)}
      />
      <div className="row">
        <button type="button" className="btn btn--primary" disabled={!changed || outdated} onClick={() => void save()}>
          Save
        </button>
        <button type="button" className="btn" onClick={() => (changed ? reset(file.content) : onReload())}>
          {changed ? 'Discard changes' : 'Reload'}
        </button>
        <span className="small muted">{file.exists ? 'The current file is backed up first.' : 'The file does not exist yet.'}</span>
      </div>
    </div>
  );
}
