using System.Collections.Generic;
using System.Threading;
using System.Threading.Tasks;
using AgriPurchaseBilling.Application.DTOs;
using AgriPurchaseBilling.Domain.Entities;

namespace AgriPurchaseBilling.Application.Interfaces
{
    public interface ICustomerFarmerCartRepository
    {
        Task<List<CommonCustomerCartItemDto>> GetFarmerCartItemsAsync(long customerUserId, CancellationToken cancellationToken = default);
        Task<FarmerCrop?> GetEligibleFarmerCropAsync(long farmerCropId, CancellationToken cancellationToken = default);
        Task<CustomerFarmerCartItem?> GetCartItemAsync(long customerUserId, long farmerCropId, CancellationToken cancellationToken = default);
        Task AddCartItemAsync(CustomerFarmerCartItem item, CancellationToken cancellationToken = default);
        Task UpdateCartItemAsync(CustomerFarmerCartItem item, CancellationToken cancellationToken = default);
        Task RemoveCartItemAsync(CustomerFarmerCartItem item, CancellationToken cancellationToken = default);
        Task ClearFarmerCartAsync(long customerUserId, CancellationToken cancellationToken = default);
        Task<ApiResponse<object>> ExecuteFarmerCheckoutAsync(long customerUserId, CustomerCheckoutRequestDto? request = null, CancellationToken cancellationToken = default);
    }
}

