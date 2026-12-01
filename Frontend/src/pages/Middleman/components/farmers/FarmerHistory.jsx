import React from 'react';
import { X } from 'lucide-react';
import { StatusBadge } from '../common/StatusBadge';
import { formatINR, formatDate, formatQuantity } from '../../../../utils/middleman/formatters';
import { getPaymentStatusBadgeClasses, calculatePaymentStatus } from '../../../../utils/middleman/paymentStatusHelpers';

export const FarmerHistory = ({
  farmer,
  purchases = [],
  loading = false,
  error = '',
  onClose,
}) => {
  if (!farmer) return null;

  return (
    <div className="fixed inset-0 z-50 flex items-center justify-center p-4 bg-black/40 backdrop-blur-xs animate-fadeIn">
      <div className="w-full max-w-3xl bg-white rounded-2xl shadow-2xl border border-brand-border p-6 space-y-4 max-h-[90vh] flex flex-col">
        {/* Header */}
        <div className="flex items-center justify-between pb-3 border-b border-brand-border">
          <div>
            <h3 className="text-base font-bold text-[#1F2937]">
              Purchase History &bull; <span className="text-brand-primary">{farmer.name}</span>
            </h3>
            <p className="text-xs text-brand-muted">
              Farmer ID: {farmer.farmerId} &bull; {purchases.length} Recorded Transactions &bull; Payables Due: <span className="font-bold text-amber-600">{formatINR(farmer.outstandingPayables || 0)}</span>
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

        {/* Purchase Records Table */}
        <div className="flex-1 overflow-y-auto">
          {error ? (
            <p role="alert" className="text-xs text-rose-700 text-center py-8">
              Purchase history could not be loaded: {error}
            </p>
          ) : loading ? (
            <p className="text-xs text-brand-muted text-center py-8">
              Loading purchase history from the server…
            </p>
          ) : purchases.length === 0 ? (
            <p className="text-xs text-brand-muted text-center py-8">
              No purchase transactions recorded yet for this farmer.
            </p>
          ) : (
            <table className="w-full text-left text-xs border-collapse min-w-[700px]">
              <thead>
                <tr className="bg-slate-50 border-b border-brand-border text-[11px] font-semibold text-brand-muted">
                  <th className="py-2.5 px-3">Purchase ID</th>
                  <th className="py-2.5 px-3">Date</th>
                  <th className="py-2.5 px-3">Crop</th>
                  <th className="py-2.5 px-3">Quantity</th>
                  <th className="py-2.5 px-3">Rate</th>
                  <th className="py-2.5 px-3 text-right">Total</th>
                  <th className="py-2.5 px-3 text-right">Paid</th>
                  <th className="py-2.5 px-3 text-right">Due Balance</th>
                  <th className="py-2.5 px-3 text-center">Payment Status</th>
                </tr>
              </thead>
              <tbody className="divide-y divide-brand-border">
                {purchases.map((p) => {
                  const total = Number(p.totalAmount) || 0;
                  const paid = Number(p.paidAmount) || 0;
                  const due = p.outstandingAmount !== undefined && p.outstandingAmount !== null
                    ? Number(p.outstandingAmount)
                    : Math.max(0, total - paid);
                  const payStatus = p.paymentStatus || calculatePaymentStatus(total, paid, due);

                  return (
                    <tr key={p.purchaseId} className="hover:bg-slate-50">
                      <td className="py-2.5 px-3 font-mono font-bold text-brand-primary">{p.purchaseId}</td>
                      <td className="py-2.5 px-3 text-brand-muted">{formatDate(p.purchaseDate)}</td>
                      <td className="py-2.5 px-3 font-medium">{p.cropName}</td>
                      <td className="py-2.5 px-3">{formatQuantity(p.quantity, p.unit)}</td>
                      <td className="py-2.5 px-3">{formatINR(p.rate)}</td>
                      <td className="py-2.5 px-3 font-bold text-right">{formatINR(total)}</td>
                      <td className="py-2.5 px-3 font-bold text-emerald-600 text-right">{formatINR(paid)}</td>
                      <td className="py-2.5 px-3 font-bold text-amber-600 text-right">{formatINR(due)}</td>
                      <td className="py-2.5 px-3 text-center">
                        <span className={`inline-block px-2 py-0.5 rounded-full text-[10px] ${getPaymentStatusBadgeClasses(payStatus)}`}>
                          {payStatus}
                        </span>
                      </td>
                    </tr>
                  );
                })}
              </tbody>
            </table>
          )}
        </div>

        {/* Footer */}
        <div className="flex justify-end pt-2 border-t border-brand-border">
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

export default FarmerHistory;

