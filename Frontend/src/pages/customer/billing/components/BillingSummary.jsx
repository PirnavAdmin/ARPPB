import { formatCurrency } from '../../../../utils/formatCurrency';

export default function BillingSummary({ summary, paymentMethod, paymentMode }) {
  const {
    itemCount = 0,
    totalWeightLabel = '0',
    subtotal = 0,
    taxAmount = 0,
    discount = 0,
    grandTotal = 0,
    paidAmount = 0,
    balanceDue = 0,
  } = summary || {};

  const isCod = paymentMethod === 'COD';
  const showPartialSplit = !isCod && paymentMode === 'Partial';

  return (
    <div className="bg-[#F5FAF8] border border-[#CCFBF1] rounded-xl p-3.5 space-y-2 text-xs">
      <div className="flex items-center justify-between text-[#475569]">
        <span>Items ({itemCount})</span>
        <span className="font-semibold text-[#0F172A]">{totalWeightLabel}</span>
      </div>

      <div className="flex items-center justify-between text-[#475569]">
        <span>Subtotal</span>
        <span className="font-semibold text-[#0F172A]">{formatCurrency(subtotal)}</span>
      </div>

      <div className="flex items-center justify-between text-[#475569]">
        <span>Tax / GST</span>
        <span className="font-semibold text-[#0F172A]">{formatCurrency(taxAmount)}</span>
      </div>

      {discount > 0 && (
        <div className="flex items-center justify-between text-[#15803D]">
          <span>Discount</span>
          <span className="font-semibold">-{formatCurrency(discount)}</span>
        </div>
      )}

      <div className="border-t border-[#CBD5E1] pt-2 flex items-center justify-between">
        <span className="text-sm font-bold text-[#0F172A]">Grand Total</span>
        <span className="text-base font-extrabold text-[#0F766E]">
          {formatCurrency(grandTotal)}
        </span>
      </div>

      {showPartialSplit && (
        <div className="border-t border-dashed border-[#CBD5E1] pt-2 space-y-1">
          <div className="flex items-center justify-between text-[#0F766E]">
            <span className="font-semibold">Paying Now</span>
            <span className="font-bold">{formatCurrency(paidAmount)}</span>
          </div>
          <div className="flex items-center justify-between text-[#B45309]">
            <span className="font-semibold">Remaining Balance</span>
            <span className="font-bold">{formatCurrency(balanceDue)}</span>
          </div>
        </div>
      )}
    </div>
  );
}
