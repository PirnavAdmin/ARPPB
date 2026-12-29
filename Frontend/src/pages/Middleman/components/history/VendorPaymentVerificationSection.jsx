import React, { useState, useEffect, useCallback } from 'react';
import { ShieldCheck, CheckCircle2, XCircle, Loader2, AlertTriangle, RefreshCw } from 'lucide-react';
import { toast } from 'sonner';
import { formatINR, formatDate } from '../../../../utils/middleman/formatters';
import { getPaymentStatusBadgeClasses } from '../../../../utils/middleman/paymentStatusHelpers';
import {
  fetchMiddlemanVendorOrderPaymentsApi,
  verifyMiddlemanVendorPaymentAttemptApi,
  rejectMiddlemanVendorPaymentAttemptApi,
} from '../../../../services/middlemanIncomingOrderService';

/**
 * Payment Summary & UTR Verification panel for ALL Middleman Sales to Vendors orders
 * (both Source: Vendor Portal PUR-M-* and Source: Middleman Portal SAL-* orders).
 */
export const VendorPaymentVerificationSection = ({
  order,
  isCancelledOrRejected = false,
  onPaymentUpdated,
}) => {
  const targetOrderId = order?.orderId ?? order?.orderCode ?? order?.saleId ?? null;

  const [paymentData, setPaymentData] = useState(null);
  const [loading, setLoading] = useState(false);
  const [error, setError] = useState('');
  const [successMsg, setSuccessMsg] = useState('');
  const [actionAttemptId, setActionAttemptId] = useState(null);
  const [confirmVerifyAttempt, setConfirmVerifyAttempt] = useState(null);
  const [rejectAttempt, setRejectAttempt] = useState(null);
  const [rejectReason, setRejectReason] = useState('');

  const loadPayments = useCallback(async () => {
    if (!targetOrderId || order?.isCustomer) {
      setLoading(false);
      return;
    }
    setLoading(true);
    setError('');
    try {
      const data = await fetchMiddlemanVendorOrderPaymentsApi(targetOrderId);
      setPaymentData(data);
    } catch (err) {
      if (order?.isLegacySale) {
        // Middleman-created SAL-* orders without vendor_middleman_payments rows yet
        setPaymentData(null);
        setError('');
      } else {
        setError(err?.message || 'Unable to load vendor payment verification details.');
      }
    } finally {
      setLoading(false);
    }
  }, [targetOrderId, order?.isCustomer, order?.isLegacySale]);

  useEffect(() => {
    setPaymentData(null);
    setError('');
    setSuccessMsg('');
    setConfirmVerifyAttempt(null);
    setRejectAttempt(null);
    setRejectReason('');
    loadPayments();
  }, [loadPayments]);

  const handleConfirmVerify = async (attempt) => {
    if (!attempt || actionAttemptId || !targetOrderId) return;
    setActionAttemptId(attempt.id);
    setError('');
    setSuccessMsg('');
    try {
      const res = await verifyMiddlemanVendorPaymentAttemptApi(targetOrderId, attempt.id);
      setConfirmVerifyAttempt(null);
      const msg = `Verified UTR ${attempt.transactionReference || ''} (${formatINR(attempt.amount ?? 0)}).`;
      setSuccessMsg(msg);
      toast.success(res?.message || msg);
      await loadPayments();
      if (onPaymentUpdated) await onPaymentUpdated(res?.data || null);
    } catch (err) {
      const errMsg = err?.message || 'Failed to verify vendor payment attempt.';
      setError(errMsg);
      toast.error(errMsg);
    } finally {
      setActionAttemptId(null);
    }
  };

  const handleConfirmReject = async (e) => {
    e.preventDefault();
    if (!rejectAttempt || actionAttemptId || !targetOrderId) return;
    const trimmed = rejectReason.trim();
    if (!trimmed) {
      setError('Rejection reason is required.');
      return;
    }
    setActionAttemptId(rejectAttempt.id);
    setError('');
    setSuccessMsg('');
    try {
      const res = await rejectMiddlemanVendorPaymentAttemptApi(targetOrderId, rejectAttempt.id, trimmed);
      setRejectAttempt(null);
      setRejectReason('');
      setSuccessMsg('Payment attempt rejected.');
      toast.success(res?.message || 'Payment attempt rejected.');
      await loadPayments();
      if (onPaymentUpdated) await onPaymentUpdated(res?.data || null);
    } catch (err) {
      const errMsg = err?.message || 'Failed to reject vendor payment attempt.';
      setError(errMsg);
      toast.error(errMsg);
    } finally {
      setActionAttemptId(null);
    }
  };

  if (order?.isCustomer) return null;

  const attempts = Array.isArray(paymentData?.attempts) ? paymentData.attempts : [];
  const vendorDisplayName =
    paymentData?.vendorName || order?.vendorName || order?.businessName || 'Registered Vendor';
  const orderTotal = Number(paymentData?.orderTotal ?? order?.totalAmount ?? order?.finalAmount ?? 0);
  const verifiedPaid = Number(paymentData?.verifiedPaidAmount ?? order?.paidAmount ?? 0);
  const pendingVerification = Number(paymentData?.pendingVerificationAmount ?? 0);
  const remainingBalance = isCancelledOrRejected
    ? 0
    : Number(paymentData?.remainingBalance ?? Math.max(0, orderTotal - verifiedPaid));
  const summaryStatus = isCancelledOrRejected
    ? 'Cancelled'
    : paymentData?.paymentStatus || order?.paymentStatus || 'Unpaid';
  const modeLabel =
    paymentData?.paymentMode ||
    (verifiedPaid > 0 && remainingBalance > 0 ? 'Partial' : 'Full');

  return (
    <div className="rounded-xl border border-[#E2E8F0] overflow-hidden text-xs bg-white">
      <div className="px-3.5 py-2.5 bg-slate-50 border-b border-[#E2E8F0] flex flex-wrap items-center justify-between gap-2">
        <span className="font-bold text-[#1F2937] flex items-center gap-1.5">
          <ShieldCheck className="w-4 h-4 text-[#0F766E]" />
          <span>Payment Summary &amp; UTR Verification</span>
        </span>
        <div className="flex items-center gap-2">
          <span className="px-2 py-0.5 rounded-full bg-[#CCFBF1]/70 text-[#0F766E] border border-[#14B8A6]/30 text-[11px] font-semibold">
            Mode: {modeLabel}
          </span>
          <button
            type="button"
            onClick={loadPayments}
            disabled={loading || Boolean(actionAttemptId)}
            className="inline-flex items-center gap-1 px-2 py-0.5 rounded-md text-[11px] font-semibold text-[#0F766E] hover:bg-teal-50 disabled:opacity-50 cursor-pointer"
            title="Refresh payment verification status"
          >
            <RefreshCw className={`w-3 h-3 ${loading ? 'animate-spin' : ''}`} />
            <span>Refresh</span>
          </button>
        </div>
      </div>

      <div className="p-3.5 space-y-3">
        {error && (
          <div className="p-2.5 rounded-lg bg-rose-50 border border-rose-200 text-rose-700 font-medium flex items-center gap-2">
            <AlertTriangle className="w-4 h-4 shrink-0" />
            <span>{error}</span>
          </div>
        )}

        {successMsg && (
          <div className="p-2.5 rounded-lg bg-emerald-50 border border-emerald-200 text-emerald-700 font-medium flex items-center gap-2">
            <CheckCircle2 className="w-4 h-4 shrink-0" />
            <span>{successMsg}</span>
          </div>
        )}

        {loading && !paymentData ? (
          <div className="flex items-center gap-2 text-[#64748B] py-2">
            <Loader2 className="w-3.5 h-3.5 animate-spin text-[#0F766E]" />
            <span>Loading UTR verification details...</span>
          </div>
        ) : (
          <>
            <div className="grid grid-cols-2 sm:grid-cols-5 gap-2.5 bg-slate-50/80 p-3 rounded-lg border border-[#E2E8F0]">
              <div>
                <span className="text-[10px] text-[#64748B] uppercase tracking-wider block">Order Total</span>
                <strong className="text-[#1F2937] tabular-nums">{formatINR(orderTotal)}</strong>
              </div>
              <div>
                <span className="text-[10px] text-[#64748B] uppercase tracking-wider block">Verified Paid</span>
                <strong className="text-emerald-700 tabular-nums">{formatINR(verifiedPaid)}</strong>
              </div>
              <div>
                <span className="text-[10px] text-[#64748B] uppercase tracking-wider block">Pending Verification</span>
                <strong className="text-amber-700 tabular-nums">{formatINR(pendingVerification)}</strong>
              </div>
              <div>
                <span className="text-[10px] text-[#64748B] uppercase tracking-wider block">Remaining Balance</span>
                <strong className="text-[#0F766E] tabular-nums">{formatINR(remainingBalance)}</strong>
              </div>
              <div>
                <span className="text-[10px] text-[#64748B] uppercase tracking-wider block mb-0.5">Payment Status</span>
                <span className={`inline-block px-2 py-0.5 rounded-full text-[10px] ${getPaymentStatusBadgeClasses(summaryStatus)}`}>
                  {summaryStatus}
                </span>
              </div>
            </div>

            {attempts.length > 0 ? (
              <div className="overflow-x-auto border border-[#E2E8F0] rounded-lg">
                <table className="w-full text-left border-collapse">
                  <thead>
                    <tr className="bg-[#CCFBF1]/40 border-b border-[#E2E8F0] text-[#0F766E]">
                      <th className="px-3 py-2 text-[10px] font-bold uppercase tracking-wider whitespace-nowrap">Date</th>
                      <th className="px-3 py-2 text-[10px] font-bold uppercase tracking-wider whitespace-nowrap">Vendor Name</th>
                      <th className="px-3 py-2 text-[10px] font-bold uppercase tracking-wider whitespace-nowrap">UTR Number</th>
                      <th className="px-3 py-2 text-[10px] font-bold uppercase tracking-wider whitespace-nowrap">Method</th>
                      <th className="px-3 py-2 text-[10px] font-bold uppercase tracking-wider text-right whitespace-nowrap">Amount</th>
                      <th className="px-3 py-2 text-[10px] font-bold uppercase tracking-wider whitespace-nowrap">Status</th>
                      <th className="px-3 py-2 text-[10px] font-bold uppercase tracking-wider text-right whitespace-nowrap">Actions</th>
                    </tr>
                  </thead>
                  <tbody className="divide-y divide-[#E2E8F0]">
                    {attempts.map((att) => {
                      const isAttemptPending = att.attemptStatus === 'Pending Verification';
                      return (
                        <tr key={att.id} className="hover:bg-slate-50/70">
                          <td className="px-3 py-2 text-[#64748B] whitespace-nowrap">
                            {formatDate(att.submittedAt || att.transactionDate)}
                          </td>
                          <td className="px-3 py-2 font-medium text-[#1F2937] whitespace-nowrap">
                            {att.vendorName || vendorDisplayName}
                          </td>
                          <td className="px-3 py-2 font-mono font-semibold text-[#1F2937] break-all">
                            {att.transactionReference || '—'}
                          </td>
                          <td className="px-3 py-2 text-[#1F2937] whitespace-nowrap">
                            {att.paymentMethod || '—'}
                          </td>
                          <td className="px-3 py-2 text-right font-bold text-[#1F2937] tabular-nums whitespace-nowrap">
                            {formatINR(att.amount ?? 0)}
                          </td>
                          <td className="px-3 py-2">
                            <span className={`inline-block px-2 py-0.5 rounded-full text-[10px] whitespace-nowrap ${getPaymentStatusBadgeClasses(att.attemptStatus)}`}>
                              {att.attemptStatus}
                            </span>
                            {att.attemptStatus === 'Rejected' && att.rejectionReason && (
                              <span className="block text-[10px] text-rose-600 mt-0.5">{att.rejectionReason}</span>
                            )}
                          </td>
                          <td className="px-3 py-2 text-right whitespace-nowrap">
                            {isAttemptPending && !isCancelledOrRejected ? (
                              <div className="inline-flex items-center gap-1.5">
                                <button
                                  type="button"
                                  disabled={Boolean(actionAttemptId)}
                                  onClick={() => {
                                    setRejectAttempt(null);
                                    setConfirmVerifyAttempt(att);
                                  }}
                                  className="inline-flex items-center gap-1 px-2.5 py-1 rounded-md bg-emerald-600 text-white text-[11px] font-semibold hover:bg-emerald-700 disabled:opacity-50 cursor-pointer"
                                >
                                  <CheckCircle2 className="w-3 h-3" />
                                  <span>Verify</span>
                                </button>
                                <button
                                  type="button"
                                  disabled={Boolean(actionAttemptId)}
                                  onClick={() => {
                                    setConfirmVerifyAttempt(null);
                                    setRejectAttempt(att);
                                    setRejectReason('');
                                  }}
                                  className="inline-flex items-center gap-1 px-2.5 py-1 rounded-md bg-rose-600 text-white text-[11px] font-semibold hover:bg-rose-700 disabled:opacity-50 cursor-pointer"
                                >
                                  <XCircle className="w-3 h-3" />
                                  <span>Reject</span>
                                </button>
                              </div>
                            ) : (
                              <span className="text-[#94A3B8]">—</span>
                            )}
                          </td>
                        </tr>
                      );
                    })}
                  </tbody>
                </table>
              </div>
            ) : (
              <div className="text-[#64748B] py-1">
                No vendor UTR payment submissions recorded for this order yet.
              </div>
            )}

            {confirmVerifyAttempt && (
              <div className="p-3 rounded-lg bg-emerald-50 border border-emerald-200 flex flex-wrap items-center justify-between gap-2">
                <span className="text-emerald-900 font-medium">
                  Confirm verifying UTR{' '}
                  <strong className="font-mono">{confirmVerifyAttempt.transactionReference}</strong> for{' '}
                  <strong>{formatINR(confirmVerifyAttempt.amount ?? 0)}</strong>?
                </span>
                <div className="flex items-center gap-2">
                  <button
                    type="button"
                    disabled={Boolean(actionAttemptId)}
                    onClick={() => handleConfirmVerify(confirmVerifyAttempt)}
                    className="inline-flex items-center gap-1 px-3 py-1 rounded-md bg-emerald-700 text-white font-semibold hover:bg-emerald-800 disabled:opacity-50 cursor-pointer"
                  >
                    {actionAttemptId === confirmVerifyAttempt.id && <Loader2 className="w-3 h-3 animate-spin" />}
                    <span>{actionAttemptId === confirmVerifyAttempt.id ? 'Verifying...' : 'Confirm Verify'}</span>
                  </button>
                  <button
                    type="button"
                    disabled={Boolean(actionAttemptId)}
                    onClick={() => setConfirmVerifyAttempt(null)}
                    className="px-3 py-1 rounded-md border border-emerald-300 text-emerald-800 font-semibold hover:bg-emerald-100 cursor-pointer"
                  >
                    Cancel
                  </button>
                </div>
              </div>
            )}

            {rejectAttempt && (
              <form onSubmit={handleConfirmReject} className="p-3 rounded-lg bg-rose-50 border border-rose-200 space-y-2">
                <div className="font-medium text-rose-900">
                  Reject UTR <strong className="font-mono">{rejectAttempt.transactionReference}</strong> ({formatINR(rejectAttempt.amount ?? 0)})
                </div>
                <input
                  type="text"
                  value={rejectReason}
                  onChange={(e) => setRejectReason(e.target.value)}
                  placeholder="Enter rejection reason (e.g., UTR not matched in bank statement)"
                  className="w-full px-3 py-1.5 rounded-md border border-rose-300 bg-white text-xs text-[#1F2937] focus:outline-none focus:ring-2 focus:ring-rose-500"
                  maxLength={500}
                  required
                />
                <div className="flex items-center gap-2">
                  <button
                    type="submit"
                    disabled={Boolean(actionAttemptId)}
                    className="inline-flex items-center gap-1 px-3 py-1 rounded-md bg-rose-700 text-white font-semibold hover:bg-rose-800 disabled:opacity-50 cursor-pointer"
                  >
                    {actionAttemptId === rejectAttempt.id && <Loader2 className="w-3 h-3 animate-spin" />}
                    <span>{actionAttemptId === rejectAttempt.id ? 'Rejecting...' : 'Confirm Reject'}</span>
                  </button>
                  <button
                    type="button"
                    disabled={Boolean(actionAttemptId)}
                    onClick={() => {
                      setRejectAttempt(null);
                      setRejectReason('');
                    }}
                    className="px-3 py-1 rounded-md border border-rose-300 text-rose-800 font-semibold hover:bg-rose-100 cursor-pointer"
                  >
                    Cancel
                  </button>
                </div>
              </form>
            )}
          </>
        )}
      </div>
    </div>
  );
};

export default VendorPaymentVerificationSection;
