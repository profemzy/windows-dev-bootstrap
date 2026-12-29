import { useMemo, useState } from 'react';
import { useCatalog } from '../../app-state';
import { Bar, CopyButton, Field } from '../../components/ui';
import { buildPrompt, withChange, type Change } from '../../core/assistant/prompt';
import { readProposal, type Proposal } from '../../core/assistant/proposal';

interface Props {
  /** The user's description. */
  text: string;
  /** For a change to suggestions that are already on screen. */
  change?: Change;
  onRead: (proposal: Proposal, dropped: string[]) => void;
}

/** Copy a request into any chat assistant, and paste its answer. The app itself contacts nobody. */
export function ChatAssistant({ text, change, onRead }: Props) {
  const { catalog } = useCatalog();
  const [open, setOpen] = useState(false);
  const [reply, setReply] = useState('');
  const [problems, setProblems] = useState<string[]>([]);
  const ready = (change ? change.request : text).trim() !== '';
  const request = useMemo(() => (open && ready ? buildPrompt(text, catalog, { change }) : ''), [open, ready, text, catalog, change]);

  const read = () => {
    const result = readProposal(reply, change ? withChange(text, change.request) : text, catalog);
    if (result.ok) {
      setProblems([]);
      setReply('');
      onRead(result.proposal, result.dropped);
    } else setProblems(result.problems);
  };

  return (
    <details open={open} onToggle={(e) => setOpen(e.currentTarget.open)}>
      <summary>Use a chat assistant you already have</summary>
      {ready ? (
        <ol className="numbered">
          <li>
            <div className="stack stack--tight">
              <div className="row row--wrap">
                <CopyButton text={request} label="Copy the request" />
                <span className="muted">Contains your text{change && ', your current choices'} and the list of tools. No other details of this PC.</span>
              </div>
              <details>
                <summary className="small">Show what is copied</summary>
                <textarea className="input input--mono" style={{ marginTop: 8 }} rows={8} readOnly aria-label="The request" value={request} />
              </details>
            </div>
          </li>
          <li>Paste it into any assistant, and copy its whole answer.</li>
          <li>
            <div className="stack stack--tight">
              <Field label="Paste the answer here">
                <textarea className="input input--mono" rows={4} spellCheck={false} value={reply} onChange={(e) => setReply(e.target.value)} />
              </Field>
              {problems.length > 0 && (
                <Bar tone="danger" title="This answer cannot be used">
                  {problems.join(' ')}
                </Bar>
              )}
              <div>
                <button type="button" className="btn" disabled={reply.trim() === ''} onClick={read}>
                  Show the suggestions
                </button>
              </div>
            </div>
          </li>
        </ol>
      ) : (
        <p className="muted" style={{ marginTop: 8 }}>
          {change ? 'Write what to change first.' : 'Describe your work first.'}
        </p>
      )}
    </details>
  );
}
