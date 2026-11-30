using System.Collections.Generic;
using System.Threading;
using System.Threading.Tasks;
using AgriPurchaseBilling.Application.DTOs;

namespace AgriPurchaseBilling.Application.Interfaces
{
    public interface IDataGovInMarketPriceService
    {
        Task<int> SyncLiveMarketPricesToDatabaseAsync(string state = "All", int limit = 1000, CancellationToken ct = default);
        Task<List<FarmerMarketPriceItemDto>> FetchLivePricesDirectlyAsync(FarmerMarketPriceFilterDto filters, CancellationToken ct = default);
    }
}
