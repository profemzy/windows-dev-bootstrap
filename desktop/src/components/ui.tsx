import { AlertTriangle, Check, CheckCircle2, Copy, Info, X, XCircle } from 'lucide-react';
import { cloneElement, useEffect, useId, useRef, useState, type ReactElement, type ReactNode } from 'react';
import { useApp } from '../app-state';

export type Tone = 'info' | 'success' | 'warning' | 'danger';

const TONES = {
  info: { icon: Info, label: 'Information' },
  success: { icon: CheckCircle2, label: 'Success' },
  warning: { icon: AlertTriangle, label: 'Warning' },
  danger: { icon: XCircle, label: 'Error' },
};

export function ToneIcon({ tone, size = 16 }: { tone: Tone; size?: number }) {
  const { icon: Icon, label } = TONES[tone];
  return <Icon size={size} className={`icon icon--${tone}`} role="img" aria-label={label} />;
}

/** A message that stays on the page. */
export function Bar({ tone, title, children, actions }: { tone: Tone; title: string; children?: ReactNode; actions?: ReactNode }) {
  return (
    <div className={`bar bar--${tone}`} role={tone === 'danger' ? 'alert' : undefined}>
      <ToneIcon tone={tone} />
      <div className="grow">
        <h3>{title}</h3>
        {children && <div className="selectable">{children}</div>}
        {actions && <div className="bar__actions">{actions}</div>}
      </div>
    </div>
  );
}

export function Toasts() {
  const { toasts, dismiss } = useApp();
  return (
    <div className="toasts" role="status">
      {toasts.map(({ id, tone, title, detail }) => (
        <div key={id} className="toast">
          <div className={`bar bar--${tone}`}>
            <ToneIcon tone={tone} />
            <div className="grow">
              <h3>{title}</h3>
              {detail && <p className="selectable">{detail}</p>}
            </div>
            <button type="button" className="btn btn--quiet btn--small" aria-label="Dismiss" onClick={() => dismiss(id)}>
              <X size={14} aria-hidden />
            </button>
          </div>
        </div>
      ))}
    </div>
  );
}

interface FieldProps {
  label: string;
  hint?: ReactNode;
  error?: string;
  /** One input, select or textarea. */
  children: ReactElement<{ id?: string; 'aria-describedby'?: string; 'aria-invalid'?: boolean }>;
}

export function Field({ label, hint, error, children }: FieldProps) {
  const id = useId();
  const note = `${id}-note`;
  return (
    <div className="field">
      <label className="field__label" htmlFor={id}>
        {label}
      </label>
      {cloneElement(children, { id, 'aria-describedby': hint || error ? note : undefined, 'aria-invalid': error ? true : undefined })}
      {(error || hint) && (
        <div id={note} className={`small ${error ? 'field__error' : 'muted'}`}>
          {error || hint}
        </div>
      )}
    </div>
  );
}

export function Switch({ label, hint, checked, onChange }: { label: string; hint?: ReactNode; checked: boolean; onChange: (on: boolean) => void }) {
  const id = useId();
  return (
    <div className="switch">
      <input id={id} type="checkbox" role="switch" checked={checked} aria-describedby={`${id}-hint`} onChange={(e) => onChange(e.target.checked)} />
      <div>
        <label htmlFor={id}>{label}</label>
        <div id={`${id}-hint`} className="small muted">
          {hint}
        </div>
      </div>
    </div>
  );
}

/** `text` may be a function when it is large and only worth building on demand. */
export function CopyButton({ text, label = 'Copy' }: { text: string | (() => string); label?: string }) {
  const { attempt } = useApp();
  const [copied, setCopied] = useState(false);
  useEffect(() => {
    if (!copied) return;
    const timer = setTimeout(() => setCopied(false), 2000);
    return () => clearTimeout(timer);
  }, [copied]);
  const copy = async () => {
    const value = typeof text === 'string' ? text : text();
    setCopied(await attempt('The text could not be copied', () => navigator.clipboard.writeText(value)));
  };
  return (
    <button type="button" className="btn btn--small" onClick={() => void copy()}>
      {copied ? <Check size={14} aria-hidden /> : <Copy size={14} aria-hidden />}
      <span aria-live="polite">{copied ? 'Copied' : label}</span>
    </button>
  );
}

export function Command({ text }: { text: string }) {
  return (
    <div className="command">
      <code>{text}</code>
      <CopyButton text={text} />
    </div>
  );
}

interface ConfirmProps {
  title: string;
  children: ReactNode;
  action: string;
  cancel?: string;
  onConfirm: () => void;
  onClose: () => void;
}

/** Rendered only while open. */
export function Confirm({ title, children, action, cancel = 'Cancel', onConfirm, onClose }: ConfirmProps) {
  const ref = useRef<HTMLDialogElement>(null);
  const id = useId();
  useEffect(() => {
    const dialog = ref.current;
    dialog?.showModal();
    return () => dialog?.close();
  }, []);
  return (
    <dialog
      ref={ref}
      aria-labelledby={id}
      onCancel={(e) => {
        e.preventDefault();
        onClose();
      }}
    >
      <h2 id={id} style={{ marginBottom: 8 }}>
        {title}
      </h2>
      {children}
      <div className="dialog__actions">
        <button
          type="button"
          className="btn btn--primary"
          onClick={() => {
            onClose();
            onConfirm();
          }}
        >
          {action}
        </button>
        <button type="button" className="btn" onClick={onClose}>
          {cancel}
        </button>
      </div>
    </dialog>
  );
}

/** "a, b, c and 4 more" */
export function shortList(names: string[], most = 3): string {
  return names.length <= most + 1 ? names.join(', ') : `${names.slice(0, most).join(', ')} and ${names.length - most} more`;
}

export function plural(count: number, one: string, many = `${one}s`): string {
  return `${count} ${count === 1 ? one : many}`;
}
