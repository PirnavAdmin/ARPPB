using AgriPurchaseBilling.Application.DTOs;

namespace AgriPurchaseBilling.Application.Interfaces
{
    /// <summary>
    /// Repository interface for Customer My Orders and multi-seller remaining/partial payments.
    /// Strictly scoped to the authenticated customer's user identity.
    /// </summary>
    public interface ICustomerOrderRepository
    {
        Task<CustomerOrderPagedDto> GetOrdersAsync(
            long customerUserId,
            CustomerOrderQueryDto query,
            DateTime? effectiveFromDate,
            DateTime? effectiveToDate,
            string? normalizedStatus,
            string? normalizedCategory,
            string normalizedSortBy,
            bool isAsc,
            CancellationToken cancellationToken = default);

        Task<CustomerOrderDetailDto?> GetOrderByIdAsync(
            long customerUserId,
            string orderIdentifier,
            CancellationToken cancellationToken = default);

        Task<(int StatusCode, string? ErrorMessage, CustomerOrderPaymentDetailsDto? Data)> GetOrderPaymentDetailsAsync(
            long customerUserId,
            string orderIdentifier,
            decimal? requestedAmount = null,
            CancellationToken cancellationToken = default);

        Task<(int StatusCode, string? ErrorMessage, CustomerOrderPaymentsSummaryDto? Data)> GetOrderPaymentsAsync(
            long customerUserId,
            string orderIdentifier,
            CancellationToken cancellationToken = default);

        Task<List<CustomerOrderPaymentBatchSummaryDto>> GetPaymentSummariesBatchAsync(
            long customerUserId,
            IEnumerable<string> orderCodes,
            CancellationToken cancellationToken = default);

        Task<(int StatusCode, string? ErrorMessage, CustomerPaymentSubmitResultDto? Data)> SubmitPaymentReferenceAsync(
            long customerUserId,
            string orderIdentifier,
            string? paymentMethod,
            string transactionReference,
            DateTime transactionDate,
            decimal? amount,
            string? clientRequestId,
            CancellationToken cancellationToken = default);
    }
}
