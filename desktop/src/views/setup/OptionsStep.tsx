import { FolderOpen } from 'lucide-react';
import { useState, type ReactNode } from 'react';
import { useApp, useCatalog } from '../../app-state';
import { Field } from '../../components/ui';
import { validateOptions, type SetupConfig } from '../../core/config';
import { distroChoice } from '../../core/distro';

type TextField = 'projectsDir' | 'linuxUser' | 'distroName' | 'nodeVersion' | 'pythonVersion' | 'gitUserName' | 'gitUserEmail' | 'bundlePath';

export function OptionsStep() {
  const { audit, backend, config, setConfig, attempt } = useApp();
  const { selection } = useCatalog();
  const errors = validateOptions(config);
  const set = (patch: Partial<SetupConfig>) => setConfig((c) => ({ ...c, ...patch }));
  const text = (field: TextField) => ({
    className: 'input',
    value: config[field],
    spellCheck: false,
    onChange: (e: { target: { value: string } }) => set({ [field]: e.target.value }),
  });
  const pick = (what: 'projectsFolder' | 'bundle', field: TextField) =>
    void attempt('The folder could not be chosen', async () => {
      const path = await backend.pickPath(what);
      if (path) set({ [field]: path });
    });

  const drives = audit?.drives ?? [];
  const devDrive = drives.find((d) => d.isDevDrive);
  const letters = [...new Set([...drives.map((d) => d.letter), ...(config.devDrive.length === 1 ? [config.devDrive] : [])])];
  const automatic = devDrive ? `Automatic (Dev Drive ${devDrive.letter}:)` : audit ? 'Automatic (no Dev Drive found)' : 'Automatic';

  const [naming, setNaming] = useState(false);
  const distro = distroChoice(audit, config, selection);
  const custom = naming || (distro.value !== 'auto' && !distro.installed.some((d) => d.name === distro.value));
  const found = distro.candidates[0]?.name;
  const automaticDistro = distro.candidates.length > 1 ? 'Choose one' : found ? `Automatic (${found})` : audit ? 'Automatic (installs Ubuntu)' : 'Automatic';
  const distroHint = custom
    ? undefined
    : found || distro.value !== 'auto'
      ? 'What is already in it stays.'
      : 'Uses the Ubuntu on this PC, or installs one.';

  return (
    <div className="stack stack--loose">
      {/* With tools in Linux, projects belong there too, and nothing in Windows needs these. */}
      {(config.toolsIn === 'windows' || errors.devDrive || errors.projectsDir) && (
        <Section title="Workspace">
          <Field
            label="Drive for projects and tools"
            error={errors.devDrive}
            hint={
              config.devDrive === 'none' || (config.devDrive === 'auto' && !devDrive)
                ? 'Tools go in your user folder. Package caches stay where they are.'
                : 'Tools and package caches go on this drive. It is never formatted.'
            }
          >
            <select className="input" value={config.devDrive} onChange={(e) => set({ devDrive: e.target.value })}>
              <option value="auto">{automatic}</option>
              <option value="none">Use my user folder</option>
              {letters.map((letter) => {
                const drive = drives.find((d) => d.letter === letter);
                return (
                  <option key={letter} value={letter}>
                    {letter}:{drive?.label ? ` ${drive.label}` : ''}
                    {drive?.isDevDrive ? ' (Dev Drive)' : ''}
                    {drive?.freeGb != null ? `, ${Math.round(drive.freeGb)} GB free` : ''}
                  </option>
                );
              })}
            </select>
          </Field>
          <WithButton label="Browse" onClick={() => pick('projectsFolder', 'projectsDir')}>
            <Field label="Projects folder" error={errors.projectsDir} hint="Leave empty for a folder named Projects on that drive or in your user folder.">
              <input {...text('projectsDir')} placeholder="Automatic" />
            </Field>
          </WithButton>
        </Section>
      )}

      {selection.has('git-identity') && (
        <Section title="Git">
          <Field label="Name on your commits" error={errors.gitUserName} hint="Leave empty to keep what Git already has.">
            <input {...text('gitUserName')} autoComplete="name" />
          </Field>
          <Field label="Email on your commits" error={errors.gitUserEmail}>
            <input {...text('gitUserEmail')} type="email" autoComplete="email" />
          </Field>
        </Section>
      )}

      {(selection.has('node') || selection.has('python')) && (
        <Section title="Language versions">
          {selection.has('node') && (
            <Field label="Node.js" error={errors.nodeVersion} hint="For example lts, latest or 22.">
              <input {...text('nodeVersion')} />
            </Field>
          )}
          {selection.has('python') && (
            <Field label="Python" error={errors.pythonVersion} hint={config.toolsIn === 'wsl' ? 'For example 3.13 or latest.' : 'For example 3.13.'}>
              <input {...text('pythonVersion')} />
            </Field>
          )}
        </Section>
      )}

      {(selection.has('wsl') || selection.has('wsl-distro')) && (
        <Section title="Linux on Windows">
          <Field label="Linux distribution" error={distro.problem ?? undefined} hint={distroHint}>
            <select
              className="input"
              value={custom ? 'custom' : distro.value}
              onChange={(e) => {
                setNaming(e.target.value === 'custom');
                set({ distroName: e.target.value === 'custom' ? '' : e.target.value });
              }}
            >
              <option value="auto">{automaticDistro}</option>
              {distro.installed.map((d) => (
                <option key={d.name} value={d.name}>
                  {d.name}
                  {d.isDefault ? ' (default)' : ''}
                  {d.version === 1 ? ', WSL 1' : ''}
                </option>
              ))}
              <option value="custom">Install another one</option>
            </select>
          </Field>
          {custom && (
            <Field label="Name of the distribution" error={errors.distroName} hint="A name that 'wsl --list --online' shows, such as Ubuntu-24.04 or Debian.">
              <input {...text('distroName')} />
            </Field>
          )}
          {config.toolsIn === 'wsl' ? (
            !distro.target &&
            !distro.problem && (
              <Field label="Your name in Linux" error={errors.linuxUser} hint="Leave empty for one made from your Windows user name. You set a password after setup.">
                <input {...text('linuxUser')} placeholder="Automatic" autoComplete="off" autoCapitalize="none" />
              </Field>
            )
          ) : (
            <Field label="WSL version" hint="Version 1 is only for PCs without virtualization.">
              <select className="input" value={config.wslVersion} onChange={(e) => set({ wslVersion: e.target.value === '1' ? 1 : 2 })}>
                <option value={2}>2</option>
                <option value={1}>1</option>
              </select>
            </Field>
          )}
        </Section>
      )}

      {(selection.has('agents-md') || selection.has('agents-skills')) && (
        <Section title="AI agent instructions">
          <WithButton label="Browse" onClick={() => pick('bundle', 'bundlePath')}>
            <Field label="Bundle to restore" error={errors.bundlePath} hint="Optional. An archive with your AGENTS.md and skills from another PC.">
              <input {...text('bundlePath')} />
            </Field>
          </WithButton>
        </Section>
      )}
    </div>
  );
}

function Section({ title, children }: { title: string; children: ReactNode }) {
  return (
    <section className="stack stack--tight">
      <h2>{title}</h2>
      <div className="form">{children}</div>
    </section>
  );
}

function WithButton({ label, onClick, children }: { label: string; onClick: () => void; children: ReactNode }) {
  return (
    <div className="row" style={{ alignItems: 'flex-start' }}>
      <div className="grow">{children}</div>
      <button type="button" className="btn" style={{ marginTop: 24 }} onClick={onClick}>
        <FolderOpen size={16} aria-hidden />
        {label}
      </button>
    </div>
  );
}
