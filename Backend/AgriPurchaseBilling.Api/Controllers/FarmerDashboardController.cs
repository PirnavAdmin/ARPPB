using System;
using System.Linq;
using System.Security.Claims;
using System.Threading;
using System.Threading.Tasks;
using AgriPurchaseBilling.Application.DTOs;
using AgriPurchaseBilling.Application.Interfaces;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Http;
using Microsoft.AspNetCore.Mvc;

namespace AgriPurchaseBilling.Api.Controllers
{
    /// <summary>
    /// Farmer Portal – Single Unified Dashboard API.
    /// Aggregates all frontend Farmer Dashboard metrics, charts, crops inventory,
    /// recent sales transactions across all buyer channels (Middlemen, Vendors, Customers),
    /// pending OTP confirmations, payment breakdowns, and market prices into a single GET request.
    /// </summary>
    [ApiController]
    [Route("api/v1/farmer/dashboard")]
    [Tags("Farmer - Dashboard")]
    [Produces("application/json")]
    public class FarmerDashboardController : ControllerBase
    {
        private readonly IFarmerDashboardService _dashboardService;

        public FarmerDashboardController(IFarmerDashboardService dashboardService)
        {
            _dashboardService = dashboardService;
        }

        private long ResolveUserId(long? explicitUserId)
        {
            if (explicitUserId.HasValue && explicitUserId.Value > 0)
            {
                return explicitUserId.Value;
            }

            var claim = User.FindFirst(ClaimTypes.NameIdentifier) ??
                        User.FindFirst("sub") ??
                        User.FindFirst("userId") ??
                        User.FindFirst("UserId");

            if (claim != null && long.TryParse(claim.Value, out long parsedId) && parsedId > 0)
            {
                return parsedId;
            }

            if (Request.Headers.TryGetValue("X-User-Id", out var hVal) &&
                long.TryParse(hVal.FirstOrDefault(), out var hId) && hId > 0)
            {
                return hId;
            }

            return 0;
        }

        /// <summary>
        /// Single unified GET endpoint returning the complete Farmer Dashboard:
        /// Top summary KPI cards, monthly sales trend, crop-wise breakdown,
        /// 3-way buyer channel distribution (Middleman, Vendor, Customer),
        /// payment status breakdown, registered crops inventory, recent sales transactions,
        /// pending OTP authorizations, and live mandi market prices.
        /// GET /api/v1/farmer/dashboard
        /// </summary>
        [HttpGet]
        [AllowAnonymous]
        [ProducesResponseType(typeof(ApiResponse<FarmerDashboardResponseDto>), StatusCodes.Status200OK)]
        [ProducesResponseType(typeof(ApiResponse<FarmerDashboardResponseDto>), StatusCodes.Status401Unauthorized)]
        [ProducesResponseType(typeof(ApiResponse<FarmerDashboardResponseDto>), StatusCodes.Status404NotFound)]
        public async Task<IActionResult> GetDashboard(
            [FromQuery] long? userId = null,
            CancellationToken cancellationToken = default)
        {
            long resolvedUserId = ResolveUserId(userId);
            if (resolvedUserId <= 0)
            {
                return Unauthorized(ApiResponse<FarmerDashboardResponseDto>.Fail(
                    "Unable to determine authenticated user. Please login or provide userId."));
            }

            var dashboard = await _dashboardService.GetDashboardAsync(resolvedUserId, cancellationToken);
            if (dashboard == null)
            {
                return NotFound(ApiResponse<FarmerDashboardResponseDto>.Fail(
                    $"Farmer profile not found for userId '{resolvedUserId}'."));
            }

            return Ok(ApiResponse<FarmerDashboardResponseDto>.Ok(dashboard, "Farmer dashboard data retrieved successfully."));
        }
    }
}
