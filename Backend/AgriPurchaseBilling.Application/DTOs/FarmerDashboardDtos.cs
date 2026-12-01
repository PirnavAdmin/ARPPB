using System;
using System.Collections.Generic;
using System.Text.Json.Serialization;

namespace AgriPurchaseBilling.Application.DTOs
{
    /// <summary>
    /// Master single unified response DTO for the complete Farmer Dashboard screen.
    /// Contains all KPI stat cards, charts, crops inventory, recent sales across all buyer channels,
    /// pending OTP authorizations, and market prices.
    /// </summary>
    public class FarmerDashboardResponseDto
    {
        [JsonPropertyName("profile")]
        public FarmerDashboardProfileDto Profile { get; set; } = new();

        [JsonPropertyName("kpiMetrics")]
        public FarmerDashboardKpisDto KpiMetrics { get; set; } = new();

        [JsonPropertyName("summary")]
        public FarmerDashboardKpisDto Summary => KpiMetrics;

        [JsonPropertyName("monthlySales")]
        public List<FarmerMonthlySalesDto> MonthlySales { get; set; } = new();

        [JsonPropertyName("cropSalesBreakdown")]
        public List<FarmerCropSalesBreakdownDto> CropSalesBreakdown { get; set; } = new();

        [JsonPropertyName("buyerDistribution")]
        public List<FarmerBuyerDistributionDto> BuyerDistribution { get; set; } = new();

        [JsonPropertyName("paymentBreakdown")]
        public List<FarmerPaymentBreakdownDto> PaymentBreakdown { get; set; } = new();

        [JsonPropertyName("crops")]
        public List<FarmerDashboardCropItemDto> Crops { get; set; } = new();

        [JsonPropertyName("recentSales")]
        public List<FarmerDashboardSaleItemDto> RecentSales { get; set; } = new();

        [JsonPropertyName("pendingOtpConfirmations")]
        public List<FarmerDashboardPendingOtpDto> PendingOtpConfirmations { get; set; } = new();

        [JsonPropertyName("marketPrices")]
        public List<FarmerDashboardMarketPriceDto> MarketPrices { get; set; } = new();
    }

    public class FarmerDashboardProfileDto
    {
        [JsonPropertyName("id")]
        public long Id { get; set; }

        [JsonPropertyName("userId")]
        public long UserId { get; set; }

        [JsonPropertyName("farmerCode")]
        public string FarmerCode { get; set; } = string.Empty;

        [JsonPropertyName("farmerId")]
        public string FarmerId => FarmerCode;

        [JsonPropertyName("farmerName")]
        public string FarmerName { get; set; } = string.Empty;

        [JsonPropertyName("mobile")]
        public string Mobile { get; set; } = string.Empty;

        [JsonPropertyName("farmName")]
        public string FarmName { get; set; } = string.Empty;

        [JsonPropertyName("totalLandArea")]
        public string TotalLandArea { get; set; } = string.Empty;

        [JsonPropertyName("village")]
        public string Village { get; set; } = string.Empty;

        [JsonPropertyName("mandal")]
        public string Mandal { get; set; } = string.Empty;

        [JsonPropertyName("district")]
        public string District { get; set; } = string.Empty;

        [JsonPropertyName("state")]
        public string State { get; set; } = string.Empty;

        [JsonPropertyName("pinCode")]
        public string PinCode { get; set; } = string.Empty;

        [JsonPropertyName("primaryCrops")]
        public string PrimaryCrops { get; set; } = string.Empty;

        [JsonPropertyName("bankDetails")]
        public FarmerDashboardBankDetailsDto BankDetails { get; set; } = new();
    }

    public class FarmerDashboardBankDetailsDto
    {
        [JsonPropertyName("bankName")]
        public string BankName { get; set; } = string.Empty;

        [JsonPropertyName("accountNumber")]
        public string AccountNumber { get; set; } = string.Empty;

        [JsonPropertyName("ifscCode")]
        public string IfscCode { get; set; } = string.Empty;

        [JsonPropertyName("upiId")]
        public string UpiId { get; set; } = string.Empty;
    }

    public class FarmerDashboardKpisDto
    {
        [JsonPropertyName("totalCropTypes")]
        public int TotalCropTypes { get; set; }

        [JsonPropertyName("totalAvailableStock")]
        public decimal TotalAvailableStock { get; set; }

        [JsonPropertyName("totalQuantitySold")]
        public decimal TotalQuantitySold { get; set; }

        [JsonPropertyName("totalSalesAmount")]
        public decimal TotalSalesAmount { get; set; }

        [JsonPropertyName("expectedReceivables")]
        public decimal ExpectedReceivables { get; set; }

        [JsonPropertyName("settledPayments")]
        public decimal SettledPayments { get; set; }

        [JsonPropertyName("pendingConfirmationsCount")]
        public int PendingConfirmationsCount { get; set; }

        [JsonPropertyName("pendingOtpCount")]
        public int PendingOtpCount => PendingConfirmationsCount;

        [JsonPropertyName("unreadNotificationsCount")]
        public int UnreadNotificationsCount { get; set; }

        [JsonPropertyName("activeListingsCount")]
        public int ActiveListingsCount { get; set; }
    }

    public class FarmerMonthlySalesDto
    {
        [JsonPropertyName("month")]
        public string Month { get; set; } = string.Empty;

        [JsonPropertyName("qty")]
        public decimal Qty { get; set; }

        [JsonPropertyName("value")]
        public decimal Value { get; set; } // In Lakhs or Amount

        [JsonPropertyName("amount")]
        public decimal Amount { get; set; }
    }

    public class FarmerCropSalesBreakdownDto
    {
        [JsonPropertyName("name")]
        public string Name { get; set; } = string.Empty;

        [JsonPropertyName("qty")]
        public decimal Qty { get; set; }

        [JsonPropertyName("value")]
        public decimal Value { get; set; }

        [JsonPropertyName("amount")]
        public decimal Amount { get; set; }

        [JsonPropertyName("pct")]
        public int Pct { get; set; }

        [JsonPropertyName("color")]
        public string Color { get; set; } = "#0F766E";
    }

    public class FarmerBuyerDistributionDto
    {
        [JsonPropertyName("category")]
        public string Category { get; set; } = string.Empty;

        [JsonPropertyName("count")]
        public int Count { get; set; }

        [JsonPropertyName("amount")]
        public decimal Amount { get; set; }

        [JsonPropertyName("share")]
        public int Share { get; set; }

        [JsonPropertyName("color")]
        public string Color { get; set; } = "#0284C7";
    }

    public class FarmerPaymentBreakdownDto
    {
        [JsonPropertyName("label")]
        public string Label { get; set; } = string.Empty;

        [JsonPropertyName("amount")]
        public decimal Amount { get; set; }

        [JsonPropertyName("pct")]
        public int Pct { get; set; }

        [JsonPropertyName("color")]
        public string Color { get; set; } = "#D97706";
    }

    public class FarmerDashboardCropItemDto
    {
        [JsonPropertyName("id")]
        public long Id { get; set; }

        [JsonPropertyName("cropCode")]
        public string CropCode { get; set; } = string.Empty;

        [JsonPropertyName("cropName")]
        public string CropName { get; set; } = string.Empty;

        [JsonPropertyName("name")]
        public string Name => CropName;

        [JsonPropertyName("category")]
        public string Category { get; set; } = string.Empty;

        [JsonPropertyName("variety")]
        public string Variety { get; set; } = string.Empty;

        [JsonPropertyName("season")]
        public string Season { get; set; } = string.Empty;

        [JsonPropertyName("cultivationArea")]
        public decimal CultivationArea { get; set; }

        [JsonPropertyName("harvestedQuantity")]
        public decimal HarvestedQuantity { get; set; }

        [JsonPropertyName("availableQuantity")]
        public decimal AvailableQuantity { get; set; }

        [JsonPropertyName("soldQuantity")]
        public decimal SoldQuantity { get; set; }

        [JsonPropertyName("unit")]
        public string Unit { get; set; } = "Quintals";

        [JsonPropertyName("expectedPrice")]
        public decimal ExpectedPrice { get; set; }

        [JsonPropertyName("qualityGrade")]
        public string QualityGrade { get; set; } = string.Empty;

        [JsonPropertyName("storageLocation")]
        public string StorageLocation { get; set; } = string.Empty;

        [JsonPropertyName("status")]
        public string Status { get; set; } = "Ready to Sell";
    }

    public class FarmerDashboardSaleItemDto
    {
        [JsonPropertyName("id")]
        public string Id { get; set; } = string.Empty;

        [JsonPropertyName("saleCode")]
        public string SaleCode => Id;

        [JsonPropertyName("date")]
        public string Date { get; set; } = string.Empty;

        [JsonPropertyName("cropName")]
        public string CropName { get; set; } = string.Empty;

        [JsonPropertyName("buyerName")]
        public string BuyerName { get; set; } = string.Empty;

        [JsonPropertyName("buyerCategory")]
        public string BuyerCategory { get; set; } = string.Empty;

        [JsonPropertyName("quantity")]
        public decimal Quantity { get; set; }

        [JsonPropertyName("unit")]
        public string Unit { get; set; } = "Quintals";

        [JsonPropertyName("rate")]
        public decimal Rate { get; set; }

        [JsonPropertyName("totalAmount")]
        public decimal TotalAmount { get; set; }

        [JsonPropertyName("transactionStatus")]
        public string TransactionStatus { get; set; } = "Confirmed";

        [JsonPropertyName("paymentStatus")]
        public string PaymentStatus { get; set; } = "Pending";

        [JsonPropertyName("otpStatus")]
        public string OtpStatus { get; set; } = "Confirmed";

        [JsonPropertyName("expectedPaymentDate")]
        public string ExpectedPaymentDate { get; set; } = string.Empty;
    }

    public class FarmerDashboardPendingOtpDto
    {
        [JsonPropertyName("id")]
        public long Id { get; set; }

        [JsonPropertyName("saleCode")]
        public string SaleCode { get; set; } = string.Empty;

        [JsonPropertyName("buyerCategory")]
        public string BuyerCategory { get; set; } = string.Empty;

        [JsonPropertyName("buyerName")]
        public string BuyerName { get; set; } = string.Empty;

        [JsonPropertyName("buyerMobile")]
        public string BuyerMobile { get; set; } = string.Empty;

        [JsonPropertyName("cropName")]
        public string CropName { get; set; } = string.Empty;

        [JsonPropertyName("cropVariety")]
        public string CropVariety { get; set; } = string.Empty;

        [JsonPropertyName("sellingQuantity")]
        public decimal SellingQuantity { get; set; }

        [JsonPropertyName("unit")]
        public string Unit { get; set; } = "Quintals";

        [JsonPropertyName("pricePerUnit")]
        public decimal PricePerUnit { get; set; }

        [JsonPropertyName("totalAmount")]
        public decimal TotalAmount { get; set; }

        [JsonPropertyName("pickupLocation")]
        public string PickupLocation { get; set; } = string.Empty;

        [JsonPropertyName("expectedPickupDate")]
        public string ExpectedPickupDate { get; set; } = string.Empty;

        [JsonPropertyName("otpCode")]
        public string OtpCode { get; set; } = string.Empty;

        [JsonPropertyName("otpStatus")]
        public string OtpStatus { get; set; } = "Pending";

        [JsonPropertyName("status")]
        public string Status { get; set; } = "Pending OTP Confirmation";

        [JsonPropertyName("createdAt")]
        public string CreatedAt { get; set; } = string.Empty;
    }

    public class FarmerDashboardMarketPriceDto
    {
        [JsonPropertyName("id")]
        public long Id { get; set; }

        [JsonPropertyName("commodity")]
        public string Commodity { get; set; } = string.Empty;

        [JsonPropertyName("market")]
        public string Market { get; set; } = string.Empty;

        [JsonPropertyName("state")]
        public string State { get; set; } = string.Empty;

        [JsonPropertyName("modalPrice")]
        public decimal ModalPrice { get; set; }

        [JsonPropertyName("unit")]
        public string Unit { get; set; } = "Quintal";

        [JsonPropertyName("trend")]
        public string Trend { get; set; } = "up";
    }
}
