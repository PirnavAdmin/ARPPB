namespace AgriPurchaseBilling.Domain.Entities
{
    /// <summary>
    /// Customer-owned mapping table linking a Customer user and order code to a Farmer sell product
    /// (and optionally a Farmer my_sale record once OTP-confirmed).
    /// Maps to `customer_farmer_order_links` (requires approved migration before runtime use).
    /// </summary>
    public class CustomerFarmerOrderLink
    {
        public long Id { get; set; }

        public long CustomerUserId { get; set; }

        public long FarmerSellProductId { get; set; }

        public long? FarmerMySaleId { get; set; }

        public string OrderCode { get; set; } = string.Empty;

        public DateTime CreatedAt { get; set; }

        public DateTime UpdatedAt { get; set; }

        // Navigation properties
        public User? CustomerUser { get; set; }

        public FarmerSellProduct? FarmerSellProduct { get; set; }

        public FarmerMySale? FarmerMySale { get; set; }
    }
}

