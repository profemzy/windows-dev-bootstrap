import { useEffect, useState } from 'react';
import {
  Bot,
  Check,
  CheckCircle2,
  Container,
  Copy,
  FileCode2,
  KeyRound,
  Plus,
  RefreshCw,
  Save,
  Terminal,
  Trash2,
} from 'lucide-react';
import { AUTH_CHECKLIST } from '../data/catalog';
import {
  createClaudeSettingsFromTemplate,
  createDockerContext,
  getAgentsOverview,
  isTauriRuntime,
  launchInteractiveTerminal,
  listDockerContexts,
  readWslConfig,
  removeDockerContext,
  saveAgentsMd,
  useDockerContext,
  writeWslConfig,
} from '../services/bridge';
import type {
  AgentsOverview,
  DockerContextInfo,
  WslConfigPayload,
} from '../types/bootstrap';
import { StatusBadge } from '../components/StatusBadge';

type HubTab = 'wsl' | 'docker' | 'agents' | 'auth';

interface PostInstallViewProps {
  distroName: string;
  username: string;
  onNotify: (tone: 'info' | 'success' | 'warning' | 'danger', title: string, detail?: string) => void;
}

export function PostInstallView({ distroName, username, onNotify }: PostInstallViewProps) {
  const [tab, setTab] = useState<HubTab>('wsl');

  // WSL2 state
  const [wslPayload, setWslPayload] = useState<WslConfigPayload | null>(null);
  const [wslContent, setWslContent] = useState('');
  const [wslMirrored, setWslMirrored] = useState(true);
  const [wslDnsTunnel, setWslDnsTunnel] = useState(true);
  const [wslAutoProxy, setWslAutoProxy] = useState(true);
  const [wslReclaim, setWslReclaim] = useState<'gradual' | 'dropcache' | 'disabled'>('gradual');
  const [wslMemoryCap, setWslMemoryCap] = useState('');
  const [linuxUser, setLinuxUser] = useState(username || 'dev');
  const [savingWsl, setSavingWsl] = useState(false);

  // Docker SSH Contexts state
  const [contexts, setContexts] = useState<DockerContextInfo[]>([]);
  const [loadingContexts, setLoadingContexts] = useState(false);
  const [ctxName, setCtxName] = useState('homelab');
  const [ctxHost, setCtxHost] = useState('ssh://user@192.168.1.50');
  const [ctxDesc, setCtxDesc] = useState('Remote Linux container host');
  const [ctxActivate, setCtxActivate] = useState(true);
  const [creatingCtx, setCreatingCtx] = useState(false);

  // Agents & Skills state
  const [agentsData, setAgentsData] = useState<AgentsOverview | null>(null);
  const [agentsDraft, setAgentsDraft] = useState('');
  const [savingAgents, setSavingAgents] = useState(false);

  // Auth checklist local ticks
  const [doneAuth, setDoneAuth] = useState<Record<string, boolean>>({});

  useEffect(() => {
    refreshWsl();
    refreshDocker();
    refreshAgents();
  }, []);

  async function refreshWsl() {
    try {
      const data = await readWslConfig();
      setWslPayload(data);
      setWslContent(data.content);
      setWslMirrored(/networkingMode\s*=\s*mirrored/i.test(data.content));
      setWslDnsTunnel(/dnsTunneling\s*=\s*true/i.test(data.content));
      setWslAutoProxy(/autoProxy\s*=\s*true/i.test(data.content));
    } catch (err) {
      onNotify('danger', 'Failed to read .wslconfig', String(err));
    }
  }

  function rebuildWslTemplate(opts: {
    mirrored: boolean;
    dns: boolean;
    proxy: boolean;
    reclaim: 'gradual' | 'dropcache' | 'disabled';
    memory: string;
  }) {
    const lines = ['[wsl2]'];
    if (opts.mirrored) lines.push('networkingMode=mirrored');
    lines.push(`dnsTunneling=${opts.dns ? 'true' : 'false'}`);
    lines.push(`autoProxy=${opts.proxy ? 'true' : 'false'}`);
    if (opts.memory.trim()) {
      lines.push(`memory=${opts.memory.trim()}`);
    }
    lines.push('', '[experimental]', `autoMemoryReclaim=${opts.reclaim}`, '');
    setWslContent(lines.join('\n'));
  }

  async function handleSaveWsl() {
    setSavingWsl(true);
    try {
      const saved = await writeWslConfig(wslContent);
      setWslPayload(saved);
      onNotify('success', 'Saved .wslconfig', `Updated ${saved.path}. Run "wsl --shutdown" once to apply.`);
    } catch (err) {
      onNotify('danger', 'Failed to save .wslconfig', String(err));
    } finally {
      setSavingWsl(false);
    }
  }

  async function refreshDocker() {
    setLoadingContexts(true);
    try {
      const list = await listDockerContexts();
      setContexts(list);
    } catch {
      setContexts([]);
    } finally {
      setLoadingContexts(false);
    }
  }

  async function handleCreateContext(e: React.FormEvent) {
    e.preventDefault();
    setCreatingCtx(true);
    try {
      const res = await createDockerContext(ctxName.trim(), ctxHost.trim(), ctxDesc.trim() || null, ctxActivate);
      if (res.ok) {
        onNotify('success', `Docker context "${ctxName}" created`, res.stdout || 'Ready for docker & lazydocker.');
        await refreshDocker();
      } else {
        onNotify('danger', 'Docker context creation failed', res.stderr || res.stdout);
      }
    } catch (err) {
      onNotify('danger', 'Invalid Docker context input', String(err));
    } finally {
      setCreatingCtx(false);
    }
  }

  async function handleUseContext(name: string) {
    try {
      const res = await useDockerContext(name);
      if (res.ok) {
        onNotify('success', `Switched active Docker context`, `Now using "${name}".`);
        await refreshDocker();
      } else {
        onNotify('danger', 'Failed to switch Docker context', res.stderr);
      }
    } catch (err) {
      onNotify('danger', 'Docker context error', String(err));
    }
  }

  async function handleRemoveContext(name: string) {
    try {
      const res = await removeDockerContext(name);
      if (res.ok) {
        onNotify('info', `Removed Docker context "${name}"`);
        await refreshDocker();
      } else {
        onNotify('danger', 'Could not remove context', res.stderr);
      }
    } catch (err) {
      onNotify('danger', 'Could not remove context', String(err));
    }
  }

  async function refreshAgents() {
    try {
      const data = await getAgentsOverview();
      setAgentsData(data);
      setAgentsDraft(data.agentsMdContent);
    } catch (err) {
      onNotify('danger', 'Failed to inspect AGENTS.md & skills', String(err));
    }
  }

  async function handleSaveAgents() {
    setSavingAgents(true);
    try {
      const updated = await saveAgentsMd(agentsDraft);
      setAgentsData(updated);
      onNotify('success', 'Saved ~/AGENTS.md', `Updated ${updated.agentsMdPath}`);
    } catch (err) {
      onNotify('danger', 'Failed saving AGENTS.md', String(err));
    } finally {
      setSavingAgents(false);
    }
  }

  async function handleCreateClaudeSettings() {
    try {
      const path = await createClaudeSettingsFromTemplate();
      await refreshAgents();
      onNotify('success', 'Created Claude settings template', `Edit ${path} locally to add your API token.`);
    } catch (err) {
      onNotify('warning', 'Claude settings unchanged', String(err));
    }
  }

  async function handleCopyText(text: string, label: string) {
    try {
      await navigator.clipboard.writeText(text);
      onNotify('success', `Copied ${label}`);
    } catch {
      onNotify('warning', 'Clipboard unavailable');
    }
  }

  async function handleLaunchCommand(cmd: string, title: string) {
    try {
      await launchInteractiveTerminal(cmd);
      onNotify(
        'info',
        isTauriRuntime() ? `Opened terminal for ${title}` : `Copied command for ${title}`,
        isTauriRuntime()
          ? 'Complete interactive sign-in inside the Windows Terminal window.'
          : 'Paste into Windows Terminal on Windows 11.',
      );
    } catch (err) {
      onNotify('danger', `Could not launch terminal`, String(err));
    }
  }

  const wslConfSnippet = `[boot]
systemd=true

[user]
default=${linuxUser || 'dev'}

[automount]
enabled=true
options="metadata,umask=022"

[interop]
enabled=true
appendWindowsPath=false`;

  const sshSymlinkCmd = `wsl -d ${distroName} -- bash -c 'ln -sfn /mnt/c/Users/${username || '<winuser>'}/.ssh ~/.ssh && chmod 700 ~/.ssh && chmod 600 ~/.ssh/id_ed25519 2>/dev/null || true'`;

  return (
    <div className="page-container">
      {/* Fluent Pivot Navigation */}
      <div className="pivot-tabs" role="tablist" aria-label="Post-install setup sections">
        <button
          type="button"
          role="tab"
          aria-selected={tab === 'wsl'}
          className="pivot-tab"
          onClick={() => setTab('wsl')}
        >
          <FileCode2 size={15} aria-hidden="true" />
          WSL 2 Bridge
        </button>
        <button
          type="button"
          role="tab"
          aria-selected={tab === 'docker'}
          className="pivot-tab"
          onClick={() => setTab('docker')}
        >
          <Container size={15} aria-hidden="true" />
          Remote Docker SSH
        </button>
        <button
          type="button"
          role="tab"
          aria-selected={tab === 'agents'}
          className="pivot-tab"
          onClick={() => setTab('agents')}
        >
          <Bot size={15} aria-hidden="true" />
          AGENTS.md &amp; Skills
        </button>
        <button
          type="button"
          role="tab"
          aria-selected={tab === 'auth'}
          className="pivot-tab"
          onClick={() => setTab('auth')}
        >
          <KeyRound size={15} aria-hidden="true" />
          CLI Auth Checklist
        </button>
      </div>

      {/* TAB 1: WSL 2 Bridge */}
      {tab === 'wsl' && (
        <div className="grid-2" style={{ alignItems: 'start' }}>
          <section className="surface-card">
            <div className="section-header">
              <div>
                <h2 className="section-title">Host %USERPROFILE%\.wslconfig</h2>
                <p className="section-desc mono" style={{ fontSize: 11.5 }}>
                  {wslPayload?.path || '%USERPROFILE%\\.wslconfig'}
                </p>
              </div>
              <StatusBadge
                tone={wslPayload?.exists ? 'success' : 'warning'}
                label={wslPayload?.exists ? 'On Disk' : 'Not Created'}
              />
            </div>

            <div style={{ display: 'flex', flexDirection: 'column', gap: 8, marginBottom: 14 }}>
              <label className="switch-row">
                <div>
                  <div className="switch-row-title">Mirrored Networking</div>
                  <div className="switch-row-desc">Shares Windows VPN &amp; localhost directly with WSL 2.</div>
                </div>
                <input
                  type="checkbox"
                  {...({ switch: '' } as Record<string, string>)}
                  checked={wslMirrored}
                  onChange={(e) => {
                    const next = e.target.checked;
                    setWslMirrored(next);
                    rebuildWslTemplate({
                      mirrored: next,
                      dns: wslDnsTunnel,
                      proxy: wslAutoProxy,
                      reclaim: wslReclaim,
                      memory: wslMemoryCap,
                    });
                  }}
                />
              </label>

              <label className="switch-row">
                <div>
                  <div className="switch-row-title">DNS Tunneling &amp; Auto Proxy</div>
                  <div className="switch-row-desc">Eliminates corporate VPN DNS breaks inside Ubuntu.</div>
                </div>
                <input
                  type="checkbox"
                  {...({ switch: '' } as Record<string, string>)}
                  checked={wslDnsTunnel && wslAutoProxy}
                  onChange={(e) => {
                    const next = e.target.checked;
                    setWslDnsTunnel(next);
                    setWslAutoProxy(next);
                    rebuildWslTemplate({
                      mirrored: wslMirrored,
                      dns: next,
                      proxy: next,
                      reclaim: wslReclaim,
                      memory: wslMemoryCap,
                    });
                  }}
                />
              </label>

              <div className="grid-2">
                <div className="field">
                  <label htmlFor="wsl-reclaim" className="field-label">
                    Memory Reclaim
                  </label>
                  <select
                    id="wsl-reclaim"
                    className="select"
                    value={wslReclaim}
                    onChange={(e) => {
                      const next = e.target.value as 'gradual' | 'dropcache' | 'disabled';
                      setWslReclaim(next);
                      rebuildWslTemplate({
                        mirrored: wslMirrored,
                        dns: wslDnsTunnel,
                        proxy: wslAutoProxy,
                        reclaim: next,
                        memory: wslMemoryCap,
                      });
                    }}
                  >
                    <option value="gradual">gradual (Recommended)</option>
                    <option value="dropcache">dropcache</option>
                    <option value="disabled">disabled</option>
                  </select>
                </div>

                <div className="field">
                  <label htmlFor="wsl-mem-cap" className="field-label">
                    Optional RAM Cap
                  </label>
                  <input
                    id="wsl-mem-cap"
                    type="text"
                    className="input mono"
                    placeholder="e.g. 4GB (blank = auto)"
                    value={wslMemoryCap}
                    onChange={(e) => {
                      const next = e.target.value;
                      setWslMemoryCap(next);
                      rebuildWslTemplate({
                        mirrored: wslMirrored,
                        dns: wslDnsTunnel,
                        proxy: wslAutoProxy,
                        reclaim: wslReclaim,
                        memory: next,
                      });
                    }}
                  />
                </div>
              </div>
            </div>

            <div className="field">
              <label htmlFor="wslconfig-editor" className="field-label">
                Generated .wslconfig Content
              </label>
              <textarea
                id="wslconfig-editor"
                className="textarea selectable"
                value={wslContent}
                onChange={(e) => setWslContent(e.target.value)}
                style={{ minHeight: 150 }}
              />
            </div>

            <div style={{ display: 'flex', justifyContent: 'flex-end', gap: 8, marginTop: 12 }}>
              <button
                type="button"
                className="btn"
                onClick={() => handleLaunchCommand('wsl --shutdown', 'WSL Shutdown')}
              >
                <Terminal size={14} aria-hidden="true" />
                Run wsl --shutdown
              </button>
              <button
                type="button"
                className="btn btn--primary"
                onClick={handleSaveWsl}
                disabled={savingWsl}
              >
                <Save size={14} aria-hidden="true" />
                {savingWsl ? 'Saving...' : 'Save .wslconfig'}
              </button>
            </div>
          </section>

          <section className="surface-card" style={{ display: 'flex', flexDirection: 'column', gap: 14 }}>
            <div>
              <h2 className="section-title">Inside {distroName}: /etc/wsl.conf &amp; SSH Bridge</h2>
              <p className="section-desc">
                Zero-duplication setup: keeps Windows <code>.exe</code> clutter out of Linux <code>PATH</code> and shares your single Windows <code>~/.ssh</code> directory.
              </p>
            </div>

            <div className="field">
              <label htmlFor="linux-user-input" className="field-label">
                Default Linux Username inside {distroName}
              </label>
              <input
                id="linux-user-input"
                type="text"
                className="input mono"
                value={linuxUser}
                onChange={(e) => setLinuxUser(e.target.value)}
              />
            </div>

            <div>
              <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', marginBottom: 6 }}>
                <span className="field-label">/etc/wsl.conf</span>
                <button
                  type="button"
                  className="btn btn--sm"
                  onClick={() => handleCopyText(wslConfSnippet, '/etc/wsl.conf')}
                >
                  <Copy size={12} aria-hidden="true" />
                  Copy
                </button>
              </div>
              <pre
                className="command-preview selectable"
                style={{ margin: 0, display: 'block', whiteSpace: 'pre-wrap' }}
              >
                {wslConfSnippet}
              </pre>
            </div>

            <div>
              <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', marginBottom: 6 }}>
                <span className="field-label">Zero-Duplication ~/.ssh Symlink</span>
                <div style={{ display: 'flex', gap: 6 }}>
                  <button
                    type="button"
                    className="btn btn--sm"
                    onClick={() => handleCopyText(sshSymlinkCmd, 'SSH symlink command')}
                  >
                    <Copy size={12} aria-hidden="true" />
                    Copy
                  </button>
                  <button
                    type="button"
                    className="btn btn--sm btn--primary"
                    onClick={() => handleLaunchCommand(sshSymlinkCmd, 'WSL SSH Symlink')}
                  >
                    <Terminal size={12} aria-hidden="true" />
                    Run
                  </button>
                </div>
              </div>
              <pre
                className="command-preview selectable"
                style={{ margin: 0, display: 'block', whiteSpace: 'pre-wrap' }}
              >
                {sshSymlinkCmd}
              </pre>
            </div>
          </section>
        </div>
      )}

      {/* TAB 2: Remote Docker SSH Contexts */}
      {tab === 'docker' && (
        <div className="grid-2" style={{ alignItems: 'start' }}>
          <section className="surface-card">
            <div className="section-header">
              <div>
                <h2 className="section-title">Configured Docker Contexts</h2>
                <p className="section-desc">
                  Native <code>Docker.DockerCLI</code> manages remote Linux daemons over SSH without Docker Desktop.
                </p>
              </div>
              <button
                type="button"
                className="btn btn--sm"
                onClick={refreshDocker}
                disabled={loadingContexts}
              >
                <RefreshCw size={13} className={loadingContexts ? 'spin' : undefined} aria-hidden="true" />
                Refresh
              </button>
            </div>

            {contexts.length === 0 ? (
              <p className="section-desc">
                No Docker contexts found (ensure <code>docker</code> is installed via step 11).
              </p>
            ) : (
              <table className="data-table">
                <thead>
                  <tr>
                    <th>Context</th>
                    <th>Endpoint</th>
                    <th style={{ textAlign: 'right' }}>Actions</th>
                  </tr>
                </thead>
                <tbody>
                  {contexts.map((ctx) => (
                    <tr key={ctx.name}>
                      <td>
                        <div style={{ display: 'flex', alignItems: 'center', gap: 7 }}>
                          <strong className="mono">{ctx.name}</strong>
                          {ctx.current && <StatusBadge tone="success" label="Active" />}
                        </div>
                        {ctx.description && (
                          <div style={{ fontSize: 11.5, color: 'var(--text-tertiary)' }}>
                            {ctx.description}
                          </div>
                        )}
                      </td>
                      <td className="mono selectable" style={{ fontSize: 12 }}>
                        {ctx.endpoint}
                      </td>
                      <td style={{ textAlign: 'right', whiteSpace: 'nowrap' }}>
                        <div style={{ display: 'inline-flex', gap: 6 }}>
                          {!ctx.current && (
                            <button
                              type="button"
                              className="btn btn--sm"
                              onClick={() => handleUseContext(ctx.name)}
                            >
                              Use
                            </button>
                          )}
                          {ctx.name !== 'default' && (
                            <button
                              type="button"
                              className="btn btn--sm btn--danger"
                              aria-label={`Remove context ${ctx.name}`}
                              onClick={() => handleRemoveContext(ctx.name)}
                            >
                              <Trash2 size={12} aria-hidden="true" />
                            </button>
                          )}
                        </div>
                      </td>
                    </tr>
                  ))}
                </tbody>
              </table>
            )}
          </section>

          <section className="surface-card">
            <div className="section-header">
              <div>
                <h2 className="section-title">Add Remote SSH Docker Context</h2>
                <p className="section-desc">
                  Uses your native Windows OpenSSH keys and works transparently with <code>lazydocker</code>.
                </p>
              </div>
            </div>

            <form onSubmit={handleCreateContext} style={{ display: 'flex', flexDirection: 'column', gap: 12 }}>
              <div className="field">
                <label htmlFor="docker-ctx-name" className="field-label">
                  Context Name
                </label>
                <input
                  id="docker-ctx-name"
                  type="text"
                  className="input mono"
                  value={ctxName}
                  onChange={(e) => setCtxName(e.target.value)}
                  required
                  placeholder="homelab"
                />
              </div>

              <div className="field">
                <label htmlFor="docker-ctx-host" className="field-label">
                  Remote SSH Target
                </label>
                <input
                  id="docker-ctx-host"
                  type="text"
                  className="input mono"
                  value={ctxHost}
                  onChange={(e) => setCtxHost(e.target.value)}
                  required
                  placeholder="ssh://user@your-linux-host"
                />
              </div>

              <div className="field">
                <label htmlFor="docker-ctx-desc" className="field-label">
                  Description (Optional)
                </label>
                <input
                  id="docker-ctx-desc"
                  type="text"
                  className="input"
                  value={ctxDesc}
                  onChange={(e) => setCtxDesc(e.target.value)}
                />
              </div>

              <label className="switch-row">
                <div>
                  <div className="switch-row-title">Set as default active context</div>
                  <div className="switch-row-desc">Runs <code>docker context use {ctxName || 'name'}</code> immediately.</div>
                </div>
                <input
                  type="checkbox"
                  {...({ switch: '' } as Record<string, string>)}
                  checked={ctxActivate}
                  onChange={(e) => setCtxActivate(e.target.checked)}
                />
              </label>

              <div style={{ display: 'flex', justifyContent: 'flex-end' }}>
                <button type="submit" className="btn btn--primary" disabled={creatingCtx}>
                  <Plus size={14} aria-hidden="true" />
                  {creatingCtx ? 'Creating...' : 'Create Context'}
                </button>
              </div>
            </form>
          </section>
        </div>
      )}

      {/* TAB 3: Central AGENTS.md & Shared Skills */}
      {tab === 'agents' && (
        <div style={{ display: 'flex', flexDirection: 'column', gap: 16 }}>
          <section className="surface-card">
            <div className="section-header" style={{ flexWrap: 'wrap' }}>
              <div>
                <h2 className="section-title">Single-Source-of-Truth Agent Wiring</h2>
                <p className="section-desc">
                  All three native agents read <code>%USERPROFILE%\AGENTS.md</code> without duplicating instructions or leaking secrets.
                </p>
              </div>
              <div style={{ display: 'flex', gap: 8 }}>
                {!agentsData?.claudeSettingsExists && (
                  <button type="button" className="btn btn--sm" onClick={handleCreateClaudeSettings}>
                    Create ~/.claude/settings.json from Template
                  </button>
                )}
                <button type="button" className="btn btn--sm" onClick={refreshAgents}>
                  <RefreshCw size={13} aria-hidden="true" />
                  Refresh
                </button>
              </div>
            </div>

            <div className="grid-3">
              <div className="metric-card">
                <div className="metric-label">Claude Code</div>
                <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center' }}>
                  <span className="mono" style={{ fontSize: 12 }}>~/.claude/CLAUDE.md</span>
                  <StatusBadge
                    tone={agentsData?.claudeWrapperOk ? 'success' : 'warning'}
                    label={agentsData?.claudeWrapperOk ? 'Wired' : 'Unwired'}
                  />
                </div>
              </div>
              <div className="metric-card">
                <div className="metric-label">Google Antigravity (agy)</div>
                <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center' }}>
                  <span className="mono" style={{ fontSize: 12 }}>~/.gemini/AGENTS.md</span>
                  <StatusBadge
                    tone={agentsData?.geminiWrapperOk ? 'success' : 'warning'}
                    label={agentsData?.geminiWrapperOk ? 'Wired' : 'Unwired'}
                  />
                </div>
              </div>
              <div className="metric-card">
                <div className="metric-label">OpenCode</div>
                <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center' }}>
                  <span className="mono" style={{ fontSize: 12 }}>opencode.json</span>
                  <StatusBadge
                    tone={agentsData?.opencodeWrapperOk ? 'success' : 'warning'}
                    label={agentsData?.opencodeWrapperOk ? 'Wired' : 'Unwired'}
                  />
                </div>
              </div>
            </div>
          </section>

          <div className="grid-2" style={{ alignItems: 'start' }}>
            <section className="surface-card">
              <div className="section-header">
                <div>
                  <h3 className="section-title">Central ~/AGENTS.md Editor</h3>
                  <p className="section-desc mono" style={{ fontSize: 11.5 }}>
                    {agentsData?.agentsMdPath || '%USERPROFILE%\\AGENTS.md'}
                  </p>
                </div>
                <button
                  type="button"
                  className="btn btn--primary btn--sm"
                  onClick={handleSaveAgents}
                  disabled={savingAgents}
                >
                  <Save size={13} aria-hidden="true" />
                  {savingAgents ? 'Saving...' : 'Save AGENTS.md'}
                </button>
              </div>
              <textarea
                className="textarea selectable"
                value={agentsDraft}
                onChange={(e) => setAgentsDraft(e.target.value)}
                style={{ minHeight: 260 }}
                aria-label="Global AGENTS.md content"
              />
            </section>

            <section className="surface-card">
              <div className="section-header">
                <div>
                  <h3 className="section-title">
                    Shared Skills ({agentsData?.skills.length ?? 0})
                  </h3>
                  <p className="section-desc mono" style={{ fontSize: 11.5 }}>
                    {agentsData?.skillsDir || '%USERPROFILE%\\.agents\\skills'}
                  </p>
                </div>
              </div>

              {agentsData && agentsData.skills.length > 0 ? (
                <table className="data-table">
                  <thead>
                    <tr>
                      <th>Skill</th>
                      <th>SKILL.md</th>
                      <th>Claude Link</th>
                    </tr>
                  </thead>
                  <tbody>
                    {agentsData.skills.map((skill) => (
                      <tr key={skill.name}>
                        <td className="mono" style={{ fontWeight: 500 }}>
                          {skill.name}
                        </td>
                        <td>
                          <StatusBadge
                            tone={skill.hasSkillMd ? 'success' : 'danger'}
                            label={skill.hasSkillMd ? 'Valid' : 'Missing'}
                          />
                        </td>
                        <td>
                          <StatusBadge
                            tone={skill.claudeLinkValid ? 'success' : 'warning'}
                            label={skill.claudeLinkValid ? 'Linked' : 'Unlinked'}
                          />
                        </td>
                      </tr>
                    ))}
                  </tbody>
                </table>
              ) : (
                <p className="section-desc">
                  No skills detected under <code>~/.agents/skills</code> yet. Place skill folders containing <code>SKILL.md</code> there and run Step 12 to symlink them into Claude Code.
                </p>
              )}
            </section>
          </div>
        </div>
      )}

      {/* TAB 4: Interactive Auth Checklist */}
      {tab === 'auth' && (
        <section className="surface-card">
          <div className="section-header">
            <div>
              <h2 className="section-title">Post-Install Interactive Authentication</h2>
              <p className="section-desc">
                Credentials are never stored in this repo. Launch each interactive login directly in Windows Terminal.
              </p>
            </div>
          </div>

          <div className="component-list">
            {AUTH_CHECKLIST.map((item) => {
              const checked = Boolean(doneAuth[item.id]);
              return (
                <div
                  key={item.id}
                  className="component-row"
                  data-selected={checked ? 'true' : 'false'}
                >
                  <button
                    type="button"
                    className={`btn btn--sm ${checked ? 'btn--primary' : ''}`}
                    aria-pressed={checked}
                    aria-label={`Mark ${item.title} complete`}
                    onClick={() =>
                      setDoneAuth((prev) => ({ ...prev, [item.id]: !prev[item.id] }))
                    }
                    style={{ width: 28, padding: 0 }}
                  >
                    {checked ? <Check size={14} aria-hidden="true" /> : <CheckCircle2 size={14} style={{ opacity: 0.4 }} aria-hidden="true" />}
                  </button>

                  <div>
                    <div className="component-title">{item.title}</div>
                    <div className="component-desc">{item.detail}</div>
                    <div className="mono selectable" style={{ fontSize: 12, marginTop: 6, color: 'var(--accent)' }}>
                      {item.command}
                    </div>
                  </div>

                  <div style={{ display: 'flex', gap: 6 }}>
                    <button
                      type="button"
                      className="btn btn--sm"
                      onClick={() => handleCopyText(item.command, `${item.title} command`)}
                    >
                      <Copy size={12} aria-hidden="true" />
                      Copy
                    </button>
                    <button
                      type="button"
                      className="btn btn--sm btn--primary"
                      onClick={() => handleLaunchCommand(item.command, item.title)}
                    >
                      <Terminal size={12} aria-hidden="true" />
                      Launch
                    </button>
                  </div>
                </div>
              );
            })}
          </div>
        </section>
      )}
    </div>
  );
}
