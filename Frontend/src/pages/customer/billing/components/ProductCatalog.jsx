import { AlertCircle, PackageX, RefreshCw } from 'lucide-react';
import { POSProductCard } from './POSProductCard';

export function ProductCatalog({
  products = [],
  loading,
  error,
  onRetry,
  onAddProduct,
  onClearFilters,
}) {
  if (loading) {
    return (
      <div className="grid grid-cols-1 sm:grid-cols-2 lg:grid-cols-3 gap-3">
        {Array.from({ length: 6 }).map((_, idx) => (
          <div
            key={idx}
            className="bg-white border border-[#E2E8F0] rounded-2xl p-3 space-y-2.5 animate-pulse"
          >
            <div className="h-28 rounded-xl bg-slate-200" />
            <div className="h-3 w-1/2 bg-slate-200 rounded" />
            <div className="h-4 w-3/4 bg-slate-200 rounded" />
            <div className="h-8 w-full bg-slate-200 rounded-xl" />
          </div>
        ))}
      </div>
    );
  }

  if (error) {
    return (
      <div className="bg-rose-50 border border-rose-200 rounded-2xl p-6 text-center space-y-3">
        <AlertCircle className="w-7 h-7 text-rose-600 mx-auto" />
        <p className="text-xs font-semibold text-rose-700">{error}</p>
        <button
          type="button"
          onClick={onRetry}
          className="inline-flex items-center gap-1.5 px-4 py-2 rounded-xl text-xs font-bold bg-[#0F766E] text-white hover:bg-[#115E59] cursor-pointer"
        >
          <RefreshCw className="w-3.5 h-3.5" />
          <span>Retry Loading Products</span>
        </button>
      </div>
    );
  }

  if (products.length === 0) {
    return (
      <div className="bg-white border border-[#E2E8F0] rounded-2xl p-8 text-center space-y-3">
        <PackageX className="w-8 h-8 text-[#64748B] mx-auto" />
        <div>
          <p className="text-sm font-bold text-[#1F2937]">No matching products found</p>
          <p className="text-xs text-[#64748B] mt-0.5">
            Try clearing your search or switching category/source filters.
          </p>
        </div>
        <button
          type="button"
          onClick={onClearFilters}
          className="px-4 py-2 rounded-xl text-xs font-bold bg-[#F5FAF8] text-[#0F766E] border border-[#CCFBF1] hover:bg-[#CCFBF1] cursor-pointer"
        >
          Reset Filters
        </button>
      </div>
    );
  }

  return (
    <div className="grid grid-cols-1 sm:grid-cols-2 lg:grid-cols-3 gap-3">
      {products.map((product) => (
        <POSProductCard
          key={product.productKey}
          product={product}
          onAdd={onAddProduct}
        />
      ))}
    </div>
  );
}
