import CustomerBreadcrumb from '../layout/CustomerBreadcrumb';

export function CustomerPageHeader({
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
          <CustomerBreadcrumb customTitle={title} />
        </div>
      )}

      <div className="flex flex-col lg:flex-row lg:items-center lg:justify-between gap-3 bg-white p-3.5 sm:p-4 rounded-xl border border-[#E2E8F0] shadow-2xs">
        <div className="flex items-start gap-3 min-w-0">
          {Icon && (
            <div className="w-9 h-9 rounded-lg bg-[#CCFBF1] text-[#0F766E] flex items-center justify-center shrink-0 border border-[#14B8A6]/30">
              <Icon className="w-5 h-5" />
            </div>
          )}
          <div className="min-w-0">
            <div className="flex flex-wrap items-center gap-2">
              <h1 className="text-lg sm:text-xl font-bold text-[#0F766E] tracking-tight">
                {title}
              </h1>
              {typeof badge === 'string' ? (
                <span className="px-2 py-0.5 rounded-full text-[11px] font-semibold bg-[#CCFBF1] text-[#0F766E] border border-[#14B8A6]/30">
                  {badge}
                </span>
              ) : (
                badge
              )}
            </div>
            {subtitle && <p className="text-xs text-[#64748B] mt-0.5">{subtitle}</p>}
          </div>
        </div>

        {actions && <div className="flex flex-wrap items-center gap-2.5 shrink-0">{actions}</div>}
      </div>
    </div>
  );
}

export default CustomerPageHeader;

