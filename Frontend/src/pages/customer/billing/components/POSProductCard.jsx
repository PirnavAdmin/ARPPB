import { Plus } from 'lucide-react';
import { formatCurrency } from '../../../../utils/formatCurrency';
import { resolveProductImage } from '../../data/productImageResolver';
import { inferProductType } from '../utils/billingCalculator';

export function POSProductCard({ product, onAdd }) {
  const imageSrc = product.image || resolveProductImage(product);
  const avail = Number(product.availableQuantity ?? 0);
  const outOfStock = avail <= 0;
  const pType = inferProductType(product);

  return (
    <div className="bg-white border border-[#E2E8F0] rounded-2xl p-3 flex flex-col justify-between gap-2.5 hover:border-[#14B8A6] transition-colors shadow-2xs">
      <div className="space-y-2">
        <div className="relative h-28 rounded-xl overflow-hidden bg-[#F5FAF8] border border-[#E2E8F0]">
          <img
            src={imageSrc}
            alt={product.name}
            className="w-full h-full object-cover"
            loading="lazy"
          />
          <span
            className={`absolute top-2 left-2 px-2 py-0.5 rounded-full text-[10px] font-bold ${
              pType === 'Raw'
                ? 'bg-amber-100 text-amber-800'
                : 'bg-[#CCFBF1] text-[#0F766E]'
            }`}
          >
            {pType}
          </span>
          <span className="absolute top-2 right-2 px-2 py-0.5 rounded-full text-[10px] font-semibold bg-white/95 text-[#1F2937] border border-[#E2E8F0]">
            {product.sellerType || 'Vendor'}
          </span>
        </div>

        <div className="min-w-0">
          <p className="text-[10px] font-semibold uppercase tracking-wider text-[#0F766E] truncate">
            {product.category}
          </p>
          <h3 className="text-xs font-bold text-[#1F2937] line-clamp-1" title={product.name}>
            {product.name}
          </h3>
          <p className="text-[11px] text-[#64748B] truncate" title={product.sellerName}>
            {product.sellerName}
          </p>
          {product.batchCode && (
            <p className="text-[10px] font-mono text-[#64748B] truncate">
              Code: {product.batchCode}
            </p>
          )}
        </div>
      </div>

      <div className="pt-2 border-t border-[#F1F5F9] space-y-2">
        <div className="flex items-baseline justify-between gap-2">
          <div>
            <span className="text-sm font-extrabold text-[#0F766E]">
              {formatCurrency(product.price)}
            </span>
            <span className="text-[11px] text-[#64748B]"> / {product.unit}</span>
          </div>
          <span
            className={`text-[10px] font-semibold ${
              outOfStock ? 'text-rose-600' : 'text-emerald-700'
            }`}
          >
            {outOfStock ? 'Out of stock' : `${avail} ${product.unit}`}
          </span>
        </div>

        <button
          type="button"
          disabled={outOfStock}
          onClick={() => onAdd(product)}
          className="w-full inline-flex items-center justify-center gap-1.5 py-2 rounded-xl text-xs font-bold bg-[#0F766E] text-white hover:bg-[#115E59] disabled:opacity-45 disabled:cursor-not-allowed transition-colors cursor-pointer"
        >
          <Plus className="w-3.5 h-3.5" />
          <span>{outOfStock ? 'Unavailable' : 'Add to Bill'}</span>
        </button>
      </div>
    </div>
  );
}
