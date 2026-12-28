import { ExternalLink, RefreshCw, SquareTerminal } from 'lucide-react';
import { useState } from 'react';
import { useApp } from '../../app-state';
import { Bar, CopyButton, Field } from '../../components/ui';
import { useLoad } from './useLoad';

const HOSTS = [
  ['GitHub', 'https://github.com/settings/ssh/new'],
  ['GitLab', 'https://gitlab.com/-/user_settings/ssh_keys'],
  ['Bitbucket', 'https://bitbucket.org/account/settings/ssh-keys/'],
] as const;

const COMMENT = /^[A-Za-z0-9][A-Za-z0-9@._+-]{0,253}$/;

export function SshTab() {
  const { backend, attempt, notify, config } = useApp();
  const { data: keys, error, loading, reload } = useLoad(backend.sshKeys);
  const [comment, setComment] = useState(config.gitUserEmail);
  const canCreate = keys !== null && !keys.some((k) => k.file === 'id_ed25519.pub');

  const create = async () => {
    if (await attempt('The key could not be created', () => backend.openTerminal({ kind: 'createSshKey', comment }))) {
      notify('info', 'Follow the steps in the terminal', 'Press Enter to accept the suggested file. Then come back and choose Refresh.');
    }
  };

  return (
    <div className="stack">
      <div className="row row--between">
        <p className="muted">An SSH key lets Git and remote servers recognise this PC without a password.</p>
        <button type="button" className="btn btn--quiet" disabled={loading} onClick={() => void reload()}>
          <RefreshCw size={14} aria-hidden className={loading ? 'spin' : ''} />
          Refresh
        </button>
      </div>
      {error && <Bar tone="danger" title="Your keys could not be read">{error}</Bar>}
      {keys && keys.length > 0 && (
        <>
          <ul className="card card--flush list">
            {keys.map((key) => (
              <li key={key.file} className="list__row">
                <div className="grow">
                  <h3>{key.file}</h3>
                  <p className="muted selectable">{[key.kind, key.comment].filter(Boolean).join(', ')}</p>
                </div>
                <CopyButton text={key.publicKey} label="Copy public key" />
              </li>
            ))}
          </ul>
          <div className="row row--wrap">
            <span>Add the public key to</span>
            {HOSTS.map(([name, url]) => (
              <button key={name} type="button" className="btn" onClick={() => void attempt('The website could not be opened', () => backend.openUrl(url))}>
                {name}
                <ExternalLink size={14} aria-hidden />
              </button>
            ))}
          </div>
        </>
      )}
      {canCreate && (
        <form
          className="card stack"
          onSubmit={(e) => {
            e.preventDefault();
            void create();
          }}
        >
          <h2>{keys.length === 0 ? 'Create your first key' : 'Create a key'}</h2>
          <div style={{ maxWidth: 360 }}>
            <Field
              label="Label"
              hint="Your email address, or a name for this PC. It is visible in the public key."
              error={comment && !COMMENT.test(comment) ? 'Use letters, digits and @ . _ + - only, without spaces.' : undefined}
            >
              <input className="input" value={comment} spellCheck={false} onChange={(e) => setComment(e.target.value)} />
            </Field>
          </div>
          <div>
            <button type="submit" className="btn btn--primary" disabled={!COMMENT.test(comment)}>
              <SquareTerminal size={16} aria-hidden />
              Create key
            </button>
          </div>
        </form>
      )}
    </div>
  );
}
