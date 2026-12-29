import { useState } from 'react';
import { useApp, useCatalog } from '../../app-state';
import { Bar } from '../../components/ui';
import { suggestWithModel } from '../../core/assistant/model';
import { buildPrompt } from '../../core/assistant/prompt';
import { MAX_DESCRIPTION, matchWords, mentionsRole } from '../../core/assistant/words';
import { ModelState, useModel } from '../useModel';
import { ChatAssistant } from './ChatAssistant';

/** Where the focus returns to when the suggestions are closed. */
export const DESCRIPTION_ID = 'describe-your-work';

/** Optional. Without it, the Role step works as it always did. */
export function Describe() {
  const { assistant, setAssistant, connection, go } = useApp();
  const { catalog } = useCatalog();
  const [nothing, setNothing] = useState(false);
  const model = useModel();
  const { description } = assistant;
  const empty = description.trim() === '';

  const suggest = () => {
    if (!connection) return byWords();
    void model.run(async (ask) => {
      const { proposal, dropped } = await suggestWithModel(ask, catalog, description, connection.size);
      return () => setAssistant({ open: { suggested: proposal, current: proposal, changed: [], dropped } });
    });
  };
  const byWords = () => {
    model.clear();
    const proposal = matchWords(description, catalog);
    const useful = proposal.items.length > 0 || proposal.unclear.length > 0 || mentionsRole(description, catalog);
    setNothing(!useful);
    if (useful) setAssistant({ open: { suggested: proposal, current: proposal, changed: [], dropped: [] } });
  };

  return (
    <section className="card describe" aria-label="Describe your work">
      <div className="field">
        <label className="field__label" htmlFor={DESCRIPTION_ID}>
          Describe your work (optional)
        </label>
        <textarea
          id={DESCRIPTION_ID}
          className="input"
          rows={3}
          maxLength={MAX_DESCRIPTION}
          aria-describedby={`${DESCRIPTION_ID}-note`}
          placeholder="For example: I write Terraform for AWS. We use Podman, not Docker Desktop."
          value={description}
          readOnly={model.busy}
          onChange={(e) => {
            model.clear();
            setAssistant({ description: e.target.value });
            setNothing(false);
          }}
        />
        <span id={`${DESCRIPTION_ID}-note`} className="small muted">
          Name the tools you use, and those you do not want.
          {description.length >= MAX_DESCRIPTION && ' The text has reached the limit of 8,000 characters.'}
        </span>
      </div>
      <div className="row row--wrap">
        <button type="button" className="btn" disabled={empty || model.busy} onClick={suggest}>
          Suggest a setup
        </button>
        {connection ? (
          <>
            <span className="muted">
              Sends this text and the list of tools to {connection.host}.
            </span>
            <button type="button" className="link" disabled={empty || model.busy} onClick={byWords}>
              Match words offline instead
            </button>
          </>
        ) : (
          <>
            <span className="muted">Works offline. Your text stays on this PC.</span>
            <button type="button" className="link" onClick={() => go('settings')}>
              Connect your own AI model
            </button>
          </>
        )}
      </div>
      {connection && !empty && (
        <details>
          <summary className="small">See what is sent</summary>
          <textarea className="input input--mono" style={{ marginTop: 8 }} rows={8} readOnly aria-label="What is sent" value={buildPrompt(description, catalog, { size: connection.size })} />
        </details>
      )}
      <ModelState model={model} onWords={byWords} />
      <div role="status">
        {nothing && (
          <Bar tone="info" title="No tool in the list matches these words">
            Add the names of tools you use, or pick a role below.
          </Bar>
        )}
      </div>
      <ChatAssistant text={description} onRead={(proposal, dropped) => setAssistant({ open: { suggested: proposal, current: proposal, changed: [], dropped } })} />
    </section>
  );
}
