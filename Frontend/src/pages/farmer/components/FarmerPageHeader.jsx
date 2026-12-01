export function FarmerPageHeader({
  title,
  subtitle = '',
  icon: Icon = null,
  badge = null,
  actions = null,
  breadcrumbs = null,
}) {
  return (
    <div className="mb-6">
      {breadcrumbs && <div className="mb-2">{breadcrumbs}</div>}

      <div className="flex flex-col lg:flex-row lg:items-center lg:justify-between gap-4 bg-white p-5 rounded-2xl border border-brand-border shadow-2xs">
        <div className="flex items-start gap-3.5">
          {Icon && (
            <div className="w-11 h-11 rounded-xl bg-brand-light text-brand-primary flex items-center justify-center shrink-0 border border-brand-secondary/30 shadow-2xs">
              <Icon className="w-6 h-6 stroke-2" />
            </div>
          )}
          <div>
            <div className="flex flex-wrap items-center gap-2.5">
              <h1 className="text-xl sm:text-2xl font-bold text-brand-primary tracking-tight">
                {title}
              </h1>
              {badge && (
                typeof badge === 'string' ? (
                  <span className="px-2.5 py-0.5 rounded-full text-xs font-semibold bg-brand-light text-brand-primary border border-brand-secondary/30">
                    {badge}
                  </span>
                ) : (
                  badge
                )
              )}
            </div>
            {subtitle && <p className="text-xs sm:text-sm text-brand-muted mt-1">{subtitle}</p>}
          </div>
        </div>

        {actions && <div className="flex flex-wrap items-center gap-2.5 shrink-0">{actions}</div>}
      </div>
    </div>
  );
}

export default FarmerPageHeader;
