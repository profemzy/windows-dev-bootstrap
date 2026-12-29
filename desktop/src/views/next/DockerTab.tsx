import { RefreshCw } from 'lucide-react';
import { useState } from 'react';
import { useApp } from '../../app-state';
import { Bar, Confirm, Field } from '../../components/ui';
import { useLoad } from './useLoad';

export function DockerTab() {
  const { backend, attempt, go, config } = useApp();
  const { data: contexts, error, loading, reload } = useLoad(backend.dockerContexts);
  const [removing, setRemoving] = useState<string | null>(null);

  const change = async (failure: string, task: () => Promise<void>) => {
    const ok = await attempt(failure, task);
    await reload();
    return ok;
  };

  if (error) {
    return (
      <Bar tone="danger" title="Docker could not list its contexts" actions={<button type="button" className="btn" onClick={() => void reload()}>Try again</button>}>
        {error}
      </Bar>
    );
  }
  if (loading && !contexts) return <p className="muted">Asking Docker.</p>;
  if (!contexts) {
    return (
      <Bar
        tone="info"
        title={config.toolsIn === 'wsl' ? 'There is no Docker command in Windows' : 'Docker is not installed'}
        actions={
          <>
            <button type="button" className="btn" onClick={() => go('setup', 'tools')}>
              Choose tools
            </button>
            <button type="button" className="btn" onClick={() => void reload()}>
              Check again
            </button>
          </>
        }
      >
        {config.toolsIn === 'wsl'
          ? 'This page is about Docker in Windows. Docker Engine in Linux does not need it: open Linux and use the docker command there.'
          : 'Add a container engine or the Docker command under Containers & WSL.'}
      </Bar>
    );
  }
  return (
    <div className="stack stack--loose">
      <section className="stack stack--tight">
        <div className="row row--between">
          <p className="muted">A context decides which engine the docker command uses: this PC, or a server you reach over SSH.</p>
          <button type="button" className="btn btn--quiet" disabled={loading} onClick={() => void reload()}>
            <RefreshCw size={14} aria-hidden className={loading ? 'spin' : ''} />
            Refresh
          </button>
        </div>
        <ul className="card card--flush list">
          {contexts.map((context) => (
            <li key={context.name} className="list__row" style={{ alignItems: 'center' }}>
              <div className="grow">
                <div className="row">
                  <h3>{context.name}</h3>
                  {context.current && <span className="tag tag--success">In use</span>}
                </div>
                <p className="muted selectable" style={{ overflowWrap: 'anywhere' }}>
                  {[context.description, context.endpoint].filter(Boolean).join(', ')}
                </p>
              </div>
              {!context.current && (
                <button
                  type="button"
                  className="btn"
                  aria-label={`Use ${context.name}`}
                  onClick={() => void change('The context could not be changed', () => backend.useDockerContext(context.name))}
                >
                  Use
                </button>
              )}
              {context.name !== 'default' && !context.current && (
                <button type="button" className="btn" aria-label={`Remove ${context.name}`} onClick={() => setRemoving(context.name)}>
                  Remove
                </button>
              )}
            </li>
          ))}
        </ul>
      </section>
      <AddContext onAdd={(add) => change('The server could not be added', add)} />
      {removing && (
        <Confirm
          title={`Remove ${removing}?`}
          action="Remove"
          onClose={() => setRemoving(null)}
          onConfirm={() => void change('The context could not be removed', () => backend.removeDockerContext(removing))}
        >
          <p>This removes the entry on this PC. Nothing changes on the server.</p>
        </Confirm>
      )}
    </div>
  );
}

function AddContext({ onAdd }: { onAdd: (add: () => Promise<void>) => Promise<boolean> }) {
  const { backend } = useApp();
  const [name, setName] = useState('');
  const [host, setHost] = useState('');
  const [description, setDescription] = useState('');
  const [activate, setActivate] = useState(true);
  const nameOk = /^[A-Za-z0-9][A-Za-z0-9._+-]{0,63}$/.test(name);
  const hostOk = /^(?:ssh:\/\/)?(?:[^\s@/]+@)?[^\s@/]+$/.test(host.trim());

  return (
    <form
      className="card stack"
      onSubmit={async (e) => {
        e.preventDefault();
        if (await onAdd(() => backend.createDockerContext(name, host, description, activate))) {
          setName('');
          setHost('');
          setDescription('');
        }
      }}
    >
      <h2>Add a server</h2>
      <div className="form">
        <Field label="Name" error={name && !nameOk ? 'Use letters, digits, dots and dashes, without spaces.' : undefined}>
          <input className="input" value={name} spellCheck={false} onChange={(e) => setName(e.target.value)} />
        </Field>
        <Field
          label="Address"
          hint="The server needs Docker, and your SSH key must work there."
          error={host && !hostOk ? 'Enter it as user@host or user@host:port.' : undefined}
        >
          <input className="input" value={host} spellCheck={false} placeholder="user@host" onChange={(e) => setHost(e.target.value)} />
        </Field>
        <Field label="Description" hint="Optional.">
          <input className="input" value={description} onChange={(e) => setDescription(e.target.value)} />
        </Field>
      </div>
      <label className="row">
        <input type="checkbox" checked={activate} onChange={(e) => setActivate(e.target.checked)} />
        Use it right away
      </label>
      <div>
        <button type="submit" className="btn btn--primary" disabled={!nameOk || !hostOk}>
          Add server
        </button>
      </div>
    </form>
  );
}
