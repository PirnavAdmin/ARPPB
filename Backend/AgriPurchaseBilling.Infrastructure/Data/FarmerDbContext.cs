using AgriPurchaseBilling.Domain.Entities;
using Microsoft.EntityFrameworkCore;

namespace AgriPurchaseBilling.Infrastructure.Data
{
    /// <summary>
    /// Migration-only DbContext for Farmer-owned schema changes.
    /// Uses __FarmerMigrationsHistory so it never conflicts with AppDbContext (__EFMigrationsHistory).
    /// </summary>
    public class FarmerDbContext : DbContext
    {
        public FarmerDbContext(DbContextOptions<FarmerDbContext> options)
            : base(options)
        {
        }

        public DbSet<Farmer> Farmers => Set<Farmer>();
        public DbSet<FarmerBankAccount> FarmerBankAccounts => Set<FarmerBankAccount>();
        public DbSet<FarmerMobileHistory> FarmerMobileHistories => Set<FarmerMobileHistory>();
        public DbSet<FarmerPayment> FarmerPayments => Set<FarmerPayment>();
        public DbSet<FarmerPaymentAttempt> FarmerPaymentAttempts => Set<FarmerPaymentAttempt>();

        protected override void OnModelCreating(ModelBuilder modelBuilder)
        {
            base.OnModelCreating(modelBuilder);

            // Shared authentication table: referenced by Farmer.UserId, excluded from Farmer migrations.
            modelBuilder.Entity<User>().ToTable("users", t => t.ExcludeFromMigrations());

            modelBuilder.Entity<Farmer>().ToTable("farmers");
            modelBuilder.Entity<FarmerBankAccount>().ToTable("farmer_bank_accounts");
            modelBuilder.Entity<FarmerMobileHistory>().ToTable("farmer_mobile_histories");
        }
    }
}
