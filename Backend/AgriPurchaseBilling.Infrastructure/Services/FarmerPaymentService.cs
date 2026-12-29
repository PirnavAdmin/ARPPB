using System;
using System.Collections.Generic;
using System.Threading;
using System.Threading.Tasks;
using AgriPurchaseBilling.Application.DTOs;
using AgriPurchaseBilling.Application.Interfaces;
using AgriPurchaseBilling.Domain.Entities;
using AgriPurchaseBilling.Infrastructure.Data;
using Microsoft.EntityFrameworkCore;
using MySqlConnector;

namespace AgriPurchaseBilling.Infrastructure.Services
{
    /// <summary>
    /// Farmer payment summary, verification, and rejection backed by transactional
    /// MariaDB stored procedures (sp_farmer_order_payments_get / _verify / _reject).
    /// Supports both confirmed farmer_my_sales and pre-OTP FS- farmer_sell_products.
    /// </summary>
    public sealed class FarmerPaymentService : IFarmerPaymentService
    {
        private readonly AppDbContext _db;
        private readonly ICustomerNotificationRepository _customerNotifications;

        public FarmerPaymentService(AppDbContext db, ICustomerNotificationRepository customerNotifications)
        {
            _db = db;
            _customerNotifications = customerNotifications;
        }

        public async Task<ApiResponse<FarmerOrderPaymentDetailsDto>> GetOrderPaymentsAsync(
            long userId,
            string orderIdOrCode,
            CancellationToken ct = default)
        {
            var connStr = _db.Database.GetConnectionString();
            if (string.IsNullOrWhiteSpace(connStr))
            {
                return ApiResponse<FarmerOrderPaymentDetailsDto>.Fail("500|Database connection string is not configured.");
            }

            try
            {
                await using var conn = new MySqlConnection(connStr);
                await conn.OpenAsync(ct);

                var dto = await LoadPaymentsAsync(conn, userId, orderIdOrCode, ct);
                return dto == null
                    ? ApiResponse<FarmerOrderPaymentDetailsDto>.Fail("404|Order not found.")
                    : ApiResponse<FarmerOrderPaymentDetailsDto>.Ok(dto);
            }
            catch (MySqlException ex) when (ex.Number == 1644)
            {
                if (ex.Message.StartsWith("404|", StringComparison.OrdinalIgnoreCase))
                {
                    var fallback = await TryLoadNonCustomerOrderPaymentsAsync(userId, orderIdOrCode, ct);
                    if (fallback != null)
                    {
                        return ApiResponse<FarmerOrderPaymentDetailsDto>.Ok(fallback);
                    }
                }
                return ApiResponse<FarmerOrderPaymentDetailsDto>.Fail(ex.Message);
            }
        }

        public async Task<ApiResponse<FarmerOrderPaymentDetailsDto>> VerifyOrRejectPaymentAttemptAsync(
            long userId,
            string orderIdOrCode,
            long attemptId,
            FarmerVerifyPaymentRequestDto? request,
            CancellationToken ct = default)
        {
            var connStr = _db.Database.GetConnectionString();
            if (string.IsNullOrWhiteSpace(connStr))
            {
                return ApiResponse<FarmerOrderPaymentDetailsDto>.Fail("500|Database connection string is not configured.");
            }

            bool isReject = string.Equals(request?.Action?.Trim(), "Reject", StringComparison.OrdinalIgnoreCase);
            string cleanReason = string.IsNullOrWhiteSpace(request?.Reason)
                ? "Payment could not be verified."
                : request!.Reason!.Trim();
            if (cleanReason.Length > 500)
            {
                cleanReason = cleanReason[..500];
            }

            bool alreadyVerified = false;
            long? customerUserId = null;
            string? orderCode = null;
            string? trRef = null;
            decimal effectiveAmount = 0m;

            try
            {
                await using var conn = new MySqlConnection(connStr);
                await conn.OpenAsync(ct);

                string spName = isReject
                    ? "CALL sp_farmer_order_payment_attempt_reject(@p_user, @p_order_id, @p_attempt_id, @p_reason);"
                    : "CALL sp_farmer_order_payment_attempt_verify(@p_user, @p_order_id, @p_attempt_id);";

                await using (var cmd = new MySqlCommand(spName, conn))
                {
                    cmd.Parameters.AddWithValue("@p_user", userId);
                    cmd.Parameters.AddWithValue("@p_order_id", (orderIdOrCode ?? string.Empty).Trim());
                    cmd.Parameters.AddWithValue("@p_attempt_id", attemptId);
                    if (isReject)
                    {
                        cmd.Parameters.AddWithValue("@p_reason", cleanReason);
                    }

                    await using var r = await cmd.ExecuteReaderAsync(ct);
                    if (!await r.ReadAsync(ct))
                    {
                        return ApiResponse<FarmerOrderPaymentDetailsDto>.Fail("500|Failed to update payment attempt.");
                    }

                    alreadyVerified = Convert.ToInt32(r.GetValue(r.GetOrdinal("already_verified"))) != 0;
                    int cuOrd = r.GetOrdinal("customer_user_id");
                    customerUserId = r.IsDBNull(cuOrd) ? null : r.GetInt64(cuOrd);
                    int ocOrd = r.GetOrdinal("order_code");
                    orderCode = r.IsDBNull(ocOrd) ? null : r.GetString(ocOrd);
                    int refOrd = r.GetOrdinal("transaction_reference");
                    trRef = r.IsDBNull(refOrd) ? null : r.GetString(refOrd);
                    effectiveAmount = r.GetDecimal(r.GetOrdinal("effective_amount"));
                }

                var updated = await LoadPaymentsAsync(conn, userId, orderIdOrCode ?? string.Empty, ct);

                if (!alreadyVerified && customerUserId.HasValue && customerUserId.Value > 0 && !string.IsNullOrWhiteSpace(orderCode))
                {
                    await TryNotifyCustomerAsync(customerUserId.Value, orderCode!, !isReject, trRef, effectiveAmount, isReject ? cleanReason : null, ct);
                }

                string msg = alreadyVerified
                    ? "Payment already verified."
                    : (isReject ? "Payment rejected." : "Payment verified.");

                return updated == null
                    ? ApiResponse<FarmerOrderPaymentDetailsDto>.Fail("404|Order not found.")
                    : ApiResponse<FarmerOrderPaymentDetailsDto>.Ok(updated, msg);
            }
            catch (MySqlException ex) when (ex.Number == 1644)
            {
                if (ex.Message.StartsWith("404|", StringComparison.OrdinalIgnoreCase))
                {
                    var fallback = await TryLoadNonCustomerOrderPaymentsAsync(userId, orderIdOrCode, ct);
                    if (fallback != null)
                    {
                        return ApiResponse<FarmerOrderPaymentDetailsDto>.Ok(fallback);
                    }
                }
                return ApiResponse<FarmerOrderPaymentDetailsDto>.Fail(ex.Message);
            }
        }

        private async Task<FarmerOrderPaymentDetailsDto?> TryLoadNonCustomerOrderPaymentsAsync(
            long userId,
            string orderIdOrCode,
            CancellationToken ct)
        {
            var farmer = await _db.Farmers.AsNoTracking()
                .FirstOrDefaultAsync(f => f.UserId == userId, ct);
            if (farmer == null) return null;

            string cleanCode = (orderIdOrCode ?? string.Empty).Trim();
            if (string.IsNullOrWhiteSpace(cleanCode)) return null;

            var payment = await _db.CustomerPayments.AsNoTracking()
                .FirstOrDefaultAsync(p =>
                    p.SellerType == "Farmer" &&
                    p.SellerId == farmer.Id &&
                    p.OrderCode == cleanCode, ct);

            if (payment == null) return null;

            var attempts = await _db.CustomerPaymentAttempts.AsNoTracking()
                .Where(a => a.CustomerPaymentId == payment.Id)
                .OrderByDescending(a => a.SubmittedAt)
                .ToListAsync(ct);

            decimal confirmedPaid = payment.LegacyConfirmedBaseline + attempts
                .Where(a => a.AttemptStatus == "Verified" && (!payment.BaselineCutoffAttemptId.HasValue || a.Id > payment.BaselineCutoffAttemptId.Value))
                .Sum(a => a.Amount);
            decimal pendingAmount = attempts
                .Where(a => a.AttemptStatus == "Pending Verification")
                .Sum(a => a.Amount);
            decimal orderTotal = payment.Amount > 0m ? payment.Amount : confirmedPaid + pendingAmount;
            decimal remaining = Math.Max(0m, orderTotal - confirmedPaid);

            return new FarmerOrderPaymentDetailsDto
            {
                OrderId = payment.SaleId ?? 0,
                OrderCode = payment.OrderCode ?? cleanCode,
                OrderTotal = orderTotal,
                VerifiedPaidAmount = confirmedPaid,
                PendingVerificationAmount = pendingAmount,
                RemainingBalance = remaining,
                PaymentMode = payment.PaymentMode ?? "Full",
                PaymentStatus = payment.PaymentStatus ?? "Pending",
                Attempts = attempts.ConvertAll(a => new FarmerPaymentAttemptDto
                {
                    AttemptId = a.Id,
                    AttemptNumber = a.AttemptNumber,
                    PaymentMethod = a.PaymentMethod,
                    Amount = a.Amount,
                    UtrNumber = a.TransactionReference,
                    TransactionDate = a.TransactionDate,
                    VerificationStatus = a.AttemptStatus,
                    RejectionReason = a.RejectionReason,
                    SubmittedAt = a.SubmittedAt,
                    VerifiedAt = a.ReviewedAt
                })
            };
        }

        private static async Task<FarmerOrderPaymentDetailsDto?> LoadPaymentsAsync(
            MySqlConnection conn,
            long userId,
            string orderIdOrCode,
            CancellationToken ct)
        {
            await using var cmd = new MySqlCommand("CALL sp_farmer_order_payments_get(@p_user, @p_order_id);", conn);
            cmd.Parameters.AddWithValue("@p_user", userId);
            cmd.Parameters.AddWithValue("@p_order_id", (orderIdOrCode ?? string.Empty).Trim());

            await using var r = await cmd.ExecuteReaderAsync(ct);
            if (!await r.ReadAsync(ct))
            {
                return null;
            }

            var dto = new FarmerOrderPaymentDetailsDto
            {
                OrderId = r.GetInt64(r.GetOrdinal("order_id")),
                OrderCode = r.IsDBNull(r.GetOrdinal("order_code")) ? string.Empty : r.GetString(r.GetOrdinal("order_code")),
                OrderTotal = r.GetDecimal(r.GetOrdinal("order_total")),
                VerifiedPaidAmount = r.GetDecimal(r.GetOrdinal("verified_paid_amount")),
                PendingVerificationAmount = r.GetDecimal(r.GetOrdinal("pending_verification_amount")),
                RemainingBalance = r.GetDecimal(r.GetOrdinal("remaining_balance")),
                AvailableToPay = r.GetDecimal(r.GetOrdinal("available_to_pay")),
                CanMakePayment = Convert.ToInt32(r.GetValue(r.GetOrdinal("can_make_payment"))) == 1,
                PaymentMode = r.IsDBNull(r.GetOrdinal("payment_mode")) ? "Full" : r.GetString(r.GetOrdinal("payment_mode")),
                PaymentStatus = r.IsDBNull(r.GetOrdinal("payment_status")) ? "Unpaid" : r.GetString(r.GetOrdinal("payment_status"))
            };

            if (await r.NextResultAsync(ct))
            {
                while (await r.ReadAsync(ct))
                {
                    dto.Attempts.Add(new FarmerPaymentAttemptDto
                    {
                        AttemptId = r.GetInt64(r.GetOrdinal("attempt_id")),
                        AttemptNumber = r.GetInt32(r.GetOrdinal("attempt_number")),
                        PaymentMethod = r.IsDBNull(r.GetOrdinal("payment_method")) ? string.Empty : r.GetString(r.GetOrdinal("payment_method")),
                        Amount = r.GetDecimal(r.GetOrdinal("amount")),
                        UtrNumber = r.IsDBNull(r.GetOrdinal("utr_number")) ? null : r.GetString(r.GetOrdinal("utr_number")),
                        TransactionDate = r.IsDBNull(r.GetOrdinal("transaction_date")) ? null : r.GetDateTime(r.GetOrdinal("transaction_date")),
                        VerificationStatus = r.IsDBNull(r.GetOrdinal("verification_status")) ? string.Empty : r.GetString(r.GetOrdinal("verification_status")),
                        RejectionReason = r.IsDBNull(r.GetOrdinal("rejection_reason")) ? null : r.GetString(r.GetOrdinal("rejection_reason")),
                        SubmittedAt = r.GetDateTime(r.GetOrdinal("submitted_at")),
                        VerifiedAt = r.IsDBNull(r.GetOrdinal("verified_at")) ? null : r.GetDateTime(r.GetOrdinal("verified_at"))
                    });
                }
            }

            return dto;
        }

        private async Task TryNotifyCustomerAsync(
            long customerUserId,
            string orderCode,
            bool verified,
            string? utr,
            decimal amount,
            string? reason,
            CancellationToken ct)
        {
            try
            {
                string utrSuffix = string.IsNullOrWhiteSpace(utr) ? string.Empty : $" (UTR: {utr.Trim()})";
                await _customerNotifications.AddAsync(new CustomerNotification
                {
                    CustomerUserId = customerUserId,
                    Title = verified ? $"Payment Verified - {orderCode}" : $"Payment Rejected - {orderCode}",
                    Message = verified
                        ? $"Your payment of Rs. {amount:N2}{utrSuffix} for order {orderCode} has been verified by the farmer."
                        : $"Your payment{utrSuffix} for order {orderCode} was rejected by the farmer. Reason: {reason}",
                    Type = "Payment",
                    Priority = verified ? "Medium" : "High",
                    OrderCode = orderCode,
                    TransactionCode = orderCode,
                    IsRead = false,
                    CreatedAt = DateTime.UtcNow
                }, ct);
            }
            catch
            {
                // Non-blocking notification
            }
        }
    }
}
