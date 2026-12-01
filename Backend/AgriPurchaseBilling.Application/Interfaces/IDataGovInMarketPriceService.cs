using System.Threading;
using System.Threading.Tasks;

namespace AgriPurchaseBilling.Application.Interfaces
{
    public interface IDataGovInMarketPriceService
    {
        Task<int> SyncLiveMarketPricesToDatabaseAsync(string state = "All", int limit = 2000, CancellationToken ct = default);
        Task EnsureTodayMarketPricesSyncedAsync(CancellationToken ct = default);
    }
}
