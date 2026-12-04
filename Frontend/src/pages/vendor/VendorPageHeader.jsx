import VendorBreadcrumb from './VendorBreadcrumb';

export function VendorPageHeader({
  title,
  subtitle = '',
  icon: Icon = null,
  badge = null,
  actions = null,
  showBreadcrumb = true,
}) {
  return (
    <div className="mb-4">
      {showBreadcrumb && (
        <div className="mb-1.5">
          <VendorBreadcrumb customTitle={title} />
        </div>
      )}

      <div className="flex flex-col lg:flex-row lg:items-center lg:justify-between gap-3 bg-brand-surface p-4 rounded-xl border border-brand-border shadow-2xs">
        <div className="flex items-start gap-3">
          {Icon && (
            <div className="w-9 h-9 rounded-lg bg-brand-light text-brand-primary flex items-center justify-center shrink-0 border border-brand-secondary/30">
              <Icon className="w-5 h-5" />
            </div>
          )}
          <div>
            <div className="flex flex-wrap items-center gap-2">
              <h1 className="text-lg sm:text-xl font-bold text-brand-primary tracking-tight">
                {title}
              </h1>
              {typeof badge === 'string' ? (
                <span className="px-2 py-0.5 rounded-full text-[11px] font-semibold bg-brand-light text-brand-primary border border-brand-secondary/30">
                  {badge}
                </span>
              ) : (
                badge
              )}
            </div>
            {subtitle && <p className="text-xs text-brand-muted mt-0.5">{subtitle}</p>}
          </div>
        </div>

        {actions && <div className="flex flex-wrap items-center gap-2 shrink-0">{actions}</div>}
      </div>
    </div>
  );
}

export default VendorPageHeader;
