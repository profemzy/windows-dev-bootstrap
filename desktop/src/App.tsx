import { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import { RefreshCw, ShieldCheck } from 'lucide-react';
import { COMPONENTS, PROFILES } from './data/catalog';
import {
  auditSystem,
  cancelBootstrap,
  isTauriRuntime,
  relaunchAsAdmin,
  respondToPrompt,
  startBootstrap,
  subscribeRunnerEvents,
} from './services/bridge';
import {
  applyThemePreference,
  getStoredThemePreference,
} from './services/theme';
import type {
  BootstrapRunConfig,
  ComponentId,
  LogEvent,
  NavRoute,
  ProfileId,
  PromptEvent,
  RunFinishedEvent,
  StepStatus,
  SystemAudit,
  ThemePreference,
  ToastMessage,
} from './types/bootstrap';
import { Sidebar } from './components/Sidebar';
import { ConfirmDialog } from './components/ConfirmDialog';
import { ToastHost } from './components/ToastHost';
import { OverviewView } from './views/OverviewView';
import { ConfigureView } from './views/ConfigureView';
import { RunnerView } from './views/RunnerView';
import { PostInstallView } from './views/PostInstallView';
import { SettingsView } from './views/SettingsView';

const ROUTE_META: Record<NavRoute, { title: string; subtitle: string }> = {
  overview: {
    title: 'System Preflight',
    subtitle: 'Live inspection of Windows 11 core settings, ReFS Dev Drive, WSL 2, and installed CLIs.',
  },
  configure: {
    title: 'Configure Workstation Stack',
    subtitle: 'Choose a profile preset, toggle individual scripts, and tune Dev Drive, WSL 2, and runtimes.',
  },
  runner: {
    title: 'Bootstrap Runner',
    subtitle: 'Real-time streaming execution of Install-All.ps1 with per-step tracking and interactive prompts.',
  },
  'post-install': {
    title: 'Post-Install Setup Hub',
    subtitle: 'Configure WSL 2 mirrored networking, remote Docker SSH contexts, shared AGENTS.md, and CLI auth.',
  },
  settings: {
    title: 'Settings',
    subtitle: 'Appearance, script source path, UAC elevation, and verification commands.',
  },
};

function makeInitialStepStates(): Record<ComponentId, StepStatus> {
  const map = {} as Record<ComponentId, StepStatus>;
  for (const comp of COMPONENTS) {
    map[comp.id] = 'pending';
  }
  return map;
}

export default function App() {
  const [route, setRoute] = useState<NavRoute>('overview');
  const [theme, setTheme] = useState<ThemePreference>(() => getStoredThemePreference());
  const [audit, setAudit] = useState<SystemAudit | null>(null);
  const [auditing, setAuditing] = useState(false);

  const [config, setConfig] = useState<BootstrapRunConfig>({
    profile: 'full',
    components: COMPONENTS.map((c) => c.id),
    skip: [],
    devDrive: 'D',
    bundlePath: '',
    wslVersion: 2,
    distroName: 'Ubuntu-26.04',
    nodeVersion: 'lts',
    pythonVersion: '3.12',
    skipVcBuildTools: false,
    dryRun: true,
    nonInteractive: false,
    scriptRootOverride: null,
  });

  const [isRunning, setIsRunning] = useState(false);
  const [stepStates, setStepStates] = useState<Record<ComponentId, StepStatus>>(
    makeInitialStepStates,
  );
  const [logs, setLogs] = useState<LogEvent[]>([]);
  const [lastResult, setLastResult] = useState<RunFinishedEvent | null>(null);
  const [activePrompt, setActivePrompt] = useState<PromptEvent | null>(null);
  const [confirmApplyOpen, setConfirmApplyOpen] = useState(false);
  const [toasts, setToasts] = useState<ToastMessage[]>([]);

  const notify = useCallback(
    (tone: ToastMessage['tone'], title: string, detail?: string) => {
      const id = `${Date.now()}-${Math.random().toString(36).slice(2, 7)}`;
      setToasts((prev) => [...prev.slice(-3), { id, tone, title, detail }]);
      window.setTimeout(() => {
        setToasts((prev) => prev.filter((t) => t.id !== id));
      }, 4800);
    },
    [],
  );

  const dismissToast = useCallback((id: string) => {
    setToasts((prev) => prev.filter((t) => t.id !== id));
  }, []);

  const handleChangeTheme = useCallback((next: ThemePreference) => {
    setTheme(next);
    applyThemePreference(next);
  }, []);

  // Sync theme changes across tabs/windows
  useEffect(() => {
    applyThemePreference(theme);
    const onStorage = (e: StorageEvent) => {
      if (e.key === 'windev-color-scheme') {
        const next = getStoredThemePreference();
        setTheme(next);
        applyThemePreference(next);
      }
    };
    window.addEventListener('storage', onStorage);
    return () => window.removeEventListener('storage', onStorage);
  }, [theme]);

  const runAudit = useCallback(
    async (overridePath?: string | null) => {
      setAuditing(true);
      try {
        const pathToUse =
          overridePath !== undefined ? overridePath : config.scriptRootOverride;
        const result = await auditSystem(pathToUse);
        setAudit(result);
        // Auto-select detected ReFS Dev Drive on first scan if different from default
        const detectedDevDrive = result.drives.find((d) => d.isDevDrive);
        if (detectedDevDrive) {
          setConfig((prev) => ({
            ...prev,
            devDrive: prev.devDrive || detectedDevDrive.letter,
          }));
        }
      } catch (err) {
        notify('danger', 'System preflight failed', String(err));
      } finally {
        setAuditing(false);
      }
    },
    [config.scriptRootOverride, notify],
  );

  useEffect(() => {
    runAudit(null);
  }, []);

  const runAuditRef = useRef(runAudit);
  runAuditRef.current = runAudit;

  const runnerCallbacks = useMemo(
    () => ({
      onLog: (event: LogEvent) => {
        setLogs((prev) => {
          const next = [...prev, event];
          return next.length > 4000 ? next.slice(next.length - 4000) : next;
        });
      },
      onStep: (event: { stepId: ComponentId; status: StepStatus }) => {
        setStepStates((prev) => ({ ...prev, [event.stepId]: event.status }));
      },
      onPrompt: (event: PromptEvent) => {
        setActivePrompt(event);
      },
      onFinished: (event: RunFinishedEvent) => {
        setIsRunning(false);
        setActivePrompt(null);
        setLastResult(event);
        if (event.cancelled) {
          notify('warning', 'Bootstrap cancelled', 'You can safely re-run idempotently anytime.');
        } else if (event.success) {
          notify(
            'success',
            event.dryRun ? 'Dry-Run completed' : 'Bootstrap completed',
            `Finished in ${(event.durationMs / 1000).toFixed(1)}s.`,
          );
          if (!event.dryRun) {
            runAuditRef.current();
          }
        } else {
          notify(
            'danger',
            'Bootstrap finished with warnings/errors',
            `Exit code ${event.exitCode}. Inspect the log console for details.`,
          );
        }
      },
    }),
    [notify],
  );

  useEffect(() => {
    let cleanup: (() => void) | undefined;
    subscribeRunnerEvents(runnerCallbacks).then((unlisten) => {
      cleanup = unlisten;
    });
    return () => {
      if (cleanup) cleanup();
    };
  }, [runnerCallbacks]);

  // Compute whether current component selection matches a named profile
  const activeProfile: ProfileId = useMemo(() => {
    const selectedSorted = [...config.components].sort().join(',');
    for (const p of PROFILES) {
      if ([...p.components].sort().join(',') === selectedSorted) {
        return p.id;
      }
    }
    return 'custom';
  }, [config.components]);

  const handleSelectProfile = useCallback((profileId: Exclude<ProfileId, 'custom'>) => {
    const def = PROFILES.find((p) => p.id === profileId);
    if (!def) return;
    setConfig((prev) => ({
      ...prev,
      profile: profileId,
      components: [...def.components],
      skip: [],
    }));
  }, []);

  const handleToggleComponent = useCallback((id: ComponentId) => {
    setConfig((prev) => {
      const exists = prev.components.includes(id);
      const nextComponents = exists
        ? prev.components.filter((c) => c !== id)
        : COMPONENTS.map((c) => c.id).filter(
            (cid) => cid === id || prev.components.includes(cid),
          );
      return { ...prev, components: nextComponents };
    });
  }, []);

  const executeRun = useCallback(
    async (dryRun: boolean) => {
      if (isRunning) return;
      const runCfg: BootstrapRunConfig = { ...config, dryRun };
      setConfig(runCfg);
      setStepStates(makeInitialStepStates());
      setLogs([]);
      setLastResult(null);
      setIsRunning(true);
      setRoute('runner');

      try {
        await startBootstrap(runCfg, isTauriRuntime() ? undefined : runnerCallbacks);
      } catch (err) {
        setIsRunning(false);
        notify('danger', 'Could not launch bootstrap', String(err));
      }
    },
    [config, isRunning, notify, runnerCallbacks],
  );

  const handleRequestRun = useCallback(
    (dryRun: boolean) => {
      if (dryRun) {
        executeRun(true);
      } else {
        setConfirmApplyOpen(true);
      }
    },
    [executeRun],
  );

  const handlePromptAnswer = useCallback(
    async (accepted: boolean) => {
      setActivePrompt(null);
      try {
        await respondToPrompt(accepted);
      } catch (err) {
        notify('danger', 'Failed sending prompt response', String(err));
      }
    },
    [notify],
  );

  const handleCancelRun = useCallback(async () => {
    try {
      await cancelBootstrap();
    } catch (err) {
      notify('danger', 'Could not cancel run', String(err));
    }
  }, [notify]);

  const handleElevate = useCallback(async () => {
    try {
      await relaunchAsAdmin();
    } catch (err) {
      notify('warning', 'Administrator relaunch unavailable', String(err));
    }
  }, [notify]);

  const meta = ROUTE_META[route];

  return (
    <div className="app-shell">
      <Sidebar
        activeRoute={route}
        onNavigate={setRoute}
        selectedCount={config.components.length}
        isRunning={isRunning}
        audit={audit}
        onRequestElevate={handleElevate}
      />

      <div className="main-area">
        <header className="topbar">
          <div className="topbar-left">
            <h1 className="page-title">{meta.title}</h1>
            <p className="page-subtitle">{meta.subtitle}</p>
          </div>
          <div className="topbar-actions">
            {isTauriRuntime() && audit && !audit.isAdmin && (
              <button type="button" className="btn btn--sm" onClick={handleElevate}>
                <ShieldCheck size={14} aria-hidden="true" />
                Elevate
              </button>
            )}
            <button
              type="button"
              className="btn btn--sm"
              onClick={() => runAudit()}
              disabled={auditing}
            >
              <RefreshCw size={13} className={auditing ? 'spin' : undefined} aria-hidden="true" />
              {auditing ? 'Scanning' : 'Refresh'}
            </button>
          </div>
        </header>

        <main className="content-scroll">
          {route === 'overview' && (
            <OverviewView
              audit={audit}
              auditing={auditing}
              selectedDevDrive={config.devDrive}
              onSelectDevDrive={(letter) => {
                setConfig((prev) => ({ ...prev, devDrive: letter }));
                notify('info', `Target Dev Drive set to ${letter}:\\`);
              }}
              onRefreshAudit={() => runAudit()}
              onRequestElevate={handleElevate}
              onGoConfigure={() => setRoute('configure')}
              onQuickDryRun={() => handleRequestRun(true)}
            />
          )}

          {route === 'configure' && (
            <ConfigureView
              config={config}
              activeProfile={activeProfile}
              audit={audit}
              onSelectProfile={handleSelectProfile}
              onToggleComponent={handleToggleComponent}
              onSelectAll={() =>
                setConfig((prev) => ({
                  ...prev,
                  profile: 'full',
                  components: COMPONENTS.map((c) => c.id),
                }))
              }
              onSelectNone={() =>
                setConfig((prev) => ({
                  ...prev,
                  components: [],
                }))
              }
              onUpdateConfig={(patch) => setConfig((prev) => ({ ...prev, ...patch }))}
              onStartRun={handleRequestRun}
              onNotify={notify}
            />
          )}

          {route === 'runner' && (
            <RunnerView
              config={config}
              isRunning={isRunning}
              stepStates={stepStates}
              logs={logs}
              lastResult={lastResult}
              onStartRun={handleRequestRun}
              onCancelRun={handleCancelRun}
              onClearLogs={() => setLogs([])}
              onReaudit={() => runAudit()}
              onNotify={notify}
            />
          )}

          {route === 'post-install' && (
            <PostInstallView
              distroName={config.distroName}
              username={audit?.username || 'dev'}
              onNotify={notify}
            />
          )}

          {route === 'settings' && (
            <SettingsView
              theme={theme}
              onChangeTheme={handleChangeTheme}
              scriptRootOverride={config.scriptRootOverride}
              onChangeScriptRoot={(path) => {
                setConfig((prev) => ({ ...prev, scriptRootOverride: path }));
                runAudit(path);
              }}
              audit={audit}
              onRequestElevate={handleElevate}
              onNotify={notify}
            />
          )}
        </main>
      </div>

      {/* Confirmation dialog before live (non-dry-run) installation */}
      <ConfirmDialog
        open={confirmApplyOpen}
        title="Apply Windows 11 Bootstrap Changes?"
        body={`This will execute ${config.components.length} idempotent bootstrap step(s) targeting Dev Drive ${config.devDrive}:\\ and WSL ${config.wslVersion} (${config.distroName}). Existing configs are backed up or updated non-destructively via managed blocks.`}
        confirmLabel="Apply Changes"
        cancelLabel="Cancel"
        onConfirm={() => {
          setConfirmApplyOpen(false);
          executeRun(false);
        }}
        onCancel={() => setConfirmApplyOpen(false)}
      />

      {/* Interactive PowerShell prompt dialog (bridged via @@WINDEV_PROMPT@@) */}
      <ConfirmDialog
        open={activePrompt !== null}
        title="Bootstrap Action Confirmation"
        body={activePrompt?.prompt ?? ''}
        confirmLabel="Yes, Continue"
        cancelLabel="No, Skip"
        lightDismiss={false}
        onConfirm={() => handlePromptAnswer(true)}
        onCancel={() => handlePromptAnswer(false)}
      />

      <ToastHost toasts={toasts} onDismiss={dismissToast} />
    </div>
  );
}
