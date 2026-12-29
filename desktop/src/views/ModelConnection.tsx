import { useId, useState } from 'react';
import { useApp } from '../app-state';
import { Bar, Confirm, Field } from '../components/ui';
import { testModel } from '../core/assistant/model';
import type { LocalServer } from '../services/backend';
import { useModel, Waiting } from './useModel';

/** Optional: any service with an OpenAI-compatible API. Without one, suggestions come from matching words. */
export function ModelConnection() {
  const { connection, setConnection, backend, attempt, otherUser, accountUnknown } = useApp();
  const [editing, setEditing] = useState(false);
  const [asking, setAsking] = useState(false);
  const title = useId();

  const forget = () =>
    attempt('The connection could not be removed', async () => {
      await backend.assistantForget();
      setConnection(null);
    });

  return (
    <section className="stack stack--tight" aria-labelledby={title}>
      <h2 id={title}>AI model (optional)</h2>
      <p>
        &quot;Describe your work&quot; can ask an AI model of your own for suggestions. Without one, it matches your words with the list of tools, and nothing leaves this PC.
      </p>
      {otherUser ? (
        <Bar tone="info" title="Not available here">
          The app runs with another account than yours. Open it normally to use your connection.
        </Bar>
      ) : accountUnknown ? (
        <p className="muted">Checking which account the app runs with.</p>
      ) : connection && !editing ? (
        <div className="card stack">
          <div>
            <h3>{connection.model}</h3>
            <p className="muted selectable">{connection.address}</p>
          </div>
          <p>
            {connection.hasKey ? 'Your key is in Windows Credential Manager.' : 'No key is saved.'}
            {connection.size === 'short' && ' This model reads little at once, so it gets a shorter list of tools.'}
          </p>
          <div className="row">
            <button type="button" className="btn" onClick={() => setEditing(true)}>
              Change
            </button>
            <button type="button" className="btn" onClick={() => setAsking(true)}>
              Remove
            </button>
          </div>
        </div>
      ) : (
        <ConnectionForm onClose={connection ? () => setEditing(false) : null} onSaved={() => setEditing(false)} />
      )}
      {asking && (
        <Confirm title="Remove the AI model?" action="Remove" onClose={() => setAsking(false)} onConfirm={() => void forget()}>
          <p>This deletes the address and the key from this PC. Suggestions then come from matching words again.</p>
        </Confirm>
      )}
    </section>
  );
}

function ConnectionForm({ onClose, onSaved }: { onClose: (() => void) | null; onSaved: () => void }) {
  const { connection, setConnection, backend, catalog, notify } = useApp();
  const [address, setAddress] = useState(connection?.address ?? '');
  const [key, setKey] = useState('');
  const [name, setName] = useState(connection?.model ?? '');
  const [models, setModels] = useState<string[]>([]);
  const [note, setNote] = useState('');
  const [servers, setServers] = useState<LocalServer[]>([]);
  const [task, setTask] = useState('');
  const model = useModel(true);
  const list = useId();
  const origin = (url: string) => (URL.canParse(url.trim()) ? new URL(url.trim()).origin : null);
  const keeps = connection?.hasKey === true && origin(address) === origin(connection.address);

  const changed = () => {
    model.clear();
    setNote('');
    setServers([]);
  };
  const offer = (names: string[], where: string) => {
    setModels(names);
    if (names.length === 1) setName(names[0]!);
    setNote(names.length > 0 ? `Found ${names.length === 1 ? '1 model' : `${names.length} models`} ${where}. Choose one under Model.` : `No models were found ${where}. Type the name.`);
  };
  const showModels = () => {
    changed();
    setTask('Asking for the models');
    void model.run(async (_, request) => {
      const names = await backend.assistantModels(request, address, key);
      return () => offer(names, 'at this address');
    });
  };
  const findLocal = () => {
    changed();
    setTask('Looking on this PC');
    void model.run(async (_, request) => {
      const found = await backend.assistantFindLocal(request);
      return () => {
        const ready = found.filter((s) => s.models.length > 0);
        if (ready.length > 1) {
          setServers(ready);
          setNote('More than one is running on this PC. Which one do you want to use?');
        } else if (found.length > 0) pick(ready[0] ?? found[0]!);
        else setNote('No Ollama or LM Studio is running on this PC.');
      };
    });
  };
  const pick = (server: LocalServer) => {
    setServers([]);
    setAddress(server.address);
    setKey('');
    setName('');
    offer(server.models, `in ${server.name}`);
  };
  const testAndSave = () => {
    if (!catalog) return;
    changed();
    setTask('Testing with a sample description');
    void model.run(async (ask, request) => {
      await backend.assistantPrepare(request, address, key, name);
      const size = await testModel(ask, catalog);
      return async () => {
        const saved = await backend.assistantSave(size);
        setConnection(saved);
        notify('success', `${saved.model} is connected`, 'Use it with "Describe your work" in Set up.');
        onSaved();
      };
    });
  };

  return (
    <form
      className="card stack"
      style={{ maxWidth: 640 }}
      onSubmit={(e) => {
        e.preventDefault();
        if (!model.busy) testAndSave();
      }}
    >
      <p>Any service with an OpenAI-compatible API works, such as OpenAI, LiteLLM, your company&apos;s gateway, or Ollama on this PC. WackOps does not include one, and the service may charge you.</p>
      <Field label="Address" hint="For example https://api.openai.com/v1, or http://localhost:11434/v1 for Ollama.">
        <input
          className="input"
          type="text"
          inputMode="url"
          spellCheck={false}
          autoComplete="off"
          required
          readOnly={model.busy}
          value={address}
          onChange={(e) => {
            setAddress(e.target.value);
            changed();
          }}
        />
      </Field>
      <Field label="Key" hint={keeps ? 'A key is saved. Leave this empty to keep it.' : 'Leave this empty if the service needs none.'}>
        <input
          className="input"
          type="password"
          spellCheck={false}
          autoComplete="off"
          readOnly={model.busy}
          value={key}
          onChange={(e) => {
            setKey(e.target.value);
            changed();
          }}
        />
      </Field>
      <Field label="Model" hint="The name that the service uses. On Azure this is the name of your deployment.">
        <input
          className="input"
          type="text"
          list={list}
          spellCheck={false}
          autoComplete="off"
          required
          readOnly={model.busy}
          value={name}
          onChange={(e) => {
            setName(e.target.value);
            changed();
          }}
        />
      </Field>
      <datalist id={list}>
        {models.map((m) => (
          <option key={m} value={m} />
        ))}
      </datalist>
      <div className="row row--wrap">
        <button type="button" className="btn" disabled={model.busy || address.trim() === ''} onClick={showModels}>
          Show the models
        </button>
        <button type="button" className="btn" disabled={model.busy} onClick={findLocal}>
          Look for one on this PC
        </button>
      </div>
      <p className="small muted">
        Your key is kept in Windows Credential Manager. Other programs that you run could read it there, so use a key with a spending limit. Testing sends one or two requests with a made-up description.
      </p>
      <p role="status" className={note ? undefined : 'visually-hidden'}>
        {note}
      </p>
      {servers.length > 0 && (
        <div className="row row--wrap">
          {servers.map((s) => (
            <button key={s.name} type="button" className="btn" onClick={() => pick(s)}>
              {s.name}
            </button>
          ))}
        </div>
      )}
      {model.busy && <Waiting text={task} onCancel={model.cancel} />}
      {model.error !== null && (
        <Bar tone="danger" title="This did not work">
          {model.error}
        </Bar>
      )}
      <div className="row">
        <button type="submit" className="btn btn--primary" disabled={model.busy || !catalog || address.trim() === '' || name.trim() === ''}>
          Test and save
        </button>
        {onClose && (
          <button type="button" className="btn" onClick={onClose}>
            Cancel
          </button>
        )}
      </div>
    </form>
  );
}
