import React from 'react';
import { EmptyState } from './EmptyState';
import { TableSkeletonBody } from './LoadingState';

export const DataTable = ({
  columns = [],
  data = [],
  keyField = 'id',
  emptyTitle = 'No data available',
  emptyDescription = 'There are no records matching the current selection.',
  className = '',
  onRowClick = null,
  loading = false,
  skeletonRows = 6,
}) => {
  if (!loading && (!data || data.length === 0)) {
    return <EmptyState title={emptyTitle} description={emptyDescription} />;
  }

  return (
    <div className={`w-full overflow-x-auto rounded-xl border border-[#E2E8F0] bg-white shadow-2xs ${className}`}>
      <table className="w-full text-left border-collapse">
        <thead>
          <tr className="bg-[#CCFBF1]/40 border-b border-[#E2E8F0]">
            {columns.map((col, idx) => (
              <th
                key={idx}
                className={`py-2.5 px-3.5 text-[11px] font-bold text-[#0F766E] uppercase tracking-wider whitespace-nowrap align-middle ${
                  col.align === 'right'
                    ? 'text-right'
                    : col.align === 'center'
                    ? 'text-center'
                    : 'text-left'
                } ${col.className || ''}`}
              >
                {col.header}
              </th>
            ))}
          </tr>
        </thead>
        {loading && (!data || data.length === 0) ? (
          <TableSkeletonBody columns={columns.length || 6} rows={skeletonRows} />
        ) : (
        <tbody className="divide-y divide-[#E2E8F0] text-[13px] leading-snug text-[#1F2937]">
          {data.map((row, rowIdx) => {
            const key = row[keyField] || rowIdx;
            return (
              <tr
                key={key}
                onClick={() => onRowClick && onRowClick(row)}
                className={`transition-colors duration-150 ${
                  onRowClick ? 'cursor-pointer hover:bg-[#CCFBF1]/25' : 'hover:bg-[#CCFBF1]/20'
                }`}
              >
                {columns.map((col, colIdx) => {
                  let content = null;
                  if (typeof col.render === 'function') {
                    content = col.render(row, rowIdx);
                  } else if (col.accessor) {
                    content = row[col.accessor];
                  }

                  return (
                    <td
                      key={colIdx}
                      className={`py-2.5 px-3.5 align-middle ${
                        col.align === 'right'
                          ? 'text-right tabular-nums'
                          : col.align === 'center'
                          ? 'text-center'
                          : 'text-left'
                      } ${col.className || ''}`}
                    >
                      {content !== undefined && content !== null ? content : '—'}
                    </td>
                  );
                })}
              </tr>
            );
          })}
        </tbody>
        )}
      </table>
    </div>
  );
};

export default DataTable;

