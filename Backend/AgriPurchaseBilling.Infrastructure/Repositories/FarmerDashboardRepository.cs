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
    /// Executes sp_FarmerDashboard_GetData without hardcoded or mock fallback data.
    /// </summary>
    public class FarmerDashboardRepository : IFarmerDashboardRepository
    {
        private static readonly string[] CropPalette =
        {
            "#0F766E",
            "#D97706",
            "#0284C7",
            "#EAB308",
            "#DC2626",
            "#7C3AED"
        };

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
                    while (await reader.ReadAsync(cancellationToken))
                    {
                        response.MonthlySales.Add(new FarmerMonthlySalesDto
                        {
                            Month = GetStringOrEmpty(reader, "Month"),
                            Qty = GetDecimalOrZero(reader, "Qty"),
                            Value = GetDecimalOrZero(reader, "Value"),
                            Amount = GetDecimalOrZero(reader, "Amount")
                        });
                    }
                }

                // Result Set 4: Crop-wise Sales Breakdown
                if (await reader.NextResultAsync(cancellationToken))
                {
                    int colorIndex = 0;
                    while (await reader.ReadAsync(cancellationToken))
                    {
                        response.CropSalesBreakdown.Add(new FarmerCropSalesBreakdownDto
                        {
                            Name = GetStringOrEmpty(reader, "Name"),
                            Qty = GetDecimalOrZero(reader, "Qty"),
                            Value = GetDecimalOrZero(reader, "Value"),
                            Amount = GetDecimalOrZero(reader, "Amount"),
                            Color = CropPalette[colorIndex % CropPalette.Length]
                        });
                        colorIndex++;
                    }
                }

                // Result Set 5: Buyer Category Distribution
                if (await reader.NextResultAsync(cancellationToken))
                {
                    while (await reader.ReadAsync(cancellationToken))
                    {
                        response.BuyerDistribution.Add(new FarmerBuyerDistributionDto
                        {
                            Category = GetStringOrEmpty(reader, "Category"),
                            Color = GetStringOrEmpty(reader, "Color"),
                            Count = GetIntOrZero(reader, "Count"),
                            Amount = GetDecimalOrZero(reader, "Amount")
                        });
                    }
                }

                // Result Set 6: Payment Status Breakdown
                if (await reader.NextResultAsync(cancellationToken) && await reader.ReadAsync(cancellationToken))
                {
                    decimal expected = GetDecimalOrZero(reader, "ExpectedAmount");
                    decimal settled = GetDecimalOrZero(reader, "SettledAmount");
                    decimal delayed = GetDecimalOrZero(reader, "DelayedAmount");

                    response.PaymentBreakdown.Add(new FarmerPaymentBreakdownDto
                    {
                        Label = "Expected (Pending Settlement)",
                        Amount = expected,
                        Color = "#D97706"
                    });
                    response.PaymentBreakdown.Add(new FarmerPaymentBreakdownDto
                    {
                        Label = "Received & Settled",
                        Amount = settled,
                        Color = "#16A34A"
                    });
                    response.PaymentBreakdown.Add(new FarmerPaymentBreakdownDto
                    {
                        Label = "Delayed / Audit Pending",
                        Amount = delayed,
                        Color = "#DC2626"
                    });
                }

                // Result Set 7: Registered Crops Inventory
                if (await reader.NextResultAsync(cancellationToken))
                {
                    while (await reader.ReadAsync(cancellationToken))
                    {
                        response.Crops.Add(new FarmerDashboardCropItemDto
                        {
                            Id = GetLongOrZero(reader, "Id"),
                            CropCode = GetStringOrEmpty(reader, "CropCode"),
                            CropName = GetStringOrEmpty(reader, "CropName"),
                            Category = GetStringOrEmpty(reader, "Category"),
                            Variety = GetStringOrEmpty(reader, "Variety"),
                            Season = GetStringOrEmpty(reader, "Season"),
                            CultivationArea = GetDecimalOrZero(reader, "CultivationArea"),
                            HarvestedQuantity = GetDecimalOrZero(reader, "HarvestedQuantity"),
                            AvailableQuantity = GetDecimalOrZero(reader, "AvailableQuantity"),
                            SoldQuantity = GetDecimalOrZero(reader, "SoldQuantity"),
                            Unit = GetStringOrEmpty(reader, "Unit"),
                            ExpectedPrice = GetDecimalOrZero(reader, "ExpectedPrice"),
                            QualityGrade = GetStringOrEmpty(reader, "QualityGrade"),
                            StorageLocation = GetStringOrEmpty(reader, "StorageLocation"),
                            Status = GetStringOrEmpty(reader, "Status")
                        });
                    }
                }

                // Result Set 8: Recent Sales Transactions
                if (await reader.NextResultAsync(cancellationToken))
                {
                    while (await reader.ReadAsync(cancellationToken))
                    {
                        response.RecentSales.Add(new FarmerDashboardSaleItemDto
                        {
                            Id = GetStringOrEmpty(reader, "Id"),
                            Date = GetStringOrEmpty(reader, "Date"),
                            CropName = GetStringOrEmpty(reader, "CropName"),
                            BuyerName = GetStringOrEmpty(reader, "BuyerName"),
                            BuyerCategory = GetStringOrEmpty(reader, "BuyerCategory"),
                            Quantity = GetDecimalOrZero(reader, "Quantity"),
                            Unit = GetStringOrEmpty(reader, "Unit"),
                            Rate = GetDecimalOrZero(reader, "Rate"),
                            TotalAmount = GetDecimalOrZero(reader, "TotalAmount"),
                            TransactionStatus = GetStringOrEmpty(reader, "TransactionStatus"),
                            PaymentStatus = GetStringOrEmpty(reader, "PaymentStatus"),
                            OtpStatus = GetStringOrEmpty(reader, "OtpStatus"),
                            ExpectedPaymentDate = GetStringOrEmpty(reader, "ExpectedPaymentDate")
                        });
                    }
                }

                // Result Set 9: Pending OTP Confirmations
                if (await reader.NextResultAsync(cancellationToken))
                {
                    while (await reader.ReadAsync(cancellationToken))
                    {
                        response.PendingOtpConfirmations.Add(new FarmerDashboardPendingOtpDto
                        {
                            Id = GetLongOrZero(reader, "Id"),
                            SaleCode = GetStringOrEmpty(reader, "SaleCode"),
                            BuyerCategory = GetStringOrEmpty(reader, "BuyerCategory"),
                            BuyerName = GetStringOrEmpty(reader, "BuyerName"),
                            BuyerMobile = GetStringOrEmpty(reader, "BuyerMobile"),
                            CropName = GetStringOrEmpty(reader, "CropName"),
                            CropVariety = GetStringOrEmpty(reader, "CropVariety"),
                            SellingQuantity = GetDecimalOrZero(reader, "SellingQuantity"),
                            Unit = GetStringOrEmpty(reader, "Unit"),
                            PricePerUnit = GetDecimalOrZero(reader, "PricePerUnit"),
                            TotalAmount = GetDecimalOrZero(reader, "TotalAmount"),
                            PickupLocation = GetStringOrEmpty(reader, "PickupLocation"),
                            ExpectedPickupDate = GetStringOrEmpty(reader, "ExpectedPickupDate"),
                            OtpCode = GetStringOrEmpty(reader, "OtpCode"),
                            OtpStatus = GetStringOrEmpty(reader, "OtpStatus"),
                            Status = GetStringOrEmpty(reader, "Status"),
                            CreatedAt = GetStringOrEmpty(reader, "CreatedAt")
                        });
                    }
                }

                // Result Set 10: Live Daily Market Prices
                if (await reader.NextResultAsync(cancellationToken))
                {
                    while (await reader.ReadAsync(cancellationToken))
                    {
                        response.MarketPrices.Add(new FarmerDashboardMarketPriceDto
                        {
                            Id = GetLongOrZero(reader, "Id"),
                            Commodity = GetStringOrEmpty(reader, "Commodity"),
                            Market = GetStringOrEmpty(reader, "Market"),
                            State = GetStringOrEmpty(reader, "State"),
                            ModalPrice = GetDecimalOrZero(reader, "ModalPrice"),
                            Unit = GetStringOrEmpty(reader, "Unit"),
                            Trend = GetStringOrEmpty(reader, "Trend")
                        });
                    }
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
