import { AlertTriangle, CheckCircle2, Info, XCircle } from 'lucide-react';

interface StatusBadgeProps {
  tone: 'success' | 'warning' | 'danger' | 'info' | 'neutral';
  label: string;
  showIcon?: boolean;
}

export function StatusBadge({ tone, label, showIcon = true }: StatusBadgeProps) {
  const Icon =
    tone === 'success'
      ? CheckCircle2
      : tone === 'warning'
        ? AlertTriangle
        : tone === 'danger'
          ? XCircle
          : Info;

  return (
    <span className={`badge badge--${tone}`}>
      {showIcon && tone !== 'neutral' && <Icon size={12} aria-hidden="true" />}
      {label}
    </span>
  );
}
