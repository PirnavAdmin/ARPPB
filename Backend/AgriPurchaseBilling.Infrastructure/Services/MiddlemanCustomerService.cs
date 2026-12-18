using System;
using System.Collections.Generic;
using System.Linq;
using System.Threading.Tasks;
using AgriPurchaseBilling.Application.DTOs;
using AgriPurchaseBilling.Application.Interfaces;
using AgriPurchaseBilling.Domain.Entities;
using AgriPurchaseBilling.Infrastructure.Data;
using Microsoft.EntityFrameworkCore;

namespace AgriPurchaseBilling.Infrastructure.Services
{
    public class MiddlemanCustomerService : IMiddlemanCustomerService
    {
        private readonly AppDbContext _context;
        private readonly IMiddlemanInventoryService _inventoryService;

        public MiddlemanCustomerService(AppDbContext context, IMiddlemanInventoryService inventoryService)
        {
            _context = context;
            _inventoryService = inventoryService;
        }

        public async Task<MiddlemanCustomerPageDto> GetCustomersAsync(long middlemanId, MiddlemanCustomerQueryDto query)
        {

            // Fetch portal registered customers (projected to required columns)
            var portalCustomers = await _context.Users
                .AsNoTracking()
                .Where(u => u.Role == AgriPurchaseBilling.Domain.Enums.UserRole.Customer)
                .Select(u => new
                {
                    u.Id,
                    u.FullName,
                    u.Mobile,
                    u.Email,
                    u.IsActive,
                    u.CreatedAt,
                    u.UpdatedAt,
                    CustomerCode = u.Customer != null ? u.Customer.CustomerCode : null
                })
                .ToListAsync();

            var customerProfiles = await _context.CustomerProfiles
                .AsNoTracking()
                .Select(p => new { p.UserId, p.Address, p.District, p.State, p.PinCode })
                .ToDictionaryAsync(p => p.UserId);

            // Fetch offline Middleman customers
            var offlineCustomers = await _context.MiddlemanCustomers
                .AsNoTracking()
                .Where(x => x.MiddlemanId == middlemanId)
                .ToListAsync();

            var list = new List<MiddlemanCustomerDto>(portalCustomers.Count + offlineCustomers.Count);
            var seenMobiles = new HashSet<string>(StringComparer.OrdinalIgnoreCase);

            foreach (var u in portalCustomers)
            {
                var mob = u.Mobile ?? string.Empty;
                seenMobiles.Add(mob);

                customerProfiles.TryGetValue(u.Id, out var profile);

                list.Add(new MiddlemanCustomerDto
                {
                    Id = u.Id,
                    MiddlemanId = middlemanId,
                    CustomerId = u.CustomerCode ?? $"CUST-{u.Id:D4}",
                    Name = u.FullName,
                    Mobile = mob,
                    Email = u.Email,
                    Address = profile?.Address,
                    District = profile?.District ?? string.Empty,
                    State = profile?.State ?? "Andhra Pradesh",
                    PinCode = profile?.PinCode,
                    TotalPurchases = 0,
                    TotalPurchaseValue = 0m,
                    OutstandingReceivables = 0m,
                    Status = u.IsActive ? "Active" : "Inactive",
                    Role = "Customer",
                    UserType = "Customer",
                    SourcePortal = "Customer Portal",
                    CreatedAt = u.CreatedAt,
                    UpdatedAt = u.UpdatedAt
                });
            }

            foreach (var mc in offlineCustomers)
            {
                var mob = mc.Mobile ?? string.Empty;
                if (!string.IsNullOrWhiteSpace(mob) && seenMobiles.Contains(mob))
                {
                    continue; // Skip duplicate, prefer portal registered
                }
                seenMobiles.Add(mob);

                var dto = MapToCustomerDto(mc);
                dto.SourcePortal = "Middleman Offline";
                list.Add(dto);
            }

            var queryable = list.AsEnumerable();

            // Filter: District
            if (!string.IsNullOrWhiteSpace(query.District) && !string.Equals(query.District, "ALL", StringComparison.OrdinalIgnoreCase))
            {
                var d = query.District.Trim().ToLower();
                queryable = queryable.Where(x => x.District.ToLower() == d);
            }

            // Filter: Status
            if (!string.IsNullOrWhiteSpace(query.Status) && !string.Equals(query.Status, "ALL", StringComparison.OrdinalIgnoreCase))
            {
                var st = query.Status.Trim().ToLower();
                queryable = queryable.Where(x => x.Status.ToLower() == st);
            }

            // Search
            if (!string.IsNullOrWhiteSpace(query.Search))
            {
                var s = query.Search.Trim().ToLower();
                queryable = queryable.Where(x =>
                    x.Name.ToLower().Contains(s) ||
                    x.CustomerId.ToLower().Contains(s) ||
                    x.Mobile.Contains(s) ||
                    (x.Address != null && x.Address.ToLower().Contains(s)) ||
                    x.District.ToLower().Contains(s));
            }

            var totalItems = queryable.Count();
            var page = query.Page <= 0 ? 1 : query.Page;
            var pageSize = query.PageSize <= 0 ? 1000 : query.PageSize;

            var items = queryable
                .OrderByDescending(x => x.CreatedAt)
                .Skip((page - 1) * pageSize)
                .Take(pageSize)
                .ToList();

            var customerIds = items.Select(x => x.CustomerId).ToList();
            if (customerIds.Count > 0)
            {
                var dues = await _context.MiddlemanLedgers.AsNoTracking()
                    .Where(l => l.MiddlemanId == middlemanId && l.PartyCategory == "Customer" && customerIds.Contains(l.PartyId ?? string.Empty))
                    .GroupBy(l => l.PartyId!)
                    .Select(g => new
                    {
                        PartyId = g.Key,
                        TotalCount = g.Count(),
                        TotalValue = g.Sum(x => x.Debit),
                        TotalReceived = g.Sum(x => x.SettledAmount),
                        TotalDue = g.Sum(x => x.OutstandingAmount),
                        Unpaid = g.Count(x => x.OutstandingAmount > 0 && x.SettledAmount == 0),
                        Partial = g.Count(x => x.OutstandingAmount > 0 && x.SettledAmount > 0),
                        Paid = g.Count(x => x.OutstandingAmount <= 0.001m && (x.Debit > 0 || x.Credit > 0))
                    })
                    .ToDictionaryAsync(x => x.PartyId, x => x, StringComparer.OrdinalIgnoreCase);

                foreach (var dto in items)
                {
                    if (dues.TryGetValue(dto.CustomerId, out var dueStat))
                    {
                        if (dueStat.TotalCount > 0) dto.TotalPurchases = dueStat.TotalCount;
                        if (dueStat.TotalValue > 0) dto.TotalPurchaseValue = dueStat.TotalValue;
                        dto.TotalReceived = dueStat.TotalReceived;
                        dto.OutstandingReceivables = dueStat.TotalDue;
                        dto.UnpaidCount = dueStat.Unpaid;
                        dto.PartiallyPaidCount = dueStat.Partial;
                        dto.PaidCount = dueStat.Paid;
                    }
                }
            }

            return new MiddlemanCustomerPageDto
            {
                Items = items,
                TotalItems = totalItems,
                Page = page,
                PageSize = pageSize,
            };
        }

        public async Task<MiddlemanCustomerDto?> GetCustomerByIdAsync(long middlemanId, string customerId)
        {

            // 1. Check in Portal Customers
            if (long.TryParse(customerId, out var uid))
            {
                var portalUser = await _context.Users
                    .AsNoTracking()
                    .Include(u => u.Customer)
                    .FirstOrDefaultAsync(u => u.Role == AgriPurchaseBilling.Domain.Enums.UserRole.Customer && (u.Id == uid || (u.Customer != null && u.Customer.CustomerCode == customerId)));
                if (portalUser != null)
                {
                    var profile = await _context.CustomerProfiles.AsNoTracking().FirstOrDefaultAsync(p => p.UserId == portalUser.Id);
                    return new MiddlemanCustomerDto
                    {
                        Id = portalUser.Id,
                        MiddlemanId = middlemanId,
                        CustomerId = portalUser.Customer?.CustomerCode ?? $"CUST-{portalUser.Id:D4}",
                        Name = portalUser.FullName,
                        Mobile = portalUser.Mobile,
                        Email = portalUser.Email,
                        Address = profile?.Address,
                        District = profile?.District ?? string.Empty,
                        State = profile?.State ?? "Andhra Pradesh",
                        PinCode = profile?.PinCode,
                        Status = portalUser.IsActive ? "Active" : "Inactive",
                        Role = "Customer",
                        UserType = "Customer",
                        SourcePortal = "Customer Portal",
                        CreatedAt = portalUser.CreatedAt,
                        UpdatedAt = portalUser.UpdatedAt
                    };
                }
            }
            else
            {
                var portalUser = await _context.Users
                    .AsNoTracking()
                    .Include(u => u.Customer)
                    .FirstOrDefaultAsync(u => u.Role == AgriPurchaseBilling.Domain.Enums.UserRole.Customer && u.Customer != null && u.Customer.CustomerCode == customerId);
                if (portalUser != null)
                {
                    var profile = await _context.CustomerProfiles.AsNoTracking().FirstOrDefaultAsync(p => p.UserId == portalUser.Id);
                    return new MiddlemanCustomerDto
                    {
                        Id = portalUser.Id,
                        MiddlemanId = middlemanId,
                        CustomerId = portalUser.Customer?.CustomerCode ?? $"CUST-{portalUser.Id:D4}",
                        Name = portalUser.FullName,
                        Mobile = portalUser.Mobile,
                        Email = portalUser.Email,
                        Address = profile?.Address,
                        District = profile?.District ?? string.Empty,
                        State = profile?.State ?? "Andhra Pradesh",
                        PinCode = profile?.PinCode,
                        Status = portalUser.IsActive ? "Active" : "Inactive",
                        Role = "Customer",
                        UserType = "Customer",
                        SourcePortal = "Customer Portal",
                        CreatedAt = portalUser.CreatedAt,
                        UpdatedAt = portalUser.UpdatedAt
                    };
                }
            }

            // 2. Check offline Middleman customers
            var customer = await _context.MiddlemanCustomers
                .AsNoTracking()
                .FirstOrDefaultAsync(x =>
                    x.MiddlemanId == middlemanId &&
                    (x.CustomerId == customerId || x.Id.ToString() == customerId));

            if (customer == null) return null;

            var dto = MapToCustomerDto(customer);
            var due = await _context.MiddlemanLedgers.AsNoTracking()
                .Where(l => l.PartyCategory == "Customer" && (l.PartyId == customer.CustomerId || l.PartyName == customer.Name))
                .SumAsync(l => l.OutstandingAmount);
            dto.OutstandingReceivables = due;
            return dto;
        }

        public async Task<MiddlemanCustomerDto> RegisterCustomerAsync(long middlemanId, RegisterCustomerRequest request)
        {
            var nextNum = 1;
            var lastCustomer = await _context.MiddlemanCustomers
                .OrderByDescending(x => x.Id)
                .FirstOrDefaultAsync();

            if (lastCustomer != null)
            {
                var digits = new string(lastCustomer.CustomerId.Where(char.IsDigit).ToArray());
                if (int.TryParse(digits, out var num))
                {
                    nextNum = num + 1;
                }
            }

            var custCode = $"CUS-{nextNum:D4}";

            var entity = new MiddlemanCustomer
            {
                MiddlemanId = middlemanId,
                CustomerId = custCode,
                Name = request.Name.Trim(),
                Mobile = request.Mobile.Trim(),
                Email = request.Email?.Trim(),
                Address = request.Address?.Trim(),
                District = request.District.Trim(),
                State = !string.IsNullOrWhiteSpace(request.State) ? request.State.Trim() : "Andhra Pradesh",
                PinCode = request.PinCode?.Trim(),
                TotalPurchases = 0,
                TotalPurchaseValue = 0,
                OutstandingReceivables = 0,
                Status = "Active",
                Notes = request.Notes?.Trim(),
                CreatedAt = DateTime.UtcNow,
                UpdatedAt = DateTime.UtcNow,
            };

            _context.MiddlemanCustomers.Add(entity);
            await _context.SaveChangesAsync();

            return MapToCustomerDto(entity);
        }

        public async Task<MiddlemanCustomerDto?> UpdateCustomerAsync(long middlemanId, string customerId, UpdateCustomerRequest request)
        {
            var customer = await _context.MiddlemanCustomers
                .FirstOrDefaultAsync(x =>
                    x.MiddlemanId == middlemanId &&
                    (x.CustomerId == customerId || x.Id.ToString() == customerId));

            if (customer == null) return null;

            if (!string.IsNullOrWhiteSpace(request.Name)) customer.Name = request.Name.Trim();
            if (!string.IsNullOrWhiteSpace(request.Mobile)) customer.Mobile = request.Mobile.Trim();
            if (request.Email != null) customer.Email = request.Email.Trim();
            if (request.Address != null) customer.Address = request.Address.Trim();
            if (!string.IsNullOrWhiteSpace(request.District)) customer.District = request.District.Trim();
            if (!string.IsNullOrWhiteSpace(request.State)) customer.State = request.State.Trim();
            if (request.PinCode != null) customer.PinCode = request.PinCode.Trim();
            if (!string.IsNullOrWhiteSpace(request.Status)) customer.Status = request.Status.Trim();
            if (request.Notes != null) customer.Notes = request.Notes.Trim();
            customer.UpdatedAt = DateTime.UtcNow;

            await _context.SaveChangesAsync();
            return MapToCustomerDto(customer);
        }

        public async Task<bool> DeleteCustomerAsync(long middlemanId, string customerId)
        {
            await MiddlemanSpHelper.ExecuteSpNonQueryAsync(
                _context,
                "sp_Middleman_DeleteCustomer",
                ("p_middleman_id", middlemanId),
                ("p_customer_id", customerId?.Trim() ?? string.Empty));
            return true;
        }

        public async Task<MiddlemanCustomerHistoryDto> GetCustomerHistoryAsync(long middlemanId, string customerId)
        {
            var resolvedCustomer = await GetCustomerByIdAsync(middlemanId, customerId);
            var cCode = resolvedCustomer?.CustomerId ?? customerId;
            var cName = resolvedCustomer?.Name ?? customerId;
            var cMob = NormalizeMobile(resolvedCustomer?.Mobile);

            var (sales, ledgers) = await MiddlemanSpHelper.ExecuteSpReaderAsync(
                _context,
                "sp_Middleman_GetCustomerHistory",
                async reader =>
                {
                    var saleList = new List<MiddlemanCustomerSaleDto>();
                    while (await reader.ReadAsync())
                    {
                        var total = Convert.ToDecimal(reader["total_amount"]);
                        var paid = Convert.ToDecimal(reader["paid_amount"]);
                        var outstanding = Convert.ToDecimal(reader["outstanding_amount"]);
                        var payStatus = outstanding <= 0.001m && total > 0 ? "Paid" : (paid > 0 ? "Partially Paid" : "Unpaid");
                        saleList.Add(new MiddlemanCustomerSaleDto
                        {
                            Id = Convert.ToInt64(reader["id"]),
                            MiddlemanId = Convert.ToInt64(reader["middleman_id"]),
                            SaleId = reader["sale_code"]?.ToString() ?? string.Empty,
                            CustomerId = reader["buyer_id"]?.ToString() ?? string.Empty,
                            CustomerName = reader["buyer_name"]?.ToString() ?? "Direct Customer",
                            Mobile = reader["buyer_mobile"] == DBNull.Value ? null : reader["buyer_mobile"].ToString(),
                            CropName = reader["crop_name"]?.ToString() ?? string.Empty,
                            Variety = reader["variety"]?.ToString() ?? "Standard",
                            QualityGrade = reader["quality_grade"]?.ToString() ?? "Grade A",
                            Quantity = Convert.ToDecimal(reader["quantity"]),
                            Unit = reader["unit"]?.ToString() ?? "Quintal",
                            Rate = Convert.ToDecimal(reader["price_per_unit"]),
                            Subtotal = Convert.ToDecimal(reader["subtotal"]),
                            DeliveryCharges = Convert.ToDecimal(reader["delivery_charges"]),
                            DeliveryAddress = reader["delivery_address"] == DBNull.Value ? null : reader["delivery_address"].ToString(),
                            FinalAmount = total,
                            SalesDate = Convert.ToDateTime(reader["sale_date"]),
                            ExpectedPaymentDate = reader["expected_payment_date"] == DBNull.Value ? null : Convert.ToDateTime(reader["expected_payment_date"]),
                            ExpectedDeliveryDate = reader["expected_delivery_date"] == DBNull.Value ? null : Convert.ToDateTime(reader["expected_delivery_date"]),
                            Status = reader["status"]?.ToString() ?? "Pending Confirmation",
                            OtpStatus = reader["otp_status"]?.ToString() ?? "Pending",
                            ConfirmationDate = reader["confirmation_date"] == DBNull.Value ? null : Convert.ToDateTime(reader["confirmation_date"]),
                            OrderSource = reader["order_source"]?.ToString() ?? "Middleman Portal",
                            RejectionReason = reader["rejection_reason"] == DBNull.Value ? null : reader["rejection_reason"].ToString(),
                            DecisionAt = reader["decision_at"] == DBNull.Value ? null : Convert.ToDateTime(reader["decision_at"]),
                            Notes = reader["notes"] == DBNull.Value ? null : reader["notes"].ToString(),
                            PaidAmount = paid,
                            OutstandingAmount = outstanding,
                            PaymentStatus = payStatus,
                            CreatedAt = Convert.ToDateTime(reader["created_at"]),
                            UpdatedAt = Convert.ToDateTime(reader["updated_at"]),
                        });
                    }

                    var ledgerList = new List<MiddlemanLedgerDto>();
                    if (await reader.NextResultAsync())
                    {
                        while (await reader.ReadAsync())
                        {
                            var settled = Convert.ToDecimal(reader["settled_amount"]);
                            var outAmt = Convert.ToDecimal(reader["outstanding_amount"]);
                            ledgerList.Add(new MiddlemanLedgerDto
                            {
                                Id = Convert.ToInt64(reader["id"]),
                                LedgerId = reader["ledger_code"]?.ToString() ?? string.Empty,
                                Date = Convert.ToDateTime(reader["date"]).ToString("yyyy-MM-dd"),
                                TransactionId = reader["transaction_id"] == DBNull.Value ? null : reader["transaction_id"].ToString(),
                                Category = reader["category"]?.ToString() ?? "Customer Sale",
                                Description = reader["description"] == DBNull.Value ? null : reader["description"].ToString(),
                                PartyId = reader["party_id"] == DBNull.Value ? null : reader["party_id"].ToString(),
                                PartyName = reader["party_name"] == DBNull.Value ? null : reader["party_name"].ToString(),
                                PartyCategory = reader["party_category"]?.ToString() ?? "Customer",
                                Debit = Convert.ToDecimal(reader["debit"]),
                                Credit = Convert.ToDecimal(reader["credit"]),
                                ProcessingExpenses = Convert.ToDecimal(reader["processing_expenses"]),
                                SettledAmount = settled,
                                OutstandingAmount = outAmt,
                                ExpectedPaymentDate = reader["expected_payment_date"] == DBNull.Value ? null : Convert.ToDateTime(reader["expected_payment_date"]).ToString("yyyy-MM-dd"),
                                Status = outAmt <= 0 ? "Paid" : (settled > 0 ? "Partially Paid" : "Unpaid"),
                            });
                        }
                    }

                    return (saleList, ledgerList);
                },
                ("p_middleman_id", middlemanId),
                ("p_customer_code", cCode),
                ("p_customer_name", cName),
                ("p_mobile_last10", cMob));

            var seenCodes = sales.Select(s => s.SaleId.Trim()).ToHashSet(StringComparer.OrdinalIgnoreCase);
            var vpIncoming = await _context.VpSales
                .AsNoTracking()
                .Include(v => v.Items)
                .Where(v => v.MiddlemanId == middlemanId && v.VendorId == 0 && v.OrderStatus != "Draft")
                .ToListAsync();
            foreach (var v in vpIncoming)
            {
                var dto = MapVpSaleToCustomerDto(v, middlemanId);
                bool matches = string.Equals(dto.CustomerId, cCode, StringComparison.OrdinalIgnoreCase) ||
                               string.Equals(dto.CustomerName, cName, StringComparison.OrdinalIgnoreCase) ||
                               (!string.IsNullOrEmpty(cMob) && NormalizeMobile(dto.Mobile) == cMob);
                if (matches && seenCodes.Add(dto.SaleId.Trim()))
                {
                    sales.Add(dto);
                }
            }

            return new MiddlemanCustomerHistoryDto
            {
                CustomerId = cCode,
                CustomerName = cName,
                Sales = sales.OrderByDescending(s => s.SalesDate).ThenByDescending(s => s.Id).ToList(),
                LedgerEntries = ledgers
            };
        }

        private static string NormalizeMobile(string? mobile)
        {
            if (string.IsNullOrWhiteSpace(mobile)) return string.Empty;
            var digits = new string(mobile.Where(char.IsDigit).ToArray());
            return digits.Length > 10 ? digits[^10..] : digits;
        }

        private async Task<string> ResolveMiddlemanBusinessNameAsync(long middlemanId)
        {
            var profile = await _context.MiddlemanProfiles.AsNoTracking()
                .FirstOrDefaultAsync(p => p.UserId == middlemanId || p.Id == middlemanId);
            if (profile != null)
            {
                if (!string.IsNullOrWhiteSpace(profile.RegisteredBusinessName)) return profile.RegisteredBusinessName;
                if (!string.IsNullOrWhiteSpace(profile.OwnerName)) return profile.OwnerName;
            }
            var user = await _context.Users.AsNoTracking().FirstOrDefaultAsync(u => u.Id == middlemanId);
            return user?.FullName ?? "Registered Middleman";
        }

        private async Task<(User? User, CustomerProfileEntity? Profile)> ResolvePortalCustomerAsync(string? customerIdOrCode, string? mobile)
        {
            var cleanId = customerIdOrCode?.Trim() ?? string.Empty;
            var normMobile = NormalizeMobile(mobile);

            User? portalUser = null;
            if (!string.IsNullOrEmpty(cleanId))
            {
                if (long.TryParse(cleanId, out var numericId))
                {
                    portalUser = await _context.Users.AsNoTracking().Include(u => u.Customer)
                        .FirstOrDefaultAsync(u => u.Role == AgriPurchaseBilling.Domain.Enums.UserRole.Customer &&
                                                  (u.Id == numericId || (u.Customer != null && (u.Customer.Id == numericId || u.Customer.CustomerCode == cleanId))));
                }
                else
                {
                    portalUser = await _context.Users.AsNoTracking().Include(u => u.Customer)
                        .FirstOrDefaultAsync(u => u.Role == AgriPurchaseBilling.Domain.Enums.UserRole.Customer &&
                                                  u.Customer != null && u.Customer.CustomerCode == cleanId);
                }
            }

            if (portalUser == null && !string.IsNullOrEmpty(normMobile))
            {
                var allCustomerUsers = await _context.Users.AsNoTracking().Include(u => u.Customer)
                    .Where(u => u.Role == AgriPurchaseBilling.Domain.Enums.UserRole.Customer).ToListAsync();
                portalUser = allCustomerUsers.FirstOrDefault(u => NormalizeMobile(u.Mobile) == normMobile);
            }

            if (portalUser == null) return (null, null);

            var profile = await _context.CustomerProfiles.AsNoTracking()
                .FirstOrDefaultAsync(p => p.UserId == portalUser.Id);
            return (portalUser, profile);
        }

        private static MiddlemanCustomerSaleDto MapVpSaleToCustomerDto(VpSale v, long middlemanId)
        {
            var firstItem = v.Items?.FirstOrDefault();
            var totalQty = (v.Items != null && v.Items.Count > 0) ? v.Items.Sum(i => i.Quantity) : 0m;
            var unitRate = firstItem != null
                ? firstItem.PricePerUnit
                : (totalQty > 0 ? Math.Round(v.TotalAmount / totalQty, 2) : v.TotalAmount);

            bool isConfirmed =
                string.Equals(v.OrderStatus, "Confirmed", StringComparison.OrdinalIgnoreCase) ||
                string.Equals(v.OrderStatus, "Accepted", StringComparison.OrdinalIgnoreCase) ||
                string.Equals(v.OrderStatus, "Completed", StringComparison.OrdinalIgnoreCase) ||
                string.Equals(v.OrderStatus, "Delivered", StringComparison.OrdinalIgnoreCase) ||
                string.Equals(v.OtpStatus, "Confirmed", StringComparison.OrdinalIgnoreCase) ||
                string.Equals(v.OtpStatus, "Verified", StringComparison.OrdinalIgnoreCase);
            bool isRejected =
                !isConfirmed && (
                    string.Equals(v.OrderStatus, "Cancelled", StringComparison.OrdinalIgnoreCase) ||
                    string.Equals(v.OrderStatus, "Rejected", StringComparison.OrdinalIgnoreCase) ||
                    string.Equals(v.OtpStatus, "Rejected", StringComparison.OrdinalIgnoreCase));

            decimal paid = Math.Max(0m, v.AmountReceived);
            decimal outstanding = Math.Max(0m, v.TotalAmount - paid);
            string paySt = !string.IsNullOrWhiteSpace(v.PaymentStatus)
                ? v.PaymentStatus
                : (outstanding <= 0.001m && v.TotalAmount > 0 ? "Paid" : (paid > 0 ? "Partially Paid" : "Unpaid"));

            return new MiddlemanCustomerSaleDto
            {
                Id = v.Id,
                MiddlemanId = middlemanId,
                SaleId = !string.IsNullOrWhiteSpace(v.OrderCode) ? v.OrderCode : v.SaleCode,
                CustomerId = !string.IsNullOrWhiteSpace(v.CustomerCode)
                    ? v.CustomerCode
                    : (v.CustomerUserId > 0 ? $"CUST-2026-{v.CustomerUserId:D4}" : $"CUST-{v.Id:D4}"),
                CustomerName = v.CustomerName,
                Mobile = v.CustomerMobile,
                CropName = firstItem?.ProductName ?? "Agricultural Product",
                Variety = !string.IsNullOrWhiteSpace(firstItem?.BatchCode) ? firstItem.BatchCode : "Standard",
                QualityGrade = "Grade A",
                Quantity = totalQty,
                Unit = !string.IsNullOrWhiteSpace(firstItem?.Unit) ? firstItem.Unit : "Kg",
                Rate = unitRate,
                Subtotal = v.ItemsSubtotal > 0 ? v.ItemsSubtotal : v.TotalAmount,
                DeliveryCharges = v.DeliveryCharges,
                DeliveryAddress = v.DeliveryAddress,
                FinalAmount = v.TotalAmount,
                SalesDate = v.SaleDate,
                ExpectedPaymentDate = v.ExpectedPaymentDate,
                ExpectedDeliveryDate = v.ExpectedDeliveryDate,
                Status = isConfirmed ? "Completed" : (isRejected ? "Cancelled" : "Pending Confirmation"),
                OtpStatus = isConfirmed ? "Confirmed" : (isRejected ? "Rejected" : "Pending"),
                PaidAmount = paid,
                OutstandingAmount = outstanding,
                PaymentStatus = paySt,
                PaymentMethod = v.PaymentTerms,
                ConfirmationDate = isConfirmed ? v.UpdatedAt : null,
                OrderSource = "Customer Portal",
                RejectionReason = v.CancelReason,
                DecisionAt = (isConfirmed || isRejected) ? v.UpdatedAt : null,
                DecisionByUserId = (isConfirmed || isRejected) ? middlemanId : null,
                Notes = v.Notes,
                CreatedAt = v.CreatedAt,
                UpdatedAt = v.UpdatedAt
            };
        }

        public async Task<MiddlemanCustomerSalePageDto> GetCustomerSalesAsync(long middlemanId, MiddlemanCustomerSaleQueryDto query)
        {
            var effectiveId = middlemanId;
            var rawSales = await _context.MiddlemanSales
                .AsNoTracking()
                .Where(x => x.MiddlemanId == effectiveId && x.BuyerType == "Customer")
                .OrderByDescending(x => x.SaleDate)
                .ThenByDescending(x => x.Id)
                .ToListAsync();

            var saleCodes = rawSales.Select(x => x.SaleCode).ToList();
            var ledgers = saleCodes.Count > 0
                ? await _context.MiddlemanLedgers.AsNoTracking()
                    .Where(l => l.MiddlemanId == effectiveId && saleCodes.Contains(l.TransactionId ?? string.Empty))
                    .Select(l => new { l.TransactionId, l.SettledAmount })
                    .ToListAsync()
                : new();
            var ledgerMap = ledgers
                .Where(l => !string.IsNullOrWhiteSpace(l.TransactionId))
                .GroupBy(l => l.TransactionId!.Trim(), StringComparer.OrdinalIgnoreCase)
                .ToDictionary(g => g.Key, g => g.First(), StringComparer.OrdinalIgnoreCase);

            var payments = saleCodes.Count > 0
                ? await _context.MiddlemanPayments.AsNoTracking()
                    .Where(p => p.MiddlemanId == effectiveId && saleCodes.Contains(p.TransactionId))
                    .OrderBy(p => p.PaymentDate)
                    .ToListAsync()
                : new List<MiddlemanPayment>();
            var paymentMap = payments
                .Where(p => !string.IsNullOrWhiteSpace(p.TransactionId))
                .GroupBy(p => p.TransactionId.Trim(), StringComparer.OrdinalIgnoreCase)
                .ToDictionary(g => g.Key, g => g.ToList(), StringComparer.OrdinalIgnoreCase);

            // Sync live Customer Portal OTP/order status & include Customer-originated orders from existing vp_sales
            var vpSaleStatusMap = new Dictionary<string, (string OtpStatus, string OrderStatus, string? CancelReason, DateTime UpdatedAt)>(StringComparer.OrdinalIgnoreCase);
            var customerPortalVpSales = new List<VpSale>();
            try
            {
                if (saleCodes.Count > 0)
                {
                    var vpSales = await _context.VpSales.AsNoTracking()
                        .Where(v => saleCodes.Contains(v.SaleCode))
                        .Select(v => new { v.SaleCode, v.OtpStatus, v.OrderStatus, v.CancelReason, v.UpdatedAt })
                        .ToListAsync();
                    foreach (var v in vpSales)
                    {
                        vpSaleStatusMap[v.SaleCode.Trim()] = (v.OtpStatus, v.OrderStatus, v.CancelReason, v.UpdatedAt);
                    }
                }

                customerPortalVpSales = await _context.VpSales.AsNoTracking()
                    .Include(v => v.Items)
                    .Where(v => v.MiddlemanId == effectiveId && v.VendorId == 0 && v.OrderStatus != "Draft")
                    .OrderByDescending(v => v.SaleDate)
                    .ThenByDescending(v => v.Id)
                    .ToListAsync();
            }
            catch { }

            var allItems = new List<MiddlemanCustomerSaleDto>();
            var seenCodes = new HashSet<string>(StringComparer.OrdinalIgnoreCase);

            foreach (var s in rawSales)
            {
                var codeKey = s.SaleCode.Trim();
                seenCodes.Add(codeKey);
                var dto = MapToSaleDto(s);

                if (vpSaleStatusMap.TryGetValue(codeKey, out var vpSt))
                {
                    if (string.Equals(vpSt.OtpStatus, "Confirmed", StringComparison.OrdinalIgnoreCase) ||
                        string.Equals(vpSt.OtpStatus, "Verified", StringComparison.OrdinalIgnoreCase) ||
                        string.Equals(vpSt.OrderStatus, "Confirmed", StringComparison.OrdinalIgnoreCase) ||
                        string.Equals(vpSt.OrderStatus, "Accepted", StringComparison.OrdinalIgnoreCase))
                    {
                        dto.OtpStatus = "Confirmed";
                        dto.Status = "Completed";
                        dto.DecisionAt ??= vpSt.UpdatedAt;
                    }
                    else if (string.Equals(vpSt.OtpStatus, "Rejected", StringComparison.OrdinalIgnoreCase) ||
                             string.Equals(vpSt.OrderStatus, "Cancelled", StringComparison.OrdinalIgnoreCase) ||
                             string.Equals(vpSt.OrderStatus, "Rejected", StringComparison.OrdinalIgnoreCase))
                    {
                        dto.OtpStatus = "Rejected";
                        dto.Status = "Cancelled";
                        if (string.IsNullOrWhiteSpace(dto.RejectionReason) && !string.IsNullOrWhiteSpace(vpSt.CancelReason))
                        {
                            dto.RejectionReason = vpSt.CancelReason;
                        }
                        dto.DecisionAt ??= vpSt.UpdatedAt;
                    }
                }

                if (ledgerMap.TryGetValue(codeKey, out var led))
                {
                    dto.PaidAmount = led.SettledAmount;
                    dto.OutstandingAmount = Math.Max(0, dto.FinalAmount - led.SettledAmount);
                    dto.PaymentStatus = dto.OutstandingAmount <= 0 && dto.FinalAmount > 0
                        ? "Paid"
                        : (dto.PaidAmount > 0 ? "Partially Paid" : "Unpaid");
                }
                else
                {
                    dto.PaidAmount = 0;
                    dto.OutstandingAmount = dto.FinalAmount;
                    dto.PaymentStatus = dto.FinalAmount > 0 ? "Unpaid" : "Paid";
                }

                if (string.Equals(dto.Status, "Rejected", StringComparison.OrdinalIgnoreCase) ||
                    string.Equals(dto.Status, "Cancelled", StringComparison.OrdinalIgnoreCase) ||
                    string.Equals(dto.OtpStatus, "Rejected", StringComparison.OrdinalIgnoreCase) ||
                    string.Equals(dto.OtpStatus, "Cancelled", StringComparison.OrdinalIgnoreCase))
                {
                    dto.OutstandingAmount = 0;
                    dto.PaymentStatus = "Cancelled";
                }

                if (paymentMap.TryGetValue(codeKey, out var pmts))
                {
                    dto.PaymentHistory = pmts.Select(MapPaymentToDto).ToList();
                    var latestWithRef = pmts
                        .OrderByDescending(p => p.PaymentDate)
                        .ThenByDescending(p => p.Id)
                        .FirstOrDefault(p => !string.IsNullOrWhiteSpace(p.ReferenceNo));
                    if (latestWithRef != null)
                    {
                        dto.UtrNumber = latestWithRef.ReferenceNo!.Trim();
                        dto.TransactionReference = dto.UtrNumber;
                        dto.TransactionDate = latestWithRef.PaymentDate;
                        dto.PaymentMethod ??= latestWithRef.PaymentMode;
                    }
                }

                allItems.Add(dto);
            }

            // Include Customer Portal-originated orders assigned to this Middleman in existing vp_sales (deduplicated)
            foreach (var v in customerPortalVpSales)
            {
                var saleCodeKey = v.SaleCode?.Trim() ?? string.Empty;
                var orderCodeKey = v.OrderCode?.Trim() ?? string.Empty;
                if ((!string.IsNullOrEmpty(saleCodeKey) && seenCodes.Contains(saleCodeKey)) ||
                    (!string.IsNullOrEmpty(orderCodeKey) && seenCodes.Contains(orderCodeKey)))
                {
                    continue;
                }

                if (!string.IsNullOrEmpty(saleCodeKey)) seenCodes.Add(saleCodeKey);
                if (!string.IsNullOrEmpty(orderCodeKey)) seenCodes.Add(orderCodeKey);
                allItems.Add(MapVpSaleToCustomerDto(v, effectiveId));
            }

            await AttachCustomerPaymentUtrAsync(effectiveId, allItems);

            IEnumerable<MiddlemanCustomerSaleDto> filtered = allItems;

            // Filter: Customer ID
            if (!string.IsNullOrWhiteSpace(query.CustomerId))
            {
                var cid = query.CustomerId.Trim();
                filtered = filtered.Where(x => string.Equals(x.CustomerId, cid, StringComparison.OrdinalIgnoreCase));
            }

            // Filter: Crop Name
            if (!string.IsNullOrWhiteSpace(query.CropName) && !string.Equals(query.CropName, "ALL", StringComparison.OrdinalIgnoreCase))
            {
                var cn = query.CropName.Trim().ToLower();
                filtered = filtered.Where(x => x.CropName.ToLower().Contains(cn));
            }

            // Filter: Status (supports both normalized business states Pending/Accepted/Rejected and legacy statuses)
            if (!string.IsNullOrWhiteSpace(query.Status) && !string.Equals(query.Status, "ALL", StringComparison.OrdinalIgnoreCase))
            {
                var st = query.Status.Trim().ToLower();
                if (st == "pending")
                {
                    filtered = filtered.Where(x =>
                        string.Equals(x.Status, "Pending", StringComparison.OrdinalIgnoreCase) ||
                        string.Equals(x.Status, "Pending Confirmation", StringComparison.OrdinalIgnoreCase) ||
                        string.Equals(x.OtpStatus, "Pending", StringComparison.OrdinalIgnoreCase) ||
                        string.Equals(x.OtpStatus, "Pending OTP", StringComparison.OrdinalIgnoreCase));
                }
                else if (st == "accepted" || st == "confirmed" || st == "completed")
                {
                    filtered = filtered.Where(x =>
                        string.Equals(x.Status, "Accepted", StringComparison.OrdinalIgnoreCase) ||
                        string.Equals(x.Status, "Confirmed", StringComparison.OrdinalIgnoreCase) ||
                        string.Equals(x.Status, "Completed", StringComparison.OrdinalIgnoreCase) ||
                        string.Equals(x.OtpStatus, "Confirmed", StringComparison.OrdinalIgnoreCase) ||
                        string.Equals(x.OtpStatus, "Verified", StringComparison.OrdinalIgnoreCase));
                }
                else if (st == "rejected" || st == "cancelled")
                {
                    filtered = filtered.Where(x =>
                        string.Equals(x.Status, "Rejected", StringComparison.OrdinalIgnoreCase) ||
                        string.Equals(x.Status, "Cancelled", StringComparison.OrdinalIgnoreCase) ||
                        string.Equals(x.OtpStatus, "Rejected", StringComparison.OrdinalIgnoreCase));
                }
                else
                {
                    filtered = filtered.Where(x => x.Status.ToLower() == st || x.OtpStatus.ToLower() == st);
                }
            }

            // Filter: Date range
            if (query.StartDate.HasValue)
            {
                var start = query.StartDate.Value.Date;
                filtered = filtered.Where(x => x.SalesDate.Date >= start);
            }
            if (query.EndDate.HasValue)
            {
                var end = query.EndDate.Value.Date;
                filtered = filtered.Where(x => x.SalesDate.Date <= end);
            }

            // Search
            if (!string.IsNullOrWhiteSpace(query.Search))
            {
                var s = query.Search.Trim().ToLower();
                filtered = filtered.Where(x =>
                    x.SaleId.ToLower().Contains(s) ||
                    x.CustomerId.ToLower().Contains(s) ||
                    x.CustomerName.ToLower().Contains(s) ||
                    x.CropName.ToLower().Contains(s) ||
                    (x.UtrNumber != null && x.UtrNumber.ToLower().Contains(s)) ||
                    (x.Mobile != null && x.Mobile.Contains(s)));
            }

            var ordered = filtered
                .OrderByDescending(x => x.SalesDate)
                .ThenByDescending(x => x.Id)
                .ToList();

            var totalItems = ordered.Count;
            var page = query.Page <= 0 ? 1 : query.Page;
            var pageSize = query.PageSize <= 0 ? 1000 : query.PageSize;
            var items = ordered.Skip((page - 1) * pageSize).Take(pageSize).ToList();

            return new MiddlemanCustomerSalePageDto
            {
                Items = items,
                TotalItems = totalItems,
                Page = page,
                PageSize = pageSize,
            };
        }

        public async Task<MiddlemanCustomerSaleDto?> GetCustomerSaleByIdAsync(long middlemanId, string saleId)
        {
            var effectiveId = middlemanId;
            var sale = await _context.MiddlemanSales
                .AsNoTracking()
                .FirstOrDefaultAsync(x =>
                    x.MiddlemanId == effectiveId &&
                    x.BuyerType == "Customer" &&
                    (x.SaleCode == saleId || x.Id.ToString() == saleId));

            if (sale == null)
            {
                var cleanSaleId = saleId?.Trim() ?? string.Empty;
                var vpIncoming = await _context.VpSales
                    .AsNoTracking()
                    .Include(v => v.Items)
                    .FirstOrDefaultAsync(v =>
                        v.MiddlemanId == effectiveId &&
                        v.VendorId == 0 &&
                        v.OrderStatus != "Draft" &&
                        (v.SaleCode == cleanSaleId || v.OrderCode == cleanSaleId || v.Id.ToString() == cleanSaleId));
                if (vpIncoming == null) return null;
                var vpDto = MapVpSaleToCustomerDto(vpIncoming, effectiveId);
                await AttachCustomerPaymentUtrAsync(effectiveId, new[] { vpDto });
                return vpDto;
            }

            var dto = MapToSaleDto(sale);
            try
            {
                var vpSale = await _context.VpSales.AsNoTracking()
                    .FirstOrDefaultAsync(v => v.SaleCode == sale.SaleCode);
                if (vpSale != null)
                {
                    if (string.Equals(vpSale.OtpStatus, "Confirmed", StringComparison.OrdinalIgnoreCase) ||
                        string.Equals(vpSale.OtpStatus, "Verified", StringComparison.OrdinalIgnoreCase) ||
                        string.Equals(vpSale.OrderStatus, "Confirmed", StringComparison.OrdinalIgnoreCase) ||
                        string.Equals(vpSale.OrderStatus, "Accepted", StringComparison.OrdinalIgnoreCase))
                    {
                        dto.OtpStatus = "Confirmed";
                        dto.Status = "Completed";
                        dto.DecisionAt ??= vpSale.UpdatedAt;
                    }
                    else if (string.Equals(vpSale.OtpStatus, "Rejected", StringComparison.OrdinalIgnoreCase) ||
                             string.Equals(vpSale.OrderStatus, "Cancelled", StringComparison.OrdinalIgnoreCase) ||
                             string.Equals(vpSale.OrderStatus, "Rejected", StringComparison.OrdinalIgnoreCase))
                    {
                        dto.OtpStatus = "Rejected";
                        dto.Status = "Cancelled";
                        if (string.IsNullOrWhiteSpace(dto.RejectionReason) && !string.IsNullOrWhiteSpace(vpSale.CancelReason))
                        {
                            dto.RejectionReason = vpSale.CancelReason;
                        }
                        dto.DecisionAt ??= vpSale.UpdatedAt;
                    }
                }
            }
            catch { }

            var led = await _context.MiddlemanLedgers.AsNoTracking()
                .FirstOrDefaultAsync(l => l.TransactionId == sale.SaleCode);
            if (led != null)
            {
                dto.PaidAmount = led.SettledAmount;
                dto.OutstandingAmount = Math.Max(0, dto.FinalAmount - led.SettledAmount);
                dto.PaymentStatus = dto.OutstandingAmount <= 0 && dto.FinalAmount > 0
                    ? "Paid"
                    : (dto.PaidAmount > 0 ? "Partially Paid" : "Unpaid");
            }
            else
            {
                dto.PaidAmount = 0;
                dto.OutstandingAmount = dto.FinalAmount;
                dto.PaymentStatus = dto.FinalAmount > 0 ? "Unpaid" : "Paid";
            }

            if (string.Equals(dto.Status, "Rejected", StringComparison.OrdinalIgnoreCase) ||
                string.Equals(dto.Status, "Cancelled", StringComparison.OrdinalIgnoreCase) ||
                string.Equals(dto.OtpStatus, "Rejected", StringComparison.OrdinalIgnoreCase) ||
                string.Equals(dto.OtpStatus, "Cancelled", StringComparison.OrdinalIgnoreCase))
            {
                dto.OutstandingAmount = 0;
                dto.PaymentStatus = "Cancelled";
            }

            var pmts = await _context.MiddlemanPayments.AsNoTracking()
                .Where(p => p.TransactionId == sale.SaleCode)
                .OrderBy(p => p.PaymentDate)
                .ToListAsync();
            dto.PaymentHistory = pmts.Select(MapPaymentToDto).ToList();
            var latestRefPmt = pmts
                .OrderByDescending(p => p.PaymentDate)
                .ThenByDescending(p => p.Id)
                .FirstOrDefault(p => !string.IsNullOrWhiteSpace(p.ReferenceNo));
            if (latestRefPmt != null)
            {
                dto.UtrNumber = latestRefPmt.ReferenceNo!.Trim();
                dto.TransactionReference = dto.UtrNumber;
                dto.TransactionDate = latestRefPmt.PaymentDate;
                dto.PaymentMethod ??= latestRefPmt.PaymentMode;
            }

            await AttachCustomerPaymentUtrAsync(effectiveId, new[] { dto });
            return dto;
        }

        private async Task AttachCustomerPaymentUtrAsync(long middlemanId, IReadOnlyList<MiddlemanCustomerSaleDto> sales)
        {
            if (sales == null || sales.Count == 0) return;
            try
            {
                var saleIds = sales.Select(s => s.Id).Where(id => id > 0).Distinct().ToList();
                var saleCodes = sales
                    .Select(s => s.SaleId?.Trim())
                    .Where(c => !string.IsNullOrWhiteSpace(c))
                    .Select(c => c!)
                    .Distinct(StringComparer.OrdinalIgnoreCase)
                    .ToList();

                if (saleIds.Count == 0 && saleCodes.Count == 0) return;

                var cpRows = await _context.CustomerPayments
                    .AsNoTracking()
                    .Where(p => (p.SellerType == "Middleman" || p.SellerId == middlemanId)
                             && ((p.SaleId.HasValue && saleIds.Contains(p.SaleId.Value))
                                 || (p.OrderCode != null && saleCodes.Contains(p.OrderCode))))
                    .OrderByDescending(p => p.UpdatedAt)
                    .ThenByDescending(p => p.Id)
                    .Select(p => new
                    {
                        p.SaleId,
                        p.OrderCode,
                        p.LatestTransactionReference,
                        p.LatestTransactionDate,
                        p.PaymentMethod
                    })
                    .ToListAsync();

                var bySaleId = new Dictionary<long, (string Utr, DateTime? Date, string? Method)>();
                var byCode = new Dictionary<string, (string Utr, DateTime? Date, string? Method)>(StringComparer.OrdinalIgnoreCase);

                foreach (var row in cpRows)
                {
                    if (string.IsNullOrWhiteSpace(row.LatestTransactionReference)) continue;
                    var info = (row.LatestTransactionReference.Trim(), row.LatestTransactionDate, row.PaymentMethod);
                    if (row.SaleId.HasValue && !bySaleId.ContainsKey(row.SaleId.Value))
                        bySaleId[row.SaleId.Value] = info;
                    if (!string.IsNullOrWhiteSpace(row.OrderCode) && !byCode.ContainsKey(row.OrderCode.Trim()))
                        byCode[row.OrderCode.Trim()] = info;
                }

                foreach (var sale in sales)
                {
                    (string Utr, DateTime? Date, string? Method) matched = default;
                    bool found = bySaleId.TryGetValue(sale.Id, out matched)
                        || (!string.IsNullOrWhiteSpace(sale.SaleId) && byCode.TryGetValue(sale.SaleId.Trim(), out matched));

                    if (found && !string.IsNullOrWhiteSpace(matched.Utr))
                    {
                        sale.UtrNumber = matched.Utr;
                        sale.TransactionReference = matched.Utr;
                        sale.TransactionDate ??= matched.Date;
                        if (string.IsNullOrWhiteSpace(sale.PaymentMethod) && !string.IsNullOrWhiteSpace(matched.Method))
                        {
                            sale.PaymentMethod = matched.Method;
                        }
                    }
                }
            }
            catch
            {
                // Non-blocking enrichment
            }
        }

        public async Task<MiddlemanCustomerSaleDto> CreateCustomerSaleAsync(long middlemanId, CreateMiddlemanCustomerSaleRequest request)
        {
            if (!request.IsDraft)
            {
                var availableStock = await _inventoryService.GetAvailableStockForSaleAsync(
                    middlemanId, request.CropName, request.Variety, request.Unit);
                if (request.Quantity > availableStock)
                {
                    throw new InvalidOperationException(
                        $"Insufficient available stock for {request.CropName}. Available quantity: {availableStock}.");
                }
            }

            // Resolve Customer from both offline MiddlemanCustomers and Portal Customers
            var offlineCust = !string.IsNullOrWhiteSpace(request.CustomerId)
                ? await _context.MiddlemanCustomers.FirstOrDefaultAsync(c =>
                    c.MiddlemanId == middlemanId &&
                    (c.CustomerId == request.CustomerId.Trim() || c.Id.ToString() == request.CustomerId.Trim()))
                : null;

            var (portalUser, portalProfile) = await ResolvePortalCustomerAsync(
                request.CustomerId,
                !string.IsNullOrWhiteSpace(request.Mobile) ? request.Mobile : offlineCust?.Mobile);

            var buyerCode = !string.IsNullOrWhiteSpace(request.CustomerId)
                ? request.CustomerId.Trim()
                : (portalUser?.Customer?.CustomerCode ?? offlineCust?.CustomerId ?? "CUS-0001");
            var buyerName = !string.IsNullOrWhiteSpace(request.CustomerName)
                ? request.CustomerName.Trim()
                : (portalUser?.FullName ?? offlineCust?.Name ?? "Direct Customer");
            var buyerMobile = !string.IsNullOrWhiteSpace(request.Mobile)
                ? request.Mobile.Trim()
                : (portalUser?.Mobile ?? offlineCust?.Mobile);
            var deliveryAddr = !string.IsNullOrWhiteSpace(request.DeliveryAddress)
                ? request.DeliveryAddress.Trim()
                : (portalProfile?.Address ?? offlineCust?.Address);

            var saleCode = $"CUS-SAL-{Random.Shared.Next(1000, 9999)}";
            while (await _context.MiddlemanSales.AnyAsync(s => s.SaleCode == saleCode) ||
                   await _context.VpSales.AnyAsync(s => s.SaleCode == saleCode || s.OrderCode == saleCode))
            {
                saleCode = $"CUS-SAL-{Random.Shared.Next(1000, 9999)}";
            }

            var status = request.IsDraft ? "Draft" : "Pending Confirmation";
            var otpStatus = request.IsDraft ? "Draft" : "Pending";

            var subtotal = request.Subtotal > 0 ? request.Subtotal : Math.Round(request.Quantity * request.Rate, 2);
            var totalAmount = request.FinalAmount > 0 ? request.FinalAmount : (subtotal + request.DeliveryCharges);

            var sale = new MiddlemanSale
            {
                MiddlemanId = middlemanId,
                SaleCode = saleCode,
                BuyerType = "Customer",
                BuyerId = buyerCode,
                BuyerName = buyerName,
                BuyerMobile = buyerMobile,
                CropName = request.CropName.Trim(),
                Variety = !string.IsNullOrWhiteSpace(request.Variety) ? request.Variety.Trim() : "Standard",
                QualityGrade = !string.IsNullOrWhiteSpace(request.QualityGrade) ? request.QualityGrade.Trim() : "Grade A",
                Quantity = request.Quantity,
                Unit = !string.IsNullOrWhiteSpace(request.Unit) ? request.Unit.Trim() : "Quintal",
                PricePerUnit = request.Rate,
                Subtotal = subtotal,
                DeliveryCharges = request.DeliveryCharges,
                DeliveryAddress = deliveryAddr,
                TotalAmount = totalAmount,
                SaleDate = request.SalesDate ?? DateTime.UtcNow,
                ExpectedPaymentDate = request.ExpectedPaymentDate,
                ExpectedDeliveryDate = request.ExpectedDeliveryDate,
                Status = status,
                OtpStatus = otpStatus,
                Notes = request.Notes?.Trim(),
                CreatedAt = DateTime.UtcNow,
                UpdatedAt = DateTime.UtcNow,
            };

            _context.MiddlemanSales.Add(sale);

            if (!request.IsDraft)
            {
                await FinalizeCustomerSaleSideEffectsAsync(middlemanId, sale, offlineCust, portalUser, portalProfile);
            }
            else
            {
                await _context.SaveChangesAsync();
            }

            return MapToSaleDto(sale);
        }

        public async Task<MiddlemanCustomerSaleDto?> UpdateCustomerSaleAsync(long middlemanId, string saleId, CreateMiddlemanCustomerSaleRequest request)
        {
            var existing = await _context.MiddlemanSales
                .FirstOrDefaultAsync(x => x.MiddlemanId == middlemanId &&
                                          x.BuyerType == "Customer" &&
                                          (x.SaleCode == saleId || x.Id.ToString() == saleId));
            if (existing == null) return null;

            if (!request.IsDraft)
            {
                var availableStock = await _inventoryService.GetAvailableStockForSaleAsync(
                    middlemanId, request.CropName, request.Variety, request.Unit);
                if (request.Quantity > availableStock)
                {
                    throw new InvalidOperationException(
                        $"Insufficient available stock for {request.CropName}. Available quantity: {availableStock}.");
                }
            }

            var offlineCust = !string.IsNullOrWhiteSpace(request.CustomerId)
                ? await _context.MiddlemanCustomers.FirstOrDefaultAsync(c =>
                    c.MiddlemanId == middlemanId &&
                    (c.CustomerId == request.CustomerId.Trim() || c.Id.ToString() == request.CustomerId.Trim()))
                : null;

            var (portalUser, portalProfile) = await ResolvePortalCustomerAsync(
                request.CustomerId,
                !string.IsNullOrWhiteSpace(request.Mobile) ? request.Mobile : offlineCust?.Mobile);

            var buyerCode = !string.IsNullOrWhiteSpace(request.CustomerId)
                ? request.CustomerId.Trim()
                : (portalUser?.Customer?.CustomerCode ?? offlineCust?.CustomerId ?? "CUS-0001");
            var buyerName = !string.IsNullOrWhiteSpace(request.CustomerName)
                ? request.CustomerName.Trim()
                : (portalUser?.FullName ?? offlineCust?.Name ?? "Direct Customer");
            var buyerMobile = !string.IsNullOrWhiteSpace(request.Mobile)
                ? request.Mobile.Trim()
                : (portalUser?.Mobile ?? offlineCust?.Mobile);
            var deliveryAddr = !string.IsNullOrWhiteSpace(request.DeliveryAddress)
                ? request.DeliveryAddress.Trim()
                : (portalProfile?.Address ?? offlineCust?.Address);

            var subtotal = request.Subtotal > 0 ? request.Subtotal : Math.Round(request.Quantity * request.Rate, 2);
            var totalAmount = request.FinalAmount > 0 ? request.FinalAmount : (subtotal + request.DeliveryCharges);
            var status = request.IsDraft ? "Draft" : "Pending Confirmation";
            var otpStatus = request.IsDraft ? "Draft" : "Pending";

            await MiddlemanSpHelper.ExecuteSpNonQueryAsync(
                _context,
                "sp_Middleman_UpdateDraftCustomerSale",
                ("p_middleman_id", middlemanId),
                ("p_sale_id", saleId),
                ("p_buyer_id", buyerCode),
                ("p_buyer_name", buyerName),
                ("p_buyer_mobile", string.IsNullOrWhiteSpace(buyerMobile) ? DBNull.Value : buyerMobile),
                ("p_crop_name", request.CropName?.Trim() ?? string.Empty),
                ("p_variety", !string.IsNullOrWhiteSpace(request.Variety) ? request.Variety.Trim() : "Standard"),
                ("p_quality_grade", !string.IsNullOrWhiteSpace(request.QualityGrade) ? request.QualityGrade.Trim() : "Grade A"),
                ("p_quantity", request.Quantity),
                ("p_unit", !string.IsNullOrWhiteSpace(request.Unit) ? request.Unit.Trim() : "Quintal"),
                ("p_rate", request.Rate),
                ("p_subtotal", subtotal),
                ("p_delivery_charges", request.DeliveryCharges),
                ("p_delivery_address", string.IsNullOrWhiteSpace(deliveryAddr) ? DBNull.Value : deliveryAddr),
                ("p_total", totalAmount),
                ("p_sale_date", request.SalesDate ?? existing.SaleDate),
                ("p_expected_payment_date", request.ExpectedPaymentDate),
                ("p_expected_delivery_date", request.ExpectedDeliveryDate),
                ("p_status", status),
                ("p_otp_status", otpStatus),
                ("p_notes", string.IsNullOrWhiteSpace(request.Notes) ? DBNull.Value : request.Notes.Trim()));

            await _context.Entry(existing).ReloadAsync();

            if (!request.IsDraft)
            {
                await FinalizeCustomerSaleSideEffectsAsync(middlemanId, existing, offlineCust, portalUser, portalProfile);
            }

            return MapToSaleDto(existing);
        }

        public async Task<bool> DeleteCustomerSaleAsync(long middlemanId, string saleId)
        {
            await MiddlemanSpHelper.ExecuteSpNonQueryAsync(
                _context,
                "sp_Middleman_DeleteDraftCustomerSale",
                ("p_middleman_id", middlemanId),
                ("p_sale_id", saleId?.Trim() ?? string.Empty));
            return true;
        }

        private async Task FinalizeCustomerSaleSideEffectsAsync(
            long middlemanId,
            MiddlemanSale sale,
            MiddlemanCustomer? offlineCust,
            User? portalUser,
            CustomerProfileEntity? portalProfile)
        {
            if (offlineCust != null)
            {
                offlineCust.TotalPurchases += 1;
                offlineCust.TotalPurchaseValue += sale.TotalAmount;
                offlineCust.OutstandingReceivables += sale.TotalAmount;
                offlineCust.UpdatedAt = DateTime.UtcNow;
            }

            var ledgerCode = $"LED-{DateTime.UtcNow:yyyyMMdd}-{Random.Shared.Next(1000, 9999)}";
            var ledgerEntry = new MiddlemanLedger
            {
                MiddlemanId = sale.MiddlemanId,
                LedgerCode = ledgerCode,
                Date = sale.SaleDate,
                TransactionId = sale.SaleCode,
                Category = "Customer Sale",
                Description = $"Sale: {sale.Quantity} {sale.Unit} of {sale.CropName} to {sale.BuyerName}",
                PartyId = sale.BuyerId,
                PartyName = sale.BuyerName,
                PartyCategory = "Customer",
                Debit = sale.TotalAmount,
                Credit = 0m,
                ProcessingExpenses = sale.DeliveryCharges,
                ExpectedPaymentDate = sale.ExpectedPaymentDate,
                Status = "Unpaid",
                SettledAmount = 0m,
                OutstandingAmount = sale.TotalAmount,
                CreatedAt = DateTime.UtcNow,
                UpdatedAt = DateTime.UtcNow
            };
            _context.MiddlemanLedgers.Add(ledgerEntry);
            await _context.SaveChangesAsync();

            var confId = $"CONF-C-{sale.Id:D4}";
            var otpCode = "488031";
            var expiryDate = DateTime.UtcNow.AddHours(48);
            var conf = new MiddlemanConfirmation
            {
                MiddlemanId = sale.MiddlemanId,
                ConfirmationCode = confId,
                TransactionId = sale.SaleCode,
                TransactionType = "Customer Sale",
                PartyType = "Customer",
                PartyId = sale.BuyerId,
                PartyName = sale.BuyerName,
                PartyMobile = sale.BuyerMobile,
                Crop = sale.CropName,
                Variety = sale.Variety,
                Quantity = sale.Quantity,
                Unit = sale.Unit,
                PricePerUnit = sale.PricePerUnit,
                TransactionAmount = sale.TotalAmount,
                OtpStatus = "Pending",
                OtpCode = otpCode,
                RequestDate = DateTime.UtcNow,
                ExpiryDate = expiryDate,
                Notes = sale.Notes,
                CreatedAt = DateTime.UtcNow,
                UpdatedAt = DateTime.UtcNow,
            };
            _context.MiddlemanConfirmations.Add(conf);
            await _context.SaveChangesAsync();

            if (portalUser != null)
            {
                try
                {
                    bool vpExists = await _context.VpSales.AsNoTracking()
                        .AnyAsync(v => v.SaleCode == sale.SaleCode);
                    if (!vpExists)
                    {
                        var now = DateTime.UtcNow;
                        var mmBizName = await ResolveMiddlemanBusinessNameAsync(middlemanId);
                        var portalCustomerCode = portalUser.Customer?.CustomerCode ?? $"CUST-2026-{portalUser.Id:D4}";

                        var vpSale = new VpSale
                        {
                            VendorId = 0,
                            MiddlemanId = middlemanId,
                            SaleCode = sale.SaleCode,
                            OrderCode = sale.SaleCode,
                            CustomerUserId = portalUser.Id,
                            CustomerCode = portalCustomerCode,
                            CustomerName = sale.BuyerName,
                            BusinessName = mmBizName,
                            CustomerMobile = sale.BuyerMobile,
                            CustomerEmail = portalUser.Email,
                            CustomerDistrict = portalProfile?.District ?? offlineCust?.District,
                            CustomerState = portalProfile?.State ?? offlineCust?.State ?? "Andhra Pradesh",
                            DeliveryAddress = sale.DeliveryAddress,
                            ItemsSubtotal = sale.Subtotal,
                            DiscountAmount = 0m,
                            TaxAmount = 0m,
                            DeliveryCharges = sale.DeliveryCharges,
                            OtherCharges = 0m,
                            TotalAmount = sale.TotalAmount,
                            AmountReceived = 0m,
                            SaleDate = sale.SaleDate.Date,
                            ExpectedDeliveryDate = sale.ExpectedDeliveryDate?.Date,
                            ExpectedPaymentDate = sale.ExpectedPaymentDate?.Date,
                            PaymentTerms = "On Delivery",
                            Notes = string.IsNullOrWhiteSpace(sale.Notes)
                                ? $"Middleman Sale by {mmBizName}"
                                : sale.Notes,
                            OtpStatus = "Pending",
                            PaymentStatus = "Unpaid",
                            OrderStatus = "Pending",
                            CreatedAt = now,
                            UpdatedAt = now
                        };
                        _context.VpSales.Add(vpSale);
                        await _context.SaveChangesAsync();

                        _context.VpSaleItems.Add(new VpSaleItem
                        {
                            SaleId = vpSale.Id,
                            FinishedBatchId = 0,
                            ProductName = sale.CropName,
                            BatchCode = string.IsNullOrWhiteSpace(sale.Variety) ? "Standard" : sale.Variety,
                            ProcessingBatchRef = sale.SaleCode,
                            Quantity = sale.Quantity,
                            Unit = sale.Unit,
                            PricePerUnit = sale.PricePerUnit,
                            CostPerUnit = 0m,
                            LineTotal = sale.Subtotal
                        });

                        _context.VpOtpConfirmations.Add(new VpOtpConfirmation
                        {
                            VendorId = 0,
                            ConfirmationCode = confId,
                            TransactionCode = sale.SaleCode,
                            PartyCategory = "Customer",
                            PartyName = sale.BuyerName,
                            PartyCode = portalCustomerCode,
                            Mobile = sale.BuyerMobile,
                            TransactionType = "Sale",
                            Product = sale.CropName,
                            Quantity = sale.Quantity,
                            Unit = sale.Unit,
                            Amount = sale.TotalAmount,
                            OtpHash = AgriPurchaseBilling.Application.Security.OtpSecurityHelper.HashSaltedSha256Otp(otpCode),
                            OtpStatus = "Pending",
                            Attempts = 0,
                            SentAt = now,
                            ExpiresAt = expiryDate,
                            SaleId = vpSale.Id,
                            CreatedAt = now,
                            UpdatedAt = now
                        });

                        await _context.SaveChangesAsync();
                    }
                }
                catch { }
            }
        }

        private async Task EnsureCustomerSeedDataAsync(long middlemanId)
        {
            var hasAny = await _context.MiddlemanCustomers.AnyAsync();
            if (!hasAny)
            {
                _context.MiddlemanCustomers.AddRange(new List<MiddlemanCustomer>
                {
                    new MiddlemanCustomer
                    {
                        MiddlemanId = middlemanId,
                        CustomerId = "CUS-0001",
                        Name = "Raju Kirana & Agro Stores",
                        Mobile = "9849556677",
                        Email = "raju.kirana@gmail.com",
                        Address = "Shop No 14, Gandhi Chowk, Tenali",
                        District = "Guntur",
                        State = "Andhra Pradesh",
                        PinCode = "522201",
                        TotalPurchases = 5,
                        TotalPurchaseValue = 320000.00m,
                        OutstandingReceivables = 35000.00m,
                        Status = "Active",
                        Notes = "Regular retail store buyer for milled rice and whole spices.",
                        CreatedAt = DateTime.UtcNow,
                        UpdatedAt = DateTime.UtcNow,
                    },
                    new MiddlemanCustomer
                    {
                        MiddlemanId = middlemanId,
                        CustomerId = "CUS-0002",
                        Name = "Balaji Grain & Oil Mart",
                        Mobile = "9440667788",
                        Email = null,
                        Address = "Near Old Bus Stand, Vijayawada",
                        District = "NTR (Krishna)",
                        State = "Andhra Pradesh",
                        PinCode = "520001",
                        TotalPurchases = 4,
                        TotalPurchaseValue = 285000.00m,
                        OutstandingReceivables = 0.00m,
                        Status = "Active",
                        Notes = "Groundnut pod and seed buyer.",
                        CreatedAt = DateTime.UtcNow,
                        UpdatedAt = DateTime.UtcNow,
                    },
                    new MiddlemanCustomer
                    {
                        MiddlemanId = middlemanId,
                        CustomerId = "CUS-0003",
                        Name = "Sai Ram Cattle & Poultry Feeds",
                        Mobile = "9989778899",
                        Email = "sairamfeeds@yahoo.com",
                        Address = "Ring Road, Miryalaguda",
                        District = "Nalgonda",
                        State = "Telangana",
                        PinCode = "508207",
                        TotalPurchases = 3,
                        TotalPurchaseValue = 195000.00m,
                        OutstandingReceivables = 45000.00m,
                        Status = "Active",
                        Notes = "Procures broken rice and feed maize.",
                        CreatedAt = DateTime.UtcNow,
                        UpdatedAt = DateTime.UtcNow,
                    },
                    new MiddlemanCustomer
                    {
                        MiddlemanId = middlemanId,
                        CustomerId = "CUS-0004",
                        Name = "Kisan Seed Stores & Organics",
                        Mobile = "9701889900",
                        Email = null,
                        Address = "Station Road, Khammam",
                        District = "Khammam",
                        State = "Telangana",
                        PinCode = "507001",
                        TotalPurchases = 2,
                        TotalPurchaseValue = 140000.00m,
                        OutstandingReceivables = 20000.00m,
                        Status = "Active",
                        Notes = "Buys graded wheat and certified grain lots.",
                        CreatedAt = DateTime.UtcNow,
                        UpdatedAt = DateTime.UtcNow,
                    }
                });
                await _context.SaveChangesAsync();
            }
        }

        private static MiddlemanCustomerDto MapToCustomerDto(MiddlemanCustomer entity)
        {
            return new MiddlemanCustomerDto
            {
                Id = entity.Id,
                MiddlemanId = entity.MiddlemanId,
                CustomerId = entity.CustomerId,
                Name = entity.Name,
                Mobile = entity.Mobile,
                Email = entity.Email,
                Address = entity.Address,
                District = entity.District,
                State = entity.State,
                PinCode = entity.PinCode,
                TotalPurchases = entity.TotalPurchases,
                TotalPurchaseValue = entity.TotalPurchaseValue,
                OutstandingReceivables = entity.OutstandingReceivables,
                Status = entity.Status,
                Notes = entity.Notes,
                CreatedAt = entity.CreatedAt,
                UpdatedAt = entity.UpdatedAt,
            };
        }

        private static MiddlemanCustomerSaleDto MapToSaleDto(MiddlemanSale entity)
        {
            return new MiddlemanCustomerSaleDto
            {
                Id = entity.Id,
                MiddlemanId = entity.MiddlemanId,
                SaleId = entity.SaleCode,
                CustomerId = entity.BuyerId,
                CustomerName = entity.BuyerName,
                Mobile = entity.BuyerMobile,
                CropName = entity.CropName,
                Variety = entity.Variety,
                QualityGrade = entity.QualityGrade ?? "Grade A",
                Quantity = entity.Quantity,
                Unit = entity.Unit,
                Rate = entity.PricePerUnit,
                Subtotal = entity.Subtotal,
                DeliveryCharges = entity.DeliveryCharges,
                DeliveryAddress = entity.DeliveryAddress,
                FinalAmount = entity.TotalAmount,
                SalesDate = entity.SaleDate,
                ExpectedPaymentDate = entity.ExpectedPaymentDate,
                ExpectedDeliveryDate = entity.ExpectedDeliveryDate,
                Status = entity.Status,
                OtpStatus = entity.OtpStatus,
                ConfirmationDate = entity.ConfirmationDate,
                OrderSource = string.IsNullOrWhiteSpace(entity.OrderSource) ? "Middleman Portal" : entity.OrderSource,
                RejectionReason = entity.RejectionReason,
                DecisionAt = entity.DecisionAt,
                DecisionByUserId = entity.DecisionByUserId,
                Notes = entity.Notes,
                CreatedAt = entity.CreatedAt,
                UpdatedAt = entity.UpdatedAt,
            };
        }

        private static MiddlemanPaymentDto MapPaymentToDto(MiddlemanPayment p)
        {
            return new MiddlemanPaymentDto
            {
                Id = p.Id,
                PaymentCode = p.PaymentCode,
                LedgerId = p.LedgerId,
                TransactionId = p.TransactionId,
                PartyCategory = p.PartyCategory,
                PartyId = p.PartyId,
                PartyName = p.PartyName,
                PaymentDirection = p.PaymentDirection,
                OriginalAmount = p.OriginalAmount,
                PaymentAmount = p.PaymentAmount,
                TotalPaidAfter = p.TotalPaidAfter,
                BalanceAfter = p.BalanceAfter,
                PaymentMode = p.PaymentMode,
                ReferenceNo = p.ReferenceNo,
                Status = p.Status,
                Notes = p.Notes,
                PaymentDate = p.PaymentDate.ToString("yyyy-MM-dd HH:mm")
            };
        }
    }
}
