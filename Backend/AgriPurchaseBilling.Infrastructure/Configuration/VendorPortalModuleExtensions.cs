using System;
using System.IO;
using System.Linq;
using System.Threading.Tasks;
using AgriPurchaseBilling.Application.Interfaces.VendorPortal;
using AgriPurchaseBilling.Application.Security;
using AgriPurchaseBilling.Infrastructure.Data;
using AgriPurchaseBilling.Infrastructure.Repositories;
using Microsoft.AspNetCore.Builder;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.DependencyInjection.Extensions;
using Microsoft.Extensions.Logging;

namespace AgriPurchaseBilling.Infrastructure.Configuration
{
    /// <summary>Registers the vendor-portal modules: Sales, Orders, OTP Confirmations, Ledger and Notifications.</summary>
    public static class VendorPortalModuleExtensions
    {
        public static IServiceCollection AddVendorPortalModule(this IServiceCollection services)
        {
            services.TryAddSingleton<VendorPortalDb>();
            services.TryAddSingleton<IVendorOtpGenerator, VendorOtpGenerator>();

            services.TryAddScoped<IVendorResolver, VendorResolver>();
            services.TryAddScoped<IVendorSalesRepository, VendorSalesRepository>();
            services.TryAddScoped<IVendorOrdersRepository, VendorOrdersRepository>();
            services.TryAddScoped<IVendorConfirmationsRepository, VendorConfirmationsRepository>();
            services.TryAddScoped<IVendorLedgerRepository, VendorLedgerRepository>();
            services.TryAddScoped<IVendorNotificationsRepository, VendorNotificationsRepository>();
            services.TryAddScoped<AgriPurchaseBilling.Application.Interfaces.IVendorProfileExtrasRepository, VendorProfileExtrasRepository>();
            services.TryAddScoped<IVendorPurchasesRepository, VendorPurchasesRepository>();
            return services;
        }

        public static async Task EnsureVendorPortalDataAccessStoredProceduresAsync(this IApplicationBuilder app)
        {
            using var scope = app.ApplicationServices.CreateScope();
            var context = scope.ServiceProvider.GetRequiredService<AppDbContext>();
            var logger = scope.ServiceProvider.GetService<ILogger<AppDbContext>>();

            try
            {
                var conn = context.Database.GetDbConnection();
                if (conn.State != System.Data.ConnectionState.Open)
                {
                    await conn.OpenAsync();
                }

                string[] scriptNames =
                {
                    "VendorPortalDataAccessStoredProcedures.sql",
                    "VendorOrderPaymentVerificationStoredProcedures.sql",
                    "VendorCrossPortalIntegrationFixes.sql"
                };

                foreach (var scriptName in scriptNames)
                {
                    string scriptPath = Path.Combine(AppContext.BaseDirectory, "DatabaseScripts", scriptName);
                    if (!File.Exists(scriptPath))
                    {
                        scriptPath = Path.GetFullPath(Path.Combine(AppContext.BaseDirectory, "..", "..", "..", "DatabaseScripts", scriptName));
                    }

                    if (!File.Exists(scriptPath))
                    {
                        logger?.LogWarning("[VendorPortalDataAccess] Stored procedures script not found at {Path}", scriptPath);
                        continue;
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

                    logger?.LogInformation("[VendorPortalDataAccess] Initialized {ScriptName} successfully.", scriptName);
                }
            }
            catch (Exception ex)
            {
                logger?.LogError(ex, "[VendorPortalDataAccess] Error initializing stored procedures.");
            }
        }
    }
}
