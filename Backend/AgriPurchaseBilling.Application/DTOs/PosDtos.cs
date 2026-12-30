namespace AgriPurchaseBilling.Application.DTOs
{
    public sealed class PosSessionDto
    {
        public bool Authorized { get; set; }
        public string SessionState { get; set; } = "READY";
        public string OwnerType { get; set; } = "Vendor";
        public long UserId { get; set; }
        public string CashierName { get; set; } = string.Empty;
        public long VendorId { get; set; }
        public long? StoreId { get; set; }
        public string PosRole { get; set; } = string.Empty;
        public string BusinessName { get; set; } = string.Empty;
        public string? Gstin { get; set; }
        public string? BusinessAddress { get; set; }
        public string? Phone { get; set; }
        public string? UpiId { get; set; }
        public string? BankName { get; set; }
        public string? AccountHolderName { get; set; }
        public string? AccountNumber { get; set; }
        public string? IfscCode { get; set; }
        public List<PosStoreDto> Stores { get; set; } = new();
    }

    public sealed class PosCreateStoreRequestDto
    {
        public string StoreName { get; set; } = string.Empty;
        public string? BusinessName { get; set; }
        public string OwnerName { get; set; } = string.Empty;
        public string BusinessType { get; set; } = "Retail Store";
        public string Mobile { get; set; } = string.Empty;
        public string? Email { get; set; }
        public string? Gstin { get; set; }
        public string? BusinessRegNo { get; set; }
        public string? Address { get; set; }
        public string City { get; set; } = string.Empty;
        public string? District { get; set; }
        public string State { get; set; } = string.Empty;
        public string Pincode { get; set; } = string.Empty;
        public string Country { get; set; } = "India";
        public string InvoicePrefix { get; set; } = "POS";
        public string ReceiptSize { get; set; } = "80mm";
        public string TaxMode { get; set; } = "Inclusive";
        public string? UpiId { get; set; }
    }

    public sealed class PosCreateStoreResultDto
    {
        public long StoreId { get; set; }
        public string StoreCode { get; set; } = string.Empty;
        public string StoreName { get; set; } = string.Empty;
    }

    public sealed class PosPendingPricingDto
    {
        public long Id { get; set; }
        public long StoreId { get; set; }
        public string SourceType { get; set; } = "ARPPB_FARMER";
        public string? SourceOrderId { get; set; }
        public string? SellerName { get; set; }
        public string ProductName { get; set; } = string.Empty;
        public string? Category { get; set; }
        public string Unit { get; set; } = "Kg";
        public decimal ReceivedQty { get; set; }
        public decimal PurchasePrice { get; set; }
        public decimal Mrp { get; set; }
        public decimal SellingPrice { get; set; }
        public decimal GstPercentage { get; set; }
        public string? Barcode { get; set; }
        public string? ImageUrl { get; set; }
        public string Status { get; set; } = "Pending Pricing";
        public DateTime? DeliveryDate { get; set; }
    }

    public sealed class PosPendingPricingSummaryDto
    {
        public int PendingProducts { get; set; }
        public decimal PendingPurchaseValue { get; set; }
        public int ReceivedToday { get; set; }
        public int ReadyToActivate { get; set; }
    }

    public sealed class PosActivatePendingPricingRequestDto
    {
        public decimal SellingPrice { get; set; }
        public decimal Mrp { get; set; }
        public decimal GstPercentage { get; set; }
        public string? Barcode { get; set; }
        public string? Category { get; set; }
        public string? Sku { get; set; }
    }

    public sealed class PosRetailProductDto
    {
        public long Id { get; set; }
        public long StoreId { get; set; }
        public string SourceType { get; set; } = "MANUAL";
        public string Sku { get; set; } = string.Empty;
        public string? Barcode { get; set; }
        public string ProductName { get; set; } = string.Empty;
        public string? Brand { get; set; }
        public string? Category { get; set; }
        public string Unit { get; set; } = "Kg";
        public decimal PurchasePrice { get; set; }
        public decimal Mrp { get; set; }
        public decimal SellingPrice { get; set; }
        public decimal GstPercentage { get; set; }
        public decimal PhysicalStock { get; set; }
        public decimal PendingPricingStock { get; set; }
        public decimal AvailableStock { get; set; }
        public decimal MinStock { get; set; }
        public string? SupplierName { get; set; }
        public string? BatchNumber { get; set; }
        public DateTime? ExpiryDate { get; set; }
        public string? ImageUrl { get; set; }
        public string Status { get; set; } = "Active";
    }

    public sealed class PosCreateRetailProductRequestDto
    {
        public string ProductName { get; set; } = string.Empty;
        public string? Brand { get; set; }
        public string? Category { get; set; }
        public string? Sku { get; set; }
        public string? Barcode { get; set; }
        public string Unit { get; set; } = "Kg";
        public decimal PurchasePrice { get; set; }
        public decimal Mrp { get; set; }
        public decimal SellingPrice { get; set; }
        public decimal GstPercentage { get; set; }
        public decimal OpeningStock { get; set; }
        public decimal MinStock { get; set; } = 5;
        public string? SupplierName { get; set; }
        public string? BatchNumber { get; set; }
        public DateTime? ExpiryDate { get; set; }
        public string? ImageUrl { get; set; }
        public bool ActivateImmediately { get; set; } = true;
    }

    public sealed class PosStoreDto
    {
        public long Id { get; set; }
        public long VendorId { get; set; }
        public string StoreCode { get; set; } = string.Empty;
        public string StoreName { get; set; } = string.Empty;
        public string? Address { get; set; }
        public string? Phone { get; set; }
        public string? Gstin { get; set; }
        public bool IsDefault { get; set; }
    }

    public sealed class PosCategoryDto
    {
        public string Category { get; set; } = string.Empty;
        public int ProductCount { get; set; }
    }

    public sealed class PosProductDto
    {
        public long Id { get; set; }
        public string Sku { get; set; } = string.Empty;
        public string? Barcode { get; set; }
        public string Name { get; set; } = string.Empty;
        public string Category { get; set; } = string.Empty;
        public string? BrandName { get; set; }
        public string Unit { get; set; } = string.Empty;
        public decimal AvailableStock { get; set; }
        public decimal SellingPrice { get; set; }
        public string? ImageUrl { get; set; }
        public string Status { get; set; } = string.Empty;
    }

    public sealed class PosPagedResultDto<T>
    {
        public List<T> Items { get; set; } = new();
        public int Page { get; set; }
        public int PageSize { get; set; }
        public int TotalCount { get; set; }
        public int TotalPages { get; set; }
    }

    public sealed class PosCustomerDto
    {
        public long Id { get; set; }
        public long VendorId { get; set; }
        public long? LinkedUserId { get; set; }
        public string CustomerName { get; set; } = string.Empty;
        public string Mobile { get; set; } = string.Empty;
        public string? Email { get; set; }
        public string? Address { get; set; }
        public string? Gstin { get; set; }
        public bool IsWalkIn { get; set; }
        public DateTime CreatedAt { get; set; }
    }

    public sealed class PosCreateCustomerRequestDto
    {
        public string CustomerName { get; set; } = string.Empty;
        public string Mobile { get; set; } = string.Empty;
        public string? Email { get; set; }
        public string? Address { get; set; }
        public string? Gstin { get; set; }
    }

    public sealed class PosCheckoutItemRequestDto
    {
        public long ProductId { get; set; }
        public decimal Quantity { get; set; }
        public decimal DiscountAmount { get; set; }
        public decimal TaxRate { get; set; }
    }

    public sealed class PosCheckoutRequestDto
    {
        public long? StoreId { get; set; }
        public long? PosCustomerId { get; set; }
        public string? CustomerName { get; set; }
        public string? CustomerMobile { get; set; }
        public string PaymentMethod { get; set; } = "Cash"; // Cash, UPI, BankTransfer, Card
        public decimal PaymentAmount { get; set; }
        public decimal ReceivedAmount { get; set; }
        public decimal DiscountAmount { get; set; }
        public decimal AdditionalCharges { get; set; }
        public string? TransactionReference { get; set; }
        public string? Notes { get; set; }
        public string? IdempotencyKey { get; set; }
        public List<PosCheckoutItemRequestDto> Items { get; set; } = new();
    }

    public sealed class PosOrderItemDto
    {
        public long Id { get; set; }
        public long ProductId { get; set; }
        public string ProductCode { get; set; } = string.Empty;
        public string ProductName { get; set; } = string.Empty;
        public string? Category { get; set; }
        public string Unit { get; set; } = string.Empty;
        public decimal Quantity { get; set; }
        public decimal ReturnedQuantity { get; set; }
        public decimal UnitPrice { get; set; }
        public decimal DiscountAmount { get; set; }
        public decimal TaxRate { get; set; }
        public decimal TaxAmount { get; set; }
        public decimal LineTotal { get; set; }
    }

    public sealed class PosPaymentDto
    {
        public long Id { get; set; }
        public long PosOrderId { get; set; }
        public string PaymentMethod { get; set; } = string.Empty;
        public decimal Amount { get; set; }
        public decimal ReceivedAmount { get; set; }
        public decimal ChangeAmount { get; set; }
        public string? TransactionReference { get; set; }
        public string VerificationStatus { get; set; } = string.Empty;
        public string? RejectionReason { get; set; }
        public DateTime? VerifiedAt { get; set; }
        public DateTime CreatedAt { get; set; }
    }

    public sealed class PosOrderDto
    {
        public long Id { get; set; }
        public string InvoiceNumber { get; set; } = string.Empty;
        public string OrderSource { get; set; } = "POS";
        public string CustomerName { get; set; } = string.Empty;
        public string? CustomerMobile { get; set; }
        public decimal Subtotal { get; set; }
        public decimal DiscountAmount { get; set; }
        public decimal TaxAmount { get; set; }
        public decimal AdditionalCharges { get; set; }
        public decimal GrandTotal { get; set; }
        public decimal VerifiedPaidAmount { get; set; }
        public decimal PendingVerificationAmount { get; set; }
        public decimal RemainingBalance { get; set; }
        public string PaymentStatus { get; set; } = string.Empty;
        public string OrderStatus { get; set; } = string.Empty;
        public long CashierUserId { get; set; }
        public string? CashierName { get; set; }
        public string? Notes { get; set; }
        public DateTime CreatedAt { get; set; }
        public List<PosOrderItemDto> Items { get; set; } = new();
        public List<PosPaymentDto> Payments { get; set; } = new();
    }

    public sealed class PosAddPaymentRequestDto
    {
        public string PaymentMethod { get; set; } = "Cash";
        public decimal Amount { get; set; }
        public decimal ReceivedAmount { get; set; }
        public string? TransactionReference { get; set; }
        public string? IdempotencyKey { get; set; }
    }

    public sealed class PosRejectPaymentRequestDto
    {
        public string Reason { get; set; } = string.Empty;
    }

    public sealed class PosCreateReturnItemDto
    {
        public long PosOrderItemId { get; set; }
        public decimal Quantity { get; set; }
        public bool RestoreToStock { get; set; } = true;
    }

    public sealed class PosCreateReturnRequestDto
    {
        public string InvoiceNumber { get; set; } = string.Empty;
        public string Reason { get; set; } = string.Empty;
        public List<PosCreateReturnItemDto> Items { get; set; } = new();
    }

    public sealed class PosReturnDto
    {
        public long Id { get; set; }
        public long PosOrderId { get; set; }
        public string InvoiceNumber { get; set; } = string.Empty;
        public string ReturnNumber { get; set; } = string.Empty;
        public decimal TotalRefundAmount { get; set; }
        public string RefundStatus { get; set; } = string.Empty;
        public string Reason { get; set; } = string.Empty;
        public DateTime CreatedAt { get; set; }
    }

    public sealed class PosDashboardDto
    {
        public decimal TodayPosSales { get; set; }
        public int TodayOrders { get; set; }
        public int TotalOrders { get; set; }
        public decimal CashCollections { get; set; }
        public decimal UpiCollections { get; set; }
        public decimal BankCollections { get; set; }
        public decimal CardCollections { get; set; }
        public decimal PendingAmount { get; set; }
        public int LowStockCount { get; set; }
        public int OutOfStockCount { get; set; }
    }
}
