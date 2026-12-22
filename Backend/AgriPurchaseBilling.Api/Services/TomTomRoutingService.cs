using System.Globalization;
using System.Text.Json;
using Microsoft.Extensions.Caching.Memory;

namespace AgriPurchaseBilling.Api.Services
{
    public sealed class TomTomRouteResult
    {
        public double RemainingDistanceKm { get; init; }
        public int TravelTimeMinutes { get; init; }
        public int TrafficDelayMinutes { get; init; }
        public string? EstimatedArrivalTime { get; init; }
        public List<double[]> RouteCoordinates { get; init; } = new();
        public string RoutingProvider { get; init; } = "TomTom";
        public bool IsTrafficAware { get; init; } = true;
        public DateTime LastUpdatedAt { get; init; } = DateTime.UtcNow;
    }

    public sealed class TomTomRouteOutcome
    {
        public TomTomRouteResult? Route { get; init; }
        public string? ErrorCode { get; init; }
        public string? ErrorMessage { get; init; }

        public static TomTomRouteOutcome Ok(TomTomRouteResult route) => new() { Route = route };
        public static TomTomRouteOutcome Fail(string code, string message) => new() { ErrorCode = code, ErrorMessage = message };
    }

    public sealed class TomTomRoutingService
    {
        private readonly IHttpClientFactory _httpClientFactory;
        private readonly IConfiguration _configuration;
        private readonly IMemoryCache _cache;
        private readonly ILogger<TomTomRoutingService> _logger;
        private int _monthlyRequestCount;
        private string _currentMonthKey = DateTime.UtcNow.ToString("yyyy-MM", CultureInfo.InvariantCulture);
        private readonly object _quotaLock = new();

        public TomTomRoutingService(
            IHttpClientFactory httpClientFactory,
            IConfiguration configuration,
            IMemoryCache cache,
            ILogger<TomTomRoutingService> logger)
        {
            _httpClientFactory = httpClientFactory;
            _configuration = configuration;
            _cache = cache;
            _logger = logger;
        }

        public async Task<TomTomRouteOutcome> CalculateRouteAsync(
            decimal originLat,
            decimal originLng,
            decimal destLat,
            decimal destLng,
            CancellationToken ct = default)
        {
            var apiKey = _configuration["TomTom:ApiKey"]?.Trim();
            if (string.IsNullOrWhiteSpace(apiKey))
            {
                _logger.LogWarning("TomTom routing failed: TOMTOM_API_KEY_MISSING.");
                return TomTomRouteOutcome.Fail("TOMTOM_API_KEY_MISSING", "TomTom API key is not configured.");
            }

            if (string.Equals(apiKey, "YOUR_TOMTOM_API_KEY", StringComparison.OrdinalIgnoreCase) ||
                string.Equals(apiKey, "PASTE_NEW_KEY_HERE", StringComparison.OrdinalIgnoreCase) ||
                string.Equals(apiKey, "YOUR_ACTUAL_NEW_KEY", StringComparison.OrdinalIgnoreCase))
            {
                _logger.LogWarning("TomTom routing failed: TOMTOM_API_KEY_PLACEHOLDER.");
                return TomTomRouteOutcome.Fail("TOMTOM_API_KEY_PLACEHOLDER", "TomTom API key is set to a placeholder value.");
            }

            var cacheKey = $"tomtom_route:{Math.Round(originLat, 3)}:{Math.Round(originLng, 3)}:{Math.Round(destLat, 3)}:{Math.Round(destLng, 3)}";
            if (_cache.TryGetValue(cacheKey, out TomTomRouteResult? cached) && cached != null)
            {
                return TomTomRouteOutcome.Ok(cached);
            }

            var maxMonthly = _configuration.GetValue<int?>("TomTom:MaxMonthlyRequests") ?? 50000;
            lock (_quotaLock)
            {
                var monthKey = DateTime.UtcNow.ToString("yyyy-MM", CultureInfo.InvariantCulture);
                if (!string.Equals(_currentMonthKey, monthKey, StringComparison.Ordinal))
                {
                    _currentMonthKey = monthKey;
                    _monthlyRequestCount = 0;
                }
                if (_monthlyRequestCount >= maxMonthly)
                {
                    _logger.LogWarning("TomTom routing failed: TOMTOM_QUOTA_EXCEEDED ({MaxMonthly}).", maxMonthly);
                    return TomTomRouteOutcome.Fail("TOMTOM_QUOTA_EXCEEDED", "TomTom monthly quota reached.");
                }
                _monthlyRequestCount++;
            }

            try
            {
                var client = _httpClientFactory.CreateClient("TomTom");
                client.Timeout = TimeSpan.FromSeconds(10);

                var oLat = originLat.ToString(CultureInfo.InvariantCulture);
                var oLng = originLng.ToString(CultureInfo.InvariantCulture);
                var dLat = destLat.ToString(CultureInfo.InvariantCulture);
                var dLng = destLng.ToString(CultureInfo.InvariantCulture);

                var url = $"https://api.tomtom.com/maps/orbis/routing/calculateRoute/{oLat},{oLng}:{dLat},{dLng}/json?apiVersion=2&traffic=live&departAt=now&key={Uri.EscapeDataString(apiKey)}";

                using var response = await client.GetAsync(url, ct);
                if (!response.IsSuccessStatusCode)
                {
                    var statusCode = (int)response.StatusCode;
                    _logger.LogWarning("TomTom routing failed: TOMTOM_HTTP_{StatusCode}.", statusCode);
                    return TomTomRouteOutcome.Fail($"TOMTOM_HTTP_{statusCode}", $"TomTom routing returned HTTP {statusCode}.");
                }

                await using var stream = await response.Content.ReadAsStreamAsync(ct);
                using var doc = await JsonDocument.ParseAsync(stream, cancellationToken: ct);

                if (!doc.RootElement.TryGetProperty("routes", out var routes) || routes.GetArrayLength() == 0)
                {
                    _logger.LogWarning("TomTom routing failed: TOMTOM_NO_ROUTES.");
                    return TomTomRouteOutcome.Fail("TOMTOM_NO_ROUTES", "TomTom returned no routes.");
                }

                var firstRoute = routes[0];
                if (!firstRoute.TryGetProperty("summary", out var summary))
                {
                    _logger.LogWarning("TomTom routing failed: TOMTOM_MISSING_SUMMARY.");
                    return TomTomRouteOutcome.Fail("TOMTOM_MISSING_SUMMARY", "TomTom route summary is missing.");
                }

                var lengthMeters = summary.TryGetProperty("lengthInMeters", out var lm) ? lm.GetDouble() : 0;
                var travelSeconds = summary.TryGetProperty("travelTimeInSeconds", out var tts) ? tts.GetDouble() : 0;
                var delaySeconds = summary.TryGetProperty("trafficDelayInSeconds", out var tds) ? tds.GetDouble() : 0;
                var arrivalTime = summary.TryGetProperty("arrivalTime", out var at) ? at.GetString() : null;

                var coords = new List<double[]>();
                if (firstRoute.TryGetProperty("legs", out var legs) && legs.GetArrayLength() > 0)
                {
                    var leg0 = legs[0];
                    if (leg0.TryGetProperty("points", out var points))
                    {
                        foreach (var pt in points.EnumerateArray())
                        {
                            if (pt.TryGetProperty("latitude", out var pLat) && pt.TryGetProperty("longitude", out var pLng))
                            {
                                coords.Add(new[] { pLat.GetDouble(), pLng.GetDouble() });
                            }
                        }
                    }
                }

                if (coords.Count < 2)
                {
                    _logger.LogWarning("TomTom routing failed: TOMTOM_INVALID_GEOMETRY.");
                    return TomTomRouteOutcome.Fail("TOMTOM_INVALID_GEOMETRY", "TomTom route geometry is empty.");
                }

                var result = new TomTomRouteResult
                {
                    RemainingDistanceKm = Math.Round(lengthMeters / 1000.0, 2),
                    TravelTimeMinutes = Math.Max(1, (int)Math.Round(travelSeconds / 60.0)),
                    TrafficDelayMinutes = Math.Max(0, (int)Math.Round(delaySeconds / 60.0)),
                    EstimatedArrivalTime = arrivalTime,
                    RouteCoordinates = coords,
                    RoutingProvider = "TomTom",
                    IsTrafficAware = true,
                    LastUpdatedAt = DateTime.UtcNow,
                };

                _cache.Set(cacheKey, result, TimeSpan.FromMinutes(5));
                return TomTomRouteOutcome.Ok(result);
            }
            catch (TaskCanceledException)
            {
                _logger.LogWarning("TomTom routing failed: TOMTOM_TIMEOUT.");
                return TomTomRouteOutcome.Fail("TOMTOM_TIMEOUT", "TomTom routing request timed out.");
            }
            catch (JsonException)
            {
                _logger.LogWarning("TomTom routing failed: TOMTOM_JSON_ERROR.");
                return TomTomRouteOutcome.Fail("TOMTOM_JSON_ERROR", "Failed to parse TomTom routing response.");
            }
            catch (Exception ex)
            {
                _logger.LogWarning(ex, "TomTom routing failed: TOMTOM_REQUEST_FAILED.");
                return TomTomRouteOutcome.Fail("TOMTOM_REQUEST_FAILED", "TomTom routing request failed.");
            }
        }
    }
}
