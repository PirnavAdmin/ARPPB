using System;

namespace AgriPurchaseBilling.Domain.Entities
{
    public class DailyMarketPrice
    {
        public long Id { get; set; }
        public string State { get; set; } = string.Empty;
        public string District { get; set; } = string.Empty;
        public string Market { get; set; } = string.Empty;
        public string Crop { get; set; } = string.Empty;
        public string Variety { get; set; } = "Standard";
        public string Grade { get; set; } = "FAQ";
        public decimal ModalPrice { get; set; }
        public decimal MinPrice { get; set; }
        public decimal MaxPrice { get; set; }
        public DateTime ArrivalDate { get; set; } = DateTime.Today;
        public DateTime CreatedAt { get; set; } = DateTime.UtcNow;
    }
}
