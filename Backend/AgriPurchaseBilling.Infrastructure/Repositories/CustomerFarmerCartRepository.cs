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

namespace AgriPurchaseBilling.Infrastructure.Repositories
{
    public class CustomerFarmerCartRepository : ICustomerFarmerCartRepository
    {
        private readonly AppDbContext _context;

        public CustomerFarmerCartRepository(AppDbContext context)
        {
            _context = context;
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
    }
}

