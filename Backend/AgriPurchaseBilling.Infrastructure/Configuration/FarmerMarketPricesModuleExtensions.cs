using System;
using System.IO;
using System.Threading.Tasks;
using AgriPurchaseBilling.Application.Interfaces;
using AgriPurchaseBilling.Application.Services;
using AgriPurchaseBilling.Infrastructure.Repositories;
using AgriPurchaseBilling.Infrastructure.Services;
using Microsoft.AspNetCore.Builder;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Logging;

namespace AgriPurchaseBilling.Infrastructure.Configuration
{
    public static class FarmerMarketPricesModuleExtensions
    {
        public static IServiceCollection AddFarmerMarketPricesModule(this IServiceCollection services)
        {
            services.AddMemoryCache();
            services.AddHttpClient<IDataGovInMarketPriceService, DataGovInMarketPriceService>(client =>
            {
                client.Timeout = TimeSpan.FromSeconds(45);
            });

            services.AddScoped<IFarmerMarketPriceRepository, FarmerMarketPriceRepository>();
            services.AddScoped<IFarmerMarketPriceService, FarmerMarketPriceService>();
            services.AddHostedService<DailyMarketPriceSyncHostedService>();

            return services;
        }

        public static async Task EnsureDailyMarketPricesStoredProceduresAsync(this IApplicationBuilder app)
        {
            using var scope = app.ApplicationServices.CreateScope();
            var context = scope.ServiceProvider.GetRequiredService<AgriPurchaseBilling.Infrastructure.Data.AppDbContext>();
            var logger = scope.ServiceProvider.GetService<ILogger<AgriPurchaseBilling.Infrastructure.Data.AppDbContext>>();

            try
            {
                var conn = (MySqlConnector.MySqlConnection)context.Database.GetDbConnection();
                if (conn.State != System.Data.ConnectionState.Open)
                {
                    await conn.OpenAsync();
                }

                string scriptPath = Path.Combine(AppContext.BaseDirectory, "DatabaseScripts", "DailyMarketPricesProcedures.sql");
                if (!File.Exists(scriptPath))
                {
                    scriptPath = Path.GetFullPath(Path.Combine(AppContext.BaseDirectory, "..", "..", "..", "DatabaseScripts", "DailyMarketPricesProcedures.sql"));
                }

                if (File.Exists(scriptPath))
                {
                    string sql = await File.ReadAllTextAsync(scriptPath);
                    var rawBlocks = sql.Split(new[] { "DELIMITER $$", "DELIMITER ;", "$$" }, StringSplitOptions.RemoveEmptyEntries);
                    foreach (var block in rawBlocks)
                    {
                        var trimmed = block.Trim();
                        if (string.IsNullOrWhiteSpace(trimmed)) continue;

                        if (trimmed.StartsWith("CREATE PROCEDURE", StringComparison.OrdinalIgnoreCase))
                        {
                            try
                            {
                                using var cmd = conn.CreateCommand();
                                cmd.CommandText = trimmed;
                                await cmd.ExecuteNonQueryAsync();
                            }
                            catch (Exception ex)
                            {
                                logger?.LogWarning(ex, "[DailyMarketPrices] Failed executing procedure block: {Snippet}", trimmed[..Math.Min(trimmed.Length, 60)]);
                            }
                        }
                        else
                        {
                            var statements = trimmed.Split(';', StringSplitOptions.RemoveEmptyEntries);
                            foreach (var stmt in statements)
                            {
                                var s = stmt.Trim();
                                if (string.IsNullOrWhiteSpace(s)) continue;
                                try
                                {
                                    using var cmd = conn.CreateCommand();
                                    cmd.CommandText = s;
                                    await cmd.ExecuteNonQueryAsync();
                                }
                                catch (Exception ex)
                                {
                                    logger?.LogWarning(ex, "[DailyMarketPrices] Statement warning: {Snippet}", s[..Math.Min(s.Length, 60)]);
                                }
                            }
                        }
                    }
                    logger?.LogInformation("[DailyMarketPrices] Stored procedures initialized successfully.");
                }
            }
            catch (Exception ex)
            {
                logger?.LogError(ex, "[DailyMarketPrices] Error checking/deploying stored procedures.");
            }
        }
    }
}
