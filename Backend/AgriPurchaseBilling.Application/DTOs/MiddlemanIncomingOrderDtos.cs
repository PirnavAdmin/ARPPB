using System;
using System.Collections.Generic;

namespace AgriPurchaseBilling.Application.DTOs
{
    public class MiddlemanIncomingOrderQueryDto
    {
        /// <summary>Optional status filter: Pending, Accepted, Rejected, or All.</summary>
        public string? Status { get; set; }

        /// <summary>Optional inclusive start date filter (order date >= startDate).</summary>
        public DateTime? StartDate { get; set; }

        /// <summary>Optional inclusive end date filter (order date &lt;= endDate end-of-day).</summary>
        public DateTime? EndDate { get; set; }

        /// <summary>Optional search term (order code, party name/code/mobile, product).</summary>
        public string? Search { get; set; }

        public int Page { get; set; } = 1;

        public int PageSize { get; set; } = 20;
    }

    public class RejectIncomingOrderRequestDto
    {
        public string RejectionReason { get; set; } = string.Empty;
    }

    public class MiddlemanIncomingOrderCountsDto
    {
        public long TotalCount { get; set; }
        public long PendingCount { get; set; }
        public long AcceptedCount { get; set; }
        public long RejectedCount { get; set; }
    }

    public class MiddlemanIncomingOrderPageDto<T>
    {
        public List<T> Items { get; set; } = new();
        public long TotalCount { get; set; }
        public long PendingCount { get; set; }
        public long AcceptedCount { get; set; }
        public long RejectedCount { get; set; }
        public int Page { get; set; } = 1;
        public int PageSize { get; set; } = 20;
        public int TotalPages { get; set; }
        public bool HasNextPage { get; set; }
        public bool HasPreviousPage { get; set; }
    }

    public class MiddlemanIncomingVendorOrderDto
    {
        public long OrderId { get; set; }
        public string OrderCode { get; set; } = string.Empty;
        public DateTime OrderDate { get; set; }
        public string OrderSource { get; set; } = "Vendor";
        public long VendorId { get; set; }
        public string VendorCode { get; set; } = string.Empty;
        public string VendorName { get; set; } = string.Empty;
        public string VendorMobile { get; set; } = string.Empty;
        public long? ProductId { get; set; }
        public string ProductName { get; set; } = string.Empty;
        public string? ProductDescription { get; set; }
        public decimal Quantity { get; set; }
        public string Unit { get; set; } = string.Empty;
        public decimal UnitPrice { get; set; }
        public decimal TotalAmount { get; set; }
        public decimal PaidAmount { get; set; }
        public decimal DueAmount { get; set; }
        public string PaymentStatus { get; set; } = string.Empty;
        public string? UtrNumber { get; set; }
        public string? TransactionReference { get; set; }
        public DateTime? TransactionDate { get; set; }
        public string OrderStatus { get; set; } = "Pending";
        public string? RejectionReason { get; set; }
        public DateTime? DecisionAt { get; set; }
        public long? DecisionByUserId { get; set; }
        public string? DecisionByName { get; set; }
    }

    public class MiddlemanIncomingVendorOrderDetailDto : MiddlemanIncomingVendorOrderDto
    {
        public string? VendorContactPerson { get; set; }
        public string? VendorEmail { get; set; }
        public string? BillNumber { get; set; }
        public string? DeliveryAddress { get; set; }
        public string? OtpStatus { get; set; }
        public string? OrderNotes { get; set; }
        public string? SupportingDocuments { get; set; }
        public DateTime CreatedAt { get; set; }
        public string? FulfilmentStatus { get; set; }
        public List<MiddlemanOrderTimelineEntryDto> Timeline { get; set; } = new();
    }

    public class MiddlemanIncomingCustomerOrderDto
    {
        public long OrderId { get; set; }
        public string OrderCode { get; set; } = string.Empty;
        public DateTime OrderDate { get; set; }
        public string OrderSource { get; set; } = "Customer";
        public long CustomerId { get; set; }
        public string CustomerCode { get; set; } = string.Empty;
        public string CustomerName { get; set; } = string.Empty;
        public string CustomerMobile { get; set; } = string.Empty;
        public long? ProductId { get; set; }
        public string ProductName { get; set; } = string.Empty;
        public string? ProductDescription { get; set; }
        public decimal Quantity { get; set; }
        public string Unit { get; set; } = string.Empty;
        public decimal UnitPrice { get; set; }
        public decimal TotalAmount { get; set; }
        public decimal PaidAmount { get; set; }
        public decimal DueAmount { get; set; }
        public string PaymentStatus { get; set; } = string.Empty;
        public string? UtrNumber { get; set; }
        public string? TransactionReference { get; set; }
        public DateTime? TransactionDate { get; set; }
        public string OrderStatus { get; set; } = "Pending";
        public string? RejectionReason { get; set; }
        public DateTime? DecisionAt { get; set; }
        public long? DecisionByUserId { get; set; }
        public string? DecisionByName { get; set; }
    }

    public class MiddlemanOrderTimelineEntryDto
    {
        public string Status { get; set; } = string.Empty;
        public string Timestamp { get; set; } = string.Empty;
        public string Note { get; set; } = string.Empty;
    }

    public class UpdateMiddlemanOrderFulfilmentStatusRequestDto
    {
        public string Status { get; set; } = string.Empty;
    }

    public class MiddlemanIncomingCustomerOrderDetailDto : MiddlemanIncomingCustomerOrderDto
    {
        public string? CustomerEmail { get; set; }
        public string? DeliveryAddress { get; set; }
        public string? PaymentMethod { get; set; }
        public string? OrderNotes { get; set; }
        public string? SupportingDocuments { get; set; }
        public DateTime CreatedAt { get; set; }
        public string? FulfilmentStatus { get; set; }
        public List<MiddlemanOrderTimelineEntryDto> Timeline { get; set; } = new();
    }

    public sealed class IncomingOrderOperationResult<T>
    {
        public int StatusCode { get; init; }
        public ApiResponse<T> Response { get; init; } = new();

        public static IncomingOrderOperationResult<T> Ok(T data, string message = "Success") =>
            new() { StatusCode = 200, Response = ApiResponse<T>.Ok(data, message) };

        public static IncomingOrderOperationResult<T> Fail(int statusCode, string message, List<string>? errors = null) =>
            new() { StatusCode = statusCode, Response = ApiResponse<T>.Fail(message, errors) };
    }
}
