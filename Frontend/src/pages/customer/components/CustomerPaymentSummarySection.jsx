import {
  Wallet,
  RefreshCw,
  Loader2,
  AlertCircle,
  CheckCircle2,
  Clock,
  XCircle,
  ShieldAlert,
  CreditCard,
  History,
} from 'lucide-react';
import { formatCurrency } from '../../../utils/formatCurrency';
import {
  CUSTOMER_PAYMENT_METHODS,
  formatPaymentMethodLabel,
  formatPaymentStatusLabel,
  normalizePaymentMethodKey,
} from '../../../services/customer/customerPaymentService';

const PAYMENT_STATUS_BADGE_MAP = {
  paid: 'bg-[#DCFCE7] text-[#15803D] border-[#16A34A]/30',
  verified: 'bg-[#DCFCE7] text-[#15803D] border-[#16A34A]/30',
  accepted: 'bg-[#DCFCE7] text-[#15803D] border-[#16A34A]/30',
  partial: 'bg-[#FFEDD5] text-[#C2410C] border-[#EA580C]/30',
  pending_verification: 'bg-[#FEF3C7] text-[#B45309] border-[#D97706]/30',
  pending: 'bg-[#FEF9C3] text-[#854D0E] border-[#CA8A04]/30',
  rejected: 'bg-[#FEE2E2] text-[#B91C1C] border-[#DC2626]/30',
  cancelled: 'bg-[#F1F5F9] text-[#475569] border-[#CBD5E1]',
};

const istDateFormatter = new Intl.DateTimeFormat('en-IN', {
  timeZone: 'Asia/Kolkata',
  day: '2-digit',
  month: 'short',
  year: 'numeric',
});

const istDateTimeFormatter = new Intl.DateTimeFormat('en-IN', {
  timeZone: 'Asia/Kolkata',
  day: '2-digit',
  month: 'short',
  year: 'numeric',
  hour: '2-digit',
  minute: '2-digit',
  hour12: true,
});

function parseTimestampAsUtcIfNaive(value) {
  if (!value) return null;
  if (value instanceof Date) return Number.isNaN(value.getTime()) ? null : value;
  const raw = String(value).trim();
  if (!raw) return null;
  // Date-only string YYYY-MM-DD
  if (/^\d{4}-\d{2}-\d{2}$/.test(raw)) {
    const dt = new Date(`${raw}T00:00:00Z`);
    return Number.isNaN(dt.getTime()) ? null : dt;
  }
  // MySQL / ASP.NET naive ISO datetime stored in UTC without trailing Z or offset
  const hasTz = /(?:Z|[+-]\d{2}:?\d{2})$/i.test(raw);
  const normalized = hasTz ? raw : `${raw.replace(' ', 'T')}Z`;
  const dt = new Date(normalized);
  if (Number.isNaN(dt.getTime())) {
    const fallback = new Date(raw);
    return Number.isNaN(fallback.getTime()) ? null : fallback;
  }
  return dt;
}

export function formatIstDateTime(value) {
  if (!value) return '—';
  const raw = String(value).trim();
  const dt = parseTimestampAsUtcIfNaive(value);
  if (!dt) return raw || '—';
  if (/^\d{4}-\d{2}-\d{2}$/.test(raw) || /T00:00:00(?:\.0+)?Z?$/i.test(raw)) {
    return istDateFormatter.format(dt);
  }
  return `${istDateTimeFormatter.format(dt)} IST`;
}

function resolveStatusVariant(rawStatus = '') {
  const s = String(rawStatus || '')
    .trim()
    .toLowerCase()
    .replace(/[_-]+/g, ' ');
  if (s.includes('cancel')) return 'cancelled';
  if (s.includes('reject') || s.includes('fail')) return 'rejected';
  if (s.includes('pending verification') || s.includes('awaiting')) return 'pending_verification';
  if (s.includes('partial')) return 'partial';
  if (s === 'paid' || s === 'paid in full' || s === 'verified' || s === 'accepted' || s === 'completed') {
    return 'paid';
  }
  return 'pending';
}

function StatusPill({ status }) {
  const variant = resolveStatusVariant(status);
  const label = formatPaymentStatusLabel(status) || 'Unpaid';
  const badgeClass = PAYMENT_STATUS_BADGE_MAP[variant] || PAYMENT_STATUS_BADGE_MAP.pending;
  const Icon =
    variant === 'paid'
      ? CheckCircle2
      : variant === 'rejected' || variant === 'cancelled'
        ? XCircle
        : Clock;

  return (
    <span
      className={`inline-flex items-center gap-1 px-2.5 py-0.5 rounded-full text-[11px] font-bold border whitespace-nowrap ${badgeClass}`}
    >
      <Icon className="w-3 h-3 shrink-0" />
      <span>{label}</span>
    </span>
  );
}

function dedupeAttempts(attempts = []) {
  const seen = new Set();
  const out = [];
  (Array.isArray(attempts) ? attempts : []).forEach((att, idx) => {
    if (!att || typeof att !== 'object') return;
    const key =
      att.attemptId != null
        ? `id:${att.attemptId}`
        : `ref:${att.transactionReference || ''}|amt:${att.amount ?? ''}|sub:${att.submittedAt || ''}|num:${att.attemptNumber ?? idx}`;
    if (seen.has(key)) return;
    seen.add(key);
    out.push({ ...att, _key: key });
  });
  return out;
}

export function CustomerPaymentSummarySection({
  order,
  summary,
  loading = false,
  error = null,
  isPolling = false,
  onRefresh,
  onPayRemaining,
}) {
  const isCancelledOrder = ['Cancelled', 'Rejected'].includes(order?.orderStatus);
  const effectiveMethodKey = normalizePaymentMethodKey(
    summary?.paymentMethod || order?.paymentMethod || ''
  );
  const isCod = effectiveMethodKey === CUSTOMER_PAYMENT_METHODS.COD;

  const availableToPay =
    summary && Number.isFinite(Number(summary.availableToPay))
      ? Math.max(0, Number(summary.availableToPay))
      : 0;
  const remainingBalance =
    summary && Number.isFinite(Number(summary.remainingBalance))
      ? Math.max(0, Number(summary.remainingBalance))
      : 0;
  const pendingAmount =
    summary && Number.isFinite(Number(summary.pendingVerificationAmount))
      ? Math.max(0, Number(summary.pendingVerificationAmount))
      : 0;
  const verifiedAmount =
    summary && Number.isFinite(Number(summary.verifiedPaidAmount))
      ? Math.max(0, Number(summary.verifiedPaidAmount))
      : 0;
  const orderTotal =
    summary && Number.isFinite(Number(summary.orderTotal))
      ? Math.max(0, Number(summary.orderTotal))
      : Number(order?.totalAmount) || 0;

  const showPayButton = Boolean(
    !loading &&
      !error &&
      summary &&
      !isCancelledOrder &&
      !isCod &&
      summary.canMakePayment === true &&
      availableToPay > 0
  );

  const attempts = dedupeAttempts(summary?.attempts);
  const hasRejectedAttempt = attempts.some(
    (att) => resolveStatusVariant(att.verificationStatus) === 'rejected'
  );
  const isPaidInFull =
    summary &&
    orderTotal > 0 &&
    remainingBalance <= 0 &&
    verifiedAmount >= orderTotal &&
    resolveStatusVariant(summary.paymentStatus) === 'paid';

  const restrictionText = (() => {
    if (isPaidInFull) return 'Paid in Full. No remaining balance is due for this order.';
    if (summary?.paymentRestrictionReason) return summary.paymentRestrictionReason;
    if (isCancelledOrder) return 'Payment is disabled for cancelled or rejected orders.';
    if (isCod) return 'Cash on Delivery orders do not accept online remaining payments.';
    if (summary && !summary.canMakePayment && pendingAmount > 0 && availableToPay <= 0) {
      return 'The remaining balance is currently awaiting seller verification.';
    }
    return '';
  })();

  return (
    <div className="space-y-4">
      {/* Dynamic Payment Summary */}
      <div className="p-4 rounded-xl border border-[#E2E8F0] bg-white space-y-3.5 text-xs">
        <div className="flex flex-wrap items-center justify-between gap-2 pb-2.5 border-b border-[#E2E8F0]">
          <div className="flex flex-wrap items-center gap-2">
            <h4 className="font-bold text-[#0F172A] flex items-center gap-1.5 text-xs sm:text-sm">
              <CreditCard className="w-4 h-4 text-[#0F766E]" />
              <span>Payment Summary</span>
            </h4>
            {summary && <StatusPill status={summary.paymentStatus} />}
            {isPolling && (
              <span className="inline-flex items-center gap-1 text-[10px] font-semibold text-[#B45309] bg-[#FEF3C7] border border-[#D97706]/25 px-2 py-0.5 rounded-full">
                <Loader2 className="w-2.5 h-2.5 animate-spin" />
                <span>Auto-checking verification</span>
              </span>
            )}
          </div>

          {onRefresh && (
            <button
              type="button"
              onClick={onRefresh}
              disabled={loading}
              className="inline-flex items-center gap-1 px-2.5 py-1 rounded-lg border border-[#E2E8F0] bg-[#F8FAFC] text-[#475569] hover:text-[#0F766E] hover:bg-[#CCFBF1]/40 text-[11px] font-semibold transition-colors disabled:opacity-50 cursor-pointer"
            >
              <RefreshCw className={`w-3 h-3 ${loading ? 'animate-spin' : ''}`} />
              <span>Refresh</span>
            </button>
          )}
        </div>

        {loading && !summary ? (
          <div className="py-5 flex items-center justify-center gap-2 text-[#64748B]">
            <Loader2 className="w-4 h-4 animate-spin text-[#0F766E]" />
            <span>Loading latest payment summary...</span>
          </div>
        ) : error && !summary ? (
          <div className="p-3 rounded-xl bg-[#FEF3C7]/60 border border-[#D97706]/30 text-[#92400E] flex flex-col sm:flex-row sm:items-center justify-between gap-2">
            <div className="flex items-start gap-2">
              <AlertCircle className="w-4 h-4 shrink-0 mt-0.5 text-[#B45309]" />
              <div>
                <p className="font-bold">Payment summary unavailable</p>
                <p className="text-[11px] mt-0.5">{error.message}</p>
              </div>
            </div>
            {onRefresh && (
              <button
                type="button"
                onClick={onRefresh}
                className="px-3 py-1.5 rounded-lg bg-white border border-[#D97706]/30 text-[11px] font-bold hover:bg-amber-50 shrink-0 cursor-pointer"
              >
                Retry
              </button>
            )}
          </div>
        ) : summary ? (
          <>
            {error && (
              <div className="p-2.5 rounded-lg bg-[#FEF3C7]/60 border border-[#D97706]/25 text-[11px] text-[#92400E] flex items-center gap-1.5">
                <AlertCircle className="w-3.5 h-3.5 shrink-0" />
                <span>Could not refresh payment data: {error.message}</span>
              </div>
            )}

            <div className="grid grid-cols-2 sm:grid-cols-3 lg:grid-cols-5 gap-2.5">
              <div className="p-2.5 rounded-xl bg-[#F8FAFC] border border-[#E2E8F0]">
                <span className="text-[10.5px] font-medium text-[#64748B] block">Order Total</span>
                <span className="text-sm font-extrabold text-[#0F172A] tabular-nums mt-0.5 block">
                  {formatCurrency(orderTotal)}
                </span>
              </div>
              <div className="p-2.5 rounded-xl bg-[#F0FDF4] border border-[#BBF7D0]">
                <span className="text-[10.5px] font-medium text-[#166534] block">
                  Verified Paid
                </span>
                <span className="text-sm font-extrabold text-[#15803D] tabular-nums mt-0.5 block">
                  {formatCurrency(verifiedAmount)}
                </span>
              </div>
              <div className="p-2.5 rounded-xl bg-[#FFFBEB] border border-[#FDE68A]">
                <span className="text-[10.5px] font-medium text-[#92400E] block">
                  Pending Verification
                </span>
                <span className="text-sm font-extrabold text-[#B45309] tabular-nums mt-0.5 block">
                  {formatCurrency(pendingAmount)}
                </span>
              </div>
              <div className="p-2.5 rounded-xl bg-[#F8FAFC] border border-[#CBD5E1]">
                <span className="text-[10.5px] font-medium text-[#475569] block">
                  Remaining Balance
                </span>
                <span className="text-sm font-extrabold text-[#0F172A] tabular-nums mt-0.5 block">
                  {formatCurrency(remainingBalance)}
                </span>
              </div>
              <div className="p-2.5 rounded-xl bg-[#F0FDFA] border border-[#14B8A6]/40 col-span-2 sm:col-span-1">
                <span className="text-[10.5px] font-semibold text-[#0F766E] block">
                  Available to Pay
                </span>
                <span className="text-sm font-extrabold text-[#0F766E] tabular-nums mt-0.5 block">
                  {formatCurrency(availableToPay)}
                </span>
              </div>
            </div>

            <div className="flex flex-wrap items-center justify-between gap-3 pt-1">
              <div className="flex flex-wrap items-center gap-x-4 gap-y-1 text-[11px] text-[#475569]">
                <span>
                  Payment Method:{' '}
                  <strong className="text-[#0F172A]">
                    {summary.paymentMethod ? formatPaymentMethodLabel(summary.paymentMethod) : 'Not selected yet'}
                  </strong>
                </span>
                <span>
                  Payment Mode:{' '}
                  <strong className="text-[#0F172A]">{summary.paymentMode || 'Full'}</strong>
                </span>
                {summary.sellerType && (
                  <span>
                    Seller:{' '}
                    <strong className="text-[#0F172A]">
                      {summary.sellerName || order?.sellerName || 'Verified Seller'} ({summary.sellerType})
                    </strong>
                  </span>
                )}
              </div>

              {showPayButton && (
                <button
                  type="button"
                  onClick={() => onPayRemaining?.()}
                  className="h-9.5 inline-flex items-center justify-center gap-2 px-4 rounded-xl bg-[#10746F] text-white text-xs font-bold hover:bg-[#0D605C] active:scale-[0.99] transition-all cursor-pointer shadow-xs whitespace-nowrap"
                >
                  <Wallet className="w-4 h-4 shrink-0" />
                  <span>Pay Remaining {formatCurrency(availableToPay)}</span>
                </button>
              )}
            </div>

            {pendingAmount > 0 && remainingBalance !== availableToPay && (
              <div className="p-2.5 rounded-lg bg-[#FFFBEB] border border-[#FDE68A] text-[11px] text-[#92400E] flex items-start gap-2">
                <Clock className="w-3.5 h-3.5 shrink-0 mt-0.5 text-[#B45309]" />
                <span>
                  <strong>{formatCurrency(pendingAmount)}</strong> is already awaiting seller verification and is deducted from your Remaining Balance to determine what is Available to Pay (<strong>{formatCurrency(availableToPay)}</strong>).
                </span>
              </div>
            )}

            {!showPayButton && restrictionText && (
              <div
                className={`p-2.5 rounded-lg border text-[11px] flex items-start gap-2 ${
                  isPaidInFull
                    ? 'bg-[#F0FDF4] border-[#BBF7D0] text-[#166534]'
                    : 'bg-[#F8FAFC] border-[#E2E8F0] text-[#475569]'
                }`}
              >
                {isPaidInFull ? (
                  <CheckCircle2 className="w-3.5 h-3.5 shrink-0 mt-0.5 text-[#15803D]" />
                ) : (
                  <ShieldAlert className="w-3.5 h-3.5 shrink-0 mt-0.5 text-[#64748B]" />
                )}
                <span>{restrictionText}</span>
              </div>
            )}

            {showPayButton && hasRejectedAttempt && (
              <div className="p-2.5 rounded-lg bg-[#FEF2F2] border border-[#FECACA] text-[11px] text-[#991B1B] flex items-start gap-2">
                <XCircle className="w-3.5 h-3.5 shrink-0 mt-0.5 text-[#DC2626]" />
                <span>
                  One or more previous payment references were rejected by the seller. Click{' '}
                  <strong>Pay Remaining {formatCurrency(availableToPay)}</strong> to resubmit with a valid UTR.
                </span>
              </div>
            )}
          </>
        ) : null}
      </div>

      {/* Dynamic Payment History Table */}
      <div className="rounded-xl border border-[#E2E8F0] bg-white overflow-hidden text-xs">
        <div className="px-4 py-2.5 bg-[#F8FAFC] border-b border-[#E2E8F0] flex items-center justify-between gap-2">
          <h4 className="font-bold text-[#0F172A] flex items-center gap-1.5">
            <History className="w-4 h-4 text-[#0F766E]" />
            <span>Payment History</span>
          </h4>
          {attempts.length > 0 && (
            <span className="px-2 py-0.5 rounded-full bg-[#CCFBF1] text-[#0F766E] text-[10.5px] font-bold tabular-nums">
              {attempts.length} {attempts.length === 1 ? 'attempt' : 'attempts'}
            </span>
          )}
        </div>

        {loading && !summary ? (
          <div className="px-4 py-5 text-center text-[#64748B] flex items-center justify-center gap-2">
            <Loader2 className="w-3.5 h-3.5 animate-spin text-[#0F766E]" />
            <span>Loading payment history...</span>
          </div>
        ) : error && !summary ? (
          <div className="px-4 py-4 text-center text-[#64748B]">
            Payment history could not be loaded from the server right now.
          </div>
        ) : attempts.length === 0 ? (
          <div className="px-4 py-4 text-center text-[#64748B]">
            {isCod
              ? 'Cash on Delivery order — online UTR payment attempts are not required.'
              : 'No payment attempts recorded for this order yet.'}
          </div>
        ) : (
          <div className="overflow-x-auto">
            <table className="w-full text-left border-collapse min-w-[760px]">
              <thead>
                <tr className="bg-[#CCFBF1]/45 border-b border-[#E2E8F0] text-[#0F766E] text-[11px]">
                  <th className="px-3 py-2 font-bold whitespace-nowrap">#</th>
                  <th className="px-3 py-2 font-bold whitespace-nowrap">Payment Date</th>
                  <th className="px-3 py-2 font-bold whitespace-nowrap">Method</th>
                  <th className="px-3 py-2 font-bold whitespace-nowrap">UTR / Reference</th>
                  <th className="px-3 py-2 font-bold text-right whitespace-nowrap">Amount</th>
                  <th className="px-3 py-2 font-bold text-center whitespace-nowrap">Status</th>
                  <th className="px-3 py-2 font-bold whitespace-nowrap">Verified Date</th>
                  <th className="px-3 py-2 font-bold">Rejection Reason</th>
                </tr>
              </thead>
              <tbody className="divide-y divide-[#E2E8F0]">
                {attempts.map((att, idx) => {
                  const attCod =
                    normalizePaymentMethodKey(att.paymentMethod) === CUSTOMER_PAYMENT_METHODS.COD;
                  const variant = resolveStatusVariant(att.verificationStatus);
                  return (
                    <tr key={att._key} className="hover:bg-[#F8FAFC] transition-colors">
                      <td className="px-3 py-2.5 font-bold text-[#0F766E] tabular-nums whitespace-nowrap">
                        {att.attemptNumber || idx + 1}
                      </td>
                      <td className="px-3 py-2.5 text-[#0F172A] whitespace-nowrap">
                        {formatIstDateTime(att.transactionDate || att.submittedAt)}
                      </td>
                      <td className="px-3 py-2.5 font-semibold text-[#0F172A] whitespace-nowrap">
                        {att.paymentMethod ? formatPaymentMethodLabel(att.paymentMethod) : '—'}
                      </td>
                      <td className="px-3 py-2.5 font-mono text-[#334155] whitespace-nowrap">
                        {attCod ? 'Not Required' : att.transactionReference || '—'}
                      </td>
                      <td className="px-3 py-2.5 text-right font-bold text-[#0F172A] tabular-nums whitespace-nowrap">
                        {formatCurrency(att.amount)}
                      </td>
                      <td className="px-3 py-2.5 text-center whitespace-nowrap">
                        <StatusPill status={att.verificationStatus} />
                      </td>
                      <td className="px-3 py-2.5 text-[#475569] whitespace-nowrap">
                        {att.verifiedAt
                          ? formatIstDateTime(att.verifiedAt)
                          : variant === 'rejected' && att.rejectedAt
                            ? formatIstDateTime(att.rejectedAt)
                            : '—'}
                      </td>
                      <td className="px-3 py-2.5 text-[11px] max-w-[200px]">
                        {att.rejectionReason ? (
                          <span className="text-[#B91C1C] font-medium">{att.rejectionReason}</span>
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
        )}
      </div>
    </div>
  );
}

export default CustomerPaymentSummarySection;
