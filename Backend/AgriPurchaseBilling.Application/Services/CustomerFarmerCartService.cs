using System;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;
using AgriPurchaseBilling.Application.DTOs;
using AgriPurchaseBilling.Application.Interfaces;
using AgriPurchaseBilling.Domain.Entities;

namespace AgriPurchaseBilling.Application.Services
{
    public class CustomerFarmerCartService : ICustomerFarmerCartService
    {
        private readonly ICustomerFarmerCartRepository _farmerCartRepository;

        public CustomerFarmerCartService(ICustomerFarmerCartRepository farmerCartRepository)
        {
            _farmerCartRepository = farmerCartRepository;
        }

        public async Task<ApiResponse<CommonCustomerCartResponseDto>> GetFarmerCartAsync(long customerUserId, CancellationToken cancellationToken = default)
        {
            var items = await _farmerCartRepository.GetFarmerCartItemsAsync(customerUserId, cancellationToken);
            var response = new CommonCustomerCartResponseDto
            {
                Items = items,
                TotalAmount = Math.Round(items.Sum(i => i.LineTotal), 2),
                TotalItems = items.Count
            };

            return ApiResponse<CommonCustomerCartResponseDto>.Ok(response, "Farmer cart retrieved successfully.");
        }

        public async Task<ApiResponse<CommonCustomerCartResponseDto>> AddFarmerCartItemAsync(long customerUserId, AddFarmerCartItemRequestDto request, CancellationToken cancellationToken = default)
        {
            if (request.Quantity <= 0)
            {
                return ApiResponse<CommonCustomerCartResponseDto>.Fail("Quantity must be greater than zero.");
            }

            var crop = await _farmerCartRepository.GetEligibleFarmerCropAsync(request.FarmerCropId, cancellationToken);
            if (crop == null)
            {
                return ApiResponse<CommonCustomerCartResponseDto>.Fail("Farmer product not found or unavailable.");
            }

            var existing = await _farmerCartRepository.GetCartItemAsync(customerUserId, request.FarmerCropId, cancellationToken);
            if (existing != null)
            {
                decimal newQuantity = existing.Quantity + request.Quantity;
                if (newQuantity > crop.AvailableQuantity)
                {
                    return ApiResponse<CommonCustomerCartResponseDto>.Fail($"Requested quantity ({newQuantity}) exceeds available stock ({crop.AvailableQuantity}).");
                }

                existing.Quantity = newQuantity;
                existing.UpdatedAt = DateTime.UtcNow;
                await _farmerCartRepository.UpdateCartItemAsync(existing, cancellationToken);
            }
            else
            {
                if (request.Quantity > crop.AvailableQuantity)
                {
                    return ApiResponse<CommonCustomerCartResponseDto>.Fail($"Requested quantity ({request.Quantity}) exceeds available stock ({crop.AvailableQuantity}).");
                }

                var newItem = new CustomerFarmerCartItem
                {
                    CustomerUserId = customerUserId,
                    FarmerCropId = request.FarmerCropId,
                    Quantity = request.Quantity,
                    CreatedAt = DateTime.UtcNow,
                    UpdatedAt = DateTime.UtcNow
                };
                await _farmerCartRepository.AddCartItemAsync(newItem, cancellationToken);
            }

            return await GetFarmerCartAsync(customerUserId, cancellationToken);
        }

        public async Task<ApiResponse<CommonCustomerCartResponseDto>> UpdateFarmerCartQuantityAsync(long customerUserId, long farmerCropId, UpdateFarmerCartQuantityRequestDto request, CancellationToken cancellationToken = default)
        {
            if (request.Quantity <= 0)
            {
                return ApiResponse<CommonCustomerCartResponseDto>.Fail("Quantity must be greater than zero.");
            }

            var existing = await _farmerCartRepository.GetCartItemAsync(customerUserId, farmerCropId, cancellationToken);
            if (existing == null)
            {
                return ApiResponse<CommonCustomerCartResponseDto>.Fail("Farmer cart item not found.");
            }

            var crop = await _farmerCartRepository.GetEligibleFarmerCropAsync(farmerCropId, cancellationToken);
            if (crop == null)
            {
                return ApiResponse<CommonCustomerCartResponseDto>.Fail("Farmer product is no longer available.");
            }

            if (request.Quantity > crop.AvailableQuantity)
            {
                return ApiResponse<CommonCustomerCartResponseDto>.Fail($"Requested quantity ({request.Quantity}) exceeds available stock ({crop.AvailableQuantity}).");
            }

            existing.Quantity = request.Quantity;
            existing.UpdatedAt = DateTime.UtcNow;
            await _farmerCartRepository.UpdateCartItemAsync(existing, cancellationToken);

            return await GetFarmerCartAsync(customerUserId, cancellationToken);
        }

        public async Task<ApiResponse<CommonCustomerCartResponseDto>> RemoveFarmerCartItemAsync(long customerUserId, long farmerCropId, CancellationToken cancellationToken = default)
        {
            var existing = await _farmerCartRepository.GetCartItemAsync(customerUserId, farmerCropId, cancellationToken);
            if (existing == null)
            {
                return ApiResponse<CommonCustomerCartResponseDto>.Fail("Farmer cart item not found.");
            }

            await _farmerCartRepository.RemoveCartItemAsync(existing, cancellationToken);
            return await GetFarmerCartAsync(customerUserId, cancellationToken);
        }

        public async Task<ApiResponse<CommonCustomerCartResponseDto>> ClearFarmerCartAsync(long customerUserId, CancellationToken cancellationToken = default)
        {
            await _farmerCartRepository.ClearFarmerCartAsync(customerUserId, cancellationToken);
            return await GetFarmerCartAsync(customerUserId, cancellationToken);
        }

        public Task<ApiResponse<object>> CheckoutFarmerCartAsync(long customerUserId, CancellationToken cancellationToken = default)
        {
            // Phase 2 Guard: Farmer checkout is intentionally disabled until FarmerSellProductService
            // transaction enlistment, DB price validation, and stock concurrency are confirmed.
            return Task.FromResult(ApiResponse<object>.Fail(
                "Farmer checkout is currently disabled pending Farmer developer transaction compatibility, DB price validation, and stock concurrency confirmation."));
        }
    }
}

