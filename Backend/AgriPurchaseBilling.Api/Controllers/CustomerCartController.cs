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

            var profiles = await _dbContext.VendorProfiles
                .AsNoTracking()
                .Where(vp => (vp.VendorId.HasValue && parsedIds.Contains(vp.VendorId.Value)) || parsedIds.Contains(vp.Id))
                .Select(vp => new { vp.Id, vp.VendorId, vp.BusinessName })
                .ToListAsync(cancellationToken);

            var profileIds = profiles.Select(p => p.Id).Distinct().ToList();

            var bankAccounts = profileIds.Count == 0
                ? new List<AgriPurchaseBilling.Domain.Entities.VendorBankAccount>()
                : await _dbContext.VendorBankAccounts
                    .AsNoTracking()
                    .Where(b => profileIds.Contains(b.VendorProfileId))
                    .OrderByDescending(b => b.IsPrimary)
                    .ThenByDescending(b => b.UpdatedAt)
                    .ToListAsync(cancellationToken);

            var bankByProfileId = bankAccounts
                .GroupBy(b => b.VendorProfileId)
                .ToDictionary(g => g.Key, g => g.First());

            var vendors = new List<object>();
            foreach (var vid in parsedIds)
            {
                var profile = profiles.FirstOrDefault(p => p.VendorId == vid) ?? profiles.FirstOrDefault(p => p.Id == vid);
                if (profile == null) continue;

                bankByProfileId.TryGetValue(profile.Id, out var bank);
                string rawAcc = bank?.AccountNumber?.Trim() ?? string.Empty;
                string maskedAcc = rawAcc.Length > 4
                    ? new string('*', rawAcc.Length - 4) + rawAcc[^4..]
                    : rawAcc;

                vendors.Add(new
                {
                    vendorId = vid,
                    sellerName = profile.BusinessName ?? string.Empty,
                    upiId = (string?)null,
                    upiQrData = (string?)null,
                    bankDetails = bank == null
                        ? null
                        : new
                        {
                            accountHolderName = bank.AccountHolderName,
                            bankName = bank.BankName,
                            branchName = bank.BranchName,
                            accountNumber = maskedAcc,
                            maskedAccountNumber = maskedAcc,
                            ifscCode = bank.IfscCode,
                            isPrimary = bank.IsPrimary
                        }
                });
            }

            var farmers = new List<object>();
            if (parsedFarmerIds.Count > 0)
            {
                var farmerRows = await _dbContext.Farmers
                    .AsNoTracking()
                    .Include(f => f.User)
                    .Include(f => f.BankAccount)
                    .Where(f => parsedFarmerIds.Contains(f.Id))
                    .ToListAsync(cancellationToken);

                foreach (var fid in parsedFarmerIds)
                {
                    var f = farmerRows.FirstOrDefault(x => x.Id == fid);
                    if (f == null) continue;

                    var bank = f.BankAccount;
                    string sellerName = !string.IsNullOrWhiteSpace(f.FarmName)
                        ? f.FarmName.Trim()
                        : (f.User?.FullName?.Trim() ?? string.Empty);
                    string? upiId = string.IsNullOrWhiteSpace(bank?.UpiId) ? null : bank.UpiId.Trim();
                    string? upiQrData = upiId != null
                        ? $"upi://pay?pa={Uri.EscapeDataString(upiId)}&pn={Uri.EscapeDataString(sellerName)}&cu=INR"
                        : null;
                    string rawAcc = bank?.AccountNumber?.Trim() ?? string.Empty;
                    string maskedAcc = rawAcc.Length > 4
                        ? new string('*', rawAcc.Length - 4) + rawAcc[^4..]
                        : rawAcc;

                    farmers.Add(new
                    {
                        farmerId = f.Id,
                        sellerName,
                        upiId,
                        upiQrData,
                        bankDetails = (bank == null || string.IsNullOrWhiteSpace(rawAcc))
                            ? null
                            : new
                            {
                                accountHolderName = bank.AccountHolderName,
                                bankName = bank.BankName,
                                branchName = bank.BranchName,
                                accountNumber = rawAcc,
                                fullAccountNumber = rawAcc,
                                maskedAccountNumber = maskedAcc,
                                ifscCode = bank.IfscCode,
                                isPrimary = true
                            }
                    });
                }
            }

            var middlemen = new List<object>();
            if (parsedMiddlemanIds.Count > 0)
            {
                var mmProfiles = await _dbContext.MiddlemanProfiles
                    .AsNoTracking()
                    .Where(mp => parsedMiddlemanIds.Contains(mp.UserId) || parsedMiddlemanIds.Contains(mp.Id))
                    .ToListAsync(cancellationToken);

                foreach (var mid in parsedMiddlemanIds)
                {
                    var mp = mmProfiles.FirstOrDefault(x => x.UserId == mid) ?? mmProfiles.FirstOrDefault(x => x.Id == mid);
                    if (mp == null) continue;

                    string sellerName = !string.IsNullOrWhiteSpace(mp.RegisteredBusinessName)
                        ? mp.RegisteredBusinessName.Trim()
                        : (mp.OwnerName?.Trim() ?? $"Middleman #{mid}");
                    string rawAcc = mp.AccountNumber?.Trim() ?? string.Empty;
                    string maskedAcc = rawAcc.Length > 4
                        ? new string('*', rawAcc.Length - 4) + rawAcc[^4..]
                        : rawAcc;

                    middlemen.Add(new
                    {
                        middlemanId = mid,
                        sellerName,
                        upiId = (string?)null,
                        upiQrData = (string?)null,
                        bankDetails = string.IsNullOrWhiteSpace(rawAcc)
                            ? null
                            : new
                            {
                                accountHolderName = !string.IsNullOrWhiteSpace(mp.AccountHolderName) ? mp.AccountHolderName : sellerName,
                                bankName = mp.BankName ?? string.Empty,
                                branchName = mp.BranchName ?? string.Empty,
                                accountNumber = rawAcc,
                                fullAccountNumber = rawAcc,
                                maskedAccountNumber = maskedAcc,
                                ifscCode = mp.IfscCode ?? string.Empty,
                                isPrimary = true
                            }
                    });
                }
            }

            return Ok(ApiResponse<object>.Ok(new { vendors, farmers, middlemen }, "Seller payment options retrieved."));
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

