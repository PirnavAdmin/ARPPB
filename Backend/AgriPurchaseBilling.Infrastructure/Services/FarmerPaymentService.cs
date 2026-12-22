using System;
using System.Collections.Generic;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;
using AgriPurchaseBilling.Application.DTOs;
using AgriPurchaseBilling.Application.Interfaces;
using AgriPurchaseBilling.Domain.Entities;
using AgriPurchaseBilling.Infrastructure.Data;
using Microsoft.EntityFrameworkCore;

namespace AgriPurchaseBilling.Infrastructure.Services
{
    public sealed class FarmerPaymentService : IFarmerPaymentService
    {
        private readonly AppDbContext _db;

        public FarmerPaymentService(AppDbContext db)
        {
            _db = db;
        }

        public async Task<ApiResponse<FarmerOrderPaymentDetailsDto>> GetOrderPaymentsAsync(
            long userId,
            string orderIdOrCode,
            CancellationToken ct = default)
        {
            var farmer = await _db.Farmers.AsNoTracking()
                .FirstOrDefaultAsync(f => f.UserId == userId, ct);
            if (farmer == null)
                return ApiResponse<FarmerOrderPaymentDetailsDto>.Fail("Farmer profile not found.");

            var sale = await FindFarmerSaleAsync(farmer.Id, orderIdOrCode, asNoTracking: true, ct);
            if (sale == null)
                return ApiResponse<FarmerOrderPaymentDetailsDto>.Fail("Order not found.");

            var payment = await _db.CustomerPayments.AsNoTracking()
                .FirstOrDefaultAsync(p =>
                    p.SellerType == "Farmer" &&
                    p.SellerId == farmer.Id &&
                    (p.SaleId == sale.Id || p.OrderCode == sale.SaleCode), ct);

            var attempts = payment == null
                ? new List<CustomerPaymentAttempt>()
                : await _db.CustomerPaymentAttempts.AsNoTracking()
                    .Where(a => a.CustomerPaymentId == payment.Id)
                    .OrderByDescending(a => a.SubmittedAt)
                    .ToListAsync(ct);

            var dto = BuildPaymentDetailsDto(sale, payment, attempts);
            return ApiResponse<FarmerOrderPaymentDetailsDto>.Ok(dto);
        }

        public async Task<ApiResponse<FarmerOrderPaymentDetailsDto>> VerifyOrRejectPaymentAttemptAsync(
            long userId,
            string orderIdOrCode,
            long attemptId,
            FarmerVerifyPaymentRequestDto? request,
            CancellationToken ct = default)
        {
            var farmer = await _db.Farmers.AsNoTracking()
                .FirstOrDefaultAsync(f => f.UserId == userId, ct);
            if (farmer == null)
                return ApiResponse<FarmerOrderPaymentDetailsDto>.Fail("Farmer profile not found.");

            bool isReject = string.Equals(request?.Action?.Trim(), "Reject", StringComparison.OrdinalIgnoreCase);
            var now = DateTime.UtcNow;

            var strategy = _db.Database.CreateExecutionStrategy();
            return await strategy.ExecuteAsync(async () =>
            {
                await using var tx = await _db.Database.BeginTransactionAsync(ct);

                var sale = await FindFarmerSaleAsync(farmer.Id, orderIdOrCode, asNoTracking: false, ct);
                if (sale == null)
                    return ApiResponse<FarmerOrderPaymentDetailsDto>.Fail("Order not found.");

                var payment = (await _db.CustomerPayments
                    .FromSqlRaw(
                        "SELECT * FROM customer_payments WHERE seller_type = 'Farmer' AND seller_id = {0} AND (sale_id = {1} OR order_code = {2}) LIMIT 1 FOR UPDATE",
                        farmer.Id, sale.Id, sale.SaleCode)
                    .ToListAsync(ct))
                    .FirstOrDefault();

                if (payment == null)
                    return ApiResponse<FarmerOrderPaymentDetailsDto>.Fail("Payment record not found.");

                var attempt = await _db.CustomerPaymentAttempts
                    .FirstOrDefaultAsync(a => a.Id == attemptId && a.CustomerPaymentId == payment.Id, ct);
                if (attempt == null)
                    return ApiResponse<FarmerOrderPaymentDetailsDto>.Fail("Payment attempt not found.");

                if (!isReject && attempt.AttemptStatus == "Verified")
                {
                    await tx.CommitAsync(ct);
                    var existingAttempts = await _db.CustomerPaymentAttempts.AsNoTracking()
                        .Where(a => a.CustomerPaymentId == payment.Id)
                        .OrderByDescending(a => a.SubmittedAt)
                        .ToListAsync(ct);
                    return ApiResponse<FarmerOrderPaymentDetailsDto>.Ok(
                        BuildPaymentDetailsDto(sale, payment, existingAttempts),
                        "Payment already verified.");
                }

                if (attempt.AttemptStatus != "Pending Verification")
                {
                    return ApiResponse<FarmerOrderPaymentDetailsDto>.Fail(
                        $"Cannot {(isReject ? "reject" : "verify")} attempt in status '{attempt.AttemptStatus}'.");
                }

                if (isReject)
                {
                    attempt.AttemptStatus = "Rejected";
                    attempt.RejectionReason = string.IsNullOrWhiteSpace(request?.Reason)
                        ? "Payment could not be verified."
                        : request.Reason.Trim();
                    attempt.ReviewedAt = now;
                }
                else
                {
                    attempt.AttemptStatus = "Verified";
                    attempt.ReviewedAt = now;
                }

                await _db.SaveChangesAsync(ct);

                var allAttempts = await _db.CustomerPaymentAttempts.AsNoTracking()
                    .Where(a => a.CustomerPaymentId == payment.Id)
                    .OrderByDescending(a => a.SubmittedAt)
                    .ToListAsync(ct);

                decimal confirmedPaid = payment.LegacyConfirmedBaseline + allAttempts
                    .Where(a => a.AttemptStatus == "Verified" && (!payment.BaselineCutoffAttemptId.HasValue || a.Id > payment.BaselineCutoffAttemptId.Value))
                    .Sum(a => a.Amount);
                bool hasPending = allAttempts.Any(a => a.AttemptStatus == "Pending Verification");
                bool hasRejected = allAttempts.Any(a => a.AttemptStatus == "Rejected");

                string newStatus = confirmedPaid >= sale.TotalRevenue
                    ? "Paid"
                    : (confirmedPaid > 0m
                        ? "Partial"
                        : (hasPending ? "Pending Verification" : (hasRejected ? "Rejected" : "Unpaid")));

                payment.PaymentStatus = newStatus;
                if (!isReject)
                {
                    payment.VerifiedAt = now;
                }
                payment.UpdatedAt = now;

                sale.PaymentStatus = newStatus;
                sale.UpdatedAt = now;

                await _db.SaveChangesAsync(ct);
                await tx.CommitAsync(ct);

                return ApiResponse<FarmerOrderPaymentDetailsDto>.Ok(
                    BuildPaymentDetailsDto(sale, payment, allAttempts),
                    isReject ? "Payment rejected." : "Payment verified.");
            });
        }

        private async Task<FarmerMySale?> FindFarmerSaleAsync(
            long farmerId,
            string orderIdOrCode,
            bool asNoTracking,
            CancellationToken ct)
        {
            var query = asNoTracking ? _db.FarmerMySales.AsNoTracking() : _db.FarmerMySales.AsQueryable();
            if (long.TryParse(orderIdOrCode, out var numericId))
            {
                return await query.FirstOrDefaultAsync(s => s.FarmerId == farmerId && s.Id == numericId, ct);
            }

            return await query.FirstOrDefaultAsync(s => s.FarmerId == farmerId && s.SaleCode == orderIdOrCode, ct);
        }

        private static FarmerOrderPaymentDetailsDto BuildPaymentDetailsDto(
            FarmerMySale sale,
            CustomerPayment? payment,
            List<CustomerPaymentAttempt> attempts)
        {
            decimal confirmedPaid = payment == null
                ? 0m
                : payment.LegacyConfirmedBaseline + attempts
                    .Where(a => a.AttemptStatus == "Verified" && (!payment.BaselineCutoffAttemptId.HasValue || a.Id > payment.BaselineCutoffAttemptId.Value))
                    .Sum(a => a.Amount);
            decimal pendingAmount = attempts
                .Where(a => a.AttemptStatus == "Pending Verification")
                .Sum(a => a.Amount);
            decimal remaining = Math.Max(0m, sale.TotalRevenue - confirmedPaid);

            return new FarmerOrderPaymentDetailsDto
            {
                OrderId = sale.Id,
                OrderCode = sale.SaleCode,
                OrderTotal = sale.TotalRevenue,
                VerifiedPaidAmount = confirmedPaid,
                PendingVerificationAmount = pendingAmount,
                RemainingBalance = remaining,
                PaymentMode = payment?.PaymentMode ?? "Full",
                PaymentStatus = payment?.PaymentStatus ?? sale.PaymentStatus,
                Attempts = attempts.Select(a => new FarmerPaymentAttemptDto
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
                }).ToList()
            };
        }
    }
}
