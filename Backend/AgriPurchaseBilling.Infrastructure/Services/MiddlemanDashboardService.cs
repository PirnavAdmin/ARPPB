using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;
using AgriPurchaseBilling.Application.DTOs;
using AgriPurchaseBilling.Application.Interfaces;
using AgriPurchaseBilling.Infrastructure.Data;

namespace AgriPurchaseBilling.Infrastructure.Services
{
    public class MiddlemanDashboardService : IMiddlemanDashboardService
    {
        private readonly VendorPortalDb _db;

        public MiddlemanDashboardService(VendorPortalDb db)
        {
            _db = db;
        }

        public async Task<MiddlemanDashboardResponseDto> GetDashboardAsync(long userId)
        {
            EnsureValidUserId(userId);

            // Run all independent stored procedures concurrently across pooled connections
            var profileTask = BuildProfileAsync(userId);
            var metricsTask = GetRawDashboardMetricsAsync(userId);
            var cropwiseTask = GetCropwiseInventoryAsync(userId);
            var recentTask = GetRecentTransactionsAsync(userId);
            var pendingTask = GetPendingConfirmationsAsync(userId);
            var monthlyTask = GetPurchaseVsSalesComparisonAsync(userId);
            var userCountsTask = _db.ProcAsync(
                "sp_MiddlemanGetDashboardUserCounts",
                Array.Empty<(string, object?)>(),
                reader => RowMapper.ReadFirstAsync<MiddlemanDashboardResponseDto>(reader),
                CancellationToken.None);

            await Task.WhenAll(
                profileTask,
                metricsTask,
                cropwiseTask,
                recentTask,
                pendingTask,
                monthlyTask,
                userCountsTask);

            var profile = await profileTask;
            var metrics = await metricsTask;
            var cropwiseInventory = await cropwiseTask;
            var recent = await recentTask;
            var pending = await pendingTask;
            var monthly = await monthlyTask;
            var userCounts = await userCountsTask ?? new MiddlemanDashboardResponseDto();

            EnrichDashboardMetrics(metrics, cropwiseInventory, recent, pending);

            var purchases = recent
                .Where(t => t.Type.Contains("Purchase", StringComparison.OrdinalIgnoreCase))
                .ToList();
            var vendorSales = recent
                .Where(t => t.Type.Contains("Vendor", StringComparison.OrdinalIgnoreCase))
                .ToList();
            var customerSales = recent
                .Where(t => t.Type.Contains("Customer", StringComparison.OrdinalIgnoreCase))
                .ToList();

            return new MiddlemanDashboardResponseDto
            {
                TotalMiddlemen = userCounts.TotalMiddlemen,
                ActiveMiddlemen = userCounts.ActiveMiddlemen,
                InactiveMiddlemen = userCounts.InactiveMiddlemen,
                Profile = profile,
                ActiveProfile = profile,
                DashboardMetrics = metrics,
                Metrics = metrics,
                KpiMetrics = BuildKpis(metrics),
                PurchaseVsSalesComparison = monthly,
                CropwiseInventory = cropwiseInventory,
                PendingConfirmations = pending,
                RecentTransactions = recent,
                Purchases = purchases,
                VendorSales = vendorSales,
                CustomerSales = customerSales
            };
        }

        private async Task<MiddlemanDashboardMetricsDto> GetRawDashboardMetricsAsync(long userId)
        {
            var metrics = await _db.ProcAsync(
                "sp_MiddlemanGetDashboardMetrics",
                new (string, object?)[]
                {
                    ("p_middleman_id", userId)
                },
                reader => RowMapper.ReadFirstAsync<MiddlemanDashboardMetricsDto>(reader),
                CancellationToken.None);

            return metrics ?? new MiddlemanDashboardMetricsDto();
        }

        private static void EnrichDashboardMetrics(
            MiddlemanDashboardMetricsDto metrics,
            List<CropwiseInventoryItemDto> cropwiseInventory,
            List<DashboardRecentTransactionDto> recent,
            List<DashboardPendingConfirmationDto> pending)
        {
            metrics.ActiveFarmersCount = metrics.TotalFarmers;
            metrics.ActiveVendorsCount = metrics.TotalVendors;
            metrics.ActiveCustomersCount = metrics.TotalCustomers;
            metrics.AvailableInventoryUnits = metrics.AvailableInventory;
            metrics.TotalAvailableInventory = metrics.AvailableInventory;
            metrics.TotalStockQuantity = metrics.AvailableInventory;
            metrics.ProfitMargin = metrics.MarginPercentage;
            metrics.NetOutstanding = metrics.ExpectedReceivables - metrics.ExpectedPayables;

            metrics.CropInventory = cropwiseInventory
                .Select(crop => new CropInventoryMetricDto
                {
                    CropName = crop.CropName,
                    AvailableQuantity = crop.AvailableStock,
                    Unit = crop.Unit,
                    TotalValue = crop.TotalValue
                })
                .ToList();
            metrics.RecentTransactions = recent;
            metrics.PendingConfirmations = pending;
            metrics.PendingConfirmationsCount = pending.Count;
        }

        public async Task<MiddlemanDashboardMetricsDto> GetDashboardMetricsAsync(long userId)
        {
            EnsureValidUserId(userId);

            var metricsTask = GetRawDashboardMetricsAsync(userId);
            var cropwiseTask = GetCropwiseInventoryAsync(userId);
            var recentTask = GetRecentTransactionsAsync(userId);
            var pendingTask = GetPendingConfirmationsAsync(userId);

            await Task.WhenAll(metricsTask, cropwiseTask, recentTask, pendingTask);

            var metrics = await metricsTask;
            EnrichDashboardMetrics(
                metrics,
                await cropwiseTask,
                await recentTask,
                await pendingTask);

            return metrics;
        }

        public async Task<DashboardKpisDto> GetKpisAsync(long userId)
        {
            return BuildKpis(await GetDashboardMetricsAsync(userId));
        }

        private static DashboardKpisDto BuildKpis(MiddlemanDashboardMetricsDto metrics)
        {
            return new DashboardKpisDto
            {
                PrimaryCards = new List<DashboardKpiCardDto>
                {
                    CreateKpi("total-farmers", "Total Farmers", metrics.TotalFarmers, "Registered suppliers", "/middleman/farmers"),
                    CreateKpi("total-vendors", "Total Vendors", metrics.TotalVendors, "Wholesale buyers", "/middleman/vendors"),
                    CreateKpi("total-customers", "Total Customers", metrics.TotalCustomers, "Retail customers", "/middleman/customers"),
                    CreateKpi("total-purchases", "Total Purchases", metrics.TotalPurchasesCount, "Confirmed transactions", "/middleman/sales-history?tab=farmer"),
                    CreateKpi("total-sales", "Total Sales", metrics.TotalSalesCount, "Confirmed transactions", "/middleman/sales-history?tab=vendor")
                },
                AdditionalCards = new List<DashboardKpiCardDto>
                {
                    CreateKpi("available-inventory", "Available Inventory", metrics.AvailableInventory, "Recorded crop stock", "/middleman/inventory"),
                    CreateKpi("total-purchase-value", "Total Purchase Value", metrics.TotalPurchaseValue, "Confirmed farmer purchases", "/middleman/sales-history?tab=farmer"),
                    CreateKpi("total-sales-value", "Total Sales Value", metrics.TotalSalesValue, "Confirmed vendor and customer sales", "/middleman/sales-history?tab=vendor"),
                    CreateKpi("expected-receivables", "Expected Receivables", metrics.ExpectedReceivables, "Outstanding buyer balances", "/middleman/ledger"),
                    CreateKpi("expected-payables", "Expected Payables", metrics.ExpectedPayables, "Outstanding farmer balances", "/middleman/ledger")
                }
            };
        }

        public Task<List<MonthlyPurchaseVsSalesDto>> GetPurchaseVsSalesComparisonAsync(long userId)
        {
            EnsureValidUserId(userId);
            return _db.ProcAsync(
                "sp_MiddlemanGetPurchaseVsSalesComparison",
                new (string, object?)[]
                {
                    ("p_middleman_id", userId)
                },
                RowMapper.ReadListAsync<MonthlyPurchaseVsSalesDto>,
                CancellationToken.None);
        }

        public Task<List<CropwiseInventoryItemDto>> GetCropwiseInventoryAsync(long userId)
        {
            EnsureValidUserId(userId);
            return _db.ProcAsync(
                "sp_MiddlemanGetCropwiseInventory",
                new (string, object?)[]
                {
                    ("p_middleman_id", userId)
                },
                RowMapper.ReadListAsync<CropwiseInventoryItemDto>,
                CancellationToken.None);
        }

        public Task<List<DashboardPendingConfirmationDto>> GetPendingConfirmationsAsync(long userId)
        {
            EnsureValidUserId(userId);
            return _db.ProcAsync(
                "sp_MiddlemanGetPendingConfirmations",
                new (string, object?)[]
                {
                    ("p_middleman_id", userId)
                },
                RowMapper.ReadListAsync<DashboardPendingConfirmationDto>,
                CancellationToken.None);
        }

        public Task<List<DashboardRecentTransactionDto>> GetRecentTransactionsAsync(long userId)
        {
            EnsureValidUserId(userId);
            return _db.ProcAsync(
                "sp_MiddlemanGetRecentTransactions",
                new (string, object?)[]
                {
                    ("p_middleman_id", userId),
                    ("p_limit", 10)
                },
                RowMapper.ReadListAsync<DashboardRecentTransactionDto>,
                CancellationToken.None);
        }

        private async Task<DashboardMiddlemanProfileDto> BuildProfileAsync(long userId)
        {
            var profile = await _db.ProcAsync(
                "sp_MiddlemanGetDashboardProfile",
                new (string, object?)[]
                {
                    ("p_middleman_id", userId)
                },
                reader => RowMapper.ReadFirstAsync<DashboardMiddlemanProfileDto>(reader),
                CancellationToken.None);

            return profile ?? new DashboardMiddlemanProfileDto { Id = userId, UserId = userId };
        }

        private static DashboardKpiCardDto CreateKpi(
            string id,
            string title,
            decimal value,
            string description,
            string route) =>
            new()
            {
                Id = id,
                Title = title,
                Value = id.EndsWith("-value", StringComparison.Ordinal) ||
                    id == "expected-receivables" ||
                    id == "expected-payables"
                    ? string.Format(new CultureInfo("en-IN"), "₹{0:N0}", value)
                    : value.ToString("N0", CultureInfo.InvariantCulture),
                RawValue = value,
                Description = description,
                Route = route
            };

        private static void EnsureValidUserId(long userId)
        {
            if (userId <= 0)
            {
                throw new ArgumentOutOfRangeException(nameof(userId), "A valid middleman user ID is required.");
            }
        }
    }
}
