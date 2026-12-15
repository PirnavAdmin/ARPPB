import { useState, memo } from 'react';
import {
  ShoppingCart,
  Eye,
  MapPin,
  Award,
  Package,
  Plus,
  Minus,
  Store,
} from 'lucide-react';
import CustomerStatusBadge from './CustomerStatusBadge';
import { formatCurrency } from '../../../utils/formatCurrency';
import { resolveProductImage } from '../data/productImageResolver';

const SELLER_TYPE_STYLE = {
  Farmer: 'bg-emerald-50 text-emerald-700 border-emerald-200',
  Middleman: 'bg-amber-50 text-amber-700 border-amber-200',
  Vendor: 'bg-blue-50 text-blue-700 border-blue-200',
};

function formatSellerLocation(location = '', state = '') {
  const cleanLoc = String(location || '').trim();
  const cleanState = String(state || '').trim();
  if (!cleanLoc) return cleanState;
  if (!cleanState) return cleanLoc;
  const escapedState = cleanState.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
  const deduped = cleanLoc.replace(new RegExp(`(?:,\\s*${escapedState})+$`, 'i'), '').trim();
  return deduped ? `${deduped}, ${cleanState}` : cleanState;
}

export const CustomerProductCard = memo(function CustomerProductCard({
  product,
  onViewDetails,
  onAddToCart,
  compact = false,
}) {
  const [qty, setQty] = useState(1);

  const isOutOfStock = product.availableQuantity <= 0;
  const isLowStock =
    !isOutOfStock && product.availableQuantity <= Math.max(20, (product.minOrderQty || 1) * 3);

  const availabilityLabel = isOutOfStock
    ? 'Out of Stock'
    : isLowStock
    ? 'Low Stock'
    : 'In Stock';

  const handleQtyChange = (delta) => {
    setQty((prev) =>
      Math.max(1, Math.min(prev + delta, Math.max(1, product.availableQuantity)))
    );
  };

  return (
    <article
      className={`group h-full bg-white border border-[#E2E8F0] shadow-xs hover:border-[#14B8A6] hover:shadow-md transition-all duration-200 overflow-hidden flex flex-col ${
        compact ? 'rounded-xl' : 'rounded-2xl'
      }`}
    >
      {/* Product Image (clean, no overlay badges) */}
      <div
        className={`relative bg-[#F8FAFC] border-b border-[#E2E8F0] overflow-hidden shrink-0 ${
          compact ? 'h-[130px]' : 'h-44'
        }`}
      >
        <img
          src={resolveProductImage(product)}
          alt={product.name}
          loading="lazy"
          decoding="async"
          onError={(e) => {
            const fallback = resolveProductImage({ ...product, image: null, imageUrl: null });
            if (e.currentTarget.src !== fallback && !e.currentTarget.dataset.fallbackApplied) {
              e.currentTarget.dataset.fallbackApplied = '1';
              e.currentTarget.src = fallback;
            }
          }}
          className="w-full h-full object-cover transition-transform duration-300 group-hover:scale-105"
        />
      </div>

      {/* Product Metadata */}
      <div className={compact ? 'p-2.5 flex-1 flex flex-col gap-1.5' : 'p-3.5 flex-1 flex flex-col gap-2'}>
        {/* Category & Availability Row */}
        <div className="flex items-center justify-between gap-2">
          <span
            className={`font-bold uppercase tracking-wider text-[#0F766E] truncate min-w-0 ${
              compact ? 'text-[10px]' : 'text-[11px]'
            }`}
          >
            {product.category}
          </span>
          <CustomerStatusBadge status={availabilityLabel} size="xs" />
        </div>

        {/* Product Name (left) & Seller Type Badge (right) */}
        <div className="flex items-start justify-between gap-2">
          <h3
            title={product.name}
            className={`font-bold text-[#0F172A] group-hover:text-[#0F766E] transition-colors min-w-0 flex-1 break-words ${
              compact
                ? 'text-sm leading-snug line-clamp-2 min-h-[2.35rem]'
                : 'text-sm sm:text-base leading-snug line-clamp-2 min-h-[2.5rem]'
            }`}
          >
            {product.name}
          </h3>
          <span
            className={`px-2 py-0.5 rounded-full text-[10px] font-bold border shrink-0 mt-0.5 ${
              SELLER_TYPE_STYLE[product.sellerType || 'Vendor'] || SELLER_TYPE_STYLE.Vendor
            }`}
          >
            {product.sellerType || 'Vendor'}
          </span>
        </div>

        {/* Seller, Grade & Origin Location */}
        <div
          className={
            compact
              ? 'space-y-0.5 text-[11px] leading-tight text-[#64748B]'
              : 'space-y-1.5 text-xs text-[#64748B]'
          }
        >
          <div className="flex items-center justify-between gap-1.5">
            <span
              title={product.sellerName || `Verified ${product.sellerType || 'Vendor'}`}
              className="inline-flex items-center gap-1 truncate min-w-0"
            >
              <Store className="w-3 h-3 text-[#0F766E] shrink-0" />
              <span className="truncate font-semibold text-[#0F172A]">
                {product.sellerName || `Verified ${product.sellerType || 'Vendor'}`}
              </span>
            </span>
            {product.qualityGrade && (
              <span className="inline-flex items-center gap-0.5 shrink-0 text-[10px] font-medium text-[#0F766E]">
                <Award className="w-3 h-3 shrink-0" />
                <span>{product.qualityGrade}</span>
              </span>
            )}
          </div>

          <div className="flex items-center justify-between gap-2">
            <span
              title={formatSellerLocation(product.location, product.state)}
              className="inline-flex items-center gap-1 truncate min-w-0"
            >
              <MapPin className="w-3 h-3 text-[#14B8A6] shrink-0" />
              <span className="truncate">
                {formatSellerLocation(product.location, product.state)}
              </span>
            </span>
          </div>
        </div>

        {/* Price & Available Qty */}
        <div
          className={`border-t border-[#E2E8F0] flex items-start justify-between gap-2 ${
            compact ? 'pt-1.5' : 'pt-2.5'
          }`}
        >
          <div className="min-w-0">
            <div className="flex items-baseline gap-1 flex-wrap">
              <span className={compact ? 'text-base font-extrabold text-[#0F766E]' : 'text-lg font-extrabold text-[#0F766E]'}>
                {formatCurrency(product.price, false)}
              </span>
              <span className="text-[11px] font-medium text-[#64748B]">
                / {product.unit}
              </span>
            </div>
            {product.originalPrice > product.price && (
              <span className="text-[10px] text-[#64748B] line-through block">
                {formatCurrency(product.originalPrice, false)}
              </span>
            )}
            {product.isBestPrice && !isOutOfStock && (
              <span className="inline-block mt-1 px-1.5 py-0.5 rounded bg-[#0F766E] text-white text-[9px] font-bold tracking-wide">
                Best Price
              </span>
            )}
          </div>

          <div className="text-right">
            <span className="text-[10px] uppercase tracking-wider text-[#64748B] block">
              {compact ? 'Stock' : 'Available Stock'}
            </span>
            <span
              className={`inline-flex items-center justify-end gap-1 font-bold whitespace-nowrap ${
                compact ? 'text-[11px]' : 'text-xs'
              } ${isOutOfStock ? 'text-[#DC2626]' : 'text-[#0F172A]'}`}
            >
              <Package className="w-3 h-3 text-[#0F766E] shrink-0" />
              {isOutOfStock
                ? 'Out of stock'
                : `${product.availableQuantity} ${product.unit}`}
            </span>
          </div>
        </div>

        {/* Quantity Selector + Actions */}
        <div className={`mt-auto flex flex-col ${compact ? 'pt-1 gap-1.5' : 'pt-2 gap-2'}`}>
          {!isOutOfStock && ['Vendor', 'Farmer', 'Middleman'].includes(product.sellerType || 'Vendor') && (
            <div
              className={`flex items-center justify-between gap-2 bg-[#F8FAFC] border border-[#E2E8F0] ${
                compact ? 'px-2 py-0.5 rounded-lg' : 'px-2.5 py-1.5 rounded-xl'
              }`}
            >
              <span className="text-[11px] font-semibold text-[#64748B]">
                Qty ({product.unit})
              </span>
              <div className="flex items-center gap-1.5">
                <button
                  type="button"
                  onClick={() => handleQtyChange(-1)}
                  disabled={qty <= 1}
                  aria-label="Decrease quantity"
                  className={`rounded-md bg-white border border-[#E2E8F0] text-[#0F766E] flex items-center justify-center hover:bg-[#CCFBF1] disabled:opacity-40 cursor-pointer ${
                    compact ? 'w-5 h-5' : 'w-6 h-6'
                  }`}
                >
                  <Minus className="w-3 h-3" />
                </button>
                <span className="text-xs font-bold text-[#0F172A] min-w-[20px] text-center">
                  {qty}
                </span>
                <button
                  type="button"
                  onClick={() => handleQtyChange(1)}
                  disabled={qty >= product.availableQuantity}
                  aria-label="Increase quantity"
                  className={`rounded-md bg-white border border-[#E2E8F0] text-[#0F766E] flex items-center justify-center hover:bg-[#CCFBF1] disabled:opacity-40 cursor-pointer ${
                    compact ? 'w-5 h-5' : 'w-6 h-6'
                  }`}
                >
                  <Plus className="w-3 h-3" />
                </button>
              </div>
            </div>
          )}

          <div className="grid grid-cols-1 sm:grid-cols-2 gap-2">
            <button
              type="button"
              onClick={() => onViewDetails?.(product)}
              className={`inline-flex items-center justify-center gap-1.5 min-h-[2.5rem] py-2 font-semibold bg-[#F0FDFA] text-[#0F766E] border border-[#0F766E]/35 hover:bg-[#CCFBF1]/70 hover:border-[#0F766E] transition-colors cursor-pointer rounded-xl min-w-0 ${
                compact ? 'px-2 text-[11px]' : 'px-2.5 text-xs'
              }`}
            >
              <Eye className="w-3.5 h-3.5 shrink-0" />
              <span>View Details</span>
            </button>

            {!['Vendor', 'Farmer', 'Middleman'].includes(product.sellerType || 'Vendor') ? (
              <button
                type="button"
                disabled
                title="Direct ordering from Farmers is not available yet."
                className={`inline-flex items-center justify-center gap-1.5 h-10 font-bold bg-slate-200 text-slate-600 cursor-not-allowed whitespace-nowrap rounded-xl ${
                  compact ? 'px-2 text-[11px]' : 'px-3 text-xs'
                }`}
              >
                <ShoppingCart className="w-3.5 h-3.5 shrink-0" />
                <span>Unavailable</span>
              </button>
            ) : (
              <button
                type="button"
                disabled={isOutOfStock}
                onClick={() => {
                  onAddToCart?.(product, qty);
                  setQty(1);
                }}
                className={`inline-flex items-center justify-center gap-1.5 min-h-[2.5rem] py-2 font-bold bg-[#0F766E] text-white hover:bg-[#115E59] disabled:bg-slate-300 disabled:text-slate-600 disabled:cursor-not-allowed transition-colors cursor-pointer shadow-xs rounded-xl min-w-0 ${
                  compact ? 'px-2 text-[11px]' : 'px-2.5 text-xs'
                }`}
              >
                <ShoppingCart className="w-3.5 h-3.5 shrink-0" />
                <span>{isOutOfStock ? 'Unavailable' : 'Add to Cart'}</span>
              </button>
            )}
          </div>
        </div>
      </div>
    </article>
  );
});

export default CustomerProductCard;
