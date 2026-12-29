import { SquareTerminal } from 'lucide-react';
import { useState } from 'react';
import { useApp, useCatalog } from '../../app-state';
import { Bar, CopyButton, Field } from '../../components/ui';
import { sideState } from '../../core/audit';
import type { CatalogItem, ToolsIn } from '../../core/catalog';
import { distroChoice } from '../../core/distro';
import { itemKey } from '../../core/run';

const PLACEHOLDER = /<([^<>]+)>/g;
/** The same rule as in terminal.rs, which has the last word. */
const VALUE = /^[A-Za-z0-9][A-Za-z0-9._:/-]*$/;

export function SignInTab() {
  const { audit, auditing, refreshAudit, config } = useApp();
  const { catalog, selection } = useCatalog();
  const distro = distroChoice(audit, config, selection).target?.name;
  // A tool that is on both sides keeps its sign-in on each.
  const tools = catalog.items
    .filter((i) => i.auth)
    .flatMap((item) => item.sides.map((side) => ({ item, side })))
    .filter(({ item, side }) => sideState(audit, item.id, side) === 'installed' && (side === 'windows' || distro));

  if (!audit) {
    return (
      <p className="muted">
        {auditing ? 'Looking for installed tools.' : 'Your installed tools are not known yet. Check this PC again on the Home page.'}
      </p>
    );
  }
  return (
    <div className="stack">
      <p className="muted">Sign in to the tools on this PC. Each one opens in a terminal, and your credentials stay between you and the tool.</p>
      {tools.length === 0 ? (
        <Bar
          tone="info"
          title="No installed tool needs you to sign in"
          actions={
            <button type="button" className="btn" disabled={auditing} onClick={refreshAudit}>
              Check again
            </button>
          }
        />
      ) : (
        <ul className="card card--flush list">
          {tools.map(({ item, side }) => (
            <SignIn key={itemKey({ id: item.id, side })} item={item} side={side} distro={side === 'wsl' ? distro : undefined} />
          ))}
        </ul>
      )}
    </div>
  );
}

function SignIn({ item, side, distro }: { item: CatalogItem; side: ToolsIn; distro?: string }) {
  const { backend, attempt } = useApp();
  const { command, description } = item.auth!;
  const form = `signin-${item.id}-${side}`;
  const names = [...command.matchAll(PLACEHOLDER)].map((m) => m[1]);
  const [values, setValues] = useState<Record<string, string>>({});
  const [touched, setTouched] = useState(false);
  const valid = (name: string) => VALUE.test(values[name]?.trim() ?? '');
  const complete = names.every(valid);
  const full = command.replace(PLACEHOLDER, (all, name: string) => (valid(name) ? values[name].trim() : all));

  return (
    <li className="list__row" style={{ alignItems: 'flex-end' }}>
      <form
        className="grow stack stack--tight"
        id={form}
        noValidate
        onSubmit={(e) => {
          e.preventDefault();
          setTouched(true);
          if (complete) void attempt('The terminal could not be opened', () => backend.openTerminal({ kind: 'signIn', itemId: item.id, values, distro }));
        }}
      >
        <div>
          <h3>
            {item.name}
            {distro && <span className="muted" style={{ fontWeight: 400 }}> in {distro}</span>}
          </h3>
          <p className="muted">{description}</p>
        </div>
        {names.map((name) => (
          <div key={name} style={{ maxWidth: 320 }}>
            <Field label={name[0].toUpperCase() + name.slice(1)} error={touched && !valid(name) ? 'Enter a value without spaces.' : undefined}>
              <input className="input" spellCheck={false} value={values[name] ?? ''} onChange={(e) => setValues({ ...values, [name]: e.target.value })} />
            </Field>
          </div>
        ))}
        <code>{full}</code>
      </form>
      <div className="row">
        {complete && <CopyButton text={full} />}
        <button type="submit" form={form} className="btn" aria-label={`Sign in to ${item.name}`}>
          <SquareTerminal size={16} aria-hidden />
          Sign in
        </button>
      </div>
    </li>
  );
}
