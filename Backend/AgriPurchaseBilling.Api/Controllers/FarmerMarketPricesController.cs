using System.Collections.Generic;
using System.Threading;
using System.Threading.Tasks;
using AgriPurchaseBilling.Application.DTOs;
using AgriPurchaseBilling.Application.Interfaces;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Http;
using Microsoft.AspNetCore.Mvc;

namespace Backend.AgriPurchaseBilling.Api.Controllers
{
    /// <summary>
    /// APIs dedicated to the "Daily Mandi Market Prices" page:
    /// - Pan-India State Filter dropdown options with live mandi counts
    /// - Commodities list for selection dropdown
    /// - Commodity prices data table with state, search, and category filtering
    /// - Interactive "View Chart" trend modal with recent 5-day price movement
    /// </summary>
    [ApiController]
    [Route("api/v1/farmer/market-prices")]
    [Produces("application/json")]
    public class FarmerMarketPricesController : ControllerBase
    {
        private readonly IFarmerMarketPriceService _priceService;

        public FarmerMarketPricesController(IFarmerMarketPriceService priceService)
        {
            _priceService = priceService;
        }

        /// <summary>
        /// Retrieves the list of active states across India for the State Filter dropdown.
        /// </summary>
        [HttpGet("states")]
        [AllowAnonymous]
        [ProducesResponseType(typeof(ApiResponse<List<MarketPriceStateOptionDto>>), StatusCodes.Status200OK)]
        public async Task<IActionResult> GetStates(CancellationToken ct = default)
        {
            var result = await _priceService.GetStatesAsync(ct);
            return Ok(result);
        }

        /// <summary>
        /// Retrieves list of distinct commodities available for a state.
        /// </summary>
        [HttpGet("commodities")]
        [AllowAnonymous]
        [ProducesResponseType(typeof(ApiResponse<List<string>>), StatusCodes.Status200OK)]
        public async Task<IActionResult> GetCommodities([FromQuery] string? state, CancellationToken ct = default)
        {
            var result = await _priceService.GetCommoditiesAsync(state, ct);
            return Ok(result);
        }

        /// <summary>
        /// Retrieves commodity prices across regional APMC yards and pan-India wholesale mandis.
        /// Supports filtering by state, category, text search, and pagination; emits X-Total-Count response header.
        /// </summary>
        [HttpGet]
        [AllowAnonymous]
        [ProducesResponseType(typeof(ApiResponse<List<FarmerMarketPriceItemDto>>), StatusCodes.Status200OK)]
        public async Task<IActionResult> GetMarketPrices(
            [FromQuery] FarmerMarketPriceFilterDto filters,
            CancellationToken ct = default)
        {
            var (result, totalCount) = await _priceService.GetMarketPricesWithTotalAsync(filters, ct);
            Response.Headers["X-Total-Count"] = totalCount.ToString();
            return Ok(result);
        }

        /// <summary>
        /// Powers the "View Chart" modal: returns today's rate, average range, daily trend, and recent 5-day price movement trend.
        /// Supports numeric ID or commodity code.
        /// </summary>
        [HttpGet("{id}/chart")]
        [AllowAnonymous]
        [ProducesResponseType(typeof(ApiResponse<FarmerMarketPriceChartDto>), StatusCodes.Status200OK)]
        [ProducesResponseType(typeof(ApiResponse<FarmerMarketPriceChartDto>), StatusCodes.Status404NotFound)]
        public async Task<IActionResult> GetChart(
            [FromRoute] string id,
            CancellationToken ct = default)
        {
            var result = await _priceService.GetChartAsync(id, ct);
            if (!result.Success)
            {
                return NotFound(result);
            }

            return Ok(result);
        }

        /// <summary>
        /// Retrieves details of a specific mandi market price commodity by ID or code.
        /// </summary>
        [HttpGet("{id}")]
        [AllowAnonymous]
        [ProducesResponseType(typeof(ApiResponse<FarmerMarketPriceItemDto>), StatusCodes.Status200OK)]
        [ProducesResponseType(typeof(ApiResponse<FarmerMarketPriceItemDto>), StatusCodes.Status404NotFound)]
        public async Task<IActionResult> GetById(
            [FromRoute] string id,
            CancellationToken ct = default)
        {
            var result = await _priceService.GetByIdAsync(id, ct);
            if (!result.Success)
            {
                return NotFound(result);
            }

            return Ok(result);
        }
    }
}
