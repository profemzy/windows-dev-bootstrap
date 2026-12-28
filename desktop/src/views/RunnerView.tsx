import { useEffect, useMemo, useRef, useState } from 'react';
import {
  CheckCircle2,
  Circle,
  Copy,
  Download,
  Loader2,
  MinusCircle,
  Play,
  RefreshCw,
  Sparkles,
  Square,
  Trash2,
  XCircle,
} from 'lucide-react';
import { COMPONENTS } from '../data/catalog';
import type {
  BootstrapRunConfig,
  ComponentId,
  LogEvent,
  LogLevel,
  RunFinishedEvent,
  StepStatus,
} from '../types/bootstrap';
import { StatusBadge } from '../components/StatusBadge';

interface RunnerViewProps {
  config: BootstrapRunConfig;
  isRunning: boolean;
  stepStates: Record<ComponentId, StepStatus>;
  logs: LogEvent[];
  lastResult: RunFinishedEvent | null;
  onStartRun: (dryRun: boolean) => void;
  onCancelRun: () => void;
  onClearLogs: () => void;
  onReaudit: () => void;
  onNotify: (tone: 'info' | 'success' | 'warning' | 'danger', title: string, detail?: string) => void;
}

export function RunnerView({
  config,
  isRunning,
  stepStates,
  logs,
  lastResult,
  onStartRun,
  onCancelRun,
  onClearLogs,
  onReaudit,
  onNotify,
}: RunnerViewProps) {
  const [selectedStepFilter, setSelectedStepFilter] = useState<ComponentId | null>(null);
  const [levelFilter, setLevelFilter] = useState<'all' | 'warn-error'>('all');
  const [search, setSearch] = useState('');
  const [autoScroll, setAutoScroll] = useState(true);
  const logContainerRef = useRef<HTMLDivElement | null>(null);

  const selectedSet = useMemo(() => new Set(config.components), [config.components]);

  const progressStats = useMemo(() => {
    const targeted = COMPONENTS.filter((c) => selectedSet.has(c.id));
    const completed = targeted.filter((c) => {
      const s = stepStates[c.id];
      return s === 'done' || s === 'failed';
    }).length;
    const failed = targeted.filter((c) => stepStates[c.id] === 'failed').length;
    return {
      total: targeted.length,
      completed,
      failed,
    };
  }, [selectedSet, stepStates]);

  const filteredLogs = useMemo(() => {
    const q = search.trim().toLowerCase();
    return logs.filter((entry) => {
      if (selectedStepFilter && entry.stepId !== selectedStepFilter) return false;
      if (levelFilter === 'warn-error' && entry.level !== 'warn' && entry.level !== 'error') {
        return false;
      }
      if (q && !entry.line.toLowerCase().includes(q)) return false;
      return true;
    });
  }, [logs, selectedStepFilter, levelFilter, search]);

  useEffect(() => {
    if (!autoScroll || !logContainerRef.current) return;
    logContainerRef.current.scrollTop = logContainerRef.current.scrollHeight;
  }, [filteredLogs, autoScroll]);

  function getLogClass(level: LogLevel): string {
    switch (level) {
      case 'success':
        return 'log-text--success';
      case 'warn':
        return 'log-text--warn';
      case 'error':
        return 'log-text--error';
      case 'dryrun':
        return 'log-text--dryrun';
      case 'info':
        return 'log-text--info';
      default:
        return 'log-text--plain';
    }
  }

  async function handleCopyLogs() {
    const text = filteredLogs.map((l) => `[${l.timestamp}] ${l.line}`).join('\n');
    try {
      await navigator.clipboard.writeText(text);
      onNotify('success', 'Copied log output', `${filteredLogs.length} lines copied to clipboard.`);
    } catch {
      onNotify('warning', 'Clipboard unavailable', 'Unable to copy log lines.');
    }
  }

  function handleExportLog() {
    const text = logs.map((l) => `[${l.timestamp}] ${l.line}`).join('\n');
    const blob = new Blob([text], { type: 'text/plain;charset=utf-8' });
    const url = URL.createObjectURL(blob);
    const a = document.createElement('a');
    a.href = url;
    a.download = `windev-bootstrap-${new Date().toISOString().slice(0, 19).replace(/[:T]/g, '-')}.log`;
    a.click();
    URL.revokeObjectURL(url);
  }

  function renderStepIcon(status: StepStatus) {
    switch (status) {
      case 'running':
        return <Loader2 size={15} className="spin" style={{ color: 'var(--accent)', flexShrink: 0 }} />;
      case 'done':
        return <CheckCircle2 size={15} style={{ color: 'var(--success)', flexShrink: 0 }} />;
      case 'failed':
        return <XCircle size={15} style={{ color: 'var(--danger)', flexShrink: 0 }} />;
      case 'skipped':
        return <MinusCircle size={15} style={{ color: 'var(--text-tertiary)', flexShrink: 0 }} />;
      default:
        return <Circle size={14} style={{ color: 'var(--text-tertiary)', flexShrink: 0 }} />;
    }
  }

  return (
    <div className="page-container">
      {/* Execution Control Header */}
      <section className="surface-card">
        <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between', flexWrap: 'wrap', gap: 12 }}>
          <div>
            <div style={{ display: 'flex', alignItems: 'center', gap: 8 }}>
              <h2 className="section-title" style={{ margin: 0 }}>
                Bootstrap Execution Engine
              </h2>
              {isRunning ? (
                <StatusBadge
                  tone="info"
                  label={config.dryRun ? 'Dry-Run Running' : 'Applying Stack'}
                />
              ) : lastResult ? (
                lastResult.cancelled ? (
                  <StatusBadge tone="warning" label="Cancelled" />
                ) : lastResult.success ? (
                  <StatusBadge
                    tone="success"
                    label={lastResult.dryRun ? 'Dry-Run Verified' : 'Completed'}
                  />
                ) : (
                  <StatusBadge tone="danger" label={`Exit Code ${lastResult.exitCode}`} />
                )
              ) : (
                <StatusBadge tone="neutral" label="Idle" showIcon={false} />
              )}
            </div>
            <p className="section-desc tabular">
              Target: {config.components.length} step(s) · Dev Drive {config.devDrive}:\ · WSL {config.wslVersion} ({config.distroName})
              {lastResult && !isRunning
                ? ` · Last run finished in ${(lastResult.durationMs / 1000).toFixed(1)}s`
                : ''}
            </p>
          </div>

          <div style={{ display: 'flex', gap: 8, flexWrap: 'wrap' }}>
            {isRunning ? (
              <button type="button" className="btn btn--danger" onClick={onCancelRun}>
                <Square size={13} aria-hidden="true" />
                Stop Run
              </button>
            ) : (
              <>
                <button type="button" className="btn" onClick={onReaudit}>
                  <RefreshCw size={14} aria-hidden="true" />
                  Re-audit
                </button>
                <button
                  type="button"
                  className="btn"
                  disabled={config.components.length === 0}
                  onClick={() => onStartRun(true)}
                >
                  <Sparkles size={14} aria-hidden="true" />
                  Dry-Run
                </button>
                <button
                  type="button"
                  className="btn btn--primary"
                  disabled={config.components.length === 0}
                  onClick={() => onStartRun(false)}
                >
                  <Play size={14} aria-hidden="true" />
                  Apply Changes
                </button>
              </>
            )}
          </div>
        </div>

        <div style={{ marginTop: 14, display: 'flex', flexDirection: 'column', gap: 6 }}>
          <div style={{ display: 'flex', justifyContent: 'space-between', fontSize: 12, color: 'var(--text-secondary)' }}>
            <span role="status" aria-live="polite">
              {isRunning
                ? `Executing step ${Math.min(progressStats.completed + 1, progressStats.total)} of ${progressStats.total}...`
                : progressStats.completed > 0
                  ? `Finished ${progressStats.completed} of ${progressStats.total} steps${progressStats.failed > 0 ? ` (${progressStats.failed} failed)` : ''}.`
                  : 'Press Dry-Run to preview safely, or Apply Changes to install and configure.'}
            </span>
            <span className="tabular mono">
              {progressStats.completed}/{progressStats.total}
            </span>
          </div>
          <progress
            className="fluent-progress"
            value={
              isRunning && progressStats.completed === 0
                ? undefined
                : progressStats.completed
            }
            max={Math.max(progressStats.total, 1)}
            aria-label="Bootstrap progress"
          />
        </div>
      </section>

      {/* Split Step Rail + Live Terminal */}
      <div className="runner-grid">
        <section className="surface-card surface-card--compact" aria-label="Bootstrap steps">
          <div className="section-header" style={{ marginBottom: 10 }}>
            <h3 className="section-title" style={{ fontSize: 13.5 }}>
              Pipeline Steps
            </h3>
            {selectedStepFilter && (
              <button
                type="button"
                className="btn btn--subtle btn--sm"
                onClick={() => setSelectedStepFilter(null)}
              >
                Show all logs
              </button>
            )}
          </div>

          <div className="step-rail">
            {COMPONENTS.map((comp) => {
              const status: StepStatus = !selectedSet.has(comp.id)
                ? 'skipped'
                : stepStates[comp.id] ?? 'pending';
              const active = selectedStepFilter === comp.id;
              return (
                <button
                  key={comp.id}
                  type="button"
                  className="step-rail-item"
                  data-status={status}
                  data-active={active ? 'true' : 'false'}
                  onClick={() => setSelectedStepFilter(active ? null : comp.id)}
                >
                  {renderStepIcon(status)}
                  <span className="mono" style={{ fontSize: 11, color: 'var(--text-tertiary)' }}>
                    {comp.stepNumber}
                  </span>
                  <span className="step-rail-name">{comp.shortName}</span>
                  <span style={{ fontSize: 11, textTransform: 'capitalize', color: 'var(--text-tertiary)' }}>
                    {status}
                  </span>
                </button>
              );
            })}
          </div>
        </section>

        <section className="terminal-panel" aria-label="Live execution logs">
          <div className="terminal-toolbar">
            <div style={{ display: 'flex', alignItems: 'center', gap: 8, flexWrap: 'wrap' }}>
              <input
                type="search"
                className="terminal-search"
                placeholder="Search output..."
                value={search}
                onChange={(e) => setSearch(e.target.value)}
                aria-label="Search execution logs"
              />
              <button
                type="button"
                className="btn btn--sm"
                onClick={() => setLevelFilter(levelFilter === 'all' ? 'warn-error' : 'all')}
                style={{
                  background:
                    levelFilter === 'warn-error'
                      ? 'rgba(248, 210, 76, 0.2)'
                      : 'rgba(255, 255, 255, 0.08)',
                  color: levelFilter === 'warn-error' ? '#f8d24c' : '#e2e8f0',
                  borderColor: 'rgba(255, 255, 255, 0.14)',
                }}
              >
                {levelFilter === 'warn-error' ? 'Warnings & Errors Only' : 'All Levels'}
              </button>
              <label
                style={{
                  display: 'inline-flex',
                  alignItems: 'center',
                  gap: 6,
                  fontSize: 12,
                  color: '#cbd5e1',
                  cursor: 'pointer',
                }}
              >
                <input
                  type="checkbox"
                  checked={autoScroll}
                  onChange={(e) => setAutoScroll(e.target.checked)}
                />
                Auto-scroll
              </label>
            </div>

            <div style={{ display: 'flex', gap: 6 }}>
              <button
                type="button"
                className="btn btn--sm"
                onClick={handleCopyLogs}
                disabled={filteredLogs.length === 0}
                style={{ background: 'rgba(255,255,255,0.08)', color: '#e2e8f0', borderColor: 'rgba(255,255,255,0.14)' }}
              >
                <Copy size={12} aria-hidden="true" />
                Copy
              </button>
              <button
                type="button"
                className="btn btn--sm"
                onClick={handleExportLog}
                disabled={logs.length === 0}
                style={{ background: 'rgba(255,255,255,0.08)', color: '#e2e8f0', borderColor: 'rgba(255,255,255,0.14)' }}
              >
                <Download size={12} aria-hidden="true" />
                Export
              </button>
              <button
                type="button"
                className="btn btn--sm"
                onClick={onClearLogs}
                disabled={logs.length === 0 || isRunning}
                style={{ background: 'rgba(255,255,255,0.08)', color: '#e2e8f0', borderColor: 'rgba(255,255,255,0.14)' }}
              >
                <Trash2 size={12} aria-hidden="true" />
                Clear
              </button>
            </div>
          </div>

          <div ref={logContainerRef} className="terminal-body">
            {filteredLogs.length === 0 ? (
              <div style={{ color: '#7b8aa1', paddingTop: 12 }}>
                {logs.length === 0
                  ? 'No output yet. Start a Dry-Run or Apply Changes to stream real-time PowerShell output here.'
                  : 'No log lines match the active step or search filter.'}
              </div>
            ) : (
              filteredLogs.map((entry, idx) => (
                <div key={`${entry.timestamp}-${idx}`} className="log-line">
                  <span className="log-ts">{entry.timestamp}</span>
                  <span className={getLogClass(entry.level)}>{entry.line}</span>
                </div>
              ))
            )}
          </div>
        </section>
      </div>
    </div>
  );
}
