import React from 'react';

export function Skeleton({ className = '', style }) {
  return (
    <div
      aria-hidden="true"
      className={`arppb-skeleton rounded-md ${className}`}
      style={style}
    />
  );
}

export function SkeletonText({ lines = 3, className = '' }) {
  return (
    <div className={`space-y-2 ${className}`} aria-hidden="true">
      {Array.from({ length: lines }).map((_, idx) => (
        <Skeleton
          key={idx}
          className={`h-3.5 ${idx === lines - 1 ? 'w-2/3' : 'w-full'}`}
        />
      ))}
    </div>
  );
}

export function SkeletonCircle({ size = 40, className = '' }) {
  return (
    <Skeleton
      className={`rounded-full shrink-0 ${className}`}
      style={{ width: size, height: size }}
    />
  );
}

export function SkeletonCard({ className = '' }) {
  return (
    <div
      aria-busy="true"
      className={`bg-white border border-[#E2E8F0] rounded-2xl p-4 space-y-3 ${className}`}
    >
      <Skeleton className="h-3.5 w-1/3" />
      <Skeleton className="h-7 w-1/2" />
      <Skeleton className="h-3 w-2/5" />
    </div>
  );
}

export function SkeletonTable({ rows = 6, columns = 6, className = '' }) {
  return (
    <div
      aria-busy="true"
      className={`w-full overflow-x-auto bg-white border border-[#E2E8F0] rounded-2xl ${className}`}
    >
      <table className="w-full">
        <thead>
          <tr className="border-b border-[#E2E8F0]">
            {Array.from({ length: columns }).map((_, cIdx) => (
              <th key={cIdx} className="p-3 text-left">
                <Skeleton className="h-3.5 w-20" />
              </th>
            ))}
          </tr>
        </thead>
        <tbody>
          {Array.from({ length: rows }).map((_, rIdx) => (
            <tr key={rIdx} className="border-b border-[#F1F5F9] last:border-b-0">
              {Array.from({ length: columns }).map((_, cIdx) => (
                <td key={cIdx} className="p-3">
                  <Skeleton className={`h-4 ${cIdx === 0 ? 'w-24' : 'w-full max-w-[140px]'}`} />
                </td>
              ))}
            </tr>
          ))}
        </tbody>
      </table>
    </div>
  );
}

export function SkeletonChart({ height = 240, className = '' }) {
  return (
    <div
      aria-busy="true"
      className={`bg-white border border-[#E2E8F0] rounded-2xl p-4 space-y-4 ${className}`}
    >
      <Skeleton className="h-4 w-40" />
      <Skeleton className="w-full rounded-xl" style={{ height }} />
    </div>
  );
}

export function SkeletonDashboard({ cards = 4, className = '' }) {
  return (
    <div aria-busy="true" className={`space-y-4 ${className}`}>
      <div className="grid grid-cols-1 sm:grid-cols-2 lg:grid-cols-4 gap-4">
        {Array.from({ length: cards }).map((_, idx) => (
          <SkeletonCard key={idx} />
        ))}
      </div>
      <div className="grid grid-cols-1 lg:grid-cols-3 gap-4">
        <SkeletonChart className="lg:col-span-2" />
        <SkeletonChart />
      </div>
      <SkeletonTable rows={5} columns={6} />
    </div>
  );
}

export function SkeletonProductCard({ className = '' }) {
  return (
    <div
      aria-busy="true"
      className={`bg-white border border-[#E2E8F0] rounded-2xl p-3 space-y-3 ${className}`}
    >
      <Skeleton className="h-36 w-full rounded-xl" />
      <Skeleton className="h-4 w-3/4" />
      <Skeleton className="h-3.5 w-1/2" />
      <div className="flex items-center justify-between pt-1">
        <Skeleton className="h-5 w-16" />
        <Skeleton className="h-8 w-20 rounded-lg" />
      </div>
    </div>
  );
}

export function SkeletonForm({ fields = 6, className = '' }) {
  return (
    <div
      aria-busy="true"
      className={`bg-white border border-[#E2E8F0] rounded-2xl p-5 grid grid-cols-1 sm:grid-cols-2 gap-4 ${className}`}
    >
      {Array.from({ length: fields }).map((_, idx) => (
        <div key={idx} className="space-y-1.5">
          <Skeleton className="h-3 w-24" />
          <Skeleton className="h-10 w-full rounded-xl" />
        </div>
      ))}
    </div>
  );
}

export function SkeletonProfile({ className = '' }) {
  return (
    <div aria-busy="true" className={`space-y-4 ${className}`}>
      <div className="bg-white border border-[#E2E8F0] rounded-2xl p-5 flex items-center gap-4">
        <SkeletonCircle size={64} />
        <div className="flex-1 space-y-2">
          <Skeleton className="h-5 w-48" />
          <Skeleton className="h-3.5 w-64" />
        </div>
      </div>
      <SkeletonForm fields={6} />
    </div>
  );
}

export function SkeletonOrderDetails({ className = '' }) {
  return (
    <div aria-busy="true" className={`space-y-4 ${className}`}>
      <div className="flex items-center justify-between">
        <Skeleton className="h-5 w-40" />
        <Skeleton className="h-6 w-24 rounded-full" />
      </div>
      <SkeletonText lines={3} />
      <SkeletonTable rows={3} columns={4} />
    </div>
  );
}

export function SkeletonModal({ className = '' }) {
  return (
    <div aria-busy="true" className={`p-5 space-y-4 ${className}`}>
      <Skeleton className="h-5 w-1/2" />
      <SkeletonText lines={3} />
      <div className="flex justify-end gap-2 pt-2">
        <Skeleton className="h-9 w-24 rounded-xl" />
        <Skeleton className="h-9 w-28 rounded-xl" />
      </div>
    </div>
  );
}

export function SkeletonList({ items = 5, className = '' }) {
  return (
    <div aria-busy="true" className={`space-y-3 ${className}`}>
      {Array.from({ length: items }).map((_, idx) => (
        <div
          key={idx}
          className="bg-white border border-[#E2E8F0] rounded-xl p-3 flex items-center gap-3"
        >
          <SkeletonCircle size={36} />
          <div className="flex-1 space-y-1.5">
            <Skeleton className="h-3.5 w-2/3" />
            <Skeleton className="h-3 w-1/3" />
          </div>
        </div>
      ))}
    </div>
  );
}

export function SkeletonMap({ height = 320, className = '' }) {
  return (
    <div aria-busy="true" className={`rounded-2xl overflow-hidden ${className}`}>
      <Skeleton className="w-full rounded-2xl" style={{ height }} />
    </div>
  );
}

export function SkeletonPagination({ className = '' }) {
  return (
    <div
      aria-busy="true"
      className={`flex items-center justify-between pt-3 ${className}`}
    >
      <Skeleton className="h-4 w-32" />
      <div className="flex gap-2">
        <Skeleton className="h-8 w-8 rounded-lg" />
        <Skeleton className="h-8 w-8 rounded-lg" />
        <Skeleton className="h-8 w-8 rounded-lg" />
      </div>
    </div>
  );
}

export default Skeleton;
