import React from 'react';

export const SectionCard = ({
  title,
  subtitle,
  icon: Icon = null,
  action = null,
  badge = null,
  children,
  className = '',
  bodyClassName = 'p-4 sm:p-5',
}) => {
  return (
    <div className={`bg-white rounded-xl border border-[#E2E8F0] shadow-xs overflow-hidden transition-all duration-200 ${className}`}>
      {(title || subtitle || action || badge || Icon) && (
        <div className="px-4 py-3 sm:px-5 border-b border-[#E2E8F0] flex flex-wrap items-center justify-between gap-3 bg-white">
          <div className="flex items-center gap-2.5">
            {Icon && (
              <div className="w-8 h-8 rounded-lg bg-[#CCFBF1] border border-[#14B8A6]/25 flex items-center justify-center text-[#0F766E] flex-shrink-0">
                <Icon className="w-4 h-4" />
              </div>
            )}
            <div>
              <div className="flex items-center gap-2">
                <h3 className="text-sm sm:text-[15px] font-bold text-[#1F2937]">{title}</h3>
                {badge}
              </div>
              {subtitle && <p className="text-xs text-[#64748B] mt-0.5">{subtitle}</p>}
            </div>
          </div>
          {action && <div className="flex items-center gap-2">{action}</div>}
        </div>
      )}

      <div className={bodyClassName}>{children}</div>
    </div>
  );
};

export default SectionCard;

