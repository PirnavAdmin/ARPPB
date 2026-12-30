using System.Threading;
using System.Threading.Tasks;
using AgriPurchaseBilling.Api.Controllers;
using AgriPurchaseBilling.Application.DTOs;
using AgriPurchaseBilling.Application.Interfaces;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Http;
using Microsoft.AspNetCore.Mvc;

namespace Backend.AgriPurchaseBilling.Api.Controllers
{
    [ApiController]
    [Authorize(Roles = "Farmer")]
    [Route("api/v1/farmer/orders")]
    [Produces("application/json")]
    public class FarmerOrdersController : FarmerApiControllerBase
    {
        private readonly IFarmerOrderService _orderService;
        private readonly IFarmerPaymentService _paymentService;

        public FarmerOrdersController(IFarmerOrderService orderService, IFarmerPaymentService paymentService)
        {
            _orderService = orderService;
            _paymentService = paymentService;
        }

        [HttpGet("summary")]
        [ProducesResponseType(typeof(ApiResponse<FarmerOrderSummaryDto>), StatusCodes.Status200OK)]
        public async Task<IActionResult> GetSummary([FromQuery] string? orderType = "All", CancellationToken ct = default)
        {
            long userId = ResolveUserId(null);
            if (userId <= 0) return Unauthorized(ApiResponse<FarmerOrderSummaryDto>.Fail("Unable to determine authenticated farmer."));
            var res = await _orderService.GetSummaryAsync(userId, orderType, ct);
            return res.Success ? Ok(res) : BadRequest(res);
        }

        [HttpGet("filters")]
        [ProducesResponseType(typeof(ApiResponse<FarmerOrderFiltersDto>), StatusCodes.Status200OK)]
        public async Task<IActionResult> GetFilters(CancellationToken ct = default)
        {
            long userId = ResolveUserId(null);
            if (userId <= 0) return Unauthorized(ApiResponse<FarmerOrderFiltersDto>.Fail("Unable to determine authenticated farmer."));
            var res = await _orderService.GetFiltersAsync(userId, ct);
            return res.Success ? Ok(res) : BadRequest(res);
        }

        [HttpGet]
        [ProducesResponseType(typeof(ApiResponse<FarmerOrderPagedResultDto>), StatusCodes.Status200OK)]
        public async Task<IActionResult> GetOrders([FromQuery] FarmerOrderQueryDto query, CancellationToken ct = default)
        {
            long userId = ResolveUserId(null);
            if (userId <= 0) return Unauthorized(ApiResponse<FarmerOrderPagedResultDto>.Fail("Unable to determine authenticated farmer."));
            var res = await _orderService.GetOrdersAsync(userId, query, ct);
            return res.Success ? Ok(res) : BadRequest(res);
        }

        [HttpGet("vendors")]
        [ProducesResponseType(typeof(ApiResponse<FarmerOrderPagedResultDto>), StatusCodes.Status200OK)]
        public Task<IActionResult> GetVendorOrders([FromQuery] FarmerOrderQueryDto query, CancellationToken ct = default)
        {
            query.OrderType = "Vendor";
            return GetOrders(query, ct);
        }

        [HttpGet("middlemen")]
        [ProducesResponseType(typeof(ApiResponse<FarmerOrderPagedResultDto>), StatusCodes.Status200OK)]
        public Task<IActionResult> GetMiddlemanOrders([FromQuery] FarmerOrderQueryDto query, CancellationToken ct = default)
        {
            query.OrderType = "Middleman";
            return GetOrders(query, ct);
        }

        [HttpGet("customers")]
        [ProducesResponseType(typeof(ApiResponse<FarmerOrderPagedResultDto>), StatusCodes.Status200OK)]
        public Task<IActionResult> GetCustomerOrders([FromQuery] FarmerOrderQueryDto query, CancellationToken ct = default)
        {
            query.OrderType = "Customer";
            return GetOrders(query, ct);
        }

        [HttpGet("export")]
        public async Task<IActionResult> Export([FromQuery] FarmerOrderQueryDto query, CancellationToken ct = default)
        {
            long userId = ResolveUserId(null);
            if (userId <= 0) return Unauthorized(ApiResponse<string>.Fail("Unable to determine authenticated farmer."));
            var csv = await _orderService.ExportOrdersCsvAsync(userId, query, ct);
            return File(csv, "text/csv; charset=utf-8", "Farmer_Orders.csv");
        }

        [HttpGet("print")]
        [ProducesResponseType(typeof(ApiResponse<FarmerOrderPrintDto>), StatusCodes.Status200OK)]
        public async Task<IActionResult> Print([FromQuery] FarmerOrderQueryDto query, CancellationToken ct = default)
        {
            long userId = ResolveUserId(null);
            if (userId <= 0) return Unauthorized(ApiResponse<FarmerOrderPrintDto>.Fail("Unable to determine authenticated farmer."));
            var res = await _orderService.GetPrintDataAsync(userId, query, ct);
            return res.Success ? Ok(res) : BadRequest(res);
        }

        [HttpGet("{id}")]
        [ProducesResponseType(typeof(ApiResponse<FarmerOrderDto>), StatusCodes.Status200OK)]
        [ProducesResponseType(typeof(ApiResponse<FarmerOrderDto>), StatusCodes.Status404NotFound)]
        public async Task<IActionResult> GetOrder([FromRoute] string id, CancellationToken ct = default)
        {
            long userId = ResolveUserId(null);
            if (userId <= 0) return Unauthorized(ApiResponse<FarmerOrderDto>.Fail("Unable to determine authenticated farmer."));
            var res = await _orderService.GetOrderByIdAsync(userId, id, ct);
            return res.Success ? Ok(res) : NotFound(res);
        }

        [HttpPut("{id}/status")]
        [ProducesResponseType(typeof(ApiResponse<FarmerOrderDto>), StatusCodes.Status200OK)]
        public async Task<IActionResult> UpdateStatus([FromRoute] string id, [FromBody] UpdateFarmerOrderStatusRequestDto request, CancellationToken ct = default)
        {
            long userId = ResolveUserId(null);
            if (userId <= 0) return Unauthorized(ApiResponse<FarmerOrderDto>.Fail("Unable to determine authenticated farmer."));
            var res = await _orderService.UpdateOrderStatusAsync(userId, id, request.Status, ct);
            if (res.Success && res.Data != null) await TryNotifyCustomerFarmerOrderAsync(res.Data, ct);
            return res.Success ? Ok(res) : BadRequest(res);
        }

        [HttpPut("{id}/accept")]
        [ProducesResponseType(typeof(ApiResponse<FarmerOrderDto>), StatusCodes.Status200OK)]
        [ProducesResponseType(typeof(ApiResponse<FarmerOrderDto>), StatusCodes.Status400BadRequest)]
        [ProducesResponseType(typeof(ApiResponse<FarmerOrderDto>), StatusCodes.Status404NotFound)]
        [ProducesResponseType(typeof(ApiResponse<FarmerOrderDto>), StatusCodes.Status409Conflict)]
        public async Task<IActionResult> Accept([FromRoute] string id, CancellationToken ct = default)
        {
            long userId = ResolveUserId(null, allowExplicitUserId: false);
            if (userId <= 0) return Unauthorized(ApiResponse<FarmerOrderDto>.Fail("Unable to determine authenticated farmer."));
            var res = await _orderService.AcceptOrderAsync(userId, id, ct);
            if (res.Success && res.Data != null) await TryNotifyCustomerFarmerOrderAsync(res.Data, ct);
            return ToMutationResult(res);
        }

        [HttpPut("{id}/reject")]
        [ProducesResponseType(typeof(ApiResponse<FarmerOrderDto>), StatusCodes.Status200OK)]
        [ProducesResponseType(typeof(ApiResponse<FarmerOrderDto>), StatusCodes.Status400BadRequest)]
        [ProducesResponseType(typeof(ApiResponse<FarmerOrderDto>), StatusCodes.Status404NotFound)]
        [ProducesResponseType(typeof(ApiResponse<FarmerOrderDto>), StatusCodes.Status409Conflict)]
        public async Task<IActionResult> Reject([FromRoute] string id, [FromBody] FarmerOrderReasonRequestDto request, CancellationToken ct = default)
        {
            long userId = ResolveUserId(null, allowExplicitUserId: false);
            if (userId <= 0) return Unauthorized(ApiResponse<FarmerOrderDto>.Fail("Unable to determine authenticated farmer."));
            var res = await _orderService.RejectOrderAsync(userId, id, request.Reason, ct);
            if (res.Success && res.Data != null) await TryNotifyCustomerFarmerOrderAsync(res.Data, ct);
            return ToMutationResult(res);
        }

        [HttpPost("{id}/cancel")]
        [ProducesResponseType(typeof(ApiResponse<FarmerOrderDto>), StatusCodes.Status200OK)]
        [ProducesResponseType(typeof(ApiResponse<FarmerOrderDto>), StatusCodes.Status400BadRequest)]
        [ProducesResponseType(typeof(ApiResponse<FarmerOrderDto>), StatusCodes.Status404NotFound)]
        [ProducesResponseType(typeof(ApiResponse<FarmerOrderDto>), StatusCodes.Status409Conflict)]
        public async Task<IActionResult> Cancel([FromRoute] string id, [FromBody] FarmerOrderReasonRequestDto request, CancellationToken ct = default)
        {
            long userId = ResolveUserId(null, allowExplicitUserId: false);
            if (userId <= 0) return Unauthorized(ApiResponse<FarmerOrderDto>.Fail("Unable to determine authenticated farmer."));
            var res = await _orderService.CancelOrderAsync(userId, id, request.Reason, ct);
            if (res.Success && res.Data != null) await TryNotifyCustomerFarmerOrderAsync(res.Data, ct);
            return ToMutationResult(res);
        }

        private IActionResult ToMutationResult(ApiResponse<FarmerOrderDto> res)
        {
            if (res.Success) return Ok(res);
            var msg = res.Message ?? string.Empty;
            int sep = msg.IndexOf('|');
            if (sep > 0 && int.TryParse(msg[..sep], out int statusCode))
            {
                var clean = ApiResponse<FarmerOrderDto>.Fail(msg[(sep + 1)..]);
                return StatusCode(statusCode, clean);
            }
            if (msg.Contains("not found", StringComparison.OrdinalIgnoreCase))
            {
                return NotFound(res);
            }
            return BadRequest(res);
        }
        private async Task TryNotifyCustomerFarmerOrderAsync(FarmerOrderDto order, CancellationToken ct)
        {
            if (order == null || order.Id <= 0)
            {
                return;
            }

            try
            {
                var db = HttpContext.RequestServices.GetService<global::AgriPurchaseBilling.Infrastructure.Data.AppDbContext>();
                var notifRepo = HttpContext.RequestServices.GetService<global::AgriPurchaseBilling.Application.Interfaces.ICustomerNotificationRepository>();
                if (db == null || notifRepo == null) return;

                var link = await Microsoft.EntityFrameworkCore.EntityFrameworkQueryableExtensions.FirstOrDefaultAsync(
                    Microsoft.EntityFrameworkCore.EntityFrameworkQueryableExtensions.AsNoTracking(db.CustomerFarmerOrderLinks),
                    l => l.FarmerSellProductId == order.Id,
                    ct);
                if (link == null || link.CustomerUserId <= 0) return;

                var orderCode = link.OrderCode ?? $"FS-{order.Id:D4}";
                var status = order.OrderStatus ?? "Updated";
                await notifRepo.AddAsync(new global::AgriPurchaseBilling.Domain.Entities.CustomerNotification
                {
                    CustomerUserId = link.CustomerUserId,
                    Title = $"Order {orderCode} {status}",
                    Message = $"Your order {orderCode} status has been updated to {status}.",
                    Type = "Order Status",
                    Priority = "Medium",
                    OrderCode = orderCode,
                    TransactionCode = orderCode,
                    IsRead = false,
                    CreatedAt = DateTime.UtcNow
                }, ct);
            }
            catch
            {
                // Non-blocking notification
            }
        }
        [HttpGet("customers/{id}/dispatch")]
        [HttpGet("vendors/{id}/dispatch")]
        [HttpGet("middlemen/{id}/dispatch")]
        public async Task<IActionResult> GetMiddlemanOrderDispatch([FromRoute] string id, CancellationToken ct = default)
        {
            long userId = ResolveUserId(null, allowExplicitUserId: false);
            if (userId <= 0) return Unauthorized(ApiResponse<object>.Fail("Unable to determine authenticated farmer."));

            var orderRes = await _orderService.GetOrderByIdAsync(userId, id, ct);
            if (!orderRes.Success || orderRes.Data == null)
                return NotFound(ApiResponse<object>.Fail("Middleman order not found or unauthorized."));

            var connStr = HttpContext.RequestServices.GetService<Microsoft.Extensions.Configuration.IConfiguration>()?.GetSection("ConnectionStrings")["DefaultConnection"];
            if (string.IsNullOrWhiteSpace(connStr))
                return StatusCode(500, ApiResponse<object>.Fail("Database connection string is not configured."));

            await using var conn = new MySqlConnector.MySqlConnection(connStr);
            await conn.OpenAsync(ct);

            object? dispatch = null;
            string? sessionId = null;
            await using (var cmd = new MySqlConnector.MySqlCommand("CALL sp_fm_order_dispatch_get(@p_fid, @p_oid);", conn))
            {
                cmd.Parameters.AddWithValue("@p_fid", userId);
                cmd.Parameters.AddWithValue("@p_oid", orderRes.Data.Id);
                await using var r = await cmd.ExecuteReaderAsync(ct);
                if (await r.ReadAsync(ct))
                {
                    sessionId = r.IsDBNull(r.GetOrdinal("tracking_session_id")) ? null : r.GetString("tracking_session_id");
                    dispatch = ReadFmDispatchDto(r);
                }
            }

            if (dispatch == null)
                return Ok(ApiResponse<object?>.Ok(null, "No transport details added yet."));

            var points = new System.Collections.Generic.List<object>();
            if (!string.IsNullOrWhiteSpace(sessionId))
            {
                await using var ptsCmd = new MySqlConnector.MySqlCommand(
                    "SELECT latitude, longitude, recorded_at FROM farmer_middleman_order_tracking_points WHERE order_id = @p_oid AND tracking_session_id = @p_sid ORDER BY recorded_at ASC LIMIT 200;",
                    conn);
                ptsCmd.Parameters.AddWithValue("@p_oid", orderRes.Data.Id);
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

            return Ok(ApiResponse<object>.Ok(new { dispatch, points }, "Transport details retrieved."));
        }

        [HttpPut("customers/{id}/dispatch")]
        [HttpPut("vendors/{id}/dispatch")]
        [HttpPut("middlemen/{id}/dispatch")]
        public async Task<IActionResult> SaveMiddlemanOrderDispatch(
            [FromRoute] string id,
            [FromBody] FmUpsertDispatchRequest request,
            CancellationToken ct = default)
        {
            long userId = ResolveUserId(null, allowExplicitUserId: false);
            if (userId <= 0) return Unauthorized(ApiResponse<object>.Fail("Unable to determine authenticated farmer."));

            var orderRes = await _orderService.GetOrderByIdAsync(userId, id, ct);
            if (!orderRes.Success || orderRes.Data == null)
                return NotFound(ApiResponse<object>.Fail("Middleman order not found or unauthorized."));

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

            var connStr = HttpContext.RequestServices.GetService<Microsoft.Extensions.Configuration.IConfiguration>()?.GetSection("ConnectionStrings")["DefaultConnection"];
            await using var conn = new MySqlConnector.MySqlConnection(connStr);
            await conn.OpenAsync(ct);
            await using var cmd = new MySqlConnector.MySqlCommand(
                "CALL sp_fm_order_dispatch_upsert(@p_fid, @p_oid, @p_code, @p_transporter, @p_vehicle, @p_driver, @p_contact, @p_lr, @p_ddate, @p_edate, @p_charges, @p_notes);",
                conn);
            cmd.Parameters.AddWithValue("@p_fid", userId);
            cmd.Parameters.AddWithValue("@p_oid", orderRes.Data.Id);
            var resolvedOrderCode = !string.IsNullOrWhiteSpace(orderRes.Data.OrderId) ? orderRes.Data.OrderId.Trim() : id;
            cmd.Parameters.AddWithValue("@p_code", (object?)resolvedOrderCode ?? System.DBNull.Value);
            cmd.Parameters.AddWithValue("@p_transporter", request.TransporterName.Trim());
            cmd.Parameters.AddWithValue("@p_vehicle", request.VehicleNumber.Trim().ToUpperInvariant());
            cmd.Parameters.AddWithValue("@p_driver", request.DriverName.Trim());
            cmd.Parameters.AddWithValue("@p_contact", request.DriverContact.Trim());
            cmd.Parameters.AddWithValue("@p_lr", request.LrNumber.Trim());
            cmd.Parameters.AddWithValue("@p_ddate", request.DispatchDate.Date);
            cmd.Parameters.AddWithValue("@p_edate", request.ExpectedDeliveryDate.Date);
            cmd.Parameters.AddWithValue("@p_charges", request.TransportCharges);
            cmd.Parameters.AddWithValue("@p_notes", (object?)request.Notes?.Trim() ?? System.DBNull.Value);

            await using var r = await cmd.ExecuteReaderAsync(ct);
            if (!await r.ReadAsync(ct))
                return StatusCode(500, ApiResponse<object>.Fail("Failed to save transport details."));

            return Ok(ApiResponse<object>.Ok(ReadFmDispatchDto(r), "Transport details saved successfully."));
        }

        [HttpPost("customers/{id}/dispatch/mark-dispatched")]
        [HttpPost("vendors/{id}/dispatch/mark-dispatched")]
        [HttpPost("middlemen/{id}/dispatch/mark-dispatched")]
        public Task<IActionResult> MarkMiddlemanOrderDispatched([FromRoute] string id, CancellationToken ct = default) =>
            ExecuteFmTransportSpAsync("sp_fm_order_dispatch_mark_dispatched", id, null, null, null, "Order marked as Dispatched.", ct);

        [HttpPost("customers/{id}/dispatch/mark-delivered")]
        [HttpPost("vendors/{id}/dispatch/mark-delivered")]
        [HttpPost("middlemen/{id}/dispatch/mark-delivered")]
        public async Task<IActionResult> MarkMiddlemanOrderDelivered([FromRoute] string id, CancellationToken ct = default)
        {
            var result = await ExecuteFmTransportSpAsync("sp_fm_order_dispatch_mark_delivered", id, null, null, null, "Order marked as Delivered.", ct);
            if (result is OkObjectResult)
            {
                var posImport = HttpContext?.RequestServices.GetService(typeof(IPosPurchaseImportService)) as IPosPurchaseImportService;
                if (posImport != null)
                {
                    await posImport.ImportFarmerDeliveredOrderAsync(id, ct);
                }
            }
            return result;
        }

        [HttpPost("{buyerCategory:regex(^(customers|vendors|middlemen)$)}/{id}/tracking/{trackingAction:regex(^(start|pause|resume|stop)$)}")]
        public Task<IActionResult> HandleMiddlemanOrderTrackingAction(
            [FromRoute] string buyerCategory,
            [FromRoute] string id,
            [FromRoute] string trackingAction,
            CancellationToken ct = default)
        {
            return trackingAction.ToLowerInvariant() switch
            {
                "start" => ExecuteFmTransportSpAsync("sp_fm_order_tracking_start", id, System.Guid.NewGuid().ToString("N"), null, null, "Live tracking started.", ct),
                "pause" => ExecuteFmTransportSpAsync("sp_fm_order_tracking_pause", id, null, null, null, "Live tracking paused.", ct),
                "resume" => ExecuteFmTransportSpAsync("sp_fm_order_tracking_resume", id, null, null, null, "Live tracking resumed.", ct),
                "stop" => ExecuteFmTransportSpAsync("sp_fm_order_tracking_stop", id, null, null, null, "Live tracking stopped.", ct),
                _ => Task.FromResult<IActionResult>(NotFound(ApiResponse<object>.Fail("Invalid tracking action.")))
            };
        }

        [HttpPost("{buyerCategory:regex(^(customers|vendors|middlemen)$)}/{id}/tracking/location")]
        public Task<IActionResult> PushMiddlemanOrderTrackingLocation(
            [FromRoute] string buyerCategory,
            [FromRoute] string id,
            [FromBody] FmPushLocationRequest request,
            CancellationToken ct = default)
        {
            if (request.Latitude < -90m || request.Latitude > 90m || request.Longitude < -180m || request.Longitude > 180m)
                return Task.FromResult<IActionResult>(BadRequest(ApiResponse<object>.Fail("Invalid GPS coordinates.")));

            return ExecuteFmTransportSpAsync("sp_fm_order_tracking_push_location", id, request.SessionId, request.Latitude, request.Longitude, "Location updated.", ct);
        }

        private async Task<IActionResult> ExecuteFmTransportSpAsync(
            string spName,
            string id,
            string? sessionId,
            decimal? lat,
            decimal? lng,
            string successMessage,
            CancellationToken ct)
        {
            long userId = ResolveUserId(null, allowExplicitUserId: false);
            if (userId <= 0) return Unauthorized(ApiResponse<object>.Fail("Unable to determine authenticated farmer."));

            var orderRes = await _orderService.GetOrderByIdAsync(userId, id, ct);
            if (!orderRes.Success || orderRes.Data == null)
                return NotFound(ApiResponse<object>.Fail("Middleman order not found or unauthorized."));

            var connStr = HttpContext.RequestServices.GetService<Microsoft.Extensions.Configuration.IConfiguration>()?.GetSection("ConnectionStrings")["DefaultConnection"];
            await using var conn = new MySqlConnector.MySqlConnection(connStr);
            await conn.OpenAsync(ct);

            var sql = spName switch
            {
                "sp_fm_order_tracking_start" => "CALL sp_fm_order_tracking_start(@p_fid, @p_oid, @p_sid);",
                "sp_fm_order_tracking_push_location" => "CALL sp_fm_order_tracking_push_location(@p_fid, @p_oid, @p_sid, @p_lat, @p_lng);",
                _ => $"CALL {spName}(@p_fid, @p_oid);"
            };

            await using var cmd = new MySqlConnector.MySqlCommand(sql, conn);
            cmd.Parameters.AddWithValue("@p_fid", userId);
            cmd.Parameters.AddWithValue("@p_oid", orderRes.Data.Id);
            if (spName is "sp_fm_order_tracking_start" or "sp_fm_order_tracking_push_location")
                cmd.Parameters.AddWithValue("@p_sid", (object?)sessionId ?? System.DBNull.Value);
            if (spName == "sp_fm_order_tracking_push_location")
            {
                cmd.Parameters.AddWithValue("@p_lat", lat ?? 0m);
                cmd.Parameters.AddWithValue("@p_lng", lng ?? 0m);
            }

            await using var r = await cmd.ExecuteReaderAsync(ct);
            if (!await r.ReadAsync(ct))
                return NotFound(ApiResponse<object>.Fail("Transport details must be saved before this action."));

            return Ok(ApiResponse<object>.Ok(ReadFmDispatchDto(r), successMessage));
        }

        private static object ReadFmDispatchDto(MySqlConnector.MySqlDataReader r) => new
        {
            id = r.GetInt64("id"),
            orderId = r.GetInt64("order_id"),
            orderCode = r.IsDBNull(r.GetOrdinal("order_code")) ? null : r.GetString("order_code"),
            farmerUserId = r.GetInt64("farmer_user_id"),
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
            detailsSavedAt = r.IsDBNull(r.GetOrdinal("details_saved_at")) ? (System.DateTime?)null : r.GetDateTime("details_saved_at"),
            dispatchedAt = r.IsDBNull(r.GetOrdinal("dispatched_at")) ? (System.DateTime?)null : r.GetDateTime("dispatched_at"),
            deliveredAt = r.IsDBNull(r.GetOrdinal("delivered_at")) ? (System.DateTime?)null : r.GetDateTime("delivered_at"),
            trackingStatus = r.GetString("tracking_status"),
            trackingSessionId = r.IsDBNull(r.GetOrdinal("tracking_session_id")) ? null : r.GetString("tracking_session_id"),
            trackingStartedAt = r.IsDBNull(r.GetOrdinal("tracking_started_at")) ? (System.DateTime?)null : r.GetDateTime("tracking_started_at"),
            trackingPausedAt = r.IsDBNull(r.GetOrdinal("tracking_paused_at")) ? (System.DateTime?)null : r.GetDateTime("tracking_paused_at"),
            trackingStoppedAt = r.IsDBNull(r.GetOrdinal("tracking_stopped_at")) ? (System.DateTime?)null : r.GetDateTime("tracking_stopped_at"),
            lastLatitude = r.IsDBNull(r.GetOrdinal("last_latitude")) ? (decimal?)null : r.GetDecimal("last_latitude"),
            lastLongitude = r.IsDBNull(r.GetOrdinal("last_longitude")) ? (decimal?)null : r.GetDecimal("last_longitude"),
            lastLocationAt = r.IsDBNull(r.GetOrdinal("last_location_at")) ? (System.DateTime?)null : r.GetDateTime("last_location_at"),
        };

        [HttpGet("{id}/payments")]
        [ProducesResponseType(typeof(ApiResponse<FarmerOrderPaymentDetailsDto>), StatusCodes.Status200OK)]
        public async Task<IActionResult> GetOrderPayments(string id, CancellationToken ct = default)
        {
            long userId = ResolveUserId(null);
            if (userId <= 0) return Unauthorized(ApiResponse<FarmerOrderPaymentDetailsDto>.Fail("Unable to determine authenticated farmer."));
            var res = await _paymentService.GetOrderPaymentsAsync(userId, id, ct);
            return ToPaymentResult(res);
        }

        [HttpPost("{id}/payments/{attemptId:long}/verify")]
        [ProducesResponseType(typeof(ApiResponse<FarmerOrderPaymentDetailsDto>), StatusCodes.Status200OK)]
        public async Task<IActionResult> VerifyPaymentAttempt(
            string id,
            long attemptId,
            [FromBody] FarmerVerifyPaymentRequestDto? request = null,
            CancellationToken ct = default)
        {
            long userId = ResolveUserId(null);
            if (userId <= 0) return Unauthorized(ApiResponse<FarmerOrderPaymentDetailsDto>.Fail("Unable to determine authenticated farmer."));
            var res = await _paymentService.VerifyOrRejectPaymentAttemptAsync(userId, id, attemptId, request, ct);
            return ToPaymentResult(res);
        }

        private IActionResult ToPaymentResult(ApiResponse<FarmerOrderPaymentDetailsDto> res)
        {
            if (res.Success) return Ok(res);
            var msg = res.Message ?? string.Empty;
            int sep = msg.IndexOf('|');
            if (sep > 0 && int.TryParse(msg[..sep], out int statusCode))
            {
                return StatusCode(statusCode, ApiResponse<FarmerOrderPaymentDetailsDto>.Fail(msg[(sep + 1)..]));
            }
            if (msg.Contains("not found", StringComparison.OrdinalIgnoreCase)) return NotFound(res);
            return BadRequest(res);
        }

        [HttpPost("{id}/payments/{attemptId:long}/reject")]
        [ProducesResponseType(typeof(ApiResponse<FarmerOrderPaymentDetailsDto>), StatusCodes.Status200OK)]
        public async Task<IActionResult> RejectPaymentAttempt(
            string id,
            long attemptId,
            [FromBody] FarmerVerifyPaymentRequestDto? request = null,
            CancellationToken ct = default)
        {
            long userId = ResolveUserId(null);
            if (userId <= 0) return Unauthorized(ApiResponse<FarmerOrderPaymentDetailsDto>.Fail("Unable to determine authenticated farmer."));
            var rejectReq = new FarmerVerifyPaymentRequestDto
            {
                Action = "Reject",
                Reason = request?.Reason
            };
            var res = await _paymentService.VerifyOrRejectPaymentAttemptAsync(userId, id, attemptId, rejectReq, ct);
            return res.Success ? Ok(res) : BadRequest(res);
        }

        public sealed class FmUpsertDispatchRequest
        {
            public string TransporterName { get; set; } = string.Empty;
            public string VehicleNumber { get; set; } = string.Empty;
            public string DriverName { get; set; } = string.Empty;
            public string DriverContact { get; set; } = string.Empty;
            public string LrNumber { get; set; } = string.Empty;
            public System.DateTime DispatchDate { get; set; }
            public System.DateTime ExpectedDeliveryDate { get; set; }
            public decimal TransportCharges { get; set; }
            public string? Notes { get; set; }
        }

        public sealed class FmPushLocationRequest
        {
            public string? SessionId { get; set; }
            public decimal Latitude { get; set; }
            public decimal Longitude { get; set; }
        }
    }
}
