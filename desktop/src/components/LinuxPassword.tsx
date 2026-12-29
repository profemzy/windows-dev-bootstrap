import { SquareTerminal } from 'lucide-react';
import { useApp, useCatalog } from '../app-state';
import { distroChoice } from '../core/distro';
import { Bar } from './ui';

/** Setup creates the Linux user without a password. This offers to set one, until there is one. */
export function LinuxPassword() {
  const { audit, auditing, refreshAudit, config, backend, attempt } = useApp();
  const { selection } = useCatalog();
  const distro = distroChoice(audit, config, selection).target;
  const user = audit?.wsl.defaultUser;
  if (config.toolsIn !== 'wsl' || !distro || !user || audit.wsl.passwordSet !== false) return null;
  return (
    <Bar
      tone="info"
      title="Set your Linux password"
      actions={
        <>
          <button
            type="button"
            className="btn"
            onClick={() => void attempt('The terminal could not be opened', () => backend.openTerminal({ kind: 'setLinuxPassword', distro: distro.name, user }))}
          >
            <SquareTerminal size={16} aria-hidden />
            Set password
          </button>
          <button type="button" className="btn" disabled={auditing} onClick={refreshAudit}>
            {auditing ? 'Checking' : 'I have set it'}
          </button>
        </>
      }
    >
      Your user <strong>{user}</strong> in {distro.name} has no password yet, and Linux asks for one when you use sudo. A terminal opens and asks you for a new one. This app does not see it.
    </Bar>
  );
}
