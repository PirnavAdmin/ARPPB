import React from 'react';
import { useNavigate } from 'react-router-dom';
import { Eye, BookOpen, Check, XCircle, Loader2, CheckCircle2, Edit2, Trash2 } from 'lucide-react';
import { TableSkeletonBody } from '../common/LoadingState';
import { EmptyState } from '../common/EmptyState';
import { StatusBadge } from '../common/StatusBadge';
import { formatINR, formatDate } from '../../../../utils/middleman/formatters';
import { getPaymentStatusBadgeClasses, calculatePaymentStatus } from '../../../../utils/middleman/paymentStatusHelpers';

function resolveCustomerDecisionStatus(sale = {}) {
  if (sale.decisionStatus) return sale.decisionStatus;
  const otp = String(sale.otpStatus || '').trim().toLowerCase();
  const st = String(sale.status || '').trim().toLowerCase();
  if (otp === 'draft' || st === 'draft') return 'Draft';
  if (otp === 'confirmed' || otp === 'verified' || otp === 'not required' || otp === 'bypassed' || st === 'completed' || st === 'confirmed' || st === 'accepted') {
    return 'Accepted';
  }
  if (otp === 'rejected' || otp === 'cancelled' || st === 'cancelled' || st === 'rejected') {
    return 'Rejected';
  }
  return 'Pending';
}

export const CustomerSalesTable = ({
  sales = [],
  loading = false,
  onViewDetails,
  onAcceptOrder,
  onRejectOrder,
  onEditDraft,
  onDeleteDraft,
  processingOrderId = null,
}) => {
  const navigate = useNavigate();

  if (!loading && (!sales || sales.length === 0)) {
    return (
      <EmptyState
        title="No customer orders or sales found"
        description="Adjust your status or date filters, or wait for incoming customer orders."
      />
    );
  }

  return (
    <div className="w-full overflow-x-auto rounded-xl border border-[#E2E8F0] bg-white">
      <table className="w-full text-left border-collapse min-w-[1220px]">
        <thead>
          <tr className="bg-[#CCFBF1]/40 border-b border-[#E2E8F0]">
            <th className="py-2.5 px-3.5 text-[11px] font-bold text-[#0F766E] uppercase tracking-wider whitespace-nowrap">Order ID</th>
            <th className="py-2.5 px-3.5 text-[11px] font-bold text-[#0F766E] uppercase tracking-wider whitespace-nowrap">Order Date</th>
            <th className="py-2.5 px-3.5 text-[11px] font-bold text-[#0F766E] uppercase tracking-wider whitespace-nowrap">Order Source</th>
            <th className="py-2.5 px-3.5 text-[11px] font-bold text-[#0F766E] uppercase tracking-wider whitespace-nowrap">Customer Name</th>
            <th className="py-2.5 px-3.5 text-[11px] font-bold text-[#0F766E] uppercase tracking-wider whitespace-nowrap">Product Details</th>
            <th className="py-2.5 px-3.5 text-[11px] font-bold text-[#0F766E] uppercase tracking-wider whitespace-nowrap text-right">Quantity</th>
            <th className="py-2.5 px-3.5 text-[11px] font-bold text-[#0F766E] uppercase tracking-wider whitespace-nowrap">Unit</th>
            <th className="py-2.5 px-3.5 text-[11px] font-bold text-[#0F766E] uppercase tracking-wider whitespace-nowrap text-right">Rate</th>
            <th className="py-2.5 px-3.5 text-[11px] font-bold text-[#0F766E] uppercase tracking-wider whitespace-nowrap text-right">Total Amount</th>
            <th className="py-2.5 px-3.5 text-[11px] font-bold text-[#0F766E] uppercase tracking-wider whitespace-nowrap text-right">Received</th>
            <th className="py-2.5 px-3.5 text-[11px] font-bold text-[#0F766E] uppercase tracking-wider whitespace-nowrap text-right">Due Balance</th>
            <th className="py-2.5 px-3.5 text-[11px] font-bold text-[#0F766E] uppercase tracking-wider whitespace-nowrap text-center">Payment Status</th>
            <th className="py-2.5 px-3.5 text-[11px] font-bold text-[#0F766E] uppercase tracking-wider whitespace-nowrap text-center">Order Status</th>
            <th className="py-2.5 px-3.5 text-[11px] font-bold text-[#0F766E] uppercase tracking-wider whitespace-nowrap text-center min-w-[180px]">Actions</th>
          </tr>
        </thead>
        {loading && (!sales || sales.length === 0) ? (
          <TableSkeletonBody columns={14} rows={6} />
        ) : (
          <tbody className="divide-y divide-[#E2E8F0] text-[13px] text-[#1F2937]">
            {sales.map((s) => {
              const decisionStatus = resolveCustomerDecisionStatus(s);
              const isCancelledOrRejected = decisionStatus === 'Rejected' || decisionStatus === 'Cancelled';
              const total = Number(s.finalAmount ?? s.totalAmount ?? 0);
              const received = Number(s.paidAmount ?? 0);
              const due = isCancelledOrRejected
                ? 0
                : s.outstandingAmount !== undefined && s.outstandingAmount !== null
                  ? Number(s.outstandingAmount)
                  : Math.max(0, total - received);
              const payStatus = isCancelledOrRejected
                ? 'Cancelled'
                : s.paymentStatus || calculatePaymentStatus(total, received, due);
              const isPending = decisionStatus === 'Pending';
              const isRowBusy = Boolean(
                processingOrderId &&
                  (processingOrderId === s.saleId || processingOrderId === String(s.orderId))
              );
              const orderSource = s.orderSource || 'Customer';
              const varietyText =
                s.variety && s.variety !== 'Standard'
                  ? `${s.variety}${s.qualityGrade ? ` • ${s.qualityGrade}` : ''}`
                  : s.qualityGrade || 'Grade A';

              return (
                <tr key={s.saleId || s.id} className="hover:bg-slate-50/60 transition-colors">
                  <td
                    onClick={() => onViewDetails && onViewDetails(s)}
                    className="py-3 px-3.5 font-mono font-bold text-[#0F766E] cursor-pointer hover:underline whitespace-nowrap"
                  >
                    {s.saleId}
                  </td>
                  <td className="py-3 px-3.5 text-[#64748B] whitespace-nowrap">
                    {formatDate(s.salesDate)}
                  </td>
                  <td className="py-3 px-3.5 whitespace-nowrap">
                    <span className="inline-flex items-center px-2 py-0.5 rounded-md text-[11px] font-semibold bg-[#CCFBF1]/60 text-[#0F766E] border border-[#14B8A6]/25">
                      {orderSource}
                    </span>
                  </td>
                  <td className="py-3 px-3.5 max-w-[180px]">
                    <span className="font-bold text-[#1F2937] block truncate">
                      {s.customerName || 'Direct Customer'}
                    </span>
                    {s.customerId && (
                      <span className="text-[11px] font-mono text-[#64748B] block truncate">
                        {s.customerId}
                      </span>
                    )}
                  </td>
                  <td className="py-3 px-3.5 max-w-[180px]">
                    <span className="font-semibold text-[#1F2937] block truncate">
                      {s.cropName || 'Agricultural Produce'}
                    </span>
                    <span className="text-[11px] text-[#64748B] block truncate">
                      {varietyText}
                    </span>
                  </td>
                  <td className="py-3 px-3.5 text-right font-semibold tabular-nums whitespace-nowrap">
                    {Number(s.quantity || 0).toLocaleString('en-IN')}
                  </td>
                  <td className="py-3 px-3.5 text-[#64748B] whitespace-nowrap">
                    {s.unit || 'Quintal'}
                  </td>
                  <td className="py-3 px-3.5 text-right text-[#64748B] tabular-nums whitespace-nowrap">
                    {formatINR(s.rate ?? s.price ?? 0)}
                  </td>
                  <td className="py-3 px-3.5 text-right font-bold text-[#0F766E] tabular-nums whitespace-nowrap">
                    {formatINR(total)}
                  </td>
                  <td className="py-3 px-3.5 text-right font-bold text-emerald-600 tabular-nums whitespace-nowrap">
                    {formatINR(received)}
                  </td>
                  <td className="py-3 px-3.5 text-right font-bold text-amber-600 tabular-nums whitespace-nowrap">
                    {formatINR(due)}
                  </td>
                  <td className="py-3 px-3.5 text-center whitespace-nowrap">
                    <div className="inline-flex flex-col items-center gap-1">
                      <span className={`inline-block px-2.5 py-0.5 rounded-full text-[10px] ${getPaymentStatusBadgeClasses(payStatus)}`}>
                        {payStatus}
                      </span>
                      {(s.utrNumber || s.transactionReference) && (
                        <span
                          className="inline-block max-w-[125px] truncate font-mono text-[10px] font-semibold text-[#0F766E] bg-[#CCFBF1]/50 border border-[#14B8A6]/25 px-1.5 py-0.5 rounded"
                          title={`UTR: ${s.utrNumber || s.transactionReference}`}
                        >
                          UTR: {s.utrNumber || s.transactionReference}
                        </span>
                      )}
                    </div>
                  </td>
                  <td className="py-3 px-3.5 text-center whitespace-nowrap">
                    <div className="inline-flex flex-col items-center gap-0.5">
                      {decisionStatus === 'Accepted' ? (
                        <span className="inline-flex items-center rounded-full border whitespace-nowrap select-none font-medium bg-emerald-50 text-[#15803D] border-emerald-200/80 px-2 py-0.5 text-[11px] gap-1">
                          <CheckCircle2 className="w-3 h-3" />
                          <span>Accepted</span>
                        </span>
                      ) : (
                        <StatusBadge status={decisionStatus} size="sm" />
                      )}
                      {decisionStatus === 'Rejected' && s.rejectionReason && (
                        <span
                          className="text-[10px] text-rose-600 max-w-[130px] truncate"
                          title={s.rejectionReason}
                        >
                          {s.rejectionReason}
                        </span>
                      )}
                    </div>
                  </td>
                  <td className="py-3 px-3.5 text-center whitespace-nowrap align-middle">
                    <div className="inline-flex items-center justify-center gap-1.5">
                      {isPending && !s.isLegacySale && onAcceptOrder && (
                        <button
                          type="button"
                          disabled={Boolean(processingOrderId)}
                          onClick={() => onAcceptOrder(s)}
                          className="inline-flex items-center gap-1 h-7 px-2.5 rounded-lg text-[11px] font-bold bg-[#0F766E] text-white hover:bg-[#115E59] disabled:opacity-50 shrink-0 transition-colors cursor-pointer"
                          title="Accept Incoming Customer Order"
                        >
                          {isRowBusy ? (
                            <Loader2 className="w-3.5 h-3.5 animate-spin shrink-0 !max-w-none" />
                          ) : (
                            <Check className="w-3.5 h-3.5 shrink-0 !max-w-none" />
                          )}
                          <span>Accept</span>
                        </button>
                      )}

                      {isPending && !s.isLegacySale && onRejectOrder && (
                        <button
                          type="button"
                          disabled={Boolean(processingOrderId)}
                          onClick={() => onRejectOrder(s)}
                          className="inline-flex items-center gap-1 h-7 px-2.5 rounded-lg text-[11px] font-bold border border-rose-200 bg-rose-50 text-rose-700 hover:bg-rose-600 hover:text-white disabled:opacity-50 shrink-0 transition-colors cursor-pointer"
                          title="Reject Customer Order with Reason"
                        >
                          <XCircle className="w-3.5 h-3.5 shrink-0 !max-w-none" />
                          <span>Reject</span>
                        </button>
                      )}

                      {decisionStatus === 'Draft' && onEditDraft && (
                        <button
                          type="button"
                          onClick={() => onEditDraft(s)}
                          className="inline-flex items-center gap-1 h-7 px-2 rounded-lg text-[11px] font-bold bg-teal-50 text-[#0F766E] border border-teal-200 hover:bg-[#0F766E] hover:text-white shrink-0 transition-colors cursor-pointer"
                          title="Edit / Finalize Draft"
                        >
                          <Edit2 className="w-3.5 h-3.5 shrink-0 !max-w-none" />
                          <span>Edit</span>
                        </button>
                      )}

                      {decisionStatus === 'Draft' && onDeleteDraft && (
                        <button
                          type="button"
                          onClick={() => onDeleteDraft(s)}
                          className="inline-flex items-center justify-center w-7 h-7 min-w-[28px] min-h-[28px] p-1.5 rounded-lg hover:bg-rose-50 text-rose-600 shrink-0 transition-colors cursor-pointer"
                          title="Delete Draft"
                        >
                          <Trash2 className="w-4 h-4 shrink-0 !max-w-none" />
                        </button>
                      )}

                      <button
                        type="button"
                        onClick={() => onViewDetails && onViewDetails(s)}
                        className="inline-flex items-center justify-center w-7 h-7 min-w-[28px] min-h-[28px] p-1.5 rounded-lg hover:bg-slate-100 text-[#0F766E] shrink-0 transition-colors cursor-pointer"
                        title="View Details"
                      >
                        <Eye className="w-4 h-4 shrink-0 !max-w-none" />
                      </button>

                      <button
                        type="button"
                        onClick={() => navigate('/middleman/ledger', { state: { partyFilter: s.customerId || s.customerName } })}
                        className="inline-flex items-center justify-center w-7 h-7 min-w-[28px] min-h-[28px] p-1.5 rounded-lg hover:bg-slate-100 text-[#D97706] shrink-0 transition-colors cursor-pointer"
                        title="View Related Ledger"
                      >
                        <BookOpen className="w-4 h-4 shrink-0 !max-w-none" />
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

export default CustomerSalesTable;
