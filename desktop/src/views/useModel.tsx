import { LoaderCircle } from 'lucide-react';
import { useCallback, useEffect, useRef, useState } from 'react';
import { errorText, useApp } from '../app-state';
import { Bar } from '../components/ui';
import type { Ask } from '../core/assistant/model';

/** The task returns what to do with its result, which does not happen when it was cancelled. */
type Task = (ask: Ask, request: number) => Promise<() => void | Promise<void>>;

export interface Model {
  busy: boolean;
  error: string | null;
  run: (task: Task) => Promise<void>;
  cancel: () => void;
  clear: () => void;
}

/** Rust keeps the highest number that was cancelled, also when the page is reloaded, so they follow the clock. */
let lastRequest = 0;
const nextRequest = () => (lastRequest = Math.max(lastRequest + 1, Date.now()));

/** One request at a time to the user's model. Leaving the page cancels it. */
export function useModel(testing = false): Model {
  const { backend } = useApp();
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const current = useRef(0);
  const pending = useRef(false);

  const stop = useCallback(() => {
    if (pending.current) void backend.assistantCancel(current.current).catch(() => {});
    current.current = nextRequest();
    pending.current = false;
  }, [backend]);
  useEffect(() => stop, [stop]);

  const run = async (task: Task) => {
    stop();
    const id = current.current;
    pending.current = true;
    setBusy(true);
    setError(null);
    try {
      const finish = await task((question) => {
        // The second request of a cancelled task must not start.
        if (id !== current.current) return Promise.reject(new Error('Cancelled.'));
        return backend.assistantAsk(id, question, testing);
      }, id);
      if (id === current.current) await finish();
    } catch (e) {
      if (id === current.current) {
        setError(errorText(e));
        // A connection that failed its test, and its key, must not stay in memory.
        if (testing) void backend.assistantCancel(id).catch(() => {});
      }
    } finally {
      if (id === current.current) {
        pending.current = false;
        setBusy(false);
      }
    }
  };
  const cancel = () => {
    stop();
    setBusy(false);
  };
  return { busy, error, run, cancel, clear: () => setError(null) };
}

/** Says that the model is working, or why it could not help. */
export function ModelState({ model, onWords }: { model: Model; onWords: () => void }) {
  const { connection, go } = useApp();
  if (model.busy) return <Waiting text={`Waiting for ${connection?.model ?? 'the model'}`} onCancel={model.cancel} />;
  if (model.error === null) return null;
  return (
    <Bar
      tone="danger"
      title="The AI model could not help"
      actions={
        <>
          <button type="button" className="btn" onClick={onWords}>
            Match words instead
          </button>
          <button type="button" className="btn" onClick={() => go('settings')}>
            Check the connection
          </button>
        </>
      }
    >
      {model.error}
    </Bar>
  );
}

export function Waiting({ text, onCancel }: { text: string; onCancel: () => void }) {
  const [seconds, setSeconds] = useState(0);
  useEffect(() => {
    const timer = setInterval(() => setSeconds((s) => s + 1), 1000);
    return () => clearInterval(timer);
  }, []);
  return (
    <div className="row row--wrap">
      <LoaderCircle size={16} className="icon spin" aria-hidden />
      <span>
        <span role="status">{text}</span>
        <span aria-hidden>{seconds > 1 && `, ${seconds} seconds`}</span>
      </span>
      <button type="button" className="btn btn--small" onClick={onCancel}>
        Cancel
      </button>
    </div>
  );
}
