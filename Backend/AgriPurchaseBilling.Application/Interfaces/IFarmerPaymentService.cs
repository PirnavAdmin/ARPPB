using System.Threading;
using System.Threading.Tasks;
using AgriPurchaseBilling.Application.DTOs;

namespace AgriPurchaseBilling.Application.Interfaces
{
    public interface IFarmerPaymentService
    {
        Task<ApiResponse<FarmerOrderPaymentDetailsDto>> GetOrderPaymentsAsync(long userId, string orderIdOrCode, CancellationToken ct = default);
        Task<ApiResponse<FarmerOrderPaymentDetailsDto>> VerifyOrRejectPaymentAttemptAsync(long userId, string orderIdOrCode, long attemptId, FarmerVerifyPaymentRequestDto? request, CancellationToken ct = default);
    }
}
