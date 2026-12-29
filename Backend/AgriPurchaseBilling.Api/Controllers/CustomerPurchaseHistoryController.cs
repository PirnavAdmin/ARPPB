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
            if (result.Success && result.Data != null)
            {
                var farmerLinkIdsByItem = new Dictionary<CustomerPurchaseHistoryItemDto, long>();
                var farmerSellIdsByItem = new Dictionary<CustomerPurchaseHistoryItemDto, long>();
                if (query.Page == 1)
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
                            LinkId = link.Id,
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
                            var item = new CustomerPurchaseHistoryItemDto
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
                            };
                            farmerLinkIdsByItem[item] = f.LinkId;
                            farmerSellIdsByItem[item] = s.Id;
                            result.Data.Items.Add(item);
                        }
                        result.Data.TotalCount += farmerRows.Count;
                        result.Data.Items = result.Data.Items
                            .OrderByDescending(i => i.PurchaseDate)
                            .ToList();
                    }
                }

                if (result.Data.Items.Count > 0)
                {
                    await AttachPurchaseDisplayOrderIdsAsync(
                        customerUserId,
                        result.Data.Items,
                        farmerLinkIdsByItem,
                        farmerSellIdsByItem,
                        cancellationToken);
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
            if (result.Success && result.Data != null)
            {
                var db = HttpContext.RequestServices.GetRequiredService<AppDbContext>();
                var saleInfo = await (
                    from si in db.VpSaleItems.AsNoTracking()
                    join s in db.VpSales.AsNoTracking() on si.SaleId equals s.Id
                    where si.Id == id && s.CustomerUserId == customerUserId
                    select new { s.Id, s.VendorId, s.MiddlemanId })
                    .FirstOrDefaultAsync(cancellationToken);

                if (saleInfo != null)
                {
                    string sellerType = saleInfo.VendorId == 0 && saleInfo.MiddlemanId.HasValue && saleInfo.MiddlemanId.Value > 0
                        ? "Middleman"
                        : "Vendor";
                    result.Data.DisplayOrderId = await ResolveDisplayOrderIdAsync(
                        db, customerUserId, sellerType, saleInfo.Id, cancellationToken);
                }
            }
            return result.Success ? Ok(result) : NotFound(result);
        }

        private async Task AttachPurchaseDisplayOrderIdsAsync(
            long customerUserId,
            IReadOnlyList<CustomerPurchaseHistoryItemDto> items,
            IReadOnlyDictionary<CustomerPurchaseHistoryItemDto, long> farmerLinkIdsByItem,
            IReadOnlyDictionary<CustomerPurchaseHistoryItemDto, long> farmerSellIdsByItem,
            CancellationToken ct)
        {
            var db = HttpContext.RequestServices.GetRequiredService<AppDbContext>();
            var connStr = db.Database.GetConnectionString();
            await using var conn = new MySqlConnector.MySqlConnection(connStr);
            await conn.OpenAsync(ct);

            var vpCodes = new Dictionary<long, string>();
            const string vpSql = @"
                SELECT s.id, c.display_order_code
                FROM customer_display_order_codes c
                JOIN vp_sales s
                  ON c.source_order_id = s.id
                 AND c.seller_type = CASE WHEN s.vendor_id = 0 AND s.middleman_id IS NOT NULL AND s.middleman_id > 0 THEN 'Middleman' ELSE 'Vendor' END
                WHERE c.customer_user_id = @uid
                  AND c.seller_type IN ('Vendor', 'Middleman');";

            await using (var cmd = new MySqlConnector.MySqlCommand(vpSql, conn))
            {
                cmd.Parameters.AddWithValue("@uid", customerUserId);
                await using var r = await cmd.ExecuteReaderAsync(ct);
                while (await r.ReadAsync(ct))
                {
                    if (!r.IsDBNull(0) && !r.IsDBNull(1))
                    {
                        vpCodes[r.GetInt64(0)] = r.GetString(1);
                    }
                }
            }

            var farmerCodes = new Dictionary<long, string>();
            if (farmerLinkIdsByItem.Count > 0)
            {
                const string farmerSql = @"
                    SELECT c.source_order_id, c.display_order_code
                    FROM customer_display_order_codes c
                    WHERE c.customer_user_id = @uid
                      AND c.seller_type = 'Farmer';";

                await using var cmd = new MySqlConnector.MySqlCommand(farmerSql, conn);
                cmd.Parameters.AddWithValue("@uid", customerUserId);
                await using var r = await cmd.ExecuteReaderAsync(ct);
                while (await r.ReadAsync(ct))
                {
                    if (!r.IsDBNull(0) && !r.IsDBNull(1))
                    {
                        farmerCodes[r.GetInt64(0)] = r.GetString(1);
                    }
                }
            }

            foreach (var item in items)
            {
                if (farmerLinkIdsByItem.TryGetValue(item, out long linkId) &&
                    farmerCodes.TryGetValue(linkId, out var legacyFarmerCode))
                {
                    item.DisplayOrderId = legacyFarmerCode;
                }
                else if (farmerSellIdsByItem.TryGetValue(item, out long sellId) &&
                    farmerCodes.TryGetValue(sellId, out var farmerCode))
                {
                    item.DisplayOrderId = farmerCode;
                }
                else if (vpCodes.TryGetValue(item.SaleId, out var vpCode))
                {
                    item.DisplayOrderId = vpCode;
                }
            }
        }

        private static async Task<string?> ResolveDisplayOrderIdAsync(
            AppDbContext db,
            long customerUserId,
            string sellerType,
            long sourceOrderId,
            CancellationToken ct)
        {
            var connStr = db.Database.GetConnectionString();
            await using var conn = new MySqlConnector.MySqlConnection(connStr);
            await conn.OpenAsync(ct);

            await using var cmd = new MySqlConnector.MySqlCommand(
                "SELECT display_order_code FROM customer_display_order_codes WHERE customer_user_id = @uid AND seller_type = @st AND source_order_id = @sid LIMIT 1;",
                conn);
            cmd.Parameters.AddWithValue("@uid", customerUserId);
            cmd.Parameters.AddWithValue("@st", sellerType);
            cmd.Parameters.AddWithValue("@sid", sourceOrderId);
            var val = await cmd.ExecuteScalarAsync(ct);
            return val != null && val != DBNull.Value ? val.ToString() : null;
        }

        private bool TryGetAuthenticatedCustomerUserId(out long customerUserId)
        {
            string? claimValue = User.FindFirstValue(ClaimTypes.NameIdentifier);
            return long.TryParse(claimValue, out customerUserId) && customerUserId > 0;
        }
    }
}

