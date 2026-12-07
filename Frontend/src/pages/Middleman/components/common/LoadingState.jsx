import React from 'react';
import { Loader2 } from 'lucide-react';

export const LoadingState = ({ message = 'Loading data...', className = '' }) => {
  return (
    <div className={`flex flex-col items-center justify-center p-12 text-[#64748B] ${className}`}>
      <Loader2 className="w-8 h-8 text-[#0F766E] animate-spin mb-3" />
      <p className="text-xs font-medium">{message}</p>
    </div>
  );
};

export const TableSkeletonBody = ({ columns = 8, rows = 6 }) => {
  const safeCols = Math.max(1, Number(columns) || 8);
  const safeRows = Math.max(1, Number(rows) || 6);
  return (
    <tbody className="divide-y divide-[#E2E8F0] animate-pulse" aria-busy="true">
      {Array.from({ length: safeRows }).map((_, rowIdx) => (
        <tr key={rowIdx}>
          {Array.from({ length: safeCols }).map((__, colIdx) => (
            <td key={colIdx} className="py-3.5 px-3.5">
              <div
                className={`h-3.5 rounded-md bg-slate-200/80 ${
                  colIdx === 0 ? 'w-20' : colIdx === 1 ? 'w-32' : colIdx === safeCols - 1 ? 'w-14 mx-auto' : 'w-20'
                }`}
              />
            </td>
          ))}
        </tr>
      ))}
    </tbody>
  );
};

export const CardGridSkeleton = ({
  count = 4,
  columnsClass = 'grid-cols-2 sm:grid-cols-4 gap-3.5',
}) => {
  return (
    <div className={`grid ${columnsClass} animate-pulse`} aria-busy="true">
      {Array.from({ length: count }).map((_, idx) => (
        <div
          key={idx}
          className="p-4 rounded-2xl bg-white border border-[#E2E8F0] shadow-xs space-y-2.5"
        >
          <div className="h-3 w-24 rounded bg-slate-200/80" />
          <div className="h-6 w-28 rounded bg-slate-200" />
          <div className="h-2.5 w-20 rounded bg-slate-100" />
        </div>
      ))}
    </div>
  );
};

export const SectionSkeleton = ({ rows = 4, className = '' }) => {
  return (
    <div className={`space-y-3 animate-pulse ${className}`} aria-busy="true">
      {Array.from({ length: rows }).map((_, idx) => (
        <div key={idx} className="p-3 rounded-xl bg-slate-50 border border-[#E2E8F0]/70 space-y-2">
          <div className="flex items-center justify-between gap-2">
            <div className="h-3.5 w-28 rounded bg-slate-200" />
            <div className="h-3.5 w-16 rounded bg-slate-200" />
          </div>
          <div className="h-2.5 w-full rounded-full bg-slate-200/70" />
        </div>
      ))}
    </div>
  );
};

export default LoadingState;

