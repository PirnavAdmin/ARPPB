import React from 'react';
import { Filter, ChevronDown } from 'lucide-react';

export const FilterDropdown = ({
  label,
  value,
  onChange,
  options = [],
  icon: Icon = Filter,
  className = '',
}) => {
  return (
    <div className={`relative inline-flex items-center ${className}`}>
      {Icon && (
        <Icon className="w-3.5 h-3.5 text-brand-muted absolute left-3 pointer-events-none" />
      )}
      <select
        value={value}
        onChange={(e) => onChange(e.target.value)}
        className="pl-8 pr-8 py-2 text-xs sm:text-sm bg-white rounded-xl border border-brand-border text-[#1F2937] hover:border-[#CBD5E1] focus:border-brand-primary focus:ring-2 focus:ring-brand-primary/15 outline-none cursor-pointer appearance-none transition-all font-medium"
      >
        {label && <option value="ALL">{label}: All</option>}
        {options.map((opt) => {
          const val = typeof opt === 'string' ? opt : opt.value;
          const text = typeof opt === 'string' ? opt : opt.label;
          return (
            <option key={val} value={val}>
              {text}
            </option>
          );
        })}
      </select>
      <ChevronDown className="w-3.5 h-3.5 text-brand-muted absolute right-2.5 pointer-events-none" />
    </div>
  );
};

export default FilterDropdown;

