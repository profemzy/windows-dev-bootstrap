import { House, ListChecks, Play, Settings as SettingsIcon, Wrench } from 'lucide-react';
import { useEffect, useRef, useState } from 'react';
import { useApp, type Route } from './app-state';
import { Bar, Toasts } from './components/ui';
import { progress } from './core/run';
import { Home } from './views/Home';
import { NextSteps } from './views/NextSteps';
import { RunView } from './views/RunView';
import { Settings } from './views/Settings';
import { Setup } from './views/Setup';

const NAV = [
  { route: 'home', label: 'Home', icon: House },
  { route: 'setup', label: 'Set up', icon: ListChecks },
  { route: 'run', label: 'Progress', icon: Play },
  { route: 'next', label: 'After setup', icon: Wrench },
  { route: 'settings', label: 'Settings', icon: SettingsIcon },
] as const satisfies { route: Route; label: string; icon: unknown }[];

const VIEWS = { home: Home, setup: Setup, run: RunView, next: null, settings: Settings };

export function App() {
  const { route, step, go, run, catalog, source, startup, otherUser } = useApp();
  const page = useRef<HTMLElement>(null);
  const View = VIEWS[route];
  const { done, total } = progress(run);

  // Stays in place once opened, so that unsaved edits survive a look at another page.
  const [nextOpened, setNextOpened] = useState(false);
  if (route === 'next' && !nextOpened) setNextOpened(true);

  // A new page starts at its top, and screen readers start there too.
  const shown = useRef(`${route}/${step}`);
  useEffect(() => {
    if (shown.current === `${route}/${step}`) return;
    shown.current = `${route}/${step}`;
    page.current?.focus({ preventScroll: true });
    page.current?.querySelector('.page__scroll')?.scrollTo(0, 0);
  }, [route, step]);

  return (
    <div className="shell">
      {__PREVIEW__ && (
        <div className="shell__banner" role="note">
          Browser preview with sample data. Nothing on this computer is read or changed.
        </div>
      )}
      <nav className="nav" aria-label="Main">
        <div className="nav__brand">
          <img src="/app-icon.png" alt="" />
          WinDev Bootstrap
        </div>
        {NAV.map(({ route: target, label, icon: Icon }) => (
          <button
            key={target}
            type="button"
            className={`nav__link ${target === 'settings' ? 'nav__link--last' : ''}`}
            aria-current={route === target ? 'page' : undefined}
            title={label}
            onClick={() => go(target)}
          >
            <Icon size={16} aria-hidden />
            <span className="grow">{label}</span>
            {target === 'run' && run.phase === 'running' && (
              <span className="small muted">{total > 0 ? `${Math.floor((done / total) * 100)}%` : 'Starting'}</span>
            )}
          </button>
        ))}
      </nav>
      <main className="page" ref={page} tabIndex={-1} style={{ outline: 'none' }}>
        {otherUser && (
          <div className="page__notice">
            <Bar tone="warning" title={`You are running as ${startup.user}, not as ${startup.previousUser ?? 'the signed-in user'}`}>
              Only items that change the whole PC can be set up now. For the rest, close this app and open it normally.
            </Bar>
          </div>
        )}
        {!catalog && route !== 'settings' ? (
          <div className="page__scroll">
            <Bar tone="danger" title="The setup scripts cannot be used" actions={<button type="button" className="btn" onClick={() => go('settings')}>Open Settings</button>}>
              {source.error}
            </Bar>
          </div>
        ) : (
          <>
            {View && <View />}
            {nextOpened && (
              <div style={{ display: route === 'next' ? 'contents' : 'none' }}>
                <NextSteps />
              </div>
            )}
          </>
        )}
      </main>
      <Toasts />
    </div>
  );
}
