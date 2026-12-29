import { ExternalLink, Search, ShieldCheck } from 'lucide-react';
import { useId, useRef, useState } from 'react';
import { useApp, useCatalog } from '../../app-state';
import { Bar, shortList } from '../../components/ui';
import { itemState } from '../../core/audit';
import { undoProposal } from '../../core/assistant/proposal';
import { itemName, type CatalogComponent, type CatalogItem } from '../../core/catalog';
import { ToolsPlace } from './ToolsPlace';
import { clearComponent, clearGroup, neededBy, setItem, suggestComponent } from '../../core/selection';

type Show = 'all' | 'selected' | 'missing';

export function ToolsStep() {
  const { audit, assistant, setAssistant, config, setConfig, notify } = useApp();
  const { undo } = assistant;
  const { catalog, catalogs, selection } = useCatalog();
  // Not every place for tools has something in every part.
  const parts = catalog.components.filter((c) => catalog.items.some((i) => i.component === c.id));
  const [opened, setCurrent] = useState(selection.components[0]);
  const current = (parts.find((c) => c.id === opened) ?? parts.find((c) => selection.components.includes(c.id)) ?? parts[0]).id;
  const [query, setQuery] = useState('');
  const [show, setShow] = useState<Show>('all');

  const picker = useRef<HTMLDivElement>(null);

  const words = query.toLowerCase().split(/\s+/).filter(Boolean);
  const searching = words.length > 0 || show !== 'all';
  const matches = (item: CatalogItem) => {
    const text = `${item.name} ${item.id} ${item.description} ${item.group}`.toLowerCase();
    return (
      words.every((w) => text.includes(w)) &&
      (show !== 'selected' || selection.has(item.id)) &&
      (show !== 'missing' || itemState(audit, item) !== 'installed')
    );
  };
  const shown = parts
    .filter((c) => searching || c.id === current)
    .map((component) => ({ component, items: catalog.items.filter((i) => i.component === component.id && matches(i)) }))
    .filter(({ items }) => items.length > 0);
  const categories = [...new Set(parts.map((c) => c.category))];

  return (
    <div className="stack">
      {undo && (
        <Bar
          tone="success"
          title="The suggested setup is selected"
          actions={
            <>
              <button
                type="button"
                className="btn"
                onClick={() => {
                  setConfig((c) => undoProposal(c, undo.before, undo.applied));
                  setAssistant({ undo: null });
                  notify('info', 'Your previous choices are back');
                }}
              >
                Undo
              </button>
              <button type="button" className="btn" onClick={() => setAssistant({ undo: null })}>
                Keep
              </button>
            </>
          }
        >
          Nothing is installed yet. Change anything you like here.
        </Bar>
      )}
      <ToolsPlace />
      {selection.elsewhere.length > 0 && (
        <Bar tone="info" title={`Only available with your tools in ${config.toolsIn === 'wsl' ? 'Windows' : 'Linux'}`}>
          {selection.elsewhere.map((id) => itemName(catalogs[config.toolsIn === 'wsl' ? 'windows' : 'wsl'], id)).join(', ')}. Setup leaves this out for now, and keeps your choice.
        </Bar>
      )}
      <div className="row row--wrap">
        <div className="search grow">
          <Search size={16} className="icon icon--muted" aria-hidden />
          <input className="input" type="search" placeholder="Search all tools and settings" aria-label="Search all tools and settings" value={query} onChange={(e) => setQuery(e.target.value)} />
        </div>
        <select className="input" style={{ width: 'auto' }} aria-label="Show" value={show} onChange={(e) => setShow(e.target.value as Show)}>
          <option value="all">Show all</option>
          <option value="selected">Selected</option>
          <option value="missing" disabled={!audit}>
            Not installed yet
          </option>
        </select>
      </div>
      <div className="picker" ref={picker}>
        <nav className="picker__nav" aria-label="Categories">
          {categories.map((category) => (
            <div key={category}>
              <div className="picker__category small muted">{category}</div>
              {parts
                .filter((c) => c.category === category)
                .map((component) => {
                  const own = catalog.items.filter((i) => i.component === component.id);
                  return (
                    <button
                      key={component.id}
                      type="button"
                      className="picker__link"
                      aria-current={!searching && component.id === current ? 'true' : undefined}
                      onClick={() => {
                        setCurrent(component.id);
                        setQuery('');
                        setShow('all');
                        // Start at the top of the new list, not where the last one was left.
                        if (picker.current!.getBoundingClientRect().top < 0) picker.current!.scrollIntoView();
                      }}
                    >
                      <span>{component.name}</span>
                      <span className="muted" aria-label={`${own.filter((i) => selection.has(i.id)).length} of ${own.length} selected`}>
                        {own.filter((i) => selection.has(i.id)).length}/{own.length}
                      </span>
                    </button>
                  );
                })}
            </div>
          ))}
        </nav>
        <div className="stack stack--loose grow">
          {shown.map(({ component, items }) => (
            <ComponentItems key={component.id} component={component} items={items} />
          ))}
          {shown.length === 0 && (
            <p className="muted">
              {show === 'selected' && words.length === 0 ? 'Nothing is selected yet.' : 'No tool matches. Try another word, or show all.'}
            </p>
          )}
        </div>
      </div>
      <p className="visually-hidden" aria-live="polite">
        {searching ? `${shown.reduce((n, s) => n + s.items.length, 0)} matches` : ''}
      </p>
    </div>
  );
}

function ComponentItems({ component, items }: { component: CatalogComponent; items: CatalogItem[] }) {
  const { config, setConfig } = useApp();
  const { catalog, selection } = useCatalog();
  const own = catalog.items.filter((i) => i.component === component.id);
  const count = own.filter((i) => selection.has(i.id)).length;
  const suggested = suggestComponent(catalog, config, component.id);
  const hasSuggestions = suggested !== config && own.some((i) => i.default);
  const groups = [...new Set(items.map((i) => i.group))];

  return (
    <section className="stack">
      <div className="row row--between row--wrap" style={{ alignItems: 'flex-start' }}>
        <div style={{ flex: '1 1 200px' }}>
          <h2>{component.name}</h2>
          <p className="muted">{component.description}</p>
        </div>
        <div className="row">
          {hasSuggestions && (
            <button type="button" className="btn" onClick={() => setConfig((c) => suggestComponent(catalog, c, component.id))}>
              Use suggested
            </button>
          )}
          <button type="button" className="btn" disabled={count === 0} onClick={() => setConfig((c) => clearComponent(catalog, c, component.id))}>
            Clear
          </button>
        </div>
      </div>
      {!own.some((i) => i.default) && count === 0 && <p>Nothing here is selected for you. Choose the ones you want.</p>}
      {groups.map((group) => (
        <Group key={group} title={group} items={items.filter((i) => i.group === group)} />
      ))}
    </section>
  );
}

function Group({ title, items }: { title: string; items: CatalogItem[] }) {
  const { config, setConfig } = useApp();
  const { catalog, selection } = useCatalog();
  const exclusive = items[0].exclusiveGroup;
  const name = useId();
  if (!exclusive) {
    return (
      <fieldset>
        <legend style={{ marginBottom: 8 }}>{title}</legend>
        <div className="card card--flush list">
          {items.map((item) => (
            <Item key={item.id} item={item} />
          ))}
        </div>
      </fieldset>
    );
  }
  const none = !catalog.items.some((i) => i.exclusiveGroup === exclusive && selection.has(i.id));
  return (
    <fieldset>
      <legend style={{ marginBottom: 8 }}>
        {title} <span className="muted" style={{ fontWeight: 400 }}>(choose one)</span>
      </legend>
      <div className="card card--flush list">
        {items.map((item) => (
          <Item key={item.id} item={item} radio={name} />
        ))}
        <div className="item">
          <input id={`${name}-none`} type="radio" name={name} checked={none} onChange={() => setConfig(() => clearGroup(catalog, config, exclusive))} />
          <label htmlFor={`${name}-none`}>None</label>
        </div>
      </div>
    </fieldset>
  );
}

function Item({ item, radio }: { item: CatalogItem; radio?: string }) {
  const { audit, auditing, backend, attempt, config, setConfig } = useApp();
  const { catalog, selection } = useCatalog();
  const id = useId();
  const selected = selection.has(item.id);
  const needed = selected ? neededBy(catalog, selection, item.id) : [];
  const needs = (item.requires ?? []).filter((r) => !selection.has(r)).map((r) => catalog.item.get(r)!.name);
  const state = itemState(audit, item);

  return (
    <div className="item">
      <input
        id={id}
        type={radio ? 'radio' : 'checkbox'}
        name={radio}
        checked={selected}
        disabled={!radio && needed.length > 0}
        aria-describedby={`${id}-more`}
        onChange={(e) => {
          const on = e.target.checked;
          setConfig((c) => setItem(catalog, c, item.id, on));
        }}
      />
      <label htmlFor={id}>
        <div>{item.name}</div>
        <div id={`${id}-more`} className="small muted">
          {item.description}
          {needed.length > 0 && <strong> Needed by {shortList(needed)}.</strong>}
          {needs.length > 0 && ` Also adds ${needs.join(', ')}.`}
        </div>
      </label>
      <div className="item__side">
        {config.toolsIn === 'wsl' && item.sides.includes('wsl') && <span className="tag">{item.sides.length > 1 ? 'Windows and Linux' : 'Linux'}</span>}
        {item.requiresAdmin && item.sides.includes('windows') && state !== 'installed' && (
          <span className="tag">
            <ShieldCheck size={14} aria-hidden />
            Administrator
          </span>
        )}
        {state === 'installed' && <span className="tag tag--success">{item.kind === 'setting' ? 'Done' : 'Installed'}</span>}
        {audit && !auditing && state === 'unknown' && <span className="tag">Status unknown</span>}
        {item.homepage && (
          <button
            type="button"
            className="btn btn--quiet btn--small"
            aria-label={`${item.name} website`}
            title="Website"
            onClick={() => void attempt('The website could not be opened', () => backend.openUrl(item.homepage!))}
          >
            <ExternalLink size={14} aria-hidden />
          </button>
        )}
      </div>
    </div>
  );
}
