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
            var ledgers = purchaseCodes.Count > 0
                ? await _context.MiddlemanLedgers.AsNoTracking()
                    .Where(l => purchaseCodes.Contains(l.TransactionId ?? string.Empty))
                    .Select(l => new { l.TransactionId, l.SettledAmount })
                    .ToListAsync()
                : new();
            var ledgerMap = ledgers
                .Where(l => !string.IsNullOrWhiteSpace(l.TransactionId))
                .GroupBy(l => l.TransactionId!.Trim(), StringComparer.OrdinalIgnoreCase)
                .ToDictionary(g => g.Key, g => g.First(), StringComparer.OrdinalIgnoreCase);

            var payments = purchaseCodes.Count > 0
                ? await _context.MiddlemanPayments.AsNoTracking()
                    .Where(p => purchaseCodes.Contains(p.TransactionId))
                    .OrderBy(p => p.PaymentDate)
                    .ToListAsync()
                : new List<MiddlemanPayment>();
            var paymentMap = payments
                .Where(p => !string.IsNullOrWhiteSpace(p.TransactionId))
                .GroupBy(p => p.TransactionId.Trim(), StringComparer.OrdinalIgnoreCase)
                .ToDictionary(g => g.Key, g => g.ToList(), StringComparer.OrdinalIgnoreCase);

            // Cross-portal sync: read Farmer Portal sales targeting this Middleman (deduplicated by SaleCode)
            var (_, _, mmMobiles) = await ResolveMiddlemanIdentityAsync(effectiveId);
            var farmerSalesByCode = new Dictionary<string, (long Id, long FarmerId, string SaleCode, string? BuyerMobile, string CropName, string? CropVariety, string? QualityGrade, decimal QuantityDispatched, string Unit, decimal SellingRate, decimal TotalRevenue, DateTime ConfirmedAt, DateTime? ExpectedPaymentDate, string? PickupLocation, string? Notes, string? PaymentStatus, DateTime CreatedAt, DateTime UpdatedAt)>(StringComparer.OrdinalIgnoreCase);
            var farmerSellByCode = new Dictionary<string, (long Id, long FarmerId, string SaleCode, string? BuyerMobile, string CropName, string? CropVariety, string? QualityGrade, decimal SellingQuantity, string Unit, decimal PricePerUnit, decimal TotalAmount, string? PickupLocation, DateTime? ExpectedPickupDate, string OtpStatus, string? Notes, DateTime CreatedAt, DateTime UpdatedAt)>(StringComparer.OrdinalIgnoreCase);
            var farmerInfoMap = new Dictionary<long, (string? FarmerCode, string? FarmName, string? Mobile, string? UserFullName, string? UserMobile)>();

            try
            {
                if (mmMobiles.Count > 0 || purchaseCodes.Count > 0)
                {
                    var purchaseCodeSet = new HashSet<string>(purchaseCodes, StringComparer.OrdinalIgnoreCase);

                    var portalConfirmed = await _context.FarmerMySales
                        .AsNoTracking()
                        .Where(s => s.IsActive && s.BuyerCategory == "Middleman")
                        .Select(s => new
                        {
                            s.Id,
                            s.FarmerId,
                            s.SaleCode,
                            s.BuyerMobile,
                            s.CropName,
                            s.CropVariety,
                            s.QualityGrade,
                            s.QuantityDispatched,
                            s.Unit,
                            s.SellingRate,
                            s.TotalRevenue,
                            s.ConfirmedAt,
                            s.ExpectedPaymentDate,
                            s.PickupLocation,
                            s.Notes,
                            s.PaymentStatus,
                            s.CreatedAt,
                            s.UpdatedAt
                        })
                        .ToListAsync();

                    foreach (var s in portalConfirmed)
                    {
                        var key = s.SaleCode.Trim();
                        if (purchaseCodeSet.Contains(key) ||
                            mmMobiles.Contains(NormalizeMobile(s.BuyerMobile)))
                        {
                            farmerSalesByCode[key] = (s.Id, s.FarmerId, s.SaleCode, s.BuyerMobile, s.CropName, s.CropVariety, s.QualityGrade, s.QuantityDispatched, s.Unit, s.SellingRate, s.TotalRevenue, s.ConfirmedAt, s.ExpectedPaymentDate, s.PickupLocation, s.Notes, s.PaymentStatus, s.CreatedAt, s.UpdatedAt);
                        }
                    }

                    var portalPending = await _context.FarmerSellProducts
                        .AsNoTracking()
                        .Where(s => s.IsActive && s.BuyerCategory == "Middleman")
                        .Select(s => new
                        {
                            s.Id,
                            s.FarmerId,
                            s.SaleCode,
                            s.BuyerMobile,
                            s.CropName,
                            s.CropVariety,
                            s.QualityGrade,
                            s.SellingQuantity,
                            s.Unit,
                            s.PricePerUnit,
                            s.TotalAmount,
                            s.PickupLocation,
                            s.ExpectedPickupDate,
                            s.OtpStatus,
                            s.Notes,
                            s.CreatedAt,
                            s.UpdatedAt
                        })
                        .ToListAsync();

                    foreach (var s in portalPending)
                    {
                        var key = s.SaleCode.Trim();
                        if (purchaseCodeSet.Contains(key) ||
                            mmMobiles.Contains(NormalizeMobile(s.BuyerMobile)))
                        {
                            farmerSellByCode[key] = (s.Id, s.FarmerId, s.SaleCode, s.BuyerMobile, s.CropName, s.CropVariety, s.QualityGrade, s.SellingQuantity, s.Unit, s.PricePerUnit, s.TotalAmount, s.PickupLocation, s.ExpectedPickupDate, s.OtpStatus, s.Notes, s.CreatedAt, s.UpdatedAt);
                        }
                    }

                    var neededFarmerIds = farmerSalesByCode.Values.Select(x => x.FarmerId)
                        .Concat(farmerSellByCode.Values.Select(x => x.FarmerId))
                        .Distinct()
                        .ToList();
                    if (neededFarmerIds.Count > 0)
                    {
                        var fRows = await _context.Farmers
                            .AsNoTracking()
                            .Where(f => neededFarmerIds.Contains(f.Id))
                            .Select(f => new
                            {
                                f.Id,
                                f.FarmerCode,
                                f.FarmName,
                                f.Mobile,
                                UserFullName = f.User != null ? f.User.FullName : null,
                                UserMobile = f.User != null ? f.User.Mobile : null
                            })
                            .ToListAsync();
                        foreach (var f in fRows)
                        {
                            farmerInfoMap[f.Id] = (f.FarmerCode, f.FarmName, f.Mobile, f.UserFullName, f.UserMobile);
                        }
                    }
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

                if (ledgerMap.TryGetValue(codeKey, out var led))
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

            var pmts = await _context.MiddlemanPayments.AsNoTracking()
                .Where(p => p.TransactionId == entity.PurchaseCode)
                .OrderBy(p => p.PaymentDate)
                .ToListAsync();
            dto.PaymentHistory = pmts.Select(MapPaymentToDto).ToList();

            return dto;
        }

        public async Task<MiddlemanPurchaseDto> CreatePurchaseAsync(long middlemanId, CreateMiddlemanPurchaseRequest request)
        {
            // 1. Lookup Farmer Name, Mobile, Code, and Location from both offline MiddlemanFarmers and Portal Farmers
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
            }

            if (string.IsNullOrWhiteSpace(farmerName))
            {
                farmerName = request.IsDraft ? "Unknown Farmer" : "Registered Farmer";
            }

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

            // If not draft and offline farmer exists, update farmer's aggregate counters and payable balance
            if (!request.IsDraft && !string.IsNullOrWhiteSpace(purchase.FarmerId))
            {
                var farmer = await _context.MiddlemanFarmers
                    .FirstOrDefaultAsync(f => f.MiddlemanId == middlemanId &&
                                              (f.FarmerCode == purchase.FarmerId || f.Id.ToString() == purchase.FarmerId));
                if (farmer != null)
                {
                    farmer.TotalPurchases += 1;
                    farmer.TotalQuantityPurchased += request.Quantity;
                    farmer.TotalPurchaseValue += totalAmount;
                    farmer.OutstandingPayables += totalAmount;
                    farmer.PendingConfirmations += 1;
                    farmer.UpdatedAt = DateTime.UtcNow;
                }
            }

            // If not draft, automatically post to MiddlemanLedgers for real-time financial tracking
            if (!request.IsDraft)
            {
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
            }

            await _context.SaveChangesAsync();

            // If not draft, log in MiddlemanConfirmations and mirror to Farmer Portal (farmer_sell_products)
            if (!request.IsDraft)
            {
                var confCode = $"CONF-F-{purchase.Id:D4}";
                var otpCode = "488031";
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
                await _context.SaveChangesAsync();

                // Mirror purchase into Farmer Portal (farmer_sell_products) so Farmer sees it immediately
                if (portalFarmer != null)
                {
                    try
                    {
                        bool alreadySynced = await _context.FarmerSellProducts
                            .AsNoTracking()
                            .AnyAsync(s => s.SaleCode == purchase.PurchaseCode);
                        if (!alreadySynced)
                        {
                            var (mmName, mmMobile, _) = await ResolveMiddlemanIdentityAsync(middlemanId);
                            var matchedCrop = await _context.FarmerCrops
                                .AsNoTracking()
                                .Where(c => c.FarmerId == portalFarmer.Id && c.IsActive)
                                .ToListAsync();
                            var cropId = matchedCrop
                                .FirstOrDefault(c => string.Equals(c.CropName, purchase.CropName, StringComparison.OrdinalIgnoreCase))?.Id
                                ?? matchedCrop.FirstOrDefault()?.Id
                                ?? 0;

                            var farmerSellOrder = new FarmerSellProduct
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
                            await _context.SaveChangesAsync();
                        }
                    }
                    catch { }
                }
            }

            return MapToDto(purchase);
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
    }
}
