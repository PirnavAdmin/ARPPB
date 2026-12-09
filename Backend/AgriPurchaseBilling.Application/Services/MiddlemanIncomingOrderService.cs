using System;
using System.Collections.Generic;
using System.Threading;
using System.Threading.Tasks;
using AgriPurchaseBilling.Application.DTOs;
using AgriPurchaseBilling.Application.Interfaces;
using AgriPurchaseBilling.Application.Interfaces.VendorPortal;
using Microsoft.Extensions.Logging;

namespace AgriPurchaseBilling.Application.Services
{
    public sealed class MiddlemanIncomingOrderService : IMiddlemanIncomingOrderService
    {
        private static readonly HashSet<string> AllowedStatuses = new(StringComparer.OrdinalIgnoreCase)
        {
            "Pending",
            "Accepted",
            "Rejected"
        };

        private static readonly HashSet<string> AllowedHistoryStatuses = new(StringComparer.OrdinalIgnoreCase)
        {
            "Accepted",
            "Rejected"
        };

        private readonly IMiddlemanIncomingOrderRepository _repository;
        private readonly ILogger<MiddlemanIncomingOrderService> _logger;

        public MiddlemanIncomingOrderService(
            IMiddlemanIncomingOrderRepository repository,
            ILogger<MiddlemanIncomingOrderService> logger)
        {
            _repository = repository;
            _logger = logger;
        }

        public async Task<IncomingOrderOperationResult<MiddlemanIncomingOrderPageDto<MiddlemanIncomingVendorOrderDto>>> GetVendorOrdersAsync(
            long middlemanUserId,
            MiddlemanIncomingOrderQueryDto query,
            bool historyOnly = false,
            CancellationToken cancellationToken = default)
        {
            var validation = ValidateQuery(middlemanUserId, query, historyOnly, out var status, out var effectiveHistoryOnly, out var startDate, out var endDateExclusive, out var search, out var page, out var pageSize);
            if (validation != null)
            {
                return IncomingOrderOperationResult<MiddlemanIncomingOrderPageDto<MiddlemanIncomingVendorOrderDto>>.Fail(400, validation);
            }

            try
            {
                var result = await _repository.GetVendorOrdersAsync(
                    middlemanUserId, status, startDate, endDateExclusive, search, effectiveHistoryOnly, page, pageSize, cancellationToken);

                _logger.LogInformation(
                    "Retrieved {Count}/{Total} incoming Vendor orders (historyOnly={HistoryOnly}) for MiddlemanUserId={MiddlemanUserId}",
                    result.Items.Count, result.TotalCount, effectiveHistoryOnly, middlemanUserId);

                return IncomingOrderOperationResult<MiddlemanIncomingOrderPageDto<MiddlemanIncomingVendorOrderDto>>.Ok(
                    result,
                    effectiveHistoryOnly ? "Vendor incoming order history retrieved successfully." : "Vendor incoming orders retrieved successfully.");
            }
            catch (VendorPortalException ex)
            {
                _logger.LogWarning("Vendor incoming orders query failed ({StatusCode}) for MiddlemanUserId={MiddlemanUserId}: {Message}",
                    ex.StatusCode, middlemanUserId, ex.Message);
                return IncomingOrderOperationResult<MiddlemanIncomingOrderPageDto<MiddlemanIncomingVendorOrderDto>>.Fail(ex.StatusCode, ex.Message);
            }
            catch (Exception ex)
            {
                _logger.LogError(ex, "Unexpected error retrieving incoming Vendor orders for MiddlemanUserId={MiddlemanUserId}", middlemanUserId);
                return IncomingOrderOperationResult<MiddlemanIncomingOrderPageDto<MiddlemanIncomingVendorOrderDto>>.Fail(
                    500, "An unexpected error occurred while retrieving incoming vendor orders.");
            }
        }

        public async Task<IncomingOrderOperationResult<MiddlemanIncomingVendorOrderDetailDto>> GetVendorOrderByIdAsync(
            long middlemanUserId,
            string orderIdentifier,
            CancellationToken cancellationToken = default)
        {
            if (middlemanUserId <= 0)
            {
                return IncomingOrderOperationResult<MiddlemanIncomingVendorOrderDetailDto>.Fail(401, "Invalid authenticated middleman identity.");
            }

            if (string.IsNullOrWhiteSpace(orderIdentifier))
            {
                return IncomingOrderOperationResult<MiddlemanIncomingVendorOrderDetailDto>.Fail(400, "Order identifier is required.");
            }

            try
            {
                var order = await _repository.GetVendorOrderByIdAsync(middlemanUserId, orderIdentifier.Trim(), cancellationToken);
                if (order == null)
                {
                    return IncomingOrderOperationResult<MiddlemanIncomingVendorOrderDetailDto>.Fail(404, "Incoming vendor order not found.");
                }

                return IncomingOrderOperationResult<MiddlemanIncomingVendorOrderDetailDto>.Ok(order, "Incoming vendor order details retrieved successfully.");
            }
            catch (VendorPortalException ex)
            {
                return IncomingOrderOperationResult<MiddlemanIncomingVendorOrderDetailDto>.Fail(ex.StatusCode, ex.Message);
            }
            catch (Exception ex)
            {
                _logger.LogError(ex, "Unexpected error retrieving incoming Vendor order {OrderId} for MiddlemanUserId={MiddlemanUserId}",
                    orderIdentifier, middlemanUserId);
                return IncomingOrderOperationResult<MiddlemanIncomingVendorOrderDetailDto>.Fail(
                    500, "An unexpected error occurred while retrieving incoming vendor order details.");
            }
        }

        public async Task<IncomingOrderOperationResult<MiddlemanIncomingVendorOrderDetailDto>> AcceptVendorOrderAsync(
            long middlemanUserId,
            string orderIdentifier,
            CancellationToken cancellationToken = default)
        {
            if (middlemanUserId <= 0)
            {
                return IncomingOrderOperationResult<MiddlemanIncomingVendorOrderDetailDto>.Fail(401, "Invalid authenticated middleman identity.");
            }

            if (string.IsNullOrWhiteSpace(orderIdentifier))
            {
                return IncomingOrderOperationResult<MiddlemanIncomingVendorOrderDetailDto>.Fail(400, "Order identifier is required.");
            }

            try
            {
                var updated = await _repository.AcceptVendorOrderAsync(middlemanUserId, orderIdentifier.Trim(), cancellationToken);
                if (updated == null)
                {
                    return IncomingOrderOperationResult<MiddlemanIncomingVendorOrderDetailDto>.Fail(404, "Incoming vendor order not found.");
                }

                _logger.LogInformation(
                    "MiddlemanUserId={MiddlemanUserId} accepted incoming Vendor order {OrderCode} (Id={OrderId})",
                    middlemanUserId, updated.OrderCode, updated.OrderId);

                return IncomingOrderOperationResult<MiddlemanIncomingVendorOrderDetailDto>.Ok(updated, "Incoming vendor order accepted successfully.");
            }
            catch (VendorPortalException ex)
            {
                _logger.LogWarning("Accept incoming Vendor order {OrderId} rejected ({StatusCode}) for MiddlemanUserId={MiddlemanUserId}: {Message}",
                    orderIdentifier, ex.StatusCode, middlemanUserId, ex.Message);
                return IncomingOrderOperationResult<MiddlemanIncomingVendorOrderDetailDto>.Fail(ex.StatusCode, ex.Message);
            }
            catch (Exception ex)
            {
                _logger.LogError(ex, "Unexpected error accepting incoming Vendor order {OrderId} for MiddlemanUserId={MiddlemanUserId}",
                    orderIdentifier, middlemanUserId);
                return IncomingOrderOperationResult<MiddlemanIncomingVendorOrderDetailDto>.Fail(
                    500, "An unexpected error occurred while accepting the incoming vendor order.");
            }
        }

        public async Task<IncomingOrderOperationResult<MiddlemanIncomingVendorOrderDetailDto>> RejectVendorOrderAsync(
            long middlemanUserId,
            string orderIdentifier,
            RejectIncomingOrderRequestDto? request,
            CancellationToken cancellationToken = default)
        {
            if (middlemanUserId <= 0)
            {
                return IncomingOrderOperationResult<MiddlemanIncomingVendorOrderDetailDto>.Fail(401, "Invalid authenticated middleman identity.");
            }

            if (string.IsNullOrWhiteSpace(orderIdentifier))
            {
                return IncomingOrderOperationResult<MiddlemanIncomingVendorOrderDetailDto>.Fail(400, "Order identifier is required.");
            }

            var reasonValidation = ValidateRejectionReason(request, out var cleanReason);
            if (reasonValidation != null)
            {
                return IncomingOrderOperationResult<MiddlemanIncomingVendorOrderDetailDto>.Fail(400, reasonValidation);
            }

            try
            {
                var updated = await _repository.RejectVendorOrderAsync(middlemanUserId, orderIdentifier.Trim(), cleanReason, cancellationToken);
                if (updated == null)
                {
                    return IncomingOrderOperationResult<MiddlemanIncomingVendorOrderDetailDto>.Fail(404, "Incoming vendor order not found.");
                }

                _logger.LogInformation(
                    "MiddlemanUserId={MiddlemanUserId} rejected incoming Vendor order {OrderCode} (Id={OrderId})",
                    middlemanUserId, updated.OrderCode, updated.OrderId);

                return IncomingOrderOperationResult<MiddlemanIncomingVendorOrderDetailDto>.Ok(updated, "Incoming vendor order rejected successfully.");
            }
            catch (VendorPortalException ex)
            {
                _logger.LogWarning("Reject incoming Vendor order {OrderId} rejected ({StatusCode}) for MiddlemanUserId={MiddlemanUserId}: {Message}",
                    orderIdentifier, ex.StatusCode, middlemanUserId, ex.Message);
                return IncomingOrderOperationResult<MiddlemanIncomingVendorOrderDetailDto>.Fail(ex.StatusCode, ex.Message);
            }
            catch (Exception ex)
            {
                _logger.LogError(ex, "Unexpected error rejecting incoming Vendor order {OrderId} for MiddlemanUserId={MiddlemanUserId}",
                    orderIdentifier, middlemanUserId);
                return IncomingOrderOperationResult<MiddlemanIncomingVendorOrderDetailDto>.Fail(
                    500, "An unexpected error occurred while rejecting the incoming vendor order.");
            }
        }

        public async Task<IncomingOrderOperationResult<MiddlemanIncomingOrderPageDto<MiddlemanIncomingCustomerOrderDto>>> GetCustomerOrdersAsync(
            long middlemanUserId,
            MiddlemanIncomingOrderQueryDto query,
            bool historyOnly = false,
            CancellationToken cancellationToken = default)
        {
            var validation = ValidateQuery(middlemanUserId, query, historyOnly, out var status, out var effectiveHistoryOnly, out var startDate, out var endDateExclusive, out var search, out var page, out var pageSize);
            if (validation != null)
            {
                return IncomingOrderOperationResult<MiddlemanIncomingOrderPageDto<MiddlemanIncomingCustomerOrderDto>>.Fail(400, validation);
            }

            try
            {
                var result = await _repository.GetCustomerOrdersAsync(
                    middlemanUserId, status, startDate, endDateExclusive, search, effectiveHistoryOnly, page, pageSize, cancellationToken);

                _logger.LogInformation(
                    "Retrieved {Count}/{Total} incoming Customer orders (historyOnly={HistoryOnly}) for MiddlemanUserId={MiddlemanUserId}",
                    result.Items.Count, result.TotalCount, effectiveHistoryOnly, middlemanUserId);

                return IncomingOrderOperationResult<MiddlemanIncomingOrderPageDto<MiddlemanIncomingCustomerOrderDto>>.Ok(
                    result,
                    effectiveHistoryOnly ? "Customer incoming order history retrieved successfully." : "Customer incoming orders retrieved successfully.");
            }
            catch (VendorPortalException ex)
            {
                _logger.LogWarning("Customer incoming orders query failed ({StatusCode}) for MiddlemanUserId={MiddlemanUserId}: {Message}",
                    ex.StatusCode, middlemanUserId, ex.Message);
                return IncomingOrderOperationResult<MiddlemanIncomingOrderPageDto<MiddlemanIncomingCustomerOrderDto>>.Fail(ex.StatusCode, ex.Message);
            }
            catch (Exception ex)
            {
                _logger.LogError(ex, "Unexpected error retrieving incoming Customer orders for MiddlemanUserId={MiddlemanUserId}", middlemanUserId);
                return IncomingOrderOperationResult<MiddlemanIncomingOrderPageDto<MiddlemanIncomingCustomerOrderDto>>.Fail(
                    500, "An unexpected error occurred while retrieving incoming customer orders.");
            }
        }

        public async Task<IncomingOrderOperationResult<MiddlemanIncomingCustomerOrderDetailDto>> GetCustomerOrderByIdAsync(
            long middlemanUserId,
            string orderIdentifier,
            CancellationToken cancellationToken = default)
        {
            if (middlemanUserId <= 0)
            {
                return IncomingOrderOperationResult<MiddlemanIncomingCustomerOrderDetailDto>.Fail(401, "Invalid authenticated middleman identity.");
            }

            if (string.IsNullOrWhiteSpace(orderIdentifier))
            {
                return IncomingOrderOperationResult<MiddlemanIncomingCustomerOrderDetailDto>.Fail(400, "Order identifier is required.");
            }

            try
            {
                var order = await _repository.GetCustomerOrderByIdAsync(middlemanUserId, orderIdentifier.Trim(), cancellationToken);
                if (order == null)
                {
                    return IncomingOrderOperationResult<MiddlemanIncomingCustomerOrderDetailDto>.Fail(404, "Incoming customer order not found.");
                }

                return IncomingOrderOperationResult<MiddlemanIncomingCustomerOrderDetailDto>.Ok(order, "Incoming customer order details retrieved successfully.");
            }
            catch (VendorPortalException ex)
            {
                return IncomingOrderOperationResult<MiddlemanIncomingCustomerOrderDetailDto>.Fail(ex.StatusCode, ex.Message);
            }
            catch (Exception ex)
            {
                _logger.LogError(ex, "Unexpected error retrieving incoming Customer order {OrderId} for MiddlemanUserId={MiddlemanUserId}",
                    orderIdentifier, middlemanUserId);
                return IncomingOrderOperationResult<MiddlemanIncomingCustomerOrderDetailDto>.Fail(
                    500, "An unexpected error occurred while retrieving incoming customer order details.");
            }
        }

        public async Task<IncomingOrderOperationResult<MiddlemanIncomingCustomerOrderDetailDto>> AcceptCustomerOrderAsync(
            long middlemanUserId,
            string orderIdentifier,
            CancellationToken cancellationToken = default)
        {
            if (middlemanUserId <= 0)
            {
                return IncomingOrderOperationResult<MiddlemanIncomingCustomerOrderDetailDto>.Fail(401, "Invalid authenticated middleman identity.");
            }

            if (string.IsNullOrWhiteSpace(orderIdentifier))
            {
                return IncomingOrderOperationResult<MiddlemanIncomingCustomerOrderDetailDto>.Fail(400, "Order identifier is required.");
            }

            try
            {
                var updated = await _repository.AcceptCustomerOrderAsync(middlemanUserId, orderIdentifier.Trim(), cancellationToken);
                if (updated == null)
                {
                    return IncomingOrderOperationResult<MiddlemanIncomingCustomerOrderDetailDto>.Fail(404, "Incoming customer order not found.");
                }

                _logger.LogInformation(
                    "MiddlemanUserId={MiddlemanUserId} accepted incoming Customer order {OrderCode} (Id={OrderId})",
                    middlemanUserId, updated.OrderCode, updated.OrderId);

                return IncomingOrderOperationResult<MiddlemanIncomingCustomerOrderDetailDto>.Ok(updated, "Incoming customer order accepted successfully.");
            }
            catch (VendorPortalException ex)
            {
                _logger.LogWarning("Accept incoming Customer order {OrderId} rejected ({StatusCode}) for MiddlemanUserId={MiddlemanUserId}: {Message}",
                    orderIdentifier, ex.StatusCode, middlemanUserId, ex.Message);
                return IncomingOrderOperationResult<MiddlemanIncomingCustomerOrderDetailDto>.Fail(ex.StatusCode, ex.Message);
            }
            catch (Exception ex)
            {
                _logger.LogError(ex, "Unexpected error accepting incoming Customer order {OrderId} for MiddlemanUserId={MiddlemanUserId}",
                    orderIdentifier, middlemanUserId);
                return IncomingOrderOperationResult<MiddlemanIncomingCustomerOrderDetailDto>.Fail(
                    500, "An unexpected error occurred while accepting the incoming customer order.");
            }
        }

        public async Task<IncomingOrderOperationResult<MiddlemanIncomingCustomerOrderDetailDto>> RejectCustomerOrderAsync(
            long middlemanUserId,
            string orderIdentifier,
            RejectIncomingOrderRequestDto? request,
            CancellationToken cancellationToken = default)
        {
            if (middlemanUserId <= 0)
            {
                return IncomingOrderOperationResult<MiddlemanIncomingCustomerOrderDetailDto>.Fail(401, "Invalid authenticated middleman identity.");
            }

            if (string.IsNullOrWhiteSpace(orderIdentifier))
            {
                return IncomingOrderOperationResult<MiddlemanIncomingCustomerOrderDetailDto>.Fail(400, "Order identifier is required.");
            }

            var reasonValidation = ValidateRejectionReason(request, out var cleanReason);
            if (reasonValidation != null)
            {
                return IncomingOrderOperationResult<MiddlemanIncomingCustomerOrderDetailDto>.Fail(400, reasonValidation);
            }

            try
            {
                var updated = await _repository.RejectCustomerOrderAsync(middlemanUserId, orderIdentifier.Trim(), cleanReason, cancellationToken);
                if (updated == null)
                {
                    return IncomingOrderOperationResult<MiddlemanIncomingCustomerOrderDetailDto>.Fail(404, "Incoming customer order not found.");
                }

                _logger.LogInformation(
                    "MiddlemanUserId={MiddlemanUserId} rejected incoming Customer order {OrderCode} (Id={OrderId})",
                    middlemanUserId, updated.OrderCode, updated.OrderId);

                return IncomingOrderOperationResult<MiddlemanIncomingCustomerOrderDetailDto>.Ok(updated, "Incoming customer order rejected successfully.");
            }
            catch (VendorPortalException ex)
            {
                _logger.LogWarning("Reject incoming Customer order {OrderId} rejected ({StatusCode}) for MiddlemanUserId={MiddlemanUserId}: {Message}",
                    orderIdentifier, ex.StatusCode, middlemanUserId, ex.Message);
                return IncomingOrderOperationResult<MiddlemanIncomingCustomerOrderDetailDto>.Fail(ex.StatusCode, ex.Message);
            }
            catch (Exception ex)
            {
                _logger.LogError(ex, "Unexpected error rejecting incoming Customer order {OrderId} for MiddlemanUserId={MiddlemanUserId}",
                    orderIdentifier, middlemanUserId);
                return IncomingOrderOperationResult<MiddlemanIncomingCustomerOrderDetailDto>.Fail(
                    500, "An unexpected error occurred while rejecting the incoming customer order.");
            }
        }

        private static string? ValidateQuery(
            long middlemanUserId,
            MiddlemanIncomingOrderQueryDto? query,
            bool historyOnly,
            out string? normalizedStatus,
            out bool effectiveHistoryOnly,
            out DateTime? startDate,
            out DateTime? endDateExclusive,
            out string? search,
            out int page,
            out int pageSize)
        {
            normalizedStatus = null;
            effectiveHistoryOnly = historyOnly;
            startDate = null;
            endDateExclusive = null;
            search = null;
            page = 1;
            pageSize = 20;

            if (middlemanUserId <= 0)
            {
                return "Invalid authenticated middleman identity.";
            }

            query ??= new MiddlemanIncomingOrderQueryDto();

            if (!string.IsNullOrWhiteSpace(query.Status))
            {
                var trimmed = query.Status.Trim();
                if (string.Equals(trimmed, "History", StringComparison.OrdinalIgnoreCase))
                {
                    effectiveHistoryOnly = true;
                }
                else if (!string.Equals(trimmed, "All", StringComparison.OrdinalIgnoreCase))
                {
                    var validSet = effectiveHistoryOnly ? AllowedHistoryStatuses : AllowedStatuses;
                    if (!validSet.Contains(trimmed))
                    {
                        return effectiveHistoryOnly
                            ? "Invalid status filter for history. Allowed values are: Accepted, Rejected, History, All."
                            : "Invalid status filter. Allowed values are: Pending, Accepted, Rejected, History, All.";
                    }
                    normalizedStatus = char.ToUpperInvariant(trimmed[0]) + trimmed[1..].ToLowerInvariant();
                }
            }

            if (query.StartDate.HasValue && query.EndDate.HasValue && query.StartDate.Value.Date > query.EndDate.Value.Date)
            {
                return "StartDate cannot be later than EndDate.";
            }

            startDate = query.StartDate?.Date;
            endDateExclusive = query.EndDate?.Date.AddDays(1);
            search = string.IsNullOrWhiteSpace(query.Search) ? null : query.Search.Trim();

            if (query.Page < 1)
            {
                return "Page must be greater than or equal to 1.";
            }
            if (query.PageSize < 1 || query.PageSize > 100)
            {
                return "PageSize must be between 1 and 100.";
            }

            page = query.Page;
            pageSize = query.PageSize;
            return null;
        }

        private static string? ValidateRejectionReason(RejectIncomingOrderRequestDto? request, out string cleanReason)
        {
            cleanReason = request?.RejectionReason?.Trim() ?? string.Empty;
            if (string.IsNullOrWhiteSpace(cleanReason))
            {
                return "Rejection reason is required.";
            }
            if (cleanReason.Length < 3)
            {
                return "Rejection reason must be at least 3 characters.";
            }
            if (cleanReason.Length > 500)
            {
                return "Rejection reason cannot exceed 500 characters.";
            }
            return null;
        }
    }
}
