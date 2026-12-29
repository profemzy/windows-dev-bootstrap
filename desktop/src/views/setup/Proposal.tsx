import { useEffect, useId, useMemo, useRef, useState, type ReactNode } from 'react';
import { useApp, useCatalog, type Assistant } from '../../app-state';
import { Bar, Confirm, plural } from '../../components/ui';
import {
  applyProposal,
  changeProposal,
  choose,
  CONTAINER_ENGINES,
  effectOf,
  NEVER_TICKED,
  overview,
  tick,
  type Effect,
  type Proposal as Suggestion,
  type ProposedItem,
  type Topic,
} from '../../core/assistant/proposal';
import { suggestWithModel } from '../../core/assistant/model';
import { matchWords, mentionsRole } from '../../core/assistant/words';
import type { Catalog, CatalogItem } from '../../core/catalog';
import { isCustomised, resolveSelection } from '../../core/selection';
import { ModelState, useModel } from '../useModel';
import { ChatAssistant } from './ChatAssistant';
import { DESCRIPTION_ID } from './Describe';
import { SentPreview } from './SentPreview';

/** Our own questions. An answer from a model only says which topic is open. */
const QUESTIONS: Record<Topic, { ask: string; more?: string; options: (item: CatalogItem) => boolean }> = {
  containers: { ask: 'How do you run containers?', options: (i) => i.exclusiveGroup === CONTAINER_ENGINES },
  cloud: { ask: 'Which clouds do you use?', more: 'Which other clouds do you use?', options: (i) => ['aws-cli', 'azure-cli', 'gcloud', 'oci-cli', 'doctl', 'hcloud'].includes(i.id) },
  editor: { ask: 'Which editors do you use?', more: 'Which other editors do you use?', options: (i) => ['vscode', 'visual-studio', 'jetbrains-toolbox', 'cursor', 'zed', 'neovim'].includes(i.id) },
};

/** Where the name of the tool does not answer our question. */
const ANSWERS: Record<string, string> = {
  'docker-cli': 'On another machine, with the Docker command line',
  'aws-cli': 'AWS',
  'azure-cli': 'Azure',
  gcloud: 'Google Cloud',
  'oci-cli': 'Oracle Cloud',
  doctl: 'DigitalOcean',
  hcloud: 'Hetzner Cloud',
};

const nodeName = (version: string) => `Node.js ${version === 'lts' ? 'LTS' : version}`;

/** What a change did, in words. */
function describeEffect(catalog: Catalog, effect: Effect): string {
  const names = (ids: string[]) => ids.slice(0, 6).map((id) => catalog.item.get(id)!.name).join(', ') + (ids.length > 6 ? ` and ${ids.length - 6} more` : '');
  const parts = [
    effect.role && `Role: ${catalog.profiles.find((p) => p.id === effect.role)!.name}.`,
    effect.added.length > 0 && `Added: ${names(effect.added)}.`,
    effect.removed.length > 0 && `Left out: ${names(effect.removed)}.`,
    effect.nodeVersion && `Version: ${nodeName(effect.nodeVersion)}.`,
    effect.pythonVersion && `Version: Python ${effect.pythonVersion}.`,
  ].filter(Boolean);
  return parts.length > 0 ? parts.join(' ') : 'Nothing changed. The setup already matches.';
}

export function Proposal({ steps, open }: { steps: ReactNode; open: NonNullable<Assistant['open']> }) {
  const { config, setConfig, assistant, setAssistant, go, connection } = useApp();
  const model = useModel();
  const { catalog } = useCatalog();
  const { suggested, current, changed, dropped } = open;
  const [request, setRequest] = useState('');
  const [status, setStatus] = useState('');
  const [noMatch, setNoMatch] = useState(false);
  const [asking, setAsking] = useState(false);
  const heading = useRef<HTMLHeadingElement>(null);
  const page = useRef<HTMLDivElement>(null);
  const roleId = useId();
  const changeId = useId();
  const engineName = useId();

  // A new page: say so, and start at the top.
  useEffect(() => heading.current?.focus(), []);

  const view = useMemo(() => overview(catalog, config, suggested, current), [catalog, config, suggested, current]);
  const after = useMemo(() => resolveSelection(catalog, applyProposal(catalog, config, current)), [catalog, config, current]);
  const change = useMemo(() => ({ current, request }), [current, request]);

  const update = (next: Suggestion) => setAssistant({ open: { ...open, current: next } });
  const replace = (next: Suggestion, unknown: string[]) => {
    const effect = effectOf(catalog, config, current, next);
    setAssistant({ open: { suggested: next, current: next, changed: [...effect.added, ...effect.removed], dropped: unknown } });
    setRequest('');
    setStatus(describeEffect(catalog, effect));
    page.current?.scrollTo({ top: 0 });
    heading.current?.focus();
  };
  const updateSetup = () => {
    if (!connection) return updateByWords();
    void model.run(async (ask) => {
      const { proposal, dropped: unknown } = await suggestWithModel(ask, catalog, assistant.description, connection.size, change);
      return () => replace(proposal, unknown);
    });
  };
  const updateByWords = () => {
    model.clear();
    const wanted = matchWords(request, catalog);
    const role = mentionsRole(request, catalog);
    const useful = wanted.items.length > 0 || wanted.unclear.length > 0 || role || wanted.nodeVersion || wanted.pythonVersion;
    if (useful) replace(changeProposal(catalog, current, wanted, role), dropped);
    else setNoMatch(true);
  };

  const back = () => {
    setAssistant({ open: null });
    requestAnimationFrame(() => document.getElementById(DESCRIPTION_ID)?.focus());
  };
  const accept = () => {
    const applied = applyProposal(catalog, config, current);
    setConfig(() => applied);
    setAssistant({ open: null, undo: { before: config, applied } });
    go('setup', 'tools');
  };
  const ownChanges = isCustomised(config) && config !== assistant.undo?.applied;

  const listed = new Set(suggested.items.map((i) => i.id));
  const engine = (id: string) => suggested.unclear.includes('containers') && QUESTIONS.containers.options(catalog.item.get(id)!);
  const add = view.add.filter((i) => !engine(i.id));
  const maybe = view.maybe.filter((i) => !engine(i.id));
  // What the user named comes first: it answers "did it see that I use this?". Then tools before settings.
  const rank = (i: CatalogItem) => (listed.has(i.id) ? 0 : i.kind === 'tool' ? 1 : 2);
  const included = [...view.included].sort((a, b) => rank(a) - rank(b));
  const versions = [current.nodeVersion && nodeName(current.nodeVersion), current.pythonVersion && `Python ${current.pythonVersion}`].filter(Boolean);

  const row = (item: ProposedItem) => (
    <Row
      key={item.id}
      suggested={item}
      item={catalog.item.get(item.id)!}
      ticked={current.items.some((i) => i.id === item.id && i.ticked)}
      stays={view.stays.get(item.id) ?? []}
      changed={changed.includes(item.id)}
      onTick={(on) => update(tick(catalog, current, item.id, on))}
    />
  );

  return (
    <>
      <div className="page__scroll" ref={page}>
        <div className="page__inner">
          {steps}
          <div className="stack proposal">
            <div className="row row--between row--wrap">
              <h1 ref={heading} tabIndex={-1}>
                Suggested setup
              </h1>
              <div className="row">
                <label htmlFor={roleId}>Role</label>
                <select id={roleId} className="input" style={{ width: 'auto' }} value={current.role} onChange={(e) => update({ ...current, role: e.target.value })}>
                  {catalog.profiles.map((p) => (
                    <option key={p.id} value={p.id}>
                      {p.name}
                    </option>
                  ))}
                </select>
              </div>
            </div>
            <div>
              <p>
                {plural(view.counts.role, 'item')} {view.counts.role === 1 ? 'comes' : 'come'} with this role. {view.counts.added} would be added and {view.counts.removed} left out.
              </p>
              {current.source === 'model' && <p>Suggested by {connection?.model ?? 'your AI model'}. It can be wrong, so check the list.</p>}
              {versions.length > 0 && <p>You asked for {versions.join(' and ')}.</p>}
              <p role="status">{status && <strong>{status}</strong>}</p>
            </div>

            {suggested.unclear.map((topic) => {
              const { options, more, ...question } = QUESTIONS[topic];
              const all = catalog.items.filter(options);
              // Those with a row of their own are answered there.
              const list = more ? all.filter((i) => !listed.has(i.id)) : all;
              const ask = more && list.length < all.length ? more : question.ask;
              if (list.length === 0) return null;
              const one = topic === 'containers';
              return (
                <fieldset key={topic} className="card">
                  <legend className="visually-hidden">{ask}</legend>
                  <h2 aria-hidden>{ask}</h2>
                  <div className="row row--wrap" style={{ gap: '8px 24px' }}>
                    {list.map((i) => (
                      <label key={i.id} className="row">
                        <input
                          type={one ? 'radio' : 'checkbox'}
                          name={one ? engineName : undefined}
                          checked={after.has(i.id)}
                          onChange={(e) => update(choose(catalog, current, i.id, e.target.checked))}
                        />
                        {ANSWERS[i.id] ?? i.name}
                      </label>
                    ))}
                  </div>
                </fieldset>
              );
            })}

            {add.length > 0 && <Section title="Add">{add.map(row)}</Section>}
            {maybe.length > 0 && (
              <Section title="You may also want" note="Your text does not clearly ask for these, so they are not ticked.">
                {maybe.map(row)}
              </Section>
            )}
            {view.leaveOut.length + view.replaced.length > 0 && (
              <Section title="Leave out" note={view.leaveOut.length > 0 ? 'What is ticked here is not installed.' : undefined}>
                {view.leaveOut.map(row)}
                {view.replaced.map(({ item, by }) => (
                  <div key={item.id} className="item">
                    <span style={{ width: 18 }} />
                    <div>
                      <div>{item.name}</div>
                      <div className="small muted">
                        Replaced by {by}: only one {item.exclusiveGroup === CONTAINER_ENGINES ? 'container engine' : 'of these'} can be selected.
                      </div>
                    </div>
                  </div>
                ))}
              </Section>
            )}
            {view.needed.length > 0 && <p>Also added, because your choices need them: {view.needed.map((i) => i.name).join(', ')}.</p>}
            {included.length > 0 && (
              <details>
                <summary>
                  Already in this role: {included.slice(0, 5).map((i) => i.name).join(', ')}
                  {included.length > 5 && ` and ${included.length - 5} more`}
                </summary>
                <ul className="review-items" style={{ marginTop: 8 }}>
                  {included.map((i) => (
                    <li key={i.id}>{i.name}</li>
                  ))}
                </ul>
              </details>
            )}
            {current.missing.length > 0 && (
              <p>
                Not in the list: {current.missing.join(', ')}. Install {current.missing.length === 1 ? 'it' : 'them'} yourself after setup.
              </p>
            )}
            {dropped.length > 0 && (
              <Bar tone="info" title="Some names in the answer are not in the list">
                Ignored: {dropped.slice(0, 10).join(', ')}
                {dropped.length > 10 && ` and ${dropped.length - 10} more`}.
              </Bar>
            )}

            <section className="card describe" aria-label="Change something">
              <form
                className="field"
                onSubmit={(e) => {
                  e.preventDefault();
                  if (request.trim() !== '' && !model.busy) updateSetup();
                }}
              >
                <label className="field__label" htmlFor={changeId}>
                  Change something
                </label>
                <div className="row">
                  <input
                    id={changeId}
                    className="input"
                    maxLength={1000}
                    placeholder="For example: no Kubernetes tools, and add Go"
                    value={request}
                    readOnly={model.busy}
                    onChange={(e) => {
                      model.clear();
                      setRequest(e.target.value);
                      setNoMatch(false);
                    }}
                  />
                  <button type="submit" className="btn" disabled={request.trim() === '' || model.busy}>
                    Update
                  </button>
                </div>
              </form>
              {connection && <p className="small muted">Update sends your description, your current choices and this change to {connection.host}.</p>}
              {connection && request.trim() !== '' && <SentPreview text={assistant.description} change={change} />}
              <ModelState model={model} onWords={updateByWords} />
              <p role="status" className={noMatch ? undefined : 'visually-hidden'}>
                {noMatch && 'No tool in the list matches these words.'}
              </p>
              <ChatAssistant text={assistant.description} change={change} onRead={replace} />
            </section>
          </div>
        </div>
      </div>
      <footer className="page__footer">
        <span className="grow muted" aria-live="polite">
          {plural(view.counts.total, 'item')} selected. Nothing is installed yet.
        </span>
        <button type="button" className="btn" onClick={back}>
          Back
        </button>
        <button type="button" className="btn btn--primary" disabled={view.counts.total === 0} onClick={() => (ownChanges ? setAsking(true) : accept())}>
          Use this setup
        </button>
      </footer>
      {asking && (
        <Confirm title="Replace your list of tools?" action="Use this setup" onClose={() => setAsking(false)} onConfirm={accept}>
          <p>You have changed the list of tools. The suggested setup replaces it. Your other options stay as they are, and you can undo this in the next step.</p>
        </Confirm>
      )}
    </>
  );
}

function Section({ title, note, children }: { title: string; note?: string; children: ReactNode }) {
  const id = useId();
  return (
    <section aria-labelledby={id}>
      <h2 id={id}>{title}</h2>
      {note && (
        <p className="muted" style={{ marginBottom: 8 }}>
          {note}
        </p>
      )}
      <div className="card card--flush list">{children}</div>
    </section>
  );
}

interface RowProps {
  item: CatalogItem;
  suggested: ProposedItem;
  ticked: boolean;
  /** What still needs an item that should be left out. */
  stays: string[];
  changed: boolean;
  onTick: (on: boolean) => void;
}

function Row({ item, suggested, ticked, stays, changed, onTick }: RowProps) {
  const id = useId();
  return (
    <div className="item">
      <input id={id} type="checkbox" checked={ticked} aria-label={suggested.want ? item.name : `Leave out ${item.name}`} aria-describedby={`${id}-more`} onChange={(e) => onTick(e.target.checked)} />
      <label htmlFor={id}>
        <div>{item.name}</div>
        <div id={`${id}-more`} className="small muted">
          <div className="proposal__evidence">{suggested.evidence ? `You wrote \u201c${suggested.evidence.text}\u201d.` : 'Not in your text.'}</div>
          <div>
            {item.description}
            {suggested.want && NEVER_TICKED.has(item.id) && ' It opens a network path or copies data to other places, so you decide.'}
          </div>
          {suggested.reason && <div className="proposal__evidence">Reason in the answer: {suggested.reason}</div>}
          {stays.length > 0 && <strong>It stays, because it is needed by {stays.slice(0, 3).join(', ')}.</strong>}
        </div>
      </label>
      <div className="item__side">
        {changed && <span className="tag tag--success">Changed</span>}
        {suggested.want && item.requiresAdmin && <span className="tag">Administrator</span>}
      </div>
    </div>
  );
}
