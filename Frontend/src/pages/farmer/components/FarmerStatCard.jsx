import { TrendingUp, TrendingDown, ArrowUpRight } from 'lucide-react';

export function FarmerStatCard({
  title,
  value,
  description = '',
  subtitle = '',
  icon: Icon,
  trend = null, // { value: '+8.4%', direction: 'up' | 'down' } or null
  onClick = null,
  isActive = false,
}) {
  const Wrapper = onClick ? 'button' : 'div';
  const subText = description || subtitle;

  return (
    <Wrapper
      type={onClick ? 'button' : undefined}
      onClick={onClick || undefined}
      className={`group w-full min-h-[116px] text-left rounded-xl bg-white border p-4 shadow-xs flex flex-col justify-between gap-2 transition-all duration-200 ${
        isActive
          ? 'border-[#0F766E] ring-2 ring-[#0F766E]/25 bg-[#F0FDFA]/40'
          : 'border-[#E2E8F0]'
      } ${
        onClick
          ? 'hover:border-[#14B8A6] hover:shadow-md hover:-translate-y-0.5 cursor-pointer focus:outline-none focus:ring-2 focus:ring-[#0F766E]/20'
          : ''
      }`}
    >
      {/* Top Section: KPI Title on Left, Uniform Icon Container on Right */}
      <div className="flex items-center justify-between gap-2 w-full">
        <span className="text-[11px] font-bold uppercase tracking-wide text-[#64748B] leading-snug">
          {title}
        </span>

        {Icon && (
          <div className="w-9 h-9 min-w-[2.25rem] min-h-[2.25rem] rounded-lg bg-[#CCFBF1] text-[#0F766E] border border-[#14B8A6]/25 flex items-center justify-center shrink-0 group-hover:bg-[#0F766E] group-hover:text-white transition-colors duration-200">
            <Icon className="w-4 h-4 stroke-[2] shrink-0" />
          </div>
        )}
      </div>

      {/* Middle Section: Full-Width Large KPI Value */}
      <div className="w-full">
        <p className="text-lg xl:text-xl font-bold text-[#0F766E] tracking-tight leading-snug tabular-nums whitespace-nowrap truncate">
          {value}
        </p>
      </div>

      {/* Bottom Section: Supporting Info, Growth Indicator & Directional Arrow */}
      <div className="pt-2 border-t border-[#E2E8F0] flex items-center justify-between gap-2 w-full">
        <span className="text-[11px] font-medium text-[#64748B] truncate">
          {subText}
        </span>

        <div className="flex items-center gap-1.5 shrink-0">
          {trend && trend.value ? (
            <span
              className={`inline-flex items-center gap-0.5 text-[11px] font-bold px-2 py-0.5 rounded-full ${
                trend.direction === 'down'
                  ? 'bg-red-50 text-red-600'
                  : 'bg-[#DCFCE7] text-[#16A34A]'
              }`}
            >
              {trend.direction === 'down' ? (
                <TrendingDown className="w-3 h-3 shrink-0" />
              ) : (
                <TrendingUp className="w-3 h-3 shrink-0" />
              )}
              {trend.value}
            </span>
          ) : null}
          {onClick && (
            <ArrowUpRight className="w-3.5 h-3.5 text-[#64748B] group-hover:text-[#0F766E] group-hover:translate-x-0.5 group-hover:-translate-y-0.5 transition-all duration-200 shrink-0" />
          )}
        </div>
      </div>
    </Wrapper>
  );
}

export default FarmerStatCard;
