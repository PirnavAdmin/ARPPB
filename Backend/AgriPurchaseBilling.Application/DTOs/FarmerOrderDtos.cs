using System;
using System.Collections.Generic;
using System.ComponentModel.DataAnnotations;
using System.Text.Json.Serialization;

namespace AgriPurchaseBilling.Application.DTOs
{
    public class FarmerOrderQueryDto
    {
        public string OrderType { get; set; } = "All"; // All | Customer | Middleman | Vendor
        public string? Search { get; set; }
        public string? Status { get; set; }
        public string? OtpStatus { get; set; }
        public string? PaymentStatus { get; set; }
        public long? CustomerUserId { get; set; }
        public string? DatePreset { get; set; }
        public DateTime? From { get; set; }
        public DateTime? To { get; set; }
        public int Page { get; set; } = 1;
        public int PageSize { get; set; } = 20;
    }

    public class FarmerOrderSummaryDto
    {
        public int Total { get; set; }
        public int New { get; set; }
        public int Accepted { get; set; }
        public int Confirmed { get; set; }
        public int Processing { get; set; }
        public int Packed { get; set; }
        public int Shipped { get; set; }
        public int Delivered { get; set; }
        public int Completed { get; set; }
        public int Cancelled { get; set; }
        public int InFulfilmentAndTransit { get; set; }
    }

    public class FarmerOrderFilterOptionDto
    {
        public string Label { get; set; } = string.Empty;
        public string Value { get; set; } = string.Empty;
        public int? Count { get; set; }
    }

    public class FarmerOrderFiltersDto
    {
        public List<FarmerOrderFilterOptionDto> OrderCategories { get; set; } = new();
        public List<FarmerOrderFilterOptionDto> StatusTabs { get; set; } = new();
        public List<FarmerOrderFilterOptionDto> DateRanges { get; set; } = new();
        public List<FarmerOrderFilterOptionDto> Customers { get; set; } = new();
        public List<FarmerOrderFilterOptionDto> OtpStatuses { get; set; } = new();
        public List<FarmerOrderFilterOptionDto> PaymentStatuses { get; set; } = new();
    }

    public class FarmerOrderItemLineDto
    {
        public long CropId { get; set; }
        public string CropName { get; set; } = string.Empty;
        public string CropVariety { get; set; } = string.Empty;
        public string? QualityGrade { get; set; }
        public decimal Quantity { get; set; }
        public string Unit { get; set; } = "Quintals";
        public decimal UnitPrice { get; set; }
        public decimal LineTotal { get; set; }
    }

    public class FarmerOrderTimelineEventDto
    {
        public string Status { get; set; } = string.Empty;
        public string Label { get; set; } = string.Empty;
        public DateTime? Timestamp { get; set; }
        public string? Note { get; set; }
    }

    public class FarmerOrderDto
    {
        public long Id { get; set; }
        public string Source { get; set; } = string.Empty; // "Sale" | "SellOrder"
        public string OrderId { get; set; } = string.Empty;
        public string SalesId { get; set; } = string.Empty;
        public string OrderCategory { get; set; } = string.Empty; // Customer | Middleman | Vendor
        public long? BuyerUserId { get; set; }
        public string? BuyerCode { get; set; }
        public string BuyerName { get; set; } = string.Empty;
        public string? BuyerBusinessName { get; set; }
        public string BuyerMobile { get; set; } = string.Empty;
        public long CropId { get; set; }
        public string ProductName { get; set; } = string.Empty;
        public string CropVariety { get; set; } = string.Empty;
        public string? QualityGrade { get; set; }
        public decimal Quantity { get; set; }
        public string Unit { get; set; } = "Quintals";
        public decimal UnitPrice { get; set; }
        public decimal Subtotal { get; set; }
        public decimal FarmerPayable { get; set; }
        [JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)]
        public decimal? Discount { get; set; }
        [JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)]
        public decimal? Tax { get; set; }
        [JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)]
        public decimal? DeliveryCharges { get; set; }
        [JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)]
        public decimal? OtherCharges { get; set; }
        public decimal TotalAmount { get; set; }
        public decimal AmountReceived { get; set; }
        public DateTime OrderDate { get; set; }
        public DateTime? ExpectedDeliveryDate { get; set; }
        public string OtpStatus { get; set; } = "Pending";
        public string PaymentStatus { get; set; } = "Pending";
        public string? UtrNumber { get; set; }
        public string? PaymentMethod { get; set; }
        public string? PaymentMode { get; set; }
        public decimal VerifiedPaidAmount { get; set; }
        public decimal PendingVerificationAmount { get; set; }
        public decimal RemainingBalance { get; set; }
        public string OrderStatus { get; set; } = "New";
        public string? PickupLocation { get; set; }
        public string? BuyerBusinessLocation { get; set; }
        public decimal? BuyerLatitude { get; set; }
        public decimal? BuyerLongitude { get; set; }
        public string? CancellationReason { get; set; }
        public DateTime? DecisionAt { get; set; }
        public string StockAllocation { get; set; } = "Allocated";
        public List<FarmerOrderItemLineDto> Items { get; set; } = new();
        public List<FarmerOrderTimelineEventDto> Timeline { get; set; } = new();
    }

    public class FarmerOrderPagedResultDto
    {
        public int Total { get; set; }
        public int Page { get; set; }
        public int PageSize { get; set; }
        public List<FarmerOrderDto> Items { get; set; } = new();
    }

    public class FarmerOrderPrintDto
    {
        public string Title { get; set; } = "Farmer Orders Register";
        public string OrderType { get; set; } = "All";
        public DateTime GeneratedAt { get; set; } = DateTime.UtcNow;
        public FarmerOrderSummaryDto Summary { get; set; } = new();
        public List<FarmerOrderDto> Orders { get; set; } = new();
    }

    public class UpdateFarmerOrderStatusRequestDto
    {
        [Required(ErrorMessage = "Status is required.")]
        public required string Status { get; set; }
    }

    public class FarmerOrderReasonRequestDto
    {
        [Required(ErrorMessage = "Reason is required.")]
        [StringLength(500, MinimumLength = 3, ErrorMessage = "Reason must be between 3 and 500 characters.")]
        public required string Reason { get; set; }
    }
}
