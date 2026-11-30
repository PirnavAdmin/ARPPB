using System;
using System.Collections.Generic;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;
using AgriPurchaseBilling.Application.DTOs;
using AgriPurchaseBilling.Application.Interfaces;
using Microsoft.Extensions.Caching.Memory;
using Microsoft.Extensions.Logging;

namespace AgriPurchaseBilling.Application.Services
{
    public class FarmerMarketPriceService : IFarmerMarketPriceService
    {
        private readonly IFarmerMarketPriceRepository _repository;
        private readonly IDataGovInMarketPriceService _dataGovInService;
        private readonly IMemoryCache _cache;
        private readonly ILogger<FarmerMarketPriceService> _logger;

        private static bool _syncInitiated = false;
        private static readonly object _syncLock = new();

        public FarmerMarketPriceService(
            IFarmerMarketPriceRepository repository,
            IDataGovInMarketPriceService dataGovInService,
            IMemoryCache cache,
            ILogger<FarmerMarketPriceService> logger)
        {
            _repository = repository;
            _dataGovInService = dataGovInService;
            _cache = cache;
            _logger = logger;
        }

        private async Task EnsureDailyPricesLoadedAsync(CancellationToken ct = default)
        {
            const string cacheKey = "daily_prices_db_synced_today";
            if (_cache.TryGetValue(cacheKey, out bool synced) && synced)
            {
                return;
            }

            int count = await _repository.GetTotalCountAsync(ct);
            if (count > 0)
            {
                // Database already has records, cache the state for 2 hours
                _cache.Set(cacheKey, true, TimeSpan.FromHours(2));
                return;
            }

            // Database is empty - trigger sync to populate it from data.gov.in
            lock (_syncLock)
            {
                if (_syncInitiated) return;
                _syncInitiated = true;
            }

            try
            {
                _logger.LogInformation("[FarmerMarketPriceService] Database has 0 market prices. Initiating initial live sync from data.gov.in...");
                int syncedCount = await _dataGovInService.SyncLiveMarketPricesToDatabaseAsync("All", 1500, ct);
                if (syncedCount > 0)
                {
                    _cache.Set(cacheKey, true, TimeSpan.FromHours(4));
                    _logger.LogInformation("[FarmerMarketPriceService] Successfully synced {Count} live mandi records into MySQL.", syncedCount);
                }
            }
            catch (Exception ex)
            {
                _logger.LogError(ex, "[FarmerMarketPriceService] Initial live sync failed.");
            }
            finally
            {
                _syncInitiated = false;
            }
        }

        public async Task<ApiResponse<List<MarketPriceStateOptionDto>>> GetStatesAsync(CancellationToken ct = default)
        {
            await EnsureDailyPricesLoadedAsync(ct);
            var states = await _repository.GetStatesAsync(ct);
            return ApiResponse<List<MarketPriceStateOptionDto>>.Ok(states, "State filter options retrieved successfully from database.");
        }

        public async Task<ApiResponse<List<FarmerMarketPriceItemDto>>> GetMarketPricesAsync(FarmerMarketPriceFilterDto filters, CancellationToken ct = default)
        {
            await EnsureDailyPricesLoadedAsync(ct);
            var list = await _repository.GetMarketPricesAsync(filters, ct);
            return ApiResponse<List<FarmerMarketPriceItemDto>>.Ok(list, $"Retrieved {list.Count} daily market prices directly from database.");
        }

        public async Task<ApiResponse<FarmerMarketPriceItemDto>> GetByIdAsync(string idOrCode, CancellationToken ct = default)
        {
            if (string.IsNullOrWhiteSpace(idOrCode))
            {
                return ApiResponse<FarmerMarketPriceItemDto>.Fail("Commodity ID or code is required.");
            }

            var item = await _repository.GetByIdAsync(idOrCode, ct);
            if (item == null)
            {
                return ApiResponse<FarmerMarketPriceItemDto>.Fail($"Market price item '{idOrCode}' not found.");
            }

            return ApiResponse<FarmerMarketPriceItemDto>.Ok(item, "Market price details retrieved successfully.");
        }

        public async Task<ApiResponse<FarmerMarketPriceChartDto>> GetChartAsync(string idOrCode, CancellationToken ct = default)
        {
            if (string.IsNullOrWhiteSpace(idOrCode))
            {
                return ApiResponse<FarmerMarketPriceChartDto>.Fail("Commodity ID or code is required.");
            }

            var chart = await _repository.GetChartAsync(idOrCode, ct);
            if (chart == null)
            {
                return ApiResponse<FarmerMarketPriceChartDto>.Fail($"Market price trend for '{idOrCode}' not found.");
            }

            return ApiResponse<FarmerMarketPriceChartDto>.Ok(chart, "Commodity price movement trend retrieved successfully.");
        }

        public async Task<ApiResponse<List<string>>> GetCommoditiesAsync(string? state, CancellationToken ct = default)
        {
            var commodities = await _repository.GetCommoditiesAsync(state, ct);
            return ApiResponse<List<string>>.Ok(commodities, $"Retrieved {commodities.Count} commodities for state '{state ?? "All"}'.");
        }
    }
}
