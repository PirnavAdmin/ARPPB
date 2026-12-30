import React from 'react';
import { Eye, Edit2, ShoppingBag, Trash2 } from 'lucide-react';
import { TableSkeletonBody } from '../common/LoadingState';
import { EmptyState } from '../common/EmptyState';
import { formatINR, formatIndianNumber } from '../../../../utils/middleman/formatters';

export const VendorTable = ({
  vendors = [],
  loading = false,
  onView,
  onEdit,
  onViewSales,
  onDelete,
}) => {
  if (!loading && vendors.length === 0) {
    return (
      <EmptyState
        title="No vendors found"
        description="Try adjusting your search criteria or register a new wholesale vendor."
      />
    );
  }
  return (
    <div className="w-full overflow-x-auto rounded-xl border border-[#E2E8F0] bg-white">
      <table className="w-full text-left border-collapse min-w-[1020px]">
        <thead>
          <tr className="bg-[#CCFBF1]/40 border-b border-[#E2E8F0]">
            <th className="py-2.5 px-3.5 text-[11px] font-bold text-[#0F766E] uppercase tracking-wider whitespace-nowrap">Vendor ID</th>
            <th className="py-2.5 px-3.5 text-[11px] font-bold text-[#0F766E] uppercase tracking-wider whitespace-nowrap">Business Name</th>
            <th className="py-2.5 px-3.5 text-[11px] font-bold text-[#0F766E] uppercase tracking-wider whitespace-nowrap">Owner / Contact</th>
            <th className="py-2.5 px-3.5 text-[11px] font-bold text-[#0F766E] uppercase tracking-wider whitespace-nowrap">Mobile</th>
            <th className="py-2.5 px-3.5 text-[11px] font-bold text-[#0F766E] uppercase tracking-wider whitespace-nowrap">Type</th>
            <th className="py-2.5 px-3.5 text-[11px] font-bold text-[#0F766E] uppercase tracking-wider whitespace-nowrap">District</th>
            <th className="py-2.5 px-3.5 text-[11px] font-bold text-[#0F766E] uppercase tracking-wider whitespace-nowrap">GSTIN</th>
            <th className="py-2.5 px-3.5 text-[11px] font-bold text-[#0F766E] uppercase tracking-wider whitespace-nowrap text-center">Orders</th>
            <th className="py-2.5 px-3.5 text-[11px] font-bold text-[#0F766E] uppercase tracking-wider whitespace-nowrap text-right">Total Value</th>
            <th className="py-2.5 px-3.5 text-[11px] font-bold text-[#0F766E] uppercase tracking-wider whitespace-nowrap text-right">Receivables Due</th>
            <th className="py-2.5 px-3.5 text-[11px] font-bold text-[#0F766E] uppercase tracking-wider whitespace-nowrap text-center min-w-[112px]">Actions</th>
          </tr>
        </thead>
        {loading && vendors.length === 0 ? (
          <TableSkeletonBody columns={11} rows={6} />
        ) : (
        <tbody className="divide-y divide-[#E2E8F0] text-[13px] text-[#1F2937]">
          {vendors.map((vendor) => (
            <tr key={vendor.vendorId} className="hover:bg-slate-50/60 transition-colors">
              <td className="py-3 px-3.5 font-mono font-bold text-[#0F766E]">{vendor.vendorId}</td>
              <td className="py-3 px-3.5 font-bold text-[#1F2937] max-w-[170px] truncate">
                {vendor.businessName}
              </td>
              <td className="py-3 px-3.5 text-[#64748B]">{vendor.ownerName}</td>
              <td className="py-3 px-3.5 font-mono text-[#64748B]">{vendor.mobile}</td>
              <td className="py-3 px-3.5">
                <span className="px-2 py-0.5 rounded-md text-[11px] font-medium bg-slate-100 text-[#1F2937] border border-slate-200">
                  {vendor.businessType}
                </span>
              </td>
              <td className="py-3 px-3.5">{vendor.district}</td>
              <td className="py-3 px-3.5 font-mono text-[11px] text-[#64748B]">
                {vendor.gstNumber || '—'}
              </td>
              <td className="py-3 px-3.5 text-center font-bold text-[#1F2937]">
                {formatIndianNumber(vendor.totalPurchases || 0)}
              </td>
              <td className="py-3 px-3.5 font-bold text-right text-[#0F766E]">
                {formatINR(vendor.totalPurchaseValue || 0)}
              </td>
              <td className="py-3 px-3.5 font-bold text-right text-amber-600">
                {formatINR(vendor.outstandingReceivables || 0)}
              </td>
              <td className="py-3 px-3.5 text-center whitespace-nowrap align-middle min-w-[112px]">
                <div className="inline-flex items-center justify-center gap-1">
                  <button
                    type="button"
                    onClick={() => onView(vendor)}
                    className="inline-flex items-center justify-center w-7 h-7 min-w-[28px] min-h-[28px] p-1.5 rounded-lg hover:bg-slate-100 text-[#0F766E] shrink-0 transition-colors cursor-pointer"
                    title="View Vendor Profile"
                  >
                    <Eye className="w-4 h-4 shrink-0 !max-w-none" />
                  </button>
                  {onEdit && vendor.sourcePortal !== 'Vendor Portal' && (
                    <button
                      type="button"
                      onClick={() => onEdit(vendor)}
                      className="inline-flex items-center justify-center w-7 h-7 min-w-[28px] min-h-[28px] p-1.5 rounded-lg hover:bg-slate-100 text-[#14B8A6] shrink-0 transition-colors cursor-pointer"
                      title="Edit Vendor"
                    >
                      <Edit2 className="w-4 h-4 shrink-0 !max-w-none" />
                    </button>
                  )}
                  <button
                    type="button"
                    onClick={() => onViewSales(vendor)}
                    className="inline-flex items-center justify-center w-7 h-7 min-w-[28px] min-h-[28px] p-1.5 rounded-lg hover:bg-slate-100 text-[#2563EB] shrink-0 transition-colors cursor-pointer"
                    title="View Sales History"
                  >
                    <ShoppingBag className="w-4 h-4 shrink-0 !max-w-none" />
                  </button>
                  {onDelete && vendor.sourcePortal !== 'Vendor Portal' && (
                    <button
                      type="button"
                      onClick={() => onDelete(vendor)}
                      className="inline-flex items-center justify-center w-7 h-7 min-w-[28px] min-h-[28px] p-1.5 rounded-lg hover:bg-rose-50 text-rose-600 shrink-0 transition-colors cursor-pointer"
                      title="Delete Vendor"
                    >
                      <Trash2 className="w-4 h-4 shrink-0 !max-w-none" />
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

export default VendorTable;
