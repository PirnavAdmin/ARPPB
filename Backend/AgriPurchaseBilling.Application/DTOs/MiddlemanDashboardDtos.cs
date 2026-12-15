using System;
using System.Collections.Generic;
using System.Text.Json.Serialization;

namespace AgriPurchaseBilling.Application.DTOs
{
    public class MiddlemanDashboardResponseDto
    {
        [JsonPropertyName("totalMiddlemen")]
        public long TotalMiddlemen { get; set; }

        [JsonPropertyName("activeMiddlemen")]
        public long ActiveMiddlemen { get; set; }

        [JsonPropertyName("inactiveMiddlemen")]
        public long InactiveMiddlemen { get; set; }

        [JsonPropertyName("profile")]
        public DashboardMiddlemanProfileDto Profile { get; set; } = new();

        [JsonPropertyName("activeProfile")]
        public DashboardMiddlemanProfileDto ActiveProfile { get; set; } = new();

        [JsonPropertyName("dashboardMetrics")]
        public MiddlemanDashboardMetricsDto DashboardMetrics { get; set; } = new();

        [JsonPropertyName("metrics")]
        public MiddlemanDashboardMetricsDto Metrics { get; set; } = new();

        [JsonPropertyName("kpiMetrics")]
        public DashboardKpisDto KpiMetrics { get; set; } = new();

        [JsonPropertyName("purchaseVsSalesComparison")]
        public List<MonthlyPurchaseVsSalesDto> PurchaseVsSalesComparison { get; set; } = new();

        [JsonPropertyName("cropwiseInventory")]
        public List<CropwiseInventoryItemDto> CropwiseInventory { get; set; } = new();

        [JsonPropertyName("pendingConfirmations")]
        public List<DashboardPendingConfirmationDto> PendingConfirmations { get; set; } = new();

        [JsonPropertyName("recentTransactions")]
        public List<DashboardRecentTransactionDto> RecentTransactions { get; set; } = new();

        [JsonPropertyName("purchases")]
        public List<DashboardRecentTransactionDto> Purchases { get; set; } = new();

        [JsonPropertyName("vendorSales")]
        public List<DashboardRecentTransactionDto> VendorSales { get; set; } = new();

        [JsonPropertyName("customerSales")]
        public List<DashboardRecentTransactionDto> CustomerSales { get; set; } = new();
    }

    public class DashboardMiddlemanProfileDto
    {
        [JsonPropertyName("id")]
        public long Id { get; set; }

        [JsonPropertyName("userId")]
        public long UserId { get; set; }

        [JsonPropertyName("middlemanId")]
        public string MiddlemanId { get; set; } = string.Empty;

        [JsonPropertyName("middlemenCode")]
        public string MiddlemenCode { get; set; } = string.Empty;

        [JsonPropertyName("businessName")]
        public string BusinessName { get; set; } = string.Empty;

        [JsonPropertyName("registeredBusinessName")]
        public string RegisteredBusinessName { get; set; } = string.Empty;

        [JsonPropertyName("ownerName")]
        public string OwnerName { get; set; } = string.Empty;

        [JsonPropertyName("fullName")]
        public string FullName { get; set; } = string.Empty;

        [JsonPropertyName("email")]
        public string Email { get; set; } = string.Empty;

        [JsonPropertyName("mobile")]
        public string Mobile { get; set; } = string.Empty;

        [JsonPropertyName("role")]
        public string Role { get; set; } = string.Empty;

        [JsonPropertyName("isActive")]
        public bool IsActive { get; set; }

        [JsonPropertyName("gstin")]
        public string Gstin { get; set; } = string.Empty;

        [JsonPropertyName("premisesAddress")]
        public string PremisesAddress { get; set; } = string.Empty;

        [JsonPropertyName("villageArea")]
        public string VillageArea { get; set; } = string.Empty;

        [JsonPropertyName("mandal")]
        public string Mandal { get; set; } = string.Empty;

        [JsonPropertyName("district")]
        public string District { get; set; } = string.Empty;

        [JsonPropertyName("state")]
        public string State { get; set; } = string.Empty;

        [JsonPropertyName("pinCode")]
        public string PinCode { get; set; } = string.Empty;

        [JsonPropertyName("country")]
        public string Country { get; set; } = string.Empty;

        [JsonPropertyName("latitude")]
        public decimal? Latitude { get; set; }

        [JsonPropertyName("longitude")]
        public decimal? Longitude { get; set; }
    }

    public class MiddlemanDashboardMetricsDto
    {
        // 5 Primary Metrics (Carousel Slide 1/2)
        [JsonPropertyName("totalFarmers")]
        public int TotalFarmers { get; set; }

        [JsonPropertyName("totalVendors")]
        public int TotalVendors { get; set; }

        [JsonPropertyName("totalCustomers")]
        public int TotalCustomers { get; set; }

        [JsonPropertyName("totalPurchasesCount")]
        public int TotalPurchasesCount { get; set; }

        [JsonPropertyName("totalSalesCount")]
        public int TotalSalesCount { get; set; }

        // 5 Additional Metrics (Carousel Slide 2/2)
        [JsonPropertyName("availableInventory")]
        public decimal AvailableInventory { get; set; }

        [JsonPropertyName("availableInventoryUnits")]
        public decimal AvailableInventoryUnits { get; set; }

        [JsonPropertyName("totalAvailableInventory")]
        public decimal TotalAvailableInventory { get; set; }

        [JsonPropertyName("totalPurchaseValue")]
        public decimal TotalPurchaseValue { get; set; }

        [JsonPropertyName("totalSalesValue")]
        public decimal TotalSalesValue { get; set; }

        [JsonPropertyName("expectedReceivables")]
        public decimal ExpectedReceivables { get; set; }

        [JsonPropertyName("expectedPayables")]
        public decimal ExpectedPayables { get; set; }

        // Financial & Settlement Summary
        [JsonPropertyName("amountReceived")]
        public decimal AmountReceived { get; set; }

        [JsonPropertyName("amountPaid")]
        public decimal AmountPaid { get; set; }

        [JsonPropertyName("totalCogs")]
        public decimal TotalCogs { get; set; }

        [JsonPropertyName("grossProfit")]
        public decimal GrossProfit { get; set; }

        [JsonPropertyName("marginPercentage")]
        public decimal MarginPercentage { get; set; }

        [JsonPropertyName("profitMargin")]
        public decimal ProfitMargin { get; set; }

        [JsonPropertyName("netOutstanding")]
        public decimal NetOutstanding { get; set; }

        [JsonPropertyName("pendingConfirmationsCount")]
        public int PendingConfirmationsCount { get; set; }

        [JsonPropertyName("unreadNotificationsCount")]
        public int UnreadNotificationsCount { get; set; }

        // Aliases for compatibility
        [JsonPropertyName("activeFarmersCount")]
        public int ActiveFarmersCount { get; set; }

        [JsonPropertyName("activeVendorsCount")]
        public int ActiveVendorsCount { get; set; }

        [JsonPropertyName("activeCustomersCount")]
        public int ActiveCustomersCount { get; set; }

        [JsonPropertyName("totalStockQuantity")]
        public decimal TotalStockQuantity { get; set; }

        [JsonPropertyName("cropInventory")]
        public List<CropInventoryMetricDto> CropInventory { get; set; } = new();

        [JsonPropertyName("recentTransactions")]
        public List<DashboardRecentTransactionDto> RecentTransactions { get; set; } = new();

        [JsonPropertyName("purchases")]
        public List<DashboardRecentTransactionDto> Purchases { get; set; } = new();

        [JsonPropertyName("vendorSales")]
        public List<DashboardRecentTransactionDto> VendorSales { get; set; } = new();

        [JsonPropertyName("customerSales")]
        public List<DashboardRecentTransactionDto> CustomerSales { get; set; } = new();

        [JsonPropertyName("pendingConfirmations")]
        public List<DashboardPendingConfirmationDto> PendingConfirmations { get; set; } = new();
    }

    public class DashboardKpiCardDto
    {
        [JsonPropertyName("id")]
        public string Id { get; set; } = string.Empty;

        [JsonPropertyName("title")]
        public string Title { get; set; } = string.Empty;

        [JsonPropertyName("value")]
        public string Value { get; set; } = string.Empty;

        [JsonPropertyName("rawValue")]
        public decimal RawValue { get; set; }

        [JsonPropertyName("description")]
        public string Description { get; set; } = string.Empty;

        [JsonPropertyName("trendValue")]
        public string TrendValue { get; set; } = string.Empty;

        [JsonPropertyName("isPositiveTrend")]
        public bool IsPositiveTrend { get; set; } = true;

        [JsonPropertyName("tag")]
        public string Tag { get; set; } = string.Empty;

        [JsonPropertyName("badge")]
        public string Badge { get; set; } = string.Empty;

        [JsonPropertyName("route")]
        public string Route { get; set; } = string.Empty;
    }

    public class DashboardKpisDto
    {
        [JsonPropertyName("primaryCards")]
        public List<DashboardKpiCardDto> PrimaryCards { get; set; } = new();

        [JsonPropertyName("additionalCards")]
        public List<DashboardKpiCardDto> AdditionalCards { get; set; } = new();
    }

    public class MonthlyPurchaseVsSalesDto
    {
        [JsonPropertyName("month")]
        public string Month { get; set; } = string.Empty;

        [JsonPropertyName("monthKey")]
        public string MonthKey { get; set; } = string.Empty;

        [JsonPropertyName("monthLabel")]
        public string MonthLabel { get; set; } = string.Empty;

        [JsonPropertyName("purchases")]
        public decimal Purchases { get; set; }

        [JsonPropertyName("farmerPurchases")]
        public decimal FarmerPurchases { get; set; }

        [JsonPropertyName("vendorSales")]
        public decimal VendorSales { get; set; }

        [JsonPropertyName("customerSales")]
        public decimal CustomerSales { get; set; }

        [JsonPropertyName("totalSales")]
        public decimal TotalSales { get; set; }

        [JsonPropertyName("transactionCount")]
        public int TransactionCount { get; set; }
    }

    public class CropwiseInventoryItemDto
    {
        [JsonPropertyName("id")]
        public long Id { get; set; }

        [JsonPropertyName("stockId")]
        public string StockId { get; set; } = string.Empty;

        [JsonPropertyName("cropName")]
        public string CropName { get; set; } = string.Empty;

        [JsonPropertyName("crop")]
        public string Crop => CropName;

        [JsonPropertyName("variety")]
        public string Variety { get; set; } = "Standard";

        [JsonPropertyName("unit")]
        public string Unit { get; set; } = "Quintal";

        [JsonPropertyName("availableStock")]
        public decimal AvailableStock { get; set; }

        [JsonPropertyName("availableQuantity")]
        public decimal AvailableQuantity { get; set; }

        [JsonPropertyName("available")]
        public decimal Available => AvailableStock;

        [JsonPropertyName("purchasedQuantity")]
        public decimal PurchasedQuantity { get; set; }

        [JsonPropertyName("soldQuantity")]
        public decimal SoldQuantity { get; set; }

        [JsonPropertyName("stockQuantity")]
        public decimal StockQuantity { get; set; }

        [JsonPropertyName("averageCost")]
        public decimal AverageCost { get; set; }

        [JsonPropertyName("pricePerKg")]
        public decimal PricePerKg { get; set; }

        [JsonPropertyName("quality")]
        public string Quality { get; set; } = "Grade A";

        [JsonPropertyName("status")]
        public string Status { get; set; } = "In Stock";

        [JsonPropertyName("color")]
        public string Color { get; set; } = "#0F766E";

        [JsonPropertyName("totalValue")]
        public decimal TotalValue { get; set; }
    }

    public class CropInventoryMetricDto
    {
        [JsonPropertyName("cropName")]
        public string CropName { get; set; } = string.Empty;

        [JsonPropertyName("availableQuantity")]
        public decimal AvailableQuantity { get; set; }

        [JsonPropertyName("unit")]
        public string Unit { get; set; } = "Quintal";

        [JsonPropertyName("totalValue")]
        public decimal TotalValue { get; set; }
    }

    public class DashboardPendingConfirmationDto
    {
        [JsonPropertyName("id")]
        public long Id { get; set; }

        [JsonPropertyName("confirmationId")]
        public string ConfirmationId { get; set; } = string.Empty;

        [JsonPropertyName("confirmationCode")]
        public string ConfirmationCode { get; set; } = string.Empty;

        [JsonPropertyName("transactionId")]
        public string TransactionId { get; set; } = string.Empty;

        [JsonPropertyName("transactionReference")]
        public string TransactionReference { get; set; } = string.Empty;

        [JsonPropertyName("transactionType")]
        public string TransactionType { get; set; } = string.Empty;

        [JsonPropertyName("partyType")]
        public string PartyType { get; set; } = string.Empty;

        [JsonPropertyName("partyId")]
        public string PartyId { get; set; } = string.Empty;

        [JsonPropertyName("partyName")]
        public string PartyName { get; set; } = string.Empty;

        [JsonPropertyName("partyMobile")]
        public string PartyMobile { get; set; } = string.Empty;

        [JsonPropertyName("crop")]
        public string Crop { get; set; } = string.Empty;

        [JsonPropertyName("cropName")]
        public string CropName { get; set; } = string.Empty;

        [JsonPropertyName("productName")]
        public string ProductName { get; set; } = string.Empty;

        [JsonPropertyName("variety")]
        public string Variety { get; set; } = "Standard";

        [JsonPropertyName("quantity")]
        public decimal Quantity { get; set; }

        [JsonPropertyName("unit")]
        public string Unit { get; set; } = "Quintal";

        [JsonPropertyName("pricePerUnit")]
        public decimal PricePerUnit { get; set; }

        [JsonPropertyName("rate")]
        public decimal Rate { get; set; }

        [JsonPropertyName("transactionAmount")]
        public decimal TransactionAmount { get; set; }

        [JsonPropertyName("amount")]
        public decimal Amount { get; set; }

        [JsonPropertyName("otpStatus")]
        public string OtpStatus { get; set; } = "Pending";

        [JsonPropertyName("orderStatus")]
        public string OrderStatus { get; set; } = "Pending OTP";

        [JsonPropertyName("status")]
        public string Status { get; set; } = "Pending OTP";

        [JsonPropertyName("requestDate")]
        public string RequestDate { get; set; } = string.Empty;

        [JsonPropertyName("transactionDate")]
        public DateTime TransactionDate { get; set; }

        [JsonPropertyName("expectedPaymentDate")]
        public string ExpectedPaymentDate { get; set; } = string.Empty;

        [JsonPropertyName("notes")]
        public string Notes { get; set; } = string.Empty;
    }

    public class DashboardRecentTransactionDto
    {
        [JsonPropertyName("id")]
        public long Id { get; set; }

        [JsonPropertyName("txnId")]
        public string TxnId { get; set; } = string.Empty;

        [JsonPropertyName("saleId")]
        public string? SaleId { get; set; }

        [JsonPropertyName("purchaseId")]
        public string? PurchaseId { get; set; }

        [JsonPropertyName("transactionId")]
        public string TransactionId { get; set; } = string.Empty;

        [JsonPropertyName("transactionReference")]
        public string TransactionReference { get; set; } = string.Empty;

        [JsonPropertyName("date")]
        public string Date { get; set; } = string.Empty;

        [JsonPropertyName("salesDate")]
        public DateTime? SalesDate { get; set; }

        [JsonPropertyName("purchaseDate")]
        public DateTime? PurchaseDate { get; set; }

        [JsonPropertyName("transactionDate")]
        public DateTime TransactionDate { get; set; }

        [JsonPropertyName("type")]
        public string Type { get; set; } = string.Empty;

        [JsonPropertyName("transactionType")]
        public string TransactionType { get; set; } = string.Empty;

        [JsonPropertyName("partyName")]
        public string PartyName { get; set; } = string.Empty;

        [JsonPropertyName("farmerName")]
        public string? FarmerName { get; set; }

        [JsonPropertyName("vendorName")]
        public string? VendorName { get; set; }

        [JsonPropertyName("customerName")]
        public string? CustomerName { get; set; }

        [JsonPropertyName("businessName")]
        public string? BusinessName { get; set; }

        [JsonPropertyName("crop")]
        public string Crop { get; set; } = string.Empty;

        [JsonPropertyName("cropName")]
        public string CropName { get; set; } = string.Empty;

        [JsonPropertyName("productName")]
        public string ProductName { get; set; } = string.Empty;

        [JsonPropertyName("variety")]
        public string Variety { get; set; } = "Standard";

        [JsonPropertyName("quantity")]
        public decimal Quantity { get; set; }

        [JsonPropertyName("unit")]
        public string Unit { get; set; } = "Quintal";

        [JsonPropertyName("rate")]
        public decimal Rate { get; set; }

        [JsonPropertyName("totalAmount")]
        public decimal TotalAmount { get; set; }

        [JsonPropertyName("finalAmount")]
        public decimal FinalAmount { get; set; }

        [JsonPropertyName("amount")]
        public decimal Amount { get; set; }

        [JsonPropertyName("otpStatus")]
        public string OtpStatus { get; set; } = "Verified";

        [JsonPropertyName("paymentDue")]
        public string PaymentDue { get; set; } = string.Empty;

        [JsonPropertyName("expectedPaymentDate")]
        public DateTime? ExpectedPaymentDate { get; set; }

        [JsonPropertyName("status")]
        public string Status { get; set; } = "Completed";

        [JsonPropertyName("orderStatus")]
        public string OrderStatus { get; set; } = "Completed";

        [JsonPropertyName("action")]
        public string Action { get; set; } = "View";

        [JsonPropertyName("paidAmount")]
        public decimal PaidAmount { get; set; }

        [JsonPropertyName("outstandingAmount")]
        public decimal OutstandingAmount { get; set; }

        [JsonPropertyName("paymentStatus")]
        public string PaymentStatus { get; set; } = "Unpaid";

        [JsonPropertyName("paymentHistory")]
        public List<MiddlemanPaymentDto> PaymentHistory { get; set; } = new();
    }

    public class RecentTransactionDto
    {
        [JsonPropertyName("transactionId")]
        public string TransactionId { get; set; } = string.Empty;

        [JsonPropertyName("date")]
        public string Date { get; set; } = string.Empty;

        [JsonPropertyName("type")]
        public string Type { get; set; } = string.Empty;

        [JsonPropertyName("partyName")]
        public string PartyName { get; set; } = string.Empty;

        [JsonPropertyName("cropName")]
        public string CropName { get; set; } = string.Empty;

        [JsonPropertyName("quantity")]
        public decimal Quantity { get; set; }

        [JsonPropertyName("unit")]
        public string Unit { get; set; } = "Quintal";

        [JsonPropertyName("amount")]
        public decimal Amount { get; set; }

        [JsonPropertyName("status")]
        public string Status { get; set; } = string.Empty;
    }
}
