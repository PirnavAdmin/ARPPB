import React from 'react';
import { Eye, Edit2, ShoppingCart, BookOpen, Trash2 } from 'lucide-react';
import { StatusBadge } from '../common/StatusBadge';
import { TableSkeletonBody } from '../common/LoadingState';
import { EmptyState } from '../common/EmptyState';
import { formatIndianNumber, formatINR } from '../../../../utils/middleman/formatters';

export const FarmerTable = ({
  farmers = [],
  loading = false,
  onView,
  onEdit,
  onViewPurchases,
  onViewLedger,
  onDelete,
}) => {
  if (!loading && farmers.length === 0) {
    return (
      <EmptyState
        title="No farmers found"
        description="Try adjusting your filters or register a new farmer to start recording purchases."
      />
    );
  }
  return (
    <div className="w-full overflow-x-auto rounded-xl border border-[#E2E8F0] bg-white">
      <table className="w-full text-left border-collapse min-w-[850px]">
        <thead>
          <tr className="bg-[#CCFBF1]/40 border-b border-[#E2E8F0]">
            <th className="py-2.5 px-3.5 text-[11px] font-bold text-[#0F766E] uppercase tracking-wider whitespace-nowrap">Farmer ID</th>
            <th className="py-2.5 px-3.5 text-[11px] font-bold text-[#0F766E] uppercase tracking-wider whitespace-nowrap">Farmer Name</th>
            <th className="py-2.5 px-3.5 text-[11px] font-bold text-[#0F766E] uppercase tracking-wider whitespace-nowrap">Mobile</th>
            <th className="py-2.5 px-3.5 text-[11px] font-bold text-[#0F766E] uppercase tracking-wider whitespace-nowrap">Village</th>
            <th className="py-2.5 px-3.5 text-[11px] font-bold text-[#0F766E] uppercase tracking-wider whitespace-nowrap">District</th>
            <th className="py-2.5 px-3.5 text-[11px] font-bold text-[#0F766E] uppercase tracking-wider whitespace-nowrap">Available Crops</th>
            <th className="py-2.5 px-3.5 text-[11px] font-bold text-[#0F766E] uppercase tracking-wider whitespace-nowrap text-center">Purchases</th>
            <th className="py-2.5 px-3.5 text-[11px] font-bold text-[#0F766E] uppercase tracking-wider whitespace-nowrap text-right">Payables Due</th>
            <th className="py-2.5 px-3.5 text-[11px] font-bold text-[#0F766E] uppercase tracking-wider whitespace-nowrap">Status</th>
            <th className="py-2.5 px-3.5 text-[11px] font-bold text-[#0F766E] uppercase tracking-wider whitespace-nowrap text-center">Actions</th>
          </tr>
        </thead>
        {loading && farmers.length === 0 ? (
          <TableSkeletonBody columns={10} rows={6} />
        ) : (
        <tbody className="divide-y divide-[#E2E8F0] text-[13px] text-[#1F2937]">
          {farmers.map((farmer) => (
            <tr key={farmer.farmerId} className="hover:bg-slate-50/60 transition-colors">
              <td className="py-3 px-3.5 font-mono font-bold text-[#0F766E]">{farmer.farmerId}</td>
              <td className="py-3 px-3.5 font-bold text-[#1F2937]">{farmer.name}</td>
              <td className="py-3 px-3.5 font-mono text-[#64748B]">{farmer.mobile}</td>
              <td className="py-3 px-3.5">{farmer.village}</td>
              <td className="py-3 px-3.5">{farmer.district}</td>
              <td className="py-3 px-3.5">
                <div className="flex flex-wrap gap-1">
                  {farmer.crops?.map((c) => (
                    <span
                      key={c}
                      className="px-1.5 py-0.5 text-[10px] rounded-md bg-teal-50 text-[#0F766E] font-medium border border-teal-100"
                    >
                      {c}
                    </span>
                  ))}
                </div>
              </td>
              <td className="py-3 px-3.5 text-center font-bold text-[#1F2937]">
                {formatIndianNumber(farmer.totalPurchases || 0)}
              </td>
              <td className="py-3 px-3.5 text-right font-bold text-amber-600">
                {formatINR(farmer.outstandingPayables || 0)}
              </td>
              <td className="py-3 px-3.5">
                <StatusBadge status={farmer.status || 'Active'} size="sm" />
              </td>
              <td className="py-3 px-3.5 text-center whitespace-nowrap">
                <div className="flex items-center justify-center gap-1.5">
                  <button
                    type="button"
                    onClick={() => onView(farmer)}
                    aria-label={`View ${farmer.name}`}
                    className="inline-flex h-8 w-8 items-center justify-center rounded-lg text-[#0F766E] hover:bg-teal-50 focus-visible:outline-2 focus-visible:outline-offset-1 focus-visible:outline-[#0F766E] cursor-pointer"
                    title="View Profile"
                  >
                    <Eye className="h-[18px] w-[18px] stroke-[2.25]" />
                  </button>
                  {onEdit && farmer.sourcePortal !== 'Farmer Portal' && (
                    <button
                      type="button"
                      onClick={() => onEdit(farmer)}
                      aria-label={`Edit ${farmer.name}`}
                      className="inline-flex h-8 w-8 items-center justify-center rounded-lg text-[#0F766E] hover:bg-teal-50 focus-visible:outline-2 focus-visible:outline-offset-1 focus-visible:outline-[#0F766E] cursor-pointer"
                      title="Edit Farmer"
                    >
                      <Edit2 className="h-[18px] w-[18px] stroke-[2.25]" />
                    </button>
                  )}
                  <button
                    type="button"
                    onClick={() => onViewPurchases(farmer)}
                    aria-label={`View purchase history for ${farmer.name}`}
                    className="inline-flex h-8 w-8 items-center justify-center rounded-lg text-[#1D4ED8] hover:bg-blue-50 focus-visible:outline-2 focus-visible:outline-offset-1 focus-visible:outline-[#1D4ED8] cursor-pointer"
                    title="Purchase History"
                  >
                    <ShoppingCart className="h-[18px] w-[18px] stroke-[2.25]" />
                  </button>
                  <button
                    type="button"
                    onClick={() => onViewLedger(farmer)}
                    aria-label={`View ledger for ${farmer.name}`}
                    className="inline-flex h-8 w-8 items-center justify-center rounded-lg text-[#B45309] hover:bg-amber-50 focus-visible:outline-2 focus-visible:outline-offset-1 focus-visible:outline-[#B45309] cursor-pointer"
                    title="Farmer Ledger"
                  >
                    <BookOpen className="h-[18px] w-[18px] stroke-[2.25]" />
                  </button>
                  {onDelete && farmer.sourcePortal !== 'Farmer Portal' && (
                    <button
                      type="button"
                      onClick={() => onDelete(farmer)}
                      aria-label={`Delete ${farmer.name}`}
                      className="inline-flex h-8 w-8 items-center justify-center rounded-lg text-rose-600 hover:bg-rose-50 focus-visible:outline-2 focus-visible:outline-offset-1 focus-visible:outline-rose-600 cursor-pointer"
                      title="Delete Farmer"
                    >
                      <Trash2 className="h-[18px] w-[18px] stroke-[2.25]" />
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

export default FarmerTable;

