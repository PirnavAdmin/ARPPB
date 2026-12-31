import { useCallback, useEffect, useMemo, useState } from 'react';
import {
  LayoutDashboard,
  Sprout,
  Boxes,
  CheckCircle2,
  TrendingUp,
  CreditCard,
  ShieldCheck,
  Plus,
  ArrowRight,
  Search,
  Building2,
  Users,
  ShoppingBag,
  RefreshCw,
  MapPin,
  Receipt,
  Eye,
  ChevronLeft,
  ChevronRight,
} from 'lucide-react';
import { toast } from 'sonner';
import { useFarmer } from '../context/FarmerContext';
import FarmerPageHeader from '../components/FarmerPageHeader';
import FarmerStatCard from '../components/FarmerStatCard';
import { formatCurrency, formatDate, buyerCategoryStyles } from '../utils/farmerHelpers';
import { fetchFarmerMarketPricesApi } from '../../../services/farmerMarketPriceService';

const formatQuantitiesByUnit = (crops, field) => {
  const totals = new Map();
  crops.forEach((crop) => {
    const rawUnit = crop.unit || 'Quintals';
    const unit = /^quintal/i.test(rawUnit)
      ? 'qtl'
      : /^kilogram/i.test(rawUnit)
        ? 'kg'
        : rawUnit;
    totals.set(unit, (totals.get(unit) || 0) + (Number(crop[field]) || 0));
  });
  const nonZero = Array.from(totals).filter(([, quantity]) => quantity > 0);
  if (!nonZero.length) return '0';
  return nonZero
    .map(([unit, quantity]) =>
      `${new Intl.NumberFormat('en-IN', { maximumFractionDigits: 2 }).format(quantity)} ${unit}`
    )
    .join(', ');
};

export default function FarmerDashboard() {
  const {
    crops,
    sales,
    otpRequests,
    searchQuery,
    navigateTo,
    setSelectedTransaction,
    profile,
    isCropsLoading,
    cropsError,
    refreshCrops,
    isSalesLoading,
    salesError,
    refreshSales,
    isOtpLoading,
    otpError,
    refreshOtpRequests,
  } = useFarmer();

  const [activeChartMetric, setActiveChartMetric] = useState('value'); // 'value' or 'orders'
  const [kpiPage, setKpiPage] = useState(0);
  const [dashboardNow] = useState(() => new Date());
  const [lastRefreshed, setLastRefreshed] = useState(null);
  const [isRefreshing, setIsRefreshing] = useState(false);
  const [marketPrices, setMarketPrices] = useState([]);
  const [marketPricesError, setMarketPricesError] = useState('');
  const [isMarketPricesLoading, setIsMarketPricesLoading] = useState(false);

  const loadMarketPrices = useCallback(async () => {
    setIsMarketPricesLoading(true);
    setMarketPricesError('');
    try {
      const fallbackState = (profile?.state || '').trim();
      const indianStates = [
        'Andhra Pradesh', 'Arunachal Pradesh', 'Assam', 'Bihar', 'Chhattisgarh',
        'Goa', 'Gujarat', 'Haryana', 'Himachal Pradesh', 'Jharkhand', 'Karnataka',
        'Kerala', 'Madhya Pradesh', 'Maharashtra', 'Manipur', 'Meghalaya', 'Mizoram',
        'Nagaland', 'Odisha', 'Punjab', 'Rajasthan', 'Sikkim', 'Tamil Nadu',
        'Telangana', 'Tripura', 'Uttar Pradesh', 'Uttarakhand', 'West Bengal', 'Delhi',
      ];
      const extractState = (loc) => {
        const text = String(loc || '').toLowerCase();
        return indianStates.find((s) => text.includes(s.toLowerCase())) || '';
      };

      const uniqueCrops = [];
      const seenNames = new Set();
      (crops || []).forEach((c) => {
        const name = String(c.name || '').trim();
        if (name && !seenNames.has(name.toLowerCase())) {
          seenNames.add(name.toLowerCase());
          uniqueCrops.push({
            name,
            state: extractState(c.storageLocation) || fallbackState,
            district: String(c.district || '').trim(),
          });
        }
      });

      let prices = [];
      if (uniqueCrops.length > 0) {
        const results = await Promise.all(
          uniqueCrops.slice(0, 3).map(async (c) => {
            const list = await fetchFarmerMarketPricesApi({
              ...(c.state ? { state: c.state } : {}),
              search: c.name,
              limit: 5,
            }).catch(() => []);
            if (c.district && list.length > 1) {
              const distLower = c.district.toLowerCase();
              const distMatch = list.find((p) =>
                String(p.mandi || p.district || '').toLowerCase().includes(distLower)
              );
              if (distMatch) return [distMatch];
            }
            return list.slice(0, 2);
          })
        );
        const seen = new Set();
        prices = results
          .flat()
          .filter((item) => {
            const key = item?.id ?? `${item?.crop}-${item?.mandi}`;
            if (seen.has(key)) return false;
            seen.add(key);
            return true;
          })
          .slice(0, 3);
      }

      const primaryState = uniqueCrops[0]?.state || fallbackState;
      if (prices.length === 0) {
        prices = await fetchFarmerMarketPricesApi({
          ...(primaryState ? { state: primaryState } : {}),
          limit: 3,
        });
      }

      setMarketPrices(prices);
      return prices;
    } catch (error) {
      setMarketPricesError(error.message);
      return null;
    } finally {
      setIsMarketPricesLoading(false);
    }
  }, [crops, profile?.state]);

  useEffect(() => {
    loadMarketPrices();
  }, [loadMarketPrices]);

  // Summary Metrics Calculated in Real-Time
  const totalCropTypes = crops.length;
  const confirmedSales = useMemo(
    () => sales.filter((sale) => sale.transactionStatus === 'Confirmed'),
    [sales]
  );
  const totalSalesAmount = useMemo(
    () =>
      confirmedSales.reduce((sum, sale) => sum + (Number(sale.totalAmount) || 0), 0),
    [confirmedSales]
  );
  const expectedReceivables = useMemo(
    () => confirmedSales
      .filter((sale) => !/paid|settled|received/i.test(sale.paymentStatus || ''))
      .reduce((sum, sale) => sum + (Number(sale.totalAmount) || 0), 0),
    [confirmedSales]
  );
  const pendingOtpList = useMemo(
    () => otpRequests.filter((o) => o.otpStatus === 'Pending'),
    [otpRequests]
  );
  const availableStockLabel = useMemo(
    () => formatQuantitiesByUnit(crops, 'availableQuantity'),
    [crops]
  );
  const soldQuantityLabel = useMemo(
    () => formatQuantitiesByUnit(crops, 'soldQuantity'),
    [crops]
  );

  const searchTerm = (searchQuery || '').trim().toLowerCase();

  // Recent Sales (latest 5)
  const recentSales = useMemo(() => {
    if (!searchTerm) return sales.slice(0, 5);

    return sales.filter((item) => {
      const haystack = [
        item.id,
        item.cropName,
        item.buyerName,
        item.buyerCategory,
        item.transactionStatus,
        item.otpStatus,
      ]
        .join(' ')
        .toLowerCase();

      return haystack.includes(searchTerm);
    });
  }, [sales, searchTerm]);

  const monthlyData = useMemo(() => {
    const now = dashboardNow;
    const months = Array.from({ length: 6 }, (_, index) =>
      new Date(now.getFullYear(), now.getMonth() - 5 + index, 1)
    );
    const totals = new Map(
      months.map((date) => [
        `${date.getFullYear()}-${date.getMonth()}`,
        { month: date.toLocaleString('en-IN', { month: 'short' }), orders: 0, amount: 0 },
      ])
    );

    confirmedSales.forEach((sale) => {
      const rawDate = sale.date || sale.createdAt || sale.saleDate;
      const date = rawDate ? new Date(rawDate) : null;
      if (!date || Number.isNaN(date.getTime())) return;
      const month = totals.get(`${date.getFullYear()}-${date.getMonth()}`);
      if (!month) return;
      month.orders += 1;
      month.amount += Number(sale.totalAmount) || 0;
    });

    return Array.from(totals.values()).map((month) => ({
      ...month,
      value: month.amount / 100000,
    }));
  }, [confirmedSales, dashboardNow]);
  const maxMonthlyValue = Math.max(0.1, ...monthlyData.map((month) => month.value));
  const maxMonthlyOrders = Math.max(1, ...monthlyData.map((month) => month.orders));

  const cropSalesBreakdown = useMemo(() => {
    const groups = new Map(
      crops.map((crop) => [
        crop.name,
        { name: crop.name, qty: Number(crop.soldQuantity) || 0, unit: crop.unit || 'Quintals', value: 0 },
      ])
    );

    confirmedSales.forEach((sale) => {
      const saleCropName = sale.cropName || 'Other';
      const cropName = crops.find(
        (crop) =>
          crop.name.toLowerCase() === saleCropName.toLowerCase() ||
          crop.name.toLowerCase().includes(saleCropName.toLowerCase()) ||
          saleCropName.toLowerCase().includes(crop.name.toLowerCase())
      )?.name || saleCropName;
      const crop = groups.get(cropName) || { name: cropName, qty: 0, unit: sale.unit || 'Quintals', value: 0 };
      if (!groups.has(cropName)) crop.qty += Number(sale.quantity) || 0;
      crop.value += Number(sale.totalAmount) || 0;
      groups.set(cropName, crop);
    });

    const colors = ['#0F766E', '#D97706', '#0284C7', '#EAB308', '#DC2626'];
    const rows = Array.from(groups.values())
      .sort((a, b) => b.value - a.value || b.qty - a.qty);
    const total = rows.reduce((sum, crop) => sum + crop.value, 0);

    return rows.map((crop, index) => ({
      ...crop,
      pct: total > 0 ? Math.round((crop.value / total) * 100) : 0,
      color: colors[index % colors.length],
    }));
  }, [crops, confirmedSales]);

  const buyerDistribution = useMemo(() => {
    const definitions = [
      { category: 'Middleman', color: '#0284C7', icon: Users },
      { category: 'Vendor', color: '#7C3AED', icon: Building2 },
      { category: 'Customer', color: '#16A34A', icon: ShoppingBag },
    ];
    const groups = definitions.map((item) => ({ ...item, count: 0, amount: 0 }));

    confirmedSales.forEach((sale) => {
      const group = groups.find((item) =>
        String(sale.buyerCategory || '').toLowerCase().includes(item.category.toLowerCase())
      );
      if (group) {
        group.count += 1;
        group.amount += Number(sale.totalAmount) || 0;
      }
    });

    const total = groups.reduce((sum, item) => sum + item.amount, 0);
    return groups.map((item) => ({
      ...item,
      share: total > 0 ? Math.round((item.amount / total) * 100) : 0,
    }));
  }, [confirmedSales]);

  const paymentBreakdown = useMemo(() => {
    const groups = [
      { label: 'Expected', color: '#D97706', amount: 0 },
      { label: 'Received & Settled', color: '#16A34A', amount: 0 },
      { label: 'Delayed', color: '#DC2626', amount: 0 },
    ];

    confirmedSales.forEach((sale) => {
      const status = String(sale.paymentStatus || '').toLowerCase();
      const group = /paid|settled|received/.test(status)
        ? groups[1]
        : /delay|overdue/.test(status)
        ? groups[2]
        : groups[0];
      group.amount += Number(sale.totalAmount) || 0;
    });

    const total = groups.reduce((sum, item) => sum + item.amount, 0);
    return groups.map((item) => ({
      ...item,
      pct: total > 0 ? Math.round((item.amount / total) * 100) : 0,
    }));
  }, [confirmedSales]);

  const handleRefresh = async () => {
    setIsRefreshing(true);
    try {
      const results = await Promise.all([
        refreshCrops(),
        refreshSales(),
        refreshOtpRequests(),
        loadMarketPrices(),
      ]);

      if (results.every((result) => result !== null)) {
        setLastRefreshed(new Date());
        toast.success('Dashboard data refreshed from the server.');
      } else {
        toast.error('Some dashboard data could not be refreshed. Check the sync status below.');
      }
    } catch (error) {
      toast.error(error?.message || 'Dashboard data could not be refreshed.');
    } finally {
      setIsRefreshing(false);
    }
  };

  return (
    <div className="space-y-6">
      {/* Search notification banner if filtered */}
      {searchTerm && (
        <div className="bg-[#CCFBF1]/40 border border-[#0F766E]/20 rounded-xl p-3 px-4 flex items-center justify-between text-xs font-semibold text-[#0F766E]">
          <span className="flex items-center gap-1.5">
            <Search className="w-3.5 h-3.5" />
            Showing search results for &quot;<strong className="text-slate-900">{searchQuery}</strong>&quot;
          </span>
          <span className="text-slate-500">
            {recentSales.length} match{recentSales.length === 1 ? '' : 'es'} found
          </span>
        </div>
      )}

      {/* Page Header (Matches VendorPageHeader & CustomerPageHeader) */}
      <FarmerPageHeader
        title="Farmer Dashboard"
        subtitle="Overview of crop stock, sales, pending dispatch verification, and mandi prices."
        icon={LayoutDashboard}
        badge="Farmer Operations Overview"
        actions={
          <div className="flex flex-wrap items-center gap-2.5">
            <button
              type="button"
              onClick={() => navigateTo('sell')}
              className="inline-flex items-center justify-center gap-2 h-9 px-4 rounded-xl text-xs font-semibold bg-[#0F766E] text-white hover:bg-[#115E59] transition-all duration-200 cursor-pointer shadow-xs"
            >
              <Plus className="w-3.5 h-3.5 stroke-[2] shrink-0" />
              <span>Create Sale Order</span>
            </button>
            <button
              type="button"
              onClick={() => navigateTo('prices')}
              className="inline-flex items-center justify-center gap-2 h-9 px-3.5 rounded-xl text-xs font-semibold bg-[#CCFBF1] text-[#0F766E] border border-[#14B8A6]/30 hover:bg-[#115E59] hover:text-white transition-all duration-200 cursor-pointer shadow-2xs"
            >
              <TrendingUp className="w-3.5 h-3.5 stroke-[2] shrink-0" />
              <span>Mandi Prices</span>
            </button>
            <button
              type="button"
              onClick={handleRefresh}
              disabled={isRefreshing}
              className="inline-flex items-center justify-center gap-2 h-9 px-3.5 rounded-xl text-xs font-semibold bg-white text-[#0F766E] border border-[#E2E8F0] hover:bg-slate-50 transition-all duration-200 cursor-pointer shadow-2xs"
            >
              <RefreshCw className={`w-3.5 h-3.5 stroke-[2] shrink-0 ${isRefreshing ? 'animate-spin' : ''}`} />
              <span>{isRefreshing ? 'Syncing...' : 'Refresh data'}</span>
            </button>
          </div>
        }
      />

      {(cropsError || salesError || otpError || marketPricesError) && (
        <div className="rounded-xl border border-amber-200 bg-amber-50 p-3 text-xs text-amber-800">
          Some data could not sync with the server. Cached data may be shown.
          <ul className="mt-1 list-disc pl-5">
            {[cropsError, salesError, otpError, marketPricesError].filter(Boolean).map((error, index) => (
              <li key={`${index}-${error}`}>{error}</li>
            ))}
          </ul>
        </div>
      )}

      {/* Business & Farm Info Bar (Matches Vendor & Middleman info bars) */}
      <div className="bg-white rounded-2xl border border-[#E2E8F0] px-5 py-3.5 flex flex-wrap items-center justify-between gap-4 text-xs text-[#64748B] shadow-xs">
        <div className="flex flex-wrap items-center gap-4 sm:gap-5">
          <div className="inline-flex items-center gap-2">
            <span className="w-7 h-7 rounded-lg bg-[#CCFBF1] text-[#0F766E] flex items-center justify-center shrink-0">
              <Building2 className="w-4 h-4 stroke-[2]" />
            </span>
            <span className="font-bold text-sm text-[#0F766E]">
              {profile.farmName || 'Farm name not added'}
            </span>
          </div>

          <span className="hidden sm:inline-block h-4 w-px bg-[#E2E8F0]" aria-hidden="true" />

          <div className="inline-flex items-center gap-2">
            <span className="w-7 h-7 rounded-lg bg-[#F8FAFC] text-[#0F766E] border border-[#E2E8F0] flex items-center justify-center shrink-0">
              <MapPin className="w-3.5 h-3.5 stroke-[2]" />
            </span>
            <span>
              Village / Mandal:{' '}
              <strong className="font-semibold text-[#0F172A]">
                {[profile.village, profile.mandal, profile.district].filter(Boolean).join(', ') || 'Location not added'}
              </strong>
            </span>
          </div>
        </div>

        <div className="inline-flex items-center gap-2 px-3 py-1 rounded-full bg-[#F8FAFC] border border-[#E2E8F0] text-xs font-medium text-[#64748B]">
          <span className={`w-2 h-2 rounded-full ${isCropsLoading || isSalesLoading || isOtpLoading || isMarketPricesLoading ? 'bg-amber-500' : 'bg-[#16A34A]'}`} aria-hidden="true" />
          <span>
            {isCropsLoading || isSalesLoading || isOtpLoading || isMarketPricesLoading
              ? 'Syncing dashboard data'
              : lastRefreshed
              ? `Last refreshed: ${lastRefreshed.toLocaleTimeString('en-IN')}`
              : 'Use Refresh data to sync latest records'}
          </span>
        </div>
      </div>

      <div>
        <div className="mb-3">
          <h3 className="text-sm font-bold text-[#0F172A]">Farm overview</h3>
          <p className="text-xs text-[#64748B] mt-0.5">Key inventory, sales and verification figures from your records</p>
        </div>
        <div className="relative flex items-center gap-3">
          {kpiPage > 0 && (
            <button
              type="button"
              onClick={() => setKpiPage(0)}
              className="hidden xl:flex w-9 h-9 rounded-full bg-white border border-slate-200 shadow-sm items-center justify-center text-slate-600 hover:text-[#0F766E] hover:border-[#0F766E]/40 transition-colors cursor-pointer shrink-0"
              aria-label="Previous metrics"
            >
              <ChevronLeft className="w-4 h-4" />
            </button>
          )}
          <div className="flex-1 grid grid-cols-1 sm:grid-cols-2 lg:grid-cols-3 xl:grid-cols-5 gap-4">
            {kpiPage === 0 ? (
              <>
                <FarmerStatCard
                  title="Total Crops"
                  value={`${totalCropTypes} Types`}
                  subtitle="Registered crops"
                  icon={Sprout}
                  onClick={() => navigateTo('crops')}
                />
                <FarmerStatCard
                  title="Available Stock"
                  value={availableStockLabel}
                  subtitle="Ready for dispatch"
                  icon={Boxes}
                  onClick={() => navigateTo('crops')}
                />
                <FarmerStatCard
                  title="Quantity Sold"
                  value={soldQuantityLabel}
                  subtitle="Recorded crop quantities"
                  icon={CheckCircle2}
                  onClick={() => navigateTo('sales')}
                />
                <FarmerStatCard
                  title="Gross Sales"
                  value={formatCurrency(totalSalesAmount)}
                  subtitle="Total confirmed sales"
                  icon={TrendingUp}
                  onClick={() => navigateTo('sales')}
                />
                <FarmerStatCard
                  title="Receivables"
                  value={formatCurrency(expectedReceivables)}
                  subtitle="Pending settlement"
                  icon={CreditCard}
                  onClick={() => navigateTo('sales')}
                />
                <div className="xl:hidden">
                  <FarmerStatCard
                    title="Buyer OTP Pending"
                    value={`${pendingOtpList.length} Pending`}
                    subtitle="Awaiting authorization"
                    icon={ShieldCheck}
                    trend={pendingOtpList.length > 0 ? { value: 'Action needed', direction: 'down' } : null}
                    onClick={() => navigateTo('otp')}
                  />
                </div>
              </>
            ) : (
              <FarmerStatCard
                title="Buyer OTP Pending"
                value={`${pendingOtpList.length} Pending`}
                subtitle="Awaiting authorization"
                icon={ShieldCheck}
                trend={pendingOtpList.length > 0 ? { value: 'Action needed', direction: 'down' } : null}
                onClick={() => navigateTo('otp')}
              />
            )}
          </div>
          {kpiPage === 0 && (
            <button
              type="button"
              onClick={() => setKpiPage(1)}
              className="hidden xl:flex w-9 h-9 rounded-full bg-white border border-slate-200 shadow-sm items-center justify-center text-slate-600 hover:text-[#0F766E] hover:border-[#0F766E]/40 transition-colors cursor-pointer shrink-0"
              aria-label="Next metrics"
            >
              <ChevronRight className="w-4 h-4" />
            </button>
          )}
        </div>
        <div className="hidden xl:flex items-center justify-end gap-2 mt-2 text-xs text-slate-500">
          <span>Primary Metrics – {kpiPage + 1}/2</span>
          <span className={`h-1.5 rounded-full transition-all ${kpiPage === 0 ? 'w-4 bg-[#0F766E]' : 'w-1.5 bg-slate-300'}`} />
          <span className={`h-1.5 rounded-full transition-all ${kpiPage === 1 ? 'w-4 bg-[#0F766E]' : 'w-1.5 bg-slate-300'}`} />
        </div>
      </div>

      {/* Pending OTP Authorization Alert Bar if any */}
      {pendingOtpList.length > 0 && (
        <div className="bg-amber-50/80 border border-amber-200 rounded-2xl p-4 flex flex-col sm:flex-row sm:items-center justify-between gap-3 shadow-xs">
          <div className="flex items-center gap-3">
            <div className="w-9 h-9 rounded-xl bg-amber-100 text-amber-800 flex items-center justify-center shrink-0">
              <ShieldCheck className="w-5 h-5" />
            </div>
            <div>
              <h4 className="text-xs sm:text-sm font-bold text-amber-900">
                {pendingOtpList.length} Buyer OTP Confirmation{pendingOtpList.length > 1 ? 's' : ''} Awaiting Your Verification
              </h4>
              <p className="text-xs text-amber-700 mt-0.5">
                Review buyer requests and confirm dispatch details from your OTP queue.
              </p>
            </div>
          </div>
          <button
            type="button"
            onClick={() => navigateTo('otp')}
            className="inline-flex items-center gap-1.5 px-3.5 py-1.5 rounded-xl bg-amber-600 hover:bg-amber-700 text-white text-xs font-bold transition-colors cursor-pointer shrink-0 self-start sm:self-center"
          >
            <span>Review OTP Queue</span>
            <ArrowRight className="w-3.5 h-3.5" />
          </button>
        </div>
      )}

      <section className="bg-white rounded-2xl border border-[#E2E8F0] p-5 shadow-xs">
        <div className="flex items-center justify-between gap-3 pb-4 border-b border-[#E2E8F0]">
          <div>
            <h3 className="text-sm font-bold text-[#0F766E]">Current Mandi Prices</h3>
            <p className="text-xs text-[#64748B] mt-0.5">Latest rates returned by the market-price service</p>
          </div>
          <button
            type="button"
            onClick={() => navigateTo('prices')}
            className="text-xs text-[#0F766E] font-bold hover:underline cursor-pointer"
          >
            View all prices
          </button>
        </div>
        {marketPrices.length > 0 ? (
          <div className="grid grid-cols-1 md:grid-cols-3 gap-3 pt-4">
            {marketPrices.slice(0, 3).map((price) => (
              <div key={price.id || `${price.commodity}-${price.market}`} className="rounded-xl border border-[#E2E8F0] bg-[#F8FAFC] p-4">
                <div className="flex items-start justify-between gap-2">
                  <div className="min-w-0">
                    <p className="text-sm font-bold text-[#0F172A] truncate">{price.commodity || price.crop}</p>
                    <p className="text-xs text-[#64748B] mt-1 truncate">{price.market} · {price.state}</p>
                  </div>
                  <span className={`text-xs font-bold ${String(price.trend).toLowerCase() === 'down' ? 'text-red-600' : 'text-emerald-700'}`}>
                    {String(price.trend || 'stable').toUpperCase()}
                  </span>
                </div>
                <p className="text-lg font-extrabold text-[#0F766E] mt-3">
                  {formatCurrency(Number(price.modalPrice ?? price.todayPrice) || 0)}
                  <span className="text-xs font-semibold text-[#64748B]"> / {price.unit || 'Quintal'}</span>
                </p>
              </div>
            ))}
          </div>
        ) : (
          <div className="py-5 text-sm text-[#64748B]">
            {isMarketPricesLoading ? 'Loading market rates...' : 'No market rates are available right now. Use Refresh data to retry.'}
          </div>
        )}
      </section>

      {/* Charts & Visual Analytics Section (Grid of 2 Columns) */}
      <div className="grid grid-cols-1 xl:grid-cols-2 gap-6 items-stretch">
        {/* Chart 1: Monthly Sales & Production Performance */}
        <div className="bg-white rounded-2xl border border-[#E2E8F0] p-5 sm:p-6 shadow-xs flex flex-col justify-between xl:h-[400px]">
          <div>
            <div className="flex flex-col sm:flex-row sm:items-center justify-between gap-3 pb-4 border-b border-[#E2E8F0]">
              <div>
                <h3 className="text-sm sm:text-base font-bold text-[#0F766E] tracking-tight">
                  Monthly Confirmed Sales
                </h3>
                <p className="text-xs text-[#64748B] mt-0.5">
                  Revenue and order volume from your confirmed sale records over the last six months
                </p>
              </div>

              <div className="flex items-center gap-1.5 p-1 rounded-xl bg-[#F8FAFC] border border-[#E2E8F0] shrink-0 self-start sm:self-auto">
                <button
                  type="button"
                  onClick={() => setActiveChartMetric('value')}
                  className={`px-3 py-1 rounded-lg text-xs font-bold transition-all cursor-pointer ${
                    activeChartMetric === 'value'
                      ? 'bg-[#0F766E] text-white shadow-xs'
                      : 'text-[#64748B] hover:text-[#0F172A]'
                  }`}
                >
                  Revenue (₹ Lakh)
                </button>
                <button
                  type="button"
                  onClick={() => setActiveChartMetric('orders')}
                  className={`px-3 py-1 rounded-lg text-xs font-bold transition-all cursor-pointer ${
                    activeChartMetric === 'orders'
                      ? 'bg-[#0F766E] text-white shadow-xs'
                      : 'text-[#64748B] hover:text-[#0F172A]'
                  }`}
                >
                  Orders
                </button>
              </div>
            </div>

            {/* Visual Bars Container */}
            <div className="pt-6 pb-2">
              <div className="flex items-end justify-between gap-3 sm:gap-6 h-48 px-2">
                {monthlyData.some((month) => month.orders > 0 || month.value > 0) ? monthlyData.map((d) => {
                  const heightPct =
                    activeChartMetric === 'value'
                      ? Math.round((d.value / maxMonthlyValue) * 100)
                      : Math.round((d.orders / maxMonthlyOrders) * 100);

                  return (
                    <div key={d.month} className="flex-1 flex flex-col items-center gap-2 group h-full justify-end">
                      <div className="text-[11px] font-bold text-[#0F766E] opacity-0 group-hover:opacity-100 transition-opacity">
                        {activeChartMetric === 'value' ? `₹${d.value.toFixed(2)}L` : `${d.orders} order${d.orders === 1 ? '' : 's'}`}
                      </div>
                      <div
                        style={{ height: `${heightPct > 0 ? Math.max(12, heightPct) : 0}%` }}
                        className="w-full max-w-[42px] rounded-t-xl bg-gradient-to-t from-[#0F766E] to-[#14B8A6] group-hover:brightness-110 transition-all duration-300 shadow-2xs relative"
                      />
                      <span className="text-xs font-bold text-[#64748B] uppercase tracking-wider">
                        {d.month}
                      </span>
                    </div>
                  );
                }) : (
                  <p className="w-full self-center text-center text-sm text-[#64748B]">No confirmed sales in the last six months.</p>
                )}
              </div>
            </div>
          </div>

          <div className="pt-4 border-t border-[#E2E8F0] flex items-center justify-between text-xs text-[#64748B]">
            <span>{confirmedSales.length} confirmed sale{confirmedSales.length === 1 ? '' : 's'} in records</span>
            <button
              type="button"
              onClick={() => navigateTo('sales')}
              className="text-[#0F766E] font-bold hover:underline flex items-center gap-1 cursor-pointer"
            >
              <span>View Full Ledger</span>
              <ArrowRight className="w-3.5 h-3.5" />
            </button>
          </div>
        </div>

        {/* Chart 2: Crop-wise Harvest & Sales Breakdown */}
        <div className="bg-white rounded-2xl border border-[#E2E8F0] p-5 sm:p-6 shadow-xs h-[400px] flex flex-col overflow-hidden">
          <div className="flex items-center justify-between pb-4 border-b border-[#E2E8F0] shrink-0">
            <div>
              <h3 className="text-sm sm:text-base font-bold text-[#0F766E] tracking-tight">
                Crop Sales &amp; Revenue
              </h3>
              <p className="text-xs text-[#64748B] mt-0.5">
                Sold quantities and confirmed revenue by crop
              </p>
            </div>
            <button
              type="button"
              onClick={() => navigateTo('crops')}
              className="text-xs text-[#0F766E] font-bold hover:underline cursor-pointer shrink-0"
            >
              Manage Crops
            </button>
          </div>

          <div className="flex-1 min-h-0 overflow-y-auto overflow-x-hidden pr-1.5 pt-4 pb-2 space-y-3.5">
            {cropSalesBreakdown.length ? cropSalesBreakdown.map((crop) => (
              <div key={crop.name} className="space-y-1.5 min-w-0">
                <div className="flex items-center justify-between gap-2 text-xs min-w-0">
                  <span className="font-bold text-[#0F172A] truncate min-w-0">{crop.name}</span>
                  <div className="flex items-center gap-2 shrink-0">
                    <span className="text-[#64748B] font-medium">{crop.qty} {crop.unit}</span>
                    <span className="font-extrabold text-[#0F766E]">{formatCurrency(crop.value)}</span>
                    <span className="px-1.5 py-0.2 rounded-md bg-[#F8FAFC] border border-[#E2E8F0] font-bold text-[10px] text-[#64748B]">
                      {crop.pct}%
                    </span>
                  </div>
                </div>
                <div className="w-full h-2.5 rounded-full bg-[#F1F5F9] overflow-hidden">
                  <div
                    style={{ width: `${crop.pct}%`, backgroundColor: crop.color }}
                    className="h-full rounded-full transition-all duration-500"
                  />
                </div>
              </div>
            )) : (
              <p className="py-6 text-center text-sm text-[#64748B]">No crop or sale records available yet.</p>
            )}
          </div>

          <div className="pt-4 border-t border-[#E2E8F0] flex items-center justify-between text-xs text-[#64748B] shrink-0 mt-auto">
            <span>Leading crop: <strong className="text-[#0F172A]">{cropSalesBreakdown[0]?.name || '—'}</strong></span>
            <span>Confirmed revenue: <strong className="text-[#0F766E]">{formatCurrency(totalSalesAmount)}</strong></span>
          </div>
        </div>
      </div>

      {/* Distribution & Settlement Status Row (2 Columns) */}
      <div className="grid grid-cols-1 xl:grid-cols-2 gap-6">
        {/* Buyer Channel Distribution */}
        <div className="bg-white rounded-2xl border border-[#E2E8F0] p-5 sm:p-6 shadow-xs">
          <div className="flex items-center justify-between pb-4 border-b border-[#E2E8F0]">
            <div>
              <h3 className="text-sm sm:text-base font-bold text-[#0F766E] tracking-tight">
                Sales by Buyer Channel
              </h3>
              <p className="text-xs text-[#64748B] mt-0.5">
                Confirmed orders grouped by buyer category
              </p>
            </div>
            <span className="px-2.5 py-1 rounded-full text-xs font-semibold bg-[#CCFBF1] text-[#0F766E]">
              {confirmedSales.length} Orders
            </span>
          </div>

          <div className="pt-4 grid grid-cols-1 sm:grid-cols-3 gap-3">
            {buyerDistribution.map((item) => {
              const Icon = item.icon;
              return (
                <div
                  key={item.category}
                  className="p-4 rounded-xl border border-[#E2E8F0] bg-[#F8FAFC] flex flex-col justify-between space-y-2"
                >
                  <div className="flex items-center justify-between">
                    <div
                      style={{ backgroundColor: `${item.color}15`, color: item.color }}
                      className="w-8 h-8 rounded-lg flex items-center justify-center font-bold"
                    >
                      <Icon className="w-4 h-4" />
                    </div>
                    <span className="text-xs font-extrabold text-[#0F766E]">{item.share}%</span>
                  </div>
                  <div>
                    <div className="text-xs font-bold text-[#0F172A]">{item.category}</div>
                    <div className="text-sm font-extrabold text-[#0F766E] mt-0.5">
                      {formatCurrency(item.amount)}
                    </div>
                    <div className="text-[11px] text-[#64748B] mt-0.5">
                      {item.count} Confirmed Orders
                    </div>
                  </div>
                </div>
              );
            })}
          </div>
        </div>

        {/* Payment Settlement Health */}
        <div className="bg-white rounded-2xl border border-[#E2E8F0] p-5 sm:p-6 shadow-xs flex flex-col justify-between">
          <div>
            <div className="flex items-center justify-between pb-4 border-b border-[#E2E8F0]">
              <div>
                <h3 className="text-sm sm:text-base font-bold text-[#0F766E] tracking-tight">
                  Payment Status
                </h3>
                <p className="text-xs text-[#64748B] mt-0.5">
                  Confirmed sale totals by recorded payment status
                </p>
              </div>
            </div>

            <div className="pt-4 space-y-3.5">
              {totalSalesAmount > 0 ? paymentBreakdown.map((item) => (
                <div key={item.label} className="space-y-1.5">
                  <div className="flex items-center justify-between text-xs">
                    <span className="font-semibold text-[#0F172A]">{item.label}</span>
                    <div className="flex items-center gap-2">
                      <span className="font-extrabold text-[#0F766E]">
                        {formatCurrency(item.amount)}
                      </span>
                      <span className="px-1.5 py-0.2 rounded-md bg-[#F8FAFC] border border-[#E2E8F0] font-bold text-[10px] text-[#64748B]">
                        {item.pct}%
                      </span>
                    </div>
                  </div>
                  <div className="w-full h-2 rounded-full bg-[#F1F5F9] overflow-hidden">
                    <div
                      style={{ width: `${item.pct}%`, backgroundColor: item.color }}
                      className="h-full rounded-full transition-all duration-500"
                    />
                  </div>
                </div>
              )) : (
                <p className="py-6 text-center text-sm text-[#64748B]">No confirmed payments to summarize yet.</p>
              )}
            </div>
          </div>

          <div className="pt-4 border-t border-[#E2E8F0] flex items-center justify-between text-xs text-[#64748B]">
            <span>
              Bank: <strong className="text-[#0F172A]">{profile.bankDetails?.bankName || 'Not added'}</strong>
            </span>
            {profile.bankDetails?.accountNumber && (
              <span>
                A/C: <strong className="font-mono text-[#0F766E]">•••• {String(profile.bankDetails.accountNumber).slice(-4)}</strong>
              </span>
            )}
          </div>
        </div>
      </div>

      {/* Recent Sales Transactions Table (Matches VendorDataTable layout & design) */}
      <div className="bg-white rounded-2xl border border-[#E2E8F0] shadow-xs overflow-hidden">
        <div className="p-5 border-b border-[#E2E8F0] flex flex-col sm:flex-row sm:items-center justify-between gap-3">
          <div>
            <div className="flex items-center gap-2.5">
              <h3 className="text-base font-bold text-[#0F766E] tracking-tight">
                Recent Sales Transactions
              </h3>
              <span className="px-2.5 py-0.5 rounded-full text-xs font-semibold bg-[#CCFBF1] text-[#0F766E] border border-[#14B8A6]/30">
                Latest {recentSales.length} Transactions
              </span>
            </div>
            <p className="text-xs text-[#64748B] mt-0.5">
              Track purchase orders, quantity dispatched, OTP clearance, and payment settlement dates
            </p>
          </div>

          <div className="flex items-center gap-2.5 shrink-0">
            <button
              type="button"
              onClick={() => navigateTo('sales')}
              className="inline-flex items-center gap-1.5 px-3 py-1.5 rounded-xl border border-[#E2E8F0] text-xs font-semibold text-[#0F766E] hover:bg-[#F8FAFC] transition-colors cursor-pointer"
            >
              <Receipt className="w-3.5 h-3.5" />
              <span>All Sales History</span>
              <ArrowRight className="w-3.5 h-3.5" />
            </button>
          </div>
        </div>

        <div className="overflow-x-auto">
          <table className="w-full text-left text-xs border-collapse">
            <thead>
              <tr className="bg-[#CCFBF1]/40 border-b border-[#E2E8F0] text-[#0F766E] text-[11px] uppercase tracking-wider font-bold">
                <th className="py-2.5 px-3.5 whitespace-nowrap">Txn ID</th>
                <th className="py-2.5 px-3.5 whitespace-nowrap">Date</th>
                <th className="py-2.5 px-3.5 whitespace-nowrap">Crop Name</th>
                <th className="py-2.5 px-3.5 whitespace-nowrap">Buyer Name</th>
                <th className="py-2.5 px-3.5 whitespace-nowrap">Channel</th>
                <th className="py-2.5 px-3.5 whitespace-nowrap">Qty Sold</th>
                <th className="py-2.5 px-3.5 whitespace-nowrap">Rate</th>
                <th className="py-2.5 px-3.5 whitespace-nowrap">Total Amount</th>
                <th className="py-2.5 px-3.5 whitespace-nowrap">Txn Status</th>
                <th className="py-2.5 px-3.5 whitespace-nowrap">OTP Status</th>
                <th className="py-2.5 px-3.5 whitespace-nowrap">Expected Payment</th>
                <th className="py-2.5 px-3.5 whitespace-nowrap text-right">Action</th>
              </tr>
            </thead>
            <tbody className="divide-y divide-[#E2E8F0]">
              {recentSales.length === 0 ? (
                <tr>
                  <td colSpan="12" className="py-8 text-center text-xs text-[#64748B]">
                    No sales transactions match your search filter.
                  </td>
                </tr>
              ) : (
                recentSales.map((row) => {
                  const channelStyle = buyerCategoryStyles[row.buyerCategory] || {
                    bg: '#F1F5F9',
                    color: '#475569',
                  };

                  return (
                    <tr
                      key={row.id}
                      className="hover:bg-[#CCFBF1]/20 transition-colors"
                    >
                      <td className="py-3 px-4 font-mono font-bold text-[#0F766E]">
                        <button
                          type="button"
                          onClick={() => setSelectedTransaction(row)}
                          className="hover:underline cursor-pointer"
                        >
                          {row.id}
                        </button>
                      </td>
                      <td className="py-3 px-4 text-[#64748B] whitespace-nowrap">
                        {formatDate(row.date)}
                      </td>
                      <td className="py-3 px-4 font-bold text-[#0F172A] whitespace-nowrap">
                        {row.cropName}
                      </td>
                      <td className="py-3 px-4 font-medium text-[#0F172A] whitespace-nowrap">
                        {row.buyerName}
                      </td>
                      <td className="py-3 px-4 whitespace-nowrap">
                        <span
                          className="inline-flex items-center px-2 py-0.5 rounded-md text-[11px] font-bold"
                          style={{ backgroundColor: channelStyle.bg, color: channelStyle.color }}
                        >
                          {row.buyerCategory}
                        </span>
                      </td>
                      <td className="py-3 px-4 text-[#0F172A] whitespace-nowrap">
                        {row.quantity} {row.unit}
                      </td>
                      <td className="py-3 px-4 text-[#64748B] whitespace-nowrap">
                        {formatCurrency(row.rate)}/{row.unit}
                      </td>
                      <td className="py-3 px-4 font-extrabold text-[#0F766E] whitespace-nowrap">
                        {formatCurrency(row.totalAmount)}
                      </td>
                      <td className="py-3 px-4 whitespace-nowrap">
                        <span
                          className={`inline-flex items-center px-2 py-0.5 rounded-full text-[11px] font-bold ${
                            row.transactionStatus === 'Confirmed'
                              ? 'bg-emerald-50 text-emerald-700 border border-emerald-200'
                              : 'bg-amber-50 text-amber-700 border border-amber-200'
                          }`}
                        >
                          {row.transactionStatus}
                        </span>
                      </td>
                      <td className="py-3 px-4 whitespace-nowrap">
                        <span
                          className={`inline-flex items-center px-2 py-0.5 rounded-full text-[11px] font-bold ${
                            row.otpStatus === 'Confirmed'
                              ? 'bg-[#CCFBF1] text-[#0F766E] border border-[#14B8A6]/30'
                              : row.otpStatus === 'Pending'
                              ? 'bg-amber-50 text-amber-700 border border-amber-200 animate-pulse'
                              : 'bg-slate-100 text-slate-700'
                          }`}
                        >
                          {row.otpStatus}
                        </span>
                      </td>
                      <td className="py-3 px-4 text-[#64748B] whitespace-nowrap">
                        {formatDate(row.expectedPaymentDate)}
                      </td>
                      <td className="py-3 px-4 text-right whitespace-nowrap">
                        <button
                          type="button"
                          onClick={() => setSelectedTransaction(row)}
                          className="inline-flex items-center gap-1 px-2.5 py-1 text-xs font-semibold rounded-lg border border-[#E2E8F0] bg-white text-[#0F172A] hover:bg-[#F8FAFC] hover:text-[#0F766E] transition-colors cursor-pointer"
                        >
                          <Eye className="w-3.5 h-3.5" />
                          <span>Details</span>
                        </button>
                      </td>
                    </tr>
                  );
                })
              )}
            </tbody>
          </table>
        </div>
      </div>
    </div>
  );
}
