const STATUS_STYLE_MAP = {
  Active: 'bg-brand-success-light text-brand-success border-brand-success/20',
  Inactive: 'bg-brand-background text-brand-muted border-brand-border',
  New: 'bg-brand-light text-brand-primary border-brand-secondary/30',
  Confirmed: 'bg-brand-light text-brand-primary border-brand-secondary/30',
  Verified: 'bg-brand-success-light text-brand-success border-brand-success/20',
  Processing: 'bg-brand-warning-light text-brand-warning border-brand-warning/20',
  Packed: 'bg-[#E0F2FE] text-[#0369A1] border-[#0369A1]/20',
  Shipped: 'bg-brand-light text-brand-primary border-brand-secondary/30',
  Delivered: 'bg-brand-success-light text-[#15803D] border-[#15803D]/20',
  Completed: 'bg-brand-success-light text-brand-success border-brand-success/20',
  Cancelled: 'bg-brand-error-light text-brand-error border-brand-error/20',
  Pending: 'bg-brand-warning-light text-brand-warning border-brand-warning/20',
  Sent: 'bg-brand-light text-brand-primary border-brand-secondary/30',
  Expired: 'bg-brand-error-light text-brand-error border-brand-error/20',
  Failed: 'bg-brand-error-light text-brand-error border-brand-error/20',
  'Failed Attempt': 'bg-brand-error-light text-brand-error border-brand-error/20',
  Rejected: 'bg-brand-error-light text-brand-error border-brand-error/20',
  'In Stock': 'bg-brand-success-light text-brand-success border-brand-success/20',
  'Low Stock': 'bg-brand-warning-light text-brand-warning border-brand-warning/20',
  'Out of Stock': 'bg-brand-error-light text-brand-error border-brand-error/20',
  High: 'bg-brand-error-light text-brand-error border-brand-error/20',
  Medium: 'bg-brand-warning-light text-brand-warning border-brand-warning/20',
  Low: 'bg-brand-light text-brand-primary border-brand-secondary/30',
};

export function CustomerStatusBadge({ status, size = 'sm', className = '' }) {
  const label = status || 'Unknown';
  const styleClass =
    STATUS_STYLE_MAP[label] ||
    'bg-brand-light/70 text-brand-primary border-brand-secondary/30';

  const sizeClass =
    size === 'xs'
      ? 'px-2 py-0.5 text-[11px]'
      : size === 'md'
      ? 'px-3 py-1 text-xs'
      : 'px-2.5 py-0.5 text-xs';

  return (
    <span
      className={`inline-flex items-center gap-1.5 font-semibold rounded-full border whitespace-nowrap ${sizeClass} ${styleClass} ${className}`}
    >
      <span className="w-1.5 h-1.5 rounded-full bg-current opacity-80 shrink-0" />
      {label}
    </span>
  );
}

export default CustomerStatusBadge;

