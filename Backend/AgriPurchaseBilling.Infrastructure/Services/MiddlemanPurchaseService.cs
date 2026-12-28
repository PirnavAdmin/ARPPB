using System;
using System.Collections.Generic;
using System.Data;
using System.Linq;
using System.Threading.Tasks;
using AgriPurchaseBilling.Application.DTOs;
using AgriPurchaseBilling.Application.Interfaces;
using AgriPurchaseBilling.Domain.Entities;
using AgriPurchaseBilling.Infrastructure.Data;
using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.Storage;

namespace AgriPurchaseBilling.Infrastructure.Services
{
    public class MiddlemanPurchaseService : IMiddlemanPurchaseService
    {
        private readonly AppDbContext _context;

        public MiddlemanPurchaseService(AppDbContext context)
        {
            _context = context;
        }

        private static string NormalizeMobile(string? mobile)
        {
            if (string.IsNullOrWhiteSpace(mobile)) return string.Empty;
            var digits = new string(mobile.Where(char.IsDigit).ToArray());
            return digits.Length > 10 ? digits[^10..] : digits;
        }

        private async Task<(string Name, string Mobile, HashSet<string> Mobiles)> ResolveMiddlemanIdentityAsync(long middlemanId)
        {
            var mobiles = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            string name = "Registered Middleman";
            string primaryMobile = string.Empty;

            var profile = await _context.MiddlemanProfiles
                .AsNoTracking()
                .Where(p => p.UserId == middlemanId || p.Id == middlemanId)
                .Select(p => new { p.RegisteredBusinessName, p.OwnerName, p.Mobile })
                .FirstOrDefaultAsync();
            if (profile != null)
            {
                if (!string.IsNullOrWhiteSpace(profile.RegisteredBusinessName)) name = profile.RegisteredBusinessName;
                else if (!string.IsNullOrWhiteSpace(profile.OwnerName)) name = profile.OwnerName;
                if (!string.IsNullOrWhiteSpace(profile.Mobile))
                {
                    primaryMobile = profile.Mobile.Trim();
                    var norm = NormalizeMobile(profile.Mobile);
                    if (!string.IsNullOrEmpty(norm)) mobiles.Add(norm);
                }
            }

            var user = await _context.Users
                .AsNoTracking()
                .Where(u => u.Id == middlemanId)
                .Select(u => new { u.FullName, u.Mobile })
                .FirstOrDefaultAsync();
            if (user != null)
            {
                if (name == "Registered Middleman" && !string.IsNullOrWhiteSpace(user.FullName)) name = user.FullName;
                if (!string.IsNullOrWhiteSpace(user.Mobile))
                {
                    if (string.IsNullOrEmpty(primaryMobile)) primaryMobile = user.Mobile.Trim();
                    var norm = NormalizeMobile(user.Mobile);
                    if (!string.IsNullOrEmpty(norm)) mobiles.Add(norm);
                }
            }

            return (name, primaryMobile, mobiles);
        }

        private async Task<Farmer?> ResolvePortalFarmerAsync(string? farmerId, string? farmerMobile)
        {
            var cleanId = farmerId?.Trim() ?? string.Empty;
            var normMobile = NormalizeMobile(farmerMobile);

            if (!string.IsNullOrEmpty(cleanId))
            {
                if (long.TryParse(cleanId, out var numericId))
                {
                    var byNum = await _context.Farmers
                        .AsNoTracking()
                        .Include(f => f.User)
                        .FirstOrDefaultAsync(f => f.UserId == numericId || f.Id == numericId || f.FarmerCode == cleanId);
                    if (byNum != null) return byNum;
                }
                else
                {
                    var byCode = await _context.Farmers
                        .AsNoTracking()
                        .Include(f => f.User)
                        .FirstOrDefaultAsync(f => f.FarmerCode == cleanId);
                    if (byCode != null) return byCode;
                }
            }

            if (!string.IsNullOrEmpty(normMobile))
            {
                var allFarmers = await _context.Farmers
                    .AsNoTracking()
                    .Include(f => f.User)
                    .ToListAsync();
                return allFarmers.FirstOrDefault(f =>
                    NormalizeMobile(f.Mobile) == normMobile ||
                    NormalizeMobile(f.User?.Mobile) == normMobile);
            }

            return null;
        }

        public async Task<MiddlemanPurchasePageDto> GetPurchasesAsync(long middlemanId, MiddlemanPurchaseQueryDto query)
        {
            var effectiveId = middlemanId;
            var middlemanItems = await _context.MiddlemanPurchases
                .AsNoTracking()
                .Where(x => x.MiddlemanId == effectiveId)
                .OrderByDescending(x => x.PurchaseDate)
                .ThenByDescending(x => x.Id)
                .ToListAsync();

            var purchaseCodes = middlemanItems.Select(x => x.PurchaseCode).ToList();
            var purchaseCodeSet = new HashSet<string>(purchaseCodes, StringComparer.OrdinalIgnoreCase);

            var ledgerMap = new Dictionary<string, decimal>(StringComparer.OrdinalIgnoreCase);
            var paymentMap = new Dictionary<string, List<MiddlemanPayment>>(StringComparer.OrdinalIgnoreCase);
            var mmMobiles = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            var farmerSalesByCode = new Dictionary<string, (long Id, long FarmerId, string SaleCode, string? BuyerMobile, string CropName, string? CropVariety, string? QualityGrade, decimal QuantityDispatched, string Unit, decimal SellingRate, decimal TotalRevenue, DateTime ConfirmedAt, DateTime? ExpectedPaymentDate, string? PickupLocation, string? Notes, string? PaymentStatus, DateTime CreatedAt, DateTime UpdatedAt)>(StringComparer.OrdinalIgnoreCase);
            var farmerSellByCode = new Dictionary<string, (long Id, long FarmerId, string SaleCode, string? BuyerMobile, string CropName, string? CropVariety, string? QualityGrade, decimal SellingQuantity, string Unit, decimal PricePerUnit, decimal TotalAmount, string? PickupLocation, DateTime? ExpectedPickupDate, string OtpStatus, string? Notes, DateTime CreatedAt, DateTime UpdatedAt)>(StringComparer.OrdinalIgnoreCase);
            var farmerInfoMap = new Dictionary<long, (string? FarmerCode, string? FarmName, string? Mobile, string? UserFullName, string? UserMobile)>();

            // Single multi-result-set SQL round-trip for ledgers, payments, middleman mobiles, and cross-portal farmer sales + farmer info
            try
            {
                var conn = _context.Database.GetDbConnection();
                bool openedHere = conn.State != ConnectionState.Open;
                if (openedHere) await conn.OpenAsync();
                try
                {
                    await using var cmd = conn.CreateCommand();
                    cmd.Transaction = _context.Database.CurrentTransaction?.GetDbTransaction();
                    cmd.CommandText = @"
                        SELECT transaction_id, settled_amount
                        FROM middleman_ledger
                        WHERE middleman_id = @mid AND transaction_id IS NOT NULL AND transaction_id <> '';

                        SELECT id, middleman_id, payment_code, ledger_id, transaction_id, party_category, party_id, party_name,
                               payment_direction, original_amount, payment_amount, total_paid_after, balance_after,
                               payment_mode, reference_no, status, notes, payment_date, created_at, updated_at
                        FROM middleman_payments
                        WHERE middleman_id = @mid
                        ORDER BY payment_date ASC;

                        SELECT Mobile FROM MiddlemanProfiles WHERE UserId = @mid OR Id = @mid;

                        SELECT Mobile FROM Users WHERE Id = @mid;

                        SELECT s.id, s.farmer_id, s.sale_code, s.buyer_mobile, s.crop_name, s.crop_variety, s.quality_grade,
                               s.quantity_dispatched, s.unit, s.selling_rate, s.total_revenue, s.confirmed_at,
                               s.expected_payment_date, s.pickup_location, s.notes, s.payment_status, s.created_at, s.updated_at,
                               f.FarmerCode, f.FarmName, f.Mobile, u.FullName, u.Mobile
                        FROM farmer_my_sales s
                        LEFT JOIN Farmers f ON f.Id = s.farmer_id
                        LEFT JOIN Users u ON u.Id = f.UserId
                        WHERE s.is_active = 1 AND s.buyer_category = 'Middleman';

                        SELECT s.id, s.farmer_id, s.sale_code, s.buyer_mobile, s.crop_name, s.crop_variety, s.quality_grade,
                               s.selling_quantity, s.unit, s.price_per_unit, s.total_amount, s.pickup_location,
                               s.expected_pickup_date, s.otp_status, s.notes, s.created_at, s.updated_at,
                               f.FarmerCode, f.FarmName, f.Mobile, u.FullName, u.Mobile
                        FROM farmer_sell_products s
                        LEFT JOIN Farmers f ON f.Id = s.farmer_id
                        LEFT JOIN Users u ON u.Id = f.UserId
                        WHERE s.is_active = 1 AND s.buyer_category = 'Middleman';";
                    var pMid = cmd.CreateParameter();
                    pMid.ParameterName = "@mid";
                    pMid.Value = effectiveId;
                    cmd.Parameters.Add(pMid);

                    await using var r = await cmd.ExecuteReaderAsync();

                    // Result set 1: middleman_ledger
                    while (await r.ReadAsync())
                    {
                        var txnId = r.IsDBNull(0) ? null : r.GetString(0).Trim();
                        if (!string.IsNullOrEmpty(txnId) && purchaseCodeSet.Contains(txnId) && !ledgerMap.ContainsKey(txnId))
                        {
                            ledgerMap[txnId] = r.IsDBNull(1) ? 0m : r.GetDecimal(1);
                        }
                    }

                    // Result set 2: middleman_payments
                    if (await r.NextResultAsync())
                    {
                        while (await r.ReadAsync())
                        {
                            var txnId = r.IsDBNull(4) ? string.Empty : r.GetString(4).Trim();
                            if (string.IsNullOrEmpty(txnId) || !purchaseCodeSet.Contains(txnId)) continue;
                            if (!paymentMap.TryGetValue(txnId, out var list))
                            {
                                list = new List<MiddlemanPayment>();
                                paymentMap[txnId] = list;
                            }
                            list.Add(new MiddlemanPayment
                            {
                                Id = r.GetInt64(0),
                                MiddlemanId = r.GetInt64(1),
                                PaymentCode = r.IsDBNull(2) ? string.Empty : r.GetString(2),
                                LedgerId = r.IsDBNull(3) ? null : r.GetInt64(3),
                                TransactionId = txnId,
                                PartyCategory = r.IsDBNull(5) ? string.Empty : r.GetString(5),
                                PartyId = r.IsDBNull(6) ? null : r.GetString(6),
                                PartyName = r.IsDBNull(7) ? string.Empty : r.GetString(7),
                                PaymentDirection = r.IsDBNull(8) ? "Paid" : r.GetString(8),
                                OriginalAmount = r.IsDBNull(9) ? 0m : r.GetDecimal(9),
                                PaymentAmount = r.IsDBNull(10) ? 0m : r.GetDecimal(10),
                                TotalPaidAfter = r.IsDBNull(11) ? 0m : r.GetDecimal(11),
                                BalanceAfter = r.IsDBNull(12) ? 0m : r.GetDecimal(12),
                                PaymentMode = r.IsDBNull(13) ? "NEFT / RTGS" : r.GetString(13),
                                ReferenceNo = r.IsDBNull(14) ? null : r.GetString(14),
                                Status = r.IsDBNull(15) ? "Successful" : r.GetString(15),
                                Notes = r.IsDBNull(16) ? null : r.GetString(16),
                                PaymentDate = r.IsDBNull(17) ? DateTime.UtcNow : r.GetDateTime(17),
                                CreatedAt = r.IsDBNull(18) ? DateTime.UtcNow : r.GetDateTime(18),
                                UpdatedAt = r.IsDBNull(19) ? DateTime.UtcNow : r.GetDateTime(19)
                            });
                        }
                    }

                    // Result set 3a: middleman mobiles from MiddlemanProfiles
                    if (await r.NextResultAsync())
                    {
                        while (await r.ReadAsync())
                        {
                            var norm = NormalizeMobile(r.IsDBNull(0) ? null : r.GetString(0));
                            if (!string.IsNullOrEmpty(norm)) mmMobiles.Add(norm);
                        }
                    }

                    // Result set 3b: middleman mobiles from Users
                    if (await r.NextResultAsync())
                    {
                        while (await r.ReadAsync())
                        {
                            var norm = NormalizeMobile(r.IsDBNull(0) ? null : r.GetString(0));
                            if (!string.IsNullOrEmpty(norm)) mmMobiles.Add(norm);
                        }
                    }

                    // Result set 4: farmer_my_sales + farmer info
                    if (await r.NextResultAsync())
                    {
                        while (await r.ReadAsync())
                        {
                            if (mmMobiles.Count == 0 && purchaseCodeSet.Count == 0) continue;
                            var saleCode = r.IsDBNull(2) ? string.Empty : r.GetString(2);
                            var key = saleCode.Trim();
                            var buyerMob = r.IsDBNull(3) ? null : r.GetString(3);
                            if (purchaseCodeSet.Contains(key) || mmMobiles.Contains(NormalizeMobile(buyerMob)))
                            {
                                var fId = r.GetInt64(1);
                                farmerSalesByCode[key] = (
                                    r.GetInt64(0),
                                    fId,
                                    saleCode,
                                    buyerMob,
                                    r.IsDBNull(4) ? string.Empty : r.GetString(4),
                                    r.IsDBNull(5) ? null : r.GetString(5),
                                    r.IsDBNull(6) ? null : r.GetString(6),
                                    r.IsDBNull(7) ? 0m : r.GetDecimal(7),
                                    r.IsDBNull(8) ? "Quintal" : r.GetString(8),
                                    r.IsDBNull(9) ? 0m : r.GetDecimal(9),
                                    r.IsDBNull(10) ? 0m : r.GetDecimal(10),
                                    r.IsDBNull(11) ? DateTime.UtcNow : r.GetDateTime(11),
                                    r.IsDBNull(12) ? (DateTime?)null : r.GetDateTime(12),
                                    r.IsDBNull(13) ? null : r.GetString(13),
                                    r.IsDBNull(14) ? null : r.GetString(14),
                                    r.IsDBNull(15) ? null : r.GetString(15),
                                    r.IsDBNull(16) ? DateTime.UtcNow : r.GetDateTime(16),
                                    r.IsDBNull(17) ? DateTime.UtcNow : r.GetDateTime(17)
                                );
                                if (!farmerInfoMap.ContainsKey(fId))
                                {
                                    farmerInfoMap[fId] = (
                                        r.IsDBNull(18) ? null : r.GetString(18),
                                        r.IsDBNull(19) ? null : r.GetString(19),
                                        r.IsDBNull(20) ? null : r.GetString(20),
                                        r.IsDBNull(21) ? null : r.GetString(21),
                                        r.IsDBNull(22) ? null : r.GetString(22)
                                    );
                                }
                            }
                        }
                    }

                    // Result set 5: farmer_sell_products + farmer info
                    if (await r.NextResultAsync())
                    {
                        while (await r.ReadAsync())
                        {
                            if (mmMobiles.Count == 0 && purchaseCodeSet.Count == 0) continue;
                            var saleCode = r.IsDBNull(2) ? string.Empty : r.GetString(2);
                            var key = saleCode.Trim();
                            var buyerMob = r.IsDBNull(3) ? null : r.GetString(3);
                            if (purchaseCodeSet.Contains(key) || mmMobiles.Contains(NormalizeMobile(buyerMob)))
                            {
                                var fId = r.GetInt64(1);
                                farmerSellByCode[key] = (
                                    r.GetInt64(0),
                                    fId,
                                    saleCode,
                                    buyerMob,
                                    r.IsDBNull(4) ? string.Empty : r.GetString(4),
                                    r.IsDBNull(5) ? null : r.GetString(5),
                                    r.IsDBNull(6) ? null : r.GetString(6),
                                    r.IsDBNull(7) ? 0m : r.GetDecimal(7),
                                    r.IsDBNull(8) ? "Quintal" : r.GetString(8),
                                    r.IsDBNull(9) ? 0m : r.GetDecimal(9),
                                    r.IsDBNull(10) ? 0m : r.GetDecimal(10),
                                    r.IsDBNull(11) ? null : r.GetString(11),
                                    r.IsDBNull(12) ? (DateTime?)null : r.GetDateTime(12),
                                    r.IsDBNull(13) ? string.Empty : r.GetString(13),
                                    r.IsDBNull(14) ? null : r.GetString(14),
                                    r.IsDBNull(15) ? DateTime.UtcNow : r.GetDateTime(15),
                                    r.IsDBNull(16) ? DateTime.UtcNow : r.GetDateTime(16)
                                );
                                if (!farmerInfoMap.ContainsKey(fId))
                                {
                                    farmerInfoMap[fId] = (
                                        r.IsDBNull(17) ? null : r.GetString(17),
                                        r.IsDBNull(18) ? null : r.GetString(18),
                                        r.IsDBNull(19) ? null : r.GetString(19),
                                        r.IsDBNull(20) ? null : r.GetString(20),
                                        r.IsDBNull(21) ? null : r.GetString(21)
                                    );
                                }
                            }
                        }
                    }
                }
                finally
                {
                    if (openedHere && conn.State == ConnectionState.Open) await conn.CloseAsync();
                }
            }
            catch { }

            var allDtos = new List<MiddlemanPurchaseDto>();
            var seenCodes = new HashSet<string>(StringComparer.OrdinalIgnoreCase);

            foreach (var p in middlemanItems)
            {
                var codeKey = p.PurchaseCode.Trim();
                seenCodes.Add(codeKey);

                var dto = MapToDto(p);
                // Reflect live OTP confirmation or rejection done from Farmer Portal
                if (farmerSalesByCode.ContainsKey(codeKey))
                {
                    dto.OtpStatus = "Confirmed";
                    dto.Status = "Completed";
                }
                else if (farmerSellByCode.TryGetValue(codeKey, out var fs) &&
                         string.Equals(fs.OtpStatus, "Rejected", StringComparison.OrdinalIgnoreCase))
                {
                    dto.OtpStatus = "Rejected";
                    dto.Status = "Cancelled";
                }

                if (ledgerMap.TryGetValue(codeKey, out var settledAmount))
                {
                    dto.PaidAmount = settledAmount;
                    dto.OutstandingAmount = Math.Max(0, dto.TotalAmount - settledAmount);
                    dto.PaymentStatus = dto.OutstandingAmount <= 0 && dto.TotalAmount > 0
                        ? "Paid"
                        : (dto.PaidAmount > 0 ? "Partially Paid" : "Unpaid");
                }
                else
                {
                    dto.PaidAmount = 0;
                    dto.OutstandingAmount = dto.TotalAmount;
                    dto.PaymentStatus = dto.TotalAmount > 0 ? "Unpaid" : "Paid";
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
                }

                allDtos.Add(dto);
            }

            // Include Farmer Portal-initiated confirmed sales to this Middleman
            foreach (var (code, s) in farmerSalesByCode)
            {
                if (!seenCodes.Add(code)) continue;
                bool hasFm = farmerInfoMap.TryGetValue(s.FarmerId, out var fm);
                bool isPaid = string.Equals(s.PaymentStatus, "Paid", StringComparison.OrdinalIgnoreCase) ||
                              string.Equals(s.PaymentStatus, "Settled", StringComparison.OrdinalIgnoreCase);
                allDtos.Add(new MiddlemanPurchaseDto
                {
                    Id = s.Id,
                    MiddlemanId = effectiveId,
                    PurchaseId = s.SaleCode,
                    FarmerId = (hasFm ? fm.FarmerCode : null) ?? $"FAR-{s.FarmerId:D4}",
                    FarmerName = (hasFm ? (fm.UserFullName ?? fm.FarmName) : null) ?? "Portal Farmer",
                    FarmerMobile = hasFm ? (fm.Mobile ?? fm.UserMobile) : null,
                    CropName = s.CropName,
                    Variety = s.CropVariety ?? string.Empty,
                    QualityGrade = s.QualityGrade ?? "Grade A",
                    Quantity = s.QuantityDispatched,
                    Unit = s.Unit,
                    Rate = s.SellingRate,
                    Subtotal = s.TotalRevenue,
                    TotalAmount = s.TotalRevenue,
                    PurchaseDate = s.ConfirmedAt,
                    ExpectedPaymentDate = s.ExpectedPaymentDate,
                    PickupLocation = s.PickupLocation,
                    Status = "Completed",
                    OtpStatus = "Confirmed",
                    Notes = s.Notes,
                    PaidAmount = isPaid ? s.TotalRevenue : 0m,
                    OutstandingAmount = isPaid ? 0m : s.TotalRevenue,
                    PaymentStatus = isPaid ? "Paid" : (string.Equals(s.PaymentStatus, "Partially Paid", StringComparison.OrdinalIgnoreCase) ? "Partially Paid" : "Unpaid"),
                    CreatedAt = s.CreatedAt,
                    UpdatedAt = s.UpdatedAt
                });
            }

            // Include Farmer Portal-initiated pending/rejected sell orders targeting this Middleman
            foreach (var (code, s) in farmerSellByCode)
            {
                if (!seenCodes.Add(code)) continue;
                bool hasFm = farmerInfoMap.TryGetValue(s.FarmerId, out var fm);
                bool isConfirmed = string.Equals(s.OtpStatus, "Confirmed", StringComparison.OrdinalIgnoreCase);
                bool isRejected = string.Equals(s.OtpStatus, "Rejected", StringComparison.OrdinalIgnoreCase);
                allDtos.Add(new MiddlemanPurchaseDto
                {
                    Id = s.Id,
                    MiddlemanId = effectiveId,
                    PurchaseId = s.SaleCode,
                    FarmerId = (hasFm ? fm.FarmerCode : null) ?? $"FAR-{s.FarmerId:D4}",
                    FarmerName = (hasFm ? (fm.UserFullName ?? fm.FarmName) : null) ?? "Portal Farmer",
                    FarmerMobile = hasFm ? (fm.Mobile ?? fm.UserMobile) : null,
                    CropName = s.CropName,
                    Variety = s.CropVariety ?? string.Empty,
                    QualityGrade = s.QualityGrade ?? "Grade A",
                    Quantity = s.SellingQuantity,
                    Unit = s.Unit,
                    Rate = s.PricePerUnit,
                    Subtotal = s.TotalAmount,
                    TotalAmount = s.TotalAmount,
                    PurchaseDate = s.CreatedAt,
                    PickupLocation = s.PickupLocation,
                    DeliveryDate = s.ExpectedPickupDate,
                    Status = isConfirmed ? "Completed" : (isRejected ? "Cancelled" : "Pending Confirmation"),
                    OtpStatus = isConfirmed ? "Confirmed" : (isRejected ? "Rejected" : "Pending OTP"),
                    Notes = s.Notes,
                    PaidAmount = 0m,
                    OutstandingAmount = s.TotalAmount,
                    PaymentStatus = "Unpaid",
                    CreatedAt = s.CreatedAt,
                    UpdatedAt = s.UpdatedAt
                });
            }

            IEnumerable<MiddlemanPurchaseDto> filtered = allDtos;

            // Filter: Status
            if (!string.IsNullOrWhiteSpace(query.Status) && !string.Equals(query.Status, "ALL", StringComparison.OrdinalIgnoreCase))
            {
                var st = query.Status.Trim().ToLower();
                filtered = filtered.Where(x => x.Status.ToLower() == st || x.OtpStatus.ToLower() == st);
            }

            // Filter: CropName
            if (!string.IsNullOrWhiteSpace(query.CropName) && !string.Equals(query.CropName, "ALL", StringComparison.OrdinalIgnoreCase))
            {
                var cn = query.CropName.Trim().ToLower();
                filtered = filtered.Where(x => x.CropName.ToLower().Contains(cn));
            }

            // Filter: Search
            if (!string.IsNullOrWhiteSpace(query.Search))
            {
                var s = query.Search.Trim().ToLower();
                filtered = filtered.Where(x =>
                    x.PurchaseId.ToLower().Contains(s) ||
                    x.FarmerName.ToLower().Contains(s) ||
                    x.CropName.ToLower().Contains(s) ||
                    x.FarmerId.ToLower().Contains(s));
            }

            var ordered = filtered
                .OrderByDescending(x => x.PurchaseDate)
                .ThenByDescending(x => x.Id)
                .ToList();

            var totalItems = ordered.Count;
            var page = query.Page > 0 ? query.Page : 1;
            var pageSize = query.PageSize > 0 ? query.PageSize : 1000;
            var pageItems = ordered.Skip((page - 1) * pageSize).Take(pageSize).ToList();

            return new MiddlemanPurchasePageDto
            {
                Items = pageItems,
                TotalItems = totalItems,
                Page = page,
                PageSize = pageSize
            };
        }

        public async Task<MiddlemanPurchaseDto?> GetPurchaseByIdAsync(long middlemanId, string purchaseId)
        {
            var effectiveId = middlemanId;
            var queryable = _context.MiddlemanPurchases
                .AsNoTracking()
                .Where(x => x.MiddlemanId == effectiveId);

            MiddlemanPurchase? entity = null;
            if (long.TryParse(purchaseId, out var id))
            {
                entity = await queryable.FirstOrDefaultAsync(x => x.Id == id || x.PurchaseCode == purchaseId);
            }
            else
            {
                entity = await queryable.FirstOrDefaultAsync(x => x.PurchaseCode == purchaseId);
            }

            if (entity == null)
            {
                // Fallback: look up Farmer Portal sale targeting this Middleman
                var page = await GetPurchasesAsync(effectiveId, new MiddlemanPurchaseQueryDto { Page = 1, PageSize = 1000 });
                return page.Items.FirstOrDefault(x =>
                    string.Equals(x.PurchaseId, purchaseId, StringComparison.OrdinalIgnoreCase) ||
                    x.Id.ToString() == purchaseId);
            }

            var dto = MapToDto(entity);
            try
            {
                var confirmed = await _context.FarmerMySales.AsNoTracking()
                    .AnyAsync(s => s.IsActive && s.SaleCode == entity.PurchaseCode);
                if (confirmed)
                {
                    dto.OtpStatus = "Confirmed";
                    dto.Status = "Completed";
                }
            }
            catch { }

            var led = await _context.MiddlemanLedgers.AsNoTracking()
                .FirstOrDefaultAsync(l => l.TransactionId == entity.PurchaseCode);
            if (led != null)
            {
                dto.PaidAmount = led.SettledAmount;
                dto.OutstandingAmount = Math.Max(0, dto.TotalAmount - led.SettledAmount);
                dto.PaymentStatus = dto.OutstandingAmount <= 0 && dto.TotalAmount > 0
                    ? "Paid"
                    : (dto.PaidAmount > 0 ? "Partially Paid" : "Unpaid");
            }
            else
            {
                dto.PaidAmount = 0;
                dto.OutstandingAmount = dto.TotalAmount;
                dto.PaymentStatus = dto.TotalAmount > 0 ? "Unpaid" : "Paid";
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
                .Where(p => p.TransactionId == entity.PurchaseCode)
                .OrderBy(p => p.PaymentDate)
                .ToListAsync();
            dto.PaymentHistory = pmts.Select(MapPaymentToDto).ToList();

            return dto;
        }

        public async Task<MiddlemanPurchaseDto> CreatePurchaseAsync(long middlemanId, CreateMiddlemanPurchaseRequest request)
        {
            var (farmerIdCode, farmerName, farmerMobile, resolvedLocation, portalFarmer, matchedFarmerCropId) =
                await ResolveAndValidatePurchaseFarmerAsync(middlemanId, request);

            var maxPurchaseId = await _context.MiddlemanPurchases.Select(x => (long?)x.Id).MaxAsync() ?? 0;
            var purchaseCode = $"PUR-{maxPurchaseId + 7200}";
            while (await _context.MiddlemanPurchases.AnyAsync(x => x.PurchaseCode == purchaseCode) ||
                   await _context.FarmerSellProducts.AnyAsync(x => x.SaleCode == purchaseCode))
            {
                maxPurchaseId++;
                purchaseCode = $"PUR-{maxPurchaseId + 7200}";
            }

            var subtotal = Math.Round(request.Quantity * request.PricePerQuintal, 2);
            var additionalCharges = Math.Round(request.TransportationCharges + request.LoadingCharges + request.OtherCharges, 2);
            var totalAmount = subtotal + additionalCharges;

            var status = request.IsDraft ? "Draft" : "Pending Confirmation";
            var otpStatus = request.IsDraft ? "Draft" : "Pending OTP";

            var purchase = new MiddlemanPurchase
            {
                MiddlemanId = middlemanId,
                PurchaseCode = purchaseCode,
                FarmerId = string.IsNullOrWhiteSpace(farmerIdCode) ? (request.FarmerId ?? string.Empty) : farmerIdCode,
                FarmerName = farmerName,
                FarmerMobile = farmerMobile,
                CropName = request.CropName,
                Variety = string.IsNullOrWhiteSpace(request.Variety) ? "Standard" : request.Variety,
                QualityGrade = string.IsNullOrWhiteSpace(request.QualityGrade) ? "Grade A" : request.QualityGrade,
                Quantity = request.Quantity,
                Unit = string.IsNullOrWhiteSpace(request.Unit) ? "Quintal" : request.Unit,
                Rate = request.PricePerQuintal,
                Subtotal = subtotal,
                TransportationCharges = request.TransportationCharges,
                LoadingCharges = request.LoadingCharges,
                OtherCharges = request.OtherCharges,
                AdditionalCharges = additionalCharges,
                TotalAmount = totalAmount,
                PurchaseDate = request.PurchaseDate ?? DateTime.UtcNow,
                ExpectedPaymentDate = request.ExpectedPaymentDate,
                PickupLocation = resolvedLocation,
                DeliveryDate = request.DeliveryDate,
                Status = status,
                OtpStatus = otpStatus,
                Notes = request.Notes,
                CreatedAt = DateTime.UtcNow,
                UpdatedAt = DateTime.UtcNow
            };

            _context.MiddlemanPurchases.Add(purchase);

            if (!request.IsDraft)
            {
                await FinalizePurchaseSideEffectsAsync(
                    middlemanId,
                    purchase,
                    portalFarmer,
                    matchedFarmerCropId,
                    isNewPurchase: true,
                    addFarmerNotification: portalFarmer != null);
            }
            else
            {
                await _context.SaveChangesAsync();
            }

            return MapToDto(purchase);
        }

        public async Task<MiddlemanPurchaseDto?> UpdatePurchaseAsync(long middlemanId, string purchaseId, CreateMiddlemanPurchaseRequest request)
        {
            var existing = await _context.MiddlemanPurchases
                .FirstOrDefaultAsync(x => x.MiddlemanId == middlemanId &&
                                          (x.PurchaseCode == purchaseId || x.Id.ToString() == purchaseId));
            if (existing == null) return null;

            var (farmerIdCode, farmerName, farmerMobile, resolvedLocation, portalFarmer, matchedFarmerCropId) =
                await ResolveAndValidatePurchaseFarmerAsync(middlemanId, request);

            var subtotal = Math.Round(request.Quantity * request.PricePerQuintal, 2);
            var additionalCharges = Math.Round(request.TransportationCharges + request.LoadingCharges + request.OtherCharges, 2);
            var totalAmount = subtotal + additionalCharges;
            var status = request.IsDraft ? "Draft" : "Pending Confirmation";
            var otpStatus = request.IsDraft ? "Draft" : "Pending OTP";
            var purchaseDate = request.PurchaseDate ?? existing.PurchaseDate;

            await MiddlemanSpHelper.ExecuteSpNonQueryAsync(
                _context,
                "sp_Middleman_UpdateDraftPurchase",
                ("p_middleman_id", middlemanId),
                ("p_purchase_id", purchaseId),
                ("p_farmer_id", string.IsNullOrWhiteSpace(farmerIdCode) ? (request.FarmerId ?? string.Empty) : farmerIdCode),
                ("p_farmer_name", farmerName),
                ("p_farmer_mobile", string.IsNullOrWhiteSpace(farmerMobile) ? DBNull.Value : farmerMobile),
                ("p_crop_name", request.CropName ?? string.Empty),
                ("p_variety", string.IsNullOrWhiteSpace(request.Variety) ? "Standard" : request.Variety),
                ("p_quality_grade", string.IsNullOrWhiteSpace(request.QualityGrade) ? "Grade A" : request.QualityGrade),
                ("p_quantity", request.Quantity),
                ("p_unit", string.IsNullOrWhiteSpace(request.Unit) ? "Quintal" : request.Unit),
                ("p_rate", request.PricePerQuintal),
                ("p_subtotal", subtotal),
                ("p_transport", request.TransportationCharges),
                ("p_loading", request.LoadingCharges),
                ("p_other", request.OtherCharges),
                ("p_additional", additionalCharges),
                ("p_total", totalAmount),
                ("p_purchase_date", purchaseDate),
                ("p_expected_payment_date", request.ExpectedPaymentDate),
                ("p_pickup_location", string.IsNullOrWhiteSpace(resolvedLocation) ? DBNull.Value : resolvedLocation),
                ("p_delivery_date", request.DeliveryDate),
                ("p_status", status),
                ("p_otp_status", otpStatus),
                ("p_notes", string.IsNullOrWhiteSpace(request.Notes) ? DBNull.Value : request.Notes));

            await _context.Entry(existing).ReloadAsync();

            if (!request.IsDraft)
            {
                await FinalizePurchaseSideEffectsAsync(middlemanId, existing, portalFarmer, matchedFarmerCropId);
            }

            return MapToDto(existing);
        }

        public async Task<bool> DeletePurchaseAsync(long middlemanId, string purchaseId)
        {
            await MiddlemanSpHelper.ExecuteSpNonQueryAsync(
                _context,
                "sp_Middleman_DeleteDraftPurchase",
                ("p_middleman_id", middlemanId),
                ("p_purchase_id", purchaseId?.Trim() ?? string.Empty));
            return true;
        }

        private async Task<(string FarmerIdCode, string FarmerName, string FarmerMobile, string? ResolvedLocation, Farmer? PortalFarmer, long MatchedFarmerCropId)> ResolveAndValidatePurchaseFarmerAsync(
            long middlemanId, CreateMiddlemanPurchaseRequest request)
        {
            var farmerIdCode = request.FarmerId?.Trim() ?? string.Empty;
            var farmerName = request.FarmerName ?? string.Empty;
            var farmerMobile = request.FarmerMobile ?? string.Empty;
            var resolvedLocation = !string.IsNullOrWhiteSpace(request.PickupLocation) ? request.PickupLocation : request.FarmerLocation;

            if (!string.IsNullOrWhiteSpace(farmerIdCode))
            {
                var offlineFarmer = await _context.MiddlemanFarmers
                    .AsNoTracking()
                    .FirstOrDefaultAsync(f => f.MiddlemanId == middlemanId &&
                                              (f.FarmerCode == farmerIdCode || f.Id.ToString() == farmerIdCode));
                if (offlineFarmer != null)
                {
                    if (string.IsNullOrWhiteSpace(farmerName)) farmerName = offlineFarmer.Name;
                    if (string.IsNullOrWhiteSpace(farmerMobile)) farmerMobile = offlineFarmer.Mobile;
                    if (string.IsNullOrWhiteSpace(resolvedLocation)) resolvedLocation = offlineFarmer.CompleteAddress ?? offlineFarmer.Village;
                }
            }

            var portalFarmer = await ResolvePortalFarmerAsync(farmerIdCode, farmerMobile);
            long matchedFarmerCropId = 0;
            if (portalFarmer != null)
            {
                if (string.IsNullOrWhiteSpace(farmerName)) farmerName = portalFarmer.User?.FullName ?? portalFarmer.FarmName ?? string.Empty;
                if (string.IsNullOrWhiteSpace(farmerMobile)) farmerMobile = portalFarmer.Mobile ?? portalFarmer.User?.Mobile ?? string.Empty;
                if (string.IsNullOrWhiteSpace(farmerIdCode)) farmerIdCode = portalFarmer.FarmerCode;
                if (string.IsNullOrWhiteSpace(resolvedLocation))
                {
                    resolvedLocation = !string.IsNullOrWhiteSpace(portalFarmer.Address)
                        ? portalFarmer.Address
                        : string.Join(", ", new[] { portalFarmer.Village, portalFarmer.Mandal, portalFarmer.District }.Where(v => !string.IsNullOrWhiteSpace(v)));
                }

                if (!request.IsDraft)
                {
                    if (request.Quantity <= 0)
                    {
                        throw new ArgumentException("Order quantity must be greater than zero.");
                    }

                    var unitTrimmed = string.IsNullOrWhiteSpace(request.Unit) ? "Quintal" : request.Unit.Trim();
                    var validUnits = new HashSet<string>(StringComparer.OrdinalIgnoreCase)
                    {
                        "Kg", "Kilogram", "Kilograms", "Kilograms (kg)", "kg", "kgs",
                        "Quintal", "Quintals", "Quintals (qtl)", "Qtl", "qtl",
                        "Ton", "Tons", "Tonne", "Tonnes", "Metric Ton", "MT", "mt",
                        "Bag", "Bags"
                    };
                    if (!validUnits.Contains(unitTrimmed))
                    {
                        throw new ArgumentException($"Invalid quantity unit '{unitTrimmed}'. Supported units: Kg, Quintal, Ton, Bags.");
                    }

                    var activeFarmerCrops = await _context.FarmerCrops
                        .AsNoTracking()
                        .Where(c => c.FarmerId == portalFarmer.Id && c.IsActive && !string.IsNullOrWhiteSpace(c.CropName))
                        .ToListAsync();

                    if (activeFarmerCrops.Count > 0)
                    {
                        var requestedCropTrimmed = (request.CropName ?? string.Empty).Trim();
                        var matched = activeFarmerCrops.FirstOrDefault(c =>
                            string.Equals(c.CropName.Trim(), requestedCropTrimmed, StringComparison.OrdinalIgnoreCase) ||
                            NormalizeCropKey(c.CropName) == NormalizeCropKey(requestedCropTrimmed));

                        if (matched == null)
                        {
                            throw new InvalidOperationException(
                                $"Crop '{requestedCropTrimmed}' is not registered by the selected farmer.");
                        }

                        matchedFarmerCropId = matched.Id;
                    }
                }
            }

            if (string.IsNullOrWhiteSpace(farmerName))
            {
                farmerName = request.IsDraft ? "Unknown Farmer" : "Registered Farmer";
            }

            return (farmerIdCode, farmerName, farmerMobile, resolvedLocation, portalFarmer, matchedFarmerCropId);
        }

        private async Task FinalizePurchaseSideEffectsAsync(
            long middlemanId,
            MiddlemanPurchase purchase,
            Farmer? portalFarmer,
            long matchedFarmerCropId,
            bool isNewPurchase = false,
            bool addFarmerNotification = false)
        {
            if (!string.IsNullOrWhiteSpace(purchase.FarmerId))
            {
                var farmer = await _context.MiddlemanFarmers
                    .FirstOrDefaultAsync(f => f.MiddlemanId == middlemanId &&
                                              (f.FarmerCode == purchase.FarmerId || f.Id.ToString() == purchase.FarmerId));
                if (farmer != null)
                {
                    farmer.TotalPurchases += 1;
                    farmer.TotalQuantityPurchased += purchase.Quantity;
                    farmer.TotalPurchaseValue += purchase.TotalAmount;
                    farmer.OutstandingPayables += purchase.TotalAmount;
                    farmer.PendingConfirmations += 1;
                    farmer.UpdatedAt = DateTime.UtcNow;
                }
            }

            var ledgerCode = $"LED-{DateTime.UtcNow:yyyyMMdd}-{Random.Shared.Next(1000, 9999)}";
            var ledgerEntry = new MiddlemanLedger
            {
                MiddlemanId = purchase.MiddlemanId,
                LedgerCode = ledgerCode,
                Date = purchase.PurchaseDate,
                TransactionId = purchase.PurchaseCode,
                Category = "Farmer Purchase",
                Description = $"Procurement: {purchase.Quantity} {purchase.Unit} of {purchase.CropName} from {purchase.FarmerName}",
                PartyId = purchase.FarmerId,
                PartyName = purchase.FarmerName,
                PartyCategory = "Farmer",
                Debit = 0m,
                Credit = purchase.TotalAmount,
                ProcessingExpenses = purchase.AdditionalCharges,
                ExpectedPaymentDate = purchase.ExpectedPaymentDate,
                Status = "Unpaid",
                SettledAmount = 0m,
                OutstandingAmount = purchase.TotalAmount,
                CreatedAt = DateTime.UtcNow,
                UpdatedAt = DateTime.UtcNow
            };
            _context.MiddlemanLedgers.Add(ledgerEntry);
            await _context.SaveChangesAsync();

            var confCode = $"CONF-F-{purchase.Id:D4}";
            var otpCode = AgriPurchaseBilling.Application.Security.OtpSecurityHelper.Generate6DigitOtp();
            var expiryDate = DateTime.UtcNow.AddHours(48);
            var conf = new MiddlemanConfirmation
            {
                MiddlemanId = purchase.MiddlemanId,
                ConfirmationCode = confCode,
                TransactionId = purchase.PurchaseCode,
                TransactionType = "Farmer Purchase",
                PartyType = "Farmer",
                PartyId = purchase.FarmerId,
                PartyName = purchase.FarmerName,
                PartyMobile = purchase.FarmerMobile,
                Crop = purchase.CropName,
                Variety = string.IsNullOrWhiteSpace(purchase.Variety) ? "Standard" : purchase.Variety,
                Quantity = purchase.Quantity,
                Unit = string.IsNullOrWhiteSpace(purchase.Unit) ? "Quintal" : purchase.Unit,
                PricePerUnit = purchase.Rate,
                TransactionAmount = purchase.TotalAmount,
                OtpStatus = "Pending",
                OtpCode = otpCode,
                RequestDate = DateTime.UtcNow,
                ExpiryDate = expiryDate,
                Notes = purchase.Notes,
                CreatedAt = DateTime.UtcNow,
                UpdatedAt = DateTime.UtcNow,
            };
            _context.MiddlemanConfirmations.Add(conf);

            FarmerSellProduct? farmerSellOrder = null;
            FarmerNotification? farmerNotification = null;

            if (portalFarmer != null)
            {
                try
                {
                    bool alreadySynced = !isNewPurchase && await _context.FarmerSellProducts
                        .AsNoTracking()
                        .AnyAsync(s => s.SaleCode == purchase.PurchaseCode);
                    if (!alreadySynced)
                    {
                        var (mmName, mmMobile, _) = await ResolveMiddlemanIdentityAsync(middlemanId);
                        var cropId = matchedFarmerCropId;
                        if (cropId == 0)
                        {
                            var matchedCrop = await _context.FarmerCrops
                                .AsNoTracking()
                                .Where(c => c.FarmerId == portalFarmer.Id && c.IsActive)
                                .ToListAsync();
                            cropId = matchedCrop
                                .FirstOrDefault(c =>
                                    string.Equals(c.CropName.Trim(), purchase.CropName.Trim(), StringComparison.OrdinalIgnoreCase) ||
                                    NormalizeCropKey(c.CropName) == NormalizeCropKey(purchase.CropName))?.Id
                                ?? 0;
                        }

                        farmerSellOrder = new FarmerSellProduct
                        {
                            SaleCode = purchase.PurchaseCode,
                            FarmerId = portalFarmer.Id,
                            CropId = cropId,
                            BuyerCategory = "Middleman",
                            BuyerName = mmName,
                            BuyerMobile = string.IsNullOrWhiteSpace(mmMobile) ? "0000000000" : mmMobile,
                            CropName = purchase.CropName,
                            CropVariety = purchase.Variety,
                            QualityGrade = purchase.QualityGrade,
                            SellingQuantity = purchase.Quantity,
                            Unit = string.IsNullOrWhiteSpace(purchase.Unit) ? "Quintals" : purchase.Unit,
                            PricePerUnit = purchase.Rate,
                            TotalAmount = purchase.TotalAmount,
                            PickupLocation = string.IsNullOrWhiteSpace(purchase.PickupLocation) ? "Farm Gate" : purchase.PickupLocation,
                            ExpectedPickupDate = purchase.DeliveryDate ?? purchase.PurchaseDate.AddDays(2),
                            Notes = purchase.Notes,
                            Status = "Pending OTP Confirmation",
                            OtpCode = otpCode,
                            OtpStatus = "Pending",
                            OtpExpiresAt = expiryDate,
                            IsActive = true,
                            CreatedAt = DateTime.UtcNow,
                            UpdatedAt = DateTime.UtcNow
                        };
                        _context.FarmerSellProducts.Add(farmerSellOrder);
                    }

                    if (addFarmerNotification)
                    {
                        farmerNotification = new FarmerNotification
                        {
                            NotificationCode = $"NTF-{Guid.NewGuid().ToString("N")[..8].ToUpperInvariant()}",
                            FarmerId = portalFarmer.Id,
                            Title = "New Middleman Order Received",
                            Detail = $"Middleman order {purchase.PurchaseCode} for {purchase.CropName} ({purchase.Quantity} {purchase.Unit}) received.",
                            Category = "orders",
                            Type = "info",
                            TargetPage = "orders",
                            TargetId = purchase.PurchaseCode,
                            IsRead = false,
                            CreatedAt = DateTime.UtcNow
                        };
                        _context.FarmerNotifications.Add(farmerNotification);
                    }
                }
                catch { }
            }

            try
            {
                await _context.SaveChangesAsync();
            }
            catch when (farmerSellOrder != null || farmerNotification != null)
            {
                if (farmerSellOrder != null) _context.Entry(farmerSellOrder).State = EntityState.Detached;
                if (farmerNotification != null) _context.Entry(farmerNotification).State = EntityState.Detached;
                await _context.SaveChangesAsync();
            }
        }

        private static MiddlemanPurchaseDto MapToDto(MiddlemanPurchase p)
        {
            return new MiddlemanPurchaseDto
            {
                Id = p.Id,
                MiddlemanId = p.MiddlemanId,
                PurchaseId = p.PurchaseCode,
                FarmerId = p.FarmerId,
                FarmerName = p.FarmerName,
                FarmerMobile = p.FarmerMobile,
                CropName = p.CropName,
                Variety = p.Variety,
                QualityGrade = p.QualityGrade,
                Quantity = p.Quantity,
                Unit = p.Unit,
                Rate = p.Rate,
                Subtotal = p.Subtotal,
                TransportationCharges = p.TransportationCharges,
                LoadingCharges = p.LoadingCharges,
                OtherCharges = p.OtherCharges,
                AdditionalCharges = p.AdditionalCharges,
                TotalAmount = p.TotalAmount,
                PurchaseDate = p.PurchaseDate,
                ExpectedPaymentDate = p.ExpectedPaymentDate,
                PickupLocation = p.PickupLocation,
                DeliveryDate = p.DeliveryDate,
                Status = p.Status,
                OtpStatus = p.OtpStatus,
                Notes = p.Notes,
                CreatedAt = p.CreatedAt,
                UpdatedAt = p.UpdatedAt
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

        private async Task EnsureSeedPurchasesAsync(long middlemanId)
        {
            var exists = await _context.MiddlemanPurchases
                .AnyAsync(x => x.MiddlemanId == middlemanId);

            if (exists) return;

            var targetMid = middlemanId;

            var seeds = new List<MiddlemanPurchase>
            {
                new MiddlemanPurchase
                {
                    MiddlemanId = targetMid,
                    PurchaseCode = "PUR-7200",
                    FarmerId = "FAR-0001",
                    FarmerName = "M. Chenna Reddy",
                    FarmerMobile = "9849123450",
                    CropName = "Teja Chilli",
                    Variety = "Teja Premium",
                    QualityGrade = "Grade A",
                    Quantity = 80.00m,
                    Unit = "Quintal",
                    Rate = 18500.00m,
                    Subtotal = 1480000.00m,
                    TransportationCharges = 15000.00m,
                    LoadingCharges = 5000.00m,
                    OtherCharges = 2000.00m,
                    AdditionalCharges = 22000.00m,
                    TotalAmount = 1502000.00m,
                    PurchaseDate = DateTime.UtcNow.AddDays(-2),
                    ExpectedPaymentDate = DateTime.UtcNow.AddDays(12),
                    PickupLocation = "Farm gate - Pedanandipadu Yard",
                    DeliveryDate = DateTime.UtcNow.AddDays(-1),
                    Status = "Completed",
                    OtpStatus = "Confirmed",
                    ConfirmationDate = DateTime.UtcNow.AddDays(-1),
                    Notes = "High color ASTA grade Teja chilli lot.",
                    CreatedAt = DateTime.UtcNow.AddDays(-2),
                    UpdatedAt = DateTime.UtcNow.AddDays(-1)
                },
                new MiddlemanPurchase
                {
                    MiddlemanId = targetMid,
                    PurchaseCode = "PUR-7201",
                    FarmerId = "FAR-0002",
                    FarmerName = "B. Srinivasulu",
                    FarmerMobile = "9440187654",
                    CropName = "Sona Masoori",
                    Variety = "Raw Paddy BPT-5204",
                    QualityGrade = "Grade A",
                    Quantity = 120.00m,
                    Unit = "Quintal",
                    Rate = 2400.00m,
                    Subtotal = 288000.00m,
                    TransportationCharges = 8000.00m,
                    LoadingCharges = 3500.00m,
                    OtherCharges = 0.00m,
                    AdditionalCharges = 11500.00m,
                    TotalAmount = 299500.00m,
                    PurchaseDate = DateTime.UtcNow.AddDays(-5),
                    ExpectedPaymentDate = DateTime.UtcNow.AddDays(9),
                    PickupLocation = "Appikatla Village Storage Yard",
                    DeliveryDate = DateTime.UtcNow.AddDays(-4),
                    Status = "Completed",
                    OtpStatus = "Confirmed",
                    ConfirmationDate = DateTime.UtcNow.AddDays(-4),
                    Notes = "Moisture 13%, good milling recovery test.",
                    CreatedAt = DateTime.UtcNow.AddDays(-5),
                    UpdatedAt = DateTime.UtcNow.AddDays(-4)
                },
                new MiddlemanPurchase
                {
                    MiddlemanId = targetMid,
                    PurchaseCode = "PUR-7202",
                    FarmerId = "FAR-0003",
                    FarmerName = "G. Rama Krishna",
                    FarmerMobile = "9989345612",
                    CropName = "Yellow Corn / Maize",
                    Variety = "Kaveri 50",
                    QualityGrade = "Grade A",
                    Quantity = 150.00m,
                    Unit = "Quintal",
                    Rate = 2150.00m,
                    Subtotal = 322500.00m,
                    TransportationCharges = 9000.00m,
                    LoadingCharges = 4000.00m,
                    OtherCharges = 1000.00m,
                    AdditionalCharges = 14000.00m,
                    TotalAmount = 336500.00m,
                    PurchaseDate = DateTime.UtcNow.AddDays(-1),
                    ExpectedPaymentDate = DateTime.UtcNow.AddDays(14),
                    PickupLocation = "Vemuru Farm Yard",
                    DeliveryDate = DateTime.UtcNow,
                    Status = "Pending Confirmation",
                    OtpStatus = "Pending OTP",
                    Notes = "Pending farmer OTP verification slip.",
                    CreatedAt = DateTime.UtcNow.AddDays(-1),
                    UpdatedAt = DateTime.UtcNow.AddDays(-1)
                }
            };

            await _context.MiddlemanPurchases.AddRangeAsync(seeds);
            await _context.SaveChangesAsync();
        }

        private static string NormalizeCropKey(string? cropName)
        {
            if (string.IsNullOrWhiteSpace(cropName)) return string.Empty;
            var cleaned = System.Text.RegularExpressions.Regex.Replace(cropName.Trim().ToLowerInvariant(), @"[^a-z0-9]", "");
            if (cleaned is "termeric" or "tumeric" or "turmaric" or "haldi") return "turmeric";
            if (cleaned is "chilly" or "chilli" or "chillies" or "redchilli" or "redchilly" or "mirchi") return "chilli";
            if (cleaned is "groundnuts" or "peanut" or "peanuts") return "groundnut";
            return cleaned;
        }
    }
}
