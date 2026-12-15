using System.Collections.Generic;
using System.Threading;
using System.Threading.Tasks;
using AgriPurchaseBilling.Application.DTOs;
using AgriPurchaseBilling.Application.Interfaces;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Http;
using Microsoft.AspNetCore.Mvc;

namespace AgriPurchaseBilling.Api.Controllers
{
    [ApiController]
    [Authorize(Roles = "Middleman")]
    [Route("api/v1/middleman/location")]
    [Produces("application/json")]
    public sealed class MiddlemanLocationController : ControllerBase
    {
        private readonly IReverseGeocodingService _geocodingService;

        public MiddlemanLocationController(IReverseGeocodingService geocodingService)
        {
            _geocodingService = geocodingService;
        }

        /// <summary>
        /// Supports both Reverse Geocoding (?lat=&amp;lng=) and Forward Geocoding (?q=address)
        /// through the existing Middleman location endpoint without introducing duplicate routes.
        /// </summary>
        [HttpGet("reverse-geocode")]
        [ProducesResponseType(typeof(ApiResponse<ReverseGeocodeDto>), StatusCodes.Status200OK)]
        [ProducesResponseType(typeof(ApiResponse<List<ReverseGeocodeDto>>), StatusCodes.Status200OK)]
        [ProducesResponseType(typeof(ApiResponse<ReverseGeocodeDto>), StatusCodes.Status400BadRequest)]
        [ProducesResponseType(typeof(ApiResponse<ReverseGeocodeDto>), StatusCodes.Status502BadGateway)]
        public async Task<IActionResult> ReverseGeocode(
            [FromQuery] double? lat,
            [FromQuery] double? lng,
            [FromQuery] string? q,
            CancellationToken cancellationToken)
        {
            // Forward Geocoding mode: address search suggestions
            if (q != null)
            {
                var trimmed = q.Trim();
                if (trimmed.Length < 2)
                {
                    return BadRequest(ApiResponse<List<ReverseGeocodeDto>>.Fail(
                        "Please enter at least 2 characters to search for an address."));
                }

                var searchResult = await _geocodingService.SearchAddressAsync(trimmed, cancellationToken);
                return searchResult.Success
                    ? Ok(searchResult)
                    : StatusCode(StatusCodes.Status502BadGateway, searchResult);
            }

            // Reverse Geocoding mode: coordinates -> address
            if (!lat.HasValue || !lng.HasValue ||
                !double.IsFinite(lat.Value) || !double.IsFinite(lng.Value) ||
                lat.Value < -90 || lat.Value > 90 ||
                lng.Value < -180 || lng.Value > 180 ||
                (lat.Value == 0 && lng.Value == 0))
            {
                return BadRequest(ApiResponse<ReverseGeocodeDto>.Fail("Valid GPS latitude and longitude are required."));
            }

            var result = await _geocodingService.ReverseGeocodeAsync(lat.Value, lng.Value, cancellationToken);
            return result.Success ? Ok(result) : StatusCode(StatusCodes.Status502BadGateway, result);
        }
    }
}
