import { useState } from 'react';
import {
  Smartphone,
  Landmark,
  Banknote,
  Copy,
  Check,
  AlertCircle,
  Loader2,
  ShieldCheck,
} from 'lucide-react';
import { formatCurrency } from '../../../../utils/formatCurrency';
import {
  CUSTOMER_PAYMENT_METHODS,
  isHttpOrDataImageUrl,
  isUpiUri,
} from '../../../../services/customer/customerPaymentService';

const METHOD_CARDS = [
  {
    id: CUSTOMER_PAYMENT_METHODS.UPI,
    label: 'UPI',
    sub: 'QR / UPI ID + UTR',
    icon: Smartphone,
  },
  {
    id: CUSTOMER_PAYMENT_METHODS.BANK_TRANSFER,
    label: 'Bank',
    sub: 'NEFT / IMPS + UTR',
    icon: Landmark,
  },
  {
    id: CUSTOMER_PAYMENT_METHODS.COD,
    label: 'COD',
    sub: 'Pay on delivery',
    icon: Banknote,
  },
];

export default function PaymentMethods({
  paymentMethod,
  setPaymentMethod,
  paymentMode,
  setPaymentMode,
  paidAmountInput,
  setPaidAmountInput,
  transactionReference,
  setTransactionReference,
  grandTotal,
  paymentOptionsLoading,
  activeSellerPaymentInfo,
  isMixedSellerTypes,
}) {
  const [copiedKey, setCopiedKey] = useState('');

  const handleCopy = async (text, key) => {
    if (!text) return;
    try {
      await navigator.clipboard.writeText(String(text));
      setCopiedKey(key);
      setTimeout(() => setCopiedKey(''), 1800);
    } catch {
      // Clipboard blocked
    }
  };

  const upiId = activeSellerPaymentInfo?.upiId || '';
  const upiQrUrl = activeSellerPaymentInfo?.upiQrImageUrl || activeSellerPaymentInfo?.qrCodeUrl || '';
  const bankDetails = activeSellerPaymentInfo?.bankAccount || activeSellerPaymentInfo || null;
  const hasBankInfo = Boolean(
    bankDetails?.accountNumber || bankDetails?.ifscCode || bankDetails?.bankName
  );
  const hasUpiInfo = Boolean(upiId || upiQrUrl);

  return (
    <div className="space-y-3">
      <div className="flex items-center justify-between">
        <span className="text-xs font-bold uppercase tracking-wider text-[#475569]">
          Payment Method
        </span>
        {paymentOptionsLoading && (
          <span className="inline-flex items-center gap-1 text-[11px] text-[#0F766E] font-medium">
            <Loader2 className="w-3 h-3 animate-spin" />
            Loading seller payment info...
          </span>
        )}
      </div>

      {isMixedSellerTypes && (
        <div className="flex items-start gap-2 rounded-xl border border-amber-200 bg-amber-50 px-3 py-2 text-[11px] text-amber-800">
          <AlertCircle className="w-3.5 h-3.5 shrink-0 mt-0.5" />
          <span>
            Mixed seller types (e.g., Vendor + Farmer/Middleman) in one bill require{' '}
            <strong>Cash on Delivery (COD)</strong>. Checkout each seller type separately for UPI or
            Bank Transfer.
          </span>
        </div>
      )}

      <div className="grid grid-cols-3 gap-2">
        {METHOD_CARDS.map((card) => {
          const Icon = card.icon;
          const active = paymentMethod === card.id;
          const disabled =
            isMixedSellerTypes && card.id !== CUSTOMER_PAYMENT_METHODS.COD;
          return (
            <button
              key={card.id}
              type="button"
              disabled={disabled}
              onClick={() => {
                setPaymentMethod(card.id);
                if (card.id === CUSTOMER_PAYMENT_METHODS.COD) {
                  setPaymentMode('Full');
                }
              }}
              className={`flex flex-col items-start gap-0.5 rounded-xl border px-2.5 py-2 text-left transition-colors cursor-pointer disabled:opacity-45 disabled:cursor-not-allowed ${
                active
                  ? 'border-[#0F766E] bg-[#CCFBF1]/45 text-[#0F766E]'
                  : 'border-[#E2E8F0] bg-white text-[#334155] hover:border-[#14B8A6]'
              }`}
            >
              <div className="flex items-center gap-1.5 font-bold text-xs">
                <Icon className="w-3.5 h-3.5" />
                <span>{card.label}</span>
              </div>
              <span className="text-[10px] text-[#64748B] leading-tight">{card.sub}</span>
            </button>
          );
        })}
      </div>

      {/* Full vs Partial Payment Toggle (for UPI / Bank Transfer) */}
      {paymentMethod !== CUSTOMER_PAYMENT_METHODS.COD && (
        <div className="space-y-2.5 rounded-xl border border-[#E2E8F0] bg-[#F8FAFC] p-3">
          <div className="flex items-center justify-between gap-2">
            <span className="text-[11px] font-bold text-[#334155]">Payment Type</span>
            <div className="inline-flex rounded-lg border border-[#CBD5E1] bg-white p-0.5">
              {['Full', 'Partial'].map((mode) => (
                <button
                  key={mode}
                  type="button"
                  onClick={() => {
                    setPaymentMode(mode);
                    if (mode === 'Full') setPaidAmountInput('');
                  }}
                  className={`px-2.5 py-1 text-[11px] font-bold rounded-md transition-colors cursor-pointer ${
                    paymentMode === mode
                      ? 'bg-[#0F766E] text-white'
                      : 'text-[#475569] hover:text-[#0F172A]'
                  }`}
                >
                  {mode === 'Full' ? 'Full Payment' : 'Partial Payment'}
                </button>
              ))}
            </div>
          </div>

          {paymentMode === 'Partial' && (
            <div>
              <label className="block text-[11px] font-semibold text-[#334155] mb-1">
                Amount Paying Now (₹) *{' '}
                <span className="text-[#64748B] font-normal">
                  (Max: {formatCurrency(Math.max(0, grandTotal - 0.01))})
                </span>
              </label>
              <input
                type="number"
                min="1"
                step="0.01"
                max={Math.max(1, grandTotal - 0.01)}
                value={paidAmountInput}
                onChange={(e) => setPaidAmountInput(e.target.value)}
                placeholder="Enter partial amount"
                className="w-full rounded-lg border border-[#CBD5E1] bg-white px-3 py-1.5 text-xs font-semibold text-[#0F172A] focus:outline-none focus:border-[#0F766E]"
              />
            </div>
          )}

          {/* Seller UPI Details */}
          {paymentMethod === CUSTOMER_PAYMENT_METHODS.UPI && (
            <div className="rounded-lg border border-[#CCFBF1] bg-white p-2.5 space-y-2 text-xs">
              {hasUpiInfo ? (
                <>
                  {upiId && (
                    <div className="flex items-center justify-between gap-2">
                      <div>
                        <span className="text-[10px] uppercase text-[#64748B] block">
                          Seller UPI ID
                        </span>
                        <span className="font-bold text-[#0F172A]">{upiId}</span>
                      </div>
                      <button
                        type="button"
                        onClick={() => handleCopy(upiId, 'upi')}
                        className="inline-flex items-center gap-1 px-2 py-1 rounded-md border border-[#CBD5E1] text-[11px] font-semibold text-[#0F766E] hover:bg-[#CCFBF1]/40 cursor-pointer"
                      >
                        {copiedKey === 'upi' ? (
                          <Check className="w-3 h-3" />
                        ) : (
                          <Copy className="w-3 h-3" />
                        )}
                        <span>{copiedKey === 'upi' ? 'Copied' : 'Copy'}</span>
                      </button>
                    </div>
                  )}
                  {upiQrUrl && (isHttpOrDataImageUrl(upiQrUrl) || !isUpiUri(upiQrUrl)) && (
                    <div className="flex justify-center pt-1">
                      <img
                        src={upiQrUrl}
                        alt="Seller UPI QR"
                        className="w-28 h-28 object-contain rounded-lg border border-[#E2E8F0] p-1 bg-white"
                      />
                    </div>
                  )}
                </>
              ) : (
                <p className="text-[11px] text-[#64748B]">
                  Seller UPI details not provided for this item. Enter your UPI UTR after
                  payment, or switch to Bank Transfer / COD.
                </p>
              )}
            </div>
          )}

          {/* Seller Bank Details */}
          {paymentMethod === CUSTOMER_PAYMENT_METHODS.BANK_TRANSFER && (
            <div className="rounded-lg border border-[#CCFBF1] bg-white p-2.5 space-y-1.5 text-[11px]">
              {hasBankInfo ? (
                <div className="grid grid-cols-2 gap-x-3 gap-y-1">
                  {bankDetails.accountHolderName && (
                    <div>
                      <span className="text-[#64748B] block">Account Name</span>
                      <span className="font-semibold text-[#0F172A]">
                        {bankDetails.accountHolderName}
                      </span>
                    </div>
                  )}
                  {bankDetails.bankName && (
                    <div>
                      <span className="text-[#64748B] block">Bank</span>
                      <span className="font-semibold text-[#0F172A]">{bankDetails.bankName}</span>
                    </div>
                  )}
                  {bankDetails.accountNumber && (
                    <div className="col-span-2 flex items-center justify-between pt-1">
                      <div>
                        <span className="text-[#64748B] block">Account Number</span>
                        <span className="font-bold text-[#0F172A]">
                          {bankDetails.accountNumber}
                        </span>
                      </div>
                      <button
                        type="button"
                        onClick={() => handleCopy(bankDetails.accountNumber, 'acc')}
                        className="inline-flex items-center gap-1 px-2 py-0.5 rounded border border-[#CBD5E1] text-[10px] font-semibold text-[#0F766E] cursor-pointer"
                      >
                        {copiedKey === 'acc' ? 'Copied' : 'Copy'}
                      </button>
                    </div>
                  )}
                  {bankDetails.ifscCode && (
                    <div className="col-span-2 flex items-center justify-between">
                      <div>
                        <span className="text-[#64748B] block">IFSC</span>
                        <span className="font-bold text-[#0F172A]">{bankDetails.ifscCode}</span>
                      </div>
                      <button
                        type="button"
                        onClick={() => handleCopy(bankDetails.ifscCode, 'ifsc')}
                        className="inline-flex items-center gap-1 px-2 py-0.5 rounded border border-[#CBD5E1] text-[10px] font-semibold text-[#0F766E] cursor-pointer"
                      >
                        {copiedKey === 'ifsc' ? 'Copied' : 'Copy'}
                      </button>
                    </div>
                  )}
                </div>
              ) : (
                <p className="text-[#64748B]">
                  Bank account details not returned for this seller. Enter your NEFT/IMPS UTR
                  reference below after transfer.
                </p>
              )}
            </div>
          )}

          {/* UTR / Reference Input */}
          <div>
            <label className="block text-[11px] font-semibold text-[#334155] mb-1">
              UTR / Transaction Reference Number *
            </label>
            <input
              type="text"
              value={transactionReference}
              onChange={(e) => setTransactionReference(e.target.value)}
              placeholder="e.g., 421987654321 or NEFT/IMPS ref"
              className="w-full rounded-lg border border-[#CBD5E1] bg-white px-3 py-1.5 text-xs font-medium text-[#0F172A] focus:outline-none focus:border-[#0F766E]"
            />
            <p className="mt-1 flex items-center gap-1 text-[10px] text-[#64748B]">
              <ShieldCheck className="w-3 h-3 text-[#0F766E]" />
              <span>Submitted UTR is verified by the seller against their bank statement.</span>
            </p>
          </div>
        </div>
      )}
    </div>
  );
}
