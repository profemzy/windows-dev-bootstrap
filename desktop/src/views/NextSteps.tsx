import { useId, useState, type ComponentType, type KeyboardEvent } from 'react';
import { useApp } from '../app-state';
import { Bar } from '../components/ui';
import { AgentsTab } from './next/AgentsTab';
import { DockerTab } from './next/DockerTab';
import { SignInTab } from './next/SignInTab';
import { SshTab } from './next/SshTab';
import { WslTab } from './next/WslTab';

const TABS: { id: string; label: string; view: ComponentType }[] = [
  { id: 'signin', label: 'Sign in', view: SignInTab },
  { id: 'ssh', label: 'SSH keys', view: SshTab },
  { id: 'wsl', label: 'WSL', view: WslTab },
  { id: 'docker', label: 'Docker', view: DockerTab },
  { id: 'agents', label: 'AI agents', view: AgentsTab },
];

export function NextSteps() {
  const { otherUser, startup } = useApp();
  const [accepted, setAccepted] = useState(false);
  if (otherUser && !accepted) {
    return (
      <div className="page__scroll">
        <div className="page__inner stack">
          <h1>After setup</h1>
          <Bar
            tone="warning"
            title={`This page would change the files of ${startup.user}`}
            actions={
              <button type="button" className="btn" onClick={() => setAccepted(true)}>
                Continue as {startup.user}
              </button>
            }
          >
            Sign-ins, SSH keys, WSL settings, Docker contexts and AGENTS.md belong to one account. To change{' '}
            {startup.previousUser ? `those of ${startup.previousUser}` : 'your own'}, close this app and open it normally.
          </Bar>
        </div>
      </div>
    );
  }
  return <Tabs />;
}

function Tabs() {
  const [current, setCurrent] = useState('signin');
  const [opened, setOpened] = useState(['signin']);
  const id = useId();
  const open = (tab: string) => {
    setCurrent(tab);
    if (!opened.includes(tab)) setOpened([...opened, tab]);
  };
  const onKeyDown = (e: KeyboardEvent<HTMLDivElement>) => {
    const step = { ArrowRight: 1, ArrowLeft: -1 }[e.key];
    if (!step) return;
    const next = (TABS.findIndex((t) => t.id === current) + step + TABS.length) % TABS.length;
    open(TABS[next].id);
    (e.currentTarget.children[next] as HTMLElement).focus();
  };

  return (
    <div className="page__scroll">
      <div className="page__inner">
        <h1 style={{ marginBottom: 12 }}>After setup</h1>
        <div className="tabs" role="tablist" aria-label="After setup" onKeyDown={onKeyDown}>
          {TABS.map((tab) => (
            <button
              key={tab.id}
              id={`${id}-${tab.id}`}
              type="button"
              role="tab"
              aria-selected={tab.id === current}
              aria-controls={`${id}-${tab.id}-panel`}
              tabIndex={tab.id === current ? 0 : -1}
              onClick={() => open(tab.id)}
            >
              {tab.label}
            </button>
          ))}
        </div>
        {/* Opened tabs stay, so that unsaved edits are not lost by looking at another one. */}
        {TABS.filter((tab) => opened.includes(tab.id)).map(({ id: tab, view: View }) => (
          <div key={tab} id={`${id}-${tab}-panel`} role="tabpanel" aria-labelledby={`${id}-${tab}`} hidden={tab !== current}>
            <View />
          </div>
        ))}
      </div>
    </div>
  );
}
