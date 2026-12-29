using System.Security.Claims;
using AgriPurchaseBilling.Application.DTOs;
using AgriPurchaseBilling.Application.Interfaces;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;

namespace AgriPurchaseBilling.Api.Controllers
{
    /// <summary>
    /// Read-only Customer Marketplace APIs exposing eligible Farmer, Vendor, and Middleman
    /// products located within the configured radius (default: 25 KM) of the authenticated
    /// customer's selected or default delivery address.
    /// </summary>
    [ApiController]
    [Authorize(Roles = "Customer")]
    [Route("api/v1/customer/marketplace")]
    [Produces("application/json")]
    public sealed class CustomerMarketplaceController : ControllerBase
    {
        private readonly ICustomerMarketplaceService _marketplaceService;

        public CustomerMarketplaceController(ICustomerMarketplaceService marketplaceService)
        {
            _marketplaceService = marketplaceService;
        }

        /// <summary>
        /// Returns distinct product categories derived from eligible, active, in-stock products
        /// within the configured delivery radius of the customer's selected or default address.
        /// </summary>
        [HttpGet("categories")]
        [ProducesResponseType(typeof(ApiResponse<List<CustomerMarketplaceCategoryDto>>), StatusCodes.Status200OK)]
        [ProducesResponseType(typeof(ApiResponse<List<CustomerMarketplaceCategoryDto>>), StatusCodes.Status400BadRequest)]
        [ProducesResponseType(StatusCodes.Status401Unauthorized)]
        [ProducesResponseType(StatusCodes.Status403Forbidden)]
        public async Task<IActionResult> GetCategories(
            [FromQuery] long? deliveryAddressId,
            CancellationToken cancellationToken)
        {
            if (!TryGetAuthenticatedCustomerUserId(out long customerUserId))
            {
                return Unauthorized(ApiResponse<List<CustomerMarketplaceCategoryDto>>.Fail("Invalid or missing customer authentication claim."));
            }

            var result = await _marketplaceService.GetCategoriesAsync(customerUserId, deliveryAddressId, cancellationToken);
            return result.Success ? Ok(result) : BadRequest(result);
        }

        /// <summary>
        /// Returns a paginated list of eligible Farmer, Vendor, and Middleman products within
        /// the configured delivery radius of the customer's selected or default address.
        /// Distance filtering is applied before search, category filters, sorting, counting, and pagination.
        /// </summary>
        [HttpGet("products")]
        [ProducesResponseType(typeof(ApiResponse<CustomerMarketplacePagedProductsDto>), StatusCodes.Status200OK)]
        [ProducesResponseType(typeof(ApiResponse<CustomerMarketplacePagedProductsDto>), StatusCodes.Status400BadRequest)]
        [ProducesResponseType(StatusCodes.Status401Unauthorized)]
        [ProducesResponseType(StatusCodes.Status403Forbidden)]
        public async Task<IActionResult> GetProducts(
            [FromQuery] CustomerMarketplaceProductQueryDto query,
            CancellationToken cancellationToken)
        {
            if (!TryGetAuthenticatedCustomerUserId(out long customerUserId))
            {
                return Unauthorized(ApiResponse<CustomerMarketplacePagedProductsDto>.Fail("Invalid or missing customer authentication claim."));
            }

            var result = await _marketplaceService.GetProductsAsync(customerUserId, query, cancellationToken);
            return result.Success ? Ok(result) : BadRequest(result);
        }

        /// <summary>
        /// Returns customer-safe product details for a single eligible product within
        /// the configured delivery radius of the customer's selected or default address.
        /// </summary>
        [HttpGet("products/{id:long}")]
        [ProducesResponseType(typeof(ApiResponse<CustomerMarketplaceProductDetailDto>), StatusCodes.Status200OK)]
        [ProducesResponseType(typeof(ApiResponse<CustomerMarketplaceProductDetailDto>), StatusCodes.Status400BadRequest)]
        [ProducesResponseType(typeof(ApiResponse<CustomerMarketplaceProductDetailDto>), StatusCodes.Status404NotFound)]
        [ProducesResponseType(StatusCodes.Status401Unauthorized)]
        [ProducesResponseType(StatusCodes.Status403Forbidden)]
        public async Task<IActionResult> GetProductById(
            [FromRoute] long id,
            [FromQuery] long? deliveryAddressId,
            CancellationToken cancellationToken)
        {
            if (!TryGetAuthenticatedCustomerUserId(out long customerUserId))
            {
                return Unauthorized(ApiResponse<CustomerMarketplaceProductDetailDto>.Fail("Invalid or missing customer authentication claim."));
            }

            if (id <= 0)
            {
                return BadRequest(ApiResponse<CustomerMarketplaceProductDetailDto>.Fail("Invalid product ID."));
            }

            var result = await _marketplaceService.GetProductByIdAsync(customerUserId, id, deliveryAddressId, cancellationToken);
            if (!result.Success)
            {
                return result.Message.Contains("not found", StringComparison.OrdinalIgnoreCase)
                    ? NotFound(result)
                    : BadRequest(result);
            }
            return Ok(result);
        }

        private bool TryGetAuthenticatedCustomerUserId(out long customerUserId)
        {
            string? claimValue = User.FindFirstValue(ClaimTypes.NameIdentifier);
            return long.TryParse(claimValue, out customerUserId) && customerUserId > 0;
        }
    }
}
