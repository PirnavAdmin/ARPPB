import React from 'react';
import { X } from 'lucide-react';
import { StatusBadge } from '../common/StatusBadge';
import { formatINR, formatDate, formatQuantity } from '../../../../utils/middleman/formatters';
import { getPaymentStatusBadgeClasses, calculatePaymentStatus } from '../../../../utils/middleman/paymentStatusHelpers';

export const PartnerSalesHistoryModal = ({
  partnerName,
  partnerCode,
  partnerLabel = 'Partner',
  receivablesDue = 0,
  sales = [],
  onClose,
}) => {
  if (!partnerName && !partnerCode) return null;

  return (
    <div className="fixed inset-0 z-50 flex items-center justify-center p-4 bg-black/40 backdrop-blur-xs animate-fadeIn">
      <div className="w-full max-w-3xl bg-white rounded-2xl shadow-2xl border border-[#E2E8F0] p-6 space-y-4 max-h-[90vh] flex flex-col">
        <div className="flex items-center justify-between pb-3 border-b border-[#E2E8F0]">
          <div>
            <h3 className="text-base font-bold text-[#1F2937]">
              {partnerLabel} Order History &bull; <span className="text-[#0F766E]">{partnerName}</span>
            </h3>
            <p className="text-xs text-[#64748B]">
              {partnerLabel} ID: {partnerCode} &bull; {sales.length} Recorded Transactions &bull; Receivables Due:{' '}
              <span className="font-bold text-amber-600">{formatINR(receivablesDue || 0)}</span>
            </p>
          </div>

          <button
            type="button"
            onClick={onClose}
            className="text-[#94A3B8] hover:text-[#1F2937] cursor-pointer"
          >
            <X className="w-5 h-5" />
          </button>
        </div>

        <div className="flex-1 overflow-y-auto">
          {sales.length === 0 ? (
            <p className="text-xs text-[#64748B] text-center py-8">
              No sales or order transactions recorded yet.
            </p>
          ) : (
            <table className="w-full text-left text-xs border-collapse min-w-[760px]">
              <thead>
                <tr className="bg-slate-50 border-b border-[#E2E8F0] text-[11px] font-semibold text-[#64748B]">
                  <th className="py-2.5 px-3">Order ID</th>
                  <th className="py-2.5 px-3">Date</th>
                  <th className="py-2.5 px-3">Crop</th>
                  <th className="py-2.5 px-3">Quantity</th>
                  <th className="py-2.5 px-3">Rate</th>
                  <th className="py-2.5 px-3 text-right">Total</th>
                  <th className="py-2.5 px-3 text-right">Received</th>
                  <th className="py-2.5 px-3 text-right">Due Balance</th>
                  <th className="py-2.5 px-3 text-center">Payment</th>
                  <th className="py-2.5 px-3 text-center">Status</th>
                </tr>
              </thead>
              <tbody className="divide-y divide-[#E2E8F0]">
                {sales.map((s) => {
                  const total = Number(s.totalAmount ?? s.finalAmount ?? 0);
                  const received = Number(s.paidAmount ?? 0);
                  const due =
                    s.outstandingAmount !== undefined && s.outstandingAmount !== null
                      ? Number(s.outstandingAmount)
                      : Math.max(0, total - received);
                  const payStatus = s.paymentStatus || calculatePaymentStatus(total, received, due);

                  return (
                    <tr key={s.saleId || s.id} className="hover:bg-slate-50">
                      <td className="py-2.5 px-3 font-mono font-bold text-[#0F766E]">{s.saleId}</td>
                      <td className="py-2.5 px-3 text-[#64748B]">{formatDate(s.salesDate)}</td>
                      <td className="py-2.5 px-3 font-medium">{s.cropName}</td>
                      <td className="py-2.5 px-3">{formatQuantity(s.quantity, s.unit)}</td>
                      <td className="py-2.5 px-3">{formatINR(s.rate ?? s.price ?? 0)}</td>
                      <td className="py-2.5 px-3 font-bold text-right">{formatINR(total)}</td>
                      <td className="py-2.5 px-3 font-bold text-emerald-600 text-right">{formatINR(received)}</td>
                      <td className="py-2.5 px-3 font-bold text-amber-600 text-right">{formatINR(due)}</td>
                      <td className="py-2.5 px-3 text-center">
                        <span className={`inline-block px-2 py-0.5 rounded-full text-[10px] ${getPaymentStatusBadgeClasses(payStatus)}`}>
                          {payStatus}
                        </span>
                      </td>
                      <td className="py-2.5 px-3 text-center">
                        <StatusBadge status={s.otpStatus || s.status} size="sm" />
                      </td>
                    </tr>
                  );
                })}
              </tbody>
            </table>
          )}
        </div>

        <div className="flex justify-end pt-2 border-t border-[#E2E8F0]">
          <button
            type="button"
            onClick={onClose}
            className="px-4 py-2 rounded-xl text-xs font-semibold bg-slate-100 hover:bg-slate-200 text-[#1F2937] cursor-pointer"
          >
            Close
          </button>
        </div>
      </div>
    </div>
  );
};

export default PartnerSalesHistoryModal;
