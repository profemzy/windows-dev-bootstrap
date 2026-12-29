import { FolderOpen } from 'lucide-react';
import { useState } from 'react';
import { useApp } from '../app-state';
import { Bar, Field } from '../components/ui';
import { ModelConnection } from './ModelConnection';
import { applyTheme, storedTheme, type Theme } from '../services/theme';

export function Settings() {
  const { backend, source, setSource, attempt, run, startup } = useApp();
  const [theme, setTheme] = useState(storedTheme);
  const running = run.phase === 'running';

  const changeTheme = (next: Theme) => {
    setTheme(next);
    applyTheme(next);
    void attempt('The window colours could not be changed', () => backend.setTheme(next === 'system' ? null : next));
  };
  const changeFolder = () =>
    attempt('This folder cannot be used', async () => {
      const next = await backend.chooseScriptFolder();
      if (next) setSource(next);
    });

  return (
    <div className="page__scroll">
      <div className="page__inner stack stack--loose">
        <h1>Settings</h1>
        <section className="stack stack--tight">
          <h2>Appearance</h2>
          <div className="card" style={{ maxWidth: 480 }}>
            <Field label="Colours">
              <select className="input" value={theme} onChange={(e) => changeTheme(e.target.value as Theme)}>
                <option value="system">Same as Windows</option>
                <option value="light">Light</option>
                <option value="dark">Dark</option>
              </select>
            </Field>
            <p className="muted" style={{ marginTop: 12 }}>
              Press <strong>Ctrl +</strong> or <strong>Ctrl -</strong> to make everything larger or smaller, and <strong>Ctrl&nbsp;0</strong> to go back.
            </p>
          </div>
        </section>
        <ModelConnection />
        <section className="stack stack--tight">
          <h2>Setup scripts</h2>
          {source.error && (
            <Bar tone="danger" title="The setup scripts cannot be used">
              {source.error}
            </Bar>
          )}
          <div className="card stack">
            <div>
              <h3>{source.custom ? 'Your own copy' : 'Built in'}</h3>
              {source.root && <p className="muted selectable">{source.root}</p>}
            </div>
            <p>
              Use your own copy if your team changed the list of tools or the scripts. They run with your rights, so only choose a folder you
              trust.
            </p>
            <div className="row">
              <button type="button" className="btn" disabled={running} onClick={() => void changeFolder()}>
                <FolderOpen size={16} aria-hidden />
                Choose a folder
              </button>
              {source.custom && (
                <button
                  type="button"
                  className="btn"
                  disabled={running}
                  onClick={() => void attempt('The built-in scripts could not be restored', async () => setSource(await backend.useBuiltInScripts()))}
                >
                  Use the built-in scripts
                </button>
              )}
            </div>
          </div>
        </section>
        <section className="stack stack--tight">
          <h2>Your own shell settings</h2>
          <p>
            Setup never changes these files, so put your own additions there: <code>~/.config/windev-bootstrap/profile.local.ps1</code> for
            PowerShell, and <code>~/.bashrc.d/*.bash</code> for Git Bash.
          </p>
        </section>
        <section className="stack stack--tight">
          <h2>About</h2>
          <p className="muted selectable">
            WackOps {startup.version}, {startup.isAdmin ? 'running as administrator' : 'running without administrator rights'}
          </p>
        </section>
      </div>
    </div>
  );
}
