namespace AgriPurchaseBilling.Application.Configuration
{
    /// <summary>
    /// Centrally configurable settings controlling Customer marketplace radius visibility.
    /// Defaults to 25 KM using full-precision Haversine distance (Earth radius = 6371 KM).
    /// Bind via configuration section "MarketplaceSettings".
    /// </summary>
    public sealed class MarketplaceRadiusOptions
    {
        public const string SectionName = "MarketplaceSettings";
        public const double DefaultMaxDeliveryRadiusKm = 25.0;
        public const double EarthRadiusKm = 6371.0;

        public double MaxDeliveryRadiusKm { get; set; } = DefaultMaxDeliveryRadiusKm;

        public double GetEffectiveRadiusKm()
        {
            return double.IsFinite(MaxDeliveryRadiusKm) && MaxDeliveryRadiusKm > 0
                ? MaxDeliveryRadiusKm
                : DefaultMaxDeliveryRadiusKm;
        }
    }
}
