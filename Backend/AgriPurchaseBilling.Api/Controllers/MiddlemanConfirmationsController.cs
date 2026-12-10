using System;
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
    [Route("api/v1/middleman/confirmations")]
    [Route("api/v1/middleman/otp-confirmations")]
    [Route("api/v1/middleman/otp")]
    [Tags("Middleman - OTP Confirmations")]
    [Authorize(Roles = "Middleman,Admin")]
    public class MiddlemanConfirmationsController : ControllerBase
    {
        private readonly IMiddlemanConfirmationsService _confirmationsService;

        public MiddlemanConfirmationsController(IMiddlemanConfirmationsService confirmationsService)
        {
            _confirmationsService = confirmationsService;
        }

        private long GetUserId()
        {
            var value = User.FindFirstValue(ClaimTypes.NameIdentifier)
                ?? User.FindFirstValue("id")
                ?? User.FindFirstValue("userId")
                ?? User.FindFirstValue("sub");
            return long.TryParse(value, out var id) && id > 0 ? id : 0;
        }

        private IActionResult MapConfirmationException(Exception ex)
        {
            if (ex is AgriPurchaseBilling.Application.Interfaces.VendorPortal.VendorPortalException vpex)
            {
                return StatusCode(vpex.StatusCode, new { success = false, message = vpex.Message });
            }
            var msg = ex.InnerException?.Message ?? ex.Message;
            if (msg.Contains("not found", StringComparison.OrdinalIgnoreCase))
            {
                return NotFound(new { success = false, message = msg });
            }
            if (msg.Contains("already", StringComparison.OrdinalIgnoreCase) ||
                msg.Contains("insufficient", StringComparison.OrdinalIgnoreCase))
            {
                return Conflict(new { success = false, message = msg });
            }
            return BadRequest(new { success = false, message = msg });
        }

        /// <summary>
        /// Unified OTP Confirmations endpoint: returns KPI summary counters (Pending, Verified, Expired) AND paginated confirmations list, or single record by ID.
        /// GET /api/v1/middleman/confirmations
        /// GET /api/v1/middleman/otp-confirmations
        /// GET /api/v1/middleman/otp
        /// </summary>
        [HttpGet]
        [EndpointSummary("Get OTP confirmations summary and list")]
        public async Task<IActionResult> GetConfirmations(
            [FromQuery] string? id = null,
            [FromQuery] MiddlemanOtpQueryDto? query = null,
            [FromQuery] string? partyFilter = null)
        {
            var userId = GetUserId();
            if (userId <= 0) return Unauthorized(new { success = false, message = "Invalid or missing middleman authentication claim." });
            query ??= new MiddlemanOtpQueryDto();

            if (!string.IsNullOrWhiteSpace(id))
            {
                var item = await _confirmationsService.GetConfirmationByIdAsync(userId, id);
                if (item == null)
                {
                    return NotFound(new { success = false, message = $"OTP confirmation '{id}' not found." });
                }
                return Ok(new { success = true, data = item });
            }

            if (string.IsNullOrWhiteSpace(query.Search) && !string.IsNullOrWhiteSpace(partyFilter))
            {
                query.Search = partyFilter;
            }

            var (summary, page) = await _confirmationsService.GetConfirmationsWithSummaryAsync(userId, query);

            return Ok(new
            {
                success = true,
                summary = summary,
                totalPending = summary.PendingCount,
                totalVerified = summary.VerifiedCount,
                totalExpired = summary.FailedOrExpiredCount,
                farmerPending = summary.FarmerCount,
                vendorPending = summary.VendorCount,
                customerPending = summary.CustomerCount,
                data = page
            });
        }

        /// <summary>
        /// Backward-compatible OTP Confirmations Summary endpoint.
        /// </summary>
        [HttpGet("summary")]
        [ApiExplorerSettings(IgnoreApi = true)]
        public async Task<IActionResult> GetSummary()
        {
            var userId = GetUserId();
            if (userId <= 0) return Unauthorized(new { success = false, message = "Invalid or missing middleman authentication claim." });
            var summary = await _confirmationsService.GetSummaryAsync(userId);
            return Ok(new { success = true, data = summary });
        }

        /// <summary>
        /// Backward-compatible single OTP confirmation details by ID.
        /// </summary>
        [HttpGet("{id}")]
        [ApiExplorerSettings(IgnoreApi = true)]
        public async Task<IActionResult> GetConfirmationById(string id)
        {
            var userId = GetUserId();
            if (userId <= 0) return Unauthorized(new { success = false, message = "Invalid or missing middleman authentication claim." });
            var item = await _confirmationsService.GetConfirmationByIdAsync(userId, id);
            if (item == null)
            {
                return NotFound(new { success = false, message = $"OTP confirmation '{id}' not found." });
            }
            return Ok(new { success = true, data = item });
        }

        /// <summary>
        /// Enter &amp; Verify OTP for a transaction (e.g. 488031). Confirms transaction and posts to stock &amp; ledger.
        /// POST /api/v1/middleman/confirmations/{id}/verify
        /// </summary>
        [HttpPost("{id}/verify")]
        [EndpointSummary("Verify OTP for a transaction")]
        public async Task<IActionResult> VerifyOtp(string id, [FromBody] MiddlemanVerifyOtpRequest request)
        {
            var userId = GetUserId();
            if (userId <= 0) return Unauthorized(new { success = false, message = "Invalid or missing middleman authentication claim." });
            var code = request?.EnteredCode ?? request?.Otp ?? string.Empty;
            try
            {
                var verified = await _confirmationsService.VerifyOtpAsync(userId, id, code);
                return Ok(new
                {
                    success = true,
                    message = $"Transaction {verified.TransactionId} authorized! Stock & ledger records updated.",
                    data = verified
                });
            }
            catch (Exception ex)
            {
                return MapConfirmationException(ex);
            }
        }

        /// <summary>
        /// Resend fresh OTP code for a transaction.
        /// POST /api/v1/middleman/confirmations/{id}/resend
        /// </summary>
        [HttpPost("{id}/resend")]
        [EndpointSummary("Resend OTP for a transaction")]
        public async Task<IActionResult> ResendOtp(string id)
        {
            var userId = GetUserId();
            if (userId <= 0) return Unauthorized(new { success = false, message = "Invalid or missing middleman authentication claim." });
            try
            {
                var item = await _confirmationsService.ResendOtpAsync(userId, id);
                return Ok(new
                {
                    success = true,
                    message = $"Fresh OTP dispatched for transaction {item.TransactionId}.",
                    data = item
                });
            }
            catch (Exception ex)
            {
                return MapConfirmationException(ex);
            }
        }

        /// <summary>
        /// Reject OTP verification for a transaction.
        /// POST /api/v1/middleman/confirmations/{id}/reject
        /// </summary>
        [HttpPost("{id}/reject")]
        [EndpointSummary("Reject OTP for a transaction")]
        public async Task<IActionResult> RejectOtp(string id, [FromBody] MiddlemanRejectOtpRequest request)
        {
            var userId = GetUserId();
            if (userId <= 0) return Unauthorized(new { success = false, message = "Invalid or missing middleman authentication claim." });
            try
            {
                var item = await _confirmationsService.RejectOtpAsync(userId, id, request?.Reason ?? "Declined by party");
                return Ok(new
                {
                    success = true,
                    message = $"Transaction {item.TransactionId} verification rejected and archived.",
                    data = item
                });
            }
            catch (Exception ex)
            {
                return MapConfirmationException(ex);
            }
        }
    }
}
