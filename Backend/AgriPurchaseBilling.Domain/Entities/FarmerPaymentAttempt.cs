using System;
using System.ComponentModel.DataAnnotations;
using System.ComponentModel.DataAnnotations.Schema;

namespace AgriPurchaseBilling.Domain.Entities
{
    [Table("farmer_payment_attempts")]
    public class FarmerPaymentAttempt
    {
        [Key]
        [Column("id")]
        public long Id { get; set; }

        [Column("farmer_payment_id")]
        public long FarmerPaymentId { get; set; }

        [Column("customer_payment_attempt_id")]
        public long? CustomerPaymentAttemptId { get; set; }

        [Column("farmer_id")]
        public long FarmerId { get; set; }

        [Column("customer_id")]
        public long? CustomerId { get; set; }

        [Column("customer_order_id")]
        public long? CustomerOrderId { get; set; }

        [MaxLength(120)]
        [Column("transaction_reference_number")]
        public string? TransactionReferenceNumber { get; set; }

        [MaxLength(120)]
        [Column("utr_number")]
        public string? UtrNumber { get; set; }

        [Column("payment_amount", TypeName = "decimal(18,2)")]
        public decimal PaymentAmount { get; set; }

        [Required]
        [MaxLength(30)]
        [Column("payment_mode")]
        public string PaymentMode { get; set; } = "UPI";

        [Required]
        [MaxLength(30)]
        [Column("verification_status")]
        public string VerificationStatus { get; set; } = "Pending Verification";

        [Column("submitted_at")]
        public DateTime SubmittedAt { get; set; } = DateTime.UtcNow;

        [Column("verified_at")]
        public DateTime? VerifiedAt { get; set; }

        [Column("verified_by")]
        public long? VerifiedBy { get; set; }

        [Column("rejected_at")]
        public DateTime? RejectedAt { get; set; }

        [MaxLength(500)]
        [Column("rejection_reason")]
        public string? RejectionReason { get; set; }

        [Column("created_at")]
        public DateTime CreatedAt { get; set; } = DateTime.UtcNow;

        [Column("updated_at")]
        public DateTime UpdatedAt { get; set; } = DateTime.UtcNow;

        [ForeignKey(nameof(FarmerPaymentId))]
        public FarmerPayment? FarmerPayment { get; set; }
    }
}
