import { SquareTerminal } from 'lucide-react';
import { useState } from 'react';
import { useApp } from '../../app-state';
import { LinuxPassword } from '../../components/LinuxPassword';
import { Bar, Confirm, Field } from '../../components/ui';
import { getSetting, setSetting } from '../../core/wslconfig';
import type { UserFile } from '../../services/backend';
import { useEditedFile, useLoad } from './useLoad';

interface Choice {
  section: 'wsl2' | 'experimental';
  key: string;
  label: string;
  hint: string;
  /** Values besides the default. Without them, the value is typed. */
  values?: [value: string, label: string][];
  pattern?: RegExp;
  example?: string;
}

const ON_OFF: Choice['values'] = [
  ['true', 'On'],
  ['false', 'Off'],
];

const CHOICES: Choice[] = [
  { section: 'wsl2', key: 'memory', label: 'Memory limit', hint: "By default, WSL uses up to half of the PC's memory.", pattern: /^\d+(?:MB|GB)$/i, example: '8GB' },
  { section: 'wsl2', key: 'processors', label: 'Processor limit', hint: 'By default, WSL uses all of them.', pattern: /^[1-9]\d*$/, example: '4' },
  {
    section: 'wsl2',
    key: 'networkingMode',
    label: 'Network',
    hint: 'Mirrored helps with VPNs and lets other devices reach servers in Linux. Needs Windows 11 22H2.',
    values: [
      ['mirrored', 'Mirrored'],
      ['NAT', 'NAT'],
    ],
  },
  { section: 'wsl2', key: 'dnsTunneling', label: 'Resolve names through Windows', hint: 'Helps when names do not resolve behind a VPN.', values: ON_OFF },
  { section: 'wsl2', key: 'autoProxy', label: 'Use the Windows proxy', hint: 'Helps on company networks.', values: ON_OFF },
  {
    section: 'experimental',
    key: 'autoMemoryReclaim',
    label: 'Give unused memory back',
    hint: 'Returns cached memory to Windows when Linux is idle.',
    values: [
      ['gradual', 'Gradually'],
      ['dropCache', 'At once'],
      ['disabled', 'Never'],
    ],
  },
];

export function WslTab() {
  const { backend, audit, attempt } = useApp();
  const { data: file, setData, error, reload } = useLoad(backend.readWslConfig);
  const distros = audit?.wsl.distros ?? [];

  return (
    <div className="stack stack--loose">
      <LinuxPassword />
      {distros.length > 0 && (
        <section className="stack stack--tight">
          <h2>Linux distributions</h2>
          <ul className="card card--flush list">
            {distros.map((distro) => (
              <li key={distro.name} className="list__row" style={{ alignItems: 'center' }}>
                <div className="grow">
                  <h3>{distro.name}</h3>
                  <p className="muted">
                    {[distro.version && `WSL ${distro.version}`, distro.state, distro.isDefault && 'default'].filter(Boolean).join(', ')}
                  </p>
                </div>
                <button
                  type="button"
                  className="btn"
                  onClick={() => void attempt('The terminal could not be opened', () => backend.openTerminal({ kind: 'openDistro', name: distro.name }))}
                >
                  <SquareTerminal size={16} aria-hidden />
                  Open
                </button>
              </li>
            ))}
          </ul>
        </section>
      )}
      <section className="stack">
        <div>
          <h2>WSL settings</h2>
          <p className="muted">
            These apply to every distribution. They are kept in <code>{file?.path ?? '.wslconfig'}</code>.
          </p>
        </div>
        {(error || file?.error) && (
          <Bar tone="danger" title="The settings file cannot be read" actions={<button type="button" className="btn" onClick={() => void reload()}>Try again</button>}>
            {error ?? file?.error} It will not be changed. Save it as UTF-8 in a text editor, then try again.
          </Bar>
        )}
        {file && !file.error && <Editor file={file} onSaved={setData} onReload={() => void reload()} />}
      </section>
    </div>
  );
}

function Editor({ file, onSaved, onReload }: { file: UserFile; onSaved: (file: UserFile) => void; onReload: () => void }) {
  const { backend, attempt, notify } = useApp();
  const { text, base, changed, outdated, setText, reset } = useEditedFile(file);
  const [confirmRestart, setConfirmRestart] = useState(false);
  const invalid = CHOICES.some((c) => problem(c, getSetting(text, c.section, c.key)));

  const save = () =>
    attempt('The settings were not saved', async () => {
      const saved = await backend.saveWslConfig(text, base);
      reset(saved.content);
      onSaved(saved);
      notify('success', 'Settings saved', 'They apply after WSL restarts.');
    });
  const restart = () =>
    attempt('WSL could not be restarted', async () => {
      await backend.restartWsl();
      notify('success', 'WSL has stopped', 'It starts with the new settings when you next open it.');
    });

  return (
    <div className="stack">
      {outdated && (
        <Bar tone="warning" title="The file has changed since you started editing">
          Discard your changes to see the new version, then make them again.
        </Bar>
      )}
      <div className="card form">
        {CHOICES.map((choice) => (
          <Setting key={choice.key} choice={choice} text={text} onChange={setText} />
        ))}
      </div>
      <details>
        <summary>Edit the file</summary>
        <textarea
          className="input input--mono"
          style={{ marginTop: 8 }}
          aria-label=".wslconfig"
          rows={12}
          spellCheck={false}
          value={text}
          onChange={(e) => setText(e.target.value)}
        />
      </details>
      <div className="row row--wrap">
        <button type="button" className="btn btn--primary" disabled={!changed || invalid || outdated} onClick={() => void save()}>
          Save
        </button>
        <button type="button" className="btn" onClick={() => (changed ? reset(file.content) : onReload())}>
          {changed ? 'Discard changes' : 'Reload'}
        </button>
        <button type="button" className="btn" disabled={changed} onClick={() => setConfirmRestart(true)}>
          Restart WSL
        </button>
        <span className="small muted">{file.exists ? 'The current file is backed up first.' : 'The file does not exist yet.'}</span>
      </div>
      {confirmRestart && (
        <Confirm title="Restart WSL?" action="Restart WSL" onClose={() => setConfirmRestart(false)} onConfirm={() => void restart()}>
          <p>This stops everything that runs in Linux, including Docker Desktop and Podman. Save your work first.</p>
        </Confirm>
      )}
    </div>
  );
}

function problem({ pattern, example }: Choice, value: string | null): string | undefined {
  return value && pattern && !pattern.test(value) ? `Enter a value such as ${example}.` : undefined;
}

function Setting({ choice, text, onChange }: { choice: Choice; text: string; onChange: (text: string) => void }) {
  const { section, key, label, hint, values } = choice;
  const value = getSetting(text, section, key);
  const set = (next: string) => onChange(setSetting(text, section, key, next === '' ? null : next));

  if (!values) {
    return (
      <Field label={label} hint={hint} error={problem(choice, value)}>
        <input className="input" placeholder="Default" value={value ?? ''} onChange={(e) => set(e.target.value.replace(/[\s#]/g, ''))} />
      </Field>
    );
  }
  const known = values.find(([v]) => v.toLowerCase() === value?.toLowerCase())?.[0];
  return (
    <Field label={label} hint={hint}>
      <select className="input" value={known ?? value ?? ''} onChange={(e) => set(e.target.value)}>
        <option value="">Default</option>
        {values.map(([v, name]) => (
          <option key={v} value={v}>
            {name}
          </option>
        ))}
        {value && !known && <option value={value}>{value}</option>}
      </select>
    </Field>
  );
}
