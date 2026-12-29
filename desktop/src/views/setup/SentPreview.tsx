import { useMemo, useState } from 'react';
import { useApp, useCatalog } from '../../app-state';
import { buildPrompt, type Change } from '../../core/assistant/prompt';

/** What goes to the user's model. The text is long, so it is only built while it is open. */
export function SentPreview({ text, change }: { text: string; change?: Change }) {
  const { connection } = useApp();
  const { catalog } = useCatalog();
  const [open, setOpen] = useState(false);
  const size = connection?.size;
  const sent = useMemo(() => (open ? buildPrompt(text, catalog, { change, size }) : ''), [open, text, catalog, change, size]);
  return (
    <details open={open} onToggle={(e) => setOpen(e.currentTarget.open)}>
      <summary className="small">See what is sent</summary>
      <textarea className="input input--mono" style={{ marginTop: 8 }} rows={8} readOnly aria-label="What is sent" value={sent} />
    </details>
  );
}
