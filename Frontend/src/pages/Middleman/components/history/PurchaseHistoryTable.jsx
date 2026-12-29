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
            <th className="py-2.5 px-3 text-[11px] font-bold text-[#0F766E] uppercase tracking-wider whitespace-nowrap">Purchase ID</th>
            <th className="py-2.5 px-3 text-[11px] font-bold text-[#0F766E] uppercase tracking-wider whitespace-nowrap">Farmer Name</th>
            <th className="py-2.5 px-3 text-[11px] font-bold text-[#0F766E] uppercase tracking-wider whitespace-nowrap">Product Details</th>
            <th className="py-2.5 px-3 text-[11px] font-bold text-[#0F766E] uppercase tracking-wider whitespace-nowrap text-right">Quantity</th>
            <th className="py-2.5 px-3 text-[11px] font-bold text-[#0F766E] uppercase tracking-wider whitespace-nowrap text-right">Rate</th>
            <th className="py-2.5 px-3 text-[11px] font-bold text-[#0F766E] uppercase tracking-wider whitespace-nowrap text-right">Farmer Payable</th>
            <th className="py-2.5 px-3 text-[11px] font-bold text-[#0F766E] uppercase tracking-wider whitespace-nowrap">Date</th>
            <th className="py-2.5 px-3 text-[11px] font-bold text-[#0F766E] uppercase tracking-wider whitespace-nowrap text-center">Payment Status</th>
            <th className="py-2.5 px-3 text-[11px] font-bold text-[#0F766E] uppercase tracking-wider whitespace-nowrap text-center">OTP Status</th>
            <th className="py-2.5 px-3 text-[11px] font-bold text-[#0F766E] uppercase tracking-wider whitespace-nowrap text-center">Actions</th>
          </tr>
        </thead>
        {loading && (!purchases || purchases.length === 0) ? (
          <TableSkeletonBody columns={10} rows={6} />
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

            const farmerPayable = Number(
              p.farmerPayableAmount ?? p.subtotal ?? Number(p.quantity) * Number(p.rate)
            ) || 0;
            const logisticsTotal = Number(
              p.totalLogisticsExpenses ??
                p.additionalCharges ??
                (Number(p.transportation) || 0) + (Number(p.loading) || 0) + (Number(p.otherCharges) || 0)
            ) || 0;
            const landedCost = Number(p.totalLandedCost ?? p.totalAmount) || (farmerPayable + logisticsTotal);
            const paid = Number(p.paidAmount) || 0;
            const due = isCancelledOrRejected
              ? 0
              : p.outstandingAmount !== undefined && p.outstandingAmount !== null
                ? Number(p.outstandingAmount)
                : Math.max(0, farmerPayable - paid);
            const farmerPayStatus = isCancelledOrRejected
              ? 'Cancelled'
              : p.farmerPayment?.paymentStatus || p.paymentStatus || calculatePaymentStatus(farmerPayable, paid, due);

            const logisticsPayStatus =
              logisticsTotal <= 0
                ? 'No Expenses'
                : isCancelledOrRejected
                  ? 'Cancelled'
                  : p.logisticsPaymentStatus || 'Unpaid';

            return (
              <tr key={p.purchaseId} className="hover:bg-slate-50/60 transition-colors">
                <td
                  onClick={() => onViewDetails && onViewDetails(p)}
                  className="py-3 px-3 font-mono font-bold text-[#0F766E] cursor-pointer hover:underline whitespace-nowrap"
                >
                  {p.purchaseId}
                </td>
                <td className="py-3 px-3 font-bold text-[#1F2937]">{p.farmerName || '—'}</td>
                <td className="py-3 px-3">
                  <span className="font-semibold text-[#1F2937]">{p.cropName || p.variety || 'Standard'}</span>
                  {p.variety && p.variety !== p.cropName && p.cropName && (
                    <span className="block text-[10px] text-[#64748B]">{p.variety}</span>
                  )}
                </td>
                <td className="py-3 px-3 text-right font-medium whitespace-nowrap">{formatQuantity(p.quantity, p.unit)}</td>
                <td className="py-3 px-3 text-right text-[#64748B] whitespace-nowrap">{formatINR(p.rate)}</td>
                <td className="py-3 px-3 text-right whitespace-nowrap">
                  <span className="font-bold text-emerald-700">{formatINR(farmerPayable)}</span>
                  {!isCancelledOrRejected && due > 0 && (
                    <span className="block text-[10px] text-amber-600">Due: {formatINR(due)}</span>
                  )}
                  {logisticsTotal > 0 && (
                    <span className="block text-[10px] text-[#64748B]">
                      Hist. Logistics: {formatINR(logisticsTotal)}
                    </span>
                  )}
                </td>
                <td className="py-3 px-3 text-[#64748B] whitespace-nowrap">{formatDate(p.purchaseDate)}</td>
                <td className="py-3 px-3 text-center whitespace-nowrap">
                  <span className={`inline-block px-2.5 py-0.5 rounded-full text-[10px] ${getPaymentStatusBadgeClasses(farmerPayStatus)}`}>
                    {farmerPayStatus}
                  </span>
                </td>
                <td className="py-3 px-3 text-center whitespace-nowrap">
                  <span className="inline-block px-2.5 py-0.5 rounded-full text-[10px] bg-slate-100 text-slate-700 border border-slate-200 font-semibold">
                    {p.otpStatus || 'Pending'}
                  </span>
                </td>
                <td className="py-3 px-3 text-center whitespace-nowrap">
                  <div className="flex items-center justify-center gap-1">
                    <button
                      type="button"
                      onClick={() => onViewDetails && onViewDetails(p)}
                      className="p-1 rounded-lg hover:bg-slate-100 text-[#0F766E] cursor-pointer"
                      title="View Full Details & Payments"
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
                      onClick={() => navigate('/middleman/ledger', { state: { partyFilter: p.purchaseId || p.farmerName } })}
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
