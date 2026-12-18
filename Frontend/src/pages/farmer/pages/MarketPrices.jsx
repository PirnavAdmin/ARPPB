import { useState, useMemo, useEffect, useCallback, useRef } from 'react';
import {
  TrendingUp,
  TrendingDown,
  MapPin,
  Search,
  RefreshCw,
  Download,
  BarChart3,
  CheckCircle2,
  LayoutGrid,
  List,
  X,
  Scale,
  ShoppingBag,
  ChevronLeft,
  ChevronRight,
  AlertCircle,
  Loader2,
} from 'lucide-react';
import { toast } from 'sonner';
import { useFarmer } from '../context/FarmerContext';
import FarmerPageHeader from '../components/FarmerPageHeader';
import FarmerStatCard from '../components/FarmerStatCard';
import { formatCurrency } from '../utils/farmerHelpers';
import { exportToCSV } from '../../../utils/exportUtils';
import {
  fetchFarmerMarketPriceStatesApi,
  fetchFarmerMarketPriceCommoditiesApi,
  fetchFarmerMarketPricesApi,
  fetchFarmerMarketPriceByIdApi,
  fetchFarmerMarketPriceChartApi,
} from '../../../services/farmerMarketPriceService';

export default function MarketPrices() {
  const { searchQuery: globalSearch, navigateTo } = useFarmer();

  const [pricesData, setPricesData] = useState([]);
  const [stateOptions, setStateOptions] = useState([]);
  const [commodityOptions, setCommodityOptions] = useState([]);

  const [isLoadingPrices, setIsLoadingPrices] = useState(true);
  const [isRefreshing, setIsRefreshing] = useState(false);
  const [pricesError, setPricesError] = useState('');

  const [internalSearch, setInternalSearch] = useState('');
  const [debouncedSearch, setDebouncedSearch] = useState('');
  const [selectedCropCategory, setSelectedCropCategory] = useState('All');
  const [selectedCategory, setSelectedCategory] = useState('All Commodities');
  const [selectedState, setSelectedState] = useState('All');
  const [trendFilter, setTrendFilter] = useState('All'); // 'All' | 'up' | 'down'
  const [viewMode, setViewMode] = useState('cards'); // 'cards' | 'table'

  // Pagination States
  const [currentPage, setCurrentPage] = useState(1);
  const [pageSize, setPageSize] = useState(8);

  // Selected Detail & Chart Modal States
  const [selectedCropDetail, setSelectedCropDetail] = useState(null);
  const [selectedChartData, setSelectedChartData] = useState(null);
  const [isLoadingDetail, setIsLoadingDetail] = useState(false);
  const [detailError, setDetailError] = useState('');
  const [lastSyncedTime, setLastSyncedTime] = useState(null);

  const pricesSeqRef = useRef(0);
  const detailSeqRef = useRef(0);

  const effectiveSearch = (globalSearch || debouncedSearch).trim().toLowerCase();

  // Debounce internal search input
  useEffect(() => {
    const timer = setTimeout(() => {
      setDebouncedSearch(internalSearch.trim());
    }, 300);
    return () => clearTimeout(timer);
  }, [internalSearch]);

  // Reset to page 1 whenever any filter or search changes
  useEffect(() => {
    setCurrentPage(1);
  }, [internalSearch, globalSearch, selectedCropCategory, selectedCategory, selectedState, trendFilter, pageSize]);

  // 1. Fetch Available States on mount
  useEffect(() => {
    let active = true;
    fetchFarmerMarketPriceStatesApi()
      .then((states) => {
        if (active && Array.isArray(states)) {
          setStateOptions(states);
        }
      })
      .catch(() => {
        // Non-blocking: dropdown will still have All States option
      });
    return () => {
      active = false;
    };
  }, []);

  // 2. Fetch Available Commodities on mount & when selectedState changes
  useEffect(() => {
    let active = true;
    fetchFarmerMarketPriceCommoditiesApi(selectedState)
      .then((commodities) => {
        if (active && Array.isArray(commodities)) {
          setCommodityOptions(commodities);
        }
      })
      .catch(() => {
        if (active) setCommodityOptions([]);
      });
    return () => {
      active = false;
    };
  }, [selectedState]);

  // 3. Fetch Daily Market Prices from backend
  const loadMarketPrices = useCallback(
    async ({ showNotification = false } = {}) => {
      const seq = ++pricesSeqRef.current;
      if (showNotification) {
        setIsRefreshing(true);
      } else {
        setIsLoadingPrices(true);
      }
      setPricesError('');

      try {
        const items = await fetchFarmerMarketPricesApi({
          state: selectedState,
          search: (globalSearch || debouncedSearch).trim(),
          category: selectedCategory,
          limit: 100,
        });

        if (seq !== pricesSeqRef.current) return;
        setPricesData(Array.isArray(items) ? items : []);
        setLastSyncedTime(new Date());

        if (showNotification) {
          toast.success('Latest Mandi market prices loaded from server.');
        }
      } catch (err) {
        if (seq !== pricesSeqRef.current) return;
        const msg = err?.message || 'Unable to load daily market prices from server.';
        setPricesError(msg);
        if (showNotification) {
          toast.error(msg);
        }
      } finally {
        if (seq === pricesSeqRef.current) {
          setIsLoadingPrices(false);
          setIsRefreshing(false);
        }
      }
    },
    [selectedState, selectedCategory, globalSearch, debouncedSearch]
  );

  useEffect(() => {
    loadMarketPrices();
  }, [loadMarketPrices]);

  // 4 & 5. Open Detail & Chart Modal using individual GET endpoints
  const handleOpenCropDetail = async (item) => {
    if (!item?.id) return;
    const seq = ++detailSeqRef.current;
    setSelectedCropDetail(item);
    setSelectedChartData(null);
    setDetailError('');
    setIsLoadingDetail(true);

    try {
      const [detailRes, chartRes] = await Promise.allSettled([
        fetchFarmerMarketPriceByIdApi(item.id),
        fetchFarmerMarketPriceChartApi(item.id),
      ]);

      if (seq !== detailSeqRef.current) return;

      if (detailRes.status === 'fulfilled' && detailRes.value) {
        setSelectedCropDetail(detailRes.value);
      }
      if (chartRes.status === 'fulfilled' && chartRes.value) {
        setSelectedChartData(chartRes.value);
      }
      if (detailRes.status === 'rejected' && chartRes.status === 'rejected') {
        setDetailError(detailRes.reason?.message || 'Failed to load commodity details and chart.');
      }
    } catch (err) {
      if (seq !== detailSeqRef.current) return;
      setDetailError(err?.message || 'Failed to load commodity details.');
    } finally {
      if (seq === detailSeqRef.current) {
        setIsLoadingDetail(false);
      }
    }
  };

  // Dynamic Categories derived from fetched records
  const dynamicCategories = useMemo(() => {
    const cats = Array.from(new Set(pricesData.map((p) => p.category).filter(Boolean)));
    return ['All Commodities', ...cats];
  }, [pricesData]);

  // Client-side refinement for commodity dropdown & trend filter
  const filteredAndSortedPrices = useMemo(() => {
    return pricesData.filter((item) => {
      const matchSearch =
        !effectiveSearch ||
        (item.crop || '').toLowerCase().includes(effectiveSearch) ||
        (item.variety || '').toLowerCase().includes(effectiveSearch) ||
        (item.market || '').toLowerCase().includes(effectiveSearch) ||
        (item.district || '').toLowerCase().includes(effectiveSearch) ||
        (item.state || '').toLowerCase().includes(effectiveSearch);

      const matchCropCategory =
        selectedCropCategory === 'All' ||
        (item.crop || '').toLowerCase().includes(selectedCropCategory.toLowerCase()) ||
        (item.category || '').toLowerCase() === selectedCropCategory.toLowerCase();

      const matchCat =
        selectedCategory === 'All Commodities' || item.category === selectedCategory;

      const matchState =
        selectedState === 'All' || item.state === selectedState;

      const matchTrend =
        trendFilter === 'All' || item.trend === trendFilter;

      return matchSearch && matchCropCategory && matchCat && matchState && matchTrend;
    });
  }, [pricesData, effectiveSearch, selectedCropCategory, selectedCategory, selectedState, trendFilter]);

  // Pagination Computations
  const totalItems = filteredAndSortedPrices.length;
  const totalPages = Math.max(1, Math.ceil(totalItems / pageSize));
  const paginatedPrices = useMemo(() => {
    const startIndex = (currentPage - 1) * pageSize;
    return filteredAndSortedPrices.slice(startIndex, startIndex + pageSize);
  }, [filteredAndSortedPrices, currentPage, pageSize]);

  // Dynamic Summary KPIs from actual backend records
  const summaryStats = useMemo(() => {
    if (!pricesData.length) {
      return {
        avgIndex: null,
        topGainer: null,
        activeMandis: 0,
        commoditiesCount: commodityOptions.length || 0,
      };
    }

    const validPrices = pricesData.filter((p) => typeof p.todayPrice === 'number' && p.todayPrice > 0);
    const totalToday = validPrices.reduce((sum, p) => sum + p.todayPrice, 0);
    const avgIndex = validPrices.length ? Math.round(totalToday / validPrices.length) : null;

    const topGainer = [...pricesData].sort((a, b) => {
      const aVal = typeof a.changePercentage === 'number' ? a.changePercentage : parseFloat(a.change) || 0;
      const bVal = typeof b.changePercentage === 'number' ? b.changePercentage : parseFloat(b.change) || 0;
      return bVal - aVal;
    })[0];

    const distinctMandis = new Set(pricesData.map((p) => p.market).filter(Boolean)).size;
    const distinctCommodities = commodityOptions.length || new Set(pricesData.map((p) => p.crop).filter(Boolean)).size;

    return {
      avgIndex,
      topGainer,
      activeMandis: distinctMandis,
      commoditiesCount: distinctCommodities,
    };
  }, [pricesData, commodityOptions]);

  const handleExportCSV = () => {
    if (!filteredAndSortedPrices.length) {
      toast.info('No market price records to export.');
      return;
    }
    const rows = filteredAndSortedPrices.map((p) => ({
      crop: p.crop || '',
      variety: p.variety || '',
      category: p.category || '',
      market: p.market || '',
      district: p.district || '',
      state: p.state || '',
      todayPrice: p.todayPrice != null ? `₹${p.todayPrice}` : '',
      minPrice: p.minPrice != null ? `₹${p.minPrice}` : '',
      maxPrice: p.maxPrice != null ? `₹${p.maxPrice}` : '',
      avgPrice: p.avgPrice != null ? `₹${p.avgPrice}` : '',
      unit: p.unit || 'qtl',
      lastUpdated: p.lastUpdated || '',
    }));

    exportToCSV(
      rows,
      [
        { key: 'crop', header: 'Commodity' },
        { key: 'variety', header: 'Variety' },
        { key: 'category', header: 'Category' },
        { key: 'market', header: 'APMC Mandi' },
        { key: 'district', header: 'District' },
        { key: 'state', header: 'State' },
        { key: 'todayPrice', header: 'Modal Price' },
        { key: 'minPrice', header: 'Min Price' },
        { key: 'maxPrice', header: 'Max Price' },
        { key: 'avgPrice', header: 'Avg Price' },
        { key: 'unit', header: 'Unit' },
        { key: 'lastUpdated', header: 'Market Date' },
      ],
      `daily_mandi_prices_${new Date().toISOString().split('T')[0]}.csv`
    );
    toast.success('Mandi market prices exported to CSV.');
  };

  const chartPoints = selectedChartData?.dataPoints || [];
  const chartHistory = selectedChartData?.history || selectedCropDetail?.history || [];

  return (
    <div className="space-y-6">
      {/* Page Header */}
      <FarmerPageHeader
        title="Daily Mandi Market Prices"
        subtitle="Official commodity modal rates across regional APMC yards and wholesale mandi boards."
        icon={TrendingUp}
        badge={
          <div className="inline-flex items-center gap-1.5 px-3 py-1 rounded-full text-xs font-bold bg-[#CCFBF1] text-[#0F766E] border border-[#14B8A6]/30 shadow-2xs">
            <span className="w-2 h-2 rounded-full bg-[#16A34A]" />
            <span>Government Mandi Data</span>
          </div>
        }
        actions={
          <div className="flex flex-wrap items-center gap-2.5">
            <button
              type="button"
              onClick={() => loadMarketPrices({ showNotification: true })}
              disabled={isRefreshing || isLoadingPrices}
              className="inline-flex items-center gap-1.5 px-3.5 h-9 rounded-xl text-xs font-semibold bg-white border border-[#E2E8F0] text-[#0F172A] hover:bg-[#F8FAFC] hover:text-[#0F766E] transition-all duration-200 cursor-pointer shadow-xs shrink-0 disabled:opacity-60"
            >
              <RefreshCw className={`w-3.5 h-3.5 ${isRefreshing ? 'animate-spin text-[#0F766E]' : 'text-[#64748B]'}`} />
              <span>{isRefreshing ? 'Refreshing...' : 'Refresh Rates'}</span>
            </button>

            <button
              type="button"
              onClick={handleExportCSV}
              className="inline-flex items-center gap-1.5 px-3.5 h-9 rounded-xl text-xs font-semibold bg-white border border-[#E2E8F0] text-[#0F172A] hover:bg-[#F8FAFC] hover:text-[#0F766E] transition-all duration-200 cursor-pointer shadow-xs shrink-0"
            >
              <Download className="w-3.5 h-3.5 stroke-[2] shrink-0" />
              <span>Export CSV</span>
            </button>
          </div>
        }
      />

      {/* Market Ticker Strip (Displays actual backend prices) */}
      {pricesData.length > 0 && (
        <>
          <style>{`
            @keyframes mandiStockFlow {
              0% { transform: translateX(0); }
              100% { transform: translateX(-50%); }
            }
            .mandi-ticker-track {
              display: flex;
              width: max-content;
              will-change: transform;
              animation: mandiStockFlow 45s linear infinite;
            }
            .mandi-ticker-track:hover {
              animation-play-state: paused;
            }
          `}</style>
          <div className="bg-[#0F766E] text-white rounded-2xl p-2.5 px-4 shadow-sm flex items-center justify-between gap-3 overflow-hidden relative">
            <div className="flex items-center gap-2 shrink-0 font-bold text-xs uppercase tracking-wider text-[#A3E6B4] z-20 bg-[#0F766E] pr-2">
              <span className="w-2.5 h-2.5 rounded-full bg-emerald-400 shrink-0" />
              <span>Mandi Rates</span>
            </div>

            <div className="pointer-events-none absolute left-28 top-0 bottom-0 w-8 bg-gradient-to-r from-[#0F766E] to-transparent z-10 hidden sm:block" />
            <div className="pointer-events-none absolute right-36 top-0 bottom-0 w-8 bg-gradient-to-l from-[#0F766E] to-transparent z-10 hidden md:block" />

            <div className="flex-1 overflow-hidden relative py-0.5">
              <div className="mandi-ticker-track items-center gap-7 text-xs font-medium">
                {(() => {
                  const seen = new Set();
                  const uniqueByCrop = pricesData.filter((item) => {
                    const key = (item.crop || '').trim().toLowerCase();
                    if (!key || seen.has(key)) return false;
                    seen.add(key);
                    return true;
                  });
                  const tickerList = uniqueByCrop.length >= 5 ? uniqueByCrop : pricesData.slice(0, 30);
                  return [...tickerList, ...tickerList].map((p, idx) => {
                  const isUp = p.trend === 'up';
                  const hasChange = Boolean(p.change || p.changePercentageFormatted);
                  return (
                    <button
                      key={`${p.id}-${idx}`}
                      type="button"
                      onClick={() => handleOpenCropDetail(p)}
                      className="inline-flex items-center gap-2 whitespace-nowrap hover:opacity-80 transition-opacity cursor-pointer shrink-0"
                      title={`Click to view ${p.crop} market depth`}
                    >
                      <span className="font-semibold text-slate-100">{(p.crop || '').split(' ')[0]}</span>
                      <span className="font-extrabold text-white font-mono">
                        {p.todayPrice != null ? formatCurrency(p.todayPrice) : '—'}
                      </span>
                      {hasChange && (
                        <span
                          className={`inline-flex items-center text-[10px] font-bold px-1.5 py-0.5 rounded-md ${isUp ? 'bg-emerald-500/30 text-emerald-200' : 'bg-rose-500/30 text-rose-200'
                            }`}
                        >
                          {isUp ? '▲' : '▼'} {p.change || p.changePercentageFormatted}
                        </span>
                      )}
                    </button>
                  );
                });
                })()}
              </div>
            </div>

            <div className="text-[11px] text-teal-200 shrink-0 hidden md:flex items-center gap-1.5 z-20 bg-[#0F766E] pl-2 font-mono">
              <span>
                {lastSyncedTime
                  ? `Synced: ${lastSyncedTime.toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' })}`
                  : 'Synced'}
              </span>
            </div>
          </div>
        </>
      )}

      {/* Error Banner with Retry */}
      {pricesError && (
        <div className="p-4 rounded-2xl bg-red-50 border border-red-200 text-red-800 flex flex-col sm:flex-row sm:items-center justify-between gap-3">
          <div className="flex items-center gap-2.5 text-xs font-semibold">
            <AlertCircle className="w-4 h-4 text-red-600 shrink-0" />
            <span>{pricesError}</span>
          </div>
          <button
            type="button"
            onClick={() => loadMarketPrices({ showNotification: true })}
            className="inline-flex items-center gap-1.5 px-3.5 py-1.5 rounded-xl text-xs font-bold bg-red-600 text-white hover:bg-red-700 transition-colors cursor-pointer self-start sm:self-auto"
          >
            <RefreshCw className="w-3.5 h-3.5" />
            <span>Retry</span>
          </button>
        </div>
      )}

      {/* 4 Summary KPI Cards */}
      <div className="grid grid-cols-1 sm:grid-cols-2 xl:grid-cols-4 gap-4">
        <FarmerStatCard
          title="Average Mandi Index"
          value={summaryStats.avgIndex != null ? `${formatCurrency(summaryStats.avgIndex)} / qtl` : '—'}
          subtitle={`Across ${pricesData.length} market records`}
          icon={Scale}
          onClick={() => {
            setSelectedCategory('All');
            setSelectedState('All');
            setTrendFilter('All');
            setInternalSearch('');
          }}
        />

        <FarmerStatCard
          title="Top Performing Commodity"
          value={summaryStats.topGainer ? summaryStats.topGainer.crop.split(' ')[0] : '—'}
          subtitle={
            summaryStats.topGainer
              ? `${summaryStats.topGainer.market} • ${formatCurrency(summaryStats.topGainer.todayPrice)}`
              : 'No records loaded'
          }
          icon={TrendingUp}
          onClick={() => {
            if (summaryStats.topGainer) {
              setSelectedCategory(summaryStats.topGainer.crop);
              setTrendFilter('All');
            }
          }}
        />

        <FarmerStatCard
          title="Active Mandis Tracked"
          value={`${summaryStats.activeMandis} APMCs`}
          subtitle={`${stateOptions.filter((s) => s.stateValue !== 'All').length || 'Regional'} states covered`}
          icon={MapPin}
          onClick={() => {
            setSelectedCategory('All');
            setTrendFilter('All');
            setInternalSearch('');
          }}
        />

        <FarmerStatCard
          title="Commodities Tracked"
          value={`${summaryStats.commoditiesCount} Crops`}
          subtitle="Dynamic government feed"
          icon={CheckCircle2}
          onClick={() => {
            setSelectedCategory('All');
            setSelectedState('All');
            setTrendFilter('All');
            setInternalSearch('');
          }}
        />
      </div>

      {/* Filter & Search Bar Card */}
      <div className="bg-white rounded-2xl border border-[#E2E8F0] p-4 shadow-xs space-y-4">
        <div className="flex flex-col lg:flex-row lg:items-center justify-between gap-3">
          {/* Search Input */}
          <div className="relative w-full lg:w-80">
            <Search className="w-4 h-4 text-[#64748B] absolute left-3.5 top-1/2 -translate-y-1/2 pointer-events-none" />
            <input
              type="text"
              value={internalSearch}
              onChange={(e) => setInternalSearch(e.target.value)}
              placeholder="Search crop, variety, mandi, district..."
              className="w-full pl-9 pr-8 py-2 text-xs bg-[#F8FAFC] border border-[#E2E8F0] rounded-xl text-[#0F172A] placeholder:text-[#64748B] focus:outline-none focus:ring-2 focus:ring-[#0F766E]/30 focus:border-[#0F766E] focus:bg-white transition-all"
            />
            {internalSearch && (
              <button
                type="button"
                onClick={() => setInternalSearch('')}
                className="absolute right-2.5 top-1/2 -translate-y-1/2 text-slate-400 hover:text-slate-600"
              >
                <X className="w-3.5 h-3.5" />
              </button>
            )}
          </div>

          {/* Secondary Filters */}
          <div className="flex flex-wrap items-center gap-2.5">
            {/* Dynamic State Filter */}
            <select
              value={selectedState}
              onChange={(e) => setSelectedState(e.target.value)}
              className="px-3 py-2 text-xs bg-[#F8FAFC] border border-[#E2E8F0] rounded-xl text-[#0F172A] focus:outline-none focus:ring-2 focus:ring-[#0F766E]/30 focus:border-[#0F766E] focus:bg-white transition-all cursor-pointer font-medium"
            >
              {stateOptions.length > 0 ? (
                stateOptions.map((st) => (
                  <option key={st.stateValue} value={st.stateValue}>
                    {st.stateLabel}
                  </option>
                ))
              ) : (
                <option value="All">All States</option>
              )}
            </select>

            {/* Trend Filter */}
            <select
              value={trendFilter}
              onChange={(e) => setTrendFilter(e.target.value)}
              className="px-3 py-2 text-xs bg-[#F8FAFC] border border-[#E2E8F0] rounded-xl text-[#0F172A] focus:outline-none focus:ring-2 focus:ring-[#0F766E]/30 focus:border-[#0F766E] focus:bg-white transition-all cursor-pointer font-medium"
            >
              <option value="All">All Price Trends</option>
              <option value="up">Gainers Only (▲)</option>
              <option value="down">Decliners Only (▼)</option>
            </select>

            {/* Dynamic Commodity Dropdown */}
            <select
              value={selectedCropCategory}
              onChange={(e) => {
                setSelectedCropCategory(e.target.value);
                setCurrentPage(1);
              }}
              className="px-3 py-2 text-xs bg-[#F8FAFC] border border-[#E2E8F0] rounded-xl text-[#0F172A] focus:outline-none focus:ring-2 focus:ring-[#0F766E]/30 focus:border-[#0F766E] focus:bg-white transition-all cursor-pointer font-semibold"
            >
              <option value="All">All Commodities ({commodityOptions.length})</option>
              {commodityOptions.map((comm) => (
                <option key={comm} value={comm}>
                  {comm}
                </option>
              ))}
            </select>

            {/* View Mode Toggle */}
            <div className="inline-flex items-center p-1 rounded-xl bg-[#F8FAFC] border border-[#E2E8F0]">
              <button
                type="button"
                onClick={() => setViewMode('cards')}
                className={`p-1.5 rounded-lg transition-all cursor-pointer ${viewMode === 'cards'
                    ? 'bg-[#0F766E] text-white shadow-xs'
                    : 'text-[#64748B] hover:text-[#0F172A]'
                  }`}
                title="Grid Cards View"
              >
                <LayoutGrid className="w-3.5 h-3.5" />
              </button>
              <button
                type="button"
                onClick={() => setViewMode('table')}
                className={`p-1.5 rounded-lg transition-all cursor-pointer ${viewMode === 'table'
                    ? 'bg-[#0F766E] text-white shadow-xs'
                    : 'text-[#64748B] hover:text-[#0F172A]'
                  }`}
                title="Table View"
              >
                <List className="w-3.5 h-3.5" />
              </button>
            </div>
          </div>
        </div>
      </div>

      {/* Loading Skeletons */}
      {isLoadingPrices ? (
        <div className="grid grid-cols-1 sm:grid-cols-2 lg:grid-cols-3 xl:grid-cols-4 gap-3.5">
          {Array.from({ length: 8 }).map((_, idx) => (
            <div
              key={idx}
              className="bg-white rounded-xl border border-[#E2E8F0] p-3.5 animate-pulse space-y-3"
            >
              <div className="flex justify-between">
                <div className="h-4 bg-slate-200 rounded w-1/2" />
                <div className="h-4 bg-slate-200 rounded w-16" />
              </div>
              <div className="h-3 bg-slate-100 rounded w-3/4" />
              <div className="h-14 bg-slate-100 rounded-lg" />
              <div className="h-7 bg-slate-100 rounded-md" />
              <div className="flex gap-2">
                <div className="h-7 bg-slate-200 rounded-lg flex-1" />
                <div className="h-7 bg-slate-200 rounded-lg w-16" />
              </div>
            </div>
          ))}
        </div>
      ) : filteredAndSortedPrices.length === 0 ? (
        /* Empty State */
        <div className="bg-white rounded-2xl border border-[#E2E8F0] p-12 text-center shadow-xs">
          <div className="w-12 h-12 rounded-2xl bg-[#CCFBF1] text-[#0F766E] flex items-center justify-center mx-auto mb-3">
            <Search className="w-6 h-6" />
          </div>
          <h4 className="text-base font-bold text-[#0F172A]">No matching Mandi rates found</h4>
          <p className="text-xs text-[#64748B] mt-1">
            {pricesData.length === 0
              ? 'No daily market price records are currently available from the server.'
              : 'Try clearing your search filter or selecting a different state/commodity.'}
          </p>
          {(internalSearch || selectedState !== 'All' || selectedCategory !== 'All Commodities' || selectedCropCategory !== 'All' || trendFilter !== 'All') && (
            <button
              type="button"
              onClick={() => {
                setInternalSearch('');
                setSelectedState('All');
                setSelectedCategory('All Commodities');
                setSelectedCropCategory('All');
                setTrendFilter('All');
              }}
              className="mt-4 px-4 py-2 rounded-xl text-xs font-bold bg-[#0F766E] text-white hover:bg-[#115E59] transition-colors cursor-pointer"
            >
              Reset All Filters
            </button>
          )}
        </div>
      ) : viewMode === 'cards' ? (
        /* Cards View */
        <div className="grid grid-cols-1 sm:grid-cols-2 lg:grid-cols-3 xl:grid-cols-4 gap-3.5">
          {paginatedPrices.map((item) => {
            const isUp = item.trend === 'up';
            const hasChange = Boolean(item.change || item.changePercentageFormatted);
            const historyPoints = Array.isArray(item.history) ? item.history : [];

            return (
              <div
                key={item.id}
                onClick={() => handleOpenCropDetail(item)}
                className="bg-white rounded-xl border border-[#E2E8F0] p-3.5 shadow-2xs hover:shadow-md hover:border-[#14B8A6] transition-all duration-200 flex flex-col justify-between group cursor-pointer"
              >
                <div>
                  {/* Card Header */}
                  <div className="flex items-start justify-between gap-2 mb-2">
                    <div className="min-w-0">
                      <h3 className="text-sm font-extrabold text-[#0F172A] group-hover:text-[#0F766E] transition-colors leading-tight truncate">
                        {item.crop}
                      </h3>
                      <p className="text-[11px] text-[#64748B] mt-0.5 truncate">
                        {[item.variety, item.grade].filter(Boolean).join(' • ') || 'Standard Grade'}
                      </p>
                    </div>
                    {item.category && (
                      <span className="px-2 py-0.5 rounded-full text-[10px] font-bold bg-[#CCFBF1]/70 text-[#0F766E] border border-[#14B8A6]/30 shrink-0">
                        {item.category}
                      </span>
                    )}
                  </div>

                  {/* Mandi Yard Location */}
                  <div className="flex items-center gap-1 text-[11px] text-[#64748B] mb-2.5 truncate">
                    <MapPin className="w-3 h-3 text-[#0F766E] shrink-0" />
                    <span className="font-semibold text-[#0F172A] truncate">{item.market}</span>
                    {item.location && <span className="shrink-0">({item.location})</span>}
                  </div>

                  {/* Modal Price & Trend Box */}
                  <div className="p-2.5 rounded-lg bg-[#F8FAFC] border border-[#E2E8F0]/80 mb-2.5">
                    <div className="flex items-end justify-between gap-2">
                      <div>
                        <span className="text-[9px] font-bold uppercase tracking-wider text-[#64748B] block">
                          Modal Spot Rate
                        </span>
                        <div className="text-lg font-black text-[#0F766E] tracking-tight font-mono leading-tight">
                          {item.todayPrice != null ? formatCurrency(item.todayPrice) : '—'}
                          <span className="text-[10px] font-semibold text-[#64748B] ml-0.5">
                            /{item.unit || 'qtl'}
                          </span>
                        </div>
                      </div>

                      {hasChange && (
                        <div className="text-right shrink-0">
                          <span
                            className={`inline-flex items-center gap-0.5 px-1.5 py-0.5 rounded-full text-[10px] font-bold ${isUp
                                ? 'bg-emerald-100 text-emerald-800 border border-emerald-200'
                                : 'bg-rose-100 text-rose-800 border border-rose-200'
                              }`}
                          >
                            {isUp ? <TrendingUp className="w-3 h-3" /> : <TrendingDown className="w-3 h-3" />}
                            <span>{item.change || item.changePercentageFormatted}</span>
                          </span>
                        </div>
                      )}
                    </div>

                    {/* Min / Max / Avg Strip */}
                    <div className="mt-1.5 pt-1.5 border-t border-[#E2E8F0]/80 flex items-center justify-between text-[10px] text-[#64748B]">
                      <span>
                        Min: <strong className="text-[#0F172A]">{item.minPrice != null ? formatCurrency(item.minPrice) : '—'}</strong>
                      </span>
                      <span>
                        Max: <strong className="text-[#0F172A]">{item.maxPrice != null ? formatCurrency(item.maxPrice) : '—'}</strong>
                      </span>
                    </div>
                  </div>

                  {/* Market Date Strip */}
                  <div className="flex items-center justify-between text-[10px] text-[#64748B] pb-2 border-b border-[#F1F5F9]">
                    <span>Date: <strong className="text-[#0F172A]">{item.lastUpdated || '—'}</strong></span>
                    {item.units?.formattedKg && (
                      <span>Kg: <strong className="text-[#0F766E]">{item.units.formattedKg}</strong></span>
                    )}
                  </div>
                </div>

                {/* Action Footer */}
                <div className="pt-2 flex items-center justify-between gap-2">
                  <button
                    type="button"
                    onClick={(e) => {
                      e.stopPropagation();
                      handleOpenCropDetail(item);
                    }}
                    className="flex-1 py-1.5 px-2 rounded-lg text-[11px] font-semibold bg-[#F8FAFC] border border-[#E2E8F0] text-[#0F172A] hover:bg-slate-100 hover:text-[#0F766E] flex items-center justify-center gap-1 transition-colors cursor-pointer"
                  >
                    <BarChart3 className="w-3 h-3 text-[#0F766E]" />
                    <span>View Chart</span>
                  </button>

                  <button
                    type="button"
                    onClick={(e) => {
                      e.stopPropagation();
                      toast.success(`Opening Sell Products for ${item.crop}.`);
                      if (navigateTo) navigateTo('sell');
                    }}
                    className="py-1.5 px-2.5 rounded-lg text-[11px] font-bold bg-[#0F766E] text-white hover:bg-[#115E59] flex items-center justify-center gap-1 transition-colors cursor-pointer shadow-2xs"
                  >
                    <ShoppingBag className="w-3 h-3" />
                    <span>Sell</span>
                  </button>
                </div>
              </div>
            );
          })}
        </div>
      ) : (
        /* Table View */
        <div className="bg-white rounded-2xl border border-[#E2E8F0] shadow-xs overflow-hidden">
          <div className="overflow-x-auto">
            <table className="w-full text-left border-collapse">
              <thead>
                <tr className="bg-[#CCFBF1]/40 border-b border-[#E2E8F0] text-[#0F766E] text-[11px] uppercase tracking-wider font-bold">
                  <th className="py-2.5 px-3.5 whitespace-nowrap">Commodity &amp; Variety</th>
                  <th className="py-2.5 px-3.5 whitespace-nowrap">Mandi Yard / Location</th>
                  <th className="py-2.5 px-3.5 whitespace-nowrap">Today&apos;s Rate</th>
                  <th className="py-2.5 px-3.5 whitespace-nowrap">Daily Trend</th>
                  <th className="py-2.5 px-3.5 whitespace-nowrap">Govt MSP</th>
                  <th className="py-2.5 px-3.5 whitespace-nowrap">Min / Max Range</th>
                  <th className="py-2.5 px-3.5 whitespace-nowrap">Arrivals</th>
                  <th className="py-2.5 px-3.5 whitespace-nowrap">Quality / Moisture</th>
                  <th className="py-2.5 px-3.5 whitespace-nowrap text-right">Actions</th>
                </tr>
              </thead>
              <tbody className="divide-y divide-[#E2E8F0] text-xs">
                {paginatedPrices.map((item) => {
                  const isUp = item.trend === 'up';
                  return (
                    <tr
                      key={item.id}
                      onClick={() => handleOpenCropDetail(item)}
                      className="hover:bg-[#CCFBF1]/20 transition-colors cursor-pointer"
                    >
                      <td className="py-3.5 px-4">
                        <div className="font-bold text-[#0F172A]">{item.crop}</div>
                        <div className="text-[11px] text-[#64748B]">
                          {[item.variety, item.category].filter(Boolean).join(' • ')}
                        </div>
                      </td>
                      <td className="py-3.5 px-4">
                        <div className="font-semibold text-[#0F172A]">{item.market}</div>
                        <div className="text-[11px] text-[#64748B]">
                          {[item.district, item.state].filter(Boolean).join(', ')}
                        </div>
                      </td>
                      <td className="py-3.5 px-4">
                        <span className="font-extrabold text-[#0F766E] font-mono text-sm">
                          {item.todayPrice != null ? formatCurrency(item.todayPrice) : '—'}
                        </span>
                        <span className="text-[11px] text-[#64748B] ml-0.5">/{item.unit || 'qtl'}</span>
                      </td>
                      <td className="py-3.5 px-4">
                        {item.change ? (
                          <span
                            className={`inline-flex items-center gap-1 px-2 py-0.5 rounded-full text-[11px] font-bold ${isUp ? 'bg-emerald-100 text-emerald-800' : 'bg-rose-100 text-rose-800'
                              }`}
                          >
                            {isUp ? '▲' : '▼'} {item.change}
                          </span>
                        ) : (
                          <span className="text-[#64748B]">—</span>
                        )}
                      </td>
                      <td className="py-3.5 px-4 text-[#0F172A] font-medium">
                        {item.minPrice != null ? formatCurrency(item.minPrice) : '—'} –{' '}
                        {item.maxPrice != null ? formatCurrency(item.maxPrice) : '—'}
                      </td>
                      <td className="py-3.5 px-4 text-[#64748B]">{item.lastUpdated || '—'}</td>
                      <td className="py-3.5 px-4 text-right">
                        <div className="inline-flex items-center gap-1.5">
                          <button
                            type="button"
                            onClick={(e) => {
                              e.stopPropagation();
                              handleOpenCropDetail(item);
                            }}
                            className="p-1.5 rounded-lg border border-[#E2E8F0] hover:bg-slate-100 text-[#0F766E] cursor-pointer"
                            title="View Market Chart"
                          >
                            <BarChart3 className="w-3.5 h-3.5" />
                          </button>
                          <button
                            type="button"
                            onClick={(e) => {
                              e.stopPropagation();
                              toast.success(`Proceeding to sell ${item.crop}.`);
                              if (navigateTo) navigateTo('sell');
                            }}
                            className="px-2.5 py-1.5 rounded-lg bg-[#0F766E] text-white font-bold hover:bg-[#115E59] cursor-pointer"
                          >
                            Sell
                          </button>
                        </div>
                      </td>
                    </tr>
                  );
                })}
              </tbody>
            </table>
          </div>
        </div>
      )}

      {/* Pagination Bar */}
      {totalItems > 0 && (
        <div className="bg-white rounded-2xl border border-[#E2E8F0] p-3.5 px-4 shadow-xs flex flex-col sm:flex-row sm:items-center justify-between gap-3">
          <div className="flex flex-wrap items-center gap-3 text-xs text-[#64748B]">
            <span>
              Showing{' '}
              <strong className="text-[#0F172A]">
                {(currentPage - 1) * pageSize + 1}
              </strong>
              –
              <strong className="text-[#0F172A]">
                {Math.min(currentPage * pageSize, totalItems)}
              </strong>{' '}
              of <strong className="text-[#0F172A]">{totalItems}</strong> commodities
            </span>
            <span className="hidden sm:inline text-slate-300">|</span>
            <div className="flex items-center gap-1.5">
              <span>Rows:</span>
              <select
                value={pageSize}
                onChange={(e) => {
                  setPageSize(Number(e.target.value));
                  setCurrentPage(1);
                }}
                className="px-2 py-1 text-xs bg-[#F8FAFC] border border-[#E2E8F0] rounded-lg text-[#0F172A] font-semibold cursor-pointer focus:outline-none focus:border-[#0F766E]"
              >
                <option value={8}>8</option>
                <option value={12}>12</option>
                <option value={20}>20</option>
              </select>
            </div>
          </div>

          <div className="flex items-center gap-1.5">
            <button
              type="button"
              disabled={currentPage === 1}
              onClick={() => setCurrentPage((p) => Math.max(1, p - 1))}
              className="inline-flex items-center gap-1 px-3 py-1.5 rounded-lg text-xs font-semibold bg-[#F8FAFC] border border-[#E2E8F0] text-[#0F172A] hover:bg-slate-100 disabled:opacity-40 disabled:cursor-not-allowed transition-colors cursor-pointer"
            >
              <ChevronLeft className="w-3.5 h-3.5" />
              <span>Previous</span>
            </button>

            <div className="flex items-center gap-1">
              {Array.from({ length: totalPages }, (_, i) => i + 1).map((page) => (
                <button
                  key={page}
                  type="button"
                  onClick={() => setCurrentPage(page)}
                  className={`w-7 h-7 sm:w-8 sm:h-8 rounded-lg text-xs font-bold transition-all cursor-pointer ${currentPage === page
                      ? 'bg-[#0F766E] text-white shadow-xs'
                      : 'bg-[#F8FAFC] border border-[#E2E8F0] text-[#64748B] hover:text-[#0F172A] hover:bg-slate-100'
                    }`}
                >
                  {page}
                </button>
              ))}
            </div>

            <button
              type="button"
              disabled={currentPage === totalPages}
              onClick={() => setCurrentPage((p) => Math.min(totalPages, p + 1))}
              className="inline-flex items-center gap-1 px-3 py-1.5 rounded-lg text-xs font-semibold bg-[#F8FAFC] border border-[#E2E8F0] text-[#0F172A] hover:bg-slate-100 disabled:opacity-40 disabled:cursor-not-allowed transition-colors cursor-pointer"
            >
              <span>Next</span>
              <ChevronRight className="w-3.5 h-3.5" />
            </button>
          </div>
        </div>
      )}

      {/* Selected Crop Detail & Historical Chart Modal */}
      {selectedCropDetail && (
        <div
          className="fixed inset-0 z-50 flex items-center justify-center p-4 bg-slate-900/40 backdrop-blur-xs transition-opacity"
          role="dialog"
          aria-modal="true"
        >
          <div className="bg-white rounded-2xl shadow-2xl border border-[#E2E8F0] max-w-xl w-full overflow-hidden">
            {/* Modal Header */}
            <div className="p-5 border-b border-[#E2E8F0] flex items-center justify-between gap-3 bg-[#F8FAFC]">
              <div>
                <div className="flex items-center gap-2">
                  <span className="text-xs font-bold text-[#64748B] uppercase tracking-wide">
                    {selectedCropDetail.category || 'Commodity'} Mandi Tracker
                  </span>
                  {selectedCropDetail.grade && (
                    <span className="px-2 py-0.2 rounded-full text-[10px] font-bold bg-[#CCFBF1] text-[#0F766E]">
                      {selectedCropDetail.grade}
                    </span>
                  )}
                </div>
                <h3 className="text-lg font-extrabold text-[#0F766E] mt-0.5">
                  {selectedCropDetail.crop}
                </h3>
                <span className="text-xs text-[#64748B]">
                  {selectedCropDetail.market}
                  {selectedCropDetail.location ? ` • ${selectedCropDetail.location}` : ''}
                </span>
              </div>

              <button
                type="button"
                onClick={() => {
                  setSelectedCropDetail(null);
                  setSelectedChartData(null);
                  setDetailError('');
                }}
                className="p-1.5 rounded-lg text-slate-400 hover:text-slate-600 hover:bg-slate-200/60 transition-colors cursor-pointer"
              >
                <X className="w-5 h-5" />
              </button>
            </div>

            {/* Modal Body */}
            <div className="p-5 space-y-5">
              {detailError && (
                <div className="p-3 rounded-xl bg-red-50 border border-red-200 text-xs font-semibold text-red-700 flex items-center gap-2">
                  <AlertCircle className="w-4 h-4 shrink-0" />
                  <span>{detailError}</span>
                </div>
              )}

              {/* Price Hero Banner */}
              <div className="grid grid-cols-1 sm:grid-cols-2 gap-3">
                <div className="p-3.5 rounded-xl bg-[#CCFBF1]/40 border border-[#14B8A6]/30">
                  <span className="text-[10px] font-bold text-[#0F766E] uppercase tracking-wider block">
                    Modal Spot Price
                  </span>
                  <div className="text-2xl sm:text-3xl font-black text-[#0F766E] tracking-tight mt-0.5 font-mono">
                    {selectedCropDetail.todayPrice != null
                      ? formatCurrency(selectedCropDetail.todayPrice)
                      : '—'}
                    <span className="text-xs font-medium text-[#64748B] ml-1">
                      /{selectedCropDetail.unit || 'qtl'}
                    </span>
                  </div>
                </div>

                <div className="p-3.5 rounded-xl bg-[#F8FAFC] border border-[#E2E8F0]">
                  <span className="text-[10px] font-bold text-[#64748B] uppercase tracking-wider block">
                    Price Range (Min – Max)
                  </span>
                  <div className="text-base font-extrabold text-[#0F172A] mt-0.5">
                    {selectedCropDetail.minPrice != null ? formatCurrency(selectedCropDetail.minPrice) : '—'} –{' '}
                    {selectedCropDetail.maxPrice != null ? formatCurrency(selectedCropDetail.maxPrice) : '—'}
                  </div>
                  <span className="text-xs text-[#64748B] font-medium block mt-1">
                    Avg: {selectedCropDetail.avgPrice != null ? formatCurrency(selectedCropDetail.avgPrice) : '—'}
                  </span>
                </div>
              </div>

              {/* Historical Price Movement Chart */}
              <div>
                <div className="flex items-center justify-between text-xs font-bold text-[#64748B] mb-2 uppercase tracking-wide">
                  <span>Historical Price Movement (₹ / {selectedCropDetail.unit || 'qtl'})</span>
                  {selectedCropDetail.maxPrice != null && (
                    <span className="text-[#0F766E]">High: {formatCurrency(selectedCropDetail.maxPrice)}</span>
                  )}
                </div>

                {isLoadingDetail ? (
                  <div className="h-32 bg-slate-50 rounded-xl border border-slate-200 flex items-center justify-center gap-2 text-xs text-[#64748B]">
                    <Loader2 className="w-4 h-4 animate-spin text-[#0F766E]" />
                    <span>Loading historical chart data...</span>
                  </div>
                ) : chartPoints.length > 0 ? (
                  <div className="flex items-end gap-2.5 h-32 pt-2 pb-2 px-3 bg-slate-50 rounded-xl border border-slate-200">
                    {(() => {
                      const rates = chartPoints.map((p) => Number(p.rate ?? 0));
                      const minR = Math.min(...rates);
                      const maxR = Math.max(...rates);
                      const rangeR = maxR - minR;
                      return chartPoints.map((pt, idx) => {
                        const rate = Number(pt.rate ?? 0);
                        const prevRate = idx > 0 ? Number(chartPoints[idx - 1].rate ?? rate) : rate;
                        const isDown = idx > 0 && rate < prevRate;
                        const heightPct =
                          rangeR > 0
                            ? Math.round(25 + ((rate - minR) / rangeR) * 75)
                            : 60;
                        const barColor =
                          pt.isLatest || pt.isToday
                            ? 'bg-[#0F766E]'
                            : isDown
                              ? 'bg-amber-400 hover:bg-amber-500'
                              : 'bg-[#A3E6B4] hover:bg-[#14B8A6]';
                        return (
                          <div
                            key={pt.dayIndex ?? idx}
                            className="flex-1 flex flex-col items-center justify-end h-full gap-1"
                            title={`${pt.formattedDate || pt.dayLabel}: ${pt.rateFormatted || formatCurrency(pt.rate)}`}
                          >
                            <span className="text-[10px] font-bold text-[#0F172A] opacity-90 font-mono">
                              {pt.rateFormatted || formatCurrency(pt.rate)}
                            </span>
                            <div
                              style={{ height: `${heightPct}%` }}
                              className={`w-full rounded-t-md transition-all duration-300 ${barColor}`}
                            />
                            <span className={`text-[10px] font-semibold ${pt.isLatest || pt.isToday ? 'text-[#0F766E] font-bold' : 'text-[#64748B]'}`}>
                              {pt.dayLabel || pt.formattedDate || `D${idx + 1}`}
                            </span>
                          </div>
                        );
                      });
                    })()}
                  </div>
                ) : chartHistory.length > 0 ? (
                  <div className="flex items-end gap-2.5 h-32 pt-2 pb-2 px-3 bg-slate-50 rounded-xl border border-slate-200">
                    {chartHistory.map((val, idx) => {
                      const minH = Math.min(...chartHistory);
                      const maxH = Math.max(...chartHistory);
                      const range = maxH - minH || 1;
                      const pct = Math.max(25, Math.round(((val - minH) / range) * 85));
                      const isLatest = idx === chartHistory.length - 1;
                      return (
                        <div key={idx} className="flex-1 flex flex-col items-center justify-end h-full gap-1">
                          <span className="text-[10px] font-bold text-[#0F172A] opacity-90 font-mono">
                            {formatCurrency(val)}
                          </span>
                          <div
                            style={{ height: `${pct}%` }}
                            className={`w-full rounded-t-md ${isLatest ? 'bg-[#0F766E]' : 'bg-[#A3E6B4]'}`}
                          />
                          <span className="text-[10px] text-[#64748B]">
                            {isLatest ? 'Latest' : `D-${chartHistory.length - 1 - idx}`}
                          </span>
                        </div>
                      );
                    })}
                  </div>
                ) : (
                  <div className="h-24 bg-slate-50 rounded-xl border border-slate-200 flex items-center justify-center text-xs text-[#64748B]">
                    Historical chart data is not available for this commodity record.
                  </div>
                )}
              </div>

              {/* Mandi & Unit Details Grid (strictly from backend DTO) */}
              <div className="grid grid-cols-2 sm:grid-cols-4 gap-2.5">
                <div className="bg-[#F8FAFC] p-2.5 rounded-xl border border-[#E2E8F0]">
                  <span className="text-[11px] text-[#64748B] block">District</span>
                  <strong className="text-xs font-bold text-[#0F172A] truncate block">
                    {selectedCropDetail.district || '—'}
                  </strong>
                </div>
                <div className="bg-[#F8FAFC] p-2.5 rounded-xl border border-[#E2E8F0]">
                  <span className="text-[11px] text-[#64748B] block">State</span>
                  <strong className="text-xs font-bold text-[#0F172A] truncate block">
                    {selectedCropDetail.state || '—'}
                  </strong>
                </div>
                <div className="bg-[#F8FAFC] p-2.5 rounded-xl border border-[#E2E8F0]">
                  <span className="text-[11px] text-[#64748B] block">Per Kg Rate</span>
                  <strong className="text-xs font-bold text-[#0F766E]">
                    {selectedCropDetail.units?.formattedKg || '—'}
                  </strong>
                </div>
                <div className="bg-[#F8FAFC] p-2.5 rounded-xl border border-[#E2E8F0]">
                  <span className="text-[11px] text-[#64748B] block">Market Date</span>
                  <strong className="text-xs font-bold text-[#0F172A] truncate block">
                    {selectedCropDetail.lastUpdated || '—'}
                  </strong>
                </div>
              </div>
            </div>

            {/* Modal Footer */}
            <div className="p-4 border-t border-[#E2E8F0] bg-[#F8FAFC] flex items-center justify-between gap-3">
              <button
                type="button"
                onClick={() => {
                  const rows = [
                    {
                      crop: selectedCropDetail.crop,
                      mandi: selectedCropDetail.market,
                      todayPrice: selectedCropDetail.todayPrice,
                      minPrice: selectedCropDetail.minPrice,
                      maxPrice: selectedCropDetail.maxPrice,
                      lastUpdated: selectedCropDetail.lastUpdated,
                    },
                  ];
                  exportToCSV(
                    rows,
                    [
                      { key: 'crop', header: 'Crop' },
                      { key: 'mandi', header: 'Mandi' },
                      { key: 'todayPrice', header: 'Modal Price' },
                      { key: 'minPrice', header: 'Min Price' },
                      { key: 'maxPrice', header: 'Max Price' },
                      { key: 'lastUpdated', header: 'Market Date' },
                    ],
                    `mandi_${selectedCropDetail.id}_report.csv`
                  );
                  toast.success('Mandi report exported.');
                }}
                className="inline-flex items-center gap-1.5 px-3 py-1.5 rounded-xl text-xs font-semibold bg-white border border-[#E2E8F0] text-[#0F172A] hover:bg-slate-50 transition-colors cursor-pointer"
              >
                <Download className="w-3.5 h-3.5 stroke-[2]" />
                <span>Export CSV</span>
              </button>

              <div className="flex items-center gap-2">
                <button
                  type="button"
                  onClick={() => {
                    const c = selectedCropDetail;
                    setSelectedCropDetail(null);
                    toast.success(`Opening Sell Products for ${c.crop}.`);
                    if (navigateTo) navigateTo('sell');
                  }}
                  className="inline-flex items-center gap-1.5 px-4 py-2 rounded-xl text-xs font-bold bg-[#0F766E] text-white hover:bg-[#115E59] transition-colors cursor-pointer shadow-xs"
                >
                  <ShoppingBag className="w-3.5 h-3.5 stroke-[2]" />
                  <span>Sell {(selectedCropDetail.crop || '').split(' ')[0]}</span>
                </button>
                <button
                  type="button"
                  onClick={() => {
                    setSelectedCropDetail(null);
                    setSelectedChartData(null);
                    setDetailError('');
                  }}
                  className="px-3.5 py-2 rounded-xl text-xs font-semibold bg-slate-200 hover:bg-slate-300 text-slate-700 transition-colors cursor-pointer"
                >
                  Close
                </button>
              </div>
            </div>
          </div>
        </div>
      )}
    </div>
  );
}
