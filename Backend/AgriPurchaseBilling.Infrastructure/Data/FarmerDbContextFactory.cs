using System;
using System.IO;
using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.Design;
using Microsoft.Extensions.Configuration;

namespace AgriPurchaseBilling.Infrastructure.Data
{
    /// <summary>
    /// Design-time factory for FarmerDbContext so EF Core CLI tools can generate
    /// Farmer-only migrations without running Program.cs startup logic.
    /// </summary>
    public class FarmerDbContextFactory : IDesignTimeDbContextFactory<FarmerDbContext>
    {
        public FarmerDbContext CreateDbContext(string[] args)
        {
            var basePath = Directory.GetCurrentDirectory();
            var apiPath = Path.Combine(basePath, "Backend");
            if (!Directory.Exists(apiPath))
            {
                apiPath = Directory.Exists(Path.Combine(basePath, "..", "Backend"))
                    ? Path.GetFullPath(Path.Combine(basePath, "..", "Backend"))
                    : basePath;
            }

            var configuration = new ConfigurationBuilder()
                .SetBasePath(apiPath)
                .AddJsonFile("appsettings.json", optional: true)
                .AddJsonFile("appsettings.Development.json", optional: true)
                .AddEnvironmentVariables()
                .Build();

            var connectionString = configuration.GetConnectionString("DefaultConnection")
                ?? "Server=localhost;Database=u819242402_arppb;User=root;Password=;";

            var optionsBuilder = new DbContextOptionsBuilder<FarmerDbContext>();
            optionsBuilder.UseMySql(
                connectionString,
                new MySqlServerVersion(new Version(8, 0, 36)),
                mySqlOptions => mySqlOptions.MigrationsHistoryTable("__FarmerMigrationsHistory"));

            return new FarmerDbContext(optionsBuilder.Options);
        }
    }
}
