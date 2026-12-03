using System.Threading;
using System.Threading.Tasks;
using AgriPurchaseBilling.Application.DTOs;

namespace AgriPurchaseBilling.Application.Interfaces
{
    public interface IFarmerDashboardService
    {
        Task<FarmerDashboardResponseDto?> GetDashboardAsync(long userId, CancellationToken cancellationToken = default);
    }
}
