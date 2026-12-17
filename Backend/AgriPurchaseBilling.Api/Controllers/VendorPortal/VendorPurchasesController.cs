using System.Threading;
using System.Threading.Tasks;
using AgriPurchaseBilling.Application.DTOs.VendorPortal;
using AgriPurchaseBilling.Application.Interfaces.VendorPortal;
using Microsoft.AspNetCore.Hosting;
using Microsoft.AspNetCore.Mvc;

namespace AgriPurchaseBilling.Api.Controllers.VendorPortal
{
    /// <summary>Vendor Purchases &amp; Raw Material Procurement Management API.</summary>
    [Route("api/v1/vendor/purchases")]
    [Route("api/v1/vendor/procurement")]
    public sealed class VendorPurchasesController : VendorPortalControllerBase
    {
        private const int AllPurchasesPageSize = 200;

        private readonly IVendorPurchasesRepository _purchases;
        private readonly IVendorConfirmationsRepository _confirmations;
        private readonly IVendorOtpGenerator _otp;
        private readonly IWebHostEnvironment _environment;

        public VendorPurchasesController(
            IVendorResolver resolver,
            IVendorPurchasesRepository purchases,
            IVendorConfirmationsRepository confirmations,
            IVendorOtpGenerator otp,
            IWebHostEnvironment environment) : base(resolver)
        {
            _purchases = purchases;
            _confirmations = confirmations;
            _otp = otp;
            _environment = environment;
        }

        /// <summary>Procurement summary KPI statistics (Farmer &amp; Middleman totals, spend, qty).</summary>
        [HttpGet("summary")]
        public async Task<IActionResult> GetSummary(CancellationToken ct) =>
            Success(await _purchases.GetSummaryAsync(await VendorIdAsync(ct), ct));

        /// <summary>Unified paginated list of purchases from Farmers and Middlemen.</summary>
        [HttpGet]
        public async Task<IActionResult> GetPurchases([FromQuery] PurchasesQuery query, CancellationToken ct)
        {
            if (!Request.Query.ContainsKey("pageSize"))
            {
                query.PageSize = AllPurchasesPageSize;
            }
            return Success(await _purchases.GetPurchasesAsync(await VendorIdAsync(ct), query, ct));
        }

        /// <summary>Get a single purchase invoice/order by ID or purchase code (e.g. PUR-F-XXXX).</summary>
        [HttpGet("{id}")]
        public async Task<IActionResult> GetPurchaseById(
            string id,
            [FromQuery] string supplierCategory = "Farmer",
            CancellationToken ct = default)
        {
            var purchase = await _purchases.GetPurchaseByIdAsync(await VendorIdAsync(ct), id, supplierCategory, ct);
            return purchase == null ? NotFoundResponse("Purchase record not found.") : Success(purchase);
        }

        /// <summary>Create a new purchase order from a Farmer or Middleman and generate a real OTP confirmation.</summary>
        [HttpPost]
        public async Task<IActionResult> CreatePurchase([FromBody] CreateVendorPurchaseRequest request, CancellationToken ct)
        {
            var vendorId = await VendorIdAsync(ct);
            var created = await _purchases.CreatePurchaseAsync(vendorId, request, ct);

            string? devOtp = null;
            if (!string.Equals(request.PaymentStatus, "Draft", StringComparison.OrdinalIgnoreCase))
            {
                var (otp, hash) = _otp.Generate();
                var conf = await _confirmations.CreateAsync(
                    vendorId,
                    new CreateOtpConfirmationRequest
                    {
                        TransactionCode = created.PurchaseCode,
                        PartyCategory = created.SupplierCategory,
                        PartyName = created.SupplierName,
                        PartyCode = created.SupplierCode,
                        Mobile = created.MobileNumber,
                        TransactionType = "Procurement Inward",
                        Product = created.CropName,
                        Quantity = created.Quantity,
                        Unit = created.Unit,
                        Amount = created.TotalAmount
                    },
                    hash,
                    _otp.ExpiryMinutes,
                    ct);
                created.OtpConfirmationId = conf.Id;
                created.OtpConfirmationCode = conf.ConfirmationCode;
                created.OtpStatus = conf.OtpStatus;
                devOtp = _environment.IsDevelopment() ? otp : null;
            }

            return Success(created, "Purchase created successfully.", devOtp);
        }

        /// <summary>Update payment status or due amount of a purchase order.</summary>
        [HttpPatch("{id}/status")]
        public async Task<IActionResult> UpdatePurchaseStatus(
            string id,
            [FromQuery] string? supplierCategory,
            [FromBody] UpdateVendorPurchaseStatusRequest request,
            CancellationToken ct)
        {
            var category = string.IsNullOrWhiteSpace(supplierCategory)
                ? (id.Contains("-M-", StringComparison.OrdinalIgnoreCase) ? "Middleman" : "Farmer")
                : supplierCategory;
            var updated = await _purchases.UpdatePurchaseStatusAsync(await VendorIdAsync(ct), id, category, request, ct);
            return Success(updated, "Purchase status updated successfully.");
        }

        /// <summary>Export purchases to CSV.</summary>
        [HttpGet("export")]
        public async Task<IActionResult> ExportPurchases([FromQuery] PurchasesQuery query, CancellationToken ct)
        {
            var bytes = await _purchases.ExportPurchasesCsvAsync(await VendorIdAsync(ct), query, ct);
            return File(bytes, "text/csv", $"vendor_purchases_{System.DateTime.UtcNow:yyyyMMdd_HHmmss}.csv");
        }

        /// <summary>Get transport details and live vehicle tracking for a Middleman or Farmer purchase.</summary>
        [HttpGet("{id}/transport-tracking")]
        public async Task<IActionResult> GetTransportTracking(
            string id,
            [FromQuery] string? supplierCategory = null,
            CancellationToken ct = default)
        {
            var vendorId = await VendorIdAsync(ct);
            var (purchase, isFarmerPurchase) = await ResolvePurchaseAsync(vendorId, id, supplierCategory, ct);
            if (purchase == null)
            {
                return NotFoundResponse("Purchase record not found.");
            }

            var tracking = isFarmerPurchase
                ? await _purchases.GetFarmerPurchaseTransportTrackingAsync(purchase.Id, purchase.PurchaseCode, ct)
                : await _purchases.GetMiddlemanPurchaseTransportTrackingAsync(vendorId, purchase.Id, ct);

            if (tracking == null)
            {
                return Success<object?>(null, "No transport details available yet.");
            }

            return isFarmerPurchase
                ? Success(tracking)
                : Success(tracking, "Transport and tracking details retrieved.");
        }

        /// <summary>Confirm goods received by Vendor for a dispatched Middleman or Farmer purchase.</summary>
        [HttpPost("{id}/confirm-receipt")]
        public async Task<IActionResult> ConfirmGoodsReceipt(
            string id,
            [FromBody] ConfirmGoodsReceiptRequest? request,
            [FromQuery] string? supplierCategory = null,
            CancellationToken ct = default)
        {
            var vendorId = await VendorIdAsync(ct);
            var (purchase, isFarmerPurchase) = await ResolvePurchaseAsync(vendorId, id, supplierCategory, ct);
            if (purchase == null)
            {
                return NotFoundResponse("Purchase record not found.");
            }

            var result = isFarmerPurchase
                ? await _purchases.ConfirmFarmerGoodsReceiptAsync(purchase.Id, purchase.PurchaseCode, request?.Remarks, ct)
                : await _purchases.ConfirmMiddlemanGoodsReceiptAsync(vendorId, purchase.Id, request?.Remarks, ct);

            if (result == null)
            {
                return BadRequest(new { success = false, message = "Goods can only be confirmed after dispatch." });
            }

            return Success(result, "Goods receipt confirmed successfully.");
        }

        private async Task<(VendorPurchaseItemDto? Purchase, bool IsFarmer)> ResolvePurchaseAsync(
            long vendorId, string id, string? supplierCategory, CancellationToken ct)
        {
            if (string.Equals(supplierCategory, "Farmer", System.StringComparison.OrdinalIgnoreCase)
                || id.StartsWith("PUR-F-", System.StringComparison.OrdinalIgnoreCase))
            {
                var fp = await _purchases.GetPurchaseByIdAsync(vendorId, id, "Farmer", ct);
                if (fp != null) return (fp, true);
            }

            if (string.Equals(supplierCategory, "Middleman", System.StringComparison.OrdinalIgnoreCase)
                || id.StartsWith("PUR-M-", System.StringComparison.OrdinalIgnoreCase))
            {
                var mp = await _purchases.GetPurchaseByIdAsync(vendorId, id, "Middleman", ct);
                if (mp != null) return (mp, false);
            }

            var middleman = await _purchases.GetPurchaseByIdAsync(vendorId, id, "Middleman", ct);
            if (middleman != null) return (middleman, false);

            var farmer = await _purchases.GetPurchaseByIdAsync(vendorId, id, "Farmer", ct);
            return (farmer, farmer != null);
        }
    }
}
