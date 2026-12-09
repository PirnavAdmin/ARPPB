using System;
using System.Threading;
using System.Threading.Tasks;
using AgriPurchaseBilling.Application.DTOs;

namespace AgriPurchaseBilling.Application.Interfaces
{
    public interface IMiddlemanIncomingOrderRepository
    {
        Task<MiddlemanIncomingOrderPageDto<MiddlemanIncomingVendorOrderDto>> GetVendorOrdersAsync(
            long middlemanUserId,
            string? status,
            DateTime? startDate,
            DateTime? endDateExclusive,
            string? search,
            bool historyOnly,
            int page,
            int pageSize,
            CancellationToken cancellationToken = default);

        Task<MiddlemanIncomingVendorOrderDetailDto?> GetVendorOrderByIdAsync(
            long middlemanUserId,
            string orderIdentifier,
            CancellationToken cancellationToken = default);

        Task<MiddlemanIncomingVendorOrderDetailDto?> AcceptVendorOrderAsync(
            long middlemanUserId,
            string orderIdentifier,
            CancellationToken cancellationToken = default);

        Task<MiddlemanIncomingVendorOrderDetailDto?> RejectVendorOrderAsync(
            long middlemanUserId,
            string orderIdentifier,
            string rejectionReason,
            CancellationToken cancellationToken = default);

        Task<MiddlemanIncomingOrderPageDto<MiddlemanIncomingCustomerOrderDto>> GetCustomerOrdersAsync(
            long middlemanUserId,
            string? status,
            DateTime? startDate,
            DateTime? endDateExclusive,
            string? search,
            bool historyOnly,
            int page,
            int pageSize,
            CancellationToken cancellationToken = default);

        Task<MiddlemanIncomingCustomerOrderDetailDto?> GetCustomerOrderByIdAsync(
            long middlemanUserId,
            string orderIdentifier,
            CancellationToken cancellationToken = default);

        Task<MiddlemanIncomingCustomerOrderDetailDto?> AcceptCustomerOrderAsync(
            long middlemanUserId,
            string orderIdentifier,
            CancellationToken cancellationToken = default);

        Task<MiddlemanIncomingCustomerOrderDetailDto?> RejectCustomerOrderAsync(
            long middlemanUserId,
            string orderIdentifier,
            string rejectionReason,
            CancellationToken cancellationToken = default);
    }

    public interface IMiddlemanIncomingOrderService
    {
        Task<IncomingOrderOperationResult<MiddlemanIncomingOrderPageDto<MiddlemanIncomingVendorOrderDto>>> GetVendorOrdersAsync(
            long middlemanUserId,
            MiddlemanIncomingOrderQueryDto query,
            bool historyOnly = false,
            CancellationToken cancellationToken = default);

        Task<IncomingOrderOperationResult<MiddlemanIncomingVendorOrderDetailDto>> GetVendorOrderByIdAsync(
            long middlemanUserId,
            string orderIdentifier,
            CancellationToken cancellationToken = default);

        Task<IncomingOrderOperationResult<MiddlemanIncomingVendorOrderDetailDto>> AcceptVendorOrderAsync(
            long middlemanUserId,
            string orderIdentifier,
            CancellationToken cancellationToken = default);

        Task<IncomingOrderOperationResult<MiddlemanIncomingVendorOrderDetailDto>> RejectVendorOrderAsync(
            long middlemanUserId,
            string orderIdentifier,
            RejectIncomingOrderRequestDto? request,
            CancellationToken cancellationToken = default);

        Task<IncomingOrderOperationResult<MiddlemanIncomingOrderPageDto<MiddlemanIncomingCustomerOrderDto>>> GetCustomerOrdersAsync(
            long middlemanUserId,
            MiddlemanIncomingOrderQueryDto query,
            bool historyOnly = false,
            CancellationToken cancellationToken = default);

        Task<IncomingOrderOperationResult<MiddlemanIncomingCustomerOrderDetailDto>> GetCustomerOrderByIdAsync(
            long middlemanUserId,
            string orderIdentifier,
            CancellationToken cancellationToken = default);

        Task<IncomingOrderOperationResult<MiddlemanIncomingCustomerOrderDetailDto>> AcceptCustomerOrderAsync(
            long middlemanUserId,
            string orderIdentifier,
            CancellationToken cancellationToken = default);

        Task<IncomingOrderOperationResult<MiddlemanIncomingCustomerOrderDetailDto>> RejectCustomerOrderAsync(
            long middlemanUserId,
            string orderIdentifier,
            RejectIncomingOrderRequestDto? request,
            CancellationToken cancellationToken = default);
    }
}
