using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using System.Net.Http;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;
using AgriPurchaseBilling.Application.DTOs;
using AgriPurchaseBilling.Application.Interfaces;
using AgriPurchaseBilling.Domain.Entities;
using Microsoft.Extensions.Caching.Memory;
using Microsoft.Extensions.Configuration;
using Microsoft.Extensions.Logging;

namespace AgriPurchaseBilling.Infrastructure.Services
{
    /// <summary>
    /// Hybrid sync service that pulls all live daily records across India from data.gov.in (Agmarknet)
    /// using offset pagination and stores them into MySQL via stored procedures.
    /// Maintains the latest 5 active trading days so holidays/festivals never wipe out existing market data.
    /// </summary>
    public class DataGovInMarketPriceService : IDataGovInMarketPriceService
    {
        private readonly HttpClient _httpClient;
        private readonly IConfiguration _configuration;
        private readonly IFarmerMarketPriceRepository _repository;
        private readonly IMemoryCache _cache;
        private readonly ILogger<DataGovInMarketPriceService> _logger;

        private const string DefaultBaseUrl = "https://api.data.gov.in/resource/9ef84268-d588-465a-a308-a864a43d0070";
        private const int DefaultPageSize = 3000;
        private const int MaxSyncRecordsCap = 30000;
        private const int FullSyncThreshold = 3500;
        private static readonly SemaphoreSlim _syncSemaphore = new(1, 1);

        public DataGovInMarketPriceService(
            HttpClient httpClient,
            IConfiguration configuration,
            IFarmerMarketPriceRepository repository,
            IMemoryCache cache,
            ILogger<DataGovInMarketPriceService> logger)
        {
            _httpClient = httpClient;
            _configuration = configuration;
            _repository = repository;
            _cache = cache;
            _logger = logger;
        }

        public async Task EnsureTodayMarketPricesSyncedAsync(CancellationToken ct = default)
        {
            DateTime todayIst = DateTime.UtcNow.AddHours(5.5).Date;
            string syncCacheKey = $"daily_prices_full_synced_{todayIst:yyyyMMdd}";
            string cleanupCacheKey = $"daily_prices_cleanup_{todayIst:yyyyMMdd}";

            bool isSyncedCached = _cache.TryGetValue(syncCacheKey, out bool synced) && synced;
            bool isCleanupCached = _cache.TryGetValue(cleanupCacheKey, out bool cleaned) && cleaned;
            if (isSyncedCached && isCleanupCached)
            {
                return;
            }

            await _syncSemaphore.WaitAsync(ct);
            try
            {
                var (latestDate, _, latestDateRecords) = await _repository.GetMarketPriceSyncStatusAsync(ct);

                if (!(_cache.TryGetValue(syncCacheKey, out bool alreadySynced) && alreadySynced))
                {
                    if (latestDate.HasValue && latestDate.Value.Date >= todayIst && latestDateRecords >= FullSyncThreshold)
                    {
                        _cache.Set(syncCacheKey, true, TimeSpan.FromHours(4));
                    }
                    else
                    {
                        _logger.LogInformation(
                            "[DataGovIn] Latest stored date is {LatestDate} ({Count} rows). Starting full pan-India sync for {Today}...",
                            latestDate?.ToString("yyyy-MM-dd") ?? "none",
                            latestDateRecords,
                            todayIst.ToString("yyyy-MM-dd"));

                        int syncedCount = await SyncInternalAsync(
                            "All",
                            DefaultPageSize,
                            skipIfNotNewerThanDate: latestDate,
                            hasFullBatchForLatestDate: latestDateRecords >= FullSyncThreshold,
                            ct: ct);
                        var (latestAfterSync, _, latestCountAfterSync) = await _repository.GetMarketPriceSyncStatusAsync(ct);
                        latestDate = latestAfterSync;

                        if (latestAfterSync.HasValue && latestAfterSync.Value.Date >= todayIst && latestCountAfterSync >= FullSyncThreshold)
                        {
                            _cache.Set(syncCacheKey, true, TimeSpan.FromHours(4));
                            _logger.LogInformation("[DataGovIn] Full daily sync completed: {Count} records stored for {Today}.", syncedCount, todayIst.ToString("yyyy-MM-dd"));
                        }
                        else
                        {
                            _cache.Set(syncCacheKey, true, TimeSpan.FromMinutes(30));
                            _logger.LogInformation("[DataGovIn] No new full batch for {Today} (latest date in DB: {LatestDate}, {LatestCount} rows). Keeping existing data intact and re-checking in 30 minutes.", todayIst.ToString("yyyy-MM-dd"), latestAfterSync?.ToString("yyyy-MM-dd") ?? "none", latestCountAfterSync);
                        }
                    }
                }

                // Only auto-delete when today's new live data was actually received (skip on holidays/festivals/Sundays)
                bool hasTodayUpdate = latestDate.HasValue && latestDate.Value.Date >= todayIst;
                if (hasTodayUpdate && !(_cache.TryGetValue(cleanupCacheKey, out bool alreadyCleaned) && alreadyCleaned))
                {
                    int deletedCount = await _repository.CleanupKeepingLatestDaysAsync(5, ct);
                    _cache.Set(cleanupCacheKey, true, TimeSpan.FromHours(12));

                    if (deletedCount > 0)
                    {
                        _logger.LogInformation(
                            "[DataGovIn] Auto-deleted {DeletedCount} old market price records beyond the latest 5 trading days.",
                            deletedCount);
                    }
                }
            }
            finally
            {
                _syncSemaphore.Release();
            }
        }

        public Task<int> SyncLiveMarketPricesToDatabaseAsync(string state = "All", int limit = DefaultPageSize, CancellationToken ct = default)
        {
            return SyncInternalAsync(state, limit, skipIfNotNewerThanDate: null, hasFullBatchForLatestDate: false, ct: ct);
        }

        private async Task<int> SyncInternalAsync(
            string state,
            int limit,
            DateTime? skipIfNotNewerThanDate,
            bool hasFullBatchForLatestDate,
            CancellationToken ct)
        {
            string apiKey = _configuration["DataGovIn:ApiKey"] ?? "579b464db66ec23bdd00000162d54f18be204c196135ddcd556796d6";
            string baseUrl = _configuration["DataGovIn:BaseUrl"] ?? DefaultBaseUrl;

            if (string.IsNullOrWhiteSpace(apiKey))
            {
                _logger.LogWarning("[DataGovIn] API Key is missing. Skipping live sync.");
                return 0;
            }

            try
            {
                int pageSize = Math.Clamp(limit, 50, DefaultPageSize);
                string? stateFilter = string.IsNullOrWhiteSpace(state) || state.Equals("All", StringComparison.OrdinalIgnoreCase)
                    ? null
                    : state.Trim();

                // Fetch first page to discover total records and latest arrival_date
                var firstPage = await FetchPageAsync(baseUrl, apiKey, stateFilter, pageSize, 0, ct);
                if (firstPage?.Records == null || firstPage.Records.Count == 0)
                {
                    _logger.LogInformation("[DataGovIn] No records returned.");
                    return 0;
                }

                // On holidays/early mornings, avoid downloading all pages & re-upserting yesterday's full batch repeatedly
                if (skipIfNotNewerThanDate.HasValue && hasFullBatchForLatestDate)
                {
                    DateTime firstPageMaxDate = firstPage.Records
                        .Select(r => ParseArrivalDate(r.ArrivalDate).Date)
                        .DefaultIfEmpty(DateTime.MinValue)
                        .Max();

                    if (firstPageMaxDate <= skipIfNotNewerThanDate.Value.Date)
                    {
                        _logger.LogInformation(
                            "[DataGovIn] API still holds {ApiDate}, which is already synced in MySQL. Skipping remaining pages.",
                            firstPageMaxDate == DateTime.MinValue ? "unknown" : firstPageMaxDate.ToString("yyyy-MM-dd"));
                        return 0;
                    }
                }

                var allRecords = new List<DataGovInRecordDto>(firstPage.Records);
                int totalExpected = Math.Min(firstPage.Total, MaxSyncRecordsCap);

                // Fetch all remaining pages in parallel so every reporting state is included
                if (totalExpected > allRecords.Count)
                {
                    var pageTasks = new List<Task<DataGovInResponseDto?>>();
                    for (int offset = pageSize; offset < totalExpected; offset += pageSize)
                    {
                        pageTasks.Add(FetchPageAsync(baseUrl, apiKey, stateFilter, pageSize, offset, ct));
                    }

                    var remainingPages = await Task.WhenAll(pageTasks);
                    foreach (var page in remainingPages)
                    {
                        if (page?.Records != null && page.Records.Count > 0)
                        {
                            allRecords.AddRange(page.Records);
                        }
                    }
                }

                // Deduplicate by (Market, Crop, Variety, ArrivalDate)
                var entityMap = new Dictionary<string, DailyMarketPrice>(StringComparer.OrdinalIgnoreCase);

                foreach (var rec in allRecords)
                {
                    if (rec.ModalPrice <= 0 && rec.MinPrice <= 0 && rec.MaxPrice <= 0)
                        continue;
                    if (string.IsNullOrWhiteSpace(rec.Market) || string.IsNullOrWhiteSpace(rec.Commodity))
                        continue;

                    string recState = rec.State?.Trim() == "Keralam" ? "Kerala" : (rec.State?.Trim() ?? "Andhra Pradesh");
                    string district = string.IsNullOrWhiteSpace(rec.District) ? recState : rec.District.Trim();
                    string market = rec.Market.Trim();
                    string crop = rec.Commodity.Trim();
                    string variety = !string.IsNullOrWhiteSpace(rec.Variety) ? rec.Variety.Trim() : "Standard";
                    string grade = !string.IsNullOrWhiteSpace(rec.Grade) ? rec.Grade.Trim() : "FAQ";
                    DateTime arrival = ParseArrivalDate(rec.ArrivalDate).Date;

                    string key = $"{market}|{crop}|{variety}|{arrival:yyyy-MM-dd}";
                    entityMap[key] = new DailyMarketPrice
                    {
                        State = recState,
                        District = district,
                        Market = market,
                        Crop = crop,
                        Variety = variety,
                        Grade = grade,
                        ModalPrice = rec.ModalPrice > 0 ? rec.ModalPrice : (rec.MinPrice + rec.MaxPrice) / 2m,
                        MinPrice = rec.MinPrice > 0 ? rec.MinPrice : rec.ModalPrice,
                        MaxPrice = rec.MaxPrice > 0 ? rec.MaxPrice : rec.ModalPrice,
                        ArrivalDate = arrival,
                        CreatedAt = DateTime.UtcNow
                    };
                }

                var entities = entityMap.Values.ToList();
                if (entities.Count > 0)
                {
                    _logger.LogInformation("[DataGovIn] Bulk upserting {Count} live commodity records across all states into MySQL...", entities.Count);
                    await _repository.BulkUpsertDailyMarketPricesAsync(entities, ct);
                    return entities.Count;
                }
            }
            catch (Exception ex)
            {
                _logger.LogError(ex, "[DataGovIn] Error syncing live market prices into MySQL database.");
            }

            return 0;
        }

        private async Task<DataGovInResponseDto?> FetchPageAsync(
            string baseUrl,
            string apiKey,
            string? stateFilter,
            int limit,
            int offset,
            CancellationToken ct)
        {
            try
            {
                string requestUrl = $"{baseUrl}?api-key={apiKey}&format=json&limit={limit}&offset={offset}";
                if (!string.IsNullOrWhiteSpace(stateFilter))
                {
                    requestUrl += $"&filters[state.keyword]={Uri.EscapeDataString(stateFilter)}";
                }

                using var response = await _httpClient.GetAsync(requestUrl, ct);
                if (!response.IsSuccessStatusCode)
                {
                    _logger.LogWarning("[DataGovIn] Offset={Offset} State={State} returned {StatusCode}", offset, stateFilter ?? "All", response.StatusCode);
                    return null;
                }

                var contentStream = await response.Content.ReadAsStreamAsync(ct);
                return await JsonSerializer.DeserializeAsync<DataGovInResponseDto>(contentStream, cancellationToken: ct);
            }
            catch (Exception ex)
            {
                _logger.LogWarning(ex, "[DataGovIn] Failed fetching Offset={Offset} State={State}", offset, stateFilter ?? "All");
                return null;
            }
        }

        private static DateTime GetTodayIstDate() => DateTime.UtcNow.AddHours(5.5).Date;

        private static DateTime ParseArrivalDate(string? dateStr)
        {
            if (string.IsNullOrWhiteSpace(dateStr)) return GetTodayIstDate();

            string[] formats = { "dd/MM/yyyy", "d/M/yyyy", "yyyy-MM-dd", "dd-MM-yyyy" };
            if (DateTime.TryParseExact(dateStr.Trim(), formats, CultureInfo.InvariantCulture, DateTimeStyles.None, out DateTime dt))
            {
                return dt;
            }

            if (DateTime.TryParse(dateStr.Trim(), out DateTime parsed))
            {
                return parsed;
            }

            return GetTodayIstDate();
        }
    }
}
