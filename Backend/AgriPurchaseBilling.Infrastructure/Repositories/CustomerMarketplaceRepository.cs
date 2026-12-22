using AgriPurchaseBilling.Application.DTOs;
using AgriPurchaseBilling.Application.Interfaces;
using AgriPurchaseBilling.Domain.Enums;
using AgriPurchaseBilling.Infrastructure.Data;
using Microsoft.EntityFrameworkCore;

namespace AgriPurchaseBilling.Infrastructure.Repositories
{
    public class CustomerMarketplaceRepository : ICustomerMarketplaceRepository
    {
        private readonly AppDbContext _context;

        public CustomerMarketplaceRepository(AppDbContext context)
        {
            _context = context;
        }

        private const decimal LowStockThreshold = 20m;

        private static readonly TimeZoneInfo BusinessTimeZone = ResolveBusinessTimeZone();

        public async Task<List<CustomerMarketplaceCategoryDto>> GetCategoriesAsync(
            CancellationToken cancellationToken = default)
        {
            var categories = await BuildEligibleBaseQuery(inStockOnly: true)
                .Where(x => x.Category.Trim().Length > 0)
                .GroupBy(x => x.Category)
                .Select(g => new CustomerMarketplaceCategoryDto
                {
                    Category = g.Key,
                    ProductCount = g.Count()
                })
                .OrderBy(c => c.Category)
                .ToListAsync(cancellationToken);

            return categories;
        }

        public async Task<CustomerMarketplacePagedProductsDto> GetProductsAsync(
            CustomerMarketplaceProductQueryDto query,
            CancellationToken cancellationToken = default)
        {
            var filtered = BuildEligibleBaseQuery(inStockOnly: false);

            // Apply stockStatus filter when provided; otherwise preserve existing inStockOnly behavior
            if (!string.IsNullOrWhiteSpace(query.StockStatus))
            {
                switch (query.StockStatus.ToLowerInvariant())
                {
                    case "in_stock":
                        filtered = filtered.Where(x => x.AvailableQuantity > LowStockThreshold);
                        break;
                    case "low_stock":
                        filtered = filtered.Where(x => x.AvailableQuantity > 0m && x.AvailableQuantity <= LowStockThreshold);
                        break;
                    case "out_of_stock":
                        filtered = filtered.Where(x => x.AvailableQuantity <= 0m);
                        break;
                    case "all":
                        break;
                }
            }
            else if (query.InStockOnly)
            {
                filtered = filtered.Where(x => x.AvailableQuantity > 0m);
            }

            if (!string.IsNullOrWhiteSpace(query.Category))
            {
                string cat = query.Category.Trim().ToLower();
                filtered = filtered.Where(x => x.Category.ToLower() == cat);
            }

            if (!string.IsNullOrWhiteSpace(query.Search))
            {
                string term = query.Search.Trim().ToLower();
                filtered = filtered.Where(x =>
                    x.ProductName.ToLower().Contains(term) ||
                    x.BrandName.ToLower().Contains(term) ||
                    x.ProductCode.ToLower().Contains(term) ||
                    x.Category.ToLower().Contains(term) ||
                    (x.District != null && x.District.ToLower().Contains(term)) ||
                    (x.State != null && x.State.ToLower().Contains(term)));
            }

            if (!string.IsNullOrWhiteSpace(query.Location))
            {
                string loc = query.Location.Trim().ToLower();
                filtered = filtered.Where(x =>
                    (x.District != null && x.District.ToLower().Contains(loc)) ||
                    (x.State != null && x.State.ToLower().Contains(loc)));
            }

            if (!string.IsNullOrWhiteSpace(query.District))
            {
                string dist = query.District.Trim().ToLower();
                filtered = filtered.Where(x => x.District != null && x.District.ToLower() == dist);
            }

            if (!string.IsNullOrWhiteSpace(query.State))
            {
                string st = query.State.Trim().ToLower();
                filtered = filtered.Where(x => x.State != null && x.State.ToLower() == st);
            }

            if (query.VendorId.HasValue)
            {
                long vid = query.VendorId.Value;
                filtered = filtered.Where(x => x.VendorId == vid);
            }

            if (query.MinPrice.HasValue)
            {
                decimal minPrice = query.MinPrice.Value;
                filtered = filtered.Where(x => x.SellingPrice >= minPrice);
            }

            if (query.MaxPrice.HasValue)
            {
                decimal maxPrice = query.MaxPrice.Value;
                filtered = filtered.Where(x => x.SellingPrice <= maxPrice);
            }

            IQueryable<MarketplaceProductProjection> ordered = query.SortBy switch
            {
                "popular" => filtered
                    .OrderByDescending(x => x.SoldQuantity)
                    .ThenByDescending(x => x.AvailableQuantity)
                    .ThenByDescending(x => x.CreatedAt)
                    .ThenByDescending(x => x.ProductId),
                "price_asc" => filtered.OrderBy(x => x.SellingPrice).ThenByDescending(x => x.ProductId),
                "price_desc" => filtered.OrderByDescending(x => x.SellingPrice).ThenByDescending(x => x.ProductId),
                _ => filtered.OrderByDescending(x => x.CreatedAt).ThenByDescending(x => x.ProductId)
            };

            int totalCount;
            List<MarketplaceProductProjection> rows;

            if (query.Page == 1)
            {
                rows = await ordered
                    .Take(query.PageSize + 1)
                    .ToListAsync(cancellationToken);

                if (rows.Count <= query.PageSize)
                {
                    totalCount = rows.Count;
                }
                else
                {
                    totalCount = await filtered.CountAsync(cancellationToken);
                    rows = rows.Take(query.PageSize).ToList();
                }
            }
            else
            {
                totalCount = await filtered.CountAsync(cancellationToken);
                if (totalCount == 0 || (query.Page - 1) * query.PageSize >= totalCount)
                {
                    int emptyTotalPages = totalCount == 0
                        ? 0
                        : (int)Math.Ceiling(totalCount / (double)query.PageSize);
                    return new CustomerMarketplacePagedProductsDto
                    {
                        Items = new List<CustomerMarketplaceProductDto>(),
                        Page = query.Page,
                        PageSize = query.PageSize,
                        TotalCount = totalCount,
                        TotalPages = emptyTotalPages,
                        HasNextPage = false,
                        HasPreviousPage = query.Page > 1 && totalCount > 0
                    };
                }

                rows = await ordered
                    .Skip((query.Page - 1) * query.PageSize)
                    .Take(query.PageSize)
                    .ToListAsync(cancellationToken);
            }

            await ApplyMiddlemanPendingReservationsAsync(rows, cancellationToken);
            if (query.InStockOnly)
            {
                rows = rows.Where(x => x.AvailableQuantity > 0m).ToList();
            }

            int totalPages = totalCount == 0
                ? 0
                : (int)Math.Ceiling(totalCount / (double)query.PageSize);

            var items = rows.Select(MapToProductDto).ToList();

            return new CustomerMarketplacePagedProductsDto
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

        public async Task<CustomerMarketplaceProductDetailDto?> GetProductByIdAsync(
            long productId,
            CancellationToken cancellationToken = default)
        {
            var row = await BuildEligibleBaseQuery(inStockOnly: false)
                .FirstOrDefaultAsync(x => x.ProductId == productId, cancellationToken);

            if (row == null)
            {
                return null;
            }

            await ApplyMiddlemanPendingReservationsAsync(new List<MarketplaceProductProjection> { row }, cancellationToken);

            return new CustomerMarketplaceProductDetailDto
            {
                ProductId = row.ProductId,
                ProductCode = row.ProductCode,
                ProductName = row.ProductName,
                Category = row.Category,
                AvailableQuantity = row.AvailableQuantity,
                Unit = row.Unit,
                SellingPrice = row.SellingPrice,
                StockStatus = ComputeStockStatus(row.AvailableQuantity),
                Status = row.Status,
                ImageUrl = string.IsNullOrWhiteSpace(row.ImageUrl) ? null : row.ImageUrl,
                VendorId = row.VendorId,
                SellerType = row.SellerType,
                FarmerCropId = row.FarmerCropId,
                MiddlemanInventoryId = row.MiddlemanInventoryId,
                MiddlemanUserId = row.MiddlemanUserId,
                VendorBusinessName = ResolveVendorBusinessName(row.ProfileBusinessName, row.UserFullName),
                PremisesAddress = string.IsNullOrWhiteSpace(row.PremisesAddress) ? null : row.PremisesAddress,
                VillageArea = string.IsNullOrWhiteSpace(row.VillageArea) ? null : row.VillageArea,
                Mandal = string.IsNullOrWhiteSpace(row.Mandal) ? null : row.Mandal,
                District = string.IsNullOrWhiteSpace(row.District) ? null : row.District,
                State = string.IsNullOrWhiteSpace(row.State) ? null : row.State,
                PinCode = string.IsNullOrWhiteSpace(row.PinCode) ? null : row.PinCode,
                Country = string.IsNullOrWhiteSpace(row.Country) ? null : row.Country,
                Latitude = row.Latitude,
                Longitude = row.Longitude,
                CreatedAt = row.CreatedAt,
                UpdatedAt = row.UpdatedAt
            };
        }

        /// <summary>
        /// Builds a strictly read-only base query of customer-eligible vendor products.
        /// Excludes orphan vendor records (must join to an active Vendor user + Vendors row),
        /// inactive vendor profiles (if profile exists), inactive products, expired products,
        /// and optionally zero-stock products. Never selects ProductionCost, ProfitMarginPercentage,
        /// or private user credentials.
        /// </summary>
        private IQueryable<MarketplaceProductProjection> BuildEligibleBaseQuery(bool inStockOnly)
        {
            DateTime todayBusinessDate = GetBusinessTodayDate(DateTime.UtcNow);

            var vendorQuery = from p in _context.VendorFinishedProducts.AsNoTracking()
                              join v in _context.Vendors.AsNoTracking() on p.VendorId equals v.Id
                              join u in _context.Users.AsNoTracking() on v.UserId equals u.Id
                              join vp in _context.VendorProfiles.AsNoTracking() on v.Id equals vp.VendorId into vpGroup
                              from vp in vpGroup.DefaultIfEmpty()
                              where u.Role == UserRole.Vendor
                                 && u.IsActive
                                 && (vp == null || vp.IsActive)
                                 && p.Status != null && p.Status.ToLower() == "active"
                                 && p.ExpiryDate >= todayBusinessDate
                                 && (!inStockOnly || p.AvailableQuantity > 0m)
                              select new MarketplaceProductProjection
                              {
                                  ProductId = p.Id,
                                  ProductCode = p.ProductCode,
                                  ProductName = p.ProductName,
                                  Category = p.Category,
                                  SourceRawMaterial = p.SourceRawMaterial,
                                  BrandName = p.BrandName,
                                  Packaging = p.Packaging,
                                  AvailableQuantity = p.AvailableQuantity,
                                  SoldQuantity = p.SoldQuantity,
                                  Unit = p.Unit,
                                  SellingPrice = p.SellingPrice,
                                  Status = p.Status,
                                  MfgDate = p.MfgDate,
                                  ExpiryDate = (DateTime?)p.ExpiryDate,
                                  ImageUrl = p.ImageUrl,
                                  CreatedAt = p.CreatedAt,
                                  UpdatedAt = p.UpdatedAt,
                                  VendorId = v.Id,
                                  VendorUserId = u.Id,
                                  VendorCode = v.VendorCode,
                                  UserFullName = u.FullName,
                                  ProfileBusinessName = vp != null ? vp.BusinessName : null,
                                  VendorIsVerified = vp != null && vp.IsVerified,
                                  District = vp != null ? vp.District : null,
                                  State = vp != null ? vp.State : null,
                                  PremisesAddress = (string?)null,
                                  VillageArea = (string?)null,
                                  Mandal = (string?)null,
                                  PinCode = (string?)null,
                                  Country = (string?)null,
                                  Latitude = (decimal?)null,
                                  Longitude = (decimal?)null,
                                  SellerType = "Vendor",
                                  FarmerCropId = null,
                                  MiddlemanInventoryId = null,
                                  MiddlemanUserId = null
                              };

            var farmerQuery = from fc in _context.FarmerCrops.AsNoTracking()
                              join f in _context.Farmers.AsNoTracking() on fc.FarmerId equals f.Id
                              join u in _context.Users.AsNoTracking() on f.UserId equals u.Id
                              where u.Role == UserRole.Farmer
                                 && u.IsActive
                                 && fc.IsActive
                                 && fc.Status != null && (fc.Status.ToLower() == "ready to sell" || fc.Status.ToLower() == "low stock")
                                 && fc.CropName.Trim().ToLower() != "paddy"
                                 && fc.ExpectedSellingPrice > 0m
                                 && (!inStockOnly || fc.AvailableQuantity > 0m)
                              select new MarketplaceProductProjection
                              {
                                  ProductId = fc.Id,
                                  ProductCode = fc.CropCode,
                                  ProductName = fc.CropName,
                                  Category = fc.CropCategory,
                                  SourceRawMaterial = fc.CropVariety,
                                  BrandName = EF.Functions.Collate(f.FarmName ?? u.FullName, "utf8mb4_unicode_ci"),
                                  Packaging = fc.QualityGrade ?? string.Empty,
                                  AvailableQuantity = fc.AvailableQuantity,
                                  SoldQuantity = fc.SoldQuantity,
                                  Unit = fc.Unit,
                                  SellingPrice = fc.ExpectedSellingPrice,
                                  Status = fc.Status,
                                  MfgDate = fc.HarvestDate,
                                  ExpiryDate = (DateTime?)null,
                                  ImageUrl = null,
                                  CreatedAt = fc.CreatedAt,
                                  UpdatedAt = fc.UpdatedAt,
                                  VendorId = 0L,
                                  VendorUserId = u.Id,
                                  VendorCode = f.FarmerCode,
                                  UserFullName = u.FullName,
                                  ProfileBusinessName = f.FarmName,
                                  VendorIsVerified = true,
                                  District = f.District,
                                  State = f.State,
                                  PremisesAddress = (string?)null,
                                  VillageArea = (string?)null,
                                  Mandal = (string?)null,
                                  PinCode = (string?)null,
                                  Country = (string?)null,
                                  Latitude = (decimal?)null,
                                  Longitude = (decimal?)null,
                                  SellerType = "Farmer",
                                  FarmerCropId = fc.Id,
                                  MiddlemanInventoryId = null,
                                  MiddlemanUserId = null
                              };

            var middlemanQuery = from mi in _context.MiddlemanInventories.AsNoTracking()
                                 join u in _context.Users.AsNoTracking() on mi.MiddlemanId equals u.Id
                                 join mp in _context.MiddlemanProfiles.AsNoTracking() on u.Id equals mp.UserId into mpGroup
                                 from mp in mpGroup.DefaultIfEmpty()
                                 where u.Role == UserRole.Middleman
                                    && u.IsActive
                                    && mi.AvailableQuantity > 0m
                                    && mi.CropName != null && mi.CropName.Trim().Length > 0
                                    && (mi.AverageCost > 0m || mi.PurchaseRate > 0m)
                                 select new MarketplaceProductProjection
                                 {
                                     ProductId = mi.Id,
                                     ProductCode = EF.Functions.Collate(mi.StockCode, "utf8mb4_unicode_ci"),
                                     ProductName = EF.Functions.Collate(mi.CropName, "utf8mb4_unicode_ci"),
                                     Category = "Agricultural Produce",
                                     SourceRawMaterial = EF.Functions.Collate(mi.CropVariety ?? "Standard", "utf8mb4_unicode_ci"),
                                     BrandName = EF.Functions.Collate(mp != null && mp.RegisteredBusinessName != null && mp.RegisteredBusinessName != "" ? mp.RegisteredBusinessName : u.FullName, "utf8mb4_unicode_ci"),
                                     Packaging = EF.Functions.Collate(mi.QualityGrade ?? "Grade A", "utf8mb4_unicode_ci"),
                                     AvailableQuantity = mi.AvailableQuantity,
                                     SoldQuantity = mi.SoldQuantity,
                                     Unit = EF.Functions.Collate(mi.Unit, "utf8mb4_unicode_ci"),
                                     SellingPrice = mi.AverageCost > 0m ? mi.AverageCost : mi.PurchaseRate,
                                     Status = EF.Functions.Collate(mi.Status, "utf8mb4_unicode_ci"),
                                     MfgDate = mi.PurchaseDate,
                                     ExpiryDate = (DateTime?)null,
                                     ImageUrl = null,
                                     CreatedAt = mi.CreatedAt,
                                     UpdatedAt = mi.UpdatedAt,
                                     VendorId = 0L,
                                     VendorUserId = u.Id,
                                     VendorCode = EF.Functions.Collate(mp != null && mp.MiddlemanPortalId != null ? mp.MiddlemanPortalId : ("MID-" + u.Id), "utf8mb4_unicode_ci"),
                                     UserFullName = EF.Functions.Collate(u.FullName, "utf8mb4_unicode_ci"),
                                     ProfileBusinessName = mp != null ? EF.Functions.Collate(mp.RegisteredBusinessName, "utf8mb4_unicode_ci") : null,
                                     VendorIsVerified = true,
                                     District = mp != null ? EF.Functions.Collate(mp.District ?? mp.VillageArea, "utf8mb4_unicode_ci") : null,
                                     State = mp != null ? EF.Functions.Collate(mp.State, "utf8mb4_unicode_ci") : null,
                                     PremisesAddress = mp != null ? EF.Functions.Collate(mp.PremisesAddress, "utf8mb4_unicode_ci") : null,
                                     VillageArea = mp != null ? EF.Functions.Collate(mp.VillageArea, "utf8mb4_unicode_ci") : null,
                                     Mandal = mp != null ? EF.Functions.Collate(mp.Mandal, "utf8mb4_unicode_ci") : null,
                                     PinCode = mp != null ? EF.Functions.Collate(mp.PinCode, "utf8mb4_unicode_ci") : null,
                                     Country = mp != null ? EF.Functions.Collate(mp.Country, "utf8mb4_unicode_ci") : null,
                                     Latitude = mp != null ? mp.Latitude : null,
                                     Longitude = mp != null ? mp.Longitude : null,
                                     SellerType = "Middleman",
                                     FarmerCropId = null,
                                     MiddlemanInventoryId = mi.Id,
                                     MiddlemanUserId = u.Id
                                 };

            return vendorQuery.Concat(farmerQuery).Concat(middlemanQuery);
        }

        private static CustomerMarketplaceProductDto MapToProductDto(MarketplaceProductProjection row)
        {
            return new CustomerMarketplaceProductDto
            {
                ProductId = row.ProductId,
                ProductCode = row.ProductCode,
                ProductName = row.ProductName,
                Category = row.Category,
                AvailableQuantity = row.AvailableQuantity,
                Unit = row.Unit,
                SellingPrice = row.SellingPrice,
                StockStatus = ComputeStockStatus(row.AvailableQuantity),
                ImageUrl = string.IsNullOrWhiteSpace(row.ImageUrl) ? null : row.ImageUrl,
                VendorId = row.VendorId,
                SellerType = row.SellerType,
                FarmerCropId = row.FarmerCropId,
                MiddlemanInventoryId = row.MiddlemanInventoryId,
                MiddlemanUserId = row.MiddlemanUserId,
                VendorBusinessName = ResolveVendorBusinessName(row.ProfileBusinessName, row.UserFullName),
                PremisesAddress = string.IsNullOrWhiteSpace(row.PremisesAddress) ? null : row.PremisesAddress,
                VillageArea = string.IsNullOrWhiteSpace(row.VillageArea) ? null : row.VillageArea,
                Mandal = string.IsNullOrWhiteSpace(row.Mandal) ? null : row.Mandal,
                District = string.IsNullOrWhiteSpace(row.District) ? null : row.District,
                State = string.IsNullOrWhiteSpace(row.State) ? null : row.State,
                PinCode = string.IsNullOrWhiteSpace(row.PinCode) ? null : row.PinCode,
                Country = string.IsNullOrWhiteSpace(row.Country) ? null : row.Country,
                Latitude = row.Latitude,
                Longitude = row.Longitude,
                CreatedAt = row.CreatedAt
            };
        }

        public static string ComputeStockStatus(decimal availableQty)
        {
            if (availableQty <= 0m) return "Out of Stock";
            if (availableQty <= LowStockThreshold) return "Low Stock";
            return "In Stock";
        }

        public static DateTime GetBusinessTodayDate(DateTime utcNow)
        {
            DateTime normalizedUtc = utcNow.Kind == DateTimeKind.Utc
                ? utcNow
                : DateTime.SpecifyKind(utcNow, DateTimeKind.Utc);
            return TimeZoneInfo.ConvertTimeFromUtc(normalizedUtc, BusinessTimeZone).Date;
        }

        private static TimeZoneInfo ResolveBusinessTimeZone()
        {
            foreach (string tzId in new[] { "Asia/Kolkata", "India Standard Time" })
            {
                try
                {
                    return TimeZoneInfo.FindSystemTimeZoneById(tzId);
                }
                catch (TimeZoneNotFoundException)
                {
                }
                catch (InvalidTimeZoneException)
                {
                }
            }

            return TimeZoneInfo.CreateCustomTimeZone(
                "Asia/Kolkata",
                TimeSpan.FromHours(5.5),
                "India Standard Time",
                "India Standard Time");
        }

        private static string ResolveVendorBusinessName(string? profileBusinessName, string userFullName)
        {
            return !string.IsNullOrWhiteSpace(profileBusinessName)
                ? profileBusinessName.Trim()
                : userFullName.Trim();
        }

        private async Task ApplyMiddlemanPendingReservationsAsync(
            List<MarketplaceProductProjection> rows,
            CancellationToken cancellationToken)
        {
            var mmUserIds = rows
                .Where(r => string.Equals(r.SellerType, "Middleman", StringComparison.OrdinalIgnoreCase) && r.MiddlemanUserId.HasValue && r.MiddlemanUserId.Value > 0)
                .Select(r => r.MiddlemanUserId!.Value)
                .Distinct()
                .ToList();

            if (mmUserIds.Count == 0)
            {
                return;
            }

            var userIdsParam = string.Join(",", mmUserIds);
            var batches = new List<(long InvId, long MiddlemanId, string CropKey, decimal AvailQty, string Unit)>();
            var pendingKgByUserCrop = new Dictionary<(long MiddlemanId, string CropKey), decimal>();

            var conn = _context.Database.GetDbConnection();
            bool openedHere = conn.State != System.Data.ConnectionState.Open;
            if (openedHere)
            {
                await conn.OpenAsync(cancellationToken);
            }

            try
            {
                await using (var invCmd = conn.CreateCommand())
                {
                    invCmd.CommandText = "CALL sp_VendorPartners_GetMiddlemanInventoryByUserIds(@p_user_ids);";
                    var p = invCmd.CreateParameter();
                    p.ParameterName = "@p_user_ids";
                    p.Value = userIdsParam;
                    invCmd.Parameters.Add(p);

                    await using var r = await invCmd.ExecuteReaderAsync(cancellationToken);
                    while (await r.ReadAsync(cancellationToken))
                    {
                        batches.Add((
                            Convert.ToInt64(r["id"]),
                            Convert.ToInt64(r["middleman_id"]),
                            NormalizeCropKey(r["crop_name"]?.ToString()),
                            Convert.ToDecimal(r["available_quantity"]),
                            r["unit"]?.ToString() ?? "Quintal"
                        ));
                    }
                }

                await using (var resCmd = conn.CreateCommand())
                {
                    resCmd.CommandText = "CALL sp_MiddlemanGetPendingReservedByUserIds(@p_user_ids);";
                    var p = resCmd.CreateParameter();
                    p.ParameterName = "@p_user_ids";
                    p.Value = userIdsParam;
                    resCmd.Parameters.Add(p);

                    await using var r = await resCmd.ExecuteReaderAsync(cancellationToken);
                    while (await r.ReadAsync(cancellationToken))
                    {
                        var mmId = Convert.ToInt64(r["middleman_id"]);
                        var cropKey = NormalizeCropKey(r["norm_crop"]?.ToString());
                        var pendingKg = Convert.ToDecimal(r["pending_kg"]);
                        if (mmId > 0 && !string.IsNullOrEmpty(cropKey) && pendingKg > 0m)
                        {
                            var key = (mmId, cropKey);
                            pendingKgByUserCrop[key] = pendingKgByUserCrop.GetValueOrDefault(key) + pendingKg;
                        }
                    }
                }
            }
            finally
            {
                if (openedHere && conn.State == System.Data.ConnectionState.Open)
                {
                    await conn.CloseAsync();
                }
            }

            if (pendingKgByUserCrop.Count == 0)
            {
                return;
            }

            var netAvailByInvId = new Dictionary<long, decimal>();
            foreach (var group in batches.GroupBy(b => (b.MiddlemanId, b.CropKey)))
            {
                decimal remainingReserveKg = pendingKgByUserCrop.GetValueOrDefault((group.Key.MiddlemanId, group.Key.CropKey));
                foreach (var b in group)
                {
                    decimal factor = UnitToKgFactor(b.Unit);
                    decimal availKg = Math.Max(0m, b.AvailQty * factor);
                    if (remainingReserveKg > 0m && availKg > 0m)
                    {
                        decimal takeKg = Math.Min(availKg, remainingReserveKg);
                        availKg -= takeKg;
                        remainingReserveKg -= takeKg;
                    }
                    netAvailByInvId[b.InvId] = Math.Round(availKg / factor, 2, MidpointRounding.AwayFromZero);
                }
            }

            foreach (var row in rows)
            {
                if (!string.Equals(row.SellerType, "Middleman", StringComparison.OrdinalIgnoreCase) || !row.MiddlemanInventoryId.HasValue)
                {
                    continue;
                }
                if (netAvailByInvId.TryGetValue(row.MiddlemanInventoryId.Value, out var netQty))
                {
                    row.AvailableQuantity = Math.Max(0m, netQty);
                }
            }
        }

        private static string NormalizeCropKey(string? cropName)
        {
            if (string.IsNullOrWhiteSpace(cropName)) return string.Empty;
            var sb = new System.Text.StringBuilder(cropName.Length);
            foreach (var ch in cropName.Trim().ToLowerInvariant())
            {
                if (char.IsLetterOrDigit(ch)) sb.Append(ch);
            }
            return sb.ToString();
        }

        private static decimal UnitToKgFactor(string? unit)
        {
            var u = (unit ?? string.Empty).Trim().ToLowerInvariant();
            if (u.StartsWith("ton") || u is "mt" or "metric ton" or "t") return 1000m;
            if (u.StartsWith("quin") || u.StartsWith("qtl")) return 100m;
            if (u.StartsWith("bag")) return 50m;
            if (u is "g" or "gm" or "gms" || u.Contains("gram")) return 0.001m;
            return 1m;
        }

        private sealed class MarketplaceProductProjection
        {
            public long ProductId { get; set; }
            public string ProductCode { get; set; } = string.Empty;
            public string ProductName { get; set; } = string.Empty;
            public string Category { get; set; } = string.Empty;
            public string SourceRawMaterial { get; set; } = string.Empty;
            public string BrandName { get; set; } = string.Empty;
            public string Packaging { get; set; } = string.Empty;
            public decimal AvailableQuantity { get; set; }
            public decimal SoldQuantity { get; set; }
            public string Unit { get; set; } = string.Empty;
            public decimal SellingPrice { get; set; }
            public string Status { get; set; } = string.Empty;
            public DateTime MfgDate { get; set; }
            public DateTime? ExpiryDate { get; set; }
            public string? ImageUrl { get; set; }
            public DateTime CreatedAt { get; set; }
            public DateTime UpdatedAt { get; set; }
            public long VendorId { get; set; }
            public long VendorUserId { get; set; }
            public string VendorCode { get; set; } = string.Empty;
            public string UserFullName { get; set; } = string.Empty;
            public string? ProfileBusinessName { get; set; }
            public bool VendorIsVerified { get; set; }
            public string? PremisesAddress { get; set; }
            public string? VillageArea { get; set; }
            public string? Mandal { get; set; }
            public string? District { get; set; }
            public string? State { get; set; }
            public string? PinCode { get; set; }
            public string? Country { get; set; }
            public decimal? Latitude { get; set; }
            public decimal? Longitude { get; set; }
            public string SellerType { get; set; } = "Vendor";
            public long? FarmerCropId { get; set; }
            public long? MiddlemanInventoryId { get; set; }
            public long? MiddlemanUserId { get; set; }
        }
    }
}

