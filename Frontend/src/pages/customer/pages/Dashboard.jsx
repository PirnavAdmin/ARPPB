import { useState, useMemo } from 'react';
import { useNavigate } from 'react-router-dom';
import {
  Search,
  MapPin,
  Package,
  Clock,
  CheckCircle2,
  Wallet,
  ShieldCheck,
  ArrowRight,
  TrendingUp,
  Sparkles,
  Tag,
  Eye,
  X,
  Loader2,
} from 'lucide-react';
import { useCustomer } from '../context/useCustomer';
import CustomerStatCard from '../components/CustomerStatCard';
import CustomerHeroCarousel from '../components/CustomerHeroCarousel';
import ShopByCategory from '../components/ShopByCategory';
import DashboardLiveTracking from '../components/DashboardLiveTracking';

const SHOW_SHOP_BY_CATEGORY = true;
const SHOW_DASHBOARD_LIVE_TRACKING = true;
import CustomerProductCard from '../components/CustomerProductCard';
import CustomerProductDetailsModal from '../components/CustomerProductDetailsModal';
import CustomerOrderTable from '../components/CustomerOrderTable';
import CustomerOrderDetailsModal from '../components/CustomerOrderDetailsModal';
import CustomerStatusBadge from '../components/CustomerStatusBadge';
import CustomerEmptyState from '../components/CustomerEmptyState';
import { formatCurrency } from '../../../utils/formatCurrency';
import { formatDate } from '../../../utils/formatDate';

export function Dashboard() {
  const navigate = useNavigate();
  const {
    customerName,
    products,
    categories,
    orders,
    metrics,
    marketplaceLoading,
    addToCart,
  } = useCustomer();

  const [searchQuery, setSearchQuery] = useState('');
  const [selectedLocation, setSelectedLocation] = useState('All');
  const [selectedProduct, setSelectedProduct] = useState(null);
  const [selectedOrder, setSelectedOrder] = useState(null);

  const locationOptions = useMemo(() => {
    const locs = Array.from(new Set(products.map((p) => p.location))).sort();
    return ['All', ...locs];
  }, [products]);

  const matchingProducts = useMemo(() => {
    const q = searchQuery.trim().toLowerCase();
    return products.filter((p) => {
      if (selectedLocation !== 'All' && p.location !== selectedLocation) {
        return false;
      }
      if (q) {
        return (
          p.name.toLowerCase().includes(q) ||
          p.category.toLowerCase().includes(q) ||
          p.qualityGrade.toLowerCase().includes(q) ||
          p.location.toLowerCase().includes(q)
        );
      }
      return true;
    });
  }, [products, searchQuery, selectedLocation]);

  const popularProducts = useMemo(
    () => matchingProducts.filter((p) => p.isPopular).slice(0, 4),
    [matchingProducts]
  );

  const recentlyAddedProducts = useMemo(
    () =>
      [...matchingProducts]
        .sort((a, b) => {
          const timeA = a.createdAt ? Date.parse(a.createdAt) : NaN;
          const timeB = b.createdAt ? Date.parse(b.createdAt) : NaN;
          if (!Number.isNaN(timeA) && !Number.isNaN(timeB) && timeB !== timeA) {
            return timeB - timeA;
          }
          const dateCmp = String(b.addedDate || '').localeCompare(String(a.addedDate || ''));
          if (dateCmp !== 0) return dateCmp;
          return (Number(b.sellerProductId ?? b.id) || 0) - (Number(a.sellerProductId ?? a.id) || 0);
        })
        .slice(0, 4),
    [matchingProducts]
  );

  const bestPriceProducts = useMemo(
    () => matchingProducts.filter((p) => p.isBestPrice).slice(0, 4),
    [matchingProducts]
  );

  const categoryCounts = useMemo(() => {
    const counts = {};
    products.forEach((p) => {
      counts[p.category] = (counts[p.category] || 0) + 1;
    });
    return counts;
  }, [products]);

  const recentOrdersColumns = [
    {
      key: 'id',
      label: 'Order ID',
      align: 'left',
      widthClass: 'w-[17%]',
      render: (row) => (
        <div className="min-w-0">
          <span className="font-bold text-[#0F766E] block truncate" title={row.id}>{row.id}</span>
        </div>
      ),
    },
    {
      key: 'orderDate',
      label: 'Order Date',
      align: 'left',
      widthClass: 'w-[12%]',
      render: (row) => <span className="text-xs whitespace-nowrap">{formatDate(row.orderDate)}</span>,
    },
    {
      key: 'product',
      label: 'Product',
      align: 'left',
      widthClass: 'w-[19%]',
      render: (row) => (
        <div className="min-w-0">
          <span className="font-semibold text-[#0F172A] block truncate">{row.product}</span>
          <span className="text-[11px] text-[#64748B] block truncate">{row.category}</span>
        </div>
      ),
    },
    {
      key: 'quantity',
      label: 'Quantity',
      align: 'center',
      widthClass: 'w-[13%]',
      render: (row) => (
        <span className="font-semibold whitespace-nowrap">
          {row.quantity} {row.unit}
        </span>
      ),
    },
    {
      key: 'totalAmount',
      label: 'Total Amount',
      align: 'right',
      widthClass: 'w-[12%]',
      render: (row) => (
        <span className="font-bold text-[#0F766E] tabular-nums whitespace-nowrap">
          {formatCurrency(row.totalAmount)}
        </span>
      ),
    },
    {
      key: 'orderStatus',
      label: 'Order Status',
      align: 'center',
      widthClass: 'w-[18%]',
      render: (row) => (
        <div className="flex justify-center min-w-0 whitespace-normal">
          <CustomerStatusBadge status={row.orderStatus} size="xs" />
        </div>
      ),
    },
    {
      key: 'actions',
      label: 'Action',
      align: 'center',
      widthClass: 'w-[9%]',
      render: (row) => (
        <div className="flex justify-center">
          <button
            type="button"
            onClick={() => setSelectedOrder(row)}
            className="w-[76px] h-8 inline-flex items-center justify-center gap-1.5 px-2.5 text-xs font-semibold rounded-lg bg-[#CCFBF1] text-[#0F766E] border border-[#14B8A6]/30 hover:bg-[#0F766E] hover:text-white transition-colors cursor-pointer"
          >
            <Eye className="w-3.5 h-3.5 shrink-0" />
            <span>View</span>
          </button>
        </div>
      ),
    },
  ];

  return (
    <div className="space-y-4">
      {/* Premium Agricultural Auto-Scrolling Hero Carousel + Stationary Search Bar */}
      <CustomerHeroCarousel
        customerName={customerName}
        onBrowseCategory={(category) =>
          navigate('/customer/products', {
            state: { initialCategory: category },
          })
        }
        searchBar={
          <div className="flex flex-col md:flex-row items-stretch md:items-center gap-2">
            <div className="relative flex-1">
              <Search className="w-3.5 h-3.5 text-[#64748B] absolute left-3 top-1/2 -translate-y-1/2 pointer-events-none" />
              <input
                type="text"
                value={searchQuery}
                onChange={(e) => setSearchQuery(e.target.value)}
                placeholder="Search raw agricultural products, categories, locations..."
                aria-label="Search raw agricultural products"
                className="w-full pl-8 pr-8 py-1.5 text-xs bg-[#F8FAFC] border border-[#E2E8F0] rounded-lg text-[#0F172A] placeholder:text-[#64748B] focus:outline-none focus:ring-2 focus:ring-[#0F766E]/30 focus:border-[#0F766E]"
              />
              {searchQuery && (
                <button
                  type="button"
                  onClick={() => setSearchQuery('')}
                  aria-label="Clear product search"
                  className="absolute right-2.5 top-1/2 -translate-y-1/2 text-[#64748B] hover:text-[#0F172A] cursor-pointer"
                >
                  <X className="w-3.5 h-3.5" />
                </button>
              )}
            </div>

            <div className="relative md:w-56">
              <MapPin className="w-4 h-4 text-[#0F766E] absolute left-3 top-1/2 -translate-y-1/2 pointer-events-none" />
              <select
                aria-label="Filter by location"
                value={selectedLocation}
                onChange={(e) => setSelectedLocation(e.target.value)}
                className="w-full pl-9 pr-3 py-2 text-xs sm:text-sm bg-[#F8FAFC] border border-[#E2E8F0] rounded-lg text-[#0F172A] font-medium focus:outline-none focus:ring-2 focus:ring-[#0F766E]/30 focus:border-[#0F766E] cursor-pointer"
              >
                {locationOptions.map((loc) => (
                  <option key={loc} value={loc}>
                    {loc === 'All' ? 'All Locations' : loc}
                  </option>
                ))}
              </select>
            </div>

            <button
              type="button"
              onClick={() =>
                navigate('/customer/products', {
                  state: {
                    initialSearch: searchQuery,
                    initialLocation: selectedLocation,
                  },
                })
              }
              className="inline-flex items-center justify-center gap-1.5 px-4 py-2 rounded-lg text-xs font-bold bg-[#0F766E] text-white hover:bg-[#115E59] transition-colors cursor-pointer shrink-0"
            >
              <Search className="w-3.5 h-3.5" />
              <span>Find Products</span>
            </button>
          </div>
        }
      />

      {/* 5 Summary KPI Cards */}
      <section className="grid grid-cols-1 sm:grid-cols-2 lg:grid-cols-3 xl:grid-cols-5 gap-3">
        <CustomerStatCard
          title="Total Orders"
          value={metrics.totalOrders}
          description="All orders placed"
          icon={Package}
          onClick={() => navigate('/customer/orders')}
        />
        <CustomerStatCard
          title="Active Orders"
          value={metrics.activeOrders}
          description="New through Delivered"
          icon={Clock}
          onClick={() => navigate('/customer/orders')}
        />
        <CustomerStatCard
          title="Completed Orders"
          value={metrics.completedOrders}
          description="Delivered & finalized"
          icon={CheckCircle2}
          onClick={() => navigate('/customer/purchase-history')}
        />
        <CustomerStatCard
          title="Total Purchase Value"
          value={formatCurrency(metrics.totalPurchaseValue, false)}
          description="Confirmed & completed value"
          icon={Wallet}
          onClick={() => navigate('/customer/purchase-history')}
        />
        <CustomerStatCard
          title="Pending Confirmations"
          value={metrics.pendingConfirmations}
          description="Awaiting customer OTP"
          icon={ShieldCheck}
          onClick={() => navigate('/customer/confirmations')}
        />
      </section>

      {SHOW_SHOP_BY_CATEGORY && (
        <ShopByCategory
          categories={categories}
          onSelectCategory={(cat) =>
            navigate('/customer/products', {
              state: { initialCategory: cat },
            })
          }
        />
      )}

      {SHOW_DASHBOARD_LIVE_TRACKING && (
        <DashboardLiveTracking
          orders={orders}
          onTrackOrder={(order) => setSelectedOrder(order)}
        />
      )}

      {/* Popular Products (Raw Agricultural Products Only) */}
      <section className="bg-white rounded-xl border border-[#E2E8F0] p-4 sm:p-5 shadow-2xs space-y-3">
        <div className="flex flex-wrap items-center justify-between gap-3 pb-3 border-b border-[#E2E8F0]">
          <div className="flex items-center gap-2.5">
            <div className="w-9 h-9 rounded-xl bg-[#CCFBF1] text-[#0F766E] flex items-center justify-center">
              <TrendingUp className="w-5 h-5" />
            </div>
            <div>
              <h2 className="text-base sm:text-lg font-bold text-[#0F172A]">Popular Products</h2>
              <p className="text-xs text-[#64748B]">
                High-demand raw agricultural harvests and oilseeds in stock
              </p>
            </div>
          </div>
          <button
            type="button"
            onClick={() => navigate('/customer/products', { state: { initialSort: 'popular' } })}
            className="inline-flex items-center gap-1 text-xs font-bold text-[#0F766E] hover:underline cursor-pointer"
          >
            <span>View All Products</span>
            <ArrowRight className="w-3.5 h-3.5" />
          </button>
        </div>

        {popularProducts.length > 0 ? (
          <div className="grid grid-cols-1 md:grid-cols-2 xl:grid-cols-4 gap-3.5">
            {popularProducts.map((product) => (
              <CustomerProductCard
                key={product.productKey || product.id}
                product={product}
                compact
                onViewDetails={setSelectedProduct}
                onAddToCart={addToCart}
              />
            ))}
          </div>
        ) : marketplaceLoading ? (
          <div className="py-10 flex items-center justify-center gap-2 text-xs text-[#64748B]">
            <Loader2 className="w-4 h-4 animate-spin text-[#0F766E]" />
            <span>Loading fresh marketplace products...</span>
          </div>
        ) : (
          <CustomerEmptyState
            title="No Popular Products Match Search"
            description="Try clearing your Dashboard search or changing location filter."
            actionLabel="Clear Filters"
            onAction={() => {
              setSearchQuery('');
              setSelectedLocation('All');
            }}
          />
        )}
      </section>

      {/* Recently Added Products */}
      <section className="bg-white rounded-2xl border border-[#E2E8F0] p-5 sm:p-6 shadow-2xs space-y-4">
        <div className="flex flex-wrap items-center justify-between gap-3 pb-3 border-b border-[#E2E8F0]">
          <div className="flex items-center gap-2.5">
            <div className="w-9 h-9 rounded-xl bg-[#CCFBF1] text-[#0F766E] flex items-center justify-center">
              <Sparkles className="w-5 h-5" />
            </div>
            <div>
              <h2 className="text-base sm:text-lg font-bold text-[#0F172A]">Recently Added Products</h2>
              <p className="text-xs text-[#64748B]">
                Fresh raw harvest arrivals listed this week
              </p>
            </div>
          </div>
          <button
            type="button"
            onClick={() => navigate('/customer/products', { state: { initialSort: 'recent' } })}
            className="inline-flex items-center gap-1 text-xs font-bold text-[#0F766E] hover:underline cursor-pointer"
          >
            <span>See New Arrivals</span>
            <ArrowRight className="w-3.5 h-3.5" />
          </button>
        </div>

        {recentlyAddedProducts.length > 0 ? (
          <div className="grid grid-cols-1 md:grid-cols-2 xl:grid-cols-4 gap-3.5">
            {recentlyAddedProducts.map((product) => (
              <CustomerProductCard
                key={product.productKey || product.id}
                product={product}
                compact
                onViewDetails={setSelectedProduct}
                onAddToCart={addToCart}
              />
            ))}
          </div>
        ) : (
          <CustomerEmptyState
            title="No Recent Arrivals Match Search"
            description="Adjust your Dashboard search or location filter to see recent harvests."
          />
        )}
      </section>

      {/* Best Price Products */}
      <section className="bg-white rounded-2xl border border-[#E2E8F0] p-5 sm:p-6 shadow-2xs space-y-4">
        <div className="flex flex-wrap items-center justify-between gap-3 pb-3 border-b border-[#E2E8F0]">
          <div className="flex items-center gap-2.5">
            <div className="w-9 h-9 rounded-xl bg-[#CCFBF1] text-[#0F766E] flex items-center justify-center">
              <Tag className="w-5 h-5" />
            </div>
            <div>
              <h2 className="text-base sm:text-lg font-bold text-[#0F172A]">Best Price Products</h2>
              <p className="text-xs text-[#64748B]">
                Competitive raw crop rates available for immediate purchase
              </p>
            </div>
          </div>
          <button
            type="button"
            onClick={() => navigate('/customer/products', { state: { initialSort: 'price_asc' } })}
            className="inline-flex items-center gap-1 text-xs font-bold text-[#0F766E] hover:underline cursor-pointer"
          >
            <span>Compare Lowest Prices</span>
            <ArrowRight className="w-3.5 h-3.5" />
          </button>
        </div>

        {bestPriceProducts.length > 0 ? (
          <div className="grid grid-cols-1 md:grid-cols-2 xl:grid-cols-4 gap-3.5">
            {bestPriceProducts.map((product) => (
              <CustomerProductCard
                key={product.productKey || product.id}
                product={product}
                compact
                onViewDetails={setSelectedProduct}
                onAddToCart={addToCart}
              />
            ))}
          </div>
        ) : (
          <CustomerEmptyState
            title="No Best Price Lots Match Search"
            description="Adjust your Dashboard search or location filter to compare prices."
          />
        )}
      </section>

      {/* Recent Orders */}
      <section className="bg-white rounded-2xl border border-[#E2E8F0] p-5 sm:p-6 shadow-2xs space-y-4">
        <div className="flex flex-wrap items-center justify-between gap-3">
          <div>
            <h2 className="text-base sm:text-lg font-bold text-[#0F172A]">Recent Orders</h2>
            <p className="text-xs text-[#64748B]">
              Latest purchase orders and current fulfilment status
            </p>
          </div>
          <button
            type="button"
            onClick={() => navigate('/customer/orders')}
            className="inline-flex items-center gap-1 text-xs font-bold text-[#0F766E] hover:underline cursor-pointer"
          >
            <span>Manage All Orders</span>
            <ArrowRight className="w-3.5 h-3.5" />
          </button>
        </div>

        {orders.length === 0 ? (
          <div className="py-6 text-center space-y-2">
            <p className="text-sm font-semibold text-[#0F172A]">You haven&apos;t placed any orders yet.</p>
            <p className="text-xs text-[#64748B]">Explore fresh agricultural products and place your first order.</p>
            <button
              type="button"
              onClick={() => navigate('/customer/products')}
              className="mt-1 inline-flex items-center gap-1.5 px-3.5 py-2 rounded-lg bg-[#0F766E] text-white hover:bg-[#115E59] text-xs font-bold transition-colors cursor-pointer"
            >
              <span>Browse Products</span>
              <ArrowRight className="w-3.5 h-3.5" />
            </button>
          </div>
        ) : (
          <CustomerOrderTable
            columns={recentOrdersColumns}
            data={orders.slice(0, 5)}
            rowKey="id"
            tableClassName="table-fixed min-w-[960px]"
            enablePagination={false}
          />
        )}
      </section>

      <CustomerProductDetailsModal
        product={selectedProduct}
        isOpen={Boolean(selectedProduct)}
        onClose={() => setSelectedProduct(null)}
        onAddToCart={addToCart}
      />

      <CustomerOrderDetailsModal
        order={selectedOrder}
        isOpen={Boolean(selectedOrder)}
        onClose={() => setSelectedOrder(null)}
      />
    </div>
  );
}

export default Dashboard;
