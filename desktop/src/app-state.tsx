import { createContext, use, useCallback, useEffect, useMemo, useRef, useState, type ReactNode } from 'react';
import { isOtherUser, readAudit, withoutLinux, type Audit } from './core/audit';
import { loadCatalogs, type Catalog, type Catalogs, type ToolsIn } from './core/catalog';
import type { Proposal } from './core/assistant/proposal';
import type { RunOptions } from './core/command';
import { DEFAULT_CONFIG, moveTools, normalise, restoreSetup, type SetupConfig } from './core/config';
import { auditTarget, distroChoice } from './core/distro';
import { LogStore } from './core/logs';
import { afterRun, restorePending, stillPending, type Boot, type PendingRestart } from './core/restart';
import { NO_RUN, reduceRun, type RunState } from './core/run';
import { resolveSelection, type Selection } from './core/selection';
import type { Backend, Connection, Source, Startup } from './services/backend';

export type Route = 'home' | 'setup' | 'run' | 'next' | 'settings';
export const SETUP_STEPS = ['role', 'tools', 'options', 'review'] as const;
export type SetupStep = (typeof SETUP_STEPS)[number];

export interface Toast {
  id: number;
  tone: 'success' | 'warning' | 'danger' | 'info';
  title: string;
  detail?: string;
}

/** "Describe your work". Never saved: the text can be private, and only the setup it led to matters later. */
export interface Assistant {
  description: string;
  /** The suggestions on screen, if any. */
  open: {
    suggested: Proposal;
    /** With the user's own ticks and answers. */
    current: Proposal;
    /** Ids that the last change touched. */
    changed: string[];
    /** Names in a pasted answer that are not in the catalog. */
    dropped: string[];
  } | null;
  /** The setup before and after the suggestions were used. */
  undo: { before: SetupConfig; applied: SetupConfig } | null;
}

/** Saved between launches, and handed to the elevated app. */
interface Draft {
  config: SetupConfig;
  route: Route;
  step: SetupStep;
  restart: PendingRestart | null;
}

export interface App {
  backend: Backend;
  startup: Startup;
  source: Source;
  setSource: (source: Source) => void;
  /** Null when the setup scripts are missing or damaged. */
  catalogs: Catalogs | null;
  /** The one for where the tools go now. */
  catalog: Catalog | null;

  config: SetupConfig;
  setConfig: (update: (config: SetupConfig) => SetupConfig) => void;
  setToolsIn: (toolsIn: ToolsIn) => void;
  selection: Selection | null;

  assistant: Assistant;
  setAssistant: (change: Partial<Assistant>) => void;
  /** The user's own model. Null: none, which is the normal case, or it belongs to another account. */
  connection: Connection | null;
  setConnection: (connection: Connection | null) => void;

  route: Route;
  go: (route: Route, step?: SetupStep) => void;
  step: SetupStep;
  /** Setup is not finished: Windows has to restart, or it has and some items are left. */
  restart: PendingRestart | null;
  /** Elevated with an account other than the one signed in to Windows. */
  otherUser: boolean;
  /** Elevated, and the first check has not said yet with which account. */
  accountUnknown: boolean;

  audit: Audit | null;
  auditing: boolean;
  auditError: string | null;
  refreshAudit: () => void;

  run: RunState;
  /** The setup the current or last run was started with. Null after the page was reloaded. */
  runConfig: SetupConfig | null;
  logs: LogStore;
  startRun: (config: SetupConfig, options: RunOptions) => Promise<void>;
  restartAsAdmin: () => Promise<void>;

  toasts: Toast[];
  notify: (tone: Toast['tone'], title: string, detail?: string) => void;
  dismiss: (id: number) => void;
  /** Runs a task and shows its error, if any. True when it succeeded. */
  attempt: (failure: string, task: () => Promise<unknown>) => Promise<boolean>;
}

const Context = createContext<App | null>(null);

export function useApp(): App {
  const app = use(Context);
  if (!app) throw new Error('useApp needs an AppProvider');
  return app;
}

/** For pages that are only shown when the catalog is loaded. */
export function useCatalog(): { catalog: Catalog; catalogs: Catalogs; selection: Selection } {
  const { catalog, catalogs, selection } = useApp();
  if (!catalog || !catalogs || !selection) throw new Error('The catalog is not loaded');
  return { catalog, catalogs, selection };
}

export const errorText = (error: unknown) => (error instanceof Error ? error.message : String(error));

function tryCatalogs(source: Source): { catalogs: Catalogs | null; error: string | null } {
  if (!source.catalog) return { catalogs: null, error: source.error };
  try {
    return { catalogs: loadCatalogs(source.catalog), error: null };
  } catch (e) {
    return { catalogs: null, error: errorText(e) };
  }
}

interface Restored {
  draft: Draft;
  /** Ids in the draft that the catalog no longer has. */
  dropped: string[];
}

function restoreDraft(raw: unknown, catalogs: Catalogs | null, resumed: boolean, boot: Boot): Restored {
  const saved = (typeof raw === 'object' && raw !== null ? raw : {}) as Partial<Draft>;
  const { config, dropped } = catalogs ? restoreSetup(saved.config, catalogs) : { config: { ...DEFAULT_CONFIG }, dropped: [] };
  const restart = restorePending(saved.restart, boot);
  const step = SETUP_STEPS.find((s) => s === saved.step) ?? 'role';
  const draft: Draft = resumed ? { config, route: 'setup', step, restart } : { config, route: 'home', step: 'role', restart };
  return { draft, dropped };
}

interface ProviderProps {
  backend: Backend;
  startup: Startup;
  source: Source;
  children: ReactNode;
}

export function AppProvider({ backend, startup, source: firstSource, children }: ProviderProps) {
  const [source, setSourceState] = useState(firstSource);
  const { catalogs, error: catalogError } = useMemo(() => tryCatalogs(source), [source]);

  const [launched] = useState(() => Date.now());
  /** Windows' uptime now. */
  const boot = useCallback((): Boot => {
    const now = Date.now();
    return { now, uptimeMs: startup.uptimeMs + (now - launched) };
  }, [startup, launched]);
  const [restored] = useState(() => restoreDraft(startup.draft, catalogs, startup.resumed, boot()));
  const [draft, setDraft] = useState(restored.draft);
  const [assistant, setAssistantState] = useState<Assistant>({ description: '', open: null, undo: null });
  const [connection, setConnection] = useState<Connection | null>(null);
  const [audit, setAudit] = useState<Audit | null>(null);
  const [auditing, setAuditing] = useState(false);
  const [auditError, setAuditError] = useState<string | null>(null);
  const [run, setRun] = useState<RunState>(NO_RUN);
  const [runConfig, setRunConfig] = useState<SetupConfig | null>(null);
  const [logs] = useState(() => new LogStore());
  const [toasts, setToasts] = useState<Toast[]>([]);
  const nextToast = useRef(0);

  const dismiss = useCallback((id: number) => setToasts((list) => list.filter((t) => t.id !== id)), []);
  const notify = useCallback<App['notify']>(
    (tone, title, detail) => {
      const id = (nextToast.current += 1);
      setToasts((list) => [...list.slice(-2), { id, tone, title, detail }]);
      // Errors stay until they are read.
      if (tone !== 'danger') setTimeout(() => dismiss(id), 6000);
    },
    [dismiss],
  );
  const attempt = useCallback<App['attempt']>(
    async (failure, task) => {
      try {
        await task();
        return true;
      } catch (e) {
        notify('danger', failure, errorText(e));
        return false;
      }
    },
    [notify],
  );

  const { config, route, step } = draft;
  const catalog = catalogs?.[config.toolsIn] ?? null;
  const selection = useMemo(() => (catalog ? resolveSelection(catalog, config) : null), [catalog, config]);

  // Only the newest check counts: an older one may describe the PC before an install, or another distribution.
  const auditRun = useRef(0);
  const [target, setTarget] = useState(() => auditTarget(config) ?? { toolsIn: config.toolsIn, distroName: 'auto' });
  const latest = useRef(target);
  const refreshAudit = useCallback(async () => {
    const id = (auditRun.current += 1);
    setAuditing(true);
    try {
      const result = readAudit(await backend.audit(latest.current));
      if (id !== auditRun.current) return;
      setAudit(result);
      setAuditError(null);
    } catch (e) {
      if (id !== auditRun.current) return;
      setAudit(null);
      setAuditError(errorText(e));
    } finally {
      if (id === auditRun.current) setAuditing(false);
    }
  }, [backend]);

  useEffect(() => {
    latest.current = target;
    if (catalogs) void refreshAudit();
  }, [catalogs, target, refreshAudit]);

  // The tools go somewhere else. What was found in the last distribution says nothing about the new one.
  useEffect(() => {
    const next = auditTarget(config);
    if (!next || (next.toolsIn === target.toolsIn && next.distroName === target.distroName)) return;
    // A name is typed letter by letter, and each check can start a distribution.
    const timer = setTimeout(
      () => {
        setAudit((a) => a && withoutLinux(a));
        setTarget(next);
      },
      next.toolsIn === target.toolsIn ? 600 : 0,
    );
    return () => clearTimeout(timer);
  }, [config, target]);

  useEffect(() => {
    let current = true;
    void backend.followRun((events) => {
      if (!current) return;
      logs.push(events);
      setRun((state) => reduceRun(state, events));
    });
    return () => {
      current = false;
    };
  }, [backend, logs]);

  // The model of an administrator's account must not get the text of the person who is signed in.
  const otherUser = isOtherUser(audit, startup.previousUser);
  const accountUnknown = startup.isAdmin && !otherUser && audit === null && auditError === null && catalogs !== null;
  const ownAccount = !otherUser && !accountUnknown;
  useEffect(() => {
    if (!ownAccount) return setConnection(null);
    let current = true;
    // Without it the app works as before, and Settings shows that nothing is connected.
    void backend.assistantStatus().then(
      (status) => current && setConnection(status),
      () => {},
    );
    return () => {
      current = false;
    };
  }, [backend, ownAccount]);

  const tellDropped = useCallback(
    (dropped: string[]) => {
      if (dropped.length > 0) notify('warning', 'Your saved setup was adjusted', `No longer available: ${dropped.join(', ')}. The rest is unchanged.`);
    },
    [notify],
  );
  const told = useRef(false);
  useEffect(() => {
    if (told.current) return;
    told.current = true;
    tellDropped(restored.dropped);
  }, [restored, tellDropped]);

  useEffect(() => {
    if (run.phase === 'finished') setDraft((d) => ({ ...d, restart: afterRun(d.restart, run, boot()) }));
  }, [run, boot]);

  const finishedInstall = run.phase === 'finished' && !run.dryRun ? run.startedAt : null;
  useEffect(() => {
    if (finishedInstall !== null) void refreshAudit();
  }, [finishedInstall, refreshAudit]);

  useEffect(() => {
    const timer = setTimeout(() => void backend.saveDraft(draft).catch(() => {}), 400);
    return () => clearTimeout(timer);
  }, [backend, draft]);

  // Until one of several distributions is chosen, what the check found in one of them is not about this setup.
  const shownAudit = useMemo(
    () => (audit && selection && distroChoice(audit, config, selection).problem ? withoutLinux(audit) : audit),
    [audit, config, selection],
  );

  const restart = useMemo(() => stillPending(draft.restart, selection?.items ?? []), [draft.restart, selection]);

  const go = useCallback<App['go']>((nextRoute, nextStep) => {
    setDraft((d) => ({ ...d, route: nextRoute, step: nextStep ?? d.step }));
  }, []);

  const app: App = {
    backend,
    startup,
    source: catalogError ? { ...source, error: catalogError } : source,
    setSource: (next) => {
      const { catalogs: nextCatalogs } = tryCatalogs(next);
      // A folder that does not work must not cost the user their choices.
      if (nextCatalogs) {
        const { config: kept, dropped } = restoreSetup(config, nextCatalogs);
        setDraft((d) => ({ ...d, config: kept }));
        // The suggestions belong to the old list of tools.
        setAssistantState((a) => ({ ...a, open: null, undo: null }));
        tellDropped(dropped);
      }
      setAudit(null);
      setSourceState(next);
    },
    catalogs,
    catalog,
    config,
    setConfig: (update) => setDraft((d) => ({ ...d, config: update(d.config) })),
    setToolsIn: (next) => {
      if (next === config.toolsIn) return;
      setDraft((d) => ({ ...d, config: moveTools(d.config, next) }));
      // Suggestions on screen may name tools that the other place does not offer.
      setAssistantState((a) => ({ ...a, open: null }));
    },
    selection,
    assistant,
    setAssistant: (change) => setAssistantState((a) => ({ ...a, ...change })),
    connection: ownAccount ? connection : null,
    setConnection,
    route,
    go,
    step,
    restart,
    otherUser,
    accountUnknown,
    audit: shownAudit,
    auditing,
    auditError,
    refreshAudit: () => void refreshAudit(),
    run,
    runConfig,
    logs,
    startRun: async (next, options) => {
      const clean = normalise(next);
      const started = await attempt('Setup could not start', () => backend.startRun(clean, options));
      if (started) {
        setRunConfig(clean);
        go('run');
      }
    },
    restartAsAdmin: async () => {
      await attempt('The app could not restart as administrator', async () => {
        const next: Draft = { ...draft, config: normalise(config), route: 'setup', step: 'review' };
        const accepted = await backend.restartAsAdmin(next);
        if (!accepted) notify('info', 'Still running without administrator rights', 'Windows did not get your permission.');
      });
    },
    toasts,
    notify,
    dismiss,
    attempt,
  };
  return <Context value={app}>{children}</Context>;
}
