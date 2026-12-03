using AgriPurchaseBilling.Application.DTOs.VendorPortal;
using AgriPurchaseBilling.Application.Interfaces.VendorPortal;
using Microsoft.AspNetCore.Mvc;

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

        public VendorOrdersController(
            IVendorResolver resolver,
            IVendorOrdersRepository orders,
            IVendorSalesRepository sales) : base(resolver)
        {
            _orders = orders;
            _sales = sales;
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

            return Success(new PagedResult<OrderDto>
            {
                Total = page.Total,
                Page = page.Page,
                PageSize = page.PageSize,
                Items = page.Items.Select(s => VendorOrderMapper.ToOrder(s, byOrder[s.Id])).ToList()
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

            return Success(new PagedResult<OrderDto>
            {
                Total = page.Total,
                Page = page.Page,
                PageSize = page.PageSize,
                Items = page.Items.Select(s => VendorOrderMapper.ToOrder(s, byOrder[s.Id])).ToList()
            });
        }

        /// <summary>Accepts a pending order (customer OTP verified): Confirmed → Processing.</summary>
        [HttpPut("{id}/accept")]
        public async Task<IActionResult> Accept(string id, CancellationToken ct)
        {
            var vendorId = await VendorIdAsync(ct);
            var sale = await _orders.AcceptAsync(vendorId, ParseNumericId(id), ct);
            return Success(await ToOrderAsync(vendorId, sale, ct), "Order accepted.");
        }

        /// <summary>Rejects a pending (New or Confirmed) order with a reason; stock is restored.</summary>
        [HttpPut("{id}/reject")]
        public async Task<IActionResult> Reject(string id, [FromBody] RejectOrderRequest request, CancellationToken ct)
        {
            var vendorId = await VendorIdAsync(ct);
            var sale = await _orders.RejectAsync(vendorId, ParseNumericId(id), request.Reason, ct);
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

        private async Task<OrderDto> ToOrderAsync(long vendorId, SaleDto sale, CancellationToken ct) =>
            VendorOrderMapper.ToOrder(sale, await _orders.GetTimelineAsync(vendorId, new[] { sale.Id }, ct));
    }
}
