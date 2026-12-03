using System;
using System.IO;
using System.Linq;
using System.Threading.Tasks;
using AgriPurchaseBilling.Application.Interfaces;
using AgriPurchaseBilling.Infrastructure.Repositories;
using AgriPurchaseBilling.Infrastructure.Services;
using Microsoft.AspNetCore.Builder;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Logging;

namespace AgriPurchaseBilling.Infrastructure.Configuration
{
    public static class FarmerDashboardModuleExtensions
    {
        public static IServiceCollection AddFarmerDashboardModule(this IServiceCollection services)
        {
            services.AddScoped<IFarmerDashboardRepository, FarmerDashboardRepository>();
            services.AddScoped<IFarmerDashboardService, FarmerDashboardService>();
            return services;
        }

        public static async Task EnsureFarmerDashboardStoredProceduresAsync(this IApplicationBuilder app)
        {
            using var scope = app.ApplicationServices.CreateScope();
            var context = scope.ServiceProvider.GetRequiredService<AgriPurchaseBilling.Infrastructure.Data.AppDbContext>();
            var logger = scope.ServiceProvider.GetService<ILogger<AgriPurchaseBilling.Infrastructure.Data.AppDbContext>>();

            try
            {
                var conn = context.Database.GetDbConnection();
                if (conn.State != System.Data.ConnectionState.Open)
                {
                    await conn.OpenAsync();
                }

                string scriptPath = Path.Combine(AppContext.BaseDirectory, "DatabaseScripts", "FarmerDashboardStoredProcedures.sql");
                if (!File.Exists(scriptPath))
                {
                    scriptPath = Path.GetFullPath(Path.Combine(AppContext.BaseDirectory, "..", "..", "..", "DatabaseScripts", "FarmerDashboardStoredProcedures.sql"));
                }

                if (!File.Exists(scriptPath))
                {
                    logger?.LogWarning("[FarmerDashboard] Stored procedures script not found at {Path}", scriptPath);
                    return;
                }

                string sql = await File.ReadAllTextAsync(scriptPath);
                var rawBlocks = sql.Split(new[] { "DELIMITER $$", "DELIMITER ;", "$$" }, StringSplitOptions.RemoveEmptyEntries);

                foreach (var block in rawBlocks)
                {
                    var nonCommentLines = block
                        .Split(new[] { "\r\n", "\n" }, StringSplitOptions.None)
                        .Where(line => !line.TrimStart().StartsWith("--"));
                    var trimmed = string.Join(Environment.NewLine, nonCommentLines).Trim();
                    if (string.IsNullOrWhiteSpace(trimmed)) continue;

                    if (trimmed.StartsWith("CREATE PROCEDURE", StringComparison.OrdinalIgnoreCase))
                    {
                        using var cmd = conn.CreateCommand();
                        cmd.CommandText = trimmed;
                        await cmd.ExecuteNonQueryAsync();
                    }
                    else
                    {
                        var statements = trimmed.Split(';', StringSplitOptions.RemoveEmptyEntries);
                        foreach (var stmt in statements)
                        {
                            var s = stmt.Trim();
                            if (string.IsNullOrWhiteSpace(s)) continue;

                            using var cmd = conn.CreateCommand();
                            cmd.CommandText = s;
                            await cmd.ExecuteNonQueryAsync();
                        }
                    }
                }

                logger?.LogInformation("[FarmerDashboard] Stored procedures initialized successfully.");
            }
            catch (Exception ex)
            {
                logger?.LogError(ex, "[FarmerDashboard] Error initializing stored procedures.");
            }
        }
    }
}
