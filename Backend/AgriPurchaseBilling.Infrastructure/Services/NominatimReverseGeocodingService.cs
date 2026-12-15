using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using System.Net.Http;
using System.Text.Json;
using System.Text.RegularExpressions;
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
            client.DefaultRequestHeaders.AcceptLanguage.ParseAdd("en-IN,en;q=0.9");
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

                if (root.TryGetProperty("error", out var errProp) && errProp.ValueKind == JsonValueKind.String)
                {
                    return ApiResponse<ReverseGeocodeDto>.Fail(
                        $"Unable to geocode the selected coordinates ({errProp.GetString()}).");
                }

                var dto = ParseNominatimElement(root, lat, lng);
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

        public async Task<ApiResponse<List<ReverseGeocodeDto>>> SearchAddressAsync(
            string query,
            CancellationToken cancellationToken = default)
        {
            var trimmed = (query ?? string.Empty).Trim();
            if (trimmed.Length < 2)
            {
                return ApiResponse<List<ReverseGeocodeDto>>.Fail("Please enter at least 2 characters to search for an address.");
            }

            try
            {
                var results = await FetchSearchResultsAsync(trimmed, restrictToIndia: true, cancellationToken);
                if (results.Count == 0)
                {
                    results = await FetchSearchResultsAsync(trimmed, restrictToIndia: false, cancellationToken);
                }

                return ApiResponse<List<ReverseGeocodeDto>>.Ok(
                    results,
                    results.Count > 0
                        ? $"Found {results.Count} matching location(s)."
                        : "No matching locations found for the entered address.");
            }
            catch (TaskCanceledException ex)
            {
                _logger.LogWarning(ex, "Address search timed out for query '{Query}'", trimmed);
                return ApiResponse<List<ReverseGeocodeDto>>.Fail("Address search timed out. Please try again.");
            }
            catch (Exception ex)
            {
                _logger.LogError(ex, "Address search failed for query '{Query}'", trimmed);
                return ApiResponse<List<ReverseGeocodeDto>>.Fail("Unable to search addresses right now. Please try again.");
            }
        }

        private async Task<List<ReverseGeocodeDto>> FetchSearchResultsAsync(
            string query,
            bool restrictToIndia,
            CancellationToken cancellationToken)
        {
            string encoded = Uri.EscapeDataString(query);
            string countryClause = restrictToIndia ? "&countrycodes=in" : string.Empty;
            string url = $"https://nominatim.openstreetmap.org/search?format=jsonv2&addressdetails=1&limit=6{countryClause}&q={encoded}";

            using var response = await SharedHttpClient.GetAsync(url, cancellationToken);
            if (!response.IsSuccessStatusCode)
            {
                _logger.LogWarning("Forward geocoding provider returned HTTP {StatusCode} for query '{Query}'",
                    (int)response.StatusCode, query);
                return new List<ReverseGeocodeDto>();
            }

            string json = await response.Content.ReadAsStringAsync(cancellationToken);
            if (string.IsNullOrWhiteSpace(json))
            {
                return new List<ReverseGeocodeDto>();
            }

            using var doc = JsonDocument.Parse(json);
            if (doc.RootElement.ValueKind != JsonValueKind.Array)
            {
                return new List<ReverseGeocodeDto>();
            }

            var items = new List<ReverseGeocodeDto>();
            foreach (var elem in doc.RootElement.EnumerateArray())
            {
                if (!TryGetDouble(elem, "lat", out double lat) || !TryGetDouble(elem, "lon", out double lng))
                    continue;
                if (!double.IsFinite(lat) || !double.IsFinite(lng) || (lat == 0 && lng == 0))
                    continue;

                items.Add(ParseNominatimElement(elem, lat, lng));
            }

            return items;
        }

        private static ReverseGeocodeDto ParseNominatimElement(JsonElement root, double lat, double lng)
        {
            string? displayName = GetString(root, "display_name");
            JsonElement addr = root.TryGetProperty("address", out var addrProp) && addrProp.ValueKind == JsonValueKind.Object
                ? addrProp
                : default;

            string? houseNo = GetString(addr, "house_number");
            string? building = GetString(addr, "building") ?? GetString(addr, "amenity") ?? GetString(addr, "shop") ?? GetString(addr, "commercial") ?? GetString(addr, "industrial");
            string? road = GetString(addr, "road") ?? GetString(addr, "pedestrian") ?? GetString(addr, "footway");
            string? village = GetString(addr, "village")
                ?? GetString(addr, "hamlet")
                ?? GetString(addr, "suburb")
                ?? GetString(addr, "neighbourhood")
                ?? GetString(addr, "quarter")
                ?? GetString(addr, "residential")
                ?? GetString(addr, "locality")
                ?? GetString(addr, "town");

            string? suburb = GetString(addr, "suburb")
                ?? GetString(addr, "neighbourhood")
                ?? GetString(addr, "quarter")
                ?? GetString(addr, "village")
                ?? GetString(addr, "hamlet");

            string? city = GetString(addr, "city")
                ?? GetString(addr, "town")
                ?? GetString(addr, "village")
                ?? GetString(addr, "municipality");

            string? rawDistrict = GetString(addr, "state_district")
                ?? GetString(addr, "district")
                ?? GetString(addr, "city");
            string? district = NormalizeDistrict(rawDistrict);

            string? rawMandal = GetString(addr, "county")
                ?? GetString(addr, "subdistrict")
                ?? GetString(addr, "municipality")
                ?? GetString(addr, "city_district")
                ?? GetString(addr, "town");
            string? mandal = NormalizeMandal(rawMandal, district);

            // If district was still empty, fall back to county
            if (string.IsNullOrWhiteSpace(district) && !string.IsNullOrWhiteSpace(rawMandal))
            {
                district = NormalizeDistrict(rawMandal);
            }

            string? state = GetString(addr, "state");
            string? rawPinCode = GetString(addr, "postcode");
            string pinCode = ExtractPinCode(rawPinCode);
            string? country = GetString(addr, "country");

            string composedAddress = !string.IsNullOrWhiteSpace(displayName)
                ? displayName
                : string.Join(", ", new[] { houseNo, building, road, village, mandal, district, state, pinCode, country }
                    .Where(s => !string.IsNullOrWhiteSpace(s))
                    .Distinct(StringComparer.OrdinalIgnoreCase));

            return new ReverseGeocodeDto
            {
                Address = composedAddress,
                Village = village ?? city ?? string.Empty,
                Locality = suburb ?? village ?? road ?? string.Empty,
                Area = suburb ?? village ?? string.Empty,
                Mandal = mandal ?? string.Empty,
                City = city ?? string.Empty,
                District = district ?? string.Empty,
                State = state ?? string.Empty,
                PinCode = pinCode,
                Country = country ?? string.Empty,
                Latitude = Math.Round(lat, 7, MidpointRounding.AwayFromZero),
                Longitude = Math.Round(lng, 7, MidpointRounding.AwayFromZero)
            };
        }

        private static string? NormalizeDistrict(string? raw)
        {
            if (string.IsNullOrWhiteSpace(raw)) return null;
            var cleaned = raw.Trim();
            cleaned = Regex.Replace(cleaned, @"\s+district$", string.Empty, RegexOptions.IgnoreCase).Trim();
            return cleaned;
        }

        private static string? NormalizeMandal(string? rawMandal, string? district)
        {
            if (string.IsNullOrWhiteSpace(rawMandal)) return null;
            var cleaned = rawMandal.Trim();
            cleaned = Regex.Replace(cleaned, @"\s+(mandal|taluk|taluka|tehsil|sub-?district)$", string.Empty, RegexOptions.IgnoreCase).Trim();
            if (string.IsNullOrWhiteSpace(cleaned)) return rawMandal.Trim();
            // Avoid duplicating exact district name if OSM only provided district as county
            if (!string.IsNullOrWhiteSpace(district) &&
                string.Equals(cleaned, district, StringComparison.OrdinalIgnoreCase) &&
                !rawMandal.Contains("mandal", StringComparison.OrdinalIgnoreCase) &&
                !rawMandal.Contains("taluk", StringComparison.OrdinalIgnoreCase) &&
                !rawMandal.Contains("tehsil", StringComparison.OrdinalIgnoreCase))
            {
                return cleaned;
            }
            return cleaned;
        }

        private static string ExtractPinCode(string? raw)
        {
            if (string.IsNullOrWhiteSpace(raw)) return string.Empty;
            var digits = new string(raw.Where(char.IsDigit).ToArray());
            if (digits.Length == 6) return digits;
            var match = Regex.Match(raw, @"\b\d{6}\b");
            return match.Success ? match.Value : raw.Trim();
        }

        private static string? GetString(JsonElement element, string propertyName)
        {
            if (element.ValueKind != JsonValueKind.Object) return null;
            if (!element.TryGetProperty(propertyName, out var prop)) return null;
            return prop.ValueKind == JsonValueKind.String ? prop.GetString() : null;
        }

        private static bool TryGetDouble(JsonElement element, string propertyName, out double value)
        {
            value = 0;
            if (element.ValueKind != JsonValueKind.Object) return false;
            if (!element.TryGetProperty(propertyName, out var prop)) return false;
            if (prop.ValueKind == JsonValueKind.Number) return prop.TryGetDouble(out value);
            if (prop.ValueKind == JsonValueKind.String)
                return double.TryParse(prop.GetString(), NumberStyles.Float, CultureInfo.InvariantCulture, out value);
            return false;
        }
    }
}
