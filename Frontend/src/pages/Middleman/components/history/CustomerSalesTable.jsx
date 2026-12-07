import React from 'react';
import { useNavigate } from 'react-router-dom';
import { Eye, BookOpen } from 'lucide-react';
import { TableSkeletonBody } from '../common/LoadingState';
import { EmptyState } from '../common/EmptyState';
import { formatINR, formatDate, formatQuantity } from '../../../../utils/middleman/formatters';
import { getPaymentStatusBadgeClasses, calculatePaymentStatus } from '../../../../utils/middleman/paymentStatusHelpers';

export const CustomerSalesTable = ({
  sales = [],
  loading = false,
  onViewDetails,
}) => {
  const navigate = useNavigate();

  if (!loading && (!sales || sales.length === 0)) {
    return (
      <EmptyState
        title="No customer sales found"
        description="Adjust your filters or record a new retail customer sale."
      />
    );
  }

  return (
    <div className="w-full overflow-x-auto rounded-xl border border-[#E2E8F0] bg-white">
      <table className="w-full text-left border-collapse min-w-[1000px]">
        <thead>
          <tr className="bg-[#CCFBF1]/40 border-b border-[#E2E8F0]">
            <th className="py-2.5 px-3.5 text-[11px] font-bold text-[#0F766E] uppercase tracking-wider whitespace-nowrap">Order ID</th>
            <th className="py-2.5 px-3.5 text-[11px] font-bold text-[#0F766E] uppercase tracking-wider whitespace-nowrap">Customer Name</th>
            <th className="py-2.5 px-3.5 text-[11px] font-bold text-[#0F766E] uppercase tracking-wider whitespace-nowrap">Crop</th>
            <th className="py-2.5 px-3.5 text-[11px] font-bold text-[#0F766E] uppercase tracking-wider whitespace-nowrap text-right">Quantity</th>
            <th className="py-2.5 px-3.5 text-[11px] font-bold text-[#0F766E] uppercase tracking-wider whitespace-nowrap text-right">Rate</th>
            <th className="py-2.5 px-3.5 text-[11px] font-bold text-[#0F766E] uppercase tracking-wider whitespace-nowrap text-right">Total</th>
            <th className="py-2.5 px-3.5 text-[11px] font-bold text-[#0F766E] uppercase tracking-wider whitespace-nowrap text-right">Received</th>
            <th className="py-2.5 px-3.5 text-[11px] font-bold text-[#0F766E] uppercase tracking-wider whitespace-nowrap text-right">Due Balance</th>
            <th className="py-2.5 px-3.5 text-[11px] font-bold text-[#0F766E] uppercase tracking-wider whitespace-nowrap">Date</th>
            <th className="py-2.5 px-3.5 text-[11px] font-bold text-[#0F766E] uppercase tracking-wider whitespace-nowrap text-center">Payment Status</th>
            <th className="py-2.5 px-3.5 text-[11px] font-bold text-[#0F766E] uppercase tracking-wider whitespace-nowrap text-center">Action</th>
          </tr>
        </thead>
        {loading && (!sales || sales.length === 0) ? (
          <TableSkeletonBody columns={11} rows={6} />
        ) : (
          <tbody className="divide-y divide-[#E2E8F0] text-[13px] text-[#1F2937]">
            {sales.map((s) => {
              const total = Number(s.finalAmount ?? s.totalAmount ?? 0);
              const received = Number(s.paidAmount ?? 0);
              const due = s.outstandingAmount !== undefined && s.outstandingAmount !== null
                ? Number(s.outstandingAmount)
                : Math.max(0, total - received);
              const payStatus = s.paymentStatus || calculatePaymentStatus(total, received, due);

              return (
                <tr key={s.saleId} className="hover:bg-slate-50/60 transition-colors">
                  <td
                    onClick={() => onViewDetails && onViewDetails(s)}
                    className="py-3 px-3.5 font-mono font-bold text-[#0F766E] cursor-pointer hover:underline"
                  >
                    {s.saleId}
                  </td>
                  <td className="py-3 px-3.5 font-bold text-[#1F2937] max-w-[160px] truncate">
                    {s.customerName || 'Direct Customer'}
                  </td>
                  <td className="py-3 px-3.5 font-medium">{s.cropName || ''}</td>
                  <td className="py-3 px-3.5 text-right font-medium">{formatQuantity(s.quantity, s.unit)}</td>
                  <td className="py-3 px-3.5 text-right text-[#64748B]">{formatINR(s.rate ?? s.price ?? 0)}</td>
                  <td className="py-3 px-3.5 text-right font-bold text-[#0F766E]">{formatINR(total)}</td>
                  <td className="py-3 px-3.5 text-right font-bold text-emerald-600">{formatINR(received)}</td>
                  <td className="py-3 px-3.5 text-right font-bold text-amber-600">{formatINR(due)}</td>
                  <td className="py-3 px-3.5 text-[#64748B] whitespace-nowrap">{formatDate(s.salesDate)}</td>
                  <td className="py-3 px-3.5 text-center">
                    <span className={`inline-block px-2.5 py-0.5 rounded-full text-[10px] ${getPaymentStatusBadgeClasses(payStatus)}`}>
                      {payStatus}
                    </span>
                  </td>
                  <td className="py-3 px-3.5 text-center whitespace-nowrap">
                    <div className="flex items-center justify-center gap-1">
                      <button
                        type="button"
                        onClick={() => onViewDetails && onViewDetails(s)}
                        className="p-1 rounded-lg hover:bg-slate-100 text-[#0F766E] cursor-pointer"
                        title="View Details"
                      >
                        <Eye className="w-3.5 h-3.5" />
                      </button>
                      <button
                        type="button"
                        onClick={() => navigate('/middleman/ledger', { state: { partyFilter: s.customerId || s.customerName } })}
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

export default CustomerSalesTable;
