import React from 'react';
import { Eye, Edit2, ShoppingBag } from 'lucide-react';
import { formatINR, formatIndianNumber } from '../../../../utils/middleman/formatters';

export const VendorTable = ({
  vendors = [],
  onView,
  onEdit,
  onViewSales,
}) => {
  return (
    <div className="w-full overflow-x-auto rounded-xl border border-brand-border bg-white">
      <table className="w-full text-left border-collapse min-w-[850px]">
        <thead>
          <tr className="bg-slate-50/80 border-b border-brand-border">
            <th className="py-3 px-3.5 text-[11px] font-semibold text-brand-muted uppercase">Vendor ID</th>
            <th className="py-3 px-3.5 text-[11px] font-semibold text-brand-muted uppercase">Business Name</th>
            <th className="py-3 px-3.5 text-[11px] font-semibold text-brand-muted uppercase">Owner / Contact</th>
            <th className="py-3 px-3.5 text-[11px] font-semibold text-brand-muted uppercase">Mobile</th>
            <th className="py-3 px-3.5 text-[11px] font-semibold text-brand-muted uppercase">Type</th>
            <th className="py-3 px-3.5 text-[11px] font-semibold text-brand-muted uppercase">District</th>
            <th className="py-3 px-3.5 text-[11px] font-semibold text-brand-muted uppercase">GSTIN</th>
            <th className="py-3 px-3.5 text-[11px] font-semibold text-brand-muted uppercase text-center">Orders</th>
            <th className="py-3 px-3.5 text-[11px] font-semibold text-brand-muted uppercase text-right">Total Value</th>
            <th className="py-3 px-3.5 text-[11px] font-semibold text-brand-muted uppercase text-right">Receivables Due</th>
            <th className="py-3 px-3.5 text-[11px] font-semibold text-brand-muted uppercase text-center">Actions</th>
          </tr>
        </thead>
        <tbody className="divide-y divide-brand-border text-xs text-[#1F2937]">
          {vendors.map((vendor) => (
            <tr key={vendor.vendorId} className="hover:bg-slate-50/60 transition-colors">
              <td className="py-3 px-3.5 font-mono font-bold text-brand-primary">{vendor.vendorId}</td>
              <td className="py-3 px-3.5 font-bold text-[#1F2937] max-w-[170px] truncate">
                {vendor.businessName}
              </td>
              <td className="py-3 px-3.5 text-brand-muted">{vendor.ownerName}</td>
              <td className="py-3 px-3.5 font-mono text-brand-muted">{vendor.mobile}</td>
              <td className="py-3 px-3.5">
                <span className="px-2 py-0.5 rounded-md text-[11px] font-medium bg-slate-100 text-[#1F2937] border border-slate-200">
                  {vendor.businessType}
                </span>
              </td>
              <td className="py-3 px-3.5">{vendor.district}</td>
              <td className="py-3 px-3.5 font-mono text-[11px] text-brand-muted">
                {vendor.gstNumber || '—'}
              </td>
              <td className="py-3 px-3.5 text-center font-bold text-[#1F2937]">
                {formatIndianNumber(vendor.totalPurchases || 0)}
              </td>
              <td className="py-3 px-3.5 font-bold text-right text-brand-primary">
                {formatINR(vendor.totalPurchaseValue || 0)}
              </td>
              <td className="py-3 px-3.5 font-bold text-right text-amber-600">
                {formatINR(vendor.outstandingReceivables || 0)}
              </td>
              <td className="py-3 px-3.5 text-center whitespace-nowrap">
                <div className="flex items-center justify-center gap-1">
                  <button
                    type="button"
                    onClick={() => onView(vendor)}
                    className="p-1 rounded-lg hover:bg-slate-100 text-brand-primary cursor-pointer"
                    title="View Vendor Profile"
                  >
                    <Eye className="w-3.5 h-3.5" />
                  </button>
                  <button
                    type="button"
                    onClick={() => onEdit(vendor)}
                    className="p-1 rounded-lg hover:bg-slate-100 text-brand-secondary cursor-pointer"
                    title="Edit Vendor"
                  >
                    <Edit2 className="w-3.5 h-3.5" />
                  </button>
                  <button
                    type="button"
                    onClick={() => onViewSales(vendor)}
                    className="p-1 rounded-lg hover:bg-slate-100 text-[#2563EB] cursor-pointer"
                    title="View Sales History"
                  >
                    <ShoppingBag className="w-3.5 h-3.5" />
                  </button>
                </div>
              </td>
            </tr>
          ))}
        </tbody>
      </table>
    </div>
  );
};

export default VendorTable;
