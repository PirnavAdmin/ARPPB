using System;
using System.Collections.Generic;
using System.Linq;
using System.Security.Claims;
using System.Threading;
using System.Threading.Tasks;
using AgriPurchaseBilling.Application.DTOs;
using AgriPurchaseBilling.Application.Interfaces;
using AgriPurchaseBilling.Domain.Enums;
using AgriPurchaseBilling.Infrastructure.Data;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Http;
using Microsoft.AspNetCore.Mvc;
using Microsoft.EntityFrameworkCore;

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
                return ToActionResult(result);
            }
            else
            {
                var result = await _service.GetCustomerOrderByIdAsync(middlemanUserId, orderId, cancellationToken);
                if (result.StatusCode >= 200 && result.StatusCode < 300 && result.Response?.Data != null)
                {
                    await AttachCustomerUtrNumbersAsync(middlemanUserId, new[] { result.Response.Data }, cancellationToken);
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
                return ToActionResult(result);
            }
            else
            {
                var result = await _service.AcceptCustomerOrderAsync(middlemanUserId, orderId, cancellationToken);
                if (result.StatusCode >= 200 && result.StatusCode < 300)
                {
                    if (result.Response?.Data != null)
                    {
                        await AttachCustomerUtrNumbersAsync(middlemanUserId, new[] { result.Response.Data }, cancellationToken);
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
                return ToActionResult(result);
            }
            else
            {
                var result = await _service.RejectCustomerOrderAsync(middlemanUserId, orderId, request, cancellationToken);
                if (result.StatusCode >= 200 && result.StatusCode < 300)
                {
                    if (result.Response?.Data != null)
                    {
                        await AttachCustomerUtrNumbersAsync(middlemanUserId, new[] { result.Response.Data }, cancellationToken);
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
                var db = HttpContext.RequestServices.GetService<AppDbContext>();
                if (db == null) return;

                var orderIds = orders.Select(o => o.OrderId).Where(id => id > 0).Distinct().ToList();
                var orderCodes = orders
                    .Select(o => o.OrderCode?.Trim())
                    .Where(c => !string.IsNullOrWhiteSpace(c))
                    .Select(c => c!)
                    .Distinct(StringComparer.OrdinalIgnoreCase)
                    .ToList();

                if (orderIds.Count == 0 && orderCodes.Count == 0) return;

                // Resolve any paired SaleCode / OrderCode and live payment totals from vp_sales
                var vpCodeBySaleId = new Dictionary<long, (string? OrderCode, string? SaleCode)>();
                var vpFinancialBySaleId = new Dictionary<long, (decimal AmountReceived, string? PaymentStatus, string? OrderStatus)>();
                var vpFinancialByCode = new Dictionary<string, (decimal AmountReceived, string? PaymentStatus, string? OrderStatus)>(StringComparer.OrdinalIgnoreCase);
                var allLookupCodes = new HashSet<string>(orderCodes, StringComparer.OrdinalIgnoreCase);

                var vpRows = await db.VpSales
                    .AsNoTracking()
                    .Where(v => v.MiddlemanId == middlemanUserId
                             && v.VendorId == 0
                             && (orderIds.Contains(v.Id)
                                 || (v.OrderCode != null && orderCodes.Contains(v.OrderCode))
                                 || (v.SaleCode != null && orderCodes.Contains(v.SaleCode))))
                    .Select(v => new { v.Id, v.OrderCode, v.SaleCode, v.AmountReceived, v.PaymentStatus, v.OrderStatus })
                    .ToListAsync(ct);

                var allLookupSaleIds = new HashSet<long>(orderIds);
                foreach (var v in vpRows)
                {
                    allLookupSaleIds.Add(v.Id);
                    vpCodeBySaleId[v.Id] = (v.OrderCode, v.SaleCode);
                    var fin = (v.AmountReceived, v.PaymentStatus, v.OrderStatus);
                    vpFinancialBySaleId[v.Id] = fin;
                    if (!string.IsNullOrWhiteSpace(v.OrderCode))
                    {
                        var oc = v.OrderCode.Trim();
                        allLookupCodes.Add(oc);
                        vpFinancialByCode[oc] = fin;
                    }
                    if (!string.IsNullOrWhiteSpace(v.SaleCode))
                    {
                        var sc = v.SaleCode.Trim();
                        allLookupCodes.Add(sc);
                        vpFinancialByCode[sc] = fin;
                    }
                }

                var saleIdList = allLookupSaleIds.ToList();
                var codeList = allLookupCodes.ToList();

                var cpRows = await db.CustomerPayments
                    .AsNoTracking()
                    .Where(p => (p.SellerType == "Middleman" || p.SellerId == middlemanUserId)
                             && ((p.SaleId.HasValue && saleIdList.Contains(p.SaleId.Value))
                                 || (p.OrderCode != null && codeList.Contains(p.OrderCode))))
                    .OrderByDescending(p => p.UpdatedAt)
                    .ThenByDescending(p => p.Id)
                    .Select(p => new
                    {
                        p.Id,
                        p.SaleId,
                        p.OrderCode,
                        p.LatestTransactionReference,
                        p.LatestTransactionDate,
                        p.PaymentMethod
                    })
                    .ToListAsync(ct);

                // Fallback to latest customer_payment_attempts if LatestTransactionReference is blank
                var missingRefPaymentIds = cpRows
                    .Where(p => string.IsNullOrWhiteSpace(p.LatestTransactionReference))
                    .Select(p => p.Id)
                    .Distinct()
                    .ToList();

                var attemptRefByPaymentId = new Dictionary<long, (string Ref, DateTime? Date)>();
                if (missingRefPaymentIds.Count > 0)
                {
                    var attempts = await db.CustomerPaymentAttempts
                        .AsNoTracking()
                        .Where(a => missingRefPaymentIds.Contains(a.CustomerPaymentId)
                                 && a.TransactionReference != null
                                 && a.TransactionReference != "")
                        .OrderByDescending(a => a.SubmittedAt)
                        .ThenByDescending(a => a.Id)
                        .Select(a => new { a.CustomerPaymentId, a.TransactionReference, a.TransactionDate })
                        .ToListAsync(ct);

                    foreach (var a in attempts)
                    {
                        if (!attemptRefByPaymentId.ContainsKey(a.CustomerPaymentId) && !string.IsNullOrWhiteSpace(a.TransactionReference))
                        {
                            attemptRefByPaymentId[a.CustomerPaymentId] = (a.TransactionReference.Trim(), a.TransactionDate);
                        }
                    }
                }

                var infoBySaleId = new Dictionary<long, (string Utr, DateTime? Date, string? Method)>();
                var infoByCode = new Dictionary<string, (string Utr, DateTime? Date, string? Method)>(StringComparer.OrdinalIgnoreCase);

                foreach (var row in cpRows)
                {
                    string? utr = !string.IsNullOrWhiteSpace(row.LatestTransactionReference)
                        ? row.LatestTransactionReference.Trim()
                        : (attemptRefByPaymentId.TryGetValue(row.Id, out var att) ? att.Ref : null);
                    DateTime? txDate = row.LatestTransactionDate
                        ?? (attemptRefByPaymentId.TryGetValue(row.Id, out var att2) ? att2.Date : null);

                    if (string.IsNullOrWhiteSpace(utr)) continue;

                    var info = (utr, txDate, string.IsNullOrWhiteSpace(row.PaymentMethod) ? null : row.PaymentMethod.Trim());
                    if (row.SaleId.HasValue && !infoBySaleId.ContainsKey(row.SaleId.Value))
                    {
                        infoBySaleId[row.SaleId.Value] = info;
                    }
                    if (!string.IsNullOrWhiteSpace(row.OrderCode) && !infoByCode.ContainsKey(row.OrderCode.Trim()))
                    {
                        infoByCode[row.OrderCode.Trim()] = info;
                    }
                }

                // Fallback to middleman_payments.reference_no for settled Middleman sales
                if (codeList.Count > 0)
                {
                    var mmPmts = await db.MiddlemanPayments
                        .AsNoTracking()
                        .Where(p => p.MiddlemanId == middlemanUserId
                                 && codeList.Contains(p.TransactionId)
                                 && p.ReferenceNo != null
                                 && p.ReferenceNo != "")
                        .OrderByDescending(p => p.PaymentDate)
                        .ThenByDescending(p => p.Id)
                        .Select(p => new { p.TransactionId, p.ReferenceNo, p.PaymentDate, p.PaymentMode })
                        .ToListAsync(ct);

                    foreach (var mp in mmPmts)
                    {
                        var key = mp.TransactionId?.Trim();
                        if (!string.IsNullOrWhiteSpace(key) && !string.IsNullOrWhiteSpace(mp.ReferenceNo) && !infoByCode.ContainsKey(key))
                        {
                            infoByCode[key] = (mp.ReferenceNo.Trim(), mp.PaymentDate, mp.PaymentMode);
                        }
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

        private static decimal ResolveAttemptAmount(
            AgriPurchaseBilling.Domain.Entities.CustomerPaymentAttempt attempt,
            AgriPurchaseBilling.Domain.Entities.CustomerPayment payment,
            decimal orderTotal)
        {
            if (attempt.Amount > 0m) return attempt.Amount;
            if (payment.Amount > 0m) return payment.Amount;
            return Math.Max(0m, orderTotal);
        }

        private static async Task<AgriPurchaseBilling.Domain.Entities.VpSale?> FindMiddlemanCustomerSaleAsync(
            AppDbContext db,
            long middlemanUserId,
            string orderId,
            bool asNoTracking,
            CancellationToken ct)
        {
            string clean = (orderId ?? string.Empty).Trim();
            if (string.IsNullOrWhiteSpace(clean)) return null;

            bool isNumeric = long.TryParse(clean, out long numericId);
            var query = asNoTracking ? db.VpSales.AsNoTracking() : db.VpSales.AsQueryable();

            return await query.FirstOrDefaultAsync(
                s => s.MiddlemanId == middlemanUserId
                  && s.VendorId == 0
                  && (isNumeric
                      ? s.Id == numericId
                      : (s.OrderCode == clean || s.SaleCode == clean)),
                ct);
        }

        private static bool IsCancelledOrRejectedOrder(AgriPurchaseBilling.Domain.Entities.VpSale sale)
        {
            string os = (sale.OrderStatus ?? string.Empty).Trim();
            string otp = (sale.OtpStatus ?? string.Empty).Trim();
            return os.Equals("Rejected", StringComparison.OrdinalIgnoreCase)
                || os.Equals("Cancelled", StringComparison.OrdinalIgnoreCase)
                || otp.Equals("Rejected", StringComparison.OrdinalIgnoreCase)
                || otp.Equals("Cancelled", StringComparison.OrdinalIgnoreCase);
        }

        /// <summary>
        /// Retrieves Customer payment summary and UTR attempt history for a Middleman incoming customer order.
        /// Mirrors Vendor Portal's GET /api/v1/vendor/orders/{id}/payments strictly scoped to the authenticated Middleman.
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

            var db = HttpContext.RequestServices.GetService<AppDbContext>();
            if (db == null)
                return StatusCode(500, ApiResponse<object>.Fail("Database context is unavailable."));

            var sale = await FindMiddlemanCustomerSaleAsync(db, middlemanUserId, orderId, asNoTracking: true, ct);
            if (sale == null)
                return NotFound(ApiResponse<object>.Fail("Customer order not found or unauthorized."));

            var payment = await db.CustomerPayments.AsNoTracking()
                .Where(p => p.SellerType == "Middleman"
                         && p.SellerId == middlemanUserId
                         && (p.SaleId == sale.Id || p.OrderCode == sale.OrderCode || p.OrderCode == sale.SaleCode))
                .OrderByDescending(p => p.UpdatedAt)
                .ThenByDescending(p => p.Id)
                .FirstOrDefaultAsync(ct);

            var attempts = payment == null
                ? new List<AgriPurchaseBilling.Domain.Entities.CustomerPaymentAttempt>()
                : await db.CustomerPaymentAttempts.AsNoTracking()
                    .Where(a => a.CustomerPaymentId == payment.Id)
                    .OrderByDescending(a => a.SubmittedAt)
                    .ThenByDescending(a => a.Id)
                    .ToListAsync(ct);

            bool isCancelledOrRejected = IsCancelledOrRejectedOrder(sale);

            decimal confirmedPaid = payment == null
                ? sale.AmountReceived
                : payment.LegacyConfirmedBaseline + attempts
                    .Where(a => a.AttemptStatus == "Verified" && (!payment.BaselineCutoffAttemptId.HasValue || a.Id > payment.BaselineCutoffAttemptId.Value))
                    .Sum(a => ResolveAttemptAmount(a, payment, sale.TotalAmount));

            if (confirmedPaid <= 0m && sale.AmountReceived > 0m)
            {
                confirmedPaid = sale.AmountReceived;
            }
            confirmedPaid = Math.Min(sale.TotalAmount, Math.Max(0m, confirmedPaid));

            decimal pendingAmount = payment == null || isCancelledOrRejected
                ? 0m
                : attempts
                    .Where(a => a.AttemptStatus == "Pending Verification")
                    .Sum(a => ResolveAttemptAmount(a, payment, sale.TotalAmount));

            decimal remaining = isCancelledOrRejected ? 0m : Math.Max(0m, sale.TotalAmount - confirmedPaid);
            string resolvedPaymentStatus = isCancelledOrRejected
                ? "Cancelled"
                : (payment?.PaymentStatus ?? sale.PaymentStatus ?? "Unpaid");

            return Ok(ApiResponse<object>.Ok(new
            {
                orderId = sale.Id,
                orderCode = string.IsNullOrWhiteSpace(sale.OrderCode) ? sale.SaleCode : sale.OrderCode,
                orderTotal = sale.TotalAmount,
                verifiedPaidAmount = confirmedPaid,
                pendingVerificationAmount = pendingAmount,
                remainingBalance = remaining,
                paymentMode = string.IsNullOrWhiteSpace(payment?.PaymentMode) ? "Full" : payment!.PaymentMode,
                paymentStatus = resolvedPaymentStatus,
                attempts = attempts.Select(a => new
                {
                    id = a.Id,
                    attemptNumber = a.AttemptNumber,
                    paymentMethod = a.PaymentMethod,
                    amount = payment != null ? ResolveAttemptAmount(a, payment, sale.TotalAmount) : a.Amount,
                    transactionReference = a.TransactionReference,
                    transactionDate = a.TransactionDate,
                    attemptStatus = a.AttemptStatus,
                    rejectionReason = a.RejectionReason,
                    submittedAt = a.SubmittedAt,
                    reviewedAt = a.ReviewedAt
                })
            }, "Customer payment details retrieved."));
        }

        /// <summary>
        /// Atomically verifies a customer UTR payment attempt for a Middleman incoming customer order.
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

            var db = HttpContext.RequestServices.GetService<AppDbContext>();
            if (db == null)
                return StatusCode(500, ApiResponse<object>.Fail("Database context is unavailable."));

            var now = DateTime.UtcNow;
            long? notifyCustomerUserId = null;
            string? notifyOrderCode = null;
            string? notifyUtr = null;
            decimal notifyAmount = 0m;

            try
            {
                var strategy = db.Database.CreateExecutionStrategy();
                var actionResult = await strategy.ExecuteAsync<IActionResult>(async () =>
                {
                    await using var tx = await db.Database.BeginTransactionAsync(ct);

                    var sale = await FindMiddlemanCustomerSaleAsync(db, middlemanUserId, orderId, asNoTracking: false, ct);
                    if (sale == null)
                        return NotFound(ApiResponse<object>.Fail("Customer order not found or unauthorized."));

                    if (IsCancelledOrRejectedOrder(sale))
                        return BadRequest(ApiResponse<object>.Fail("Cannot verify payment for a rejected or cancelled order."));

                    var payment = (await db.CustomerPayments
                        .FromSqlRaw(
                            "SELECT * FROM customer_payments WHERE seller_type = 'Middleman' AND seller_id = {0} AND (sale_id = {1} OR order_code = {2} OR order_code = {3}) ORDER BY updated_at DESC, id DESC LIMIT 1 FOR UPDATE",
                            middlemanUserId, sale.Id, sale.OrderCode ?? string.Empty, sale.SaleCode ?? string.Empty)
                        .ToListAsync(ct))
                        .FirstOrDefault();

                    if (payment == null)
                        return NotFound(ApiResponse<object>.Fail("Payment record not found."));

                    var attempt = await db.CustomerPaymentAttempts
                        .FirstOrDefaultAsync(a => a.Id == attemptId && a.CustomerPaymentId == payment.Id, ct);

                    if (attempt == null)
                        return NotFound(ApiResponse<object>.Fail("Payment attempt not found."));

                    if (attempt.AttemptStatus == "Verified")
                    {
                        var existingAttempts = await db.CustomerPaymentAttempts.AsNoTracking()
                            .Where(a => a.CustomerPaymentId == payment.Id)
                            .ToListAsync(ct);
                        decimal existingConfirmed = Math.Min(sale.TotalAmount, payment.LegacyConfirmedBaseline + existingAttempts
                            .Where(a => a.AttemptStatus == "Verified" && (!payment.BaselineCutoffAttemptId.HasValue || a.Id > payment.BaselineCutoffAttemptId.Value))
                            .Sum(a => ResolveAttemptAmount(a, payment, sale.TotalAmount)));
                        await tx.CommitAsync(ct);

                        return Ok(ApiResponse<object>.Ok(new
                        {
                            attemptId = attempt.Id,
                            attemptStatus = attempt.AttemptStatus,
                            paymentStatus = payment.PaymentStatus,
                            verifiedPaidAmount = existingConfirmed,
                            remainingBalance = Math.Max(0m, sale.TotalAmount - existingConfirmed),
                            alreadyVerified = true
                        }, "Payment already verified."));
                    }

                    if (attempt.AttemptStatus != "Pending Verification")
                    {
                        return BadRequest(ApiResponse<object>.Fail($"Cannot verify attempt in status '{attempt.AttemptStatus}'."));
                    }

                    decimal effectiveAttemptAmount = ResolveAttemptAmount(attempt, payment, sale.TotalAmount);
                    attempt.AttemptStatus = "Verified";
                    attempt.ReviewedByUserId = middlemanUserId;
                    attempt.ReviewedAt = now;
                    if (attempt.Amount <= 0m && effectiveAttemptAmount > 0m)
                    {
                        attempt.Amount = effectiveAttemptAmount;
                    }
                    if (string.IsNullOrWhiteSpace(attempt.SellerType))
                    {
                        attempt.SellerType = "Middleman";
                    }
                    if (attempt.SellerId <= 0)
                    {
                        attempt.SellerId = middlemanUserId;
                    }
                    await db.SaveChangesAsync(ct);

                    var allAttempts = await db.CustomerPaymentAttempts.AsNoTracking()
                        .Where(a => a.CustomerPaymentId == payment.Id)
                        .ToListAsync(ct);

                    decimal confirmedPaid = payment.LegacyConfirmedBaseline + allAttempts
                        .Where(a => a.AttemptStatus == "Verified" && (!payment.BaselineCutoffAttemptId.HasValue || a.Id > payment.BaselineCutoffAttemptId.Value))
                        .Sum(a => ResolveAttemptAmount(a, payment, sale.TotalAmount));
                    decimal clampedPaid = Math.Min(sale.TotalAmount, Math.Max(0m, confirmedPaid));
                    decimal remainingBalance = Math.Max(0m, sale.TotalAmount - clampedPaid);
                    bool hasPending = allAttempts.Any(a => a.AttemptStatus == "Pending Verification");

                    string newStatus = clampedPaid >= sale.TotalAmount && sale.TotalAmount > 0m
                        ? "Paid"
                        : (clampedPaid > 0m ? "Partial" : (hasPending ? "Pending Verification" : "Unpaid"));

                    payment.PaymentStatus = newStatus;
                    payment.VerifiedByUserId = middlemanUserId;
                    payment.VerifiedAt = now;
                    payment.RejectionReason = null;
                    payment.UpdatedAt = now;

                    sale.AmountReceived = clampedPaid;
                    sale.PaymentStatus = newStatus;
                    sale.UpdatedAt = now;

                    await db.SaveChangesAsync(ct);
                    await SyncMiddlemanPaymentLedgersAsync(db, middlemanUserId, sale, clampedPaid, remainingBalance, newStatus, now, ct);
                    await tx.CommitAsync(ct);

                    notifyCustomerUserId = sale.CustomerUserId;
                    notifyOrderCode = string.IsNullOrWhiteSpace(sale.OrderCode) ? sale.SaleCode : sale.OrderCode;
                    notifyUtr = attempt.TransactionReference;
                    notifyAmount = effectiveAttemptAmount;

                    return Ok(ApiResponse<object>.Ok(new
                    {
                        attemptId = attempt.Id,
                        attemptStatus = attempt.AttemptStatus,
                        paymentStatus = newStatus,
                        verifiedPaidAmount = clampedPaid,
                        remainingBalance,
                        alreadyVerified = false
                    }, "Payment verified successfully."));
                });

                if (notifyCustomerUserId.HasValue && notifyCustomerUserId.Value > 0 && !string.IsNullOrWhiteSpace(notifyOrderCode))
                {
                    await TryNotifyCustomerMiddlemanPaymentAsync(
                        notifyCustomerUserId.Value,
                        notifyOrderCode!,
                        verified: true,
                        notifyUtr,
                        notifyAmount,
                        reason: null,
                        ct);
                }

                return actionResult;
            }
            catch (Exception ex)
            {
                return StatusCode(500, ApiResponse<object>.Fail(ex.InnerException?.Message ?? ex.Message));
            }
        }

        /// <summary>
        /// Atomically rejects a pending customer UTR payment attempt for a Middleman incoming customer order.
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

            var db = HttpContext.RequestServices.GetService<AppDbContext>();
            if (db == null)
                return StatusCode(500, ApiResponse<object>.Fail("Database context is unavailable."));

            var now = DateTime.UtcNow;
            string cleanReason = string.IsNullOrWhiteSpace(request?.Reason)
                ? "Rejected by middleman"
                : request!.Reason!.Trim();
            if (cleanReason.Length > 500)
                cleanReason = cleanReason.Substring(0, 500);

            long? notifyCustomerUserId = null;
            string? notifyOrderCode = null;
            string? notifyUtr = null;
            decimal notifyAmount = 0m;

            try
            {
                var strategy = db.Database.CreateExecutionStrategy();
                var actionResult = await strategy.ExecuteAsync<IActionResult>(async () =>
                {
                    await using var tx = await db.Database.BeginTransactionAsync(ct);

                    var sale = await FindMiddlemanCustomerSaleAsync(db, middlemanUserId, orderId, asNoTracking: false, ct);
                    if (sale == null)
                        return NotFound(ApiResponse<object>.Fail("Customer order not found or unauthorized."));

                    var payment = (await db.CustomerPayments
                        .FromSqlRaw(
                            "SELECT * FROM customer_payments WHERE seller_type = 'Middleman' AND seller_id = {0} AND (sale_id = {1} OR order_code = {2} OR order_code = {3}) ORDER BY updated_at DESC, id DESC LIMIT 1 FOR UPDATE",
                            middlemanUserId, sale.Id, sale.OrderCode ?? string.Empty, sale.SaleCode ?? string.Empty)
                        .ToListAsync(ct))
                        .FirstOrDefault();

                    if (payment == null)
                        return NotFound(ApiResponse<object>.Fail("Payment record not found."));

                    var attempt = await db.CustomerPaymentAttempts
                        .FirstOrDefaultAsync(a => a.Id == attemptId && a.CustomerPaymentId == payment.Id, ct);

                    if (attempt == null)
                        return NotFound(ApiResponse<object>.Fail("Payment attempt not found."));

                    if (attempt.AttemptStatus != "Pending Verification")
                    {
                        return BadRequest(ApiResponse<object>.Fail($"Cannot reject attempt in status '{attempt.AttemptStatus}'."));
                    }

                    decimal effectiveAttemptAmount = ResolveAttemptAmount(attempt, payment, sale.TotalAmount);
                    attempt.AttemptStatus = "Rejected";
                    attempt.RejectionReason = cleanReason;
                    attempt.ReviewedByUserId = middlemanUserId;
                    attempt.ReviewedAt = now;
                    if (attempt.Amount <= 0m && effectiveAttemptAmount > 0m)
                    {
                        attempt.Amount = effectiveAttemptAmount;
                    }
                    if (string.IsNullOrWhiteSpace(attempt.SellerType))
                    {
                        attempt.SellerType = "Middleman";
                    }
                    if (attempt.SellerId <= 0)
                    {
                        attempt.SellerId = middlemanUserId;
                    }
                    await db.SaveChangesAsync(ct);

                    var allAttempts = await db.CustomerPaymentAttempts.AsNoTracking()
                        .Where(a => a.CustomerPaymentId == payment.Id)
                        .ToListAsync(ct);

                    decimal confirmedPaid = payment.LegacyConfirmedBaseline + allAttempts
                        .Where(a => a.AttemptStatus == "Verified" && (!payment.BaselineCutoffAttemptId.HasValue || a.Id > payment.BaselineCutoffAttemptId.Value))
                        .Sum(a => ResolveAttemptAmount(a, payment, sale.TotalAmount));
                    decimal clampedPaid = Math.Min(sale.TotalAmount, Math.Max(0m, confirmedPaid));
                    decimal remainingBalance = Math.Max(0m, sale.TotalAmount - clampedPaid);
                    bool hasPending = allAttempts.Any(a => a.AttemptStatus == "Pending Verification");

                    string newStatus = clampedPaid >= sale.TotalAmount && sale.TotalAmount > 0m
                        ? "Paid"
                        : (clampedPaid > 0m ? "Partial" : (hasPending ? "Pending Verification" : "Rejected"));

                    payment.PaymentStatus = newStatus;
                    payment.RejectionReason = cleanReason;
                    payment.UpdatedAt = now;

                    sale.AmountReceived = clampedPaid;
                    sale.PaymentStatus = newStatus;
                    sale.UpdatedAt = now;

                    await db.SaveChangesAsync(ct);
                    await SyncMiddlemanPaymentLedgersAsync(db, middlemanUserId, sale, clampedPaid, remainingBalance, newStatus, now, ct);
                    await tx.CommitAsync(ct);

                    notifyCustomerUserId = sale.CustomerUserId;
                    notifyOrderCode = string.IsNullOrWhiteSpace(sale.OrderCode) ? sale.SaleCode : sale.OrderCode;
                    notifyUtr = attempt.TransactionReference;
                    notifyAmount = effectiveAttemptAmount;

                    return Ok(ApiResponse<object>.Ok(new
                    {
                        attemptId = attempt.Id,
                        attemptStatus = attempt.AttemptStatus,
                        paymentStatus = newStatus,
                        verifiedPaidAmount = clampedPaid,
                        remainingBalance,
                        alreadyVerified = false
                    }, "Payment attempt rejected."));
                });

                if (notifyCustomerUserId.HasValue && notifyCustomerUserId.Value > 0 && !string.IsNullOrWhiteSpace(notifyOrderCode))
                {
                    await TryNotifyCustomerMiddlemanPaymentAsync(
                        notifyCustomerUserId.Value,
                        notifyOrderCode!,
                        verified: false,
                        notifyUtr,
                        notifyAmount,
                        reason: cleanReason,
                        ct);
                }

                return actionResult;
            }
            catch (Exception ex)
            {
                return StatusCode(500, ApiResponse<object>.Fail(ex.InnerException?.Message ?? ex.Message));
            }
        }

        private static async Task SyncMiddlemanPaymentLedgersAsync(
            AppDbContext db,
            long middlemanUserId,
            AgriPurchaseBilling.Domain.Entities.VpSale sale,
            decimal paidAmount,
            decimal remainingBalance,
            string paymentStatus,
            DateTime now,
            CancellationToken ct)
        {
            string orderCode = (sale.OrderCode ?? string.Empty).Trim();
            string saleCode = (sale.SaleCode ?? string.Empty).Trim();
            if (string.IsNullOrWhiteSpace(orderCode) && string.IsNullOrWhiteSpace(saleCode)) return;

            string ledgerStatus = paymentStatus.Equals("Paid", StringComparison.OrdinalIgnoreCase)
                ? "Settled"
                : (paymentStatus.Equals("Partial", StringComparison.OrdinalIgnoreCase) ? "Partial" : "Pending");

            try
            {
                await db.Database.ExecuteSqlInterpolatedAsync($@"
                    UPDATE `middleman_ledger`
                       SET `settled_amount` = LEAST(GREATEST(`debit`, `credit`), {paidAmount}),
                           `outstanding_amount` = {remainingBalance},
                           `status` = {ledgerStatus},
                           `updated_at` = {now}
                     WHERE `middleman_id` = {middlemanUserId}
                       AND `transaction_id` IN ({orderCode}, {saleCode})", ct);
            }
            catch
            {
                // Best-effort sync if ledger row exists
            }

            try
            {
                await db.Database.ExecuteSqlInterpolatedAsync($@"
                    UPDATE `vm_centralized_transactions`
                       SET `paid_amount` = {paidAmount},
                           `outstanding_amount` = {remainingBalance},
                           `payment_status` = {paymentStatus},
                           `updated_at` = {now}
                     WHERE `transaction_id` IN ({orderCode}, {saleCode})
                        OR `order_reference` IN ({orderCode}, {saleCode})", ct);
            }
            catch
            {
                // Best-effort sync if centralized transaction row exists
            }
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

            return Ok(ApiResponse<object>.Ok(ReadMvDispatchDto(reader), "Transport details retrieved."));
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

        [HttpPost("{source}/{orderId}/dispatch/mark-dispatched")]
        [EndpointSummary("Mark incoming order as Dispatched (vendor | customer)")]
        public async Task<IActionResult> MarkOrderDispatched([FromRoute] string source, [FromRoute] string orderId, CancellationToken ct) =>
            await ExecuteOrderTransportSpAsync(source, "order_dispatch_mark_dispatched", orderId, null, null, null, "Order marked as Dispatched.", ct);

        [HttpPost("{source}/{orderId}/dispatch/mark-delivered")]
        [EndpointSummary("Mark incoming order as Delivered (vendor | customer)")]
        public async Task<IActionResult> MarkOrderDelivered([FromRoute] string source, [FromRoute] string orderId, CancellationToken ct) =>
            await ExecuteOrderTransportSpAsync(source, "order_dispatch_mark_delivered", orderId, null, null, null, "Order marked as Delivered.", ct);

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

                return Ok(ApiResponse<object>.Ok(ReadMvDispatchDto(reader), successMessage));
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
