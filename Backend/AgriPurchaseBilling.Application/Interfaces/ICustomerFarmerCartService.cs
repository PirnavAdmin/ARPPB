using System.Threading;
using System.Threading.Tasks;
using AgriPurchaseBilling.Application.DTOs;

namespace AgriPurchaseBilling.Application.Interfaces
{
    public interface ICustomerFarmerCartService
    {
        Task<ApiResponse<CommonCustomerCartResponseDto>> GetFarmerCartAsync(long customerUserId, CancellationToken cancellationToken = default);
        Task<ApiResponse<CommonCustomerCartResponseDto>> AddFarmerCartItemAsync(long customerUserId, AddFarmerCartItemRequestDto request, CancellationToken cancellationToken = default);
        Task<ApiResponse<CommonCustomerCartResponseDto>> UpdateFarmerCartQuantityAsync(long customerUserId, long farmerCropId, UpdateFarmerCartQuantityRequestDto request, CancellationToken cancellationToken = default);
        Task<ApiResponse<CommonCustomerCartResponseDto>> RemoveFarmerCartItemAsync(long customerUserId, long farmerCropId, CancellationToken cancellationToken = default);
        Task<ApiResponse<CommonCustomerCartResponseDto>> ClearFarmerCartAsync(long customerUserId, CancellationToken cancellationToken = default);
        Task<ApiResponse<object>> CheckoutFarmerCartAsync(long customerUserId, CustomerCheckoutRequestDto? request = null, CancellationToken cancellationToken = default);
    }
}

