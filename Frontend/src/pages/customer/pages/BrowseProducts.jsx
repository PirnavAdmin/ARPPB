import { useState, useMemo } from 'react';
import { useLocation, useNavigate } from 'react-router-dom';
import { ShoppingBag, ShoppingCart, ArrowUpDown, AlertCircle, RefreshCw, Loader2, SlidersHorizontal, ChevronDown } from 'lucide-react';
import { useCustomer } from '../context/useCustomer';
import { useDebounce } from '../../../hooks/useDebounce';
import { usePagination } from '../../../hooks/usePagination';
import CustomerPageHeader from '../components/CustomerPageHeader';
import CustomerSearch from '../components/CustomerSearch';
import CustomerFilters from '../components/CustomerFilters';
import CustomerProductCard from '../components/CustomerProductCard';
import CustomerProductDetailsModal from '../components/CustomerProductDetailsModal';
import CustomerPagination from '../components/CustomerPagination';
import CustomerEmptyState from '../components/CustomerEmptyState';
import { formatCurrency } from '../../../utils/formatCurrency';

export function BrowseProducts() {
  const location = useLocation();
  const navigate = useNavigate();
  const {
    products,
    categories,
    addToCart,
    cartItemCount,
    cartSubtotal,
    marketplaceLoading,
    marketplaceError,
    loadMarketplaceData,
  } = useCustomer();

  const navState = location.state || {};

  const [searchQuery, setSearchQuery] = useState(navState.initialSearch || '');
  const debouncedSearch = useDebounce(searchQuery, 200);

  const [sellerTypeFilter, setSellerTypeFilter] = useState(navState.initialSellerType || 'All');
  const [productCategory, setProductCategory] = useState(navState.initialCategory || 'All');
  const [minPrice, setMinPrice] = useState('');
  const [maxPrice, setMaxPrice] = useState('');
  const [productLocation, setProductLocation] = useState(navState.initialLocation || 'All');
  const [qualityGrade, setQualityGrade] = useState('All');
  const [availability, setAvailability] = useState('All');
  const [sortBy, setSortBy] = useState(navState.initialSort || 'popular');
  const [isFiltersExpanded, setIsFiltersExpanded] = useState(false);

  const [selectedProduct, setSelectedProduct] = useState(null);
  const [trackedLocationKey, setTrackedLocationKey] = useState(location.key);

  if (location.key !== trackedLocationKey) {
    setTrackedLocationKey(location.key);
    const incoming = location.state;
    if (incoming) {
      if (incoming.initialSearch !== undefined) setSearchQuery(incoming.initialSearch);
      if (incoming.initialCategory !== undefined) setProductCategory(incoming.initialCategory);
      if (incoming.initialLocation !== undefined) setProductLocation(incoming.initialLocation);
      if (incoming.initialSort !== undefined) setSortBy(incoming.initialSort);
    }
  }

  const distinctLocations = useMemo(
    () => Array.from(new Set(products.map((p) => p.location))).sort(),
    [products]
  );

  const distinctGrades = useMemo(
    () => Array.from(new Set(products.map((p) => p.qualityGrade))).sort(),
    [products]
  );

  const filteredAndSortedProducts = useMemo(() => {
    const q = debouncedSearch.trim().toLowerCase();
    const minVal = minPrice !== '' ? Number(minPrice) : null;
    const maxVal = maxPrice !== '' ? Number(maxPrice) : null;

    const list = products.filter((p) => {
      if (sellerTypeFilter !== 'All' && (p.sellerType || 'Vendor') !== sellerTypeFilter) return false;
      if (productCategory !== 'All' && p.category !== productCategory) return false;
      if (productLocation !== 'All' && p.location !== productLocation) return false;
      if (qualityGrade !== 'All' && p.qualityGrade !== qualityGrade) return false;

      if (minVal !== null && Number.isFinite(minVal) && p.price < minVal) return false;
      if (maxVal !== null && Number.isFinite(maxVal) && p.price > maxVal) return false;

      if (availability === 'In Stock' && p.availableQuantity <= 0) return false;
      if (
        availability === 'Low Stock' &&
        (p.availableQuantity <= 0 || p.availableQuantity > 20)
      ) {
        return false;
      }
      if (availability === 'Out of Stock' && p.availableQuantity > 0) return false;

      if (q) {
        const hit = [
          p.name,
          p.category,
          p.sellerName,
          p.sellerType,
          p.location,
          p.qualityGrade,
          p.batchCode,
        ].some((field) => String(field || '').toLowerCase().includes(q));
        if (!hit) return false;
      }

      return true;
    });

    return [...list].sort((a, b) => {
      if (sortBy === 'price_asc') return a.price - b.price;
      if (sortBy === 'price_desc') return b.price - a.price;
      if (sortBy === 'recent') return b.addedDate.localeCompare(a.addedDate);
      if (a.isPopular !== b.isPopular) return a.isPopular ? -1 : 1;
      return b.availableQuantity - a.availableQuantity;
    });
  }, [
    products,
    debouncedSearch,
    sellerTypeFilter,
    productCategory,
    minPrice,
    maxPrice,
    productLocation,
    qualityGrade,
    availability,
    sortBy,
  ]);

  const pagination = usePagination(filteredAndSortedProducts, 9);

  const handleResetAll = () => {
    setSearchQuery('');
    setSellerTypeFilter('All');
    setProductCategory('All');
    setMinPrice('');
    setMaxPrice('');
    setProductLocation('All');
    setQualityGrade('All');
    setAvailability('All');
    setSortBy('popular');
    pagination.goToPage(1);
  };

  const filterConfig = [
    {
      key: 'productCategory',
      label: 'Product Category',
      value: productCategory,
      onChange: (val) => {
        setProductCategory(val);
        pagination.goToPage(1);
      },
      options: [
        { label: 'All Product Categories', value: 'All' },
        ...categories.map((c) => ({ label: c.name, value: c.name })),
      ],
    },
    {
      key: 'productLocation',
      label: 'Location',
      value: productLocation,
      onChange: (val) => {
        setProductLocation(val);
        pagination.goToPage(1);
      },
      options: [
        { label: 'All Locations', value: 'All' },
        ...distinctLocations.map((loc) => ({ label: loc, value: loc })),
      ],
    },
    {
      key: 'qualityGrade',
      label: 'Quality Grade',
      value: qualityGrade,
      onChange: (val) => {
        setQualityGrade(val);
        pagination.goToPage(1);
      },
      options: [
        { label: 'All Grades', value: 'All' },
        ...distinctGrades.map((g) => ({ label: g, value: g })),
      ],
    },
    {
      key: 'availability',
      label: 'Availability',
      value: availability,
      onChange: (val) => {
        setAvailability(val);
        pagination.goToPage(1);
      },
      options: [
        { label: 'All Stock Status', value: 'All' },
        { label: 'In Stock', value: 'In Stock' },
        { label: 'Low Stock (<=20)', value: 'Low Stock' },
        { label: 'Out of Stock', value: 'Out of Stock' },
      ],
    },
  ];

  const hasExtraFilter = Boolean(minPrice !== '' || maxPrice !== '' || searchQuery.trim() || sellerTypeFilter !== 'All');

  const activeFilterCount = useMemo(() => {
    let count = 0;
    if (productCategory !== 'All') count += 1;
    if (productLocation !== 'All') count += 1;
    if (qualityGrade !== 'All') count += 1;
    if (availability !== 'All') count += 1;
    if (minPrice !== '') count += 1;
    if (maxPrice !== '') count += 1;
    return count;
  }, [productCategory, productLocation, qualityGrade, availability, minPrice, maxPrice]);

  const sellerTypeCounts = useMemo(() => {
    const counts = { All: products.length, Farmer: 0, Middleman: 0, Vendor: 0 };
    products.forEach((p) => {
      const st = p.sellerType || 'Vendor';
      counts[st] = (counts[st] || 0) + 1;
    });
    return counts;
  }, [products]);

  return (
    <div className="space-y-2.5 sm:space-y-3">
      <CustomerPageHeader
        title="Browse Raw Agricultural Products"
        subtitle="Explore quality-graded raw grains, pulses, oil seeds, commercial crops, and whole spices available for purchase."
        icon={ShoppingBag}
        badge={`${filteredAndSortedProducts.length} Listings`}
        actions={
          <button
            type="button"
            onClick={() => navigate('/customer/cart')}
            className="inline-flex items-center gap-2 px-4 py-2 rounded-xl text-xs font-bold bg-[#0F766E] text-white hover:bg-[#115E59] transition-colors cursor-pointer shadow-xs"
          >
            <ShoppingCart className="w-4 h-4" />
            <span>
              My Cart ({cartItemCount}) • {formatCurrency(cartSubtotal, false)}
            </span>
          </button>
        }
      />

      {/* Compact Toolbar + Expandable Filter Panel */}
      <section className="bg-white border border-[#E2E8F0] rounded-2xl p-2.5 sm:p-3 shadow-2xs">
        <div className="flex flex-wrap items-center justify-between gap-2">
          <div className="flex-1 min-w-[200px]">
            <CustomerSearch
              value={searchQuery}
              onChange={(val) => {
                setSearchQuery(val);
                pagination.goToPage(1);
              }}
              placeholder="Search products..."
            />
          </div>

          <div className="flex flex-wrap items-center gap-2">
            <button
              type="button"
              onClick={() => setIsFiltersExpanded((prev) => !prev)}
              aria-expanded={isFiltersExpanded}
              className={`h-9 inline-flex items-center gap-1.5 px-3 rounded-lg text-xs font-semibold border transition-colors cursor-pointer ${
                isFiltersExpanded || activeFilterCount > 0
                  ? 'bg-[#CCFBF1]/50 border-[#0F766E] text-[#0F766E]'
                  : 'bg-[#F8FAFC] border-[#E2E8F0] text-[#0F172A] hover:border-[#14B8A6]'
              }`}
            >
              <SlidersHorizontal className="w-3.5 h-3.5" />
              <span>{activeFilterCount > 0 ? `Filters (${activeFilterCount})` : 'Filters'}</span>
              <ChevronDown
                className={`w-3.5 h-3.5 transition-transform duration-200 ${
                  isFiltersExpanded ? 'rotate-180' : ''
                }`}
              />
            </button>

            <div className="inline-flex items-center gap-1.5">
              <ArrowUpDown className="w-3.5 h-3.5 text-[#0F766E] hidden sm:block" />
              <select
                aria-label="Sort products"
                value={sortBy}
                onChange={(e) => {
                  setSortBy(e.target.value);
                  pagination.goToPage(1);
                }}
                className="h-9 px-2.5 text-xs font-semibold bg-[#F8FAFC] border border-[#E2E8F0] rounded-lg text-[#0F172A] focus:outline-none focus:ring-2 focus:ring-[#0F766E]/30 focus:border-[#0F766E] cursor-pointer"
              >
                <option value="popular">Popular Products</option>
                <option value="price_asc">Price: Low to High</option>
                <option value="price_desc">Price: High to Low</option>
                <option value="recent">Recently Added</option>
              </select>
            </div>

            <span className="h-9 inline-flex items-center px-2.5 rounded-lg text-[11px] font-semibold bg-[#CCFBF1] text-[#0F766E] whitespace-nowrap">
              {filteredAndSortedProducts.length} Results
            </span>
          </div>
        </div>

        {/* Expandable Advanced Filter Panel */}
        <div
          className={`overflow-hidden transition-all duration-200 ease-in-out ${
            isFiltersExpanded ? 'max-h-[520px] opacity-100 pt-2.5' : 'max-h-0 opacity-0 pointer-events-none'
          }`}
        >
          <div className="grid grid-cols-1 sm:grid-cols-2 lg:grid-cols-3 xl:grid-cols-6 gap-2.5">
            {filterConfig.map((f) => (
              <div key={f.key}>
                <label className="block text-[11px] font-semibold text-[#64748B] mb-1">
                  {f.label}
                </label>
                <select
                  aria-label={f.label}
                  value={f.value}
                  onChange={(e) => f.onChange(e.target.value)}
                  className="w-full h-9 px-2.5 text-xs bg-[#F8FAFC] border border-[#E2E8F0] rounded-lg text-[#0F172A] focus:outline-none focus:ring-2 focus:ring-[#0F766E]/30 focus:border-[#0F766E] cursor-pointer"
                >
                  {f.options.map((opt) => (
                    <option key={opt.value} value={opt.value}>
                      {opt.label}
                    </option>
                  ))}
                </select>
              </div>
            ))}

            <div>
              <label className="block text-[11px] font-semibold text-[#64748B] mb-1">
                Minimum Price
              </label>
              <input
                type="number"
                min="0"
                value={minPrice}
                onChange={(e) => {
                  setMinPrice(e.target.value);
                  pagination.goToPage(1);
                }}
                placeholder="Min ₹"
                aria-label="Minimum Price"
                className="w-full h-9 px-2.5 text-xs bg-[#F8FAFC] border border-[#E2E8F0] rounded-lg text-[#0F172A] placeholder:text-[#64748B] focus:outline-none focus:ring-2 focus:ring-[#0F766E]/30 focus:border-[#0F766E]"
              />
            </div>

            <div>
              <label className="block text-[11px] font-semibold text-[#64748B] mb-1">
                Maximum Price
              </label>
              <input
                type="number"
                min="0"
                value={maxPrice}
                onChange={(e) => {
                  setMaxPrice(e.target.value);
                  pagination.goToPage(1);
                }}
                placeholder="Max ₹"
                aria-label="Maximum Price"
                className="w-full h-9 px-2.5 text-xs bg-[#F8FAFC] border border-[#E2E8F0] rounded-lg text-[#0F172A] placeholder:text-[#64748B] focus:outline-none focus:ring-2 focus:ring-[#0F766E]/30 focus:border-[#0F766E]"
              />
            </div>
          </div>

          <div className="flex flex-wrap items-center justify-end gap-2 mt-2.5">
            <button
              type="button"
              onClick={handleResetAll}
              className="h-9 px-3.5 text-xs font-semibold rounded-lg border border-[#E2E8F0] bg-white text-[#0F172A] hover:bg-[#F8FAFC] cursor-pointer"
            >
              Reset Filters
            </button>
            <button
              type="button"
              onClick={() => {
                pagination.goToPage(1);
                setIsFiltersExpanded(false);
              }}
              className="h-9 px-4 text-xs font-bold rounded-lg bg-[#0F766E] text-white hover:bg-[#115E59] cursor-pointer shadow-xs"
            >
              Apply Filters
            </button>
          </div>
        </div>
      </section>

      {/* Seller Type Filter Chips */}
      <div className="bg-white border border-[#E2E8F0] rounded-2xl p-2 flex flex-wrap items-center gap-1.5 shadow-2xs">
        {['All', 'Farmer', 'Middleman', 'Vendor'].map((type) => {
          const active = sellerTypeFilter === type;
          return (
            <button
              key={type}
              type="button"
              onClick={() => {
                setSellerTypeFilter(type);
                pagination.goToPage(1);
              }}
              className={`inline-flex items-center gap-2 px-3.5 py-1.5 rounded-xl text-xs font-bold transition-colors cursor-pointer ${
                active
                  ? 'bg-[#0F766E] text-white shadow-xs'
                  : 'text-[#64748B] hover:bg-[#CCFBF1]/50 hover:text-[#0F766E]'
              }`}
            >
              <span>{type === 'All' ? 'All Products' : type}</span>
              <span
                className={`px-1.5 py-0.5 rounded-full text-[10px] ${
                  active ? 'bg-white/20 text-white' : 'bg-[#F8FAFC] text-[#0F172A]'
                }`}
              >
                {sellerTypeCounts[type] || 0}
              </span>
            </button>
          );
        })}
      </div>

      {/* Product Cards Grid */}
      {marketplaceLoading ? (
        <div className="bg-white border border-[#E2E8F0] rounded-2xl p-10 flex items-center justify-center gap-2.5 text-sm text-[#64748B]">
          <Loader2 className="w-5 h-5 animate-spin text-[#0F766E]" />
          <span>Loading marketplace products...</span>
        </div>
      ) : marketplaceError ? (
        <div className="bg-[#FEE2E2] border border-[#DC2626]/20 rounded-2xl p-5 flex flex-col sm:flex-row sm:items-center justify-between gap-3 text-xs text-[#DC2626]">
          <div className="flex items-center gap-2 font-semibold">
            <AlertCircle className="w-4 h-4 shrink-0" />
            <span>{marketplaceError}</span>
          </div>
          <button
            type="button"
            onClick={() => loadMarketplaceData({ force: true })}
            className="inline-flex items-center gap-1.5 px-3 py-1.5 rounded-lg bg-white border border-[#DC2626]/30 text-[#DC2626] font-bold hover:bg-red-50 cursor-pointer shrink-0"
          >
            <RefreshCw className="w-3.5 h-3.5" />
            <span>Retry</span>
          </button>
        </div>
      ) : pagination.paginatedData.length > 0 ? (
        <div className="space-y-4">
          <div className="grid grid-cols-1 md:grid-cols-2 xl:grid-cols-3 gap-5">
            {pagination.paginatedData.map((product) => (
              <CustomerProductCard
                key={product.productKey || product.id}
                product={product}
                onViewDetails={setSelectedProduct}
                onAddToCart={addToCart}
              />
            ))}
          </div>

          <div className="bg-white rounded-xl border border-[#E2E8F0] overflow-hidden shadow-2xs">
            <CustomerPagination
              {...pagination}
              pageSizeOptions={[6, 9, 12, 18]}
            />
          </div>
        </div>
      ) : (
        <CustomerEmptyState
          icon={ShoppingBag}
          title="No Agricultural Products Found"
          description="No products matched your current category, price range, location, grade, or availability filters."
          actionLabel="Reset All Filters"
          onAction={handleResetAll}
        />
      )}

      <CustomerProductDetailsModal
        product={selectedProduct}
        isOpen={Boolean(selectedProduct)}
        onClose={() => setSelectedProduct(null)}
        onAddToCart={addToCart}
      />
    </div>
  );
}

export default BrowseProducts;
