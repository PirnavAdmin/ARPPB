using System;
using System.Collections.Generic;
using System.Data.Common;
using System.Threading;
using System.Threading.Tasks;
using AgriPurchaseBilling.Application.DTOs;
using AgriPurchaseBilling.Application.Interfaces;
using AgriPurchaseBilling.Infrastructure.Data;

namespace AgriPurchaseBilling.Infrastructure.Repositories
{
    public sealed class MiddlemanIncomingOrderRepository : IMiddlemanIncomingOrderRepository
    {
        private readonly VendorPortalDb _db;

        public MiddlemanIncomingOrderRepository(VendorPortalDb db)
        {
            _db = db;
        }

        public Task<MiddlemanIncomingOrderPageDto<MiddlemanIncomingVendorOrderDto>> GetVendorOrdersAsync(
            long middlemanUserId,
            string? status,
            DateTime? startDate,
            DateTime? endDateExclusive,
            string? search,
            bool historyOnly,
            int page,
            int pageSize,
            CancellationToken cancellationToken = default)
        {
            return _db.ProcAsync(
                "sp_MiddlemanGetIncomingVendorOrders",
                new (string, object?)[]
                {
                    ("p_middleman_user_id", middlemanUserId),
                    ("p_status", status),
                    ("p_start_date", startDate),
                    ("p_end_date", endDateExclusive),
                    ("p_search", search),
                    ("p_history_only", historyOnly ? 1 : 0),
                    ("p_page", page),
                    ("p_page_size", pageSize)
                },
                reader => ReadPagedAsync<MiddlemanIncomingVendorOrderDto>(reader, page, pageSize, cancellationToken),
                cancellationToken);
        }

        public Task<MiddlemanIncomingVendorOrderDetailDto?> GetVendorOrderByIdAsync(
            long middlemanUserId,
            string orderIdentifier,
            CancellationToken cancellationToken = default)
        {
            return _db.ProcAsync(
                "sp_MiddlemanGetIncomingVendorOrderById",
                new (string, object?)[]
                {
                    ("p_middleman_user_id", middlemanUserId),
                    ("p_order_identifier", orderIdentifier)
                },
                RowMapper.ReadFirstAsync<MiddlemanIncomingVendorOrderDetailDto>,
                cancellationToken);
        }

        public Task<MiddlemanIncomingVendorOrderDetailDto?> AcceptVendorOrderAsync(
            long middlemanUserId,
            string orderIdentifier,
            CancellationToken cancellationToken = default)
        {
            return _db.ProcAsync(
                "sp_MiddlemanAcceptIncomingVendorOrder",
                new (string, object?)[]
                {
                    ("p_middleman_user_id", middlemanUserId),
                    ("p_order_identifier", orderIdentifier)
                },
                RowMapper.ReadFirstAsync<MiddlemanIncomingVendorOrderDetailDto>,
                cancellationToken);
        }

        public Task<MiddlemanIncomingVendorOrderDetailDto?> RejectVendorOrderAsync(
            long middlemanUserId,
            string orderIdentifier,
            string rejectionReason,
            CancellationToken cancellationToken = default)
        {
            return _db.ProcAsync(
                "sp_MiddlemanRejectIncomingVendorOrder",
                new (string, object?)[]
                {
                    ("p_middleman_user_id", middlemanUserId),
                    ("p_order_identifier", orderIdentifier),
                    ("p_rejection_reason", rejectionReason)
                },
                RowMapper.ReadFirstAsync<MiddlemanIncomingVendorOrderDetailDto>,
                cancellationToken);
        }

        public Task<MiddlemanIncomingOrderPageDto<MiddlemanIncomingCustomerOrderDto>> GetCustomerOrdersAsync(
            long middlemanUserId,
            string? status,
            DateTime? startDate,
            DateTime? endDateExclusive,
            string? search,
            bool historyOnly,
            int page,
            int pageSize,
            CancellationToken cancellationToken = default)
        {
            return _db.ProcAsync(
                "sp_MiddlemanGetIncomingCustomerOrders",
                new (string, object?)[]
                {
                    ("p_middleman_user_id", middlemanUserId),
                    ("p_status", status),
                    ("p_start_date", startDate),
                    ("p_end_date", endDateExclusive),
                    ("p_search", search),
                    ("p_history_only", historyOnly ? 1 : 0),
                    ("p_page", page),
                    ("p_page_size", pageSize)
                },
                reader => ReadPagedAsync<MiddlemanIncomingCustomerOrderDto>(reader, page, pageSize, cancellationToken),
                cancellationToken);
        }

        public Task<MiddlemanIncomingCustomerOrderDetailDto?> GetCustomerOrderByIdAsync(
            long middlemanUserId,
            string orderIdentifier,
            CancellationToken cancellationToken = default)
        {
            return _db.ProcAsync(
                "sp_MiddlemanGetIncomingCustomerOrderById",
                new (string, object?)[]
                {
                    ("p_middleman_user_id", middlemanUserId),
                    ("p_order_identifier", orderIdentifier)
                },
                RowMapper.ReadFirstAsync<MiddlemanIncomingCustomerOrderDetailDto>,
                cancellationToken);
        }

        public Task<MiddlemanIncomingCustomerOrderDetailDto?> AcceptCustomerOrderAsync(
            long middlemanUserId,
            string orderIdentifier,
            CancellationToken cancellationToken = default)
        {
            return _db.ProcAsync(
                "sp_MiddlemanAcceptIncomingCustomerOrder",
                new (string, object?)[]
                {
                    ("p_middleman_user_id", middlemanUserId),
                    ("p_order_identifier", orderIdentifier)
                },
                RowMapper.ReadFirstAsync<MiddlemanIncomingCustomerOrderDetailDto>,
                cancellationToken);
        }

        public Task<MiddlemanIncomingCustomerOrderDetailDto?> RejectCustomerOrderAsync(
            long middlemanUserId,
            string orderIdentifier,
            string rejectionReason,
            CancellationToken cancellationToken = default)
        {
            return _db.ProcAsync(
                "sp_MiddlemanRejectIncomingCustomerOrder",
                new (string, object?)[]
                {
                    ("p_middleman_user_id", middlemanUserId),
                    ("p_order_identifier", orderIdentifier),
                    ("p_rejection_reason", rejectionReason)
                },
                RowMapper.ReadFirstAsync<MiddlemanIncomingCustomerOrderDetailDto>,
                cancellationToken);
        }

        private static async Task<MiddlemanIncomingOrderPageDto<T>> ReadPagedAsync<T>(
            DbDataReader reader,
            int page,
            int pageSize,
            CancellationToken cancellationToken) where T : new()
        {
            var counts = await RowMapper.ReadFirstAsync<MiddlemanIncomingOrderCountsDto>(reader)
                         ?? new MiddlemanIncomingOrderCountsDto();

            var items = await reader.NextResultAsync(cancellationToken)
                ? await RowMapper.ReadListAsync<T>(reader)
                : new List<T>();

            var totalPages = counts.TotalCount == 0
                ? 0
                : (int)Math.Ceiling(counts.TotalCount / (double)pageSize);

            return new MiddlemanIncomingOrderPageDto<T>
            {
                Items = items,
                TotalCount = counts.TotalCount,
                PendingCount = counts.PendingCount,
                AcceptedCount = counts.AcceptedCount,
                RejectedCount = counts.RejectedCount,
                Page = page,
                PageSize = pageSize,
                TotalPages = totalPages,
                HasNextPage = page < totalPages,
                HasPreviousPage = page > 1 && counts.TotalCount > 0
            };
        }
    }
}
