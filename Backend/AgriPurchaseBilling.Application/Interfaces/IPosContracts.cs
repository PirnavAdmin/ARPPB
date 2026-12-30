using AgriPurchaseBilling.Application.DTOs;

namespace AgriPurchaseBilling.Application.Interfaces
{
    public interface IPosRepository
    {
        Task<PosSessionDto?> GetAuthorizedSessionAsync(long userId, CancellationToken ct = default);
        Task<PosCreateStoreResultDto> CreateIndependentStoreAsync(long userId, PosCreateStoreRequestDto request, CancellationToken ct = default);
        Task<List<PosStoreDto>> GetStoresAsync(long vendorId, CancellationToken ct = default);
        Task<List<PosCategoryDto>> GetCategoriesAsync(long vendorId, CancellationToken ct = default);
        Task<PosPagedResultDto<PosProductDto>> GetProductsAsync(long vendorId, string? search, string? category, int page, int pageSize, CancellationToken ct = default);
        Task<PosProductDto?> GetProductByBarcodeAsync(long vendorId, string barcode, CancellationToken ct = default);
        Task<List<PosCustomerDto>> SearchCustomersAsync(long vendorId, string? search, CancellationToken ct = default);
        Task<PosCustomerDto> CreateCustomerAsync(long vendorId, PosCreateCustomerRequestDto request, CancellationToken ct = default);
        Task<PosOrderDto> ExecuteCheckoutAsync(long vendorId, long userId, string cashierName, PosCheckoutRequestDto request, CancellationToken ct = default);
        Task<PosPagedResultDto<PosOrderDto>> GetOrdersAsync(long vendorId, string? search, int page, int pageSize, CancellationToken ct = default);
        Task<PosOrderDto?> GetOrderByIdOrInvoiceAsync(long vendorId, string idOrInvoice, CancellationToken ct = default);
        Task<PosOrderDto> AddPaymentAsync(long vendorId, long userId, long orderId, PosAddPaymentRequestDto request, CancellationToken ct = default);
        Task<PosOrderDto> VerifyPaymentAsync(long vendorId, long userId, long paymentId, CancellationToken ct = default);
        Task<PosOrderDto> RejectPaymentAsync(long vendorId, long userId, long paymentId, string reason, CancellationToken ct = default);
        Task<List<PosReturnDto>> GetReturnsAsync(long vendorId, CancellationToken ct = default);
        Task<PosReturnDto> CreateReturnAsync(long vendorId, long userId, PosCreateReturnRequestDto request, CancellationToken ct = default);
        Task<PosDashboardDto> GetDashboardAsync(long vendorId, CancellationToken ct = default);
        Task<List<PosPendingPricingDto>> GetPendingPricingAsync(long ownerUserId, CancellationToken ct = default);
        Task<PosPendingPricingSummaryDto> GetPendingPricingSummaryAsync(long ownerUserId, CancellationToken ct = default);
        Task<PosRetailProductDto> ActivatePendingPricingAsync(long ownerUserId, long pendingId, PosActivatePendingPricingRequestDto request, CancellationToken ct = default);
        Task<List<PosRetailProductDto>> GetRetailProductsAsync(long ownerUserId, string? search, CancellationToken ct = default);
        Task<PosRetailProductDto> CreateRetailProductAsync(long ownerUserId, PosCreateRetailProductRequestDto request, CancellationToken ct = default);
    }

    public interface IPosService
    {
        Task<ApiResponse<PosSessionDto>> GetSessionAsync(long userId, CancellationToken ct = default);
        Task<ApiResponse<PosCreateStoreResultDto>> CreateIndependentStoreAsync(long userId, PosCreateStoreRequestDto request, CancellationToken ct = default);
        Task<ApiResponse<List<PosStoreDto>>> GetStoresAsync(long userId, CancellationToken ct = default);
        Task<ApiResponse<List<PosCategoryDto>>> GetCategoriesAsync(long userId, CancellationToken ct = default);
        Task<ApiResponse<PosPagedResultDto<PosProductDto>>> GetProductsAsync(long userId, string? search, string? category, int page, int pageSize, CancellationToken ct = default);
        Task<ApiResponse<PosProductDto>> GetProductByBarcodeAsync(long userId, string barcode, CancellationToken ct = default);
        Task<ApiResponse<List<PosCustomerDto>>> SearchCustomersAsync(long userId, string? search, CancellationToken ct = default);
        Task<ApiResponse<PosCustomerDto>> CreateCustomerAsync(long userId, PosCreateCustomerRequestDto request, CancellationToken ct = default);
        Task<ApiResponse<PosOrderDto>> CheckoutAsync(long userId, PosCheckoutRequestDto request, CancellationToken ct = default);
        Task<ApiResponse<PosPagedResultDto<PosOrderDto>>> GetOrdersAsync(long userId, string? search, int page, int pageSize, CancellationToken ct = default);
        Task<ApiResponse<PosOrderDto>> GetOrderByIdAsync(long userId, string idOrInvoice, CancellationToken ct = default);
        Task<ApiResponse<PosOrderDto>> AddPaymentAsync(long userId, long orderId, PosAddPaymentRequestDto request, CancellationToken ct = default);
        Task<ApiResponse<PosOrderDto>> VerifyPaymentAsync(long userId, long paymentId, CancellationToken ct = default);
        Task<ApiResponse<PosOrderDto>> RejectPaymentAsync(long userId, long paymentId, string reason, CancellationToken ct = default);
        Task<ApiResponse<List<PosReturnDto>>> GetReturnsAsync(long userId, CancellationToken ct = default);
        Task<ApiResponse<PosReturnDto>> CreateReturnAsync(long userId, PosCreateReturnRequestDto request, CancellationToken ct = default);
        Task<ApiResponse<PosDashboardDto>> GetDashboardAsync(long userId, CancellationToken ct = default);
        Task<ApiResponse<List<PosPendingPricingDto>>> GetPendingPricingAsync(long userId, CancellationToken ct = default);
        Task<ApiResponse<PosPendingPricingSummaryDto>> GetPendingPricingSummaryAsync(long userId, CancellationToken ct = default);
        Task<ApiResponse<PosRetailProductDto>> ActivatePendingPricingAsync(long userId, long pendingId, PosActivatePendingPricingRequestDto request, CancellationToken ct = default);
        Task<ApiResponse<List<PosRetailProductDto>>> GetRetailProductsAsync(long userId, string? search, CancellationToken ct = default);
        Task<ApiResponse<PosRetailProductDto>> CreateRetailProductAsync(long userId, PosCreateRetailProductRequestDto request, CancellationToken ct = default);
    }
}
