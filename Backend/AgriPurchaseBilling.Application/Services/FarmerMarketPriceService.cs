using System.Collections.Generic;
using System.Threading;
using System.Threading.Tasks;
using AgriPurchaseBilling.Application.DTOs;
using AgriPurchaseBilling.Application.Interfaces;

namespace AgriPurchaseBilling.Application.Services
{
    public class FarmerMarketPriceService : IFarmerMarketPriceService
    {
        private readonly IFarmerMarketPriceRepository _repository;
        private readonly IDataGovInMarketPriceService _dataGovInService;

        public FarmerMarketPriceService(
            IFarmerMarketPriceRepository repository,
            IDataGovInMarketPriceService dataGovInService)
        {
            _repository = repository;
            _dataGovInService = dataGovInService;
        }

        public async Task<ApiResponse<List<MarketPriceStateOptionDto>>> GetStatesAsync(CancellationToken ct = default)
        {
            await _dataGovInService.EnsureTodayMarketPricesSyncedAsync(ct);
            var states = await _repository.GetStatesAsync(ct);
            return ApiResponse<List<MarketPriceStateOptionDto>>.Ok(states, "State filter options retrieved successfully from database.");
        }

        public async Task<ApiResponse<List<FarmerMarketPriceItemDto>>> GetMarketPricesAsync(FarmerMarketPriceFilterDto filters, CancellationToken ct = default)
        {
            var (response, _) = await GetMarketPricesWithTotalAsync(filters, ct);
            return response;
        }

        public async Task<(ApiResponse<List<FarmerMarketPriceItemDto>> Response, int TotalCount)> GetMarketPricesWithTotalAsync(FarmerMarketPriceFilterDto filters, CancellationToken ct = default)
        {
            await _dataGovInService.EnsureTodayMarketPricesSyncedAsync(ct);
            var (list, totalCount) = await _repository.GetMarketPricesWithTotalAsync(filters, ct);
            var response = ApiResponse<List<FarmerMarketPriceItemDto>>.Ok(list, $"Retrieved {list.Count} daily market prices directly from database.");
            return (response, totalCount);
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
            await _dataGovInService.EnsureTodayMarketPricesSyncedAsync(ct);
            var commodities = await _repository.GetCommoditiesAsync(state, ct);
            return ApiResponse<List<string>>.Ok(commodities, $"Retrieved {commodities.Count} commodities for state '{state ?? "All"}'.");
        }
    }
}
