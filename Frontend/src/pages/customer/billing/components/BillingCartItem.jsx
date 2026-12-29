import { Trash2 } from 'lucide-react';
import { formatCurrency } from '../../../../utils/formatCurrency';
import { resolveProductImage } from '../../data/productImageResolver';
import { QuantityInput } from './QuantityInput';

export function BillingCartItem({ item, onQuantityChange, onRemove }) {
  const imageSrc = item.image || resolveProductImage(item);

  return (
    <div className="p-3 rounded-xl border border-[#E2E8F0] bg-[#F5FAF8]/60 space-y-2">
      <div className="flex items-start justify-between gap-2.5">
        <div className="flex items-center gap-2.5 min-w-0">
          <img
            src={imageSrc}
            alt={item.name}
            className="w-10 h-10 rounded-lg object-cover border border-[#E2E8F0] shrink-0 bg-white"
          />
          <div className="min-w-0">
            <h4 className="text-xs font-bold text-[#1F2937] truncate">{item.name}</h4>
            <p className="text-[11px] text-[#64748B]">
              {formatCurrency(item.price)} / {item.unit} &bull; {item.sellerType}
            </p>
          </div>
        </div>

        <button
          type="button"
          onClick={() => onRemove(item.productKey)}
          aria-label={`Remove ${item.name}`}
          className="p-1 text-rose-500 hover:bg-rose-50 rounded-lg cursor-pointer shrink-0"
        >
          <Trash2 className="w-3.5 h-3.5" />
        </button>
      </div>

      <div className="flex items-end justify-between gap-2">
        <QuantityInput
          product={item}
          nativeQuantity={item.nativeQuantity}
          onChange={(qty) => onQuantityChange(item.productKey, qty)}
        />
        <div className="text-right shrink-0">
          <span className="text-[10px] text-[#64748B] block">Item Total</span>
          <strong className="text-xs font-extrabold text-[#0F766E]">
            {formatCurrency(item.lineTotal)}
          </strong>
        </div>
      </div>

      {item.qtyError && (
        <p className="text-[11px] font-semibold text-rose-600">{item.qtyError}</p>
      )}
    </div>
  );
}
