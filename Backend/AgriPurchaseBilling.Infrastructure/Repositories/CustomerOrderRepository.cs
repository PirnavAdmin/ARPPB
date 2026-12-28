using AgriPurchaseBilling.Application.DTOs;
using AgriPurchaseBilling.Application.Interfaces;
using AgriPurchaseBilling.Domain.Entities;
using AgriPurchaseBilling.Infrastructure.Data;
using Microsoft.EntityFrameworkCore;

namespace AgriPurchaseBilling.Infrastructure.Repositories
{
    /// <summary>
    /// Read-only repository executing order-level queries on vp_sales and vp_sale_items for Customer My Orders.
    /// Strictly scoped to the authenticated customer's user identity and excludes internal vendor drafts.
    /// </summary>
    public class CustomerOrderRepository : ICustomerOrderRepository
    {
        private readonly AppDbContext _context;

        public CustomerOrderRepository(AppDbContext context)
        {
            _context = context;
        }

        public async Task<CustomerOrderPagedDto> GetOrdersAsync(
            long customerUserId,
            CustomerOrderQueryDto query,
            DateTime? effectiveFromDate,
            DateTime? effectiveToDate,
            string? normalizedStatus,
            string? normalizedCategory,
            string normalizedSortBy,
            bool isAsc,
            CancellationToken cancellationToken = default)
        {
            var baseQuery = _context.VpSales.AsNoTracking()
                .Where(s => s.CustomerUserId == customerUserId && s.OrderStatus.ToLower() != "draft");

            // Status filter
            if (!string.IsNullOrWhiteSpace(normalizedStatus) && normalizedStatus != "all")
            {
                if (normalizedStatus == "shipped")
                {
                    baseQuery = baseQuery.Where(s =>
                        s.OrderStatus.ToLower() == "shipped" ||
                        s.OrderStatus.ToLower() == "dispatched" ||
                        s.OrderStatus.ToLower() == "in transit" ||
                        s.OrderStatus.ToLower() == "out for delivery");
                }
                else
                {
                    baseQuery = baseQuery.Where(s => s.OrderStatus.ToLower() == normalizedStatus);
                }
            }

            // Date filtering
            if (effectiveFromDate.HasValue)
            {
                DateTime from = effectiveFromDate.Value.Date;
                baseQuery = baseQuery.Where(s => s.SaleDate >= from);
            }

            if (effectiveToDate.HasValue)
            {
                DateTime to = effectiveToDate.Value.Date;
                baseQuery = baseQuery.Where(s => s.SaleDate <= to);
            }

            // Category filter via item joined to vendor_finished_products
            if (!string.IsNullOrWhiteSpace(normalizedCategory) && normalizedCategory != "all")
            {
                baseQuery = baseQuery.Where(s => s.Items.Any(si =>
                    _context.VendorFinishedProducts.Any(p => p.Id == si.FinishedBatchId && p.Category.ToLower() == normalizedCategory)));
            }

            // Search filter
            if (!string.IsNullOrWhiteSpace(query.Search))
            {
                string term = query.Search.Trim().ToLower();
                baseQuery = baseQuery.Where(s =>
                    s.OrderCode.ToLower().Contains(term) ||
                    s.SaleCode.ToLower().Contains(term) ||
                    (s.Notes != null && s.Notes.ToLower().Contains(term)) ||
                    s.Items.Any(si =>
                        si.ProductName.ToLower().Contains(term) ||
                        si.BatchCode.ToLower().Contains(term) ||
                        (si.ProcessingBatchRef != null && si.ProcessingBatchRef.ToLower().Contains(term))));
            }

            // Order sorting
            IQueryable<VpSale> ordered = (normalizedSortBy, isAsc) switch
            {
                ("ordercode", true) => baseQuery.OrderBy(s => s.OrderCode).ThenBy(s => s.Id),
                ("ordercode", false) => baseQuery.OrderByDescending(s => s.OrderCode).ThenByDescending(s => s.Id),
                ("totalamount", true) => baseQuery.OrderBy(s => s.TotalAmount).ThenBy(s => s.Id),
                ("totalamount", false) => baseQuery.OrderByDescending(s => s.TotalAmount).ThenByDescending(s => s.Id),
                ("orderstatus", true) => baseQuery.OrderBy(s => s.OrderStatus).ThenBy(s => s.Id),
                ("orderstatus", false) => baseQuery.OrderByDescending(s => s.OrderStatus).ThenByDescending(s => s.Id),
                ("orderdate", true) => baseQuery.OrderBy(s => s.SaleDate).ThenBy(s => s.CreatedAt).ThenBy(s => s.Id),
                _ => baseQuery.OrderByDescending(s => s.SaleDate).ThenByDescending(s => s.CreatedAt).ThenByDescending(s => s.Id)
            };

            int totalCount;
            List<VpSale> sales;

            if (query.Page == 1)
            {
                sales = await ordered
                    .Include(s => s.Items)
                    .Take(query.PageSize + 1)
                    .ToListAsync(cancellationToken);

                if (sales.Count <= query.PageSize)
                {
                    totalCount = sales.Count;
                }
                else
                {
                    totalCount = await baseQuery.CountAsync(cancellationToken);
                    sales = sales.Take(query.PageSize).ToList();
                }
            }
            else
            {
                totalCount = await baseQuery.CountAsync(cancellationToken);
                if (totalCount == 0 || (query.Page - 1) * query.PageSize >= totalCount)
                {
                    int emptyTotalPages = totalCount == 0
                        ? 0
                        : (int)Math.Ceiling(totalCount / (double)query.PageSize);
                    return new CustomerOrderPagedDto
                    {
                        Items = new List<CustomerOrderListDto>(),
                        Page = query.Page,
                        PageSize = query.PageSize,
                        TotalCount = totalCount,
                        TotalPages = emptyTotalPages,
                        HasNextPage = false,
                        HasPreviousPage = query.Page > 1 && totalCount > 0
                    };
                }

                sales = await ordered
                    .Include(s => s.Items)
                    .Skip((query.Page - 1) * query.PageSize)
                    .Take(query.PageSize)
                    .ToListAsync(cancellationToken);
            }

            int totalPages = totalCount == 0
                ? 0
                : (int)Math.Ceiling(totalCount / (double)query.PageSize);

            // Fetch categories for all products present in the page's order items (skip query when empty)
            var batchIds = sales
                .SelectMany(s => s.Items)
                .Select(i => i.FinishedBatchId)
                .Distinct()
                .ToList();

            var categoryMap = batchIds.Count > 0
                ? await _context.VendorFinishedProducts.AsNoTracking()
                    .Where(p => batchIds.Contains(p.Id))
                    .ToDictionaryAsync(p => p.Id, p => p.Category, cancellationToken)
                : new Dictionary<long, string>();

            var vendorIds = sales.Where(s => s.VendorId > 0).Select(s => s.VendorId).Distinct().ToList();
            var vendorProfiles = vendorIds.Count > 0
                ? await _context.VendorProfiles.AsNoTracking()
                    .Where(vp => vp.VendorId.HasValue && vendorIds.Contains(vp.VendorId.Value))
                    .Select(vp => new { VendorId = vp.VendorId!.Value, vp.BusinessName, vp.OwnerName })
                    .ToListAsync(cancellationToken)
                : new();
            var sellerNameMap = vendorProfiles
                .GroupBy(vp => vp.VendorId)
                .ToDictionary(
                    g => g.Key,
                    g =>
                    {
                        var vp = g.First();
                        if (!string.IsNullOrWhiteSpace(vp.BusinessName) && vp.BusinessName != "string") return vp.BusinessName;
                        if (!string.IsNullOrWhiteSpace(vp.OwnerName) && vp.OwnerName != "string") return vp.OwnerName;
                        return $"Vendor #{vp.VendorId}";
                    });

            var middlemanIds = sales
                .Where(s => s.VendorId == 0 && s.MiddlemanId.HasValue && s.MiddlemanId.Value > 0)
                .Select(s => s.MiddlemanId!.Value)
                .Distinct()
                .ToList();
            var middlemanNameMap = new Dictionary<long, string>();
            if (middlemanIds.Count > 0)
            {
                var mmProfiles = await _context.MiddlemanProfiles.AsNoTracking()
                    .Where(mp => middlemanIds.Contains(mp.UserId))
                    .Select(mp => new { mp.UserId, mp.RegisteredBusinessName, mp.OwnerName })
                    .ToListAsync(cancellationToken);
                foreach (var mp in mmProfiles)
                {
                    if (!string.IsNullOrWhiteSpace(mp.RegisteredBusinessName)) middlemanNameMap[mp.UserId] = mp.RegisteredBusinessName;
                    else if (!string.IsNullOrWhiteSpace(mp.OwnerName)) middlemanNameMap[mp.UserId] = mp.OwnerName;
                }

                var missingMmIds = middlemanIds.Where(id => !middlemanNameMap.ContainsKey(id)).ToList();
                if (missingMmIds.Count > 0)
                {
                    var mmUsers = await _context.Users.AsNoTracking()
                        .Where(u => missingMmIds.Contains(u.Id))
                        .Select(u => new { u.Id, u.FullName })
                        .ToListAsync(cancellationToken);
                    foreach (var u in mmUsers)
                    {
                        if (!string.IsNullOrWhiteSpace(u.FullName)) middlemanNameMap[u.Id] = u.FullName;
                    }
                }
            }

            var items = sales.Select(s =>
            {
                var firstItem = s.Items.FirstOrDefault();
                string productName = firstItem?.ProductName ?? "Agricultural Crop";
                if (s.Items.Count > 1)
                {
                    productName += $" (+{s.Items.Count - 1} more)";
                }

                string? category = null;
                if (firstItem != null && categoryMap.TryGetValue(firstItem.FinishedBatchId, out string? cat))
                {
                    category = cat;
                }

                decimal totalQty = s.Items.Sum(i => i.Quantity);
                string unit = firstItem?.Unit ?? string.Empty;

                decimal remaining = Math.Max(0m, s.TotalAmount - s.AmountReceived);
                return new CustomerOrderListDto
                {
                    Id = s.Id,
                    OrderId = s.OrderCode,
                    TransactionId = string.IsNullOrWhiteSpace(s.SaleCode) ? null : s.SaleCode,
                    OrderDate = s.SaleDate,
                    Product = productName,
                    Category = category,
                    Quantity = totalQty,
                    Unit = unit,
                    TotalAmount = s.TotalAmount,
                    OrderTotal = s.TotalAmount,
                    AmountPaid = s.AmountReceived,
                    VerifiedPaidAmount = s.AmountReceived,
                    PendingVerificationAmount = 0m,
                    RemainingBalance = remaining,
                    AvailableToPay = remaining,
                    CanMakePayment = remaining > 0m &&
                        !string.Equals(s.OrderStatus, "Cancelled", StringComparison.OrdinalIgnoreCase) &&
                        !string.Equals(s.OrderStatus, "Rejected", StringComparison.OrdinalIgnoreCase) &&
                        !string.Equals(ResolvePaymentMethodFromTerms(s.PaymentTerms), "COD", StringComparison.OrdinalIgnoreCase),
                    PaymentStatus = string.IsNullOrWhiteSpace(s.PaymentStatus) ? "Unpaid" : s.PaymentStatus,
                    PaymentMethod = ResolvePaymentMethodFromTerms(s.PaymentTerms),
                    SellerName = s.VendorId == 0 && s.MiddlemanId.HasValue && s.MiddlemanId.Value > 0
                        ? (middlemanNameMap.TryGetValue(s.MiddlemanId.Value, out string? mn) ? mn : $"Middleman #{s.MiddlemanId.Value}")
                        : (sellerNameMap.TryGetValue(s.VendorId, out string? sn) ? sn : $"Vendor #{s.VendorId}"),
                    OrderStatus = s.OrderStatus,
                    OtpStatus = s.OtpStatus,
                    ExpectedDeliveryDate = s.ExpectedDeliveryDate,
                    ExpectedPaymentDate = s.ExpectedPaymentDate,
                    BatchReference = firstItem?.BatchCode
                };
            }).ToList();

            return new CustomerOrderPagedDto
            {
                Items = items,
                Page = query.Page,
                PageSize = query.PageSize,
                TotalCount = totalCount,
                TotalPages = totalPages,
                HasNextPage = query.Page < totalPages,
                HasPreviousPage = query.Page > 1
            };
        }

        public async Task<CustomerOrderDetailDto?> GetOrderByIdAsync(
            long customerUserId,
            string orderIdentifier,
            CancellationToken cancellationToken = default)
        {
            if (string.IsNullOrWhiteSpace(orderIdentifier))
            {
                return null;
            }

            string cleanId = orderIdentifier.Trim().ToLowerInvariant();
            bool isNumeric = long.TryParse(cleanId, out long numericId);

            var sale = await _context.VpSales.AsNoTracking()
                .Include(s => s.Items)
                .FirstOrDefaultAsync(s =>
                    s.CustomerUserId == customerUserId &&
                    s.OrderStatus.ToLower() != "draft" &&
                    ((isNumeric && s.Id == numericId) || s.OrderCode.ToLower() == cleanId),
                    cancellationToken);

            if (sale == null)
            {
                return null;
            }

            string? sellerName = null;
            string? sellerDistrict = null;
            string? sellerState = null;
            string? sellerLocation = null;
            decimal? sellerLatitude = null;
            decimal? sellerLongitude = null;

            if (sale.VendorId == 0 && sale.MiddlemanId.HasValue && sale.MiddlemanId.Value > 0)
            {
                long mmUid = sale.MiddlemanId.Value;
                var mmProfile = await _context.MiddlemanProfiles.AsNoTracking()
                    .FirstOrDefaultAsync(mp => mp.UserId == mmUid, cancellationToken);
                if (mmProfile != null)
                {
                    sellerName = !string.IsNullOrWhiteSpace(mmProfile.RegisteredBusinessName) && mmProfile.RegisteredBusinessName != "string"
                        ? mmProfile.RegisteredBusinessName
                        : (!string.IsNullOrWhiteSpace(mmProfile.OwnerName) && mmProfile.OwnerName != "string" ? mmProfile.OwnerName : null);
                    sellerDistrict = mmProfile.District;
                    sellerState = mmProfile.State;
                    sellerLatitude = mmProfile.Latitude;
                    sellerLongitude = mmProfile.Longitude;

                    var locParts = new[]
                    {
                        mmProfile.PremisesAddress,
                        mmProfile.VillageArea,
                        mmProfile.Mandal,
                        mmProfile.District,
                        mmProfile.State,
                        mmProfile.PinCode,
                        mmProfile.Country
                    }
                    .Where(x => !string.IsNullOrWhiteSpace(x))
                    .Select(x => x!.Trim())
                    .Distinct(StringComparer.OrdinalIgnoreCase);

                    sellerLocation = string.Join(", ", locParts);
                    if (string.IsNullOrWhiteSpace(sellerLocation)) sellerLocation = null;
                }
                if (string.IsNullOrWhiteSpace(sellerName))
                {
                    var mmUser = await _context.Users.AsNoTracking().FirstOrDefaultAsync(u => u.Id == mmUid, cancellationToken);
                    sellerName = !string.IsNullOrWhiteSpace(mmUser?.FullName) ? mmUser.FullName : $"Middleman #{mmUid}";
                }
            }
            else
            {
                var vendorProfile = await _context.VendorProfiles.AsNoTracking()
                    .FirstOrDefaultAsync(vp => vp.VendorId == sale.VendorId, cancellationToken);

                if (vendorProfile != null && !string.IsNullOrWhiteSpace(vendorProfile.BusinessName) && vendorProfile.BusinessName != "string")
                {
                    sellerName = vendorProfile.BusinessName;
                }
                else if (vendorProfile != null && !string.IsNullOrWhiteSpace(vendorProfile.OwnerName) && vendorProfile.OwnerName != "string")
                {
                    sellerName = vendorProfile.OwnerName;
                }
                else
                {
                    var vendor = await _context.Vendors.AsNoTracking()
                        .FirstOrDefaultAsync(v => v.Id == sale.VendorId, cancellationToken);
                    if (vendor != null)
                    {
                        sellerName = vendor.VendorCode;
                    }
                }

                sellerDistrict = vendorProfile?.District;
                sellerState = vendorProfile?.State;
                sellerLocation = string.Join(", ", new[] { sellerDistrict, sellerState }.Where(x => !string.IsNullOrWhiteSpace(x)));
                if (string.IsNullOrWhiteSpace(sellerLocation)) sellerLocation = null;
            }

            // Categories lookup for items
            var batchIds = sale.Items.Select(i => i.FinishedBatchId).Distinct().ToList();
            var productCategories = await _context.VendorFinishedProducts.AsNoTracking()
                .Where(p => batchIds.Contains(p.Id))
                .ToDictionaryAsync(p => p.Id, p => p.Category, cancellationToken);

            var firstItem = sale.Items.FirstOrDefault();
            string primaryProduct = firstItem?.ProductName ?? "Agricultural Crop";
            string? primaryCategory = null;
            if (firstItem != null && productCategories.TryGetValue(firstItem.FinishedBatchId, out string? cat))
            {
                primaryCategory = cat;
            }

            var lineItems = sale.Items.Select(i => new CustomerOrderItemDto
            {
                Id = i.Id,
                FinishedBatchId = i.FinishedBatchId,
                ProductName = i.ProductName,
                Category = productCategories.TryGetValue(i.FinishedBatchId, out string? c) ? c : null,
                BatchCode = string.IsNullOrWhiteSpace(i.BatchCode) ? i.ProcessingBatchRef : i.BatchCode,
                Quantity = i.Quantity,
                Unit = i.Unit,
                UnitPrice = i.PricePerUnit,
                LineTotal = i.LineTotal
            }).ToList();

            // Timeline derived strictly from real database timestamps (not fabricated)
            var resolvedOrderStatus = sale.OrderStatus;
            var timeline = new List<CustomerOrderTimelineDto>();

            if (sale.VendorId == 0 && sale.MiddlemanId.HasValue && sale.MiddlemanId.Value > 0)
            {
                try
                {
                    var connStr = _context.Database.GetConnectionString();
                    if (!string.IsNullOrWhiteSpace(connStr))
                    {
                        var identifier = !string.IsNullOrWhiteSpace(sale.OrderCode)
                            ? sale.OrderCode.Trim()
                            : (!string.IsNullOrWhiteSpace(sale.SaleCode) ? sale.SaleCode.Trim() : sale.Id.ToString());

                        await using var conn = new MySqlConnector.MySqlConnection(connStr);
                        await conn.OpenAsync(cancellationToken);
                        await using var cmd = new MySqlConnector.MySqlCommand(
                            "CALL sp_mc_order_fulfilment_timeline_get(@p_mm, @p_id);", conn);
                        cmd.Parameters.AddWithValue("@p_mm", sale.MiddlemanId.Value);
                        cmd.Parameters.AddWithValue("@p_id", identifier);

                        await using var reader = await cmd.ExecuteReaderAsync(cancellationToken);
                        if (await reader.ReadAsync(cancellationToken) && !reader.IsDBNull(reader.GetOrdinal("fulfilment_status")))
                        {
                            var pipelineStatus = reader.GetString("fulfilment_status");
                            if (!string.IsNullOrWhiteSpace(pipelineStatus) &&
                                !string.Equals(resolvedOrderStatus, "Cancelled", StringComparison.OrdinalIgnoreCase) &&
                                !string.Equals(resolvedOrderStatus, "Rejected", StringComparison.OrdinalIgnoreCase))
                            {
                                resolvedOrderStatus = pipelineStatus;
                            }
                        }

                        if (await reader.NextResultAsync(cancellationToken))
                        {
                            while (await reader.ReadAsync(cancellationToken))
                            {
                                var stageStatus = reader.IsDBNull(reader.GetOrdinal("status")) ? string.Empty : reader.GetString("status");
                                var stageNote = reader.IsDBNull(reader.GetOrdinal("note")) ? string.Empty : reader.GetString("note");
                                var stageTs = reader.IsDBNull(reader.GetOrdinal("event_at"))
                                    ? string.Empty
                                    : DateTime.SpecifyKind(reader.GetDateTime("event_at"), DateTimeKind.Utc)
                                        .AddHours(5.5)
                                        .ToString("yyyy-MM-dd HH:mm:ss");
                                if (!string.IsNullOrWhiteSpace(stageStatus))
                                {
                                    timeline.Add(new CustomerOrderTimelineDto
                                    {
                                        Status = stageStatus,
                                        Timestamp = stageTs,
                                        Note = stageNote
                                    });
                                }
                            }
                        }
                    }
                }
                catch
                {
                    timeline.Clear();
                }
            }

            if (timeline.Count == 0)
            {
                if (string.Equals(resolvedOrderStatus, "Accepted", StringComparison.OrdinalIgnoreCase))
                {
                    resolvedOrderStatus = "Confirmed";
                }

                timeline.Add(new CustomerOrderTimelineDto
                {
                    Status = "New",
                    Timestamp = sale.CreatedAt.ToString("yyyy-MM-dd HH:mm:ss"),
                    Note = "Order placed and logged in system."
                });

                if (!string.Equals(resolvedOrderStatus, "New", StringComparison.OrdinalIgnoreCase) &&
                    !string.Equals(resolvedOrderStatus, "Draft", StringComparison.OrdinalIgnoreCase))
                {
                    timeline.Add(new CustomerOrderTimelineDto
                    {
                        Status = resolvedOrderStatus,
                        Timestamp = sale.UpdatedAt.ToString("yyyy-MM-dd HH:mm:ss"),
                        Note = $"Order status progressed to {resolvedOrderStatus}."
                    });
                }

                if (sale.DeliveredAt.HasValue)
                {
                    timeline.Add(new CustomerOrderTimelineDto
                    {
                        Status = "Delivered",
                        Timestamp = sale.DeliveredAt.Value.ToString("yyyy-MM-dd HH:mm:ss"),
                        Note = "Order delivered to destination."
                    });
                }
            }

            return new CustomerOrderDetailDto
            {
                Id = sale.Id,
                OrderId = sale.OrderCode,
                TransactionId = string.IsNullOrWhiteSpace(sale.SaleCode) ? null : sale.SaleCode,
                OrderDate = sale.SaleDate,
                OrderStatus = resolvedOrderStatus,
                OtpStatus = sale.OtpStatus,
                ExpectedDeliveryDate = sale.ExpectedDeliveryDate,
                ExpectedPaymentDate = sale.ExpectedPaymentDate,
                TotalAmount = sale.TotalAmount,
                OrderTotal = sale.TotalAmount,
                AmountPaid = sale.AmountReceived,
                VerifiedPaidAmount = sale.AmountReceived,
                PendingVerificationAmount = 0m,
                RemainingBalance = Math.Max(0m, sale.TotalAmount - sale.AmountReceived),
                AvailableToPay = Math.Max(0m, sale.TotalAmount - sale.AmountReceived),
                CanMakePayment = Math.Max(0m, sale.TotalAmount - sale.AmountReceived) > 0m &&
                    !string.Equals(resolvedOrderStatus, "Cancelled", StringComparison.OrdinalIgnoreCase) &&
                    !string.Equals(resolvedOrderStatus, "Rejected", StringComparison.OrdinalIgnoreCase) &&
                    !string.Equals(ResolvePaymentMethodFromTerms(sale.PaymentTerms), "COD", StringComparison.OrdinalIgnoreCase),
                PaymentStatus = string.IsNullOrWhiteSpace(sale.PaymentStatus) ? "Unpaid" : sale.PaymentStatus,
                PaymentMethod = ResolvePaymentMethodFromTerms(sale.PaymentTerms),
                DeliveryAddress = sale.DeliveryAddress,
                CancellationReason = sale.CancelReason,
                SellerName = sellerName,
                SellerLocation = sellerLocation,
                SellerLatitude = sellerLatitude,
                SellerLongitude = sellerLongitude,
                Product = primaryProduct,
                Category = primaryCategory,
                BatchReference = firstItem?.BatchCode ?? firstItem?.ProcessingBatchRef,
                Quantity = sale.Items.Sum(i => i.Quantity),
                Unit = firstItem?.Unit ?? string.Empty,
                UnitPrice = firstItem?.PricePerUnit ?? 0m,
                Timeline = timeline
            };
        }

        public async Task<(int StatusCode, string? ErrorMessage, CustomerOrderPaymentDetailsDto? Data)> GetOrderPaymentDetailsAsync(
            long customerUserId,
            string orderIdentifier,
            decimal? requestedAmount = null,
            CancellationToken cancellationToken = default)
        {
            if (string.IsNullOrWhiteSpace(orderIdentifier))
            {
                return (400, "Order identifier is required.", null);
            }

            var connStr = _context.Database.GetConnectionString();
            if (string.IsNullOrWhiteSpace(connStr))
            {
                return (500, "Database connection string is not configured.", null);
            }

            try
            {
                await using var conn = new MySqlConnector.MySqlConnection(connStr);
                await conn.OpenAsync(cancellationToken);

                await using var cmd = new MySqlConnector.MySqlCommand(
                    "CALL sp_customer_order_payment_details_get(@p_customer, @p_order_id);", conn);
                cmd.Parameters.AddWithValue("@p_customer", customerUserId);
                cmd.Parameters.AddWithValue("@p_order_id", orderIdentifier.Trim());

                await using var r = await cmd.ExecuteReaderAsync(cancellationToken);
                if (!await r.ReadAsync(cancellationToken))
                {
                    return (404, "Order not found.", null);
                }

                string orderCode = ReadString(r, "order_code") ?? string.Empty;
                long sellerId = r.GetInt64(r.GetOrdinal("seller_id"));
                string sellerType = ReadString(r, "seller_type") ?? "Vendor";
                string sellerName = ReadString(r, "seller_name") ?? $"{sellerType} #{sellerId}";
                string? upiId = ReadString(r, "upi_id");
                if (string.IsNullOrWhiteSpace(upiId)) upiId = null;
                else upiId = upiId.Trim();

                string? accHolder = ReadString(r, "account_holder_name");
                string? bankName = ReadString(r, "bank_name");
                string? branchName = ReadString(r, "branch_name");
                string? accNumber = ReadString(r, "account_number");
                string? ifsc = ReadString(r, "ifsc_code");
                decimal orderTotal = r.GetDecimal(r.GetOrdinal("order_total"));
                decimal verifiedPaid = r.GetDecimal(r.GetOrdinal("verified_paid_amount"));
                decimal pendingAmount = r.GetDecimal(r.GetOrdinal("pending_verification_amount"));
                decimal remaining = r.GetDecimal(r.GetOrdinal("remaining_balance"));
                decimal availableToPay = r.GetDecimal(r.GetOrdinal("available_to_pay"));
                string? paymentMethod = ReadString(r, "payment_method");
                string paymentMode = ReadString(r, "payment_mode") ?? "Full";
                string paymentStatus = ReadString(r, "payment_status") ?? "Unpaid";
                bool canMakePayment = Convert.ToInt32(r.GetValue(r.GetOrdinal("can_make_payment"))) == 1;
                string? restrictionReason = ReadString(r, "payment_restriction_reason");

                if (requestedAmount.HasValue)
                {
                    if (!canMakePayment || availableToPay <= 0m)
                    {
                        return (400, restrictionReason ?? "This order is not eligible for online payment QR generation.", null);
                    }

                    if (requestedAmount.Value > availableToPay)
                    {
                        return (400,
                            $"Requested QR amount ({requestedAmount.Value:0.00}) cannot exceed available payable balance ({availableToPay:0.00}).",
                            null);
                    }
                }

                decimal? qrAmount = canMakePayment && availableToPay > 0m
                    ? (requestedAmount ?? availableToPay)
                    : (decimal?)null;

                string? upiQrData = upiId != null && qrAmount.HasValue
                    ? AgriPurchaseBilling.Application.Helpers.PaymentCalculationHelper.BuildUpiPaymentIntent(
                        upiId,
                        sellerName,
                        qrAmount.Value,
                        orderCode,
                        $"Order {orderCode}")
                    : null;
                string? upiQrImageBase64 = upiQrData != null
                    ? AgriPurchaseBilling.Application.Helpers.PaymentCalculationHelper.GenerateUpiQrImageBase64(upiQrData)
                    : null;

                bool hasBank = !string.IsNullOrWhiteSpace(accNumber) && !string.IsNullOrWhiteSpace(ifsc);

                var dto = new CustomerOrderPaymentDetailsDto
                {
                    OrderId = orderCode,
                    VendorId = sellerId,
                    SellerId = sellerId,
                    SellerType = sellerType,
                    SellerName = sellerName,
                    UpiId = upiId,
                    UpiQrData = upiQrData,
                    UpiQrImageBase64 = upiQrImageBase64,
                    QrAmount = qrAmount,
                    IsUpiAvailable = upiId != null,
                    IsBankTransferAvailable = hasBank,
                    AmountPayable = availableToPay,
                    OrderTotal = orderTotal,
                    VerifiedPaidAmount = verifiedPaid,
                    PendingVerificationAmount = pendingAmount,
                    RemainingBalance = remaining,
                    AvailableToPay = availableToPay,
                    PaymentMethod = paymentMethod,
                    PaymentMode = paymentMode,
                    PaymentStatus = paymentStatus,
                    CanMakePayment = canMakePayment,
                    PaymentRestrictionReason = restrictionReason,
                    BankDetails = !hasBank
                        ? null
                        : new CustomerCartVendorBankDetailsDto
                        {
                            AccountHolderName = !string.IsNullOrWhiteSpace(accHolder) ? accHolder : sellerName,
                            BankName = bankName ?? string.Empty,
                            BranchName = branchName ?? string.Empty,
                            FullAccountNumber = accNumber!.Trim(),
                            IfscCode = ifsc!.Trim()
                        }
                };

                return (200, null, dto);
            }
            catch (MySqlConnector.MySqlException ex) when (ex.Number == 1644)
            {
                var (status, msg) = ParseSpError(ex.Message);
                return (status, msg, null);
            }
        }

        public async Task<(int StatusCode, string? ErrorMessage, CustomerOrderPaymentsSummaryDto? Data)> GetOrderPaymentsAsync(
            long customerUserId,
            string orderIdentifier,
            CancellationToken cancellationToken = default)
        {
            if (string.IsNullOrWhiteSpace(orderIdentifier))
            {
                return (400, "Order identifier is required.", null);
            }

            var connStr = _context.Database.GetConnectionString();
            if (string.IsNullOrWhiteSpace(connStr))
            {
                return (500, "Database connection string is not configured.", null);
            }

            try
            {
                await using var conn = new MySqlConnector.MySqlConnection(connStr);
                await conn.OpenAsync(cancellationToken);

                await using var cmd = new MySqlConnector.MySqlCommand(
                    "CALL sp_customer_order_payments_get(@p_customer, @p_order_id);", conn);
                cmd.Parameters.AddWithValue("@p_customer", customerUserId);
                cmd.Parameters.AddWithValue("@p_order_id", orderIdentifier.Trim());

                await using var r = await cmd.ExecuteReaderAsync(cancellationToken);
                if (!await r.ReadAsync(cancellationToken))
                {
                    return (404, "Order not found.", null);
                }

                var summary = new CustomerOrderPaymentsSummaryDto
                {
                    OrderId = r.GetInt64(r.GetOrdinal("order_id")),
                    OrderCode = ReadString(r, "order_code") ?? string.Empty,
                    SellerId = r.GetInt64(r.GetOrdinal("seller_id")),
                    SellerType = ReadString(r, "seller_type") ?? string.Empty,
                    SellerName = ReadString(r, "seller_name") ?? string.Empty,
                    OrderTotal = r.GetDecimal(r.GetOrdinal("order_total")),
                    VerifiedPaidAmount = r.GetDecimal(r.GetOrdinal("verified_paid_amount")),
                    PendingVerificationAmount = r.GetDecimal(r.GetOrdinal("pending_verification_amount")),
                    RemainingBalance = r.GetDecimal(r.GetOrdinal("remaining_balance")),
                    AvailableToPay = r.GetDecimal(r.GetOrdinal("available_to_pay")),
                    PaymentMethod = ReadString(r, "payment_method"),
                    PaymentMode = ReadString(r, "payment_mode") ?? "Full",
                    PaymentStatus = ReadString(r, "payment_status") ?? "Unpaid",
                    CanMakePayment = Convert.ToInt32(r.GetValue(r.GetOrdinal("can_make_payment"))) == 1,
                    PaymentRestrictionReason = ReadString(r, "payment_restriction_reason")
                };

                if (await r.NextResultAsync(cancellationToken))
                {
                    while (await r.ReadAsync(cancellationToken))
                    {
                        summary.Attempts.Add(new CustomerPaymentAttemptDto
                        {
                            AttemptId = r.GetInt64(r.GetOrdinal("attempt_id")),
                            AttemptNumber = r.GetInt32(r.GetOrdinal("attempt_number")),
                            Amount = r.GetDecimal(r.GetOrdinal("amount")),
                            PaymentMethod = ReadString(r, "payment_method") ?? string.Empty,
                            TransactionReference = ReadString(r, "transaction_reference"),
                            TransactionDate = ReadNullableDateTime(r, "transaction_date"),
                            SubmittedAt = r.GetDateTime(r.GetOrdinal("submitted_at")),
                            VerificationStatus = ReadString(r, "verification_status") ?? string.Empty,
                            VerifiedAt = ReadNullableDateTime(r, "verified_at"),
                            RejectedAt = ReadNullableDateTime(r, "rejected_at"),
                            RejectionReason = ReadString(r, "rejection_reason"),
                            AttemptSource = ReadString(r, "attempt_source")
                        });
                    }
                }

                return (200, null, summary);
            }
            catch (MySqlConnector.MySqlException ex) when (ex.Number == 1644)
            {
                var (status, msg) = ParseSpError(ex.Message);
                return (status, msg, null);
            }
        }

        public async Task<List<CustomerOrderPaymentBatchSummaryDto>> GetPaymentSummariesBatchAsync(
            long customerUserId,
            IEnumerable<string> orderCodes,
            CancellationToken cancellationToken = default)
        {
            var distinctCodes = orderCodes?
                .Where(c => !string.IsNullOrWhiteSpace(c))
                .Select(c => c.Trim())
                .Distinct(StringComparer.OrdinalIgnoreCase)
                .ToList() ?? new List<string>();

            var results = new List<CustomerOrderPaymentBatchSummaryDto>();
            if (distinctCodes.Count == 0 || customerUserId <= 0)
            {
                return results;
            }

            var connStr = _context.Database.GetConnectionString();
            if (string.IsNullOrWhiteSpace(connStr))
            {
                return results;
            }

            try
            {
                await using var conn = new MySqlConnector.MySqlConnection(connStr);
                await conn.OpenAsync(cancellationToken);

                await using var cmd = new MySqlConnector.MySqlCommand(
                    "CALL sp_customer_order_payment_summaries_batch(@p_customer, @p_codes);", conn);
                cmd.Parameters.AddWithValue("@p_customer", customerUserId);
                cmd.Parameters.AddWithValue("@p_codes", string.Join(",", distinctCodes));

                await using var r = await cmd.ExecuteReaderAsync(cancellationToken);
                while (await r.ReadAsync(cancellationToken))
                {
                    results.Add(new CustomerOrderPaymentBatchSummaryDto
                    {
                        SellerType = ReadString(r, "seller_type") ?? string.Empty,
                        SellerId = r.GetInt64(r.GetOrdinal("seller_id")),
                        OrderCode = ReadString(r, "order_code") ?? string.Empty,
                        SaleId = ReadNullableInt64(r, "sale_id"),
                        CustomerFarmerOrderLinkId = ReadNullableInt64(r, "customer_farmer_order_link_id"),
                        PaymentMethod = ReadString(r, "payment_method"),
                        PaymentMode = ReadString(r, "payment_mode") ?? "Full",
                        PaymentStatus = ReadString(r, "payment_status") ?? "Unpaid",
                        VerifiedPaidAmount = r.GetDecimal(r.GetOrdinal("verified_paid_amount")),
                        PendingVerificationAmount = r.GetDecimal(r.GetOrdinal("pending_verification_amount"))
                    });
                }
            }
            catch
            {
                // Graceful fallback if batch enrichment SP is unavailable
            }

            return results;
        }

        private static string? ResolvePaymentMethodFromTerms(string? paymentTerms) =>
            AgriPurchaseBilling.Application.Helpers.PaymentCalculationHelper.NormalizePaymentMethod(paymentTerms);

        public async Task<(int StatusCode, string? ErrorMessage, CustomerPaymentSubmitResultDto? Data)> SubmitPaymentReferenceAsync(
            long customerUserId,
            string orderIdentifier,
            string? paymentMethod,
            string transactionReference,
            DateTime transactionDate,
            decimal? amount,
            string? clientRequestId,
            CancellationToken cancellationToken = default)
        {
            var connStr = _context.Database.GetConnectionString();
            if (string.IsNullOrWhiteSpace(connStr))
            {
                return (500, "Database connection string is not configured.", null);
            }

            CustomerPaymentSubmitResultDto? submitResult = null;
            try
            {
                await using var conn = new MySqlConnector.MySqlConnection(connStr);
                await conn.OpenAsync(cancellationToken);

                await using var cmd = new MySqlConnector.MySqlCommand(
                    "CALL sp_customer_order_payment_submit(@p_customer, @p_order_id, @p_method, @p_amount, @p_ref, @p_date, @p_req_id);",
                    conn);
                cmd.Parameters.AddWithValue("@p_customer", customerUserId);
                cmd.Parameters.AddWithValue("@p_order_id", orderIdentifier.Trim());
                cmd.Parameters.AddWithValue("@p_method", string.IsNullOrWhiteSpace(paymentMethod) ? DBNull.Value : paymentMethod.Trim());
                cmd.Parameters.AddWithValue("@p_amount", amount.HasValue ? Math.Round(amount.Value, 2, MidpointRounding.AwayFromZero) : DBNull.Value);
                cmd.Parameters.AddWithValue("@p_ref", transactionReference.Trim());
                cmd.Parameters.AddWithValue("@p_date", transactionDate);
                cmd.Parameters.AddWithValue("@p_req_id", string.IsNullOrWhiteSpace(clientRequestId) ? DBNull.Value : clientRequestId.Trim());

                await using var r = await cmd.ExecuteReaderAsync(cancellationToken);
                if (!await r.ReadAsync(cancellationToken))
                {
                    return (500, "Failed to record payment reference.", null);
                }

                string orderCode = ReadString(r, "order_code") ?? string.Empty;
                string sellerType = ReadString(r, "seller_type") ?? "Vendor";
                long sellerId = r.GetInt64(r.GetOrdinal("seller_id"));
                long sellerUserId = r.GetInt64(r.GetOrdinal("seller_user_id"));
                string sellerName = ReadString(r, "seller_name") ?? $"{sellerType} #{sellerId}";
                long attemptId = r.GetInt64(r.GetOrdinal("attempt_id"));
                int attemptNumber = r.GetInt32(r.GetOrdinal("attempt_number"));
                string resolvedMethod = ReadString(r, "payment_method") ?? "BankTransfer";
                string paymentMode = ReadString(r, "payment_mode") ?? "Full";
                string paymentStatus = ReadString(r, "payment_status") ?? "Pending Verification";
                string trRef = ReadString(r, "transaction_reference") ?? transactionReference.Trim();
                DateTime trDate = ReadNullableDateTime(r, "transaction_date") ?? transactionDate;
                decimal submittedAmount = r.GetDecimal(r.GetOrdinal("submitted_amount"));
                decimal orderTotal = r.GetDecimal(r.GetOrdinal("order_total"));
                decimal verifiedPaid = r.GetDecimal(r.GetOrdinal("verified_paid_amount"));
                decimal pendingAmount = r.GetDecimal(r.GetOrdinal("pending_verification_amount"));
                decimal remainingBalance = r.GetDecimal(r.GetOrdinal("remaining_balance"));
                decimal availableToPay = r.GetDecimal(r.GetOrdinal("available_to_pay"));
                bool canMakePayment = Convert.ToInt32(r.GetValue(r.GetOrdinal("can_make_payment"))) == 1;
                bool isReplay = Convert.ToInt32(r.GetValue(r.GetOrdinal("is_idempotent_replay"))) == 1;

                submitResult = new CustomerPaymentSubmitResultDto
                {
                    SellerUserId = sellerUserId,
                    SellerName = sellerName,
                    Response = new SubmitOrderPaymentReferenceResponseDto
                    {
                        OrderId = orderCode,
                        PaymentMethod = resolvedMethod,
                        PaymentStatus = paymentStatus,
                        TransactionReference = trRef,
                        TransactionDate = trDate,
                        AmountPaid = verifiedPaid,
                        RemainingBalance = remainingBalance,
                        SellerType = sellerType,
                        SellerId = sellerId,
                        AttemptId = attemptId,
                        AttemptNumber = attemptNumber,
                        PaymentMode = paymentMode,
                        SubmittedAmount = submittedAmount,
                        OrderTotal = orderTotal,
                        VerifiedPaidAmount = verifiedPaid,
                        PendingVerificationAmount = pendingAmount,
                        AvailableToPay = availableToPay,
                        CanMakePayment = canMakePayment,
                        IsIdempotentReplay = isReplay
                    }
                };
            }
            catch (MySqlConnector.MySqlException ex) when (ex.Number == 1644)
            {
                var (status, msg) = ParseSpError(ex.Message);
                return (status, msg, null);
            }
            catch (MySqlConnector.MySqlException ex) when (ex.Number == 1062)
            {
                return (409, "A conflicting payment submission was detected. Please refresh and try again.", null);
            }

            if (submitResult != null && submitResult.Response.IsIdempotentReplay != true)
            {
                await TryNotifySellerPaymentSubmittedAsync(submitResult, cancellationToken);
            }

            return (200, null, submitResult);
        }

        private async Task TryNotifySellerPaymentSubmittedAsync(
            CustomerPaymentSubmitResultDto submitResult,
            CancellationToken cancellationToken)
        {
            var r = submitResult.Response;
            var now = DateTime.UtcNow;
            string orderCode = r.OrderId;
            string utr = r.TransactionReference;
            decimal amt = r.SubmittedAmount ?? 0m;
            string sellerType = r.SellerType ?? "Vendor";
            long sellerId = r.SellerId ?? 0L;

            try
            {
                if (string.Equals(sellerType, "Vendor", StringComparison.OrdinalIgnoreCase) && sellerId > 0)
                {
                    await _context.Database.ExecuteSqlInterpolatedAsync($@"
                        INSERT INTO `vp_notifications` (`vendor_id`, `title`, `description`, `category`, `priority`, `reference_code`, `module_link`, `is_read`, `created_at`)
                        VALUES ({sellerId}, {$"Payment Reference Submitted - {orderCode}"},
                                {$"Customer submitted UTR {utr} for Rs. {amt:0.00} on order {orderCode} (Attempt #{r.AttemptNumber}). Pending your verification."},
                                'Payments', 'High', {orderCode}, '/vendor/orders', 0, {now});", cancellationToken);
                }
                else if (string.Equals(sellerType, "Middleman", StringComparison.OrdinalIgnoreCase) && sellerId > 0)
                {
                    await _context.Database.ExecuteSqlInterpolatedAsync($@"
                        INSERT INTO `MiddlemanNotifications` (`UserId`, `Title`, `Description`, `Category`, `Priority`, `ActorName`, `ReferenceNumber`, `ModuleUrl`, `IsRead`, `CreatedAt`)
                        VALUES ({sellerId}, {$"Payment Reference Submitted - {orderCode}"},
                                {$"Customer submitted UTR {utr} for Rs. {amt:0.00} on order {orderCode} (Attempt #{r.AttemptNumber}). Pending your verification."},
                                'Payments', 'High', 'Customer', {orderCode}, '/middleman/sales-history', 0, {now});", cancellationToken);
                }
                else if (string.Equals(sellerType, "Farmer", StringComparison.OrdinalIgnoreCase) && sellerId > 0)
                {
                    string notifCode = $"FN-PAY-{now:yyyyMMddHHmmss}-{Guid.NewGuid().ToString("N")[..6].ToUpperInvariant()}";
                    await _context.Database.ExecuteSqlInterpolatedAsync($@"
                        INSERT INTO `farmer_notifications` (`notification_code`, `farmer_id`, `title`, `detail`, `category`, `type`, `target_page`, `target_id`, `is_read`, `is_active`, `created_at`, `updated_at`)
                        VALUES ({notifCode}, {sellerId}, {$"Payment Reference Submitted - {orderCode}"},
                                {$"Customer submitted UTR {utr} for Rs. {amt:0.00} on order {orderCode} (Attempt #{r.AttemptNumber}). Pending your verification."},
                                'payments', 'Payment', 'orders', {orderCode}, 0, 1, {now}, {now});", cancellationToken);
                }
            }
            catch
            {
                // Non-blocking notification
            }
        }

        private static (int StatusCode, string Message) ParseSpError(string? rawMessage)
        {
            string raw = rawMessage ?? "Payment operation failed.";
            if (raw.StartsWith("404|", StringComparison.Ordinal)) return (404, raw[4..]);
            if (raw.StartsWith("409|", StringComparison.Ordinal)) return (409, raw[4..]);
            if (raw.StartsWith("400|", StringComparison.Ordinal)) return (400, raw[4..]);
            return (400, raw);
        }

        private static string? ReadString(System.Data.Common.DbDataReader r, string col)
        {
            int ord = r.GetOrdinal(col);
            return r.IsDBNull(ord) ? null : r.GetString(ord);
        }

        private static DateTime? ReadNullableDateTime(System.Data.Common.DbDataReader r, string col)
        {
            int ord = r.GetOrdinal(col);
            return r.IsDBNull(ord) ? null : r.GetDateTime(ord);
        }

        private static long? ReadNullableInt64(System.Data.Common.DbDataReader r, string col)
        {
            int ord = r.GetOrdinal(col);
            return r.IsDBNull(ord) ? null : r.GetInt64(ord);
        }
    }
}

