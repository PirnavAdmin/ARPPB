namespace AgriPurchaseBilling.Application.DTOs
{
    public class ReverseGeocodeDto
    {
        public string Address { get; set; } = string.Empty;
        public string Village { get; set; } = string.Empty;
        public string Locality { get; set; } = string.Empty;
        public string Area { get; set; } = string.Empty;
        public string Mandal { get; set; } = string.Empty;
        public string City { get; set; } = string.Empty;
        public string District { get; set; } = string.Empty;
        public string State { get; set; } = string.Empty;
        public string PinCode { get; set; } = string.Empty;
        public string Country { get; set; } = string.Empty;
        public double Latitude { get; set; }
        public double Longitude { get; set; }
    }
}
