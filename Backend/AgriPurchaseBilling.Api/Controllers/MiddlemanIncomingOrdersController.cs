using System.Security.Claims;
using AgriPurchaseBilling.Api.Hubs;
using AgriPurchaseBilling.Api.Services;
using AgriPurchaseBilling.Application.DTOs;
using AgriPurchaseBilling.Application.Interfaces;
using AgriPurchaseBilling.Domain.Enums;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Http;
using Microsoft.AspNetCore.Mvc;
using Microsoft.AspNetCore.SignalR;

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
                if (result.StatusCode >= 200 && result.StatusCode < 300 && result.Response?.Data?.Items != null)
                {
                    await AttachCustomerUtrNumbersAsync(middlemanUserId, result.Response.Data.Items, cancellationToken);
                }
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
                if (result.StatusCode >= 200 && result.StatusCode < 300 && result.Response?.Data != null)
                {
                    await AttachVendorFulfilmentPipelineAsync(middlemanUserId, result.Response.Data, cancellationToken);
                }
                return ToActionResult(result);
            }
            else
            {
                var result = await _service.GetCustomerOrderByIdAsync(middlemanUserId, orderId, cancellationToken);
                if (result.StatusCode >= 200 && result.StatusCode < 300 && result.Response?.Data != null)
                {
                    await AttachCustomerUtrNumbersAsync(middlemanUserId, new[] { result.Response.Data }, cancellationToken);
                    await AttachCustomerFulfilmentPipelineAsync(middlemanUserId, result.Response.Data, cancellationToken);
                }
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
                if (result.StatusCode >= 200 && result.StatusCode < 300)
                {
                    await TryLogFulfilmentEventAsync(
                        IncomingOrderSource.Vendor,
                        result.Response?.Data?.OrderCode ?? orderId,
                        "Confirmed",
                        "Order accepted and confirmed by Middleman.",
                        cancellationToken);
                    if (result.Response?.Data != null)
                    {
                        await AttachVendorFulfilmentPipelineAsync(middlemanUserId, result.Response.Data, cancellationToken);
                    }
                }
                return ToActionResult(result);
            }
            else
            {
                var result = await _service.AcceptCustomerOrderAsync(middlemanUserId, orderId, cancellationToken);
                if (result.StatusCode >= 200 && result.StatusCode < 300)
                {
                    await TryLogFulfilmentEventAsync(
                        IncomingOrderSource.Customer,
                        result.Response?.Data?.OrderCode ?? orderId,
                        "Confirmed",
                        "Order accepted and confirmed by Middleman.",
                        cancellationToken);
                    if (result.Response?.Data != null)
                    {
                        await AttachCustomerUtrNumbersAsync(middlemanUserId, new[] { result.Response.Data }, cancellationToken);
                        await AttachCustomerFulfilmentPipelineAsync(middlemanUserId, result.Response.Data, cancellationToken);
                    }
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
                if (result.StatusCode >= 200 && result.StatusCode < 300)
                {
                    await TryLogFulfilmentEventAsync(
                        IncomingOrderSource.Vendor,
                        result.Response?.Data?.OrderCode ?? orderId,
                        "Rejected",
                        string.IsNullOrWhiteSpace(request?.RejectionReason) ? "Order rejected by Middleman." : $"Order rejected: {request!.RejectionReason.Trim()}",
                        cancellationToken);
                    if (result.Response?.Data != null)
                    {
                        await AttachVendorFulfilmentPipelineAsync(middlemanUserId, result.Response.Data, cancellationToken);
                    }
                }
                return ToActionResult(result);
            }
            else
            {
                var result = await _service.RejectCustomerOrderAsync(middlemanUserId, orderId, request, cancellationToken);
                if (result.StatusCode >= 200 && result.StatusCode < 300)
                {
                    await TryLogFulfilmentEventAsync(
                        IncomingOrderSource.Customer,
                        result.Response?.Data?.OrderCode ?? orderId,
                        "Rejected",
                        string.IsNullOrWhiteSpace(request?.RejectionReason) ? "Order rejected by Middleman." : $"Order rejected: {request!.RejectionReason.Trim()}",
                        cancellationToken);
                    if (result.Response?.Data != null)
                    {
                        await AttachCustomerUtrNumbersAsync(middlemanUserId, new[] { result.Response.Data }, cancellationToken);
                        await AttachCustomerFulfilmentPipelineAsync(middlemanUserId, result.Response.Data, cancellationToken);
                    }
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

        /// <summary>
        /// Enriches Middleman incoming customer orders with UTR / Transaction Reference numbers
        /// from existing customer_payments (and fallback customer_payment_attempts / middleman_payments),
        /// matching Customer Portal and Vendor Portal payment reference handling without modifying other portals.
        /// </summary>
        private async Task AttachCustomerUtrNumbersAsync(
            long middlemanUserId,
            IReadOnlyList<MiddlemanIncomingCustomerOrderDto> orders,
            CancellationToken ct)
        {
            if (orders == null || orders.Count == 0) return;

            try
            {
                var connStr = GetDefaultConnectionString();
                if (string.IsNullOrWhiteSpace(connStr)) return;

                var orderIds = orders.Select(o => o.OrderId).Where(id => id > 0).Distinct().ToList();
                var orderCodes = orders
                    .Select(o => o.OrderCode?.Trim())
                    .Where(c => !string.IsNullOrWhiteSpace(c))
                    .Select(c => c!.ToLowerInvariant())
                    .Distinct()
                    .ToList();

                if (orderIds.Count == 0 && orderCodes.Count == 0) return;

                var vpCodeBySaleId = new Dictionary<long, (string? OrderCode, string? SaleCode)>();
                var vpFinancialBySaleId = new Dictionary<long, (decimal AmountReceived, string? PaymentStatus, string? OrderStatus)>();
                var vpFinancialByCode = new Dictionary<string, (decimal AmountReceived, string? PaymentStatus, string? OrderStatus)>(StringComparer.OrdinalIgnoreCase);
                var infoBySaleId = new Dictionary<long, (string Utr, DateTime? Date, string? Method)>();
                var infoByCode = new Dictionary<string, (string Utr, DateTime? Date, string? Method)>(StringComparer.OrdinalIgnoreCase);

                await using var conn = new MySqlConnector.MySqlConnection(connStr);
                await conn.OpenAsync(ct);

                await using var cmd = new MySqlConnector.MySqlCommand(
                    "CALL sp_mc_orders_enrichment_get(@p_mm, @p_ids, @p_codes);", conn);
                cmd.Parameters.AddWithValue("@p_mm", middlemanUserId);
                cmd.Parameters.AddWithValue("@p_ids", string.Join(",", orderIds));
                cmd.Parameters.AddWithValue("@p_codes", string.Join(",", orderCodes));

                await using var reader = await cmd.ExecuteReaderAsync(ct);

                // Result Set 1: vp_sales paired codes & financial state
                while (await reader.ReadAsync(ct))
                {
                    long vid = reader.GetInt64("id");
                    string? oc = reader.IsDBNull(reader.GetOrdinal("order_code")) ? null : reader.GetString("order_code")?.Trim();
                    string? sc = reader.IsDBNull(reader.GetOrdinal("sale_code")) ? null : reader.GetString("sale_code")?.Trim();
                    decimal amtRec = reader.IsDBNull(reader.GetOrdinal("amount_received")) ? 0m : reader.GetDecimal("amount_received");
                    string? ps = reader.IsDBNull(reader.GetOrdinal("payment_status")) ? null : reader.GetString("payment_status");
                    string? os = reader.IsDBNull(reader.GetOrdinal("order_status")) ? null : reader.GetString("order_status");

                    vpCodeBySaleId[vid] = (oc, sc);
                    var fin = (amtRec, ps, os);
                    vpFinancialBySaleId[vid] = fin;
                    if (!string.IsNullOrWhiteSpace(oc)) vpFinancialByCode[oc!] = fin;
                    if (!string.IsNullOrWhiteSpace(sc)) vpFinancialByCode[sc!] = fin;
                }

                // Result Set 2: customer_payments + latest customer_payment_attempts UTR
                if (await reader.NextResultAsync(ct))
                {
                    while (await reader.ReadAsync(ct))
                    {
                        string? latestRef = reader.IsDBNull(reader.GetOrdinal("latest_transaction_reference"))
                            ? null
                            : reader.GetString("latest_transaction_reference")?.Trim();
                        string? attemptRef = reader.IsDBNull(reader.GetOrdinal("attempt_transaction_reference"))
                            ? null
                            : reader.GetString("attempt_transaction_reference")?.Trim();
                        string? utr = !string.IsNullOrWhiteSpace(latestRef) ? latestRef : attemptRef;
                        if (string.IsNullOrWhiteSpace(utr)) continue;

                        DateTime? txDate = !reader.IsDBNull(reader.GetOrdinal("latest_transaction_date"))
                            ? reader.GetDateTime("latest_transaction_date")
                            : (!reader.IsDBNull(reader.GetOrdinal("attempt_transaction_date"))
                                ? reader.GetDateTime("attempt_transaction_date")
                                : (DateTime?)null);
                        string? method = reader.IsDBNull(reader.GetOrdinal("payment_method"))
                            ? null
                            : reader.GetString("payment_method")?.Trim();

                        var info = (utr!, txDate, method);
                        if (!reader.IsDBNull(reader.GetOrdinal("sale_id")))
                        {
                            long sid = reader.GetInt64("sale_id");
                            if (!infoBySaleId.ContainsKey(sid)) infoBySaleId[sid] = info;
                        }
                        if (!reader.IsDBNull(reader.GetOrdinal("order_code")))
                        {
                            string cpOrderCode = reader.GetString("order_code").Trim();
                            if (!string.IsNullOrWhiteSpace(cpOrderCode) && !infoByCode.ContainsKey(cpOrderCode))
                                infoByCode[cpOrderCode] = info;
                        }
                    }
                }

                // Result Set 3: middleman_payments fallback reference_no
                if (await reader.NextResultAsync(ct))
                {
                    while (await reader.ReadAsync(ct))
                    {
                        string? txnId = reader.IsDBNull(reader.GetOrdinal("transaction_id")) ? null : reader.GetString("transaction_id")?.Trim();
                        string? refNo = reader.IsDBNull(reader.GetOrdinal("reference_no")) ? null : reader.GetString("reference_no")?.Trim();
                        if (string.IsNullOrWhiteSpace(txnId) || string.IsNullOrWhiteSpace(refNo) || infoByCode.ContainsKey(txnId!))
                            continue;

                        DateTime? payDate = reader.IsDBNull(reader.GetOrdinal("payment_date")) ? (DateTime?)null : reader.GetDateTime("payment_date");
                        string? mode = reader.IsDBNull(reader.GetOrdinal("payment_mode")) ? null : reader.GetString("payment_mode")?.Trim();
                        infoByCode[txnId!] = (refNo!, payDate, mode);
                    }
                }

                foreach (var order in orders)
                {
                    (string Utr, DateTime? Date, string? Method) matched = default;
                    bool found = infoBySaleId.TryGetValue(order.OrderId, out matched);

                    if (!found && !string.IsNullOrWhiteSpace(order.OrderCode))
                    {
                        found = infoByCode.TryGetValue(order.OrderCode.Trim(), out matched);
                    }

                    if (!found && vpCodeBySaleId.TryGetValue(order.OrderId, out var codes))
                    {
                        if (!string.IsNullOrWhiteSpace(codes.OrderCode))
                            found = infoByCode.TryGetValue(codes.OrderCode.Trim(), out matched);
                        if (!found && !string.IsNullOrWhiteSpace(codes.SaleCode))
                            found = infoByCode.TryGetValue(codes.SaleCode.Trim(), out matched);
                    }

                    if (found && !string.IsNullOrWhiteSpace(matched.Utr))
                    {
                        order.UtrNumber = matched.Utr;
                        order.TransactionReference = matched.Utr;
                        order.TransactionDate ??= matched.Date;

                        if (order is MiddlemanIncomingCustomerOrderDetailDto detailDto &&
                            string.IsNullOrWhiteSpace(detailDto.PaymentMethod) &&
                            !string.IsNullOrWhiteSpace(matched.Method))
                        {
                            detailDto.PaymentMethod = matched.Method;
                        }
                    }

                    bool isCancelledOrRejected =
                        string.Equals(order.OrderStatus, "Rejected", StringComparison.OrdinalIgnoreCase) ||
                        string.Equals(order.OrderStatus, "Cancelled", StringComparison.OrdinalIgnoreCase);

                    if (isCancelledOrRejected)
                    {
                        order.DueAmount = 0m;
                        order.PaymentStatus = "Cancelled";
                    }
                    else
                    {
                        (decimal AmountReceived, string? PaymentStatus, string? OrderStatus) fin = default;
                        bool hasFin = vpFinancialBySaleId.TryGetValue(order.OrderId, out fin);
                        if (!hasFin && !string.IsNullOrWhiteSpace(order.OrderCode))
                        {
                            hasFin = vpFinancialByCode.TryGetValue(order.OrderCode.Trim(), out fin);
                        }

                        if (hasFin)
                        {
                            decimal resolvedPaid = order.TotalAmount > 0m
                                ? Math.Min(order.TotalAmount, Math.Max(order.PaidAmount, fin.AmountReceived))
                                : Math.Max(order.PaidAmount, fin.AmountReceived);

                            if (resolvedPaid <= 0m &&
                                string.Equals(fin.PaymentStatus, "Paid", StringComparison.OrdinalIgnoreCase) &&
                                order.TotalAmount > 0m)
                            {
                                resolvedPaid = order.TotalAmount;
                            }

                            order.PaidAmount = resolvedPaid;
                            order.DueAmount = Math.Max(0m, order.TotalAmount - resolvedPaid);

                            if (!string.IsNullOrWhiteSpace(fin.PaymentStatus))
                            {
                                order.PaymentStatus = fin.PaymentStatus.Trim();
                            }
                        }
                        else if (order.DueAmount <= 0m && order.TotalAmount > 0m && order.PaidAmount < order.TotalAmount)
                        {
                            order.DueAmount = Math.Max(0m, order.TotalAmount - order.PaidAmount);
                        }
                    }
                }
            }
            catch
            {
                // Non-blocking enrichment; never break order retrieval
            }
        }
        private async Task TryNotifyCustomerMiddlemanOrderAsync(string orderId, string status, CancellationToken ct)
        {
            if (string.IsNullOrWhiteSpace(orderId)) return;
            try
            {
                var connStr = GetDefaultConnectionString();
                var notifRepo = HttpContext.RequestServices.GetService<ICustomerNotificationRepository>();
                if (string.IsNullOrWhiteSpace(connStr) || notifRepo == null) return;

                long customerUserId = 0;
                string? orderCode = null;

                await using (var conn = new MySqlConnector.MySqlConnection(connStr))
                {
                    await conn.OpenAsync(ct);
                    await using var cmd = new MySqlConnector.MySqlCommand(
                        "CALL sp_mc_order_notification_target_get(@p_order_id);", conn);
                    cmd.Parameters.AddWithValue("@p_order_id", orderId.Trim());

                    await using var reader = await cmd.ExecuteReaderAsync(ct);
                    if (await reader.ReadAsync(ct) && !reader.IsDBNull(reader.GetOrdinal("customer_user_id")))
                    {
                        customerUserId = reader.GetInt64("customer_user_id");
                        orderCode = reader.IsDBNull(reader.GetOrdinal("order_code")) ? orderId.Trim() : reader.GetString("order_code");
                    }
                }

                if (customerUserId <= 0 || string.IsNullOrWhiteSpace(orderCode)) return;

                await notifRepo.AddAsync(new AgriPurchaseBilling.Domain.Entities.CustomerNotification
                {
                    CustomerUserId = customerUserId,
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
        private async Task<(long? OrderId, string? OrderCode, long? PartyId, string? OrderStatus)> ResolveAuthorizedTransportOrderAsync(
            IncomingOrderSource source,
            long middlemanUserId,
            string orderId,
            CancellationToken ct)
        {
            if (source == IncomingOrderSource.Vendor)
            {
                var detail = await _service.GetVendorOrderByIdAsync(middlemanUserId, orderId, ct);
                if (detail.StatusCode != 200 || detail.Response?.Data == null)
                    return (null, null, null, null);
                var d = detail.Response.Data;
                return (d.OrderId, d.OrderCode, d.VendorId, d.OrderStatus);
            }
            else
            {
                var detail = await _service.GetCustomerOrderByIdAsync(middlemanUserId, orderId, ct);
                if (detail.StatusCode != 200 || detail.Response?.Data == null)
                    return (null, null, null, null);
                var d = detail.Response.Data;
                return (d.OrderId, d.OrderCode, d.CustomerId, d.OrderStatus);
            }
        }

        private string? GetDefaultConnectionString() =>
            HttpContext.RequestServices.GetService<Microsoft.Extensions.Configuration.IConfiguration>()?.GetSection("ConnectionStrings")["DefaultConnection"];

        private static string GetOrderNotFoundMessage(IncomingOrderSource source) =>
            source == IncomingOrderSource.Vendor
                ? "Vendor order not found or unauthorized."
                : "Customer order not found or unauthorized.";

        public sealed class MiddlemanRejectPaymentAttemptRequest
        {
            public string? Reason { get; set; }
        }

        private IActionResult MapPaymentSpException(MySqlConnector.MySqlException ex)
        {
            var raw = ex.Message ?? "Unable to process payment request.";
            if (raw.StartsWith("404|", StringComparison.Ordinal))
                return NotFound(ApiResponse<object>.Fail(raw.Substring(4)));
            if (raw.StartsWith("409|", StringComparison.Ordinal))
                return Conflict(ApiResponse<object>.Fail(raw.Substring(4)));
            if (raw.StartsWith("400|", StringComparison.Ordinal))
                return BadRequest(ApiResponse<object>.Fail(raw.Substring(4)));
            return BadRequest(ApiResponse<object>.Fail(raw));
        }

        /// <summary>
        /// Retrieves Customer payment summary and UTR attempt history for a Middleman incoming customer order
        /// via transactional stored procedure sp_mc_order_payments_get.
        /// </summary>
        [HttpGet("customer/{orderId}/payments")]
        [EndpointSummary("Get customer payment summary and UTR verification attempts for a Middleman customer order")]
        [ProducesResponseType(typeof(ApiResponse<object>), StatusCodes.Status200OK)]
        [ProducesResponseType(typeof(ApiResponse<object>), StatusCodes.Status404NotFound)]
        [ProducesResponseType(StatusCodes.Status401Unauthorized)]
        [ProducesResponseType(StatusCodes.Status403Forbidden)]
        public async Task<IActionResult> GetCustomerOrderPayments(
            [FromRoute] string orderId,
            CancellationToken ct)
        {
            if (!TryGetAuthenticatedMiddlemanUserId(out long middlemanUserId))
                return Unauthorized(ApiResponse<object>.Fail("Invalid or missing middleman authentication claim."));

            var connStr = GetDefaultConnectionString();
            if (string.IsNullOrWhiteSpace(connStr))
                return StatusCode(500, ApiResponse<object>.Fail("Database connection string is not configured."));

            try
            {
                await using var conn = new MySqlConnector.MySqlConnection(connStr);
                await conn.OpenAsync(ct);

                await using var cmd = new MySqlConnector.MySqlCommand(
                    "CALL sp_mc_order_payments_get(@p_mm, @p_order_id);", conn);
                cmd.Parameters.AddWithValue("@p_mm", middlemanUserId);
                cmd.Parameters.AddWithValue("@p_order_id", (orderId ?? string.Empty).Trim());

                await using var reader = await cmd.ExecuteReaderAsync(ct);
                if (!await reader.ReadAsync(ct))
                    return NotFound(ApiResponse<object>.Fail("Customer order not found or unauthorized."));

                long resolvedOrderId = reader.GetInt64("order_id");
                string resolvedOrderCode = reader.IsDBNull(reader.GetOrdinal("order_code")) ? string.Empty : reader.GetString("order_code");
                decimal orderTotal = reader.GetDecimal("order_total");
                decimal verifiedPaidAmount = reader.GetDecimal("verified_paid_amount");
                decimal pendingVerificationAmount = reader.GetDecimal("pending_verification_amount");
                decimal remainingBalance = reader.GetDecimal("remaining_balance");
                decimal availableToPay = Math.Max(0m, orderTotal - verifiedPaidAmount - pendingVerificationAmount);
                for (int i = 0; i < reader.FieldCount; i++)
                {
                    if (string.Equals(reader.GetName(i), "available_to_pay", StringComparison.OrdinalIgnoreCase) && !reader.IsDBNull(i))
                    {
                        availableToPay = reader.GetDecimal(i);
                        break;
                    }
                }
                string paymentMode = reader.IsDBNull(reader.GetOrdinal("payment_mode")) ? "Full" : reader.GetString("payment_mode");
                string paymentStatus = reader.IsDBNull(reader.GetOrdinal("payment_status")) ? "Unpaid" : reader.GetString("payment_status");

                var attempts = new List<object>();
                if (await reader.NextResultAsync(ct))
                {
                    while (await reader.ReadAsync(ct))
                    {
                        attempts.Add(new
                        {
                            id = reader.GetInt64("id"),
                            attemptNumber = reader.GetInt32("attempt_number"),
                            paymentMethod = reader.IsDBNull(reader.GetOrdinal("payment_method")) ? string.Empty : reader.GetString("payment_method"),
                            amount = reader.GetDecimal("amount"),
                            transactionReference = reader.IsDBNull(reader.GetOrdinal("transaction_reference")) ? null : reader.GetString("transaction_reference"),
                            transactionDate = reader.IsDBNull(reader.GetOrdinal("transaction_date")) ? (DateTime?)null : reader.GetDateTime("transaction_date"),
                            attemptStatus = reader.IsDBNull(reader.GetOrdinal("attempt_status")) ? string.Empty : reader.GetString("attempt_status"),
                            rejectionReason = reader.IsDBNull(reader.GetOrdinal("rejection_reason")) ? null : reader.GetString("rejection_reason"),
                            submittedAt = reader.GetDateTime("submitted_at"),
                            reviewedAt = reader.IsDBNull(reader.GetOrdinal("reviewed_at")) ? (DateTime?)null : reader.GetDateTime("reviewed_at"),
                        });
                    }
                }

                return Ok(ApiResponse<object>.Ok(new
                {
                    orderId = resolvedOrderId,
                    orderCode = resolvedOrderCode,
                    orderTotal,
                    verifiedPaidAmount,
                    pendingVerificationAmount,
                    remainingBalance,
                    availableToPay,
                    paymentMode,
                    paymentStatus,
                    attempts
                }, "Customer payment details retrieved."));
            }
            catch (MySqlConnector.MySqlException ex) when (ex.Number == 1644)
            {
                return MapPaymentSpException(ex);
            }
            catch (Exception ex)
            {
                return StatusCode(500, ApiResponse<object>.Fail(ex.InnerException?.Message ?? ex.Message));
            }
        }

        /// <summary>
        /// Atomically verifies a customer UTR payment attempt via sp_mc_order_payment_attempt_verify.
        /// Synchronizes customer_payment_attempts, customer_payments, vp_sales, middleman_ledger, and vm_centralized_transactions.
        /// </summary>
        [HttpPost("customer/{orderId}/payments/{attemptId:long}/verify")]
        [EndpointSummary("Verify a pending customer UTR payment attempt for a Middleman customer order")]
        [ProducesResponseType(typeof(ApiResponse<object>), StatusCodes.Status200OK)]
        [ProducesResponseType(typeof(ApiResponse<object>), StatusCodes.Status400BadRequest)]
        [ProducesResponseType(typeof(ApiResponse<object>), StatusCodes.Status404NotFound)]
        [ProducesResponseType(StatusCodes.Status401Unauthorized)]
        [ProducesResponseType(StatusCodes.Status403Forbidden)]
        public async Task<IActionResult> VerifyCustomerPaymentAttempt(
            [FromRoute] string orderId,
            [FromRoute] long attemptId,
            CancellationToken ct)
        {
            if (!TryGetAuthenticatedMiddlemanUserId(out long middlemanUserId))
                return Unauthorized(ApiResponse<object>.Fail("Invalid or missing middleman authentication claim."));

            var connStr = GetDefaultConnectionString();
            if (string.IsNullOrWhiteSpace(connStr))
                return StatusCode(500, ApiResponse<object>.Fail("Database connection string is not configured."));

            try
            {
                long resolvedAttemptId;
                string attemptStatus;
                string paymentStatus;
                decimal verifiedPaidAmount;
                decimal pendingVerificationAmount = 0m;
                decimal remainingBalance;
                decimal availableToPay = 0m;
                bool alreadyVerified;
                long? customerUserId;
                string? orderCode;
                string? trRef;
                decimal effectiveAmount;

                await using (var conn = new MySqlConnector.MySqlConnection(connStr))
                {
                    await conn.OpenAsync(ct);

                    await using var cmd = new MySqlConnector.MySqlCommand(
                        "CALL sp_mc_order_payment_attempt_verify(@p_mm, @p_order_id, @p_attempt_id);", conn);
                    cmd.Parameters.AddWithValue("@p_mm", middlemanUserId);
                    cmd.Parameters.AddWithValue("@p_order_id", (orderId ?? string.Empty).Trim());
                    cmd.Parameters.AddWithValue("@p_attempt_id", attemptId);

                    await using var reader = await cmd.ExecuteReaderAsync(ct);
                    if (!await reader.ReadAsync(ct))
                        return StatusCode(500, ApiResponse<object>.Fail("Failed to verify payment attempt."));

                    resolvedAttemptId = reader.GetInt64("attempt_id");
                    attemptStatus = reader.GetString("attempt_status");
                    paymentStatus = reader.GetString("payment_status");
                    verifiedPaidAmount = reader.GetDecimal("verified_paid_amount");
                    remainingBalance = reader.GetDecimal("remaining_balance");
                    for (int i = 0; i < reader.FieldCount; i++)
                    {
                        var col = reader.GetName(i);
                        if (string.Equals(col, "pending_verification_amount", StringComparison.OrdinalIgnoreCase) && !reader.IsDBNull(i))
                            pendingVerificationAmount = reader.GetDecimal(i);
                        else if (string.Equals(col, "available_to_pay", StringComparison.OrdinalIgnoreCase) && !reader.IsDBNull(i))
                            availableToPay = reader.GetDecimal(i);
                    }
                    alreadyVerified = reader.GetInt32("already_verified") != 0;
                    customerUserId = reader.IsDBNull(reader.GetOrdinal("customer_user_id")) ? (long?)null : reader.GetInt64("customer_user_id");
                    orderCode = reader.IsDBNull(reader.GetOrdinal("order_code")) ? null : reader.GetString("order_code");
                    trRef = reader.IsDBNull(reader.GetOrdinal("transaction_reference")) ? null : reader.GetString("transaction_reference");
                    effectiveAmount = reader.GetDecimal("effective_amount");
                }

                if (!alreadyVerified && customerUserId.HasValue && customerUserId.Value > 0 && !string.IsNullOrWhiteSpace(orderCode))
                {
                    await TryNotifyCustomerMiddlemanPaymentAsync(
                        customerUserId.Value,
                        orderCode!,
                        verified: true,
                        trRef,
                        effectiveAmount,
                        reason: null,
                        ct);
                }

                return Ok(ApiResponse<object>.Ok(new
                {
                    attemptId = resolvedAttemptId,
                    attemptStatus,
                    paymentStatus,
                    verifiedPaidAmount,
                    pendingVerificationAmount,
                    remainingBalance,
                    availableToPay,
                    alreadyVerified
                }, alreadyVerified ? "Payment already verified." : "Payment verified successfully."));
            }
            catch (MySqlConnector.MySqlException ex) when (ex.Number == 1644)
            {
                return MapPaymentSpException(ex);
            }
            catch (Exception ex)
            {
                return StatusCode(500, ApiResponse<object>.Fail(ex.InnerException?.Message ?? ex.Message));
            }
        }

        /// <summary>
        /// Atomically rejects a pending customer UTR payment attempt via sp_mc_order_payment_attempt_reject.
        /// Synchronizes customer_payment_attempts, customer_payments, vp_sales, middleman_ledger, and vm_centralized_transactions.
        /// </summary>
        [HttpPost("customer/{orderId}/payments/{attemptId:long}/reject")]
        [EndpointSummary("Reject a pending customer UTR payment attempt for a Middleman customer order")]
        [ProducesResponseType(typeof(ApiResponse<object>), StatusCodes.Status200OK)]
        [ProducesResponseType(typeof(ApiResponse<object>), StatusCodes.Status400BadRequest)]
        [ProducesResponseType(typeof(ApiResponse<object>), StatusCodes.Status404NotFound)]
        [ProducesResponseType(StatusCodes.Status401Unauthorized)]
        [ProducesResponseType(StatusCodes.Status403Forbidden)]
        public async Task<IActionResult> RejectCustomerPaymentAttempt(
            [FromRoute] string orderId,
            [FromRoute] long attemptId,
            [FromBody] MiddlemanRejectPaymentAttemptRequest? request,
            CancellationToken ct)
        {
            if (!TryGetAuthenticatedMiddlemanUserId(out long middlemanUserId))
                return Unauthorized(ApiResponse<object>.Fail("Invalid or missing middleman authentication claim."));

            var connStr = GetDefaultConnectionString();
            if (string.IsNullOrWhiteSpace(connStr))
                return StatusCode(500, ApiResponse<object>.Fail("Database connection string is not configured."));

            string cleanReason = string.IsNullOrWhiteSpace(request?.Reason)
                ? "Rejected by middleman"
                : request!.Reason!.Trim();
            if (cleanReason.Length > 500)
                cleanReason = cleanReason.Substring(0, 500);

            try
            {
                long resolvedAttemptId;
                string attemptStatus;
                string paymentStatus;
                decimal verifiedPaidAmount;
                decimal pendingVerificationAmount = 0m;
                decimal remainingBalance;
                decimal availableToPay = 0m;
                long? customerUserId;
                string? orderCode;
                string? trRef;
                decimal effectiveAmount;

                await using (var conn = new MySqlConnector.MySqlConnection(connStr))
                {
                    await conn.OpenAsync(ct);

                    await using var cmd = new MySqlConnector.MySqlCommand(
                        "CALL sp_mc_order_payment_attempt_reject(@p_mm, @p_order_id, @p_attempt_id, @p_reason);", conn);
                    cmd.Parameters.AddWithValue("@p_mm", middlemanUserId);
                    cmd.Parameters.AddWithValue("@p_order_id", (orderId ?? string.Empty).Trim());
                    cmd.Parameters.AddWithValue("@p_attempt_id", attemptId);
                    cmd.Parameters.AddWithValue("@p_reason", cleanReason);

                    await using var reader = await cmd.ExecuteReaderAsync(ct);
                    if (!await reader.ReadAsync(ct))
                        return StatusCode(500, ApiResponse<object>.Fail("Failed to reject payment attempt."));

                    resolvedAttemptId = reader.GetInt64("attempt_id");
                    attemptStatus = reader.GetString("attempt_status");
                    paymentStatus = reader.GetString("payment_status");
                    verifiedPaidAmount = reader.GetDecimal("verified_paid_amount");
                    remainingBalance = reader.GetDecimal("remaining_balance");
                    for (int i = 0; i < reader.FieldCount; i++)
                    {
                        var col = reader.GetName(i);
                        if (string.Equals(col, "pending_verification_amount", StringComparison.OrdinalIgnoreCase) && !reader.IsDBNull(i))
                            pendingVerificationAmount = reader.GetDecimal(i);
                        else if (string.Equals(col, "available_to_pay", StringComparison.OrdinalIgnoreCase) && !reader.IsDBNull(i))
                            availableToPay = reader.GetDecimal(i);
                    }
                    customerUserId = reader.IsDBNull(reader.GetOrdinal("customer_user_id")) ? (long?)null : reader.GetInt64("customer_user_id");
                    orderCode = reader.IsDBNull(reader.GetOrdinal("order_code")) ? null : reader.GetString("order_code");
                    trRef = reader.IsDBNull(reader.GetOrdinal("transaction_reference")) ? null : reader.GetString("transaction_reference");
                    effectiveAmount = reader.GetDecimal("effective_amount");
                }

                if (customerUserId.HasValue && customerUserId.Value > 0 && !string.IsNullOrWhiteSpace(orderCode))
                {
                    await TryNotifyCustomerMiddlemanPaymentAsync(
                        customerUserId.Value,
                        orderCode!,
                        verified: false,
                        trRef,
                        effectiveAmount,
                        reason: cleanReason,
                        ct);
                }

                return Ok(ApiResponse<object>.Ok(new
                {
                    attemptId = resolvedAttemptId,
                    attemptStatus,
                    paymentStatus,
                    verifiedPaidAmount,
                    pendingVerificationAmount,
                    remainingBalance,
                    availableToPay,
                    alreadyVerified = false
                }, "Payment attempt rejected."));
            }
            catch (MySqlConnector.MySqlException ex) when (ex.Number == 1644)
            {
                return MapPaymentSpException(ex);
            }
            catch (Exception ex)
            {
                return StatusCode(500, ApiResponse<object>.Fail(ex.InnerException?.Message ?? ex.Message));
            }
        }

        [HttpGet("vendor/{orderId}/payments")]
        [EndpointSummary("Get vendor payment summary and UTR verification attempts for a Middleman vendor order")]
        public async Task<IActionResult> GetVendorOrderPayments([FromRoute] string orderId, CancellationToken ct)
        {
            if (!TryGetAuthenticatedMiddlemanUserId(out long middlemanUserId))
                return Unauthorized(ApiResponse<object>.Fail("Invalid or missing middleman authentication claim."));
            var connStr = GetDefaultConnectionString();
            if (string.IsNullOrWhiteSpace(connStr))
                return StatusCode(500, ApiResponse<object>.Fail("Database connection string is not configured."));

            try
            {
                await using var conn = new MySqlConnector.MySqlConnection(connStr);
                await conn.OpenAsync(ct);
                await using var cmd = new MySqlConnector.MySqlCommand("CALL sp_mv_order_payments_get(@p_mm, @p_order_id);", conn);
                cmd.Parameters.AddWithValue("@p_mm", middlemanUserId);
                cmd.Parameters.AddWithValue("@p_order_id", (orderId ?? string.Empty).Trim());

                await using var reader = await cmd.ExecuteReaderAsync(ct);
                if (!await reader.ReadAsync(ct))
                    return NotFound(ApiResponse<object>.Fail("Vendor order not found or unauthorized."));

                var vendorName = reader.IsDBNull(reader.GetOrdinal("vendor_name")) ? "Vendor" : reader.GetString("vendor_name");
                var payloadOrderId = reader.GetInt64("order_id");
                var payloadOrderCode = reader.IsDBNull(reader.GetOrdinal("order_code")) ? string.Empty : reader.GetString("order_code");
                var orderTotal = reader.GetDecimal("order_total");
                var verifiedPaidAmount = reader.GetDecimal("verified_paid_amount");
                var pendingVerificationAmount = reader.GetDecimal("pending_verification_amount");
                var remainingBalance = reader.GetDecimal("remaining_balance");
                var availableToPay = reader.GetDecimal("available_to_pay");
                var paymentMode = reader.IsDBNull(reader.GetOrdinal("payment_mode")) ? "Full" : reader.GetString("payment_mode");
                var paymentStatus = reader.IsDBNull(reader.GetOrdinal("payment_status")) ? "Unpaid" : reader.GetString("payment_status");

                var attempts = new List<object>();
                if (await reader.NextResultAsync(ct))
                {
                    while (await reader.ReadAsync(ct))
                    {
                        attempts.Add(new
                        {
                            id = reader.GetInt64("id"),
                            attemptNumber = reader.GetInt32("attempt_number"),
                            paymentMethod = reader.IsDBNull(reader.GetOrdinal("payment_method")) ? string.Empty : reader.GetString("payment_method"),
                            amount = reader.GetDecimal("amount"),
                            transactionReference = reader.IsDBNull(reader.GetOrdinal("transaction_reference")) ? null : reader.GetString("transaction_reference"),
                            transactionDate = reader.IsDBNull(reader.GetOrdinal("transaction_date")) ? (DateTime?)null : reader.GetDateTime("transaction_date"),
                            attemptStatus = reader.IsDBNull(reader.GetOrdinal("attempt_status")) ? string.Empty : reader.GetString("attempt_status"),
                            rejectionReason = reader.IsDBNull(reader.GetOrdinal("rejection_reason")) ? null : reader.GetString("rejection_reason"),
                            submittedAt = reader.IsDBNull(reader.GetOrdinal("submitted_at")) ? (DateTime?)null : reader.GetDateTime("submitted_at"),
                            reviewedAt = reader.IsDBNull(reader.GetOrdinal("reviewed_at")) ? (DateTime?)null : reader.GetDateTime("reviewed_at"),
                            vendorName = reader.IsDBNull(reader.GetOrdinal("vendor_name")) ? vendorName : reader.GetString("vendor_name"),
                        });
                    }
                }

                return Ok(ApiResponse<object>.Ok(new
                {
                    orderId = payloadOrderId,
                    orderCode = payloadOrderCode,
                    vendorName,
                    orderTotal,
                    verifiedPaidAmount,
                    pendingVerificationAmount,
                    remainingBalance,
                    availableToPay,
                    paymentMode,
                    paymentStatus,
                    attempts
                }, "Vendor payment details retrieved."));
            }
            catch (MySqlConnector.MySqlException ex) when (ex.Number == 1644) { return MapPaymentSpException(ex); }
            catch (Exception ex) { return StatusCode(500, ApiResponse<object>.Fail(ex.InnerException?.Message ?? ex.Message)); }
        }

        [HttpPost("vendor/{orderId}/payments/{attemptId:long}/verify")]
        [EndpointSummary("Verify a pending vendor UTR payment attempt for a Middleman vendor order")]
        public async Task<IActionResult> VerifyVendorPaymentAttempt([FromRoute] string orderId, [FromRoute] long attemptId, CancellationToken ct)
        {
            if (!TryGetAuthenticatedMiddlemanUserId(out long middlemanUserId))
                return Unauthorized(ApiResponse<object>.Fail("Invalid or missing middleman authentication claim."));
            var connStr = GetDefaultConnectionString();
            if (string.IsNullOrWhiteSpace(connStr))
                return StatusCode(500, ApiResponse<object>.Fail("Database connection string is not configured."));

            try
            {
                await using var conn = new MySqlConnector.MySqlConnection(connStr);
                await conn.OpenAsync(ct);
                await using var cmd = new MySqlConnector.MySqlCommand("CALL sp_mv_order_payment_attempt_verify(@p_mm, @p_order_id, @p_attempt_id);", conn);
                cmd.Parameters.AddWithValue("@p_mm", middlemanUserId);
                cmd.Parameters.AddWithValue("@p_order_id", (orderId ?? string.Empty).Trim());
                cmd.Parameters.AddWithValue("@p_attempt_id", attemptId);
                await using var reader = await cmd.ExecuteReaderAsync(ct);
                if (!await reader.ReadAsync(ct))
                    return StatusCode(500, ApiResponse<object>.Fail("Failed to verify payment attempt."));
                bool alreadyVerified = reader.GetInt32("already_verified") != 0;
                return Ok(ApiResponse<object>.Ok(new
                {
                    attemptId = reader.GetInt64("attempt_id"),
                    attemptStatus = reader.GetString("attempt_status"),
                    paymentStatus = reader.GetString("payment_status"),
                    verifiedPaidAmount = reader.GetDecimal("verified_paid_amount"),
                    pendingVerificationAmount = reader.GetDecimal("pending_verification_amount"),
                    remainingBalance = reader.GetDecimal("remaining_balance"),
                    availableToPay = reader.GetDecimal("available_to_pay"),
                    alreadyVerified
                }, alreadyVerified ? "Payment already verified." : "Payment verified successfully."));
            }
            catch (MySqlConnector.MySqlException ex) when (ex.Number == 1644) { return MapPaymentSpException(ex); }
            catch (Exception ex) { return StatusCode(500, ApiResponse<object>.Fail(ex.InnerException?.Message ?? ex.Message)); }
        }

        [HttpPost("vendor/{orderId}/payments/{attemptId:long}/reject")]
        [EndpointSummary("Reject a pending vendor UTR payment attempt for a Middleman vendor order")]
        public async Task<IActionResult> RejectVendorPaymentAttempt([FromRoute] string orderId, [FromRoute] long attemptId, [FromBody] MiddlemanRejectPaymentAttemptRequest? request, CancellationToken ct)
        {
            if (!TryGetAuthenticatedMiddlemanUserId(out long middlemanUserId))
                return Unauthorized(ApiResponse<object>.Fail("Invalid or missing middleman authentication claim."));
            var connStr = GetDefaultConnectionString();
            if (string.IsNullOrWhiteSpace(connStr))
                return StatusCode(500, ApiResponse<object>.Fail("Database connection string is not configured."));
            string cleanReason = string.IsNullOrWhiteSpace(request?.Reason) ? "Rejected by middleman" : request!.Reason!.Trim();
            if (cleanReason.Length > 500) cleanReason = cleanReason.Substring(0, 500);

            try
            {
                await using var conn = new MySqlConnector.MySqlConnection(connStr);
                await conn.OpenAsync(ct);
                await using var cmd = new MySqlConnector.MySqlCommand("CALL sp_mv_order_payment_attempt_reject(@p_mm, @p_order_id, @p_attempt_id, @p_reason);", conn);
                cmd.Parameters.AddWithValue("@p_mm", middlemanUserId);
                cmd.Parameters.AddWithValue("@p_order_id", (orderId ?? string.Empty).Trim());
                cmd.Parameters.AddWithValue("@p_attempt_id", attemptId);
                cmd.Parameters.AddWithValue("@p_reason", cleanReason);
                await using var reader = await cmd.ExecuteReaderAsync(ct);
                if (!await reader.ReadAsync(ct))
                    return StatusCode(500, ApiResponse<object>.Fail("Failed to reject payment attempt."));
                return Ok(ApiResponse<object>.Ok(new
                {
                    attemptId = reader.GetInt64("attempt_id"),
                    attemptStatus = reader.GetString("attempt_status"),
                    paymentStatus = reader.GetString("payment_status"),
                    verifiedPaidAmount = reader.GetDecimal("verified_paid_amount"),
                    pendingVerificationAmount = reader.GetDecimal("pending_verification_amount"),
                    remainingBalance = reader.GetDecimal("remaining_balance"),
                    availableToPay = reader.GetDecimal("available_to_pay"),
                    alreadyVerified = false
                }, "Payment attempt rejected."));
            }
            catch (MySqlConnector.MySqlException ex) when (ex.Number == 1644) { return MapPaymentSpException(ex); }
            catch (Exception ex) { return StatusCode(500, ApiResponse<object>.Fail(ex.InnerException?.Message ?? ex.Message)); }
        }

        private async Task TryNotifyCustomerMiddlemanPaymentAsync(
            long customerUserId,
            string orderCode,
            bool verified,
            string? utr,
            decimal amount,
            string? reason,
            CancellationToken ct)
        {
            try
            {
                var notifRepo = HttpContext.RequestServices.GetService<ICustomerNotificationRepository>();
                if (notifRepo == null) return;

                string utrSuffix = string.IsNullOrWhiteSpace(utr) ? string.Empty : $" (UTR: {utr.Trim()})";
                string title = verified
                    ? $"Payment Verified – {orderCode}"
                    : $"Payment Rejected – {orderCode}";
                string message = verified
                    ? $"Your payment of Rs. {amount:N2}{utrSuffix} for order {orderCode} has been verified by the middleman."
                    : $"Your payment{utrSuffix} for order {orderCode} was rejected by the middleman. Reason: {reason}";

                await notifRepo.AddAsync(new AgriPurchaseBilling.Domain.Entities.CustomerNotification
                {
                    CustomerUserId = customerUserId,
                    Title = title,
                    Message = message,
                    Type = "Payment",
                    Priority = verified ? "Medium" : "High",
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

        [HttpGet("{source}/{orderId}/dispatch")]
        [EndpointSummary("Get transport and dispatch details for an incoming order (vendor | customer)")]
        public async Task<IActionResult> GetOrderDispatch(
            [FromRoute] string source,
            [FromRoute] string orderId,
            CancellationToken ct)
        {
            if (!TryGetAuthenticatedMiddlemanUserId(out long middlemanUserId))
                return Unauthorized(ApiResponse<object>.Fail("Invalid or missing middleman authentication claim."));

            if (!TryParseSource(source, out var parsedSource))
                return BadRequest(ApiResponse<object>.Fail("Invalid order source. Allowed values are: vendor, customer."));

            var (resolvedId, _, _, _) = await ResolveAuthorizedTransportOrderAsync(parsedSource, middlemanUserId, orderId, ct);
            if (!resolvedId.HasValue)
                return NotFound(ApiResponse<object>.Fail(GetOrderNotFoundMessage(parsedSource)));

            var connStr = GetDefaultConnectionString();
            if (string.IsNullOrWhiteSpace(connStr))
                return StatusCode(500, ApiResponse<object>.Fail("Database connection string is not configured."));

            await using var conn = new MySqlConnector.MySqlConnection(connStr);
            await conn.OpenAsync(ct);

            var sql = parsedSource == IncomingOrderSource.Vendor
                ? "CALL sp_mv_order_dispatch_get(@p_mm, @p_pid);"
                : "CALL sp_mc_order_dispatch_get(@p_mm, @p_sid);";
            var idParam = parsedSource == IncomingOrderSource.Vendor ? "@p_pid" : "@p_sid";

            await using var cmd = new MySqlConnector.MySqlCommand(sql, conn);
            cmd.Parameters.AddWithValue("@p_mm", middlemanUserId);
            cmd.Parameters.AddWithValue(idParam, resolvedId.Value);
            await using var reader = await cmd.ExecuteReaderAsync(ct);
            if (!await reader.ReadAsync(ct))
                return Ok(ApiResponse<object?>.Ok(null, "No transport details added yet."));

            var baseDto = ReadMvDispatchDto(reader);
            var sessionId = reader.IsDBNull(reader.GetOrdinal("tracking_session_id")) ? null : reader.GetString("tracking_session_id");
            await reader.CloseAsync();

            var (destAddr, destLat, destLng) = await ResolveDestinationAsync(conn, parsedSource, middlemanUserId, resolvedId.Value, ct);
            var routePoints = await LoadRoutePointsAsync(conn, parsedSource, resolvedId.Value, sessionId, ct);

            return Ok(ApiResponse<object>.Ok(new
            {
                id = (long)baseDto.GetType().GetProperty("id")!.GetValue(baseDto)!,
                purchaseId = (long)baseDto.GetType().GetProperty("purchaseId")!.GetValue(baseDto)!,
                purchaseCode = (string?)baseDto.GetType().GetProperty("purchaseCode")!.GetValue(baseDto),
                middlemanUserId = (long)baseDto.GetType().GetProperty("middlemanUserId")!.GetValue(baseDto)!,
                vendorId = (long)baseDto.GetType().GetProperty("vendorId")!.GetValue(baseDto)!,
                transporterName = (string)baseDto.GetType().GetProperty("transporterName")!.GetValue(baseDto)!,
                vehicleNumber = (string)baseDto.GetType().GetProperty("vehicleNumber")!.GetValue(baseDto)!,
                driverName = (string)baseDto.GetType().GetProperty("driverName")!.GetValue(baseDto)!,
                driverContact = (string)baseDto.GetType().GetProperty("driverContact")!.GetValue(baseDto)!,
                lrNumber = (string)baseDto.GetType().GetProperty("lrNumber")!.GetValue(baseDto)!,
                dispatchDate = (string)baseDto.GetType().GetProperty("dispatchDate")!.GetValue(baseDto)!,
                expectedDeliveryDate = (string)baseDto.GetType().GetProperty("expectedDeliveryDate")!.GetValue(baseDto)!,
                transportCharges = (decimal)baseDto.GetType().GetProperty("transportCharges")!.GetValue(baseDto)!,
                notes = (string?)baseDto.GetType().GetProperty("notes")!.GetValue(baseDto),
                shipmentStatus = (string)baseDto.GetType().GetProperty("shipmentStatus")!.GetValue(baseDto)!,
                detailsSavedAt = (DateTime?)baseDto.GetType().GetProperty("detailsSavedAt")!.GetValue(baseDto),
                dispatchedAt = (DateTime?)baseDto.GetType().GetProperty("dispatchedAt")!.GetValue(baseDto),
                deliveredAt = (DateTime?)baseDto.GetType().GetProperty("deliveredAt")!.GetValue(baseDto),
                trackingStatus = (string)baseDto.GetType().GetProperty("trackingStatus")!.GetValue(baseDto)!,
                trackingSessionId = sessionId,
                trackingStartedAt = (DateTime?)baseDto.GetType().GetProperty("trackingStartedAt")!.GetValue(baseDto),
                trackingPausedAt = (DateTime?)baseDto.GetType().GetProperty("trackingPausedAt")!.GetValue(baseDto),
                trackingStoppedAt = (DateTime?)baseDto.GetType().GetProperty("trackingStoppedAt")!.GetValue(baseDto),
                lastLatitude = (decimal?)baseDto.GetType().GetProperty("lastLatitude")!.GetValue(baseDto),
                lastLongitude = (decimal?)baseDto.GetType().GetProperty("lastLongitude")!.GetValue(baseDto),
                lastLocationAt = (DateTime?)baseDto.GetType().GetProperty("lastLocationAt")!.GetValue(baseDto),
                receivingRemarks = (string?)baseDto.GetType().GetProperty("receivingRemarks")!.GetValue(baseDto),
                deliveryAddress = destAddr,
                deliveryLatitude = destLat,
                deliveryLongitude = destLng,
                routePoints
            }, "Transport details retrieved."));
        }

        [HttpGet("{source}/{orderId}/tracking/route")]
        [EndpointSummary("Calculate live road route for a Middleman incoming order (vendor | customer)")]
        public async Task<IActionResult> GetOrderTrackingRoute(
            [FromRoute] string source,
            [FromRoute] string orderId,
            [FromQuery] decimal originLat,
            [FromQuery] decimal originLng,
            [FromQuery] decimal? destLat,
            [FromQuery] decimal? destLng,
            [FromServices] TomTomRoutingService tomtom,
            CancellationToken ct)
        {
            if (!TryGetAuthenticatedMiddlemanUserId(out long middlemanUserId))
                return Unauthorized(ApiResponse<object>.Fail("Invalid or missing middleman authentication claim."));

            if (!TryParseSource(source, out var parsedSource))
                return BadRequest(ApiResponse<object>.Fail("Invalid order source. Allowed values are: vendor, customer."));

            var (resolvedId, _, _, _) = await ResolveAuthorizedTransportOrderAsync(parsedSource, middlemanUserId, orderId, ct);
            if (!resolvedId.HasValue)
                return NotFound(ApiResponse<object>.Fail(GetOrderNotFoundMessage(parsedSource)));

            decimal? resolvedDestLat = destLat;
            decimal? resolvedDestLng = destLng;
            if (!resolvedDestLat.HasValue || !resolvedDestLng.HasValue)
            {
                var connStr = GetDefaultConnectionString();
                if (!string.IsNullOrWhiteSpace(connStr))
                {
                    await using var conn = new MySqlConnector.MySqlConnection(connStr);
                    await conn.OpenAsync(ct);
                    var (_, dLat, dLng) = await ResolveDestinationAsync(conn, parsedSource, middlemanUserId, resolvedId.Value, ct);
                    resolvedDestLat ??= dLat;
                    resolvedDestLng ??= dLng;
                }
            }

            if (!resolvedDestLat.HasValue || !resolvedDestLng.HasValue)
                return StatusCode(422, ApiResponse<object>.Fail("Delivery coordinates are unavailable for this order."));

            var outcome = await tomtom.CalculateRouteAsync(originLat, originLng, resolvedDestLat.Value, resolvedDestLng.Value, ct);
            if (outcome.Route == null)
                return StatusCode(502, ApiResponse<object>.Fail(outcome.ErrorMessage ?? "Routing service unavailable."));

            return Ok(ApiResponse<object>.Ok(outcome.Route));
        }

        [HttpPut("{source}/{orderId}/dispatch")]
        [EndpointSummary("Save or update transport and dispatch details for an accepted incoming order (vendor | customer)")]
        public async Task<IActionResult> SaveOrderDispatch(
            [FromRoute] string source,
            [FromRoute] string orderId,
            [FromBody] MvUpsertDispatchRequest request,
            CancellationToken ct)
        {
            if (!TryGetAuthenticatedMiddlemanUserId(out long middlemanUserId))
                return Unauthorized(ApiResponse<object>.Fail("Invalid or missing middleman authentication claim."));

            if (!TryParseSource(source, out var parsedSource))
                return BadRequest(ApiResponse<object>.Fail("Invalid order source. Allowed values are: vendor, customer."));

            var (resolvedId, orderCode, partyId, orderStatus) = await ResolveAuthorizedTransportOrderAsync(parsedSource, middlemanUserId, orderId, ct);
            if (!resolvedId.HasValue || (parsedSource == IncomingOrderSource.Vendor && !partyId.HasValue))
                return NotFound(ApiResponse<object>.Fail(GetOrderNotFoundMessage(parsedSource)));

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
            if (string.IsNullOrWhiteSpace(connStr))
                return StatusCode(500, ApiResponse<object>.Fail("Database connection string is not configured."));

            await using var conn = new MySqlConnector.MySqlConnection(connStr);
            await conn.OpenAsync(ct);

            var isVendor = parsedSource == IncomingOrderSource.Vendor;
            var sql = isVendor
                ? "CALL sp_mv_order_dispatch_upsert(@p_mm, @p_pid, @p_code, @p_vid, @p_transporter, @p_vehicle, @p_driver, @p_contact, @p_lr, @p_ddate, @p_edate, @p_charges, @p_notes);"
                : "CALL sp_mc_order_dispatch_upsert(@p_mm, @p_sid, @p_code, @p_cid, @p_transporter, @p_vehicle, @p_driver, @p_contact, @p_lr, @p_ddate, @p_edate, @p_charges, @p_notes);";

            await using var cmd = new MySqlConnector.MySqlCommand(sql, conn);
            cmd.Parameters.AddWithValue("@p_mm", middlemanUserId);
            cmd.Parameters.AddWithValue(isVendor ? "@p_pid" : "@p_sid", resolvedId.Value);
            cmd.Parameters.AddWithValue("@p_code", (object?)orderCode ?? DBNull.Value);
            cmd.Parameters.AddWithValue(isVendor ? "@p_vid" : "@p_cid", isVendor ? partyId!.Value : (partyId ?? 0L));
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

        [HttpPost("{source}/{orderId}/dispatch/{dispatchAction}")]
        [EndpointSummary("Update incoming order dispatch status (mark-dispatched | mark-delivered) (vendor | customer)")]
        public async Task<IActionResult> UpdateOrderDispatchStatus(
            [FromRoute] string source,
            [FromRoute] string orderId,
            [FromRoute] string dispatchAction,
            CancellationToken ct)
        {
            var normalizedAction = dispatchAction?.Trim().ToLowerInvariant();
            var (spSuffix, message) = normalizedAction switch
            {
                "mark-dispatched" => ("order_dispatch_mark_dispatched", "Order marked as Dispatched."),
                "mark-delivered" => ("order_dispatch_mark_delivered", "Order marked as Delivered."),
                _ => (string.Empty, string.Empty)
            };

            if (string.IsNullOrEmpty(spSuffix))
                return BadRequest(ApiResponse<object>.Fail("Invalid dispatch action. Allowed values are: mark-dispatched, mark-delivered."));

            return await ExecuteOrderTransportSpAsync(source, spSuffix, orderId, null, null, null, message, ct);
        }

        [HttpPost("{source}/{orderId}/tracking/{trackingAction}")]
        [EndpointSummary("Control live GPS tracking (start | pause | resume | stop) for an incoming order (vendor | customer)")]
        public async Task<IActionResult> UpdateOrderTrackingStatus(
            [FromRoute] string source,
            [FromRoute] string orderId,
            [FromRoute] string trackingAction,
            CancellationToken ct)
        {
            var normalizedAction = trackingAction?.Trim().ToLowerInvariant();
            var (spSuffix, sessionId, message) = normalizedAction switch
            {
                "start" => ("order_tracking_start", Guid.NewGuid().ToString("N"), "Live tracking started."),
                "pause" => ("order_tracking_pause", (string?)null, "Live tracking paused."),
                "resume" => ("order_tracking_resume", (string?)null, "Live tracking resumed."),
                "stop" => ("order_tracking_stop", (string?)null, "Live tracking stopped."),
                _ => (string.Empty, (string?)null, string.Empty)
            };

            if (string.IsNullOrEmpty(spSuffix))
                return BadRequest(ApiResponse<object>.Fail("Invalid tracking action. Allowed values are: start, pause, resume, stop."));

            return await ExecuteOrderTransportSpAsync(source, spSuffix, orderId, sessionId, null, null, message, ct);
        }

        [HttpPost("{source}/{orderId}/tracking/location")]
        [EndpointSummary("Push live GPS coordinates for an incoming order tracking session (vendor | customer)")]
        public async Task<IActionResult> PushOrderTrackingLocation(
            [FromRoute] string source,
            [FromRoute] string orderId,
            [FromBody] MvPushLocationRequest request,
            CancellationToken ct)
        {
            if (request.Latitude < -90m || request.Latitude > 90m || request.Longitude < -180m || request.Longitude > 180m)
                return BadRequest(ApiResponse<object>.Fail("Invalid GPS coordinates."));

            return await ExecuteOrderTransportSpAsync(source, "order_tracking_push_location", orderId, request.SessionId, request.Latitude, request.Longitude, "Location updated.", ct);
        }

        private async Task<IActionResult> ExecuteOrderTransportSpAsync(
            string source,
            string spSuffix,
            string orderId,
            string? sessionId,
            decimal? lat,
            decimal? lng,
            string successMessage,
            CancellationToken ct)
        {
            if (!TryGetAuthenticatedMiddlemanUserId(out long middlemanUserId))
                return Unauthorized(ApiResponse<object>.Fail("Invalid or missing middleman authentication claim."));

            if (!TryParseSource(source, out var parsedSource))
                return BadRequest(ApiResponse<object>.Fail("Invalid order source. Allowed values are: vendor, customer."));

            var (resolvedId, _, _, orderStatus) = await ResolveAuthorizedTransportOrderAsync(parsedSource, middlemanUserId, orderId, ct);
            if (!resolvedId.HasValue)
                return NotFound(ApiResponse<object>.Fail(GetOrderNotFoundMessage(parsedSource)));

            if (!string.Equals(orderStatus, "Accepted", StringComparison.OrdinalIgnoreCase))
                return BadRequest(ApiResponse<object>.Fail("Order must be accepted first."));

            var connStr = GetDefaultConnectionString();
            if (string.IsNullOrWhiteSpace(connStr))
                return StatusCode(500, ApiResponse<object>.Fail("Database connection string is not configured."));

            await using var conn = new MySqlConnector.MySqlConnection(connStr);
            await conn.OpenAsync(ct);

            var isVendor = parsedSource == IncomingOrderSource.Vendor;
            var spName = (isVendor ? "sp_mv_" : "sp_mc_") + spSuffix;
            var idParam = isVendor ? "@p_pid" : "@p_sid";
            var sessParam = isVendor ? "@p_sid" : "@p_sess";

            var sql = spSuffix switch
            {
                "order_tracking_start" => $"CALL {spName}(@p_mm, {idParam}, {sessParam});",
                "order_tracking_push_location" => $"CALL {spName}(@p_mm, {idParam}, {sessParam}, @p_lat, @p_lng);",
                _ => $"CALL {spName}(@p_mm, {idParam});"
            };

            await using var cmd = new MySqlConnector.MySqlCommand(sql, conn);
            cmd.Parameters.AddWithValue("@p_mm", middlemanUserId);
            cmd.Parameters.AddWithValue(idParam, resolvedId.Value);
            if (spSuffix is "order_tracking_start" or "order_tracking_push_location")
                cmd.Parameters.AddWithValue(sessParam, (object?)sessionId ?? DBNull.Value);
            if (spSuffix == "order_tracking_push_location")
            {
                cmd.Parameters.AddWithValue("@p_lat", lat ?? 0m);
                cmd.Parameters.AddWithValue("@p_lng", lng ?? 0m);
            }

            try
            {
                await using var reader = await cmd.ExecuteReaderAsync(ct);
                if (!await reader.ReadAsync(ct))
                    return NotFound(ApiResponse<object>.Fail("Transport details must be saved before this action."));

                var dto = ReadMvDispatchDto(reader);
                await reader.CloseAsync();

                var hub = HttpContext.RequestServices.GetService<IHubContext<OrderTrackingHub>>();
                if (hub != null)
                {
                    var groupName = isVendor
                        ? OrderTrackingHub.MiddlemanVendorGroupName(resolvedId.Value)
                        : OrderTrackingHub.MiddlemanCustomerGroupName(resolvedId.Value);

                    if (spSuffix == "order_tracking_push_location" && lat.HasValue && lng.HasValue)
                    {
                        await hub.Clients.Group(groupName).SendAsync(
                            "LocationUpdated",
                            new
                            {
                                orderId = resolvedId.Value,
                                latitude = lat.Value,
                                longitude = lng.Value,
                                updatedAtUtc = DateTime.UtcNow
                            },
                            ct);
                    }
                    else if (spSuffix is "order_tracking_start" or "order_tracking_pause" or "order_tracking_resume" or "order_tracking_stop")
                    {
                        var nextStatus = spSuffix switch
                        {
                            "order_tracking_start" => "Live Tracking",
                            "order_tracking_pause" => "Paused",
                            "order_tracking_resume" => "Live Tracking",
                            "order_tracking_stop" => "Tracking Stopped",
                            _ => string.Empty
                        };
                        await hub.Clients.Group(groupName).SendAsync(
                            "TrackingStatusChanged",
                            new
                            {
                                orderId = resolvedId.Value,
                                trackingStatus = nextStatus,
                                updatedAtUtc = DateTime.UtcNow
                            },
                            ct);
                    }
                }

                if (spSuffix is "order_dispatch_mark_dispatched" or "order_dispatch_mark_delivered")
                {
                    var stage = spSuffix == "order_dispatch_mark_dispatched" ? "Shipped" : "Delivered";
                    var note = spSuffix == "order_dispatch_mark_dispatched"
                        ? "Order marked as Dispatched."
                        : "Order delivery confirmed.";
                    await TryLogFulfilmentEventAsync(parsedSource, resolvedId.Value.ToString(), stage, note, ct);
                    if (!isVendor)
                    {
                        await TryNotifyCustomerMiddlemanOrderAsync(resolvedId.Value.ToString(), stage, ct);
                    }
                }

                return Ok(ApiResponse<object>.Ok(dto, successMessage));
            }
            catch (MySqlConnector.MySqlException ex) when (ex.Number == 1644)
            {
                var raw = ex.Message ?? "Unable to update dispatch status.";
                if (raw.StartsWith("404|", StringComparison.Ordinal))
                    return NotFound(ApiResponse<object>.Fail(raw.Substring(4)));
                if (raw.StartsWith("400|", StringComparison.Ordinal))
                    return BadRequest(ApiResponse<object>.Fail(raw.Substring(4)));
                return BadRequest(ApiResponse<object>.Fail(raw));
            }
        }

        [HttpPut("{source}/{orderId}/fulfilment-status")]
        [EndpointSummary("Advance incoming order fulfilment stage (vendor | customer): Processing | Packed | Shipped | Delivered | Completed")]
        public async Task<IActionResult> UpdateIncomingOrderFulfilmentStatus(
            [FromRoute] string source,
            [FromRoute] string orderId,
            [FromBody] UpdateMiddlemanOrderFulfilmentStatusRequestDto? request,
            CancellationToken ct)
        {
            if (!TryGetAuthenticatedMiddlemanUserId(out long middlemanUserId))
                return Unauthorized(ApiResponse<object>.Fail("Invalid or missing middleman authentication claim."));

            if (!TryParseSource(source, out var parsedSource))
                return BadRequest(ApiResponse<object>.Fail("Invalid order source. Allowed values are: vendor, customer."));

            var nextStatus = request?.Status?.Trim() ?? string.Empty;
            if (string.IsNullOrWhiteSpace(nextStatus))
                return BadRequest(ApiResponse<object>.Fail("Target fulfilment status is required."));

            var connStr = GetDefaultConnectionString();
            if (string.IsNullOrWhiteSpace(connStr))
                return StatusCode(500, ApiResponse<object>.Fail("Database connection string is not configured."));

            string spName = parsedSource == IncomingOrderSource.Vendor
                ? "sp_mv_order_update_fulfilment_status"
                : "sp_mc_order_update_fulfilment_status";

            try
            {
                await using (var conn = new MySqlConnector.MySqlConnection(connStr))
                {
                    await conn.OpenAsync(ct);
                    await using var cmd = new MySqlConnector.MySqlCommand(
                        $"CALL {spName}(@p_mm, @p_id, @p_status);", conn);
                    cmd.Parameters.AddWithValue("@p_mm", middlemanUserId);
                    cmd.Parameters.AddWithValue("@p_id", (orderId ?? string.Empty).Trim());
                    cmd.Parameters.AddWithValue("@p_status", nextStatus);
                    await using var reader = await cmd.ExecuteReaderAsync(ct);
                    while (await reader.ReadAsync(ct)) { }
                }

                if (parsedSource == IncomingOrderSource.Vendor)
                {
                    var vendorDetail = await _service.GetVendorOrderByIdAsync(middlemanUserId, orderId!, ct);
                    if (vendorDetail.StatusCode >= 200 && vendorDetail.StatusCode < 300 && vendorDetail.Response?.Data != null)
                    {
                        await AttachVendorFulfilmentPipelineAsync(middlemanUserId, vendorDetail.Response.Data, ct);
                        return Ok(ApiResponse<object>.Ok(vendorDetail.Response.Data, $"Order marked as {nextStatus}."));
                    }
                    return ToActionResult(vendorDetail);
                }

                var detailResult = await _service.GetCustomerOrderByIdAsync(middlemanUserId, orderId!, ct);
                if (detailResult.StatusCode >= 200 && detailResult.StatusCode < 300 && detailResult.Response?.Data != null)
                {
                    await AttachCustomerUtrNumbersAsync(middlemanUserId, new[] { detailResult.Response.Data }, ct);
                    await AttachCustomerFulfilmentPipelineAsync(middlemanUserId, detailResult.Response.Data, ct);
                    await TryNotifyCustomerMiddlemanOrderAsync(detailResult.Response.Data.OrderCode, nextStatus, ct);
                    return Ok(ApiResponse<object>.Ok(detailResult.Response.Data, $"Order marked as {nextStatus}."));
                }

                return ToActionResult(detailResult);
            }
            catch (MySqlConnector.MySqlException ex) when (ex.Number == 1644)
            {
                var raw = ex.Message ?? "Unable to update order fulfilment status.";
                if (raw.StartsWith("404|", StringComparison.Ordinal))
                    return NotFound(ApiResponse<object>.Fail(raw.Substring(4)));
                if (raw.StartsWith("409|", StringComparison.Ordinal))
                    return Conflict(ApiResponse<object>.Fail(raw.Substring(4)));
                if (raw.StartsWith("400|", StringComparison.Ordinal))
                    return BadRequest(ApiResponse<object>.Fail(raw.Substring(4)));
                return BadRequest(ApiResponse<object>.Fail(raw));
            }
        }

        private async Task TryLogFulfilmentEventAsync(
            IncomingOrderSource source,
            string orderIdentifier,
            string status,
            string note,
            CancellationToken ct)
        {
            if (string.IsNullOrWhiteSpace(orderIdentifier) || string.IsNullOrWhiteSpace(status)) return;
            try
            {
                var connStr = GetDefaultConnectionString();
                if (string.IsNullOrWhiteSpace(connStr)) return;
                string spName = source == IncomingOrderSource.Vendor
                    ? "sp_mv_order_log_fulfilment_event"
                    : "sp_mc_order_log_fulfilment_event";
                await using var conn = new MySqlConnector.MySqlConnection(connStr);
                await conn.OpenAsync(ct);
                await using var cmd = new MySqlConnector.MySqlCommand(
                    $"CALL {spName}(@p_id, @p_status, @p_note);", conn);
                cmd.Parameters.AddWithValue("@p_id", orderIdentifier.Trim());
                cmd.Parameters.AddWithValue("@p_status", status.Trim());
                cmd.Parameters.AddWithValue("@p_note", note.Trim());
                await cmd.ExecuteNonQueryAsync(ct);
            }
            catch
            {
                // Non-blocking audit log
            }
        }

        private Task AttachVendorFulfilmentPipelineAsync(
            long middlemanUserId,
            MiddlemanIncomingVendorOrderDetailDto dto,
            CancellationToken ct) =>
            AttachFulfilmentPipelineAsync(
                IncomingOrderSource.Vendor,
                middlemanUserId,
                string.IsNullOrWhiteSpace(dto.OrderCode) ? dto.OrderId.ToString() : dto.OrderCode.Trim(),
                (fulfilmentStatus, timeline) =>
                {
                    dto.FulfilmentStatus = fulfilmentStatus;
                    dto.Timeline = timeline;
                },
                ct);

        private Task AttachCustomerFulfilmentPipelineAsync(
            long middlemanUserId,
            MiddlemanIncomingCustomerOrderDetailDto dto,
            CancellationToken ct) =>
            AttachFulfilmentPipelineAsync(
                IncomingOrderSource.Customer,
                middlemanUserId,
                string.IsNullOrWhiteSpace(dto.OrderCode) ? dto.OrderId.ToString() : dto.OrderCode.Trim(),
                (fulfilmentStatus, timeline) =>
                {
                    dto.FulfilmentStatus = fulfilmentStatus;
                    dto.Timeline = timeline;
                },
                ct);

        private async Task AttachFulfilmentPipelineAsync(
            IncomingOrderSource source,
            long middlemanUserId,
            string identifier,
            Action<string?, List<MiddlemanOrderTimelineEntryDto>> apply,
            CancellationToken ct)
        {
            try
            {
                var connStr = GetDefaultConnectionString();
                if (string.IsNullOrWhiteSpace(connStr)) return;

                string spName = source == IncomingOrderSource.Vendor
                    ? "sp_mv_order_fulfilment_timeline_get"
                    : "sp_mc_order_fulfilment_timeline_get";

                await using var conn = new MySqlConnector.MySqlConnection(connStr);
                await conn.OpenAsync(ct);
                await using var cmd = new MySqlConnector.MySqlCommand(
                    $"CALL {spName}(@p_mm, @p_id);", conn);
                cmd.Parameters.AddWithValue("@p_mm", middlemanUserId);
                cmd.Parameters.AddWithValue("@p_id", identifier);

                string? fulfilmentStatus = null;
                await using var reader = await cmd.ExecuteReaderAsync(ct);
                if (await reader.ReadAsync(ct))
                {
                    fulfilmentStatus = reader.IsDBNull(reader.GetOrdinal("fulfilment_status"))
                        ? null
                        : reader.GetString("fulfilment_status");
                }

                var timeline = new List<MiddlemanOrderTimelineEntryDto>();
                if (await reader.NextResultAsync(ct))
                {
                    while (await reader.ReadAsync(ct))
                    {
                        var status = reader.IsDBNull(reader.GetOrdinal("status")) ? string.Empty : reader.GetString("status");
                        var note = reader.IsDBNull(reader.GetOrdinal("note")) ? string.Empty : reader.GetString("note");
                        var ts = reader.IsDBNull(reader.GetOrdinal("event_at"))
                            ? string.Empty
                            : DateTime.SpecifyKind(reader.GetDateTime("event_at"), DateTimeKind.Utc)
                                .AddHours(5.5)
                                .ToString("dd MMM yyyy, hh:mm tt");
                        if (!string.IsNullOrWhiteSpace(status))
                        {
                            timeline.Add(new MiddlemanOrderTimelineEntryDto
                            {
                                Status = status,
                                Timestamp = ts,
                                Note = note
                            });
                        }
                    }
                }

                apply(fulfilmentStatus, timeline);
            }
            catch
            {
                // Non-blocking enrichment
            }
        }

        private async Task<(string? Address, decimal? Latitude, decimal? Longitude)> ResolveDestinationAsync(
            MySqlConnector.MySqlConnection conn,
            IncomingOrderSource source,
            long middlemanUserId,
            long orderId,
            CancellationToken ct)
        {
            string? address = null;
            decimal? lat = null;
            decimal? lng = null;

            var spName = source == IncomingOrderSource.Vendor
                ? "CALL sp_mv_order_destination_get(@p_mm, @p_id);"
                : "CALL sp_mc_order_destination_get(@p_mm, @p_id);";

            await using (var cmd = new MySqlConnector.MySqlCommand(spName, conn))
            {
                cmd.Parameters.AddWithValue("@p_mm", middlemanUserId);
                cmd.Parameters.AddWithValue("@p_id", orderId);
                await using var r = await cmd.ExecuteReaderAsync(ct);
                if (await r.ReadAsync(ct))
                {
                    address = r.IsDBNull(r.GetOrdinal("delivery_address")) ? null : r.GetString("delivery_address");
                    lat = r.IsDBNull(r.GetOrdinal("delivery_latitude")) ? (decimal?)null : r.GetDecimal("delivery_latitude");
                    lng = r.IsDBNull(r.GetOrdinal("delivery_longitude")) ? (decimal?)null : r.GetDecimal("delivery_longitude");
                }
            }

            if ((!lat.HasValue || !lng.HasValue) && !string.IsNullOrWhiteSpace(address))
            {
                var tomtom = HttpContext.RequestServices.GetService<TomTomRoutingService>();
                if (tomtom != null)
                {
                    var geocoded = await tomtom.GeocodeAddressAsync(address, ct);
                    if (geocoded.HasValue)
                    {
                        lat = geocoded.Value.Latitude;
                        lng = geocoded.Value.Longitude;
                    }
                }
            }

            return (address, lat, lng);
        }

        private static async Task<List<object>> LoadRoutePointsAsync(
            MySqlConnector.MySqlConnection conn,
            IncomingOrderSource source,
            long orderId,
            string? sessionId,
            CancellationToken ct)
        {
            var points = new List<object>();
            if (string.IsNullOrWhiteSpace(sessionId))
                return points;

            var spName = source == IncomingOrderSource.Vendor
                ? "CALL sp_mv_order_tracking_points_get(@p_id, @p_sess);"
                : "CALL sp_mc_order_tracking_points_get(@p_id, @p_sess);";

            await using var cmd = new MySqlConnector.MySqlCommand(spName, conn);
            cmd.Parameters.AddWithValue("@p_id", orderId);
            cmd.Parameters.AddWithValue("@p_sess", sessionId);
            await using var r = await cmd.ExecuteReaderAsync(ct);
            while (await r.ReadAsync(ct))
            {
                points.Add(new
                {
                    latitude = r.GetDecimal("latitude"),
                    longitude = r.GetDecimal("longitude"),
                    recordedAt = r.GetDateTime("recorded_at"),
                });
            }

            return points;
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
