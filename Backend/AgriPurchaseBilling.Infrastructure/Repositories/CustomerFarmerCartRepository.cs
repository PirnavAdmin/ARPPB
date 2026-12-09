using System;
using System.Collections.Generic;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;
using AgriPurchaseBilling.Application.DTOs;
using AgriPurchaseBilling.Application.Interfaces;
using AgriPurchaseBilling.Domain.Entities;
using AgriPurchaseBilling.Infrastructure.Data;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Hosting;

namespace AgriPurchaseBilling.Infrastructure.Repositories
{
    public class CustomerFarmerCartRepository : ICustomerFarmerCartRepository
    {
        private readonly AppDbContext _context;
        private readonly IHostEnvironment _environment;

        public CustomerFarmerCartRepository(AppDbContext context, IHostEnvironment environment)
        {
            _context = context;
            _environment = environment;
        }

        public async Task<List<CommonCustomerCartItemDto>> GetFarmerCartItemsAsync(long customerUserId, CancellationToken cancellationToken = default)
        {
            var rows = await (
                from c in _context.CustomerFarmerCartItems.AsNoTracking()
                join crop in _context.FarmerCrops.AsNoTracking() on c.FarmerCropId equals crop.Id
                join farmer in _context.Farmers.AsNoTracking() on crop.FarmerId equals farmer.Id
                join user in _context.Users.AsNoTracking() on farmer.UserId equals user.Id
                where c.CustomerUserId == customerUserId
                orderby c.CreatedAt descending
                select new CommonCustomerCartItemDto
                {
                    SellerType = "Farmer",
                    ProductId = crop.Id,
                    ProductName = crop.CropName,
                    SellerId = farmer.Id,
                    SellerName = user.FullName,
                    Quantity = c.Quantity,
                    Unit = crop.Unit,
                    PricePerUnit = crop.ExpectedSellingPrice,
                    LineTotal = Math.Round(c.Quantity * crop.ExpectedSellingPrice, 2),
                    AvailableQuantity = crop.AvailableQuantity
                }
            ).ToListAsync(cancellationToken);

            return rows;
        }

        public async Task<FarmerCrop?> GetEligibleFarmerCropAsync(long farmerCropId, CancellationToken cancellationToken = default)
        {
            var crop = await (
                from fc in _context.FarmerCrops.AsNoTracking()
                join f in _context.Farmers.AsNoTracking() on fc.FarmerId equals f.Id
                join u in _context.Users.AsNoTracking() on f.UserId equals u.Id
                where fc.Id == farmerCropId
                   && u.Role == Domain.Enums.UserRole.Farmer
                   && u.IsActive
                   && fc.IsActive
                   && fc.AvailableQuantity > 0m
                   && fc.ExpectedSellingPrice > 0m
                select fc
            ).FirstOrDefaultAsync(cancellationToken);

            if (crop == null)
            {
                return null;
            }

            string name = (crop.CropName ?? string.Empty).Trim().ToLowerInvariant();
            string cat = (crop.CropCategory ?? string.Empty).Trim().ToLowerInvariant();
            string combined = $"{name} {(crop.CropVariety ?? string.Empty).ToLowerInvariant()} {(crop.CropDescription ?? string.Empty).ToLowerInvariant()}";

            if (string.IsNullOrWhiteSpace(name))
            {
                return null;
            }

            string[] excludedTerms =
            {
                "paddy", "cotton", "commercial", "seed", "fertilizer", "pesticide",
                "herbicide", "insecticide", "machinery", "tractor", "equipment",
                "implement", "tool", "fodder", "silage", "husk", "straw"
            };

            if (excludedTerms.Any(term => combined.Contains(term) || cat.Contains(term)))
            {
                return null;
            }

            return crop;
        }

        public async Task<CustomerFarmerCartItem?> GetCartItemAsync(long customerUserId, long farmerCropId, CancellationToken cancellationToken = default)
        {
            return await _context.CustomerFarmerCartItems
                .FirstOrDefaultAsync(c => c.CustomerUserId == customerUserId && c.FarmerCropId == farmerCropId, cancellationToken);
        }

        public async Task AddCartItemAsync(CustomerFarmerCartItem item, CancellationToken cancellationToken = default)
        {
            _context.CustomerFarmerCartItems.Add(item);
            await _context.SaveChangesAsync(cancellationToken);
        }

        public async Task UpdateCartItemAsync(CustomerFarmerCartItem item, CancellationToken cancellationToken = default)
        {
            _context.CustomerFarmerCartItems.Update(item);
            await _context.SaveChangesAsync(cancellationToken);
        }

        public async Task RemoveCartItemAsync(CustomerFarmerCartItem item, CancellationToken cancellationToken = default)
        {
            _context.CustomerFarmerCartItems.Remove(item);
            await _context.SaveChangesAsync(cancellationToken);
        }

        public async Task ClearFarmerCartAsync(long customerUserId, CancellationToken cancellationToken = default)
        {
            var items = await _context.CustomerFarmerCartItems
                .Where(c => c.CustomerUserId == customerUserId)
                .ToListAsync(cancellationToken);

            if (items.Count > 0)
            {
                _context.CustomerFarmerCartItems.RemoveRange(items);
                await _context.SaveChangesAsync(cancellationToken);
            }
        }

        public async Task<ApiResponse<object>> ExecuteFarmerCheckoutAsync(
            long customerUserId,
            CustomerCheckoutRequestDto? request = null,
            CancellationToken cancellationToken = default)
        {
            var cartItems = await _context.CustomerFarmerCartItems
                .Where(c => c.CustomerUserId == customerUserId)
                .OrderBy(c => c.CreatedAt)
                .ThenBy(c => c.Id)
                .ToListAsync(cancellationToken);

            if (cartItems.Count == 0)
            {
                return ApiResponse<object>.Fail("Your Farmer cart is empty.");
            }

            bool hasVendorCart = await _context.CustomerCartItems
                .AsNoTracking()
                .AnyAsync(c => c.CustomerUserId == customerUserId, cancellationToken);
            if (hasVendorCart)
            {
                string normalizedTerms = request?.PaymentTerms?.Trim() ?? string.Empty;
                if (!string.Equals(normalizedTerms, "COD", StringComparison.OrdinalIgnoreCase) &&
                    !string.Equals(normalizedTerms, "Cash on Delivery", StringComparison.OrdinalIgnoreCase))
                {
                    return ApiResponse<object>.Fail("Mixed cart (Farmer + Vendor) supports Cash on Delivery (COD) only.");
                }
            }

            var customerUser = await _context.Users
                .AsNoTracking()
                .FirstOrDefaultAsync(u => u.Id == customerUserId, cancellationToken);
            if (customerUser == null)
            {
                return ApiResponse<object>.Fail("Customer account not found.");
            }

            CustomerDeliveryAddressEntity? address = null;
            if (request?.DeliveryAddressId is > 0)
            {
                address = await _context.CustomerDeliveryAddresses
                    .AsNoTracking()
                    .FirstOrDefaultAsync(a => a.Id == request.DeliveryAddressId.Value && a.UserId == customerUserId, cancellationToken);
            }
            address ??= await _context.CustomerDeliveryAddresses
                .AsNoTracking()
                .Where(a => a.UserId == customerUserId)
                .OrderByDescending(a => a.IsDefault)
                .ThenByDescending(a => a.UpdatedAt)
                .FirstOrDefaultAsync(cancellationToken);

            if (address == null)
            {
                return ApiResponse<object>.Fail("Please select or add a delivery address before placing your order.");
            }

            string deliveryAddress = !string.IsNullOrWhiteSpace(request?.DeliveryAddress)
                ? request.DeliveryAddress.Trim()
                : string.Join(", ",
                    new[] { address.District, address.State, address.PinCode }
                        .Where(s => !string.IsNullOrWhiteSpace(s)));

            string buyerName = !string.IsNullOrWhiteSpace(customerUser.FullName) ? customerUser.FullName.Trim() : "Customer";
            string buyerMobile = !string.IsNullOrWhiteSpace(customerUser.Mobile) ? customerUser.Mobile.Trim() : "0000000000";

            if (_context.Database.CurrentTransaction != null)
            {
                return await ExecuteFarmerCheckoutCoreAsync(
                    customerUserId,
                    request,
                    cartItems,
                    buyerName,
                    buyerMobile,
                    deliveryAddress,
                    ownsTransaction: false,
                    cancellationToken);
            }

            var strategy = _context.Database.CreateExecutionStrategy();
            return await strategy.ExecuteAsync(async () =>
                await ExecuteFarmerCheckoutCoreAsync(
                    customerUserId,
                    request,
                    cartItems,
                    buyerName,
                    buyerMobile,
                    deliveryAddress,
                    ownsTransaction: true,
                    cancellationToken));
        }

        private async Task<ApiResponse<object>> ExecuteFarmerCheckoutCoreAsync(
            long customerUserId,
            CustomerCheckoutRequestDto? request,
            List<CustomerFarmerCartItem> cartItems,
            string buyerName,
            string buyerMobile,
            string deliveryAddress,
            bool ownsTransaction,
            CancellationToken cancellationToken)
        {
            var tx = ownsTransaction ? await _context.Database.BeginTransactionAsync(cancellationToken) : null;
            try
            {
            var ordersSummary = new List<object>();
            var otpConfirmations = new List<object>();

            foreach (var item in cartItems)
            {
                var cropInfo = await (
                    from fc in _context.FarmerCrops.AsNoTracking()
                    join f in _context.Farmers.AsNoTracking() on fc.FarmerId equals f.Id
                    join u in _context.Users.AsNoTracking() on f.UserId equals u.Id
                    where fc.Id == item.FarmerCropId
                    select new
                    {
                        Crop = fc,
                        FarmerName = !string.IsNullOrWhiteSpace(f.FarmName) ? f.FarmName! : u.FullName,
                        FarmerUserId = u.Id
                    }).FirstOrDefaultAsync(cancellationToken);

                if (cropInfo == null || !cropInfo.Crop.IsActive ||
                    (!string.Equals(cropInfo.Crop.Status, "Ready to Sell", StringComparison.OrdinalIgnoreCase) &&
                     !string.Equals(cropInfo.Crop.Status, "Low Stock", StringComparison.OrdinalIgnoreCase)) ||
                    cropInfo.Crop.ExpectedSellingPrice <= 0m)
                {
                    if (tx != null) await tx.RollbackAsync(cancellationToken);
                    return ApiResponse<object>.Fail($"Farmer product #{item.FarmerCropId} is no longer available for purchase.");
                }

                int updated = await _context.FarmerCrops
                    .Where(c => c.Id == item.FarmerCropId && c.IsActive && c.AvailableQuantity >= item.Quantity)
                    .ExecuteUpdateAsync(setters => setters
                        .SetProperty(c => c.AvailableQuantity, c => c.AvailableQuantity - item.Quantity)
                        .SetProperty(c => c.SoldQuantity, c => c.SoldQuantity + item.Quantity)
                        .SetProperty(c => c.UpdatedAt, DateTime.UtcNow),
                        cancellationToken);

                if (updated == 0)
                {
                    if (tx != null) await tx.RollbackAsync(cancellationToken);
                    return ApiResponse<object>.Fail($"Insufficient stock for {cropInfo.Crop.CropName}.");
                }

                string saleCode = $"FS-{DateTime.UtcNow:yyyyMMddHHmmss}-{Guid.NewGuid().ToString("N")[..6].ToUpperInvariant()}";
                string otp = System.Security.Cryptography.RandomNumberGenerator.GetInt32(100000, 1000000).ToString();
                decimal totalAmount = Math.Round(item.Quantity * cropInfo.Crop.ExpectedSellingPrice, 2);

                var sellProduct = new FarmerSellProduct
                {
                    SaleCode = saleCode,
                    FarmerId = cropInfo.Crop.FarmerId,
                    CropId = cropInfo.Crop.Id,
                    BuyerCategory = "Customer",
                    BuyerName = buyerName,
                    BuyerMobile = buyerMobile,
                    CropName = cropInfo.Crop.CropName,
                    CropVariety = cropInfo.Crop.CropVariety,
                    QualityGrade = cropInfo.Crop.QualityGrade,
                    SellingQuantity = item.Quantity,
                    Unit = cropInfo.Crop.Unit,
                    PricePerUnit = cropInfo.Crop.ExpectedSellingPrice,
                    TotalAmount = totalAmount,
                    PickupLocation = deliveryAddress,
                    ExpectedPickupDate = DateTime.UtcNow.AddDays(1),
                    Notes = request?.Notes,
                    Status = "Pending OTP Confirmation",
                    OtpCode = otp,
                    OtpStatus = "Pending",
                    OtpExpiresAt = DateTime.UtcNow.AddMinutes(10),
                    IsActive = true,
                    CreatedAt = DateTime.UtcNow,
                    UpdatedAt = DateTime.UtcNow
                };

                _context.FarmerSellProducts.Add(sellProduct);
                await _context.SaveChangesAsync(cancellationToken);

                _context.CustomerFarmerOrderLinks.Add(new CustomerFarmerOrderLink
                {
                    CustomerUserId = customerUserId,
                    FarmerSellProductId = sellProduct.Id,
                    OrderCode = saleCode,
                    CreatedAt = DateTime.UtcNow,
                    UpdatedAt = DateTime.UtcNow
                });

                _context.FarmerNotifications.Add(new FarmerNotification
                {
                    NotificationCode = $"FN-{DateTime.UtcNow:yyyyMMddHHmmss}-{Guid.NewGuid().ToString("N")[..6].ToUpperInvariant()}",
                    FarmerId = cropInfo.Crop.FarmerId,
                    Title = "New Customer Order",
                    Detail = $"Customer {buyerName} ordered {item.Quantity} {cropInfo.Crop.Unit} of {cropInfo.Crop.CropName} (Order {saleCode}).",
                    Type = "Order",
                    IsRead = false,
                    CreatedAt = DateTime.UtcNow
                });

                ordersSummary.Add(new
                {
                    id = sellProduct.Id,
                    orderId = saleCode,
                    sellerType = "Farmer",
                    sellerName = cropInfo.FarmerName,
                    totalAmount,
                    orderStatus = sellProduct.Status
                });

                otpConfirmations.Add(new
                {
                    orderId = saleCode,
                    sellerName = cropInfo.FarmerName,
                    demoOtpCode = _environment.IsDevelopment() ? otp : null,
                    expiresAt = sellProduct.OtpExpiresAt
                });
            }

            _context.CustomerFarmerCartItems.RemoveRange(cartItems);
            await _context.SaveChangesAsync(cancellationToken);
            if (tx != null) await tx.CommitAsync(cancellationToken);

            return ApiResponse<object>.Ok(
                new { orders = ordersSummary, otpConfirmations },
                "Farmer order placed successfully. Please verify OTP to confirm.");
            }
            finally
            {
                if (tx != null) await tx.DisposeAsync();
            }
        }
    }
}

