using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
using AgriPurchaseBilling.Application.DTOs;
using AgriPurchaseBilling.Application.Interfaces;
using AgriPurchaseBilling.Domain.Entities;
using AgriPurchaseBilling.Infrastructure.Data;
using Microsoft.EntityFrameworkCore;

namespace AgriPurchaseBilling.Infrastructure.Services
{
    public class FarmerOrderService : IFarmerOrderService
    {
        private static readonly TimeSpan IndiaOffset = TimeSpan.FromHours(5.5);

        private static readonly HashSet<string> AllowedStatuses = new(StringComparer.OrdinalIgnoreCase)
        {
            "New",
            "Pending OTP Confirmation",
            "Accepted",
            "Confirmed",
            "Processing",
            "Packed",
            "Shipped",
            "Delivered",
            "Completed",
            "Cancelled",
            "Rejected"
        };

        private readonly AppDbContext _context;
        private readonly IFarmerNotificationService? _notificationService;

        public FarmerOrderService(
            AppDbContext context,
            IFarmerNotificationService? notificationService = null)
        {
            _context = context;
            _notificationService = notificationService;
        }

        public async Task<ApiResponse<FarmerOrderSummaryDto>> GetSummaryAsync(long userId, string? orderType = "All", CancellationToken ct = default)
        {
            var farmer = await ResolveFarmerAsync(userId, ct);
            if (farmer == null)
            {
                return ApiResponse<FarmerOrderSummaryDto>.Fail("Farmer profile not found for this user.");
            }

            var orders = await LoadFarmerOrdersAsync(farmer.Id, orderType, ct);
            return ApiResponse<FarmerOrderSummaryDto>.Ok(BuildSummary(orders), "Farmer orders summary retrieved successfully.");
        }

        public async Task<ApiResponse<FarmerOrderFiltersDto>> GetFiltersAsync(long userId, CancellationToken ct = default)
        {
            var farmer = await ResolveFarmerAsync(userId, ct);
            if (farmer == null)
            {
                return ApiResponse<FarmerOrderFiltersDto>.Fail("Farmer profile not found for this user.");
            }

            var allOrders = await LoadFarmerOrdersAsync(farmer.Id, "All", ct);
            var summary = BuildSummary(allOrders);

            var dto = new FarmerOrderFiltersDto
            {
                OrderCategories = new List<FarmerOrderFilterOptionDto>
                {
                    new() { Label = "All Orders", Value = "All", Count = allOrders.Count },
                    new() { Label = "Customer Orders", Value = "Customer", Count = allOrders.Count(o => o.OrderCategory.Equals("Customer", StringComparison.OrdinalIgnoreCase)) },
                    new() { Label = "Middleman Orders", Value = "Middleman", Count = allOrders.Count(o => o.OrderCategory.Equals("Middleman", StringComparison.OrdinalIgnoreCase)) },
                    new() { Label = "Vendor Orders", Value = "Vendor", Count = allOrders.Count(o => o.OrderCategory.Equals("Vendor", StringComparison.OrdinalIgnoreCase)) }
                },
                StatusTabs = new List<FarmerOrderFilterOptionDto>
                {
                    new() { Label = "All", Value = "All", Count = summary.Total },
                    new() { Label = "New", Value = "New", Count = summary.New },
                    new() { Label = "Accepted", Value = "Accepted", Count = summary.Accepted },
                    new() { Label = "Confirmed", Value = "Confirmed", Count = summary.Confirmed },
                    new() { Label = "Processing", Value = "Processing", Count = summary.Processing },
                    new() { Label = "Packed", Value = "Packed", Count = summary.Packed },
                    new() { Label = "Shipped", Value = "Shipped", Count = summary.Shipped },
                    new() { Label = "Delivered", Value = "Delivered", Count = summary.Delivered },
                    new() { Label = "Completed", Value = "Completed", Count = summary.Completed },
                    new() { Label = "Rejected", Value = "Rejected", Count = allOrders.Count(o => o.OrderStatus.Equals("Rejected", StringComparison.OrdinalIgnoreCase)) },
                    new() { Label = "Cancelled", Value = "Cancelled", Count = summary.Cancelled }
                },
                DateRanges = new List<FarmerOrderFilterOptionDto>
                {
                    new() { Label = "Today", Value = "Today" },
                    new() { Label = "Yesterday", Value = "Yesterday" },
                    new() { Label = "Last 7 Days", Value = "Last 7 Days" },
                    new() { Label = "This Month", Value = "This Month" },
                    new() { Label = "Last Month", Value = "Last Month" }
                },
                Customers = allOrders
                    .GroupBy(o => new { o.BuyerUserId, o.BuyerName, o.BuyerMobile, o.OrderCategory })
                    .Select(g => new FarmerOrderFilterOptionDto
                    {
                        Label = $"{g.Key.BuyerName} ({g.Key.OrderCategory})",
                        Value = g.Key.BuyerUserId?.ToString(CultureInfo.InvariantCulture) ?? g.Key.BuyerMobile,
                        Count = g.Count()
                    })
                    .OrderBy(c => c.Label)
                    .ToList(),
                OtpStatuses = new List<FarmerOrderFilterOptionDto>
                {
                    new() { Label = "Pending", Value = "Pending" },
                    new() { Label = "Verified", Value = "Verified" },
                    new() { Label = "Not Required", Value = "Not Required" },
                    new() { Label = "Cancelled", Value = "Cancelled" }
                },
                PaymentStatuses = new List<FarmerOrderFilterOptionDto>
                {
                    new() { Label = "Pending", Value = "Pending" },
                    new() { Label = "Partial", Value = "Partial" },
                    new() { Label = "Paid", Value = "Paid" },
                    new() { Label = "Unpaid", Value = "Unpaid" }
                }
            };

            return ApiResponse<FarmerOrderFiltersDto>.Ok(dto, "Farmer order filters retrieved successfully.");
        }

        public async Task<ApiResponse<FarmerOrderPagedResultDto>> GetOrdersAsync(long userId, FarmerOrderQueryDto query, CancellationToken ct = default)
        {
            var farmer = await ResolveFarmerAsync(userId, ct);
            if (farmer == null)
            {
                return ApiResponse<FarmerOrderPagedResultDto>.Fail("Farmer profile not found for this user.");
            }

            var filtered = await LoadAndFilterAsync(farmer.Id, query, ct);
            int page = Math.Max(1, query.Page);
            int pageSize = Math.Clamp(query.PageSize, 1, 200);

            var paged = new FarmerOrderPagedResultDto
            {
                Total = filtered.Count,
                Page = page,
                PageSize = pageSize,
                Items = filtered.Skip((page - 1) * pageSize).Take(pageSize).ToList()
            };

            await PopulateUtrNumbersAsync(farmer.Id, paged.Items, ct);

            return ApiResponse<FarmerOrderPagedResultDto>.Ok(paged, "Farmer orders retrieved successfully.");
        }

        public async Task<ApiResponse<FarmerOrderDto>> GetOrderByIdAsync(long userId, string idOrCode, CancellationToken ct = default)
        {
            var farmer = await ResolveFarmerAsync(userId, ct);
            if (farmer == null)
            {
                return ApiResponse<FarmerOrderDto>.Fail("Farmer profile not found for this user.");
            }

            var orders = await LoadFarmerOrdersAsync(farmer.Id, "All", ct);
            var match = FindOrder(orders, idOrCode);
            if (match == null)
            {
                return ApiResponse<FarmerOrderDto>.Fail("Order not found.");
            }

            await PopulateUtrNumbersAsync(farmer.Id, new List<FarmerOrderDto> { match }, ct);

            return ApiResponse<FarmerOrderDto>.Ok(match, "Order details retrieved successfully.");
        }

        public async Task<ApiResponse<FarmerOrderDto>> UpdateOrderStatusAsync(long userId, string idOrCode, string status, CancellationToken ct = default)
        {
            if (string.IsNullOrWhiteSpace(status) || !AllowedStatuses.Contains(status.Trim()))
            {
                return ApiResponse<FarmerOrderDto>.Fail("Invalid order status.");
            }

            var farmer = await ResolveFarmerAsync(userId, ct);
            if (farmer == null)
            {
                return ApiResponse<FarmerOrderDto>.Fail("Farmer profile not found for this user.");
            }

            string normalizedStatus = NormalizeStatus(status);
            var (sale, sellProduct) = await FindOwnedEntitiesAsync(farmer.Id, idOrCode, ct);
            if (sale == null && sellProduct == null)
            {
                return ApiResponse<FarmerOrderDto>.Fail("Order not found.");
            }

            string currentStatus = sale?.Status ?? sellProduct!.Status;
            if (IsTerminalStatus(currentStatus))
            {
                return ApiResponse<FarmerOrderDto>.Fail($"Cannot change status of an order that is already '{currentStatus}'.");
            }

            if (sale != null)
            {
                sale.Status = normalizedStatus;
                if (normalizedStatus is "Shipped" or "Delivered")
                {
                    sale.DeliveryStatus = normalizedStatus;
                }
                else if (normalizedStatus == "Completed")
                {
                    sale.DeliveryStatus = "Delivered";
                }
                sale.UpdatedAt = DateTime.UtcNow;
            }
            else if (sellProduct != null)
            {
                if (normalizedStatus is "Delivered" or "Completed" && !sellProduct.OtpStatus.Equals("Verified", StringComparison.OrdinalIgnoreCase))
                {
                    return ApiResponse<FarmerOrderDto>.Fail("OTP verification must be completed before marking a pending sell order as Delivered or Completed.");
                }
                sellProduct.Status = normalizedStatus;
                sellProduct.UpdatedAt = DateTime.UtcNow;
            }

            await _context.SaveChangesAsync(ct);
            await NotifyAsync(userId, "Order Status Updated", $"Order {idOrCode} status updated to {normalizedStatus}.", "orders", "info", "orders", idOrCode, ct);
            return await GetOrderByIdAsync(userId, idOrCode, ct);
        }

        public async Task<ApiResponse<FarmerOrderDto>> AcceptOrderAsync(long userId, string idOrCode, CancellationToken ct = default)
        {
            var farmer = await ResolveFarmerAsync(userId, ct);
            if (farmer == null)
            {
                return ApiResponse<FarmerOrderDto>.Fail("404|Farmer profile not found for this user.");
            }

            if (string.IsNullOrWhiteSpace(idOrCode))
            {
                return ApiResponse<FarmerOrderDto>.Fail("400|Order identifier is required.");
            }

            var (ok, errorMsg, resolvedCode) = await ExecuteOrderProcedureAsync(
                "sp_FarmerOrderAccept",
                new (string, object?)[]
                {
                    ("p_farmer_id", farmer.Id),
                    ("p_order_identifier", idOrCode.Trim())
                },
                ct);

            if (!ok)
            {
                return ApiResponse<FarmerOrderDto>.Fail(errorMsg!);
            }

            var orderCode = resolvedCode ?? idOrCode;
            await NotifyAsync(userId, "Order Accepted", $"You accepted Order {orderCode}.", "orders", "success", "orders", orderCode, ct);
            return await GetOrderByIdAsync(userId, orderCode, ct);
        }

        public Task<ApiResponse<FarmerOrderDto>> RejectOrderAsync(long userId, string idOrCode, string reason, CancellationToken ct = default)
        {
            return CancelOrRejectAsync(userId, idOrCode, reason, "Rejected", ct);
        }

        public Task<ApiResponse<FarmerOrderDto>> CancelOrderAsync(long userId, string idOrCode, string reason, CancellationToken ct = default)
        {
            return CancelOrRejectAsync(userId, idOrCode, reason, "Cancelled", ct);
        }

        private async Task NotifyAsync(
            long userId,
            string title,
            string detail,
            string category,
            string type,
            string? targetPage,
            string? targetId,
            CancellationToken ct)
        {
            if (_notificationService == null) return;
            try
            {
                await _notificationService.CreateNotificationAsync(
                    userId,
                    new CreateFarmerNotificationRequestDto
                    {
                        Title = title,
                        Detail = detail,
                        Category = category,
                        Type = type,
                        TargetPage = targetPage,
                        TargetId = targetId
                    },
                    ct);
            }
            catch
            {
                // Non-blocking notification
            }
        }

        public async Task<byte[]> ExportOrdersCsvAsync(long userId, FarmerOrderQueryDto query, CancellationToken ct = default)
        {
            var farmer = await ResolveFarmerAsync(userId, ct);
            if (farmer == null)
            {
                return Array.Empty<byte>();
            }

            var orders = await LoadAndFilterAsync(farmer.Id, query, ct);
            var sb = new StringBuilder();
            sb.AppendLine("OrderId,SalesId,OrderCategory,BuyerName,BuyerMobile,ProductName,Quantity,Unit,UnitPrice,TotalAmount,OtpStatus,PaymentStatus,OrderStatus,OrderDate");

            foreach (var o in orders)
            {
                sb.AppendLine(string.Join(",",
                    Csv(o.OrderId),
                    Csv(o.SalesId),
                    Csv(o.OrderCategory),
                    Csv(o.BuyerName),
                    Csv(o.BuyerMobile),
                    Csv(o.ProductName),
                    o.Quantity.ToString("0.##", CultureInfo.InvariantCulture),
                    Csv(o.Unit),
                    o.UnitPrice.ToString("0.00", CultureInfo.InvariantCulture),
                    o.TotalAmount.ToString("0.00", CultureInfo.InvariantCulture),
                    Csv(o.OtpStatus),
                    Csv(o.PaymentStatus),
                    Csv(o.OrderStatus),
                    Csv(o.OrderDate.ToString("yyyy-MM-dd HH:mm", CultureInfo.InvariantCulture))));
            }

            return Encoding.UTF8.GetBytes(sb.ToString());
        }

        public async Task<ApiResponse<FarmerOrderPrintDto>> GetPrintDataAsync(long userId, FarmerOrderQueryDto query, CancellationToken ct = default)
        {
            var farmer = await ResolveFarmerAsync(userId, ct);
            if (farmer == null)
            {
                return ApiResponse<FarmerOrderPrintDto>.Fail("Farmer profile not found for this user.");
            }

            var orders = await LoadAndFilterAsync(farmer.Id, query, ct);
            var dto = new FarmerOrderPrintDto
            {
                OrderType = string.IsNullOrWhiteSpace(query.OrderType) ? "All" : query.OrderType.Trim(),
                GeneratedAt = DateTime.UtcNow,
                Summary = BuildSummary(orders),
                Orders = orders
            };

            return ApiResponse<FarmerOrderPrintDto>.Ok(dto, "Printable farmer orders retrieved successfully.");
        }

        private async Task<ApiResponse<FarmerOrderDto>> CancelOrRejectAsync(long userId, string idOrCode, string reason, string targetStatus, CancellationToken ct)
        {
            if (string.IsNullOrWhiteSpace(reason))
            {
                return ApiResponse<FarmerOrderDto>.Fail($"400|{targetStatus} reason is required.");
            }

            var farmer = await ResolveFarmerAsync(userId, ct);
            if (farmer == null)
            {
                return ApiResponse<FarmerOrderDto>.Fail("404|Farmer profile not found for this user.");
            }

            if (string.IsNullOrWhiteSpace(idOrCode))
            {
                return ApiResponse<FarmerOrderDto>.Fail("400|Order identifier is required.");
            }

            var (ok, errorMsg, resolvedCode) = await ExecuteOrderProcedureAsync(
                "sp_FarmerOrderReject",
                new (string, object?)[]
                {
                    ("p_farmer_id", farmer.Id),
                    ("p_order_identifier", idOrCode.Trim()),
                    ("p_reason", reason.Trim()),
                    ("p_target_status", targetStatus)
                },
                ct);

            if (!ok)
            {
                return ApiResponse<FarmerOrderDto>.Fail(errorMsg!);
            }

            var orderCode = resolvedCode ?? idOrCode;
            var actionTitle = string.Equals(targetStatus, "Cancelled", StringComparison.OrdinalIgnoreCase) ? "Order Cancelled" : "Order Rejected";
            var actionVerb = string.Equals(targetStatus, "Cancelled", StringComparison.OrdinalIgnoreCase) ? "cancelled" : "rejected";
            await NotifyAsync(userId, actionTitle, $"You {actionVerb} Order {orderCode}.", "orders", "warning", "orders", orderCode, ct);
            return await GetOrderByIdAsync(userId, orderCode, ct);
        }

        private async Task<(bool Ok, string? ErrorMessage, string? ResolvedCode)> ExecuteOrderProcedureAsync(
            string procedureName,
            (string Name, object? Value)[] parameters,
            CancellationToken ct)
        {
            var conn = _context.Database.GetDbConnection();
            bool openedHere = conn.State != System.Data.ConnectionState.Open;
            if (openedHere) await conn.OpenAsync(ct);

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

                string? resolvedCode = null;
                await using var reader = await cmd.ExecuteReaderAsync(ct);
                if (await reader.ReadAsync(ct))
                {
                    int colIdx = Enumerable.Range(0, reader.FieldCount)
                        .FirstOrDefault(i => string.Equals(reader.GetName(i), "SaleCode", StringComparison.OrdinalIgnoreCase), -1);
                    if (colIdx >= 0 && !reader.IsDBNull(colIdx))
                    {
                        resolvedCode = reader.GetString(colIdx);
                    }
                }
                return (true, null, resolvedCode);
            }
            catch (MySqlConnector.MySqlException ex) when (ex.SqlState == "45000")
            {
                return (false, ex.Message, null);
            }
            finally
            {
                if (openedHere && conn.State == System.Data.ConnectionState.Open)
                    await conn.CloseAsync();
            }
        }

        private async Task<Farmer?> ResolveFarmerAsync(long userId, CancellationToken ct)
        {
            if (userId <= 0) return null;
            return await _context.Farmers
                .AsNoTracking()
                .FirstOrDefaultAsync(f => f.UserId == userId, ct);
        }

        private async Task<List<FarmerOrderDto>> LoadAndFilterAsync(long farmerId, FarmerOrderQueryDto query, CancellationToken ct)
        {
            var orders = await LoadFarmerOrdersAsync(farmerId, query.OrderType, ct);

            if (!string.IsNullOrWhiteSpace(query.Status) && !query.Status.Equals("All", StringComparison.OrdinalIgnoreCase))
            {
                string st = query.Status.Trim();
                orders = orders.Where(o => o.OrderStatus.Equals(st, StringComparison.OrdinalIgnoreCase)).ToList();
            }

            if (!string.IsNullOrWhiteSpace(query.OtpStatus) && !query.OtpStatus.Equals("All", StringComparison.OrdinalIgnoreCase))
            {
                string otp = query.OtpStatus.Trim();
                orders = orders.Where(o => o.OtpStatus.Equals(otp, StringComparison.OrdinalIgnoreCase)).ToList();
            }

            if (!string.IsNullOrWhiteSpace(query.PaymentStatus) && !query.PaymentStatus.Equals("All", StringComparison.OrdinalIgnoreCase))
            {
                string pay = query.PaymentStatus.Trim();
                bool isPartialFilter = pay.Equals("Partial", StringComparison.OrdinalIgnoreCase) || pay.Equals("Partially Paid", StringComparison.OrdinalIgnoreCase);
                orders = orders.Where(o => isPartialFilter
                    ? (o.PaymentStatus.Equals("Partial", StringComparison.OrdinalIgnoreCase) || o.PaymentStatus.Equals("Partially Paid", StringComparison.OrdinalIgnoreCase))
                    : o.PaymentStatus.Equals(pay, StringComparison.OrdinalIgnoreCase)).ToList();
            }

            if (query.CustomerUserId.HasValue && query.CustomerUserId.Value > 0)
            {
                long custUid = query.CustomerUserId.Value;
                orders = orders.Where(o => o.BuyerUserId == custUid).ToList();
            }

            var (fromDate, toDate) = ResolveDateRange(query.DatePreset, query.From, query.To);
            if (fromDate.HasValue)
            {
                orders = orders.Where(o => o.OrderDate >= fromDate.Value).ToList();
            }
            if (toDate.HasValue)
            {
                orders = orders.Where(o => o.OrderDate <= toDate.Value).ToList();
            }

            if (!string.IsNullOrWhiteSpace(query.Search))
            {
                string s = query.Search.Trim();
                orders = orders.Where(o =>
                    o.OrderId.Contains(s, StringComparison.OrdinalIgnoreCase) ||
                    o.SalesId.Contains(s, StringComparison.OrdinalIgnoreCase) ||
                    o.BuyerName.Contains(s, StringComparison.OrdinalIgnoreCase) ||
                    o.ProductName.Contains(s, StringComparison.OrdinalIgnoreCase) ||
                    (!string.IsNullOrWhiteSpace(o.BuyerCode) && o.BuyerCode.Contains(s, StringComparison.OrdinalIgnoreCase)))
                    .ToList();
            }

            return orders;
        }

        private async Task PopulateUtrNumbersAsync(long farmerId, List<FarmerOrderDto> items, CancellationToken ct)
        {
            if (items.Count == 0) return;

            var codes = items
                .SelectMany(i => new[] { i.SalesId, i.OrderId })
                .Where(c => !string.IsNullOrWhiteSpace(c))
                .Distinct(StringComparer.OrdinalIgnoreCase)
                .ToList();
            if (codes.Count == 0) return;

            var payments = await _context.CustomerPayments.AsNoTracking()
                .Where(p => p.SellerType == "Farmer" && p.SellerId == farmerId && p.OrderCode != null && codes.Contains(p.OrderCode))
                .Select(p => new { p.Id, p.OrderCode, p.PaymentMode, p.PaymentStatus, p.LegacyConfirmedBaseline, p.BaselineCutoffAttemptId })
                .ToListAsync(ct);

            var paymentIds = payments.Select(p => p.Id).ToList();
            var attempts = paymentIds.Count > 0
                ? await _context.CustomerPaymentAttempts.AsNoTracking()
                    .Where(a => paymentIds.Contains(a.CustomerPaymentId))
                    .OrderByDescending(a => a.SubmittedAt)
                    .ToListAsync(ct)
                : new List<AgriPurchaseBilling.Domain.Entities.CustomerPaymentAttempt>();

            var middlemanCodes = items
                .Where(i => i.OrderCategory.Equals("Middleman", StringComparison.OrdinalIgnoreCase))
                .SelectMany(i => new[] { i.SalesId, i.OrderId })
                .Where(c => !string.IsNullOrWhiteSpace(c))
                .Distinct(StringComparer.OrdinalIgnoreCase)
                .ToList();

            var middlemanLedgerByCode = middlemanCodes.Count > 0
                ? (await _context.MiddlemanLedgers.AsNoTracking()
                    .Where(l => l.TransactionId != null &&
                                middlemanCodes.Contains(l.TransactionId) &&
                                l.PartyCategory == "Farmer" &&
                                l.Status != "Cancelled" &&
                                l.Status != "Rejected")
                    .ToListAsync(ct))
                    .GroupBy(l => l.TransactionId!, StringComparer.OrdinalIgnoreCase)
                    .ToDictionary(g => g.Key, g => g.First(), StringComparer.OrdinalIgnoreCase)
                : new Dictionary<string, MiddlemanLedger>(StringComparer.OrdinalIgnoreCase);

            var middlemanPmtByCode = middlemanCodes.Count > 0
                ? (await _context.MiddlemanPayments.AsNoTracking()
                    .Where(p => middlemanCodes.Contains(p.TransactionId) &&
                                p.PartyCategory == "Farmer" &&
                                p.Status == "Successful")
                    .OrderByDescending(p => p.PaymentDate)
                    .ToListAsync(ct))
                    .GroupBy(p => p.TransactionId, StringComparer.OrdinalIgnoreCase)
                    .ToDictionary(g => g.Key, g => g.First(), StringComparer.OrdinalIgnoreCase)
                : new Dictionary<string, MiddlemanPayment>(StringComparer.OrdinalIgnoreCase);

            var vendorCodes = items
                .Where(i => i.OrderCategory.Equals("Vendor", StringComparison.OrdinalIgnoreCase))
                .SelectMany(i => new[] { i.SalesId, i.OrderId })
                .Where(c => !string.IsNullOrWhiteSpace(c))
                .Distinct(StringComparer.OrdinalIgnoreCase)
                .ToList();

            var vendorPayByCode = new Dictionary<string, (decimal Paid, decimal Due, string Status, string? Mode, string? Ref)>(StringComparer.OrdinalIgnoreCase);
            if (vendorCodes.Count > 0)
            {
                try
                {
                    var conn = _context.Database.GetDbConnection();
                    bool opened = conn.State != System.Data.ConnectionState.Open;
                    if (opened) await conn.OpenAsync(ct);
                    try
                    {
                        await using var cmd = conn.CreateCommand();
                        var pNames = new List<string>();
                        for (int i = 0; i < vendorCodes.Count; i++)
                        {
                            var pn = $"@vc{i}";
                            pNames.Add(pn);
                            var prm = cmd.CreateParameter();
                            prm.ParameterName = pn;
                            prm.Value = vendorCodes[i];
                            cmd.Parameters.Add(prm);
                        }
                        var inClause = string.Join(",", pNames);
                        cmd.CommandText = $@"
                            SELECT p.PurchaseCode, p.TotalAmount, p.DueAmount, p.PaymentStatus,
                                   (SELECT l.payment_mode FROM vp_ledger_entries l
                                     WHERE l.transaction_code = p.PurchaseCode AND l.party_category = 'Farmer'
                                       AND l.ledger_category = 'Payment' AND l.status <> 'Cancelled'
                                     ORDER BY l.id DESC LIMIT 1) AS pay_mode,
                                   (SELECT l.reference_no FROM vp_ledger_entries l
                                     WHERE l.transaction_code = p.PurchaseCode AND l.party_category = 'Farmer'
                                       AND l.ledger_category = 'Payment' AND l.status <> 'Cancelled'
                                     ORDER BY l.id DESC LIMIT 1) AS pay_ref
                            FROM vendor_farmer_purchases p
                            WHERE p.PurchaseCode IN ({inClause});";
                        await using var r = await cmd.ExecuteReaderAsync(ct);
                        while (await r.ReadAsync(ct))
                        {
                            var pCode = r.GetString(0);
                            var tot = r.GetDecimal(1);
                            var due = r.GetDecimal(2);
                            var st = r.GetString(3);
                            var mode = r.IsDBNull(4) ? null : r.GetString(4);
                            var refNo = r.IsDBNull(5) ? null : r.GetString(5);
                            vendorPayByCode[pCode] = (Math.Max(0m, tot - due), Math.Max(0m, due), st, mode, refNo);
                        }
                    }
                    finally
                    {
                        if (opened) await conn.CloseAsync();
                    }
                }
                catch { }
            }

            var paymentByOrderCode = payments
                .Where(p => !string.IsNullOrWhiteSpace(p.OrderCode))
                .GroupBy(p => p.OrderCode!, StringComparer.OrdinalIgnoreCase)
                .ToDictionary(g => g.Key, g => g.First(), StringComparer.OrdinalIgnoreCase);

            var attemptsByPaymentId = attempts
                .GroupBy(a => a.CustomerPaymentId)
                .ToDictionary(g => g.Key, g => g.ToList());

            foreach (var item in items)
            {
                var pay = (!string.IsNullOrWhiteSpace(item.SalesId) && paymentByOrderCode.TryGetValue(item.SalesId, out var p1))
                    ? p1
                    : ((!string.IsNullOrWhiteSpace(item.OrderId) && paymentByOrderCode.TryGetValue(item.OrderId, out var p2)) ? p2 : null);

                if (pay == null)
                {
                    if (item.OrderCategory.Equals("Middleman", StringComparison.OrdinalIgnoreCase))
                    {
                        var mmKey = (!string.IsNullOrWhiteSpace(item.SalesId) && middlemanLedgerByCode.ContainsKey(item.SalesId))
                            ? item.SalesId
                            : item.OrderId;
                        if (!string.IsNullOrWhiteSpace(mmKey) && middlemanLedgerByCode.TryGetValue(mmKey, out var mmLdg))
                        {
                            var paidAmt = Math.Min(item.TotalAmount, mmLdg.SettledAmount);
                            item.VerifiedPaidAmount = paidAmt;
                            item.AmountReceived = paidAmt;
                            item.RemainingBalance = IsCancelledOrRejected(item.OrderStatus) ? 0m : Math.Max(0m, item.TotalAmount - paidAmt);
                            item.PaymentStatus = paidAmt >= item.TotalAmount && item.TotalAmount > 0m
                                ? "Paid"
                                : paidAmt > 0m
                                    ? "Partially Paid"
                                    : "Pending";
                            if (middlemanPmtByCode.TryGetValue(mmKey, out var mmPmt))
                            {
                                item.PaymentMode = mmPmt.PaymentMode;
                                item.UtrNumber = mmPmt.ReferenceNo;
                            }
                            continue;
                        }
                    }
                    else if (item.OrderCategory.Equals("Vendor", StringComparison.OrdinalIgnoreCase))
                    {
                        var vpKey = (!string.IsNullOrWhiteSpace(item.SalesId) && vendorPayByCode.ContainsKey(item.SalesId))
                            ? item.SalesId
                            : item.OrderId;
                        if (!string.IsNullOrWhiteSpace(vpKey) && vendorPayByCode.TryGetValue(vpKey, out var vpPay))
                        {
                            var paidAmt = Math.Min(item.TotalAmount, vpPay.Paid);
                            item.VerifiedPaidAmount = paidAmt;
                            item.AmountReceived = paidAmt;
                            item.RemainingBalance = IsCancelledOrRejected(item.OrderStatus) ? 0m : Math.Max(0m, item.TotalAmount - paidAmt);
                            item.PaymentStatus = paidAmt >= item.TotalAmount && item.TotalAmount > 0m
                                ? "Paid"
                                : paidAmt > 0m
                                    ? "Partially Paid"
                                    : (vpPay.Status.Equals("Partial", StringComparison.OrdinalIgnoreCase) ? "Partially Paid" : "Pending");
                            item.PaymentMode = vpPay.Mode;
                            item.UtrNumber = vpPay.Ref;
                            continue;
                        }
                    }

                    item.VerifiedPaidAmount = item.AmountReceived;
                    item.RemainingBalance = IsCancelledOrRejected(item.OrderStatus) ? 0m : Math.Max(0m, item.TotalAmount - item.VerifiedPaidAmount);
                    continue;
                }

                var payAttempts = attemptsByPaymentId.TryGetValue(pay.Id, out var list) ? list : new List<AgriPurchaseBilling.Domain.Entities.CustomerPaymentAttempt>();
                var latestWithUtr = payAttempts.FirstOrDefault(a => !string.IsNullOrWhiteSpace(a.TransactionReference));

                decimal verifiedPaid = pay.LegacyConfirmedBaseline + payAttempts
                    .Where(a => a.AttemptStatus == "Verified" && (!pay.BaselineCutoffAttemptId.HasValue || a.Id > pay.BaselineCutoffAttemptId.Value))
                    .Sum(a => a.Amount);
                decimal pendingAmount = payAttempts
                    .Where(a => a.AttemptStatus == "Pending Verification")
                    .Sum(a => a.Amount);

                item.UtrNumber = latestWithUtr?.TransactionReference;
                item.PaymentMethod = payAttempts.FirstOrDefault()?.PaymentMethod;
                item.PaymentMode = pay.PaymentMode ?? "Full";
                item.PaymentStatus = !string.IsNullOrWhiteSpace(pay.PaymentStatus)
                    ? (pay.PaymentStatus.Equals("Partial", StringComparison.OrdinalIgnoreCase) ? "Partially Paid" : pay.PaymentStatus)
                    : item.PaymentStatus;
                item.VerifiedPaidAmount = verifiedPaid;
                item.PendingVerificationAmount = pendingAmount;
                item.RemainingBalance = Math.Max(0m, item.TotalAmount - verifiedPaid);
                item.AmountReceived = Math.Min(item.TotalAmount, verifiedPaid);
            }
        }

        private async Task<List<FarmerOrderDto>> LoadFarmerOrdersAsync(long farmerId, string? orderType, CancellationToken ct)
        {
            string categoryFilter = string.IsNullOrWhiteSpace(orderType) ? "All" : orderType.Trim();

            var salesQuery = _context.FarmerMySales
                .AsNoTracking()
                .Where(s => s.FarmerId == farmerId && s.IsActive);

            var sellQuery = _context.FarmerSellProducts
                .AsNoTracking()
                .Where(p => p.FarmerId == farmerId && p.IsActive);

            if (!categoryFilter.Equals("All", StringComparison.OrdinalIgnoreCase))
            {
                salesQuery = salesQuery.Where(s => s.BuyerCategory.ToLower() == categoryFilter.ToLower());
                sellQuery = sellQuery.Where(p => p.BuyerCategory.ToLower() == categoryFilter.ToLower());
            }

            var sales = await salesQuery.OrderByDescending(s => s.CreatedAt).ToListAsync(ct);
            var sellProducts = await sellQuery.OrderByDescending(p => p.CreatedAt).ToListAsync(ct);

            var linkedSellIds = sales
                .Where(s => s.SellProductId.HasValue)
                .Select(s => s.SellProductId!.Value)
                .ToHashSet();

            // Batch lookup customer order links if table exists (optional enrichment)
            var saleIds = sales.Select(s => s.Id).ToList();
            var sellIds = sellProducts.Select(p => p.Id).ToList();
            List<CustomerFarmerOrderLink> customerLinks;
            try
            {
                customerLinks = await _context.CustomerFarmerOrderLinks
                    .AsNoTracking()
                    .Where(l => (l.FarmerMySaleId.HasValue && saleIds.Contains(l.FarmerMySaleId.Value)) || sellIds.Contains(l.FarmerSellProductId))
                    .ToListAsync(ct);
            }
            catch
            {
                customerLinks = new List<CustomerFarmerOrderLink>();
            }

            var linkBySaleId = customerLinks.Where(l => l.FarmerMySaleId.HasValue).GroupBy(l => l.FarmerMySaleId!.Value).ToDictionary(g => g.Key, g => g.First());
            var linkBySellId = customerLinks.GroupBy(l => l.FarmerSellProductId).ToDictionary(g => g.Key, g => g.First());

            var sellById = sellProducts.ToDictionary(p => p.Id);
            var sellByCode = sellProducts
                .Where(p => !string.IsNullOrWhiteSpace(p.SaleCode))
                .GroupBy(p => p.SaleCode.Trim(), StringComparer.OrdinalIgnoreCase)
                .ToDictionary(g => g.Key, g => g.First(), StringComparer.OrdinalIgnoreCase);

            var result = new List<FarmerOrderDto>(sales.Count + sellProducts.Count);

            foreach (var s in sales)
            {
                linkBySaleId.TryGetValue(s.Id, out var link);
                FarmerSellProduct? pairedSell = null;
                if (s.SellProductId.HasValue)
                {
                    sellById.TryGetValue(s.SellProductId.Value, out pairedSell);
                }
                if (pairedSell == null && !string.IsNullOrWhiteSpace(s.SaleCode))
                {
                    sellByCode.TryGetValue(s.SaleCode.Trim(), out pairedSell);
                }
                result.Add(MapSaleToOrder(s, link, pairedSell?.OtpStatus));
            }

            foreach (var p in sellProducts)
            {
                if (linkedSellIds.Contains(p.Id)) continue;
                linkBySellId.TryGetValue(p.Id, out var link);
                result.Add(MapSellProductToOrder(p, link));
            }

            // Enrich Middleman orders with the latest synced MiddlemanProfiles business location & GPS coordinates
            static bool HasMeaningfulAddress(string? value) =>
                !string.IsNullOrWhiteSpace(value) && value.Any(char.IsLetterOrDigit);

            var middlemanOrders = result
                .Where(o => string.Equals(o.OrderCategory, "Middleman", StringComparison.OrdinalIgnoreCase))
                .ToList();

            if (middlemanOrders.Count > 0)
            {
                var middlemanProfiles = await _context.MiddlemanProfiles
                    .AsNoTracking()
                    .Select(mp => new
                    {
                        mp.UserId,
                        mp.Mobile,
                        mp.RegisteredBusinessName,
                        mp.OwnerName,
                        mp.PremisesAddress,
                        mp.VillageArea,
                        mp.Mandal,
                        mp.District,
                        mp.State,
                        mp.PinCode,
                        mp.Country,
                        mp.Latitude,
                        mp.Longitude
                    })
                    .ToListAsync(ct);

                foreach (var order in middlemanOrders)
                {
                    var mobile = order.BuyerMobile?.Trim();
                    var name = order.BuyerName?.Trim();
                    var bizName = order.BuyerBusinessName?.Trim();

                    var profile = middlemanProfiles.FirstOrDefault(mp =>
                        (order.BuyerUserId.HasValue && order.BuyerUserId.Value > 0 && mp.UserId == order.BuyerUserId.Value) ||
                        (!string.IsNullOrWhiteSpace(mobile) && string.Equals(mp.Mobile?.Trim(), mobile, StringComparison.OrdinalIgnoreCase)) ||
                        (!string.IsNullOrWhiteSpace(bizName) && string.Equals(mp.RegisteredBusinessName?.Trim(), bizName, StringComparison.OrdinalIgnoreCase)) ||
                        (!string.IsNullOrWhiteSpace(name) && (
                            string.Equals(mp.RegisteredBusinessName?.Trim(), name, StringComparison.OrdinalIgnoreCase) ||
                            string.Equals(mp.OwnerName?.Trim(), name, StringComparison.OrdinalIgnoreCase)
                        )));

                    if (profile != null)
                    {
                        var parts = new[]
                        {
                            profile.PremisesAddress,
                            profile.VillageArea,
                            profile.Mandal,
                            profile.District,
                            profile.State,
                            profile.PinCode,
                            profile.Country
                        }
                        .Where(x => !string.IsNullOrWhiteSpace(x))
                        .Select(x => x!.Trim())
                        .Distinct(StringComparer.OrdinalIgnoreCase);

                        var formatted = string.Join(", ", parts);
                        if (!string.IsNullOrWhiteSpace(formatted))
                        {
                            order.BuyerBusinessLocation = formatted;
                            if (!HasMeaningfulAddress(order.PickupLocation))
                            {
                                order.PickupLocation = formatted;
                            }
                        }

                        if (profile.Latitude.HasValue && profile.Longitude.HasValue)
                        {
                            order.BuyerLatitude = profile.Latitude;
                            order.BuyerLongitude = profile.Longitude;
                        }
                    }
                }
            }

            return result.OrderByDescending(o => o.OrderDate).ToList();
        }

        private static FarmerOrderDto MapSaleToOrder(FarmerMySale s, CustomerFarmerOrderLink? link, string? sellOtpStatus)
        {
            string orderStatus = NormalizeStatus(s.Status);
            string otpStatus = !string.IsNullOrWhiteSpace(sellOtpStatus)
                ? sellOtpStatus.Trim()
                : (IsCancelledOrRejected(orderStatus) ? "Cancelled" : "Verified");
            string acceptLabel = string.Equals(otpStatus, "Verified", StringComparison.OrdinalIgnoreCase)
                ? "Order Accepted (OTP Verified)"
                : (string.Equals(otpStatus, "Not Required", StringComparison.OrdinalIgnoreCase)
                    ? "Order Accepted (Direct Accept)"
                    : "Order Confirmed");
            decimal productSubtotal = Math.Round(s.QuantityDispatched * s.SellingRate, 2);
            if (productSubtotal <= 0m) productSubtotal = s.TotalRevenue;
            bool isTradePartner = s.BuyerCategory.Equals("Middleman", StringComparison.OrdinalIgnoreCase) ||
                                  s.BuyerCategory.Equals("Vendor", StringComparison.OrdinalIgnoreCase);
            decimal farmerPayable = isTradePartner ? productSubtotal : s.TotalRevenue;
            decimal amountReceived = s.PaymentStatus.Equals("Paid", StringComparison.OrdinalIgnoreCase) ? farmerPayable : 0m;

            return new FarmerOrderDto
            {
                Id = s.Id,
                Source = "Sale",
                OrderId = link?.OrderCode ?? s.SaleCode,
                SalesId = s.SaleCode,
                OrderCategory = s.BuyerCategory,
                BuyerUserId = link?.CustomerUserId,
                BuyerCode = link != null ? $"CUST-{link.CustomerUserId}" : null,
                BuyerName = s.BuyerName,
                BuyerMobile = s.BuyerMobile,
                CropId = s.CropId,
                ProductName = s.CropName,
                CropVariety = s.CropVariety,
                QualityGrade = s.QualityGrade,
                Quantity = s.QuantityDispatched,
                Unit = s.Unit,
                UnitPrice = s.SellingRate,
                Subtotal = farmerPayable,
                FarmerPayable = farmerPayable,
                Discount = isTradePartner ? null : 0m,
                Tax = isTradePartner ? null : 0m,
                DeliveryCharges = isTradePartner ? null : 0m,
                OtherCharges = isTradePartner ? null : 0m,
                TotalAmount = farmerPayable,
                AmountReceived = amountReceived,
                OrderDate = s.CreatedAt,
                ExpectedDeliveryDate = s.ExpectedPaymentDate,
                OtpStatus = otpStatus,
                PaymentStatus = s.PaymentStatus,
                OrderStatus = orderStatus,
                PickupLocation = s.PickupLocation,
                CancellationReason = IsCancelledOrRejected(orderStatus) ? s.Notes : null,
                StockAllocation = IsCancelledOrRejected(orderStatus) ? "Restored" : "Dispatched",
                Items = new List<FarmerOrderItemLineDto>
                {
                    new()
                    {
                        CropId = s.CropId,
                        CropName = s.CropName,
                        CropVariety = s.CropVariety,
                        QualityGrade = s.QualityGrade,
                        Quantity = s.QuantityDispatched,
                        Unit = s.Unit,
                        UnitPrice = s.SellingRate,
                        LineTotal = farmerPayable
                    }
                },
                Timeline = new List<FarmerOrderTimelineEventDto>
                {
                    new() { Status = orderStatus, Label = acceptLabel, Timestamp = s.ConfirmedAt },
                    new() { Status = orderStatus, Label = $"Current Status: {orderStatus}", Timestamp = s.UpdatedAt, Note = s.Notes }
                }
            };
        }

        private static FarmerOrderDto MapSellProductToOrder(FarmerSellProduct p, CustomerFarmerOrderLink? link)
        {
            string orderStatus = NormalizeStatus(p.Status);
            decimal productSubtotal = Math.Round(p.SellingQuantity * p.PricePerUnit, 2);
            if (productSubtotal <= 0m) productSubtotal = p.TotalAmount;
            bool isTradePartner = p.BuyerCategory.Equals("Middleman", StringComparison.OrdinalIgnoreCase) ||
                                  p.BuyerCategory.Equals("Vendor", StringComparison.OrdinalIgnoreCase);
            decimal farmerPayable = isTradePartner ? productSubtotal : p.TotalAmount;

            return new FarmerOrderDto
            {
                Id = p.Id,
                Source = "SellOrder",
                OrderId = link?.OrderCode ?? p.SaleCode,
                SalesId = p.SaleCode,
                OrderCategory = p.BuyerCategory,
                BuyerUserId = link?.CustomerUserId,
                BuyerCode = link != null ? $"CUST-{link.CustomerUserId}" : null,
                BuyerName = p.BuyerName,
                BuyerMobile = p.BuyerMobile,
                CropId = p.CropId,
                ProductName = p.CropName,
                CropVariety = p.CropVariety,
                QualityGrade = p.QualityGrade,
                Quantity = p.SellingQuantity,
                Unit = p.Unit,
                UnitPrice = p.PricePerUnit,
                Subtotal = farmerPayable,
                FarmerPayable = farmerPayable,
                Discount = isTradePartner ? null : 0m,
                Tax = isTradePartner ? null : 0m,
                DeliveryCharges = isTradePartner ? null : 0m,
                OtherCharges = isTradePartner ? null : 0m,
                TotalAmount = farmerPayable,
                AmountReceived = 0m,
                OrderDate = p.CreatedAt,
                ExpectedDeliveryDate = p.ExpectedPickupDate,
                OtpStatus = p.OtpStatus,
                PaymentStatus = "Pending",
                OrderStatus = orderStatus,
                PickupLocation = p.PickupLocation,
                CancellationReason = IsCancelledOrRejected(orderStatus) ? p.Notes : null,
                StockAllocation = IsCancelledOrRejected(orderStatus) ? "Restored" : (link != null ? "Reserved" : "Pending OTP"),
                Items = new List<FarmerOrderItemLineDto>
                {
                    new()
                    {
                        CropId = p.CropId,
                        CropName = p.CropName,
                        CropVariety = p.CropVariety,
                        QualityGrade = p.QualityGrade,
                        Quantity = p.SellingQuantity,
                        Unit = p.Unit,
                        UnitPrice = p.PricePerUnit,
                        LineTotal = farmerPayable
                    }
                },
                Timeline = new List<FarmerOrderTimelineEventDto>
                {
                    new() { Status = "New", Label = "Sell Order Created", Timestamp = p.CreatedAt },
                    new() { Status = orderStatus, Label = $"Current Status: {orderStatus}", Timestamp = p.UpdatedAt, Note = p.Notes }
                }
            };
        }

        private static FarmerOrderSummaryDto BuildSummary(List<FarmerOrderDto> orders)
        {
            var summary = new FarmerOrderSummaryDto { Total = orders.Count };
            foreach (var o in orders)
            {
                switch (o.OrderStatus.ToLowerInvariant())
                {
                    case "new":
                    case "pending otp confirmation":
                        summary.New++;
                        break;
                    case "accepted":
                        summary.Accepted++;
                        break;
                    case "confirmed":
                        summary.Confirmed++;
                        break;
                    case "processing":
                        summary.Processing++;
                        break;
                    case "packed":
                        summary.Packed++;
                        break;
                    case "shipped":
                        summary.Shipped++;
                        break;
                    case "delivered":
                        summary.Delivered++;
                        break;
                    case "completed":
                        summary.Completed++;
                        break;
                    case "cancelled":
                    case "rejected":
                        summary.Cancelled++;
                        break;
                }
            }
            summary.InFulfilmentAndTransit = summary.Processing + summary.Packed + summary.Shipped;
            return summary;
        }

        private async Task<(FarmerMySale? Sale, FarmerSellProduct? SellProduct)> FindOwnedEntitiesAsync(long farmerId, string idOrCode, CancellationToken ct)
        {
            if (long.TryParse(idOrCode, out long numericId))
            {
                var sale = await _context.FarmerMySales.FirstOrDefaultAsync(s => s.Id == numericId && s.FarmerId == farmerId && s.IsActive, ct);
                if (sale != null) return (sale, null);

                var sell = await _context.FarmerSellProducts.FirstOrDefaultAsync(p => p.Id == numericId && p.FarmerId == farmerId && p.IsActive, ct);
                return (null, sell);
            }

            string code = idOrCode.Trim();
            var saleByCode = await _context.FarmerMySales.FirstOrDefaultAsync(s => s.SaleCode == code && s.FarmerId == farmerId && s.IsActive, ct);
            if (saleByCode != null) return (saleByCode, null);

            var sellByCode = await _context.FarmerSellProducts.FirstOrDefaultAsync(p => p.SaleCode == code && p.FarmerId == farmerId && p.IsActive, ct);
            return (null, sellByCode);
        }

        private static FarmerOrderDto? FindOrder(List<FarmerOrderDto> orders, string idOrCode)
        {
            if (long.TryParse(idOrCode, out long numericId))
            {
                return orders.FirstOrDefault(o => o.Id == numericId);
            }
            string code = idOrCode.Trim();
            return orders.FirstOrDefault(o => o.OrderId.Equals(code, StringComparison.OrdinalIgnoreCase) || o.SalesId.Equals(code, StringComparison.OrdinalIgnoreCase));
        }

        private static string NormalizeStatus(string status)
        {
            string s = status.Trim();
            if (s.Equals("Pending OTP Confirmation", StringComparison.OrdinalIgnoreCase)) return "New";
            if (s.Equals("Rejected", StringComparison.OrdinalIgnoreCase)) return "Rejected";
            return AllowedStatuses.FirstOrDefault(x => x.Equals(s, StringComparison.OrdinalIgnoreCase)) ?? s;
        }

        private static bool IsPendingForDecision(string status) =>
            status.Equals("New", StringComparison.OrdinalIgnoreCase) ||
            status.Equals("Pending", StringComparison.OrdinalIgnoreCase) ||
            status.Equals("Pending Confirmation", StringComparison.OrdinalIgnoreCase) ||
            status.Equals("Pending OTP Confirmation", StringComparison.OrdinalIgnoreCase);

        private static bool IsTerminalStatus(string status) =>
            status.Equals("Completed", StringComparison.OrdinalIgnoreCase) ||
            status.Equals("Cancelled", StringComparison.OrdinalIgnoreCase) ||
            status.Equals("Rejected", StringComparison.OrdinalIgnoreCase);

        private static bool IsCancelledOrRejected(string status) =>
            status.Equals("Cancelled", StringComparison.OrdinalIgnoreCase) ||
            status.Equals("Rejected", StringComparison.OrdinalIgnoreCase);

        private static (DateTime? From, DateTime? To) ResolveDateRange(string? preset, DateTime? from, DateTime? to)
        {
            if (from.HasValue || to.HasValue)
            {
                return (from?.Date, to?.Date.AddDays(1).AddTicks(-1));
            }

            if (string.IsNullOrWhiteSpace(preset)) return (null, null);

            DateTime todayIst = DateTime.UtcNow.Add(IndiaOffset).Date;
            return preset.Trim().ToLowerInvariant() switch
            {
                "today" => (todayIst.Subtract(IndiaOffset), todayIst.AddDays(1).AddTicks(-1).Subtract(IndiaOffset)),
                "yesterday" => (todayIst.AddDays(-1).Subtract(IndiaOffset), todayIst.AddTicks(-1).Subtract(IndiaOffset)),
                "last 7 days" => (todayIst.AddDays(-6).Subtract(IndiaOffset), todayIst.AddDays(1).AddTicks(-1).Subtract(IndiaOffset)),
                "this month" => (new DateTime(todayIst.Year, todayIst.Month, 1).Subtract(IndiaOffset), todayIst.AddDays(1).AddTicks(-1).Subtract(IndiaOffset)),
                "last month" => (new DateTime(todayIst.Year, todayIst.Month, 1).AddMonths(-1).Subtract(IndiaOffset), new DateTime(todayIst.Year, todayIst.Month, 1).AddTicks(-1).Subtract(IndiaOffset)),
                _ => (null, null)
            };
        }

        private static string Csv(string? value)
        {
            if (string.IsNullOrEmpty(value)) return "\"\"";
            return $"\"{value.Replace("\"", "\"\"")}\"";
        }
    }
}
