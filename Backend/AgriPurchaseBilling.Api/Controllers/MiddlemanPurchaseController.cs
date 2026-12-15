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
    [Route("api/v1/middleman/purchases")]
    [Route("api/v1/middleman/purchase-history")]
    [Route("api/v1/middleman/purchase-from-farmers")]
    [Tags("Middleman - Purchases")]
    [Authorize(Roles = "Middleman,Admin")]
    public class MiddlemanPurchaseController : ControllerBase
    {
        private readonly IMiddlemanPurchaseService _purchaseService;

        public MiddlemanPurchaseController(IMiddlemanPurchaseService purchaseService)
        {
            _purchaseService = purchaseService;
        }

        private long GetUserId()
        {
            var value = User.FindFirstValue(ClaimTypes.NameIdentifier);
            if (long.TryParse(value, out var id)) return id;
            if (Request.Headers.TryGetValue("X-User-Id", out var hVal) && long.TryParse(hVal.FirstOrDefault(), out var hId))
                return hId;
            return 57;
        }

        /// <summary>
        /// Get procurement transactions list with status filtering, search, partyFilter, and pagination.
        /// GET /api/v1/middleman/purchases
        /// GET /api/v1/middleman/purchase-history
        /// GET /api/v1/middleman/purchase-from-farmers
        /// </summary>
        [HttpGet]
        [EndpointSummary("List farmer purchases")]
        public async Task<IActionResult> GetPurchases([FromQuery] MiddlemanPurchaseQueryDto query, [FromQuery] string? partyFilter = null)
        {
            var userId = GetUserId();
            if (string.IsNullOrWhiteSpace(query.Search) && !string.IsNullOrWhiteSpace(partyFilter))
            {
                query.Search = partyFilter;
            }
            var result = await _purchaseService.GetPurchasesAsync(userId, query);
            return Ok(new { success = true, data = result });
        }

        /// <summary>
        /// Get single purchase transaction details by ID or Purchase Code (e.g. PUR-7200).
        /// GET /api/v1/middleman/purchases/{id}
        /// </summary>
        [HttpGet("{id}")]
        [EndpointSummary("Get purchase details by ID")]
        public async Task<IActionResult> GetPurchaseById(string id)
        {
            var userId = GetUserId();
            var purchase = await _purchaseService.GetPurchaseByIdAsync(userId, id);
            if (purchase == null)
            {
                return NotFound(new { success = false, message = $"Purchase transaction '{id}' not found." });
            }
            return Ok(new { success = true, data = purchase });
        }

        /// <summary>
        /// Create a new procurement purchase transaction or save as draft from registered farmers.
        /// POST /api/v1/middleman/purchases
        /// </summary>
        [HttpPost]
        [EndpointSummary("Create a farmer purchase or draft")]
        public async Task<IActionResult> CreatePurchase([FromBody] CreateMiddlemanPurchaseRequest request)
        {
            if (request == null)
            {
                return BadRequest(new { success = false, message = "Invalid purchase creation request." });
            }

            if (!request.IsDraft)
            {
                if (string.IsNullOrWhiteSpace(request.FarmerId))
                {
                    return BadRequest(new { success = false, message = "Registered farmer selection is required." });
                }
                if (string.IsNullOrWhiteSpace(request.CropName))
                {
                    return BadRequest(new { success = false, message = "Crop name is required." });
                }
                if (request.Quantity <= 0)
                {
                    return BadRequest(new { success = false, message = "Purchased quantity must be greater than zero." });
                }
                if (request.PricePerQuintal <= 0)
                {
                    return BadRequest(new { success = false, message = "Price per Quintal must be greater than zero." });
                }
            }

            var userId = GetUserId();
            try
            {
                var purchase = await _purchaseService.CreatePurchaseAsync(userId, request);

                var message = request.IsDraft
                    ? "Purchase draft saved successfully."
                    : "Purchase transaction created successfully. Pending farmer OTP confirmation.";

                return Ok(new { success = true, message, data = purchase });
            }
            catch (InvalidOperationException ex)
            {
                return BadRequest(new { success = false, message = ex.Message });
            }
            catch (ArgumentException ex)
            {
                return BadRequest(new { success = false, message = ex.Message });
            }
        }

        /// <summary>
        /// Update or finalize an existing draft purchase transaction.
        /// PUT /api/v1/middleman/purchases/{id}
        /// </summary>
        [HttpPut("{id}")]
        [EndpointSummary("Update or finalize a farmer purchase draft")]
        public async Task<IActionResult> UpdatePurchase(string id, [FromBody] CreateMiddlemanPurchaseRequest request)
        {
            if (request == null)
            {
                return BadRequest(new { success = false, message = "Invalid purchase update request." });
            }

            if (!request.IsDraft)
            {
                if (string.IsNullOrWhiteSpace(request.FarmerId))
                    return BadRequest(new { success = false, message = "Registered farmer selection is required." });
                if (string.IsNullOrWhiteSpace(request.CropName))
                    return BadRequest(new { success = false, message = "Crop name is required." });
                if (request.Quantity <= 0)
                    return BadRequest(new { success = false, message = "Purchased quantity must be greater than zero." });
                if (request.PricePerQuintal <= 0)
                    return BadRequest(new { success = false, message = "Price per Quintal must be greater than zero." });
            }

            var userId = GetUserId();
            try
            {
                var updated = await _purchaseService.UpdatePurchaseAsync(userId, id, request);
                if (updated == null)
                    return NotFound(new { success = false, message = $"Purchase transaction '{id}' not found." });

                var message = request.IsDraft
                    ? "Purchase draft updated successfully."
                    : "Purchase draft finalized. Pending farmer OTP confirmation.";
                return Ok(new { success = true, message, data = updated });
            }
            catch (AgriPurchaseBilling.Application.Interfaces.VendorPortal.VendorPortalException ex)
            {
                return StatusCode(ex.StatusCode, new { success = false, message = ex.Message });
            }
            catch (InvalidOperationException ex)
            {
                return BadRequest(new { success = false, message = ex.Message });
            }
            catch (ArgumentException ex)
            {
                return BadRequest(new { success = false, message = ex.Message });
            }
        }

        /// <summary>
        /// Delete a draft purchase transaction.
        /// DELETE /api/v1/middleman/purchases/{id}
        /// </summary>
        [HttpDelete("{id}")]
        [EndpointSummary("Delete a draft purchase")]
        public async Task<IActionResult> DeletePurchase(string id)
        {
            var userId = GetUserId();
            try
            {
                await _purchaseService.DeletePurchaseAsync(userId, id);
                return Ok(new { success = true, message = "Purchase draft deleted successfully." });
            }
            catch (AgriPurchaseBilling.Application.Interfaces.VendorPortal.VendorPortalException ex)
            {
                return StatusCode(ex.StatusCode, new { success = false, message = ex.Message });
            }
        }
    }
}
