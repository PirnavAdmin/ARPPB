using AgriPurchaseBilling.Api.Services;
using AgriPurchaseBilling.Application.DTOs;
using AgriPurchaseBilling.Application.Interfaces;
using AgriPurchaseBilling.Infrastructure.Data;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using Microsoft.EntityFrameworkCore;
using System.IO.Compression;
using System.Security.Claims;

namespace AgriPurchaseBilling.Api.Controllers
{
    /// <summary>
    /// Customer Portal – My Orders APIs strictly scoped to the authenticated Customer's JWT identity.
    /// Exposes order list with search, status tabs, date presets, and comprehensive order details.
    /// </summary>
    [ApiController]
    [Authorize(Roles = "Customer")]
    [Route("api/v1/customer/orders")]
    [Produces("application/json")]
    public sealed class CustomerOrdersController : ControllerBase
    {
        private readonly ICustomerOrderService _orderService;
        private readonly AppDbContext _dbContext;
        private readonly string _connectionString;

        public CustomerOrdersController(ICustomerOrderService orderService, AppDbContext dbContext, IConfiguration configuration)
        {
            _orderService = orderService;
            _dbContext = dbContext;
            _connectionString = configuration.GetConnectionString("DefaultConnection")
                ?? throw new InvalidOperationException("DefaultConnection is not configured.");
        }

        /// <summary>
        /// Retrieves the paginated list of orders placed by the authenticated customer.
        /// Supports search (order code, transaction code, product, batch), status filtering,
        /// category filtering, date presets (today, last 7/30 days, this/last month), sorting, and pagination.
        /// </summary>
        [HttpGet]
        [ProducesResponseType(typeof(ApiResponse<CustomerOrderPagedDto>), StatusCodes.Status200OK)]
        [ProducesResponseType(typeof(ApiResponse<CustomerOrderPagedDto>), StatusCodes.Status400BadRequest)]
        [ProducesResponseType(StatusCodes.Status401Unauthorized)]
        [ProducesResponseType(StatusCodes.Status403Forbidden)]
        public async Task<IActionResult> GetOrders(
            [FromQuery] CustomerOrderQueryDto query,
            CancellationToken cancellationToken)
        {
            if (!TryGetAuthenticatedCustomerUserId(out long customerUserId))
            {
                return Unauthorized(ApiResponse<CustomerOrderPagedDto>.Fail("Invalid or missing customer authentication claim."));
            }

            int requestedPage = query.Page < 1 ? 1 : query.Page;
            int requestedPageSize = query.PageSize < 1 ? 8 : query.PageSize;
            int windowSize = requestedPage * requestedPageSize;
            bool isAsc = string.Equals(query.SortOrder, "asc", StringComparison.OrdinalIgnoreCase);

            var vendorWindowQuery = new CustomerOrderQueryDto
            {
                Search = query.Search,
                Status = query.Status,
                Category = query.Category,
                DatePreset = query.DatePreset,
                FromDate = query.FromDate,
                ToDate = query.ToDate,
                SortBy = "orderDate",
                SortOrder = isAsc ? "asc" : "desc",
                Page = 1,
                PageSize = windowSize
            };

            var result = await _orderService.GetOrdersAsync(customerUserId, vendorWindowQuery, cancellationToken);
            if (result.Success && result.Data != null)
            {
                var db = HttpContext.RequestServices.GetRequiredService<AppDbContext>();
                var mmBase = db.MiddlemanSales
                    .AsNoTracking()
                    .Where(s => s.BuyerType == "Customer" && s.BuyerId == customerUserId.ToString());

                int mmTotal = await mmBase.CountAsync(cancellationToken);
                var mmWindow = await (isAsc
                        ? mmBase.OrderBy(s => s.CreatedAt).ThenBy(s => s.SaleCode)
                        : mmBase.OrderByDescending(s => s.CreatedAt).ThenByDescending(s => s.SaleCode))
                    .Take(windowSize)
                    .ToListAsync(cancellationToken);

                var mmUserIds = mmWindow.Select(s => s.MiddlemanId).Distinct().ToList();
                var mmSellerMap = mmUserIds.Count == 0
                    ? new Dictionary<long, string>()
                    : await db.MiddlemanProfiles
                        .AsNoTracking()
                        .Where(mp => mmUserIds.Contains(mp.UserId))
                        .ToDictionaryAsync(
                            mp => mp.UserId,
                            mp => !string.IsNullOrWhiteSpace(mp.RegisteredBusinessName) ? mp.RegisteredBusinessName : mp.OwnerName,
                            cancellationToken);

                var combined = new List<CustomerOrderListDto>(result.Data.Items);
                foreach (var s in mmWindow)
                {
                    string mmSellerName = mmSellerMap.TryGetValue(s.MiddlemanId, out var mn) && !string.IsNullOrWhiteSpace(mn)
                        ? mn
                        : $"Middleman #{s.MiddlemanId}";
                    combined.Add(new CustomerOrderListDto
                    {
                        Id = s.Id,
                        OrderId = s.SaleCode,
                        OrderDate = s.CreatedAt,
                        Product = s.CropName,
                        Category = s.Variety,
                        Quantity = s.Quantity,
                        Unit = s.Unit,
                        TotalAmount = s.TotalAmount,
                        OrderStatus = s.Status,
                        OtpStatus = s.OtpStatus ?? "Pending",
                        SellerName = mmSellerName
                    });
                }

                var farmerWindow = await (
                    from link in db.CustomerFarmerOrderLinks.AsNoTracking()
                    join sale in db.FarmerSellProducts.AsNoTracking() on link.FarmerSellProductId equals sale.Id
                    join farmer in db.Farmers.AsNoTracking() on sale.FarmerId equals farmer.Id
                    join user in db.Users.AsNoTracking() on farmer.UserId equals user.Id
                    join mySale in db.FarmerMySales.AsNoTracking() on link.FarmerMySaleId equals mySale.Id into mySaleGroup
                    from ms in mySaleGroup.DefaultIfEmpty()
                    where link.CustomerUserId == customerUserId && sale.IsActive
                    orderby sale.CreatedAt descending
                    select new
                    {
                        LinkId = link.Id,
                        Sale = sale,
                        MySale = ms,
                        SellerName = !string.IsNullOrWhiteSpace(farmer.FarmName) ? farmer.FarmName! : user.FullName
                    })
                    .Take(windowSize)
                    .ToListAsync(cancellationToken);

                int farmerTotal = await db.CustomerFarmerOrderLinks
                    .AsNoTracking()
                    .CountAsync(l => l.CustomerUserId == customerUserId, cancellationToken);

                var farmerLinkIdBySellId = new Dictionary<long, long>();

                foreach (var f in farmerWindow)
                {
                    var s = f.Sale;
                    farmerLinkIdBySellId[s.Id] = f.LinkId;
                    combined.Add(new CustomerOrderListDto
                    {
                        Id = s.Id,
                        OrderId = s.SaleCode,
                        OrderDate = DateTime.SpecifyKind(s.CreatedAt, DateTimeKind.Utc),
                        Product = s.CropName,
                        Category = s.CropVariety,
                        Quantity = s.SellingQuantity,
                        Unit = s.Unit,
                        TotalAmount = s.TotalAmount,
                        OrderStatus = f.MySale != null ? f.MySale.Status : s.Status,
                        OtpStatus = s.OtpStatus ?? "Pending",
                        SellerName = f.SellerName
                    });
                }

                var ordered = isAsc
                    ? combined.OrderBy(x => x.OrderDate).ThenBy(x => x.OrderId).ToList()
                    : combined.OrderByDescending(x => x.OrderDate).ThenByDescending(x => x.OrderId).ToList();

                result.Data.TotalCount += mmTotal + farmerTotal;
                result.Data.Page = requestedPage;
                result.Data.PageSize = requestedPageSize;
                result.Data.Items = ordered
                    .Skip((requestedPage - 1) * requestedPageSize)
                    .Take(requestedPageSize)
                    .ToList();

                await AttachDisplayOrderIdsAsync(customerUserId, result.Data.Items, cancellationToken, farmerLinkIdBySellId);
                await EnrichOrderListPaymentsAsync(customerUserId, result.Data.Items, cancellationToken);
            }
            return result.Success ? Ok(result) : BadRequest(result);
        }

        /// <summary>
        /// Retrieves complete details for a single customer order by numeric ID or order code (e.g. ORD-0001).
        /// Enforces strict ownership: customers can only view their own orders.
        /// </summary>
        [HttpGet("{id}")]
        [ProducesResponseType(typeof(ApiResponse<CustomerOrderDetailDto>), StatusCodes.Status200OK)]
        [ProducesResponseType(typeof(ApiResponse<CustomerOrderDetailDto>), StatusCodes.Status400BadRequest)]
        [ProducesResponseType(typeof(ApiResponse<CustomerOrderDetailDto>), StatusCodes.Status404NotFound)]
        [ProducesResponseType(StatusCodes.Status401Unauthorized)]
        [ProducesResponseType(StatusCodes.Status403Forbidden)]
        public async Task<IActionResult> GetOrderById(
            [FromRoute] string id,
            CancellationToken cancellationToken)
        {
            if (!TryGetAuthenticatedCustomerUserId(out long customerUserId))
            {
                return Unauthorized(ApiResponse<CustomerOrderDetailDto>.Fail("Invalid or missing customer authentication claim."));
            }

            if (string.IsNullOrWhiteSpace(id))
            {
                return BadRequest(ApiResponse<CustomerOrderDetailDto>.Fail("Order identifier is required."));
            }

            if (id.StartsWith("FS-", StringComparison.OrdinalIgnoreCase))
            {
                var db = HttpContext.RequestServices.GetRequiredService<AppDbContext>();
                var row = await (
                    from link in db.CustomerFarmerOrderLinks.AsNoTracking()
                    join sale in db.FarmerSellProducts.AsNoTracking() on link.FarmerSellProductId equals sale.Id
                    join farmer in db.Farmers.AsNoTracking() on sale.FarmerId equals farmer.Id
                    join user in db.Users.AsNoTracking() on farmer.UserId equals user.Id
                    join mySale in db.FarmerMySales.AsNoTracking() on link.FarmerMySaleId equals mySale.Id into mySaleGroup
                    from ms in mySaleGroup.DefaultIfEmpty()
                    where link.CustomerUserId == customerUserId && link.OrderCode == id && sale.IsActive
                    select new
                    {
                        LinkId = link.Id,
                        Sale = sale,
                        MySale = ms,
                        SellerName = !string.IsNullOrWhiteSpace(farmer.FarmName) ? farmer.FarmName! : user.FullName
                    }).FirstOrDefaultAsync(cancellationToken);

                if (row == null)
                {
                    return NotFound(ApiResponse<CustomerOrderDetailDto>.Fail("Order not found."));
                }

                var s = row.Sale;
                var farmerDto = new CustomerOrderDetailDto
                {
                    Id = s.Id,
                    OrderId = s.SaleCode,
                    DisplayOrderId = await ResolveDisplayOrderIdAsync(customerUserId, s.Id, s.SaleCode, cancellationToken, row.LinkId),
                    OrderDate = DateTime.SpecifyKind(s.CreatedAt, DateTimeKind.Utc),
                    Product = s.CropName,
                    Category = s.CropVariety,
                    Quantity = s.SellingQuantity,
                    Unit = s.Unit,
                    UnitPrice = s.PricePerUnit,
                    TotalAmount = s.TotalAmount,
                    OrderTotal = s.TotalAmount,
                    OrderStatus = row.MySale != null ? row.MySale.Status : s.Status,
                    OtpStatus = s.OtpStatus ?? "Pending",
                    PaymentStatus = row.MySale != null ? row.MySale.PaymentStatus : "Pending",
                    SellerName = row.SellerName,
                    DeliveryAddress = s.PickupLocation
                };
                await EnrichOrderDetailPaymentAsync(customerUserId, farmerDto, cancellationToken);
                return Ok(ApiResponse<CustomerOrderDetailDto>.Ok(farmerDto, "Order details retrieved."));
            }

            if (id.StartsWith("MM-", StringComparison.OrdinalIgnoreCase))
            {
                var db = HttpContext.RequestServices.GetRequiredService<AppDbContext>();
                var s = await db.MiddlemanSales
                    .AsNoTracking()
                    .FirstOrDefaultAsync(m =>
                        m.SaleCode == id &&
                        m.BuyerType == "Customer" &&
                        m.BuyerId == customerUserId.ToString(),
                        cancellationToken);

                if (s == null)
                {
                    return NotFound(ApiResponse<CustomerOrderDetailDto>.Fail("Order not found."));
                }

                var mmDto = await BuildMiddlemanLegacyOrderDetailAsync(s, cancellationToken);
                mmDto.DisplayOrderId = await ResolveDisplayOrderIdAsync(customerUserId, s.Id, s.SaleCode, cancellationToken);
                await EnrichOrderDetailPaymentAsync(customerUserId, mmDto, cancellationToken);
                return Ok(ApiResponse<CustomerOrderDetailDto>.Ok(mmDto, "Order details retrieved."));
            }

            var result = await _orderService.GetOrderByIdAsync(customerUserId, id, cancellationToken);
            if (!result.Success)
            {
                if (result.Message.Contains("not found", StringComparison.OrdinalIgnoreCase))
                {
                    return NotFound(result);
                }

                return BadRequest(result);
            }

            if (result.Data != null)
            {
                result.Data.DisplayOrderId = await ResolveDisplayOrderIdAsync(customerUserId, result.Data.Id, result.Data.OrderId, cancellationToken);
                await EnrichOrderDetailPaymentAsync(customerUserId, result.Data, cancellationToken);
            }

            return Ok(result);
        }

        private async Task AttachDisplayOrderIdsAsync(
            long customerUserId,
            IReadOnlyList<CustomerOrderListDto> items,
            CancellationToken ct,
            IReadOnlyDictionary<long, long>? farmerLinkIdBySellId = null)
        {
            if (items == null || items.Count == 0) return;

            await using var conn = new MySqlConnector.MySqlConnection(_connectionString);
            await conn.OpenAsync(ct);

            var existing = new Dictionary<(string SellerType, long SourceId), string>();
            await using (var cmd = new MySqlConnector.MySqlCommand(
                "SELECT seller_type, source_order_id, display_order_code FROM customer_display_order_codes WHERE customer_user_id = @uid ORDER BY id ASC;", conn))
            {
                cmd.Parameters.AddWithValue("@uid", customerUserId);
                await using var r = await cmd.ExecuteReaderAsync(ct);
                while (await r.ReadAsync(ct))
                {
                    var key = (r.GetString(0), r.GetInt64(1));
                    if (!existing.ContainsKey(key))
                    {
                        existing[key] = r.GetString(2);
                    }
                }
            }

            foreach (var item in items)
            {
                string sellerType = InferSellerType(item.OrderId, null);
                // Legacy Farmer orders (pre-Dec 21) were keyed by customer_farmer_order_links.id;
                // newer Farmer orders are keyed by farmer_sell_products.id. Check legacy link_id
                // and fsp_id before ever allocating a new ORD-XXXX code.
                if (sellerType == "Farmer" &&
                    farmerLinkIdBySellId != null &&
                    farmerLinkIdBySellId.TryGetValue(item.Id, out long linkId) &&
                    existing.TryGetValue(("Farmer", linkId), out var legacyFarmerCode))
                {
                    item.DisplayOrderId = legacyFarmerCode;
                }
                else if (existing.TryGetValue((sellerType, item.Id), out var code))
                {
                    item.DisplayOrderId = code;
                }
                else if (item.Id > 0)
                {
                    code = await AllocateDisplayOrderIdAsync(conn, customerUserId, sellerType, item.Id, ct);
                    existing[(sellerType, item.Id)] = code;
                    item.DisplayOrderId = code;
                }
            }
        }

        private async Task<string> ResolveDisplayOrderIdAsync(
            long customerUserId,
            long sourceOrderId,
            string orderCode,
            CancellationToken ct,
            long? legacyFarmerLinkId = null)
        {
            await using var conn = new MySqlConnector.MySqlConnection(_connectionString);
            await conn.OpenAsync(ct);
            string sellerType = InferSellerType(orderCode, null);

            if (sellerType == "Farmer" && legacyFarmerLinkId.HasValue && legacyFarmerLinkId.Value > 0)
            {
                await using var legacyCmd = new MySqlConnector.MySqlCommand(
                    "SELECT display_order_code FROM customer_display_order_codes WHERE customer_user_id = @uid AND seller_type = 'Farmer' AND source_order_id = @lid LIMIT 1;", conn);
                legacyCmd.Parameters.AddWithValue("@uid", customerUserId);
                legacyCmd.Parameters.AddWithValue("@lid", legacyFarmerLinkId.Value);
                var legacyVal = await legacyCmd.ExecuteScalarAsync(ct);
                if (legacyVal != null && legacyVal != DBNull.Value) return legacyVal.ToString()!;
            }

            await using (var cmd = new MySqlConnector.MySqlCommand(
                "SELECT display_order_code FROM customer_display_order_codes WHERE customer_user_id = @uid AND seller_type = @st AND source_order_id = @sid LIMIT 1;", conn))
            {
                cmd.Parameters.AddWithValue("@uid", customerUserId);
                cmd.Parameters.AddWithValue("@st", sellerType);
                cmd.Parameters.AddWithValue("@sid", sourceOrderId);
                var val = await cmd.ExecuteScalarAsync(ct);
                if (val != null && val != DBNull.Value) return val.ToString()!;
            }

            if (sourceOrderId > 0)
            {
                return await AllocateDisplayOrderIdAsync(conn, customerUserId, sellerType, sourceOrderId, ct);
            }

            return null;
        }

        private static string InferSellerType(string? orderCode, string? sellerType)
        {
            if (!string.IsNullOrWhiteSpace(sellerType)) return sellerType.Trim();
            if (!string.IsNullOrWhiteSpace(orderCode))
            {
                if (orderCode.StartsWith("FS-", StringComparison.OrdinalIgnoreCase) ||
                    orderCode.StartsWith("FM-", StringComparison.OrdinalIgnoreCase)) return "Farmer";
                if (orderCode.StartsWith("ORD-MM-", StringComparison.OrdinalIgnoreCase) ||
                    orderCode.StartsWith("CUS-SAL-", StringComparison.OrdinalIgnoreCase) ||
                    orderCode.StartsWith("MM-", StringComparison.OrdinalIgnoreCase)) return "Middleman";
            }
            return "Vendor";
        }

        private static async Task<string> AllocateDisplayOrderIdAsync(MySqlConnector.MySqlConnection conn, long customerUserId, string sellerType, long sourceOrderId, CancellationToken ct)
        {
            await using var tx = await conn.BeginTransactionAsync(ct);

            await using (var initCmd = new MySqlConnector.MySqlCommand(
                "INSERT IGNORE INTO customer_order_sequences (customer_user_id, next_seq) VALUES (@uid, 1);", conn, tx))
            {
                initCmd.Parameters.AddWithValue("@uid", customerUserId);
                await initCmd.ExecuteNonQueryAsync(ct);
            }

            int seq = 1;
            await using (var lockCmd = new MySqlConnector.MySqlCommand(
                "SELECT next_seq FROM customer_order_sequences WHERE customer_user_id = @uid FOR UPDATE;", conn, tx))
            {
                lockCmd.Parameters.AddWithValue("@uid", customerUserId);
                var obj = await lockCmd.ExecuteScalarAsync(ct);
                seq = obj != null && obj != DBNull.Value ? Convert.ToInt32(obj) : 1;
            }

            string displayCode = $"ORD-{seq:D4}";

            await using (var insCmd = new MySqlConnector.MySqlCommand(
                "INSERT IGNORE INTO customer_display_order_codes (customer_user_id, seller_type, source_order_id, display_order_code, created_at) VALUES (@uid, @st, @sid, @code, UTC_TIMESTAMP(6));", conn, tx))
            {
                insCmd.Parameters.AddWithValue("@uid", customerUserId);
                insCmd.Parameters.AddWithValue("@st", sellerType);
                insCmd.Parameters.AddWithValue("@sid", sourceOrderId);
                insCmd.Parameters.AddWithValue("@code", displayCode);
                int rows = await insCmd.ExecuteNonQueryAsync(ct);
                if (rows > 0)
                {
                    await using var updCmd = new MySqlConnector.MySqlCommand(
                        "UPDATE customer_order_sequences SET next_seq = next_seq + 1 WHERE customer_user_id = @uid;", conn, tx);
                    updCmd.Parameters.AddWithValue("@uid", customerUserId);
                    await updCmd.ExecuteNonQueryAsync(ct);
                }
                else
                {
                    await using var rereadCmd = new MySqlConnector.MySqlCommand(
                        "SELECT display_order_code FROM customer_display_order_codes WHERE customer_user_id = @uid AND seller_type = @st AND source_order_id = @sid LIMIT 1;", conn, tx);
                    rereadCmd.Parameters.AddWithValue("@uid", customerUserId);
                    rereadCmd.Parameters.AddWithValue("@st", sellerType);
                    rereadCmd.Parameters.AddWithValue("@sid", sourceOrderId);
                    var existing = await rereadCmd.ExecuteScalarAsync(ct);
                    if (existing != null && existing != DBNull.Value)
                    {
                        displayCode = existing.ToString()!;
                    }
                }
            }

            await tx.CommitAsync(ct);
            return displayCode;
        }

        /// <summary>
        /// Downloads a single PDF invoice for an order owned by the authenticated customer.
        /// </summary>
        [HttpGet("{id}/invoice")]
        [ProducesResponseType(typeof(FileContentResult), StatusCodes.Status200OK)]
        [ProducesResponseType(StatusCodes.Status401Unauthorized)]
        [ProducesResponseType(StatusCodes.Status404NotFound)]
        public async Task<IActionResult> DownloadInvoice(
            [FromRoute] string id,
            CancellationToken cancellationToken)
        {
            if (!TryGetAuthenticatedCustomerUserId(out long customerUserId))
            {
                return Unauthorized(ApiResponse<object>.Fail("Invalid or missing customer authentication claim."));
            }

            if (string.IsNullOrWhiteSpace(id))
            {
                return BadRequest(ApiResponse<object>.Fail("Order identifier is required."));
            }

            if (id.StartsWith("FS-", StringComparison.OrdinalIgnoreCase))
            {
                var db = HttpContext.RequestServices.GetRequiredService<AppDbContext>();
                var row = await (
                    from link in db.CustomerFarmerOrderLinks.AsNoTracking()
                    join sale in db.FarmerSellProducts.AsNoTracking() on link.FarmerSellProductId equals sale.Id
                    join farmer in db.Farmers.AsNoTracking() on sale.FarmerId equals farmer.Id
                    join user in db.Users.AsNoTracking() on farmer.UserId equals user.Id
                    join mySale in db.FarmerMySales.AsNoTracking() on link.FarmerMySaleId equals mySale.Id into mySaleGroup
                    from ms in mySaleGroup.DefaultIfEmpty()
                    where link.CustomerUserId == customerUserId && link.OrderCode == id && sale.IsActive
                    select new
                    {
                        LinkId = link.Id,
                        Sale = sale,
                        MySale = ms,
                        SellerName = !string.IsNullOrWhiteSpace(farmer.FarmName) ? farmer.FarmName! : user.FullName
                    }).FirstOrDefaultAsync(cancellationToken);

                if (row == null)
                {
                    return NotFound(ApiResponse<CustomerOrderDetailDto>.Fail("Order not found."));
                }

                var s = row.Sale;
                var farmerDto = new CustomerOrderDetailDto
                {
                    Id = s.Id,
                    OrderId = s.SaleCode,
                    DisplayOrderId = await ResolveDisplayOrderIdAsync(customerUserId, s.Id, s.SaleCode, cancellationToken, row.LinkId),
                    OrderDate = DateTime.SpecifyKind(s.CreatedAt, DateTimeKind.Utc),
                    Product = s.CropName,
                    Category = s.CropVariety,
                    Quantity = s.SellingQuantity,
                    Unit = s.Unit,
                    UnitPrice = s.PricePerUnit,
                    TotalAmount = s.TotalAmount,
                    OrderTotal = s.TotalAmount,
                    OrderStatus = row.MySale != null ? row.MySale.Status : s.Status,
                    OtpStatus = s.OtpStatus ?? "Pending",
                    PaymentStatus = row.MySale != null ? row.MySale.PaymentStatus : "Pending",
                    SellerName = row.SellerName,
                    DeliveryAddress = s.PickupLocation
                };
                await EnrichOrderDetailPaymentAsync(customerUserId, farmerDto, cancellationToken);
                return Ok(ApiResponse<CustomerOrderDetailDto>.Ok(farmerDto, "Order details retrieved."));
            }

            if (id.StartsWith("MM-", StringComparison.OrdinalIgnoreCase))
            {
                var db = HttpContext.RequestServices.GetRequiredService<AppDbContext>();
                var s = await db.MiddlemanSales
                    .AsNoTracking()
                    .FirstOrDefaultAsync(m =>
                        m.SaleCode == id &&
                        m.BuyerType == "Customer" &&
                        m.BuyerId == customerUserId.ToString(),
                        cancellationToken);

                if (s == null)
                {
                    return NotFound(ApiResponse<CustomerOrderDetailDto>.Fail("Order not found."));
                }

                var mmDto = await BuildMiddlemanLegacyOrderDetailAsync(s, cancellationToken);
                mmDto.DisplayOrderId = await ResolveDisplayOrderIdAsync(customerUserId, s.Id, s.SaleCode, cancellationToken);
                await EnrichOrderDetailPaymentAsync(customerUserId, mmDto, cancellationToken);
                return Ok(ApiResponse<CustomerOrderDetailDto>.Ok(mmDto, "Order details retrieved."));
            }

            var result = await _orderService.GetOrderByIdAsync(customerUserId, id, cancellationToken);
            if (!result.Success || result.Data == null)
            {
                return NotFound(ApiResponse<object>.Fail(result.Message ?? "Order not found."));
            }

            var pdfBytes = CustomerInvoicePdfGenerator.Generate(result.Data);
            var safeCode = string.IsNullOrWhiteSpace(result.Data.OrderId) ? id : result.Data.OrderId;
            return File(pdfBytes, "application/pdf", $"Invoice_{safeCode}.pdf");
        }

        /// <summary>
        /// Downloads all eligible order invoices for the authenticated customer as separate PDFs inside one ZIP archive.
        /// </summary>
        [HttpGet("invoices/bulk")]
        [ProducesResponseType(typeof(FileContentResult), StatusCodes.Status200OK)]
        [ProducesResponseType(StatusCodes.Status401Unauthorized)]
        [ProducesResponseType(StatusCodes.Status404NotFound)]
        public async Task<IActionResult> DownloadBulkInvoices(
            [FromQuery] string? orderIds,
            CancellationToken cancellationToken)
        {
            if (!TryGetAuthenticatedCustomerUserId(out long customerUserId))
            {
                return Unauthorized(ApiResponse<object>.Fail("Invalid or missing customer authentication claim."));
            }

            var requestedSet = string.IsNullOrWhiteSpace(orderIds)
                ? null
                : new HashSet<string>(
                    orderIds.Split(',', StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries),
                    StringComparer.OrdinalIgnoreCase);

            var listResult = await _orderService.GetOrdersAsync(
                customerUserId,
                new CustomerOrderQueryDto { Page = 1, PageSize = 500 },
                cancellationToken);

            var orders = listResult.Data?.Items ?? new List<CustomerOrderListDto>();
            var eligible = orders.Where(o =>
                !string.Equals(o.OrderStatus, "Cancelled", StringComparison.OrdinalIgnoreCase) &&
                !string.Equals(o.OrderStatus, "Rejected", StringComparison.OrdinalIgnoreCase) &&
                (requestedSet == null || requestedSet.Contains(o.OrderId) || requestedSet.Contains(o.Id.ToString())))
                .ToList();

            if (eligible.Count == 0)
            {
                return NotFound(ApiResponse<object>.Fail("No eligible invoices found for download."));
            }

            using var zipStream = new MemoryStream();
            using (var archive = new ZipArchive(zipStream, ZipArchiveMode.Create, leaveOpen: true))
            {
                foreach (var item in eligible)
                {
                    var detailRes = await _orderService.GetOrderByIdAsync(customerUserId, item.OrderId, cancellationToken);
                    if (!detailRes.Success || detailRes.Data == null) continue;

                    var pdfBytes = CustomerInvoicePdfGenerator.Generate(detailRes.Data);
                    var entryName = $"Invoice_{detailRes.Data.OrderId}.pdf";
                    var entry = archive.CreateEntry(entryName, CompressionLevel.Optimal);
                    await using var entryStream = entry.Open();
                    await entryStream.WriteAsync(pdfBytes, cancellationToken);
                }
            }

            return File(zipStream.ToArray(), "application/zip", $"AgriConnect_Invoices_{DateTime.UtcNow:yyyyMMdd}.zip");
        }

        /// <summary>
        /// Retrieves vendor bank payment details strictly for an order owned by the authenticated customer.
        /// Returns 404 if the order does not exist or belongs to another customer.
        /// </summary>
        [HttpGet("{id}/payment-details")]
        [ProducesResponseType(typeof(ApiResponse<CustomerOrderPaymentDetailsDto>), StatusCodes.Status200OK)]
        [ProducesResponseType(typeof(ApiResponse<CustomerOrderPaymentDetailsDto>), StatusCodes.Status400BadRequest)]
        [ProducesResponseType(typeof(ApiResponse<CustomerOrderPaymentDetailsDto>), StatusCodes.Status404NotFound)]
        [ProducesResponseType(StatusCodes.Status401Unauthorized)]
        [ProducesResponseType(StatusCodes.Status403Forbidden)]
        public async Task<IActionResult> GetOrderPaymentDetails(
            [FromRoute] string id,
            [FromQuery] decimal? amount = null,
            CancellationToken cancellationToken = default)
        {
            if (!TryGetAuthenticatedCustomerUserId(out long customerUserId))
            {
                return Unauthorized(ApiResponse<CustomerOrderPaymentDetailsDto>.Fail("Invalid or missing customer authentication claim."));
            }

            if (string.IsNullOrWhiteSpace(id))
            {
                return BadRequest(ApiResponse<CustomerOrderPaymentDetailsDto>.Fail("Order identifier is required."));
            }

            var (statusCode, response) = await _orderService.GetOrderPaymentDetailsAsync(customerUserId, id, amount, cancellationToken);
            return StatusCode(statusCode, response);
        }

        /// <summary>
        /// Retrieves the authoritative payment summary and full attempt history for an order owned
        /// by the authenticated Customer across Vendor, Farmer (FS-), Middleman (ORD-MM-), and legacy MM-.
        /// </summary>
        [HttpGet("{id}/payments")]
        [ProducesResponseType(typeof(ApiResponse<CustomerOrderPaymentsSummaryDto>), StatusCodes.Status200OK)]
        [ProducesResponseType(typeof(ApiResponse<CustomerOrderPaymentsSummaryDto>), StatusCodes.Status400BadRequest)]
        [ProducesResponseType(typeof(ApiResponse<CustomerOrderPaymentsSummaryDto>), StatusCodes.Status404NotFound)]
        [ProducesResponseType(typeof(ApiResponse<CustomerOrderPaymentsSummaryDto>), StatusCodes.Status409Conflict)]
        [ProducesResponseType(StatusCodes.Status401Unauthorized)]
        public async Task<IActionResult> GetOrderPayments(
            [FromRoute] string id,
            CancellationToken cancellationToken)
        {
            if (!TryGetAuthenticatedCustomerUserId(out long customerUserId))
            {
                return Unauthorized(ApiResponse<CustomerOrderPaymentsSummaryDto>.Fail("Invalid or missing customer authentication claim."));
            }

            if (string.IsNullOrWhiteSpace(id))
            {
                return BadRequest(ApiResponse<CustomerOrderPaymentsSummaryDto>.Fail("Order identifier is required."));
            }

            var (statusCode, response) = await _orderService.GetOrderPaymentsAsync(customerUserId, id, cancellationToken);
            return StatusCode(statusCode, response);
        }

        private async Task EnrichOrderListPaymentsAsync(
            long customerUserId,
            IReadOnlyList<CustomerOrderListDto> items,
            CancellationToken cancellationToken)
        {
            if (items == null || items.Count == 0) return;

            var codes = items
                .Select(i => i.OrderId)
                .Where(c => !string.IsNullOrWhiteSpace(c))
                .Distinct(StringComparer.OrdinalIgnoreCase)
                .ToList();

            var batch = await _orderService.GetPaymentSummariesBatchAsync(customerUserId, codes, cancellationToken);
            var map = batch
                .GroupBy(b => b.OrderCode.Trim(), StringComparer.OrdinalIgnoreCase)
                .ToDictionary(g => g.Key, g => g.First(), StringComparer.OrdinalIgnoreCase);

            foreach (var item in items)
            {
                bool isCancelled = string.Equals(item.OrderStatus, "Cancelled", StringComparison.OrdinalIgnoreCase) ||
                                   string.Equals(item.OrderStatus, "Canceled", StringComparison.OrdinalIgnoreCase) ||
                                   string.Equals(item.OrderStatus, "Rejected", StringComparison.OrdinalIgnoreCase);

                map.TryGetValue(item.OrderId?.Trim() ?? string.Empty, out var pay);
                decimal verified = pay != null ? pay.VerifiedPaidAmount : item.AmountPaid;
                if (verified <= 0m && item.AmountPaid > 0m) verified = item.AmountPaid;
                decimal pending = pay?.PendingVerificationAmount ?? 0m;
                string? method = !string.IsNullOrWhiteSpace(pay?.PaymentMethod) ? pay!.PaymentMethod : item.PaymentMethod;
                string? fallbackStatus = !string.IsNullOrWhiteSpace(pay?.PaymentStatus) ? pay!.PaymentStatus : item.PaymentStatus;

                var snap = AgriPurchaseBilling.Application.Helpers.PaymentCalculationHelper.ComputeBalances(
                    item.TotalAmount,
                    verified,
                    pending,
                    method,
                    isCancelled,
                    hasRejectedAttempt: string.Equals(fallbackStatus, "Rejected", StringComparison.OrdinalIgnoreCase),
                    fallbackStatus: fallbackStatus);

                item.OrderTotal = snap.OrderTotal;
                item.AmountPaid = snap.VerifiedPaidAmount;
                item.VerifiedPaidAmount = snap.VerifiedPaidAmount;
                item.PendingVerificationAmount = snap.PendingVerificationAmount;
                item.RemainingBalance = snap.RemainingBalance;
                item.AvailableToPay = snap.AvailableToPay;
                item.CanMakePayment = snap.CanMakePayment;
                item.PaymentMethod = method;
                if (!string.IsNullOrWhiteSpace(pay?.PaymentStatus))
                {
                    item.PaymentStatus = pay!.PaymentStatus;
                }
                else if (isCancelled)
                {
                    item.PaymentStatus = "Cancelled";
                }
                else if (string.IsNullOrWhiteSpace(item.PaymentStatus))
                {
                    item.PaymentStatus = "Unpaid";
                }
            }
        }

        private async Task EnrichOrderDetailPaymentAsync(
            long customerUserId,
            CustomerOrderDetailDto dto,
            CancellationToken cancellationToken)
        {
            if (dto == null || string.IsNullOrWhiteSpace(dto.OrderId)) return;

            var (statusCode, response) = await _orderService.GetOrderPaymentsAsync(customerUserId, dto.OrderId, cancellationToken);
            if (statusCode == 200 && response.Success && response.Data != null)
            {
                var p = response.Data;
                dto.OrderTotal = p.OrderTotal;
                dto.AmountPaid = p.VerifiedPaidAmount;
                dto.VerifiedPaidAmount = p.VerifiedPaidAmount;
                dto.PendingVerificationAmount = p.PendingVerificationAmount;
                dto.RemainingBalance = p.RemainingBalance;
                dto.AvailableToPay = p.AvailableToPay;
                dto.CanMakePayment = p.CanMakePayment;
                dto.PaymentMethod = p.PaymentMethod ?? dto.PaymentMethod;
                if (string.Equals(p.PaymentStatus, "Partially Paid", StringComparison.OrdinalIgnoreCase))
                {
                    dto.PaymentStatus = "Partial";
                }
                else if (!string.IsNullOrWhiteSpace(p.PaymentStatus))
                {
                    dto.PaymentStatus = p.PaymentStatus;
                }
                return;
            }

            // Fallback when SP is not yet deployed in the environment
            bool isCancelled = string.Equals(dto.OrderStatus, "Cancelled", StringComparison.OrdinalIgnoreCase) ||
                               string.Equals(dto.OrderStatus, "Canceled", StringComparison.OrdinalIgnoreCase) ||
                               string.Equals(dto.OrderStatus, "Rejected", StringComparison.OrdinalIgnoreCase);
            var snap = AgriPurchaseBilling.Application.Helpers.PaymentCalculationHelper.ComputeBalances(
                dto.TotalAmount,
                dto.AmountPaid,
                0m,
                dto.PaymentMethod,
                isCancelled,
                fallbackStatus: dto.PaymentStatus);
            dto.OrderTotal = snap.OrderTotal;
            dto.VerifiedPaidAmount = snap.VerifiedPaidAmount;
            dto.RemainingBalance = snap.RemainingBalance;
            dto.AvailableToPay = snap.AvailableToPay;
            dto.CanMakePayment = snap.CanMakePayment;
        }

        [HttpGet("{id}/tracking")]
        [ProducesResponseType(typeof(ApiResponse<object>), StatusCodes.Status200OK)]
        [ProducesResponseType(StatusCodes.Status401Unauthorized)]
        [ProducesResponseType(StatusCodes.Status404NotFound)]
        public async Task<IActionResult> GetLiveVehicleTracking(string id, [FromQuery] string? txn, CancellationToken cancellationToken)
        {
            if (!TryGetAuthenticatedCustomerUserId(out long customerUserId))
            {
                return Unauthorized(ApiResponse<object>.Fail("Invalid or missing customer authentication claim."));
            }

            string trimmed = (id ?? string.Empty).Trim();
            long.TryParse(trimmed, out long numericId);

            var sale = await _dbContext.VpSales
                .AsNoTracking()
                .Where(s => s.CustomerUserId == customerUserId
                         && (s.Id == numericId || s.OrderCode == trimmed || s.SaleCode == trimmed))
                .Select(s => new
                {
                    s.Id,
                    s.VendorId,
                    s.OrderCode,
                    s.SaleCode,
                    s.OrderStatus,
                    s.ExpectedDeliveryDate,
                    s.CreatedAt,
                    s.UpdatedAt
                })
                .FirstOrDefaultAsync(cancellationToken);

            if (sale == null)
            {
                await using var mmConn = new MySqlConnector.MySqlConnection(_connectionString);
                await mmConn.OpenAsync(cancellationToken);
                await using var mmCmd = new MySqlConnector.MySqlCommand(@"
                    SELECT d.sale_id, d.sale_code, d.transporter_name, d.vehicle_number,
                           d.driver_name, d.driver_contact, d.lr_number, d.dispatch_date,
                           d.expected_delivery_date, d.shipment_status,
                           d.details_saved_at, d.dispatched_at, d.delivered_at
                    FROM middleman_customer_order_dispatches d
                    WHERE d.sale_id = @p_num
                       OR (d.sale_code IS NOT NULL AND (d.sale_code = @p_raw OR (@p_txn <> '' AND d.sale_code = @p_txn)))
                    ORDER BY d.id DESC
                    LIMIT 1;", mmConn);
                mmCmd.Parameters.AddWithValue("@p_num", numericId);
                mmCmd.Parameters.AddWithValue("@p_raw", trimmed);
                mmCmd.Parameters.AddWithValue("@p_txn", txn?.Trim() ?? string.Empty);

                await using var mr = await mmCmd.ExecuteReaderAsync(cancellationToken);
                if (!await mr.ReadAsync(cancellationToken))
                {
                    return NotFound(ApiResponse<object>.Fail("Order not found."));
                }

                var mmShipment = mr.IsDBNull(mr.GetOrdinal("shipment_status")) ? null : mr.GetString("shipment_status");
                var mmSavedAt = mr.IsDBNull(mr.GetOrdinal("details_saved_at")) ? (DateTime?)null : DateTime.SpecifyKind(mr.GetDateTime("details_saved_at"), DateTimeKind.Utc);
                var mmDispatchedAt = mr.IsDBNull(mr.GetOrdinal("dispatched_at")) ? (DateTime?)null : DateTime.SpecifyKind(mr.GetDateTime("dispatched_at"), DateTimeKind.Utc);
                var mmDeliveredAt = mr.IsDBNull(mr.GetOrdinal("delivered_at")) ? (DateTime?)null : DateTime.SpecifyKind(mr.GetDateTime("delivered_at"), DateTimeKind.Utc);
                var mmSaleId = mr.GetInt64("sale_id");
                var mmSaleCode = mr.IsDBNull(mr.GetOrdinal("sale_code")) ? trimmed : mr.GetString("sale_code");

                var mmMilestones = new[]
                {
                    new { key = "accepted", label = "Order Accepted", completed = true, timestamp = mmSavedAt },
                    new { key = "transport_added", label = "Transport Details Added", completed = mmSavedAt.HasValue, timestamp = mmSavedAt },
                    new { key = "dispatched", label = "Dispatched", completed = mmDispatchedAt.HasValue || string.Equals(mmShipment, "Dispatched", StringComparison.OrdinalIgnoreCase) || string.Equals(mmShipment, "Delivered", StringComparison.OrdinalIgnoreCase), timestamp = mmDispatchedAt },
                    new { key = "delivered", label = "Delivered", completed = mmDeliveredAt.HasValue || string.Equals(mmShipment, "Delivered", StringComparison.OrdinalIgnoreCase), timestamp = mmDeliveredAt }
                };

                return Ok(ApiResponse<object>.Ok(new
                {
                    orderId = mmSaleId,
                    orderCode = mmSaleCode,
                    saleCode = mmSaleCode,
                    orderStatus = mmShipment ?? "Accepted",
                    shipmentStatus = mmShipment,
                    transporterName = mr.IsDBNull(mr.GetOrdinal("transporter_name")) ? null : mr.GetString("transporter_name"),
                    vehicleNumber = mr.IsDBNull(mr.GetOrdinal("vehicle_number")) ? null : mr.GetString("vehicle_number"),
                    driverName = mr.IsDBNull(mr.GetOrdinal("driver_name")) ? null : mr.GetString("driver_name"),
                    driverContact = mr.IsDBNull(mr.GetOrdinal("driver_contact")) ? null : mr.GetString("driver_contact"),
                    lrNumber = mr.IsDBNull(mr.GetOrdinal("lr_number")) ? null : mr.GetString("lr_number"),
                    dispatchDate = mr.IsDBNull(mr.GetOrdinal("dispatch_date")) ? null : mr.GetDateTime("dispatch_date").ToString("yyyy-MM-dd"),
                    expectedDeliveryDate = mr.IsDBNull(mr.GetOrdinal("expected_delivery_date")) ? null : mr.GetDateTime("expected_delivery_date").ToString("yyyy-MM-dd"),
                    actualDeliveryDate = mmDeliveredAt,
                    milestones = mmMilestones
                }));
            }

            string? transporterName = null;
            string? vehicleNumber = null;
            string? driverName = null;
            string? driverContact = null;
            string? lrNumber = null;
            string? dispatchDate = null;
            string? expectedDeliveryDate = sale.ExpectedDeliveryDate?.ToString("yyyy-MM-dd");
            string? shipmentStatus = null;
            DateTime? detailsSavedAt = null;
            DateTime? dispatchedAt = null;
            DateTime? deliveredAt = null;

            var connStr = _dbContext.Database.GetConnectionString();
            if (!string.IsNullOrWhiteSpace(connStr))
            {
                await using var conn = new MySqlConnector.MySqlConnection(connStr);
                await conn.OpenAsync(cancellationToken);
                await using var cmd = new MySqlConnector.MySqlCommand("CALL sp_vp_order_dispatch_get(@p_vendor, @p_order_id);", conn);
                cmd.Parameters.AddWithValue("@p_vendor", sale.VendorId);
                cmd.Parameters.AddWithValue("@p_order_id", sale.Id);

                await using var reader = await cmd.ExecuteReaderAsync(cancellationToken);
                if (await reader.ReadAsync(cancellationToken))
                {
                    transporterName = reader.IsDBNull(reader.GetOrdinal("transporter_name")) ? null : reader.GetString("transporter_name");
                    vehicleNumber = reader.IsDBNull(reader.GetOrdinal("vehicle_number")) ? null : reader.GetString("vehicle_number");
                    driverName = reader.IsDBNull(reader.GetOrdinal("driver_name")) ? null : reader.GetString("driver_name");
                    driverContact = reader.IsDBNull(reader.GetOrdinal("driver_contact")) ? null : reader.GetString("driver_contact");
                    lrNumber = reader.IsDBNull(reader.GetOrdinal("lr_number")) ? null : reader.GetString("lr_number");
                    dispatchDate = reader.IsDBNull(reader.GetOrdinal("dispatch_date")) ? null : reader.GetDateTime("dispatch_date").ToString("yyyy-MM-dd");
                    if (!reader.IsDBNull(reader.GetOrdinal("expected_delivery_date")))
                    {
                        expectedDeliveryDate = reader.GetDateTime("expected_delivery_date").ToString("yyyy-MM-dd");
                    }
                    shipmentStatus = reader.IsDBNull(reader.GetOrdinal("shipment_status")) ? null : reader.GetString("shipment_status");
                    detailsSavedAt = reader.IsDBNull(reader.GetOrdinal("details_saved_at")) ? null : DateTime.SpecifyKind(reader.GetDateTime("details_saved_at"), DateTimeKind.Utc);
                    dispatchedAt = reader.IsDBNull(reader.GetOrdinal("dispatched_at")) ? null : DateTime.SpecifyKind(reader.GetDateTime("dispatched_at"), DateTimeKind.Utc);
                    deliveredAt = reader.IsDBNull(reader.GetOrdinal("delivered_at")) ? null : DateTime.SpecifyKind(reader.GetDateTime("delivered_at"), DateTimeKind.Utc);
                }
                await reader.CloseAsync();

                if (transporterName == null && sale.VendorId == 0)
                {
                    await using var mcCmd = new MySqlConnector.MySqlCommand(@"
                        SELECT transporter_name, vehicle_number, driver_name, driver_contact,
                               lr_number, dispatch_date, expected_delivery_date, shipment_status,
                               details_saved_at, dispatched_at, delivered_at
                        FROM middleman_customer_order_dispatches
                        WHERE sale_id = @p_sid
                           OR (sale_code IS NOT NULL AND (sale_code = @p_scode OR (@p_txn <> '' AND sale_code = @p_txn)))
                        ORDER BY id DESC
                        LIMIT 1;", conn);
                    mcCmd.Parameters.AddWithValue("@p_sid", sale.Id);
                    mcCmd.Parameters.AddWithValue("@p_scode", sale.SaleCode ?? string.Empty);
                    mcCmd.Parameters.AddWithValue("@p_txn", txn?.Trim() ?? string.Empty);
                    await using var mcr = await mcCmd.ExecuteReaderAsync(cancellationToken);
                    if (await mcr.ReadAsync(cancellationToken))
                    {
                        transporterName = mcr.IsDBNull(mcr.GetOrdinal("transporter_name")) ? null : mcr.GetString("transporter_name");
                        vehicleNumber = mcr.IsDBNull(mcr.GetOrdinal("vehicle_number")) ? null : mcr.GetString("vehicle_number");
                        driverName = mcr.IsDBNull(mcr.GetOrdinal("driver_name")) ? null : mcr.GetString("driver_name");
                        driverContact = mcr.IsDBNull(mcr.GetOrdinal("driver_contact")) ? null : mcr.GetString("driver_contact");
                        lrNumber = mcr.IsDBNull(mcr.GetOrdinal("lr_number")) ? null : mcr.GetString("lr_number");
                        dispatchDate = mcr.IsDBNull(mcr.GetOrdinal("dispatch_date")) ? null : mcr.GetDateTime("dispatch_date").ToString("yyyy-MM-dd");
                        if (!mcr.IsDBNull(mcr.GetOrdinal("expected_delivery_date")))
                        {
                            expectedDeliveryDate = mcr.GetDateTime("expected_delivery_date").ToString("yyyy-MM-dd");
                        }
                        shipmentStatus = mcr.IsDBNull(mcr.GetOrdinal("shipment_status")) ? null : mcr.GetString("shipment_status");
                        detailsSavedAt = mcr.IsDBNull(mcr.GetOrdinal("details_saved_at")) ? null : DateTime.SpecifyKind(mcr.GetDateTime("details_saved_at"), DateTimeKind.Utc);
                        dispatchedAt = mcr.IsDBNull(mcr.GetOrdinal("dispatched_at")) ? null : DateTime.SpecifyKind(mcr.GetDateTime("dispatched_at"), DateTimeKind.Utc);
                        deliveredAt = mcr.IsDBNull(mcr.GetOrdinal("delivered_at")) ? null : DateTime.SpecifyKind(mcr.GetDateTime("delivered_at"), DateTimeKind.Utc);
                    }
                }
            }

            var acceptedStatuses = new[] { "Accepted", "Confirmed", "Processing", "Packed", "Shipped", "Delivered", "Completed" };
            bool isAccepted = acceptedStatuses.Contains(sale.OrderStatus, StringComparer.OrdinalIgnoreCase);
            bool hasTransportDetails = detailsSavedAt.HasValue;
            bool isDispatched = dispatchedAt.HasValue
                || string.Equals(sale.OrderStatus, "Shipped", StringComparison.OrdinalIgnoreCase)
                || string.Equals(sale.OrderStatus, "Delivered", StringComparison.OrdinalIgnoreCase)
                || string.Equals(sale.OrderStatus, "Completed", StringComparison.OrdinalIgnoreCase);
            bool isDelivered = deliveredAt.HasValue
                || string.Equals(sale.OrderStatus, "Delivered", StringComparison.OrdinalIgnoreCase)
                || string.Equals(sale.OrderStatus, "Completed", StringComparison.OrdinalIgnoreCase);

            var milestones = new[]
            {
                new { key = "accepted", label = "Order Accepted", completed = isAccepted, timestamp = isAccepted ? DateTime.SpecifyKind(sale.UpdatedAt, DateTimeKind.Utc) : (DateTime?)null },
                new { key = "transport_added", label = "Transport Details Added", completed = hasTransportDetails, timestamp = detailsSavedAt },
                new { key = "dispatched", label = "Dispatched", completed = isDispatched, timestamp = dispatchedAt },
                new { key = "delivered", label = "Delivered", completed = isDelivered, timestamp = deliveredAt }
            };

            return Ok(ApiResponse<object>.Ok(new
            {
                orderId = sale.Id,
                orderCode = sale.OrderCode,
                saleCode = sale.SaleCode,
                orderStatus = sale.OrderStatus,
                shipmentStatus,
                transporterName,
                vehicleNumber,
                driverName,
                driverContact,
                lrNumber,
                dispatchDate,
                expectedDeliveryDate,
                actualDeliveryDate = deliveredAt,
                milestones
            }));
        }

        [HttpPost("{id}/payment-reference")]
        [ProducesResponseType(typeof(ApiResponse<SubmitOrderPaymentReferenceResponseDto>), StatusCodes.Status200OK)]
        [ProducesResponseType(typeof(ApiResponse<SubmitOrderPaymentReferenceResponseDto>), StatusCodes.Status400BadRequest)]
        [ProducesResponseType(StatusCodes.Status401Unauthorized)]
        [ProducesResponseType(StatusCodes.Status404NotFound)]
        public async Task<IActionResult> SubmitPaymentReference(
            string id,
            [FromBody] SubmitOrderPaymentReferenceRequestDto request,
            CancellationToken cancellationToken)
        {
            if (!TryGetAuthenticatedCustomerUserId(out long customerUserId))
            {
                return Unauthorized(ApiResponse<SubmitOrderPaymentReferenceResponseDto>.Fail("Invalid or missing customer authentication claim."));
            }

            var (statusCode, response) = await _orderService.SubmitPaymentReferenceAsync(customerUserId, id, request, cancellationToken);
            return StatusCode(statusCode, response);
        }

        [HttpGet("{id}/live-tracking")]
        [ProducesResponseType(typeof(ApiResponse<object>), StatusCodes.Status200OK)]
        [ProducesResponseType(StatusCodes.Status401Unauthorized)]
        [ProducesResponseType(StatusCodes.Status404NotFound)]
        public async Task<IActionResult> GetOrderLiveTracking(string id, [FromQuery] string? txn, CancellationToken cancellationToken)
        {
            if (!TryGetAuthenticatedCustomerUserId(out long customerUserId))
            {
                return Unauthorized(ApiResponse<object>.Fail("Invalid or missing customer authentication claim."));
            }

            string cleanId = (id ?? string.Empty).Trim();
            long orderId = 0;
            bool parsedNumeric = long.TryParse(cleanId, out long parsedId);
            var matchedSaleId = await _dbContext.VpSales.AsNoTracking()
                .Where(s => s.CustomerUserId == customerUserId
                         && ((parsedNumeric && s.Id == parsedId)
                             || s.OrderCode == cleanId
                             || s.SaleCode == cleanId))
                .Select(s => (long?)s.Id)
                .FirstOrDefaultAsync(cancellationToken);

            if (matchedSaleId.HasValue)
            {
                orderId = matchedSaleId.Value;
            }
            else if (parsedNumeric)
            {
                orderId = parsedId;
            }
            else
            {
                var m = System.Text.RegularExpressions.Regex.Match(cleanId, @"(\d+)$");
                if (!m.Success || !long.TryParse(m.Groups[1].Value, out orderId))
                    return NotFound(ApiResponse<object>.Fail("Order not found."));
            }

            await using var conn = new MySqlConnector.MySqlConnection(_connectionString);
            await conn.OpenAsync(cancellationToken);

            await using var cmd = new MySqlConnector.MySqlCommand("CALL sp_customer_order_tracking_get(@p_customer, @p_order_id);", conn);
            cmd.Parameters.AddWithValue("@p_customer", customerUserId);
            cmd.Parameters.AddWithValue("@p_order_id", orderId);

            await using var reader = await cmd.ExecuteReaderAsync(cancellationToken);
            if (await reader.ReadAsync(cancellationToken))
            {
                var vpHasTransport = !reader.IsDBNull(reader.GetOrdinal("transporter_name"))
                    || !reader.IsDBNull(reader.GetOrdinal("vehicle_number"));
                if (vpHasTransport)
                {
                var sessionId = reader.IsDBNull(reader.GetOrdinal("tracking_session_id")) ? null : reader.GetString("tracking_session_id");
                var lastLocationAt = reader.IsDBNull(reader.GetOrdinal("last_location_at")) ? (DateTime?)null : reader.GetDateTime("last_location_at");
                var rawStatus = reader.GetString("tracking_status");
                var isStale = string.Equals(rawStatus, "Live Tracking", StringComparison.OrdinalIgnoreCase)
                    && (!lastLocationAt.HasValue || (DateTime.UtcNow - DateTime.SpecifyKind(lastLocationAt.Value, DateTimeKind.Utc)).TotalSeconds > 90);

                var payload = new
                {
                    orderId = reader.GetInt64("order_id"),
                    orderCode = reader.GetString("order_code"),
                    deliveryAddress = reader.IsDBNull(reader.GetOrdinal("delivery_address")) ? null : reader.GetString("delivery_address"),
                    transporterName = reader.IsDBNull(reader.GetOrdinal("transporter_name")) ? null : reader.GetString("transporter_name"),
                    vehicleNumber = reader.IsDBNull(reader.GetOrdinal("vehicle_number")) ? null : reader.GetString("vehicle_number"),
                    driverName = reader.IsDBNull(reader.GetOrdinal("driver_name")) ? null : reader.GetString("driver_name"),
                    driverContact = reader.IsDBNull(reader.GetOrdinal("driver_contact")) ? null : reader.GetString("driver_contact"),
                    lrNumber = reader.IsDBNull(reader.GetOrdinal("lr_number")) ? null : reader.GetString("lr_number"),
                    dispatchDate = reader.IsDBNull(reader.GetOrdinal("dispatch_date")) ? null : reader.GetDateTime("dispatch_date").ToString("yyyy-MM-dd"),
                    expectedDeliveryDate = reader.IsDBNull(reader.GetOrdinal("expected_delivery_date")) ? null : reader.GetDateTime("expected_delivery_date").ToString("yyyy-MM-dd"),
                    shipmentStatus = reader.IsDBNull(reader.GetOrdinal("shipment_status")) ? null : reader.GetString("shipment_status"),
                    trackingStatus = isStale ? "Location Temporarily Unavailable" : rawStatus,
                    rawTrackingStatus = rawStatus,
                    isStale,
                    lastLatitude = reader.IsDBNull(reader.GetOrdinal("last_latitude")) ? (decimal?)null : reader.GetDecimal("last_latitude"),
                    lastLongitude = reader.IsDBNull(reader.GetOrdinal("last_longitude")) ? (decimal?)null : reader.GetDecimal("last_longitude"),
                    lastLocationAt,
                    dispatchedAt = reader.IsDBNull(reader.GetOrdinal("dispatched_at")) ? (DateTime?)null : reader.GetDateTime("dispatched_at"),
                    deliveredAt = reader.IsDBNull(reader.GetOrdinal("delivered_at")) ? (DateTime?)null : reader.GetDateTime("delivered_at"),
                    receivingRemarks = Enumerable.Range(0, reader.FieldCount).Any(i => string.Equals(reader.GetName(i), "receiving_remarks", StringComparison.OrdinalIgnoreCase)) && !reader.IsDBNull(reader.GetOrdinal("receiving_remarks"))
                        ? reader.GetString("receiving_remarks")
                        : null,
                };
                await reader.CloseAsync();

                var routePoints = new List<object>();
                if (!string.IsNullOrWhiteSpace(sessionId))
                {
                    await using var ptsCmd = new MySqlConnector.MySqlCommand(
                        "SELECT latitude, longitude, recorded_at FROM vendor_order_tracking_points WHERE order_id = @p_order_id AND tracking_session_id = @p_session_id ORDER BY recorded_at ASC LIMIT 500;",
                        conn);
                    ptsCmd.Parameters.AddWithValue("@p_order_id", orderId);
                    ptsCmd.Parameters.AddWithValue("@p_session_id", sessionId);
                    await using var ptsReader = await ptsCmd.ExecuteReaderAsync(cancellationToken);
                    while (await ptsReader.ReadAsync(cancellationToken))
                    {
                        routePoints.Add(new
                        {
                            latitude = ptsReader.GetDecimal("latitude"),
                            longitude = ptsReader.GetDecimal("longitude"),
                            recordedAt = ptsReader.GetDateTime("recorded_at"),
                        });
                    }
                }

                var (deliveryLatitude, deliveryLongitude) = await ResolveCustomerDestinationAsync(
                    customerUserId, payload.deliveryAddress, cancellationToken);

                return Ok(ApiResponse<object>.Ok(new
                {
                    payload.orderId,
                    payload.orderCode,
                    payload.deliveryAddress,
                    deliveryLatitude,
                    deliveryLongitude,
                    payload.transporterName,
                    payload.vehicleNumber,
                    payload.driverName,
                    payload.driverContact,
                    payload.lrNumber,
                    payload.dispatchDate,
                    payload.expectedDeliveryDate,
                    payload.shipmentStatus,
                    payload.trackingStatus,
                    payload.rawTrackingStatus,
                    payload.isStale,
                    payload.lastLatitude,
                    payload.lastLongitude,
                    payload.lastLocationAt,
                    payload.dispatchedAt,
                    payload.deliveredAt,
                    payload.receivingRemarks,
                    routePoints,
                }));
                }
            }
            await reader.CloseAsync();

            // Fallback: Middleman-to-Customer order tracking (strictly scoped to authenticated customer)
            await using var mmCmd = new MySqlConnector.MySqlCommand(
                "CALL sp_mc_order_tracking_get_for_customer(@p_customer, @p_order_id, @p_raw_id, @p_txn);",
                conn);
            mmCmd.Parameters.AddWithValue("@p_customer", customerUserId);
            mmCmd.Parameters.AddWithValue("@p_order_id", orderId);
            mmCmd.Parameters.AddWithValue("@p_raw_id", id?.Trim() ?? string.Empty);
            mmCmd.Parameters.AddWithValue("@p_txn", txn?.Trim() ?? string.Empty);

            await using var mmReader = await mmCmd.ExecuteReaderAsync(cancellationToken);
            if (!await mmReader.ReadAsync(cancellationToken))
            {
                await mmReader.CloseAsync();

                // Fallback 2: Farmer-to-Customer order tracking
                await using var fmCmd = new MySqlConnector.MySqlCommand(@"
                    SELECT
                        d.order_id,
                        COALESCE(d.order_code, CONCAT('FS-', d.order_id)) AS order_code,
                        d.transporter_name,
                        d.vehicle_number,
                        d.driver_name,
                        d.driver_contact,
                        d.lr_number,
                        d.dispatch_date,
                        d.expected_delivery_date,
                        d.shipment_status,
                        CASE
                            WHEN d.shipment_status = 'Delivered' THEN 'Delivered'
                            ELSE COALESCE(d.tracking_status, 'Tracking Not Started')
                        END AS tracking_status,
                        d.tracking_session_id,
                        d.last_latitude,
                        d.last_longitude,
                        d.last_location_at,
                        d.dispatched_at,
                        d.delivered_at,
                        d.receiving_remarks
                    FROM farmer_middleman_order_dispatches d
                    WHERE (d.order_code IS NOT NULL AND d.order_code = @p_raw_id)
                       OR d.order_id = @p_order_id
                    ORDER BY d.id DESC
                    LIMIT 1;", conn);
                fmCmd.Parameters.AddWithValue("@p_raw_id", id?.Trim() ?? string.Empty);
                fmCmd.Parameters.AddWithValue("@p_order_id", orderId);

                await using var fmReader = await fmCmd.ExecuteReaderAsync(cancellationToken);
                if (!await fmReader.ReadAsync(cancellationToken))
                {
                    return NotFound(ApiResponse<object>.Fail("Order not found for this customer."));
                }

                var fmSessionId = fmReader.IsDBNull(fmReader.GetOrdinal("tracking_session_id")) ? null : fmReader.GetString("tracking_session_id");
                var fmLastLocAt = fmReader.IsDBNull(fmReader.GetOrdinal("last_location_at")) ? (DateTime?)null : fmReader.GetDateTime("last_location_at");
                var fmRawStatus = fmReader.GetString("tracking_status");
                var fmIsStale = string.Equals(fmRawStatus, "Live Tracking", StringComparison.OrdinalIgnoreCase)
                    && (!fmLastLocAt.HasValue || (DateTime.UtcNow - DateTime.SpecifyKind(fmLastLocAt.Value, DateTimeKind.Utc)).TotalSeconds > 90);
                var fmOrderId = fmReader.GetInt64("order_id");

                var fmPayload = new
                {
                    orderId = fmOrderId,
                    orderCode = fmReader.GetString("order_code"),
                    deliveryAddress = (string?)null,
                    transporterName = fmReader.IsDBNull(fmReader.GetOrdinal("transporter_name")) ? null : fmReader.GetString("transporter_name"),
                    vehicleNumber = fmReader.IsDBNull(fmReader.GetOrdinal("vehicle_number")) ? null : fmReader.GetString("vehicle_number"),
                    driverName = fmReader.IsDBNull(fmReader.GetOrdinal("driver_name")) ? null : fmReader.GetString("driver_name"),
                    driverContact = fmReader.IsDBNull(fmReader.GetOrdinal("driver_contact")) ? null : fmReader.GetString("driver_contact"),
                    lrNumber = fmReader.IsDBNull(fmReader.GetOrdinal("lr_number")) ? null : fmReader.GetString("lr_number"),
                    dispatchDate = fmReader.IsDBNull(fmReader.GetOrdinal("dispatch_date")) ? null : fmReader.GetDateTime("dispatch_date").ToString("yyyy-MM-dd"),
                    expectedDeliveryDate = fmReader.IsDBNull(fmReader.GetOrdinal("expected_delivery_date")) ? null : fmReader.GetDateTime("expected_delivery_date").ToString("yyyy-MM-dd"),
                    shipmentStatus = fmReader.IsDBNull(fmReader.GetOrdinal("shipment_status")) ? null : fmReader.GetString("shipment_status"),
                    trackingStatus = fmIsStale ? "Location Temporarily Unavailable" : fmRawStatus,
                    rawTrackingStatus = fmRawStatus,
                    isStale = fmIsStale,
                    lastLatitude = fmReader.IsDBNull(fmReader.GetOrdinal("last_latitude")) ? (decimal?)null : fmReader.GetDecimal("last_latitude"),
                    lastLongitude = fmReader.IsDBNull(fmReader.GetOrdinal("last_longitude")) ? (decimal?)null : fmReader.GetDecimal("last_longitude"),
                    lastLocationAt = fmLastLocAt,
                    dispatchedAt = fmReader.IsDBNull(fmReader.GetOrdinal("dispatched_at")) ? (DateTime?)null : fmReader.GetDateTime("dispatched_at"),
                    deliveredAt = fmReader.IsDBNull(fmReader.GetOrdinal("delivered_at")) ? (DateTime?)null : fmReader.GetDateTime("delivered_at"),
                    receivingRemarks = fmReader.IsDBNull(fmReader.GetOrdinal("receiving_remarks")) ? null : fmReader.GetString("receiving_remarks"),
                };
                await fmReader.CloseAsync();

                var fmRoutePoints = new List<object>();
                if (!string.IsNullOrWhiteSpace(fmSessionId))
                {
                    await using var fmPtsCmd = new MySqlConnector.MySqlCommand(
                        "SELECT latitude, longitude, recorded_at FROM farmer_middleman_order_tracking_points WHERE order_id = @p_order_id AND tracking_session_id = @p_session_id ORDER BY recorded_at ASC LIMIT 500;",
                        conn);
                    fmPtsCmd.Parameters.AddWithValue("@p_order_id", fmOrderId);
                    fmPtsCmd.Parameters.AddWithValue("@p_session_id", fmSessionId);
                    await using var fmPtsReader = await fmPtsCmd.ExecuteReaderAsync(cancellationToken);
                    while (await fmPtsReader.ReadAsync(cancellationToken))
                    {
                        fmRoutePoints.Add(new
                        {
                            latitude = fmPtsReader.GetDecimal("latitude"),
                            longitude = fmPtsReader.GetDecimal("longitude"),
                            recordedAt = fmPtsReader.GetDateTime("recorded_at"),
                        });
                    }
                }

                decimal? fmDeliveryLatitude = null;
                decimal? fmDeliveryLongitude = null;
                await using (var fmAddrCmd = new MySqlConnector.MySqlCommand(
                    "SELECT latitude, longitude FROM customer_delivery_addresses WHERE user_id = @uid AND latitude IS NOT NULL AND longitude IS NOT NULL ORDER BY is_default DESC, id DESC LIMIT 1;",
                    conn))
                {
                    fmAddrCmd.Parameters.AddWithValue("@uid", customerUserId);
                    await using var fmAddrReader = await fmAddrCmd.ExecuteReaderAsync(cancellationToken);
                    if (await fmAddrReader.ReadAsync(cancellationToken))
                    {
                        fmDeliveryLatitude = fmAddrReader.GetDecimal(0);
                        fmDeliveryLongitude = fmAddrReader.GetDecimal(1);
                    }
                }

                return Ok(ApiResponse<object>.Ok(new
                {
                    fmPayload.orderId,
                    fmPayload.orderCode,
                    fmPayload.deliveryAddress,
                    deliveryLatitude = fmDeliveryLatitude,
                    deliveryLongitude = fmDeliveryLongitude,
                    fmPayload.transporterName,
                    fmPayload.vehicleNumber,
                    fmPayload.driverName,
                    fmPayload.driverContact,
                    fmPayload.lrNumber,
                    fmPayload.dispatchDate,
                    fmPayload.expectedDeliveryDate,
                    fmPayload.shipmentStatus,
                    fmPayload.trackingStatus,
                    fmPayload.rawTrackingStatus,
                    fmPayload.isStale,
                    fmPayload.lastLatitude,
                    fmPayload.lastLongitude,
                    fmPayload.lastLocationAt,
                    fmPayload.dispatchedAt,
                    fmPayload.deliveredAt,
                    fmPayload.receivingRemarks,
                    routePoints = fmRoutePoints,
                }));
            }

            var mmSessionId = mmReader.IsDBNull(mmReader.GetOrdinal("tracking_session_id")) ? null : mmReader.GetString("tracking_session_id");
            var mmLastLocAt = mmReader.IsDBNull(mmReader.GetOrdinal("last_location_at")) ? (DateTime?)null : mmReader.GetDateTime("last_location_at");
            var mmRawStatus = mmReader.GetString("tracking_status");
            var mmIsStale = string.Equals(mmRawStatus, "Live Tracking", StringComparison.OrdinalIgnoreCase)
                && (!mmLastLocAt.HasValue || (DateTime.UtcNow - DateTime.SpecifyKind(mmLastLocAt.Value, DateTimeKind.Utc)).TotalSeconds > 90);
            var mmDeliveryAddress = mmReader.IsDBNull(mmReader.GetOrdinal("delivery_address")) ? null : mmReader.GetString("delivery_address");
            var mmDeliveryLat = mmReader.IsDBNull(mmReader.GetOrdinal("delivery_latitude")) ? (decimal?)null : mmReader.GetDecimal("delivery_latitude");
            var mmDeliveryLng = mmReader.IsDBNull(mmReader.GetOrdinal("delivery_longitude")) ? (decimal?)null : mmReader.GetDecimal("delivery_longitude");
            var mmOrderId = mmReader.GetInt64("order_id");

            var mmPayload = new
            {
                orderId = mmOrderId,
                orderCode = mmReader.GetString("order_code"),
                orderSource = "Middleman",
                deliveryAddress = mmDeliveryAddress,
                deliveryLatitude = mmDeliveryLat,
                deliveryLongitude = mmDeliveryLng,
                transporterName = mmReader.IsDBNull(mmReader.GetOrdinal("transporter_name")) ? null : mmReader.GetString("transporter_name"),
                vehicleNumber = mmReader.IsDBNull(mmReader.GetOrdinal("vehicle_number")) ? null : mmReader.GetString("vehicle_number"),
                driverName = mmReader.IsDBNull(mmReader.GetOrdinal("driver_name")) ? null : mmReader.GetString("driver_name"),
                driverContact = mmReader.IsDBNull(mmReader.GetOrdinal("driver_contact")) ? null : mmReader.GetString("driver_contact"),
                lrNumber = mmReader.IsDBNull(mmReader.GetOrdinal("lr_number")) ? null : mmReader.GetString("lr_number"),
                dispatchDate = mmReader.IsDBNull(mmReader.GetOrdinal("dispatch_date")) ? null : mmReader.GetDateTime("dispatch_date").ToString("yyyy-MM-dd"),
                expectedDeliveryDate = mmReader.IsDBNull(mmReader.GetOrdinal("expected_delivery_date")) ? null : mmReader.GetDateTime("expected_delivery_date").ToString("yyyy-MM-dd"),
                transportCharges = mmReader.IsDBNull(mmReader.GetOrdinal("transport_charges")) ? 0m : mmReader.GetDecimal("transport_charges"),
                notes = mmReader.IsDBNull(mmReader.GetOrdinal("notes")) ? null : mmReader.GetString("notes"),
                shipmentStatus = mmReader.IsDBNull(mmReader.GetOrdinal("shipment_status")) ? null : mmReader.GetString("shipment_status"),
                trackingStatus = mmIsStale ? "Location Temporarily Unavailable" : mmRawStatus,
                rawTrackingStatus = mmRawStatus,
                isStale = mmIsStale,
                lastLatitude = mmReader.IsDBNull(mmReader.GetOrdinal("last_latitude")) ? (decimal?)null : mmReader.GetDecimal("last_latitude"),
                lastLongitude = mmReader.IsDBNull(mmReader.GetOrdinal("last_longitude")) ? (decimal?)null : mmReader.GetDecimal("last_longitude"),
                lastLocationAt = mmLastLocAt,
                dispatchedAt = mmReader.IsDBNull(mmReader.GetOrdinal("dispatched_at")) ? (DateTime?)null : mmReader.GetDateTime("dispatched_at"),
                deliveredAt = mmReader.IsDBNull(mmReader.GetOrdinal("delivered_at")) ? (DateTime?)null : mmReader.GetDateTime("delivered_at"),
                receivingRemarks = mmReader.IsDBNull(mmReader.GetOrdinal("receiving_remarks")) ? null : mmReader.GetString("receiving_remarks"),
            };
            await mmReader.CloseAsync();

            if ((!mmDeliveryLat.HasValue || !mmDeliveryLng.HasValue) && !string.IsNullOrWhiteSpace(mmDeliveryAddress))
            {
                var tomtom = HttpContext.RequestServices.GetService<AgriPurchaseBilling.Api.Services.TomTomRoutingService>();
                if (tomtom != null)
                {
                    var geocoded = await tomtom.GeocodeAddressAsync(mmDeliveryAddress, cancellationToken);
                    if (geocoded.HasValue)
                    {
                        mmDeliveryLat = geocoded.Value.Latitude;
                        mmDeliveryLng = geocoded.Value.Longitude;
                    }
                }
            }

            var mmRoutePoints = new List<object>();
            if (!string.IsNullOrWhiteSpace(mmSessionId))
            {
                await using var mmPtsCmd = new MySqlConnector.MySqlCommand(
                    "CALL sp_mc_order_tracking_points_get(@p_order_id, @p_session_id);",
                    conn);
                mmPtsCmd.Parameters.AddWithValue("@p_order_id", mmOrderId);
                mmPtsCmd.Parameters.AddWithValue("@p_session_id", mmSessionId);
                await using var mmPtsReader = await mmPtsCmd.ExecuteReaderAsync(cancellationToken);
                while (await mmPtsReader.ReadAsync(cancellationToken))
                {
                    mmRoutePoints.Add(new
                    {
                        latitude = mmPtsReader.GetDecimal("latitude"),
                        longitude = mmPtsReader.GetDecimal("longitude"),
                        recordedAt = mmPtsReader.GetDateTime("recorded_at"),
                    });
                }
            }

            return Ok(ApiResponse<object>.Ok(new
            {
                mmPayload.orderId,
                mmPayload.orderCode,
                mmPayload.orderSource,
                mmPayload.deliveryAddress,
                deliveryLatitude = mmDeliveryLat,
                deliveryLongitude = mmDeliveryLng,
                mmPayload.transporterName,
                mmPayload.vehicleNumber,
                mmPayload.driverName,
                mmPayload.driverContact,
                mmPayload.lrNumber,
                mmPayload.dispatchDate,
                mmPayload.expectedDeliveryDate,
                mmPayload.shipmentStatus,
                mmPayload.trackingStatus,
                mmPayload.rawTrackingStatus,
                mmPayload.isStale,
                mmPayload.lastLatitude,
                mmPayload.lastLongitude,
                mmPayload.lastLocationAt,
                mmPayload.dispatchedAt,
                mmPayload.deliveredAt,
                mmPayload.receivingRemarks,
                routePoints = mmRoutePoints,
            }));
        }

        public sealed class ConfirmCustomerOrderReceiptRequest
        {
            public string? Remarks { get; set; }
        }

        /// <summary>
        /// Confirms goods receipt by the authenticated Customer for a dispatched order across
        /// Vendor, Middleman, or Farmer dispatches via sp_customer_order_confirm_receipt.
        /// </summary>
        [HttpPost("{id}/confirm-receipt")]
        [ProducesResponseType(typeof(ApiResponse<object>), StatusCodes.Status200OK)]
        [ProducesResponseType(typeof(ApiResponse<object>), StatusCodes.Status400BadRequest)]
        [ProducesResponseType(StatusCodes.Status401Unauthorized)]
        [ProducesResponseType(StatusCodes.Status404NotFound)]
        public async Task<IActionResult> ConfirmGoodsReceipt(
            string id,
            [FromQuery] string? txn,
            [FromBody] ConfirmCustomerOrderReceiptRequest? request,
            CancellationToken cancellationToken)
        {
            if (!TryGetAuthenticatedCustomerUserId(out long customerUserId))
            {
                return Unauthorized(ApiResponse<object>.Fail("Invalid or missing customer authentication claim."));
            }

            await using var conn = new MySqlConnector.MySqlConnection(_connectionString);
            await conn.OpenAsync(cancellationToken);

            try
            {
                await using var cmd = new MySqlConnector.MySqlCommand(
                    "CALL sp_customer_order_confirm_receipt(@p_customer, @p_order_id, @p_txn, @p_remarks);", conn);
                cmd.Parameters.AddWithValue("@p_customer", customerUserId);
                cmd.Parameters.AddWithValue("@p_order_id", id?.Trim() ?? string.Empty);
                cmd.Parameters.AddWithValue("@p_txn", txn?.Trim() ?? string.Empty);
                cmd.Parameters.AddWithValue("@p_remarks", (object?)request?.Remarks?.Trim() ?? DBNull.Value);

                await using var r = await cmd.ExecuteReaderAsync(cancellationToken);
                if (!await r.ReadAsync(cancellationToken))
                {
                    return BadRequest(ApiResponse<object>.Fail("Goods receipt can only be confirmed after dispatch."));
                }

                return Ok(ApiResponse<object>.Ok(new
                {
                    orderId = r.GetInt64("order_id"),
                    orderCode = r.IsDBNull(r.GetOrdinal("order_code")) ? id : r.GetString("order_code"),
                    shipmentStatus = r.GetString("shipment_status"),
                    trackingStatus = r.GetString("tracking_status"),
                    deliveredAt = r.IsDBNull(r.GetOrdinal("delivered_at")) ? (DateTime?)null : r.GetDateTime("delivered_at"),
                    receivingRemarks = r.IsDBNull(r.GetOrdinal("receiving_remarks")) ? null : r.GetString("receiving_remarks"),
                }, "Goods receipt confirmed successfully."));
            }
            catch (MySqlConnector.MySqlException ex) when (ex.Number == 1644)
            {
                var raw = ex.Message ?? "Unable to confirm goods receipt.";
                if (raw.StartsWith("401|", StringComparison.Ordinal))
                    return Unauthorized(ApiResponse<object>.Fail(raw.Substring(4)));
                if (raw.StartsWith("404|", StringComparison.Ordinal))
                    return NotFound(ApiResponse<object>.Fail(raw.Substring(4)));
                if (raw.StartsWith("400|", StringComparison.Ordinal))
                    return BadRequest(ApiResponse<object>.Fail(raw.Substring(4)));
                return BadRequest(ApiResponse<object>.Fail(raw));
            }
        }

        private async Task<CustomerOrderDetailDto> BuildMiddlemanLegacyOrderDetailAsync(
            AgriPurchaseBilling.Domain.Entities.MiddlemanSale s,
            CancellationToken cancellationToken)
        {
            var mmStatus = string.Equals(s.Status, "Accepted", StringComparison.OrdinalIgnoreCase)
                ? "Confirmed"
                : s.Status;
            var mmTimeline = new List<CustomerOrderTimelineDto>();

            try
            {
                await using var tlConn = new MySqlConnector.MySqlConnection(_connectionString);
                await tlConn.OpenAsync(cancellationToken);
                await using var tlCmd = new MySqlConnector.MySqlCommand(
                    "CALL sp_mc_order_fulfilment_timeline_get(@p_mm, @p_id);", tlConn);
                tlCmd.Parameters.AddWithValue("@p_mm", s.MiddlemanId);
                tlCmd.Parameters.AddWithValue("@p_id", s.SaleCode);

                await using var tlReader = await tlCmd.ExecuteReaderAsync(cancellationToken);
                if (await tlReader.ReadAsync(cancellationToken) && !tlReader.IsDBNull(tlReader.GetOrdinal("fulfilment_status")))
                {
                    var pipelineStatus = tlReader.GetString("fulfilment_status");
                    if (!string.IsNullOrWhiteSpace(pipelineStatus) &&
                        !string.Equals(mmStatus, "Cancelled", StringComparison.OrdinalIgnoreCase) &&
                        !string.Equals(mmStatus, "Rejected", StringComparison.OrdinalIgnoreCase))
                    {
                        mmStatus = pipelineStatus;
                    }
                }

                if (await tlReader.NextResultAsync(cancellationToken))
                {
                    while (await tlReader.ReadAsync(cancellationToken))
                    {
                        var st = tlReader.IsDBNull(tlReader.GetOrdinal("status")) ? string.Empty : tlReader.GetString("status");
                        var nt = tlReader.IsDBNull(tlReader.GetOrdinal("note")) ? string.Empty : tlReader.GetString("note");
                        var ts = tlReader.IsDBNull(tlReader.GetOrdinal("event_at"))
                            ? string.Empty
                            : DateTime.SpecifyKind(tlReader.GetDateTime("event_at"), DateTimeKind.Utc)
                                .AddHours(5.5)
                                .ToString("yyyy-MM-dd HH:mm:ss");
                        if (!string.IsNullOrWhiteSpace(st))
                        {
                            mmTimeline.Add(new CustomerOrderTimelineDto
                            {
                                Status = st,
                                Timestamp = ts,
                                Note = nt
                            });
                        }
                    }
                }
            }
            catch
            {
                // Non-blocking timeline lookup
            }

            return new CustomerOrderDetailDto
            {
                Id = s.Id,
                OrderId = s.SaleCode,
                OrderDate = s.CreatedAt,
                Product = s.CropName,
                Category = s.Variety,
                Quantity = s.Quantity,
                Unit = s.Unit,
                UnitPrice = s.PricePerUnit,
                TotalAmount = s.TotalAmount,
                OrderStatus = mmStatus,
                OtpStatus = s.OtpStatus ?? "Pending",
                PaymentStatus = "Pending",
                SellerName = $"Middleman #{s.MiddlemanId}",
                DeliveryAddress = s.DeliveryAddress ?? string.Empty,
                Timeline = mmTimeline
            };
        }

        private async Task<(decimal? Lat, decimal? Lng)> ResolveCustomerDestinationAsync(
            long customerUserId,
            string? orderDeliveryAddress,
            CancellationToken cancellationToken)
        {
            if (customerUserId <= 0) return (null, null);

            var candidates = await _dbContext.CustomerDeliveryAddresses.AsNoTracking()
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
                .ToListAsync(cancellationToken);

            if (candidates.Count == 0) return (null, null);

            if (!string.IsNullOrWhiteSpace(orderDeliveryAddress))
            {
                string normOrder = System.Text.RegularExpressions.Regex.Replace(
                    orderDeliveryAddress.Trim().ToLowerInvariant(), @"\s+", " ");
                var exactMatch = candidates.FirstOrDefault(a =>
                    System.Text.RegularExpressions.Regex.Replace(
                        $"{a.FullAddress}, {a.District}, {a.State} - {a.PinCode}".Trim().ToLowerInvariant(),
                        @"\s+", " ") == normOrder);
                if (exactMatch != null) return (exactMatch.Latitude, exactMatch.Longitude);

                var partialMatch = candidates.FirstOrDefault(a =>
                    !string.IsNullOrWhiteSpace(a.FullAddress)
                    && normOrder.Contains(
                        System.Text.RegularExpressions.Regex.Replace(a.FullAddress.Trim().ToLowerInvariant(), @"\s+", " "),
                        StringComparison.Ordinal)
                    && (string.IsNullOrWhiteSpace(a.PinCode) || normOrder.Contains(a.PinCode.Trim(), StringComparison.Ordinal)));
                if (partialMatch != null) return (partialMatch.Latitude, partialMatch.Longitude);
            }

            return (candidates[0].Latitude, candidates[0].Longitude);
        }

        [HttpGet("{id}/tracking/route")]
        public async Task<IActionResult> GetCustomerTrackingRoute(
            string id,
            [FromQuery] decimal originLat,
            [FromQuery] decimal originLng,
            [FromQuery] decimal? destLat,
            [FromQuery] decimal? destLng,
            [FromQuery] string? source,
            [FromQuery] string? txn,
            [FromServices] AgriPurchaseBilling.Api.Services.TomTomRoutingService tomtom,
            CancellationToken cancellationToken)
        {
            if (!TryGetAuthenticatedCustomerUserId(out long customerUserId))
            {
                return Unauthorized(ApiResponse<object>.Fail("Invalid or missing customer authentication claim."));
            }

            string cleanId = (id ?? string.Empty).Trim();
            bool parsedNumeric = long.TryParse(cleanId, out long parsedId);
            bool preferMiddleman = string.Equals(source?.Trim(), "middleman", StringComparison.OrdinalIgnoreCase);

            var sale = preferMiddleman
                ? null
                : await _dbContext.VpSales.AsNoTracking()
                    .Where(s => s.CustomerUserId == customerUserId
                        && ((parsedNumeric && s.Id == parsedId) || s.OrderCode == cleanId || s.SaleCode == cleanId))
                    .Select(s => new { s.Id, s.DeliveryAddress })
                    .FirstOrDefaultAsync(cancellationToken);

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
                resolvedDestLat = null;
                resolvedDestLng = null;
            }

            string? fallbackAddress = null;
            if (sale == null)
            {
                await using var mmConn = new MySqlConnector.MySqlConnection(_connectionString);
                await mmConn.OpenAsync(cancellationToken);
                await using var mmCmd = new MySqlConnector.MySqlCommand(
                    "CALL sp_mc_order_tracking_get_for_customer(@p_customer, @p_order_id, @p_raw_id, @p_txn);",
                    mmConn);
                mmCmd.Parameters.AddWithValue("@p_customer", customerUserId);
                mmCmd.Parameters.AddWithValue("@p_order_id", parsedNumeric ? parsedId : 0L);
                mmCmd.Parameters.AddWithValue("@p_raw_id", cleanId);
                mmCmd.Parameters.AddWithValue("@p_txn", txn?.Trim() ?? string.Empty);

                await using var mmReader = await mmCmd.ExecuteReaderAsync(cancellationToken);
                if (!await mmReader.ReadAsync(cancellationToken))
                {
                    return NotFound(ApiResponse<object>.Fail("Order not found for this customer."));
                }

                fallbackAddress = mmReader.IsDBNull(mmReader.GetOrdinal("delivery_address")) ? null : mmReader.GetString("delivery_address");
                resolvedDestLat ??= mmReader.IsDBNull(mmReader.GetOrdinal("delivery_latitude")) ? (decimal?)null : mmReader.GetDecimal("delivery_latitude");
                resolvedDestLng ??= mmReader.IsDBNull(mmReader.GetOrdinal("delivery_longitude")) ? (decimal?)null : mmReader.GetDecimal("delivery_longitude");
            }
            else if (!resolvedDestLat.HasValue || !resolvedDestLng.HasValue)
            {
                (resolvedDestLat, resolvedDestLng) = await ResolveCustomerDestinationAsync(
                    customerUserId, sale.DeliveryAddress, cancellationToken);
            }

            if ((!resolvedDestLat.HasValue || !resolvedDestLng.HasValue) && !string.IsNullOrWhiteSpace(fallbackAddress))
            {
                var geocoded = await tomtom.GeocodeAddressAsync(fallbackAddress, cancellationToken);
                if (geocoded.HasValue)
                {
                    resolvedDestLat = geocoded.Value.Latitude;
                    resolvedDestLng = geocoded.Value.Longitude;
                }
            }

            if (!resolvedDestLat.HasValue || !resolvedDestLng.HasValue)
            {
                return StatusCode(422, new { success = false, message = "Customer delivery coordinates are unavailable.", code = "DESTINATION_COORDS_MISSING" });
            }

            var outcome = await tomtom.CalculateRouteAsync(originLat, originLng, resolvedDestLat.Value, resolvedDestLng.Value, cancellationToken);
            if (outcome.Route == null)
            {
                return StatusCode(502, new { success = false, message = outcome.ErrorMessage ?? "Routing service unavailable.", code = outcome.ErrorCode ?? "TOMTOM_UNAVAILABLE" });
            }

            return Ok(ApiResponse<object>.Ok(outcome.Route));
        }

        private bool TryGetAuthenticatedCustomerUserId(out long customerUserId)
        {
            string? claimValue = User.FindFirstValue(ClaimTypes.NameIdentifier);
            return long.TryParse(claimValue, out customerUserId) && customerUserId > 0;
        }
    }
}

