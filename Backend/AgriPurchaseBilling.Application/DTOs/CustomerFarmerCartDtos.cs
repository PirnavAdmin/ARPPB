using System.Collections.Generic;
using System.ComponentModel.DataAnnotations;

namespace AgriPurchaseBilling.Application.DTOs
{
    public class AddFarmerCartItemRequestDto
    {
        [Required]
        public long FarmerCropId { get; set; }

        [Range(0.01, 100000)]
        public decimal Quantity { get; set; } = 1.00m;
    }

    public class UpdateFarmerCartQuantityRequestDto
    {
        [Range(0.01, 100000)]
        public decimal Quantity { get; set; }
    }

    public class CommonCustomerCartItemDto
    {
        public string SellerType { get; set; } = "Farmer";
        public long ProductId { get; set; }
        public string ProductName { get; set; } = string.Empty;
        public long SellerId { get; set; }
        public string SellerName { get; set; } = string.Empty;
        public decimal Quantity { get; set; }
        public string Unit { get; set; } = string.Empty;
        public decimal PricePerUnit { get; set; }
        public decimal LineTotal { get; set; }
        public decimal AvailableQuantity { get; set; }
    }

    public class CommonCustomerCartResponseDto
    {
        public List<CommonCustomerCartItemDto> Items { get; set; } = new();
        public decimal TotalAmount { get; set; }
        public int TotalItems { get; set; }
    }
}

