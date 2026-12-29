export function ProductFilters({
  productType,
  onProductTypeChange,
  sellerFilter,
  onSellerFilterChange,
  selectedCategory,
  onCategoryChange,
  categories = [],
}) {
  const types = ['All', 'Raw', 'Finished'];
  const sellers = ['All', 'Farmer', 'Vendor', 'Middleman'];

  return (
    <div className="space-y-2.5">
      <div className="flex flex-wrap items-center justify-between gap-2">
        <div className="flex items-center gap-1.5 flex-wrap">
          {types.map((t) => {
            const label = t === 'All' ? 'All Products' : `${t} Products`;
            const active = productType === t;
            return (
              <button
                key={t}
                type="button"
                onClick={() => onProductTypeChange(t)}
                className={`px-3 py-1.5 rounded-lg text-xs font-semibold border transition-colors cursor-pointer ${
                  active
                    ? 'bg-[#0F766E] text-white border-[#0F766E]'
                    : 'bg-white text-[#1F2937] border-[#E2E8F0] hover:bg-[#F5FAF8]'
                }`}
              >
                {label}
              </button>
            );
          })}
        </div>

        <div className="flex items-center gap-1.5 flex-wrap">
          <span className="text-[11px] font-semibold text-[#64748B]">Source:</span>
          {sellers.map((s) => {
            const active = sellerFilter === s;
            return (
              <button
                key={s}
                type="button"
                onClick={() => onSellerFilterChange(s)}
                className={`px-2.5 py-1 rounded-lg text-[11px] font-semibold border transition-colors cursor-pointer ${
                  active
                    ? 'bg-[#CCFBF1] text-[#0F766E] border-[#14B8A6]'
                    : 'bg-white text-[#64748B] border-[#E2E8F0] hover:text-[#1F2937]'
                }`}
              >
                {s}
              </button>
            );
          })}
        </div>
      </div>

      <div className="flex flex-wrap items-center gap-1.5">
        {categories.map((cat) => {
          const active = selectedCategory === cat;
          return (
            <button
              key={cat}
              type="button"
              onClick={() => onCategoryChange(cat)}
              className={`px-3 py-1 rounded-full text-[11px] font-semibold whitespace-nowrap border transition-colors cursor-pointer ${
                active
                  ? 'bg-[#0F766E] text-white border-[#0F766E]'
                  : 'bg-white text-[#475569] border-[#E2E8F0] hover:border-[#14B8A6]'
              }`}
            >
              {cat}
            </button>
          );
        })}
      </div>
    </div>
  );
}
