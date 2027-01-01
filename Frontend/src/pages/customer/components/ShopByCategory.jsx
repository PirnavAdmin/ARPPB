import { resolveCategoryImage } from '../data/productImageResolver';

export default function ShopByCategory({ categories = [], onSelectCategory }) {
  const list = Array.isArray(categories) && categories.length > 0
    ? categories
    : ['Horticulture', 'Cereals', 'Oilseeds', 'Commercial', 'Agricultural Produce', 'Food Grains & Cereals', 'Processed Foods', 'Other Products'];

  return (
    <section className="bg-white rounded-2xl border border-[#E2E8F0] p-4 shadow-xs" aria-label="Shop by Category">
      <div className="flex items-center justify-between mb-3">
        <h2 className="text-sm sm:text-base font-bold text-[#0F172A]">Shop by Category</h2>
        <span className="text-[11px] font-medium text-[#64748B]">{list.length} categories</span>
      </div>
      <div className="flex items-center gap-4 overflow-x-auto pb-2 scrollbar-thin">
        {list.map((cat) => {
          const name = typeof cat === 'string' ? cat : cat?.name || 'Category';
          return (
            <button
              key={name}
              type="button"
              onClick={() => onSelectCategory?.(name)}
              className="group flex flex-col items-center gap-2 shrink-0 w-20 sm:w-24 cursor-pointer focus:outline-none"
            >
              <div className="w-16 h-16 sm:w-20 sm:h-20 rounded-full overflow-hidden border-2 border-[#CCFBF1] bg-[#F8FAFC] shadow-xs transition-transform duration-300 group-hover:scale-105 group-hover:border-[#0F766E]">
                <img
                  src={resolveCategoryImage(name)}
                  alt={name}
                  className="w-full h-full object-cover"
                  loading="lazy"
                />
              </div>
              <span className="text-[11px] sm:text-xs font-semibold text-[#334155] group-hover:text-[#0F766E] text-center line-clamp-2 leading-tight">
                {name}
              </span>
            </button>
          );
        })}
      </div>
    </section>
  );
}
