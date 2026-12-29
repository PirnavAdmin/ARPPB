import { ShoppingBag, Trash2, MapPin, AlertCircle, Receipt, Loader2 } from 'lucide-react';
import { BillingCartItem } from './BillingCartItem';
import BillingSummary from './BillingSummary';
import PaymentMethods from './PaymentMethods';
import { formatCurrency } from '../../../../utils/formatCurrency';

export default function BillingCart({
  billRefNumber,
  billItems,
  summary,
  addresses = [],
  selectedAddressId,
  setSelectedAddressId,
  paymentMethod,
  setPaymentMethod,
  paymentMode,
  setPaymentMode,
  paidAmountInput,
  setPaidAmountInput,
  transactionReference,
  setTransactionReference,
  paymentOptionsLoading,
  activeSellerPaymentInfo,
  isMixedSellerTypes,
  submitting,
  billError,
  onUpdateQty,
  onRemoveItem,
  onClearBill,
  onSubmitBill,
}) {
  return (
    <aside className="bg-white border border-[#E2E8F0] rounded-2xl shadow-xs flex flex-col lg:sticky lg:top-4 lg:max-h-[calc(100vh-2rem)] overflow-hidden">
      {/* Cart Header */}
      <div className="px-4 py-3 border-b border-[#E2E8F0] bg-[#0F766E] text-white flex items-center justify-between">
        <div className="flex items-center gap-2">
          <ShoppingBag className="w-4 h-4 text-[#CCFBF1]" />
          <div>
            <h2 className="text-sm font-bold leading-tight">Current POS Bill</h2>
            <p className="text-[11px] text-[#CCFBF1]">{billRefNumber}</p>
          </div>
        </div>

        {billItems.length > 0 && (
          <button
            type="button"
            onClick={onClearBill}
            disabled={submitting}
            className="inline-flex items-center gap-1 px-2.5 py-1 rounded-lg bg-white/10 hover:bg-white/20 text-[11px] font-semibold text-white transition-colors cursor-pointer disabled:opacity-50"
          >
            <Trash2 className="w-3 h-3" />
            <span>Clear</span>
          </button>
        )}
      </div>

      {/* Scrollable Bill Body */}
      <div className="flex-1 overflow-y-auto p-4 space-y-4">
        {billItems.length === 0 ? (
          <div className="py-10 text-center space-y-2">
            <div className="mx-auto w-11 h-11 rounded-2xl bg-[#F5FAF8] border border-[#CCFBF1] flex items-center justify-center text-[#0F766E]">
              <ShoppingBag className="w-5 h-5" />
            </div>
            <p className="text-sm font-bold text-[#0F172A]">Bill is empty</p>
            <p className="text-xs text-[#64748B] max-w-[230px] mx-auto">
              Select products from the catalog or scan a batch/product code to start billing.
            </p>
          </div>
        ) : (
          <>
            {/* Line Items */}
            <div className="space-y-2.5">
              {billItems.map((item) => (
                <BillingCartItem
                  key={item.productKey}
                  item={item}
                  onQuantityChange={onUpdateQty}
                  onRemove={onRemoveItem}
                />
              ))}
            </div>

            {/* Delivery Address */}
            <div className="space-y-1.5">
              <label className="flex items-center gap-1.5 text-xs font-bold uppercase tracking-wider text-[#475569]">
                <MapPin className="w-3.5 h-3.5 text-[#0F766E]" />
                <span>Delivery Address</span>
              </label>
              {addresses.length > 0 ? (
                <select
                  value={selectedAddressId}
                  onChange={(e) => setSelectedAddressId(e.target.value)}
                  className="w-full rounded-xl border border-[#CBD5E1] bg-white px-3 py-2 text-xs font-medium text-[#0F172A] focus:outline-none focus:border-[#0F766E]"
                >
                  {addresses.map((addr) => (
                    <option key={addr.id} value={addr.id}>
                      {addr.label ? `${addr.label} — ` : ''}
                      {addr.addressLine1 || addr.street || ''}, {addr.city || ''}{' '}
                      {addr.pincode ? `(${addr.pincode})` : ''}
                    </option>
                  ))}
                </select>
              ) : (
                <div className="rounded-xl border border-amber-200 bg-amber-50 px-3 py-2 text-[11px] text-amber-800">
                  No saved delivery address found. Your profile address will be used.
                </div>
              )}
            </div>

            {/* Payment Method */}
            <PaymentMethods
              paymentMethod={paymentMethod}
              setPaymentMethod={setPaymentMethod}
              paymentMode={paymentMode}
              setPaymentMode={setPaymentMode}
              paidAmountInput={paidAmountInput}
              setPaidAmountInput={setPaidAmountInput}
              transactionReference={transactionReference}
              setTransactionReference={setTransactionReference}
              grandTotal={summary?.grandTotal || 0}
              paymentOptionsLoading={paymentOptionsLoading}
              activeSellerPaymentInfo={activeSellerPaymentInfo}
              isMixedSellerTypes={isMixedSellerTypes}
            />

            {/* Bill Summary */}
            <BillingSummary
              summary={summary}
              paymentMethod={paymentMethod}
              paymentMode={paymentMode}
            />
          </>
        )}

        {billError && (
          <div className="flex items-start gap-2 rounded-xl border border-red-200 bg-red-50 px-3 py-2 text-xs text-red-700">
            <AlertCircle className="w-4 h-4 shrink-0 mt-0.5" />
            <span>{billError}</span>
          </div>
        )}
      </div>

      {/* Footer Generate Bill CTA */}
      <div className="p-4 border-t border-[#E2E8F0] bg-[#F8FAFC]">
        <button
          type="button"
          onClick={onSubmitBill}
          disabled={billItems.length === 0 || submitting}
          className="w-full inline-flex items-center justify-center gap-2 rounded-xl bg-[#0F766E] hover:bg-[#115E59] text-white font-bold text-sm py-3 px-4 transition-colors cursor-pointer disabled:opacity-50 disabled:cursor-not-allowed shadow-xs"
        >
          {submitting ? (
            <>
              <Loader2 className="w-4 h-4 animate-spin" />
              <span>Generating Bill...</span>
            </>
          ) : (
            <>
              <Receipt className="w-4 h-4" />
              <span>
                Generate Bill &amp; Invoice{' '}
                {billItems.length > 0 ? `(${formatCurrency(summary?.grandTotal || 0)})` : ''}
              </span>
            </>
          )}
        </button>
      </div>
    </aside>
  );
}
