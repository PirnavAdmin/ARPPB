using System;
using System.Collections.Generic;

namespace AgriPurchaseBilling.Application.DTOs
{
    public class SubmitOrderPaymentReferenceRequestDto
    {
        public string? PaymentMethod { get; set; }
        public string TransactionReference { get; set; } = string.Empty;
        public DateTime? TransactionDate { get; set; }

        /// <summary>
        /// Amount paid with this UTR. Optional: when omitted defaults to availableToPay
        /// (remaining balance minus active pending verification attempts).
        /// Send a value lower than availableToPay to record a partial payment.
        /// </summary>
        public decimal? Amount { get; set; }

        /// <summary>
        /// Optional client-generated idempotency key to prevent duplicate submissions
        /// caused by double-clicks or network retries.
        /// </summary>
        public string? ClientRequestId { get; set; }
    }

    public class SubmitOrderPaymentReferenceResponseDto
    {
        public string OrderId { get; set; } = string.Empty;
        public string PaymentMethod { get; set; } = string.Empty;
        public string PaymentStatus { get; set; } = "Pending Verification";
        public string TransactionReference { get; set; } = string.Empty;
        public DateTime TransactionDate { get; set; }
        public decimal AmountPaid { get; set; }
        public decimal RemainingBalance { get; set; }

        // Additive fields for remaining/partial payment UI (backward-compatible)
        public string? SellerType { get; set; }
        public long? SellerId { get; set; }
        public long? AttemptId { get; set; }
        public int? AttemptNumber { get; set; }
        public string? PaymentMode { get; set; }
        public decimal? SubmittedAmount { get; set; }
        public decimal? OrderTotal { get; set; }
        public decimal? VerifiedPaidAmount { get; set; }
        public decimal? PendingVerificationAmount { get; set; }
        public decimal? AvailableToPay { get; set; }
        public bool? CanMakePayment { get; set; }
        public bool? IsIdempotentReplay { get; set; }
    }

    public sealed class CustomerOrderPaymentsSummaryDto
    {
        public long OrderId { get; set; }
        public string OrderCode { get; set; } = string.Empty;
        public long SellerId { get; set; }
        public string SellerType { get; set; } = string.Empty;
        public string SellerName { get; set; } = string.Empty;
        public decimal OrderTotal { get; set; }
        public decimal VerifiedPaidAmount { get; set; }
        public decimal PendingVerificationAmount { get; set; }
        public decimal RemainingBalance { get; set; }
        public decimal AvailableToPay { get; set; }
        public string? PaymentMethod { get; set; }
        public string PaymentMode { get; set; } = "Full";
        public string PaymentStatus { get; set; } = "Unpaid";
        public bool CanMakePayment { get; set; }
        public string? PaymentRestrictionReason { get; set; }
        public List<CustomerPaymentAttemptDto> Attempts { get; set; } = new();
    }

    public sealed class CustomerPaymentAttemptDto
    {
        public long AttemptId { get; set; }
        public int AttemptNumber { get; set; }
        public decimal Amount { get; set; }
        public string PaymentMethod { get; set; } = string.Empty;
        public string? TransactionReference { get; set; }
        public DateTime? TransactionDate { get; set; }
        public DateTime SubmittedAt { get; set; }
        public string VerificationStatus { get; set; } = string.Empty;
        public DateTime? VerifiedAt { get; set; }
        public DateTime? RejectedAt { get; set; }
        public string? RejectionReason { get; set; }
        public string? AttemptSource { get; set; }
    }

    public sealed class CustomerOrderPaymentBatchSummaryDto
    {
        public string SellerType { get; set; } = string.Empty;
        public long SellerId { get; set; }
        public string OrderCode { get; set; } = string.Empty;
        public long? SaleId { get; set; }
        public long? CustomerFarmerOrderLinkId { get; set; }
        public string? PaymentMethod { get; set; }
        public string PaymentMode { get; set; } = "Full";
        public string PaymentStatus { get; set; } = "Unpaid";
        public decimal VerifiedPaidAmount { get; set; }
        public decimal PendingVerificationAmount { get; set; }
    }

    public sealed class CustomerPaymentSubmitResultDto
    {
        public SubmitOrderPaymentReferenceResponseDto Response { get; set; } = new();
        public long SellerUserId { get; set; }
        public string SellerName { get; set; } = string.Empty;
    }
}
