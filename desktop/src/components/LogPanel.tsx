import { Search, X } from 'lucide-react';
import { useLayoutEffect, useMemo, useRef, useState, useSyncExternalStore } from 'react';
import { useApp } from '../app-state';
import { CopyButton } from './ui';

const ROW = 18;
const OVERSCAN = 20;

/** The whole log, of which only the visible lines are drawn. */
/** `item` is the key of the only item whose lines are shown, and `name` what to call it. */
export function LogPanel({ item, name, onClearItem }: { item: string | null; name: string | null; onClearItem: () => void }) {
  const { logs } = useApp();
  const version = useSyncExternalStore(logs.subscribe, logs.snapshot);
  const [text, setText] = useState('');
  const [problems, setProblems] = useState(false);
  const lines = useMemo(() => {
    void version; // The store changes in place; this is what says so.
    return logs.filter({ text, item, problems });
  }, [logs, version, text, item, problems]);

  const view = useRef<HTMLDivElement>(null);
  const [scroll, setScroll] = useState({ top: 0, height: 400 });
  const [following, setFollowing] = useState(true);

  useLayoutEffect(() => {
    const element = view.current;
    if (element && following) element.scrollTop = element.scrollHeight;
  }, [following, version, lines]);

  useLayoutEffect(() => {
    const element = view.current;
    if (!element) return;
    const observer = new ResizeObserver(() => setScroll({ top: element.scrollTop, height: element.clientHeight }));
    observer.observe(element);
    return () => observer.disconnect();
  }, []);

  const first = Math.max(0, Math.min(lines.length, Math.floor(scroll.top / ROW)) - OVERSCAN);
  const last = Math.min(lines.length, Math.ceil((scroll.top + scroll.height) / ROW) + OVERSCAN);

  return (
    <section className="card card--flush run__panel" aria-label="Log">
      <div className="log__tools">
        <div className="search grow">
          <Search size={16} className="icon icon--muted" aria-hidden />
          <input className="input" type="search" placeholder="Search the log" aria-label="Search the log" value={text} onChange={(e) => setText(e.target.value)} />
        </div>
        <label className="row">
          <input type="checkbox" checked={problems} onChange={(e) => setProblems(e.target.checked)} />
          Problems only
        </label>
        <CopyButton text={() => lines.map((l) => l.text).join('\n')} />
      </div>
      {item && (
        <div className="log__tools">
          <span className="grow">
            Showing <strong>{name}</strong> only
          </span>
          <button type="button" className="btn btn--small" onClick={onClearItem}>
            <X size={14} aria-hidden />
            Show all
          </button>
        </div>
      )}
      <div
        ref={view}
        className="log__view"
        tabIndex={0}
        role="region"
        aria-label={`Log, ${lines.length} lines`}
        onScroll={(e) => {
          const { scrollTop, clientHeight, scrollHeight } = e.currentTarget;
          setScroll({ top: scrollTop, height: clientHeight });
          setFollowing(scrollHeight - scrollTop - clientHeight < ROW * 2);
        }}
      >
        <div className="log__space" style={{ height: lines.length * ROW + 12 }}>
          <div className="log__rows" style={{ transform: `translateY(${first * ROW + 6}px)` }}>
            {lines.slice(first, last).map((line, i) => (
              <div key={first + i} className={`log__row log__row--${line.level}`}>
                {line.text || ' '}
              </div>
            ))}
          </div>
        </div>
        {lines.length === 0 && (
          <p className="log__empty">{text || problems || item ? 'No matching lines.' : 'The log is empty.'}</p>
        )}
      </div>
    </section>
  );
}
