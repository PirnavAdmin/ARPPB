import { Barcode, Search, X } from 'lucide-react';

export function ProductSearch({
  searchQuery,
  onSearchChange,
  barcodeInput,
  onBarcodeChange,
  onBarcodeSubmit,
}) {
  const handleBarcodeKeyDown = (e) => {
    if (e.key === 'Enter') {
      e.preventDefault();
      if (barcodeInput.trim()) {
        onBarcodeSubmit(barcodeInput.trim());
      }
    }
  };

  return (
    <div className="grid grid-cols-1 md:grid-cols-12 gap-3">
      <div className="md:col-span-7 relative">
        <Search className="w-4 h-4 text-[#64748B] absolute left-3 top-1/2 -translate-y-1/2 pointer-events-none" />
        <input
          type="text"
          value={searchQuery}
          onChange={(e) => onSearchChange(e.target.value)}
          placeholder="Search by product name, batch/product code, or category..."
          aria-label="Search POS products"
          className="w-full pl-9 pr-8 py-2.5 text-xs bg-white border border-[#E2E8F0] rounded-xl focus:outline-none focus:ring-2 focus:ring-[#14B8A6]/30 focus:border-[#0F766E]"
        />
        {searchQuery && (
          <button
            type="button"
            onClick={() => onSearchChange('')}
            aria-label="Clear search"
            className="absolute right-2.5 top-1/2 -translate-y-1/2 text-[#64748B] hover:text-[#1F2937] cursor-pointer"
          >
            <X className="w-3.5 h-3.5" />
          </button>
        )}
      </div>

      <div className="md:col-span-5 relative">
        <Barcode className="w-4 h-4 text-[#0F766E] absolute left-3 top-1/2 -translate-y-1/2 pointer-events-none" />
        <input
          type="text"
          value={barcodeInput}
          onChange={(e) => onBarcodeChange(e.target.value)}
          onKeyDown={handleBarcodeKeyDown}
          placeholder="Scan barcode / batch code & press Enter..."
          aria-label="Barcode or batch code scanner input"
          className="w-full pl-9 pr-16 py-2.5 text-xs bg-[#F5FAF8] border border-[#CCFBF1] rounded-xl focus:outline-none focus:ring-2 focus:ring-[#14B8A6]/30 focus:border-[#0F766E] font-mono"
        />
        <button
          type="button"
          onClick={() => barcodeInput.trim() && onBarcodeSubmit(barcodeInput.trim())}
          className="absolute right-1.5 top-1/2 -translate-y-1/2 px-2.5 py-1 rounded-lg bg-[#0F766E] text-white text-[11px] font-semibold hover:bg-[#115E59] cursor-pointer"
        >
          Add
        </button>
      </div>
    </div>
  );
}
