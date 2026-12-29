using System.Data;
using System.Data.Common;
using AgriPurchaseBilling.Application.DTOs;
using AgriPurchaseBilling.Application.Interfaces;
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

        public async Task<CustomerResolvedLocationResult> ResolveCustomerLocationAsync(
            long customerUserId,
            long? deliveryAddressId = null,
            CancellationToken cancellationToken = default)
        {
            var conn = _context.Database.GetDbConnection();
            bool openedHere = conn.State != ConnectionState.Open;
            if (openedHere) await conn.OpenAsync(cancellationToken);

            try
            {
                await using var cmd = conn.CreateCommand();
                cmd.CommandText = "CALL sp_customer_marketplace_resolve_location(@p_uid, @p_addr_id);";
                AddParam(cmd, "@p_uid", customerUserId);
                AddParam(cmd, "@p_addr_id", deliveryAddressId.HasValue && deliveryAddressId.Value > 0 ? deliveryAddressId.Value : DBNull.Value);

                await using var r = await cmd.ExecuteReaderAsync(cancellationToken);
                if (!await r.ReadAsync(cancellationToken))
                {
                    return new CustomerResolvedLocationResult("ADDRESS_NOT_FOUND", null, null, null);
                }

                string status = r["status"]?.ToString() ?? "ADDRESS_NOT_FOUND";
                long? addrId = r["address_id"] == DBNull.Value ? null : Convert.ToInt64(r["address_id"]);
                double? lat = r["latitude"] == DBNull.Value ? null : Convert.ToDouble(r["latitude"]);
                double? lng = r["longitude"] == DBNull.Value ? null : Convert.ToDouble(r["longitude"]);

                return new CustomerResolvedLocationResult(status, addrId, lat, lng);
            }
            finally
            {
                if (openedHere && conn.State == ConnectionState.Open) await conn.CloseAsync();
            }
        }

        public async Task<List<CustomerMarketplaceCategoryDto>> GetCategoriesAsync(
            double customerLatitude,
            double customerLongitude,
            double maxRadiusKm,
            CancellationToken cancellationToken = default)
        {
            DateTime todayBusinessDate = GetBusinessTodayDate(DateTime.UtcNow);
            var categories = new List<CustomerMarketplaceCategoryDto>();

            var conn = _context.Database.GetDbConnection();
            bool openedHere = conn.State != ConnectionState.Open;
            if (openedHere) await conn.OpenAsync(cancellationToken);

            try
            {
                await using var cmd = conn.CreateCommand();
                cmd.CommandText = "CALL sp_customer_marketplace_categories_get(@p_lat, @p_lng, @p_radius, @p_today);";
                AddParam(cmd, "@p_lat", customerLatitude);
                AddParam(cmd, "@p_lng", customerLongitude);
                AddParam(cmd, "@p_radius", maxRadiusKm);
                AddParam(cmd, "@p_today", todayBusinessDate);

                await using var r = await cmd.ExecuteReaderAsync(cancellationToken);
                while (await r.ReadAsync(cancellationToken))
                {
                    categories.Add(new CustomerMarketplaceCategoryDto
                    {
                        Category = r["Category"]?.ToString() ?? string.Empty,
                        ProductCount = Convert.ToInt32(r["ProductCount"])
                    });
                }
            }
            finally
            {
                if (openedHere && conn.State == ConnectionState.Open) await conn.CloseAsync();
            }

            return categories;
        }

        public async Task<CustomerMarketplacePagedProductsDto> GetProductsAsync(
            CustomerMarketplaceProductQueryDto query,
            double customerLatitude,
            double customerLongitude,
            double maxRadiusKm,
            CancellationToken cancellationToken = default)
        {
            DateTime todayBusinessDate = GetBusinessTodayDate(DateTime.UtcNow);
            int totalCount = 0;
            var rows = new List<MarketplaceProductProjection>();

            var conn = _context.Database.GetDbConnection();
            bool openedHere = conn.State != ConnectionState.Open;
            if (openedHere) await conn.OpenAsync(cancellationToken);

            try
            {
                await using var cmd = conn.CreateCommand();
                cmd.CommandText =
                    "CALL sp_customer_marketplace_products_get(" +
                    "@p_lat, @p_lng, @p_radius, @p_today, " +
                    "@p_cat, @p_search, @p_loc, @p_dist, @p_state, " +
                    "@p_vendor_id, @p_min_price, @p_max_price, " +
                    "@p_stock, @p_in_stock, @p_sort, @p_page, @p_page_size);";

                AddParam(cmd, "@p_lat", customerLatitude);
                AddParam(cmd, "@p_lng", customerLongitude);
                AddParam(cmd, "@p_radius", maxRadiusKm);
                AddParam(cmd, "@p_today", todayBusinessDate);
                AddParam(cmd, "@p_cat", DbStr(query.Category));
                AddParam(cmd, "@p_search", DbStr(query.Search));
                AddParam(cmd, "@p_loc", DbStr(query.Location));
                AddParam(cmd, "@p_dist", DbStr(query.District));
                AddParam(cmd, "@p_state", DbStr(query.State));
                AddParam(cmd, "@p_vendor_id", query.VendorId.HasValue ? query.VendorId.Value : DBNull.Value);
                AddParam(cmd, "@p_min_price", query.MinPrice.HasValue ? query.MinPrice.Value : DBNull.Value);
                AddParam(cmd, "@p_max_price", query.MaxPrice.HasValue ? query.MaxPrice.Value : DBNull.Value);
                AddParam(cmd, "@p_stock", DbStr(query.StockStatus));
                AddParam(cmd, "@p_in_stock", query.InStockOnly ? 1 : 0);
                AddParam(cmd, "@p_sort", DbStr(query.SortBy) == DBNull.Value ? "recent" : query.SortBy!);
                AddParam(cmd, "@p_page", query.Page);
                AddParam(cmd, "@p_page_size", query.PageSize);

                await using var r = await cmd.ExecuteReaderAsync(cancellationToken);
                if (await r.ReadAsync(cancellationToken))
                {
                    totalCount = Convert.ToInt32(r["total_count"]);
                }

                if (await r.NextResultAsync(cancellationToken))
                {
                    while (await r.ReadAsync(cancellationToken))
                    {
                        rows.Add(ReadProjection(r));
                    }
                }
            }
            finally
            {
                if (openedHere && conn.State == ConnectionState.Open) await conn.CloseAsync();
            }

            if (rows.Count > 0)
            {
                await ApplyMiddlemanPendingReservationsAsync(rows, cancellationToken);
                if (query.InStockOnly && string.IsNullOrWhiteSpace(query.StockStatus))
                {
                    rows = rows.Where(x => x.AvailableQuantity > 0m).ToList();
                }
            }

            int totalPages = totalCount == 0
                ? 0
                : (int)Math.Ceiling(totalCount / (double)query.PageSize);

            return new CustomerMarketplacePagedProductsDto
            {
                Items = rows.Select(MapToProductDto).ToList(),
                Page = query.Page,
                PageSize = query.PageSize,
                TotalCount = totalCount,
                TotalPages = totalPages,
                HasNextPage = query.Page < totalPages,
                HasPreviousPage = query.Page > 1 && totalCount > 0
            };
        }

        public async Task<CustomerMarketplaceProductDetailDto?> GetProductByIdAsync(
            long productId,
            double customerLatitude,
            double customerLongitude,
            double maxRadiusKm,
            CancellationToken cancellationToken = default)
        {
            DateTime todayBusinessDate = GetBusinessTodayDate(DateTime.UtcNow);
            MarketplaceProductProjection? row = null;

            var conn = _context.Database.GetDbConnection();
            bool openedHere = conn.State != ConnectionState.Open;
            if (openedHere) await conn.OpenAsync(cancellationToken);

            try
            {
                await using var cmd = conn.CreateCommand();
                cmd.CommandText = "CALL sp_customer_marketplace_product_by_id_get(@p_pid, @p_lat, @p_lng, @p_radius, @p_today);";
                AddParam(cmd, "@p_pid", productId);
                AddParam(cmd, "@p_lat", customerLatitude);
                AddParam(cmd, "@p_lng", customerLongitude);
                AddParam(cmd, "@p_radius", maxRadiusKm);
                AddParam(cmd, "@p_today", todayBusinessDate);

                await using var r = await cmd.ExecuteReaderAsync(cancellationToken);
                if (await r.ReadAsync(cancellationToken))
                {
                    row = ReadProjection(r);
                }
            }
            finally
            {
                if (openedHere && conn.State == ConnectionState.Open) await conn.CloseAsync();
            }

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
                VendorBusinessName = row.SellerName,
                PremisesAddress = string.IsNullOrWhiteSpace(row.PremisesAddress) ? null : row.PremisesAddress,
                VillageArea = string.IsNullOrWhiteSpace(row.VillageArea) ? null : row.VillageArea,
                Mandal = string.IsNullOrWhiteSpace(row.Mandal) ? null : row.Mandal,
                District = string.IsNullOrWhiteSpace(row.District) ? null : row.District,
                State = string.IsNullOrWhiteSpace(row.State) ? null : row.State,
                PinCode = string.IsNullOrWhiteSpace(row.PinCode) ? null : row.PinCode,
                Country = string.IsNullOrWhiteSpace(row.Country) ? null : row.Country,
                Latitude = null,
                Longitude = null,
                CreatedAt = row.CreatedAt,
                UpdatedAt = row.UpdatedAt
            };
        }

        private static MarketplaceProductProjection ReadProjection(DbDataReader r)
        {
            return new MarketplaceProductProjection
            {
                ProductId = Convert.ToInt64(r["product_id"]),
                ProductCode = ReadStr(r, "product_code") ?? string.Empty,
                ProductName = ReadStr(r, "product_name") ?? string.Empty,
                Category = ReadStr(r, "category") ?? string.Empty,
                AvailableQuantity = Convert.ToDecimal(r["available_quantity"]),
                SoldQuantity = Convert.ToDecimal(r["sold_quantity"]),
                Unit = ReadStr(r, "unit") ?? string.Empty,
                SellingPrice = Convert.ToDecimal(r["selling_price"]),
                Status = ReadStr(r, "status") ?? string.Empty,
                ImageUrl = ReadStr(r, "image_url"),
                VendorId = Convert.ToInt64(r["vendor_id"]),
                SellerType = ReadStr(r, "seller_type") ?? "Vendor",
                FarmerCropId = r["farmer_crop_id"] == DBNull.Value ? null : Convert.ToInt64(r["farmer_crop_id"]),
                MiddlemanInventoryId = r["middleman_inventory_id"] == DBNull.Value ? null : Convert.ToInt64(r["middleman_inventory_id"]),
                MiddlemanUserId = r["middleman_user_id"] == DBNull.Value ? null : Convert.ToInt64(r["middleman_user_id"]),
                SellerName = ReadStr(r, "seller_name") ?? string.Empty,
                PremisesAddress = ReadStr(r, "premises_address"),
                VillageArea = ReadStr(r, "village_area"),
                Mandal = ReadStr(r, "mandal"),
                District = ReadStr(r, "district"),
                State = ReadStr(r, "state"),
                PinCode = ReadStr(r, "pin_code"),
                Country = ReadStr(r, "country"),
                CreatedAt = Convert.ToDateTime(r["created_at"]),
                UpdatedAt = Convert.ToDateTime(r["updated_at"])
            };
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
                VendorBusinessName = row.SellerName,
                PremisesAddress = string.IsNullOrWhiteSpace(row.PremisesAddress) ? null : row.PremisesAddress,
                VillageArea = string.IsNullOrWhiteSpace(row.VillageArea) ? null : row.VillageArea,
                Mandal = string.IsNullOrWhiteSpace(row.Mandal) ? null : row.Mandal,
                District = string.IsNullOrWhiteSpace(row.District) ? null : row.District,
                State = string.IsNullOrWhiteSpace(row.State) ? null : row.State,
                PinCode = string.IsNullOrWhiteSpace(row.PinCode) ? null : row.PinCode,
                Country = string.IsNullOrWhiteSpace(row.Country) ? null : row.Country,
                Latitude = null,
                Longitude = null,
                CreatedAt = row.CreatedAt
            };
        }

        private static void AddParam(DbCommand cmd, string name, object value)
        {
            var p = cmd.CreateParameter();
            p.ParameterName = name;
            p.Value = value;
            cmd.Parameters.Add(p);
        }

        private static object DbStr(string? value)
        {
            return string.IsNullOrWhiteSpace(value) ? DBNull.Value : value.Trim();
        }

        private static string? ReadStr(DbDataReader r, string col)
        {
            int ord = r.GetOrdinal(col);
            return r.IsDBNull(ord) ? null : r.GetValue(ord)?.ToString();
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
            bool openedHere = conn.State != ConnectionState.Open;
            if (openedHere)
            {
                await conn.OpenAsync(cancellationToken);
            }

            try
            {
                await using (var invCmd = conn.CreateCommand())
                {
                    invCmd.CommandText = "CALL sp_VendorPartners_GetMiddlemanInventoryByUserIds(@p_user_ids);";
                    AddParam(invCmd, "@p_user_ids", userIdsParam);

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
                    AddParam(resCmd, "@p_user_ids", userIdsParam);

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
                if (openedHere && conn.State == ConnectionState.Open)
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
            public decimal AvailableQuantity { get; set; }
            public decimal SoldQuantity { get; set; }
            public string Unit { get; set; } = string.Empty;
            public decimal SellingPrice { get; set; }
            public string Status { get; set; } = string.Empty;
            public string? ImageUrl { get; set; }
            public DateTime CreatedAt { get; set; }
            public DateTime UpdatedAt { get; set; }
            public long VendorId { get; set; }
            public string SellerType { get; set; } = "Vendor";
            public long? FarmerCropId { get; set; }
            public long? MiddlemanInventoryId { get; set; }
            public long? MiddlemanUserId { get; set; }
            public string SellerName { get; set; } = string.Empty;
            public string? PremisesAddress { get; set; }
            public string? VillageArea { get; set; }
            public string? Mandal { get; set; }
            public string? District { get; set; }
            public string? State { get; set; }
            public string? PinCode { get; set; }
            public string? Country { get; set; }
        }
    }
}
