using System;
using System.Collections.Generic;
using System.Data;
using System.Data.Common;
using System.Linq;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;
using AgriPurchaseBilling.Application.DTOs;
using AgriPurchaseBilling.Application.Interfaces;
using AgriPurchaseBilling.Domain.Entities;
using AgriPurchaseBilling.Infrastructure.Data;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Logging;
using MySqlConnector;

namespace AgriPurchaseBilling.Infrastructure.Repositories
{
    /// <summary>
    /// Stored Procedure repository for Daily Mandi Market Prices.
    /// Executes stored procedures on table 'daily_market_prices' with 100% genuine database records.
    /// </summary>
    public class FarmerMarketPriceRepository : IFarmerMarketPriceRepository
    {
        private readonly AppDbContext _context;
        private readonly ILogger<FarmerMarketPriceRepository> _logger;

        public FarmerMarketPriceRepository(
            AppDbContext context,
            ILogger<FarmerMarketPriceRepository> logger)
        {
            _context = context;
            _logger = logger;
        }

        public async Task<int> GetTotalCountAsync(CancellationToken ct = default)
        {
            var (_, count, _) = await GetMarketPriceSyncStatusAsync(ct);
            return count;
        }

        public async Task<DateTime?> GetLatestArrivalDateAsync(CancellationToken ct = default)
        {
            var (latestDate, _, _) = await GetMarketPriceSyncStatusAsync(ct);
            return latestDate;
        }

        public async Task<int> CleanupKeepingLatestDaysAsync(int keepDays = 5, CancellationToken ct = default)
        {
            try
            {
                var conn = await GetOpenConnectionAsync(ct);
                using var cmd = conn.CreateCommand();
                cmd.CommandText = "sp_CleanupOldDailyMarketPrices";
                cmd.CommandType = CommandType.StoredProcedure;
                cmd.Parameters.Add(new MySqlParameter("p_keep_days", keepDays <= 0 ? 5 : keepDays));

                var res = await cmd.ExecuteScalarAsync(ct);
                return res == null || res == DBNull.Value ? 0 : Convert.ToInt32(res);
            }
            catch (Exception ex)
            {
                _logger.LogWarning(ex, "[FarmerMarketPriceRepository] sp_CleanupOldDailyMarketPrices failed.");
                return 0;
            }
        }

        public async Task<(DateTime? LatestDate, int TotalRecords, int LatestDateRecords)> GetMarketPriceSyncStatusAsync(CancellationToken ct = default)
        {
            try
            {
                var conn = await GetOpenConnectionAsync(ct);
                using var cmd = conn.CreateCommand();
                cmd.CommandText = "sp_GetMarketPriceLatestDate";
                cmd.CommandType = CommandType.StoredProcedure;

                using var reader = await cmd.ExecuteReaderAsync(ct);
                if (await reader.ReadAsync(ct))
                {
                    int dateIdx = reader.GetOrdinal("latestArrivalDate");
                    int countIdx = reader.GetOrdinal("totalRecords");
                    int latestCountIdx = reader.GetOrdinal("latestDateRecords");
                    DateTime? latest = reader.IsDBNull(dateIdx) ? null : reader.GetDateTime(dateIdx);
                    int count = reader.IsDBNull(countIdx) ? 0 : Convert.ToInt32(reader.GetValue(countIdx));
                    int latestCount = reader.IsDBNull(latestCountIdx) ? 0 : Convert.ToInt32(reader.GetValue(latestCountIdx));
                    return (latest, count, latestCount);
                }
            }
            catch (Exception ex)
            {
                _logger.LogWarning(ex, "[FarmerMarketPriceRepository] sp_GetMarketPriceLatestDate failed.");
            }

            return (null, 0, 0);
        }

        public async Task<List<MarketPriceStateOptionDto>> GetStatesAsync(CancellationToken ct = default)
        {
            var states = new List<MarketPriceStateOptionDto>();

            try
            {
                var conn = await GetOpenConnectionAsync(ct);
                using var cmd = conn.CreateCommand();
                cmd.CommandText = "sp_GetMarketPriceStates";
                cmd.CommandType = CommandType.StoredProcedure;

                using var reader = await cmd.ExecuteReaderAsync(ct);
                int totalMandiCount = 0;

                while (await reader.ReadAsync(ct))
                {
                    string stateName = reader.GetString("stateName");
                    int mandiCount = reader.GetInt32("mandiCount");
                    totalMandiCount += mandiCount;

                    string labelSuffix = stateName.Equals("Telangana", StringComparison.OrdinalIgnoreCase) ? "APMCs" : "Mandis";
                    states.Add(new MarketPriceStateOptionDto
                    {
                        StateValue = stateName,
                        StateLabel = $"{stateName} {labelSuffix}",
                        MandiCount = mandiCount
                    });
                }

                if (states.Count > 0)
                {
                    states.Insert(0, new MarketPriceStateOptionDto
                    {
                        StateValue = "All",
                        StateLabel = "All Regional & National Mandis",
                        MandiCount = totalMandiCount
                    });
                }
            }
            catch (Exception ex)
            {
                _logger.LogWarning(ex, "[FarmerMarketPriceRepository] sp_GetMarketPriceStates failed.");
            }

            return states;
        }

        public async Task<List<string>> GetCommoditiesAsync(string? state, CancellationToken ct = default)
        {
            var commodities = new List<string>();

            try
            {
                var conn = await GetOpenConnectionAsync(ct);
                using var cmd = conn.CreateCommand();
                cmd.CommandText = "sp_GetMarketPriceCommodities";
                cmd.CommandType = CommandType.StoredProcedure;
                cmd.Parameters.Add(new MySqlParameter("p_state", (object?)state ?? DBNull.Value));

                using var reader = await cmd.ExecuteReaderAsync(ct);
                while (await reader.ReadAsync(ct))
                {
                    commodities.Add(reader.GetString("cropName"));
                }
            }
            catch (Exception ex)
            {
                _logger.LogWarning(ex, "[FarmerMarketPriceRepository] sp_GetMarketPriceCommodities failed.");
            }

            return commodities;
        }

        public async Task<List<FarmerMarketPriceItemDto>> GetMarketPricesAsync(FarmerMarketPriceFilterDto filters, CancellationToken ct = default)
        {
            var (items, _) = await GetMarketPricesWithTotalAsync(filters, ct);
            return items;
        }

        public async Task<(List<FarmerMarketPriceItemDto> Items, int TotalCount)> GetMarketPricesWithTotalAsync(FarmerMarketPriceFilterDto filters, CancellationToken ct = default)
        {
            var items = new List<FarmerMarketPriceItemDto>();
            int totalCount = 0;

            try
            {
                var conn = await GetOpenConnectionAsync(ct);
                using var cmd = conn.CreateCommand();
                cmd.CommandText = "sp_GetDailyMarketPrices";
                cmd.CommandType = CommandType.StoredProcedure;
                cmd.Parameters.Add(new MySqlParameter("p_state", (object?)filters.State ?? DBNull.Value));
                cmd.Parameters.Add(new MySqlParameter("p_category", (object?)filters.Category ?? DBNull.Value));
                cmd.Parameters.Add(new MySqlParameter("p_search", (object?)filters.Search ?? DBNull.Value));
                cmd.Parameters.Add(new MySqlParameter("p_page", filters.Page <= 0 ? 1 : filters.Page));
                cmd.Parameters.Add(new MySqlParameter("p_limit", filters.Limit <= 0 ? 50 : Math.Min(filters.Limit, 100)));

                using var reader = await cmd.ExecuteReaderAsync(ct);
                while (await reader.ReadAsync(ct))
                {
                    if (totalCount == 0 && HasColumn(reader, "totalCount") && !reader.IsDBNull(reader.GetOrdinal("totalCount")))
                    {
                        totalCount = Convert.ToInt32(reader.GetValue(reader.GetOrdinal("totalCount")));
                    }

                    items.Add(MapMarketPriceReaderRow(reader));
                }
            }
            catch (Exception ex)
            {
                _logger.LogWarning(ex, "[FarmerMarketPriceRepository] sp_GetDailyMarketPrices failed.");
            }

            return (items, totalCount);
        }

        public async Task<FarmerMarketPriceItemDto?> GetByIdAsync(string idOrCode, CancellationToken ct = default)
        {
            if (string.IsNullOrWhiteSpace(idOrCode)) return null;

            try
            {
                var conn = await GetOpenConnectionAsync(ct);
                using var cmd = conn.CreateCommand();
                cmd.CommandText = "sp_GetMarketPriceById";
                cmd.CommandType = CommandType.StoredProcedure;
                cmd.Parameters.Add(new MySqlParameter("p_id_or_code", idOrCode.Trim()));

                using var reader = await cmd.ExecuteReaderAsync(ct);
                if (await reader.ReadAsync(ct))
                {
                    return MapMarketPriceReaderRow(reader);
                }
            }
            catch (Exception ex)
            {
                _logger.LogWarning(ex, "[FarmerMarketPriceRepository] sp_GetMarketPriceById failed for '{IdOrCode}'.", idOrCode);
            }

            return null;
        }

        public async Task<FarmerMarketPriceChartDto?> GetChartAsync(string idOrCode, CancellationToken ct = default)
        {
            if (string.IsNullOrWhiteSpace(idOrCode)) return null;

            try
            {
                var conn = await GetOpenConnectionAsync(ct);
                string targetCrop = idOrCode.Trim();
                string? targetMarket = null;
                string? targetVariety = null;

                // Resolve crop, market, and variety via stored procedure when numeric ID is passed
                if (long.TryParse(idOrCode.Trim(), out _))
                {
                    var resolved = await GetByIdAsync(idOrCode, ct);
                    if (resolved != null)
                    {
                        targetCrop = resolved.Crop;
                        targetMarket = resolved.Market;
                        targetVariety = resolved.Variety;
                    }
                }

                var rawHistory = await ReadChartHistoryAsync(conn, targetMarket, targetCrop, targetVariety, ct);

                // Broaden across markets for the same crop if a specific market/variety had no history
                if (rawHistory.Count == 0 && targetMarket != null)
                {
                    rawHistory = await ReadChartHistoryAsync(conn, null, targetCrop, null, ct);
                }

                if (rawHistory.Count == 0)
                {
                    return null;
                }

                return BuildChartDto(rawHistory);
            }
            catch (Exception ex)
            {
                _logger.LogWarning(ex, "[FarmerMarketPriceRepository] GetChartAsync failed for '{IdOrCode}'.", idOrCode);
                return null;
            }
        }

        public async Task BulkUpsertDailyMarketPricesAsync(IEnumerable<DailyMarketPrice> prices, CancellationToken ct = default)
        {
            var list = prices?.ToList();
            if (list == null || list.Count == 0) return;

            try
            {
                var conn = await GetOpenConnectionAsync(ct);
                const int batchSize = 500;
                for (int i = 0; i < list.Count; i += batchSize)
                {
                    var chunk = list.Skip(i).Take(batchSize).ToList();
                    var payload = JsonSerializer.Serialize(chunk.Select(p => new
                    {
                        state = p.State,
                        district = p.District,
                        market = p.Market,
                        crop = p.Crop,
                        variety = p.Variety,
                        grade = p.Grade,
                        modalPrice = p.ModalPrice,
                        minPrice = p.MinPrice,
                        maxPrice = p.MaxPrice,
                        arrivalDate = p.ArrivalDate.ToString("yyyy-MM-dd")
                    }));

                    try
                    {
                        using var batchCmd = conn.CreateCommand();
                        batchCmd.CommandText = "sp_BulkUpsertDailyMarketPrices";
                        batchCmd.CommandType = CommandType.StoredProcedure;
                        batchCmd.CommandTimeout = 120;
                        batchCmd.Parameters.Add(new MySqlParameter("p_records_json", payload));
                        await batchCmd.ExecuteNonQueryAsync(ct);
                    }
                    catch
                    {
                        // Fallback to single-row stored procedure upsert if batch JSON_TABLE is unavailable
                        using var trans = await conn.BeginTransactionAsync(ct);
                        foreach (var p in chunk)
                        {
                            using var cmd = conn.CreateCommand();
                            cmd.Transaction = trans;
                            cmd.CommandText = "sp_UpsertDailyMarketPrice";
                            cmd.CommandType = CommandType.StoredProcedure;
                            cmd.Parameters.Add(new MySqlParameter("p_state", p.State));
                            cmd.Parameters.Add(new MySqlParameter("p_district", p.District));
                            cmd.Parameters.Add(new MySqlParameter("p_market", p.Market));
                            cmd.Parameters.Add(new MySqlParameter("p_crop", p.Crop));
                            cmd.Parameters.Add(new MySqlParameter("p_variety", p.Variety));
                            cmd.Parameters.Add(new MySqlParameter("p_grade", p.Grade));
                            cmd.Parameters.Add(new MySqlParameter("p_modal_price", p.ModalPrice));
                            cmd.Parameters.Add(new MySqlParameter("p_min_price", p.MinPrice));
                            cmd.Parameters.Add(new MySqlParameter("p_max_price", p.MaxPrice));
                            cmd.Parameters.Add(new MySqlParameter("p_arrival_date", p.ArrivalDate.ToString("yyyy-MM-dd")));

                            await cmd.ExecuteNonQueryAsync(ct);
                        }
                        await trans.CommitAsync(ct);
                    }
                }
            }
            catch (Exception ex)
            {
                _logger.LogError(ex, "[FarmerMarketPriceRepository] BulkUpsertDailyMarketPricesAsync failed.");
            }
        }

        private async Task<DbConnection> GetOpenConnectionAsync(CancellationToken ct)
        {
            var conn = _context.Database.GetDbConnection();
            if (conn.State != ConnectionState.Open)
            {
                await conn.OpenAsync(ct);
            }
            return conn;
        }

        private static FarmerMarketPriceItemDto MapMarketPriceReaderRow(DbDataReader reader)
        {
            long id = reader.GetInt64("id");
            string crop = reader.GetString("crop");
            string variety = reader.GetString("variety");
            string grade = reader.GetString("grade");
            string market = reader.GetString("market");
            string district = reader.GetString("district");
            string state = reader.GetString("state");
            string location = reader.GetString("location");
            decimal todayPrice = reader.GetDecimal("todayPrice");
            decimal prevPrice = reader.GetDecimal("prevPrice");
            decimal changeAmount = reader.GetDecimal("changeAmount");
            string change = reader.GetString("change");
            string trend = reader.GetString("trend");
            string trendLabel = reader.GetString("trendLabel");
            string trendText = reader.GetString("trendText");
            bool isUp = reader.GetBoolean("isUp");
            decimal changePercentage = reader.GetDecimal("changePercentage");
            string changePercentageFormatted = reader.GetString("changePercentageFormatted");
            decimal minPrice = reader.GetDecimal("minPrice");
            decimal maxPrice = reader.GetDecimal("maxPrice");
            decimal avgPrice = reader.GetDecimal("avgPrice");
            string unit = reader.GetString("unit");
            string lastUpdated = reader.GetString("lastUpdated");

            return new FarmerMarketPriceItemDto
            {
                Id = id.ToString(),
                NumericId = id,
                Crop = crop,
                Category = crop,
                Variety = variety,
                Grade = grade,
                Market = market,
                District = district,
                State = state,
                Location = location,
                TodayPrice = todayPrice,
                PrevPrice = prevPrice,
                ChangeAmount = changeAmount,
                Change = change,
                ChangePercentage = changePercentage,
                ChangePercentageFormatted = changePercentageFormatted,
                Trend = trend,
                TrendLabel = trendLabel,
                TrendText = trendText,
                IsUp = isUp,
                MinPrice = minPrice,
                MaxPrice = maxPrice,
                AvgPrice = avgPrice,
                Unit = unit,
                LastUpdated = lastUpdated,
                Units = BuildPriceUnits(todayPrice),
                History = new List<decimal> { prevPrice, todayPrice }
            };
        }

        private static FarmerPriceUnitsDto BuildPriceUnits(decimal pricePerQuintal)
        {
            decimal perKg = Math.Round(pricePerQuintal / 100m, 2);
            decimal perBag75 = Math.Round((pricePerQuintal / 100m) * 75m, 0);
            decimal perBag50 = Math.Round((pricePerQuintal / 100m) * 50m, 0);

            return new FarmerPriceUnitsDto
            {
                PerQuintal = pricePerQuintal,
                PerKg = perKg,
                PerBag75Kg = perBag75,
                PerBag50Kg = perBag50,
                FormattedQuintal = $"₹{pricePerQuintal:N0}/qtl",
                FormattedKg = $"₹{perKg:N2}/kg",
                FormattedBag75Kg = $"₹{perBag75:N0}/bag (75kg)",
                FormattedBag50Kg = $"₹{perBag50:N0}/bag (50kg)"
            };
        }

        private static async Task<List<ChartHistoryRow>> ReadChartHistoryAsync(
            DbConnection conn,
            string? market,
            string crop,
            string? variety,
            CancellationToken ct)
        {
            var rows = new List<ChartHistoryRow>();

            using var cmd = conn.CreateCommand();
            cmd.CommandText = "sp_GetMarketPriceHistoryChart";
            cmd.CommandType = CommandType.StoredProcedure;
            cmd.Parameters.Add(new MySqlParameter("p_market", (object?)market ?? DBNull.Value));
            cmd.Parameters.Add(new MySqlParameter("p_crop", crop));
            cmd.Parameters.Add(new MySqlParameter("p_variety", (object?)variety ?? DBNull.Value));

            using var reader = await cmd.ExecuteReaderAsync(ct);
            while (await reader.ReadAsync(ct))
            {
                rows.Add(new ChartHistoryRow(
                    reader.GetInt64("id"),
                    reader.GetString("crop"),
                    reader.GetString("variety"),
                    reader.GetString("grade"),
                    reader.GetString("market"),
                    reader.GetString("district"),
                    reader.GetString("state"),
                    reader.GetString("location"),
                    reader.GetDecimal("rate"),
                    reader.GetDecimal("minPrice"),
                    reader.GetDecimal("maxPrice"),
                    reader.GetDateTime("arrivalDate"),
                    reader.GetString("formattedDate")
                ));
            }

            return rows;
        }

        private static FarmerMarketPriceChartDto BuildChartDto(List<ChartHistoryRow> rawHistory)
        {
            var latest = rawHistory.Last();
            var prev = rawHistory.Count > 1 ? rawHistory[^2] : latest;

            decimal diff = latest.Rate - prev.Rate;
            decimal pct = prev.Rate > 0 ? Math.Round((diff / prev.Rate) * 100m, 2) : 0m;
            string trend = diff > 0 ? "up" : diff < 0 ? "down" : "stable";
            decimal maxRateInHistory = rawHistory.Max(r => r.Rate);
            if (maxRateInHistory <= 0) maxRateInHistory = 1;

            DateTime todayIst = DateTime.UtcNow.AddHours(5.5).Date;
            DateTime yesterdayIst = todayIst.AddDays(-1);

            var chart = new FarmerMarketPriceChartDto
            {
                Id = latest.Id.ToString(),
                Crop = latest.Crop,
                Category = latest.Crop,
                Variety = latest.Variety,
                Grade = latest.Grade,
                Market = latest.Market,
                District = latest.District,
                State = latest.State,
                Location = latest.Location,
                TodayPrice = latest.Rate,
                PrevPrice = prev.Rate,
                ChangeAmount = diff,
                Change = diff > 0 ? $"+₹{diff:N0}" : diff < 0 ? $"-₹{Math.Abs(diff):N0}" : "₹0",
                ChangePercentage = pct,
                ChangePercentageFormatted = diff > 0 ? $"+{pct:0.##}%" : diff < 0 ? $"{pct:0.##}%" : "0%",
                Trend = trend,
                TrendLabel = diff > 0 ? $"Up (+₹{diff:N0})" : diff < 0 ? $"Down (-₹{Math.Abs(diff):N0})" : "Stable (₹0)",
                TrendText = diff > 0 ? $"Increased by ₹{diff:N0}" : diff < 0 ? $"Decreased by ₹{Math.Abs(diff):N0}" : "No Change",
                IsUp = diff > 0,
                MinPrice = latest.MinPrice,
                MaxPrice = latest.MaxPrice,
                AvgPrice = Math.Round((latest.MinPrice + latest.MaxPrice) / 2m, 2),
                Unit = "qtl",
                LastUpdated = latest.ArrivalDate.ToString("dd/MM/yyyy"),
                Units = BuildPriceUnits(latest.Rate),
                History = rawHistory.Select(r => r.Rate).ToList()
            };

            for (int i = 0; i < rawHistory.Count; i++)
            {
                var item = rawHistory[i];
                int height = Math.Max(20, (int)Math.Round((item.Rate / maxRateInHistory) * 100));

                decimal dayDiff = i > 0 ? item.Rate - rawHistory[i - 1].Rate : 0;
                string dayTrend = dayDiff > 0 ? "up" : dayDiff < 0 ? "down" : "stable";
                decimal prevDayRate = i > 0 ? rawHistory[i - 1].Rate : item.Rate;
                decimal dayPct = (i > 0 && prevDayRate > 0) ? Math.Round((dayDiff / prevDayRate) * 100m, 2) : 0m;

                string dayLabel = item.ArrivalDate.Date == todayIst ? "Today" :
                                  item.ArrivalDate.Date == yesterdayIst ? "Yesterday" :
                                  (i == rawHistory.Count - 1) ? "Latest" :
                                  item.FormattedDate;

                chart.DataPoints.Add(new MarketPriceChartDataPointDto
                {
                    DayIndex = i + 1,
                    DayLabel = dayLabel,
                    FormattedDate = item.FormattedDate,
                    Rate = item.Rate,
                    RateFormatted = $"₹{item.Rate:N0}",
                    PercentageHeight = height,
                    Change = dayDiff,
                    ChangeFormatted = dayDiff > 0 ? $"+₹{dayDiff:N0}" : dayDiff < 0 ? $"-₹{Math.Abs(dayDiff):N0}" : "₹0",
                    ChangePercentage = dayPct,
                    ChangePercentageFormatted = dayDiff > 0 ? $"+{dayPct:0.##}%" : dayDiff < 0 ? $"{dayPct:0.##}%" : "0%",
                    Trend = dayTrend,
                    TrendLabel = dayDiff > 0 ? $"Up (+₹{dayDiff:N0})" : dayDiff < 0 ? $"Down (-₹{Math.Abs(dayDiff):N0})" : "Stable (₹0)",
                    TrendText = dayDiff > 0 ? $"Increased by ₹{dayDiff:N0}" : dayDiff < 0 ? $"Decreased by ₹{Math.Abs(dayDiff):N0}" : "No change",
                    IsUp = dayDiff > 0,
                    IsToday = item.ArrivalDate.Date == todayIst,
                    IsLatest = i == rawHistory.Count - 1
                });
            }

            return chart;
        }

        private static bool HasColumn(DbDataReader reader, string columnName)
        {
            for (int i = 0; i < reader.FieldCount; i++)
            {
                if (reader.GetName(i).Equals(columnName, StringComparison.OrdinalIgnoreCase))
                {
                    return true;
                }
            }
            return false;
        }

        private sealed record ChartHistoryRow(
            long Id,
            string Crop,
            string Variety,
            string Grade,
            string Market,
            string District,
            string State,
            string Location,
            decimal Rate,
            decimal MinPrice,
            decimal MaxPrice,
            DateTime ArrivalDate,
            string FormattedDate);
    }
}
