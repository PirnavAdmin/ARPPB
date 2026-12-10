using System.Threading;
using System.Threading.Tasks;
using AgriPurchaseBilling.Application.DTOs;

namespace AgriPurchaseBilling.Application.Interfaces
{
    public interface IReverseGeocodingService
    {
        Task<ApiResponse<ReverseGeocodeDto>> ReverseGeocodeAsync(
            double lat,
            double lng,
            CancellationToken cancellationToken = default);
    }
}

