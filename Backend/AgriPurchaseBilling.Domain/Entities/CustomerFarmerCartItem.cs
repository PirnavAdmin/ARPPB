namespace AgriPurchaseBilling.Domain.Entities
{
    /// <summary>
    /// Represents an individual Farmer direct-consumption crop item in a customer's active shopping cart,
    /// strictly scoped to the authenticated Customer (Users.Id).
    /// Maps to the Customer-owned `customer_farmer_cart_items` table (requires approved migration before runtime use).
    /// </summary>
    public class CustomerFarmerCartItem
    {
        public long Id { get; set; }

        /// <summary>
        /// Foreign key referencing the authenticated customer's user account (Users.Id).
        /// </summary>
        public long CustomerUserId { get; set; }

        /// <summary>
        /// Foreign key referencing the Farmer crop catalog (farmer_crops.id).
        /// </summary>
        public long FarmerCropId { get; set; }

        /// <summary>
        /// Requested quantity in crop units. Must be greater than zero.
        /// </summary>
        public decimal Quantity { get; set; } = 1.00m;

        public DateTime CreatedAt { get; set; }

        public DateTime UpdatedAt { get; set; }

        // Navigation properties
        public User? CustomerUser { get; set; }

        public FarmerCrop? FarmerCrop { get; set; }
    }
}

