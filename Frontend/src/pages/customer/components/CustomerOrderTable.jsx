import { useState, useMemo } from 'react';
import { ArrowUpDown, ArrowUp, ArrowDown } from 'lucide-react';
import CustomerEmptyState from './CustomerEmptyState';
import CustomerPagination from './CustomerPagination';
import { usePagination } from '../../../hooks/usePagination';

export function CustomerOrderTable({
  columns = [],
  data = [],
  rowKey = 'id',
  emptyTitle = 'No matching records found',
  emptyDescription = 'Try adjusting your search or filter criteria.',
  emptyIcon,
  onResetFilters = null,
  initialPageSize = 10,
  enablePagination = true,
  onRowClick = null,
  tableClassName = '',
  footer = null,
}) {
  const [sortConfig, setSortConfig] = useState({ key: null, direction: 'asc' });

  const sortedData = useMemo(() => {
    if (!sortConfig.key) return data;
    const col = columns.find((c) => c.key === sortConfig.key);
    return [...data].sort((a, b) => {
      const valA = col?.sortAccessor ? col.sortAccessor(a) : a?.[sortConfig.key];
      const valB = col?.sortAccessor ? col.sortAccessor(b) : b?.[sortConfig.key];

      if (valA === valB) return 0;
      if (valA === null || valA === undefined) return 1;
      if (valB === null || valB === undefined) return -1;

      if (typeof valA === 'number' && typeof valB === 'number') {
        return sortConfig.direction === 'asc' ? valA - valB : valB - valA;
      }

      const strA = String(valA).toLowerCase();
      const strB = String(valB).toLowerCase();
      if (strA < strB) return sortConfig.direction === 'asc' ? -1 : 1;
      if (strA > strB) return sortConfig.direction === 'asc' ? 1 : -1;
      return 0;
    });
  }, [data, sortConfig, columns]);

  const {
    currentPage,
    pageSize,
    totalRecords,
    totalPages,
    paginatedItems,
    setCurrentPage,
    setPageSize,
    startIndex,
    endIndex,
  } = usePagination(sortedData, initialPageSize);

  const rowsToDisplay = enablePagination ? paginatedItems : sortedData;

  const handleSort = (col) => {
    if (!col.sortable) return;
    setSortConfig((prev) => {
      if (prev.key === col.key) {
        return { key: col.key, direction: prev.direction === 'asc' ? 'desc' : 'asc' };
      }
      return { key: col.key, direction: 'asc' };
    });
  };

  if (!data || data.length === 0) {
    return (
      <CustomerEmptyState
        icon={emptyIcon}
        title={emptyTitle}
        description={emptyDescription}
        actionLabel={onResetFilters ? 'Reset Search & Filters' : ''}
        onAction={onResetFilters}
      />
    );
  }

  return (
    <div className="bg-white rounded-xl border border-[#E2E8F0] shadow-2xs overflow-hidden">
      <div className="overflow-x-auto">
        <table className={`w-full min-w-[1040px] text-left border-collapse ${tableClassName}`}>
          <colgroup>
            {columns.map((col) => (
              <col key={col.key} className={col.widthClass || ''} />
            ))}
          </colgroup>
          <thead>
            <tr className="bg-[#CCFBF1]/45 border-b border-[#E2E8F0]">
              {columns.map((col) => (
                <th
                  key={col.key}
                  onClick={() => handleSort(col)}
                  className={`px-3 py-2 text-[11px] font-bold text-[#0F766E] uppercase tracking-wider whitespace-normal break-words leading-tight align-middle ${
                    col.align === 'right'
                      ? 'text-right'
                      : col.align === 'center'
                      ? 'text-center'
                      : 'text-left'
                  } ${col.sortable ? 'cursor-pointer select-none hover:bg-[#CCFBF1]/80' : ''}`}
                >
                  <div
                    className={`flex items-center gap-1 w-full ${
                      col.align === 'right'
                        ? 'justify-end'
                        : col.align === 'center'
                        ? 'justify-center'
                        : 'justify-start'
                    }`}
                  >
                    <span>{col.header || col.label}</span>
                    {col.sortable && (
                      <span className="text-[#0F766E]/70 shrink-0">
                        {sortConfig.key === col.key ? (
                          sortConfig.direction === 'asc' ? (
                            <ArrowUp className="w-3.5 h-3.5 shrink-0" />
                          ) : (
                            <ArrowDown className="w-3.5 h-3.5 shrink-0" />
                          )
                        ) : (
                          <ArrowUpDown className="w-3.5 h-3.5 opacity-50 shrink-0" />
                        )}
                      </span>
                    )}
                  </div>
                </th>
              ))}
            </tr>
          </thead>

          <tbody className="divide-y divide-[#E2E8F0]">
            {rowsToDisplay.map((row, idx) => {
              const keyVal =
                typeof rowKey === 'function' ? rowKey(row) : row?.[rowKey] || `row-${idx}`;
              return (
                <tr
                  key={keyVal}
                  onClick={onRowClick ? () => onRowClick(row) : undefined}
                  className={`transition-colors hover:bg-[#CCFBF1]/25 ${
                    onRowClick ? 'cursor-pointer' : ''
                  }`}
                >
                  {columns.map((col) => (
                    <td
                      key={col.key}
                      className={`px-3 py-2 text-[13px] leading-tight text-[#0F766E] align-middle ${
                        col.align === 'right'
                          ? 'text-right tabular-nums'
                          : col.align === 'center'
                          ? 'text-center'
                          : 'text-left'
                      } ${col.key === 'actions' ? 'whitespace-nowrap' : ''} ${col.className || ''}`}
                    >
                      {typeof col.render === 'function'
                        ? col.render(row)
                        : row?.[col.key] ?? '—'}
                    </td>
                  ))}
                </tr>
              );
            })}
          </tbody>
        </table>
      </div>

      {enablePagination ? (
        <CustomerPagination
          currentPage={currentPage}
          totalPages={totalPages}
          totalRecords={totalRecords}
          pageSize={pageSize}
          startIndex={startIndex}
          endIndex={endIndex}
          onPageChange={setCurrentPage}
          onPageSizeChange={setPageSize}
          pageSizeOptions={[5, 10, 20, 50]}
        />
      ) : (
        footer
      )}
    </div>
  );
}

export default CustomerOrderTable;

