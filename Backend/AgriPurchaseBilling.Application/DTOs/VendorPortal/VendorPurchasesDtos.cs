using System;
using System.Collections.Generic;
using System.ComponentModel.DataAnnotations;

namespace AgriPurchaseBilling.Application.DTOs.VendorPortal
{
    public sealed class VendorPurchasesSummaryDto
    {
        public long TotalPurchases { get; set; }
        public long FarmerPurchaseCount { get; set; }
        public decimal FarmerPurchaseQuantity { get; set; }
        public decimal FarmerPurchaseAmount { get; set; }
        public decimal FarmerDueAmount { get; set; }

        public long MiddlemanPurchaseCount { get; set; }
        public decimal MiddlemanPurchaseQuantity { get; set; }
        public decimal MiddlemanPurchaseAmount { get; set; }
        public decimal MiddlemanDueAmount { get; set; }

        public decimal TotalQuantityProcured => FarmerPurchaseQuantity + MiddlemanPurchaseQuantity;
        public decimal TotalPurchaseAmount => FarmerPurchaseAmount + MiddlemanPurchaseAmount;
        public decimal TotalDueAmount => FarmerDueAmount + MiddlemanDueAmount;
    }

    public sealed class VendorPurchaseItemDto
    {
        public long Id { get; set; }
        public string PurchaseCode { get; set; } = string.Empty;
        public string SupplierCategory { get; set; } = "Farmer"; // "Farmer" or "Middleman"
        public long SupplierId { get; set; }
        public string SupplierCode { get; set; } = string.Empty;
        public string SupplierName { get; set; } = string.Empty;
        public string SupplierBusinessName { get; set; } = string.Empty;
        public string MobileNumber { get; set; } = string.Empty;
        public string Email { get; set; } = string.Empty;
        public string Gstin { get; set; } = string.Empty;
        public string VillageOrMarket { get; set; } = string.Empty;
        public string District { get; set; } = string.Empty;
        public string State { get; set; } = string.Empty;
        public string BillNumber { get; set; } = string.Empty;
        public string CropName { get; set; } = string.Empty;
        public string CropVariety { get; set; } = string.Empty;
        public decimal Quantity { get; set; }
        public string Unit { get; set; } = "Quintal";
        public decimal RatePerUnit { get; set; }
        public decimal ItemsSubtotal { get; set; }
        public decimal AdditionalCharges { get; set; }
        public decimal TotalProcurementCost { get; set; }
        public string? ChargesJson { get; set; }
        public decimal TotalAmount { get; set; }
        public decimal DueAmount { get; set; }
        public decimal PaidAmount { get; set; }
        public string PaymentStatus { get; set; } = "Pending";
        public string OrderStatus { get; set; } = "Pending";
        public string? RejectionReason { get; set; }
        public DateTime? DecisionAt { get; set; }
        public DateTime PurchaseDate { get; set; }
        public DateTime CreatedAt { get; set; }
        public long? OtpConfirmationId { get; set; }
        public string? OtpConfirmationCode { get; set; }
        public string? OtpStatus { get; set; }
    }

    public sealed class PurchasesQuery
    {
        public string? SupplierCategory { get; set; } = "All"; // All, Farmer, Middleman
        public string? PaymentStatus { get; set; } = "All"; // All, Pending, Paid, Partial
        public string? Crop { get; set; }
        public string? Search { get; set; }
        public DateTime? FromDate { get; set; }
        public DateTime? ToDate { get; set; }
        public int Page { get; set; } = 1;
        public int PageSize { get; set; } = 200;
    }

    public sealed class VendorPurchaseChargeAllocationRequest
    {
        public string? ExpenseType { get; set; }
        public string? RecipientName { get; set; }
        public decimal Amount { get; set; }
        public string? PaymentStatus { get; set; }
        public string? PaymentMode { get; set; }
    }

    public sealed class CreateVendorPurchaseRequest
    {
        [Required]
        public string SupplierCategory { get; set; } = "Farmer"; // Farmer or Middleman

        [Required]
        public long SupplierId { get; set; }

        public string? PurchaseCode { get; set; }
        public string? BillNumber { get; set; }

        [Required]
        public string CropName { get; set; } = string.Empty;

        public string CropVariety { get; set; } = "Standard";

        [Range(0.01, double.MaxValue, ErrorMessage = "Quantity must be greater than zero.")]
        public decimal Quantity { get; set; }

        public string Unit { get; set; } = "Quintal";

        [Range(0.01, double.MaxValue, ErrorMessage = "Rate per unit must be greater than zero.")]
        public decimal RatePerUnit { get; set; }

        public decimal TotalAmount { get; set; }
        public decimal? DueAmount { get; set; }
        public string PaymentStatus { get; set; } = "Pending";
        public string? FarmerPaymentMode { get; set; }
        public decimal? AdditionalCharges { get; set; }
        public List<VendorPurchaseChargeAllocationRequest>? ChargeAllocations { get; set; }
        public DateTime? PurchaseDate { get; set; }
    }

    public sealed class UpdateVendorPurchaseStatusRequest
    {
        public string? PaymentStatus { get; set; }
        public decimal? DueAmount { get; set; }
    }

    public sealed class PurchaseTransportDto
    {
        public long Id { get; set; }
        public long PurchaseId { get; set; }
        public string? PurchaseCode { get; set; }
        public string TransporterName { get; set; } = string.Empty;
        public string VehicleNumber { get; set; } = string.Empty;
        public string DriverName { get; set; } = string.Empty;
        public string DriverContact { get; set; } = string.Empty;
        public string LrNumber { get; set; } = string.Empty;
        public string DispatchDate { get; set; } = string.Empty;
        public string ExpectedDeliveryDate { get; set; } = string.Empty;
        public decimal TransportCharges { get; set; }
        public string? Notes { get; set; }
        public string ShipmentStatus { get; set; } = string.Empty;
        public DateTime? DispatchedAt { get; set; }
        public DateTime? DeliveredAt { get; set; }
        public string TrackingStatus { get; set; } = string.Empty;
        public string? TrackingSessionId { get; set; }
        public DateTime? TrackingStartedAt { get; set; }
        public DateTime? TrackingPausedAt { get; set; }
        public DateTime? TrackingStoppedAt { get; set; }
        public decimal? LastLatitude { get; set; }
        public decimal? LastLongitude { get; set; }
        public DateTime? LastLocationAt { get; set; }
        public string? ReceivingRemarks { get; set; }
    }

    public sealed class PurchaseTrackingPointDto
    {
        public decimal Latitude { get; set; }
        public decimal Longitude { get; set; }
        public DateTime RecordedAt { get; set; }
    }

    public sealed class PurchaseTransportTrackingResponseDto
    {
        public PurchaseTransportDto Transport { get; set; } = new();
        public List<PurchaseTrackingPointDto> Points { get; set; } = new();
    }

    public sealed class ConfirmGoodsReceiptRequest
    {
        public string? Remarks { get; set; }
    }

    public sealed class ConfirmGoodsReceiptResultDto
    {
        public long PurchaseId { get; set; }
        public string ShipmentStatus { get; set; } = string.Empty;
        public string TrackingStatus { get; set; } = string.Empty;
        public DateTime? DeliveredAt { get; set; }
        public string? ReceivingRemarks { get; set; }
    }
}
