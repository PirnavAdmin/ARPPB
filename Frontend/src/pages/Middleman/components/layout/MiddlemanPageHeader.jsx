import React from 'react';

export const MiddlemanPageHeader = ({
  title,
  subtitle,
  badge = null,
  actions = null,
  className = '',
}) => {
  return (
    <div
      className={`flex flex-col sm:flex-row sm:items-center justify-between gap-3 pb-3.5 border-b border-[#E2E8F0] mb-4 ${className}`}
    >
      <div>
        <div className="flex flex-wrap items-center gap-2">
          <h1 className="text-lg sm:text-xl font-bold text-[#0F766E] tracking-tight">{title}</h1>
          {badge}
        </div>
        {subtitle && <p className="text-xs text-[#64748B] mt-0.5">{subtitle}</p>}
      </div>

      {actions && <div className="flex items-center gap-2 flex-wrap shrink-0">{actions}</div>}
    </div>
  );
};

export default MiddlemanPageHeader;

