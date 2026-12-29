using System;
using System.Collections.Generic;
using System.Linq;
using System.Security.Claims;
using System.Threading;
using System.Threading.Tasks;
using AgriPurchaseBilling.Application.DTOs;
using AgriPurchaseBilling.Application.Interfaces;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Http;
using Microsoft.AspNetCore.Mvc;
using Microsoft.Extensions.Configuration;
using Microsoft.Extensions.DependencyInjection;

namespace AgriPurchaseBilling.Api.Controllers
{
    [ApiController]
    [Route("api/v1/middleman/purchases")]
    [Tags("Middleman - Purchases")]
    [Authorize(Roles = "Middleman,Admin")]
    public class MiddlemanPurchaseController : MiddlemanApiControllerBase
    {
        private readonly IMiddlemanPurchaseService _purchaseService;

        public MiddlemanPurchaseController(IMiddlemanPurchaseService purchaseService)
        {
            _purchaseService = purchaseService;
        }

        private long GetUserId() => ResolveMiddlemanUserId();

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

            if (request.TransportationCharges < 0 || request.LoadingCharges < 0 || request.OtherCharges < 0)
            {
                return BadRequest(new { success = false, message = "Logistics charges cannot be negative." });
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
                if (request.LogisticsAllocations != null && request.LogisticsAllocations.Any(a =>
                    a.Amount > 0 &&
                    (string.Equals(a.PaymentStatus, "Paid", StringComparison.OrdinalIgnoreCase) ||
                     string.Equals(a.PaymentStatus, "Partially Paid", StringComparison.OrdinalIgnoreCase)) &&
                    string.IsNullOrWhiteSpace(a.RecipientName)))
                {
                    return BadRequest(new { success = false, message = "Transporter / Service Provider Name is required before marking a logistics expense as paid." });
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

            if (request.TransportationCharges < 0 || request.LoadingCharges < 0 || request.OtherCharges < 0)
            {
                return BadRequest(new { success = false, message = "Logistics charges cannot be negative." });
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
                if (request.LogisticsAllocations != null && request.LogisticsAllocations.Any(a =>
                    a.Amount > 0 &&
                    (string.Equals(a.PaymentStatus, "Paid", StringComparison.OrdinalIgnoreCase) ||
                     string.Equals(a.PaymentStatus, "Partially Paid", StringComparison.OrdinalIgnoreCase)) &&
                    string.IsNullOrWhiteSpace(a.RecipientName)))
                {
                    return BadRequest(new { success = false, message = "Transporter / Service Provider Name is required before marking a logistics expense as paid." });
                }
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

        /// <summary>
        /// Retrieve Farmer dispatch & live vehicle GPS tracking details for a Middleman farmer purchase.
        /// GET /api/v1/middleman/purchases/{id}/transport-tracking
        /// </summary>
        [HttpGet("{id}/transport-tracking")]
        [EndpointSummary("Get farmer transport and live vehicle tracking details for a purchase")]
        public async Task<IActionResult> GetFarmerPurchaseTransportTracking(string id, CancellationToken ct)
        {
            var userId = GetUserId();
            var purchase = await _purchaseService.GetPurchaseByIdAsync(userId, id);
            if (purchase == null)
            {
                return NotFound(new { success = false, message = $"Purchase transaction '{id}' not found." });
            }

            var connStr = HttpContext.RequestServices.GetService<IConfiguration>()?.GetSection("ConnectionStrings")["DefaultConnection"];
            if (string.IsNullOrWhiteSpace(connStr))
            {
                return StatusCode(500, new { success = false, message = "Database connection string is not configured." });
            }

            await using var conn = new MySqlConnector.MySqlConnection(connStr);
            await conn.OpenAsync(ct);

            await using var cmd = new MySqlConnector.MySqlCommand(
                "CALL sp_mm_farmer_purchase_tracking_get(@p_mid, @p_pid, @p_code);", conn);
            cmd.Parameters.AddWithValue("@p_mid", userId);
            cmd.Parameters.AddWithValue("@p_pid", purchase.Id);
            cmd.Parameters.AddWithValue("@p_code", purchase.PurchaseId ?? string.Empty);

            await using var reader = await cmd.ExecuteReaderAsync(ct);
            if (!await reader.ReadAsync(ct))
            {
                return Ok(new { success = true, message = "No transport details available yet.", data = (object?)null });
            }

            var sessionId = reader.IsDBNull(reader.GetOrdinal("tracking_session_id"))
                ? null
                : reader.GetString("tracking_session_id");

            var transport = new
            {
                id = reader.GetInt64("id"),
                orderId = reader.GetInt64("order_id"),
                purchaseId = purchase.Id,
                purchaseCode = reader.IsDBNull(reader.GetOrdinal("order_code")) ? purchase.PurchaseId : reader.GetString("order_code"),
                transporterName = reader.GetString("transporter_name"),
                vehicleNumber = reader.GetString("vehicle_number"),
                driverName = reader.GetString("driver_name"),
                driverContact = reader.GetString("driver_contact"),
                lrNumber = reader.GetString("lr_number"),
                dispatchDate = reader.GetDateTime("dispatch_date").ToString("yyyy-MM-dd"),
                expectedDeliveryDate = reader.GetDateTime("expected_delivery_date").ToString("yyyy-MM-dd"),
                transportCharges = reader.GetDecimal("transport_charges"),
                notes = reader.IsDBNull(reader.GetOrdinal("notes")) ? null : reader.GetString("notes"),
                shipmentStatus = reader.GetString("shipment_status"),
                dispatchedAt = reader.IsDBNull(reader.GetOrdinal("dispatched_at")) ? (DateTime?)null : reader.GetDateTime("dispatched_at"),
                deliveredAt = reader.IsDBNull(reader.GetOrdinal("delivered_at")) ? (DateTime?)null : reader.GetDateTime("delivered_at"),
                trackingStatus = reader.GetString("tracking_status"),
                trackingSessionId = sessionId,
                trackingStartedAt = reader.IsDBNull(reader.GetOrdinal("tracking_started_at")) ? (DateTime?)null : reader.GetDateTime("tracking_started_at"),
                trackingPausedAt = reader.IsDBNull(reader.GetOrdinal("tracking_paused_at")) ? (DateTime?)null : reader.GetDateTime("tracking_paused_at"),
                trackingStoppedAt = reader.IsDBNull(reader.GetOrdinal("tracking_stopped_at")) ? (DateTime?)null : reader.GetDateTime("tracking_stopped_at"),
                lastLatitude = reader.IsDBNull(reader.GetOrdinal("last_latitude")) ? (decimal?)null : reader.GetDecimal("last_latitude"),
                lastLongitude = reader.IsDBNull(reader.GetOrdinal("last_longitude")) ? (decimal?)null : reader.GetDecimal("last_longitude"),
                lastLocationAt = reader.IsDBNull(reader.GetOrdinal("last_location_at")) ? (DateTime?)null : reader.GetDateTime("last_location_at"),
                receivingRemarks = reader.IsDBNull(reader.GetOrdinal("receiving_remarks")) ? null : reader.GetString("receiving_remarks"),
            };

            var points = new List<object>();
            if (await reader.NextResultAsync(ct))
            {
                while (await reader.ReadAsync(ct))
                {
                    points.Add(new
                    {
                        latitude = reader.GetDecimal("latitude"),
                        longitude = reader.GetDecimal("longitude"),
                        recordedAt = reader.GetDateTime("recorded_at"),
                    });
                }
            }

            return Ok(new { success = true, message = "Transport and tracking details retrieved.", data = new { transport, points } });
        }

        /// <summary>
        /// Confirm goods receipt by Middleman for a dispatched Farmer purchase.
        /// POST /api/v1/middleman/purchases/{id}/confirm-receipt
        /// </summary>
        [HttpPost("{id}/confirm-receipt")]
        [EndpointSummary("Confirm goods receipt for a dispatched farmer purchase")]
        public async Task<IActionResult> ConfirmFarmerPurchaseReceipt(
            string id,
            [FromBody] ConfirmFarmerPurchaseReceiptRequest? request,
            CancellationToken ct)
        {
            var userId = GetUserId();
            var purchase = await _purchaseService.GetPurchaseByIdAsync(userId, id);
            if (purchase == null)
            {
                return NotFound(new { success = false, message = $"Purchase transaction '{id}' not found." });
            }

            var connStr = HttpContext.RequestServices.GetService<IConfiguration>()?.GetSection("ConnectionStrings")["DefaultConnection"];
            if (string.IsNullOrWhiteSpace(connStr))
            {
                return StatusCode(500, new { success = false, message = "Database connection string is not configured." });
            }

            await using var conn = new MySqlConnector.MySqlConnection(connStr);
            await conn.OpenAsync(ct);

            try
            {
                await using var cmd = new MySqlConnector.MySqlCommand(
                    "CALL sp_mm_farmer_purchase_confirm_receipt(@p_mid, @p_pid, @p_code, @p_remarks);", conn);
                cmd.Parameters.AddWithValue("@p_mid", userId);
                cmd.Parameters.AddWithValue("@p_pid", purchase.Id);
                cmd.Parameters.AddWithValue("@p_code", purchase.PurchaseId ?? string.Empty);
                cmd.Parameters.AddWithValue("@p_remarks", (object?)request?.Remarks ?? DBNull.Value);

                await using var r = await cmd.ExecuteReaderAsync(ct);
                if (!await r.ReadAsync(ct))
                {
                    return BadRequest(new { success = false, message = "Goods can only be confirmed after dispatch." });
                }

                return Ok(new
                {
                    success = true,
                    message = "Goods receipt confirmed successfully.",
                    data = new
                    {
                        purchaseId = purchase.Id,
                        purchaseCode = r.IsDBNull(r.GetOrdinal("order_code")) ? purchase.PurchaseId : r.GetString("order_code"),
                        shipmentStatus = r.GetString("shipment_status"),
                        trackingStatus = r.GetString("tracking_status"),
                        deliveredAt = r.IsDBNull(r.GetOrdinal("delivered_at")) ? (DateTime?)null : r.GetDateTime("delivered_at"),
                        receivingRemarks = r.IsDBNull(r.GetOrdinal("receiving_remarks")) ? null : r.GetString("receiving_remarks"),
                    }
                });
            }
            catch (MySqlConnector.MySqlException ex) when (ex.Number == 1644)
            {
                var raw = ex.Message ?? "Unable to confirm goods receipt.";
                if (raw.StartsWith("404|", StringComparison.Ordinal))
                    return NotFound(new { success = false, message = raw.Substring(4) });
                if (raw.StartsWith("400|", StringComparison.Ordinal))
                    return BadRequest(new { success = false, message = raw.Substring(4) });
                return BadRequest(new { success = false, message = raw });
            }
        }

        public sealed class ConfirmFarmerPurchaseReceiptRequest
        {
            public string? Remarks { get; set; }
        }
    }
}
