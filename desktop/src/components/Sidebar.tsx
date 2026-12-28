import {
  Activity,
  CheckCircle2,
  Play,
  Settings,
  ShieldAlert,
  ShieldCheck,
  SlidersHorizontal,
  Wrench,
} from 'lucide-react';
import type { NavRoute, SystemAudit } from '../types/bootstrap';
import { isTauriRuntime } from '../services/bridge';

interface SidebarProps {
  activeRoute: NavRoute;
  onNavigate: (route: NavRoute) => void;
  selectedCount: number;
  isRunning: boolean;
  audit: SystemAudit | null;
  onRequestElevate: () => void;
}

export function Sidebar({
  activeRoute,
  onNavigate,
  selectedCount,
  isRunning,
  audit,
  onRequestElevate,
}: SidebarProps) {
  const navItems: {
    id: NavRoute;
    label: string;
    icon: typeof Activity;
    badge?: string;
    accentBadge?: boolean;
  }[] = [
    {
      id: 'overview',
      label: 'System Preflight',
      icon: Activity,
    },
    {
      id: 'configure',
      label: 'Configure Stack',
      icon: SlidersHorizontal,
      badge: `${selectedCount}/12`,
    },
    {
      id: 'runner',
      label: 'Run Bootstrap',
      icon: Play,
      badge: isRunning ? 'Live' : undefined,
      accentBadge: isRunning,
    },
    {
      id: 'post-install',
      label: 'Post-Install Hub',
      icon: Wrench,
    },
    {
      id: 'settings',
      label: 'Settings',
      icon: Settings,
    },
  ];

  const isNative = isTauriRuntime();
  const isAdmin = audit?.isAdmin ?? false;
  const installedTools = audit ? audit.tools.filter((t) => t.installed).length : 0;
  const totalTools = audit ? audit.tools.length : 0;

  return (
    <aside className="sidebar" aria-label="Primary navigation">
      <div className="brand-header">
        <img
          src="/app-icon.png"
          alt="WinDev Bootstrap"
          className="brand-icon"
          width={36}
          height={36}
        />
        <div>
          <div className="brand-title">WinDev Bootstrap</div>
          <div className="brand-subtitle">Windows 11 Pro · Native First</div>
        </div>
      </div>

      <nav className="nav-section" aria-label="Workspace sections">
        {navItems.map((item) => {
          const Icon = item.icon;
          const isCurrent = activeRoute === item.id;
          return (
            <button
              key={item.id}
              id={`nav-${item.id}`}
              type="button"
              className="nav-item"
              aria-current={isCurrent ? 'page' : undefined}
              onClick={() => onNavigate(item.id)}
            >
              <Icon size={16} strokeWidth={1.9} aria-hidden="true" />
              <span>{item.label}</span>
              {item.badge && (
                <span
                  className={`nav-badge ${item.accentBadge ? 'nav-badge--accent' : ''}`}
                >
                  {item.badge}
                </span>
              )}
            </button>
          );
        })}
      </nav>

      <div className="sidebar-spacer" />

      <div className="sidebar-status-box">
        <div className="sidebar-status-row">
          <span>Runtime</span>
          <strong>{isNative ? 'Tauri Native' : 'Web Preview'}</strong>
        </div>
        <div className="sidebar-status-row">
          <span>Tools Ready</span>
          <strong className="tabular">
            {totalTools > 0 ? `${installedTools}/${totalTools}` : 'Scanning...'}
          </strong>
        </div>
        <div className="sidebar-status-row">
          <span>Privilege</span>
          {isAdmin ? (
            <span className="badge badge--success">
              <ShieldCheck size={12} aria-hidden="true" />
              Admin
            </span>
          ) : (
            <span className="badge badge--warning">
              <ShieldAlert size={12} aria-hidden="true" />
              Standard
            </span>
          )}
        </div>

        {!isAdmin && isNative && (
          <button
            type="button"
            className="btn btn--sm"
            onClick={onRequestElevate}
            style={{ width: '100%', marginTop: 2 }}
          >
            <ShieldCheck size={13} aria-hidden="true" />
            Relaunch as Admin
          </button>
        )}

        {audit?.drives.some((d) => d.isDevDrive && d.isTrusted) && (
          <div
            className="sidebar-status-row"
            style={{
              paddingTop: 6,
              borderTop: '1px solid var(--border-subtle)',
            }}
          >
            <span>Dev Drive</span>
            <span className="badge badge--success">
              <CheckCircle2 size={12} aria-hidden="true" />
              Trusted ReFS
            </span>
          </div>
        )}
      </div>
    </aside>
  );
}
