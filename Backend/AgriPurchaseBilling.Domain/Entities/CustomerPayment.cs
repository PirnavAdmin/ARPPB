namespace AgriPurchaseBilling.Domain.Entities
{
    /// <summary>
    /// Customer-owned current payment summary per (seller_type, order_code).
    /// Maps to `customer_payments` (requires approved migration before runtime use).
    /// </summary>
    public class CustomerPayment
    {
        public long Id { get; set; }

        public long? CustomerFarmerOrderLinkId { get; set; }

        public string SellerType { get; set; } = string.Empty;

        public long SellerId { get; set; }

        public string OrderCode { get; set; } = string.Empty;

        public long? SaleId { get; set; }

        public long CustomerUserId { get; set; }

        public string PaymentMethod { get; set; } = string.Empty;

        public string PaymentMode { get; set; } = "Full";

        public string PaymentStatus { get; set; } = string.Empty;

        public decimal Amount { get; set; }

        public decimal LegacyConfirmedBaseline { get; set; }

        public int? BaselineCutoffAttemptId { get; set; }

        public string? LatestTransactionReference { get; set; }

        public DateTime? LatestTransactionDate { get; set; }

        public string? RejectionReason { get; set; }

        public long? VerifiedByUserId { get; set; }

        public DateTime? VerifiedAt { get; set; }

        public DateTime CreatedAt { get; set; }

        public DateTime UpdatedAt { get; set; }

        // Navigation properties
        public CustomerFarmerOrderLink? CustomerFarmerOrderLink { get; set; }

        public User? CustomerUser { get; set; }
    }
}

