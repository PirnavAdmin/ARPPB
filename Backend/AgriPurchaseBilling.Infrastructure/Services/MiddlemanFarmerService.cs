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
    public class MiddlemanFarmerService : IMiddlemanFarmerService
    {
        private readonly AppDbContext _context;

        public MiddlemanFarmerService(AppDbContext context)
        {
            _context = context;
        }

        public async Task<MiddlemanFarmerPageDto> GetFarmersAsync(long middlemanId, MiddlemanFarmerQueryDto query)
        {

            // Fetch portal registered farmers (projected to required columns only)
            var portalFarmers = await _context.Users
                .AsNoTracking()
                .Where(u => u.Role == AgriPurchaseBilling.Domain.Enums.UserRole.Farmer)
                .Select(u => new
                {
                    u.Id,
                    u.FullName,
                    u.Mobile,
                    u.Email,
                    u.IsActive,
                    u.CreatedAt,
                    u.UpdatedAt,
                    FarmerEntityId = u.Farmer != null ? (long?)u.Farmer.Id : null,
                    FarmerCode = u.Farmer != null ? u.Farmer.FarmerCode : null,
                    PrimaryCrops = u.Farmer != null ? u.Farmer.PrimaryCrops : null,
                    Village = u.Farmer != null ? u.Farmer.Village : null,
                    Mandal = u.Farmer != null ? u.Farmer.Mandal : null,
                    District = u.Farmer != null ? u.Farmer.District : null,
                    State = u.Farmer != null ? u.Farmer.State : null,
                    PinCode = u.Farmer != null ? u.Farmer.PinCode : null,
                    Address = u.Farmer != null ? u.Farmer.Address : null,
                    FarmName = u.Farmer != null ? u.Farmer.FarmName : null,
                    TotalLandArea = u.Farmer != null ? u.Farmer.TotalLandArea : (string?)null
                })
                .ToListAsync();

            // Fetch active registered crops for all portal farmers in one batch query
            var portalFarmerEntityIds = portalFarmers
                .Where(u => u.FarmerEntityId.HasValue)
                .Select(u => u.FarmerEntityId!.Value)
                .Distinct()
                .ToList();

            var registeredCropsByFarmerId = portalFarmerEntityIds.Count > 0
                ? (await _context.FarmerCrops
                    .AsNoTracking()
                    .Where(c => portalFarmerEntityIds.Contains(c.FarmerId) && c.IsActive && !string.IsNullOrWhiteSpace(c.CropName))
                    .OrderBy(c => c.CropName)
                    .Select(c => new
                    {
                        c.FarmerId,
                        Dto = new RegisteredFarmerCropDto
                        {
                            CropId = c.Id,
                            CropName = c.CropName.Trim(),
                            CropVariety = c.CropVariety,
                            QualityGrade = c.QualityGrade,
                            Unit = string.IsNullOrWhiteSpace(c.Unit) ? "Quintal" : c.Unit.Trim(),
                            ExpectedPrice = c.ExpectedSellingPrice
                        }
                    })
                    .ToListAsync())
                    .GroupBy(x => x.FarmerId)
                    .ToDictionary(g => g.Key, g => g.Select(x => x.Dto).ToList())
                : new Dictionary<long, List<RegisteredFarmerCropDto>>();

            // Fetch offline Middleman farmers
            var offlineFarmers = await _context.MiddlemanFarmers
                .AsNoTracking()
                .Where(x => x.MiddlemanId == middlemanId)
                .ToListAsync();

            var list = new List<MiddlemanFarmerDto>(portalFarmers.Count + offlineFarmers.Count);
            var seenMobiles = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            var portalFarmerIdByUser = new Dictionary<long, long>(portalFarmers.Count);

            foreach (var u in portalFarmers)
            {
                var mob = u.Mobile ?? string.Empty;
                seenMobiles.Add(mob);
                if (u.FarmerEntityId.HasValue)
                {
                    portalFarmerIdByUser[u.Id] = u.FarmerEntityId.Value;
                }

                List<RegisteredFarmerCropDto> regCropDtos = u.FarmerEntityId.HasValue &&
                    registeredCropsByFarmerId.TryGetValue(u.FarmerEntityId.Value, out var foundCrops)
                    ? foundCrops
                    : new List<RegisteredFarmerCropDto>();

                List<string> cropsList;
                if (regCropDtos.Count > 0)
                {
                    cropsList = regCropDtos
                        .Select(c => c.CropName)
                        .Where(n => !string.IsNullOrWhiteSpace(n))
                        .Distinct(StringComparer.OrdinalIgnoreCase)
                        .ToList();
                }
                else if (!string.IsNullOrWhiteSpace(u.PrimaryCrops))
                {
                    cropsList = u.PrimaryCrops
                        .Split(',', StringSplitOptions.RemoveEmptyEntries)
                        .Select(c => c.Trim())
                        .Where(c => !string.IsNullOrWhiteSpace(c))
                        .Distinct(StringComparer.OrdinalIgnoreCase)
                        .ToList();
                }
                else
                {
                    cropsList = new List<string>();
                }

                list.Add(new MiddlemanFarmerDto
                {
                    Id = u.Id,
                    MiddlemanId = middlemanId,
                    FarmerId = u.FarmerCode ?? $"FAR-{u.Id:D4}",
                    Name = u.FullName,
                    Mobile = mob,
                    Email = u.Email,
                    Village = u.Village ?? string.Empty,
                    Mandal = u.Mandal,
                    District = u.District ?? string.Empty,
                    State = u.State ?? "Andhra Pradesh",
                    PinCode = u.PinCode,
                    CompleteAddress = u.Address ?? $"{u.Village}, {u.Mandal}, {u.District}",
                    Crops = cropsList,
                    RegisteredCrops = regCropDtos,
                    Notes = u.FarmerEntityId.HasValue && !string.IsNullOrWhiteSpace(u.FarmName) ? $"Farm: {u.FarmName}, Land: {u.TotalLandArea}" : null,
                    TotalPurchases = 0,
                    TotalQuantityPurchased = 0m,
                    TotalPurchaseValue = 0m,
                    OutstandingPayables = 0m,
                    PendingConfirmations = 0,
                    Status = u.IsActive ? "Active" : "Inactive",
                    Role = "Farmer",
                    UserType = "Farmer",
                    SourcePortal = "Farmer Portal",
                    CreatedAt = u.CreatedAt,
                    UpdatedAt = u.UpdatedAt
                });
            }

            foreach (var x in offlineFarmers)
            {
                var mob = x.Mobile ?? string.Empty;
                if (!string.IsNullOrWhiteSpace(mob) && seenMobiles.Contains(mob))
                {
                    continue; // Skip duplicate, portal registration takes precedence
                }
                seenMobiles.Add(mob);

                var dto = MapToDto(x);
                dto.SourcePortal = "Middleman Offline";
                list.Add(dto);
            }

            var queryable = list.AsEnumerable();

            // Filter: Crop
            if (!string.IsNullOrWhiteSpace(query.Crop) && !string.Equals(query.Crop, "ALL", StringComparison.OrdinalIgnoreCase))
            {
                var c = query.Crop.Trim().ToLower();
                queryable = queryable.Where(x => x.Crops != null && x.Crops.Any(crop => crop.ToLower().Contains(c)));
            }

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

            // Search Filter
            if (!string.IsNullOrWhiteSpace(query.Search))
            {
                var s = query.Search.Trim().ToLower();
                queryable = queryable.Where(x =>
                    x.Name.ToLower().Contains(s) ||
                    x.FarmerCode.ToLower().Contains(s) ||
                    x.Mobile.Contains(s) ||
                    x.Village.ToLower().Contains(s) ||
                    x.District.ToLower().Contains(s));
            }

            var totalItems = queryable.Count();
            var activeSupplying = queryable.Count(x => string.Equals(x.Status, "Active", StringComparison.OrdinalIgnoreCase));

            var page = query.Page > 0 ? query.Page : 1;
            var pageSize = query.PageSize > 0 ? query.PageSize : 1000;

            var items = queryable
                .OrderByDescending(x => x.CreatedAt)
                .Skip((page - 1) * pageSize)
                .Take(pageSize)
                .ToList();

            if (items.Count == 0)
            {
                return new MiddlemanFarmerPageDto
                {
                    Items = items,
                    TotalItems = totalItems,
                    ActiveSupplying = activeSupplying,
                    Page = page,
                    PageSize = pageSize
                };
            }

            // Dynamically calculate real-time OutstandingPayables and transaction metrics from MiddlemanLedgers & MiddlemanPurchases (+ synced Farmer Portal sales)
            var farmerIds = items.Select(x => x.FarmerCode).Concat(items.Select(x => x.Id.ToString())).Distinct().ToList();
            var farmerNames = items.Select(x => x.Name).Distinct().ToList();

            var balances = await _context.MiddlemanLedgers
                .AsNoTracking()
                .Where(x => x.MiddlemanId == middlemanId &&
                            x.PartyCategory == "Farmer" &&
                            (farmerIds.Contains(x.PartyId ?? string.Empty) || farmerNames.Contains(x.PartyName ?? string.Empty)))
                .GroupBy(x => !string.IsNullOrEmpty(x.PartyId) ? x.PartyId! : x.PartyName!)
                .Select(g => new
                {
                    Party = g.Key,
                    TotalCount = g.Count(),
                    TotalValue = g.Sum(x => x.Credit),
                    TotalPaid = g.Sum(x => x.SettledAmount),
                    Outstanding = g.Sum(x => x.OutstandingAmount),
                    Unpaid = g.Count(x => x.OutstandingAmount > 0 && x.SettledAmount == 0),
                    Partial = g.Count(x => x.OutstandingAmount > 0 && x.SettledAmount > 0),
                    Paid = g.Count(x => x.OutstandingAmount <= 0.001m && (x.Debit > 0 || x.Credit > 0))
                })
                .ToListAsync();

            var mmPurchasesAll = await _context.MiddlemanPurchases
                .AsNoTracking()
                .Where(x => x.MiddlemanId == middlemanId)
                .Select(p => new
                {
                    p.PurchaseCode,
                    p.FarmerId,
                    p.FarmerName,
                    p.FarmerMobile,
                    p.Quantity,
                    p.TotalAmount,
                    p.OtpStatus,
                    p.Status
                })
                .ToListAsync();

            var portalSalesByFarmer = new Dictionary<long, List<(string SaleCode, decimal QuantityDispatched, decimal TotalRevenue)>>();
            var portalPendingByFarmer = new Dictionary<long, List<(string SaleCode, decimal SellingQuantity, decimal TotalAmount)>>();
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
                        SELECT Mobile FROM MiddlemanProfiles WHERE UserId = @mid OR Id = @mid;

                        SELECT Mobile FROM Users WHERE Id = @mid;

                        SELECT farmer_id, sale_code, buyer_mobile, quantity_dispatched, total_revenue
                        FROM farmer_my_sales
                        WHERE is_active = 1 AND buyer_category = 'Middleman';

                        SELECT farmer_id, sale_code, buyer_mobile, selling_quantity, total_amount
                        FROM farmer_sell_products
                        WHERE is_active = 1 AND buyer_category = 'Middleman' AND otp_status = 'Pending';";
                    var pMid = cmd.CreateParameter();
                    pMid.ParameterName = "@mid";
                    pMid.Value = middlemanId;
                    cmd.Parameters.Add(pMid);

                    await using var r = await cmd.ExecuteReaderAsync();
                    var mmMobiles = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
                    while (await r.ReadAsync())
                    {
                        var norm = NormalizeMobile(r.IsDBNull(0) ? null : r.GetString(0));
                        if (!string.IsNullOrEmpty(norm)) mmMobiles.Add(norm);
                    }

                    if (await r.NextResultAsync())
                    {
                        while (await r.ReadAsync())
                        {
                            var norm = NormalizeMobile(r.IsDBNull(0) ? null : r.GetString(0));
                            if (!string.IsNullOrEmpty(norm)) mmMobiles.Add(norm);
                        }
                    }

                    if (mmMobiles.Count > 0 && await r.NextResultAsync())
                    {
                        while (await r.ReadAsync())
                        {
                            var bMob = r.IsDBNull(2) ? null : r.GetString(2);
                            if (!mmMobiles.Contains(NormalizeMobile(bMob))) continue;
                            var fId = r.GetInt64(0);
                            if (!portalSalesByFarmer.TryGetValue(fId, out var lst))
                            {
                                lst = new List<(string, decimal, decimal)>();
                                portalSalesByFarmer[fId] = lst;
                            }
                            lst.Add((
                                r.IsDBNull(1) ? string.Empty : r.GetString(1),
                                r.IsDBNull(3) ? 0m : r.GetDecimal(3),
                                r.IsDBNull(4) ? 0m : r.GetDecimal(4)));
                        }
                    }

                    if (mmMobiles.Count > 0 && await r.NextResultAsync())
                    {
                        while (await r.ReadAsync())
                        {
                            var bMob = r.IsDBNull(2) ? null : r.GetString(2);
                            if (!mmMobiles.Contains(NormalizeMobile(bMob))) continue;
                            var fId = r.GetInt64(0);
                            if (!portalPendingByFarmer.TryGetValue(fId, out var lst))
                            {
                                lst = new List<(string, decimal, decimal)>();
                                portalPendingByFarmer[fId] = lst;
                            }
                            lst.Add((
                                r.IsDBNull(1) ? string.Empty : r.GetString(1),
                                r.IsDBNull(3) ? 0m : r.GetDecimal(3),
                                r.IsDBNull(4) ? 0m : r.GetDecimal(4)));
                        }
                    }
                }
                finally
                {
                    if (openedHere && conn.State == ConnectionState.Open) await conn.CloseAsync();
                }
            }
            catch { }

            foreach (var dto in items)
            {
                var b = balances.FirstOrDefault(x => x.Party == dto.FarmerId || x.Party == dto.Name || x.Party == dto.Id.ToString());
                if (b != null)
                {
                    if (b.TotalCount > 0) dto.TotalPurchases = b.TotalCount;
                    if (b.TotalValue > 0) dto.TotalPurchaseValue = b.TotalValue;
                    dto.TotalPaid = b.TotalPaid;
                    dto.OutstandingPayables = b.Outstanding;
                    dto.UnpaidCount = b.Unpaid;
                    dto.PartiallyPaidCount = b.Partial;
                    dto.PaidCount = b.Paid;
                }

                var normMob = NormalizeMobile(dto.Mobile);
                var matchedMm = mmPurchasesAll.Where(p =>
                    string.Equals(p.FarmerId, dto.FarmerId, StringComparison.OrdinalIgnoreCase) ||
                    string.Equals(p.FarmerId, dto.Id.ToString(), StringComparison.OrdinalIgnoreCase) ||
                    string.Equals(p.FarmerName, dto.Name, StringComparison.OrdinalIgnoreCase) ||
                    (!string.IsNullOrEmpty(normMob) && NormalizeMobile(p.FarmerMobile) == normMob))
                    .ToList();

                var seenCodes = matchedMm.Select(p => p.PurchaseCode.Trim()).ToHashSet(StringComparer.OrdinalIgnoreCase);
                int purchaseCount = matchedMm.Count;
                decimal qtySum = matchedMm.Sum(p => p.Quantity);
                decimal valSum = matchedMm.Sum(p => p.TotalAmount);
                int pendingCount = matchedMm.Count(p => !string.Equals(p.OtpStatus, "Confirmed", StringComparison.OrdinalIgnoreCase) && !string.Equals(p.Status, "Cancelled", StringComparison.OrdinalIgnoreCase) && !string.Equals(p.Status, "Draft", StringComparison.OrdinalIgnoreCase));

                if (portalFarmerIdByUser.TryGetValue(dto.Id, out var pfId))
                {
                    if (portalSalesByFarmer.TryGetValue(pfId, out var pfSales))
                    {
                        foreach (var ps in pfSales)
                        {
                            if (seenCodes.Add(ps.SaleCode.Trim()))
                            {
                                purchaseCount++;
                                qtySum += ps.QuantityDispatched;
                                valSum += ps.TotalRevenue;
                            }
                        }
                    }
                    if (portalPendingByFarmer.TryGetValue(pfId, out var pfPending))
                    {
                        foreach (var pp in pfPending)
                        {
                            if (seenCodes.Add(pp.SaleCode.Trim()))
                            {
                                purchaseCount++;
                                qtySum += pp.SellingQuantity;
                                valSum += pp.TotalAmount;
                                pendingCount++;
                            }
                        }
                    }
                }

                if (purchaseCount > dto.TotalPurchases) dto.TotalPurchases = purchaseCount;
                if (qtySum > dto.TotalQuantityPurchased) dto.TotalQuantityPurchased = qtySum;
                if (valSum > dto.TotalPurchaseValue) dto.TotalPurchaseValue = valSum;
                dto.PendingConfirmations = pendingCount;
            }

            return new MiddlemanFarmerPageDto
            {
                Items = items,
                TotalItems = totalItems,
                ActiveSupplying = activeSupplying,
                Page = page,
                PageSize = pageSize
            };
        }

        public async Task<MiddlemanFarmerDto?> GetFarmerByIdAsync(long middlemanId, string farmerId)
        {

            // 1. Check in Portal Farmers
            AgriPurchaseBilling.Domain.Entities.User? portalUser = null;
            if (long.TryParse(farmerId, out var uid))
            {
                portalUser = await _context.Users
                    .AsNoTracking()
                    .Include(u => u.Farmer)
                    .FirstOrDefaultAsync(u => u.Role == AgriPurchaseBilling.Domain.Enums.UserRole.Farmer && (u.Id == uid || (u.Farmer != null && u.Farmer.FarmerCode == farmerId)));
            }
            else
            {
                portalUser = await _context.Users
                    .AsNoTracking()
                    .Include(u => u.Farmer)
                    .FirstOrDefaultAsync(u => u.Role == AgriPurchaseBilling.Domain.Enums.UserRole.Farmer && u.Farmer != null && u.Farmer.FarmerCode == farmerId);
            }

            if (portalUser != null)
            {
                var regCropDtos = portalUser.Farmer != null
                    ? await _context.FarmerCrops
                        .AsNoTracking()
                        .Where(c => c.FarmerId == portalUser.Farmer.Id && c.IsActive && !string.IsNullOrWhiteSpace(c.CropName))
                        .OrderBy(c => c.CropName)
                        .Select(c => new RegisteredFarmerCropDto
                        {
                            CropId = c.Id,
                            CropName = c.CropName.Trim(),
                            CropVariety = c.CropVariety,
                            QualityGrade = c.QualityGrade,
                            Unit = string.IsNullOrWhiteSpace(c.Unit) ? "Quintal" : c.Unit.Trim(),
                            ExpectedPrice = c.ExpectedSellingPrice
                        })
                        .ToListAsync()
                    : new List<RegisteredFarmerCropDto>();

                var cropsList = regCropDtos.Count > 0
                    ? regCropDtos.Select(c => c.CropName).Distinct(StringComparer.OrdinalIgnoreCase).ToList()
                    : (!string.IsNullOrWhiteSpace(portalUser.Farmer?.PrimaryCrops)
                        ? portalUser.Farmer.PrimaryCrops.Split(',', StringSplitOptions.RemoveEmptyEntries).Select(c => c.Trim()).Where(c => !string.IsNullOrWhiteSpace(c)).Distinct(StringComparer.OrdinalIgnoreCase).ToList()
                        : new List<string>());

                return new MiddlemanFarmerDto
                {
                    Id = portalUser.Id,
                    MiddlemanId = middlemanId,
                    FarmerId = portalUser.Farmer?.FarmerCode ?? $"FAR-{portalUser.Id:D4}",
                    Name = portalUser.FullName,
                    Mobile = portalUser.Mobile,
                    Email = portalUser.Email,
                    Village = portalUser.Farmer?.Village ?? string.Empty,
                    Mandal = portalUser.Farmer?.Mandal,
                    District = portalUser.Farmer?.District ?? string.Empty,
                    State = portalUser.Farmer?.State ?? "Andhra Pradesh",
                    PinCode = portalUser.Farmer?.PinCode,
                    CompleteAddress = portalUser.Farmer?.Address ?? $"{portalUser.Farmer?.Village}, {portalUser.Farmer?.Mandal}, {portalUser.Farmer?.District}",
                    Crops = cropsList,
                    RegisteredCrops = regCropDtos,
                    Status = portalUser.IsActive ? "Active" : "Inactive",
                    Role = "Farmer",
                    UserType = "Farmer",
                    SourcePortal = "Farmer Portal",
                    CreatedAt = portalUser.CreatedAt,
                    UpdatedAt = portalUser.UpdatedAt
                };
            }

            // 2. Check offline Middleman farmers
            var queryable = _context.MiddlemanFarmers
                .AsNoTracking()
                .Where(x => x.MiddlemanId == middlemanId);

            MiddlemanFarmer? entity = null;
            if (long.TryParse(farmerId, out var id))
            {
                entity = await queryable.FirstOrDefaultAsync(x => x.Id == id || x.FarmerCode == farmerId);
            }
            else
            {
                entity = await queryable.FirstOrDefaultAsync(x => x.FarmerCode == farmerId);
            }

            if (entity != null)
            {
                var dto = MapToDto(entity);
                var outstanding = await _context.MiddlemanLedgers
                    .AsNoTracking()
                    .Where(x => x.MiddlemanId == middlemanId &&
                                (x.PartyId == dto.FarmerId || x.PartyId == dto.Id.ToString() || x.PartyName == dto.Name))
                    .SumAsync(x => x.OutstandingAmount);
                dto.OutstandingPayables = outstanding;
                return dto;
            }

            return null;
        }

        public async Task<MiddlemanFarmerDto> RegisterFarmerAsync(long middlemanId, RegisterFarmerRequest request)
        {
            var count = await _context.MiddlemanFarmers.CountAsync();
            var farmerCode = $"FAR-{(count + 1):D4}";

            var cropsStr = request.Crops != null && request.Crops.Count > 0
                ? string.Join(",", request.Crops)
                : "Paddy,Chilli";

            var entity = new MiddlemanFarmer
            {
                MiddlemanId = middlemanId,
                FarmerCode = farmerCode,
                Name = request.Name,
                Mobile = request.Mobile,
                Email = request.Email,
                Village = request.Village,
                Mandal = request.Mandal ?? request.Village,
                District = request.District,
                State = !string.IsNullOrWhiteSpace(request.State) ? request.State : "Andhra Pradesh",
                PinCode = request.PinCode,
                CompleteAddress = request.CompleteAddress,
                Crops = cropsStr,
                Notes = request.Notes,
                TotalPurchases = 0,
                TotalQuantityPurchased = 0,
                TotalPurchaseValue = 0,
                OutstandingPayables = 0,
                PendingConfirmations = 0,
                Status = "Active",
                CreatedAt = DateTime.UtcNow,
                UpdatedAt = DateTime.UtcNow
            };

            _context.MiddlemanFarmers.Add(entity);
            await _context.SaveChangesAsync();

            return MapToDto(entity);
        }

        public async Task<MiddlemanFarmerDto?> UpdateFarmerAsync(long middlemanId, string farmerId, UpdateFarmerRequest request)
        {
            var entity = await _context.MiddlemanFarmers
                .FirstOrDefaultAsync(x => (x.FarmerCode == farmerId || x.Id.ToString() == farmerId) &&
                                          x.MiddlemanId == middlemanId);

            if (entity == null) return null;

            if (!string.IsNullOrWhiteSpace(request.Name)) entity.Name = request.Name.Trim();
            if (!string.IsNullOrWhiteSpace(request.Mobile)) entity.Mobile = request.Mobile.Trim();
            if (request.Email != null) entity.Email = string.IsNullOrWhiteSpace(request.Email) ? null : request.Email.Trim();
            if (!string.IsNullOrWhiteSpace(request.Village)) entity.Village = request.Village.Trim();
            if (request.Mandal != null) entity.Mandal = string.IsNullOrWhiteSpace(request.Mandal) ? null : request.Mandal.Trim();
            if (!string.IsNullOrWhiteSpace(request.District)) entity.District = request.District.Trim();
            if (!string.IsNullOrWhiteSpace(request.State)) entity.State = request.State.Trim();
            if (request.PinCode != null) entity.PinCode = string.IsNullOrWhiteSpace(request.PinCode) ? null : request.PinCode.Trim();
            if (request.CompleteAddress != null) entity.CompleteAddress = string.IsNullOrWhiteSpace(request.CompleteAddress) ? null : request.CompleteAddress.Trim();
            if (request.Crops != null && request.Crops.Count > 0) entity.Crops = string.Join(",", request.Crops);
            if (request.Notes != null) entity.Notes = string.IsNullOrWhiteSpace(request.Notes) ? null : request.Notes.Trim();
            if (!string.IsNullOrWhiteSpace(request.Status)) entity.Status = request.Status.Trim();

            entity.UpdatedAt = DateTime.UtcNow;
            await _context.SaveChangesAsync();

            return MapToDto(entity);
        }

        private static string NormalizeMobile(string? mobile)
        {
            if (string.IsNullOrWhiteSpace(mobile)) return string.Empty;
            var digits = new string(mobile.Where(char.IsDigit).ToArray());
            return digits.Length > 10 ? digits[^10..] : digits;
        }

        private async Task<HashSet<string>> ResolveMiddlemanMobilesAsync(long middlemanId)
        {
            var mobiles = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            var profileMobile = await _context.MiddlemanProfiles.AsNoTracking()
                .Where(p => p.UserId == middlemanId || p.Id == middlemanId)
                .Select(p => p.Mobile)
                .FirstOrDefaultAsync();
            if (!string.IsNullOrWhiteSpace(profileMobile))
            {
                var m = NormalizeMobile(profileMobile);
                if (!string.IsNullOrEmpty(m)) mobiles.Add(m);
            }

            var userMobile = await _context.Users.AsNoTracking()
                .Where(u => u.Id == middlemanId)
                .Select(u => u.Mobile)
                .FirstOrDefaultAsync();
            if (!string.IsNullOrWhiteSpace(userMobile))
            {
                var m = NormalizeMobile(userMobile);
                if (!string.IsNullOrEmpty(m)) mobiles.Add(m);
            }
            return mobiles;
        }

        public async Task<bool> DeleteFarmerAsync(long middlemanId, string farmerId)
        {
            await MiddlemanSpHelper.ExecuteSpNonQueryAsync(
                _context,
                "sp_Middleman_DeleteFarmer",
                ("p_middleman_id", middlemanId),
                ("p_farmer_id", farmerId?.Trim() ?? string.Empty));
            return true;
        }

        public async Task<MiddlemanFarmerHistoryDto> GetFarmerHistoryAsync(long middlemanId, string farmerId)
        {
            var farmer = await GetFarmerByIdAsync(middlemanId, farmerId);
            var fName = farmer?.Name ?? "Farmer";
            var fCode = farmer?.FarmerId ?? farmerId;
            var fNormMobile = NormalizeMobile(farmer?.Mobile);

            var effectiveId = middlemanId;
            var allMmPurchases = await _context.MiddlemanPurchases
                .AsNoTracking()
                .Where(x => x.MiddlemanId == effectiveId)
                .OrderByDescending(x => x.PurchaseDate)
                .ToListAsync();

            var purchases = allMmPurchases.Where(x =>
                string.Equals(x.FarmerId, farmerId, StringComparison.OrdinalIgnoreCase) ||
                string.Equals(x.FarmerId, fCode, StringComparison.OrdinalIgnoreCase) ||
                (farmer != null && string.Equals(x.FarmerId, farmer.Id.ToString(), StringComparison.OrdinalIgnoreCase)) ||
                string.Equals(x.FarmerName, fName, StringComparison.OrdinalIgnoreCase) ||
                (!string.IsNullOrEmpty(fNormMobile) && NormalizeMobile(x.FarmerMobile) == fNormMobile))
                .ToList();

            var purchaseCodes = purchases.Select(p => p.PurchaseCode).Distinct().ToList();
            var ledgers = await _context.MiddlemanLedgers
                .AsNoTracking()
                .Where(x => x.MiddlemanId == effectiveId &&
                            ((x.TransactionId != null && purchaseCodes.Contains(x.TransactionId)) ||
                             x.PartyId == farmerId ||
                             x.PartyId == fCode ||
                             x.PartyName == fName))
                .ToListAsync();

            var ledgerIds = ledgers.Select(l => l.Id).Distinct().ToList();
            var payments = await _context.MiddlemanPayments
                .AsNoTracking()
                .Where(p => purchaseCodes.Contains(p.TransactionId) || (p.LedgerId.HasValue && ledgerIds.Contains(p.LedgerId.Value)))
                .OrderByDescending(p => p.PaymentDate)
                .ToListAsync();

            // Cross-portal sync: read Farmer Portal sales between this Farmer and this Middleman
            var farmerConfirmedByCode = new Dictionary<string, FarmerMySale>(StringComparer.OrdinalIgnoreCase);
            var farmerSellByCode = new Dictionary<string, FarmerSellProduct>(StringComparer.OrdinalIgnoreCase);

            try
            {
                var mmMobiles = await ResolveMiddlemanMobilesAsync(effectiveId);
                Farmer? portalFarmer = null;
                if (long.TryParse(farmerId, out var numericId))
                {
                    portalFarmer = await _context.Farmers.AsNoTracking().Include(f => f.User)
                        .FirstOrDefaultAsync(f => f.UserId == numericId || f.Id == numericId || f.FarmerCode == fCode);
                }
                else
                {
                    portalFarmer = await _context.Farmers.AsNoTracking().Include(f => f.User)
                        .FirstOrDefaultAsync(f => f.FarmerCode == fCode || f.FarmerCode == farmerId);
                }
                if (portalFarmer == null && !string.IsNullOrEmpty(fNormMobile))
                {
                    var allPortalFarmers = await _context.Farmers.AsNoTracking().Include(f => f.User).ToListAsync();
                    portalFarmer = allPortalFarmers.FirstOrDefault(f =>
                        NormalizeMobile(f.Mobile) == fNormMobile ||
                        NormalizeMobile(f.User?.Mobile) == fNormMobile);
                }

                if (portalFarmer != null)
                {
                    var purchaseCodeSet = new HashSet<string>(purchaseCodes, StringComparer.OrdinalIgnoreCase);

                    var mySales = await _context.FarmerMySales
                        .AsNoTracking()
                        .Where(s => s.FarmerId == portalFarmer.Id && s.IsActive && s.BuyerCategory == "Middleman")
                        .ToListAsync();
                    foreach (var s in mySales)
                    {
                        if (purchaseCodeSet.Contains(s.SaleCode.Trim()) ||
                            mmMobiles.Contains(NormalizeMobile(s.BuyerMobile)))
                        {
                            farmerConfirmedByCode[s.SaleCode.Trim()] = s;
                        }
                    }

                    var sellProducts = await _context.FarmerSellProducts
                        .AsNoTracking()
                        .Where(s => s.FarmerId == portalFarmer.Id && s.IsActive && s.BuyerCategory == "Middleman")
                        .ToListAsync();
                    foreach (var s in sellProducts)
                    {
                        if (purchaseCodeSet.Contains(s.SaleCode.Trim()) ||
                            mmMobiles.Contains(NormalizeMobile(s.BuyerMobile)))
                        {
                            farmerSellByCode[s.SaleCode.Trim()] = s;
                        }
                    }
                }
            }
            catch { }

            var seenCodes = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            var purchaseDtos = new List<MiddlemanPurchaseDto>();

            foreach (var x in purchases)
            {
                var codeKey = x.PurchaseCode.Trim();
                seenCodes.Add(codeKey);

                var ledger = ledgers.FirstOrDefault(l => l.TransactionId == x.PurchaseCode);
                var relPayments = payments.Where(p => p.TransactionId == x.PurchaseCode || (ledger != null && p.LedgerId == ledger.Id)).ToList();

                decimal total = x.TotalAmount;
                decimal paid = relPayments.Count > 0 ? relPayments.Sum(p => p.PaymentAmount) : (ledger != null ? ledger.SettledAmount : 0m);
                decimal outstanding = ledger != null ? ledger.OutstandingAmount : Math.Max(0m, total - paid);
                string paymentStatus = outstanding <= 0 ? "Paid" : (paid > 0 ? "Partially Paid" : "Unpaid");

                string resolvedStatus = x.Status;
                string resolvedOtpStatus = x.OtpStatus;
                if (farmerConfirmedByCode.ContainsKey(codeKey))
                {
                    resolvedStatus = "Completed";
                    resolvedOtpStatus = "Confirmed";
                }
                else if (farmerSellByCode.TryGetValue(codeKey, out var fs) &&
                         string.Equals(fs.OtpStatus, "Rejected", StringComparison.OrdinalIgnoreCase))
                {
                    resolvedStatus = "Cancelled";
                    resolvedOtpStatus = "Rejected";
                }

                purchaseDtos.Add(new MiddlemanPurchaseDto
                {
                    Id = x.Id,
                    MiddlemanId = x.MiddlemanId,
                    PurchaseId = x.PurchaseCode,
                    FarmerId = x.FarmerId,
                    FarmerName = x.FarmerName,
                    FarmerMobile = x.FarmerMobile,
                    CropName = x.CropName,
                    Variety = x.Variety,
                    QualityGrade = x.QualityGrade,
                    Quantity = x.Quantity,
                    Unit = x.Unit,
                    Rate = x.Rate,
                    Subtotal = x.Subtotal,
                    TransportationCharges = x.TransportationCharges,
                    LoadingCharges = x.LoadingCharges,
                    OtherCharges = x.OtherCharges,
                    AdditionalCharges = x.AdditionalCharges,
                    TotalAmount = x.TotalAmount,
                    PurchaseDate = x.PurchaseDate,
                    ExpectedPaymentDate = x.ExpectedPaymentDate,
                    PickupLocation = x.PickupLocation,
                    DeliveryDate = x.DeliveryDate,
                    Status = resolvedStatus,
                    OtpStatus = resolvedOtpStatus,
                    Notes = x.Notes,
                    PaidAmount = paid,
                    OutstandingAmount = outstanding,
                    PaymentStatus = paymentStatus,
                    PaymentHistory = relPayments.Select(MapPaymentToDto).ToList(),
                    CreatedAt = x.CreatedAt,
                    UpdatedAt = x.UpdatedAt
                });
            }

            // Include Farmer Portal-initiated confirmed sales to this Middleman
            foreach (var (code, s) in farmerConfirmedByCode)
            {
                if (!seenCodes.Add(code)) continue;
                bool isPaid = string.Equals(s.PaymentStatus, "Paid", StringComparison.OrdinalIgnoreCase) ||
                              string.Equals(s.PaymentStatus, "Settled", StringComparison.OrdinalIgnoreCase);
                purchaseDtos.Add(new MiddlemanPurchaseDto
                {
                    Id = s.Id,
                    MiddlemanId = effectiveId,
                    PurchaseId = s.SaleCode,
                    FarmerId = fCode,
                    FarmerName = fName,
                    FarmerMobile = farmer?.Mobile,
                    CropName = s.CropName,
                    Variety = s.CropVariety,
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
                bool isConfirmed = string.Equals(s.OtpStatus, "Confirmed", StringComparison.OrdinalIgnoreCase);
                bool isRejected = string.Equals(s.OtpStatus, "Rejected", StringComparison.OrdinalIgnoreCase);
                purchaseDtos.Add(new MiddlemanPurchaseDto
                {
                    Id = s.Id,
                    MiddlemanId = effectiveId,
                    PurchaseId = s.SaleCode,
                    FarmerId = fCode,
                    FarmerName = fName,
                    FarmerMobile = farmer?.Mobile,
                    CropName = s.CropName,
                    Variety = s.CropVariety,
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

            purchaseDtos = purchaseDtos
                .OrderByDescending(p => p.PurchaseDate)
                .ThenByDescending(p => p.Id)
                .ToList();

            var ledgerEntries = ledgers
                .OrderByDescending(x => x.Date)
                .Select(x =>
                {
                    var relPayments = payments.Where(p => p.LedgerId == x.Id || (!string.IsNullOrEmpty(x.TransactionId) && p.TransactionId == x.TransactionId)).ToList();
                    decimal paid = relPayments.Count > 0 ? relPayments.Sum(p => p.PaymentAmount) : x.SettledAmount;
                    decimal outstanding = x.OutstandingAmount;
                    string status = outstanding <= 0 ? "Paid" : (paid > 0 ? "Partially Paid" : "Unpaid");

                    return new MiddlemanLedgerDto
                    {
                        Id = x.Id,
                        LedgerId = x.LedgerCode,
                        Date = x.Date.ToString("yyyy-MM-dd"),
                        TransactionId = x.TransactionId,
                        Category = x.Category,
                        Description = x.Description,
                        PartyId = x.PartyId,
                        PartyName = x.PartyName,
                        PartyCategory = x.PartyCategory,
                        Debit = x.Debit,
                        Credit = x.Credit,
                        ProcessingExpenses = x.ProcessingExpenses,
                        SettledAmount = x.SettledAmount,
                        OutstandingAmount = x.OutstandingAmount,
                        ExpectedPaymentDate = x.ExpectedPaymentDate.HasValue ? x.ExpectedPaymentDate.Value.ToString("yyyy-MM-dd") : null,
                        Status = status,
                        PaymentHistory = relPayments.Select(MapPaymentToDto).ToList()
                    };
                })
                .ToList();

            return new MiddlemanFarmerHistoryDto
            {
                FarmerId = farmerId,
                FarmerName = fName,
                Purchases = purchaseDtos,
                LedgerEntries = ledgerEntries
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

        private static MiddlemanFarmerDto MapToDto(MiddlemanFarmer x)
        {
            var cropsList = !string.IsNullOrWhiteSpace(x.Crops)
                ? x.Crops.Split(',', StringSplitOptions.RemoveEmptyEntries).Select(c => c.Trim()).ToList()
                : new List<string>();

            return new MiddlemanFarmerDto
            {
                Id = x.Id,
                MiddlemanId = x.MiddlemanId,
                FarmerId = x.FarmerCode,
                Name = x.Name,
                Mobile = x.Mobile,
                Email = x.Email,
                Village = x.Village,
                Mandal = x.Mandal,
                District = x.District,
                State = x.State,
                PinCode = x.PinCode,
                CompleteAddress = x.CompleteAddress,
                Crops = cropsList,
                Notes = x.Notes,
                TotalPurchases = x.TotalPurchases,
                TotalQuantityPurchased = x.TotalQuantityPurchased,
                TotalPurchaseValue = x.TotalPurchaseValue,
                OutstandingPayables = x.OutstandingPayables,
                PendingConfirmations = x.PendingConfirmations,
                Status = x.Status,
                SourcePortal = "Middleman Offline",
                CreatedAt = x.CreatedAt,
                UpdatedAt = x.UpdatedAt
            };
        }

        private async Task EnsureSeedDataAsync(long middlemanId)
        {
            var exists = await _context.MiddlemanFarmers.AnyAsync(x => x.MiddlemanId == middlemanId);
            if (exists) return;

            var defaultFarmers = new List<MiddlemanFarmer>
            {
                new()
                {
                    MiddlemanId = middlemanId,
                    FarmerCode = "FAR-0001",
                    Name = "M. Chenna Reddy",
                    Mobile = "9849123450",
                    Email = "chenna.reddy@gmail.com",
                    Village = "Pedanandipadu",
                    Mandal = "Pedanandipadu",
                    District = "Guntur",
                    State = "Andhra Pradesh",
                    PinCode = "522235",
                    CompleteAddress = "Door No. 3-45, Main Bazar, Pedanandipadu Village, Guntur Dist.",
                    Crops = "Chilli,Cotton,Paddy",
                    Notes = "Premium Teja chilli producer. Consistent Grade-A quality.",
                    TotalPurchases = 6,
                    TotalQuantityPurchased = 450m,
                    TotalPurchaseValue = 1825000m,
                    OutstandingPayables = 175000m,
                    PendingConfirmations = 0,
                    Status = "Active",
                    CreatedAt = DateTime.UtcNow,
                    UpdatedAt = DateTime.UtcNow
                },
                new()
                {
                    MiddlemanId = middlemanId,
                    FarmerCode = "FAR-0002",
                    Name = "B. Srinivasulu",
                    Mobile = "9440187654",
                    Email = "",
                    Village = "Appikatla",
                    Mandal = "Bapatla",
                    District = "Bapatla",
                    State = "Andhra Pradesh",
                    PinCode = "522310",
                    CompleteAddress = "H.No. 1-12, Rythu Sangham Street, Appikatla, Bapatla Dist.",
                    Crops = "Paddy,Maize",
                    Notes = "Cultivates BPT 5204 fine rice paddy.",
                    TotalPurchases = 4,
                    TotalQuantityPurchased = 380m,
                    TotalPurchaseValue = 912000m,
                    OutstandingPayables = 0m,
                    PendingConfirmations = 1,
                    Status = "Active",
                    CreatedAt = DateTime.UtcNow,
                    UpdatedAt = DateTime.UtcNow
                },
                new()
                {
                    MiddlemanId = middlemanId,
                    FarmerCode = "FAR-0003",
                    Name = "G. Rama Krishna",
                    Mobile = "9989345612",
                    Email = "gramakrishna.farmer@yahoo.com",
                    Village = "Vemuru",
                    Mandal = "Vemuru",
                    District = "Guntur",
                    State = "Andhra Pradesh",
                    PinCode = "522261",
                    CompleteAddress = "Near Sub Station, Vemuru, Guntur Dist.",
                    Crops = "Maize,Groundnut",
                    Notes = "High-yield hybrid maize grower.",
                    TotalPurchases = 5,
                    TotalQuantityPurchased = 290m,
                    TotalPurchaseValue = 685000m,
                    OutstandingPayables = 45000m,
                    PendingConfirmations = 0,
                    Status = "Active",
                    CreatedAt = DateTime.UtcNow,
                    UpdatedAt = DateTime.UtcNow
                },
                new()
                {
                    MiddlemanId = middlemanId,
                    FarmerCode = "FAR-0004",
                    Name = "K. Tirupathi Rao",
                    Mobile = "9701238901",
                    Email = "",
                    Village = "Jannaram",
                    Mandal = "Jannaram",
                    District = "Mancherial",
                    State = "Telangana",
                    PinCode = "504205",
                    CompleteAddress = "Plot No 14, Agricultural Market Road, Jannaram.",
                    Crops = "Cotton,Paddy",
                    Notes = "Long-staple cotton specialist.",
                    TotalPurchases = 3,
                    TotalQuantityPurchased = 210m,
                    TotalPurchaseValue = 1470000m,
                    OutstandingPayables = 0m,
                    PendingConfirmations = 0,
                    Status = "Active",
                    CreatedAt = DateTime.UtcNow,
                    UpdatedAt = DateTime.UtcNow
                },
                new()
                {
                    MiddlemanId = middlemanId,
                    FarmerCode = "FAR-0005",
                    Name = "V. Satyanarayana",
                    Mobile = "9491234567",
                    Email = "vsatya.farmer@gmail.com",
                    Village = "Kovvur",
                    Mandal = "Kovvur",
                    District = "East Godavari",
                    State = "Andhra Pradesh",
                    PinCode = "534350",
                    CompleteAddress = "Godavari Bund Road, Kovvur, East Godavari Dist.",
                    Crops = "Wheat,Paddy",
                    Notes = "Organic and premium grain cultivator.",
                    TotalPurchases = 4,
                    TotalQuantityPurchased = 270m,
                    TotalPurchaseValue = 715500m,
                    OutstandingPayables = 35000m,
                    PendingConfirmations = 0,
                    Status = "Active",
                    CreatedAt = DateTime.UtcNow,
                    UpdatedAt = DateTime.UtcNow
                },
                new()
                {
                    MiddlemanId = middlemanId,
                    FarmerCode = "FAR-0006",
                    Name = "P. Ravindra Reddy",
                    Mobile = "9848012345",
                    Email = "",
                    Village = "Tenali",
                    Mandal = "Tenali",
                    District = "Guntur",
                    State = "Andhra Pradesh",
                    PinCode = "522201",
                    CompleteAddress = "Bose Road, Tenali, Guntur Dist.",
                    Crops = "Groundnut,Chilli",
                    Notes = "Specializes in bold seed groundnut pods.",
                    TotalPurchases = 2,
                    TotalQuantityPurchased = 140m,
                    TotalPurchaseValue = 952000m,
                    OutstandingPayables = 0m,
                    PendingConfirmations = 0,
                    Status = "Active",
                    CreatedAt = DateTime.UtcNow,
                    UpdatedAt = DateTime.UtcNow
                }
            };

            await _context.MiddlemanFarmers.AddRangeAsync(defaultFarmers);
            await _context.SaveChangesAsync();
        }
    }
}
