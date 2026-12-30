namespace AgriPurchaseBilling.Application.Interfaces
{
    public sealed class PosDeliveredItemInput
    {
        public long CustomerUserId { get; set; }
        public string SourceOrderId { get; set; } = string.Empty;
        public string SourceOrderItemId { get; set; } = string.Empty;
        public string SourceEventId { get; set; } = string.Empty;
        public string SellerType { get; set; } = "ARPPB_FARMER"; // ARPPB_FARMER | ARPPB_VENDOR
        public string? SellerName { get; set; }
        public string ProductName { get; set; } = string.Empty;
        public string? Category { get; set; }
        public string Unit { get; set; } = "Kg";
        public decimal ReceivedQty { get; set; }
        public decimal PurchasePrice { get; set; }
        public string? ImageUrl { get; set; }
        public DateTime? DeliveryDate { get; set; }
    }

    public interface IPosPurchaseImportService
    {
        Task ImportDeliveredOrderAsync(PosDeliveredItemInput input, CancellationToken ct = default);
        Task ImportFarmerDeliveredOrderAsync(string orderIdentifier, CancellationToken ct = default);
    }
}
