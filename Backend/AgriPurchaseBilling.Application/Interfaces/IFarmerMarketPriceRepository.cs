using System;
using System.Collections.Generic;
using System.Threading;
using System.Threading.Tasks;
using AgriPurchaseBilling.Application.DTOs;
using AgriPurchaseBilling.Domain.Entities;

namespace AgriPurchaseBilling.Application.Interfaces
{
    public interface IFarmerMarketPriceRepository
    {
        Task<List<MarketPriceStateOptionDto>> GetStatesAsync(CancellationToken ct = default);
        Task<List<string>> GetCommoditiesAsync(string? state, CancellationToken ct = default);
        Task<List<FarmerMarketPriceItemDto>> GetMarketPricesAsync(FarmerMarketPriceFilterDto filters, CancellationToken ct = default);
        Task<(List<FarmerMarketPriceItemDto> Items, int TotalCount)> GetMarketPricesWithTotalAsync(FarmerMarketPriceFilterDto filters, CancellationToken ct = default);
        Task<FarmerMarketPriceItemDto?> GetByIdAsync(string idOrCode, CancellationToken ct = default);
        Task<FarmerMarketPriceChartDto?> GetChartAsync(string idOrCode, CancellationToken ct = default);
        Task BulkUpsertDailyMarketPricesAsync(IEnumerable<DailyMarketPrice> prices, CancellationToken ct = default);
        Task<int> GetTotalCountAsync(CancellationToken ct = default);
        Task<DateTime?> GetLatestArrivalDateAsync(CancellationToken ct = default);
        Task<(DateTime? LatestDate, int TotalRecords, int LatestDateRecords)> GetMarketPriceSyncStatusAsync(CancellationToken ct = default);
        Task<int> CleanupKeepingLatestDaysAsync(int keepDays = 5, CancellationToken ct = default);
    }
}
