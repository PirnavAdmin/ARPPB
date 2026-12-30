using AgriPurchaseBilling.Application.DTOs;
using AgriPurchaseBilling.Application.Interfaces;

namespace AgriPurchaseBilling.Application.Services
{
    public sealed class PosService : IPosService
    {
        private readonly IPosRepository _repo;

        public PosService(IPosRepository repo)
        {
            _repo = repo;
        }

        private async Task<(PosSessionDto? Session, string? Error)> RequireSessionAsync(long userId, CancellationToken ct)
        {
            if (userId <= 0) return (null, "401|Authentication required.");
            var session = await _repo.GetAuthorizedSessionAsync(userId, ct);
            if (session == null || !session.Authorized || (session.VendorId <= 0 && (!session.StoreId.HasValue || session.StoreId.Value <= 0)))
            {
                return (null, "403|Access denied. Your account is not linked to an authorized POS store.");
            }
            return (session, null);
        }

        public async Task<ApiResponse<PosSessionDto>> GetSessionAsync(long userId, CancellationToken ct = default)
        {
            if (userId <= 0)
            {
                return ApiResponse<PosSessionDto>.Fail("401|SESSION_EXPIRED|Authentication required.");
            }
            var session = await _repo.GetAuthorizedSessionAsync(userId, ct);
            if (session == null || !session.Authorized)
            {
                return ApiResponse<PosSessionDto>.Ok(new PosSessionDto
                {
                    Authorized = false,
                    SessionState = "NEEDS_STORE_SETUP",
                    OwnerType = "Customer",
                    UserId = userId,
                    PosRole = "Owner",
                }, "No POS store found. Ready for store setup.");
            }
            session.SessionState = "READY";
            session.OwnerType = session.VendorId > 0 ? "Vendor" : "Customer";
            if (session.VendorId > 0)
            {
                session.Stores = await _repo.GetStoresAsync(session.VendorId, ct);
            }
            return ApiResponse<PosSessionDto>.Ok(session, "POS session loaded.");
        }

        public async Task<ApiResponse<PosCreateStoreResultDto>> CreateIndependentStoreAsync(long userId, PosCreateStoreRequestDto request, CancellationToken ct = default)
        {
            if (userId <= 0) return ApiResponse<PosCreateStoreResultDto>.Fail("401|Authentication required.");
            if (string.IsNullOrWhiteSpace(request.StoreName)) return ApiResponse<PosCreateStoreResultDto>.Fail("400|Store name is required.");
            if (string.IsNullOrWhiteSpace(request.OwnerName)) return ApiResponse<PosCreateStoreResultDto>.Fail("400|Owner name is required.");
            if (string.IsNullOrWhiteSpace(request.Mobile)) return ApiResponse<PosCreateStoreResultDto>.Fail("400|Mobile number is required.");
            var result = await _repo.CreateIndependentStoreAsync(userId, request, ct);
            return ApiResponse<PosCreateStoreResultDto>.Ok(result, "POS store created successfully.");
        }

        public async Task<ApiResponse<List<PosStoreDto>>> GetStoresAsync(long userId, CancellationToken ct = default)
        {
            var (session, err) = await RequireSessionAsync(userId, ct);
            if (session == null) return ApiResponse<List<PosStoreDto>>.Fail(err!);
            return ApiResponse<List<PosStoreDto>>.Ok(await _repo.GetStoresAsync(session.VendorId, ct));
        }

        public async Task<ApiResponse<List<PosCategoryDto>>> GetCategoriesAsync(long userId, CancellationToken ct = default)
        {
            var (session, err) = await RequireSessionAsync(userId, ct);
            if (session == null) return ApiResponse<List<PosCategoryDto>>.Fail(err!);
            return ApiResponse<List<PosCategoryDto>>.Ok(await _repo.GetCategoriesAsync(session.VendorId, ct));
        }

        public async Task<ApiResponse<PosPagedResultDto<PosProductDto>>> GetProductsAsync(long userId, string? search, string? category, int page, int pageSize, CancellationToken ct = default)
        {
            var (session, err) = await RequireSessionAsync(userId, ct);
            if (session == null) return ApiResponse<PosPagedResultDto<PosProductDto>>.Fail(err!);
            return ApiResponse<PosPagedResultDto<PosProductDto>>.Ok(
                await _repo.GetProductsAsync(session.VendorId, search, category, Math.Max(1, page), Math.Clamp(pageSize, 1, 100), ct));
        }

        public async Task<ApiResponse<PosProductDto>> GetProductByBarcodeAsync(long userId, string barcode, CancellationToken ct = default)
        {
            var (session, err) = await RequireSessionAsync(userId, ct);
            if (session == null) return ApiResponse<PosProductDto>.Fail(err!);
            if (string.IsNullOrWhiteSpace(barcode)) return ApiResponse<PosProductDto>.Fail("400|Barcode or SKU is required.");
            var product = await _repo.GetProductByBarcodeAsync(session.VendorId, barcode.Trim(), ct);
            return product == null
                ? ApiResponse<PosProductDto>.Fail("404|Product not found for this barcode/SKU.")
                : ApiResponse<PosProductDto>.Ok(product);
        }

        public async Task<ApiResponse<List<PosCustomerDto>>> SearchCustomersAsync(long userId, string? search, CancellationToken ct = default)
        {
            var (session, err) = await RequireSessionAsync(userId, ct);
            if (session == null) return ApiResponse<List<PosCustomerDto>>.Fail(err!);
            return ApiResponse<List<PosCustomerDto>>.Ok(await _repo.SearchCustomersAsync(session.VendorId, search, ct));
        }

        public async Task<ApiResponse<PosCustomerDto>> CreateCustomerAsync(long userId, PosCreateCustomerRequestDto request, CancellationToken ct = default)
        {
            var (session, err) = await RequireSessionAsync(userId, ct);
            if (session == null) return ApiResponse<PosCustomerDto>.Fail(err!);
            if (string.IsNullOrWhiteSpace(request.CustomerName)) return ApiResponse<PosCustomerDto>.Fail("400|Customer name is required.");
            if (string.IsNullOrWhiteSpace(request.Mobile)) return ApiResponse<PosCustomerDto>.Fail("400|Mobile number is required.");
            return ApiResponse<PosCustomerDto>.Ok(await _repo.CreateCustomerAsync(session.VendorId, request, ct), "Customer created.");
        }

        public async Task<ApiResponse<PosOrderDto>> CheckoutAsync(long userId, PosCheckoutRequestDto request, CancellationToken ct = default)
        {
            var (session, err) = await RequireSessionAsync(userId, ct);
            if (session == null) return ApiResponse<PosOrderDto>.Fail(err!);
            if (request?.Items == null || request.Items.Count == 0)
                return ApiResponse<PosOrderDto>.Fail("400|Cart is empty.");
            if (request.Items.Any(i => i.ProductId <= 0 || i.Quantity <= 0))
                return ApiResponse<PosOrderDto>.Fail("400|All items must have a valid product and positive quantity.");
            if (request.DiscountAmount < 0 || request.AdditionalCharges < 0)
                return ApiResponse<PosOrderDto>.Fail("400|Discount and additional charges cannot be negative.");

            try
            {
                var order = await _repo.ExecuteCheckoutAsync(session.VendorId, userId, session.CashierName, request, ct);
                return ApiResponse<PosOrderDto>.Ok(order, $"POS invoice {order.InvoiceNumber} created.");
            }
            catch (InvalidOperationException ex)
            {
                return ApiResponse<PosOrderDto>.Fail(ex.Message);
            }
        }

        public async Task<ApiResponse<PosPagedResultDto<PosOrderDto>>> GetOrdersAsync(long userId, string? search, int page, int pageSize, CancellationToken ct = default)
        {
            var (session, err) = await RequireSessionAsync(userId, ct);
            if (session == null) return ApiResponse<PosPagedResultDto<PosOrderDto>>.Fail(err!);
            return ApiResponse<PosPagedResultDto<PosOrderDto>>.Ok(
                await _repo.GetOrdersAsync(session.VendorId, search, Math.Max(1, page), Math.Clamp(pageSize, 1, 100), ct));
        }

        public async Task<ApiResponse<PosOrderDto>> GetOrderByIdAsync(long userId, string idOrInvoice, CancellationToken ct = default)
        {
            var (session, err) = await RequireSessionAsync(userId, ct);
            if (session == null) return ApiResponse<PosOrderDto>.Fail(err!);
            var order = await _repo.GetOrderByIdOrInvoiceAsync(session.VendorId, idOrInvoice, ct);
            return order == null
                ? ApiResponse<PosOrderDto>.Fail("404|POS order not found.")
                : ApiResponse<PosOrderDto>.Ok(order);
        }

        public async Task<ApiResponse<PosOrderDto>> AddPaymentAsync(long userId, long orderId, PosAddPaymentRequestDto request, CancellationToken ct = default)
        {
            var (session, err) = await RequireSessionAsync(userId, ct);
            if (session == null) return ApiResponse<PosOrderDto>.Fail(err!);
            if (request.Amount <= 0) return ApiResponse<PosOrderDto>.Fail("400|Payment amount must be greater than zero.");
            try
            {
                return ApiResponse<PosOrderDto>.Ok(await _repo.AddPaymentAsync(session.VendorId, userId, orderId, request, ct), "Payment recorded.");
            }
            catch (InvalidOperationException ex)
            {
                return ApiResponse<PosOrderDto>.Fail(ex.Message);
            }
        }

        public async Task<ApiResponse<PosOrderDto>> VerifyPaymentAsync(long userId, long paymentId, CancellationToken ct = default)
        {
            var (session, err) = await RequireSessionAsync(userId, ct);
            if (session == null) return ApiResponse<PosOrderDto>.Fail(err!);
            try
            {
                return ApiResponse<PosOrderDto>.Ok(await _repo.VerifyPaymentAsync(session.VendorId, userId, paymentId, ct), "Payment verified.");
            }
            catch (InvalidOperationException ex)
            {
                return ApiResponse<PosOrderDto>.Fail(ex.Message);
            }
        }

        public async Task<ApiResponse<PosOrderDto>> RejectPaymentAsync(long userId, long paymentId, string reason, CancellationToken ct = default)
        {
            var (session, err) = await RequireSessionAsync(userId, ct);
            if (session == null) return ApiResponse<PosOrderDto>.Fail(err!);
            if (string.IsNullOrWhiteSpace(reason)) return ApiResponse<PosOrderDto>.Fail("400|Rejection reason is required.");
            try
            {
                return ApiResponse<PosOrderDto>.Ok(await _repo.RejectPaymentAsync(session.VendorId, userId, paymentId, reason.Trim(), ct), "Payment rejected.");
            }
            catch (InvalidOperationException ex)
            {
                return ApiResponse<PosOrderDto>.Fail(ex.Message);
            }
        }

        public async Task<ApiResponse<List<PosReturnDto>>> GetReturnsAsync(long userId, CancellationToken ct = default)
        {
            var (session, err) = await RequireSessionAsync(userId, ct);
            if (session == null) return ApiResponse<List<PosReturnDto>>.Fail(err!);
            return ApiResponse<List<PosReturnDto>>.Ok(await _repo.GetReturnsAsync(session.VendorId, ct));
        }

        public async Task<ApiResponse<PosReturnDto>> CreateReturnAsync(long userId, PosCreateReturnRequestDto request, CancellationToken ct = default)
        {
            var (session, err) = await RequireSessionAsync(userId, ct);
            if (session == null) return ApiResponse<PosReturnDto>.Fail(err!);
            if (string.IsNullOrWhiteSpace(request.InvoiceNumber) || request.Items.Count == 0)
                return ApiResponse<PosReturnDto>.Fail("400|Invoice number and at least one return item are required.");
            if (string.IsNullOrWhiteSpace(request.Reason))
                return ApiResponse<PosReturnDto>.Fail("400|Return reason is required.");
            try
            {
                return ApiResponse<PosReturnDto>.Ok(await _repo.CreateReturnAsync(session.VendorId, userId, request, ct), "Sales return processed.");
            }
            catch (InvalidOperationException ex)
            {
                return ApiResponse<PosReturnDto>.Fail(ex.Message);
            }
        }

        public async Task<ApiResponse<PosDashboardDto>> GetDashboardAsync(long userId, CancellationToken ct = default)
        {
            var (session, err) = await RequireSessionAsync(userId, ct);
            if (session == null) return ApiResponse<PosDashboardDto>.Fail(err!);
            return ApiResponse<PosDashboardDto>.Ok(await _repo.GetDashboardAsync(session.VendorId, ct));
        }

        public async Task<ApiResponse<List<PosPendingPricingDto>>> GetPendingPricingAsync(long userId, CancellationToken ct = default)
        {
            if (userId <= 0) return ApiResponse<List<PosPendingPricingDto>>.Fail("401|Authentication required.");
            return ApiResponse<List<PosPendingPricingDto>>.Ok(await _repo.GetPendingPricingAsync(userId, ct));
        }

        public async Task<ApiResponse<PosPendingPricingSummaryDto>> GetPendingPricingSummaryAsync(long userId, CancellationToken ct = default)
        {
            if (userId <= 0) return ApiResponse<PosPendingPricingSummaryDto>.Fail("401|Authentication required.");
            return ApiResponse<PosPendingPricingSummaryDto>.Ok(await _repo.GetPendingPricingSummaryAsync(userId, ct));
        }

        public async Task<ApiResponse<PosRetailProductDto>> ActivatePendingPricingAsync(long userId, long pendingId, PosActivatePendingPricingRequestDto request, CancellationToken ct = default)
        {
            if (userId <= 0) return ApiResponse<PosRetailProductDto>.Fail("401|Authentication required.");
            if (request.SellingPrice <= 0) return ApiResponse<PosRetailProductDto>.Fail("400|Selling price must be greater than zero.");
            if (request.Mrp > 0 && request.SellingPrice > request.Mrp) return ApiResponse<PosRetailProductDto>.Fail("400|Selling price cannot exceed MRP.");
            try
            {
                return ApiResponse<PosRetailProductDto>.Ok(await _repo.ActivatePendingPricingAsync(userId, pendingId, request, ct), "Product pricing saved and activated.");
            }
            catch (InvalidOperationException ex)
            {
                return ApiResponse<PosRetailProductDto>.Fail(ex.Message);
            }
        }

        public async Task<ApiResponse<List<PosRetailProductDto>>> GetRetailProductsAsync(long userId, string? search, CancellationToken ct = default)
        {
            if (userId <= 0) return ApiResponse<List<PosRetailProductDto>>.Fail("401|Authentication required.");
            return ApiResponse<List<PosRetailProductDto>>.Ok(await _repo.GetRetailProductsAsync(userId, search, ct));
        }

        public async Task<ApiResponse<PosRetailProductDto>> CreateRetailProductAsync(long userId, PosCreateRetailProductRequestDto request, CancellationToken ct = default)
        {
            if (userId <= 0) return ApiResponse<PosRetailProductDto>.Fail("401|Authentication required.");
            if (string.IsNullOrWhiteSpace(request.ProductName)) return ApiResponse<PosRetailProductDto>.Fail("400|Product name is required.");
            if (request.OpeningStock < 0) return ApiResponse<PosRetailProductDto>.Fail("400|Opening stock cannot be negative.");
            if (request.ActivateImmediately && request.SellingPrice <= 0) return ApiResponse<PosRetailProductDto>.Fail("400|Selling price is required to activate immediately.");
            return ApiResponse<PosRetailProductDto>.Ok(await _repo.CreateRetailProductAsync(userId, request, ct), "Product saved.");
        }
    }
}
