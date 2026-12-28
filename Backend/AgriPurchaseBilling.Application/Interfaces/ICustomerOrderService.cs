using AgriPurchaseBilling.Application.DTOs;

namespace AgriPurchaseBilling.Application.Interfaces
{
    /// <summary>
    /// Service interface providing Customer My Orders and payment summary/submission operations.
    /// </summary>
    public interface ICustomerOrderService
    {
        Task<ApiResponse<CustomerOrderPagedDto>> GetOrdersAsync(
            long customerUserId,
            CustomerOrderQueryDto query,
            CancellationToken cancellationToken = default);

        Task<ApiResponse<CustomerOrderDetailDto>> GetOrderByIdAsync(
            long customerUserId,
            string orderIdentifier,
            CancellationToken cancellationToken = default);

        Task<(int StatusCode, ApiResponse<CustomerOrderPaymentDetailsDto> Response)> GetOrderPaymentDetailsAsync(
            long customerUserId,
            string orderIdentifier,
            decimal? requestedAmount = null,
            CancellationToken cancellationToken = default);

        Task<(int StatusCode, ApiResponse<CustomerOrderPaymentsSummaryDto> Response)> GetOrderPaymentsAsync(
            long customerUserId,
            string orderIdentifier,
            CancellationToken cancellationToken = default);

        Task<List<CustomerOrderPaymentBatchSummaryDto>> GetPaymentSummariesBatchAsync(
            long customerUserId,
            IEnumerable<string> orderCodes,
            CancellationToken cancellationToken = default);

        Task<(int StatusCode, ApiResponse<SubmitOrderPaymentReferenceResponseDto> Response)> SubmitPaymentReferenceAsync(
            long customerUserId,
            string orderIdentifier,
            SubmitOrderPaymentReferenceRequestDto request,
            CancellationToken cancellationToken = default);
    }
}
