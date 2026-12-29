import { itemKey, type LogLevel, type RunEvent } from './run';

export interface LogLine {
  level: LogLevel;
  text: string;
  /** The key of the item being handled when the line was printed. */
  item: string | null;
}

const MAX_LINES = 50_000;

/** Log lines live outside React state: thousands can arrive per second, and only a screenful is drawn. */
export class LogStore {
  private lines: LogLine[] = [];
  private item: string | null = null;
  private version = 0;
  private listeners = new Set<() => void>();

  push(events: RunEvent[]): void {
    let changed = false;
    for (const event of events) {
      if (event.type === 'log') {
        this.lines.push({ level: event.level, text: event.text, item: this.item });
        changed = true;
      } else if (event.type === 'started') {
        this.lines = [];
        this.item = null;
        changed = true;
      } else if (event.type === 'itemStart') {
        this.item = itemKey(event);
      } else if (event.type === 'itemDone' || event.type === 'stepDone') {
        this.item = null;
      }
    }
    if (this.lines.length > MAX_LINES * 1.1) this.lines = this.lines.slice(-MAX_LINES);
    if (changed) {
      this.version += 1;
      for (const listener of this.listeners) listener();
    }
  }

  subscribe = (listener: () => void): (() => void) => {
    this.listeners.add(listener);
    return () => this.listeners.delete(listener);
  };

  snapshot = (): number => this.version;

  filter({ text = '', item = null, problems = false }: { text?: string; item?: string | null; problems?: boolean }): LogLine[] {
    const needle = text.trim().toLowerCase();
    if (!needle && !item && !problems) return this.lines;
    return this.lines.filter(
      (line) =>
        (!item || line.item === item) &&
        (!problems || line.level === 'error' || line.level === 'warn') &&
        (!needle || line.text.toLowerCase().includes(needle)),
    );
  }
}
