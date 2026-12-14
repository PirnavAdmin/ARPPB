using System;
using System.Security.Claims;
using System.Threading;
using System.Threading.Tasks;
using AgriPurchaseBilling.Application.DTOs;
using AgriPurchaseBilling.Application.Interfaces;
using AgriPurchaseBilling.Domain.Enums;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Http;
using Microsoft.AspNetCore.Mvc;

namespace AgriPurchaseBilling.Api.Controllers
{
    /// <summary>
    /// Unified incoming Vendor-originated and Customer-originated order endpoints integrated into
    /// Middleman Portal Sales History (Sales to Vendors &amp; Sales to Customers).
    /// Source isolation is strictly enforced via the validated {source} parameter ('vendor' or 'customer')
    /// and authenticated Middleman JWT identity.
    /// </summary>
    [ApiController]
    [Authorize(Roles = "Middleman")]
    [Route("api/v1/middleman/transaction-history/incoming")]
    [Route("api/v1/middleman/sales-history/incoming")]
    [Tags("Middleman - Sales History Incoming Orders")]
    [Produces("application/json")]
    public sealed class MiddlemanIncomingOrdersController : ControllerBase
    {
        private readonly IMiddlemanIncomingOrderService _service;

        public MiddlemanIncomingOrdersController(IMiddlemanIncomingOrderService service)
        {
            _service = service;
        }

        /// <summary>
        /// Retrieves paginated incoming orders (and status counts) for the given source ('vendor' or 'customer').
        /// Supports status (Pending, Accepted, Rejected, History, All), startDate, endDate, search, page, and pageSize.
        /// Use status=History to fetch Accepted and Rejected decision history.
        /// </summary>
        [HttpGet("{source}")]
        [EndpointSummary("List incoming orders or decision history by source (vendor | customer)")]
        [ProducesResponseType(typeof(ApiResponse<object>), StatusCodes.Status200OK)]
        [ProducesResponseType(typeof(ApiResponse<object>), StatusCodes.Status400BadRequest)]
        [ProducesResponseType(StatusCodes.Status401Unauthorized)]
        [ProducesResponseType(StatusCodes.Status403Forbidden)]
        public async Task<IActionResult> GetIncomingOrders(
            [FromRoute] string source,
            [FromQuery] MiddlemanIncomingOrderQueryDto query,
            CancellationToken cancellationToken)
        {
            if (!TryGetAuthenticatedMiddlemanUserId(out long middlemanUserId))
            {
                return Unauthorized(ApiResponse<object>.Fail("Invalid or missing middleman authentication claim."));
            }

            if (!TryParseSource(source, out var parsedSource))
            {
                return BadRequest(ApiResponse<object>.Fail("Invalid order source. Allowed values are: vendor, customer."));
            }

            if (parsedSource == IncomingOrderSource.Vendor)
            {
                var result = await _service.GetVendorOrdersAsync(middlemanUserId, query, historyOnly: false, cancellationToken);
                return ToActionResult(result);
            }
            else
            {
                var result = await _service.GetCustomerOrdersAsync(middlemanUserId, query, historyOnly: false, cancellationToken);
                return ToActionResult(result);
            }
        }

        /// <summary>
        /// Retrieves complete authorized details for a single incoming order by source ('vendor' or 'customer')
        /// and order identifier (numeric ID or order code).
        /// </summary>
        [HttpGet("{source}/{orderId}")]
        [EndpointSummary("Get incoming order details by source and order ID")]
        [ProducesResponseType(typeof(ApiResponse<object>), StatusCodes.Status200OK)]
        [ProducesResponseType(typeof(ApiResponse<object>), StatusCodes.Status400BadRequest)]
        [ProducesResponseType(typeof(ApiResponse<object>), StatusCodes.Status404NotFound)]
        [ProducesResponseType(StatusCodes.Status401Unauthorized)]
        [ProducesResponseType(StatusCodes.Status403Forbidden)]
        public async Task<IActionResult> GetIncomingOrderById(
            [FromRoute] string source,
            [FromRoute] string orderId,
            CancellationToken cancellationToken)
        {
            if (!TryGetAuthenticatedMiddlemanUserId(out long middlemanUserId))
            {
                return Unauthorized(ApiResponse<object>.Fail("Invalid or missing middleman authentication claim."));
            }

            if (!TryParseSource(source, out var parsedSource))
            {
                return BadRequest(ApiResponse<object>.Fail("Invalid order source. Allowed values are: vendor, customer."));
            }

            if (parsedSource == IncomingOrderSource.Vendor)
            {
                var result = await _service.GetVendorOrderByIdAsync(middlemanUserId, orderId, cancellationToken);
                return ToActionResult(result);
            }
            else
            {
                var result = await _service.GetCustomerOrderByIdAsync(middlemanUserId, orderId, cancellationToken);
                return ToActionResult(result);
            }
        }

        /// <summary>
        /// Atomically accepts a Pending incoming order belonging to the authenticated Middleman for the given source.
        /// </summary>
        [HttpPost("{source}/{orderId}/accept")]
        [EndpointSummary("Accept a Pending incoming order (vendor | customer)")]
        [ProducesResponseType(typeof(ApiResponse<object>), StatusCodes.Status200OK)]
        [ProducesResponseType(typeof(ApiResponse<object>), StatusCodes.Status400BadRequest)]
        [ProducesResponseType(typeof(ApiResponse<object>), StatusCodes.Status404NotFound)]
        [ProducesResponseType(typeof(ApiResponse<object>), StatusCodes.Status409Conflict)]
        [ProducesResponseType(StatusCodes.Status401Unauthorized)]
        [ProducesResponseType(StatusCodes.Status403Forbidden)]
        public async Task<IActionResult> AcceptIncomingOrder(
            [FromRoute] string source,
            [FromRoute] string orderId,
            CancellationToken cancellationToken)
        {
            if (!TryGetAuthenticatedMiddlemanUserId(out long middlemanUserId))
            {
                return Unauthorized(ApiResponse<object>.Fail("Invalid or missing middleman authentication claim."));
            }

            if (!TryParseSource(source, out var parsedSource))
            {
                return BadRequest(ApiResponse<object>.Fail("Invalid order source. Allowed values are: vendor, customer."));
            }

            if (parsedSource == IncomingOrderSource.Vendor)
            {
                var result = await _service.AcceptVendorOrderAsync(middlemanUserId, orderId, cancellationToken);
                return ToActionResult(result);
            }
            else
            {
                var result = await _service.AcceptCustomerOrderAsync(middlemanUserId, orderId, cancellationToken);
                if (result.StatusCode >= 200 && result.StatusCode < 300)
                {
                    await TryNotifyCustomerMiddlemanOrderAsync(orderId, "Confirmed", cancellationToken);
                }
                return ToActionResult(result);
            }
        }

        /// <summary>
        /// Atomically rejects a Pending incoming order belonging to the authenticated Middleman with a mandatory rejection reason.
        /// </summary>
        [HttpPost("{source}/{orderId}/reject")]
        [EndpointSummary("Reject a Pending incoming order with reason (vendor | customer)")]
        [ProducesResponseType(typeof(ApiResponse<object>), StatusCodes.Status200OK)]
        [ProducesResponseType(typeof(ApiResponse<object>), StatusCodes.Status400BadRequest)]
        [ProducesResponseType(typeof(ApiResponse<object>), StatusCodes.Status404NotFound)]
        [ProducesResponseType(typeof(ApiResponse<object>), StatusCodes.Status409Conflict)]
        [ProducesResponseType(StatusCodes.Status401Unauthorized)]
        [ProducesResponseType(StatusCodes.Status403Forbidden)]
        public async Task<IActionResult> RejectIncomingOrder(
            [FromRoute] string source,
            [FromRoute] string orderId,
            [FromBody] RejectIncomingOrderRequestDto? request,
            CancellationToken cancellationToken)
        {
            if (!TryGetAuthenticatedMiddlemanUserId(out long middlemanUserId))
            {
                return Unauthorized(ApiResponse<object>.Fail("Invalid or missing middleman authentication claim."));
            }

            if (!TryParseSource(source, out var parsedSource))
            {
                return BadRequest(ApiResponse<object>.Fail("Invalid order source. Allowed values are: vendor, customer."));
            }

            if (parsedSource == IncomingOrderSource.Vendor)
            {
                var result = await _service.RejectVendorOrderAsync(middlemanUserId, orderId, request, cancellationToken);
                return ToActionResult(result);
            }
            else
            {
                var result = await _service.RejectCustomerOrderAsync(middlemanUserId, orderId, request, cancellationToken);
                if (result.StatusCode >= 200 && result.StatusCode < 300)
                {
                    await TryNotifyCustomerMiddlemanOrderAsync(orderId, "Rejected", cancellationToken);
                }
                return ToActionResult(result);
            }
        }

        private static bool TryParseSource(string? source, out IncomingOrderSource parsedSource)
        {
            parsedSource = default;
            if (string.IsNullOrWhiteSpace(source)) return false;

            var trimmed = source.Trim();
            if (string.Equals(trimmed, "vendor", StringComparison.OrdinalIgnoreCase))
            {
                parsedSource = IncomingOrderSource.Vendor;
                return true;
            }
            if (string.Equals(trimmed, "customer", StringComparison.OrdinalIgnoreCase))
            {
                parsedSource = IncomingOrderSource.Customer;
                return true;
            }
            return false;
        }

        private bool TryGetAuthenticatedMiddlemanUserId(out long middlemanUserId)
        {
            string? claimValue = User.FindFirstValue(ClaimTypes.NameIdentifier);
            return long.TryParse(claimValue, out middlemanUserId) && middlemanUserId > 0;
        }

        private IActionResult ToActionResult<T>(IncomingOrderOperationResult<T> result) =>
            StatusCode(result.StatusCode, result.Response);
        private async Task TryNotifyCustomerMiddlemanOrderAsync(string orderId, string status, CancellationToken ct)
        {
            if (string.IsNullOrWhiteSpace(orderId)) return;
            try
            {
                var db = HttpContext.RequestServices.GetService<AgriPurchaseBilling.Infrastructure.Data.AppDbContext>();
                var notifRepo = HttpContext.RequestServices.GetService<AgriPurchaseBilling.Application.Interfaces.ICustomerNotificationRepository>();
                if (db == null || notifRepo == null) return;

                var sale = await Microsoft.EntityFrameworkCore.EntityFrameworkQueryableExtensions.FirstOrDefaultAsync(
                    Microsoft.EntityFrameworkCore.EntityFrameworkQueryableExtensions.AsNoTracking(db.MiddlemanSales),
                    s => s.SaleCode == orderId || s.Id.ToString() == orderId,
                    ct);
                if (sale == null ||
                    !string.Equals(sale.BuyerType, "Customer", StringComparison.OrdinalIgnoreCase) ||
                    !long.TryParse(sale.BuyerId, out long customerUserId) ||
                    customerUserId <= 0)
                {
                    return;
                }

                await notifRepo.AddAsync(new AgriPurchaseBilling.Domain.Entities.CustomerNotification
                {
                    CustomerUserId = customerUserId,
                    Title = $"Order {sale.SaleCode} {status}",
                    Message = $"Your order {sale.SaleCode} status has been updated to {status}.",
                    Type = "Order Status",
                    Priority = "Medium",
                    OrderCode = sale.SaleCode,
                    TransactionCode = sale.SaleCode,
                    IsRead = false,
                    CreatedAt = DateTime.UtcNow
                }, ct);
            }
            catch
            {
                // Non-blocking notification
            }
        }
    }
}
