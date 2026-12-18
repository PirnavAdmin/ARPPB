namespace AgriPurchaseBilling.Domain.Entities
{
    /// <summary>
    /// Customer-owned payment attempt history preserving every UTR submission, rejection,
    /// resubmission, and verification result.
    /// Maps to `customer_payment_attempts` (requires approved migration before runtime use).
    /// </summary>
    public class CustomerPaymentAttempt
    {
        public long Id { get; set; }

        public long CustomerPaymentId { get; set; }

        public string SellerType { get; set; } = string.Empty;

        public long SellerId { get; set; }

        public int AttemptNumber { get; set; }

        public string PaymentMethod { get; set; } = string.Empty;

        public decimal Amount { get; set; }

        public string? TransactionReference { get; set; }

        public DateTime? TransactionDate { get; set; }

        public string AttemptStatus { get; set; } = string.Empty;

        public string AttemptSource { get; set; } = "Checkout";

        public string? ClientRequestId { get; set; }

        public string? ActiveUtrKey { get; set; }

        public string? RejectionReason { get; set; }

        public DateTime SubmittedAt { get; set; }

        public long? ReviewedByUserId { get; set; }

        public DateTime? ReviewedAt { get; set; }

        // Navigation properties
        public CustomerPayment? CustomerPayment { get; set; }
    }
}

