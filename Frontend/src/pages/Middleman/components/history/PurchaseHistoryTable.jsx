import React from 'react';
import { useNavigate } from 'react-router-dom';
import { Eye, BookOpen, Edit2, Trash2 } from 'lucide-react';
import { TableSkeletonBody } from '../common/LoadingState';
import { EmptyState } from '../common/EmptyState';
import { formatINR, formatDate, formatQuantity } from '../../../../utils/middleman/formatters';
import { getPaymentStatusBadgeClasses, calculatePaymentStatus } from '../../../../utils/middleman/paymentStatusHelpers';

export const PurchaseHistoryTable = ({
  purchases = [],
  loading = false,
  onViewDetails,
  onEditDraft,
  onDeleteDraft,
}) => {
  const navigate = useNavigate();

  if (!loading && (!purchases || purchases.length === 0)) {
    return (
      <EmptyState
        title="No farmer purchases found"
        description="Adjust your search filters or record a new farmer purchase."
      />
    );
  }

  return (
    <div className="w-full overflow-x-auto rounded-xl border border-[#E2E8F0] bg-white">
      <table className="w-full text-left border-collapse min-w-[1050px]">
        <thead>
          <tr className="bg-[#CCFBF1]/40 border-b border-[#E2E8F0]">
            <th className="py-2.5 px-3.5 text-[11px] font-bold text-[#0F766E] uppercase tracking-wider whitespace-nowrap">Purchase ID</th>
            <th className="py-2.5 px-3.5 text-[11px] font-bold text-[#0F766E] uppercase tracking-wider whitespace-nowrap">Farmer Name</th>
            <th className="py-2.5 px-3.5 text-[11px] font-bold text-[#0F766E] uppercase tracking-wider whitespace-nowrap">Crop &amp; Variety</th>
            <th className="py-2.5 px-3.5 text-[11px] font-bold text-[#0F766E] uppercase tracking-wider whitespace-nowrap text-right">Quantity</th>
            <th className="py-2.5 px-3.5 text-[11px] font-bold text-[#0F766E] uppercase tracking-wider whitespace-nowrap text-right">Rate</th>
            <th className="py-2.5 px-3.5 text-[11px] font-bold text-[#0F766E] uppercase tracking-wider whitespace-nowrap text-right">Total Amount</th>
            <th className="py-2.5 px-3.5 text-[11px] font-bold text-[#0F766E] uppercase tracking-wider whitespace-nowrap text-right">Paid</th>
            <th className="py-2.5 px-3.5 text-[11px] font-bold text-[#0F766E] uppercase tracking-wider whitespace-nowrap text-right">Due Balance</th>
            <th className="py-2.5 px-3.5 text-[11px] font-bold text-[#0F766E] uppercase tracking-wider whitespace-nowrap">Purchase Date</th>
            <th className="py-2.5 px-3.5 text-[11px] font-bold text-[#0F766E] uppercase tracking-wider whitespace-nowrap text-center">Payment Status</th>
            <th className="py-2.5 px-3.5 text-[11px] font-bold text-[#0F766E] uppercase tracking-wider whitespace-nowrap text-center">Actions</th>
          </tr>
        </thead>
        {loading && (!purchases || purchases.length === 0) ? (
          <TableSkeletonBody columns={11} rows={6} />
        ) : (
        <tbody className="divide-y divide-[#E2E8F0] text-[13px] text-[#1F2937]">
          {purchases.map((p) => {
            const orderSt = String(p.status || '').trim().toLowerCase();
            const otpSt = String(p.otpStatus || '').trim().toLowerCase();
            const isCancelledOrRejected =
              orderSt === 'rejected' ||
              orderSt === 'cancelled' ||
              otpSt === 'rejected' ||
              otpSt === 'cancelled';
            const total = Number(p.totalAmount) || 0;
            const paid = Number(p.paidAmount) || 0;
            const due = isCancelledOrRejected
              ? 0
              : p.outstandingAmount !== undefined && p.outstandingAmount !== null
                ? Number(p.outstandingAmount)
                : Math.max(0, total - paid);
            const payStatus = isCancelledOrRejected
              ? 'Cancelled'
              : p.paymentStatus || calculatePaymentStatus(total, paid, due);

            return (
              <tr key={p.purchaseId} className="hover:bg-slate-50/60 transition-colors">
                <td
                  onClick={() => onViewDetails && onViewDetails(p)}
                  className="py-3 px-3.5 font-mono font-bold text-[#0F766E] cursor-pointer hover:underline"
                >
                  {p.purchaseId}
                </td>
                <td className="py-3 px-3.5 font-bold text-[#1F2937]">{p.farmerName || '—'}</td>
                <td className="py-3 px-3.5">
                  <span className="font-semibold text-[#1F2937]">{p.cropName || p.variety || 'Standard'}</span>
                  {p.variety && p.variety !== p.cropName && p.cropName && (
                    <span className="block text-[10px] text-[#64748B]">{p.variety}</span>
                  )}
                </td>
                <td className="py-3 px-3.5 text-right font-medium">{formatQuantity(p.quantity, p.unit)}</td>
                <td className="py-3 px-3.5 text-right text-[#64748B]">{formatINR(p.rate)}</td>
                <td className="py-3 px-3.5 text-right font-bold text-[#0F766E]">{formatINR(total)}</td>
                <td className="py-3 px-3.5 text-right font-bold text-emerald-600">{formatINR(paid)}</td>
                <td className="py-3 px-3.5 text-right font-bold text-amber-600">{formatINR(due)}</td>
                <td className="py-3 px-3.5 text-[#64748B] whitespace-nowrap">{formatDate(p.purchaseDate)}</td>
                <td className="py-3 px-3.5 text-center">
                  <span className={`inline-block px-2.5 py-0.5 rounded-full text-[10px] ${getPaymentStatusBadgeClasses(payStatus)}`}>
                    {payStatus}
                  </span>
                </td>
                <td className="py-3 px-3.5 text-center whitespace-nowrap">
                  <div className="flex items-center justify-center gap-1">
                    <button
                      type="button"
                      onClick={() => onViewDetails && onViewDetails(p)}
                      className="p-1 rounded-lg hover:bg-slate-100 text-[#0F766E] cursor-pointer"
                      title="View Full Details"
                    >
                      <Eye className="w-3.5 h-3.5" />
                    </button>
                    {(p.status === 'Draft' || p.otpStatus === 'Draft') && onEditDraft && (
                      <button
                        type="button"
                        onClick={() => onEditDraft(p)}
                        className="p-1 rounded-lg hover:bg-teal-50 text-[#0F766E] cursor-pointer"
                        title="Edit / Finalize Draft"
                      >
                        <Edit2 className="w-3.5 h-3.5" />
                      </button>
                    )}
                    {(p.status === 'Draft' || p.otpStatus === 'Draft') && onDeleteDraft && (
                      <button
                        type="button"
                        onClick={() => onDeleteDraft(p)}
                        className="p-1 rounded-lg hover:bg-rose-50 text-rose-600 cursor-pointer"
                        title="Delete Draft"
                      >
                        <Trash2 className="w-3.5 h-3.5" />
                      </button>
                    )}
                    <button
                      type="button"
                      onClick={() => navigate('/middleman/ledger', { state: { partyFilter: p.farmerId || p.farmerName } })}
                      className="p-1 rounded-lg hover:bg-slate-100 text-[#D97706] cursor-pointer"
                      title="View Related Ledger"
                    >
                      <BookOpen className="w-3.5 h-3.5" />
                    </button>
                  </div>
                </td>
              </tr>
            );
          })}
        </tbody>
        )}
      </table>
    </div>
  );
};

export default PurchaseHistoryTable;
