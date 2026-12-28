import { useState } from 'react';
import {
  Smartphone,
  Landmark,
  Banknote,
  Store,
  Copy,
  Check,
  AlertCircle,
  Loader2,
  ShieldCheck,
  Info,
} from 'lucide-react';
import { formatCurrency } from '../../../utils/formatCurrency';
import {
  CUSTOMER_PAYMENT_METHODS,
  PAYMENT_METHOD_LABELS,
  hasVendorUpiDetails,
  hasVendorBankDetails,
  isHttpOrDataImageUrl,
  isUpiUri,
} from '../../../services/customer/customerPaymentService';

const PAYMENT_OPTIONS = [
  {
    id: CUSTOMER_PAYMENT_METHODS.UPI,
    label: 'UPI',
    icon: Smartphone,
    hint: 'Direct UPI + UTR',
  },
  {
    id: CUSTOMER_PAYMENT_METHODS.BANK_TRANSFER,
    label: 'Bank Transfer',
    icon: Landmark,
    hint: 'NEFT / IMPS + UTR',
  },
  {
    id: CUSTOMER_PAYMENT_METHODS.COD,
    label: 'Cash on Delivery',
    icon: Banknote,
    hint: 'Pay on delivery',
  },
];

export function VendorPaymentSelector({
  vendorGroups = [],
  paymentOptionsByVendor = {},
  paymentOptionsByFarmer = {},
  paymentOptionsByMiddleman = {},
  isMixedCart = false,
  paymentOptionsLoading = false,
  paymentOptionsNotice = '',
  selections = {},
  errors = {},
  onChangeSelection,
}) {
  const [copiedKey, setCopiedKey] = useState('');

  const handleCopy = async (key, value) => {
    if (!value) return;
    try {
      await navigator.clipboard.writeText(String(value));
      setCopiedKey(key);
      setTimeout(() => setCopiedKey((prev) => (prev === key ? '' : prev)), 1800);
    } catch {
      // Clipboard API unavailable
    }
  };

  const safeOptionsByVendor =
    paymentOptionsByVendor && typeof paymentOptionsByVendor === 'object'
      ? paymentOptionsByVendor
      : {};
  const safeOptionsByFarmer =
    paymentOptionsByFarmer && typeof paymentOptionsByFarmer === 'object'
      ? paymentOptionsByFarmer
      : {};
  const safeOptionsByMiddleman =
    paymentOptionsByMiddleman && typeof paymentOptionsByMiddleman === 'object'
      ? paymentOptionsByMiddleman
      : {};

  const getSellerOption = (group) => {
    if (group.sellerType === 'Farmer') {
      return group.sellerId != null ? safeOptionsByFarmer[String(group.sellerId)] || null : null;
    }
    if (group.sellerType === 'Middleman') {
      const mid = group.middlemanId ?? group.sellerId;
      return mid != null ? safeOptionsByMiddleman[String(mid)] || null : null;
    }
    return group.vendorId != null ? safeOptionsByVendor[String(group.vendorId)] || null : null;
  };

  const anyVendorOnlineAvailable = vendorGroups.some((group) => {
    const opt = getSellerOption(group);
    return hasVendorUpiDetails(opt) || hasVendorBankDetails(opt);
  });

  const hasFarmerOnly = vendorGroups.length > 0 && vendorGroups.every((g) => g.sellerType === 'Farmer');
  const hasMiddlemanOnly = vendorGroups.length > 0 && vendorGroups.every((g) => g.sellerType === 'Middleman');
  const hasVendorOnly = vendorGroups.length > 0 && vendorGroups.every((g) => g.sellerType === 'Vendor');
  const unavailableActorLabel = hasFarmerOnly
    ? 'Farmer'
    : hasMiddlemanOnly
      ? 'Middleman'
      : hasVendorOnly
        ? 'Vendor'
        : 'Seller';

  const bannerNotice = isMixedCart
    ? 'Mixed cart across multiple seller types supports Cash on Delivery (COD) only.'
    : paymentOptionsNotice ||
      (!paymentOptionsLoading && vendorGroups.length > 0 && !anyVendorOnlineAvailable
        ? `${unavailableActorLabel} UPI and bank transfer details are currently unavailable. You can continue with Cash on Delivery.`
        : '');

  const combinedTotal = vendorGroups.reduce((sum, g) => sum + (Number(g.subtotal) || 0), 0);

  return (
    <div className="space-y-3">
      <div className="flex flex-wrap items-center justify-between gap-2">
        <div>
          <h3 className="text-xs font-bold uppercase tracking-wider text-[#0F172A]">
            Per-Vendor Payment Selection
          </h3>
          <p className="text-[11px] text-[#64748B]">
            Each vendor receives a separate order and independent payment tracking.
          </p>
        </div>

        {paymentOptionsLoading && (
          <span className="inline-flex items-center gap-1.5 text-[11px] font-semibold text-[#0F766E]">
            <Loader2 className="w-3.5 h-3.5 animate-spin" />
            Loading vendor payment details...
          </span>
        )}
      </div>

      {bannerNotice && !paymentOptionsLoading && (
        <div className="p-2.5 rounded-xl bg-amber-50 border border-amber-200 text-[11px] text-amber-900 flex items-start gap-2">
          <Info className="w-4 h-4 text-amber-600 shrink-0 mt-0.5" />
          <span>{bannerNotice}</span>
        </div>
      )}

      {vendorGroups.map((group) => {
        const sel = selections[group.groupKey] || {
          paymentMethod: CUSTOMER_PAYMENT_METHODS.COD,
          transactionReference: '',
        };
        const groupErr = errors[group.groupKey] || {};
        const vendorOption = isMixedCart ? null : getSellerOption(group);
        const upiAvailable = !isMixedCart && hasVendorUpiDetails(vendorOption);
        const bankAvailable = !isMixedCart && hasVendorBankDetails(vendorOption);

        const effectiveMethod =
          sel.paymentMethod === CUSTOMER_PAYMENT_METHODS.UPI && upiAvailable
            ? CUSTOMER_PAYMENT_METHODS.UPI
            : sel.paymentMethod === CUSTOMER_PAYMENT_METHODS.BANK_TRANSFER && bankAvailable
            ? CUSTOMER_PAYMENT_METHODS.BANK_TRANSFER
            : CUSTOMER_PAYMENT_METHODS.COD;

        return (
          <div
            key={group.groupKey}
            className="rounded-xl border border-[#E2E8F0] bg-white overflow-hidden shadow-2xs"
          >
            {/* Vendor Header */}
            <div className="px-3.5 py-2.5 bg-[#F8FAFC] border-b border-[#E2E8F0] flex flex-wrap items-center justify-between gap-2">
              <div className="flex items-center gap-2 min-w-0">
                <Store className="w-4 h-4 text-[#0F766E] shrink-0" />
                <span className="font-bold text-xs text-[#0F172A] truncate">
                  {group.sellerName}
                </span>
                <span className="px-2 py-0.5 rounded-full text-[10px] font-bold bg-[#CCFBF1] text-[#0F766E]">
                  {group.sellerType}
                </span>
                <span className="text-[11px] text-[#64748B]">
                  ({group.items.length} {group.items.length === 1 ? 'item' : 'items'})
                </span>
              </div>
              <span className="font-extrabold text-xs sm:text-sm text-[#0F766E]">
                {group.sellerType === 'Farmer'
                  ? 'Farmer Total'
                  : group.sellerType === 'Middleman'
                    ? 'Middleman Total'
                    : 'Vendor Total'}
                : {formatCurrency(group.subtotal)}
              </span>
            </div>

            <div className="p-3.5 space-y-3">
              {/* Vendor Items Compact Summary */}
              <div className="flex flex-wrap gap-1.5">
                {group.items.map(({ cartKey, productId, quantity, product, lineTotal }) => (
                  <span
                    key={cartKey || productId}
                    className="inline-flex items-center gap-1.5 px-2.5 py-1 rounded-lg bg-[#F8FAFC] border border-[#E2E8F0] text-[11px] text-[#0F172A]"
                  >
                    <span className="font-semibold">{product.name}</span>
                    <span className="text-[#64748B]">
                      {quantity} {product.unit}
                    </span>
                    <strong className="text-[#0F766E]">{formatCurrency(lineTotal)}</strong>
                  </span>
                ))}
              </div>

              {/* Full / Partial Payment Mode (Online methods only) */}
              {effectiveMethod !== CUSTOMER_PAYMENT_METHODS.COD && (() => {
                const mode = sel.paymentMode === 'Partial' ? 'Partial' : 'Full';
                const totalAmt = Number(group.subtotal) || 0;
                const rawPaid = mode === 'Partial' ? Number(sel.paymentAmount) : totalAmt;
                const validPaid = Number.isFinite(rawPaid) ? Math.max(0, Math.min(totalAmt, rawPaid)) : 0;
                const remainingAmt = Math.max(0, totalAmt - validPaid);
                return (
                  <div className="p-3 rounded-xl bg-[#F8FAFC] border border-[#E2E8F0] space-y-2.5">
                    <div className="flex flex-wrap items-center gap-4">
                      <label className="inline-flex items-center gap-2 text-xs font-semibold text-[#0F172A] cursor-pointer">
                        <input
                          type="radio"
                          name={`paymentMode-${group.groupKey}`}
                          checked={mode === 'Full'}
                          onChange={() =>
                            onChangeSelection?.(group.groupKey, {
                              paymentMode: 'Full',
                              paymentAmount: totalAmt,
                            })
                          }
                          className="accent-[#0F766E]"
                        />
                        Full Payment ({formatCurrency(totalAmt)})
                      </label>
                      <label className="inline-flex items-center gap-2 text-xs font-semibold text-[#0F172A] cursor-pointer">
                        <input
                          type="radio"
                          name={`paymentMode-${group.groupKey}`}
                          checked={mode === 'Partial'}
                          onChange={() =>
                            onChangeSelection?.(group.groupKey, {
                              paymentMode: 'Partial',
                              paymentAmount: sel.paymentAmount ?? '',
                            })
                          }
                          className="accent-[#0F766E]"
                        />
                        Partial Payment
                      </label>
                    </div>
                    {mode === 'Partial' && (
                      <div>
                        <label className="block text-[11px] font-semibold text-[#475569] mb-1">
                          Enter Amount to Pay (₹)
                        </label>
                        <input
                          type="number"
                          min="0.01"
                          max={totalAmt}
                          step="0.01"
                          value={sel.paymentAmount ?? ''}
                          onChange={(e) =>
                            onChangeSelection?.(group.groupKey, {
                              paymentMode: 'Partial',
                              paymentAmount: e.target.value,
                            })
                          }
                          placeholder={`Enter amount up to ${totalAmt.toFixed(2)}`}
                          className="w-full sm:w-56 px-3 py-1.5 text-xs rounded-lg border border-[#CBD5E1] bg-white focus:outline-none focus:ring-2 focus:ring-[#0F766E]"
                        />
                      </div>
                    )}
                    <div className="grid grid-cols-3 gap-2 pt-1 border-t border-[#E2E8F0] text-[11px]">
                      <div>
                        <span className="block text-[#64748B]">Total Amount</span>
                        <strong className="text-[#0F172A]">{formatCurrency(totalAmt)}</strong>
                      </div>
                      <div>
                        <span className="block text-[#64748B]">Amount to Pay</span>
                        <strong className="text-[#0F766E]">{formatCurrency(validPaid)}</strong>
                      </div>
                      <div>
                        <span className="block text-[#64748B]">Remaining Balance</span>
                        <strong className="text-[#B45309]">{formatCurrency(remainingAmt)}</strong>
                      </div>
                    </div>
                  </div>
                );
              })()}

              {/* Independent Payment Method Selector */}
              <div>
                <span className="block text-[11px] font-semibold text-[#64748B] mb-1.5">
                  Select Payment Method for {group.sellerName}
                </span>
                <div className="grid grid-cols-1 sm:grid-cols-3 gap-2">
                  {PAYMENT_OPTIONS.map((opt) => {
                    const Icon = opt.icon;
                    const isDisabled =
                      (opt.id === CUSTOMER_PAYMENT_METHODS.UPI && !upiAvailable) ||
                      (opt.id === CUSTOMER_PAYMENT_METHODS.BANK_TRANSFER && !bankAvailable);
                    const active = effectiveMethod === opt.id;
                    return (
                      <button
                        key={opt.id}
                        type="button"
                        disabled={isDisabled}
                        aria-disabled={isDisabled}
                        onClick={() => {
                          if (isDisabled) return;
                          onChangeSelection?.(group.groupKey, {
                            paymentMethod: opt.id,
                            ...(opt.id === CUSTOMER_PAYMENT_METHODS.COD
                              ? { transactionReference: '', paymentMode: 'Full', paymentAmount: group.subtotal }
                              : {}),
                          });
                        }}
                        className={`p-2.5 rounded-xl border text-left transition-all flex items-center gap-2.5 ${
                          isDisabled
                            ? 'bg-[#F1F5F9] border-[#E2E8F0] text-[#94A3B8] opacity-60 cursor-not-allowed'
                            : active
                            ? 'bg-[#CCFBF1]/45 border-[#0F766E] ring-1 ring-[#0F766E] text-[#0F766E] cursor-pointer'
                            : 'bg-[#F8FAFC] border-[#E2E8F0] text-[#0F172A] hover:border-[#14B8A6] cursor-pointer'
                        }`}
                      >
                        <div
                          className={`w-8 h-8 rounded-lg flex items-center justify-center shrink-0 ${
                            isDisabled
                              ? 'bg-white border border-[#E2E8F0] text-[#94A3B8]'
                              : active
                              ? 'bg-[#0F766E] text-white'
                              : 'bg-white border border-[#E2E8F0] text-[#0F766E]'
                          }`}
                        >
                          <Icon className="w-4 h-4" />
                        </div>
                        <div className="min-w-0">
                          <span className="block text-xs font-bold leading-tight">{opt.label}</span>
                          <span className="block text-[10px] text-[#64748B] truncate">
                            {isDisabled ? 'Unavailable' : opt.hint}
                          </span>
                        </div>
                      </button>
                    );
                  })}
                </div>
                {!paymentOptionsLoading && !upiAvailable && !bankAvailable && anyVendorOnlineAvailable && (
                  <p className="mt-1.5 text-[11px] text-amber-800 flex items-center gap-1.5">
                    <Info className="w-3.5 h-3.5 text-amber-600 shrink-0" />
                    <span>
                      {group.sellerType === 'Farmer' ? 'Farmer' : 'Vendor'} UPI and bank transfer details are currently unavailable. You can continue with Cash on Delivery.
                    </span>
                  </p>
                )}
                {groupErr.paymentMethod && (
                  <p className="mt-1 text-[11px] text-[#DC2626] font-medium flex items-center gap-1">
                    <AlertCircle className="w-3.5 h-3.5 shrink-0" />
                    {groupErr.paymentMethod}
                  </p>
                )}
              </div>

              {/* Method-Specific Details & Reference Input */}
              {effectiveMethod === CUSTOMER_PAYMENT_METHODS.UPI && upiAvailable && (
                <div className="p-3 rounded-xl bg-[#F8FAFC] border border-[#E2E8F0] space-y-3">
                  {vendorOption?.upiId || vendorOption?.upiQrData ? (
                    <div className="flex flex-col sm:flex-row sm:items-center justify-between gap-3">
                      <div className="space-y-1">
                        <span className="text-[11px] font-bold uppercase tracking-wider text-[#0F766E] block">
                          Vendor UPI Payment Details
                        </span>
                        {vendorOption.upiId && (
                          <div className="flex items-center gap-2">
                            <span className="font-mono text-xs font-bold text-[#0F172A] bg-white px-2.5 py-1 rounded-lg border border-[#E2E8F0]">
                              {vendorOption.upiId}
                            </span>
                            <button
                              type="button"
                              onClick={() => handleCopy(`${group.groupKey}-upi`, vendorOption.upiId)}
                              className="inline-flex items-center gap-1 px-2 py-1 rounded-lg text-[11px] font-semibold bg-[#CCFBF1] text-[#0F766E] hover:bg-[#0F766E] hover:text-white transition-colors cursor-pointer"
                            >
                              {copiedKey === `${group.groupKey}-upi` ? (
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
                          Pay <strong>{formatCurrency(group.subtotal)}</strong> using your UPI app and enter the 12-digit UTR below.
                        </p>
                        {!isHttpOrDataImageUrl(vendorOption.upiQrImageBase64) &&
                          isUpiUri(vendorOption.upiQrData) && (
                            <a
                              href={vendorOption.upiQrData}
                              className="inline-flex items-center gap-1 text-[11px] font-bold text-[#0F766E] hover:underline"
                            >
                              Open UPI App
                            </a>
                          )}
                      </div>

                      {(isHttpOrDataImageUrl(vendorOption.upiQrImageBase64) ||
                        isHttpOrDataImageUrl(vendorOption.upiQrData)) && (
                        <div className="w-24 h-24 rounded-lg border border-[#E2E8F0] bg-white p-1 shrink-0">
                          <img
                            src={
                              isHttpOrDataImageUrl(vendorOption.upiQrImageBase64)
                                ? vendorOption.upiQrImageBase64
                                : vendorOption.upiQrData
                            }
                            alt={`${group.sellerName} UPI QR`}
                            loading="lazy"
                            decoding="async"
                            className="w-full h-full object-contain"
                          />
                        </div>
                      )}
                    </div>
                  ) : (
                    <div className="text-[11px] text-[#64748B] flex items-start gap-2">
                      <Info className="w-4 h-4 text-[#0F766E] shrink-0 mt-0.5" />
                      <span>
                        Vendor UPI ID / QR code is not available from the server yet. If you have already paid this vendor via UPI, enter the UTR below (status remains <strong>Pending Verification</strong> until verified by the vendor).
                      </span>
                    </div>
                  )}

                  <div>
                    <label
                      htmlFor={`utr-${group.groupKey}`}
                      className="block text-[11px] font-bold text-[#0F172A] mb-1"
                    >
                      UTR / UPI Transaction Reference <span className="text-[#DC2626]">*</span>
                    </label>
                    <input
                      id={`utr-${group.groupKey}`}
                      type="text"
                      value={sel.transactionReference || ''}
                      onChange={(e) =>
                        onChangeSelection?.(group.groupKey, { transactionReference: e.target.value })
                      }
                      placeholder="e.g. 432198765432"
                      maxLength={40}
                      className="w-full px-3 py-2 text-xs bg-white border border-[#E2E8F0] rounded-lg text-[#0F172A] font-mono placeholder:text-[#94A3B8] focus:outline-none focus:ring-2 focus:ring-[#0F766E]/30 focus:border-[#0F766E]"
                    />
                    {groupErr.transactionReference && (
                      <p className="mt-1 text-[11px] text-[#DC2626] font-medium flex items-center gap-1">
                        <AlertCircle className="w-3.5 h-3.5 shrink-0" />
                        {groupErr.transactionReference}
                      </p>
                    )}
                  </div>
                </div>
              )}

              {effectiveMethod === CUSTOMER_PAYMENT_METHODS.BANK_TRANSFER && bankAvailable && (
                <div className="p-3 rounded-xl bg-[#F8FAFC] border border-[#E2E8F0] space-y-3">
                  {vendorOption?.bankDetails ? (
                    <div className="space-y-2.5">
                      <div className="flex flex-wrap items-center justify-between gap-2">
                        <span className="text-[11px] font-bold uppercase tracking-wider text-[#0F766E]">
                          Vendor Bank Transfer Details — {group.sellerName}
                        </span>
                        <span className="text-xs font-extrabold text-[#0F766E]">
                          Payable: {formatCurrency(group.subtotal)}
                        </span>
                      </div>

                      <div className="grid grid-cols-1 sm:grid-cols-2 gap-2.5 text-[11px] bg-white p-3 rounded-lg border border-[#E2E8F0]">
                        <div>
                          <span className="text-[#64748B] block">Account Holder Name</span>
                          <strong className="text-[#0F172A]">
                            {vendorOption.bankDetails.accountHolderName || group.sellerName}
                          </strong>
                        </div>
                        <div>
                          <span className="text-[#64748B] block">Bank Name</span>
                          <strong className="text-[#0F172A]">
                            {vendorOption.bankDetails.bankName || '—'}
                          </strong>
                        </div>
                        <div>
                          <span className="text-[#64748B] block">Branch Name</span>
                          <strong className="text-[#0F172A]">
                            {vendorOption.bankDetails.branchName || '—'}
                          </strong>
                        </div>
                        <div>
                          <span className="text-[#64748B] block">IFSC Code</span>
                          <div className="flex flex-wrap items-center gap-2 mt-0.5">
                            <strong className="font-mono text-[#0F766E]">
                              {vendorOption.bankDetails.ifscCode}
                            </strong>
                            {vendorOption.bankDetails.ifscCode && (
                              <button
                                type="button"
                                onClick={() =>
                                  handleCopy(`${group.groupKey}-ifsc`, vendorOption.bankDetails.ifscCode)
                                }
                                className="inline-flex items-center gap-1 px-2 py-0.5 rounded-md text-[10px] font-semibold bg-[#CCFBF1] text-[#0F766E] hover:bg-[#0F766E] hover:text-white transition-colors cursor-pointer"
                              >
                                {copiedKey === `${group.groupKey}-ifsc` ? (
                                  <>
                                    <Check className="w-3 h-3" /> Copied
                                  </>
                                ) : (
                                  <>
                                    <Copy className="w-3 h-3" /> Copy IFSC
                                  </>
                                )}
                              </button>
                            )}
                          </div>
                        </div>
                        <div className="sm:col-span-2 pt-1 border-t border-[#E2E8F0]">
                          <span className="text-[#64748B] block">Full Account Number</span>
                          <div className="flex flex-wrap items-center justify-between gap-2 mt-1">
                            <strong className="font-mono text-xs sm:text-sm font-bold text-[#0F172A] bg-[#F8FAFC] px-2.5 py-1 rounded-lg border border-[#E2E8F0] tracking-wide">
                              {vendorOption.bankDetails.fullAccountNumber ||
                                vendorOption.bankDetails.accountNumber}
                            </strong>
                            <button
                              type="button"
                              onClick={() =>
                                handleCopy(
                                  `${group.groupKey}-acc`,
                                  vendorOption.bankDetails.fullAccountNumber ||
                                    vendorOption.bankDetails.accountNumber
                                )
                              }
                              className="inline-flex items-center gap-1 px-2.5 py-1 rounded-lg text-[11px] font-semibold bg-[#CCFBF1] text-[#0F766E] hover:bg-[#0F766E] hover:text-white transition-colors cursor-pointer"
                            >
                              {copiedKey === `${group.groupKey}-acc` ? (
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

                      <div className="p-2.5 rounded-lg bg-[#CCFBF1]/35 border border-[#14B8A6]/30 text-[11px] text-[#0F172A] flex items-start gap-2">
                        <Info className="w-4 h-4 text-[#0F766E] shrink-0 mt-0.5" />
                        <span>
                          Transfer the exact amount to the vendor&apos;s bank account. After completing the transfer, submit your UTR/reference number.
                        </span>
                      </div>
                    </div>
                  ) : null}

                  <div>
                    <label
                      htmlFor={`bank-utr-${group.groupKey}`}
                      className="block text-[11px] font-bold text-[#0F172A] mb-1"
                    >
                      Bank Transfer UTR / Reference Number <span className="text-[#DC2626]">*</span>
                    </label>
                    <input
                      id={`bank-utr-${group.groupKey}`}
                      type="text"
                      value={sel.transactionReference || ''}
                      onChange={(e) =>
                        onChangeSelection?.(group.groupKey, { transactionReference: e.target.value })
                      }
                      placeholder="e.g. HDFCR520261201123456"
                      maxLength={40}
                      className="w-full px-3 py-2 text-xs bg-white border border-[#E2E8F0] rounded-lg text-[#0F172A] font-mono placeholder:text-[#94A3B8] focus:outline-none focus:ring-2 focus:ring-[#0F766E]/30 focus:border-[#0F766E]"
                    />
                    {groupErr.transactionReference && (
                      <p className="mt-1 text-[11px] text-[#DC2626] font-medium flex items-center gap-1">
                        <AlertCircle className="w-3.5 h-3.5 shrink-0" />
                        {groupErr.transactionReference}
                      </p>
                    )}
                  </div>
                </div>
              )}

              {effectiveMethod === CUSTOMER_PAYMENT_METHODS.COD && (
                <div className="p-3 rounded-xl bg-[#CCFBF1]/30 border border-[#14B8A6]/30 text-[11px] text-[#0F172A] flex items-start gap-2">
                  <ShieldCheck className="w-4 h-4 text-[#0F766E] shrink-0 mt-0.5" />
                  <div>
                    <span className="font-bold text-[#0F766E] block">
                      Cash on Delivery (COD)
                    </span>
                    <span className="text-[#64748B]">
                      Pay <strong>{formatCurrency(group.subtotal)}</strong> in cash to {group.sellerName} upon delivery. Payment remains <strong>Unpaid</strong> until cash collection is confirmed by the vendor.
                    </span>
                  </div>
                </div>
              )}
            </div>
          </div>
        );
      })}

      {/* Vendor-wise Payment Breakdown Summary */}
      {vendorGroups.length > 0 && (
        <div className="p-3.5 rounded-xl bg-[#F8FAFC] border border-[#E2E8F0] space-y-2">
          <div className="flex items-center justify-between text-xs font-bold text-[#0F172A]">
            <span>Vendor-Wise Payment Summary</span>
            <span className="text-[#0F766E]">Combined Total: {formatCurrency(combinedTotal)}</span>
          </div>
          <div className="grid grid-cols-1 sm:grid-cols-2 gap-1.5 text-[11px]">
            {vendorGroups.map((group) => {
              const sel = selections[group.groupKey] || {};
              const vendorOption =
                group.vendorId != null ? safeOptionsByVendor[String(group.vendorId)] || null : null;
              const upiAvailable = hasVendorUpiDetails(vendorOption);
              const bankAvailable = hasVendorBankDetails(vendorOption);
              const effectiveMethod =
                sel.paymentMethod === CUSTOMER_PAYMENT_METHODS.UPI && upiAvailable
                  ? CUSTOMER_PAYMENT_METHODS.UPI
                  : sel.paymentMethod === CUSTOMER_PAYMENT_METHODS.BANK_TRANSFER && bankAvailable
                  ? CUSTOMER_PAYMENT_METHODS.BANK_TRANSFER
                  : CUSTOMER_PAYMENT_METHODS.COD;
              const label = PAYMENT_METHOD_LABELS[effectiveMethod] || 'Cash on Delivery';
              return (
                <div
                  key={`${group.groupKey}-summary`}
                  className="flex items-center justify-between px-2.5 py-1.5 rounded-lg bg-white border border-[#E2E8F0]"
                >
                  <span className="font-semibold text-[#0F172A] truncate mr-2">
                    {group.sellerName}
                  </span>
                  <span className="text-[#0F766E] font-bold shrink-0">
                    {formatCurrency(group.subtotal)} • {label}
                  </span>
                </div>
              );
            })}
          </div>
        </div>
      )}
    </div>
  );
}

export default VendorPaymentSelector;

