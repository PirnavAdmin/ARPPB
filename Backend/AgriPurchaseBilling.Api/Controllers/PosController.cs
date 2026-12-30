using System.Security.Claims;
using AgriPurchaseBilling.Application.DTOs;
using AgriPurchaseBilling.Application.Interfaces;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;

namespace AgriPurchaseBilling.Api.Controllers
{
    [ApiController]
    [Authorize]
    [Route("api/v1/pos")]
    [Produces("application/json")]
    public sealed class PosController : ControllerBase
    {
        private readonly IPosService _posService;

        public PosController(IPosService posService)
        {
            _posService = posService;
        }

        private long GetUserId()
        {
            var raw = User.FindFirstValue(ClaimTypes.NameIdentifier);
            return long.TryParse(raw, out var id) && id > 0 ? id : 0;
        }

        private IActionResult MapError<T>(ApiResponse<T> res)
        {
            if (res.Success) return Ok(res);
            if (res.Message.StartsWith("401|")) return Unauthorized(ApiResponse<T>.Fail(res.Message[4..]));
            if (res.Message.StartsWith("403|")) return StatusCode(403, ApiResponse<T>.Fail(res.Message[4..]));
            if (res.Message.StartsWith("404|")) return NotFound(ApiResponse<T>.Fail(res.Message[4..]));
            if (res.Message.StartsWith("409|")) return Conflict(ApiResponse<T>.Fail(res.Message[4..]));
            return BadRequest(ApiResponse<T>.Fail(res.Message.StartsWith("400|") ? res.Message[4..] : res.Message));
        }

        [HttpGet("session")]
        public async Task<IActionResult> GetSession(CancellationToken ct) =>
            MapError(await _posService.GetSessionAsync(GetUserId(), ct));

        [HttpPost("stores")]
        public async Task<IActionResult> CreateStore([FromBody] PosCreateStoreRequestDto request, CancellationToken ct) =>
            MapError(await _posService.CreateIndependentStoreAsync(GetUserId(), request, ct));

        [HttpGet("stores")]
        public async Task<IActionResult> GetStores(CancellationToken ct) =>
            MapError(await _posService.GetStoresAsync(GetUserId(), ct));

        [HttpGet("dashboard")]
        public async Task<IActionResult> GetDashboard(CancellationToken ct) =>
            MapError(await _posService.GetDashboardAsync(GetUserId(), ct));

        [HttpGet("categories")]
        public async Task<IActionResult> GetCategories(CancellationToken ct) =>
            MapError(await _posService.GetCategoriesAsync(GetUserId(), ct));

        [HttpGet("products")]
        public async Task<IActionResult> GetProducts(
            [FromQuery] string? search,
            [FromQuery] string? category,
            [FromQuery] int page = 1,
            [FromQuery] int pageSize = 20,
            CancellationToken ct = default) =>
            MapError(await _posService.GetProductsAsync(GetUserId(), search, category, page, pageSize, ct));

        [HttpGet("products/barcode/{barcode}")]
        public async Task<IActionResult> GetProductByBarcode([FromRoute] string barcode, CancellationToken ct) =>
            MapError(await _posService.GetProductByBarcodeAsync(GetUserId(), barcode, ct));

        [HttpGet("customers")]
        public async Task<IActionResult> SearchCustomers([FromQuery] string? search, CancellationToken ct) =>
            MapError(await _posService.SearchCustomersAsync(GetUserId(), search, ct));

        [HttpPost("customers")]
        public async Task<IActionResult> CreateCustomer([FromBody] PosCreateCustomerRequestDto request, CancellationToken ct) =>
            MapError(await _posService.CreateCustomerAsync(GetUserId(), request, ct));

        [HttpPost("checkout")]
        public async Task<IActionResult> Checkout([FromBody] PosCheckoutRequestDto request, CancellationToken ct) =>
            MapError(await _posService.CheckoutAsync(GetUserId(), request, ct));

        [HttpGet("orders")]
        public async Task<IActionResult> GetOrders(
            [FromQuery] string? search,
            [FromQuery] int page = 1,
            [FromQuery] int pageSize = 20,
            CancellationToken ct = default) =>
            MapError(await _posService.GetOrdersAsync(GetUserId(), search, page, pageSize, ct));

        [HttpGet("orders/{id}")]
        public async Task<IActionResult> GetOrderById([FromRoute] string id, CancellationToken ct) =>
            MapError(await _posService.GetOrderByIdAsync(GetUserId(), id, ct));

        [HttpPost("orders/{id:long}/payments")]
        public async Task<IActionResult> AddPayment([FromRoute] long id, [FromBody] PosAddPaymentRequestDto request, CancellationToken ct) =>
            MapError(await _posService.AddPaymentAsync(GetUserId(), id, request, ct));

        [HttpPost("payments/{id:long}/verify")]
        public async Task<IActionResult> VerifyPayment([FromRoute] long id, CancellationToken ct) =>
            MapError(await _posService.VerifyPaymentAsync(GetUserId(), id, ct));

        [HttpPost("payments/{id:long}/reject")]
        public async Task<IActionResult> RejectPayment([FromRoute] long id, [FromBody] PosRejectPaymentRequestDto request, CancellationToken ct) =>
            MapError(await _posService.RejectPaymentAsync(GetUserId(), id, request.Reason, ct));

        [HttpGet("returns")]
        public async Task<IActionResult> GetReturns(CancellationToken ct) =>
            MapError(await _posService.GetReturnsAsync(GetUserId(), ct));

        [HttpPost("returns")]
        public async Task<IActionResult> CreateReturn([FromBody] PosCreateReturnRequestDto request, CancellationToken ct) =>
            MapError(await _posService.CreateReturnAsync(GetUserId(), request, ct));

        [HttpGet("pending-pricing")]
        public async Task<IActionResult> GetPendingPricing(CancellationToken ct) =>
            MapError(await _posService.GetPendingPricingAsync(GetUserId(), ct));

        [HttpGet("pending-pricing/summary")]
        public async Task<IActionResult> GetPendingPricingSummary(CancellationToken ct) =>
            MapError(await _posService.GetPendingPricingSummaryAsync(GetUserId(), ct));

        [HttpPost("pending-pricing/{id:long}/activate")]
        public async Task<IActionResult> ActivatePendingPricing([FromRoute] long id, [FromBody] PosActivatePendingPricingRequestDto request, CancellationToken ct) =>
            MapError(await _posService.ActivatePendingPricingAsync(GetUserId(), id, request, ct));

        [HttpGet("retail-products")]
        public async Task<IActionResult> GetRetailProducts([FromQuery] string? search, CancellationToken ct) =>
            MapError(await _posService.GetRetailProductsAsync(GetUserId(), search, ct));

        [HttpPost("retail-products")]
        public async Task<IActionResult> CreateRetailProduct([FromBody] PosCreateRetailProductRequestDto request, CancellationToken ct) =>
            MapError(await _posService.CreateRetailProductAsync(GetUserId(), request, ct));

        [HttpGet("products/import/template")]
        public IActionResult DownloadImportTemplate()
        {
            const string header = "ProductName,Category,Brand,SKU,Barcode,PurchasePrice,MRP,SellingPrice,OpeningStock,Unit,GSTPercentage,MinimumStock,SupplierName,BatchNumber,ExpiryDate\n";
            return File(System.Text.Encoding.UTF8.GetBytes(header), "text/csv", "ARPPB_POS_Product_Template.csv");
        }

        [HttpPost("products/import/confirm")]
        public async Task<IActionResult> ConfirmBulkImport([FromBody] List<PosCreateRetailProductRequestDto> rows, CancellationToken ct)
        {
            var userId = GetUserId();
            if (userId <= 0) return Unauthorized(ApiResponse<object>.Fail("Authentication required."));
            if (rows == null || rows.Count == 0) return BadRequest(ApiResponse<object>.Fail("No rows provided."));

            int imported = 0, skipped = 0;
            var errors = new List<string>();
            for (int i = 0; i < rows.Count; i++)
            {
                var row = rows[i];
                row.ActivateImmediately = row.SellingPrice > 0;
                var res = await _posService.CreateRetailProductAsync(userId, row, ct);
                if (res.Success) imported++;
                else { skipped++; errors.Add($"Row {i + 2}: {res.Message}"); }
            }
            return Ok(ApiResponse<object>.Ok(new { imported, skipped, errors }, $"Imported {imported} product(s)."));
        }
    }
}
