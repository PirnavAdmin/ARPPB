using AgriPurchaseBilling.Application.DTOs;

namespace AgriPurchaseBilling.Application.Interfaces
{
    public interface ICustomerMarketplaceService
    {
        Task<ApiResponse<List<CustomerMarketplaceCategoryDto>>> GetCategoriesAsync(
            long customerUserId,
            long? deliveryAddressId = null,
            CancellationToken cancellationToken = default);

        Task<ApiResponse<CustomerMarketplacePagedProductsDto>> GetProductsAsync(
            long customerUserId,
            CustomerMarketplaceProductQueryDto query,
            CancellationToken cancellationToken = default);

        Task<ApiResponse<CustomerMarketplaceProductDetailDto>> GetProductByIdAsync(
            long customerUserId,
            long productId,
            long? deliveryAddressId = null,
            CancellationToken cancellationToken = default);
    }
}
