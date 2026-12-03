using System;

namespace AgriPurchaseBilling.Application.DTOs
{
    public class SubmitOrderPaymentReferenceRequestDto
    {
        public string? PaymentMethod { get; set; }
        public string TransactionReference { get; set; } = string.Empty;
        public DateTime? TransactionDate { get; set; }
    }

    public class SubmitOrderPaymentReferenceResponseDto
    {
        public string OrderId { get; set; } = string.Empty;
        public string PaymentMethod { get; set; } = string.Empty;
        public string PaymentStatus { get; set; } = "Pending Verification";
        public string TransactionReference { get; set; } = string.Empty;
        public DateTime TransactionDate { get; set; }
    }
}

