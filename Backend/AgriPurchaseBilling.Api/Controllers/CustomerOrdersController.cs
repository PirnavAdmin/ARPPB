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

        public CustomerOrdersController(ICustomerOrderService orderService)
        {
            _orderService = orderService;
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
                        Sale = sale,
                        MySale = ms,
                        SellerName = !string.IsNullOrWhiteSpace(farmer.FarmName) ? farmer.FarmName! : user.FullName
                    })
                    .Take(windowSize)
                    .ToListAsync(cancellationToken);

                int farmerTotal = await db.CustomerFarmerOrderLinks
                    .AsNoTracking()
                    .CountAsync(l => l.CustomerUserId == customerUserId, cancellationToken);

                foreach (var f in farmerWindow)
                {
                    var s = f.Sale;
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
                    OrderDate = DateTime.SpecifyKind(s.CreatedAt, DateTimeKind.Utc),
                    Product = s.CropName,
                    Category = s.CropVariety,
                    Quantity = s.SellingQuantity,
                    Unit = s.Unit,
                    UnitPrice = s.PricePerUnit,
                    TotalAmount = s.TotalAmount,
                    OrderStatus = row.MySale != null ? row.MySale.Status : s.Status,
                    OtpStatus = s.OtpStatus ?? "Pending",
                    PaymentStatus = row.MySale != null ? row.MySale.PaymentStatus : "Pending",
                    SellerName = row.SellerName,
                    DeliveryAddress = s.PickupLocation
                };
                var farmerPdfBytes_unused = farmerDto;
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

                return Ok(ApiResponse<CustomerOrderDetailDto>.Ok(new CustomerOrderDetailDto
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
                    OrderStatus = s.Status,
                    OtpStatus = s.OtpStatus ?? "Pending",
                    PaymentStatus = "Pending",
                    SellerName = $"Middleman #{s.MiddlemanId}",
                    DeliveryAddress = s.DeliveryAddress ?? string.Empty
                }, "Order details retrieved."));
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

            return Ok(result);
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
                    OrderDate = DateTime.SpecifyKind(s.CreatedAt, DateTimeKind.Utc),
                    Product = s.CropName,
                    Category = s.CropVariety,
                    Quantity = s.SellingQuantity,
                    Unit = s.Unit,
                    UnitPrice = s.PricePerUnit,
                    TotalAmount = s.TotalAmount,
                    OrderStatus = row.MySale != null ? row.MySale.Status : s.Status,
                    OtpStatus = s.OtpStatus ?? "Pending",
                    PaymentStatus = row.MySale != null ? row.MySale.PaymentStatus : "Pending",
                    SellerName = row.SellerName,
                    DeliveryAddress = s.PickupLocation
                };
                var farmerPdfBytes_unused = farmerDto;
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

                return Ok(ApiResponse<CustomerOrderDetailDto>.Ok(new CustomerOrderDetailDto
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
                    OrderStatus = s.Status,
                    OtpStatus = s.OtpStatus ?? "Pending",
                    PaymentStatus = "Pending",
                    SellerName = $"Middleman #{s.MiddlemanId}",
                    DeliveryAddress = s.DeliveryAddress ?? string.Empty
                }, "Order details retrieved."));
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
            CancellationToken cancellationToken)
        {
            if (!TryGetAuthenticatedCustomerUserId(out long customerUserId))
            {
                return Unauthorized(ApiResponse<CustomerOrderPaymentDetailsDto>.Fail("Invalid or missing customer authentication claim."));
            }

            if (string.IsNullOrWhiteSpace(id))
            {
                return BadRequest(ApiResponse<CustomerOrderPaymentDetailsDto>.Fail("Order identifier is required."));
            }

            var result = await _orderService.GetOrderPaymentDetailsAsync(customerUserId, id, cancellationToken);
            if (!result.Success)
            {
                if (result.Message.Contains("not found", StringComparison.OrdinalIgnoreCase))
                {
                    return NotFound(result);
                }

                return BadRequest(result);
            }

            return Ok(result);
        }

        private bool TryGetAuthenticatedCustomerUserId(out long customerUserId)
        {
            string? claimValue = User.FindFirstValue(ClaimTypes.NameIdentifier);
            return long.TryParse(claimValue, out customerUserId) && customerUserId > 0;
        }
    }
}

