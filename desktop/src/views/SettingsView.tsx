import { useState } from 'react';
import {
  CheckCircle2,
  Copy,
  FolderOpen,
  Monitor,
  Moon,
  RotateCcw,
  ShieldCheck,
  Sun,
} from 'lucide-react';
import {
  isTauriRuntime,
  pickFileOrFolder,
  validateBootstrapRoot,
} from '../services/bridge';
import { getSystemResolvedScheme } from '../services/theme';
import type { SystemAudit, ThemePreference } from '../types/bootstrap';
import { StatusBadge } from '../components/StatusBadge';

interface SettingsViewProps {
  theme: ThemePreference;
  onChangeTheme: (next: ThemePreference) => void;
  scriptRootOverride: string | null;
  onChangeScriptRoot: (path: string | null) => void;
  audit: SystemAudit | null;
  onRequestElevate: () => void;
  onNotify: (tone: 'info' | 'success' | 'warning' | 'danger', title: string, detail?: string) => void;
}

export function SettingsView({
  theme,
  onChangeTheme,
  scriptRootOverride,
  onChangeScriptRoot,
  audit,
  onRequestElevate,
  onNotify,
}: SettingsViewProps) {
  const [draftRoot, setDraftRoot] = useState(scriptRootOverride ?? '');
  const systemScheme = getSystemResolvedScheme();

  const verificationSnippet = `fsutil devdrv query D:
rustc --version; go version; uv --version; node --version; bun --version
gh --version; kubectl version --client; terraform version | Select-Object -First 1
wsl -l -v
docker context ls
Get-Command zed, claude, agy, opencode -ErrorAction SilentlyContinue | Format-Table Name, Source -AutoSize`;

  async function handleBrowseScriptRoot() {
    const picked = await pickFileOrFolder({
      directory: true,
      title: 'Select windows-dev-bootstrap folder containing Install-All.ps1',
    });
    if (!picked) return;
    const valid = await validateBootstrapRoot(picked);
    if (!valid) {
      onNotify(
        'warning',
        'Invalid bootstrap folder',
        'Selected folder must contain Install-All.ps1 and lib\\Common.ps1.',
      );
      return;
    }
    setDraftRoot(picked);
    onChangeScriptRoot(picked);
    onNotify('success', 'Script root updated', picked);
  }

  async function handleApplyManualRoot() {
    const trimmed = draftRoot.trim();
    if (!trimmed) {
      onChangeScriptRoot(null);
      onNotify('info', 'Reset to bundled scripts');
      return;
    }
    const valid = await validateBootstrapRoot(trimmed);
    if (!valid) {
      onNotify(
        'warning',
        'Install-All.ps1 not found at path',
        'Verify the folder contains Install-All.ps1 and lib\\Common.ps1.',
      );
      return;
    }
    onChangeScriptRoot(trimmed);
    onNotify('success', 'Custom script root applied', trimmed);
  }

  return (
    <div className="page-container">
      {/* Appearance */}
      <section className="surface-card" aria-labelledby="appearance-heading">
        <div className="section-header">
          <div>
            <h2 id="appearance-heading" className="section-title">
              Appearance &amp; Windows 11 Theme
            </h2>
            <p className="section-desc">
              Follows your Windows 11 color scheme automatically by default, or pin an explicit theme.
            </p>
          </div>
        </div>

        <div className="segmented" role="group" aria-label="Color theme preference">
          <button
            type="button"
            className="segmented-btn"
            aria-pressed={theme === 'system'}
            onClick={() => onChangeTheme('system')}
          >
            <Monitor size={14} aria-hidden="true" />
            System (Currently {systemScheme})
          </button>
          <button
            type="button"
            className="segmented-btn"
            aria-pressed={theme === 'light'}
            onClick={() => onChangeTheme('light')}
          >
            <Sun size={14} aria-hidden="true" />
            Light
          </button>
          <button
            type="button"
            className="segmented-btn"
            aria-pressed={theme === 'dark'}
            onClick={() => onChangeTheme('dark')}
          >
            <Moon size={14} aria-hidden="true" />
            Dark
          </button>
        </div>
      </section>

      {/* Script Root & Elevation */}
      <div className="grid-2">
        <section className="surface-card">
          <div className="section-header">
            <div>
              <h2 className="section-title">Bootstrap Script Source</h2>
              <p className="section-desc">
                Uses embedded scripts inside the desktop app by default, or override with a local Git clone.
              </p>
            </div>
            <StatusBadge
              tone={audit?.bootstrapRoot ? 'success' : 'warning'}
              label={audit?.bootstrapRoot ? 'Resolved' : 'Missing'}
            />
          </div>

          <div className="field" style={{ marginBottom: 12 }}>
            <label htmlFor="script-root-input" className="field-label">
              Active Script Root Override
            </label>
            <div style={{ display: 'flex', gap: 6 }}>
              <input
                id="script-root-input"
                type="text"
                className="input mono"
                value={draftRoot}
                onChange={(e) => setDraftRoot(e.target.value)}
                placeholder={audit?.bootstrapRoot || 'Bundled app resources (default)'}
              />
              <button
                type="button"
                className="btn"
                onClick={handleBrowseScriptRoot}
                aria-label="Browse for bootstrap directory"
              >
                <FolderOpen size={14} aria-hidden="true" />
              </button>
            </div>
            <span className="field-hint mono">
              Currently resolved: {audit?.bootstrapRoot || 'Not found'}
            </span>
          </div>

          <div style={{ display: 'flex', gap: 8 }}>
            <button type="button" className="btn btn--primary btn--sm" onClick={handleApplyManualRoot}>
              <CheckCircle2 size={13} aria-hidden="true" />
              Apply Path
            </button>
            <button
              type="button"
              className="btn btn--sm"
              onClick={() => {
                setDraftRoot('');
                onChangeScriptRoot(null);
                onNotify('info', 'Switched back to bundled bootstrap scripts');
              }}
            >
              <RotateCcw size={13} aria-hidden="true" />
              Use Bundled
            </button>
          </div>
        </section>

        <section className="surface-card">
          <div className="section-header">
            <div>
              <h2 className="section-title">Administrator Privileges (UAC)</h2>
              <p className="section-desc">
                Required for ReFS Dev Drive trust, Developer Mode, Long Paths, OpenSSH Agent, and WSL 2 features.
              </p>
            </div>
            <StatusBadge
              tone={audit?.isAdmin ? 'success' : 'warning'}
              label={audit?.isAdmin ? 'Elevated' : 'Standard'}
            />
          </div>

          <p className="section-desc" style={{ marginBottom: 14 }}>
            You can audit your system, run dry-runs, and edit user configs without elevation. Relaunch as Administrator whenever you are ready to apply OS-level steps.
          </p>

          <button
            type="button"
            className="btn btn--primary"
            disabled={Boolean(audit?.isAdmin) || !isTauriRuntime()}
            onClick={onRequestElevate}
          >
            <ShieldCheck size={15} aria-hidden="true" />
            {audit?.isAdmin ? 'Already Running as Administrator' : 'Relaunch as Administrator'}
          </button>
        </section>
      </div>

      {/* Verification Reference */}
      <section className="surface-card">
        <div className="section-header">
          <div>
            <h2 className="section-title">Quick Verification Commands</h2>
            <p className="section-desc">
              Run in a fresh Windows Terminal (PowerShell 7) session after completing bootstrap.
            </p>
          </div>
          <button
            type="button"
            className="btn btn--sm"
            onClick={async () => {
              await navigator.clipboard.writeText(verificationSnippet);
              onNotify('success', 'Copied verification commands');
            }}
          >
            <Copy size={13} aria-hidden="true" />
            Copy Snippet
          </button>
        </div>

        <pre className="command-preview selectable" style={{ margin: 0, display: 'block', whiteSpace: 'pre-wrap' }}>
          {verificationSnippet}
        </pre>
      </section>
    </div>
  );
}
