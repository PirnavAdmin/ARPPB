using System.Threading;
using System.Threading.Tasks;
using AgriPurchaseBilling.Application.DTOs;

namespace AgriPurchaseBilling.Application.Interfaces
{
    public interface ICentralizedTransactionService
    {
        Task<CentralizedTransactionPageDto> GetTransactionsAsync(
            string portalRole,
            long userId,
            CentralizedTransactionQueryDto query,
            CancellationToken ct = default);

        Task<CentralizedTransactionDto?> GetTransactionByIdAsync(
            string portalRole,
            long userId,
            string transactionId,
            CancellationToken ct = default);

        Task UpsertAsync(
            UpsertCentralizedTransactionRequest request,
            CancellationToken ct = default);

        Task SyncPaymentByTransactionIdAsync(
            string transactionId,
            decimal paymentDelta,
            string? paymentMode,
            string? referenceNo,
            string sourcePortal,
            CancellationToken ct = default);
    }
}
