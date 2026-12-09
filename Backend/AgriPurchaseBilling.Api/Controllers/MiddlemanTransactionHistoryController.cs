using System;
using System.Collections.Generic;
using System.Linq;
using System.Security.Claims;
using System.Threading.Tasks;
using AgriPurchaseBilling.Application.DTOs;
using AgriPurchaseBilling.Application.Interfaces;
using AgriPurchaseBilling.Infrastructure.Data;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Http;
using Microsoft.AspNetCore.Mvc;
using Microsoft.EntityFrameworkCore;

namespace AgriPurchaseBilling.Api.Controllers
{
    [ApiController]
    [Route("api/v1/middleman/transaction-history")]
    [Route("api/v1/middleman/sales-history")]
    [Route("api/v1/middleman/sales-order-history")]
    [Tags("Middleman - Transaction History")]
    [Authorize(Roles = "Middleman,Admin")]
    public class MiddlemanTransactionHistoryController : ControllerBase
    {
        private readonly IMiddlemanPurchaseService _purchaseService;
        private readonly IMiddlemanVendorService _vendorService;
        private readonly IMiddlemanCustomerService _customerService;
        private readonly VendorPortalDb _db;

        public MiddlemanTransactionHistoryController(
            IMiddlemanPurchaseService purchaseService,
            IMiddlemanVendorService vendorService,
            IMiddlemanCustomerService customerService,
            VendorPortalDb db)
        {
            _purchaseService = purchaseService;
            _vendorService = vendorService;
            _customerService = customerService;
            _db = db;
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
        /// Unified transaction and sales order history endpoint across tabs: 'farmer', 'vendor', or 'customer', with badge counts, or single record by ID.
        /// Supports query parameters: tab, id, search, partyFilter, crop, status, page, pageSize.
        /// GET /api/v1/middleman/transaction-history
        /// GET /api/v1/middleman/sales-history
        /// GET /api/v1/middleman/sales-order-history
        /// </summary>
        [HttpGet]
        [EndpointSummary("Get transaction history by tab or ID")]
        public async Task<IActionResult> GetTransactionHistory(
            [FromQuery] string? tab = "farmer",
            [FromQuery] string? id = null,
            [FromQuery] string? search = null,
            [FromQuery] string? partyFilter = null,
            [FromQuery] string? crop = null,
            [FromQuery] string? status = "ALL",
            [FromQuery] DateTime? startDate = null,
            [FromQuery] DateTime? endDate = null,
            [FromQuery] int page = 1,
            [FromQuery] int pageSize = 10)
        {
            var userId = GetUserId();

            if (!string.IsNullOrWhiteSpace(id))
            {
                return await GetTransactionById(id);
            }

            var activeTab = (tab ?? "farmer").Trim().ToLower();
            var effectiveSearch = !string.IsNullOrWhiteSpace(search) ? search : partyFilter;

            // Fetch tab badge counts in a single pooled SQL round-trip concurrently with the active tab's full query
            var countsTask = _db.QueryAsync(
                @"SELECT COUNT(*) FROM middleman_purchases WHERE middleman_id = @mid;
                  SELECT COUNT(*) FROM middleman_vendor_sales WHERE middleman_id = @mid;
                  SELECT COUNT(*) FROM middleman_sales WHERE middleman_id = @mid AND buyer_type = 'Customer';",
                new (string, object?)[] { ("mid", userId) },
                async reader =>
                {
                    int pCnt = await reader.ReadAsync() && !reader.IsDBNull(0) ? Convert.ToInt32(reader.GetValue(0)) : 0;
                    int vCnt = await reader.NextResultAsync() && await reader.ReadAsync() && !reader.IsDBNull(0) ? Convert.ToInt32(reader.GetValue(0)) : 0;
                    int cCnt = await reader.NextResultAsync() && await reader.ReadAsync() && !reader.IsDBNull(0) ? Convert.ToInt32(reader.GetValue(0)) : 0;
                    return (pCnt, vCnt, cCnt);
                },
                HttpContext.RequestAborted);

            MiddlemanPurchasePageDto purchasesPage;
            MiddlemanVendorSalePageDto vendorSalesPage;
            MiddlemanCustomerSalePageDto customerSalesPage;

            if (activeTab == "vendor")
            {
                vendorSalesPage = await _vendorService.GetVendorSalesAsync(userId, new MiddlemanVendorSaleQueryDto
                {
                    Search = effectiveSearch,
                    CropName = crop,
                    Status = status,
                    StartDate = startDate,
                    EndDate = endDate,
                    Page = page,
                    PageSize = pageSize,
                });
                var (pCnt, _, cCnt) = await countsTask;
                purchasesPage = new MiddlemanPurchasePageDto { Items = new List<MiddlemanPurchaseDto>(), TotalItems = pCnt, Page = 1, PageSize = 1 };
                customerSalesPage = new MiddlemanCustomerSalePageDto { Items = new List<MiddlemanCustomerSaleDto>(), TotalItems = cCnt, Page = 1, PageSize = 1 };
            }
            else if (activeTab == "customer")
            {
                customerSalesPage = await _customerService.GetCustomerSalesAsync(userId, new MiddlemanCustomerSaleQueryDto
                {
                    Search = effectiveSearch,
                    CropName = crop,
                    Status = status,
                    StartDate = startDate,
                    EndDate = endDate,
                    Page = page,
                    PageSize = pageSize,
                });
                var (pCnt, vCnt, _) = await countsTask;
                purchasesPage = new MiddlemanPurchasePageDto { Items = new List<MiddlemanPurchaseDto>(), TotalItems = pCnt, Page = 1, PageSize = 1 };
                vendorSalesPage = new MiddlemanVendorSalePageDto { Items = new List<MiddlemanVendorSaleDto>(), TotalItems = vCnt, Page = 1, PageSize = 1 };
            }
            else
            {
                purchasesPage = await _purchaseService.GetPurchasesAsync(userId, new MiddlemanPurchaseQueryDto
                {
                    Search = effectiveSearch,
                    CropName = crop,
                    Status = status,
                    Page = page,
                    PageSize = pageSize,
                });
                var (_, vCnt, cCnt) = await countsTask;
                vendorSalesPage = new MiddlemanVendorSalePageDto { Items = new List<MiddlemanVendorSaleDto>(), TotalItems = vCnt, Page = 1, PageSize = 1 };
                customerSalesPage = new MiddlemanCustomerSalePageDto { Items = new List<MiddlemanCustomerSaleDto>(), TotalItems = cCnt, Page = 1, PageSize = 1 };
            }

            object activeData = activeTab switch
            {
                "vendor" => vendorSalesPage,
                "customer" => customerSalesPage,
                _ => purchasesPage
            };

            return Ok(new
            {
                success = true,
                activeTab = activeTab,
                counts = new
                {
                    farmerCount = purchasesPage.TotalItems,
                    vendorCount = vendorSalesPage.TotalItems,
                    customerCount = customerSalesPage.TotalItems,
                    totalCount = purchasesPage.TotalItems + vendorSalesPage.TotalItems + customerSalesPage.TotalItems
                },
                farmerPurchases = purchasesPage,
                vendorSales = vendorSalesPage,
                customerSales = customerSalesPage,
                data = activeData
            });
        }

        /// <summary>
        /// Get Farmer Produce Procurement Purchase History (Tab 1: Farmer Purchase History)
        /// GET /api/v1/middleman/transaction-history/farmer-purchases
        /// GET /api/v1/middleman/sales-history/farmer-purchases
        /// </summary>
        [HttpGet("farmer-purchases")]
        [ApiExplorerSettings(IgnoreApi = true)]
        public async Task<IActionResult> GetFarmerPurchases([FromQuery] MiddlemanPurchaseQueryDto query, [FromQuery] string? partyFilter = null)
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
        /// Get Commercial Vendor Sales History (Tab 2: Sales to Vendors)
        /// GET /api/v1/middleman/transaction-history/vendor-sales
        /// GET /api/v1/middleman/sales-history/vendor-sales
        /// </summary>
        [HttpGet("vendor-sales")]
        [ApiExplorerSettings(IgnoreApi = true)]
        public async Task<IActionResult> GetVendorSales([FromQuery] MiddlemanVendorSaleQueryDto query, [FromQuery] string? partyFilter = null)
        {
            var userId = GetUserId();
            if (string.IsNullOrWhiteSpace(query.Search) && !string.IsNullOrWhiteSpace(partyFilter))
            {
                query.Search = partyFilter;
            }
            var result = await _vendorService.GetVendorSalesAsync(userId, query);
            return Ok(new { success = true, data = result });
        }

        /// <summary>
        /// Get Retail Customer Sales History & Drafts (Tab 3: Sales to Customers)
        /// GET /api/v1/middleman/transaction-history/customer-sales
        /// GET /api/v1/middleman/sales-history/customer-sales
        /// </summary>
        [HttpGet("customer-sales")]
        [ApiExplorerSettings(IgnoreApi = true)]
        public async Task<IActionResult> GetCustomerSales([FromQuery] MiddlemanCustomerSaleQueryDto query, [FromQuery] string? partyFilter = null)
        {
            var userId = GetUserId();
            if (string.IsNullOrWhiteSpace(query.Search) && !string.IsNullOrWhiteSpace(partyFilter))
            {
                query.Search = partyFilter;
            }
            var result = await _customerService.GetCustomerSalesAsync(userId, query);
            return Ok(new { success = true, data = result });
        }

        /// <summary>
        /// Get single transaction record details by ID (e.g., PUR-7213, SAL-0002, CUS-SAL-9692)
        /// GET /api/v1/middleman/transaction-history/{id}
        /// GET /api/v1/middleman/sales-history/{id}
        /// </summary>
        [HttpGet("{id}")]
        [ApiExplorerSettings(IgnoreApi = true)]
        public async Task<IActionResult> GetTransactionById(string id)
        {
            var userId = GetUserId();

            if (id.StartsWith("PUR-", StringComparison.OrdinalIgnoreCase))
            {
                var purchase = await _purchaseService.GetPurchaseByIdAsync(userId, id);
                if (purchase != null) return Ok(new { success = true, type = "FarmerPurchase", data = purchase });
            }
            else if (id.StartsWith("SAL-", StringComparison.OrdinalIgnoreCase))
            {
                var vendorSale = await _vendorService.GetVendorSaleByIdAsync(userId, id);
                if (vendorSale != null) return Ok(new { success = true, type = "VendorSale", data = vendorSale });
            }
            else if (id.StartsWith("CUS-", StringComparison.OrdinalIgnoreCase))
            {
                var customerSale = await _customerService.GetCustomerSaleByIdAsync(userId, id);
                if (customerSale != null) return Ok(new { success = true, type = "CustomerSale", data = customerSale });
            }

            // Fallback trial across all 3
            var pFallback = await _purchaseService.GetPurchaseByIdAsync(userId, id);
            if (pFallback != null) return Ok(new { success = true, type = "FarmerPurchase", data = pFallback });

            var vFallback = await _vendorService.GetVendorSaleByIdAsync(userId, id);
            if (vFallback != null) return Ok(new { success = true, type = "VendorSale", data = vFallback });

            var cFallback = await _customerService.GetCustomerSaleByIdAsync(userId, id);
            if (cFallback != null) return Ok(new { success = true, type = "CustomerSale", data = cFallback });

            return NotFound(new { success = false, message = $"Transaction record '{id}' not found." });
        }
    }
}
