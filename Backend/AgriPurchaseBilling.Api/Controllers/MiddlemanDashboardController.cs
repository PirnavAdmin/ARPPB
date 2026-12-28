using System.Linq;
using System.Security.Claims;
using System.Threading.Tasks;
using AgriPurchaseBilling.Application.DTOs;
using AgriPurchaseBilling.Application.Interfaces;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Http;
using Microsoft.AspNetCore.Mvc;

namespace AgriPurchaseBilling.Api.Controllers
{
    [ApiController]
    [Route("api/v1/middleman/dashboard")]
    [Tags("Middleman - Dashboard")]
    [Authorize(Roles = "Middleman,Admin")]
    public class MiddlemanDashboardController : MiddlemanApiControllerBase
    {
        private readonly IMiddlemanDashboardService _dashboardService;

        public MiddlemanDashboardController(IMiddlemanDashboardService dashboardService)
        {
            _dashboardService = dashboardService;
        }

        private long GetUserId() => ResolveMiddlemanUserId();

        /// <summary>
        /// Get the unified Middleman Dashboard view model containing all fields and screens:
        /// 10 KPI carousel metrics (Primary 1/2 & Additional 2/2), 6-month purchase vs sales comparison series,
        /// 6-crop inventory stock breakdown (250 Qtl), 3 pending OTP confirmations, 6 recent transactions,
        /// and dedicated purchases, vendor sales, and customer sales audit feeds.
        /// GET /api/v1/middleman/dashboard
        /// </summary>
        [HttpGet]
        [EndpointSummary("Get Middleman dashboard overview")]
        public async Task<IActionResult> GetDashboard()
        {
            var userId = GetUserId();
            var data = await _dashboardService.GetDashboardAsync(userId);
            return Ok(new { success = true, data });
        }
    }
}
