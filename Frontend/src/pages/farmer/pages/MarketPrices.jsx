import { useCallback, useEffect, useMemo, useState } from 'react';
import {
  BarChart3,
  ChevronLeft,
  ChevronRight,
  Download,
  MapPin,
  RefreshCw,
  Search,
  ShoppingBag,
  TrendingDown,
  TrendingUp,
  X,
} from 'lucide-react';
import FarmerPageHeader from '../components/FarmerPageHeader';
import FarmerStatCard from '../components/FarmerStatCard';
import { formatCurrency } from '../utils/farmerHelpers';
import { exportToCSV } from '../../../utils/exportUtils';
import {
  fetchFarmerMarketPriceByIdApi,
  fetchFarmerMarketPriceChartApi,
  fetchFarmerMarketPriceCommoditiesApi,
  fetchFarmerMarketPricesApi,
  fetchFarmerMarketPriceStatesApi,
} from '../../../services/farmerMarketPriceService';
import { useFarmer } from '../context/FarmerContext';

const readField = (record, ...keys) => {
  for (const key of keys) {
    if (record?.[key] !== undefined && record?.[key] !== null) return record[key];
  }
  return undefined;
};

const toNumberOrNull = (value) => {
  if (value === undefined || value === null || value === '') return null;
  const parsed = Number(value);
  return Number.isFinite(parsed) ? parsed : null;
};

function normalizeMarketPrice(record = {}) {
  const crop = readField(record, 'crop', 'Crop', 'commodity', 'Commodity') || '';
  const market = readField(record, 'market', 'Market') || '';
  const district = readField(record, 'district', 'District') || '';
  const state = readField(record, 'state', 'State') || '';
  const changeAmount = toNumberOrNull(readField(record, 'changeAmount', 'ChangeAmount'));
  const changePercentage = toNumberOrNull(
    readField(record, 'changePercentage', 'ChangePercentage')
  );
  const suppliedTrend = String(readField(record, 'trend', 'Trend') || '').toLowerCase();

  return {
    id: String(readField(record, 'id', 'Id', 'numericId', 'NumericId') || ''),
    crop,
    category: readField(record, 'category', 'Category') || 'Other',
    variety: readField(record, 'variety', 'Variety') || '',
    grade: readField(record, 'grade', 'Grade') || '',
    market,
    district,
    state,
    location:
      readField(record, 'location', 'Location') ||
      [district, state].filter(Boolean).join(', '),
    todayPrice: toNumberOrNull(readField(record, 'todayPrice', 'TodayPrice')),
    prevPrice: toNumberOrNull(readField(record, 'prevPrice', 'PrevPrice')),
    changeAmount,
    changePercentage,
    changeLabel:
      readField(record, 'changePercentageFormatted', 'ChangePercentageFormatted') ||
      (changePercentage === null ? '' : `${changePercentage > 0 ? '+' : ''}${changePercentage}%`),
    trend:
      suppliedTrend === 'up' || suppliedTrend === 'down' || suppliedTrend === 'stable'
        ? suppliedTrend
        : changeAmount > 0
          ? 'up'
          : changeAmount < 0
            ? 'down'
            : 'stable',
    minPrice: toNumberOrNull(readField(record, 'minPrice', 'MinPrice')),
    maxPrice: toNumberOrNull(readField(record, 'maxPrice', 'MaxPrice')),
    avgPrice: toNumberOrNull(readField(record, 'avgPrice', 'AvgPrice')),
    unit: readField(record, 'unit', 'Unit') || 'qtl',
    lastUpdated: readField(record, 'lastUpdated', 'LastUpdated') || '',
    history: Array.isArray(readField(record, 'history', 'History'))
      ? readField(record, 'history', 'History')
      : [],
  };
}

function getErrorMessage(error, fallback) {
  return error?.message || fallback;
}

export default function MarketPrices() {
  const { navigateTo } = useFarmer();
  const [pricesData, setPricesData] = useState([]);
  const [apiStates, setApiStates] = useState([]);
  const [apiCommodities, setApiCommodities] = useState([]);
  const [isLoading, setIsLoading] = useState(true);
  const [isRefreshing, setIsRefreshing] = useState(false);
  const [priceError, setPriceError] = useState('');
  const [metadataError, setMetadataError] = useState('');
  const [lastSyncedTime, setLastSyncedTime] = useState(null);
  const [search, setSearch] = useState('');
  const [selectedState, setSelectedState] = useState('All');
  const [selectedCommodity, setSelectedCommodity] = useState('All');
  const [selectedCategory, setSelectedCategory] = useState('All');
  const [trendFilter, setTrendFilter] = useState('All');
  const [viewMode, setViewMode] = useState('cards');
  const [currentPage, setCurrentPage] = useState(1);
  const [pageSize, setPageSize] = useState(8);
  const [selectedCropDetail, setSelectedCropDetail] = useState(null);
  const [chartData, setChartData] = useState(null);
  const [detailLoading, setDetailLoading] = useState(false);
  const [detailError, setDetailError] = useState('');

  const refreshMarketData = useCallback(async () => {
    setIsRefreshing(true);
    setPriceError('');
    setMetadataError('');

    const stateParams = selectedState === 'All' ? {} : { state: selectedState };
    const [pricesResult, statesResult, commoditiesResult] = await Promise.allSettled([
      fetchFarmerMarketPricesApi(stateParams),
      fetchFarmerMarketPriceStatesApi(),
      fetchFarmerMarketPriceCommoditiesApi(stateParams),
    ]);

    if (pricesResult.status === 'fulfilled') {
      setPricesData(pricesResult.value.map(normalizeMarketPrice));
      setLastSyncedTime(new Date());
    } else {
      setPricesData([]);
      setPriceError(getErrorMessage(pricesResult.reason, 'Unable to load market prices.'));
    }

    const metadataErrors = [];
    if (statesResult.status === 'fulfilled') {
      setApiStates(statesResult.value);
    } else {
      setApiStates([]);
      metadataErrors.push(getErrorMessage(statesResult.reason, 'States could not be loaded.'));
    }
    if (commoditiesResult.status === 'fulfilled') {
      setApiCommodities(commoditiesResult.value);
    } else {
      setApiCommodities([]);
      metadataErrors.push(
        getErrorMessage(commoditiesResult.reason, 'Commodities could not be loaded.')
      );
    }

    setMetadataError(metadataErrors.join(' '));
    setIsLoading(false);
    setIsRefreshing(false);
  }, [selectedState]);

  useEffect(() => {
    Promise.resolve().then(refreshMarketData);
  }, [refreshMarketData]);

  const categoryOptions = useMemo(
    () => [...new Set(pricesData.map((item) => item.category).filter(Boolean))].sort(),
    [pricesData]
  );
  const stateOptions = useMemo(() => {
    const fromApi = apiStates
      .map((item) => ({
        value: readField(item, 'stateValue', 'StateValue', 'value', 'Value'),
        label: readField(item, 'stateLabel', 'StateLabel', 'label', 'Label'),
      }))
      .filter((item) => item.value && item.value !== 'All');
    const states = fromApi.length
      ? fromApi
      : [...new Set(pricesData.map((item) => item.state).filter(Boolean))].map((state) => ({
          value: state,
          label: state,
        }));
    return [{ value: 'All', label: 'All States' }, ...states];
  }, [apiStates, pricesData]);
  const commodityOptions = useMemo(() => {
    const fromApi = apiCommodities
      .map((item) => (typeof item === 'string' ? item : readField(item, 'name', 'Name', 'crop', 'Crop')))
      .filter(Boolean);
    return fromApi.length
      ? [...new Set(fromApi)]
      : [...new Set(pricesData.map((item) => item.crop).filter(Boolean))];
  }, [apiCommodities, pricesData]);

  const filteredPrices = useMemo(() => {
    const query = search.trim().toLowerCase();
    return pricesData.filter((item) => {
      if (selectedCategory !== 'All' && item.category !== selectedCategory) return false;
      if (
        selectedCommodity !== 'All' &&
        item.crop.toLowerCase() !== String(selectedCommodity).toLowerCase()
      ) {
        return false;
      }
      if (trendFilter !== 'All' && item.trend !== trendFilter) return false;
      if (query) {
        const searchable = [
          item.crop,
          item.variety,
          item.grade,
          item.market,
          item.district,
          item.state,
        ]
          .join(' ')
          .toLowerCase();
        if (!searchable.includes(query)) return false;
      }
      return true;
    });
  }, [pricesData, search, selectedCategory, selectedCommodity, trendFilter]);

  const totalPages = Math.max(1, Math.ceil(filteredPrices.length / pageSize));
  const pageItems = filteredPrices.slice((currentPage - 1) * pageSize, currentPage * pageSize);
  const pricesWithRates = pricesData.filter((item) => item.todayPrice !== null);
  const averagePrice = pricesWithRates.length
    ? pricesWithRates.reduce((sum, item) => sum + item.todayPrice, 0) / pricesWithRates.length
    : null;
  const topMover = [...pricesData]
    .filter((item) => item.changePercentage !== null)
    .sort((a, b) => Math.abs(b.changePercentage) - Math.abs(a.changePercentage))[0];
  const positiveCount = pricesData.filter((item) => item.trend === 'up').length;
  const marketCount = new Set(pricesData.map((item) => item.market).filter(Boolean)).size;

  const openPriceDetails = async (item) => {
    setSelectedCropDetail(item);
    setChartData(null);
    setDetailError('');
    setDetailLoading(true);

    const [detailResult, chartResult] = await Promise.allSettled([
      fetchFarmerMarketPriceByIdApi(item.id),
      fetchFarmerMarketPriceChartApi(item.id),
    ]);
    const errors = [];

    if (detailResult.status === 'fulfilled') {
      setSelectedCropDetail((current) =>
        current ? { ...current, ...normalizeMarketPrice(detailResult.value) } : current
      );
    } else {
      errors.push(getErrorMessage(detailResult.reason, 'Price details could not be loaded.'));
    }

    if (chartResult.status === 'fulfilled') {
      setChartData(chartResult.value);
    } else {
      errors.push(getErrorMessage(chartResult.reason, 'Price history could not be loaded.'));
    }

    setDetailError(errors.join(' '));
    setDetailLoading(false);
  };

  const chartPoints = useMemo(() => {
    const rawPoints = readField(chartData, 'dataPoints', 'DataPoints');
    if (Array.isArray(rawPoints) && rawPoints.length) {
      return rawPoints.map((point, index) => ({
        label:
          readField(point, 'dayLabel', 'DayLabel') ||
          readField(point, 'formattedDate', 'FormattedDate') ||
          `Day ${index + 1}`,
        value: toNumberOrNull(readField(point, 'rate', 'Rate')),
      })).filter((point) => point.value !== null);
    }

    const history = readField(chartData, 'history', 'History') || selectedCropDetail?.history;
    if (Array.isArray(history)) {
      return history.map((value, index) => ({
        label: `Day ${index + 1}`,
        value: toNumberOrNull(value),
      })).filter((point) => point.value !== null);
    }

    return [];
  }, [chartData, selectedCropDetail]);

  const exportPrice = (item) => {
    exportToCSV(
      [{
        crop: item.crop,
        category: item.category,
        market: item.market,
        district: item.district,
        state: item.state,
        todayPrice: item.todayPrice,
        prevPrice: item.prevPrice,
        minPrice: item.minPrice,
        maxPrice: item.maxPrice,
        avgPrice: item.avgPrice,
        unit: item.unit,
        lastUpdated: item.lastUpdated,
      }],
      [
        { key: 'crop', header: 'Commodity' },
        { key: 'category', header: 'Category' },
        { key: 'market', header: 'Market' },
        { key: 'district', header: 'District' },
        { key: 'state', header: 'State' },
        { key: 'todayPrice', header: 'Today Price' },
        { key: 'prevPrice', header: 'Previous Price' },
        { key: 'minPrice', header: 'Minimum Price' },
        { key: 'maxPrice', header: 'Maximum Price' },
        { key: 'avgPrice', header: 'Average Price' },
        { key: 'unit', header: 'Unit' },
        { key: 'lastUpdated', header: 'Last Updated' },
      ],
      `market_price_${item.id || 'record'}.csv`
    );
  };

  const changePage = (page) => setCurrentPage(Math.min(totalPages, Math.max(1, page)));

  return (
    <div className="space-y-5">
      <FarmerPageHeader
        title="Daily Market Prices"
        subtitle="Mandi prices and price history loaded from the Farmer market-price APIs."
        icon={BarChart3}
        badge="Market API"
        actions={
          <div className="flex items-center gap-2 text-xs text-brand-muted">
            {lastSyncedTime && (
              <span>Fetched {lastSyncedTime.toLocaleTimeString('en-IN')}</span>
            )}
            <button
              type="button"
              onClick={refreshMarketData}
              disabled={isRefreshing}
              className="inline-flex items-center gap-2 px-3 py-2 rounded-xl bg-brand-primary text-white font-semibold hover:bg-brand-primary-dark disabled:opacity-60"
            >
              <RefreshCw className={`w-4 h-4 ${isRefreshing ? 'animate-spin' : ''}`} />
              Refresh
            </button>
          </div>
        }
      />

      <div className="grid grid-cols-1 sm:grid-cols-2 xl:grid-cols-4 gap-4">
        <FarmerStatCard
          title="Average Listed Price"
          value={averagePrice === null ? '—' : `${formatCurrency(averagePrice)} / qtl`}
          subtitle={`${pricesData.length} API records`}
          icon={BarChart3}
        />
        <FarmerStatCard
          title="Largest Daily Move"
          value={topMover?.crop || '—'}
          subtitle={topMover?.changeLabel || 'No change data available'}
          icon={topMover?.trend === 'down' ? TrendingDown : TrendingUp}
        />
        <FarmerStatCard
          title="Markets Listed"
          value={String(marketCount)}
          subtitle="Distinct markets in current results"
          icon={MapPin}
        />
        <FarmerStatCard
          title="Prices Increasing"
          value={String(positiveCount)}
          subtitle="Records with an upward trend"
          icon={TrendingUp}
        />
      </div>

      {(priceError || metadataError) && (
        <div className="rounded-xl border border-amber-200 bg-amber-50 p-4 text-sm text-amber-900">
          {priceError && <p>Market prices could not be loaded: {priceError}</p>}
          {metadataError && <p className={priceError ? 'mt-1' : ''}>Filter options: {metadataError}</p>}
          {priceError && (
            <button
              type="button"
              onClick={refreshMarketData}
              className="mt-2 font-semibold underline"
            >
              Try again
            </button>
          )}
        </div>
      )}

      <section className="rounded-2xl border border-brand-border bg-white p-4 sm:p-5 space-y-4">
        <div className="flex flex-col xl:flex-row xl:items-center xl:justify-between gap-3">
          <label className="relative w-full xl:max-w-sm">
            <Search className="absolute left-3 top-1/2 -translate-y-1/2 w-4 h-4 text-slate-400" />
            <input
              value={search}
              onChange={(event) => {
                setSearch(event.target.value);
                setCurrentPage(1);
              }}
              placeholder="Search commodity, market, district..."
              className="w-full rounded-xl border border-slate-200 bg-slate-50 pl-9 pr-3 py-2.5 text-sm outline-none focus:border-teal-600"
            />
          </label>
          <div className="flex flex-wrap gap-2">
            <select
              value={selectedState}
              onChange={(event) => {
                setSelectedState(event.target.value);
                setCurrentPage(1);
              }}
              className="rounded-xl border border-slate-200 bg-slate-50 px-3 py-2 text-sm"
              aria-label="Filter by state"
            >
              {stateOptions.map((state) => (
                <option key={state.value} value={state.value}>{state.label || state.value}</option>
              ))}
            </select>
            <select
              value={selectedCommodity}
              onChange={(event) => {
                setSelectedCommodity(event.target.value);
                setCurrentPage(1);
              }}
              className="rounded-xl border border-slate-200 bg-slate-50 px-3 py-2 text-sm"
              aria-label="Filter by commodity"
            >
              <option value="All">All commodities</option>
              {commodityOptions.map((commodity) => (
                <option key={commodity} value={commodity}>{commodity}</option>
              ))}
            </select>
            <select
              value={trendFilter}
              onChange={(event) => {
                setTrendFilter(event.target.value);
                setCurrentPage(1);
              }}
              className="rounded-xl border border-slate-200 bg-slate-50 px-3 py-2 text-sm"
              aria-label="Filter by price trend"
            >
              <option value="All">All trends</option>
              <option value="up">Increasing</option>
              <option value="down">Decreasing</option>
              <option value="stable">Stable</option>
            </select>
            <div className="inline-flex rounded-xl border border-slate-200 bg-slate-50 p-1">
              <button
                type="button"
                onClick={() => setViewMode('cards')}
                className={`rounded-lg px-3 py-1.5 text-xs font-semibold ${viewMode === 'cards' ? 'bg-teal-700 text-white' : 'text-slate-600'}`}
              >
                Cards
              </button>
              <button
                type="button"
                onClick={() => setViewMode('table')}
                className={`rounded-lg px-3 py-1.5 text-xs font-semibold ${viewMode === 'table' ? 'bg-teal-700 text-white' : 'text-slate-600'}`}
              >
                Table
              </button>
            </div>
          </div>
        </div>

        {categoryOptions.length > 0 && (
          <div className="flex flex-wrap gap-2 border-t border-slate-100 pt-3">
            {['All', ...categoryOptions].map((category) => (
              <button
                key={category}
                type="button"
                onClick={() => {
                  setSelectedCategory(category);
                  setCurrentPage(1);
                }}
                className={`rounded-full px-3 py-1.5 text-xs font-semibold ${selectedCategory === category ? 'bg-teal-700 text-white' : 'bg-slate-100 text-slate-600 hover:bg-slate-200'}`}
              >
                {category === 'All' ? 'All categories' : category}
              </button>
            ))}
          </div>
        )}
      </section>

      {viewMode === 'cards' ? (
        <div className="grid grid-cols-1 md:grid-cols-2 xl:grid-cols-3 gap-4">
          {isLoading ? (
            <div className="col-span-full rounded-2xl bg-white p-10 text-center text-sm text-slate-500">Loading market prices…</div>
          ) : pageItems.length === 0 ? (
            <div className="col-span-full rounded-2xl border border-slate-200 bg-white p-10 text-center text-sm text-slate-500">
              {priceError ? 'Market data is unavailable until the API responds.' : 'No market-price records match these filters.'}
            </div>
          ) : pageItems.map((item) => (
            <article key={item.id || `${item.crop}-${item.market}`} className="rounded-2xl border border-slate-200 bg-white p-4 shadow-sm">
              <div className="flex items-start justify-between gap-3">
                <div className="min-w-0">
                  <h2 className="truncate font-bold text-slate-900">{item.crop || 'Commodity'}</h2>
                  <p className="mt-1 text-xs text-slate-500">{[item.variety, item.grade].filter(Boolean).join(' • ') || 'Variety not provided'}</p>
                </div>
                <span className="rounded-full bg-teal-50 px-2.5 py-1 text-xs font-semibold text-teal-800">{item.category}</span>
              </div>
              <div className="mt-3 flex items-center gap-1.5 text-xs text-slate-600">
                <MapPin className="h-3.5 w-3.5 shrink-0 text-teal-700" />
                <span className="truncate">{item.market || 'Market not provided'}{item.location ? ` · ${item.location}` : ''}</span>
              </div>
              <div className="mt-4 rounded-xl bg-slate-50 p-3">
                <div className="flex items-end justify-between gap-2">
                  <div>
                    <p className="text-[11px] uppercase tracking-wide text-slate-500">Today&apos;s price</p>
                    <p className="mt-1 text-xl font-extrabold text-teal-800">
                      {item.todayPrice === null ? '—' : formatCurrency(item.todayPrice)}
                      <span className="ml-1 text-xs font-medium text-slate-500">/ {item.unit}</span>
                    </p>
                  </div>
                  <div className={`text-right text-xs font-bold ${item.trend === 'down' ? 'text-rose-700' : item.trend === 'up' ? 'text-emerald-700' : 'text-slate-600'}`}>
                    {item.changeLabel || 'Change unavailable'}
                    <p className="mt-1 font-medium text-slate-500">
                      {item.changeAmount === null ? 'Previous-price change unavailable' : `${item.changeAmount > 0 ? '+' : ''}${formatCurrency(item.changeAmount)}`}
                    </p>
                  </div>
                </div>
                <div className="mt-3 grid grid-cols-3 gap-2 border-t border-slate-200 pt-2 text-xs">
                  <span className="text-slate-500">Min <strong className="block text-slate-800">{item.minPrice === null ? '—' : formatCurrency(item.minPrice)}</strong></span>
                  <span className="text-slate-500">Avg <strong className="block text-slate-800">{item.avgPrice === null ? '—' : formatCurrency(item.avgPrice)}</strong></span>
                  <span className="text-slate-500">Max <strong className="block text-slate-800">{item.maxPrice === null ? '—' : formatCurrency(item.maxPrice)}</strong></span>
                </div>
              </div>
              <div className="mt-3 flex items-center justify-between gap-2">
                <span className="truncate text-[11px] text-slate-500">
                  {item.lastUpdated ? `Updated ${item.lastUpdated}` : 'Update time unavailable'}
                </span>
                <div className="flex shrink-0 gap-2">
                  <button type="button" onClick={() => openPriceDetails(item)} disabled={!item.id} className="rounded-lg border border-slate-200 px-2.5 py-1.5 text-xs font-semibold text-slate-700 hover:bg-slate-50 disabled:opacity-50">
                    Price history
                  </button>
                  <button type="button" onClick={() => exportPrice(item)} className="rounded-lg border border-slate-200 p-1.5 text-slate-600 hover:bg-slate-50" aria-label={`Export ${item.crop} price`}>
                    <Download className="h-4 w-4" />
                  </button>
                  {navigateTo && (
                    <button type="button" onClick={() => navigateTo('sell')} className="rounded-lg bg-teal-700 px-2.5 py-1.5 text-xs font-semibold text-white hover:bg-teal-800">
                      <ShoppingBag className="mr-1 inline h-3.5 w-3.5" />Sell
                    </button>
                  )}
                </div>
              </div>
            </article>
          ))}
        </div>
      ) : (
        <div className="overflow-x-auto rounded-2xl border border-slate-200 bg-white">
          <table className="w-full min-w-[900px] text-left text-sm">
            <thead className="bg-slate-50 text-xs uppercase text-slate-500">
              <tr>
                <th className="px-4 py-3">Commodity</th>
                <th className="px-4 py-3">Market</th>
                <th className="px-4 py-3">State</th>
                <th className="px-4 py-3">Today</th>
                <th className="px-4 py-3">Change</th>
                <th className="px-4 py-3">Min / Max</th>
                <th className="px-4 py-3">Last updated</th>
                <th className="px-4 py-3">Actions</th>
              </tr>
            </thead>
            <tbody className="divide-y divide-slate-100">
              {isLoading ? (
                <tr><td colSpan="8" className="px-4 py-10 text-center text-slate-500">Loading market prices…</td></tr>
              ) : pageItems.length === 0 ? (
                <tr><td colSpan="8" className="px-4 py-10 text-center text-slate-500">{priceError ? 'Market data is unavailable until the API responds.' : 'No market-price records match these filters.'}</td></tr>
              ) : pageItems.map((item) => (
                <tr key={item.id || `${item.crop}-${item.market}`}>
                  <td className="px-4 py-3"><strong>{item.crop}</strong><span className="block text-xs text-slate-500">{item.category}</span></td>
                  <td className="px-4 py-3">{item.market || '—'}<span className="block text-xs text-slate-500">{item.district}</span></td>
                  <td className="px-4 py-3">{item.state || '—'}</td>
                  <td className="px-4 py-3 font-semibold">{item.todayPrice === null ? '—' : `${formatCurrency(item.todayPrice)} / ${item.unit}`}</td>
                  <td className={`px-4 py-3 font-semibold ${item.trend === 'down' ? 'text-rose-700' : item.trend === 'up' ? 'text-emerald-700' : 'text-slate-600'}`}>{item.changeLabel || '—'}</td>
                  <td className="px-4 py-3">{item.minPrice === null ? '—' : formatCurrency(item.minPrice)} / {item.maxPrice === null ? '—' : formatCurrency(item.maxPrice)}</td>
                  <td className="px-4 py-3 text-xs text-slate-500">{item.lastUpdated || '—'}</td>
                  <td className="px-4 py-3"><button type="button" onClick={() => openPriceDetails(item)} disabled={!item.id} className="font-semibold text-teal-700 hover:underline disabled:opacity-50">History</button></td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      )}

      {!isLoading && filteredPrices.length > 0 && (
        <div className="flex flex-wrap items-center justify-between gap-3 rounded-xl border border-slate-200 bg-white px-4 py-3 text-xs text-slate-600">
          <span>{filteredPrices.length} price records · Page {currentPage} of {totalPages}</span>
          <div className="flex items-center gap-2">
            <label htmlFor="market-page-size">Rows</label>
            <select
              id="market-page-size"
              value={pageSize}
              onChange={(event) => {
                setPageSize(Number(event.target.value));
                setCurrentPage(1);
              }}
              className="rounded-lg border border-slate-200 px-2 py-1"
            >
              {[8, 16, 24].map((size) => <option key={size} value={size}>{size}</option>)}
            </select>
            <button type="button" onClick={() => changePage(currentPage - 1)} disabled={currentPage === 1} className="rounded-lg border border-slate-200 p-1.5 disabled:opacity-40" aria-label="Previous page">
              <ChevronLeft className="h-4 w-4" />
            </button>
            <button type="button" onClick={() => changePage(currentPage + 1)} disabled={currentPage >= totalPages} className="rounded-lg border border-slate-200 p-1.5 disabled:opacity-40" aria-label="Next page">
              <ChevronRight className="h-4 w-4" />
            </button>
          </div>
        </div>
      )}

      {selectedCropDetail && (
        <div className="fixed inset-0 z-50 flex items-center justify-center bg-slate-900/50 p-4" role="dialog" aria-modal="true" aria-labelledby="market-detail-title">
          <section className="w-full max-w-2xl overflow-hidden rounded-2xl bg-white shadow-2xl">
            <header className="flex items-start justify-between border-b border-slate-200 bg-slate-50 p-5">
              <div>
                <p className="text-xs font-semibold uppercase tracking-wide text-teal-700">{selectedCropDetail.category}</p>
                <h2 id="market-detail-title" className="mt-1 text-xl font-bold text-slate-900">{selectedCropDetail.crop}</h2>
                <p className="mt-1 text-sm text-slate-500">{selectedCropDetail.market} · {selectedCropDetail.location}</p>
              </div>
              <button type="button" onClick={() => setSelectedCropDetail(null)} className="rounded-lg p-2 text-slate-500 hover:bg-slate-200" aria-label="Close market price details">
                <X className="h-5 w-5" />
              </button>
            </header>
            <div className="space-y-5 p-5">
              {detailLoading ? (
                <p className="text-sm text-slate-500">Loading price details and chart…</p>
              ) : detailError ? (
                <p className="rounded-lg bg-amber-50 p-3 text-sm text-amber-800">{detailError}</p>
              ) : null}
              <div className="grid grid-cols-2 gap-3 sm:grid-cols-4">
                {[
                  ['Today', selectedCropDetail.todayPrice],
                  ['Previous', selectedCropDetail.prevPrice],
                  ['Minimum', selectedCropDetail.minPrice],
                  ['Maximum', selectedCropDetail.maxPrice],
                ].map(([label, value]) => (
                  <div key={label} className="rounded-xl bg-slate-50 p-3">
                    <p className="text-xs text-slate-500">{label}</p>
                    <p className="mt-1 font-bold text-slate-900">{value === null ? '—' : formatCurrency(value)}</p>
                  </div>
                ))}
              </div>
              <div>
                <div className="mb-3 flex items-center justify-between">
                  <h3 className="font-semibold text-slate-800">Price history</h3>
                  <span className="text-xs text-slate-500">{selectedCropDetail.unit} · API chart data</span>
                </div>
                {chartPoints.length ? (
                  <div className="flex h-48 items-end gap-3 rounded-xl border border-slate-200 bg-slate-50 px-4 pb-3 pt-5">
                    {chartPoints.map((point, index) => {
                      const values = chartPoints.map((entry) => entry.value);
                      const min = Math.min(...values);
                      const max = Math.max(...values);
                      const height = max === min ? 65 : 25 + ((point.value - min) / (max - min)) * 65;
                      return (
                        <div key={`${point.label}-${index}`} className="flex h-full flex-1 flex-col items-center justify-end gap-2">
                          <span className="text-[10px] font-semibold text-slate-700">{formatCurrency(point.value)}</span>
                          <div className="w-full rounded-t-md bg-teal-600" style={{ height: `${height}%` }} title={`${point.label}: ${formatCurrency(point.value)}`} />
                          <span className="max-w-full truncate text-[10px] text-slate-500">{point.label}</span>
                        </div>
                      );
                    })}
                  </div>
                ) : (
                  <p className="rounded-xl border border-dashed border-slate-300 p-6 text-center text-sm text-slate-500">
                    {detailLoading ? 'Loading chart…' : 'No historical price points are available from the API.'}
                  </p>
                )}
              </div>
              <p className="text-xs text-slate-500">
                {selectedCropDetail.lastUpdated ? `Last updated: ${selectedCropDetail.lastUpdated}` : 'Last update time not provided by the API.'}
              </p>
            </div>
            <footer className="flex justify-end gap-2 border-t border-slate-200 bg-slate-50 p-4">
              <button type="button" onClick={() => exportPrice(selectedCropDetail)} className="inline-flex items-center gap-2 rounded-xl border border-slate-200 bg-white px-3 py-2 text-sm font-semibold text-slate-700 hover:bg-slate-100">
                <Download className="h-4 w-4" /> Export
              </button>
              <button type="button" onClick={() => setSelectedCropDetail(null)} className="rounded-xl bg-teal-700 px-4 py-2 text-sm font-semibold text-white hover:bg-teal-800">Close</button>
            </footer>
          </section>
        </div>
      )}
    </div>
  );
}
