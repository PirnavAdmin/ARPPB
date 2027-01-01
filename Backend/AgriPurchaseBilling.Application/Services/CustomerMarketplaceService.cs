using AgriPurchaseBilling.Application.Configuration;
using AgriPurchaseBilling.Application.DTOs;
using AgriPurchaseBilling.Application.Interfaces;
using Microsoft.Extensions.Options;

namespace AgriPurchaseBilling.Application.Services
{
    public class CustomerMarketplaceService : ICustomerMarketplaceService
    {
        private const int DefaultPage = 1;
        private const int DefaultPageSize = 12;
        private const int MaxPageSize = 200;

        private static readonly HashSet<string> AllowedSortOptions = new(StringComparer.OrdinalIgnoreCase)
        {
            "popular",
            "price_asc",
            "price_desc",
            "recent",
            "newest"
        };

        private static readonly Dictionary<string, string> StockStatusNormalizationMap = new(StringComparer.OrdinalIgnoreCase)
        {
            ["all"] = "all",
            ["in_stock"] = "in_stock",
            ["instock"] = "in_stock",
            ["in stock"] = "in_stock",
            ["low_stock"] = "low_stock",
            ["lowstock"] = "low_stock",
            ["low stock"] = "low_stock",
            ["out_of_stock"] = "out_of_stock",
            ["outofstock"] = "out_of_stock",
            ["out of stock"] = "out_of_stock"
        };

        private readonly ICustomerMarketplaceRepository _repository;
        private readonly MarketplaceRadiusOptions _radiusOptions;

        public CustomerMarketplaceService(
            ICustomerMarketplaceRepository repository,
            IOptions<MarketplaceRadiusOptions> radiusOptions)
        {
            _repository = repository;
            _radiusOptions = radiusOptions?.Value ?? new MarketplaceRadiusOptions();
        }

        public async Task<ApiResponse<List<CustomerMarketplaceCategoryDto>>> GetCategoriesAsync(
            long customerUserId,
            long? deliveryAddressId = null,
            CancellationToken cancellationToken = default)
        {
            if (customerUserId <= 0)
            {
                return ApiResponse<List<CustomerMarketplaceCategoryDto>>.Fail("Invalid customer authentication claim.");
            }

            if (deliveryAddressId.HasValue && deliveryAddressId.Value <= 0)
            {
                return ApiResponse<List<CustomerMarketplaceCategoryDto>>.Fail("DeliveryAddressId must be greater than 0.");
            }

            var loc = await _repository.ResolveCustomerLocationAsync(customerUserId, deliveryAddressId, cancellationToken);
            double lat, lng, radiusKm;
            if (IsValidResolvedLocation(loc, out string locError))
            {
                lat = loc.Latitude!.Value;
                lng = loc.Longitude!.Value;
                radiusKm = _radiusOptions.GetEffectiveRadiusKm();
            }
            else if (!deliveryAddressId.HasValue)
            {
                // Newly registered customers without a saved address can browse all eligible marketplace categories.
                lat = 17.3850;
                lng = 78.4867;
                radiusKm = 50000;
            }
            else
            {
                return ApiResponse<List<CustomerMarketplaceCategoryDto>>.Fail(locError);
            }

            var categories = await _repository.GetCategoriesAsync(
                lat,
                lng,
                radiusKm,
                cancellationToken);

            return ApiResponse<List<CustomerMarketplaceCategoryDto>>.Ok(
                categories,
                $"Retrieved {categories.Count} marketplace category(s) successfully.");
        }

        public async Task<ApiResponse<CustomerMarketplacePagedProductsDto>> GetProductsAsync(
            long customerUserId,
            CustomerMarketplaceProductQueryDto query,
            CancellationToken cancellationToken = default)
        {
            if (customerUserId <= 0)
            {
                return ApiResponse<CustomerMarketplacePagedProductsDto>.Fail("Invalid customer authentication claim.");
            }

            query ??= new CustomerMarketplaceProductQueryDto();

            if (query.DeliveryAddressId.HasValue && query.DeliveryAddressId.Value <= 0)
            {
                return ApiResponse<CustomerMarketplacePagedProductsDto>.Fail("DeliveryAddressId must be greater than 0.");
            }

            if (query.Page < 1)
            {
                return ApiResponse<CustomerMarketplacePagedProductsDto>.Fail("Page must be greater than or equal to 1.");
            }

            if (query.PageSize < 1 || query.PageSize > MaxPageSize)
            {
                return ApiResponse<CustomerMarketplacePagedProductsDto>.Fail($"PageSize must be between 1 and {MaxPageSize}.");
            }

            if (query.MinPrice.HasValue && query.MinPrice.Value < 0)
            {
                return ApiResponse<CustomerMarketplacePagedProductsDto>.Fail("MinPrice cannot be negative.");
            }

            if (query.MaxPrice.HasValue && query.MaxPrice.Value < 0)
            {
                return ApiResponse<CustomerMarketplacePagedProductsDto>.Fail("MaxPrice cannot be negative.");
            }

            if (query.MinPrice.HasValue && query.MaxPrice.HasValue && query.MinPrice.Value > query.MaxPrice.Value)
            {
                return ApiResponse<CustomerMarketplacePagedProductsDto>.Fail("MinPrice cannot be greater than MaxPrice.");
            }

            if (query.VendorId.HasValue && query.VendorId.Value <= 0)
            {
                return ApiResponse<CustomerMarketplacePagedProductsDto>.Fail("VendorId must be greater than 0.");
            }

            string? normalizedGrade = NormalizeFilterOrAll(query.Grade);
            if (normalizedGrade != null)
            {
                return ApiResponse<CustomerMarketplacePagedProductsDto>.Fail(
                    "Grade filtering is not yet supported because vendor_finished_products does not have a QualityGrade column.");
            }

            string? normalizedStockStatus = null;
            if (!string.IsNullOrWhiteSpace(query.StockStatus))
            {
                string rawStock = query.StockStatus.Trim();
                if (!StockStatusNormalizationMap.TryGetValue(rawStock, out normalizedStockStatus))
                {
                    return ApiResponse<CustomerMarketplacePagedProductsDto>.Fail(
                        "Invalid stockStatus value. Supported values are: all, in_stock, low_stock, out_of_stock.");
                }
            }

            string normalizedSort = string.IsNullOrWhiteSpace(query.SortBy)
                ? "recent"
                : query.SortBy.Trim().ToLowerInvariant();

            if (!AllowedSortOptions.Contains(normalizedSort))
            {
                return ApiResponse<CustomerMarketplacePagedProductsDto>.Fail(
                    "Invalid sortBy value. Supported values are: popular, price_asc, price_desc, recent, newest.");
            }

            if (normalizedSort == "newest")
            {
                normalizedSort = "recent";
            }

            var loc = await _repository.ResolveCustomerLocationAsync(customerUserId, query.DeliveryAddressId, cancellationToken);
            double prodLat, prodLng, prodRadiusKm;
            if (IsValidResolvedLocation(loc, out string locError))
            {
                prodLat = loc.Latitude!.Value;
                prodLng = loc.Longitude!.Value;
                prodRadiusKm = _radiusOptions.GetEffectiveRadiusKm();
            }
            else if (!query.DeliveryAddressId.HasValue)
            {
                // Newly registered customers without a saved address can browse all eligible marketplace products.
                prodLat = 17.3850;
                prodLng = 78.4867;
                prodRadiusKm = 50000;
            }
            else
            {
                return ApiResponse<CustomerMarketplacePagedProductsDto>.Fail(locError);
            }

            var sanitizedQuery = new CustomerMarketplaceProductQueryDto
            {
                Category = NormalizeFilterOrAll(query.Category),
                Search = string.IsNullOrWhiteSpace(query.Search) ? null : query.Search.Trim(),
                Location = NormalizeFilterOrAll(query.Location),
                District = NormalizeFilterOrAll(query.District),
                State = NormalizeFilterOrAll(query.State),
                Grade = null,
                VendorId = query.VendorId,
                MinPrice = query.MinPrice,
                MaxPrice = query.MaxPrice,
                StockStatus = normalizedStockStatus,
                InStockOnly = query.InStockOnly,
                SortBy = normalizedSort,
                DeliveryAddressId = loc.AddressId,
                Page = query.Page > 0 ? query.Page : DefaultPage,
                PageSize = query.PageSize > 0 ? query.PageSize : DefaultPageSize
            };

            var result = await _repository.GetProductsAsync(
                sanitizedQuery,
                prodLat,
                prodLng,
                prodRadiusKm,
                cancellationToken);

            return ApiResponse<CustomerMarketplacePagedProductsDto>.Ok(
                result,
                $"Retrieved {result.Items.Count} marketplace product(s) successfully.");
        }

        public async Task<ApiResponse<CustomerMarketplaceProductDetailDto>> GetProductByIdAsync(
            long customerUserId,
            long productId,
            long? deliveryAddressId = null,
            CancellationToken cancellationToken = default)
        {
            if (customerUserId <= 0)
            {
                return ApiResponse<CustomerMarketplaceProductDetailDto>.Fail("Invalid customer authentication claim.");
            }

            if (productId <= 0)
            {
                return ApiResponse<CustomerMarketplaceProductDetailDto>.Fail("Invalid product ID.");
            }

            if (deliveryAddressId.HasValue && deliveryAddressId.Value <= 0)
            {
                return ApiResponse<CustomerMarketplaceProductDetailDto>.Fail("DeliveryAddressId must be greater than 0.");
            }

            var loc = await _repository.ResolveCustomerLocationAsync(customerUserId, deliveryAddressId, cancellationToken);
            if (!IsValidResolvedLocation(loc, out string locError))
            {
                return ApiResponse<CustomerMarketplaceProductDetailDto>.Fail(locError);
            }

            double radiusKm = _radiusOptions.GetEffectiveRadiusKm();
            var product = await _repository.GetProductByIdAsync(
                productId,
                loc.Latitude!.Value,
                loc.Longitude!.Value,
                radiusKm,
                cancellationToken);

            if (product == null)
            {
                return ApiResponse<CustomerMarketplaceProductDetailDto>.Fail("Marketplace product not found.");
            }

            return ApiResponse<CustomerMarketplaceProductDetailDto>.Ok(
                product,
                "Marketplace product details retrieved successfully.");
        }

        private static bool IsValidResolvedLocation(CustomerResolvedLocationResult loc, out string error)
        {
            if (string.Equals(loc.Status, "ADDRESS_NOT_FOUND", StringComparison.OrdinalIgnoreCase))
            {
                error = "A valid delivery address is required to browse available products. Please add or select a delivery address with location coordinates.";
                return false;
            }

            if (!string.Equals(loc.Status, "OK", StringComparison.OrdinalIgnoreCase) ||
                !loc.Latitude.HasValue || !loc.Longitude.HasValue ||
                !double.IsFinite(loc.Latitude.Value) || !double.IsFinite(loc.Longitude.Value) ||
                loc.Latitude.Value < -90.0 || loc.Latitude.Value > 90.0 ||
                loc.Longitude.Value < -180.0 || loc.Longitude.Value > 180.0)
            {
                error = "Delivery address coordinates are missing or invalid. Please update your delivery address location to view nearby products.";
                return false;
            }

            error = string.Empty;
            return true;
        }

        private static string? NormalizeFilterOrAll(string? value)
        {
            if (string.IsNullOrWhiteSpace(value)) return null;
            string trimmed = value.Trim();
            return string.Equals(trimmed, "all", StringComparison.OrdinalIgnoreCase) ? null : trimmed;
        }
    }
}
