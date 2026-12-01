using System;
using System.Threading;
using System.Threading.Tasks;
using AgriPurchaseBilling.Application.Interfaces;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Hosting;
using Microsoft.Extensions.Logging;

namespace AgriPurchaseBilling.Infrastructure.Services
{
    /// <summary>
    /// Background scheduler that automatically syncs live Agmarknet market prices
    /// once on startup and every 4 hours so daily_market_prices stores day-to-day history.
    /// </summary>
    public class DailyMarketPriceSyncHostedService : BackgroundService
    {
        private static readonly TimeSpan SyncInterval = TimeSpan.FromHours(4);
        private readonly IServiceScopeFactory _scopeFactory;
        private readonly ILogger<DailyMarketPriceSyncHostedService> _logger;

        public DailyMarketPriceSyncHostedService(
            IServiceScopeFactory scopeFactory,
            ILogger<DailyMarketPriceSyncHostedService> logger)
        {
            _scopeFactory = scopeFactory;
            _logger = logger;
        }

        protected override async Task ExecuteAsync(CancellationToken stoppingToken)
        {
            // Delay slightly so Kestrel & Stored Procedures finish initializing first
            await Task.Delay(TimeSpan.FromSeconds(5), stoppingToken);

            await SyncIfNeededAsync(stoppingToken);

            using var timer = new PeriodicTimer(SyncInterval);
            while (await timer.WaitForNextTickAsync(stoppingToken))
            {
                await SyncIfNeededAsync(stoppingToken);
            }
        }

        private async Task SyncIfNeededAsync(CancellationToken ct)
        {
            try
            {
                using var scope = _scopeFactory.CreateScope();
                var syncService = scope.ServiceProvider.GetRequiredService<IDataGovInMarketPriceService>();
                await syncService.EnsureTodayMarketPricesSyncedAsync(ct);
            }
            catch (OperationCanceledException) when (ct.IsCancellationRequested)
            {
                // Graceful shutdown
            }
            catch (Exception ex)
            {
                _logger.LogError(ex, "[DailyMarketPriceSync] Error during scheduled daily market price sync.");
            }
        }
    }
}
