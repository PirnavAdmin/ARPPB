using System.Security.Claims;
using System.Text.Json;
using AgriPurchaseBilling.Application.DTOs;
using AgriPurchaseBilling.Application.Interfaces;
using AgriPurchaseBilling.Domain.Entities;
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
            var middlemanItems = checkoutRequest.MiddlemanItems?
                .Where(m => m != null && m.MiddlemanInventoryId > 0)
                .ToList() ?? new List<MiddlemanCheckoutItemDto>();
            bool hasMiddlemanCart = middlemanItems.Count > 0;

            if (!hasVendorCart && !hasFarmerCart && !hasMiddlemanCart)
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

            // Sync middleman inventory before transaction when Middleman items are present
            if (hasMiddlemanCart)
            {
                foreach (var item in middlemanItems)
                {
                    if (item.Quantity <= 0m)
                    {
                        return BadRequest(ApiResponse<object>.Fail("Order quantity must be greater than zero."));
                    }
                }

                var invIdsForSync = middlemanItems.Select(x => x.MiddlemanInventoryId).Distinct().ToList();
                var mmIdsToSync = await _dbContext.MiddlemanInventories
                    .AsNoTracking()
                    .Where(m => invIdsForSync.Contains(m.Id))
                    .Select(m => m.MiddlemanId)
                    .Distinct()
                    .ToListAsync(cancellationToken);

                foreach (var mmUid in mmIdsToSync)
                {
                    try
                    {
                        await _dbContext.Database.ExecuteSqlInterpolatedAsync(
                            $"CALL sp_MiddlemanSyncConfirmedPurchasesToInventory({mmUid})", cancellationToken);
                    }
                    catch
                    {
                        // Non-fatal
                    }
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

                    if (hasMiddlemanCart)
                    {
                        var mmResult = await ProcessMiddlemanCheckoutAsync(customerUserId, middlemanItems, checkoutRequest, cancellationToken);
                        if (!mmResult.Success)
                        {
                            await tx.RollbackAsync(cancellationToken);
                            return BadRequest(ApiResponse<object>.Fail(mmResult.ErrorMessage ?? "Failed to place middleman order."));
                        }
                        mergedOrders.AddRange(mmResult.Orders);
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

        private async Task<(bool Success, string? ErrorMessage, List<object> Orders)> ProcessMiddlemanCheckoutAsync(
            long customerUserId,
            List<MiddlemanCheckoutItemDto> requestedItems,
            CustomerCheckoutRequestDto request,
            CancellationToken cancellationToken)
        {
            var createdOrderSummaries = new List<object>();

            // Collapse duplicate inventory IDs so combined quantity is validated accurately
            var combinedByInvId = requestedItems
                .GroupBy(i => i.MiddlemanInventoryId)
                .ToDictionary(g => g.Key, g => g.Sum(x => x.Quantity));

            var invIds = combinedByInvId.Keys.ToList();
            var inventoryRows = await _dbContext.MiddlemanInventories
                .AsNoTracking()
                .Where(m => invIds.Contains(m.Id))
                .ToListAsync(cancellationToken);

            var invMap = inventoryRows.ToDictionary(m => m.Id);
            foreach (var kvp in combinedByInvId)
            {
                if (!invMap.TryGetValue(kvp.Key, out var inv))
                {
                    return (false, $"Selected Middleman product #{kvp.Key} is no longer available.", createdOrderSummaries);
                }

                if (kvp.Value <= 0m)
                {
                    return (false, $"Order quantity for '{inv.CropName}' must be greater than zero.", createdOrderSummaries);
                }

                if (inv.AvailableQuantity <= 0m)
                {
                    return (false, $"Insufficient available stock. Only 0 {inv.Unit} are available.", createdOrderSummaries);
                }

                if (kvp.Value > inv.AvailableQuantity)
                {
                    return (false, $"Insufficient available stock. Only {inv.AvailableQuantity:0.##} {inv.Unit} are available.", createdOrderSummaries);
                }
            }

            // Resolve Customer identity & delivery address
            var user = await _dbContext.Users.AsNoTracking().FirstOrDefaultAsync(u => u.Id == customerUserId, cancellationToken);
            var customerRow = await _dbContext.Customers.AsNoTracking().FirstOrDefaultAsync(c => c.UserId == customerUserId, cancellationToken);
            var customerProfile = await _dbContext.CustomerProfiles.AsNoTracking().FirstOrDefaultAsync(p => p.UserId == customerUserId, cancellationToken);

            string formattedAddress = request.DeliveryAddress?.Trim() ?? string.Empty;
            string customerDistrict = customerProfile?.District ?? string.Empty;
            string customerState = customerProfile?.State ?? string.Empty;

            if (string.IsNullOrWhiteSpace(formattedAddress) && request.DeliveryAddressId.HasValue && request.DeliveryAddressId.Value > 0)
            {
                var savedAddr = await _dbContext.CustomerDeliveryAddresses
                    .AsNoTracking()
                    .FirstOrDefaultAsync(a => a.Id == request.DeliveryAddressId.Value && a.UserId == customerUserId, cancellationToken);
                if (savedAddr != null)
                {
                    formattedAddress = $"{savedAddr.FullAddress}, {savedAddr.District}, {savedAddr.State} - {savedAddr.PinCode}".Trim();
                    customerDistrict = savedAddr.District;
                    customerState = savedAddr.State;
                }
            }

            if (string.IsNullOrWhiteSpace(formattedAddress))
            {
                var defaultAddr = await _dbContext.CustomerDeliveryAddresses
                    .AsNoTracking()
                    .Where(a => a.UserId == customerUserId)
                    .OrderByDescending(a => a.IsDefault)
                    .ThenByDescending(a => a.Id)
                    .FirstOrDefaultAsync(cancellationToken);
                if (defaultAddr != null)
                {
                    formattedAddress = $"{defaultAddr.FullAddress}, {defaultAddr.District}, {defaultAddr.State} - {defaultAddr.PinCode}".Trim();
                    customerDistrict = defaultAddr.District;
                    customerState = defaultAddr.State;
                }
                else if (customerProfile != null && !string.IsNullOrWhiteSpace(customerProfile.Address))
                {
                    formattedAddress = $"{customerProfile.Address}, {customerProfile.District}, {customerProfile.State} - {customerProfile.PinCode}".Trim();
                }
                else
                {
                    formattedAddress = "Customer Delivery Address";
                }
            }

            string customerName = !string.IsNullOrWhiteSpace(user?.FullName) ? user.FullName : $"Customer #{customerUserId}";
            string customerCode = !string.IsNullOrWhiteSpace(customerRow?.CustomerCode)
                ? customerRow.CustomerCode
                : $"CUST-2026-{customerUserId:D4}";

            var mmGroups = combinedByInvId
                .GroupBy(kvp => invMap[kvp.Key].MiddlemanId)
                .ToList();

            var mmUserIds = mmGroups.Select(g => g.Key).ToList();
            var mmProfiles = await _dbContext.MiddlemanProfiles.AsNoTracking()
                .Where(mp => mmUserIds.Contains(mp.UserId))
                .ToDictionaryAsync(mp => mp.UserId, mp => !string.IsNullOrWhiteSpace(mp.RegisteredBusinessName) ? mp.RegisteredBusinessName : mp.OwnerName, cancellationToken);
            var mmUsers = await _dbContext.Users.AsNoTracking()
                .Where(u => mmUserIds.Contains(u.Id))
                .ToDictionaryAsync(u => u.Id, u => u.FullName, cancellationToken);

            var utcNow = DateTime.UtcNow;
            var todayDate = utcNow.AddHours(5.5).Date;

            foreach (var group in mmGroups)
            {
                long mmUserId = group.Key;
                string sellerName = mmProfiles.TryGetValue(mmUserId, out var mpName) && !string.IsNullOrWhiteSpace(mpName)
                    ? mpName
                    : (mmUsers.TryGetValue(mmUserId, out var uName) && !string.IsNullOrWhiteSpace(uName) ? uName : $"Middleman #{mmUserId}");

                string suffix = $"{utcNow:yyMMddHHmmss}{Random.Shared.Next(100, 999)}";
                string orderCode = $"ORD-MM-{suffix}";
                string saleCode = $"SALE-MM-{suffix}";

                decimal itemsSubtotal = 0m;
                var saleItems = new List<VpSaleItem>();
                var itemSummaries = new List<object>();

                foreach (var kvp in group)
                {
                    var inv = invMap[kvp.Key];
                    decimal qty = kvp.Value;
                    decimal unitPrice = inv.AverageCost > 0m ? inv.AverageCost : inv.PurchaseRate;
                    decimal lineTotal = Math.Round(qty * unitPrice, 2, MidpointRounding.AwayFromZero);
                    itemsSubtotal += lineTotal;

                    saleItems.Add(new VpSaleItem
                    {
                        FinishedBatchId = inv.Id,
                        ProductName = inv.CropName.Trim(),
                        BatchCode = string.IsNullOrWhiteSpace(inv.CropVariety) ? inv.StockCode : inv.CropVariety.Trim(),
                        ProcessingBatchRef = "CUSTOMER-MIDDLEMAN-ORDER",
                        Quantity = qty,
                        Unit = string.IsNullOrWhiteSpace(inv.Unit) ? "Quintal" : inv.Unit.Trim(),
                        PricePerUnit = unitPrice,
                        CostPerUnit = inv.PurchaseRate,
                        LineTotal = lineTotal
                    });

                    itemSummaries.Add(new
                    {
                        productId = inv.Id,
                        productName = inv.CropName.Trim(),
                        quantity = qty,
                        unit = string.IsNullOrWhiteSpace(inv.Unit) ? "Quintal" : inv.Unit.Trim(),
                        unitPrice,
                        lineTotal
                    });
                }

                var sale = new VpSale
                {
                    VendorId = 0L,
                    MiddlemanId = mmUserId,
                    SaleCode = saleCode,
                    OrderCode = orderCode,
                    CustomerUserId = customerUserId,
                    CustomerCode = customerCode,
                    CustomerName = customerName,
                    CustomerMobile = user?.Mobile,
                    CustomerEmail = user?.Email,
                    CustomerDistrict = customerDistrict,
                    CustomerState = customerState,
                    DeliveryAddress = formattedAddress,
                    ItemsSubtotal = itemsSubtotal,
                    DiscountAmount = 0m,
                    TaxAmount = 0m,
                    DeliveryCharges = 0m,
                    OtherCharges = 0m,
                    TotalAmount = itemsSubtotal,
                    AmountReceived = 0m,
                    SaleDate = todayDate,
                    ExpectedDeliveryDate = todayDate.AddDays(4),
                    ExpectedPaymentDate = todayDate.AddDays(15),
                    PaymentTerms = !string.IsNullOrWhiteSpace(request.PaymentTerms) ? request.PaymentTerms.Trim() : "COD",
                    Notes = !string.IsNullOrWhiteSpace(request.Notes) ? request.Notes.Trim() : "Customer order placed to Middleman via Marketplace.",
                    OtpStatus = "Pending",
                    PaymentStatus = "Unpaid",
                    OrderStatus = "Pending",
                    CreatedAt = utcNow,
                    UpdatedAt = utcNow,
                    Items = saleItems
                };

                _dbContext.VpSales.Add(sale);
                await _dbContext.SaveChangesAsync(cancellationToken);

                createdOrderSummaries.Add(new
                {
                    id = sale.Id,
                    orderId = sale.OrderCode,
                    orderCode = sale.OrderCode,
                    saleCode = sale.SaleCode,
                    sellerType = "Middleman",
                    middlemanId = mmUserId,
                    sellerName,
                    orderStatus = sale.OrderStatus,
                    totalAmount = sale.TotalAmount,
                    items = itemSummaries
                });
            }

            return (true, null, createdOrderSummaries);
        }

        private bool TryGetAuthenticatedCustomerUserId(out long userId)
        {
            userId = 0;
            var claim = User.FindFirstValue(ClaimTypes.NameIdentifier) ?? User.FindFirstValue("sub");
            return long.TryParse(claim, out userId) && userId > 0;
        }
    }
}
