using System;
using System.Globalization;
using System.Net.Http;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;
using AgriPurchaseBilling.Application.DTOs;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Http;
using Microsoft.AspNetCore.Mvc;

namespace AgriPurchaseBilling.Api.Controllers
{
    [ApiController]
    [Authorize(Roles = "Customer")]
    [Route("api/v1/customer/location")]
    [Produces("application/json")]
    public sealed class CustomerLocationController : ControllerBase
    {
        private static readonly HttpClient SharedHttpClient = CreateHttpClient();

        private static HttpClient CreateHttpClient()
        {
            var client = new HttpClient
            {
                Timeout = TimeSpan.FromSeconds(10)
            };
            client.DefaultRequestHeaders.UserAgent.ParseAdd("AgriConnectERP/1.0 (CustomerPortal)");
            return client;
        }

        [HttpGet("reverse-geocode")]
        [ProducesResponseType(typeof(ApiResponse<CustomerReverseGeocodeDto>), StatusCodes.Status200OK)]
        [ProducesResponseType(typeof(ApiResponse<CustomerReverseGeocodeDto>), StatusCodes.Status400BadRequest)]
        [ProducesResponseType(typeof(ApiResponse<CustomerReverseGeocodeDto>), StatusCodes.Status502BadGateway)]
        public async Task<IActionResult> ReverseGeocode(
            [FromQuery] double lat,
            [FromQuery] double lng,
            CancellationToken cancellationToken)
        {
            if (!double.IsFinite(lat) || !double.IsFinite(lng) || lat < -90 || lat > 90 || lng < -180 || lng > 180 || (lat == 0 && lng == 0))
            {
                return BadRequest(ApiResponse<CustomerReverseGeocodeDto>.Fail("Valid GPS latitude and longitude are required."));
            }

            string url = string.Format(
                CultureInfo.InvariantCulture,
                "https://nominatim.openstreetmap.org/reverse?format=jsonv2&lat={0}&lon={1}&addressdetails=1",
                lat,
                lng);

            try
            {
                using var response = await SharedHttpClient.GetAsync(url, cancellationToken);
                if (response.IsSuccessStatusCode)
                {
                    string json = await response.Content.ReadAsStringAsync(cancellationToken);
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

                    var dto = new CustomerReverseGeocodeDto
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

                    return Ok(ApiResponse<CustomerReverseGeocodeDto>.Ok(dto, "Location resolved successfully."));
                }
            }
            catch (OperationCanceledException) when (cancellationToken.IsCancellationRequested)
            {
                return StatusCode(
                    StatusCodes.Status504GatewayTimeout,
                    ApiResponse<CustomerReverseGeocodeDto>.Fail("Geocoding request timed out."));
            }
            catch (Exception)
            {
                // Fall through to secondary geocoding provider
            }

            var fallbackDto = await TryBigDataCloudFallbackAsync(lat, lng, cancellationToken);
            if (fallbackDto != null)
            {
                return Ok(ApiResponse<CustomerReverseGeocodeDto>.Ok(fallbackDto, "Location resolved successfully."));
            }

            return StatusCode(
                StatusCodes.Status502BadGateway,
                ApiResponse<CustomerReverseGeocodeDto>.Fail("Failed to resolve address from geocoding service."));
        }

        private static async Task<CustomerReverseGeocodeDto?> TryBigDataCloudFallbackAsync(
            double lat,
            double lng,
            CancellationToken cancellationToken)
        {
            try
            {
                string fallbackUrl = string.Format(
                    CultureInfo.InvariantCulture,
                    "https://api.bigdatacloud.net/data/reverse-geocode-client?latitude={0}&longitude={1}&localityLanguage=en",
                    lat,
                    lng);

                using var res = await SharedHttpClient.GetAsync(fallbackUrl, cancellationToken);
                if (!res.IsSuccessStatusCode) return null;

                string json = await res.Content.ReadAsStringAsync(cancellationToken);
                using var doc = JsonDocument.Parse(json);
                var root = doc.RootElement;

                string? locality = GetString(root, "locality");
                string? city = GetString(root, "city") ?? locality;
                string? state = GetString(root, "principalSubdivision");
                string? pinCode = GetString(root, "postcode");
                string composedAddress = string.Join(", ", Array.FindAll(
                    new[] { locality, city, state, pinCode },
                    s => !string.IsNullOrWhiteSpace(s)));

                return new CustomerReverseGeocodeDto
                {
                    Address = composedAddress,
                    Locality = locality ?? string.Empty,
                    Area = locality ?? string.Empty,
                    City = city ?? string.Empty,
                    District = string.Empty,
                    State = state ?? string.Empty,
                    PinCode = pinCode ?? string.Empty,
                    Latitude = lat,
                    Longitude = lng
                };
            }
            catch
            {
                return null;
            }
        }

        private static string? GetString(JsonElement element, string propertyName)
        {
            if (element.TryGetProperty(propertyName, out var prop) && prop.ValueKind == JsonValueKind.String)
            {
                string? val = prop.GetString()?.Trim();
                return string.IsNullOrWhiteSpace(val) ? null : val;
            }
            return null;
        }
    }

    public class CustomerReverseGeocodeDto
    {
        public string Address { get; set; } = string.Empty;
        public string Locality { get; set; } = string.Empty;
        public string Area { get; set; } = string.Empty;
        public string City { get; set; } = string.Empty;
        public string District { get; set; } = string.Empty;
        public string State { get; set; } = string.Empty;
        public string PinCode { get; set; } = string.Empty;
        public double Latitude { get; set; }
        public double Longitude { get; set; }
    }
}
