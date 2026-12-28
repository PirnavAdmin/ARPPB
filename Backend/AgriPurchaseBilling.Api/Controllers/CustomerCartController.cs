using AgriPurchaseBilling.Application.DTOs;
using AgriPurchaseBilling.Application.Helpers;
using AgriPurchaseBilling.Application.Interfaces;
using AgriPurchaseBilling.Infrastructure.Data;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using Microsoft.EntityFrameworkCore;
using MySqlConnector;
using System.Security.Claims;

namespace AgriPurchaseBilling.Api.Controllers
{
    /// <summary>
    /// Customer Portal – My Cart APIs strictly scoped to the authenticated Customer's JWT identity.
    /// Handles cart retrieval, item additions, quantity updates, removals, and cart clearing.
    /// Server-side prices and stock limits are strictly enforced against trusted database records.
    /// </summary>
    [ApiController]
    [Authorize(Roles = "Customer")]
    [Route("api/v1/customer/cart")]
    [Produces("application/json")]
    public sealed class CustomerCartController : ControllerBase
    {
        private readonly ICustomerCartService _cartService;
        private readonly AppDbContext _dbContext;

        public CustomerCartController(ICustomerCartService cartService, AppDbContext dbContext)
        {
            _cartService = cartService;
            _dbContext = dbContext;
        }

        /// <summary>
        /// Retrieves saved bank payment options for the specified vendor IDs in the customer's cart.
        /// </summary>
        [HttpGet("payment-options")]
        [ProducesResponseType(StatusCodes.Status200OK)]
        [ProducesResponseType(StatusCodes.Status401Unauthorized)]
        public async Task<IActionResult> GetPaymentOptions(
            [FromQuery] string? vendorIds,
            [FromQuery] string? farmerIds,
            [FromQuery] string? middlemanIds,
            CancellationToken cancellationToken)
        {
            if (!TryGetAuthenticatedCustomerUserId(out _))
            {
                return Unauthorized(ApiResponse<object>.Fail("Invalid or missing customer authentication claim."));
            }

            var parsedIds = (vendorIds ?? string.Empty)
                .Split(',', StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries)
                .Select(s => long.TryParse(s, out var id) ? id : 0)
                .Where(id => id > 0)
                .Distinct()
                .ToList();

            var parsedFarmerIds = (farmerIds ?? string.Empty)
                .Split(',', StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries)
                .Select(s => long.TryParse(s, out var id) ? id : 0)
                .Where(id => id > 0)
                .Distinct()
                .ToList();

            var parsedMiddlemanIds = (middlemanIds ?? string.Empty)
                .Split(',', StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries)
                .Select(s => long.TryParse(s, out var id) ? id : 0)
                .Where(id => id > 0)
                .Distinct()
                .ToList();

            if (parsedIds.Count == 0 && parsedFarmerIds.Count == 0 && parsedMiddlemanIds.Count == 0)
            {
                return Ok(ApiResponse<object>.Ok(
                    new { vendors = Array.Empty<object>(), farmers = Array.Empty<object>(), middlemen = Array.Empty<object>() },
                    "No seller IDs provided."));
            }

            var vendors = new List<object>();
            var farmers = new List<object>();
            var middlemen = new List<object>();

            string? connStr = _dbContext.Database.GetConnectionString();
            if (string.IsNullOrWhiteSpace(connStr))
            {
                return StatusCode(StatusCodes.Status500InternalServerError,
                    ApiResponse<object>.Fail("Database connection string is not configured."));
            }

            await using var conn = new MySqlConnection(connStr);
            await conn.OpenAsync(cancellationToken);

            await using var cmd = new MySqlCommand(
                "CALL sp_customer_cart_seller_payment_options_get(@p_vendor_ids, @p_farmer_ids, @p_middleman_ids);",
                conn);
            cmd.Parameters.AddWithValue("@p_vendor_ids", parsedIds.Count > 0 ? string.Join(",", parsedIds) : string.Empty);
            cmd.Parameters.AddWithValue("@p_farmer_ids", parsedFarmerIds.Count > 0 ? string.Join(",", parsedFarmerIds) : string.Empty);
            cmd.Parameters.AddWithValue("@p_middleman_ids", parsedMiddlemanIds.Count > 0 ? string.Join(",", parsedMiddlemanIds) : string.Empty);

            await using var reader = await cmd.ExecuteReaderAsync(cancellationToken);

            // Result Set 1: Vendors (deduplicate preferring vendor_id match over profile id match)
            var seenVendorIds = new HashSet<long>();
            while (await reader.ReadAsync(cancellationToken))
            {
                long vid = reader.GetInt64(reader.GetOrdinal("requested_id"));
                if (!seenVendorIds.Add(vid)) continue;
                string sellerName = ReadNullableStr(reader, "seller_name") ?? string.Empty;
                string? upiId = ReadNullableStr(reader, "upi_id");
                string? accHolder = ReadNullableStr(reader, "account_holder_name");
                string? bankName = ReadNullableStr(reader, "bank_name");
                string? branchName = ReadNullableStr(reader, "branch_name");
                string rawAcc = ReadNullableStr(reader, "account_number") ?? string.Empty;
                string ifsc = ReadNullableStr(reader, "ifsc_code") ?? string.Empty;
                bool isPrimary = !reader.IsDBNull(reader.GetOrdinal("is_primary")) &&
                                 Convert.ToInt32(reader.GetValue(reader.GetOrdinal("is_primary"))) == 1;

                bool hasBank = !string.IsNullOrWhiteSpace(rawAcc) && !string.IsNullOrWhiteSpace(ifsc);
                string maskedAcc = rawAcc.Length > 4 ? new string('*', rawAcc.Length - 4) + rawAcc[^4..] : rawAcc;
                string? upiQrData = PaymentCalculationHelper.BuildUpiQrData(upiId, sellerName);
                string? upiQrImage = PaymentCalculationHelper.GenerateUpiQrImageBase64(upiQrData);

                vendors.Add(new
                {
                    vendorId = vid,
                    sellerId = vid,
                    sellerType = "Vendor",
                    sellerName,
                    upiId,
                    upiQrData,
                    upiQrImageBase64 = upiQrImage,
                    bankName = hasBank ? bankName : null,
                    accountHolderName = hasBank ? (!string.IsNullOrWhiteSpace(accHolder) ? accHolder : sellerName) : null,
                    accountNumber = hasBank ? maskedAcc : null,
                    ifscCode = hasBank ? ifsc : null,
                    branchName = hasBank ? branchName : null,
                    isUpiAvailable = upiId != null,
                    isBankTransferAvailable = hasBank,
                    bankDetails = !hasBank
                        ? null
                        : new
                        {
                            accountHolderName = !string.IsNullOrWhiteSpace(accHolder) ? accHolder : sellerName,
                            bankName = bankName ?? string.Empty,
                            branchName = branchName ?? string.Empty,
                            accountNumber = maskedAcc,
                            maskedAccountNumber = maskedAcc,
                            ifscCode = ifsc,
                            isPrimary
                        }
                });
            }

            // Result Set 2: Farmers
            if (await reader.NextResultAsync(cancellationToken))
            {
                while (await reader.ReadAsync(cancellationToken))
                {
                    long fid = reader.GetInt64(reader.GetOrdinal("seller_id"));
                    string sellerName = ReadNullableStr(reader, "seller_name") ?? string.Empty;
                    string? upiId = ReadNullableStr(reader, "upi_id");
                    string? accHolder = ReadNullableStr(reader, "account_holder_name");
                    string? bankName = ReadNullableStr(reader, "bank_name");
                    string? branchName = ReadNullableStr(reader, "branch_name");
                    string rawAcc = ReadNullableStr(reader, "account_number") ?? string.Empty;
                    string ifsc = ReadNullableStr(reader, "ifsc_code") ?? string.Empty;

                    bool hasBank = !string.IsNullOrWhiteSpace(rawAcc) && !string.IsNullOrWhiteSpace(ifsc);
                    string maskedAcc = rawAcc.Length > 4 ? new string('*', rawAcc.Length - 4) + rawAcc[^4..] : rawAcc;
                    string? upiQrData = PaymentCalculationHelper.BuildUpiQrData(upiId, sellerName);
                    string? upiQrImage = PaymentCalculationHelper.GenerateUpiQrImageBase64(upiQrData);

                    farmers.Add(new
                    {
                        farmerId = fid,
                        sellerId = fid,
                        sellerType = "Farmer",
                        sellerName,
                        upiId,
                        upiQrData,
                        upiQrImageBase64 = upiQrImage,
                        bankName = hasBank ? bankName : null,
                        accountHolderName = hasBank ? (!string.IsNullOrWhiteSpace(accHolder) ? accHolder : sellerName) : null,
                        accountNumber = hasBank ? rawAcc : null,
                        ifscCode = hasBank ? ifsc : null,
                        branchName = hasBank ? branchName : null,
                        isUpiAvailable = upiId != null,
                        isBankTransferAvailable = hasBank,
                        bankDetails = !hasBank
                            ? null
                            : new
                            {
                                accountHolderName = !string.IsNullOrWhiteSpace(accHolder) ? accHolder : sellerName,
                                bankName = bankName ?? string.Empty,
                                branchName = branchName ?? string.Empty,
                                accountNumber = rawAcc,
                                fullAccountNumber = rawAcc,
                                maskedAccountNumber = maskedAcc,
                                ifscCode = ifsc,
                                isPrimary = true
                            }
                    });
                }
            }

            // Result Set 3: Middlemen (deduplicate preferring UserId match over profile Id match)
            if (await reader.NextResultAsync(cancellationToken))
            {
                var seenMiddlemanIds = new HashSet<long>();
                while (await reader.ReadAsync(cancellationToken))
                {
                    long mid = reader.GetInt64(reader.GetOrdinal("requested_id"));
                    if (!seenMiddlemanIds.Add(mid)) continue;
                    string sellerName = ReadNullableStr(reader, "seller_name") ?? $"Middleman #{mid}";
                    string? upiId = ReadNullableStr(reader, "upi_id");
                    string? accHolder = ReadNullableStr(reader, "account_holder_name");
                    string? bankName = ReadNullableStr(reader, "bank_name");
                    string? branchName = ReadNullableStr(reader, "branch_name");
                    string rawAcc = ReadNullableStr(reader, "account_number") ?? string.Empty;
                    string ifsc = ReadNullableStr(reader, "ifsc_code") ?? string.Empty;

                    bool hasBank = !string.IsNullOrWhiteSpace(rawAcc) && !string.IsNullOrWhiteSpace(ifsc);
                    string maskedAcc = rawAcc.Length > 4 ? new string('*', rawAcc.Length - 4) + rawAcc[^4..] : rawAcc;
                    string? upiQrData = PaymentCalculationHelper.BuildUpiQrData(upiId, sellerName);
                    string? upiQrImage = PaymentCalculationHelper.GenerateUpiQrImageBase64(upiQrData);

                    middlemen.Add(new
                    {
                        middlemanId = mid,
                        sellerId = mid,
                        sellerType = "Middleman",
                        sellerName,
                        upiId,
                        upiQrData,
                        upiQrImageBase64 = upiQrImage,
                        bankName = hasBank ? bankName : null,
                        accountHolderName = hasBank ? (!string.IsNullOrWhiteSpace(accHolder) ? accHolder : sellerName) : null,
                        accountNumber = hasBank ? rawAcc : null,
                        ifscCode = hasBank ? ifsc : null,
                        branchName = hasBank ? branchName : null,
                        isUpiAvailable = upiId != null,
                        isBankTransferAvailable = hasBank,
                        bankDetails = !hasBank
                            ? null
                            : new
                            {
                                accountHolderName = !string.IsNullOrWhiteSpace(accHolder) ? accHolder : sellerName,
                                bankName = bankName ?? string.Empty,
                                branchName = branchName ?? string.Empty,
                                accountNumber = rawAcc,
                                fullAccountNumber = rawAcc,
                                maskedAccountNumber = maskedAcc,
                                ifscCode = ifsc,
                                isPrimary = true
                            }
                    });
                }
            }

            return Ok(ApiResponse<object>.Ok(new { vendors, farmers, middlemen }, "Seller payment options retrieved."));
        }

        private static string? ReadNullableStr(System.Data.Common.DbDataReader reader, string columnName)
        {
            int idx = reader.GetOrdinal(columnName);
            if (reader.IsDBNull(idx)) return null;
            string val = reader.GetString(idx).Trim();
            return string.IsNullOrEmpty(val) ? null : val;
        }

        /// <summary>
        /// Retrieves the current customer's shopping cart, complete with enriched product details,
        /// line item subtotals, live stock status, and overall cart total.
        /// </summary>
        [HttpGet]
        [ProducesResponseType(typeof(ApiResponse<CustomerCartDto>), StatusCodes.Status200OK)]
        [ProducesResponseType(StatusCodes.Status401Unauthorized)]
        [ProducesResponseType(StatusCodes.Status403Forbidden)]
        public async Task<IActionResult> GetCart(CancellationToken cancellationToken)
        {
            if (!TryGetAuthenticatedCustomerUserId(out long customerUserId))
            {
                return Unauthorized(ApiResponse<CustomerCartDto>.Fail("Invalid or missing customer authentication claim."));
            }

            var result = await _cartService.GetCartAsync(customerUserId, cancellationToken);
            return result.Success ? Ok(result) : BadRequest(result);
        }

        /// <summary>
        /// Adds a product to the customer's cart. If the product already exists in the cart,
        /// increments the quantity up to available inventory. Server calculates price from catalog.
        /// </summary>
        [HttpPost("items")]
        [ProducesResponseType(typeof(ApiResponse<CustomerCartDto>), StatusCodes.Status200OK)]
        [ProducesResponseType(typeof(ApiResponse<CustomerCartDto>), StatusCodes.Status400BadRequest)]
        [ProducesResponseType(typeof(ApiResponse<CustomerCartDto>), StatusCodes.Status404NotFound)]
        [ProducesResponseType(StatusCodes.Status401Unauthorized)]
        [ProducesResponseType(StatusCodes.Status403Forbidden)]
        public async Task<IActionResult> AddToCart(
            [FromBody] AddToCartRequestDto request,
            CancellationToken cancellationToken)
        {
            if (!TryGetAuthenticatedCustomerUserId(out long customerUserId))
            {
                return Unauthorized(ApiResponse<CustomerCartDto>.Fail("Invalid or missing customer authentication claim."));
            }

            if (!ModelState.IsValid)
            {
                return BadRequest(ApiResponse<CustomerCartDto>.Fail("Invalid request payload."));
            }

            var result = await _cartService.AddToCartAsync(customerUserId, request, cancellationToken);
            if (!result.Success)
            {
                if (result.Message.Contains("not found", StringComparison.OrdinalIgnoreCase))
                {
                    return NotFound(result);
                }
                return BadRequest(result);
            }

            return Ok(result);
        }

        /// <summary>
        /// Updates the quantity of an existing item in the customer's cart.
        /// Validates stock availability before applying the update.
        /// </summary>
        [HttpPut("items/{id:long}")]
        [HttpPatch("items/{id:long}")]
        [ProducesResponseType(typeof(ApiResponse<CustomerCartDto>), StatusCodes.Status200OK)]
        [ProducesResponseType(typeof(ApiResponse<CustomerCartDto>), StatusCodes.Status400BadRequest)]
        [ProducesResponseType(typeof(ApiResponse<CustomerCartDto>), StatusCodes.Status404NotFound)]
        [ProducesResponseType(StatusCodes.Status401Unauthorized)]
        [ProducesResponseType(StatusCodes.Status403Forbidden)]
        public async Task<IActionResult> UpdateQuantity(
            [FromRoute] long id,
            [FromBody] UpdateCartItemRequestDto request,
            CancellationToken cancellationToken)
        {
            if (!TryGetAuthenticatedCustomerUserId(out long customerUserId))
            {
                return Unauthorized(ApiResponse<CustomerCartDto>.Fail("Invalid or missing customer authentication claim."));
            }

            if (id <= 0)
            {
                return BadRequest(ApiResponse<CustomerCartDto>.Fail("Invalid cart item ID."));
            }

            if (!ModelState.IsValid)
            {
                return BadRequest(ApiResponse<CustomerCartDto>.Fail("Invalid request payload."));
            }

            var result = await _cartService.UpdateQuantityAsync(customerUserId, id, request, cancellationToken);
            if (!result.Success)
            {
                if (result.Message.Contains("not found", StringComparison.OrdinalIgnoreCase))
                {
                    return NotFound(result);
                }
                return BadRequest(result);
            }

            return Ok(result);
        }

        /// <summary>
        /// Removes an individual item from the customer's cart by cart item ID.
        /// Returns 404 if the item does not exist or belongs to another customer.
        /// </summary>
        [HttpDelete("items/{id:long}")]
        [ProducesResponseType(typeof(ApiResponse<CustomerCartDto>), StatusCodes.Status200OK)]
        [ProducesResponseType(typeof(ApiResponse<CustomerCartDto>), StatusCodes.Status400BadRequest)]
        [ProducesResponseType(typeof(ApiResponse<CustomerCartDto>), StatusCodes.Status404NotFound)]
        [ProducesResponseType(StatusCodes.Status401Unauthorized)]
        [ProducesResponseType(StatusCodes.Status403Forbidden)]
        public async Task<IActionResult> RemoveItem(
            [FromRoute] long id,
            CancellationToken cancellationToken)
        {
            if (!TryGetAuthenticatedCustomerUserId(out long customerUserId))
            {
                return Unauthorized(ApiResponse<CustomerCartDto>.Fail("Invalid or missing customer authentication claim."));
            }

            if (id <= 0)
            {
                return BadRequest(ApiResponse<CustomerCartDto>.Fail("Invalid cart item ID."));
            }

            var result = await _cartService.RemoveItemAsync(customerUserId, id, cancellationToken);
            if (!result.Success)
            {
                return NotFound(result);
            }

            return Ok(result);
        }

        /// <summary>
        /// Clears all items from the customer's cart.
        /// </summary>
        [HttpDelete]
        [ProducesResponseType(typeof(ApiResponse<CustomerCartDto>), StatusCodes.Status200OK)]
        [ProducesResponseType(StatusCodes.Status401Unauthorized)]
        [ProducesResponseType(StatusCodes.Status403Forbidden)]
        public async Task<IActionResult> ClearCart(CancellationToken cancellationToken)
        {
            if (!TryGetAuthenticatedCustomerUserId(out long customerUserId))
            {
                return Unauthorized(ApiResponse<CustomerCartDto>.Fail("Invalid or missing customer authentication claim."));
            }

            var result = await _cartService.ClearCartAsync(customerUserId, cancellationToken);
            return Ok(result);
        }

        /// <summary>
        /// Executes checkout for the authenticated Customer. Reads cart items from the database,
        /// verifies stock availability, calculates prices server-side, verifies delivery address ownership,
        /// decrements inventory, creates order(s) transactionally, sends notifications, and clears the cart.
        /// </summary>
        [HttpPost("checkout")]
        [ProducesResponseType(typeof(ApiResponse<CustomerCheckoutResultDto>), StatusCodes.Status200OK)]
        [ProducesResponseType(typeof(ApiResponse<CustomerCheckoutResultDto>), StatusCodes.Status400BadRequest)]
        [ProducesResponseType(StatusCodes.Status401Unauthorized)]
        [ProducesResponseType(StatusCodes.Status403Forbidden)]
        public async Task<IActionResult> Checkout(
            [FromBody] CustomerCheckoutRequestDto? request,
            CancellationToken cancellationToken)
        {
            if (!TryGetAuthenticatedCustomerUserId(out long customerUserId))
            {
                return Unauthorized(ApiResponse<CustomerCheckoutResultDto>.Fail("Invalid or missing customer authentication claim."));
            }

            var checkoutRequest = request ?? new CustomerCheckoutRequestDto();
            bool hasVendorCart = await _dbContext.CustomerCartItems
                .AsNoTracking()
                .AnyAsync(c => c.CustomerUserId == customerUserId, cancellationToken);
            bool hasFarmerCart = await _dbContext.CustomerFarmerCartItems
                .AsNoTracking()
                .AnyAsync(c => c.CustomerUserId == customerUserId, cancellationToken);

            if (hasVendorCart && hasFarmerCart)
            {
                string normalizedTerms = checkoutRequest.PaymentTerms?.Trim() ?? string.Empty;
                if (!string.Equals(normalizedTerms, "COD", StringComparison.OrdinalIgnoreCase) &&
                    !string.Equals(normalizedTerms, "Cash on Delivery", StringComparison.OrdinalIgnoreCase))
                {
                    return BadRequest(ApiResponse<CustomerCheckoutResultDto>.Fail("Mixed cart (Farmer + Vendor) supports Cash on Delivery (COD) only."));
                }
            }

            var result = await _cartService.CheckoutAsync(customerUserId, checkoutRequest, cancellationToken);
            if (!result.Success)
            {
                return BadRequest(result);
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

