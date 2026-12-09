using System;
using System.Collections.Generic;

namespace AgriPurchaseBilling.Application.DTOs
{
    public sealed class CentralizedTransactionDto
    {
        public long Id { get; set; }
        public string TransactionId { get; set; } = string.Empty;
        public string SourceType { get; set; } = string.Empty;
        public string? OrderReference { get; set; }
        public string Direction { get; set; } = "Incoming"; // Incoming | Outgoing
        public string SenderRole { get; set; } = string.Empty;
        public long? SenderUserId { get; set; }
        public long? SenderEntityId { get; set; }
        public string SenderName { get; set; } = string.Empty;
        public string? SenderCode { get; set; }
        public string? SenderMobile { get; set; }
        public string ReceiverRole { get; set; } = string.Empty;
        public long? ReceiverUserId { get; set; }
        public long? ReceiverEntityId { get; set; }
        public string ReceiverName { get; set; } = string.Empty;
        public string? ReceiverCode { get; set; }
        public string? ReceiverMobile { get; set; }
        public string ProductName { get; set; } = string.Empty;
        public string Variety { get; set; } = "Standard";
        public decimal Quantity { get; set; }
        public string Unit { get; set; } = "Quintal";
        public decimal UnitPrice { get; set; }
        public decimal TotalAmount { get; set; }
        public decimal PaidAmount { get; set; }
        public decimal OutstandingAmount { get; set; }
        public string TransactionStatus { get; set; } = "Pending";
        public string PaymentStatus { get; set; } = "Pending";
        public string? OtpStatus { get; set; }
        public string? RejectionReason { get; set; }
        public DateTime TransactionDate { get; set; }
        public DateTime? DecisionAt { get; set; }
    }

    public sealed class CentralizedTransactionSummaryDto
    {
        public long TotalCount { get; set; }
        public long PendingCount { get; set; }
        public long AcceptedCount { get; set; }
        public long RejectedCount { get; set; }
        public long IncomingCount { get; set; }
        public long OutgoingCount { get; set; }
        public decimal TotalVolume { get; set; }
        public decimal TotalPaid { get; set; }
        public decimal TotalOutstanding { get; set; }
    }

    public sealed class CentralizedTransactionPageDto
    {
        public CentralizedTransactionSummaryDto Summary { get; set; } = new();
        public List<CentralizedTransactionDto> Items { get; set; } = new();
        public int Page { get; set; } = 1;
        public int PageSize { get; set; } = 50;
        public long TotalCount => Summary.TotalCount;
        public int TotalPages => PageSize > 0 ? (int)Math.Ceiling((double)TotalCount / PageSize) : 1;
    }

    public sealed class CentralizedTransactionQueryDto
    {
        public string? Direction { get; set; } = "All";
        public string? Search { get; set; }
        public string? TransactionStatus { get; set; } = "All";
        public string? PaymentStatus { get; set; } = "All";
        public string? SenderRole { get; set; } = "All";
        public string? ReceiverRole { get; set; } = "All";
        public string? Product { get; set; }
        public DateTime? FromDate { get; set; }
        public DateTime? ToDate { get; set; }
        public int Page { get; set; } = 1;
        public int PageSize { get; set; } = 50;
    }

    public sealed class UpsertCentralizedTransactionRequest
    {
        public string TransactionId { get; set; } = string.Empty;
        public string SourceType { get; set; } = "VendorPurchase";
        public string? OrderReference { get; set; }
        public string SenderRole { get; set; } = "Vendor";
        public long? SenderUserId { get; set; }
        public long? SenderEntityId { get; set; }
        public string SenderName { get; set; } = string.Empty;
        public string? SenderCode { get; set; }
        public string? SenderMobile { get; set; }
        public string ReceiverRole { get; set; } = "Middleman";
        public long? ReceiverUserId { get; set; }
        public long? ReceiverEntityId { get; set; }
        public string ReceiverName { get; set; } = string.Empty;
        public string? ReceiverCode { get; set; }
        public string? ReceiverMobile { get; set; }
        public string ProductName { get; set; } = string.Empty;
        public string Variety { get; set; } = "Standard";
        public decimal Quantity { get; set; }
        public string Unit { get; set; } = "Quintal";
        public decimal UnitPrice { get; set; }
        public decimal TotalAmount { get; set; }
        public decimal PaidAmount { get; set; }
        public decimal OutstandingAmount { get; set; }
        public string TransactionStatus { get; set; } = "Pending";
        public string PaymentStatus { get; set; } = "Pending";
        public string? OtpStatus { get; set; } = "Pending";
        public string? RejectionReason { get; set; }
        public DateTime? TransactionDate { get; set; }
        public DateTime? DecisionAt { get; set; }
    }
}
