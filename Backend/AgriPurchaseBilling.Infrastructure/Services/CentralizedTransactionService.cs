using System;
using System.Collections.Generic;
using System.Threading;
using System.Threading.Tasks;
using AgriPurchaseBilling.Application.DTOs;
using AgriPurchaseBilling.Application.Interfaces;
using AgriPurchaseBilling.Infrastructure.Data;
using AgriPurchaseBilling.Infrastructure.Repositories;

namespace AgriPurchaseBilling.Infrastructure.Services
{
    public sealed class CentralizedTransactionService : ICentralizedTransactionService
    {
        private readonly VendorPortalDb _db;

        public CentralizedTransactionService(VendorPortalDb db)
        {
            _db = db;
        }

        public async Task<CentralizedTransactionPageDto> GetTransactionsAsync(
            string portalRole,
            long userId,
            CentralizedTransactionQueryDto query,
            CancellationToken ct = default)
        {
            var page = query.Page < 1 ? 1 : query.Page;
            var pageSize = query.PageSize < 1 ? 50 : Math.Min(query.PageSize, 500);
            var endExclusive = query.ToDate?.Date.AddDays(1);

            return await _db.ProcAsync(
                "sp_VM_GetTransactions",
                new (string, object?)[]
                {
                    ("p_portal_role", portalRole),
                    ("p_user_id", userId),
                    ("p_direction", Args.Clean(query.Direction) ?? "All"),
                    ("p_search", Args.Clean(query.Search)),
                    ("p_transaction_status", Args.Clean(query.TransactionStatus) ?? "All"),
                    ("p_payment_status", Args.Clean(query.PaymentStatus) ?? "All"),
                    ("p_sender_role", Args.Clean(query.SenderRole) ?? "All"),
                    ("p_receiver_role", Args.Clean(query.ReceiverRole) ?? "All"),
                    ("p_product", Args.Clean(query.Product)),
                    ("p_from_date", query.FromDate?.Date),
                    ("p_to_date", endExclusive),
                    ("p_page", page),
                    ("p_page_size", pageSize)
                },
                async reader =>
                {
                    var summary = await RowMapper.ReadFirstAsync<CentralizedTransactionSummaryDto>(reader)
                                  ?? new CentralizedTransactionSummaryDto();
                    var items = await reader.NextResultAsync(ct)
                        ? await RowMapper.ReadListAsync<CentralizedTransactionDto>(reader)
                        : new List<CentralizedTransactionDto>();

                    return new CentralizedTransactionPageDto
                    {
                        Summary = summary,
                        Items = items,
                        Page = page,
                        PageSize = pageSize
                    };
                },
                ct);
        }

        public Task<CentralizedTransactionDto?> GetTransactionByIdAsync(
            string portalRole,
            long userId,
            string transactionId,
            CancellationToken ct = default)
        {
            return _db.ProcAsync(
                "sp_VM_GetTransactionById",
                new (string, object?)[]
                {
                    ("p_portal_role", portalRole),
                    ("p_user_id", userId),
                    ("p_transaction_id", transactionId)
                },
                RowMapper.ReadFirstAsync<CentralizedTransactionDto>,
                ct);
        }

        public Task UpsertAsync(
            UpsertCentralizedTransactionRequest request,
            CancellationToken ct = default)
        {
            return _db.ProcAsync(
                "sp_VM_UpsertCentralizedTransaction",
                new (string, object?)[]
                {
                    ("p_transaction_id", request.TransactionId),
                    ("p_source_type", request.SourceType),
                    ("p_order_reference", request.OrderReference),
                    ("p_sender_role", request.SenderRole),
                    ("p_sender_user_id", request.SenderUserId),
                    ("p_sender_entity_id", request.SenderEntityId),
                    ("p_sender_name", request.SenderName),
                    ("p_sender_code", request.SenderCode),
                    ("p_sender_mobile", request.SenderMobile),
                    ("p_receiver_role", request.ReceiverRole),
                    ("p_receiver_user_id", request.ReceiverUserId),
                    ("p_receiver_entity_id", request.ReceiverEntityId),
                    ("p_receiver_name", request.ReceiverName),
                    ("p_receiver_code", request.ReceiverCode),
                    ("p_receiver_mobile", request.ReceiverMobile),
                    ("p_product_name", request.ProductName),
                    ("p_variety", request.Variety),
                    ("p_quantity", request.Quantity),
                    ("p_unit", request.Unit),
                    ("p_unit_price", request.UnitPrice),
                    ("p_total_amount", request.TotalAmount),
                    ("p_paid_amount", request.PaidAmount),
                    ("p_outstanding_amount", request.OutstandingAmount),
                    ("p_transaction_status", request.TransactionStatus),
                    ("p_payment_status", request.PaymentStatus),
                    ("p_otp_status", request.OtpStatus),
                    ("p_rejection_reason", request.RejectionReason),
                    ("p_transaction_date", request.TransactionDate),
                    ("p_decision_at", request.DecisionAt)
                },
                _ => Task.FromResult(0),
                ct);
        }

        public Task SyncPaymentByTransactionIdAsync(
            string transactionId,
            decimal paymentDelta,
            string? paymentMode,
            string? referenceNo,
            string sourcePortal,
            CancellationToken ct = default)
        {
            if (string.IsNullOrWhiteSpace(transactionId) || paymentDelta <= 0)
            {
                return Task.CompletedTask;
            }

            return _db.ProcAsync(
                "sp_VM_SyncPaymentByTransactionId",
                new (string, object?)[]
                {
                    ("p_transaction_id", transactionId.Trim()),
                    ("p_payment_delta", paymentDelta),
                    ("p_payment_mode", Args.Clean(paymentMode)),
                    ("p_reference_no", Args.Clean(referenceNo)),
                    ("p_source_portal", sourcePortal)
                },
                _ => Task.FromResult(0),
                ct);
        }
    }
}
