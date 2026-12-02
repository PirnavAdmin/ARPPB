using System;
using System.Collections.Generic;
using System.Data;
using System.Data.Common;
using System.Threading;
using System.Threading.Tasks;
using AgriPurchaseBilling.Application.DTOs;
using AgriPurchaseBilling.Application.Interfaces;
using AgriPurchaseBilling.Infrastructure.Data;
using Microsoft.EntityFrameworkCore;
using MySqlConnector;

namespace AgriPurchaseBilling.Infrastructure.Repositories
{
    /// <summary>
    /// Stored Procedure repository for the unified Farmer Dashboard.
    /// Executes sp_FarmerDashboard_GetData with zero hardcoded colors or mock fallback data.
    /// </summary>
    public class FarmerDashboardRepository : IFarmerDashboardRepository
    {
        private readonly AppDbContext _context;

        public FarmerDashboardRepository(AppDbContext context)
        {
            _context = context;
        }

        public async Task<FarmerDashboardResponseDto?> GetDashboardAsync(long userId, CancellationToken cancellationToken = default)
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
                cmd.CommandText = "sp_FarmerDashboard_GetData";
                cmd.CommandType = CommandType.StoredProcedure;
                cmd.Parameters.Add(new MySqlParameter("p_user_id", userId));

                using var reader = await cmd.ExecuteReaderAsync(cancellationToken);

                // Result Set 1: Profile & Bank Details
                if (!await reader.ReadAsync(cancellationToken))
                {
                    return null;
                }

                var response = new FarmerDashboardResponseDto
                {
                    Profile = ReadProfile(reader)
                };

                // Result Set 2: KPI Aggregates
                if (await reader.NextResultAsync(cancellationToken) && await reader.ReadAsync(cancellationToken))
                {
                    response.KpiMetrics = ReadKpiMetrics(reader);
                }

                // Result Set 3: Monthly Sales Trend (Last 6 Months)
                if (await reader.NextResultAsync(cancellationToken))
                {
                    response.MonthlySales = await ReadListAsync(reader, r => new FarmerMonthlySalesDto
                    {
                        Month = GetStringOrEmpty(r, "Month"),
                        Orders = GetIntOrZero(r, "Orders"),
                        Qty = GetDecimalOrZero(r, "Qty"),
                        Value = GetDecimalOrZero(r, "Value"),
                        Amount = GetDecimalOrZero(r, "Amount")
                    }, cancellationToken);
                }

                // Result Set 4: Crop Sales & Revenue Breakdown
                if (await reader.NextResultAsync(cancellationToken))
                {
                    response.CropSalesBreakdown = await ReadListAsync(reader, r => new FarmerCropSalesBreakdownDto
                    {
                        Name = GetStringOrEmpty(r, "Name"),
                        Unit = GetStringOrEmpty(r, "Unit"),
                        Qty = GetDecimalOrZero(r, "Qty"),
                        Amount = GetDecimalOrZero(r, "Amount")
                    }, cancellationToken);
                }

                // Result Set 5: Buyer Channel Distribution
                if (await reader.NextResultAsync(cancellationToken))
                {
                    response.BuyerDistribution = await ReadListAsync(reader, r => new FarmerBuyerDistributionDto
                    {
                        Category = GetStringOrEmpty(r, "Category"),
                        Count = GetIntOrZero(r, "Count"),
                        Amount = GetDecimalOrZero(r, "Amount")
                    }, cancellationToken);
                }

                // Result Set 6: Payment Status Breakdown
                if (await reader.NextResultAsync(cancellationToken) && await reader.ReadAsync(cancellationToken))
                {
                    response.PaymentBreakdown = new List<FarmerPaymentBreakdownDto>
                    {
                        new() { Label = "Expected", Amount = GetDecimalOrZero(reader, "ExpectedAmount") },
                        new() { Label = "Received & Settled", Amount = GetDecimalOrZero(reader, "SettledAmount") },
                        new() { Label = "Delayed", Amount = GetDecimalOrZero(reader, "DelayedAmount") }
                    };
                }

                // Result Set 7: Registered Crops Inventory
                if (await reader.NextResultAsync(cancellationToken))
                {
                    response.Crops = await ReadListAsync(reader, r => new FarmerDashboardCropItemDto
                    {
                        Id = GetLongOrZero(r, "Id"),
                        CropCode = GetStringOrEmpty(r, "CropCode"),
                        CropName = GetStringOrEmpty(r, "CropName"),
                        Category = GetStringOrEmpty(r, "Category"),
                        Variety = GetStringOrEmpty(r, "Variety"),
                        Season = GetStringOrEmpty(r, "Season"),
                        CultivationArea = GetDecimalOrZero(r, "CultivationArea"),
                        HarvestedQuantity = GetDecimalOrZero(r, "HarvestedQuantity"),
                        AvailableQuantity = GetDecimalOrZero(r, "AvailableQuantity"),
                        SoldQuantity = GetDecimalOrZero(r, "SoldQuantity"),
                        Unit = GetStringOrEmpty(r, "Unit"),
                        ExpectedPrice = GetDecimalOrZero(r, "ExpectedPrice"),
                        QualityGrade = GetStringOrEmpty(r, "QualityGrade"),
                        StorageLocation = GetStringOrEmpty(r, "StorageLocation"),
                        Status = GetStringOrEmpty(r, "Status")
                    }, cancellationToken);
                }

                // Result Set 8: Recent Sales Transactions
                if (await reader.NextResultAsync(cancellationToken))
                {
                    response.RecentSales = await ReadListAsync(reader, r => new FarmerDashboardSaleItemDto
                    {
                        Id = GetStringOrEmpty(r, "Id"),
                        Date = GetStringOrEmpty(r, "Date"),
                        CropName = GetStringOrEmpty(r, "CropName"),
                        BuyerName = GetStringOrEmpty(r, "BuyerName"),
                        BuyerCategory = GetStringOrEmpty(r, "BuyerCategory"),
                        Quantity = GetDecimalOrZero(r, "Quantity"),
                        Unit = GetStringOrEmpty(r, "Unit"),
                        Rate = GetDecimalOrZero(r, "Rate"),
                        TotalAmount = GetDecimalOrZero(r, "TotalAmount"),
                        TransactionStatus = GetStringOrEmpty(r, "TransactionStatus"),
                        PaymentStatus = GetStringOrEmpty(r, "PaymentStatus"),
                        OtpStatus = GetStringOrEmpty(r, "OtpStatus"),
                        ExpectedPaymentDate = GetStringOrEmpty(r, "ExpectedPaymentDate")
                    }, cancellationToken);
                }

                // Result Set 9: Pending OTP Confirmations
                if (await reader.NextResultAsync(cancellationToken))
                {
                    response.PendingOtpConfirmations = await ReadListAsync(reader, r => new FarmerDashboardPendingOtpDto
                    {
                        Id = GetLongOrZero(r, "Id"),
                        SaleCode = GetStringOrEmpty(r, "SaleCode"),
                        BuyerCategory = GetStringOrEmpty(r, "BuyerCategory"),
                        BuyerName = GetStringOrEmpty(r, "BuyerName"),
                        BuyerMobile = GetStringOrEmpty(r, "BuyerMobile"),
                        CropName = GetStringOrEmpty(r, "CropName"),
                        CropVariety = GetStringOrEmpty(r, "CropVariety"),
                        SellingQuantity = GetDecimalOrZero(r, "SellingQuantity"),
                        Unit = GetStringOrEmpty(r, "Unit"),
                        PricePerUnit = GetDecimalOrZero(r, "PricePerUnit"),
                        TotalAmount = GetDecimalOrZero(r, "TotalAmount"),
                        PickupLocation = GetStringOrEmpty(r, "PickupLocation"),
                        ExpectedPickupDate = GetStringOrEmpty(r, "ExpectedPickupDate"),
                        OtpCode = GetStringOrEmpty(r, "OtpCode"),
                        OtpStatus = GetStringOrEmpty(r, "OtpStatus"),
                        Status = GetStringOrEmpty(r, "Status"),
                        CreatedAt = GetStringOrEmpty(r, "CreatedAt")
                    }, cancellationToken);
                }

                // Result Set 10: Distinct Live Daily Market Prices
                if (await reader.NextResultAsync(cancellationToken))
                {
                    response.MarketPrices = await ReadListAsync(reader, r => new FarmerDashboardMarketPriceDto
                    {
                        Id = GetLongOrZero(r, "Id"),
                        Commodity = GetStringOrEmpty(r, "Commodity"),
                        Market = GetStringOrEmpty(r, "Market"),
                        State = GetStringOrEmpty(r, "State"),
                        ModalPrice = GetDecimalOrZero(r, "ModalPrice"),
                        Unit = GetStringOrEmpty(r, "Unit"),
                        Trend = GetStringOrEmpty(r, "Trend")
                    }, cancellationToken);
                }

                return response;
            }
            finally
            {
                if (shouldClose && conn.State == ConnectionState.Open)
                {
                    await conn.CloseAsync();
                }
            }
        }

        private static async Task<List<T>> ReadListAsync<T>(
            DbDataReader reader,
            Func<DbDataReader, T> mapRow,
            CancellationToken cancellationToken)
        {
            var items = new List<T>();
            while (await reader.ReadAsync(cancellationToken))
            {
                items.Add(mapRow(reader));
            }
            return items;
        }

        private static FarmerDashboardProfileDto ReadProfile(DbDataReader reader) => new()
        {
            Id = GetLongOrZero(reader, "Id"),
            UserId = GetLongOrZero(reader, "UserId"),
            FarmerCode = GetStringOrEmpty(reader, "FarmerCode"),
            FarmerName = GetStringOrEmpty(reader, "FarmerName"),
            Mobile = GetStringOrEmpty(reader, "Mobile"),
            FarmName = GetStringOrEmpty(reader, "FarmName"),
            TotalLandArea = GetStringOrEmpty(reader, "TotalLandArea"),
            Village = GetStringOrEmpty(reader, "Village"),
            Mandal = GetStringOrEmpty(reader, "Mandal"),
            District = GetStringOrEmpty(reader, "District"),
            State = GetStringOrEmpty(reader, "State"),
            PinCode = GetStringOrEmpty(reader, "PinCode"),
            PrimaryCrops = GetStringOrEmpty(reader, "PrimaryCrops"),
            BankDetails = new FarmerDashboardBankDetailsDto
            {
                BankName = GetStringOrEmpty(reader, "BankName"),
                AccountNumber = GetStringOrEmpty(reader, "AccountNumber"),
                IfscCode = GetStringOrEmpty(reader, "IfscCode"),
                UpiId = GetStringOrEmpty(reader, "UpiId")
            }
        };

        private static FarmerDashboardKpisDto ReadKpiMetrics(DbDataReader reader) => new()
        {
            TotalCropTypes = GetIntOrZero(reader, "TotalCropTypes"),
            TotalAvailableStock = GetDecimalOrZero(reader, "TotalAvailableStock"),
            TotalQuantitySold = GetDecimalOrZero(reader, "TotalQuantitySold"),
            ConfirmedSalesCount = GetIntOrZero(reader, "ConfirmedSalesCount"),
            TotalSalesAmount = GetDecimalOrZero(reader, "TotalSalesAmount"),
            ExpectedReceivables = GetDecimalOrZero(reader, "ExpectedReceivables"),
            SettledPayments = GetDecimalOrZero(reader, "SettledPayments"),
            PendingConfirmationsCount = GetIntOrZero(reader, "PendingConfirmationsCount"),
            UnreadNotificationsCount = GetIntOrZero(reader, "UnreadNotificationsCount"),
            ActiveListingsCount = GetIntOrZero(reader, "ActiveListingsCount")
        };

        private static string GetStringOrEmpty(DbDataReader reader, string column)
        {
            int idx = reader.GetOrdinal(column);
            return reader.IsDBNull(idx) ? string.Empty : Convert.ToString(reader.GetValue(idx)) ?? string.Empty;
        }

        private static decimal GetDecimalOrZero(DbDataReader reader, string column)
        {
            int idx = reader.GetOrdinal(column);
            return reader.IsDBNull(idx) ? 0.00m : Convert.ToDecimal(reader.GetValue(idx));
        }

        private static int GetIntOrZero(DbDataReader reader, string column)
        {
            int idx = reader.GetOrdinal(column);
            return reader.IsDBNull(idx) ? 0 : Convert.ToInt32(reader.GetValue(idx));
        }

        private static long GetLongOrZero(DbDataReader reader, string column)
        {
            int idx = reader.GetOrdinal(column);
            return reader.IsDBNull(idx) ? 0L : Convert.ToInt64(reader.GetValue(idx));
        }
    }
}
