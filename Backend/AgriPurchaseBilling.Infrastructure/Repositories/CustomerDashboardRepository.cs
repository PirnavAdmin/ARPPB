using System.Data;
using AgriPurchaseBilling.Application.DTOs;
using AgriPurchaseBilling.Application.Interfaces;
using AgriPurchaseBilling.Infrastructure.Data;
using Microsoft.EntityFrameworkCore;

namespace AgriPurchaseBilling.Infrastructure.Repositories
{
    /// <summary>
    /// Strictly read-only repository executing aggregation queries for the Customer Dashboard.
    /// Follows the existing status mappings from CustomerPurchaseHistoryRepository.
    /// Aggregates sales at header level to prevent duplicate spend calculations.
    /// </summary>
    public class CustomerDashboardRepository : ICustomerDashboardRepository
    {
        private static readonly string[] EligibleOrderStatuses =
        {
            "new",
            "confirmed",
            "processing",
            "packed",
            "dispatched",
            "shipped",
            "in transit",
            "out for delivery",
            "delivered",
            "completed"
        };

        private static readonly string[] ActiveOrderStatuses =
        {
            "new",
            "confirmed",
            "processing",
            "packed",
            "dispatched",
            "shipped",
            "in transit",
            "out for delivery"
        };

        private static readonly string[] CompletedOrderStatuses =
        {
            "delivered",
            "completed"
        };

        private readonly AppDbContext _context;

        public CustomerDashboardRepository(AppDbContext context)
        {
            _context = context;
        }

        public async Task<CustomerDashboardSummaryDto> GetDashboardSummaryAsync(
            long customerUserId,
            CancellationToken cancellationToken = default)
        {
            string customerCode = $"CUST-2026-{customerUserId:D4}";

            if (_context.Database.IsRelational())
            {
                return await GetDashboardSummarySingleRoundTripAsync(customerUserId, customerCode, cancellationToken);
            }

            // Non-relational fallback (e.g., EF InMemory unit tests)
            var salesSummary = await _context.VpSales
                .AsNoTracking()
                .Where(s => s.CustomerUserId == customerUserId &&
                            EligibleOrderStatuses.Contains(s.OrderStatus.ToLower()))
                .GroupBy(_ => 1)
                .Select(g => new
                {
                    TotalOrders = g.Count(),
                    ActiveOrders = g.Count(s => ActiveOrderStatuses.Contains(s.OrderStatus.ToLower())),
                    CompletedOrders = g.Count(s => CompletedOrderStatuses.Contains(s.OrderStatus.ToLower())),
                    TotalPurchaseValue = g.Sum(s => s.TotalAmount)
                })
                .FirstOrDefaultAsync(cancellationToken);

            int cartItemCount = await _context.CustomerCartItems
                .AsNoTracking()
                .Where(c => c.CustomerUserId == customerUserId)
                .CountAsync(cancellationToken);

            int unreadNotifications = await _context.CustomerNotifications
                .AsNoTracking()
                .Where(n => n.CustomerUserId == customerUserId && !n.IsRead)
                .CountAsync(cancellationToken);

            int pendingConfirmations = await _context.VpOtpConfirmations
                .AsNoTracking()
                .Where(c => ((c.Sale != null && c.Sale.CustomerUserId == customerUserId) ||
                             (c.PartyCategory == "Customer" && c.PartyCode == customerCode)) &&
                            (c.OtpStatus == "Pending" || c.OtpStatus == "Sent"))
                .CountAsync(cancellationToken);

            return new CustomerDashboardSummaryDto
            {
                TotalOrders = salesSummary?.TotalOrders ?? 0,
                ActiveOrders = salesSummary?.ActiveOrders ?? 0,
                CompletedOrders = salesSummary?.CompletedOrders ?? 0,
                TotalPurchaseValue = salesSummary?.TotalPurchaseValue ?? 0.00m,
                PendingConfirmations = pendingConfirmations,
                CartItemCount = cartItemCount,
                UnreadNotifications = unreadNotifications
            };
        }

        private async Task<CustomerDashboardSummaryDto> GetDashboardSummarySingleRoundTripAsync(
            long customerUserId,
            string customerCode,
            CancellationToken cancellationToken)
        {
            var conn = _context.Database.GetDbConnection();
            bool shouldClose = conn.State != ConnectionState.Open;
            if (shouldClose)
            {
                await conn.OpenAsync(cancellationToken);
            }

            try
            {
                using var cmd = conn.CreateCommand();
                cmd.CommandText = @"
SELECT
    COALESCE((SELECT COUNT(*)
              FROM vp_sales s
              WHERE s.customer_user_id = @p_user_id
                AND LOWER(s.order_status) IN ('new','confirmed','processing','packed','dispatched','shipped','in transit','out for delivery','delivered','completed')), 0) AS TotalOrders,
    COALESCE((SELECT COUNT(*)
              FROM vp_sales s
              WHERE s.customer_user_id = @p_user_id
                AND LOWER(s.order_status) IN ('new','confirmed','processing','packed','dispatched','shipped','in transit','out for delivery')), 0) AS ActiveOrders,
    COALESCE((SELECT COUNT(*)
              FROM vp_sales s
              WHERE s.customer_user_id = @p_user_id
                AND LOWER(s.order_status) IN ('delivered','completed')), 0) AS CompletedOrders,
    COALESCE((SELECT SUM(s.total_amount)
              FROM vp_sales s
              WHERE s.customer_user_id = @p_user_id
                AND LOWER(s.order_status) IN ('new','confirmed','processing','packed','dispatched','shipped','in transit','out for delivery','delivered','completed')), 0.00) AS TotalPurchaseValue,
    COALESCE((SELECT COUNT(*)
              FROM customer_cart_items c
              WHERE c.customer_user_id = @p_user_id), 0) AS CartItemCount,
    COALESCE((SELECT COUNT(*)
              FROM customer_notifications n
              WHERE n.customer_user_id = @p_user_id AND n.is_read = 0), 0) AS UnreadNotifications,
    COALESCE((SELECT COUNT(*)
              FROM vp_otp_confirmations o
              LEFT JOIN vp_sales s ON o.sale_id = s.id
              WHERE (o.otp_status = 'Pending' OR o.otp_status = 'Sent')
                AND ((s.id IS NOT NULL AND s.customer_user_id = @p_user_id)
                     OR (o.party_category = 'Customer' AND o.party_code = @p_customer_code))), 0) AS PendingConfirmations;";

                var pUser = cmd.CreateParameter();
                pUser.ParameterName = "@p_user_id";
                pUser.Value = customerUserId;
                cmd.Parameters.Add(pUser);

                var pCode = cmd.CreateParameter();
                pCode.ParameterName = "@p_customer_code";
                pCode.Value = customerCode;
                cmd.Parameters.Add(pCode);

                using var reader = await cmd.ExecuteReaderAsync(cancellationToken);
                if (await reader.ReadAsync(cancellationToken))
                {
                    return new CustomerDashboardSummaryDto
                    {
                        TotalOrders = Convert.ToInt32(reader["TotalOrders"]),
                        ActiveOrders = Convert.ToInt32(reader["ActiveOrders"]),
                        CompletedOrders = Convert.ToInt32(reader["CompletedOrders"]),
                        TotalPurchaseValue = reader["TotalPurchaseValue"] is DBNull ? 0.00m : Convert.ToDecimal(reader["TotalPurchaseValue"]),
                        CartItemCount = Convert.ToInt32(reader["CartItemCount"]),
                        UnreadNotifications = Convert.ToInt32(reader["UnreadNotifications"]),
                        PendingConfirmations = Convert.ToInt32(reader["PendingConfirmations"])
                    };
                }

                return new CustomerDashboardSummaryDto();
            }
            finally
            {
                if (shouldClose && conn.State == ConnectionState.Open)
                {
                    await conn.CloseAsync();
                }
            }
        }
    }
}

