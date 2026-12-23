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
            if (!IsValidCoord(originLat, originLng) || !IsValidCoord(destLat, destLng))
            {
                _logger.LogWarning("TomTom routing failed: TOMTOM_INVALID_COORDS.");
                return TomTomRouteOutcome.Fail("TOMTOM_INVALID_COORDS", "Invalid origin or destination coordinates.");
            }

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
                    string? rawError = null;
                    try
                    {
                        rawError = await response.Content.ReadAsStringAsync(ct);
                    }
                    catch
                    {
                        // Ignore error body read failures
                    }
                    var sanitized = SanitizeErrorSnippet(rawError, apiKey);
                    _logger.LogWarning(
                        "TomTom routing failed: TOMTOM_HTTP_{StatusCode}. Detail: {Detail}",
                        statusCode,
                        sanitized);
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

                var lengthMeters = summary.TryGetProperty("lengthInMeters", out var lm) ? lm.GetDouble() : -1;
                var travelSeconds = summary.TryGetProperty("travelTimeInSeconds", out var tts) ? tts.GetDouble() : -1;
                var delaySeconds = summary.TryGetProperty("trafficDelayInSeconds", out var tds) ? tds.GetDouble() : 0;
                var arrivalTime = summary.TryGetProperty("arrivalTime", out var at) ? at.GetString() : null;

                if (lengthMeters < 0 || travelSeconds <= 0)
                {
                    _logger.LogWarning("TomTom routing failed: TOMTOM_INVALID_SUMMARY.");
                    return TomTomRouteOutcome.Fail("TOMTOM_INVALID_SUMMARY", "TomTom route summary values are invalid.");
                }

                var coords = new List<double[]>();
                if (firstRoute.TryGetProperty("legs", out var legs) && legs.ValueKind == JsonValueKind.Array)
                {
                    foreach (var leg in legs.EnumerateArray())
                    {
                        if (leg.TryGetProperty("points", out var legPoints) && legPoints.ValueKind == JsonValueKind.Array)
                        {
                            AppendPoints(legPoints, coords);
                        }
                    }
                }

                // TomTom Orbis Routing API v2 may return geometry under routes[0].points
                if (coords.Count < 2 && firstRoute.TryGetProperty("points", out var routePoints) && routePoints.ValueKind == JsonValueKind.Array)
                {
                    coords.Clear();
                    AppendPoints(routePoints, coords);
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
            catch (TaskCanceledException) when (ct.IsCancellationRequested)
            {
                return TomTomRouteOutcome.Fail("TOMTOM_CANCELLED", "TomTom routing request was cancelled.");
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

        private static bool IsValidCoord(decimal lat, decimal lng) =>
            lat >= -90m && lat <= 90m && lng >= -180m && lng <= 180m && !(lat == 0m && lng == 0m);

        private static void AppendPoints(JsonElement pointsArray, List<double[]> target)
        {
            foreach (var pt in pointsArray.EnumerateArray())
            {
                if (pt.TryGetProperty("latitude", out var pLat) && pt.TryGetProperty("longitude", out var pLng))
                {
                    var lat = pLat.GetDouble();
                    var lng = pLng.GetDouble();
                    if (double.IsFinite(lat) && double.IsFinite(lng))
                    {
                        target.Add(new[] { lat, lng });
                    }
                }
            }
        }

        private static string SanitizeErrorSnippet(string? raw, string apiKey)
        {
            if (string.IsNullOrWhiteSpace(raw)) return "none";
            var cleaned = raw.Replace(apiKey, "[REDACTED]", StringComparison.OrdinalIgnoreCase)
                             .Replace("\r", " ")
                             .Replace("\n", " ")
                             .Trim();
            return cleaned.Length > 240 ? cleaned[..240] : cleaned;
        }

        public async Task<(decimal Latitude, decimal Longitude)?> GeocodeAddressAsync(
            string? address,
            CancellationToken ct = default)
        {
            var rawSegments = (address ?? string.Empty)
                .Split(',', StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries)
                .Distinct(StringComparer.OrdinalIgnoreCase)
                .ToList();

            if (rawSegments.Count == 0)
            {
                return null;
            }

            var normalized = string.Join(", ", rawSegments);
            if (normalized.Length < 4)
            {
                return null;
            }

            var cacheKey = $"geocode_addr:{normalized.ToLowerInvariant()}";
            if (_cache.TryGetValue(cacheKey, out (decimal Lat, decimal Lng) cachedCoords))
            {
                return cachedCoords;
            }

            var candidates = new List<string> { normalized };
            var asciiSegments = rawSegments
                .Select(s => System.Text.RegularExpressions.Regex.Replace(s, @"[^\x20-\x7E]", " ").Trim())
                .Where(s => !string.IsNullOrWhiteSpace(s))
                .Distinct(StringComparer.OrdinalIgnoreCase)
                .ToList();

            if (asciiSegments.Count > 0)
            {
                var asciiFull = string.Join(", ", asciiSegments);
                if (!candidates.Contains(asciiFull, StringComparer.OrdinalIgnoreCase))
                    candidates.Add(asciiFull);
                if (asciiSegments.Count >= 3)
                {
                    var tail = string.Join(", ", asciiSegments.Skip(Math.Max(0, asciiSegments.Count - 3)));
                    if (!candidates.Contains(tail, StringComparer.OrdinalIgnoreCase))
                        candidates.Add(tail);
                }
            }

            var pinMatch = System.Text.RegularExpressions.Regex.Match(normalized, @"\b([1-9]\d{5})\b");
            if (pinMatch.Success)
            {
                var pinQuery = $"{pinMatch.Groups[1].Value}, India";
                if (!candidates.Contains(pinQuery, StringComparer.OrdinalIgnoreCase))
                    candidates.Add(pinQuery);
            }

            var apiKey = _configuration["TomTom:ApiKey"]?.Trim();
            var hasTomTomKey = !string.IsNullOrWhiteSpace(apiKey) &&
                !string.Equals(apiKey, "YOUR_TOMTOM_API_KEY", StringComparison.OrdinalIgnoreCase) &&
                !string.Equals(apiKey, "PASTE_NEW_KEY_HERE", StringComparison.OrdinalIgnoreCase) &&
                !string.Equals(apiKey, "YOUR_ACTUAL_NEW_KEY", StringComparison.OrdinalIgnoreCase);

            foreach (var query in candidates)
            {
                if (hasTomTomKey)
                {
                    try
                    {
                        var client = _httpClientFactory.CreateClient("TomTom");
                        client.Timeout = TimeSpan.FromSeconds(8);
                        var ttUrl = $"https://api.tomtom.com/search/2/geocode/{Uri.EscapeDataString(query)}.json?limit=1&countrySet=IN&key={Uri.EscapeDataString(apiKey!)}";
                        using var resp = await client.GetAsync(ttUrl, ct);
                        if (resp.IsSuccessStatusCode)
                        {
                            await using var stream = await resp.Content.ReadAsStreamAsync(ct);
                            using var doc = await JsonDocument.ParseAsync(stream, cancellationToken: ct);
                            if (doc.RootElement.TryGetProperty("results", out var results) && results.GetArrayLength() > 0)
                            {
                                var first = results[0];
                                if (first.TryGetProperty("position", out var pos) &&
                                    pos.TryGetProperty("lat", out var latEl) &&
                                    pos.TryGetProperty("lon", out var lonEl))
                                {
                                    var coords = (Math.Round(latEl.GetDecimal(), 7), Math.Round(lonEl.GetDecimal(), 7));
                                    _cache.Set(cacheKey, coords, TimeSpan.FromHours(24));
                                    return coords;
                                }
                            }
                        }
                    }
                    catch (Exception ex)
                    {
                        _logger.LogDebug(ex, "TomTom geocode failed for query '{Query}'; falling back.", query);
                    }
                }

                try
                {
                    var client = _httpClientFactory.CreateClient();
                    client.Timeout = TimeSpan.FromSeconds(8);
                    using var req = new HttpRequestMessage(
                        HttpMethod.Get,
                        $"https://nominatim.openstreetmap.org/search?format=json&limit=1&countrycodes=in&q={Uri.EscapeDataString(query)}");
                    req.Headers.TryAddWithoutValidation("User-Agent", "ARPPB-Tracking/1.0");

                    using var resp = await client.SendAsync(req, ct);
                    if (resp.IsSuccessStatusCode)
                    {
                        await using var stream = await resp.Content.ReadAsStreamAsync(ct);
                        using var doc = await JsonDocument.ParseAsync(stream, cancellationToken: ct);
                        if (doc.RootElement.ValueKind == JsonValueKind.Array && doc.RootElement.GetArrayLength() > 0)
                        {
                            var first = doc.RootElement[0];
                            if (first.TryGetProperty("lat", out var latEl) &&
                                first.TryGetProperty("lon", out var lonEl) &&
                                decimal.TryParse(latEl.GetString(), NumberStyles.Any, CultureInfo.InvariantCulture, out var lat) &&
                                decimal.TryParse(lonEl.GetString(), NumberStyles.Any, CultureInfo.InvariantCulture, out var lon))
                            {
                                var coords = (Math.Round(lat, 7), Math.Round(lon, 7));
                                _cache.Set(cacheKey, coords, TimeSpan.FromHours(24));
                                return coords;
                            }
                        }
                    }
                }
                catch (Exception ex)
                {
                    _logger.LogDebug(ex, "Nominatim geocode fallback failed for query '{Query}'.", query);
                }
            }

            return null;
        }
    }
}
