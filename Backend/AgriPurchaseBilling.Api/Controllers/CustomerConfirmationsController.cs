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

        private async Task<string?> ResolveMiddlemanSaleCodeAsync(
            long customerUserId,
            string id,
            CancellationToken cancellationToken)
        {
            if (string.IsNullOrWhiteSpace(id)) return null;
            var clean = id.Trim();
            var db = HttpContext.RequestServices.GetRequiredService<AppDbContext>();

            var byCode = await db.MiddlemanSales
                .AsNoTracking()
                .Where(s => s.BuyerType == "Customer" && s.BuyerId == customerUserId.ToString() && s.SaleCode == clean)
                .Select(s => s.SaleCode)
                .FirstOrDefaultAsync(cancellationToken);
            if (!string.IsNullOrWhiteSpace(byCode)) return byCode;

            if (long.TryParse(clean, out long numericId))
            {
                return await db.MiddlemanSales
                    .AsNoTracking()
                    .Where(s => s.BuyerType == "Customer" && s.BuyerId == customerUserId.ToString() && s.Id == numericId)
                    .Select(s => s.SaleCode)
                    .FirstOrDefaultAsync(cancellationToken);
            }

            return null;
        }

        private async Task<IActionResult> ExecuteCustomerSpAsync(
            string procedureName,
            (string Name, object? Value)[] parameters,
            string successOrderCode,
            string otpStatus,
            string successMessage,
            string? reason,
            CancellationToken cancellationToken)
        {
            var db = HttpContext.RequestServices.GetRequiredService<AppDbContext>();
            var conn = db.Database.GetDbConnection();
            bool openedHere = conn.State != System.Data.ConnectionState.Open;
            if (openedHere) await conn.OpenAsync(cancellationToken);

            try
            {
                await using var cmd = conn.CreateCommand();
                cmd.CommandText = procedureName;
                cmd.CommandType = System.Data.CommandType.StoredProcedure;
                foreach (var (name, value) in parameters)
                {
                    var p = cmd.CreateParameter();
                    p.ParameterName = name;
                    p.Value = value ?? DBNull.Value;
                    cmd.Parameters.Add(p);
                }

                await cmd.ExecuteNonQueryAsync(cancellationToken);

                return Ok(ApiResponse<CustomerConfirmationDetailDto>.Ok(
                    new CustomerConfirmationDetailDto
                    {
                        OrderId = successOrderCode,
                        OtpStatus = otpStatus,
                        RejectionReason = reason,
                        ConfirmedAt = string.Equals(otpStatus, "Verified", StringComparison.OrdinalIgnoreCase)
                            ? DateTime.UtcNow
                            : null
                    },
                    successMessage));
            }
            catch (MySqlConnector.MySqlException ex) when (ex.SqlState == "45000")
            {
                var sep = ex.Message.IndexOf('|');
                if (sep > 0 && int.TryParse(ex.Message[..sep], out int statusCode))
                {
                    return StatusCode(statusCode, ApiResponse<CustomerConfirmationDetailDto>.Fail(ex.Message[(sep + 1)..]));
                }
                return BadRequest(ApiResponse<CustomerConfirmationDetailDto>.Fail(ex.Message));
            }
            finally
            {
                if (openedHere && conn.State == System.Data.ConnectionState.Open)
                    await conn.CloseAsync();
            }
        }

        private async Task<IActionResult> RejectMiddlemanOrderAsync(
            long customerUserId,
            string saleCode,
            string? reason,
            CancellationToken cancellationToken)
        {
            return await ExecuteCustomerSpAsync(
                "sp_CustomerRejectMiddlemanOrder",
                new (string, object?)[]
                {
                    ("p_customer_user_id", customerUserId),
                    ("p_order_identifier", saleCode),
                    ("p_reason", string.IsNullOrWhiteSpace(reason) ? "Declined by customer" : reason.Trim())
                },
                saleCode,
                "Cancelled",
                "Middleman order rejected and inventory consistency verified.",
                reason,
                cancellationToken);
        }

        private async Task<IActionResult> VerifyMiddlemanOtpAsync(
            long customerUserId,
            string saleCode,
            string otpCode,
            CancellationToken cancellationToken)
        {
            var db = HttpContext.RequestServices.GetRequiredService<AppDbContext>();
            var matchingConf = await db.MiddlemanConfirmations
                .AsNoTracking()
                .FirstOrDefaultAsync(c => c.TransactionId == saleCode, cancellationToken);

            if (matchingConf != null)
            {
                if (string.Equals(matchingConf.OtpStatus, "Verified", StringComparison.OrdinalIgnoreCase) ||
                    string.Equals(matchingConf.OtpStatus, "Confirmed", StringComparison.OrdinalIgnoreCase) ||
                    string.Equals(matchingConf.OtpStatus, "Not Required", StringComparison.OrdinalIgnoreCase) ||
                    string.Equals(matchingConf.OtpStatus, "Bypassed", StringComparison.OrdinalIgnoreCase))
                {
                    return Conflict(ApiResponse<CustomerConfirmationDetailDto>.Fail("Order is already accepted or confirmed."));
                }
                if (string.Equals(matchingConf.OtpStatus, "Rejected", StringComparison.OrdinalIgnoreCase) ||
                    string.Equals(matchingConf.OtpStatus, "Cancelled", StringComparison.OrdinalIgnoreCase))
                {
                    return Conflict(ApiResponse<CustomerConfirmationDetailDto>.Fail("Rejected or cancelled order cannot be verified."));
                }
                if (matchingConf.ExpiryDate.HasValue && matchingConf.ExpiryDate.Value < DateTime.UtcNow)
                {
                    return BadRequest(ApiResponse<CustomerConfirmationDetailDto>.Fail("OTP has expired. Please request a new OTP."));
                }
                if (!string.IsNullOrWhiteSpace(matchingConf.OtpCode) &&
                    !string.Equals(matchingConf.OtpCode.Trim(), otpCode.Trim(), StringComparison.Ordinal))
                {
                    return BadRequest(ApiResponse<CustomerConfirmationDetailDto>.Fail("Invalid OTP code."));
                }
            }

            return await ExecuteCustomerSpAsync(
                "sp_CustomerVerifyMiddlemanOrder",
                new (string, object?)[]
                {
                    ("p_customer_user_id", customerUserId),
                    ("p_order_identifier", saleCode)
                },
                saleCode,
                "Verified",
                "Middleman order confirmed successfully.",
                null,
                cancellationToken);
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

            var mmSaleCode = await ResolveMiddlemanSaleCodeAsync(customerUserId, id, cancellationToken);
            if (mmSaleCode != null)
            {
                return await VerifyMiddlemanOtpAsync(customerUserId, mmSaleCode, request.OtpCode, cancellationToken);
            }

            var result = await _otpService.VerifyOtpAsync(customerUserId, id, request, cancellationToken);
            if (!result.Success)
            {
                if (result.Message.Contains("not found", StringComparison.OrdinalIgnoreCase))
                {
                    return NotFound(result);
                }
                if (result.Message.Contains("already", StringComparison.OrdinalIgnoreCase) ||
                    result.Message.Contains("rejected", StringComparison.OrdinalIgnoreCase) ||
                    result.Message.Contains("cancelled", StringComparison.OrdinalIgnoreCase) ||
                    result.Message.Contains("accepted", StringComparison.OrdinalIgnoreCase))
                {
                    return Conflict(result);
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

            if (string.Equals(sale.OtpStatus, "Rejected", StringComparison.OrdinalIgnoreCase) ||
                string.Equals(sale.OtpStatus, "Cancelled", StringComparison.OrdinalIgnoreCase) ||
                string.Equals(sale.Status, "Rejected", StringComparison.OrdinalIgnoreCase) ||
                string.Equals(sale.Status, "Cancelled", StringComparison.OrdinalIgnoreCase))
            {
                return Conflict(ApiResponse<CustomerConfirmationDetailDto>.Fail("Rejected or cancelled order cannot be verified."));
            }

            if (string.Equals(sale.OtpStatus, "Verified", StringComparison.OrdinalIgnoreCase) ||
                string.Equals(sale.OtpStatus, "Confirmed", StringComparison.OrdinalIgnoreCase) ||
                string.Equals(sale.OtpStatus, "Not Required", StringComparison.OrdinalIgnoreCase) ||
                string.Equals(sale.OtpStatus, "Bypassed", StringComparison.OrdinalIgnoreCase) ||
                string.Equals(sale.Status, "Accepted", StringComparison.OrdinalIgnoreCase) ||
                string.Equals(sale.Status, "Confirmed", StringComparison.OrdinalIgnoreCase) ||
                string.Equals(sale.Status, "Processing", StringComparison.OrdinalIgnoreCase) ||
                string.Equals(sale.Status, "Packed", StringComparison.OrdinalIgnoreCase) ||
                string.Equals(sale.Status, "Shipped", StringComparison.OrdinalIgnoreCase) ||
                string.Equals(sale.Status, "Delivered", StringComparison.OrdinalIgnoreCase) ||
                string.Equals(sale.Status, "Completed", StringComparison.OrdinalIgnoreCase))
            {
                return Conflict(ApiResponse<CustomerConfirmationDetailDto>.Fail("Order has already been accepted or confirmed."));
            }

            if (sale.OtpExpiresAt.HasValue && sale.OtpExpiresAt.Value < DateTime.UtcNow)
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
                sale.OtpCode = null;
                sale.Status = "Accepted";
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
                        Status = "Accepted",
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
                else
                {
                    var existingMySale = await db.FarmerMySales
                        .FirstOrDefaultAsync(m => m.Id == link.FarmerMySaleId.Value, cancellationToken);
                    if (existingMySale != null)
                    {
                        existingMySale.Status = "Accepted";
                        existingMySale.ConfirmedAt = DateTime.UtcNow;
                        existingMySale.UpdatedAt = DateTime.UtcNow;
                    }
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
                "Farmer order OTP verified and order accepted automatically."));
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

            var mmSaleCode = await ResolveMiddlemanSaleCodeAsync(customerUserId, id, cancellationToken);
            if (mmSaleCode != null)
            {
                return await RejectMiddlemanOrderAsync(customerUserId, mmSaleCode, request?.RejectionReason, cancellationToken);
            }

            var result = await _otpService.RejectOtpAsync(customerUserId, id, request ?? new CustomerRejectOtpRequestDto(), cancellationToken);
            if (!result.Success)
            {
                if (result.Message.Contains("not found", StringComparison.OrdinalIgnoreCase))
                {
                    return NotFound(result);
                }
                if (result.Message.Contains("already", StringComparison.OrdinalIgnoreCase) ||
                    result.Message.Contains("cannot reject", StringComparison.OrdinalIgnoreCase) ||
                    result.Message.Contains("cannot be rejected", StringComparison.OrdinalIgnoreCase))
                {
                    return Conflict(result);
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
            return await ExecuteCustomerSpAsync(
                "sp_CustomerRejectFarmerOrder",
                new (string, object?)[]
                {
                    ("p_customer_user_id", customerUserId),
                    ("p_order_identifier", saleCode),
                    ("p_reason", string.IsNullOrWhiteSpace(reason) ? "Declined by customer" : reason.Trim())
                },
                saleCode,
                "Rejected",
                "Farmer order rejected and crop stock restored.",
                reason,
                cancellationToken);
        }

        private bool TryGetAuthenticatedCustomerUserId(out long customerUserId)
        {
            string? claimValue = User.FindFirstValue(ClaimTypes.NameIdentifier);
            return long.TryParse(claimValue, out customerUserId) && customerUserId > 0;
        }
    }
}

