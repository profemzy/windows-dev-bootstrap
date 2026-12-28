import { useCallback, useEffect, useRef, useState } from 'react';
import { errorText, useApp } from '../../app-state';
import type { UserFile } from '../../services/backend';

/** Loads something when the page opens, after every run that changed the PC, and on demand. */
export function useLoad<T>(load: () => Promise<T>) {
  const { run } = useApp();
  const [data, setData] = useState<T | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [loading, setLoading] = useState(true);
  const [loader] = useState(() => load);
  const newest = useRef(0);
  const reload = useCallback(async () => {
    const id = (newest.current += 1);
    setLoading(true);
    try {
      const next = await loader();
      if (id !== newest.current) return;
      setData(next);
      setError(null);
    } catch (e) {
      if (id === newest.current) setError(errorText(e));
    } finally {
      if (id === newest.current) setLoading(false);
    }
  }, [loader]);
  const finished = run.phase === 'finished' && !run.dryRun ? run.startedAt : null;
  useEffect(() => void reload(), [reload, finished]);
  return { data, setData, error, loading, reload };
}

/** Text the user edits, on top of a file that a run may change meanwhile. Unsaved edits are never replaced. */
export function useEditedFile(file: UserFile) {
  const [state, setState] = useState({ base: file.content, text: file.content });
  const changed = state.text !== state.base;
  if (!changed && state.base !== file.content) setState({ base: file.content, text: file.content });
  return {
    text: state.text,
    /** What the edits started from. Saving is refused if the file is no longer that. */
    base: state.base,
    changed,
    outdated: changed && state.base !== file.content,
    setText: (text: string) => setState((s) => ({ ...s, text })),
    reset: (content: string) => setState({ base: content, text: content }),
  };
}
