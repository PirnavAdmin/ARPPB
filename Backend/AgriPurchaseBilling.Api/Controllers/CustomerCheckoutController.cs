using System.Security.Claims;
using System.Text.Json;
using AgriPurchaseBilling.Application.DTOs;
using AgriPurchaseBilling.Application.Interfaces;
using AgriPurchaseBilling.Infrastructure.Data;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using Microsoft.EntityFrameworkCore;

namespace AgriPurchaseBilling.Api.Controllers
{
    [ApiController]
    [Authorize(Roles = "Customer")]
    [Route("api/v1/customer/checkout")]
    [Produces("application/json")]
    public sealed class CustomerCheckoutController : ControllerBase
    {
        private readonly AppDbContext _dbContext;
        private readonly ICustomerCartService _cartService;
        private readonly ICustomerFarmerCartService _farmerCartService;

        public CustomerCheckoutController(
            AppDbContext dbContext,
            ICustomerCartService cartService,
            ICustomerFarmerCartService farmerCartService)
        {
            _dbContext = dbContext;
            _cartService = cartService;
            _farmerCartService = farmerCartService;
        }

        [HttpPost]
        [ProducesResponseType(typeof(ApiResponse<object>), StatusCodes.Status200OK)]
        [ProducesResponseType(typeof(ApiResponse<object>), StatusCodes.Status400BadRequest)]
        [ProducesResponseType(StatusCodes.Status401Unauthorized)]
        public async Task<IActionResult> Checkout(
            [FromBody] CustomerCheckoutRequestDto? request,
            CancellationToken cancellationToken)
        {
            if (!TryGetAuthenticatedCustomerUserId(out long customerUserId))
            {
                return Unauthorized(ApiResponse<object>.Fail("Invalid or missing customer authentication claim."));
            }

            var checkoutRequest = request ?? new CustomerCheckoutRequestDto();

            bool hasVendorCart = await _dbContext.CustomerCartItems
                .AsNoTracking()
                .AnyAsync(c => c.CustomerUserId == customerUserId, cancellationToken);
            bool hasFarmerCart = await _dbContext.CustomerFarmerCartItems
                .AsNoTracking()
                .AnyAsync(c => c.CustomerUserId == customerUserId, cancellationToken);

            if (!hasVendorCart && !hasFarmerCart)
            {
                return BadRequest(ApiResponse<object>.Fail("Cart is empty. Add products to cart before checkout."));
            }

            if (hasVendorCart && hasFarmerCart)
            {
                string normalizedTerms = checkoutRequest.PaymentTerms?.Trim() ?? string.Empty;
                if (!string.Equals(normalizedTerms, "COD", StringComparison.OrdinalIgnoreCase) &&
                    !string.Equals(normalizedTerms, "Cash on Delivery", StringComparison.OrdinalIgnoreCase))
                {
                    return BadRequest(ApiResponse<object>.Fail("Mixed cart (Farmer + Vendor) supports Cash on Delivery (COD) only."));
                }
            }

            var strategy = _dbContext.Database.CreateExecutionStrategy();
            return await strategy.ExecuteAsync<IActionResult>(async () =>
            {
                await using var tx = await _dbContext.Database.BeginTransactionAsync(cancellationToken);
                try
                {
                    var mergedOrders = new List<object>();
                    var mergedOtps = new List<object>();

                    if (hasVendorCart)
                    {
                        var vendorResult = await _cartService.CheckoutAsync(customerUserId, checkoutRequest, cancellationToken);
                        if (!vendorResult.Success)
                        {
                            await tx.RollbackAsync(cancellationToken);
                            return BadRequest(vendorResult);
                        }
                        if (vendorResult.Data?.Orders != null)
                        {
                            mergedOrders.AddRange(vendorResult.Data.Orders);
                        }
                        if (vendorResult.Data?.Otps != null)
                        {
                            mergedOtps.AddRange(vendorResult.Data.Otps);
                        }
                    }

                    if (hasFarmerCart)
                    {
                        var farmerResult = await _farmerCartService.CheckoutFarmerCartAsync(customerUserId, checkoutRequest, cancellationToken);
                        if (!farmerResult.Success)
                        {
                            await tx.RollbackAsync(cancellationToken);
                            return BadRequest(farmerResult);
                        }
                        if (farmerResult.Data != null)
                        {
                            using var doc = JsonDocument.Parse(JsonSerializer.Serialize(farmerResult.Data));
                            if (doc.RootElement.TryGetProperty("orders", out var ordersEl) && ordersEl.ValueKind == JsonValueKind.Array)
                            {
                                foreach (var el in ordersEl.EnumerateArray())
                                {
                                    mergedOrders.Add(el.Clone());
                                }
                            }
                            if (doc.RootElement.TryGetProperty("otpConfirmations", out var otpsEl) && otpsEl.ValueKind == JsonValueKind.Array)
                            {
                                foreach (var el in otpsEl.EnumerateArray())
                                {
                                    mergedOtps.Add(el.Clone());
                                }
                            }
                        }
                    }

                    await tx.CommitAsync(cancellationToken);

                    return Ok(ApiResponse<object>.Ok(
                        new
                        {
                            orders = mergedOrders,
                            otpConfirmations = mergedOtps,
                            totalOrdersCreated = mergedOrders.Count
                        },
                        "Order placed successfully."));
                }
                catch
                {
                    await tx.RollbackAsync(cancellationToken);
                    throw;
                }
            });
        }

        private bool TryGetAuthenticatedCustomerUserId(out long userId)
        {
            userId = 0;
            var claim = User.FindFirstValue(ClaimTypes.NameIdentifier) ?? User.FindFirstValue("sub");
            return long.TryParse(claim, out userId) && userId > 0;
        }
    }
}
