import { useMemo, useState } from 'react';
import {
  AlertTriangle,
  Copy,
  FolderOpen,
  Play,
  Shield,
  Sparkles,
} from 'lucide-react';
import { COMPONENTS, PROFILES } from '../data/catalog';
import { buildCliCommandPreview, pickFileOrFolder } from '../services/bridge';
import type {
  BootstrapRunConfig,
  ComponentId,
  ProfileId,
  SystemAudit,
} from '../types/bootstrap';
import { StatusBadge } from '../components/StatusBadge';

interface ConfigureViewProps {
  config: BootstrapRunConfig;
  activeProfile: ProfileId;
  audit: SystemAudit | null;
  onSelectProfile: (profile: Exclude<ProfileId, 'custom'>) => void;
  onToggleComponent: (id: ComponentId) => void;
  onSelectAll: () => void;
  onSelectNone: () => void;
  onUpdateConfig: (patch: Partial<BootstrapRunConfig>) => void;
  onStartRun: (dryRun: boolean) => void;
  onNotify: (tone: 'info' | 'success' | 'warning' | 'danger', title: string, detail?: string) => void;
}

export function ConfigureView({
  config,
  activeProfile,
  audit,
  onSelectProfile,
  onToggleComponent,
  onSelectAll,
  onSelectNone,
  onUpdateConfig,
  onStartRun,
  onNotify,
}: ConfigureViewProps) {
  const [categoryFilter, setCategoryFilter] = useState<string>('All');

  const selectedSet = useMemo(() => new Set(config.components), [config.components]);

  const installedLookup = useMemo(() => {
    const map = new Map<string, boolean>();
    if (audit) {
      for (const tool of audit.tools) {
        map.set(tool.id, tool.installed);
      }
    }
    return map;
  }, [audit]);

  const showOpenCodeDependencyHint = useMemo(() => {
    if (!selectedSet.has('ai-agents') || selectedSet.has('runtimes')) return false;
    const hasBun = installedLookup.get('bun') ?? false;
    const hasNode = installedLookup.get('node') ?? false;
    return !hasBun && !hasNode;
  }, [selectedSet, installedLookup]);

  const cliPreview = useMemo(() => buildCliCommandPreview(config), [config]);

  const visibleComponents = useMemo(() => {
    if (categoryFilter === 'All') return COMPONENTS;
    return COMPONENTS.filter((c) => c.category === categoryFilter);
  }, [categoryFilter]);

  const driveChoices = useMemo(() => {
    const letters = new Set<string>(['D', 'E', 'C']);
    if (audit) {
      for (const d of audit.drives) {
        letters.add(d.letter.toUpperCase());
      }
    }
    if (config.devDrive) {
      letters.add(config.devDrive.toUpperCase());
    }
    return Array.from(letters).sort();
  }, [audit, config.devDrive]);

  async function handleBrowseBundle() {
    const picked = await pickFileOrFolder({
      directory: false,
      title: 'Select agent-migration-bundle.tar.gz',
    });
    if (picked) {
      onUpdateConfig({ bundlePath: picked });
      onNotify('info', 'Migration bundle selected', picked);
    }
  }

  async function handleCopyCommand() {
    try {
      await navigator.clipboard.writeText(cliPreview);
      onNotify('success', 'Copied PowerShell command', 'Ready to paste into an elevated terminal.');
    } catch {
      onNotify('warning', 'Clipboard unavailable', 'Select and copy the command manually.');
    }
  }

  return (
    <div className="page-container">
      {/* 1. Profile Preset Cards */}
      <section className="surface-card" aria-labelledby="profiles-heading">
        <div className="section-header">
          <div>
            <h2 id="profiles-heading" className="section-title">
              1. Choose a Workstation Profile
            </h2>
            <p className="section-desc">
              Start from a curated preset, then toggle individual steps below to fine-tune.
            </p>
          </div>
          {activeProfile === 'custom' && <StatusBadge tone="info" label="Custom Selection" />}
        </div>

        <div className="grid-4">
          {PROFILES.map((profile) => {
            const pressed = activeProfile === profile.id;
            return (
              <button
                key={profile.id}
                type="button"
                className="profile-card"
                aria-pressed={pressed}
                onClick={() => onSelectProfile(profile.id)}
              >
                <div className="profile-card-head">
                  <span className="profile-card-title">{profile.name}</span>
                  {profile.alias && (
                    <span className="badge badge--neutral">alias: {profile.alias}</span>
                  )}
                </div>
                <div className="profile-card-desc">{profile.tagline}</div>
                <div className="profile-card-meta tabular">
                  {profile.components.length} of 12 components
                </div>
              </button>
            );
          })}
        </div>
      </section>

      {showOpenCodeDependencyHint && (
        <div className="callout callout--warning">
          <div style={{ display: 'flex', gap: 10, alignItems: 'flex-start' }}>
            <AlertTriangle size={17} style={{ color: 'var(--warning)', flexShrink: 0, marginTop: 2 }} />
            <div>
              <div style={{ fontWeight: 600 }}>OpenCode requires Bun or Node.js</div>
              <div style={{ fontSize: 12.5, color: 'var(--text-secondary)' }}>
                You selected <strong>Native AI Coding Agents</strong> without <strong>Language Runtimes</strong>, and neither <code>bun</code> nor <code>node</code> was detected. Enable step 05 to install Bun/Node automatically.
              </div>
            </div>
          </div>
          <button
            type="button"
            className="btn btn--sm"
            onClick={() => onToggleComponent('runtimes')}
          >
            Enable Runtimes
          </button>
        </div>
      )}

      {/* 2. Target Environment & Options */}
      <section className="surface-card" aria-labelledby="options-heading">
        <div className="section-header">
          <div>
            <h2 id="options-heading" className="section-title">
              2. Dev Drive, WSL 2 &amp; Runtime Options
            </h2>
            <p className="section-desc">
              Passed cleanly to <code>Install-All.ps1</code> so CLI and desktop workflows remain identical.
            </p>
          </div>
        </div>

        <div className="grid-3">
          <div className="field">
            <label htmlFor="dev-drive-select" className="field-label">
              Target ReFS Dev Drive
            </label>
            <select
              id="dev-drive-select"
              className="select mono"
              value={config.devDrive}
              onChange={(e) => onUpdateConfig({ devDrive: e.target.value })}
            >
              {driveChoices.map((letter) => {
                const match = audit?.drives.find((d) => d.letter.toUpperCase() === letter);
                const suffix = match
                  ? ` (${match.fileSystem}${match.isDevDrive ? ' · Dev Drive' : ''})`
                  : '';
                return (
                  <option key={letter} value={letter}>
                    {letter}:\{suffix}
                  </option>
                );
              })}
            </select>
            <span className="field-hint">Hosts Projects\, Tools\bin, and 12 build caches.</span>
          </div>

          <div className="field">
            <label htmlFor="wsl-version-select" className="field-label">
              WSL Mode
            </label>
            <select
              id="wsl-version-select"
              className="select"
              value={config.wslVersion}
              onChange={(e) =>
                onUpdateConfig({ wslVersion: Number(e.target.value) === 1 ? 1 : 2 })
              }
            >
              <option value={2}>WSL 2 (Recommended — systemd)</option>
              <option value={1}>WSL 1 (Legacy syscall mode)</option>
            </select>
            <span className="field-hint">Used strictly for Bash, ansible, and rsync.</span>
          </div>

          <div className="field">
            <label htmlFor="wsl-distro-input" className="field-label">
              WSL Distribution Name
            </label>
            <input
              id="wsl-distro-input"
              type="text"
              className="input mono"
              value={config.distroName}
              onChange={(e) => onUpdateConfig({ distroName: e.target.value })}
              placeholder="Ubuntu-26.04"
            />
            <span className="field-hint">Synced to PowerShell &amp; Git Bash wrappers.</span>
          </div>

          <div className="field">
            <label htmlFor="node-ver-input" className="field-label">
              Node.js Version (mise)
            </label>
            <input
              id="node-ver-input"
              type="text"
              className="input mono"
              value={config.nodeVersion}
              onChange={(e) => onUpdateConfig({ nodeVersion: e.target.value })}
              placeholder="lts"
            />
          </div>

          <div className="field">
            <label htmlFor="python-ver-input" className="field-label">
              Python Version (uv)
            </label>
            <input
              id="python-ver-input"
              type="text"
              className="input mono"
              value={config.pythonVersion}
              onChange={(e) => onUpdateConfig({ pythonVersion: e.target.value })}
              placeholder="3.12"
            />
          </div>

          <div className="field">
            <label htmlFor="bundle-path-input" className="field-label">
              Agent Migration Bundle (Optional)
            </label>
            <div style={{ display: 'flex', gap: 6 }}>
              <input
                id="bundle-path-input"
                type="text"
                className="input mono"
                value={config.bundlePath}
                onChange={(e) => onUpdateConfig({ bundlePath: e.target.value })}
                placeholder="Path to .tar.gz or folder"
              />
              <button
                type="button"
                className="btn"
                onClick={handleBrowseBundle}
                aria-label="Browse for migration bundle"
              >
                <FolderOpen size={14} aria-hidden="true" />
              </button>
            </div>
          </div>
        </div>

        <div className="grid-2" style={{ marginTop: 14 }}>
          <label className="switch-row" htmlFor="skip-vc-switch">
            <div>
              <div className="switch-row-title">Skip Visual Studio 2022 C++ Build Tools</div>
              <div className="switch-row-desc">
                Enable if MSVC link.exe is already installed or you do not compile Rust natively.
              </div>
            </div>
            <input
              id="skip-vc-switch"
              type="checkbox"
              {...({ switch: '' } as Record<string, string>)}
              checked={config.skipVcBuildTools}
              onChange={(e) => onUpdateConfig({ skipVcBuildTools: e.target.checked })}
            />
          </label>

          <label className="switch-row" htmlFor="non-interactive-switch">
            <div>
              <div className="switch-row-title">Non-Interactive Mode</div>
              <div className="switch-row-desc">
                Accept safe defaults automatically instead of showing in-app confirmation prompts.
              </div>
            </div>
            <input
              id="non-interactive-switch"
              type="checkbox"
              {...({ switch: '' } as Record<string, string>)}
              checked={config.nonInteractive}
              onChange={(e) => onUpdateConfig({ nonInteractive: e.target.checked })}
            />
          </label>
        </div>
      </section>

      {/* 3. Granular 12-Component Picker */}
      <section className="surface-card" aria-labelledby="components-heading">
        <div className="section-header" style={{ flexWrap: 'wrap' }}>
          <div>
            <h2 id="components-heading" className="section-title">
              3. Component Checklist ({config.components.length} / 12 Selected)
            </h2>
            <p className="section-desc">
              Toggle any individual bootstrap script. Every step is strictly idempotent.
            </p>
          </div>
          <div style={{ display: 'flex', alignItems: 'center', gap: 8, flexWrap: 'wrap' }}>
            <div className="segmented" role="group" aria-label="Filter components by category">
              {['All', 'Core', 'Runtimes', 'DevOps & SRE', 'Editor & AI'].map((cat) => (
                <button
                  key={cat}
                  type="button"
                  className="segmented-btn"
                  aria-pressed={categoryFilter === cat}
                  onClick={() => setCategoryFilter(cat)}
                >
                  {cat}
                </button>
              ))}
            </div>
            <button type="button" className="btn btn--sm" onClick={onSelectAll}>
              All
            </button>
            <button type="button" className="btn btn--sm" onClick={onSelectNone}>
              Clear
            </button>
          </div>
        </div>

        <div className="component-list">
          {visibleComponents.map((comp) => {
            const checked = selectedSet.has(comp.id);
            const installedHere = comp.tools.filter((t) => installedLookup.get(t.id)).length;
            return (
              <div
                key={comp.id}
                className="component-row"
                data-selected={checked ? 'true' : 'false'}
              >
                <input
                  id={`comp-${comp.id}`}
                  type="checkbox"
                  {...({ switch: '' } as Record<string, string>)}
                  checked={checked}
                  onChange={() => onToggleComponent(comp.id)}
                  aria-label={`Include ${comp.name}`}
                  style={{ marginTop: 3 }}
                />

                <div>
                  <label htmlFor={`comp-${comp.id}`} className="component-head" style={{ cursor: 'pointer' }}>
                    <span className="component-num">{comp.stepNumber}</span>
                    <span className="component-title">{comp.name}</span>
                    <span className="badge badge--neutral">{comp.category}</span>
                    {comp.requiresAdmin && (
                      <span className="badge badge--warning">
                        <Shield size={11} aria-hidden="true" />
                        Admin
                      </span>
                    )}
                    {comp.tools.length > 0 && audit && (
                      <span className="badge badge--info tabular">
                        {installedHere}/{comp.tools.length} ready
                      </span>
                    )}
                  </label>
                  <div className="component-desc">{comp.description}</div>
                  {comp.tools.length > 0 && (
                    <div className="tool-chip-row">
                      {comp.tools.map((t) => {
                        const isInst = installedLookup.get(t.id);
                        return (
                          <span
                            key={t.id}
                            className={`tool-chip ${isInst ? 'tool-chip--installed' : ''}`}
                          >
                            {t.label}
                          </span>
                        );
                      })}
                    </div>
                  )}
                </div>

                <span className="mono" style={{ fontSize: 11, color: 'var(--text-tertiary)' }}>
                  {comp.id}
                </span>
              </div>
            );
          })}
        </div>
      </section>

      {/* 4. Live Command Preview & Launch Bar */}
      <section className="surface-card" aria-labelledby="launch-heading">
        <div className="section-header">
          <div>
            <h2 id="launch-heading" className="section-title">
              CLI Equivalent &amp; Execution
            </h2>
            <p className="section-desc">
              Runs the exact same PowerShell scripts with structured GUI progress streaming.
            </p>
          </div>
        </div>

        <div className="command-preview">
          <code>{cliPreview}</code>
          <button
            type="button"
            className="btn btn--sm"
            onClick={handleCopyCommand}
            style={{ background: 'rgba(255,255,255,0.1)', color: '#fff', borderColor: 'rgba(255,255,255,0.16)' }}
          >
            <Copy size={13} aria-hidden="true" />
            Copy
          </button>
        </div>

        <div style={{ display: 'flex', justifyContent: 'flex-end', gap: 10, marginTop: 14, flexWrap: 'wrap' }}>
          <button
            type="button"
            className="btn"
            disabled={config.components.length === 0}
            onClick={() => onStartRun(true)}
          >
            <Sparkles size={14} aria-hidden="true" />
            Preview Dry-Run ({config.components.length} steps)
          </button>
          <button
            type="button"
            className="btn btn--primary"
            disabled={config.components.length === 0}
            onClick={() => onStartRun(false)}
          >
            <Play size={14} aria-hidden="true" />
            Run Bootstrap Now
          </button>
        </div>
      </section>
    </div>
  );
}
