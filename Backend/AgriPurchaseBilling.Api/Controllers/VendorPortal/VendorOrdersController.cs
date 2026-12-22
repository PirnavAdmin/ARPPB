using AgriPurchaseBilling.Application.DTOs.VendorPortal;
using AgriPurchaseBilling.Application.Interfaces.VendorPortal;
using AgriPurchaseBilling.Api.Hubs;
using AgriPurchaseBilling.Infrastructure.Data;
using Microsoft.AspNetCore.SignalR;
using Microsoft.AspNetCore.Mvc;
using Microsoft.EntityFrameworkCore;

namespace AgriPurchaseBilling.Api.Controllers.VendorPortal
{
    /// <summary>
    /// "Customer Orders &amp; Fulfilment Pipeline" screen. Orders are created from the Sell Products screen
    /// (the "Create New Order" button simply opens that screen, so it has no API of its own).
    /// </summary>
    [Route("api/v1/vendor/orders")]
    public sealed class VendorOrdersController : VendorPortalControllerBase
    {
        private const string CsvFileName = "Vendor_Customer_Orders.csv";
        private const int AllOrdersPageSize = 200;

        private readonly IVendorOrdersRepository _orders;
        private readonly IVendorSalesRepository _sales;
        private readonly AppDbContext _db;
        private readonly IHubContext<OrderTrackingHub> _hubContext;

        public VendorOrdersController(
            IVendorResolver resolver,
            IVendorOrdersRepository orders,
            IVendorSalesRepository sales,
            AppDbContext db,
            IHubContext<OrderTrackingHub> hubContext) : base(resolver)
        {
            _orders = orders;
            _sales = sales;
            _db = db;
            _hubContext = hubContext;
        }

        /// <summary>Pipeline KPI cards and status-tab counts.</summary>
        [HttpGet("summary")]
        public async Task<IActionResult> GetSummary(CancellationToken ct) =>
            Success(await _orders.GetSummaryAsync(await VendorIdAsync(ct), ct));

        /// <summary>
        /// The status tabs (with counts) and every dropdown of the screen: date ranges, the customers that have orders
        /// with this vendor, OTP status and payment status. Each option's <c>value</c> is the matching query parameter.
        /// </summary>
        [HttpGet("filters")]
        public async Task<IActionResult> GetFilters(CancellationToken ct) =>
            Success(await _orders.GetFilterOptionsAsync(await VendorIdAsync(ct), ct));

        /// <summary>
        /// Orders table: search (order/sales id, customer, product), status tab, OTP / payment filters
        /// (Pending, Verified, Cancelled / Pending, Partial, Paid, Unpaid), customer (customerUserId or customerCode)
        /// and date range (datePreset: Today, Yesterday, Last 7 Days, This Month, Last Month; or from/to).
        /// Unless pageSize is given, up to 200 orders are returned so the screen can page and filter them itself.
        /// </summary>
        [HttpGet]
        public async Task<IActionResult> GetOrders([FromQuery] SalesQuery query, CancellationToken ct)
        {
            // Query keys are case-insensitive.
            if (!Request.Query.ContainsKey("pageSize"))
            {
                query.PageSize = AllOrdersPageSize;
            }

            var vendorId = await VendorIdAsync(ct);
            var page = await _sales.GetSalesAsync(vendorId, "orders", query, ct);
            var timeline = await _orders.GetTimelineAsync(vendorId, page.Items.Select(s => s.Id), ct);
            var byOrder = timeline.ToLookup(t => t.OrderId);

            var items = page.Items.Select(s => VendorOrderMapper.ToOrder(s, byOrder[s.Id])).ToList();
            await AttachUtrNumbersAsync(vendorId, items, ct);

            return Success(new PagedResult<OrderDto>
            {
                Total = page.Total,
                Page = page.Page,
                PageSize = page.PageSize,
                Items = items
            });
        }

        /// <summary>
        /// "Export Orders": downloads Vendor_Customer_Orders.csv with the 13 screen columns for every order
        /// matching the same filters as the table (no paging).
        /// </summary>
        [HttpGet("export")]
        public async Task<IActionResult> Export([FromQuery] SalesQuery query, CancellationToken ct)
        {
            var rows = await _orders.GetExportRowsAsync(await VendorIdAsync(ct), query, ct);
            return File(VendorOrderMapper.ToCsv(rows), "text/csv; charset=utf-8", CsvFileName);
        }

        /// <summary>"Print": header, totals and register rows for the printable Customer Orders register.</summary>
        [HttpGet("print")]
        public async Task<IActionResult> Print([FromQuery] SalesQuery query, CancellationToken ct)
        {
            var vendorId = await VendorIdAsync(ct);
            var rows = await _orders.GetExportRowsAsync(vendorId, query, ct);
            var summary = await _orders.GetSummaryAsync(vendorId, ct);
            return Success(VendorOrderMapper.ToPrint(rows, summary, query.Status, DateTime.UtcNow));
        }

        /// <summary>
        /// Order history, latest change first. status: omitted / All (accepted and rejected orders), Pending,
        /// Accepted, Rejected, or a single order status. Also supports search, datePreset or from/to, and paging.
        /// </summary>
        [HttpGet("history")]
        public async Task<IActionResult> GetHistory([FromQuery] OrderHistoryQuery query, CancellationToken ct)
        {
            var statuses = HistoryStatuses(query.Status);
            var vendorId = await VendorIdAsync(ct);
            var page = await _orders.GetHistoryAsync(vendorId, statuses, query, ct);
            var timeline = await _orders.GetTimelineAsync(vendorId, page.Items.Select(s => s.Id), ct);
            var byOrder = timeline.ToLookup(t => t.OrderId);

            var items = page.Items.Select(s => VendorOrderMapper.ToOrder(s, byOrder[s.Id])).ToList();
            await AttachUtrNumbersAsync(vendorId, items, ct);

            return Success(new PagedResult<OrderDto>
            {
                Total = page.Total,
                Page = page.Page,
                PageSize = page.PageSize,
                Items = items
            });
        }

        /// <summary>Accepts a pending order (customer OTP verified): Confirmed → Processing.</summary>
        [HttpPut("{id}/accept")]
        public async Task<IActionResult> Accept(string id, CancellationToken ct)
        {
            var vendorId = await VendorIdAsync(ct);
            var sale = await _orders.AcceptAsync(vendorId, ParseNumericId(id), ct);
            await TryNotifyCustomerOrderStatusAsync(sale, ct);
            return Success(await ToOrderAsync(vendorId, sale, ct), "Order accepted.");
        }

        /// <summary>Rejects a pending (New or Confirmed) order with a reason; stock is restored.</summary>
        [HttpPut("{id}/reject")]
        public async Task<IActionResult> Reject(string id, [FromBody] RejectOrderRequest request, CancellationToken ct)
        {
            var vendorId = await VendorIdAsync(ct);
            var sale = await _orders.RejectAsync(vendorId, ParseNumericId(id), request.Reason, ct);
            await TryNotifyCustomerOrderStatusAsync(sale, ct);
            return Success(await ToOrderAsync(vendorId, sale, ct), "Order rejected.");
        }

        /// <summary>Order details with product lines and status history (the "Manage" button).</summary>
        [HttpGet("{id}")]
        public async Task<IActionResult> GetOrder(string id, CancellationToken ct)
        {
            var vendorId = await VendorIdAsync(ct);
            var numericId = ParseNumericId(id);
            var sale = await _sales.GetSaleAsync(vendorId, numericId, "orders", ct);
            return sale is null ? NotFoundResponse("Order not found.") : Success(await ToOrderAsync(vendorId, sale, ct));
        }

        /// <summary>
        /// Moves the order to its next stage (Confirmed → Processing → Packed → Shipped → Delivered → Completed).
        /// A "New" order must have its customer OTP verified first.
        /// </summary>
        [HttpPut("{id}/status")]
        public async Task<IActionResult> UpdateStatus(string id, [FromBody] UpdateOrderStatusRequest request, CancellationToken ct)
        {
            var vendorId = await VendorIdAsync(ct);
            var numericId = ParseNumericId(id);
            var sale = await _orders.UpdateStatusAsync(vendorId, numericId, request.Status, ct);
            await TryNotifyCustomerOrderStatusAsync(sale, ct);
            return Success(await ToOrderAsync(vendorId, sale, ct), "Order status updated.");
        }

        /// <summary>Cancels an order that is still New/Confirmed/Processing/Packed and has no payments; restores stock.</summary>
        [HttpPost("{id}/cancel")]
        public async Task<IActionResult> Cancel(string id, [FromBody] CancelOrderRequest request, CancellationToken ct)
        {
            var vendorId = await VendorIdAsync(ct);
            var numericId = ParseNumericId(id);
            var current = await _sales.GetSaleAsync(vendorId, numericId, "orders", ct);

            // The screen's Reject button posts here. Pending orders go through the reject procedure,
            // which returns customer-order stock to the right product.
            var sale = current is not null && PendingStatuses.Contains(current.OrderStatus, StringComparer.OrdinalIgnoreCase)
                // The saved reason is only what the vendor typed; the procedure refuses a blank one.
                ? await _orders.RejectAsync(vendorId, numericId, request.Reason ?? string.Empty, ct)
                : await _orders.CancelAsync(vendorId, numericId, request.Reason, ct);
            return Success(await ToOrderAsync(vendorId, sale, ct), "Order cancelled.");
        }

        private static readonly string[] PendingStatuses = { "New", "Confirmed" };
        private static readonly string[] AcceptedStatuses = { "Processing", "Packed", "Shipped", "Delivered", "Completed" };
        private static readonly string[] RejectedStatuses = { "Cancelled" };

        private static string[] HistoryStatuses(string? filter)
        {
            var value = filter?.Trim();
            if (string.IsNullOrEmpty(value) || value.Equals("All", StringComparison.OrdinalIgnoreCase))
                return AcceptedStatuses.Concat(RejectedStatuses).ToArray();
            if (value.Equals("Pending", StringComparison.OrdinalIgnoreCase)) return PendingStatuses;
            if (value.Equals("Accepted", StringComparison.OrdinalIgnoreCase)) return AcceptedStatuses;
            if (value.Equals("Rejected", StringComparison.OrdinalIgnoreCase)) return RejectedStatuses;

            var single = PendingStatuses.Concat(AcceptedStatuses).Concat(RejectedStatuses)
                .FirstOrDefault(s => s.Equals(value, StringComparison.OrdinalIgnoreCase));
            return single is null
                ? throw new VendorPortalException(400, "Unknown order status filter.")
                : new[] { single };
        }

        private static long ParseNumericId(string value)
        {
            if (long.TryParse(value, out var id)) return id;
            var match = System.Text.RegularExpressions.Regex.Match(value ?? "", @"(\d+)$");
            if (match.Success && long.TryParse(match.Groups[1].Value, out var parsed)) return parsed;
            throw new VendorPortalException(404, "Order not found.");
        }

        private async Task<OrderDto> ToOrderAsync(long vendorId, SaleDto sale, CancellationToken ct)
        {
            var dto = VendorOrderMapper.ToOrder(sale, await _orders.GetTimelineAsync(vendorId, new[] { sale.Id }, ct));
            await AttachUtrNumbersAsync(vendorId, new[] { dto }, ct);
            return dto;
        }

        private async Task<AgriPurchaseBilling.Domain.Entities.VpSale?> FindVendorSaleAsync(long vendorId, string id, bool asNoTracking, CancellationToken ct)
        {
            string clean = (id ?? string.Empty).Trim();
            bool isNumeric = long.TryParse(clean, out long numericId);
            var query = asNoTracking ? _db.VpSales.AsNoTracking() : _db.VpSales.AsQueryable();
            return await query.FirstOrDefaultAsync(
                s => s.VendorId == vendorId && (isNumeric ? s.Id == numericId : s.OrderCode == clean),
                ct);
        }

        [HttpGet("{id}/payments")]
        public async Task<IActionResult> GetOrderPayments(string id, CancellationToken ct)
        {
            long vendorId = await VendorIdAsync(ct);
            var sale = await FindVendorSaleAsync(vendorId, id, asNoTracking: true, ct);
            if (sale == null) return NotFound(new { success = false, message = "Order not found." });

            var payment = await _db.CustomerPayments.AsNoTracking()
                .FirstOrDefaultAsync(p => p.SellerType == "Vendor" && p.SellerId == vendorId && (p.SaleId == sale.Id || p.OrderCode == sale.OrderCode), ct);

            var attempts = payment == null
                ? new List<AgriPurchaseBilling.Domain.Entities.CustomerPaymentAttempt>()
                : await _db.CustomerPaymentAttempts.AsNoTracking()
                    .Where(a => a.CustomerPaymentId == payment.Id)
                    .OrderByDescending(a => a.SubmittedAt)
                    .ToListAsync(ct);

            decimal confirmedPaid = payment == null
                ? sale.AmountReceived
                : payment.LegacyConfirmedBaseline + attempts
                    .Where(a => a.AttemptStatus == "Verified" && (!payment.BaselineCutoffAttemptId.HasValue || a.Id > payment.BaselineCutoffAttemptId.Value))
                    .Sum(a => a.Amount);
            decimal pendingAmount = attempts.Where(a => a.AttemptStatus == "Pending Verification").Sum(a => a.Amount);
            decimal remaining = Math.Max(0m, sale.TotalAmount - confirmedPaid);

            return Success(new
            {
                orderId = sale.Id,
                orderCode = sale.OrderCode,
                orderTotal = sale.TotalAmount,
                verifiedPaidAmount = confirmedPaid,
                pendingVerificationAmount = pendingAmount,
                remainingBalance = remaining,
                paymentMode = payment?.PaymentMode ?? "Full",
                paymentStatus = payment?.PaymentStatus ?? sale.PaymentStatus,
                attempts = attempts.Select(a => new
                {
                    id = a.Id,
                    attemptNumber = a.AttemptNumber,
                    paymentMethod = a.PaymentMethod,
                    amount = a.Amount,
                    transactionReference = a.TransactionReference,
                    transactionDate = a.TransactionDate,
                    attemptStatus = a.AttemptStatus,
                    rejectionReason = a.RejectionReason,
                    submittedAt = a.SubmittedAt,
                    reviewedAt = a.ReviewedAt
                })
            });
        }

        [HttpPost("{id}/payments/{attemptId:long}/verify")]
        public async Task<IActionResult> VerifyPaymentAttempt(string id, long attemptId, CancellationToken ct)
        {
            long vendorId = await VendorIdAsync(ct);
            var now = DateTime.UtcNow;

            try
            {
                var strategy = _db.Database.CreateExecutionStrategy();
                return await strategy.ExecuteAsync<IActionResult>(async () =>
                {
                    await using var tx = await _db.Database.BeginTransactionAsync(ct);
                    var sale = await FindVendorSaleAsync(vendorId, id, asNoTracking: false, ct);
                    if (sale == null) return NotFound(new { success = false, message = "Order not found." });

                    var payment = (await _db.CustomerPayments
                        .FromSqlRaw("SELECT * FROM customer_payments WHERE seller_type = 'Vendor' AND seller_id = {0} AND (sale_id = {1} OR order_code = {2}) LIMIT 1 FOR UPDATE", vendorId, sale.Id, sale.OrderCode)
                        .ToListAsync(ct))
                        .FirstOrDefault();
                    if (payment == null) return NotFound(new { success = false, message = "Payment record not found." });

                    var attempt = await _db.CustomerPaymentAttempts
                        .FirstOrDefaultAsync(a => a.Id == attemptId && a.CustomerPaymentId == payment.Id, ct);
                    if (attempt == null) return NotFound(new { success = false, message = "Payment attempt not found." });

                    if (attempt.AttemptStatus == "Verified")
                    {
                        await tx.CommitAsync(ct);
                        return Success(new { attemptId = attempt.Id, attemptStatus = attempt.AttemptStatus, paymentStatus = payment.PaymentStatus }, "Payment already verified.");
                    }
                    if (attempt.AttemptStatus != "Pending Verification")
                    {
                        return BadRequest(new { success = false, message = $"Cannot verify attempt in status '{attempt.AttemptStatus}'." });
                    }

                    attempt.AttemptStatus = "Verified";
                    attempt.ReviewedAt = now;
                    await _db.SaveChangesAsync(ct);

                    var allAttempts = await _db.CustomerPaymentAttempts.AsNoTracking()
                        .Where(a => a.CustomerPaymentId == payment.Id)
                        .ToListAsync(ct);
                    decimal confirmedPaid = payment.LegacyConfirmedBaseline + allAttempts
                        .Where(a => a.AttemptStatus == "Verified" && (!payment.BaselineCutoffAttemptId.HasValue || a.Id > payment.BaselineCutoffAttemptId.Value))
                        .Sum(a => a.Amount);
                    bool hasPending = allAttempts.Any(a => a.AttemptStatus == "Pending Verification");
                    string newStatus = confirmedPaid >= sale.TotalAmount
                        ? "Paid"
                        : (confirmedPaid > 0m ? "Partial" : (hasPending ? "Pending Verification" : "Unpaid"));

                    payment.PaymentStatus = newStatus;
                    payment.VerifiedAt = now;
                    payment.UpdatedAt = now;
                    sale.AmountReceived = Math.Min(sale.TotalAmount, confirmedPaid);
                    sale.PaymentStatus = newStatus;
                    sale.UpdatedAt = now;

                    await _db.SaveChangesAsync(ct);
                    await tx.CommitAsync(ct);

                    return Success(new
                    {
                        attemptId = attempt.Id,
                        attemptStatus = attempt.AttemptStatus,
                        paymentStatus = newStatus,
                        verifiedPaidAmount = confirmedPaid,
                        remainingBalance = Math.Max(0m, sale.TotalAmount - confirmedPaid)
                    }, "Payment verified.");
                });
            }
            catch (Exception ex)
            {
                return StatusCode(500, new { success = false, message = ex.InnerException?.Message ?? ex.Message });
            }
        }

        public sealed class RejectPaymentAttemptRequest { public string? Reason { get; set; } }

        [HttpPost("{id}/payments/{attemptId:long}/reject")]
        public async Task<IActionResult> RejectPaymentAttempt(string id, long attemptId, [FromBody] RejectPaymentAttemptRequest? request, CancellationToken ct)
        {
            long vendorId = await VendorIdAsync(ct);
            var now = DateTime.UtcNow;

            var strategy = _db.Database.CreateExecutionStrategy();
            return await strategy.ExecuteAsync<IActionResult>(async () =>
            {
                await using var tx = await _db.Database.BeginTransactionAsync(ct);
                var sale = await FindVendorSaleAsync(vendorId, id, asNoTracking: false, ct);
                if (sale == null) return NotFound(new { success = false, message = "Order not found." });

                var payment = (await _db.CustomerPayments
                    .FromSqlRaw("SELECT * FROM customer_payments WHERE seller_type = 'Vendor' AND seller_id = {0} AND (sale_id = {1} OR order_code = {2}) LIMIT 1 FOR UPDATE", vendorId, sale.Id, sale.OrderCode)
                    .ToListAsync(ct))
                    .FirstOrDefault();
                if (payment == null) return NotFound(new { success = false, message = "Payment record not found." });

                var attempt = await _db.CustomerPaymentAttempts
                    .FirstOrDefaultAsync(a => a.Id == attemptId && a.CustomerPaymentId == payment.Id, ct);
                if (attempt == null) return NotFound(new { success = false, message = "Payment attempt not found." });

                if (attempt.AttemptStatus != "Pending Verification")
                {
                    return BadRequest(new { success = false, message = $"Cannot reject attempt in status '{attempt.AttemptStatus}'." });
                }

                attempt.AttemptStatus = "Rejected";
                attempt.RejectionReason = string.IsNullOrWhiteSpace(request?.Reason) ? "Rejected by vendor" : request.Reason.Trim();
                attempt.ReviewedAt = now;
                await _db.SaveChangesAsync(ct);

                var allAttempts = await _db.CustomerPaymentAttempts.AsNoTracking()
                    .Where(a => a.CustomerPaymentId == payment.Id)
                    .ToListAsync(ct);
                decimal confirmedPaid = payment.LegacyConfirmedBaseline + allAttempts
                    .Where(a => a.AttemptStatus == "Verified" && (!payment.BaselineCutoffAttemptId.HasValue || a.Id > payment.BaselineCutoffAttemptId.Value))
                    .Sum(a => a.Amount);
                bool hasPending = allAttempts.Any(a => a.AttemptStatus == "Pending Verification");
                string newStatus = confirmedPaid >= sale.TotalAmount
                    ? "Paid"
                    : (confirmedPaid > 0m ? "Partial" : (hasPending ? "Pending Verification" : "Rejected"));

                payment.PaymentStatus = newStatus;
                payment.RejectionReason = attempt.RejectionReason;
                payment.UpdatedAt = now;
                sale.PaymentStatus = newStatus;
                sale.UpdatedAt = now;

                await _db.SaveChangesAsync(ct);
                await tx.CommitAsync(ct);

                return Success(new
                {
                    attemptId = attempt.Id,
                    attemptStatus = attempt.AttemptStatus,
                    paymentStatus = newStatus,
                    verifiedPaidAmount = confirmedPaid,
                    remainingBalance = Math.Max(0m, sale.TotalAmount - confirmedPaid)
                }, "Payment rejected.");
            });
        }

        private async Task AttachUtrNumbersAsync(long vendorId, IReadOnlyList<OrderDto> orders, CancellationToken ct)
        {
            if (orders.Count == 0) return;
            var saleIds = orders.Select(o => o.Id).Where(id => id > 0).Distinct().ToList();
            var orderCodes = orders.Select(o => o.OrderCode).Where(c => !string.IsNullOrWhiteSpace(c)).Distinct().ToList();
            if (saleIds.Count == 0 && orderCodes.Count == 0) return;

            var rows = await _orders.GetCustomerPaymentsAsync(saleIds, orderCodes, ct);

            if (rows.Count == 0) return;

            var successfulStatuses = new HashSet<string>(StringComparer.OrdinalIgnoreCase)
            {
                "Paid", "Partial", "Partially Paid", "Verified", "Completed", "Success"
            };

            var utrBySaleId = new Dictionary<long, string>();
            var utrByOrderCode = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
            var paidBySaleId = new Dictionary<long, decimal>();
            var paidByOrderCode = new Dictionary<string, decimal>(StringComparer.OrdinalIgnoreCase);

            foreach (var row in rows)
            {
                if (!string.IsNullOrWhiteSpace(row.LatestTransactionReference))
                {
                    var utr = row.LatestTransactionReference.Trim();
                    if (row.SaleId.HasValue && !utrBySaleId.ContainsKey(row.SaleId.Value))
                        utrBySaleId[row.SaleId.Value] = utr;
                    if (!string.IsNullOrWhiteSpace(row.OrderCode) && !utrByOrderCode.ContainsKey(row.OrderCode))
                        utrByOrderCode[row.OrderCode] = utr;
                }

                if (row.Amount > 0m && !string.IsNullOrWhiteSpace(row.PaymentStatus) && successfulStatuses.Contains(row.PaymentStatus.Trim()))
                {
                    if (row.SaleId.HasValue)
                        paidBySaleId[row.SaleId.Value] = paidBySaleId.GetValueOrDefault(row.SaleId.Value) + row.Amount;
                    else if (!string.IsNullOrWhiteSpace(row.OrderCode))
                        paidByOrderCode[row.OrderCode] = paidByOrderCode.GetValueOrDefault(row.OrderCode) + row.Amount;
                }
            }

            foreach (var order in orders)
            {
                if (utrBySaleId.TryGetValue(order.Id, out var utr)
                    || (!string.IsNullOrWhiteSpace(order.OrderCode) && utrByOrderCode.TryGetValue(order.OrderCode, out utr)))
                {
                    order.UtrNumber = utr;
                }

                decimal verifiedPaid = paidBySaleId.GetValueOrDefault(order.Id);
                if (!string.IsNullOrWhiteSpace(order.OrderCode))
                {
                    verifiedPaid += paidByOrderCode.GetValueOrDefault(order.OrderCode);
                }

                if (order.AmountReceived <= 0m && verifiedPaid > 0m)
                {
                    order.AmountReceived = order.TotalAmount > 0m ? Math.Min(order.TotalAmount, verifiedPaid) : verifiedPaid;
                    order.OutstandingBalance = string.Equals(order.OrderStatus, "Cancelled", StringComparison.OrdinalIgnoreCase)
                        ? 0m
                        : Math.Max(0m, order.TotalAmount - order.AmountReceived);

                    if (order.TotalAmount > 0m && order.AmountReceived >= order.TotalAmount)
                    {
                        order.PaymentStatus = "Paid";
                    }
                    else if (order.AmountReceived > 0m)
                    {
                        order.PaymentStatus = "Partial";
                    }
                }
            }
        }

        private async Task<long> ResolveVendorOrderIdAsync(long vendorId, string id, CancellationToken ct)
        {
            string clean = (id ?? string.Empty).Trim();
            bool isNumeric = long.TryParse(clean, out long numericId);
            var matchedId = await _db.VpSales.AsNoTracking()
                .Where(s => s.VendorId == vendorId && ((isNumeric && s.Id == numericId) || s.OrderCode == clean || s.SaleCode == clean))
                .Select(s => (long?)s.Id)
                .FirstOrDefaultAsync(ct);

            if (matchedId.HasValue) return matchedId.Value;
            return ParseNumericId(id);
        }

        private async Task<(decimal? Lat, decimal? Lng)> ResolveCustomerDestinationAsync(
            long customerUserId,
            string? orderDeliveryAddress,
            CancellationToken ct)
        {
            if (customerUserId <= 0) return (null, null);

            var candidates = await _db.CustomerDeliveryAddresses.AsNoTracking()
                .Where(a => a.UserId == customerUserId
                    && a.Latitude.HasValue
                    && a.Longitude.HasValue
                    && !(a.Latitude.Value == 0m && a.Longitude.Value == 0m)
                    && a.Latitude.Value >= -90m && a.Latitude.Value <= 90m
                    && a.Longitude.Value >= -180m && a.Longitude.Value <= 180m)
                .OrderByDescending(a => a.IsDefault)
                .ThenByDescending(a => a.Id)
                .Select(a => new
                {
                    a.FullAddress,
                    a.District,
                    a.State,
                    a.PinCode,
                    a.Latitude,
                    a.Longitude,
                })
                .ToListAsync(ct);

            if (candidates.Count == 0) return (null, null);

            if (!string.IsNullOrWhiteSpace(orderDeliveryAddress))
            {
                string normOrder = NormalizeAddress(orderDeliveryAddress);
                var exactMatch = candidates.FirstOrDefault(a =>
                    NormalizeAddress($"{a.FullAddress}, {a.District}, {a.State} - {a.PinCode}") == normOrder);
                if (exactMatch != null) return (exactMatch.Latitude, exactMatch.Longitude);

                var partialMatch = candidates.FirstOrDefault(a =>
                    !string.IsNullOrWhiteSpace(a.FullAddress)
                    && normOrder.Contains(NormalizeAddress(a.FullAddress), StringComparison.Ordinal)
                    && (string.IsNullOrWhiteSpace(a.PinCode) || normOrder.Contains(a.PinCode.Trim(), StringComparison.Ordinal)));
                if (partialMatch != null) return (partialMatch.Latitude, partialMatch.Longitude);
            }

            var fallback = candidates[0];
            return (fallback.Latitude, fallback.Longitude);
        }

        private static string NormalizeAddress(string value) =>
            System.Text.RegularExpressions.Regex.Replace(value.Trim().ToLowerInvariant(), @"\s+", " ");

        private async Task<object> BuildEnrichedDispatchResponseAsync(
            long vendorId,
            OrderDispatchDto dispatch,
            CancellationToken ct)
        {
            var sale = await _db.VpSales.AsNoTracking()
                .Where(s => s.Id == dispatch.OrderId && s.VendorId == vendorId)
                .Select(s => new { s.OrderCode, s.CustomerUserId, s.DeliveryAddress })
                .FirstOrDefaultAsync(ct);

            decimal? deliveryLatitude = null;
            decimal? deliveryLongitude = null;
            if (sale != null && sale.CustomerUserId > 0)
            {
                (deliveryLatitude, deliveryLongitude) = await ResolveCustomerDestinationAsync(
                    sale.CustomerUserId, sale.DeliveryAddress, ct);
            }

            string? trackingStatus = null;
            string? trackingSessionId = null;
            decimal? lastLatitude = null;
            decimal? lastLongitude = null;
            DateTime? lastLocationAt = null;

            var connStr = _db.Database.GetConnectionString();
            if (!string.IsNullOrWhiteSpace(connStr))
            {
                try
                {
                    await using var conn = new MySqlConnector.MySqlConnection(connStr);
                    await conn.OpenAsync(ct);
                    await using var cmd = new MySqlConnector.MySqlCommand(
                        @"SELECT tracking_status, tracking_session_id, last_latitude, last_longitude, last_location_at
                          FROM vendor_order_dispatches
                          WHERE order_id = @oid AND vendor_id = @vid
                          ORDER BY id DESC LIMIT 1;",
                        conn);
                    cmd.Parameters.AddWithValue("@oid", dispatch.OrderId);
                    cmd.Parameters.AddWithValue("@vid", vendorId);
                    await using var reader = await cmd.ExecuteReaderAsync(ct);
                    if (await reader.ReadAsync(ct))
                    {
                        trackingStatus = reader.IsDBNull(0) ? null : reader.GetString(0);
                        trackingSessionId = reader.IsDBNull(1) ? null : reader.GetString(1);
                        lastLatitude = reader.IsDBNull(2) ? null : reader.GetDecimal(2);
                        lastLongitude = reader.IsDBNull(3) ? null : reader.GetDecimal(3);
                        lastLocationAt = reader.IsDBNull(4) ? null : reader.GetDateTime(4);
                    }
                }
                catch
                {
                    // Non-blocking fallback if tracking columns differ
                }
            }

            if (lastLatitude == 0m && lastLongitude == 0m)
            {
                lastLatitude = null;
                lastLongitude = null;
            }

            return new
            {
                dispatch.OrderId,
                orderCode = sale?.OrderCode,
                deliveryAddress = sale?.DeliveryAddress,
                dispatch.TransporterName,
                dispatch.VehicleNumber,
                dispatch.DriverName,
                dispatch.DriverContact,
                dispatch.LrNumber,
                dispatch.DispatchDate,
                dispatch.ExpectedDeliveryDate,
                dispatch.TransportCharges,
                dispatch.Notes,
                dispatch.ShipmentStatus,
                trackingStatus,
                trackingSessionId,
                lastLatitude,
                lastLongitude,
                lastLocationAt,
                dispatch.DetailsSavedAt,
                dispatch.DispatchedAt,
                dispatch.DeliveredAt,
                deliveryLatitude,
                deliveryLongitude,
            };
        }

        [HttpGet("{id}/dispatch")]
        public async Task<IActionResult> GetDispatch(string id, CancellationToken ct)
        {
            var vendorId = await VendorIdAsync(ct);
            var numericId = await ResolveVendorOrderIdAsync(vendorId, id, ct);
            var dispatch = await _orders.GetDispatchAsync(vendorId, numericId, ct);
            if (dispatch == null)
            {
                return Success<object?>(null);
            }

            return Success(await BuildEnrichedDispatchResponseAsync(vendorId, dispatch, ct));
        }

        [HttpPut("{id}/dispatch")]
        public async Task<IActionResult> SaveDispatch(string id, [FromBody] UpsertOrderDispatchRequest request, CancellationToken ct)
        {
            if (string.IsNullOrWhiteSpace(request.TransporterName))
                throw new VendorPortalException(400, "Transporter / Company Name is required.");
            if (string.IsNullOrWhiteSpace(request.VehicleNumber))
                throw new VendorPortalException(400, "Lorry / Vehicle Number is required.");
            if (string.IsNullOrWhiteSpace(request.DriverName))
                throw new VendorPortalException(400, "Driver Name is required.");
            if (string.IsNullOrWhiteSpace(request.DriverContact) || request.DriverContact.Trim().Length < 10)
                throw new VendorPortalException(400, "Valid Driver Contact Number is required.");
            if (string.IsNullOrWhiteSpace(request.LrNumber))
                throw new VendorPortalException(400, "LR / Consignment Number is required.");
            if (request.DispatchDate == default || request.ExpectedDeliveryDate == default)
                throw new VendorPortalException(400, "Dispatch Date and Expected Delivery Date are required.");
            if (request.ExpectedDeliveryDate.Date < request.DispatchDate.Date)
                throw new VendorPortalException(400, "Expected Delivery Date cannot be earlier than Dispatch Date.");
            if (request.TransportCharges < 0)
                throw new VendorPortalException(400, "Transport Charges cannot be negative.");

            var vendorId = await VendorIdAsync(ct);
            var numericId = await ResolveVendorOrderIdAsync(vendorId, id, ct);
            var dispatch = await _orders.SaveDispatchAsync(vendorId, numericId, request, ct);
            return Success(await BuildEnrichedDispatchResponseAsync(vendorId, dispatch, ct), "Transport details saved successfully.");
        }

        [HttpPut("{id}/dispatch/status")]
        public async Task<IActionResult> UpdateDispatchStatus(string id, [FromBody] UpdateOrderDispatchStatusRequest request, CancellationToken ct)
        {
            if (string.IsNullOrWhiteSpace(request.Status))
                throw new VendorPortalException(400, "Shipment status is required.");

            var vendorId = await VendorIdAsync(ct);
            var numericId = await ResolveVendorOrderIdAsync(vendorId, id, ct);
            var dispatch = await _orders.UpdateDispatchStatusAsync(vendorId, numericId, request.Status, ct);
            return Success(await BuildEnrichedDispatchResponseAsync(vendorId, dispatch, ct), $"Order marked as {request.Status.Trim()}.");
        }

        private async Task TryNotifyCustomerOrderStatusAsync(AgriPurchaseBilling.Application.DTOs.VendorPortal.SaleDto? sale, CancellationToken ct)
        {
            if (sale == null || sale.CustomerUserId <= 0)
            {
                return;
            }

            try
            {
                var notifRepo = HttpContext.RequestServices.GetService<AgriPurchaseBilling.Application.Interfaces.ICustomerNotificationRepository>();
                if (notifRepo == null) return;

                await notifRepo.AddAsync(new AgriPurchaseBilling.Domain.Entities.CustomerNotification
                {
                    CustomerUserId = sale.CustomerUserId,
                    Title = $"Order {sale.OrderCode} {sale.OrderStatus}",
                    Message = $"Your order {sale.OrderCode} status has been updated to {sale.OrderStatus}.",
                    Type = "Order Status",
                    Priority = "Medium",
                    OrderCode = sale.OrderCode,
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

        [HttpGet("{id}/tracking/route")]
        public async Task<IActionResult> GetTrackingRoute(
            string id,
            [FromQuery] decimal originLat,
            [FromQuery] decimal originLng,
            [FromQuery] decimal? destLat,
            [FromQuery] decimal? destLng,
            [FromServices] AgriPurchaseBilling.Api.Services.TomTomRoutingService tomtom,
            CancellationToken ct)
        {
            var vendorId = await VendorIdAsync(ct);
            var numericId = await ResolveVendorOrderIdAsync(vendorId, id, ct);

            var sale = await _db.VpSales
                .AsNoTracking()
                .Where(s => s.Id == numericId && s.VendorId == vendorId)
                .Select(s => new { s.CustomerUserId, s.DeliveryAddress })
                .FirstOrDefaultAsync(ct);

            if (sale == null)
            {
                throw new VendorPortalException(404, "Order not found for this vendor.");
            }

            if (originLat < -90m || originLat > 90m || originLng < -180m || originLng > 180m || (originLat == 0m && originLng == 0m))
            {
                return StatusCode(422, new { success = false, message = "Valid origin coordinates are required.", code = "ORIGIN_COORDS_INVALID" });
            }

            decimal? resolvedDestLat = destLat;
            decimal? resolvedDestLng = destLng;
            bool destValid = resolvedDestLat.HasValue && resolvedDestLng.HasValue
                && !(resolvedDestLat.Value == 0m && resolvedDestLng.Value == 0m)
                && resolvedDestLat.Value >= -90m && resolvedDestLat.Value <= 90m
                && resolvedDestLng.Value >= -180m && resolvedDestLng.Value <= 180m;

            if (!destValid)
            {
                (resolvedDestLat, resolvedDestLng) = await ResolveCustomerDestinationAsync(
                    sale.CustomerUserId, sale.DeliveryAddress, ct);
            }

            if (!resolvedDestLat.HasValue || !resolvedDestLng.HasValue)
            {
                return StatusCode(422, new { success = false, message = "Customer delivery coordinates are unavailable.", code = "DESTINATION_COORDS_MISSING" });
            }

            var outcome = await tomtom.CalculateRouteAsync(originLat, originLng, resolvedDestLat.Value, resolvedDestLng.Value, ct);
            if (outcome.Route == null)
            {
                return StatusCode(502, new { success = false, message = outcome.ErrorMessage ?? "Routing service unavailable.", code = outcome.ErrorCode ?? "TOMTOM_UNAVAILABLE" });
            }
            return Success(outcome.Route);
        }

        [HttpPost("{id}/tracking/start")]
        public async Task<IActionResult> StartTracking(string id, CancellationToken ct)
        {
            var vendorId = await VendorIdAsync(ct);
            var numericId = await ResolveVendorOrderIdAsync(vendorId, id, ct);
            var sessionId = Guid.NewGuid().ToString("N");
            return Success(await _orders.StartTrackingAsync(vendorId, numericId, sessionId, ct), "Live tracking started.");
        }

        [HttpPost("{id}/tracking/pause")]
        public async Task<IActionResult> PauseTracking(string id, CancellationToken ct)
        {
            var vendorId = await VendorIdAsync(ct);
            var numericId = await ResolveVendorOrderIdAsync(vendorId, id, ct);
            var res = await _orders.PauseTrackingAsync(vendorId, numericId, ct);
            await _hubContext.Clients.Group(OrderTrackingHub.GroupName(numericId))
                .SendAsync("TrackingStatusChanged", new { orderId = numericId, trackingStatus = "Paused", updatedAtUtc = DateTime.UtcNow }, ct);
            return Success(res, "Live tracking paused.");
        }

        [HttpPost("{id}/tracking/resume")]
        public async Task<IActionResult> ResumeTracking(string id, CancellationToken ct)
        {
            var vendorId = await VendorIdAsync(ct);
            var numericId = await ResolveVendorOrderIdAsync(vendorId, id, ct);
            var res = await _orders.ResumeTrackingAsync(vendorId, numericId, ct);
            await _hubContext.Clients.Group(OrderTrackingHub.GroupName(numericId))
                .SendAsync("TrackingStatusChanged", new { orderId = numericId, trackingStatus = "Live Tracking", updatedAtUtc = DateTime.UtcNow }, ct);
            return Success(res, "Live tracking resumed.");
        }

        [HttpPost("{id}/tracking/stop")]
        public async Task<IActionResult> StopTracking(string id, CancellationToken ct)
        {
            var vendorId = await VendorIdAsync(ct);
            var numericId = await ResolveVendorOrderIdAsync(vendorId, id, ct);
            var res = await _orders.StopTrackingAsync(vendorId, numericId, ct);
            await _hubContext.Clients.Group(OrderTrackingHub.GroupName(numericId))
                .SendAsync("TrackingStatusChanged", new { orderId = numericId, trackingStatus = "Tracking Stopped", updatedAtUtc = DateTime.UtcNow }, ct);
            return Success(res, "Live tracking stopped.");
        }

        [HttpPost("{id}/tracking/location")]
        public async Task<IActionResult> PushTrackingLocation(string id, [FromBody] PushTrackingLocationRequest request, CancellationToken ct)
        {
            if (request.Latitude < -90 || request.Latitude > 90 || request.Longitude < -180 || request.Longitude > 180 || (request.Latitude == 0 && request.Longitude == 0))
                throw new VendorPortalException(400, "Invalid GPS coordinates.");

            var vendorId = await VendorIdAsync(ct);
            var numericId = await ResolveVendorOrderIdAsync(vendorId, id, ct);
            var res = await _orders.PushTrackingLocationAsync(vendorId, numericId, request.SessionId, request.Latitude, request.Longitude, ct);
            await _hubContext.Clients.Group(OrderTrackingHub.GroupName(numericId))
                .SendAsync("LocationUpdated", new { orderId = numericId, latitude = request.Latitude, longitude = request.Longitude, updatedAtUtc = DateTime.UtcNow }, ct);
            return Success(res);
        }
    }
}
