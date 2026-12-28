import { AlertTriangle, CheckCircle2, Info, X, XCircle } from 'lucide-react';
import type { ToastMessage } from '../types/bootstrap';

interface ToastHostProps {
  toasts: ToastMessage[];
  onDismiss: (id: string) => void;
}

export function ToastHost({ toasts, onDismiss }: ToastHostProps) {
  if (toasts.length === 0) return null;

  return (
    <div className="toast-stack" role="status" aria-live="polite">
      {toasts.map((toast) => {
        const Icon =
          toast.tone === 'success'
            ? CheckCircle2
            : toast.tone === 'warning'
              ? AlertTriangle
              : toast.tone === 'danger'
                ? XCircle
                : Info;

        const iconColor =
          toast.tone === 'success'
            ? 'var(--success)'
            : toast.tone === 'warning'
              ? 'var(--warning)'
              : toast.tone === 'danger'
                ? 'var(--danger)'
                : 'var(--accent)';

        return (
          <div key={toast.id} className="toast-item">
            <Icon
              size={16}
              style={{ color: iconColor, flexShrink: 0, marginTop: 1 }}
              aria-hidden="true"
            />
            <div style={{ flex: 1, minWidth: 0 }}>
              <div style={{ fontWeight: 600 }}>{toast.title}</div>
              {toast.detail && (
                <div style={{ color: 'var(--text-secondary)', marginTop: 2 }}>{toast.detail}</div>
              )}
            </div>
            <button
              type="button"
              className="btn btn--subtle btn--sm"
              aria-label="Dismiss notification"
              onClick={() => onDismiss(toast.id)}
              style={{ padding: 4, minHeight: 24 }}
            >
              <X size={13} aria-hidden="true" />
            </button>
          </div>
        );
      })}
    </div>
  );
}
