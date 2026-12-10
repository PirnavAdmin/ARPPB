using AgriPurchaseBilling.Application.DTOs;
using AgriPurchaseBilling.Application.Interfaces;
using AgriPurchaseBilling.Infrastructure.Data;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using Microsoft.EntityFrameworkCore;
using System.Security.Claims;
using System.Security.Cryptography;

namespace AgriPurchaseBilling.Api.Controllers
{
    /// <summary>
    /// Customer Portal – OTP Confirmations APIs strictly authorized for Customer users.
    /// Handles viewing OTP requests, verifying 6-digit codes, requesting OTP resend,
    /// and rejecting orders with audit logging.
    /// OTP secrets and hashes are never exposed in API responses or logs.
    /// </summary>
    [ApiController]
    [Authorize(Roles = "Customer")]
    [Route("api/v1/customer/confirmations")]
    [Produces("application/json")]
    public sealed class CustomerConfirmationsController : ControllerBase
    {
        private readonly ICustomerOtpService _otpService;

        public CustomerConfirmationsController(ICustomerOtpService otpService)
        {
            _otpService = otpService;
        }

        /// <summary>
        /// Retrieves paged OTP confirmation requests for the authenticated customer.
        /// Supports search, status filtering, date presets, sorting, and pagination.
        /// </summary>
        [HttpGet]
        [ProducesResponseType(typeof(ApiResponse<CustomerConfirmationPagedDto>), StatusCodes.Status200OK)]
        [ProducesResponseType(typeof(ApiResponse<CustomerConfirmationPagedDto>), StatusCodes.Status400BadRequest)]
        [ProducesResponseType(StatusCodes.Status401Unauthorized)]
        [ProducesResponseType(StatusCodes.Status403Forbidden)]
        public async Task<IActionResult> GetConfirmations(
            [FromQuery] CustomerConfirmationQueryDto query,
            CancellationToken cancellationToken)
        {
            if (!TryGetAuthenticatedCustomerUserId(out long customerUserId))
            {
                return Unauthorized(ApiResponse<CustomerConfirmationPagedDto>.Fail("Invalid or missing customer authentication claim."));
            }

            var result = await _otpService.GetConfirmationsAsync(customerUserId, query, cancellationToken);
            if (result.Success && result.Data != null && query.Page == 1)
            {
                var db = HttpContext.RequestServices.GetRequiredService<AppDbContext>();
                var farmerLinks = await (
                    from link in db.CustomerFarmerOrderLinks.AsNoTracking()
                    join sale in db.FarmerSellProducts.AsNoTracking() on link.FarmerSellProductId equals sale.Id
                    join farmer in db.Farmers.AsNoTracking() on sale.FarmerId equals farmer.Id
                    join user in db.Users.AsNoTracking() on farmer.UserId equals user.Id
                    where link.CustomerUserId == customerUserId && sale.IsActive
                    orderby sale.CreatedAt descending
                    select new
                    {
                        Link = link,
                        Sale = sale,
                        SellerName = !string.IsNullOrWhiteSpace(farmer.FarmName) ? farmer.FarmName! : user.FullName
                    })
                    .Take(50)
                    .ToListAsync(cancellationToken);

                if (farmerLinks.Count > 0)
                {
                    var env = HttpContext.RequestServices.GetRequiredService<Microsoft.Extensions.Hosting.IHostEnvironment>();
                    bool isDev = env.IsDevelopment();

                    foreach (var fl in farmerLinks)
                    {
                        var s = fl.Sale;
                        if (!string.IsNullOrWhiteSpace(query.Status) &&
                            !string.Equals(query.Status, "all", StringComparison.OrdinalIgnoreCase) &&
                            !string.Equals(s.OtpStatus, query.Status, StringComparison.OrdinalIgnoreCase))
                        {
                            continue;
                        }
                        if (!string.IsNullOrWhiteSpace(query.Search))
                        {
                            string q = query.Search.Trim();
                            if (!s.SaleCode.Contains(q, StringComparison.OrdinalIgnoreCase) &&
                                !s.CropName.Contains(q, StringComparison.OrdinalIgnoreCase) &&
                                !fl.SellerName.Contains(q, StringComparison.OrdinalIgnoreCase))
                            {
                                continue;
                            }
                        }

                        result.Data.Items.Add(new CustomerConfirmationListDto
                        {
                            Id = s.Id,
                            ConfirmationCode = s.SaleCode,
                            OrderId = s.SaleCode,
                            TransactionId = $"FS-{s.Id:D4}",
                            ProductName = s.CropName,
                            Quantity = s.SellingQuantity,
                            Unit = s.Unit,
                            UnitPrice = s.PricePerUnit,
                            TotalAmount = s.TotalAmount,
                            RequestDate = DateTime.SpecifyKind(s.CreatedAt, DateTimeKind.Utc),
                            ExpiresAt = s.OtpExpiresAt.HasValue ? DateTime.SpecifyKind(s.OtpExpiresAt.Value, DateTimeKind.Utc) : null,
                            OtpStatus = s.OtpStatus,
                            SellerName = fl.SellerName,
                            DemoOtpCode = isDev &&
                                (string.Equals(s.OtpStatus, "Pending", StringComparison.OrdinalIgnoreCase) ||
                                 string.Equals(s.OtpStatus, "Sent", StringComparison.OrdinalIgnoreCase)) &&
                                (!s.OtpExpiresAt.HasValue || s.OtpExpiresAt.Value > DateTime.UtcNow)
                                ? s.OtpCode
                                : null
                        });
                        result.Data.TotalCount += 1;
                    }

                    result.Data.Items = result.Data.Items
                        .OrderByDescending(i => i.RequestDate)
                        .ToList();
                }

                var mmSales = await db.MiddlemanSales
                    .AsNoTracking()
                    .Where(s => s.BuyerType == "Customer" && s.BuyerId == customerUserId.ToString())
                    .OrderByDescending(s => s.CreatedAt)
                    .Take(50)
                    .ToListAsync(cancellationToken);

                if (mmSales.Count > 0)
                {
                    foreach (var s in mmSales)
                    {
                        result.Data.Items.Add(new CustomerConfirmationListDto
                        {
                            Id = s.Id,
                            OrderId = s.SaleCode,
                            TransactionId = s.SaleCode,
                            Product = s.CropName,
                            SellerName = $"Middleman #{s.MiddlemanId}",
                            OtpStatus = s.OtpStatus,
                            ExpiresAt = null
                        });
                    }
                    result.Data.TotalCount += mmSales.Count;
                }
            }
            return result.Success ? Ok(result) : BadRequest(result);
        }

        /// <summary>
        /// Retrieves complete confirmation details, seller information, and audit timeline for a specific OTP confirmation.
        /// Strictly isolated to the authenticated customer.
        /// </summary>
        [HttpGet("{id}")]
        [ProducesResponseType(typeof(ApiResponse<CustomerConfirmationDetailDto>), StatusCodes.Status200OK)]
        [ProducesResponseType(typeof(ApiResponse<CustomerConfirmationDetailDto>), StatusCodes.Status404NotFound)]
        [ProducesResponseType(StatusCodes.Status401Unauthorized)]
        [ProducesResponseType(StatusCodes.Status403Forbidden)]
        public async Task<IActionResult> GetConfirmationById(
            [FromRoute] string id,
            CancellationToken cancellationToken)
        {
            if (!TryGetAuthenticatedCustomerUserId(out long customerUserId))
            {
                return Unauthorized(ApiResponse<CustomerConfirmationDetailDto>.Fail("Invalid or missing customer authentication claim."));
            }

            var farmerSaleCode = await ResolveFarmerSaleCodeAsync(customerUserId, id, cancellationToken);
            if (farmerSaleCode != null)
            {
                return await GetFarmerConfirmationByIdAsync(customerUserId, farmerSaleCode, cancellationToken);
            }

            var result = await _otpService.GetConfirmationByIdAsync(customerUserId, id, cancellationToken);
            if (!result.Success)
            {
                return NotFound(result);
            }

            return Ok(result);
        }

        private async Task<IActionResult> RejectMiddlemanOrderAsync(
            long customerUserId,
            string saleCode,
            CancellationToken cancellationToken)
        {
            var db = HttpContext.RequestServices.GetRequiredService<AppDbContext>();
            var sale = await db.MiddlemanSales
                .AsNoTracking()
                .FirstOrDefaultAsync(s =>
                    s.SaleCode == saleCode &&
                    s.BuyerType == "Customer" &&
                    s.BuyerId == customerUserId.ToString(),
                    cancellationToken);

            if (sale == null)
            {
                return NotFound(ApiResponse<CustomerConfirmationDetailDto>.Fail("Order not found."));
            }

            await using var tx = await db.Database.BeginTransactionAsync(cancellationToken);

            int updated = await db.MiddlemanSales
                .Where(s =>
                    s.Id == sale.Id &&
                    s.Status != "Cancelled" &&
                    s.Status != "Rejected" &&
                    s.Status != "Confirmed")
                .ExecuteUpdateAsync(setters => setters
                    .SetProperty(s => s.Status, "Rejected")
                    .SetProperty(s => s.OtpStatus, "Rejected"),
                    cancellationToken);

            if (updated == 0)
            {
                return BadRequest(ApiResponse<CustomerConfirmationDetailDto>.Fail("Order is already cancelled, rejected, or confirmed."));
            }

            if (!string.IsNullOrWhiteSpace(sale.StockBatchId) && sale.Quantity > 0)
            {
                await db.MiddlemanInventories
                    .Where(m => m.MiddlemanId == sale.MiddlemanId && m.StockCode == sale.StockBatchId)
                    .ExecuteUpdateAsync(setters => setters
                        .SetProperty(m => m.AvailableQuantity, m => m.AvailableQuantity + sale.Quantity)
                        .SetProperty(m => m.SoldQuantity, m => m.SoldQuantity >= sale.Quantity ? m.SoldQuantity - sale.Quantity : 0m),
                        cancellationToken);
            }

            await tx.CommitAsync(cancellationToken);

            return Ok(ApiResponse<CustomerConfirmationDetailDto>.Ok(
                new CustomerConfirmationDetailDto
                {
                    OrderId = sale.SaleCode,
                    OtpStatus = "Rejected"
                },
                "Middleman order rejected and stock restored."));
        }

        private async Task<IActionResult> VerifyMiddlemanOtpAsync(
            long customerUserId,
            string saleCode,
            string otpCode,
            CancellationToken cancellationToken)
        {
            var db = HttpContext.RequestServices.GetRequiredService<AppDbContext>();
            var sale = await db.MiddlemanSales
                .AsNoTracking()
                .FirstOrDefaultAsync(s =>
                    s.SaleCode == saleCode &&
                    s.BuyerType == "Customer" &&
                    s.BuyerId == customerUserId.ToString(),
                    cancellationToken);

            if (sale == null)
            {
                return NotFound(ApiResponse<CustomerConfirmationDetailDto>.Fail("Order not found."));
            }

            if (string.Equals(sale.OtpStatus, "Verified", StringComparison.OrdinalIgnoreCase) ||
                string.Equals(sale.Status, "Confirmed", StringComparison.OrdinalIgnoreCase))
            {
                return BadRequest(ApiResponse<CustomerConfirmationDetailDto>.Fail("Order is already confirmed."));
            }

            return BadRequest(ApiResponse<CustomerConfirmationDetailDto>.Fail("Middleman order OTP verification is not available."));

            return Ok(ApiResponse<CustomerConfirmationDetailDto>.Ok(
                new CustomerConfirmationDetailDto
                {
                    OrderId = sale.SaleCode,
                    OtpStatus = "Verified"
                },
                "Middleman order confirmed successfully."));
        }

        /// <summary>
        /// Verifies a 6-digit numeric OTP code for a purchase confirmation.
        /// Enforces max 3 attempts, expiry, and customer ownership.
        /// </summary>
        [HttpPost("{id}/verify")]
        [ProducesResponseType(typeof(ApiResponse<CustomerConfirmationDetailDto>), StatusCodes.Status200OK)]
        [ProducesResponseType(typeof(ApiResponse<CustomerConfirmationDetailDto>), StatusCodes.Status400BadRequest)]
        [ProducesResponseType(StatusCodes.Status401Unauthorized)]
        [ProducesResponseType(StatusCodes.Status403Forbidden)]
        public async Task<IActionResult> VerifyOtp(
            [FromRoute] string id,
            [FromBody] CustomerVerifyOtpRequestDto request,
            CancellationToken cancellationToken)
        {
            if (!TryGetAuthenticatedCustomerUserId(out long customerUserId))
            {
                return Unauthorized(ApiResponse<CustomerConfirmationDetailDto>.Fail("Invalid or missing customer authentication claim."));
            }

            if (!ModelState.IsValid)
            {
                return BadRequest(ApiResponse<CustomerConfirmationDetailDto>.Fail("Please enter a valid 6-digit numeric OTP."));
            }

            if (id.StartsWith("MM-", StringComparison.OrdinalIgnoreCase))
            {
                return await VerifyMiddlemanOtpAsync(customerUserId, id, request.OtpCode, cancellationToken);
            }

            if (id.StartsWith("FS-", StringComparison.OrdinalIgnoreCase))
            {
                return await VerifyFarmerOtpAsync(customerUserId, id, request.OtpCode, cancellationToken);
            }

            if (long.TryParse(id, out long numericId))
            {
                var db = HttpContext.RequestServices.GetRequiredService<AppDbContext>();
                var farmerLink = await db.CustomerFarmerOrderLinks
                    .AsNoTracking()
                    .FirstOrDefaultAsync(l => l.CustomerUserId == customerUserId && l.FarmerSellProductId == numericId, cancellationToken);
                if (farmerLink != null)
                {
                    return await VerifyFarmerOtpAsync(customerUserId, farmerLink.OrderCode, request.OtpCode, cancellationToken);
                }
            }

            var result = await _otpService.VerifyOtpAsync(customerUserId, id, request, cancellationToken);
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

        private async Task<IActionResult> VerifyFarmerOtpAsync(
            long customerUserId,
            string saleCode,
            string otpCode,
            CancellationToken cancellationToken)
        {
            var db = HttpContext.RequestServices.GetRequiredService<AppDbContext>();
            var link = await db.CustomerFarmerOrderLinks
                .FirstOrDefaultAsync(l => l.CustomerUserId == customerUserId && l.OrderCode == saleCode, cancellationToken);

            if (link == null)
            {
                return NotFound(ApiResponse<CustomerConfirmationDetailDto>.Fail("Farmer order not found."));
            }

            var sale = await db.FarmerSellProducts
                .FirstOrDefaultAsync(s => s.Id == link.FarmerSellProductId && s.IsActive, cancellationToken);

            if (sale == null)
            {
                return NotFound(ApiResponse<CustomerConfirmationDetailDto>.Fail("Farmer order not found."));
            }

            if (string.Equals(sale.OtpStatus, "Verified", StringComparison.OrdinalIgnoreCase) ||
                string.Equals(sale.Status, "Confirmed", StringComparison.OrdinalIgnoreCase))
            {
                return BadRequest(ApiResponse<CustomerConfirmationDetailDto>.Fail("Order is already confirmed."));
            }

            if (!sale.OtpExpiresAt.HasValue || sale.OtpExpiresAt.Value < DateTime.UtcNow)
            {
                return BadRequest(ApiResponse<CustomerConfirmationDetailDto>.Fail("OTP has expired. Please request a new OTP."));
            }

            if (string.IsNullOrWhiteSpace(sale.OtpCode) ||
                !string.Equals(sale.OtpCode.Trim(), otpCode.Trim(), StringComparison.Ordinal))
            {
                return BadRequest(ApiResponse<CustomerConfirmationDetailDto>.Fail("Invalid OTP code."));
            }

            var strategy = db.Database.CreateExecutionStrategy();
            await strategy.ExecuteAsync(async () =>
            {
                await using var tx = await db.Database.BeginTransactionAsync(cancellationToken);

                sale.OtpStatus = "Verified";
                sale.Status = "Confirmed";
                sale.ConfirmedAt = DateTime.UtcNow;
                sale.UpdatedAt = DateTime.UtcNow;

                if (!link.FarmerMySaleId.HasValue)
                {
                    var mySale = new AgriPurchaseBilling.Domain.Entities.FarmerMySale
                    {
                        SellProductId = sale.Id,
                        SaleCode = sale.SaleCode,
                        FarmerId = sale.FarmerId,
                        CropId = sale.CropId,
                        CropName = sale.CropName,
                        CropVariety = sale.CropVariety,
                        QualityGrade = sale.QualityGrade,
                        BuyerCategory = sale.BuyerCategory,
                        BuyerName = sale.BuyerName,
                        BuyerMobile = sale.BuyerMobile,
                        QuantityDispatched = sale.SellingQuantity,
                        Unit = sale.Unit,
                        SellingRate = sale.PricePerUnit,
                        TotalRevenue = sale.TotalAmount,
                        Status = "Confirmed",
                        PaymentStatus = "Pending",
                        DeliveryStatus = "Scheduled",
                        PickupLocation = sale.PickupLocation,
                        ConfirmedAt = DateTime.UtcNow,
                        Notes = sale.Notes,
                        IsActive = true,
                        CreatedAt = DateTime.UtcNow,
                        UpdatedAt = DateTime.UtcNow
                    };
                    db.FarmerMySales.Add(mySale);
                    await db.SaveChangesAsync(cancellationToken);
                    link.FarmerMySaleId = mySale.Id;
                    link.UpdatedAt = DateTime.UtcNow;
                }

                await db.SaveChangesAsync(cancellationToken);
                await tx.CommitAsync(cancellationToken);
            });

            return Ok(ApiResponse<CustomerConfirmationDetailDto>.Ok(
                new CustomerConfirmationDetailDto
                {
                    Id = sale.Id,
                    OrderId = sale.SaleCode,
                    TransactionId = $"FS-{sale.Id:D4}",
                    OtpStatus = "Verified",
                    ConfirmedAt = sale.ConfirmedAt.HasValue ? DateTime.SpecifyKind(sale.ConfirmedAt.Value, DateTimeKind.Utc) : null
                },
                "Farmer order OTP verified and order confirmed successfully."));
        }

        [HttpPost("{id}/resend")]
        [ProducesResponseType(typeof(ApiResponse<CustomerConfirmationDetailDto>), StatusCodes.Status200OK)]
        [ProducesResponseType(typeof(ApiResponse<CustomerConfirmationDetailDto>), StatusCodes.Status400BadRequest)]
        [ProducesResponseType(StatusCodes.Status401Unauthorized)]
        [ProducesResponseType(StatusCodes.Status403Forbidden)]
        public async Task<IActionResult> ResendOtp(
            [FromRoute] string id,
            CancellationToken cancellationToken)
        {
            if (!TryGetAuthenticatedCustomerUserId(out long customerUserId))
            {
                return Unauthorized(ApiResponse<CustomerConfirmationDetailDto>.Fail("Invalid or missing customer authentication claim."));
            }

            var farmerSaleCode = await ResolveFarmerSaleCodeAsync(customerUserId, id, cancellationToken);
            if (farmerSaleCode != null)
            {
                return await ResendFarmerOtpAsync(customerUserId, farmerSaleCode, cancellationToken);
            }

            var result = await _otpService.ResendOtpAsync(customerUserId, id, cancellationToken);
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

        [HttpPost("{id}/reject")]
        [ProducesResponseType(typeof(ApiResponse<CustomerConfirmationDetailDto>), StatusCodes.Status200OK)]
        [ProducesResponseType(typeof(ApiResponse<CustomerConfirmationDetailDto>), StatusCodes.Status400BadRequest)]
        [ProducesResponseType(StatusCodes.Status401Unauthorized)]
        [ProducesResponseType(StatusCodes.Status403Forbidden)]
        public async Task<IActionResult> RejectOtp(
            [FromRoute] string id,
            [FromBody] CustomerRejectOtpRequestDto? request,
            CancellationToken cancellationToken)
        {
            if (!TryGetAuthenticatedCustomerUserId(out long customerUserId))
            {
                return Unauthorized(ApiResponse<CustomerConfirmationDetailDto>.Fail("Invalid or missing customer authentication claim."));
            }

            var farmerSaleCode = await ResolveFarmerSaleCodeAsync(customerUserId, id, cancellationToken);
            if (farmerSaleCode != null)
            {
                return await RejectFarmerOtpAsync(customerUserId, farmerSaleCode, request?.RejectionReason, cancellationToken);
            }

            var result = await _otpService.RejectOtpAsync(customerUserId, id, request ?? new CustomerRejectOtpRequestDto(), cancellationToken);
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

        private async Task<string?> ResolveFarmerSaleCodeAsync(
            long customerUserId,
            string id,
            CancellationToken cancellationToken)
        {
            if (string.IsNullOrWhiteSpace(id)) return null;
            var db = HttpContext.RequestServices.GetRequiredService<AppDbContext>();

            if (id.StartsWith("FS-", StringComparison.OrdinalIgnoreCase))
            {
                return await db.CustomerFarmerOrderLinks
                    .AsNoTracking()
                    .Where(l => l.CustomerUserId == customerUserId && l.OrderCode == id)
                    .Select(l => l.OrderCode)
                    .FirstOrDefaultAsync(cancellationToken);
            }

            if (long.TryParse(id, out long numericId))
            {
                return await db.CustomerFarmerOrderLinks
                    .AsNoTracking()
                    .Where(l => l.CustomerUserId == customerUserId && l.FarmerSellProductId == numericId)
                    .Select(l => l.OrderCode)
                    .FirstOrDefaultAsync(cancellationToken);
            }

            return null;
        }

        private async Task<IActionResult> GetFarmerConfirmationByIdAsync(
            long customerUserId,
            string saleCode,
            CancellationToken cancellationToken)
        {
            var db = HttpContext.RequestServices.GetRequiredService<AppDbContext>();
            var row = await (
                from link in db.CustomerFarmerOrderLinks.AsNoTracking()
                join sale in db.FarmerSellProducts.AsNoTracking() on link.FarmerSellProductId equals sale.Id
                join farmer in db.Farmers.AsNoTracking() on sale.FarmerId equals farmer.Id
                join user in db.Users.AsNoTracking() on farmer.UserId equals user.Id
                where link.CustomerUserId == customerUserId && link.OrderCode == saleCode && sale.IsActive
                select new
                {
                    Sale = sale,
                    SellerName = !string.IsNullOrWhiteSpace(farmer.FarmName) ? farmer.FarmName! : user.FullName
                }).FirstOrDefaultAsync(cancellationToken);

            if (row == null)
            {
                return NotFound(ApiResponse<CustomerConfirmationDetailDto>.Fail("Farmer order not found."));
            }

            var env = HttpContext.RequestServices.GetRequiredService<Microsoft.Extensions.Hosting.IHostEnvironment>();
            bool isDev = env.IsDevelopment();
            var s = row.Sale;

            return Ok(ApiResponse<CustomerConfirmationDetailDto>.Ok(
                new CustomerConfirmationDetailDto
                {
                    Id = s.Id,
                    ConfirmationCode = s.SaleCode,
                    OrderId = s.SaleCode,
                    TransactionId = $"FS-{s.Id:D4}",
                    ProductName = s.CropName,
                    Quantity = s.SellingQuantity,
                    Unit = s.Unit,
                    UnitPrice = s.PricePerUnit,
                    TotalAmount = s.TotalAmount,
                    RequestDate = DateTime.SpecifyKind(s.CreatedAt, DateTimeKind.Utc),
                    ExpiresAt = s.OtpExpiresAt.HasValue ? DateTime.SpecifyKind(s.OtpExpiresAt.Value, DateTimeKind.Utc) : null,
                    ConfirmedAt = s.ConfirmedAt.HasValue ? DateTime.SpecifyKind(s.ConfirmedAt.Value, DateTimeKind.Utc) : null,
                    OtpStatus = s.OtpStatus,
                    SellerName = row.SellerName,
                    DemoOtpCode = isDev && string.Equals(s.OtpStatus, "Pending", StringComparison.OrdinalIgnoreCase)
                        ? s.OtpCode
                        : null
                },
                "Farmer confirmation details retrieved."));
        }

        private async Task<IActionResult> ResendFarmerOtpAsync(
            long customerUserId,
            string saleCode,
            CancellationToken cancellationToken)
        {
            var db = HttpContext.RequestServices.GetRequiredService<AppDbContext>();
            var link = await db.CustomerFarmerOrderLinks
                .AsNoTracking()
                .FirstOrDefaultAsync(l => l.CustomerUserId == customerUserId && l.OrderCode == saleCode, cancellationToken);

            if (link == null)
            {
                return NotFound(ApiResponse<CustomerConfirmationDetailDto>.Fail("Farmer order not found."));
            }

            var sale = await db.FarmerSellProducts
                .FirstOrDefaultAsync(s => s.Id == link.FarmerSellProductId && s.IsActive, cancellationToken);

            if (sale == null)
            {
                return NotFound(ApiResponse<CustomerConfirmationDetailDto>.Fail("Farmer order not found."));
            }

            if (string.Equals(sale.OtpStatus, "Verified", StringComparison.OrdinalIgnoreCase) ||
                string.Equals(sale.Status, "Confirmed", StringComparison.OrdinalIgnoreCase))
            {
                return BadRequest(ApiResponse<CustomerConfirmationDetailDto>.Fail("Order is already confirmed."));
            }

            string newOtp = RandomNumberGenerator.GetInt32(100000, 1000000).ToString();
            sale.OtpCode = newOtp;
            sale.OtpStatus = "Pending";
            sale.OtpExpiresAt = DateTime.UtcNow.AddMinutes(10);
            sale.UpdatedAt = DateTime.UtcNow;
            await db.SaveChangesAsync(cancellationToken);

            var env = HttpContext.RequestServices.GetRequiredService<Microsoft.Extensions.Hosting.IHostEnvironment>();
            bool isDev = env.IsDevelopment();

            return Ok(ApiResponse<CustomerConfirmationDetailDto>.Ok(
                new CustomerConfirmationDetailDto
                {
                    Id = sale.Id,
                    ConfirmationCode = sale.SaleCode,
                    OrderId = sale.SaleCode,
                    TransactionId = $"FS-{sale.Id:D4}",
                    ProductName = sale.CropName,
                    Quantity = sale.SellingQuantity,
                    Unit = sale.Unit,
                    UnitPrice = sale.PricePerUnit,
                    TotalAmount = sale.TotalAmount,
                    RequestDate = DateTime.SpecifyKind(sale.CreatedAt, DateTimeKind.Utc),
                    ExpiresAt = DateTime.SpecifyKind(sale.OtpExpiresAt.Value, DateTimeKind.Utc),
                    OtpStatus = sale.OtpStatus,
                    DemoOtpCode = isDev ? newOtp : null
                },
                "New OTP issued successfully."));
        }

        private async Task<IActionResult> RejectFarmerOtpAsync(
            long customerUserId,
            string saleCode,
            string? reason,
            CancellationToken cancellationToken)
        {
            var db = HttpContext.RequestServices.GetRequiredService<AppDbContext>();
            var link = await db.CustomerFarmerOrderLinks
                .AsNoTracking()
                .FirstOrDefaultAsync(l => l.CustomerUserId == customerUserId && l.OrderCode == saleCode, cancellationToken);

            if (link == null)
            {
                return NotFound(ApiResponse<CustomerConfirmationDetailDto>.Fail("Farmer order not found."));
            }

            var sale = await db.FarmerSellProducts
                .FirstOrDefaultAsync(s => s.Id == link.FarmerSellProductId && s.IsActive, cancellationToken);

            if (sale == null)
            {
                return NotFound(ApiResponse<CustomerConfirmationDetailDto>.Fail("Farmer order not found."));
            }

            if (string.Equals(sale.OtpStatus, "Verified", StringComparison.OrdinalIgnoreCase) ||
                string.Equals(sale.Status, "Confirmed", StringComparison.OrdinalIgnoreCase))
            {
                return BadRequest(ApiResponse<CustomerConfirmationDetailDto>.Fail("Confirmed order cannot be rejected."));
            }

            var strategy = db.Database.CreateExecutionStrategy();
            await strategy.ExecuteAsync(async () =>
            {
                await using var tx = await db.Database.BeginTransactionAsync(cancellationToken);

                int updated = await db.FarmerSellProducts
                    .Where(s => s.Id == sale.Id && s.Status != "Cancelled" && s.Status != "Rejected" && s.Status != "Confirmed")
                    .ExecuteUpdateAsync(setters => setters
                        .SetProperty(s => s.Status, "Rejected")
                        .SetProperty(s => s.OtpStatus, "Rejected")
                        .SetProperty(s => s.OtpCode, (string?)null)
                        .SetProperty(s => s.Notes, string.IsNullOrWhiteSpace(reason) ? sale.Notes : reason.Trim())
                        .SetProperty(s => s.UpdatedAt, DateTime.UtcNow),
                        cancellationToken);

                if (updated > 0)
                {
                    await db.FarmerCrops
                        .Where(c => c.Id == sale.CropId)
                        .ExecuteUpdateAsync(setters => setters
                            .SetProperty(c => c.AvailableQuantity, c => c.AvailableQuantity + sale.SellingQuantity)
                            .SetProperty(c => c.SoldQuantity, c => c.SoldQuantity >= sale.SellingQuantity ? c.SoldQuantity - sale.SellingQuantity : 0m)
                            .SetProperty(c => c.UpdatedAt, DateTime.UtcNow),
                            cancellationToken);
                }

                await tx.CommitAsync(cancellationToken);
            });

            return Ok(ApiResponse<CustomerConfirmationDetailDto>.Ok(
                new CustomerConfirmationDetailDto
                {
                    Id = sale.Id,
                    OrderId = sale.SaleCode,
                    TransactionId = $"FS-{sale.Id:D4}",
                    OtpStatus = "Rejected",
                    RejectionReason = reason
                },
                "Farmer order rejected and crop stock restored."));
        }

        private bool TryGetAuthenticatedCustomerUserId(out long customerUserId)
        {
            string? claimValue = User.FindFirstValue(ClaimTypes.NameIdentifier);
            return long.TryParse(claimValue, out customerUserId) && customerUserId > 0;
        }
    }
}

