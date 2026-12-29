import { FileDown } from 'lucide-react';
import { useState } from 'react';
import { useApp, useCatalog } from '../../app-state';
import { Bar, Confirm, plural } from '../../components/ui';
import { parseSetup } from '../../core/config';
import { chooseProfile, isCustomised, resolveSelection } from '../../core/selection';
import { Describe } from './Describe';

export function RoleStep() {
  const { backend, config, setConfig, attempt, notify, go, setAssistant } = useApp();
  const { catalog, catalogs } = useCatalog();
  const [asked, setAsked] = useState<string | null>(null);
  const [errors, setErrors] = useState<string[]>([]);
  const customised = isCustomised(config);
  const choose = (profile: string) => {
    setConfig((c) => chooseProfile(c, profile));
    setAssistant({ undo: null });
  };

  const importSetup = () =>
    attempt('The setup could not be opened', async () => {
      const text = await backend.importSetup();
      if (text === null) return;
      const result = parseSetup(text, catalogs);
      if (!result.ok) {
        setErrors(result.errors);
        return;
      }
      setErrors([]);
      setConfig(() => result.config);
      setAssistant({ undo: null });
      notify(result.warnings.length > 0 ? 'warning' : 'success', 'Setup imported', result.warnings.join('\n') || 'Check it before you install.');
      go('setup', 'review');
    });

  return (
    <div className="stack">
      <Describe />
      <div>
        <h2>Or pick the closest role</h2>
        <p className="muted">You can add or remove any tool in the next step.</p>
      </div>
      <div className="roles" role="radiogroup" aria-label="Role">
        {catalog.profiles.map((profile) => {
          const count = resolveSelection(catalog, chooseProfile(config, profile.id)).items.length;
          return (
            <label key={profile.id} className="card role">
              <input
                type="radio"
                name="role"
                checked={config.profile === profile.id && config.components.length === 0}
                onChange={() => (customised ? setAsked(profile.id) : choose(profile.id))}
              />
              <span className="stack stack--tight" style={{ gap: 4 }}>
                <strong>{profile.name}</strong>
                <span className="muted">{profile.description}</span>
                <span className="small muted">{plural(count, 'item')}</span>
              </span>
            </label>
          );
        })}
      </div>
      {customised && (
        <Bar
          tone="info"
          title="You have changed the list of tools"
          actions={
            <button type="button" className="btn" onClick={() => choose(config.profile)}>
              Undo my changes
            </button>
          }
        >
          Choosing another role starts again from its suggestions.
        </Bar>
      )}
      <div className="row row--wrap">
        <button type="button" className="btn" onClick={() => void importSetup()}>
          <FileDown size={16} aria-hidden />
          Import a setup
        </button>
        <span className="muted">Use a file that your team shares.</span>
      </div>
      {errors.length > 0 && (
        <Bar tone="danger" title="This file cannot be used">
          <ul>
            {errors.map((e) => (
              <li key={e}>{e}</li>
            ))}
          </ul>
        </Bar>
      )}
      {asked && (
        <Confirm title="Change role?" action="Change role" onClose={() => setAsked(null)} onConfirm={() => choose(asked)}>
          <p>The changes you made to the list of tools will be lost. Your options stay as they are.</p>
        </Confirm>
      )}
    </div>
  );
}
