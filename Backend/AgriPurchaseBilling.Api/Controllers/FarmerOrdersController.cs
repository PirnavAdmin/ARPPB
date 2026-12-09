using System.Threading;
using System.Threading.Tasks;
using AgriPurchaseBilling.Api.Controllers;
using AgriPurchaseBilling.Application.DTOs;
using AgriPurchaseBilling.Application.Interfaces;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Http;
using Microsoft.AspNetCore.Mvc;

namespace Backend.AgriPurchaseBilling.Api.Controllers
{
    [ApiController]
    [Authorize(Roles = "Farmer")]
    [Route("api/v1/farmer/orders")]
    [Produces("application/json")]
    public class FarmerOrdersController : FarmerApiControllerBase
    {
        private readonly IFarmerOrderService _orderService;

        public FarmerOrdersController(IFarmerOrderService orderService)
        {
            _orderService = orderService;
        }

        [HttpGet("summary")]
        [ProducesResponseType(typeof(ApiResponse<FarmerOrderSummaryDto>), StatusCodes.Status200OK)]
        public async Task<IActionResult> GetSummary([FromQuery] string? orderType = "All", CancellationToken ct = default)
        {
            long userId = ResolveUserId(null);
            if (userId <= 0) return Unauthorized(ApiResponse<FarmerOrderSummaryDto>.Fail("Unable to determine authenticated farmer."));
            var res = await _orderService.GetSummaryAsync(userId, orderType, ct);
            return res.Success ? Ok(res) : BadRequest(res);
        }

        [HttpGet("filters")]
        [ProducesResponseType(typeof(ApiResponse<FarmerOrderFiltersDto>), StatusCodes.Status200OK)]
        public async Task<IActionResult> GetFilters(CancellationToken ct = default)
        {
            long userId = ResolveUserId(null);
            if (userId <= 0) return Unauthorized(ApiResponse<FarmerOrderFiltersDto>.Fail("Unable to determine authenticated farmer."));
            var res = await _orderService.GetFiltersAsync(userId, ct);
            return res.Success ? Ok(res) : BadRequest(res);
        }

        [HttpGet]
        [ProducesResponseType(typeof(ApiResponse<FarmerOrderPagedResultDto>), StatusCodes.Status200OK)]
        public async Task<IActionResult> GetOrders([FromQuery] FarmerOrderQueryDto query, CancellationToken ct = default)
        {
            long userId = ResolveUserId(null);
            if (userId <= 0) return Unauthorized(ApiResponse<FarmerOrderPagedResultDto>.Fail("Unable to determine authenticated farmer."));
            var res = await _orderService.GetOrdersAsync(userId, query, ct);
            return res.Success ? Ok(res) : BadRequest(res);
        }

        [HttpGet("vendors")]
        [ProducesResponseType(typeof(ApiResponse<FarmerOrderPagedResultDto>), StatusCodes.Status200OK)]
        public Task<IActionResult> GetVendorOrders([FromQuery] FarmerOrderQueryDto query, CancellationToken ct = default)
        {
            query.OrderType = "Vendor";
            return GetOrders(query, ct);
        }

        [HttpGet("middlemen")]
        [ProducesResponseType(typeof(ApiResponse<FarmerOrderPagedResultDto>), StatusCodes.Status200OK)]
        public Task<IActionResult> GetMiddlemanOrders([FromQuery] FarmerOrderQueryDto query, CancellationToken ct = default)
        {
            query.OrderType = "Middleman";
            return GetOrders(query, ct);
        }

        [HttpGet("customers")]
        [ProducesResponseType(typeof(ApiResponse<FarmerOrderPagedResultDto>), StatusCodes.Status200OK)]
        public Task<IActionResult> GetCustomerOrders([FromQuery] FarmerOrderQueryDto query, CancellationToken ct = default)
        {
            query.OrderType = "Customer";
            return GetOrders(query, ct);
        }

        [HttpGet("export")]
        public async Task<IActionResult> Export([FromQuery] FarmerOrderQueryDto query, CancellationToken ct = default)
        {
            long userId = ResolveUserId(null);
            if (userId <= 0) return Unauthorized(ApiResponse<string>.Fail("Unable to determine authenticated farmer."));
            var csv = await _orderService.ExportOrdersCsvAsync(userId, query, ct);
            return File(csv, "text/csv; charset=utf-8", "Farmer_Orders.csv");
        }

        [HttpGet("print")]
        [ProducesResponseType(typeof(ApiResponse<FarmerOrderPrintDto>), StatusCodes.Status200OK)]
        public async Task<IActionResult> Print([FromQuery] FarmerOrderQueryDto query, CancellationToken ct = default)
        {
            long userId = ResolveUserId(null);
            if (userId <= 0) return Unauthorized(ApiResponse<FarmerOrderPrintDto>.Fail("Unable to determine authenticated farmer."));
            var res = await _orderService.GetPrintDataAsync(userId, query, ct);
            return res.Success ? Ok(res) : BadRequest(res);
        }

        [HttpGet("{id}")]
        [ProducesResponseType(typeof(ApiResponse<FarmerOrderDto>), StatusCodes.Status200OK)]
        [ProducesResponseType(typeof(ApiResponse<FarmerOrderDto>), StatusCodes.Status404NotFound)]
        public async Task<IActionResult> GetOrder([FromRoute] string id, CancellationToken ct = default)
        {
            long userId = ResolveUserId(null);
            if (userId <= 0) return Unauthorized(ApiResponse<FarmerOrderDto>.Fail("Unable to determine authenticated farmer."));
            var res = await _orderService.GetOrderByIdAsync(userId, id, ct);
            return res.Success ? Ok(res) : NotFound(res);
        }

        [HttpPut("{id}/status")]
        [ProducesResponseType(typeof(ApiResponse<FarmerOrderDto>), StatusCodes.Status200OK)]
        public async Task<IActionResult> UpdateStatus([FromRoute] string id, [FromBody] UpdateFarmerOrderStatusRequestDto request, CancellationToken ct = default)
        {
            long userId = ResolveUserId(null);
            if (userId <= 0) return Unauthorized(ApiResponse<FarmerOrderDto>.Fail("Unable to determine authenticated farmer."));
            var res = await _orderService.UpdateOrderStatusAsync(userId, id, request.Status, ct);
            return res.Success ? Ok(res) : BadRequest(res);
        }

        [HttpPut("{id}/accept")]
        [ProducesResponseType(typeof(ApiResponse<FarmerOrderDto>), StatusCodes.Status200OK)]
        public async Task<IActionResult> Accept([FromRoute] string id, CancellationToken ct = default)
        {
            long userId = ResolveUserId(null);
            if (userId <= 0) return Unauthorized(ApiResponse<FarmerOrderDto>.Fail("Unable to determine authenticated farmer."));
            var res = await _orderService.AcceptOrderAsync(userId, id, ct);
            return res.Success ? Ok(res) : BadRequest(res);
        }

        [HttpPut("{id}/reject")]
        [ProducesResponseType(typeof(ApiResponse<FarmerOrderDto>), StatusCodes.Status200OK)]
        public async Task<IActionResult> Reject([FromRoute] string id, [FromBody] FarmerOrderReasonRequestDto request, CancellationToken ct = default)
        {
            long userId = ResolveUserId(null);
            if (userId <= 0) return Unauthorized(ApiResponse<FarmerOrderDto>.Fail("Unable to determine authenticated farmer."));
            var res = await _orderService.RejectOrderAsync(userId, id, request.Reason, ct);
            return res.Success ? Ok(res) : BadRequest(res);
        }

        [HttpPost("{id}/cancel")]
        [ProducesResponseType(typeof(ApiResponse<FarmerOrderDto>), StatusCodes.Status200OK)]
        public async Task<IActionResult> Cancel([FromRoute] string id, [FromBody] FarmerOrderReasonRequestDto request, CancellationToken ct = default)
        {
            long userId = ResolveUserId(null);
            if (userId <= 0) return Unauthorized(ApiResponse<FarmerOrderDto>.Fail("Unable to determine authenticated farmer."));
            var res = await _orderService.CancelOrderAsync(userId, id, request.Reason, ct);
            return res.Success ? Ok(res) : BadRequest(res);
        }
    }
}
