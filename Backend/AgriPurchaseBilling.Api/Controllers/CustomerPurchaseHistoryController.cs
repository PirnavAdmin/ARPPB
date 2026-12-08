using AgriPurchaseBilling.Application.DTOs;
using AgriPurchaseBilling.Application.Interfaces;
using AgriPurchaseBilling.Infrastructure.Data;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using Microsoft.EntityFrameworkCore;
using System.Security.Claims;

namespace AgriPurchaseBilling.Api.Controllers
{
    /// <summary>
    /// Read-only Customer Purchase History APIs exposing purchase line items, summary cards,
    /// and transaction details strictly scoped to the authenticated customer's JWT identity.
    /// </summary>
    [ApiController]
    [Authorize(Roles = "Customer")]
    [Route("api/v1/customer/purchases")]
    [Produces("application/json")]
    public sealed class CustomerPurchaseHistoryController : ControllerBase
    {
        private readonly ICustomerPurchaseHistoryService _purchaseHistoryService;

        public CustomerPurchaseHistoryController(ICustomerPurchaseHistoryService purchaseHistoryService)
        {
            _purchaseHistoryService = purchaseHistoryService;
        }

        /// <summary>
        /// Returns a paginated list of eligible (non-draft, non-cancelled) purchase line items
        /// belonging to the authenticated customer, supporting search, status, date presets/range,
        /// allowlisted sorting, and pagination.
        /// </summary>
        [HttpGet]
        [ProducesResponseType(typeof(ApiResponse<CustomerPurchaseHistoryPagedDto>), StatusCodes.Status200OK)]
        [ProducesResponseType(typeof(ApiResponse<CustomerPurchaseHistoryPagedDto>), StatusCodes.Status400BadRequest)]
        [ProducesResponseType(StatusCodes.Status401Unauthorized)]
        [ProducesResponseType(StatusCodes.Status403Forbidden)]
        public async Task<IActionResult> GetPurchaseHistory(
            [FromQuery] CustomerPurchaseHistoryQueryDto query,
            CancellationToken cancellationToken)
        {
            if (!TryGetAuthenticatedCustomerUserId(out long customerUserId))
            {
                return Unauthorized(ApiResponse<CustomerPurchaseHistoryPagedDto>.Fail("Invalid or missing customer authentication claim."));
            }

            var result = await _purchaseHistoryService.GetPurchaseHistoryAsync(customerUserId, query, cancellationToken);
            if (result.Success && result.Data != null && query.Page == 1)
            {
                var db = HttpContext.RequestServices.GetRequiredService<AppDbContext>();
                var farmerRows = await (
                    from link in db.CustomerFarmerOrderLinks.AsNoTracking()
                    join sale in db.FarmerSellProducts.AsNoTracking() on link.FarmerSellProductId equals sale.Id
                    join farmer in db.Farmers.AsNoTracking() on sale.FarmerId equals farmer.Id
                    join user in db.Users.AsNoTracking() on farmer.UserId equals user.Id
                    join mySale in db.FarmerMySales.AsNoTracking() on link.FarmerMySaleId equals mySale.Id into mySaleGroup
                    from ms in mySaleGroup.DefaultIfEmpty()
                    where link.CustomerUserId == customerUserId && sale.IsActive &&
                          sale.Status != "Cancelled" && sale.Status != "Rejected"
                    orderby sale.CreatedAt descending
                    select new
                    {
                        Sale = sale,
                        MySale = ms,
                        SellerName = !string.IsNullOrWhiteSpace(farmer.FarmName) ? farmer.FarmName! : user.FullName
                    })
                    .Take(50)
                    .ToListAsync(cancellationToken);

                if (farmerRows.Count > 0)
                {
                    foreach (var f in farmerRows)
                    {
                        var s = f.Sale;
                        result.Data.Items.Add(new CustomerPurchaseHistoryItemDto
                        {
                            Id = s.Id,
                            SaleId = s.Id,
                            TransactionId = s.SaleCode,
                            OrderId = s.SaleCode,
                            Status = f.MySale != null ? f.MySale.Status : s.Status,
                            PurchaseDate = DateTime.SpecifyKind(s.CreatedAt, DateTimeKind.Utc),
                            ProductName = s.CropName,
                            Category = s.CropVariety,
                            Quantity = s.SellingQuantity,
                            Unit = s.Unit,
                            UnitPrice = s.PricePerUnit,
                            TotalAmount = s.TotalAmount
                        });
                    }
                    result.Data.TotalCount += farmerRows.Count;
                    result.Data.Items = result.Data.Items
                        .OrderByDescending(i => i.PurchaseDate)
                        .ToList();
                }
            }
            return result.Success ? Ok(result) : BadRequest(result);
        }

        /// <summary>
        /// Returns purchase summary metrics (confirmedPurchases, completedOrders, inFulfilment,
        /// totalPurchaseSpend) for the authenticated customer across distinct eligible orders.
        /// </summary>
        [HttpGet("summary")]
        [ProducesResponseType(typeof(ApiResponse<CustomerPurchaseSummaryDto>), StatusCodes.Status200OK)]
        [ProducesResponseType(StatusCodes.Status401Unauthorized)]
        [ProducesResponseType(StatusCodes.Status403Forbidden)]
        public async Task<IActionResult> GetPurchaseSummary(CancellationToken cancellationToken)
        {
            if (!TryGetAuthenticatedCustomerUserId(out long customerUserId))
            {
                return Unauthorized(ApiResponse<CustomerPurchaseSummaryDto>.Fail("Invalid or missing customer authentication claim."));
            }

            var result = await _purchaseHistoryService.GetPurchaseSummaryAsync(customerUserId, cancellationToken);
            return Ok(result);
        }

        /// <summary>
        /// Returns customer-safe purchase details for a single line item belonging to the
        /// authenticated customer. Returns 404 if the item does not exist, is draft/cancelled,
        /// or belongs to another customer.
        /// </summary>
        [HttpGet("{id:long}")]
        [ProducesResponseType(typeof(ApiResponse<CustomerPurchaseDetailDto>), StatusCodes.Status200OK)]
        [ProducesResponseType(typeof(ApiResponse<CustomerPurchaseDetailDto>), StatusCodes.Status400BadRequest)]
        [ProducesResponseType(typeof(ApiResponse<CustomerPurchaseDetailDto>), StatusCodes.Status404NotFound)]
        [ProducesResponseType(StatusCodes.Status401Unauthorized)]
        [ProducesResponseType(StatusCodes.Status403Forbidden)]
        public async Task<IActionResult> GetPurchaseById(
            [FromRoute] long id,
            CancellationToken cancellationToken)
        {
            if (!TryGetAuthenticatedCustomerUserId(out long customerUserId))
            {
                return Unauthorized(ApiResponse<CustomerPurchaseDetailDto>.Fail("Invalid or missing customer authentication claim."));
            }

            if (id <= 0)
            {
                return BadRequest(ApiResponse<CustomerPurchaseDetailDto>.Fail("Invalid purchase ID."));
            }

            var result = await _purchaseHistoryService.GetPurchaseByIdAsync(customerUserId, id, cancellationToken);
            return result.Success ? Ok(result) : NotFound(result);
        }

        private bool TryGetAuthenticatedCustomerUserId(out long customerUserId)
        {
            string? claimValue = User.FindFirstValue(ClaimTypes.NameIdentifier);
            return long.TryParse(claimValue, out customerUserId) && customerUserId > 0;
        }
    }
}

