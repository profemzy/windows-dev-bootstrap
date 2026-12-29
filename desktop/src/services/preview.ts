/** Sample data for the browser preview. Desktop builds do not contain this file: see __PREVIEW__ in main.tsx. */
import rawCatalog from '../../../config/catalog.json';
import { matchWords } from '../core/assistant/words';
import { loadCatalogs, type ToolsIn } from '../core/catalog';
import { LINUX_STEP, stepOf, type RunEvent } from '../core/run';
import { resolveSelection } from '../core/selection';
import type { Backend, Connection, DockerContext, UserFile } from './backend';

const catalogs = loadCatalogs(rawCatalog);
const wait = (ms: number) => new Promise((resolve) => setTimeout(resolve, ms));

/**
 * For trying out situations: `?fast` runs quickly, `?fresh` is an administrator on a new PC that needs a restart,
 * `?other-user` is elevated with another account, `?several` has more than one Ubuntu, `?no-vm` has virtualization
 * turned off, and `?restarted` pretends that Windows restarted. `?model` has a connected AI model, `?model=slow` a slow
 * one and `?model=fail` one that does not answer. `?two-local` runs two model servers on this PC.
 */
const scenario = new URLSearchParams(location.search);
const OTHER = scenario.has('other-user');
const FRESH = scenario.has('fresh');
const ADMIN = FRESH || OTHER;

const INSTALLED = new Set(
  FRESH ? [] : 'git powershell-7 windows-terminal ripgrep fd fzf jq gh docker-cli kubectl vscode node mise wsl wsl-distro long-paths show-file-extensions azure-cli argocd'.split(' '),
);
const UNKNOWN = new Set(['nerd-font', 'terminal-font', 'wsl-toolset']);

/** What the last run put into Linux, whether that has a password, and which distribution there is. */
const inLinux = new Set(['ripgrep', 'jq', 'gh']);
const hasDistro = !FRESH;
let passwordSet = false;

const stateOf = (id: string, side: ToolsIn, requiresAdmin = false) => {
  if (UNKNOWN.has(id) || (OTHER && (side === 'wsl' || !requiresAdmin))) return 'unknown';
  return (side === 'wsl' ? hasDistro && inLinux.has(id) : INSTALLED.has(id)) ? 'installed' : 'missing';
};
const makeAudit = (toolsIn: ToolsIn) => ({
  schemaVersion: 1,
  system: {
    osName: 'Windows 11 Pro',
    osVersion: '10.0.26200',
    build: 26200,
    architecture: 'x64',
    hostname: 'SAMPLE-PC',
    username: 'sample',
    isAdmin: ADMIN,
    elevatedAsOtherUser: OTHER,
    powershellVersion: '5.1.26100.1',
    wingetVersion: 'v1.12.350',
    developerMode: false,
    longPaths: true,
    sshAgentRunning: null,
    rebootPending: false,
    drives: [
      { letter: 'C', label: 'Windows', fileSystem: 'NTFS', sizeGb: 476, freeGb: 268, isDevDrive: false, isTrusted: false },
      { letter: 'E', label: 'Dev', fileSystem: 'ReFS', sizeGb: 200, freeGb: 188, isDevDrive: true, isTrusted: true },
    ],
    wsl: {
      available: true,
      virtualization: !scenario.has('no-vm'),
      policyBlocked: false,
      defaultUser: toolsIn === 'wsl' && hasDistro ? 'sample' : null,
      passwordSet: toolsIn === 'wsl' && hasDistro ? passwordSet : null,
      systemd: null,
      distros: (scenario.has('several') ? ['Ubuntu-26.04', 'Ubuntu-24.04', 'Debian'] : hasDistro ? ['Ubuntu-26.04'] : []).map((name, i) => ({ name, state: 'Stopped', version: 2, isDefault: i === 0, isUbuntu: name !== 'Debian' })),
    },
  },
  items: catalogs[toolsIn].items.flatMap((i) => i.sides.map((side) => ({ id: i.id, side, status: stateOf(i.id, side, i.requiresAdmin), version: null, path: null }))),
});

let follow: (events: RunEvent[]) => void = () => {};
let history: RunEvent[] = [];
let stopped = false;
let answer: ((accepted: boolean) => void) | null = null;
let running = false;

function emit(...events: RunEvent[]) {
  history.push(...events);
  follow(events);
}

/** A run that shows every state: finished, already there, failed, needs an administrator, and a question. */
async function play(config: Parameters<Backend['startRun']>[0], { mode, dryRun, unattended }: Parameters<Backend['startRun']>[1]) {
  running = true;
  stopped = false;
  history = [];
  const started = Date.now();
  const catalog = catalogs[config.toolsIn];
  const selection = resolveSelection(catalog, config);
  const items = selection.items.flatMap((id) => catalog.item.get(id)!.sides.map((side) => ({ ...catalog.item.get(id)!, side })));
  const steps = [...selection.components, LINUX_STEP].filter((step) => (config.toolsIn === 'windows' && step !== LINUX_STEP) || items.some((i) => stepOf(i) === step));
  const counts: Record<string, number> = {};
  const speed = scenario.has('fast') ? 0.05 : 1;

  emit({ type: 'started', mode, dryRun, startedAt: started });
  await wait(300 * speed);
  emit({ type: 'plan', components: steps, items: items.map(({ id, component, side }) => ({ id, component, side })), mode, dryRun });

  let asked = unattended || dryRun;
  for (const [index, id] of steps.entries()) {
    if (stopped) break;
    emit({ type: 'stepStart', id, name: catalog.component.get(id)?.name ?? 'Tools in Linux (Ubuntu-26.04)', index: index + 1, total: steps.length });
    let failed = false;
    for (const item of items.filter((i) => stepOf(i) === id)) {
      if (stopped) break;
      emit({ type: 'itemStart', id: item.id, component: item.component, side: item.side });
      if (!asked && index === 1) {
        asked = true;
        const reply = new Promise<boolean>((resolve) => (answer = resolve));
        emit({ type: 'prompt', promptId: 'p1', prompt: `This is a sample question. Install ${item.name}?`, defaultYes: true });
        const accepted = await reply;
        answer = null;
        if (stopped) break;
        emit({ type: 'promptAnswered', promptId: 'p1', accepted });
      }
      const present = stateOf(item.id, item.side, item.requiresAdmin) === 'installed';
      emit({ type: 'log', level: 'info', text: `[INFO]    Checking ${item.name}` });
      if (!present) {
        for (let i = 1; i <= 5 && !stopped; i += 1) {
          await wait(60 * speed);
          emit({ type: 'log', level: 'plain', text: `          sample output ${i} for ${item.id}: downloading, verifying the hash and installing the package` });
        }
      }
      await wait(60 * speed);
      if (stopped) break;
      const [status, message]: [string, string | null] = present
        ? [mode === 'update' ? 'updated' : 'already-present', null]
        : OTHER && (item.side === 'wsl' || !item.requiresAdmin)
          ? ['skipped', 'This belongs to your own account, but the run is elevated with a different one.']
        : FRESH && (item.id === 'wsl-distro' || item.side === 'wsl')
          ? ['skipped', 'Restart Windows, then run this again to install Ubuntu.']
        : item.side === 'windows' && item.requiresAdmin && !ADMIN
          ? ['needs-admin', 'Run setup as administrator to change this.']
          : dryRun
            ? ['planned', `Would install ${item.name}.`]
            : item.id === 'zoxide'
              ? ['failed', 'The download did not finish. Check your internet connection.']
              : ['installed', null];
      if (status === 'installed' && item.side === 'wsl') inLinux.add(item.id);
      failed ||= status === 'failed';
      counts[status] = (counts[status] ?? 0) + 1;
      emit(
        status === 'failed'
          ? { type: 'log', level: 'error', text: `[ERROR]   ${item.name}: ${message}` }
          : status === 'needs-admin'
            ? { type: 'log', level: 'warn', text: `[WARN]    ${item.name}: ${message}` }
            : { type: 'log', level: status === 'planned' ? 'dryrun' : 'success', text: `${status === 'planned' ? '[DRY-RUN]' : '[OK]     '} ${item.name}: ${status}` },
        { type: 'itemDone', id: item.id, component: item.component, side: item.side, status, message },
      );
    }
    if (!stopped) emit({ type: 'stepDone', id, status: failed ? 'failed' : 'done', message: null });
  }
  const exitCode = counts.failed ? 2 : 0;
  if (!stopped) {
    const saved = dryRun ? null : 'sample';
    emit({ type: 'summary', exitCode, rebootRequired: !dryRun && FRESH && selection.has('wsl'), counts, reportPath: saved, logPath: saved, backupDir: saved });
  }
  running = false;
  emit({ type: 'finished', exitCode: stopped ? null : exitCode, cancelled: stopped, durationMs: Date.now() - started });
}

let contexts: DockerContext[] = [
  { name: 'default', description: 'Local engine', endpoint: 'npipe:////./pipe/docker_engine', current: true },
];
const file = (path: string, content: string): UserFile => ({ path, exists: true, content, error: null });
let wsl = file('C:\\Users\\sample\\.wslconfig', '# Sample file\n[wsl2]\nmemory=8GB\nkernelCommandLine=cgroup_no_v1=all\n');
let agentsFile = file('C:\\Users\\sample\\AGENTS.md', '# How I work\n\n- Run the tests before you say you are done.\n');
const model = scenario.get('model');
const sampleModel: Connection = { address: 'https://gateway.example.com/v1', host: 'gateway.example.com', model: 'sample-model', size: 'full', hasKey: true };
let connection: Connection | null = model === null ? null : sampleModel;
let candidate = sampleModel;
let cancelAsk: () => void = () => {};

/** Answers like a model that is as good as matching words, plus one idea of its own. */
function sampleAnswer(system: string, user: string): string {
  const text = /<<<DESCRIPTION\n([^]*)\nDESCRIPTION>>>/.exec(user)![1]!;
  const found = matchWords(text, catalogs.windows);
  const items = found.items.map((i) => ({ id: i.id, want: i.want, quote: i.evidence?.text ?? '', reason: 'It fits the work you describe.' }));
  if (items.length > 0) items.push({ id: 'act', want: true, quote: '', reason: 'Runs GitHub Actions on your own PC.' });
  for (const [, id, word] of system.matchAll(/^(check-\d) .*"(\w+)"/gm)) items.push({ id: id!, want: true, quote: word!, reason: '' });
  return JSON.stringify({ ...found, items });
}
const notHere = () => Promise.reject(new Error('This is not available in the browser preview.'));

export const previewBackend: Backend = {
  startup: async () => ({
    version: 'preview',
    isWindows: true,
    isAdmin: ADMIN,
    uptimeMs: scenario.has('restarted') ? 0 : 3_600_000,
    user: OTHER ? 'admin' : 'sample',
    previousUser: OTHER ? 'sample' : null,
    resumed: false,
    draft: JSON.parse(localStorage.getItem('windev-draft') ?? 'null'),
  }),
  saveDraft: async (draft) => localStorage.setItem('windev-draft', JSON.stringify(draft)),
  restartAsAdmin: notHere,
  setTheme: async () => {},

  loadCatalog: async () => ({ root: 'Repository files', custom: false, catalog: rawCatalog, error: null }),
  chooseScriptFolder: notHere,
  useBuiltInScripts: notHere,
  audit: async ({ toolsIn }) => {
    await wait(400);
    return makeAudit(toolsIn);
  },

  startRun: async (config, options) => {
    if (running) throw new Error('A run is already in progress.');
    void play(config, options);
  },
  followRun: async (onEvents) => {
    follow = onEvents;
    if (history.length > 0) onEvents([...history]);
  },
  answerPrompt: async (_, accepted) => answer?.(accepted),
  stopRun: async () => {
    stopped = true;
    answer?.(false);
  },
  openRunFile: notHere,

  importSetup: notHere,
  exportSetup: notHere,
  pickPath: notHere,
  openUrl: async (url) => {
    window.open(url, '_blank', 'noopener');
  },

  openTerminal: async (action) => {
    if (action.kind !== 'setLinuxPassword') return notHere();
    passwordSet = true;
  },
  sshKeys: async () => [],
  readWslConfig: async () => wsl,
  saveWslConfig: async (content) => (wsl = { ...wsl, content }),
  restartWsl: async () => {},
  dockerContexts: async () => contexts,
  createDockerContext: async (name, host, description, activate) => {
    contexts = [...contexts.map((c) => ({ ...c, current: c.current && !activate })), { name, description, endpoint: `ssh://${host}`, current: activate }];
  },
  useDockerContext: async (name) => {
    contexts = contexts.map((c) => ({ ...c, current: c.name === name }));
  },
  removeDockerContext: async (name) => {
    contexts = contexts.filter((c) => c.name !== name);
  },
  agents: async () => ({
    file: agentsFile,
    agents: [
      { name: 'Claude Code', path: 'C:\\Users\\sample\\.claude\\CLAUDE.md', found: true, linked: true },
      { name: 'Codex CLI', path: 'C:\\Users\\sample\\.codex\\AGENTS.md', found: true, linked: false },
      { name: 'Gemini CLI', path: 'C:\\Users\\sample\\.gemini\\GEMINI.md', found: false, linked: false },
    ],
  }),
  saveAgentsFile: async (content) => {
    agentsFile = { ...agentsFile, content };
    return previewBackend.agents();
  },

  assistantStatus: async () => connection,
  assistantFindLocal: async () => {
    await wait(300);
    return scenario.has('fresh') ? [] : [
      { name: 'Ollama', address: 'http://localhost:11434/v1', models: scenario.has('two-local') ? ['sample-large'] : ['sample-large', 'sample-small'] },
      ...(scenario.has('two-local') ? [{ name: 'LM Studio', address: 'http://localhost:1234/v1', models: ['sample-studio'] }] : []),
    ];
  },
  assistantModels: async () => {
    await wait(300);
    return ['sample-large', 'sample-model', 'sample-small'];
  },
  assistantPrepare: async (_, address, key, name) => {
    const { host } = new URL(address);
    candidate = { address, host, model: name, size: 'full', hasKey: key !== '' || (connection?.hasKey === true && connection.host === host) };
  },
  assistantAsk: async (_, { system, user }) => {
    const cancelled = new Promise<never>((_, reject) => (cancelAsk = () => reject(new Error('Cancelled.'))));
    await Promise.race([wait(model === 'slow' ? 60_000 : 700), cancelled]);
    if (model === 'fail') throw new Error('gateway.example.com cannot be reached.');
    return { text: sampleAnswer(system, user), promptTokens: null };
  },
  assistantCancel: async () => cancelAsk(),
  assistantSave: async (size) => (connection = { ...candidate, size }),
  assistantForget: async () => {
    connection = null;
  },
};
