import { useApp } from '../../app-state';
import { Bar } from '../../components/ui';
import { linuxProblem } from '../../core/audit';
import type { ToolsIn } from '../../core/catalog';

const PLACES: { value: ToolsIn; name: string; description: string; beta?: boolean }[] = [
  { value: 'windows', name: 'Windows', description: 'Tools, shells and agents run in Windows itself.' },
  { value: 'wsl', name: 'Linux (WSL)', description: 'Command-line tools and terminal agents go into Ubuntu. Editors and other apps stay in Windows.', beta: true },
];

/** Where command-line tools go. It decides what the list below offers. */
export function ToolsPlace() {
  const { audit, auditing, refreshAudit, config, setToolsIn } = useApp();
  const problem = config.toolsIn === 'wsl' ? linuxProblem(audit) : null;
  return (
    <fieldset className="stack">
      <legend style={{ marginBottom: 8 }}>Where should your command-line tools run?</legend>
      <div className="roles">
        {PLACES.map(({ value, name, description, beta }) => (
          <label key={value} className="card role">
            <input type="radio" name="tools-in" checked={config.toolsIn === value} onChange={() => setToolsIn(value)} />
            <span className="stack stack--tight" style={{ gap: 4 }}>
              <span className="row">
                <strong>{name}</strong>
                {beta && <span className="tag">Beta</span>}
              </span>
              <span className="muted">{description}</span>
            </span>
          </label>
        ))}
      </div>
      {problem && (
        <Bar
          tone="warning"
          title="Linux cannot run on this PC yet"
          actions={
            <button type="button" className="btn" disabled={auditing} onClick={refreshAudit}>
              Check again
            </button>
          }
        >
          {problem}
        </Bar>
      )}
    </fieldset>
  );
}
