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
    [ApiController]
    [Authorize(Roles = "Customer")]
    [Route("api/v1/customer/farmer-cart")]
    [Produces("application/json")]
    public sealed class CustomerFarmerCartController : ControllerBase
    {
        private readonly ICustomerFarmerCartService _farmerCartService;

        public CustomerFarmerCartController(ICustomerFarmerCartService farmerCartService)
        {
            _farmerCartService = farmerCartService;
        }

        [HttpGet]
        [ProducesResponseType(typeof(ApiResponse<CommonCustomerCartResponseDto>), StatusCodes.Status200OK)]
        public async Task<IActionResult> GetFarmerCart(CancellationToken cancellationToken)
        {
            if (!TryGetAuthenticatedCustomerUserId(out long customerUserId))
            {
                return Unauthorized(ApiResponse<CommonCustomerCartResponseDto>.Fail("Invalid or missing customer authentication claim."));
            }

            var result = await _farmerCartService.GetFarmerCartAsync(customerUserId, cancellationToken);
            return result.Success ? Ok(result) : BadRequest(result);
        }

        [HttpPost("items")]
        [ProducesResponseType(typeof(ApiResponse<CommonCustomerCartResponseDto>), StatusCodes.Status200OK)]
        public async Task<IActionResult> AddFarmerCartItem([FromBody] AddFarmerCartItemRequestDto request, CancellationToken cancellationToken)
        {
            if (!TryGetAuthenticatedCustomerUserId(out long customerUserId))
            {
                return Unauthorized(ApiResponse<CommonCustomerCartResponseDto>.Fail("Invalid or missing customer authentication claim."));
            }

            var result = await _farmerCartService.AddFarmerCartItemAsync(customerUserId, request, cancellationToken);
            return result.Success ? Ok(result) : BadRequest(result);
        }

        [HttpPut("items/{farmerCropId:long}")]
        [ProducesResponseType(typeof(ApiResponse<CommonCustomerCartResponseDto>), StatusCodes.Status200OK)]
        public async Task<IActionResult> UpdateFarmerCartQuantity(long farmerCropId, [FromBody] UpdateFarmerCartQuantityRequestDto request, CancellationToken cancellationToken)
        {
            if (!TryGetAuthenticatedCustomerUserId(out long customerUserId))
            {
                return Unauthorized(ApiResponse<CommonCustomerCartResponseDto>.Fail("Invalid or missing customer authentication claim."));
            }

            var result = await _farmerCartService.UpdateFarmerCartQuantityAsync(customerUserId, farmerCropId, request, cancellationToken);
            return result.Success ? Ok(result) : BadRequest(result);
        }

        [HttpDelete("items/{farmerCropId:long}")]
        [ProducesResponseType(typeof(ApiResponse<CommonCustomerCartResponseDto>), StatusCodes.Status200OK)]
        public async Task<IActionResult> RemoveFarmerCartItem(long farmerCropId, CancellationToken cancellationToken)
        {
            if (!TryGetAuthenticatedCustomerUserId(out long customerUserId))
            {
                return Unauthorized(ApiResponse<CommonCustomerCartResponseDto>.Fail("Invalid or missing customer authentication claim."));
            }

            var result = await _farmerCartService.RemoveFarmerCartItemAsync(customerUserId, farmerCropId, cancellationToken);
            return result.Success ? Ok(result) : BadRequest(result);
        }

        [HttpDelete]
        [ProducesResponseType(typeof(ApiResponse<CommonCustomerCartResponseDto>), StatusCodes.Status200OK)]
        public async Task<IActionResult> ClearFarmerCart(CancellationToken cancellationToken)
        {
            if (!TryGetAuthenticatedCustomerUserId(out long customerUserId))
            {
                return Unauthorized(ApiResponse<CommonCustomerCartResponseDto>.Fail("Invalid or missing customer authentication claim."));
            }

            var result = await _farmerCartService.ClearFarmerCartAsync(customerUserId, cancellationToken);
            return result.Success ? Ok(result) : BadRequest(result);
        }

        [HttpPost("checkout")]
        [ProducesResponseType(typeof(ApiResponse<object>), StatusCodes.Status200OK)]
        [ProducesResponseType(typeof(ApiResponse<object>), StatusCodes.Status400BadRequest)]
        public async Task<IActionResult> CheckoutFarmerCart([FromBody] CustomerCheckoutRequestDto? request, CancellationToken cancellationToken)
        {
            if (!TryGetAuthenticatedCustomerUserId(out long customerUserId))
            {
                return Unauthorized(ApiResponse<object>.Fail("Invalid or missing customer authentication claim."));
            }

            var result = await _farmerCartService.CheckoutFarmerCartAsync(customerUserId, request, cancellationToken);
            return result.Success ? Ok(result) : BadRequest(result);
        }

        private bool TryGetAuthenticatedCustomerUserId(out long userId)
        {
            userId = 0;
            var claim = User.FindFirstValue(ClaimTypes.NameIdentifier) ?? User.FindFirstValue("sub");
            return long.TryParse(claim, out userId) && userId > 0;
        }
    }
}

