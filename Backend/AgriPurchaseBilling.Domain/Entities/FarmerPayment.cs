using System;
using System.Collections.Generic;
using System.ComponentModel.DataAnnotations;
using System.ComponentModel.DataAnnotations.Schema;

namespace AgriPurchaseBilling.Domain.Entities
{
    [Table("farmer_payments")]
    public class FarmerPayment
    {
        [Key]
        [Column("id")]
        public long Id { get; set; }

        [Column("farmer_id")]
        public long FarmerId { get; set; }

        [Column("customer_id")]
        public long? CustomerId { get; set; }

        [Column("customer_order_id")]
        public long? CustomerOrderId { get; set; }

        [Column("farmer_order_id")]
        public long? FarmerOrderId { get; set; }

        [Column("customer_payment_id")]
        public long? CustomerPaymentId { get; set; }

        [Required]
        [MaxLength(64)]
        [Column("order_number")]
        public string OrderNumber { get; set; } = string.Empty;

        [Column("order_total", TypeName = "decimal(18,2)")]
        public decimal OrderTotal { get; set; }

        [Required]
        [MaxLength(20)]
        [Column("payment_mode")]
        public string PaymentMode { get; set; } = "Full";

        [Required]
        [MaxLength(30)]
        [Column("payment_type")]
        public string PaymentType { get; set; } = "UPI";

        [MaxLength(120)]
        [Column("latest_utr")]
        public string? LatestUtr { get; set; }

        [Column("verified_paid_amount", TypeName = "decimal(18,2)")]
        public decimal VerifiedPaidAmount { get; set; }

        [Column("pending_verification_amount", TypeName = "decimal(18,2)")]
        public decimal PendingVerificationAmount { get; set; }

        [Column("remaining_balance", TypeName = "decimal(18,2)")]
        public decimal RemainingBalance { get; set; }

        [Required]
        [MaxLength(30)]
        [Column("payment_status")]
        public string PaymentStatus { get; set; } = "Pending";

        [Required]
        [MaxLength(30)]
        [Column("verification_status")]
        public string VerificationStatus { get; set; } = "Pending";

        [Column("created_at")]
        public DateTime CreatedAt { get; set; } = DateTime.UtcNow;

        [Column("updated_at")]
        public DateTime UpdatedAt { get; set; } = DateTime.UtcNow;

        public ICollection<FarmerPaymentAttempt> Attempts { get; set; } = new List<FarmerPaymentAttempt>();
    }
}
