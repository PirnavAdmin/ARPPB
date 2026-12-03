using AgriPurchaseBilling.Application.DTOs;
using AgriPurchaseBilling.Domain.Entities;

namespace AgriPurchaseBilling.Application.Interfaces
{
    public interface ICustomerOtpRepository
    {
        Task<CustomerConfirmationPagedDto> GetConfirmationsAsync(
            long customerUserId,
            CustomerConfirmationQueryDto query,
            CancellationToken cancellationToken = default);

        Task<CustomerConfirmationDetailDto?> GetConfirmationByIdAsync(
            long customerUserId,
            string idOrCode,
            CancellationToken cancellationToken = default);

        Task<VpOtpConfirmation?> GetConfirmationEntityByIdAsync(
            long customerUserId,
            string idOrCode,
            CancellationToken cancellationToken = default);

        Task<VpSale?> GetSaleByIdAsync(
            long saleId,
            CancellationToken cancellationToken = default);

        Task UpdateConfirmationAsync(
            VpOtpConfirmation confirmation,
            CancellationToken cancellationToken = default);

        Task UpdateSaleAsync(
            VpSale sale,
            CancellationToken cancellationToken = default);

        Task AddNotificationAsync(
            CustomerNotification notification,
            CancellationToken cancellationToken = default);

        /// <summary>Stores the vendor's timeline and ledger records of a customer order (sp_vp_customer_order_sync).</summary>
        Task SyncVendorOrderRecordsAsync(long saleId, CancellationToken cancellationToken = default);

        /// <summary>
        /// Cancels the order the customer declined and returns its stock (sp_vp_customer_order_reject).
        /// Returns null on success, otherwise the reason it was refused.
        /// </summary>
        Task<string?> RejectCustomerOrderAsync(
            long customerUserId,
            long saleId,
            string reason,
            CancellationToken cancellationToken = default);
    }
}

