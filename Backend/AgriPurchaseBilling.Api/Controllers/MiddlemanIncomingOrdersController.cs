using System;
using System.Security.Claims;
using System.Threading;
using System.Threading.Tasks;
using AgriPurchaseBilling.Application.DTOs;
using AgriPurchaseBilling.Application.Interfaces;
using AgriPurchaseBilling.Domain.Enums;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Http;
using Microsoft.AspNetCore.Mvc;

namespace AgriPurchaseBilling.Api.Controllers
{
    /// <summary>
    /// Unified incoming Vendor-originated and Customer-originated order endpoints integrated into
    /// Middleman Portal Sales History (Sales to Vendors &amp; Sales to Customers).
    /// Source isolation is strictly enforced via the validated {source} parameter ('vendor' or 'customer')
    /// and authenticated Middleman JWT identity.
    /// </summary>
    [ApiController]
    [Authorize(Roles = "Middleman")]
    [Route("api/v1/middleman/transaction-history/incoming")]
    [Route("api/v1/middleman/sales-history/incoming")]
    [Tags("Middleman - Sales History Incoming Orders")]
    [Produces("application/json")]
    public sealed class MiddlemanIncomingOrdersController : ControllerBase
    {
        private readonly IMiddlemanIncomingOrderService _service;

        public MiddlemanIncomingOrdersController(IMiddlemanIncomingOrderService service)
        {
            _service = service;
        }

        /// <summary>
        /// Retrieves paginated incoming orders (and status counts) for the given source ('vendor' or 'customer').
        /// Supports status (Pending, Accepted, Rejected, History, All), startDate, endDate, search, page, and pageSize.
        /// Use status=History to fetch Accepted and Rejected decision history.
        /// </summary>
        [HttpGet("{source}")]
        [EndpointSummary("List incoming orders or decision history by source (vendor | customer)")]
        [ProducesResponseType(typeof(ApiResponse<object>), StatusCodes.Status200OK)]
        [ProducesResponseType(typeof(ApiResponse<object>), StatusCodes.Status400BadRequest)]
        [ProducesResponseType(StatusCodes.Status401Unauthorized)]
        [ProducesResponseType(StatusCodes.Status403Forbidden)]
        public async Task<IActionResult> GetIncomingOrders(
            [FromRoute] string source,
            [FromQuery] MiddlemanIncomingOrderQueryDto query,
            CancellationToken cancellationToken)
        {
            if (!TryGetAuthenticatedMiddlemanUserId(out long middlemanUserId))
            {
                return Unauthorized(ApiResponse<object>.Fail("Invalid or missing middleman authentication claim."));
            }

            if (!TryParseSource(source, out var parsedSource))
            {
                return BadRequest(ApiResponse<object>.Fail("Invalid order source. Allowed values are: vendor, customer."));
            }

            if (parsedSource == IncomingOrderSource.Vendor)
            {
                var result = await _service.GetVendorOrdersAsync(middlemanUserId, query, historyOnly: false, cancellationToken);
                return ToActionResult(result);
            }
            else
            {
                var result = await _service.GetCustomerOrdersAsync(middlemanUserId, query, historyOnly: false, cancellationToken);
                return ToActionResult(result);
            }
        }

        /// <summary>
        /// Retrieves complete authorized details for a single incoming order by source ('vendor' or 'customer')
        /// and order identifier (numeric ID or order code).
        /// </summary>
        [HttpGet("{source}/{orderId}")]
        [EndpointSummary("Get incoming order details by source and order ID")]
        [ProducesResponseType(typeof(ApiResponse<object>), StatusCodes.Status200OK)]
        [ProducesResponseType(typeof(ApiResponse<object>), StatusCodes.Status400BadRequest)]
        [ProducesResponseType(typeof(ApiResponse<object>), StatusCodes.Status404NotFound)]
        [ProducesResponseType(StatusCodes.Status401Unauthorized)]
        [ProducesResponseType(StatusCodes.Status403Forbidden)]
        public async Task<IActionResult> GetIncomingOrderById(
            [FromRoute] string source,
            [FromRoute] string orderId,
            CancellationToken cancellationToken)
        {
            if (!TryGetAuthenticatedMiddlemanUserId(out long middlemanUserId))
            {
                return Unauthorized(ApiResponse<object>.Fail("Invalid or missing middleman authentication claim."));
            }

            if (!TryParseSource(source, out var parsedSource))
            {
                return BadRequest(ApiResponse<object>.Fail("Invalid order source. Allowed values are: vendor, customer."));
            }

            if (parsedSource == IncomingOrderSource.Vendor)
            {
                var result = await _service.GetVendorOrderByIdAsync(middlemanUserId, orderId, cancellationToken);
                return ToActionResult(result);
            }
            else
            {
                var result = await _service.GetCustomerOrderByIdAsync(middlemanUserId, orderId, cancellationToken);
                return ToActionResult(result);
            }
        }

        /// <summary>
        /// Atomically accepts a Pending incoming order belonging to the authenticated Middleman for the given source.
        /// </summary>
        [HttpPost("{source}/{orderId}/accept")]
        [EndpointSummary("Accept a Pending incoming order (vendor | customer)")]
        [ProducesResponseType(typeof(ApiResponse<object>), StatusCodes.Status200OK)]
        [ProducesResponseType(typeof(ApiResponse<object>), StatusCodes.Status400BadRequest)]
        [ProducesResponseType(typeof(ApiResponse<object>), StatusCodes.Status404NotFound)]
        [ProducesResponseType(typeof(ApiResponse<object>), StatusCodes.Status409Conflict)]
        [ProducesResponseType(StatusCodes.Status401Unauthorized)]
        [ProducesResponseType(StatusCodes.Status403Forbidden)]
        public async Task<IActionResult> AcceptIncomingOrder(
            [FromRoute] string source,
            [FromRoute] string orderId,
            CancellationToken cancellationToken)
        {
            if (!TryGetAuthenticatedMiddlemanUserId(out long middlemanUserId))
            {
                return Unauthorized(ApiResponse<object>.Fail("Invalid or missing middleman authentication claim."));
            }

            if (!TryParseSource(source, out var parsedSource))
            {
                return BadRequest(ApiResponse<object>.Fail("Invalid order source. Allowed values are: vendor, customer."));
            }

            if (parsedSource == IncomingOrderSource.Vendor)
            {
                var result = await _service.AcceptVendorOrderAsync(middlemanUserId, orderId, cancellationToken);
                return ToActionResult(result);
            }
            else
            {
                var result = await _service.AcceptCustomerOrderAsync(middlemanUserId, orderId, cancellationToken);
                if (result.StatusCode >= 200 && result.StatusCode < 300)
                {
                    await TryNotifyCustomerMiddlemanOrderAsync(orderId, "Confirmed", cancellationToken);
                }
                return ToActionResult(result);
            }
        }

        /// <summary>
        /// Atomically rejects a Pending incoming order belonging to the authenticated Middleman with a mandatory rejection reason.
        /// </summary>
        [HttpPost("{source}/{orderId}/reject")]
        [EndpointSummary("Reject a Pending incoming order with reason (vendor | customer)")]
        [ProducesResponseType(typeof(ApiResponse<object>), StatusCodes.Status200OK)]
        [ProducesResponseType(typeof(ApiResponse<object>), StatusCodes.Status400BadRequest)]
        [ProducesResponseType(typeof(ApiResponse<object>), StatusCodes.Status404NotFound)]
        [ProducesResponseType(typeof(ApiResponse<object>), StatusCodes.Status409Conflict)]
        [ProducesResponseType(StatusCodes.Status401Unauthorized)]
        [ProducesResponseType(StatusCodes.Status403Forbidden)]
        public async Task<IActionResult> RejectIncomingOrder(
            [FromRoute] string source,
            [FromRoute] string orderId,
            [FromBody] RejectIncomingOrderRequestDto? request,
            CancellationToken cancellationToken)
        {
            if (!TryGetAuthenticatedMiddlemanUserId(out long middlemanUserId))
            {
                return Unauthorized(ApiResponse<object>.Fail("Invalid or missing middleman authentication claim."));
            }

            if (!TryParseSource(source, out var parsedSource))
            {
                return BadRequest(ApiResponse<object>.Fail("Invalid order source. Allowed values are: vendor, customer."));
            }

            if (parsedSource == IncomingOrderSource.Vendor)
            {
                var result = await _service.RejectVendorOrderAsync(middlemanUserId, orderId, request, cancellationToken);
                return ToActionResult(result);
            }
            else
            {
                var result = await _service.RejectCustomerOrderAsync(middlemanUserId, orderId, request, cancellationToken);
                if (result.StatusCode >= 200 && result.StatusCode < 300)
                {
                    await TryNotifyCustomerMiddlemanOrderAsync(orderId, "Rejected", cancellationToken);
                }
                return ToActionResult(result);
            }
        }

        private static bool TryParseSource(string? source, out IncomingOrderSource parsedSource)
        {
            parsedSource = default;
            if (string.IsNullOrWhiteSpace(source)) return false;

            var trimmed = source.Trim();
            if (string.Equals(trimmed, "vendor", StringComparison.OrdinalIgnoreCase))
            {
                parsedSource = IncomingOrderSource.Vendor;
                return true;
            }
            if (string.Equals(trimmed, "customer", StringComparison.OrdinalIgnoreCase))
            {
                parsedSource = IncomingOrderSource.Customer;
                return true;
            }
            return false;
        }

        private bool TryGetAuthenticatedMiddlemanUserId(out long middlemanUserId)
        {
            string? claimValue = User.FindFirstValue(ClaimTypes.NameIdentifier);
            return long.TryParse(claimValue, out middlemanUserId) && middlemanUserId > 0;
        }

        private IActionResult ToActionResult<T>(IncomingOrderOperationResult<T> result) =>
            StatusCode(result.StatusCode, result.Response);
        private async Task TryNotifyCustomerMiddlemanOrderAsync(string orderId, string status, CancellationToken ct)
        {
            if (string.IsNullOrWhiteSpace(orderId)) return;
            try
            {
                var db = HttpContext.RequestServices.GetService<AgriPurchaseBilling.Infrastructure.Data.AppDbContext>();
                var notifRepo = HttpContext.RequestServices.GetService<AgriPurchaseBilling.Application.Interfaces.ICustomerNotificationRepository>();
                if (db == null || notifRepo == null) return;

                var sale = await Microsoft.EntityFrameworkCore.EntityFrameworkQueryableExtensions.FirstOrDefaultAsync(
                    Microsoft.EntityFrameworkCore.EntityFrameworkQueryableExtensions.AsNoTracking(db.MiddlemanSales),
                    s => s.SaleCode == orderId || s.Id.ToString() == orderId,
                    ct);
                if (sale == null ||
                    !string.Equals(sale.BuyerType, "Customer", StringComparison.OrdinalIgnoreCase) ||
                    !long.TryParse(sale.BuyerId, out long customerUserId) ||
                    customerUserId <= 0)
                {
                    return;
                }

                await notifRepo.AddAsync(new AgriPurchaseBilling.Domain.Entities.CustomerNotification
                {
                    CustomerUserId = customerUserId,
                    Title = $"Order {sale.SaleCode} {status}",
                    Message = $"Your order {sale.SaleCode} status has been updated to {status}.",
                    Type = "Order Status",
                    Priority = "Medium",
                    OrderCode = sale.SaleCode,
                    TransactionCode = sale.SaleCode,
                    IsRead = false,
                    CreatedAt = DateTime.UtcNow
                }, ct);
            }
            catch
            {
                // Non-blocking notification
            }
        }
        private async Task<(long? PurchaseId, string? PurchaseCode, long? VendorId, string? OrderStatus)> ResolveAuthorizedVendorOrderAsync(
            long middlemanUserId,
            string orderId,
            CancellationToken ct)
        {
            var detail = await _service.GetVendorOrderByIdAsync(middlemanUserId, orderId, ct);
            if (detail.StatusCode != 200 || detail.Response?.Data == null)
            {
                return (null, null, null, null);
            }
            var d = detail.Response.Data;
            return (d.OrderId, d.OrderCode, d.VendorId, d.OrderStatus);
        }

        private string? GetDefaultConnectionString() =>
            HttpContext.RequestServices.GetService<Microsoft.Extensions.Configuration.IConfiguration>()?.GetSection("ConnectionStrings")["DefaultConnection"];

        [HttpGet("vendor/{orderId}/dispatch")]
        [EndpointSummary("Get transport and dispatch details for an incoming vendor order")]
        public async Task<IActionResult> GetVendorOrderDispatch([FromRoute] string orderId, CancellationToken ct)
        {
            if (!TryGetAuthenticatedMiddlemanUserId(out long middlemanUserId))
                return Unauthorized(ApiResponse<object>.Fail("Invalid or missing middleman authentication claim."));

            var (purchaseId, _, _, _) = await ResolveAuthorizedVendorOrderAsync(middlemanUserId, orderId, ct);
            if (!purchaseId.HasValue)
                return NotFound(ApiResponse<object>.Fail("Vendor order not found or unauthorized."));

            var connStr = GetDefaultConnectionString();
            if (string.IsNullOrWhiteSpace(connStr))
                return StatusCode(500, ApiResponse<object>.Fail("Database connection string is not configured."));

            await using var conn = new MySqlConnector.MySqlConnection(connStr);
            await conn.OpenAsync(ct);
            await using var cmd = new MySqlConnector.MySqlCommand("CALL sp_mv_order_dispatch_get(@p_mm, @p_pid);", conn);
            cmd.Parameters.AddWithValue("@p_mm", middlemanUserId);
            cmd.Parameters.AddWithValue("@p_pid", purchaseId.Value);
            await using var reader = await cmd.ExecuteReaderAsync(ct);
            if (!await reader.ReadAsync(ct))
                return Ok(ApiResponse<object?>.Ok(null, "No transport details added yet."));

            return Ok(ApiResponse<object>.Ok(ReadMvDispatchDto(reader), "Transport details retrieved."));
        }

        [HttpPut("vendor/{orderId}/dispatch")]
        [EndpointSummary("Save or update transport and dispatch details for an accepted vendor order")]
        public async Task<IActionResult> SaveVendorOrderDispatch(
            [FromRoute] string orderId,
            [FromBody] MvUpsertDispatchRequest request,
            CancellationToken ct)
        {
            if (!TryGetAuthenticatedMiddlemanUserId(out long middlemanUserId))
                return Unauthorized(ApiResponse<object>.Fail("Invalid or missing middleman authentication claim."));

            var (purchaseId, purchaseCode, vendorId, orderStatus) = await ResolveAuthorizedVendorOrderAsync(middlemanUserId, orderId, ct);
            if (!purchaseId.HasValue || !vendorId.HasValue)
                return NotFound(ApiResponse<object>.Fail("Vendor order not found or unauthorized."));

            if (!string.Equals(orderStatus, "Accepted", StringComparison.OrdinalIgnoreCase))
                return BadRequest(ApiResponse<object>.Fail("Order must be accepted before adding transport details."));

            if (string.IsNullOrWhiteSpace(request.TransporterName) ||
                string.IsNullOrWhiteSpace(request.VehicleNumber) ||
                string.IsNullOrWhiteSpace(request.DriverName) ||
                string.IsNullOrWhiteSpace(request.DriverContact) ||
                string.IsNullOrWhiteSpace(request.LrNumber))
            {
                return BadRequest(ApiResponse<object>.Fail("Transporter, vehicle number, driver name, driver contact, and LR number are required."));
            }

            if (request.DispatchDate == default || request.ExpectedDeliveryDate == default)
                return BadRequest(ApiResponse<object>.Fail("Dispatch Date and Expected Delivery Date are required."));

            if (request.ExpectedDeliveryDate.Date < request.DispatchDate.Date)
                return BadRequest(ApiResponse<object>.Fail("Expected Delivery Date cannot be earlier than Dispatch Date."));

            if (request.TransportCharges < 0)
                return BadRequest(ApiResponse<object>.Fail("Transport charges cannot be negative."));

            var connStr = GetDefaultConnectionString();
            await using var conn = new MySqlConnector.MySqlConnection(connStr);
            await conn.OpenAsync(ct);
            await using var cmd = new MySqlConnector.MySqlCommand(
                "CALL sp_mv_order_dispatch_upsert(@p_mm, @p_pid, @p_code, @p_vid, @p_transporter, @p_vehicle, @p_driver, @p_contact, @p_lr, @p_ddate, @p_edate, @p_charges, @p_notes);",
                conn);
            cmd.Parameters.AddWithValue("@p_mm", middlemanUserId);
            cmd.Parameters.AddWithValue("@p_pid", purchaseId.Value);
            cmd.Parameters.AddWithValue("@p_code", (object?)purchaseCode ?? DBNull.Value);
            cmd.Parameters.AddWithValue("@p_vid", vendorId.Value);
            cmd.Parameters.AddWithValue("@p_transporter", request.TransporterName.Trim());
            cmd.Parameters.AddWithValue("@p_vehicle", request.VehicleNumber.Trim().ToUpperInvariant());
            cmd.Parameters.AddWithValue("@p_driver", request.DriverName.Trim());
            cmd.Parameters.AddWithValue("@p_contact", request.DriverContact.Trim());
            cmd.Parameters.AddWithValue("@p_lr", request.LrNumber.Trim());
            cmd.Parameters.AddWithValue("@p_ddate", request.DispatchDate.Date);
            cmd.Parameters.AddWithValue("@p_edate", request.ExpectedDeliveryDate.Date);
            cmd.Parameters.AddWithValue("@p_charges", request.TransportCharges);
            cmd.Parameters.AddWithValue("@p_notes", (object?)request.Notes?.Trim() ?? DBNull.Value);

            await using var reader = await cmd.ExecuteReaderAsync(ct);
            if (!await reader.ReadAsync(ct))
                return StatusCode(500, ApiResponse<object>.Fail("Failed to save transport details."));

            return Ok(ApiResponse<object>.Ok(ReadMvDispatchDto(reader), "Transport details saved successfully."));
        }

        [HttpPost("vendor/{orderId}/dispatch/mark-dispatched")]
        [EndpointSummary("Mark vendor order as Dispatched")]
        public async Task<IActionResult> MarkVendorOrderDispatched([FromRoute] string orderId, CancellationToken ct) =>
            await ExecuteMvTransportSpAsync("sp_mv_order_dispatch_mark_dispatched", orderId, null, null, null, "Order marked as Dispatched.", ct);

        [HttpPost("vendor/{orderId}/tracking/start")]
        [EndpointSummary("Start live GPS tracking for a dispatched vendor order")]
        public async Task<IActionResult> StartVendorOrderTracking([FromRoute] string orderId, CancellationToken ct) =>
            await ExecuteMvTransportSpAsync("sp_mv_order_tracking_start", orderId, Guid.NewGuid().ToString("N"), null, null, "Live tracking started.", ct);

        [HttpPost("vendor/{orderId}/tracking/pause")]
        [EndpointSummary("Pause live GPS tracking")]
        public async Task<IActionResult> PauseVendorOrderTracking([FromRoute] string orderId, CancellationToken ct) =>
            await ExecuteMvTransportSpAsync("sp_mv_order_tracking_pause", orderId, null, null, null, "Live tracking paused.", ct);

        [HttpPost("vendor/{orderId}/tracking/resume")]
        [EndpointSummary("Resume live GPS tracking")]
        public async Task<IActionResult> ResumeVendorOrderTracking([FromRoute] string orderId, CancellationToken ct) =>
            await ExecuteMvTransportSpAsync("sp_mv_order_tracking_resume", orderId, null, null, null, "Live tracking resumed.", ct);

        [HttpPost("vendor/{orderId}/tracking/stop")]
        [EndpointSummary("Stop live GPS tracking")]
        public async Task<IActionResult> StopVendorOrderTracking([FromRoute] string orderId, CancellationToken ct) =>
            await ExecuteMvTransportSpAsync("sp_mv_order_tracking_stop", orderId, null, null, null, "Live tracking stopped.", ct);

        [HttpPost("vendor/{orderId}/tracking/location")]
        [EndpointSummary("Push live GPS coordinates for an active tracking session")]
        public async Task<IActionResult> PushVendorOrderTrackingLocation(
            [FromRoute] string orderId,
            [FromBody] MvPushLocationRequest request,
            CancellationToken ct)
        {
            if (request.Latitude < -90m || request.Latitude > 90m || request.Longitude < -180m || request.Longitude > 180m)
                return BadRequest(ApiResponse<object>.Fail("Invalid GPS coordinates."));

            return await ExecuteMvTransportSpAsync("sp_mv_order_tracking_push_location", orderId, request.SessionId, request.Latitude, request.Longitude, "Location updated.", ct);
        }

        private async Task<IActionResult> ExecuteMvTransportSpAsync(
            string spName,
            string orderId,
            string? sessionId,
            decimal? lat,
            decimal? lng,
            string successMessage,
            CancellationToken ct)
        {
            if (!TryGetAuthenticatedMiddlemanUserId(out long middlemanUserId))
                return Unauthorized(ApiResponse<object>.Fail("Invalid or missing middleman authentication claim."));

            var (purchaseId, _, _, orderStatus) = await ResolveAuthorizedVendorOrderAsync(middlemanUserId, orderId, ct);
            if (!purchaseId.HasValue)
                return NotFound(ApiResponse<object>.Fail("Vendor order not found or unauthorized."));

            if (!string.Equals(orderStatus, "Accepted", StringComparison.OrdinalIgnoreCase))
                return BadRequest(ApiResponse<object>.Fail("Order must be accepted first."));

            var connStr = GetDefaultConnectionString();
            await using var conn = new MySqlConnector.MySqlConnection(connStr);
            await conn.OpenAsync(ct);

            var sql = spName switch
            {
                "sp_mv_order_tracking_start" => "CALL sp_mv_order_tracking_start(@p_mm, @p_pid, @p_sid);",
                "sp_mv_order_tracking_push_location" => "CALL sp_mv_order_tracking_push_location(@p_mm, @p_pid, @p_sid, @p_lat, @p_lng);",
                _ => $"CALL {spName}(@p_mm, @p_pid);"
            };

            await using var cmd = new MySqlConnector.MySqlCommand(sql, conn);
            cmd.Parameters.AddWithValue("@p_mm", middlemanUserId);
            cmd.Parameters.AddWithValue("@p_pid", purchaseId.Value);
            if (spName is "sp_mv_order_tracking_start" or "sp_mv_order_tracking_push_location")
                cmd.Parameters.AddWithValue("@p_sid", (object?)sessionId ?? DBNull.Value);
            if (spName == "sp_mv_order_tracking_push_location")
            {
                cmd.Parameters.AddWithValue("@p_lat", lat ?? 0m);
                cmd.Parameters.AddWithValue("@p_lng", lng ?? 0m);
            }

            await using var reader = await cmd.ExecuteReaderAsync(ct);
            if (!await reader.ReadAsync(ct))
                return NotFound(ApiResponse<object>.Fail("Transport details must be saved before this action."));

            return Ok(ApiResponse<object>.Ok(ReadMvDispatchDto(reader), successMessage));
        }

        private static object ReadMvDispatchDto(MySqlConnector.MySqlDataReader r) => new
        {
            id = r.GetInt64("id"),
            purchaseId = r.GetInt64("purchase_id"),
            purchaseCode = r.IsDBNull(r.GetOrdinal("purchase_code")) ? null : r.GetString("purchase_code"),
            middlemanUserId = r.GetInt64("middleman_user_id"),
            vendorId = r.GetInt64("vendor_id"),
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
            detailsSavedAt = r.IsDBNull(r.GetOrdinal("details_saved_at")) ? (DateTime?)null : r.GetDateTime("details_saved_at"),
            dispatchedAt = r.IsDBNull(r.GetOrdinal("dispatched_at")) ? (DateTime?)null : r.GetDateTime("dispatched_at"),
            deliveredAt = r.IsDBNull(r.GetOrdinal("delivered_at")) ? (DateTime?)null : r.GetDateTime("delivered_at"),
            trackingStatus = r.GetString("tracking_status"),
            trackingSessionId = r.IsDBNull(r.GetOrdinal("tracking_session_id")) ? null : r.GetString("tracking_session_id"),
            trackingStartedAt = r.IsDBNull(r.GetOrdinal("tracking_started_at")) ? (DateTime?)null : r.GetDateTime("tracking_started_at"),
            trackingPausedAt = r.IsDBNull(r.GetOrdinal("tracking_paused_at")) ? (DateTime?)null : r.GetDateTime("tracking_paused_at"),
            trackingStoppedAt = r.IsDBNull(r.GetOrdinal("tracking_stopped_at")) ? (DateTime?)null : r.GetDateTime("tracking_stopped_at"),
            lastLatitude = r.IsDBNull(r.GetOrdinal("last_latitude")) ? (decimal?)null : r.GetDecimal("last_latitude"),
            lastLongitude = r.IsDBNull(r.GetOrdinal("last_longitude")) ? (decimal?)null : r.GetDecimal("last_longitude"),
            lastLocationAt = r.IsDBNull(r.GetOrdinal("last_location_at")) ? (DateTime?)null : r.GetDateTime("last_location_at"),
            receivingRemarks = r.IsDBNull(r.GetOrdinal("receiving_remarks")) ? null : r.GetString("receiving_remarks"),
        };

        private async Task<(long? SaleId, string? SaleCode, long? CustomerId, string? OrderStatus)> ResolveAuthorizedCustomerOrderAsync(
            long middlemanUserId,
            string orderId,
            CancellationToken ct)
        {
            var detail = await _service.GetCustomerOrderByIdAsync(middlemanUserId, orderId, ct);
            if (detail.StatusCode != 200 || detail.Response?.Data == null)
            {
                return (null, null, null, null);
            }
            var d = detail.Response.Data;
            return (d.OrderId, d.OrderCode, d.CustomerId, d.OrderStatus);
        }

        [HttpGet("customer/{orderId}/dispatch")]
        [EndpointSummary("Get transport and dispatch details for an incoming customer order")]
        public async Task<IActionResult> GetCustomerOrderDispatch([FromRoute] string orderId, CancellationToken ct)
        {
            if (!TryGetAuthenticatedMiddlemanUserId(out long middlemanUserId))
                return Unauthorized(ApiResponse<object>.Fail("Invalid or missing middleman authentication claim."));

            var (saleId, _, _, _) = await ResolveAuthorizedCustomerOrderAsync(middlemanUserId, orderId, ct);
            if (!saleId.HasValue)
                return NotFound(ApiResponse<object>.Fail("Customer order not found or unauthorized."));

            var connStr = GetDefaultConnectionString();
            if (string.IsNullOrWhiteSpace(connStr))
                return StatusCode(500, ApiResponse<object>.Fail("Database connection string is not configured."));

            await using var conn = new MySqlConnector.MySqlConnection(connStr);
            await conn.OpenAsync(ct);
            await using var cmd = new MySqlConnector.MySqlCommand("CALL sp_mc_order_dispatch_get(@p_mm, @p_sid);", conn);
            cmd.Parameters.AddWithValue("@p_mm", middlemanUserId);
            cmd.Parameters.AddWithValue("@p_sid", saleId.Value);
            await using var reader = await cmd.ExecuteReaderAsync(ct);
            if (!await reader.ReadAsync(ct))
                return Ok(ApiResponse<object?>.Ok(null, "No transport details added yet."));

            return Ok(ApiResponse<object>.Ok(ReadMvDispatchDto(reader), "Transport details retrieved."));
        }

        [HttpPut("customer/{orderId}/dispatch")]
        [EndpointSummary("Save or update transport and dispatch details for an accepted customer order")]
        public async Task<IActionResult> SaveCustomerOrderDispatch(
            [FromRoute] string orderId,
            [FromBody] MvUpsertDispatchRequest request,
            CancellationToken ct)
        {
            if (!TryGetAuthenticatedMiddlemanUserId(out long middlemanUserId))
                return Unauthorized(ApiResponse<object>.Fail("Invalid or missing middleman authentication claim."));

            var (saleId, saleCode, customerId, orderStatus) = await ResolveAuthorizedCustomerOrderAsync(middlemanUserId, orderId, ct);
            if (!saleId.HasValue)
                return NotFound(ApiResponse<object>.Fail("Customer order not found or unauthorized."));

            if (!string.Equals(orderStatus, "Accepted", StringComparison.OrdinalIgnoreCase))
                return BadRequest(ApiResponse<object>.Fail("Order must be accepted before adding transport details."));

            if (string.IsNullOrWhiteSpace(request.TransporterName) ||
                string.IsNullOrWhiteSpace(request.VehicleNumber) ||
                string.IsNullOrWhiteSpace(request.DriverName) ||
                string.IsNullOrWhiteSpace(request.DriverContact) ||
                string.IsNullOrWhiteSpace(request.LrNumber))
            {
                return BadRequest(ApiResponse<object>.Fail("Transporter, vehicle number, driver name, driver contact, and LR number are required."));
            }

            if (request.DispatchDate == default || request.ExpectedDeliveryDate == default)
                return BadRequest(ApiResponse<object>.Fail("Dispatch Date and Expected Delivery Date are required."));

            if (request.ExpectedDeliveryDate.Date < request.DispatchDate.Date)
                return BadRequest(ApiResponse<object>.Fail("Expected Delivery Date cannot be earlier than Dispatch Date."));

            if (request.TransportCharges < 0)
                return BadRequest(ApiResponse<object>.Fail("Transport charges cannot be negative."));

            var connStr = GetDefaultConnectionString();
            await using var conn = new MySqlConnector.MySqlConnection(connStr);
            await conn.OpenAsync(ct);
            await using var cmd = new MySqlConnector.MySqlCommand(
                "CALL sp_mc_order_dispatch_upsert(@p_mm, @p_sid, @p_code, @p_cid, @p_transporter, @p_vehicle, @p_driver, @p_contact, @p_lr, @p_ddate, @p_edate, @p_charges, @p_notes);",
                conn);
            cmd.Parameters.AddWithValue("@p_mm", middlemanUserId);
            cmd.Parameters.AddWithValue("@p_sid", saleId.Value);
            cmd.Parameters.AddWithValue("@p_code", (object?)saleCode ?? DBNull.Value);
            cmd.Parameters.AddWithValue("@p_cid", customerId ?? 0L);
            cmd.Parameters.AddWithValue("@p_transporter", request.TransporterName.Trim());
            cmd.Parameters.AddWithValue("@p_vehicle", request.VehicleNumber.Trim().ToUpperInvariant());
            cmd.Parameters.AddWithValue("@p_driver", request.DriverName.Trim());
            cmd.Parameters.AddWithValue("@p_contact", request.DriverContact.Trim());
            cmd.Parameters.AddWithValue("@p_lr", request.LrNumber.Trim());
            cmd.Parameters.AddWithValue("@p_ddate", request.DispatchDate.Date);
            cmd.Parameters.AddWithValue("@p_edate", request.ExpectedDeliveryDate.Date);
            cmd.Parameters.AddWithValue("@p_charges", request.TransportCharges);
            cmd.Parameters.AddWithValue("@p_notes", (object?)request.Notes?.Trim() ?? DBNull.Value);

            await using var reader = await cmd.ExecuteReaderAsync(ct);
            if (!await reader.ReadAsync(ct))
                return StatusCode(500, ApiResponse<object>.Fail("Failed to save transport details."));

            return Ok(ApiResponse<object>.Ok(ReadMvDispatchDto(reader), "Transport details saved successfully."));
        }

        [HttpPost("customer/{orderId}/dispatch/mark-dispatched")]
        [EndpointSummary("Mark customer order as Dispatched")]
        public async Task<IActionResult> MarkCustomerOrderDispatched([FromRoute] string orderId, CancellationToken ct) =>
            await ExecuteMcTransportSpAsync("sp_mc_order_dispatch_mark_dispatched", orderId, null, null, null, "Order marked as Dispatched.", ct);

        [HttpPost("customer/{orderId}/tracking/start")]
        [EndpointSummary("Start live GPS tracking for a dispatched customer order")]
        public async Task<IActionResult> StartCustomerOrderTracking([FromRoute] string orderId, CancellationToken ct) =>
            await ExecuteMcTransportSpAsync("sp_mc_order_tracking_start", orderId, Guid.NewGuid().ToString("N"), null, null, "Live tracking started.", ct);

        [HttpPost("customer/{orderId}/tracking/pause")]
        [EndpointSummary("Pause live GPS tracking for customer order")]
        public async Task<IActionResult> PauseCustomerOrderTracking([FromRoute] string orderId, CancellationToken ct) =>
            await ExecuteMcTransportSpAsync("sp_mc_order_tracking_pause", orderId, null, null, null, "Live tracking paused.", ct);

        [HttpPost("customer/{orderId}/tracking/resume")]
        [EndpointSummary("Resume live GPS tracking for customer order")]
        public async Task<IActionResult> ResumeCustomerOrderTracking([FromRoute] string orderId, CancellationToken ct) =>
            await ExecuteMcTransportSpAsync("sp_mc_order_tracking_resume", orderId, null, null, null, "Live tracking resumed.", ct);

        [HttpPost("customer/{orderId}/tracking/stop")]
        [EndpointSummary("Stop live GPS tracking for customer order")]
        public async Task<IActionResult> StopCustomerOrderTracking([FromRoute] string orderId, CancellationToken ct) =>
            await ExecuteMcTransportSpAsync("sp_mc_order_tracking_stop", orderId, null, null, null, "Live tracking stopped.", ct);

        [HttpPost("customer/{orderId}/tracking/location")]
        [EndpointSummary("Push live GPS coordinates for a customer order tracking session")]
        public async Task<IActionResult> PushCustomerOrderTrackingLocation(
            [FromRoute] string orderId,
            [FromBody] MvPushLocationRequest request,
            CancellationToken ct)
        {
            if (request.Latitude < -90m || request.Latitude > 90m || request.Longitude < -180m || request.Longitude > 180m)
                return BadRequest(ApiResponse<object>.Fail("Invalid GPS coordinates."));

            return await ExecuteMcTransportSpAsync("sp_mc_order_tracking_push_location", orderId, request.SessionId, request.Latitude, request.Longitude, "Location updated.", ct);
        }

        private async Task<IActionResult> ExecuteMcTransportSpAsync(
            string spName,
            string orderId,
            string? sessionId,
            decimal? lat,
            decimal? lng,
            string successMessage,
            CancellationToken ct)
        {
            if (!TryGetAuthenticatedMiddlemanUserId(out long middlemanUserId))
                return Unauthorized(ApiResponse<object>.Fail("Invalid or missing middleman authentication claim."));

            var (saleId, _, _, orderStatus) = await ResolveAuthorizedCustomerOrderAsync(middlemanUserId, orderId, ct);
            if (!saleId.HasValue)
                return NotFound(ApiResponse<object>.Fail("Customer order not found or unauthorized."));

            if (!string.Equals(orderStatus, "Accepted", StringComparison.OrdinalIgnoreCase))
                return BadRequest(ApiResponse<object>.Fail("Order must be accepted first."));

            var connStr = GetDefaultConnectionString();
            await using var conn = new MySqlConnector.MySqlConnection(connStr);
            await conn.OpenAsync(ct);

            var sql = spName switch
            {
                "sp_mc_order_tracking_start" => "CALL sp_mc_order_tracking_start(@p_mm, @p_sid, @p_sess);",
                "sp_mc_order_tracking_push_location" => "CALL sp_mc_order_tracking_push_location(@p_mm, @p_sid, @p_sess, @p_lat, @p_lng);",
                _ => $"CALL {spName}(@p_mm, @p_sid);"
            };

            await using var cmd = new MySqlConnector.MySqlCommand(sql, conn);
            cmd.Parameters.AddWithValue("@p_mm", middlemanUserId);
            cmd.Parameters.AddWithValue("@p_sid", saleId.Value);
            if (spName is "sp_mc_order_tracking_start" or "sp_mc_order_tracking_push_location")
                cmd.Parameters.AddWithValue("@p_sess", (object?)sessionId ?? DBNull.Value);
            if (spName == "sp_mc_order_tracking_push_location")
            {
                cmd.Parameters.AddWithValue("@p_lat", lat ?? 0m);
                cmd.Parameters.AddWithValue("@p_lng", lng ?? 0m);
            }

            await using var reader = await cmd.ExecuteReaderAsync(ct);
            if (!await reader.ReadAsync(ct))
                return NotFound(ApiResponse<object>.Fail("Transport details must be saved before this action."));

            return Ok(ApiResponse<object>.Ok(ReadMvDispatchDto(reader), successMessage));
        }

        public sealed class MvUpsertDispatchRequest
        {
            public string TransporterName { get; set; } = string.Empty;
            public string VehicleNumber { get; set; } = string.Empty;
            public string DriverName { get; set; } = string.Empty;
            public string DriverContact { get; set; } = string.Empty;
            public string LrNumber { get; set; } = string.Empty;
            public DateTime DispatchDate { get; set; }
            public DateTime ExpectedDeliveryDate { get; set; }
            public decimal TransportCharges { get; set; }
            public string? Notes { get; set; }
        }

        public sealed class MvPushLocationRequest
        {
            public string? SessionId { get; set; }
            public decimal Latitude { get; set; }
            public decimal Longitude { get; set; }
        }
    }
}
