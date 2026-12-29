import { useCallback, useEffect, useState } from 'react';
import {
  CreditCard,
  RefreshCw,
  Loader2,
  AlertCircle,
  CheckCircle2,
  Clock,
  XCircle,
  History,
  Wallet,
} from 'lucide-react';
import { toast } from 'sonner';
import api from '../../../API/Config';
import { formatCurrency } from '../../../utils/formatCurrency';

const STATUS_BADGE_MAP = {
  paid: 'bg-[#DCFCE7] text-[#15803D] border-[#16A34A]/30',
  partial: 'bg-[#FFEDD5] text-[#C2410C] border-[#EA580C]/30',
  pending_verification: 'bg-[#FEF3C7] text-[#B45309] border-[#D97706]/30',
  pending: 'bg-[#FEF9C3] text-[#854D0E] border-[#CA8A04]/30',
  rejected: 'bg-[#FEE2E2] text-[#B91C1C] border-[#DC2626]/30',
  cancelled: 'bg-[#F1F5F9] text-[#475569] border-[#CBD5E1]',
};

const istDateTimeFormatter = new Intl.DateTimeFormat('en-IN', {
  timeZone: 'Asia/Kolkata',
  day: '2-digit',
  month: 'short',
  year: 'numeric',
  hour: '2-digit',
  minute: '2-digit',
  hour12: true,
});

function formatIstDateTime(value) {
  if (!value) return '—';
  const raw = String(value).trim();
  const hasTz = /(?:Z|[+-]\d{2}:?\d{2})$/i.test(raw);
  const dt = new Date(hasTz ? raw : `${raw.replace(' ', 'T')}Z`);
  if (Number.isNaN(dt.getTime())) return '—';
  return `${istDateTimeFormatter.format(dt)} IST`;
}

function resolveStatusVariant(raw = '') {
  const s = String(raw || '').trim().toLowerCase().replace(/[_-]+/g, ' ');
  if (s.includes('cancel') || s === 'draft') return 'cancelled';
  if (s.includes('reject') || s.includes('fail')) return 'rejected';
  if (s.includes('pending verification') || s.includes('awaiting')) return 'pending_verification';
  if (s.includes('partial')) return 'partial';
  if (s === 'paid' || s === 'verified' || s === 'completed') return 'paid';
  return 'pending';
}

function StatusPill({ status }) {
  const variant = resolveStatusVariant(status);
  const cls = STATUS_BADGE_MAP[variant] || STATUS_BADGE_MAP.pending;
  const Icon =
    variant === 'paid'
      ? CheckCircle2
      : variant === 'rejected' || variant === 'cancelled'
      ? XCircle
      : Clock;

  return (
    <span className={`inline-flex items-center gap-1 px-2.5 py-0.5 rounded-full text-[11px] font-bold border whitespace-nowrap ${cls}`}>
      <Icon className="w-3 h-3 shrink-0" />
      <span>{status || 'Unpaid'}</span>
    </span>
  );
}

export default function VendorMiddlemanPaymentSection({ purchase }) {
  const purchaseId = purchase?.id || purchase?.rawId;
  const [summary, setSummary] = useState(null);
  const [loading, setLoading] = useState(false);
  const [error, setError] = useState('');
  const [showPayForm, setShowPayForm] = useState(false);
  const [amount, setAmount] = useState('');
  const [paymentMethod, setPaymentMethod] = useState('Bank Transfer');
  const [utrRef, setUtrRef] = useState('');
  const [notes, setNotes] = useState('');
  const [submitting, setSubmitting] = useState(false);
  const [submitError, setSubmitError] = useState('');

  const loadSummary = useCallback(async ({ silent = false } = {}) => {
    if (!purchaseId || purchase?.supplierCategory !== 'Middleman') return;
    if (!silent) setLoading(true);
    setError('');
    try {
      const res = await api.get(
        `/api/v1/vendor/purchases/${encodeURIComponent(purchaseId)}/payments?supplierCategory=Middleman`
      );
      const data = res?.data?.data ?? null;
      setSummary(data);
    } catch (err) {
      if (!silent) {
        setError(err?.response?.data?.message || err?.message || 'Unable to load payment summary.');
      }
    } finally {
      if (!silent) setLoading(false);
    }
  }, [purchaseId, purchase?.supplierCategory]);

  useEffect(() => {
    setSummary(null);
    setShowPayForm(false);
    setSubmitError('');
    loadSummary({ silent: false });
  }, [loadSummary]);

  const attempts = Array.isArray(summary?.attempts) ? summary.attempts : [];
  const hasPendingVerification = attempts.some(
    (a) => resolveStatusVariant(a.verificationStatus) === 'pending_verification'
  );

  useEffect(() => {
    if (!hasPendingVerification || !purchaseId) return undefined;
    const timer = setInterval(() => loadSummary({ silent: true }), 10000);
    return () => clearInterval(timer);
  }, [hasPendingVerification, purchaseId, loadSummary]);

  if (purchase?.supplierCategory !== 'Middleman') return null;

  const orderTotal = Number(summary?.orderTotal ?? purchase?.totalAmount ?? 0);
  const verifiedPaid = Number(summary?.verifiedPaidAmount ?? purchase?.paidAmount ?? 0);
  const pendingVerification = Number(summary?.pendingVerificationAmount ?? 0);
  const remainingBalance = Number(summary?.remainingBalance ?? Math.max(0, orderTotal - verifiedPaid));
  const availableToPay = Number(summary?.availableToPay ?? Math.max(0, orderTotal - verifiedPaid - pendingVerification));
  const isPaidInFull =
    summary &&
    orderTotal > 0 &&
    remainingBalance <= 0 &&
    verifiedPaid >= orderTotal &&
    resolveStatusVariant(summary.paymentStatus) === 'paid';
  const canPayNow = Boolean(summary?.canMakePayment && availableToPay > 0);

  const handleOpenPayForm = () => {
    setAmount(availableToPay > 0 ? String(availableToPay.toFixed(2)) : '');
    setUtrRef('');
    setNotes('');
    setSubmitError('');
    setShowPayForm(true);
  };

  const handleSubmitPayment = async (e) => {
    e.preventDefault();
    if (submitting || !purchaseId) return;
    setSubmitError('');
    const numAmt = Number(amount);
    if (!Number.isFinite(numAmt) || numAmt <= 0) {
      setSubmitError('Enter a valid payment amount greater than ₹0.');
      return;
    }
    if (numAmt > availableToPay) {
      setSubmitError(`Amount cannot exceed available balance of ${formatCurrency(availableToPay)}.`);
      return;
    }
    const cleanUtr = utrRef.trim();
    if (!cleanUtr) {
      setSubmitError('UTR / Transaction reference number is required.');
      return;
    }

    setSubmitting(true);
    try {
      const res = await api.post(
        `/api/v1/vendor/purchases/${encodeURIComponent(purchaseId)}/payments?supplierCategory=Middleman`,
        {
          amount: Number(numAmt.toFixed(2)),
          paymentMethod,
          transactionReference: cleanUtr,
          notes: notes.trim() || null,
        }
      );
      setSummary(res?.data?.data ?? summary);
      setShowPayForm(false);
      setUtrRef('');
      setNotes('');
      toast.success(res?.data?.message || 'Payment submitted for Middleman verification.');
    } catch (err) {
      setSubmitError(err?.response?.data?.message || err?.message || 'Failed to submit payment.');
    } finally {
      setSubmitting(false);
    }
  };

  return (
    <div className="space-y-4">
      {/* Payment Summary Card (matches Customer Portal Pic 2) */}
      <div className="p-4 rounded-xl border border-[#E2E8F0] bg-white space-y-3.5 text-xs">
        <div className="flex flex-wrap items-center justify-between gap-2 pb-2.5 border-b border-[#E2E8F0]">
          <div className="flex flex-wrap items-center gap-2">
            <h4 className="font-bold text-[#0F172A] flex items-center gap-1.5 text-xs sm:text-sm">
              <CreditCard className="w-4 h-4 text-[#0F766E]" />
              <span>Payment Summary</span>
            </h4>
            {summary && <StatusPill status={summary.paymentStatus} />}
            {hasPendingVerification && (
              <span className="inline-flex items-center gap-1 text-[10px] font-semibold text-[#B45309] bg-[#FEF3C7] border border-[#D97706]/25 px-2 py-0.5 rounded-full">
                <Loader2 className="w-2.5 h-2.5 animate-spin" />
                <span>Auto-checking verification</span>
              </span>
            )}
          </div>

          <button
            type="button"
            onClick={() => loadSummary({ silent: false })}
            disabled={loading}
            className="inline-flex items-center gap-1 px-2.5 py-1 rounded-lg border border-[#E2E8F0] bg-[#F8FAFC] text-[#475569] hover:text-[#0F766E] hover:bg-[#CCFBF1]/40 text-[11px] font-semibold transition-colors disabled:opacity-50 cursor-pointer"
          >
            <RefreshCw className={`w-3 h-3 ${loading ? 'animate-spin' : ''}`} />
            <span>Refresh</span>
          </button>
        </div>

        {loading && !summary ? (
          <div className="py-5 flex items-center justify-center gap-2 text-[#64748B]">
            <Loader2 className="w-4 h-4 animate-spin text-[#0F766E]" />
            <span>Loading latest payment summary...</span>
          </div>
        ) : error && !summary ? (
          <div className="p-3 rounded-xl bg-[#FEF3C7]/60 border border-[#D97706]/30 text-[#92400E] flex items-center justify-between gap-2">
            <div className="flex items-start gap-2">
              <AlertCircle className="w-4 h-4 shrink-0 mt-0.5 text-[#B45309]" />
              <span>{error}</span>
            </div>
            <button
              type="button"
              onClick={() => loadSummary({ silent: false })}
              className="px-3 py-1.5 rounded-lg bg-white border border-[#D97706]/30 text-[11px] font-bold hover:bg-amber-50 shrink-0 cursor-pointer"
            >
              Retry
            </button>
          </div>
        ) : (
          <>
            <div className="grid grid-cols-2 sm:grid-cols-5 gap-2.5">
              <div className="p-3 rounded-xl border border-[#E2E8F0] bg-[#F8FAFC]">
                <span className="text-[11px] text-[#64748B] block">Order Total</span>
                <strong className="text-sm font-extrabold text-[#0F172A] tabular-nums">{formatCurrency(orderTotal)}</strong>
              </div>
              <div className="p-3 rounded-xl border border-[#16A34A]/30 bg-[#DCFCE7]/40">
                <span className="text-[11px] text-[#15803D] block">Verified Paid</span>
                <strong className="text-sm font-extrabold text-[#15803D] tabular-nums">{formatCurrency(verifiedPaid)}</strong>
              </div>
              <div className="p-3 rounded-xl border border-[#D97706]/30 bg-[#FEF3C7]/45">
                <span className="text-[11px] text-[#B45309] block">Pending Verification</span>
                <strong className="text-sm font-extrabold text-[#B45309] tabular-nums">{formatCurrency(pendingVerification)}</strong>
              </div>
              <div className="p-3 rounded-xl border border-[#E2E8F0] bg-[#F8FAFC]">
                <span className="text-[11px] text-[#64748B] block">Remaining Balance</span>
                <strong className="text-sm font-extrabold text-[#0F172A] tabular-nums">{formatCurrency(remainingBalance)}</strong>
              </div>
              <div className="p-3 rounded-xl border border-[#14B8A6]/35 bg-[#F0FDFA]">
                <span className="text-[11px] text-[#0F766E] block">Available to Pay</span>
                <strong className="text-sm font-extrabold text-[#0F766E] tabular-nums">{formatCurrency(availableToPay)}</strong>
              </div>
            </div>

            <div className="flex flex-wrap items-center gap-x-4 gap-y-1 text-[11px] text-[#64748B]">
              <span>
                Payment Method: <strong className="text-[#0F172A]">{summary?.paymentMethod || 'Bank Transfer'}</strong>
              </span>
              <span>
                Payment Mode: <strong className="text-[#0F172A]">{summary?.paymentMode || 'Full'}</strong>
              </span>
              <span>
                Seller: <strong className="text-[#0F172A]">{summary?.sellerName || purchase?.supplierName || 'Middleman'} (Middleman)</strong>
              </span>
            </div>

            {isPaidInFull ? (
              <div className="p-3 rounded-xl bg-[#DCFCE7]/40 border border-[#16A34A]/30 text-[#15803D] font-medium flex items-center gap-2">
                <CheckCircle2 className="w-4 h-4 shrink-0" />
                <span>Paid in Full. No remaining balance is due for this order.</span>
              </div>
            ) : canPayNow ? (
              <div className="space-y-3">
                {!showPayForm ? (
                  <button
                    type="button"
                    onClick={handleOpenPayForm}
                    className="inline-flex items-center gap-2 px-4 py-2 rounded-xl bg-[#0F766E] text-white font-bold text-xs hover:bg-[#115E59] transition-colors shadow-xs cursor-pointer"
                  >
                    <Wallet className="w-4 h-4" />
                    <span>Pay Remaining Balance ({formatCurrency(availableToPay)})</span>
                  </button>
                ) : (
                  <form onSubmit={handleSubmitPayment} className="p-3.5 rounded-xl border border-[#14B8A6]/40 bg-[#F0FDFA]/50 space-y-3">
                    <div className="flex flex-wrap items-center justify-between gap-2">
                      <span className="font-bold text-[#0F766E] text-xs">Submit Partial / Remaining Payment</span>
                      <div className="flex items-center gap-1.5">
                        <button
                          type="button"
                          onClick={() => setAmount((availableToPay * 0.5).toFixed(2))}
                          className="px-2 py-0.5 rounded-md bg-white border border-[#14B8A6]/40 text-[#0F766E] text-[10px] font-bold hover:bg-[#CCFBF1]/40 cursor-pointer"
                        >
                          50% ({formatCurrency(availableToPay * 0.5)})
                        </button>
                        <button
                          type="button"
                          onClick={() => setAmount(availableToPay.toFixed(2))}
                          className="px-2 py-0.5 rounded-md bg-white border border-[#14B8A6]/40 text-[#0F766E] text-[10px] font-bold hover:bg-[#CCFBF1]/40 cursor-pointer"
                        >
                          Pay Full ({formatCurrency(availableToPay)})
                        </button>
                      </div>
                    </div>

                    {submitError && (
                      <div className="p-2 rounded-lg bg-rose-50 border border-rose-200 text-rose-700 font-medium text-[11px]">
                        {submitError}
                      </div>
                    )}

                    <div className="grid grid-cols-1 sm:grid-cols-2 lg:grid-cols-4 gap-2.5">
                      <div>
                        <label className="block text-[10px] font-bold text-[#475569] uppercase mb-1">Amount (₹) *</label>
                        <input
                          type="number"
                          step="0.01"
                          min="0.01"
                          max={availableToPay}
                          required
                          value={amount}
                          onChange={(e) => setAmount(e.target.value)}
                          className="w-full px-3 py-1.5 rounded-lg border border-[#CBD5E1] bg-white text-xs font-bold text-[#0F172A]"
                        />
                      </div>
                      <div>
                        <label className="block text-[10px] font-bold text-[#475569] uppercase mb-1">Payment Method *</label>
                        <select
                          value={paymentMethod}
                          onChange={(e) => setPaymentMethod(e.target.value)}
                          className="w-full px-3 py-1.5 rounded-lg border border-[#CBD5E1] bg-white text-xs text-[#0F172A]"
                        >
                          <option value="Bank Transfer">Bank Transfer</option>
                          <option value="UPI">UPI</option>
                          <option value="NEFT / RTGS">NEFT / RTGS</option>
                          <option value="IMPS">IMPS</option>
                          <option value="Cheque">Cheque</option>
                        </select>
                      </div>
                      <div>
                        <label className="block text-[10px] font-bold text-[#475569] uppercase mb-1">UTR / Reference *</label>
                        <input
                          type="text"
                          required
                          value={utrRef}
                          onChange={(e) => setUtrRef(e.target.value)}
                          placeholder="e.g. HDFC1234567890"
                          className="w-full px-3 py-1.5 rounded-lg border border-[#CBD5E1] bg-white text-xs font-mono text-[#0F172A]"
                        />
                      </div>
                      <div>
                        <label className="block text-[10px] font-bold text-[#475569] uppercase mb-1">Notes (Optional)</label>
                        <input
                          type="text"
                          value={notes}
                          onChange={(e) => setNotes(e.target.value)}
                          placeholder="Partial payment remark"
                          className="w-full px-3 py-1.5 rounded-lg border border-[#CBD5E1] bg-white text-xs text-[#0F172A]"
                        />
                      </div>
                    </div>

                    <div className="flex items-center justify-end gap-2">
                      <button
                        type="button"
                        disabled={submitting}
                        onClick={() => {
                          setShowPayForm(false);
                          setSubmitError('');
                        }}
                        className="px-3 py-1.5 rounded-lg border border-[#CBD5E1] bg-white text-[#475569] text-xs font-semibold hover:bg-slate-50 cursor-pointer"
                      >
                        Cancel
                      </button>
                      <button
                        type="submit"
                        disabled={submitting}
                        className="inline-flex items-center gap-1.5 px-4 py-1.5 rounded-lg bg-[#0F766E] text-white text-xs font-bold hover:bg-[#115E59] disabled:opacity-50 cursor-pointer"
                      >
                        {submitting && <Loader2 className="w-3.5 h-3.5 animate-spin" />}
                        <span>{submitting ? 'Submitting...' : 'Submit Payment for Verification'}</span>
                      </button>
                    </div>
                  </form>
                )}
              </div>
            ) : pendingVerification > 0 ? (
              <div className="p-3 rounded-xl bg-[#FEF3C7]/50 border border-[#D97706]/30 text-[#92400E] font-medium flex items-center gap-2">
                <Clock className="w-4 h-4 shrink-0" />
                <span>The remaining balance is currently awaiting Middleman verification.</span>
              </div>
            ) : null}
          </>
        )}
      </div>

      {/* Payment History Table (matches Customer Portal Pic 2) */}
      <div className="rounded-xl border border-[#E2E8F0] bg-white overflow-hidden text-xs">
        <div className="px-4 py-2.5 bg-[#F8FAFC] border-b border-[#E2E8F0] flex items-center justify-between">
          <h4 className="font-bold text-[#0F172A] flex items-center gap-1.5">
            <History className="w-4 h-4 text-[#0F766E]" />
            <span>Payment History</span>
          </h4>
          <span className="px-2 py-0.5 rounded-full bg-[#CCFBF1] text-[#0F766E] text-[10px] font-bold">
            {attempts.length} {attempts.length === 1 ? 'attempt' : 'attempts'}
          </span>
        </div>

        {attempts.length > 0 ? (
          <div className="overflow-x-auto">
            <table className="w-full text-left border-collapse">
              <thead>
                <tr className="bg-[#CCFBF1]/35 border-b border-[#E2E8F0] text-[#0F766E]">
                  <th className="px-3.5 py-2 font-bold whitespace-nowrap">#</th>
                  <th className="px-3.5 py-2 font-bold whitespace-nowrap">Payment Date</th>
                  <th className="px-3.5 py-2 font-bold whitespace-nowrap">Method</th>
                  <th className="px-3.5 py-2 font-bold whitespace-nowrap">UTR / Reference</th>
                  <th className="px-3.5 py-2 font-bold text-right whitespace-nowrap">Amount</th>
                  <th className="px-3.5 py-2 font-bold whitespace-nowrap">Status</th>
                  <th className="px-3.5 py-2 font-bold whitespace-nowrap">Verified Date</th>
                  <th className="px-3.5 py-2 font-bold whitespace-nowrap">Rejection Reason</th>
                </tr>
              </thead>
              <tbody className="divide-y divide-[#E2E8F0]">
                {attempts.map((att, idx) => (
                  <tr key={att.attemptId || idx} className="hover:bg-slate-50/70">
                    <td className="px-3.5 py-2.5 font-bold text-[#0F766E] whitespace-nowrap">
                      {att.attemptNumber ?? idx + 1}
                    </td>
                    <td className="px-3.5 py-2.5 text-[#475569] whitespace-nowrap">
                      {formatIstDateTime(att.submittedAt || att.transactionDate)}
                    </td>
                    <td className="px-3.5 py-2.5 font-semibold text-[#0F172A] whitespace-nowrap">
                      {att.paymentMethod || 'Bank Transfer'}
                    </td>
                    <td className="px-3.5 py-2.5 font-mono text-[#0F172A] whitespace-nowrap">
                      {att.transactionReference || '—'}
                    </td>
                    <td className="px-3.5 py-2.5 text-right font-bold text-[#0F172A] tabular-nums whitespace-nowrap">
                      {formatCurrency(att.amount ?? 0)}
                    </td>
                    <td className="px-3.5 py-2.5 whitespace-nowrap">
                      <StatusPill status={att.verificationStatus} />
                    </td>
                    <td className="px-3.5 py-2.5 text-[#475569] whitespace-nowrap">
                      {att.reviewedAt ? formatIstDateTime(att.reviewedAt) : '—'}
                    </td>
                    <td className="px-3.5 py-2.5 text-rose-600">
                      {att.rejectionReason || '—'}
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        ) : (
          <div className="p-4 text-center text-[#64748B]">
            No payment attempts recorded for this order yet.
          </div>
        )}
      </div>
    </div>
  );
}
