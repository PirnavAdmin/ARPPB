using System;
using System.Collections.Generic;
using System.Globalization;
using System.Net.Http;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;
using AgriPurchaseBilling.Application.DTOs;
using AgriPurchaseBilling.Application.Interfaces;
using AgriPurchaseBilling.Domain.Entities;
using Microsoft.Extensions.Configuration;
using Microsoft.Extensions.Logging;

namespace AgriPurchaseBilling.Infrastructure.Services
{
    /// <summary>
    /// Hybrid sync service that pulls live records from data.gov.in (Agmarknet)
    /// and stores them directly into the MySQL database via stored procedures.
    /// </summary>
    public class DataGovInMarketPriceService : IDataGovInMarketPriceService
    {
        private readonly HttpClient _httpClient;
        private readonly IConfiguration _configuration;
        private readonly IFarmerMarketPriceRepository _repository;
        private readonly ILogger<DataGovInMarketPriceService> _logger;

        private const string DefaultBaseUrl = "https://api.data.gov.in/resource/9ef84268-d588-465a-a308-a864a43d0070";

        public DataGovInMarketPriceService(
            HttpClient httpClient,
            IConfiguration configuration,
            IFarmerMarketPriceRepository repository,
            ILogger<DataGovInMarketPriceService> logger)
        {
            _httpClient = httpClient;
            _configuration = configuration;
            _repository = repository;
            _logger = logger;
        }

        public async Task<int> SyncLiveMarketPricesToDatabaseAsync(string state = "All", int limit = 1000, CancellationToken ct = default)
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
                string requestUrl = $"{baseUrl}?api-key={apiKey}&format=json&limit={Math.Clamp(limit, 50, 3000)}";
                if (!string.IsNullOrWhiteSpace(state) && !state.Equals("All", StringComparison.OrdinalIgnoreCase))
                {
                    string encodedState = Uri.EscapeDataString(state.Trim());
                    requestUrl += $"&filters[state.keyword]={encodedState}";
                }

                _logger.LogInformation("[DataGovIn] Fetching live records from data.gov.in (Limit: {Limit}, State: {State})...", limit, state);
                using var response = await _httpClient.GetAsync(requestUrl, ct);

                if (!response.IsSuccessStatusCode)
                {
                    _logger.LogWarning("[DataGovIn] Returned status code {StatusCode}", response.StatusCode);
                    return 0;
                }

                var contentStream = await response.Content.ReadAsStreamAsync(ct);
                var govResponse = await JsonSerializer.DeserializeAsync<DataGovInResponseDto>(contentStream, cancellationToken: ct);

                if (govResponse?.Records == null || govResponse.Records.Count == 0)
                {
                    _logger.LogInformation("[DataGovIn] No records returned.");
                    return 0;
                }

                var entities = new List<DailyMarketPrice>();
                foreach (var rec in govResponse.Records)
                {
                    if (rec.ModalPrice <= 0 && rec.MinPrice <= 0 && rec.MaxPrice <= 0)
                        continue;
                    if (string.IsNullOrWhiteSpace(rec.Market) || string.IsNullOrWhiteSpace(rec.Commodity))
                        continue;

                    string recState = (rec.State == "Keralam") ? "Kerala" : (rec.State?.Trim() ?? "Andhra Pradesh");
                    DateTime arrival = ParseArrivalDate(rec.ArrivalDate);

                    entities.Add(new DailyMarketPrice
                    {
                        State = recState,
                        District = rec.District?.Trim() ?? recState,
                        Market = rec.Market.Trim(),
                        Crop = rec.Commodity.Trim(),
                        Variety = !string.IsNullOrWhiteSpace(rec.Variety) ? rec.Variety.Trim() : "Standard",
                        Grade = !string.IsNullOrWhiteSpace(rec.Grade) ? rec.Grade.Trim() : "FAQ",
                        ModalPrice = rec.ModalPrice > 0 ? rec.ModalPrice : (rec.MinPrice + rec.MaxPrice) / 2m,
                        MinPrice = rec.MinPrice > 0 ? rec.MinPrice : rec.ModalPrice,
                        MaxPrice = rec.MaxPrice > 0 ? rec.MaxPrice : rec.ModalPrice,
                        ArrivalDate = arrival,
                        CreatedAt = DateTime.UtcNow
                    });
                }

                if (entities.Count > 0)
                {
                    _logger.LogInformation("[DataGovIn] Upserting {Count} live commodity records into MySQL via Stored Procedures...", entities.Count);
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

        public async Task<List<FarmerMarketPriceItemDto>> FetchLivePricesDirectlyAsync(FarmerMarketPriceFilterDto filters, CancellationToken ct = default)
        {
            // Direct query fallback
            await SyncLiveMarketPricesToDatabaseAsync(filters.State ?? "All", 500, ct);
            return await _repository.GetMarketPricesAsync(filters, ct);
        }

        private static DateTime ParseArrivalDate(string? dateStr)
        {
            if (string.IsNullOrWhiteSpace(dateStr)) return DateTime.Today;

            string[] formats = { "dd/MM/yyyy", "d/M/yyyy", "yyyy-MM-dd", "dd-MM-yyyy" };
            if (DateTime.TryParseExact(dateStr.Trim(), formats, CultureInfo.InvariantCulture, DateTimeStyles.None, out DateTime dt))
            {
                return dt;
            }

            if (DateTime.TryParse(dateStr.Trim(), out DateTime parsed))
            {
                return parsed;
            }

            return DateTime.Today;
        }
    }
}
