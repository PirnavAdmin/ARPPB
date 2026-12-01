using System;
using System.Collections.Generic;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;
using AgriPurchaseBilling.Application.DTOs;
using AgriPurchaseBilling.Application.Interfaces;

namespace AgriPurchaseBilling.Infrastructure.Services
{
    public class FarmerDashboardService : IFarmerDashboardService
    {
        private readonly IFarmerDashboardRepository _repository;
        private readonly IFarmerMarketPriceRepository _marketPriceRepository;
        private readonly IDataGovInMarketPriceService _dataGovInService;

        public FarmerDashboardService(
            IFarmerDashboardRepository repository,
            IFarmerMarketPriceRepository marketPriceRepository,
            IDataGovInMarketPriceService dataGovInService)
        {
            _repository = repository;
            _marketPriceRepository = marketPriceRepository;
            _dataGovInService = dataGovInService;
        }

        public async Task<FarmerDashboardResponseDto?> GetDashboardAsync(long userId, CancellationToken cancellationToken = default)
        {
            if (userId <= 0)
            {
                return null;
            }

            var dashboard = await _repository.GetDashboardAsync(userId, cancellationToken);
            if (dashboard == null)
            {
                return null;
            }

            // Ensure daily_market_prices is populated if the table has 0 rows
            if (dashboard.MarketPrices.Count == 0 && await _marketPriceRepository.GetTotalCountAsync(cancellationToken) == 0)
            {
                int synced = await _dataGovInService.SyncLiveMarketPricesToDatabaseAsync("All", 1000, cancellationToken);
                if (synced > 0)
                {
                    dashboard = await _repository.GetDashboardAsync(userId, cancellationToken) ?? dashboard;
                }
            }

            PopulatePercentages(dashboard);
            return dashboard;
        }

        private static void PopulatePercentages(FarmerDashboardResponseDto dashboard)
        {
            // Crop breakdown percentages based strictly on real crop sales revenue
            var cropShares = ComputeRoundedPercentages(dashboard.CropSalesBreakdown.Select(c => c.Amount).ToList());
            for (int i = 0; i < dashboard.CropSalesBreakdown.Count; i++)
            {
                dashboard.CropSalesBreakdown[i].Pct = cropShares[i];
            }

            // Buyer distribution percentages based strictly on real channel revenue
            var buyerShares = ComputeRoundedPercentages(dashboard.BuyerDistribution.Select(b => b.Amount).ToList());
            for (int i = 0; i < dashboard.BuyerDistribution.Count; i++)
            {
                dashboard.BuyerDistribution[i].Share = buyerShares[i];
            }

            // Payment breakdown percentages based strictly on real payment amounts
            var paymentShares = ComputeRoundedPercentages(dashboard.PaymentBreakdown.Select(p => p.Amount).ToList());
            for (int i = 0; i < dashboard.PaymentBreakdown.Count; i++)
            {
                dashboard.PaymentBreakdown[i].Pct = paymentShares[i];
            }
        }

        private static List<int> ComputeRoundedPercentages(List<decimal> amounts)
        {
            var result = new List<int>(amounts.Count);
            if (amounts.Count == 0) return result;

            decimal total = amounts.Sum();
            if (total <= 0m)
            {
                for (int i = 0; i < amounts.Count; i++) result.Add(0);
                return result;
            }

            int sumRounded = 0;
            int maxIndex = 0;
            for (int i = 0; i < amounts.Count; i++)
            {
                int pct = (int)Math.Round((amounts[i] / total) * 100m, MidpointRounding.AwayFromZero);
                result.Add(pct);
                sumRounded += pct;
                if (amounts[i] > amounts[maxIndex]) maxIndex = i;
            }

            if (sumRounded != 100 && result[maxIndex] + (100 - sumRounded) >= 0)
            {
                result[maxIndex] += (100 - sumRounded);
            }

            return result;
        }
    }
}
