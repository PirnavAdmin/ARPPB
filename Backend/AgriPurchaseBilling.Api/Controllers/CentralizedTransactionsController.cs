using System.Security.Claims;
using System.Threading;
using System.Threading.Tasks;
using AgriPurchaseBilling.Application.DTOs;
using AgriPurchaseBilling.Application.Interfaces;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;

namespace AgriPurchaseBilling.Api.Controllers
{
    [ApiController]
    [Authorize(Roles = "Farmer,Middleman,Vendor,Customer")]
    [Route("api/v1/centralized-transactions")]
    public sealed class CentralizedTransactionsController : ControllerBase
    {
        private readonly ICentralizedTransactionService _service;

        public CentralizedTransactionsController(ICentralizedTransactionService service)
        {
            _service = service;
        }

        private static string NormalizeRole(string? role)
        {
            if (string.IsNullOrWhiteSpace(role)) return string.Empty;
            var r = role.Trim();
            if (r.Equals("Farmer", System.StringComparison.OrdinalIgnoreCase)) return "Farmer";
            if (r.Equals("Middleman", System.StringComparison.OrdinalIgnoreCase)) return "Middleman";
            if (r.Equals("Vendor", System.StringComparison.OrdinalIgnoreCase)) return "Vendor";
            if (r.Equals("Customer", System.StringComparison.OrdinalIgnoreCase)) return "Customer";
            return string.Empty;
        }

        private (string Role, long UserId) GetCaller()
        {
            var rawRole = User.FindFirstValue(ClaimTypes.Role)
                ?? User.FindFirstValue("role");
            var role = NormalizeRole(rawRole);
            var idClaim = User.FindFirstValue(ClaimTypes.NameIdentifier)
                ?? User.FindFirstValue("sub")
                ?? User.FindFirstValue("userId")
                ?? User.FindFirstValue("id");
            long.TryParse(idClaim, out var userId);
            return (role, userId);
        }

        [HttpGet]
        public async Task<IActionResult> GetTransactions(
            [FromQuery] CentralizedTransactionQueryDto query,
            CancellationToken ct)
        {
            var (role, userId) = GetCaller();
            if (userId <= 0 || string.IsNullOrEmpty(role))
            {
                return Unauthorized(new { success = false, message = "Unauthorized portal access." });
            }

            var data = await _service.GetTransactionsAsync(role, userId, query, ct);
            return Ok(new { success = true, data });
        }

        [HttpGet("{transactionId}")]
        public async Task<IActionResult> GetTransactionById(
            string transactionId,
            CancellationToken ct)
        {
            var (role, userId) = GetCaller();
            if (userId <= 0 || string.IsNullOrEmpty(role))
            {
                return Unauthorized(new { success = false, message = "Unauthorized portal access." });
            }

            var data = await _service.GetTransactionByIdAsync(role, userId, transactionId, ct);
            if (data == null)
            {
                return NotFound(new { success = false, message = "Centralized transaction not found." });
            }

            return Ok(new { success = true, data });
        }
    }
}
