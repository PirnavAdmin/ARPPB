import { useState, useEffect, useRef } from 'react';
import {
  X,
  Wallet,
  Smartphone,
  Landmark,
  Copy,
  Check,
  AlertCircle,
  Loader2,
  Info,
  ExternalLink,
  ShieldCheck,
} from 'lucide-react';
import { formatCurrency } from '../../../utils/formatCurrency';
import {
  CUSTOMER_PAYMENT_METHODS,
  buildOrderPaymentLookupKey,
  fetchCustomerOrderPaymentDetails,
  generateClientRequestId,
  isHttpOrDataImageUrl,
  isUpiUri,
  validateUtrForMethod,
} from '../../../services/customer/customerPaymentService';

function roundMoney(val) {
  const n = Number(val);
  if (!Number.isFinite(n)) return 0;
  return Math.round((n + Number.EPSILON) * 100) / 100;
}

function buildAmountAwareUpiLink(baseUri, amount) {
  const clean = String(baseUri || '').trim();
  if (!isUpiUri(clean)) return '';
  if (!Number.isFinite(amount) || amount <= 0) return clean;
  if (/[?&]am=/i.test(clean)) return clean;
  const sep = clean.includes('?') ? '&' : '?';
  return `${clean}${sep}am=${encodeURIComponent(amount.toFixed(2))}`;
}

export function PayRemainingAmountModal({
  isOpen,
  order,
  summary,
  onClose,
  onSubmitPayment,
  onSubmitted,
  onRefreshSummary,
}) {
  const [details, setDetails] = useState(null);
  const [detailsLoading, setDetailsLoading] = useState(false);
  const [detailsError, setDetailsError] = useState('');
  const [qrImageError, setQrImageError] = useState(false);

  const [paymentType, setPaymentType] = useState('full'); // 'full' | 'partial'
  const [customAmount, setCustomAmount] = useState('');
  const [selectedMethod, setSelectedMethod] = useState('');
  const [utr, setUtr] = useState('');
  const [copiedKey, setCopiedKey] = useState('');

  const [submitError, setSubmitError] = useState('');
  const [uncertainNotice, setUncertainNotice] = useState('');
  const [isSubmitting, setIsSubmitting] = useState(false);
  const [touchedAmount, setTouchedAmount] = useState(false);
  const [touchedUtr, setTouchedUtr] = useState(false);

  const submittingRef = useRef(false);
  const idempotencyRef = useRef({ fingerprint: '', key: '' });
  const methodInitializedRef = useRef(false);

  const lookupKey = buildOrderPaymentLookupKey(order);

  // Authoritative balances: prefer fresh payment-details when available, otherwise summary
  const orderTotal = roundMoney(details?.orderTotal ?? summary?.orderTotal ?? order?.totalAmount ?? 0);
  const verifiedPaidAmount = roundMoney(details?.verifiedPaidAmount ?? summary?.verifiedPaidAmount ?? 0);
  const pendingVerificationAmount = roundMoney(
    details?.pendingVerificationAmount ?? summary?.pendingVerificationAmount ?? 0
  );
  const remainingBalance = roundMoney(details?.remainingBalance ?? summary?.remainingBalance ?? 0);
  const availableToPay = Math.max(
    0,
    roundMoney(details?.availableToPay ?? details?.amountPayable ?? summary?.availableToPay ?? 0)
  );

  const hasUpi = Boolean(
    details && (details.upiId || details.upiQrData || details.upiQrImageBase64)
  );
  const hasBank = Boolean(
    details?.bankDetails?.fullAccountNumber && details?.bankDetails?.ifscCode
  );
  const noMethodAvailable = !detailsLoading && !detailsError && !hasUpi && !hasBank;

  // Reset modal state & fetch seller payment details whenever opened
  useEffect(() => {
    if (!isOpen || !lookupKey) return undefined;

    let cancelled = false;
    setDetails(null);
    setDetailsError('');
    setQrImageError(false);
    setPaymentType('full');
    setCustomAmount('');
    setSelectedMethod('');
    setUtr('');
    setCopiedKey('');
    setSubmitError('');
    setUncertainNotice('');
    setTouchedAmount(false);
    setTouchedUtr(false);
    submittingRef.current = false;
    idempotencyRef.current = { fingerprint: '', key: '' };
    methodInitializedRef.current = false;

    setDetailsLoading(true);
    fetchCustomerOrderPaymentDetails(lookupKey)
      .then((res) => {
        if (cancelled) return;
        setDetails(res);
        if (!res) {
          setDetailsError(
            'Seller UPI and bank transfer details are currently unavailable for this order.'
          );
          return;
        }
        if (!methodInitializedRef.current) {
          const canUseUpi = Boolean(res.upiId || res.upiQrData || res.upiQrImageBase64);
          const canUseBank = Boolean(
            res.bankDetails?.fullAccountNumber && res.bankDetails?.ifscCode
          );
          if (canUseUpi) {
            setSelectedMethod(CUSTOMER_PAYMENT_METHODS.UPI);
          } else if (canUseBank) {
            setSelectedMethod(CUSTOMER_PAYMENT_METHODS.BANK_TRANSFER);
          }
          methodInitializedRef.current = true;
        }
      })
      .catch((err) => {
        if (cancelled) return;
        setDetailsError(
          err?.message || 'Unable to load seller payment details. Please try again.'
        );
      })
      .finally(() => {
        if (!cancelled) setDetailsLoading(false);
      });

    return () => {
      cancelled = true;
    };
  }, [isOpen, lookupKey]);

  // Close ONLY this nested modal on Escape
  useEffect(() => {
    if (!isOpen) return undefined;
    const handleKey = (e) => {
      if (e.key === 'Escape' && !submittingRef.current) {
        e.stopPropagation();
        onClose?.();
      }
    };
    window.addEventListener('keydown', handleKey, true);
    return () => window.removeEventListener('keydown', handleKey, true);
  }, [isOpen, onClose]);

  if (!isOpen || !order) return null;

  const displayOrderId = details?.displayOrderId || order.displayOrderId || summary?.orderCode || lookupKey;
  const sellerName = details?.sellerName || summary?.sellerName || order.sellerName || 'Verified Seller';
  const sellerType = details?.sellerType || summary?.sellerType || order.sellerType || 'Vendor';

  // Amount validation
  const partialTrimmed = String(customAmount || '').trim();
  const parsedPartial = partialTrimmed === '' ? NaN : Number(partialTrimmed);
  let amountError = '';
  let resolvedAmount = availableToPay;

  if (paymentType === 'partial') {
    if (!partialTrimmed) {
      amountError = 'Enter a partial payment amount.';
    } else if (!/^\d+(?:\.\d{1,2})?$/.test(partialTrimmed)) {
      amountError = 'Enter a valid amount with at most 2 decimal places.';
    } else if (!Number.isFinite(parsedPartial) || parsedPartial <= 0) {
      amountError = 'Amount must be greater than zero.';
    } else if (roundMoney(parsedPartial) > availableToPay) {
      amountError = `Amount cannot exceed Available to Pay (${formatCurrency(availableToPay)}).`;
    } else {
      resolvedAmount = roundMoney(parsedPartial);
    }
  } else if (availableToPay <= 0) {
    amountError = 'No amount is currently available to pay for this order.';
  }

  const utrValidation = selectedMethod
    ? validateUtrForMethod(utr, selectedMethod)
    : { isValid: false, error: 'Select an available payment method.' };

  const detailsCanPay = details?.canMakePayment !== false;
  const canSubmit = Boolean(
    !detailsLoading &&
      !detailsError &&
      !noMethodAvailable &&
      detailsCanPay &&
      availableToPay > 0 &&
      selectedMethod &&
      !amountError &&
      utrValidation.isValid &&
      !isSubmitting
  );

  const handleCopy = async (key, text) => {
    if (!text) return;
    try {
      await navigator.clipboard.writeText(String(text));
      setCopiedKey(key);
      setTimeout(() => setCopiedKey((prev) => (prev === key ? '' : prev)), 1800);
    } catch {
      // Ignore clipboard failures in restricted environments
    }
  };

  const handleSubmit = async (e) => {
    e.preventDefault();
    setTouchedAmount(true);
    setTouchedUtr(true);
    setSubmitError('');
    setUncertainNotice('');

    if (submittingRef.current || !canSubmit) return;

    const cleanUtr = String(utr || '').trim();
    const fingerprint = `${lookupKey}|${selectedMethod}|${resolvedAmount.toFixed(2)}|${cleanUtr}`;
    if (idempotencyRef.current.fingerprint !== fingerprint || !idempotencyRef.current.key) {
      idempotencyRef.current = {
        fingerprint,
        key: generateClientRequestId(),
      };
    }

    submittingRef.current = true;
    setIsSubmitting(true);
    try {
      const result = await onSubmitPayment(lookupKey, {
        paymentMethod: selectedMethod,
        amount: resolvedAmount,
        transactionReference: cleanUtr,
        transactionDate: new Date().toISOString(),
        clientRequestId: idempotencyRef.current.key,
      });

      if (result?.success) {
        await onSubmitted?.(result);
        onClose?.();
      } else if (result?.uncertain) {
        setUncertainNotice(
          `${result.message || 'Unable to confirm whether this payment reference was saved.'} We refreshed the payment summary below — check Payment History before trying again.`
        );
        await onRefreshSummary?.();
      } else {
        setSubmitError(result?.message || 'Failed to submit payment reference.');
        if (result?.status === 409) {
          await onRefreshSummary?.();
        }
      }
    } catch (err) {
      setSubmitError(err?.message || 'Unable to submit payment reference.');
    } finally {
      submittingRef.current = false;
      setIsSubmitting(false);
    }
  };

  const upiImgSrc = isHttpOrDataImageUrl(details?.upiQrImageBase64)
    ? details.upiQrImageBase64
    : isHttpOrDataImageUrl(details?.upiQrData)
      ? details.upiQrData
      : '';
  const upiImgAvailable = Boolean(upiImgSrc && !qrImageError);
  const upiIntentLink =
    details?.upiQrData && isUpiUri(details.upiQrData)
      ? buildAmountAwareUpiLink(details.upiQrData, amountError ? 0 : resolvedAmount)
      : '';

  return (
    <div
      role="dialog"
      aria-modal="true"
      aria-labelledby="pay-remaining-modal-title"
      className="fixed inset-0 z-[60] flex items-center justify-center p-2 sm:p-4 bg-[#0F172A]/60 backdrop-blur-xs overflow-y-auto"
    >
      <form
        onSubmit={handleSubmit}
        className="relative w-full max-w-2xl bg-white rounded-xl border border-[#E2E8F0] shadow-2xl my-4 overflow-hidden flex flex-col max-h-[90vh]"
      >
        {/* Header */}
        <div className="flex items-start justify-between gap-4 px-5 py-3.5 bg-[#CCFBF1]/45 border-b border-[#E2E8F0] shrink-0">
          <div className="flex items-center gap-2.5 min-w-0">
            <div className="w-9 h-9 rounded-xl bg-[#10746F] text-white flex items-center justify-center shrink-0">
              <Wallet className="w-4.5 h-4.5" />
            </div>
            <div className="min-w-0">
              <h2 id="pay-remaining-modal-title" className="text-base font-bold text-[#0F766E]">
                Pay Remaining Amount
              </h2>
              <p className="text-[11px] text-[#64748B] truncate">
                Order {displayOrderId} • {sellerName} ({sellerType})
              </p>
            </div>
          </div>
          <button
            type="button"
            onClick={onClose}
            disabled={isSubmitting}
            aria-label="Close payment modal"
            className="p-1.5 rounded-lg text-[#64748B] hover:text-[#0F766E] hover:bg-[#CCFBF1] transition-colors disabled:opacity-50 cursor-pointer"
          >
            <X className="w-4 h-4" />
          </button>
        </div>

        {/* Body */}
        <div className="p-5 overflow-y-auto flex-1 space-y-4 text-xs text-[#0F172A]">
          {/* Order & Balance Context */}
          <div className="p-3.5 rounded-xl bg-[#F8FAFC] border border-[#E2E8F0] space-y-2.5">
            <div className="flex flex-wrap items-center justify-between gap-2">
              <div className="min-w-0">
                <p className="font-bold text-[#0F172A] truncate">{order.product || 'Order Items'}</p>
                <p className="text-[11px] text-[#64748B] mt-0.5">
                  Seller: <strong className="text-[#0F172A]">{sellerName}</strong>{' '}
                  <span className="ml-1 px-1.5 py-0.5 rounded-full text-[10px] font-bold bg-[#CCFBF1] text-[#0F766E]">
                    {sellerType}
                  </span>
                </p>
              </div>
              <span className="font-mono text-[11px] font-bold text-[#0F766E] bg-white px-2.5 py-1 rounded-lg border border-[#E2E8F0]">
                {displayOrderId}
              </span>
            </div>

            <div className="grid grid-cols-2 sm:grid-cols-5 gap-2 pt-2 border-t border-[#E2E8F0] text-[11px]">
              <div>
                <span className="text-[#64748B] block">Order Total</span>
                <strong className="tabular-nums text-[#0F172A]">{formatCurrency(orderTotal)}</strong>
              </div>
              <div>
                <span className="text-[#64748B] block">Already Paid</span>
                <strong className="tabular-nums text-[#15803D]">
                  {formatCurrency(verifiedPaidAmount)}
                </strong>
              </div>
              <div>
                <span className="text-[#64748B] block">Pending Verify</span>
                <strong className="tabular-nums text-[#B45309]">
                  {formatCurrency(pendingVerificationAmount)}
                </strong>
              </div>
              <div>
                <span className="text-[#64748B] block">Remaining</span>
                <strong className="tabular-nums text-[#0F172A]">
                  {formatCurrency(remainingBalance)}
                </strong>
              </div>
              <div>
                <span className="text-[#0F766E] font-semibold block">Available</span>
                <strong className="tabular-nums text-[#0F766E]">
                  {formatCurrency(availableToPay)}
                </strong>
              </div>
            </div>
          </div>

          {/* Payment Type Selection */}
          <div className="space-y-2">
            <p className="font-bold text-[#0F172A]">Payment Type</p>
            <div className="grid grid-cols-1 sm:grid-cols-2 gap-2.5">
              <button
                type="button"
                onClick={() => {
                  setPaymentType('full');
                  setSubmitError('');
                }}
                className={`p-3 rounded-xl border text-left transition-colors cursor-pointer ${
                  paymentType === 'full'
                    ? 'border-[#10746F] bg-[#F0FDFA] ring-1 ring-[#10746F]'
                    : 'border-[#E2E8F0] bg-white hover:bg-[#F8FAFC]'
                }`}
              >
                <div className="font-bold text-[#0F172A]">Full Remaining Amount</div>
                <div className="text-[11px] text-[#0F766E] font-extrabold tabular-nums mt-0.5">
                  {formatCurrency(availableToPay)}
                </div>
              </button>

              <button
                type="button"
                onClick={() => {
                  setPaymentType('partial');
                  setSubmitError('');
                }}
                className={`p-3 rounded-xl border text-left transition-colors cursor-pointer ${
                  paymentType === 'partial'
                    ? 'border-[#10746F] bg-[#F0FDFA] ring-1 ring-[#10746F]'
                    : 'border-[#E2E8F0] bg-white hover:bg-[#F8FAFC]'
                }`}
              >
                <div className="font-bold text-[#0F172A]">Partial Payment</div>
                <div className="text-[11px] text-[#64748B] mt-0.5">
                  Pay a custom amount up to {formatCurrency(availableToPay)}
                </div>
              </button>
            </div>

            <div>
              <label
                htmlFor="remaining-pay-amount"
                className="block text-[11px] font-bold text-[#0F172A] mb-1"
              >
                Amount to Pay (₹) <span className="text-[#DC2626]">*</span>
              </label>
              <input
                id="remaining-pay-amount"
                type={paymentType === 'full' ? 'text' : 'number'}
                step="0.01"
                min="0.01"
                max={availableToPay}
                inputMode="decimal"
                readOnly={paymentType === 'full'}
                value={paymentType === 'full' ? availableToPay.toFixed(2) : customAmount}
                onChange={(e) => {
                  setCustomAmount(e.target.value);
                  setTouchedAmount(true);
                  setSubmitError('');
                }}
                placeholder={`Up to ${availableToPay.toFixed(2)}`}
                className={`w-full px-3 py-2 text-sm font-bold tabular-nums border rounded-lg focus:outline-none ${
                  paymentType === 'full'
                    ? 'bg-[#F1F5F9] border-[#CBD5E1] text-[#0F766E] cursor-not-allowed'
                    : 'bg-white border-[#CBD5E1] text-[#0F172A] focus:ring-2 focus:ring-[#10746F]/25 focus:border-[#10746F]'
                }`}
              />
              {(touchedAmount || paymentType === 'partial') && amountError && (
                <p className="mt-1 text-[11px] text-[#DC2626] font-medium flex items-center gap-1">
                  <AlertCircle className="w-3.5 h-3.5 shrink-0" />
                  <span>{amountError}</span>
                </p>
              )}
            </div>
          </div>

          {/* Seller Payment Method Selection */}
          <div className="space-y-2.5">
            <p className="font-bold text-[#0F172A]">Payment Method</p>

            {detailsLoading ? (
              <div className="p-4 rounded-xl border border-[#E2E8F0] bg-[#F8FAFC] flex items-center justify-center gap-2 text-[#64748B]">
                <Loader2 className="w-4 h-4 animate-spin text-[#0F766E]" />
                <span>Loading seller payment instructions...</span>
              </div>
            ) : detailsError ? (
              <div className="p-3.5 rounded-xl border border-[#FDE68A] bg-[#FFFBEB] text-[#92400E] flex items-start gap-2">
                <AlertCircle className="w-4 h-4 shrink-0 mt-0.5 text-[#B45309]" />
                <span>{detailsError}</span>
              </div>
            ) : !detailsCanPay ? (
              <div className="p-3.5 rounded-xl border border-[#FECACA] bg-[#FEF2F2] text-[#991B1B] flex items-start gap-2">
                <AlertCircle className="w-4 h-4 shrink-0 mt-0.5" />
                <span>
                  {details?.paymentRestrictionReason ||
                    'This order is no longer eligible for additional payment.'}
                </span>
              </div>
            ) : (
              <>
                <div className="grid grid-cols-1 sm:grid-cols-2 gap-2.5">
                  <button
                    type="button"
                    disabled={!hasUpi}
                    onClick={() => {
                      if (!hasUpi) return;
                      setSelectedMethod(CUSTOMER_PAYMENT_METHODS.UPI);
                      setSubmitError('');
                    }}
                    className={`p-3 rounded-xl border flex items-start gap-2.5 text-left transition-colors ${
                      !hasUpi
                        ? 'border-[#E2E8F0] bg-[#F8FAFC] text-[#94A3B8] cursor-not-allowed opacity-75'
                        : selectedMethod === CUSTOMER_PAYMENT_METHODS.UPI
                          ? 'border-[#10746F] bg-[#F0FDFA] ring-1 ring-[#10746F] cursor-pointer'
                          : 'border-[#E2E8F0] bg-white hover:bg-[#F8FAFC] cursor-pointer'
                    }`}
                  >
                    <Smartphone className="w-4 h-4 shrink-0 mt-0.5" />
                    <div className="min-w-0">
                      <div className="font-bold">UPI Payment</div>
                      <div className="text-[10.5px] mt-0.5">
                        {hasUpi ? 'Pay via UPI ID / app & submit UTR' : 'Unavailable — no UPI details configured'}
                      </div>
                    </div>
                  </button>

                  <button
                    type="button"
                    disabled={!hasBank}
                    onClick={() => {
                      if (!hasBank) return;
                      setSelectedMethod(CUSTOMER_PAYMENT_METHODS.BANK_TRANSFER);
                      setSubmitError('');
                    }}
                    className={`p-3 rounded-xl border flex items-start gap-2.5 text-left transition-colors ${
                      !hasBank
                        ? 'border-[#E2E8F0] bg-[#F8FAFC] text-[#94A3B8] cursor-not-allowed opacity-75'
                        : selectedMethod === CUSTOMER_PAYMENT_METHODS.BANK_TRANSFER
                          ? 'border-[#10746F] bg-[#F0FDFA] ring-1 ring-[#10746F] cursor-pointer'
                          : 'border-[#E2E8F0] bg-white hover:bg-[#F8FAFC] cursor-pointer'
                    }`}
                  >
                    <Landmark className="w-4 h-4 shrink-0 mt-0.5" />
                    <div className="min-w-0">
                      <div className="font-bold">Bank Transfer</div>
                      <div className="text-[10.5px] mt-0.5">
                        {hasBank ? 'NEFT / RTGS / IMPS & submit reference' : 'Unavailable — no bank details configured'}
                      </div>
                    </div>
                  </button>
                </div>

                {noMethodAvailable && (
                  <div className="p-3 rounded-xl bg-[#FFFBEB] border border-[#FDE68A] text-[11px] text-[#92400E] flex items-start gap-2">
                    <Info className="w-4 h-4 shrink-0 mt-0.5 text-[#B45309]" />
                    <span>
                      Neither UPI nor Bank Transfer details are currently available for {sellerName} ({sellerType}). Please contact the seller before making an online payment.
                    </span>
                  </div>
                )}

                {/* UPI Instructions */}
                {selectedMethod === CUSTOMER_PAYMENT_METHODS.UPI && hasUpi && (
                  <div className="p-3.5 rounded-xl bg-[#F8FAFC] border border-[#E2E8F0] space-y-3">
                    <div className="flex flex-col sm:flex-row sm:items-center justify-between gap-3">
                      <div className="space-y-1.5 min-w-0">
                        <span className="text-[10.5px] font-bold uppercase tracking-wider text-[#0F766E] block">
                          {sellerType} UPI Payment Details
                        </span>
                        {details.upiId && (
                          <div className="flex flex-wrap items-center gap-2">
                            <span className="font-mono text-xs font-bold text-[#0F172A] bg-white px-2.5 py-1 rounded-lg border border-[#E2E8F0] break-all">
                              {details.upiId}
                            </span>
                            <button
                              type="button"
                              onClick={() => handleCopy('upi-id', details.upiId)}
                              className="inline-flex items-center gap-1 px-2 py-1 rounded-lg text-[11px] font-semibold bg-[#CCFBF1] text-[#0F766E] hover:bg-[#0F766E] hover:text-white transition-colors cursor-pointer"
                            >
                              {copiedKey === 'upi-id' ? (
                                <>
                                  <Check className="w-3 h-3" /> Copied
                                </>
                              ) : (
                                <>
                                  <Copy className="w-3 h-3" /> Copy UPI ID
                                </>
                              )}
                            </button>
                          </div>
                        )}
                        <p className="text-[11px] text-[#64748B]">
                          Pay{' '}
                          <strong className="text-[#0F766E] tabular-nums">
                            {formatCurrency(amountError ? 0 : resolvedAmount)}
                          </strong>{' '}
                          via your UPI app, then enter the UTR below.
                        </p>
                        {upiIntentLink && (
                          <a
                            href={upiIntentLink}
                            className="inline-flex items-center gap-1 text-[11px] font-bold text-[#0F766E] hover:underline"
                          >
                            <ExternalLink className="w-3.5 h-3.5" />
                            <span>Open UPI App with Amount</span>
                          </a>
                        )}
                      </div>

                      {upiImgAvailable && (
                        <div className="w-24 h-24 rounded-lg border border-[#E2E8F0] bg-white p-1 shrink-0">
                          <img
                            src={upiImgSrc}
                            alt={`${sellerName} UPI QR`}
                            loading="lazy"
                            decoding="async"
                            onError={() => setQrImageError(true)}
                            className="w-full h-full object-contain"
                          />
                        </div>
                      )}
                    </div>
                  </div>
                )}

                {/* Bank Transfer Instructions */}
                {selectedMethod === CUSTOMER_PAYMENT_METHODS.BANK_TRANSFER && hasBank && (
                  <div className="p-3.5 rounded-xl bg-[#F8FAFC] border border-[#E2E8F0] space-y-2.5">
                    <div className="flex flex-wrap items-center justify-between gap-2">
                      <span className="text-[10.5px] font-bold uppercase tracking-wider text-[#0F766E]">
                        {sellerType} Bank Transfer Details — {sellerName}
                      </span>
                      <span className="text-xs font-extrabold text-[#0F766E] tabular-nums">
                        Pay: {formatCurrency(amountError ? 0 : resolvedAmount)}
                      </span>
                    </div>

                    <div className="grid grid-cols-1 sm:grid-cols-2 gap-2.5 text-[11px] bg-white p-3 rounded-lg border border-[#E2E8F0]">
                      <div>
                        <span className="text-[#64748B] block">Account Holder Name</span>
                        <strong className="text-[#0F172A]">
                          {details.bankDetails.accountHolderName || sellerName}
                        </strong>
                      </div>
                      <div>
                        <span className="text-[#64748B] block">Bank Name</span>
                        <strong className="text-[#0F172A]">
                          {details.bankDetails.bankName || '—'}
                        </strong>
                      </div>
                      <div>
                        <span className="text-[#64748B] block">Branch Name</span>
                        <strong className="text-[#0F172A]">
                          {details.bankDetails.branchName || '—'}
                        </strong>
                      </div>
                      <div>
                        <span className="text-[#64748B] block">IFSC Code</span>
                        <div className="flex flex-wrap items-center gap-2 mt-0.5">
                          <strong className="font-mono text-[#0F766E]">
                            {details.bankDetails.ifscCode}
                          </strong>
                          <button
                            type="button"
                            onClick={() => handleCopy('ifsc', details.bankDetails.ifscCode)}
                            className="inline-flex items-center gap-1 px-2 py-0.5 rounded-md text-[10px] font-semibold bg-[#CCFBF1] text-[#0F766E] hover:bg-[#0F766E] hover:text-white transition-colors cursor-pointer"
                          >
                            {copiedKey === 'ifsc' ? (
                              <>
                                <Check className="w-3 h-3" /> Copied
                              </>
                            ) : (
                              <>
                                <Copy className="w-3 h-3" /> Copy IFSC
                              </>
                            )}
                          </button>
                        </div>
                      </div>
                      <div className="sm:col-span-2 pt-1.5 border-t border-[#E2E8F0]">
                        <span className="text-[#64748B] block">Account Number</span>
                        <div className="flex flex-wrap items-center justify-between gap-2 mt-1">
                          <strong className="font-mono text-xs sm:text-sm font-bold text-[#0F172A] bg-[#F8FAFC] px-2.5 py-1 rounded-lg border border-[#E2E8F0] tracking-wide">
                            {details.bankDetails.fullAccountNumber}
                          </strong>
                          <button
                            type="button"
                            onClick={() => handleCopy('acc', details.bankDetails.fullAccountNumber)}
                            className="inline-flex items-center gap-1 px-2.5 py-1 rounded-lg text-[11px] font-semibold bg-[#CCFBF1] text-[#0F766E] hover:bg-[#0F766E] hover:text-white transition-colors cursor-pointer"
                          >
                            {copiedKey === 'acc' ? (
                              <>
                                <Check className="w-3 h-3" /> Copied
                              </>
                            ) : (
                              <>
                                <Copy className="w-3 h-3" /> Copy Account Number
                              </>
                            )}
                          </button>
                        </div>
                      </div>
                    </div>
                  </div>
                )}

                {/* UTR / Transaction Reference Entry */}
                {selectedMethod && !noMethodAvailable && (
                  <div className="space-y-1">
                    <label
                      htmlFor="remaining-pay-utr"
                      className="block text-[11px] font-bold text-[#0F172A]"
                    >
                      {selectedMethod === CUSTOMER_PAYMENT_METHODS.UPI
                        ? 'UPI UTR / Transaction Reference'
                        : 'Bank Transfer UTR / Reference Number'}{' '}
                      <span className="text-[#DC2626]">*</span>
                    </label>
                    <input
                      id="remaining-pay-utr"
                      type="text"
                      value={utr}
                      onChange={(e) => {
                        setUtr(e.target.value);
                        setTouchedUtr(true);
                        setSubmitError('');
                      }}
                      placeholder={
                        selectedMethod === CUSTOMER_PAYMENT_METHODS.UPI
                          ? 'e.g. 432198765432'
                          : 'e.g. HDFCR520261201123456'
                      }
                      maxLength={40}
                      className="w-full px-3 py-2 text-xs bg-white border border-[#CBD5E1] rounded-lg text-[#0F172A] font-mono placeholder:text-[#94A3B8] focus:outline-none focus:ring-2 focus:ring-[#10746F]/25 focus:border-[#10746F]"
                    />
                    {touchedUtr && !utrValidation.isValid && (
                      <p className="text-[11px] text-[#DC2626] font-medium flex items-center gap-1">
                        <AlertCircle className="w-3.5 h-3.5 shrink-0" />
                        <span>{utrValidation.error}</span>
                      </p>
                    )}
                    <p className="text-[10.5px] text-[#64748B] flex items-start gap-1.5 pt-0.5">
                      <ShieldCheck className="w-3.5 h-3.5 text-[#0F766E] shrink-0 mt-0.5" />
                      <span>
                        Submitting a UTR records it as <strong>Pending Verification</strong>. Your balance updates only after the seller verifies the transfer.
                      </span>
                    </p>
                  </div>
                )}
              </>
            )}
          </div>

          {uncertainNotice && (
            <div className="p-3 rounded-xl bg-[#FFFBEB] border border-[#D97706]/35 text-[11px] text-[#92400E] flex items-start gap-2">
              <AlertCircle className="w-4 h-4 shrink-0 mt-0.5 text-[#B45309]" />
              <span>{uncertainNotice}</span>
            </div>
          )}

          {submitError && (
            <div className="p-3 rounded-xl bg-[#FEF2F2] border border-[#FECACA] text-[11px] text-[#B91C1C] flex items-start gap-2">
              <AlertCircle className="w-4 h-4 shrink-0 mt-0.5" />
              <span>{submitError}</span>
            </div>
          )}
        </div>

        {/* Footer */}
        <div className="px-5 py-3 bg-[#F8FAFC] border-t border-[#E2E8F0] flex flex-wrap items-center justify-end gap-2.5 shrink-0">
          <button
            type="button"
            onClick={onClose}
            disabled={isSubmitting}
            className="h-9 px-4 text-xs font-semibold rounded-xl border border-[#CBD5E1] bg-white text-[#334155] hover:bg-[#F1F5F9] disabled:opacity-50 cursor-pointer"
          >
            Cancel
          </button>
          <button
            type="submit"
            disabled={!canSubmit}
            className="h-9 inline-flex items-center justify-center gap-2 px-4 text-xs font-bold rounded-xl bg-[#10746F] text-white hover:bg-[#0D605C] disabled:opacity-50 disabled:cursor-not-allowed transition-colors cursor-pointer"
          >
            {isSubmitting ? (
              <>
                <Loader2 className="w-3.5 h-3.5 animate-spin" />
                <span>Submitting...</span>
              </>
            ) : (
              <span>Submit Payment Reference</span>
            )}
          </button>
        </div>
      </form>
    </div>
  );
}

export default PayRemainingAmountModal;
