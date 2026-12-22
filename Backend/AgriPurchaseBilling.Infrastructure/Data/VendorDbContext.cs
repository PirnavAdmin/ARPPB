using AgriPurchaseBilling.Domain.Entities;
using AgriPurchaseBilling.Domain.Entities.VendorOperations;
using Microsoft.EntityFrameworkCore;

namespace AgriPurchaseBilling.Infrastructure.Data
{
    /// <summary>
    /// MIGRATION-ONLY DbContext for Vendor-owned schema changes.
    ///
    /// - Not registered in Program.cs / DI: runtime Vendor APIs keep using AppDbContext,
    ///   VendorOperationsDbContext and VendorPortalDb (stored procedures) exactly as before.
    /// - Uses its own history table __VendorMigrationsHistory (see VendorDbContextFactory), so it never
    ///   touches __EFMigrationsHistory (AppDbContext) or __FarmerMigrationsHistory (FarmerDbContext).
    /// - Contains ONLY confirmed Vendor-owned tables. Shared tables referenced by foreign keys
    ///   (users) are mapped with ExcludeFromMigrations() so EF never creates/alters/drops them.
    /// - Entity classes are reused from the Domain project; mapping mirrors the existing runtime
    ///   contexts (VendorOperationsDbContext and the Vendor sections of AppDbContext).
    /// </summary>
    public class VendorDbContext : DbContext
    {
        public VendorDbContext(DbContextOptions<VendorDbContext> options)
            : base(options)
        {
        }

        // Vendor identity / profile (originally mapped in AppDbContext)
        public DbSet<Vendor> Vendors => Set<Vendor>();
        public DbSet<VendorProfile> VendorProfiles => Set<VendorProfile>();
        public DbSet<VendorBankAccount> VendorBankAccounts => Set<VendorBankAccount>();

        // Vendor portal sales / OTP (originally mapped in AppDbContext)
        public DbSet<VpSale> VpSales => Set<VpSale>();
        public DbSet<VpSaleItem> VpSaleItems => Set<VpSaleItem>();
        public DbSet<VpOtpConfirmation> VpOtpConfirmations => Set<VpOtpConfirmation>();

        // Vendor operations (originally mapped in VendorOperationsDbContext)
        public DbSet<VendorFarmer> VendorFarmers => Set<VendorFarmer>();
        public DbSet<VendorFarmerPurchase> VendorFarmerPurchases => Set<VendorFarmerPurchase>();
        public DbSet<VendorFarmerPayment> VendorFarmerPayments => Set<VendorFarmerPayment>();
        public DbSet<VendorFarmerOtpLog> VendorFarmerOtpLogs => Set<VendorFarmerOtpLog>();
        public DbSet<VendorMiddleman> VendorMiddlemen => Set<VendorMiddleman>();
        public DbSet<VendorMiddlemanPurchase> VendorMiddlemanPurchases => Set<VendorMiddlemanPurchase>();
        public DbSet<VendorMiddlemanPayment> VendorMiddlemanPayments => Set<VendorMiddlemanPayment>();
        public DbSet<VendorMiddlemanOtpLog> VendorMiddlemanOtpLogs => Set<VendorMiddlemanOtpLog>();
        public DbSet<VendorCustomer> VendorCustomers => Set<VendorCustomer>();
        public DbSet<VendorCustomerOrder> VendorCustomerOrders => Set<VendorCustomerOrder>();
        public DbSet<VendorRawMaterialStock> VendorRawMaterialStocks => Set<VendorRawMaterialStock>();
        public DbSet<VendorStockMovement> VendorStockMovements => Set<VendorStockMovement>();
        public DbSet<VendorProcessingBatch> VendorProcessingBatches => Set<VendorProcessingBatch>();
        public DbSet<VendorProcessingOutput> VendorProcessingOutputs => Set<VendorProcessingOutput>();
        // NOTE: vendor_finished_products is mapped by TWO classes in the runtime contexts
        // (Domain.Entities.VendorFinishedProduct in AppDbContext, VendorOperations.VendorFinishedProduct in
        // VendorOperationsDbContext). Only the VendorOperations one (full read/write model with movements) is used here.
        public DbSet<AgriPurchaseBilling.Domain.Entities.VendorOperations.VendorFinishedProduct> VendorFinishedProducts
            => Set<AgriPurchaseBilling.Domain.Entities.VendorOperations.VendorFinishedProduct>();
        public DbSet<VendorFinishedProductMovement> VendorFinishedProductMovements => Set<VendorFinishedProductMovement>();

        protected override void OnModelCreating(ModelBuilder modelBuilder)
        {
            base.OnModelCreating(modelBuilder);

            ConfigureSharedReferences(modelBuilder);
            ConfigureIdentityAndProfile(modelBuilder);
            ConfigureVendorPortalSales(modelBuilder);
            ConfigureVendorOperations(modelBuilder);

            // Last step: align types/defaults/extra columns/index+FK names/collations with the LIVE schema
            // (verified read-only). Code-side only; never changes the database.
            VendorLiveSchemaAlignment.Apply(modelBuilder);
        }

        // --- Shared tables: referenced only, never migrated by Vendor migrations ---------------------------------
        private static void ConfigureSharedReferences(ModelBuilder modelBuilder)
        {
            modelBuilder.Entity<User>(entity =>
            {
                // Keep other modules' tables out of the Vendor model: User has navigations to
                // Farmer/Customer/Middleman/MiddlemanProfile/UserMobileHistory that would otherwise be pulled in.
                entity.Ignore(u => u.Farmer);
                entity.Ignore(u => u.Customer);
                entity.Ignore(u => u.Middleman);
                entity.Ignore(u => u.MiddlemanProfile);
                entity.Ignore(u => u.MobileHistories);
                entity.ToTable("Users", t => t.ExcludeFromMigrations());
            });
        }

        // --- Vendors / vendor_profiles / vendor_bank_accounts ---------------------------------------------------
        private static void ConfigureIdentityAndProfile(ModelBuilder modelBuilder)
        {
            modelBuilder.Entity<Vendor>(entity =>
            {
                entity.ToTable("Vendors");
                entity.HasKey(e => e.Id);
                entity.Property(e => e.Id).ValueGeneratedOnAdd();
                entity.Property(e => e.VendorCode).IsRequired().HasMaxLength(30);
                entity.HasIndex(e => e.VendorCode).IsUnique().HasDatabaseName("IX_Vendors_VendorCode");
                entity.Ignore(e => e.Profile);
                entity.Property(e => e.UserId).IsRequired();
                entity.HasIndex(e => e.UserId).IsUnique().HasDatabaseName("IX_Vendors_UserId");
                entity.HasOne(e => e.User)
                    .WithOne(u => u.Vendor)
                    .HasForeignKey<Vendor>(e => e.UserId)
                    .OnDelete(DeleteBehavior.Cascade);
                entity.Property(e => e.CreatedAt).HasDefaultValueSql("CURRENT_TIMESTAMP(6)");
                entity.Property(e => e.UpdatedAt).HasDefaultValueSql("CURRENT_TIMESTAMP(6) ON UPDATE CURRENT_TIMESTAMP(6)");
            });

            modelBuilder.Entity<VendorProfile>(entity =>
            {
                entity.ToTable("vendor_profiles");
                entity.HasKey(e => e.Id);
                entity.Property(e => e.Id).HasColumnName("id").ValueGeneratedOnAdd();
                entity.Property(e => e.VendorId).HasColumnName("vendor_id");
                entity.Property(e => e.VendorCode).HasColumnName("vendor_code").IsRequired().HasMaxLength(30);
                entity.HasIndex(e => e.VendorCode).IsUnique().HasDatabaseName("UX_vendor_profiles_code");
                // Live DB has a NON-unique index IX_vendor_profiles_vendor_id (AppDbContext declares it unique/1:1).
                // Modelled as many-to-one here so the snapshot matches the real schema.
                entity.Property(e => e.BusinessName).HasColumnName("business_name").IsRequired().HasMaxLength(200);
                entity.Property(e => e.OwnerName).HasColumnName("owner_name").IsRequired().HasMaxLength(100);
                entity.Property(e => e.Mobile).HasColumnName("mobile").IsRequired().HasMaxLength(10);
                entity.Property(e => e.Email).HasColumnName("email").IsRequired().HasMaxLength(150);
                entity.Property(e => e.Gstin).HasColumnName("gstin").IsRequired(false).HasMaxLength(15);
                entity.Property(e => e.BusinessRegNumber).HasColumnName("business_reg_number").IsRequired().HasMaxLength(50);
                entity.Property(e => e.BusinessType).HasColumnName("business_type").IsRequired().HasMaxLength(100);
                entity.Property(e => e.BusinessAddress).HasColumnName("business_address").IsRequired().HasMaxLength(500);
                entity.Property(e => e.District).HasColumnName("district").IsRequired().HasMaxLength(100);
                entity.Property(e => e.State).HasColumnName("state").IsRequired().HasMaxLength(100);
                entity.Property(e => e.PinCode).HasColumnName("pin_code").IsRequired().HasMaxLength(6);
                entity.Property(e => e.IsActive).HasColumnName("is_active").HasDefaultValue(true);
                entity.Property(e => e.IsVerified).HasColumnName("is_verified").HasDefaultValue(false);
                entity.Property(e => e.OtpSecurityEnabled).HasColumnName("otp_security_enabled").HasDefaultValue(true);
                entity.Property(e => e.GstBillingEnabled).HasColumnName("gst_billing_enabled").HasDefaultValue(true);
                entity.Property(e => e.ComplianceUpdatedAt).HasColumnName("compliance_updated_at");
                entity.Property(e => e.CreatedAt).HasColumnName("created_at").HasDefaultValueSql("CURRENT_TIMESTAMP(6)");
                entity.Property(e => e.UpdatedAt).HasColumnName("updated_at").HasDefaultValueSql("CURRENT_TIMESTAMP(6) ON UPDATE CURRENT_TIMESTAMP(6)");
                entity.HasOne(e => e.Vendor)
                    .WithMany()
                    .HasForeignKey(e => e.VendorId)
                    .OnDelete(DeleteBehavior.SetNull);
            });

            modelBuilder.Entity<VendorBankAccount>(entity =>
            {
                entity.ToTable("vendor_bank_accounts");
                entity.HasKey(e => e.Id);
                entity.Property(e => e.Id).HasColumnName("id").ValueGeneratedOnAdd();
                entity.Property(e => e.VendorProfileId).HasColumnName("vendor_profile_id").IsRequired();
                entity.HasIndex(e => e.VendorProfileId).HasDatabaseName("IX_vendor_bank_accounts_profile");
                entity.Property(e => e.AccountHolderName).HasColumnName("account_holder_name").IsRequired().HasMaxLength(200);
                entity.Property(e => e.BankName).HasColumnName("bank_name").IsRequired().HasMaxLength(150);
                entity.Property(e => e.BranchName).HasColumnName("branch_name").IsRequired().HasMaxLength(150);
                entity.Property(e => e.AccountNumber).HasColumnName("account_number").IsRequired().HasMaxLength(20);
                entity.Property(e => e.IfscCode).HasColumnName("ifsc_code").IsRequired().HasMaxLength(11);
                entity.Property(e => e.IsPrimary).HasColumnName("is_primary").HasDefaultValue(true);
                entity.Property(e => e.CreatedAt).HasColumnName("created_at").HasDefaultValueSql("CURRENT_TIMESTAMP(6)");
                entity.Property(e => e.UpdatedAt).HasColumnName("updated_at").HasDefaultValueSql("CURRENT_TIMESTAMP(6) ON UPDATE CURRENT_TIMESTAMP(6)");
                entity.HasOne(e => e.VendorProfile)
                    .WithMany()
                    .HasForeignKey(e => e.VendorProfileId)
                    .OnDelete(DeleteBehavior.Cascade);
            });
        }

        // --- vp_sales / vp_sale_items / vp_otp_confirmations ----------------------------------------------------
        private static void ConfigureVendorPortalSales(ModelBuilder modelBuilder)
        {
            modelBuilder.Entity<VpSale>(entity =>
            {
                entity.ToTable("vp_sales");
                entity.HasKey(e => e.Id);
                entity.Property(e => e.Id).HasColumnName("id").ValueGeneratedOnAdd();
                entity.Property(e => e.VendorId).HasColumnName("vendor_id").IsRequired();
                entity.Property(e => e.MiddlemanId).HasColumnName("middleman_id");
                entity.Property(e => e.SaleCode).HasColumnName("sale_code").IsRequired().HasMaxLength(40);
                entity.Property(e => e.OrderCode).HasColumnName("order_code").IsRequired().HasMaxLength(40);
                entity.Property(e => e.CustomerUserId).HasColumnName("customer_user_id").IsRequired();
                entity.Property(e => e.CustomerCode).HasColumnName("customer_code").HasMaxLength(30);
                entity.Property(e => e.CustomerName).HasColumnName("customer_name").IsRequired().HasMaxLength(100);
                entity.Property(e => e.BusinessName).HasColumnName("business_name").HasMaxLength(200);
                entity.Property(e => e.CustomerMobile).HasColumnName("customer_mobile").HasMaxLength(15);
                entity.Property(e => e.CustomerEmail).HasColumnName("customer_email").HasMaxLength(150);
                entity.Property(e => e.CustomerDistrict).HasColumnName("customer_district").HasMaxLength(100);
                entity.Property(e => e.CustomerState).HasColumnName("customer_state").HasMaxLength(100);
                entity.Property(e => e.DeliveryAddress).HasColumnName("delivery_address").HasMaxLength(500);
                entity.Property(e => e.ItemsSubtotal).HasColumnName("items_subtotal").HasPrecision(18, 2);
                entity.Property(e => e.DiscountAmount).HasColumnName("discount_amount").HasPrecision(18, 2);
                entity.Property(e => e.TaxAmount).HasColumnName("tax_amount").HasPrecision(18, 2);
                entity.Property(e => e.DeliveryCharges).HasColumnName("delivery_charges").HasPrecision(18, 2);
                entity.Property(e => e.OtherCharges).HasColumnName("other_charges").HasPrecision(18, 2);
                entity.Property(e => e.TotalAmount).HasColumnName("total_amount").HasPrecision(18, 2);
                entity.Property(e => e.AmountReceived).HasColumnName("amount_received").HasPrecision(18, 2);
                entity.Property(e => e.SaleDate).HasColumnName("sale_date");
                entity.Property(e => e.ExpectedDeliveryDate).HasColumnName("expected_delivery_date");
                entity.Property(e => e.ExpectedPaymentDate).HasColumnName("expected_payment_date");
                entity.Property(e => e.PaymentTerms).HasColumnName("payment_terms").HasMaxLength(50);
                entity.Property(e => e.Notes).HasColumnName("notes").HasMaxLength(1000);
                entity.Property(e => e.OtpStatus).HasColumnName("otp_status").IsRequired().HasMaxLength(20);
                entity.Property(e => e.PaymentStatus).HasColumnName("payment_status").IsRequired().HasMaxLength(20);
                entity.Property(e => e.OrderStatus).HasColumnName("order_status").IsRequired().HasMaxLength(20);
                entity.Property(e => e.CancelReason).HasColumnName("cancel_reason").HasMaxLength(500);
                entity.Property(e => e.DeliveredAt).HasColumnName("delivered_at");
                entity.Property(e => e.CreatedAt).HasColumnName("created_at");
                entity.Property(e => e.UpdatedAt).HasColumnName("updated_at");
            });

            modelBuilder.Entity<VpSaleItem>(entity =>
            {
                entity.ToTable("vp_sale_items");
                entity.HasKey(e => e.Id);
                entity.Property(e => e.Id).HasColumnName("id").ValueGeneratedOnAdd();
                entity.Property(e => e.SaleId).HasColumnName("sale_id").IsRequired();
                entity.Property(e => e.FinishedBatchId).HasColumnName("finished_batch_id").IsRequired();
                entity.Property(e => e.ProductName).HasColumnName("product_name").IsRequired().HasMaxLength(150);
                entity.Property(e => e.BatchCode).HasColumnName("batch_code").IsRequired().HasMaxLength(40);
                entity.Property(e => e.ProcessingBatchRef).HasColumnName("processing_batch_ref").HasMaxLength(50);
                entity.Property(e => e.Quantity).HasColumnName("quantity").HasPrecision(18, 3);
                entity.Property(e => e.Unit).HasColumnName("unit").IsRequired().HasMaxLength(20);
                entity.Property(e => e.PricePerUnit).HasColumnName("price_per_unit").HasPrecision(18, 2);
                entity.Property(e => e.CostPerUnit).HasColumnName("cost_per_unit").HasPrecision(18, 2);
                entity.Property(e => e.LineTotal).HasColumnName("line_total").HasPrecision(18, 2);
                entity.HasOne(e => e.Sale)
                    .WithMany(s => s.Items)
                    .HasForeignKey(e => e.SaleId)
                    .OnDelete(DeleteBehavior.Cascade);
            });

            modelBuilder.Entity<VpOtpConfirmation>(entity =>
            {
                entity.ToTable("vp_otp_confirmations");
                entity.HasKey(e => e.Id);
                entity.Property(e => e.Id).HasColumnName("id").ValueGeneratedOnAdd();
                entity.Property(e => e.VendorId).HasColumnName("vendor_id").IsRequired();
                entity.Property(e => e.ConfirmationCode).HasColumnName("confirmation_code").HasMaxLength(30);
                entity.Property(e => e.TransactionCode).HasColumnName("transaction_code").IsRequired().HasMaxLength(40);
                entity.Property(e => e.PartyCategory).HasColumnName("party_category").IsRequired().HasMaxLength(20);
                entity.Property(e => e.PartyName).HasColumnName("party_name").IsRequired().HasMaxLength(150);
                entity.Property(e => e.PartyCode).HasColumnName("party_code").HasMaxLength(40);
                entity.Property(e => e.Mobile).HasColumnName("mobile").HasMaxLength(15);
                entity.Property(e => e.TransactionType).HasColumnName("transaction_type").IsRequired().HasMaxLength(40);
                entity.Property(e => e.Product).HasColumnName("product").HasMaxLength(250);
                entity.Property(e => e.Quantity).HasColumnName("quantity").HasPrecision(18, 3);
                entity.Property(e => e.Unit).HasColumnName("unit").HasMaxLength(20);
                entity.Property(e => e.Amount).HasColumnName("amount").HasPrecision(18, 2);
                entity.Property(e => e.OtpHash).HasColumnName("otp_hash").HasMaxLength(255);
                entity.Property(e => e.OtpStatus).HasColumnName("otp_status").IsRequired().HasMaxLength(20);
                entity.Property(e => e.Attempts).HasColumnName("attempts");
                entity.Property(e => e.SentAt).HasColumnName("sent_at");
                entity.Property(e => e.ExpiresAt).HasColumnName("expires_at");
                entity.Property(e => e.ConfirmedAt).HasColumnName("confirmed_at");
                entity.Property(e => e.SaleId).HasColumnName("sale_id");
                entity.Property(e => e.CreatedAt).HasColumnName("created_at");
                entity.Property(e => e.UpdatedAt).HasColumnName("updated_at");

                // AppDbContext declares an FK vp_otp_confirmations.sale_id -> vp_sales.id (Restrict), but that
                // constraint does NOT exist in the live database (verified read-only). It is intentionally not
                // modelled here so the baseline snapshot matches the real schema; sale_id stays a plain column.
                entity.Ignore(e => e.Sale);
            });
        }

        // --- vendor_* operations tables -------------------------------------------------------------------------
        private static void ConfigureVendorOperations(ModelBuilder modelBuilder)
        {
            modelBuilder.Entity<VendorFarmer>(entity =>
            {
                entity.ToTable("vendor_farmers");
                entity.HasKey(e => e.Id);
                entity.HasIndex(e => new { e.VendorId, e.FarmerCode }).IsUnique();
                entity.Property(e => e.LandAcres).HasPrecision(10, 2);
                entity.HasMany(e => e.Purchases).WithOne(p => p.Farmer).HasForeignKey(p => p.FarmerId).OnDelete(DeleteBehavior.Cascade);
                entity.HasMany(e => e.Payments).WithOne(p => p.Farmer).HasForeignKey(p => p.FarmerId).OnDelete(DeleteBehavior.Cascade);
                entity.HasMany(e => e.OtpLogs).WithOne(p => p.Farmer).HasForeignKey(p => p.FarmerId).OnDelete(DeleteBehavior.Cascade);
            });

            modelBuilder.Entity<VendorFarmerPurchase>(entity =>
            {
                entity.ToTable("vendor_farmer_purchases");
                entity.HasKey(e => e.Id);
                entity.Property(e => e.Quantity).HasPrecision(12, 2);
                entity.Property(e => e.RatePerUnit).HasPrecision(12, 2);
                entity.Property(e => e.TotalAmount).HasPrecision(14, 2);
                entity.Property(e => e.DueAmount).HasPrecision(14, 2);
            });

            modelBuilder.Entity<VendorFarmerPayment>(entity =>
            {
                entity.ToTable("vendor_farmer_payments");
                entity.HasKey(e => e.Id);
                entity.Property(e => e.Amount).HasPrecision(14, 2);
            });

            modelBuilder.Entity<VendorFarmerOtpLog>(entity =>
            {
                entity.ToTable("vendor_farmer_otp_logs");
                entity.HasKey(e => e.Id);
            });

            modelBuilder.Entity<VendorMiddleman>(entity =>
            {
                entity.ToTable("vendor_middlemen");
                entity.HasKey(e => e.Id);
                entity.HasIndex(e => new { e.VendorId, e.MiddlemanCode }).IsUnique();
                entity.Property(e => e.OpeningBalance).HasPrecision(14, 2);
                entity.HasMany(e => e.Purchases).WithOne(p => p.Middleman).HasForeignKey(p => p.MiddlemanId).OnDelete(DeleteBehavior.Cascade);
                entity.HasMany(e => e.Payments).WithOne(p => p.Middleman).HasForeignKey(p => p.MiddlemanId).OnDelete(DeleteBehavior.Cascade);
                entity.HasMany(e => e.OtpLogs).WithOne(p => p.Middleman).HasForeignKey(p => p.MiddlemanId).OnDelete(DeleteBehavior.Cascade);
            });

            modelBuilder.Entity<VendorMiddlemanPurchase>(entity =>
            {
                entity.ToTable("vendor_middleman_purchases");
                entity.HasKey(e => e.Id);
                entity.Property(e => e.Quantity).HasPrecision(12, 2);
                entity.Property(e => e.RatePerUnit).HasPrecision(12, 2);
                entity.Property(e => e.TotalAmount).HasPrecision(14, 2);
                entity.Property(e => e.DueAmount).HasPrecision(14, 2);
            });

            modelBuilder.Entity<VendorMiddlemanPayment>(entity =>
            {
                entity.ToTable("vendor_middleman_payments");
                entity.HasKey(e => e.Id);
                entity.Property(e => e.Amount).HasPrecision(14, 2);
            });

            modelBuilder.Entity<VendorMiddlemanOtpLog>(entity =>
            {
                entity.ToTable("vendor_middleman_otp_logs");
                entity.HasKey(e => e.Id);
            });

            modelBuilder.Entity<VendorCustomer>(entity =>
            {
                entity.ToTable("vendor_customers");
                entity.HasKey(e => e.Id);
                entity.HasIndex(e => new { e.VendorId, e.CustomerCode }).IsUnique();
                entity.Property(e => e.CreditLimit).HasPrecision(14, 2);
                entity.HasMany(e => e.Orders).WithOne(p => p.Customer).HasForeignKey(p => p.CustomerId).OnDelete(DeleteBehavior.Cascade);
            });

            modelBuilder.Entity<VendorCustomerOrder>(entity =>
            {
                entity.ToTable("vendor_customer_orders");
                entity.HasKey(e => e.Id);
                entity.Property(e => e.Quantity).HasPrecision(12, 2);
                entity.Property(e => e.TotalAmount).HasPrecision(14, 2);
                entity.Property(e => e.DueAmount).HasPrecision(14, 2);
            });

            modelBuilder.Entity<VendorRawMaterialStock>(entity =>
            {
                entity.ToTable("vendor_raw_material_stocks");
                entity.HasKey(e => e.Id);
                entity.HasIndex(e => new { e.VendorId, e.StockCode }).IsUnique();
                entity.Property(e => e.PurchasedQuantity).HasPrecision(12, 2);
                entity.Property(e => e.ProcessedQuantity).HasPrecision(12, 2);
                entity.Property(e => e.AvailableQuantity).HasPrecision(12, 2);
                entity.Property(e => e.AverageCost).HasPrecision(14, 2);
                entity.Property(e => e.MinThresholdQuantity).HasPrecision(12, 2);
                entity.HasMany(e => e.Movements).WithOne(p => p.Stock).HasForeignKey(p => p.StockId).OnDelete(DeleteBehavior.Cascade);
            });

            modelBuilder.Entity<VendorStockMovement>(entity =>
            {
                entity.ToTable("vendor_stock_movements");
                entity.HasKey(e => e.Id);
                entity.Property(e => e.QuantityChange).HasPrecision(12, 2);
                entity.Property(e => e.BalanceAfter).HasPrecision(12, 2);
            });

            modelBuilder.Entity<VendorProcessingBatch>(entity =>
            {
                entity.ToTable("vendor_processing_batches");
                entity.HasKey(e => e.Id);
                entity.HasIndex(e => new { e.VendorId, e.ProcessingCode }).IsUnique();
                entity.Property(e => e.InputQuantity).HasPrecision(12, 2);
                entity.Property(e => e.WastageQuantity).HasPrecision(12, 2);
                entity.Property(e => e.WastagePercentage).HasPrecision(6, 2);
                entity.Property(e => e.ProcessingExpenses).HasPrecision(14, 2);
                entity.Property(e => e.TotalBatchCost).HasPrecision(14, 2);
                entity.Property(e => e.UnitCost).HasPrecision(14, 2);
                entity.HasMany(e => e.Outputs).WithOne(p => p.ProcessingBatch).HasForeignKey(p => p.ProcessingBatchId).OnDelete(DeleteBehavior.Cascade);
            });

            modelBuilder.Entity<VendorProcessingOutput>(entity =>
            {
                entity.ToTable("vendor_processing_outputs");
                entity.HasKey(e => e.Id);
                entity.Property(e => e.OutputQuantity).HasPrecision(12, 2);
            });

            modelBuilder.Entity<AgriPurchaseBilling.Domain.Entities.VendorOperations.VendorFinishedProduct>(entity =>
            {
                entity.ToTable("vendor_finished_products");
                entity.HasKey(e => e.Id);
                entity.HasIndex(e => new { e.VendorId, e.ProductCode }).IsUnique();
                entity.Property(e => e.AvailableQuantity).HasPrecision(12, 2);
                entity.Property(e => e.SoldQuantity).HasPrecision(12, 2);
                entity.Property(e => e.ProductionCost).HasPrecision(14, 2);
                entity.Property(e => e.SellingPrice).HasPrecision(14, 2);
                entity.Property(e => e.ProfitMarginPercentage).HasPrecision(6, 2);
                entity.Property(e => e.MinThresholdQuantity).HasPrecision(12, 2);
                entity.HasMany(e => e.Movements).WithOne(p => p.FinishedProduct).HasForeignKey(p => p.FinishedProductId).OnDelete(DeleteBehavior.Cascade);
            });

            modelBuilder.Entity<VendorFinishedProductMovement>(entity =>
            {
                entity.ToTable("vendor_finished_product_movements");
                entity.HasKey(e => e.Id);
                entity.Property(e => e.QuantityChange).HasPrecision(12, 2);
                entity.Property(e => e.BalanceAfter).HasPrecision(12, 2);
            });
        }
    }
}
