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
                    AmountPaid = s.AmountReceived,
                    RemainingBalance = Math.Max(0m, s.TotalAmount - s.AmountReceived),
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
                AmountPaid = sale.AmountReceived,
                RemainingBalance = Math.Max(0m, sale.TotalAmount - sale.AmountReceived),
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

        public async Task<CustomerOrderPaymentDetailsDto?> GetOrderPaymentDetailsAsync(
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
                .Where(s =>
                    s.CustomerUserId == customerUserId &&
                    s.OrderStatus.ToLower() != "draft" &&
                    ((isNumeric && s.Id == numericId) || s.OrderCode.ToLower() == cleanId))
                .Select(s => new { s.OrderCode, s.VendorId, s.MiddlemanId, s.TotalAmount })
                .FirstOrDefaultAsync(cancellationToken);

            if (sale == null)
            {
                return null;
            }

            if (sale.VendorId == 0 && sale.MiddlemanId.HasValue && sale.MiddlemanId.Value > 0)
            {
                long mmUid = sale.MiddlemanId.Value;
                var mmProfile = await _context.MiddlemanProfiles.AsNoTracking()
                    .Where(mp => mp.UserId == mmUid)
                    .FirstOrDefaultAsync(cancellationToken);
                string mmSellerName = mmProfile != null && !string.IsNullOrWhiteSpace(mmProfile.RegisteredBusinessName)
                    ? mmProfile.RegisteredBusinessName
                    : (mmProfile != null && !string.IsNullOrWhiteSpace(mmProfile.OwnerName) ? mmProfile.OwnerName : $"Middleman #{mmUid}");
                string accNo = (mmProfile?.AccountNumber ?? string.Empty).Trim();
                bool hasBank = mmProfile != null && !string.IsNullOrWhiteSpace(accNo) && !string.IsNullOrWhiteSpace(mmProfile.IfscCode);

                return new CustomerOrderPaymentDetailsDto
                {
                    OrderId = sale.OrderCode,
                    VendorId = mmUid,
                    SellerName = mmSellerName,
                    AmountPayable = sale.TotalAmount,
                    BankDetails = !hasBank
                        ? null
                        : new CustomerCartVendorBankDetailsDto
                        {
                            AccountHolderName = !string.IsNullOrWhiteSpace(mmProfile!.AccountHolderName) ? mmProfile.AccountHolderName : mmSellerName,
                            BankName = mmProfile.BankName ?? string.Empty,
                            BranchName = mmProfile.BranchName ?? string.Empty,
                            FullAccountNumber = accNo,
                            IfscCode = mmProfile.IfscCode ?? string.Empty
                        }
                };
            }

            var vendorProfile = await _context.VendorProfiles.AsNoTracking()
                .Where(vp => vp.VendorId == sale.VendorId)
                .OrderBy(vp => vp.Id)
                .Select(vp => new { vp.Id, vp.BusinessName })
                .FirstOrDefaultAsync(cancellationToken);

            string sellerName = vendorProfile != null && !string.IsNullOrWhiteSpace(vendorProfile.BusinessName)
                ? vendorProfile.BusinessName
                : await _context.Vendors.AsNoTracking()
                    .Where(v => v.Id == sale.VendorId)
                    .Select(v => v.VendorCode)
                    .FirstOrDefaultAsync(cancellationToken) ?? $"Vendor #{sale.VendorId}";

            var primaryBank = vendorProfile == null
                ? null
                : await _context.VendorBankAccounts.AsNoTracking()
                    .Where(b => b.VendorProfileId == vendorProfile.Id && b.IsPrimary)
                    .OrderBy(b => b.Id)
                    .FirstOrDefaultAsync(cancellationToken);

            return new CustomerOrderPaymentDetailsDto
            {
                OrderId = sale.OrderCode,
                VendorId = sale.VendorId,
                SellerName = sellerName,
                AmountPayable = sale.TotalAmount,
                BankDetails = primaryBank == null
                    ? null
                    : new CustomerCartVendorBankDetailsDto
                    {
                        AccountHolderName = primaryBank.AccountHolderName,
                        BankName = primaryBank.BankName,
                        BranchName = primaryBank.BranchName,
                        FullAccountNumber = (primaryBank.AccountNumber ?? string.Empty).Trim(),
                        IfscCode = primaryBank.IfscCode
                    }
            };
        }

        private static string? ResolvePaymentMethodFromTerms(string? paymentTerms)
        {
            if (string.IsNullOrWhiteSpace(paymentTerms)) return null;
            string t = paymentTerms.Trim();
            if (t.Equals("COD", StringComparison.OrdinalIgnoreCase) ||
                t.Contains("Cash on Delivery", StringComparison.OrdinalIgnoreCase))
            {
                return "COD";
            }
            if (t.Equals("BankTransfer", StringComparison.OrdinalIgnoreCase) ||
                t.Contains("Bank Transfer", StringComparison.OrdinalIgnoreCase))
            {
                return "BankTransfer";
            }
            if (t.Equals("UPI", StringComparison.OrdinalIgnoreCase))
            {
                return "UPI";
            }
            return null;
        }

        public async Task<(bool Found, bool Eligible, string? ErrorMessage, SubmitOrderPaymentReferenceResponseDto? Data)> SubmitPaymentReferenceAsync(
            long customerUserId,
            string orderIdentifier,
            string? paymentMethod,
            string transactionReference,
            DateTime transactionDate,
            decimal? amount,
            CancellationToken cancellationToken = default)
        {
            string cleanId = orderIdentifier.Trim().ToLowerInvariant();
            bool hasNumericId = long.TryParse(cleanId, out long numericId);

            var sale = await _context.VpSales
                .FirstOrDefaultAsync(
                    s => s.CustomerUserId == customerUserId &&
                         s.OrderStatus.ToLower() != "draft" &&
                         ((hasNumericId && s.Id == numericId) || s.OrderCode.ToLower() == cleanId),
                    cancellationToken);

            if (sale == null)
            {
                return (false, false, "Order not found.", null);
            }

            if (string.Equals(sale.PaymentStatus, "Paid", StringComparison.OrdinalIgnoreCase))
            {
                return (true, false, "Order payment is already marked as Paid.", null);
            }

            string resolvedMethod = ResolvePaymentMethodFromTerms(sale.PaymentTerms) ?? (string.IsNullOrWhiteSpace(paymentMethod) ? "BankTransfer" : paymentMethod.Trim());
            if (string.Equals(resolvedMethod, "COD", StringComparison.OrdinalIgnoreCase))
            {
                return (true, false, "Cash on Delivery orders do not accept bank transfer reference submission.", null);
            }

            // Validate amount against remaining balance without prematurely crediting AmountReceived
            // before Vendor verification (sp_vp_order_payment_attempt_verify credits verified amounts).
            decimal outstandingBefore = Math.Max(0m, sale.TotalAmount - sale.AmountReceived);
            decimal submittedAmount = amount.HasValue ? Math.Round(amount.Value, 2) : outstandingBefore;
            if (submittedAmount <= 0m)
            {
                return (true, false, "Payment amount must be greater than zero.", null);
            }
            if (submittedAmount > outstandingBefore + 0.01m)
            {
                return (true, false, $"Payment amount cannot exceed the outstanding balance of {outstandingBefore:0.##}.", null);
            }

            bool isPartial = submittedAmount < sale.TotalAmount;
            sale.PaymentStatus = "Pending Verification";
            sale.UpdatedAt = DateTime.UtcNow;

            var now = DateTime.UtcNow;
            bool isMiddlemanOrder = sale.VendorId == 0 && sale.MiddlemanId.HasValue && sale.MiddlemanId.Value > 0;
            string paymentSellerType = isMiddlemanOrder ? "Middleman" : "Vendor";
            long paymentSellerId = isMiddlemanOrder ? sale.MiddlemanId!.Value : sale.VendorId;

            var payment = await _context.CustomerPayments
                .FirstOrDefaultAsync(
                    p => p.SellerType == paymentSellerType && p.OrderCode == sale.OrderCode,
                    cancellationToken);

            if (payment == null)
            {
                payment = new Domain.Entities.CustomerPayment
                {
                    SellerType = paymentSellerType,
                    SellerId = paymentSellerId,
                    OrderCode = sale.OrderCode,
                    SaleId = sale.Id,
                    CustomerUserId = customerUserId,
                    PaymentMethod = resolvedMethod,
                    PaymentMode = isPartial ? "Partial" : "Full",
                    PaymentStatus = "Pending Verification",
                    Amount = sale.TotalAmount,
                    LegacyConfirmedBaseline = sale.AmountReceived,
                    LatestTransactionReference = transactionReference,
                    LatestTransactionDate = transactionDate,
                    CreatedAt = now,
                    UpdatedAt = now
                };
                _context.CustomerPayments.Add(payment);
                await _context.SaveChangesAsync(cancellationToken);
            }
            else
            {
                payment.PaymentMethod = resolvedMethod;
                if (isPartial) payment.PaymentMode = "Partial";
                payment.PaymentStatus = "Pending Verification";
                payment.LatestTransactionReference = transactionReference;
                payment.LatestTransactionDate = transactionDate;
                payment.RejectionReason = null;
                payment.UpdatedAt = now;
            }

            int lastAttempt = await _context.CustomerPaymentAttempts
                .Where(a => a.CustomerPaymentId == payment.Id)
                .MaxAsync(a => (int?)a.AttemptNumber, cancellationToken) ?? 0;

            _context.CustomerPaymentAttempts.Add(new Domain.Entities.CustomerPaymentAttempt
            {
                CustomerPaymentId = payment.Id,
                SellerType = paymentSellerType,
                SellerId = paymentSellerId,
                AttemptNumber = lastAttempt + 1,
                PaymentMethod = resolvedMethod,
                Amount = submittedAmount,
                TransactionReference = transactionReference,
                TransactionDate = transactionDate,
                AttemptStatus = "Pending Verification",
                AttemptSource = "OrderDetail",
                SubmittedAt = now
            });

            await _context.SaveChangesAsync(cancellationToken);

            if (string.Equals(paymentSellerType, "Vendor", StringComparison.OrdinalIgnoreCase) && paymentSellerId > 0)
            {
                try
                {
                    await _context.Database.ExecuteSqlInterpolatedAsync($@"
                        INSERT INTO `vp_notifications` (`vendor_id`, `title`, `description`, `category`, `priority`, `reference_code`, `module_link`, `is_read`, `created_at`)
                        VALUES ({paymentSellerId}, {$"Payment Reference Submitted - {sale.OrderCode}"},
                                {$"Customer submitted UTR {transactionReference} for Rs. {submittedAmount:0.00} on order {sale.OrderCode}. Pending your verification."},
                                'Payments', 'High', {sale.OrderCode}, '/vendor/orders', 0, {now});", cancellationToken);
                }
                catch
                {
                    // Non-blocking notification
                }
            }

            return (true, true, null, new SubmitOrderPaymentReferenceResponseDto
            {
                OrderId = sale.OrderCode,
                PaymentMethod = resolvedMethod,
                PaymentStatus = sale.PaymentStatus,
                TransactionReference = transactionReference,
                TransactionDate = transactionDate,
                AmountPaid = sale.AmountReceived,
                RemainingBalance = Math.Max(0m, sale.TotalAmount - sale.AmountReceived)
            });
        }
    }
}

