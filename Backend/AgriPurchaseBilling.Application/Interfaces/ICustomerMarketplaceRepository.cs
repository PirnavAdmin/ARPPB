using AgriPurchaseBilling.Application.DTOs;

namespace AgriPurchaseBilling.Application.Interfaces
{
    public sealed record CustomerResolvedLocationResult(
        string Status,
        long? AddressId,
        double? Latitude,
        double? Longitude);

    public interface ICustomerMarketplaceRepository
    {
        Task<CustomerResolvedLocationResult> ResolveCustomerLocationAsync(
            long customerUserId,
            long? deliveryAddressId = null,
            CancellationToken cancellationToken = default);

        Task<List<CustomerMarketplaceCategoryDto>> GetCategoriesAsync(
            double customerLatitude,
            double customerLongitude,
            double maxRadiusKm,
            CancellationToken cancellationToken = default);

        Task<CustomerMarketplacePagedProductsDto> GetProductsAsync(
            CustomerMarketplaceProductQueryDto query,
            double customerLatitude,
            double customerLongitude,
            double maxRadiusKm,
            CancellationToken cancellationToken = default);

        Task<CustomerMarketplaceProductDetailDto?> GetProductByIdAsync(
            long productId,
            double customerLatitude,
            double customerLongitude,
            double maxRadiusKm,
            CancellationToken cancellationToken = default);
    }
}
