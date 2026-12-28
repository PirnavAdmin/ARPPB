using System;
using System.Collections.Generic;

namespace AgriPurchaseBilling.Application.DTOs
{
    public sealed class FarmerOrderPaymentDetailsDto
    {
        public long OrderId { get; set; }
        public string OrderCode { get; set; } = string.Empty;
        public decimal OrderTotal { get; set; }
        public decimal VerifiedPaidAmount { get; set; }
        public decimal PendingVerificationAmount { get; set; }
        public decimal RemainingBalance { get; set; }
        public decimal AvailableToPay { get; set; }
        public bool CanMakePayment { get; set; }
        public string PaymentMode { get; set; } = "Full";
        public string PaymentStatus { get; set; } = "Unpaid";
        public List<FarmerPaymentAttemptDto> Attempts { get; set; } = new();
    }

    public sealed class FarmerPaymentAttemptDto
    {
        public long AttemptId { get; set; }
        public int AttemptNumber { get; set; }
        public string PaymentMethod { get; set; } = string.Empty;
        public decimal Amount { get; set; }
        public string? UtrNumber { get; set; }
        public DateTime? TransactionDate { get; set; }
        public string VerificationStatus { get; set; } = string.Empty;
        public string? RejectionReason { get; set; }
        public DateTime SubmittedAt { get; set; }
        public DateTime? VerifiedAt { get; set; }
    }

    public sealed class FarmerVerifyPaymentRequestDto
    {
        /// <summary>
        /// "Accept" (default) or "Reject"
        /// </summary>
        public string? Action { get; set; }
        public string? Reason { get; set; }
    }
}
