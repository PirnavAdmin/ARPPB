using System;

namespace AgriPurchaseBilling.Application.DTOs
{
    public class SubmitOrderPaymentReferenceRequestDto
    {
        public string? PaymentMethod { get; set; }
        public string TransactionReference { get; set; } = string.Empty;
        public DateTime? TransactionDate { get; set; }

        /// <summary>
        /// Amount paid with this UTR. Optional: when omitted nothing is added to the received amount.
        /// Send a value lower than the outstanding balance to record a partial payment.
        /// </summary>
        public decimal? Amount { get; set; }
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
    }
}

