using System;
using System.IO;
using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.Design;
using Microsoft.Extensions.Configuration;

namespace AgriPurchaseBilling.Infrastructure.Data
{
    /// <summary>
    /// Design-time factory for VendorDbContext so EF Core CLI tools can generate Vendor-only
    /// migrations / scripts WITHOUT running Program.cs (no startup stored-procedure initialisation,
    /// no DI container, no database connection for 'migrations add' / 'migrations script').
    ///
    /// Vendor migrations use their own history table: __VendorMigrationsHistory.
    /// </summary>
    public class VendorDbContextFactory : IDesignTimeDbContextFactory<VendorDbContext>
    {
        public const string MigrationsHistoryTable = "__VendorMigrationsHistory";

        public VendorDbContext CreateDbContext(string[] args)
        {
            var configuration = new ConfigurationBuilder()
                .SetBasePath(FindConfigDirectory())
                .AddJsonFile("appsettings.json", optional: true)
                .AddJsonFile("appsettings.Development.json", optional: true)
                .AddEnvironmentVariables()
                .Build();

            // Fallback is a dummy local connection: with a fixed ServerVersion EF never connects for
            // 'migrations add' or 'migrations script' (without --idempotent).
            var connectionString = configuration.GetConnectionString("DefaultConnection")
                ?? "Server=localhost;Database=design_time_only;User=design_time;Password=design_time;";

            // Same server version the runtime uses in Program.cs, so generated SQL matches runtime behaviour.
            var optionsBuilder = new DbContextOptionsBuilder<VendorDbContext>();
            optionsBuilder.UseMySql(
                connectionString,
                new MariaDbServerVersion(new Version(11, 8, 9)),
                mySqlOptions => mySqlOptions.MigrationsHistoryTable(MigrationsHistoryTable));

            return new VendorDbContext(optionsBuilder.Options);
        }

        private static string FindConfigDirectory()
        {
            foreach (var start in new[] { Directory.GetCurrentDirectory(), AppContext.BaseDirectory })
            {
                var dir = new DirectoryInfo(start);
                while (dir != null)
                {
                    if (File.Exists(Path.Combine(dir.FullName, "appsettings.json")))
                    {
                        return dir.FullName;
                    }
                    dir = dir.Parent;
                }
            }
            return Directory.GetCurrentDirectory();
        }
    }
}
