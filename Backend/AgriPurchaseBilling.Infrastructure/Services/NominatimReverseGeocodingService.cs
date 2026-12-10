using System;
using System.Globalization;
using System.Net.Http;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;
using AgriPurchaseBilling.Application.DTOs;
using AgriPurchaseBilling.Application.Interfaces;
using Microsoft.Extensions.Logging;

namespace AgriPurchaseBilling.Infrastructure.Services
{
    public sealed class NominatimReverseGeocodingService : IReverseGeocodingService
    {
        private static readonly HttpClient SharedHttpClient = CreateHttpClient();
        private readonly ILogger<NominatimReverseGeocodingService> _logger;

        public NominatimReverseGeocodingService(ILogger<NominatimReverseGeocodingService> logger)
        {
            _logger = logger;
        }

        private static HttpClient CreateHttpClient()
        {
            var client = new HttpClient
            {
                Timeout = TimeSpan.FromSeconds(10)
            };
            client.DefaultRequestHeaders.UserAgent.ParseAdd("AgriConnectERP/1.0 (PortalLocation)");
            return client;
        }

        public async Task<ApiResponse<ReverseGeocodeDto>> ReverseGeocodeAsync(
            double lat,
            double lng,
            CancellationToken cancellationToken = default)
        {
            if (!double.IsFinite(lat) || !double.IsFinite(lng) ||
                lat < -90 || lat > 90 || lng < -180 || lng > 180 ||
                (lat == 0 && lng == 0))
            {
                return ApiResponse<ReverseGeocodeDto>.Fail("Valid GPS latitude and longitude are required.");
            }

            string url = string.Format(
                CultureInfo.InvariantCulture,
                "https://nominatim.openstreetmap.org/reverse?format=jsonv2&lat={0}&lon={1}&addressdetails=1",
                lat,
                lng);

            try
            {
                using var response = await SharedHttpClient.GetAsync(url, cancellationToken);
                if (!response.IsSuccessStatusCode)
                {
                    _logger.LogWarning("Reverse geocoding provider returned HTTP {StatusCode} for ({Lat}, {Lng})",
                        (int)response.StatusCode, lat, lng);
                    return ApiResponse<ReverseGeocodeDto>.Fail("Unable to resolve address from geocoding provider.");
                }

                string json = await response.Content.ReadAsStringAsync(cancellationToken);
                if (string.IsNullOrWhiteSpace(json))
                {
                    return ApiResponse<ReverseGeocodeDto>.Fail("Geocoding provider returned an empty response.");
                }

                using var doc = JsonDocument.Parse(json);
                var root = doc.RootElement;

                string? displayName = GetString(root, "display_name");
                JsonElement addr = root.TryGetProperty("address", out var addrProp) && addrProp.ValueKind == JsonValueKind.Object
                    ? addrProp
                    : default;

                string? road = addr.ValueKind == JsonValueKind.Object ? GetString(addr, "road") : null;
                string? suburb = addr.ValueKind == JsonValueKind.Object
                    ? (GetString(addr, "suburb") ?? GetString(addr, "neighbourhood") ?? GetString(addr, "quarter"))
                    : null;
                string? city = addr.ValueKind == JsonValueKind.Object
                    ? (GetString(addr, "city") ?? GetString(addr, "town") ?? GetString(addr, "village") ?? GetString(addr, "county"))
                    : null;
                string? district = addr.ValueKind == JsonValueKind.Object
                    ? (GetString(addr, "state_district") ?? GetString(addr, "county"))
                    : null;
                string? state = addr.ValueKind == JsonValueKind.Object ? GetString(addr, "state") : null;
                string? pinCode = addr.ValueKind == JsonValueKind.Object ? GetString(addr, "postcode") : null;

                string composedAddress = !string.IsNullOrWhiteSpace(displayName)
                    ? displayName
                    : string.Join(", ", Array.FindAll(
                        new[] { road, suburb, city, state },
                        s => !string.IsNullOrWhiteSpace(s)));

                var dto = new ReverseGeocodeDto
                {
                    Address = composedAddress,
                    Locality = suburb ?? road ?? string.Empty,
                    Area = suburb ?? string.Empty,
                    City = city ?? string.Empty,
                    District = district ?? string.Empty,
                    State = state ?? string.Empty,
                    PinCode = pinCode ?? string.Empty,
                    Latitude = lat,
                    Longitude = lng
                };

                return ApiResponse<ReverseGeocodeDto>.Ok(dto, "Location resolved successfully.");
            }
            catch (TaskCanceledException ex)
            {
                _logger.LogWarning(ex, "Reverse geocoding request timed out for ({Lat}, {Lng})", lat, lng);
                return ApiResponse<ReverseGeocodeDto>.Fail("Geocoding provider timed out. Please try again.");
            }
            catch (Exception ex)
            {
                _logger.LogError(ex, "Reverse geocoding failed for ({Lat}, {Lng})", lat, lng);
                return ApiResponse<ReverseGeocodeDto>.Fail("Unable to resolve address from geocoding provider.");
            }
        }

        private static string? GetString(JsonElement element, string propertyName)
        {
            if (element.ValueKind != JsonValueKind.Object) return null;
            if (!element.TryGetProperty(propertyName, out var prop)) return null;
            return prop.ValueKind == JsonValueKind.String ? prop.GetString() : null;
        }
    }
}

