import React from 'react';
import { Eye, Trash2 } from 'lucide-react';
import { StatusBadge } from '../common/StatusBadge';
import { TableSkeletonBody } from '../common/LoadingState';
import { EmptyState } from '../common/EmptyState';
import { formatINR, formatDate, formatQuantity } from '../../../../utils/middleman/formatters';

export const InventoryTable = ({
  batches = [],
  loading = false,
  onViewBatch,
  onDeleteBatch,
}) => {
  if (!loading && (!batches || batches.length === 0)) {
    return (
      <EmptyState
        title="No inventory batches found"
        description="Procure crops from farmers or record a direct stock intake to see active batches."
      />
    );
  }
  return (
    <div className="w-full overflow-x-auto rounded-xl border border-[#E2E8F0] bg-white">
      <table className="w-full text-left border-collapse min-w-[1180px]">
        <thead>
          <tr className="bg-[#CCFBF1]/40 border-b border-[#E2E8F0]">
            <th className="py-2.5 px-3 text-[11px] font-bold text-[#0F766E] uppercase tracking-wider whitespace-nowrap">Stock ID</th>
            <th className="py-2.5 px-3 text-[11px] font-bold text-[#0F766E] uppercase tracking-wider whitespace-nowrap">Product Name</th>
            <th className="py-2.5 px-3 text-[11px] font-bold text-[#0F766E] uppercase tracking-wider whitespace-nowrap">Crop Name</th>
            <th className="py-2.5 px-3 text-[11px] font-bold text-[#0F766E] uppercase tracking-wider whitespace-nowrap">Farmer Details</th>
            <th className="py-2.5 px-3 text-[11px] font-bold text-[#0F766E] uppercase tracking-wider whitespace-nowrap">Transaction ID</th>
            <th className="py-2.5 px-3 text-[11px] font-bold text-[#0F766E] uppercase tracking-wider whitespace-nowrap">Purchase Date</th>
            <th className="py-2.5 px-3 text-[11px] font-bold text-[#0F766E] uppercase tracking-wider whitespace-nowrap text-right">Purchased</th>
            <th className="py-2.5 px-3 text-[11px] font-bold text-[#0F766E] uppercase tracking-wider whitespace-nowrap text-right">Sold</th>
            <th className="py-2.5 px-3 text-[11px] font-bold text-[#0F766E] uppercase tracking-wider whitespace-nowrap text-right">Available</th>
            <th className="py-2.5 px-3 text-[11px] font-bold text-[#0F766E] uppercase tracking-wider whitespace-nowrap text-right">Purchase Price / Unit</th>
            <th className="py-2.5 px-3 text-[11px] font-bold text-[#0F766E] uppercase tracking-wider whitespace-nowrap text-right">Average Cost</th>
            <th className="py-2.5 px-3 text-[11px] font-bold text-[#0F766E] uppercase tracking-wider whitespace-nowrap">Quality</th>
            <th className="py-2.5 px-3 text-[11px] font-bold text-[#0F766E] uppercase tracking-wider whitespace-nowrap">Status</th>
            <th className="py-2.5 px-3 text-[11px] font-bold text-[#0F766E] uppercase tracking-wider whitespace-nowrap text-center">Action</th>
          </tr>
        </thead>
        {loading && (!batches || batches.length === 0) ? (
          <TableSkeletonBody columns={14} rows={6} />
        ) : (
        <tbody className="divide-y divide-[#E2E8F0] text-[13px] text-[#1F2937]">
          {batches.map((batch) => (
            <tr key={batch.stockId} className="hover:bg-slate-50/60 transition-colors">
              <td className="py-3 px-3 font-mono font-bold text-[#0F766E]">{batch.stockId}</td>
              <td className="py-3 px-3 font-bold text-[#1F2937]">
                {batch.productName || `${batch.cropName} (${batch.variety || 'Standard'})`}
              </td>
              <td className="py-3 px-3 font-semibold text-[#1F2937]">{batch.cropName}</td>
              <td className="py-3 px-3">
                <span className="font-medium text-[#1F2937]">{batch.farmerName || 'Farmer'}</span>
                <span className="block text-[10px] text-[#64748B] font-mono">{batch.farmerId}</span>
              </td>
              <td className="py-3 px-3 font-mono text-[#64748B]">{batch.transactionId || batch.purchaseId}</td>
              <td className="py-3 px-3 text-[#64748B] whitespace-nowrap">{formatDate(batch.purchaseDate)}</td>
              <td className="py-3 px-3 text-right font-medium">{formatQuantity(batch.purchasedQuantity, batch.unit)}</td>
              <td className="py-3 px-3 text-right text-[#64748B]">{formatQuantity(batch.soldQuantity, batch.unit)}</td>
              <td className="py-3 px-3 text-right font-extrabold text-[#0F766E]">
                {formatQuantity(batch.availableQuantity, batch.unit)}
              </td>
              <td className="py-3 px-3 text-right text-[#64748B]">{formatINR(batch.purchaseRate)}</td>
              <td className="py-3 px-3 text-right font-bold text-[#1F2937]">{formatINR(batch.averageCost, true)}</td>
              <td className="py-3 px-3">
                <span className="px-2 py-0.5 rounded-md text-[10px] font-semibold bg-slate-100 text-[#1F2937]">
                  {batch.quality || 'Grade A'}
                </span>
              </td>
              <td className="py-3 px-3">
                <StatusBadge status={batch.status} size="sm" />
              </td>
              <td className="py-3 px-3 text-center whitespace-nowrap">
                <div className="inline-flex items-center justify-center gap-1">
                  <button
                    type="button"
                    onClick={() => onViewBatch(batch)}
                    className="p-1.5 rounded-lg hover:bg-slate-100 text-[#0F766E] cursor-pointer"
                    title="View Batch Traceability"
                  >
                    <Eye className="w-4 h-4" />
                  </button>
                  {onDeleteBatch && Number(batch.soldQuantity || 0) <= 0 && (
                    <button
                      type="button"
                      onClick={() => onDeleteBatch(batch)}
                      className="p-1.5 rounded-lg hover:bg-rose-50 text-rose-600 cursor-pointer"
                      title="Delete Unused Batch"
                    >
                      <Trash2 className="w-4 h-4" />
                    </button>
                  )}
                </div>
              </td>
            </tr>
          ))}
        </tbody>
        )}
      </table>
    </div>
  );
};

export default InventoryTable;
