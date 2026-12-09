using System.Threading;
using System.Threading.Tasks;
using AgriPurchaseBilling.Application.DTOs;

namespace AgriPurchaseBilling.Application.Interfaces
{
    public interface IFarmerOrderService
    {
        Task<ApiResponse<FarmerOrderSummaryDto>> GetSummaryAsync(long userId, string? orderType = "All", CancellationToken ct = default);
        Task<ApiResponse<FarmerOrderFiltersDto>> GetFiltersAsync(long userId, CancellationToken ct = default);
        Task<ApiResponse<FarmerOrderPagedResultDto>> GetOrdersAsync(long userId, FarmerOrderQueryDto query, CancellationToken ct = default);
        Task<ApiResponse<FarmerOrderDto>> GetOrderByIdAsync(long userId, string idOrCode, CancellationToken ct = default);
        Task<ApiResponse<FarmerOrderDto>> UpdateOrderStatusAsync(long userId, string idOrCode, string status, CancellationToken ct = default);
        Task<ApiResponse<FarmerOrderDto>> AcceptOrderAsync(long userId, string idOrCode, CancellationToken ct = default);
        Task<ApiResponse<FarmerOrderDto>> RejectOrderAsync(long userId, string idOrCode, string reason, CancellationToken ct = default);
        Task<ApiResponse<FarmerOrderDto>> CancelOrderAsync(long userId, string idOrCode, string reason, CancellationToken ct = default);
        Task<byte[]> ExportOrdersCsvAsync(long userId, FarmerOrderQueryDto query, CancellationToken ct = default);
        Task<ApiResponse<FarmerOrderPrintDto>> GetPrintDataAsync(long userId, FarmerOrderQueryDto query, CancellationToken ct = default);
    }
}
