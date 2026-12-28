using System.Security.Claims;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using AgriPurchaseBilling.Application.DTOs;
using AgriPurchaseBilling.Application.Interfaces;
using AgriPurchaseBilling.Domain.Entities;
using AgriPurchaseBilling.Infrastructure.Data;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using AgriPurchaseBilling.Api.Helpers;
using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.Storage;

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

            int sellerTypesCount = (hasVendorCart ? 1 : 0) + (hasFarmerCart ? 1 : 0) + (hasMiddlemanCart ? 1 : 0);
            if (sellerTypesCount > 1)
            {
                string normalizedTerms = checkoutRequest.PaymentTerms?.Trim() ?? string.Empty;
                if (!string.Equals(normalizedTerms, "COD", StringComparison.OrdinalIgnoreCase) &&
                    !string.Equals(normalizedTerms, "Cash on Delivery", StringComparison.OrdinalIgnoreCase))
                {
                    return BadRequest(ApiResponse<object>.Fail("Mixed cart across multiple seller types supports Cash on Delivery (COD) only."));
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
                            foreach (var ord in vendorResult.Data.Orders)
                            {
                                // CustomerPayment & Attempt #1 are already persisted atomically inside
                                // CustomerCartRepository.ExecuteCheckoutTransactionAsync to avoid
                                // duplicate key collisions on UQ_customer_payments_seller_order.
                                await CustomerDisplayOrderCodeHelper.AllocateInTransactionAsync(
                                    _dbContext.Database.GetDbConnection(),
                                    tx.GetDbTransaction(),
                                    customerUserId,
                                    "Vendor",
                                    ord.Id,
                                    cancellationToken);
                            }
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
                                    if (el.TryGetProperty("id", out var idProp) && idProp.TryGetInt64(out long farmerOrderId) && farmerOrderId > 0)
                                    {
                                        await CustomerDisplayOrderCodeHelper.AllocateInTransactionAsync(
                                            _dbContext.Database.GetDbConnection(),
                                            tx.GetDbTransaction(),
                                            customerUserId,
                                            "Farmer",
                                            farmerOrderId,
                                            cancellationToken);

                                        if (sellerTypesCount == 1 && checkoutRequest.VendorPayments?.Count > 0)
                                        {
                                            string fOrderCode = el.TryGetProperty("orderId", out var ocProp) ? (ocProp.GetString() ?? string.Empty) : string.Empty;
                                            string fSellerName = el.TryGetProperty("sellerName", out var snProp) ? (snProp.GetString() ?? string.Empty) : string.Empty;
                                            decimal fTotal = el.TryGetProperty("totalAmount", out var taProp) && taProp.TryGetDecimal(out var decTotal) ? decTotal : 0m;

                                            var fpSel = checkoutRequest.VendorPayments.FirstOrDefault(vp =>
                                                vp != null && !string.IsNullOrWhiteSpace(vp.SellerName) &&
                                                string.Equals(vp.SellerName.Trim(), fSellerName.Trim(), StringComparison.OrdinalIgnoreCase))
                                                ?? (ordersEl.GetArrayLength() == 1 && checkoutRequest.VendorPayments.Count == 1
                                                    ? checkoutRequest.VendorPayments[0]
                                                    : null);

                                            string fMethod = AgriPurchaseBilling.Application.Helpers.PaymentCalculationHelper.NormalizePaymentMethod(fpSel?.PaymentMethod) ?? "COD";
                                            string fRef = fpSel?.TransactionReference?.Trim() ?? string.Empty;
                                            if ((fMethod == "UPI" || fMethod == "BankTransfer") && !string.IsNullOrWhiteSpace(fRef) && !string.IsNullOrWhiteSpace(fOrderCode))
                                            {
                                                var (validRef, refErr) = AgriPurchaseBilling.Application.Helpers.PaymentCalculationHelper.ValidateTransactionReference(fRef, fMethod);
                                                if (!validRef)
                                                {
                                                    await tx.RollbackAsync(cancellationToken);
                                                    return BadRequest(ApiResponse<object>.Fail(refErr ?? "Invalid transaction reference."));
                                                }

                                                var linkRow = await _dbContext.CustomerFarmerOrderLinks
                                                    .AsNoTracking()
                                                    .FirstOrDefaultAsync(l => l.CustomerUserId == customerUserId && l.FarmerSellProductId == farmerOrderId, cancellationToken);
                                                var fspRow = await _dbContext.FarmerSellProducts
                                                    .AsNoTracking()
                                                    .FirstOrDefaultAsync(s => s.Id == farmerOrderId, cancellationToken);

                                                if (linkRow != null && fspRow != null)
                                                {
                                                    decimal resolvedTotal = fTotal > 0m ? fTotal : fspRow.TotalAmount;
                                                    decimal attemptAmt = string.Equals(fpSel?.PaymentMode, "Partial", StringComparison.OrdinalIgnoreCase) &&
                                                                         fpSel?.PaymentAmount > 0m
                                                        ? Math.Min(resolvedTotal, Math.Round(fpSel.PaymentAmount.Value, 2, MidpointRounding.AwayFromZero))
                                                        : resolvedTotal;
                                                    string fMode = attemptAmt < resolvedTotal ? "Partial" : "Full";
                                                    var utcNow = DateTime.UtcNow;

                                                    var fPayment = new CustomerPayment
                                                    {
                                                        CustomerFarmerOrderLinkId = linkRow.Id,
                                                        SellerType = "Farmer",
                                                        SellerId = fspRow.FarmerId,
                                                        OrderCode = fOrderCode,
                                                        SaleId = linkRow.FarmerMySaleId,
                                                        CustomerUserId = customerUserId,
                                                        PaymentMethod = fMethod,
                                                        PaymentMode = fMode,
                                                        PaymentStatus = "Pending Verification",
                                                        Amount = resolvedTotal,
                                                        LegacyConfirmedBaseline = 0m,
                                                        LatestTransactionReference = fRef,
                                                        LatestTransactionDate = utcNow,
                                                        CreatedAt = utcNow,
                                                        UpdatedAt = utcNow
                                                    };
                                                    _dbContext.CustomerPayments.Add(fPayment);
                                                    await _dbContext.SaveChangesAsync(cancellationToken);

                                                    _dbContext.CustomerPaymentAttempts.Add(new CustomerPaymentAttempt
                                                    {
                                                        CustomerPaymentId = fPayment.Id,
                                                        SellerType = "Farmer",
                                                        SellerId = fspRow.FarmerId,
                                                        AttemptNumber = 1,
                                                        PaymentMethod = fMethod,
                                                        Amount = attemptAmt,
                                                        TransactionReference = fRef,
                                                        TransactionDate = utcNow,
                                                        AttemptStatus = "Pending Verification",
                                                        AttemptSource = "Checkout",
                                                        ClientRequestId = string.IsNullOrWhiteSpace(checkoutRequest.IdempotencyKey)
                                                            ? null
                                                            : (checkoutRequest.IdempotencyKey.Trim().Length > 64
                                                                ? checkoutRequest.IdempotencyKey.Trim()[..64]
                                                                : checkoutRequest.IdempotencyKey.Trim()),
                                                        SubmittedAt = utcNow
                                                    });
                                                    await _dbContext.SaveChangesAsync(cancellationToken);
                                                }
                                            }
                                        }
                                    }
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
                        var mmResult = await ProcessMiddlemanCheckoutAsync(customerUserId, middlemanItems, checkoutRequest, sellerTypesCount > 1, cancellationToken);
                        if (!mmResult.Success)
                        {
                            await tx.RollbackAsync(cancellationToken);
                            return BadRequest(ApiResponse<object>.Fail(mmResult.ErrorMessage ?? "Failed to place middleman order."));
                        }
                        mergedOrders.AddRange(mmResult.Orders);
                        mergedOtps.AddRange(mmResult.Otps);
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

        private async Task<(bool Success, string? ErrorMessage, List<object> Orders, List<object> Otps)> ProcessMiddlemanCheckoutAsync(
            long customerUserId,
            List<MiddlemanCheckoutItemDto> requestedItems,
            CustomerCheckoutRequestDto request,
            bool forceCodOnly,
            CancellationToken cancellationToken)
        {
            var createdOrderSummaries = new List<object>();
            var createdOtpSummaries = new List<object>();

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
            var conn = _dbContext.Database.GetDbConnection();
            var dbTx = _dbContext.Database.CurrentTransaction?.GetDbTransaction();

            // Aggregate requested quantities per (MiddlemanId, normalized crop) so even
            // multiple batches of the same crop in one cart cannot exceed net stock
            var combinedByCrop = new Dictionary<(long MiddlemanId, string CropKey), (long SampleInvId, decimal TotalInSampleUnit, string SampleUnit)>();
            foreach (var kvp in combinedByInvId)
            {
                if (!invMap.TryGetValue(kvp.Key, out var inv))
                {
                    return (false, $"Selected Middleman product #{kvp.Key} is no longer available.", createdOrderSummaries, createdOtpSummaries);
                }

                if (kvp.Value <= 0m)
                {
                    return (false, $"Order quantity for '{inv.CropName}' must be greater than zero.", createdOrderSummaries, createdOtpSummaries);
                }

                string cropKey = NormalizeAlnumCrop(inv.CropName);
                string itemUnit = string.IsNullOrWhiteSpace(inv.Unit) ? "Quintal" : inv.Unit.Trim();
                var groupKey = (inv.MiddlemanId, cropKey);

                if (combinedByCrop.TryGetValue(groupKey, out var existing))
                {
                    decimal itemKg = kvp.Value * GetUnitKgFactor(itemUnit);
                    decimal existingFactor = GetUnitKgFactor(existing.SampleUnit);
                    decimal convertedQty = existingFactor > 0m ? itemKg / existingFactor : kvp.Value;
                    combinedByCrop[groupKey] = (existing.SampleInvId, existing.TotalInSampleUnit + convertedQty, existing.SampleUnit);
                }
                else
                {
                    combinedByCrop[groupKey] = (kvp.Key, kvp.Value, itemUnit);
                }
            }

            foreach (var entry in combinedByCrop.Values)
            {
                try
                {
                    await using var stockCmd = conn.CreateCommand();
                    stockCmd.Transaction = dbTx;
                    stockCmd.CommandText = "CALL sp_CustomerValidateMiddlemanOrderStock(@p_inv_id, @p_qty);";
                    var pInv = stockCmd.CreateParameter();
                    pInv.ParameterName = "@p_inv_id";
                    pInv.Value = entry.SampleInvId;
                    stockCmd.Parameters.Add(pInv);
                    var pQty = stockCmd.CreateParameter();
                    pQty.ParameterName = "@p_qty";
                    pQty.Value = Math.Round(entry.TotalInSampleUnit, 4, MidpointRounding.AwayFromZero);
                    stockCmd.Parameters.Add(pQty);
                    await stockCmd.ExecuteNonQueryAsync(cancellationToken);
                }
                catch (MySqlConnector.MySqlException ex) when (ex.SqlState == "45000")
                {
                    var sep = ex.Message.IndexOf('|');
                    string msg = sep >= 0 ? ex.Message[(sep + 1)..] : ex.Message;
                    return (false, msg, createdOrderSummaries, createdOtpSummaries);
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
            var env = HttpContext.RequestServices.GetRequiredService<Microsoft.Extensions.Hosting.IHostEnvironment>();
            bool isDev = env.IsDevelopment();

            foreach (var group in mmGroups)
            {
                long mmUserId = group.Key;
                string sellerName = mmProfiles.TryGetValue(mmUserId, out var mpName) && !string.IsNullOrWhiteSpace(mpName)
                    ? mpName
                    : (mmUsers.TryGetValue(mmUserId, out var uName) && !string.IsNullOrWhiteSpace(uName) ? uName : $"Middleman #{mmUserId}");

                string suffix = $"{utcNow:yyMMddHHmmss}{Random.Shared.Next(100, 999)}";
                string orderCode = $"ORD-MM-{suffix}";
                string saleCode = $"SALE-MM-{suffix}";

                var matchedPayment = forceCodOnly
                    ? null
                    : request.VendorPayments?.FirstOrDefault(vp =>
                        vp != null &&
                        (vp.VendorId == mmUserId ||
                         (!string.IsNullOrWhiteSpace(vp.SellerName) &&
                          string.Equals(vp.SellerName.Trim(), sellerName.Trim(), StringComparison.OrdinalIgnoreCase))));

                string rawMethod = forceCodOnly ? "COD" : (matchedPayment?.PaymentMethod?.Trim() ?? string.Empty);
                string resolvedPaymentMethod = rawMethod.Equals("UPI", StringComparison.OrdinalIgnoreCase)
                    ? "UPI"
                    : (rawMethod.Equals("BankTransfer", StringComparison.OrdinalIgnoreCase) || rawMethod.Equals("Bank Transfer", StringComparison.OrdinalIgnoreCase))
                        ? "BankTransfer"
                        : "COD";
                string resolvedTxRef = matchedPayment?.TransactionReference?.Trim() ?? string.Empty;
                if ((resolvedPaymentMethod == "UPI" || resolvedPaymentMethod == "BankTransfer") && resolvedTxRef.Length < 6)
                {
                    return (false, $"A valid transaction reference (at least 6 characters) is required for {sellerName} ({resolvedPaymentMethod}).", createdOrderSummaries, createdOtpSummaries);
                }
                string paymentTerms = resolvedPaymentMethod == "COD"
                    ? (!string.IsNullOrWhiteSpace(request.PaymentTerms) ? request.PaymentTerms.Trim() : "COD")
                    : resolvedPaymentMethod;
                string paymentStatus = (resolvedPaymentMethod == "UPI" || resolvedPaymentMethod == "BankTransfer")
                    ? "Pending Verification"
                    : "Unpaid";

                decimal itemsSubtotal = 0m;
                decimal totalQty = 0m;
                var saleItems = new List<VpSaleItem>();
                var itemSummaries = new List<object>();

                foreach (var kvp in group)
                {
                    var inv = invMap[kvp.Key];
                    decimal qty = kvp.Value;
                    decimal unitPrice = inv.AverageCost > 0m ? inv.AverageCost : inv.PurchaseRate;
                    decimal lineTotal = Math.Round(qty * unitPrice, 2, MidpointRounding.AwayFromZero);
                    itemsSubtotal += lineTotal;
                    totalQty += qty;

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
                    PaymentTerms = paymentTerms,
                    Notes = !string.IsNullOrWhiteSpace(request.Notes) ? request.Notes.Trim() : "Customer order placed to Middleman via Marketplace.",
                    OtpStatus = "Pending",
                    PaymentStatus = paymentStatus,
                    OrderStatus = "Pending",
                    CreatedAt = utcNow,
                    UpdatedAt = utcNow,
                    Items = saleItems
                };

                _dbContext.VpSales.Add(sale);
                await _dbContext.SaveChangesAsync(cancellationToken);

                if (_dbContext.Database.CurrentTransaction != null)
                {
                    await CustomerDisplayOrderCodeHelper.AllocateInTransactionAsync(
                        _dbContext.Database.GetDbConnection(),
                        _dbContext.Database.CurrentTransaction.GetDbTransaction(),
                        customerUserId,
                        "Middleman",
                        sale.Id,
                        cancellationToken);
                }

                if (resolvedPaymentMethod == "UPI" || resolvedPaymentMethod == "BankTransfer")
                {
                    decimal mmAttemptAmt = string.Equals(matchedPayment?.PaymentMode, "Partial", StringComparison.OrdinalIgnoreCase) &&
                                           matchedPayment?.PaymentAmount > 0m
                        ? Math.Min(sale.TotalAmount, Math.Round(matchedPayment.PaymentAmount.Value, 2, MidpointRounding.AwayFromZero))
                        : sale.TotalAmount;
                    string mmPayMode = mmAttemptAmt < sale.TotalAmount ? "Partial" : "Full";
                    string? mmClientReqId = string.IsNullOrWhiteSpace(request.IdempotencyKey)
                        ? null
                        : (request.IdempotencyKey.Trim().Length > 64
                            ? request.IdempotencyKey.Trim()[..64]
                            : request.IdempotencyKey.Trim());

                    var payment = new CustomerPayment
                    {
                        SellerType = "Middleman",
                        SellerId = mmUserId,
                        OrderCode = sale.OrderCode,
                        SaleId = sale.Id,
                        CustomerUserId = customerUserId,
                        PaymentMethod = resolvedPaymentMethod,
                        PaymentMode = mmPayMode,
                        PaymentStatus = "Pending Verification",
                        Amount = sale.TotalAmount,
                        LegacyConfirmedBaseline = 0m,
                        LatestTransactionReference = resolvedTxRef,
                        LatestTransactionDate = utcNow,
                        CreatedAt = utcNow,
                        UpdatedAt = utcNow
                    };
                    _dbContext.CustomerPayments.Add(payment);
                    await _dbContext.SaveChangesAsync(cancellationToken);

                    _dbContext.CustomerPaymentAttempts.Add(new CustomerPaymentAttempt
                    {
                        CustomerPaymentId = payment.Id,
                        SellerType = "Middleman",
                        SellerId = mmUserId,
                        AttemptNumber = 1,
                        PaymentMethod = resolvedPaymentMethod,
                        Amount = mmAttemptAmt,
                        TransactionReference = resolvedTxRef,
                        TransactionDate = utcNow,
                        AttemptStatus = "Pending Verification",
                        AttemptSource = "Checkout",
                        ClientRequestId = mmClientReqId,
                        SubmittedAt = utcNow
                    });
                    await _dbContext.SaveChangesAsync(cancellationToken);
                }

                string otp = RandomNumberGenerator.GetInt32(0, 1_000_000).ToString("D6");
                byte[] saltBytes = new byte[8];
                RandomNumberGenerator.Fill(saltBytes);
                string salt = Convert.ToHexString(saltBytes).ToLowerInvariant();
                string otpHash = $"{salt}:{Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(salt + otp))).ToLowerInvariant()}";

                string confirmationCode = $"OTP-MM-{suffix}";
                string firstProduct = saleItems.FirstOrDefault()?.ProductName ?? "Agricultural Produce";
                string firstUnit = saleItems.FirstOrDefault()?.Unit ?? "Quintal";
                DateTime expiresAt = utcNow.AddMinutes(10);

                var otpRow = new VpOtpConfirmation
                {
                    VendorId = 0L,
                    ConfirmationCode = confirmationCode,
                    TransactionCode = sale.SaleCode,
                    PartyCategory = "Customer",
                    PartyName = customerName,
                    PartyCode = customerCode,
                    Mobile = user?.Mobile,
                    TransactionType = "Middleman Order",
                    Product = firstProduct,
                    Quantity = totalQty,
                    Unit = firstUnit,
                    Amount = sale.TotalAmount,
                    OtpHash = otpHash,
                    OtpStatus = "Pending",
                    Attempts = 0,
                    SentAt = utcNow,
                    ExpiresAt = expiresAt,
                    SaleId = sale.Id,
                    CreatedAt = utcNow,
                    UpdatedAt = utcNow
                };
                _dbContext.VpOtpConfirmations.Add(otpRow);
                await _dbContext.SaveChangesAsync(cancellationToken);
                AgriPurchaseBilling.Application.Security.OtpSecurityHelper.CacheIssuedOtp(
                    otp,
                    expiresAt,
                    otpRow.Id.ToString(),
                    sale.SaleCode,
                    sale.OrderCode,
                    confirmationCode);

                createdOrderSummaries.Add(new
                {
                    id = sale.Id,
                    orderId = sale.OrderCode,
                    orderCode = sale.OrderCode,
                    saleCode = sale.SaleCode,
                    sellerType = "Middleman",
                    middlemanId = mmUserId,
                    vendorId = mmUserId,
                    sellerName,
                    orderStatus = sale.OrderStatus,
                    paymentStatus = sale.PaymentStatus,
                    paymentMethod = resolvedPaymentMethod,
                    transactionReference = resolvedTxRef,
                    totalAmount = sale.TotalAmount,
                    items = itemSummaries
                });

                createdOtpSummaries.Add(new
                {
                    id = otpRow.Id,
                    confirmationCode,
                    orderId = sale.OrderCode,
                    transactionId = sale.SaleCode,
                    sellerName,
                    otpStatus = otpRow.OtpStatus,
                    demoOtpCode = isDev ? otp : null,
                    expiresAt
                });
            }

            return (true, null, createdOrderSummaries, createdOtpSummaries);
        }

        private static string NormalizeAlnumCrop(string? cropName)
        {
            if (string.IsNullOrWhiteSpace(cropName)) return string.Empty;
            var sb = new StringBuilder(cropName.Length);
            foreach (char ch in cropName.Trim().ToLowerInvariant())
            {
                if (char.IsLetterOrDigit(ch)) sb.Append(ch);
            }
            return sb.ToString();
        }

        private static decimal GetUnitKgFactor(string? unit)
        {
            string u = (unit ?? string.Empty).Trim().ToLowerInvariant();
            if (u.Contains("quintal") || u.Contains("qtl")) return 100m;
            if (u == "mt" || u.Contains("metric ton") || u.Contains("tonne") || u.Contains("ton")) return 1000m;
            if (u is "g" or "gm" or "gms" || u.Contains("gram")) return 0.001m;
            if (u.Contains("bag")) return 50m;
            return 1m;
        }

        private bool TryGetAuthenticatedCustomerUserId(out long userId)
        {
            userId = 0;
            var claim = User.FindFirstValue(ClaimTypes.NameIdentifier) ?? User.FindFirstValue("sub");
            return long.TryParse(claim, out userId) && userId > 0;
        }
    }
}
