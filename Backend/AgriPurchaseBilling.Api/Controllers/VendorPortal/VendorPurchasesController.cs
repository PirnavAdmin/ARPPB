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
        public async Task<IActionResult> GetTransportTracking(string id, CancellationToken ct)
        {
            var vendorId = await VendorIdAsync(ct);
            var purchase = await _purchases.GetPurchaseByIdAsync(vendorId, id, "Middleman", ct);
            var isFarmerPurchase = false;
            if (purchase == null)
            {
                purchase = await _purchases.GetPurchaseByIdAsync(vendorId, id, "Farmer", ct);
                isFarmerPurchase = purchase != null;
            }
            if (purchase == null)
            {
                return NotFoundResponse("Purchase record not found.");
            }

            var connStr = HttpContext.RequestServices.GetService<Microsoft.Extensions.Configuration.IConfiguration>()?.GetSection("ConnectionStrings")["DefaultConnection"];
            if (string.IsNullOrWhiteSpace(connStr))
            {
                return StatusCode(500, new { success = false, message = "Database connection string is not configured." });
            }

            await using var conn = new MySqlConnector.MySqlConnection(connStr);
            await conn.OpenAsync(ct);

            object? transport = null;
            string? sessionId = null;

            if (isFarmerPurchase)
            {
                await using var fCmd = new MySqlConnector.MySqlCommand(@"
                    SELECT d.id, d.order_id, d.order_code, d.transporter_name, d.vehicle_number,
                           d.driver_name, d.driver_contact, d.lr_number, d.dispatch_date,
                           d.expected_delivery_date, d.transport_charges, d.notes,
                           d.shipment_status, d.dispatched_at, d.delivered_at,
                           d.tracking_status, d.tracking_session_id, d.tracking_started_at,
                           d.tracking_paused_at, d.tracking_stopped_at,
                           d.last_latitude, d.last_longitude, d.last_location_at
                    FROM farmer_middleman_order_dispatches d
                    WHERE (d.order_code IS NOT NULL AND d.order_code = @p_code)
                       OR d.order_id = @p_pid
                    ORDER BY d.id DESC
                    LIMIT 1;", conn);
                fCmd.Parameters.AddWithValue("@p_code", purchase.PurchaseCode ?? string.Empty);
                fCmd.Parameters.AddWithValue("@p_pid", purchase.Id);
                await using var fr = await fCmd.ExecuteReaderAsync(ct);
                if (await fr.ReadAsync(ct))
                {
                    sessionId = fr.IsDBNull(fr.GetOrdinal("tracking_session_id")) ? null : fr.GetString("tracking_session_id");
                    var fmOrderId = fr.GetInt64("order_id");
                    transport = new
                    {
                        id = fr.GetInt64("id"),
                        purchaseId = purchase.Id,
                        purchaseCode = fr.IsDBNull(fr.GetOrdinal("order_code")) ? purchase.PurchaseCode : fr.GetString("order_code"),
                        transporterName = fr.GetString("transporter_name"),
                        vehicleNumber = fr.GetString("vehicle_number"),
                        driverName = fr.GetString("driver_name"),
                        driverContact = fr.GetString("driver_contact"),
                        lrNumber = fr.GetString("lr_number"),
                        dispatchDate = fr.GetDateTime("dispatch_date").ToString("yyyy-MM-dd"),
                        expectedDeliveryDate = fr.GetDateTime("expected_delivery_date").ToString("yyyy-MM-dd"),
                        transportCharges = fr.GetDecimal("transport_charges"),
                        notes = fr.IsDBNull(fr.GetOrdinal("notes")) ? null : fr.GetString("notes"),
                        shipmentStatus = fr.GetString("shipment_status"),
                        dispatchedAt = fr.IsDBNull(fr.GetOrdinal("dispatched_at")) ? (System.DateTime?)null : fr.GetDateTime("dispatched_at"),
                        deliveredAt = fr.IsDBNull(fr.GetOrdinal("delivered_at")) ? (System.DateTime?)null : fr.GetDateTime("delivered_at"),
                        trackingStatus = fr.GetString("tracking_status"),
                        trackingSessionId = sessionId,
                        trackingStartedAt = fr.IsDBNull(fr.GetOrdinal("tracking_started_at")) ? (System.DateTime?)null : fr.GetDateTime("tracking_started_at"),
                        trackingPausedAt = fr.IsDBNull(fr.GetOrdinal("tracking_paused_at")) ? (System.DateTime?)null : fr.GetDateTime("tracking_paused_at"),
                        trackingStoppedAt = fr.IsDBNull(fr.GetOrdinal("tracking_stopped_at")) ? (System.DateTime?)null : fr.GetDateTime("tracking_stopped_at"),
                        lastLatitude = fr.IsDBNull(fr.GetOrdinal("last_latitude")) ? (decimal?)null : fr.GetDecimal("last_latitude"),
                        lastLongitude = fr.IsDBNull(fr.GetOrdinal("last_longitude")) ? (decimal?)null : fr.GetDecimal("last_longitude"),
                        lastLocationAt = fr.IsDBNull(fr.GetOrdinal("last_location_at")) ? (System.DateTime?)null : fr.GetDateTime("last_location_at"),
                        receivingRemarks = (string?)null,
                    };
                    await fr.CloseAsync();

                    var fPoints = new System.Collections.Generic.List<object>();
                    if (!string.IsNullOrWhiteSpace(sessionId))
                    {
                        await using var fPtsCmd = new MySqlConnector.MySqlCommand(
                            "SELECT latitude, longitude, recorded_at FROM farmer_middleman_order_tracking_points WHERE order_id = @p_oid AND tracking_session_id = @p_sid ORDER BY recorded_at ASC LIMIT 200;",
                            conn);
                        fPtsCmd.Parameters.AddWithValue("@p_oid", fmOrderId);
                        fPtsCmd.Parameters.AddWithValue("@p_sid", sessionId);
                        await using var fpr = await fPtsCmd.ExecuteReaderAsync(ct);
                        while (await fpr.ReadAsync(ct))
                        {
                            fPoints.Add(new
                            {
                                latitude = fpr.GetDecimal("latitude"),
                                longitude = fpr.GetDecimal("longitude"),
                                recordedAt = fpr.GetDateTime("recorded_at"),
                            });
                        }
                    }

                    return Success(new { transport, points = fPoints });
                }

                return Success<object?>(null, "No transport details available yet.");
            }
            await using (var cmd = new MySqlConnector.MySqlCommand("CALL sp_mv_order_tracking_get_for_vendor(@p_vid, @p_pid);", conn))
            {
                cmd.Parameters.AddWithValue("@p_vid", vendorId);
                cmd.Parameters.AddWithValue("@p_pid", purchase.Id);
                await using var r = await cmd.ExecuteReaderAsync(ct);
                if (await r.ReadAsync(ct))
                {
                    sessionId = r.IsDBNull(r.GetOrdinal("tracking_session_id")) ? null : r.GetString("tracking_session_id");
                    transport = new
                    {
                        id = r.GetInt64("id"),
                        purchaseId = r.GetInt64("purchase_id"),
                        purchaseCode = r.IsDBNull(r.GetOrdinal("purchase_code")) ? null : r.GetString("purchase_code"),
                        transporterName = r.GetString("transporter_name"),
                        vehicleNumber = r.GetString("vehicle_number"),
                        driverName = r.GetString("driver_name"),
                        driverContact = r.GetString("driver_contact"),
                        lrNumber = r.GetString("lr_number"),
                        dispatchDate = r.GetDateTime("dispatch_date").ToString("yyyy-MM-dd"),
                        expectedDeliveryDate = r.GetDateTime("expected_delivery_date").ToString("yyyy-MM-dd"),
                        transportCharges = r.GetDecimal("transport_charges"),
                        notes = r.IsDBNull(r.GetOrdinal("notes")) ? null : r.GetString("notes"),
                        shipmentStatus = r.GetString("shipment_status"),
                        dispatchedAt = r.IsDBNull(r.GetOrdinal("dispatched_at")) ? (System.DateTime?)null : r.GetDateTime("dispatched_at"),
                        deliveredAt = r.IsDBNull(r.GetOrdinal("delivered_at")) ? (System.DateTime?)null : r.GetDateTime("delivered_at"),
                        trackingStatus = r.GetString("tracking_status"),
                        trackingSessionId = sessionId,
                        trackingStartedAt = r.IsDBNull(r.GetOrdinal("tracking_started_at")) ? (System.DateTime?)null : r.GetDateTime("tracking_started_at"),
                        trackingPausedAt = r.IsDBNull(r.GetOrdinal("tracking_paused_at")) ? (System.DateTime?)null : r.GetDateTime("tracking_paused_at"),
                        trackingStoppedAt = r.IsDBNull(r.GetOrdinal("tracking_stopped_at")) ? (System.DateTime?)null : r.GetDateTime("tracking_stopped_at"),
                        lastLatitude = r.IsDBNull(r.GetOrdinal("last_latitude")) ? (decimal?)null : r.GetDecimal("last_latitude"),
                        lastLongitude = r.IsDBNull(r.GetOrdinal("last_longitude")) ? (decimal?)null : r.GetDecimal("last_longitude"),
                        lastLocationAt = r.IsDBNull(r.GetOrdinal("last_location_at")) ? (System.DateTime?)null : r.GetDateTime("last_location_at"),
                        receivingRemarks = r.IsDBNull(r.GetOrdinal("receiving_remarks")) ? null : r.GetString("receiving_remarks"),
                    };
                }
            }

            if (transport == null)
            {
                return Success<object?>(null, "No transport details available yet.");
            }

            var points = new System.Collections.Generic.List<object>();
            if (!string.IsNullOrWhiteSpace(sessionId))
            {
                await using var ptsCmd = new MySqlConnector.MySqlCommand(
                    "SELECT latitude, longitude, recorded_at FROM middleman_vendor_order_tracking_points WHERE purchase_id = @p_pid AND tracking_session_id = @p_sid ORDER BY recorded_at ASC LIMIT 200;",
                    conn);
                ptsCmd.Parameters.AddWithValue("@p_pid", purchase.Id);
                ptsCmd.Parameters.AddWithValue("@p_sid", sessionId);
                await using var pr = await ptsCmd.ExecuteReaderAsync(ct);
                while (await pr.ReadAsync(ct))
                {
                    points.Add(new
                    {
                        latitude = pr.GetDecimal("latitude"),
                        longitude = pr.GetDecimal("longitude"),
                        recordedAt = pr.GetDateTime("recorded_at"),
                    });
                }
            }

            return Success(new { transport, points }, "Transport and tracking details retrieved.");
        }

        /// <summary>Confirm goods received by Vendor for a dispatched Middleman purchase.</summary>
        [HttpPost("{id}/confirm-receipt")]
        public async Task<IActionResult> ConfirmGoodsReceipt(
            string id,
            [FromBody] ConfirmGoodsReceiptRequest? request,
            CancellationToken ct)
        {
            var vendorId = await VendorIdAsync(ct);
            var purchase = await _purchases.GetPurchaseByIdAsync(vendorId, id, "Middleman", ct);
            if (purchase == null)
            {
                return NotFoundResponse("Middleman purchase record not found.");
            }

            var connStr = HttpContext.RequestServices.GetService<Microsoft.Extensions.Configuration.IConfiguration>()?.GetSection("ConnectionStrings")["DefaultConnection"];
            await using var conn = new MySqlConnector.MySqlConnection(connStr);
            await conn.OpenAsync(ct);
            await using var cmd = new MySqlConnector.MySqlCommand("CALL sp_mv_order_vendor_confirm_receipt(@p_vid, @p_pid, @p_remarks);", conn);
            cmd.Parameters.AddWithValue("@p_vid", vendorId);
            cmd.Parameters.AddWithValue("@p_pid", purchase.Id);
            cmd.Parameters.AddWithValue("@p_remarks", (object?)request?.Remarks ?? System.DBNull.Value);
            await using var r = await cmd.ExecuteReaderAsync(ct);
            if (!await r.ReadAsync(ct))
            {
                return BadRequest(new { success = false, message = "Goods can only be confirmed after dispatch." });
            }

            return Success(new
            {
                purchaseId = r.GetInt64("purchase_id"),
                shipmentStatus = r.GetString("shipment_status"),
                trackingStatus = r.GetString("tracking_status"),
                deliveredAt = r.IsDBNull(r.GetOrdinal("delivered_at")) ? (System.DateTime?)null : r.GetDateTime("delivered_at"),
                receivingRemarks = r.IsDBNull(r.GetOrdinal("receiving_remarks")) ? null : r.GetString("receiving_remarks"),
            }, "Goods receipt confirmed successfully.");
        }

        public sealed class ConfirmGoodsReceiptRequest
        {
            public string? Remarks { get; set; }
        }
    }
}
