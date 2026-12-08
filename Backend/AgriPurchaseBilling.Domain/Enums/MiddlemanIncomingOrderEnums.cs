namespace AgriPurchaseBilling.Domain.Enums
{
    public enum IncomingOrderSource
    {
        Vendor = 1,
        Customer = 2
    }

    public enum IncomingOrderStatus
    {
        Pending = 1,
        Accepted = 2,
        Rejected = 3
    }
}
