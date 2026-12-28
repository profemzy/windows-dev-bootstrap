import { useMemo, useState } from 'react';
import {
  ArrowRight,
  ChevronDown,
  Cpu,
  HardDrive,
  Laptop,
  Play,
  RefreshCw,
  ShieldAlert,
  ShieldCheck,
  Terminal,
} from 'lucide-react';
import { COMPONENTS } from '../data/catalog';
import { isTauriRuntime } from '../services/bridge';
import type { SystemAudit } from '../types/bootstrap';
import { StatusBadge } from '../components/StatusBadge';

interface OverviewViewProps {
  audit: SystemAudit | null;
  auditing: boolean;
  selectedDevDrive: string;
  onSelectDevDrive: (letter: string) => void;
  onRefreshAudit: () => void;
  onRequestElevate: () => void;
  onGoConfigure: () => void;
  onQuickDryRun: () => void;
}

export function OverviewView({
  audit,
  auditing,
  selectedDevDrive,
  onSelectDevDrive,
  onRefreshAudit,
  onRequestElevate,
  onGoConfigure,
  onQuickDryRun,
}: OverviewViewProps) {
  const [toolFilter, setToolFilter] = useState<'all' | 'missing' | 'installed'>('all');
  const [search, setSearch] = useState('');

  const installedCount = useMemo(
    () => (audit ? audit.tools.filter((t) => t.installed).length : 0),
    [audit],
  );
  const totalCount = audit?.tools.length ?? 0;
  const coveragePct = totalCount > 0 ? Math.round((installedCount / totalCount) * 100) : 0;

  const toolLookup = useMemo(() => {
    const map = new Map<string, boolean>();
    if (audit) {
      for (const t of audit.tools) {
        map.set(t.id, t.installed);
      }
    }
    return map;
  }, [audit]);

  const activeDrive = useMemo(() => {
    if (!audit) return null;
    return (
      audit.drives.find((d) => d.letter.toUpperCase() === selectedDevDrive.toUpperCase()) ??
      audit.drives.find((d) => d.isDevDrive) ??
      null
    );
  }, [audit, selectedDevDrive]);

  const categories = ['Core', 'Runtimes', 'DevOps & SRE', 'Editor & AI'] as const;

  const filteredToolsByCategory = useMemo(() => {
    const q = search.trim().toLowerCase();
    return categories.map((category) => {
      const comps = COMPONENTS.filter((c) => c.category === category);
      const items = comps.flatMap((comp) =>
        comp.tools.map((t) => ({
          id: t.id,
          label: t.label,
          componentName: comp.shortName,
          installed: toolLookup.get(t.id) ?? false,
        })),
      );
      const filtered = items.filter((item) => {
        if (toolFilter === 'missing' && item.installed) return false;
        if (toolFilter === 'installed' && !item.installed) return false;
        if (q && !item.label.toLowerCase().includes(q) && !item.componentName.toLowerCase().includes(q)) {
          return false;
        }
        return true;
      });
      return {
        category,
        total: items.length,
        installed: items.filter((i) => i.installed).length,
        items: filtered,
      };
    });
  }, [toolLookup, toolFilter, search]);

  const isNative = isTauriRuntime();

  return (
    <div className="page-container">
      {!isNative && (
        <div className="callout callout--info">
          <div>
            <div style={{ fontWeight: 600, marginBottom: 2 }}>Interactive Web Preview Mode</div>
            <div style={{ fontSize: 12.5, color: 'var(--text-secondary)' }}>
              You are previewing the desktop UI in a browser with simulated Windows 11 preflight data.
              Build or run the native Windows <code>.exe</code> via Tauri to execute against your real machine.
            </div>
          </div>
          <StatusBadge tone="info" label="Simulated Data" />
        </div>
      )}

      {isNative && audit && !audit.isAdmin && (
        <div className="callout callout--warning">
          <div style={{ display: 'flex', gap: 10, alignItems: 'flex-start' }}>
            <ShieldAlert size={18} style={{ color: 'var(--warning)', flexShrink: 0, marginTop: 2 }} />
            <div>
              <div style={{ fontWeight: 600, marginBottom: 2 }}>
                Running with Standard User Privileges
              </div>
              <div style={{ fontSize: 12.5, color: 'var(--text-secondary)' }}>
                Dry-run previews and user-scoped configs work now, but trusting a ReFS Dev Drive,
                enabling Developer Mode, Long Paths, OpenSSH Agent, and WSL 2 require Administrator elevation.
              </div>
            </div>
          </div>
          <button type="button" className="btn btn--primary btn--sm" onClick={onRequestElevate}>
            <ShieldCheck size={14} aria-hidden="true" />
            Relaunch as Admin
          </button>
        </div>
      )}

      {/* Key Readiness Metrics */}
      <section className="grid-4" aria-label="Workstation summary metrics">
        <div className="metric-card">
          <div className="metric-label">
            <span>Host Workstation</span>
            <Laptop size={15} aria-hidden="true" />
          </div>
          <div className="metric-value" style={{ fontSize: 17 }}>
            {audit ? audit.osName.replace('Microsoft ', '') : 'Auditing...'}
          </div>
          <div className="metric-foot mono">
            {audit ? `${audit.hostname} · ${audit.username}` : 'Inspecting OS build'}
          </div>
        </div>

        <div className="metric-card">
          <div className="metric-label">
            <span>ReFS Dev Drive ({selectedDevDrive}:)</span>
            <HardDrive size={15} aria-hidden="true" />
          </div>
          <div className="metric-value" style={{ fontSize: 17 }}>
            {activeDrive
              ? activeDrive.isDevDrive
                ? activeDrive.isTrusted
                  ? 'Trusted ReFS'
                  : 'ReFS (Untrusted)'
                : `${activeDrive.fileSystem} Volume`
              : 'Not Detected'}
          </div>
          <div className="metric-foot tabular">
            {activeDrive
              ? `${activeDrive.freeGb.toFixed(1)} GB free of ${activeDrive.sizeGb.toFixed(0)} GB`
              : `Create ${selectedDevDrive}: in Windows Settings`}
          </div>
        </div>

        <div className="metric-card">
          <div className="metric-label">
            <span>Native CLI Coverage</span>
            <Terminal size={15} aria-hidden="true" />
          </div>
          <div className="metric-value tabular">
            {totalCount > 0 ? `${installedCount} / ${totalCount}` : '—'}
          </div>
          <progress
            className="fluent-progress"
            value={installedCount}
            max={Math.max(totalCount, 1)}
            aria-label="Installed native Windows tools"
          />
          <div className="metric-foot tabular">{coveragePct}% already present on PATH</div>
        </div>

        <div className="metric-card">
          <div className="metric-label">
            <span>WSL 2 &amp; Shared AI Agents</span>
            <Cpu size={15} aria-hidden="true" />
          </div>
          <div className="metric-value" style={{ fontSize: 17 }}>
            {audit?.wslDistros.length
              ? `${audit.wslDistros[0].name} (v${audit.wslDistros[0].version})`
              : 'WSL Not Installed'}
          </div>
          <div className="metric-foot">
            {audit
              ? `${audit.agentsMdExists ? 'AGENTS.md ready' : 'No AGENTS.md yet'} · ${audit.skillsCount} skill(s)`
              : 'Checking WSL & skills'}
          </div>
        </div>
      </section>

      {/* Primary Action Strip */}
      <div className="surface-card surface-card--compact" style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between', flexWrap: 'wrap', gap: 12 }}>
        <div>
          <div style={{ fontWeight: 600, fontSize: 14 }}>Ready to bootstrap your Windows 11 workstation?</div>
          <div style={{ fontSize: 12.5, color: 'var(--text-secondary)' }}>
            Start with a zero-change Dry-Run preview or customize profiles, runtimes, and target Dev Drive first.
          </div>
        </div>
        <div style={{ display: 'flex', gap: 8, flexWrap: 'wrap' }}>
          <button type="button" className="btn" onClick={onRefreshAudit} disabled={auditing}>
            <RefreshCw size={14} className={auditing ? 'spin' : undefined} aria-hidden="true" />
            {auditing ? 'Scanning...' : 'Re-scan System'}
          </button>
          <button type="button" className="btn" onClick={onGoConfigure}>
            Configure Stack
            <ArrowRight size={14} aria-hidden="true" />
          </button>
          <button type="button" className="btn btn--primary" onClick={onQuickDryRun}>
            <Play size={14} aria-hidden="true" />
            Preview Dry-Run
          </button>
        </div>
      </div>

      {/* Drives & Core System Readiness */}
      <div className="grid-2">
        <section className="surface-card" aria-labelledby="drives-heading">
          <div className="section-header">
            <div>
              <h2 id="drives-heading" className="section-title">
                Fixed Volumes &amp; ReFS Dev Drive
              </h2>
              <p className="section-desc">
                Select which drive hosts <code>Projects\</code>, <code>Tools\bin</code>, and 12 build caches.
              </p>
            </div>
          </div>

          {audit && audit.drives.length > 0 ? (
            <table className="data-table">
              <thead>
                <tr>
                  <th>Drive</th>
                  <th>FS</th>
                  <th>Free / Total</th>
                  <th>Status</th>
                  <th />
                </tr>
              </thead>
              <tbody>
                {audit.drives.map((drive) => {
                  const isSelected = drive.letter.toUpperCase() === selectedDevDrive.toUpperCase();
                  return (
                    <tr key={drive.letter}>
                      <td>
                        <strong className="mono">{drive.letter}:\</strong>{' '}
                        <span style={{ color: 'var(--text-secondary)', fontSize: 12 }}>
                          {drive.label || 'Local Disk'}
                        </span>
                      </td>
                      <td className="mono" style={{ fontSize: 12 }}>
                        {drive.fileSystem}
                      </td>
                      <td className="tabular" style={{ fontSize: 12 }}>
                        {drive.freeGb.toFixed(1)} / {drive.sizeGb.toFixed(0)} GB
                      </td>
                      <td>
                        {drive.isDevDrive && drive.isTrusted ? (
                          <StatusBadge tone="success" label="Trusted Dev Drive" />
                        ) : drive.isDevDrive ? (
                          <StatusBadge tone="warning" label="Untrusted Dev Drive" />
                        ) : drive.isRefs ? (
                          <StatusBadge tone="info" label="ReFS" />
                        ) : (
                          <StatusBadge tone="neutral" label="Standard" showIcon={false} />
                        )}
                      </td>
                      <td style={{ textAlign: 'right' }}>
                        <button
                          type="button"
                          className={`btn btn--sm ${isSelected ? 'btn--primary' : ''}`}
                          onClick={() => onSelectDevDrive(drive.letter)}
                        >
                          {isSelected ? 'Target' : 'Use'}
                        </button>
                      </td>
                    </tr>
                  );
                })}
              </tbody>
            </table>
          ) : (
            <p className="section-desc">No fixed drives reported yet. Run a system scan on Windows 11.</p>
          )}
        </section>

        <section className="surface-card" aria-labelledby="core-checks-heading">
          <div className="section-header">
            <div>
              <h2 id="core-checks-heading" className="section-title">
                Windows 11 Core Prerequisites
              </h2>
              <p className="section-desc">
                Foundation settings automated by steps 02 and 11.
              </p>
            </div>
          </div>

          <table className="data-table">
            <tbody>
              <tr>
                <td>Windows Developer Mode (Non-admin Symlinks)</td>
                <td style={{ textAlign: 'right' }}>
                  <StatusBadge
                    tone={audit?.developerMode ? 'success' : 'warning'}
                    label={audit?.developerMode ? 'Enabled' : 'Pending'}
                  />
                </td>
              </tr>
              <tr>
                <td>Win32 Long Paths (&gt;260 chars)</td>
                <td style={{ textAlign: 'right' }}>
                  <StatusBadge
                    tone={audit?.longPathsEnabled ? 'success' : 'warning'}
                    label={audit?.longPathsEnabled ? 'Enabled' : 'Pending'}
                  />
                </td>
              </tr>
              <tr>
                <td>OpenSSH Authentication Agent</td>
                <td style={{ textAlign: 'right' }}>
                  <StatusBadge
                    tone={audit?.sshAgentRunning ? 'success' : 'warning'}
                    label={audit?.sshAgentRunning ? 'Running' : 'Stopped'}
                  />
                </td>
              </tr>
              <tr>
                <td>WinGet Package Manager</td>
                <td style={{ textAlign: 'right' }}>
                  <StatusBadge
                    tone={audit?.wingetAvailable ? 'success' : 'danger'}
                    label={audit?.wingetVersion || (audit?.wingetAvailable ? 'Ready' : 'Missing')}
                  />
                </td>
              </tr>
              <tr>
                <td>PowerShell Runtime</td>
                <td style={{ textAlign: 'right' }}>
                  <StatusBadge
                    tone={audit?.powershellVersion ? 'info' : 'warning'}
                    label={audit?.powershellVersion ? `v${audit.powershellVersion}` : 'Detecting'}
                  />
                </td>
              </tr>
            </tbody>
          </table>
        </section>
      </div>

      {/* Detailed Tool Matrix (Native <details> accordions) */}
      <section className="surface-card" aria-labelledby="tool-matrix-heading">
        <div className="section-header" style={{ flexWrap: 'wrap' }}>
          <div>
            <h2 id="tool-matrix-heading" className="section-title">
              Detected Toolchain Inventory
            </h2>
            <p className="section-desc">
              Live scan of native Windows executables across all 12 bootstrap steps.
            </p>
          </div>
          <div style={{ display: 'flex', alignItems: 'center', gap: 8, flexWrap: 'wrap' }}>
            <input
              type="search"
              className="input"
              placeholder="Filter tools (e.g. kubectl, zed)..."
              value={search}
              onChange={(e) => setSearch(e.target.value)}
              style={{ width: 220 }}
              aria-label="Filter detected tools"
            />
            <div className="segmented" role="group" aria-label="Tool installation filter">
              {(['all', 'missing', 'installed'] as const).map((mode) => (
                <button
                  key={mode}
                  type="button"
                  className="segmented-btn"
                  aria-pressed={toolFilter === mode}
                  onClick={() => setToolFilter(mode)}
                >
                  {mode === 'all' ? 'All' : mode === 'missing' ? 'Missing' : 'Installed'}
                </button>
              ))}
            </div>
          </div>
        </div>

        <div style={{ display: 'flex', flexDirection: 'column', gap: 8 }}>
          {filteredToolsByCategory.map((group) => (
            <details key={group.category} className="fluent-details" open={group.category === 'Runtimes' || group.category === 'Editor & AI' || search.length > 0}>
              <summary>
                <ChevronDown size={15} className="chevron-icon" aria-hidden="true" />
                <span>{group.category}</span>
                <span className="nav-badge tabular" style={{ marginLeft: 'auto' }}>
                  {group.installed}/{group.total} installed
                </span>
              </summary>
              <div className="details-body">
                {group.items.length === 0 ? (
                  <p className="field-hint" style={{ margin: '10px 0 0' }}>
                    No tools match the active filter in this group.
                  </p>
                ) : (
                  <div className="tool-chip-row" style={{ marginTop: 12 }}>
                    {group.items.map((item) => (
                      <span
                        key={item.id}
                        className={`tool-chip ${item.installed ? 'tool-chip--installed' : ''}`}
                        title={`${item.label} (${item.componentName}) — ${item.installed ? 'Installed' : 'Not detected'}`}
                      >
                        {item.installed ? '●' : '○'} {item.label}
                      </span>
                    ))}
                  </div>
                )}
              </div>
            </details>
          ))}
        </div>
      </section>
    </div>
  );
}
