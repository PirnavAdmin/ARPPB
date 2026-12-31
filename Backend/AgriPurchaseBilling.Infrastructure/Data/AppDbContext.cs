using Microsoft.EntityFrameworkCore;
using AgriPurchaseBilling.Domain.Entities;

namespace AgriPurchaseBilling.Infrastructure.Data
{

    public class AppDbContext : DbContext
    {
        public AppDbContext(DbContextOptions<AppDbContext> options)
            : base(options)
        {
        }

        public DbSet<User> Users => Set<User>();
        public DbSet<Farmer> Farmers => Set<Farmer>();
        public DbSet<Customer> Customers => Set<Customer>();
        public DbSet<CustomerProfileEntity> CustomerProfiles => Set<CustomerProfileEntity>();
        public DbSet<CustomerDeliveryAddressEntity> CustomerDeliveryAddresses => Set<CustomerDeliveryAddressEntity>();
        public DbSet<Middleman> Middleman => Set<Middleman>();
        public DbSet<Vendor> Vendors => Set<Vendor>();
        public DbSet<UserOtp> UserOtps => Set<UserOtp>();
        public DbSet<FarmerBankAccount> FarmerBankAccounts => Set<FarmerBankAccount>();
        public DbSet<FarmerMobileHistory> FarmerMobileHistories => Set<FarmerMobileHistory>();
        public DbSet<UserMobileHistory> UserMobileHistories => Set<UserMobileHistory>();
        public DbSet<MiddlemanProfile> MiddlemanProfiles => Set<MiddlemanProfile>();
        public DbSet<VendorProfile> VendorProfiles => Set<VendorProfile>();
        public DbSet<VendorBankAccount> VendorBankAccounts => Set<VendorBankAccount>();
        public DbSet<VendorFinishedProduct> VendorFinishedProducts => Set<VendorFinishedProduct>();
        public DbSet<VpSale> VpSales => Set<VpSale>();
        public DbSet<VpSaleItem> VpSaleItems => Set<VpSaleItem>();
        public DbSet<CustomerNotification> CustomerNotifications => Set<CustomerNotification>();
        public DbSet<CustomerCartItem> CustomerCartItems => Set<CustomerCartItem>();
        public DbSet<CustomerFarmerCartItem> CustomerFarmerCartItems => Set<CustomerFarmerCartItem>();
        public DbSet<CustomerFarmerOrderLink> CustomerFarmerOrderLinks => Set<CustomerFarmerOrderLink>();
        public DbSet<CustomerPayment> CustomerPayments => Set<CustomerPayment>();
        public DbSet<FarmerPayment> FarmerPayments => Set<FarmerPayment>();
        public DbSet<FarmerPaymentAttempt> FarmerPaymentAttempts => Set<FarmerPaymentAttempt>();
        public DbSet<CustomerPaymentAttempt> CustomerPaymentAttempts => Set<CustomerPaymentAttempt>();
        public DbSet<VpOtpConfirmation> VpOtpConfirmations => Set<VpOtpConfirmation>();
        public DbSet<MiddlemanLedger> MiddlemanLedgers => Set<MiddlemanLedger>();
        public DbSet<MiddlemanInventory> MiddlemanInventories => Set<MiddlemanInventory>();
        public DbSet<MiddlemanFarmer> MiddlemanFarmers => Set<MiddlemanFarmer>();
        public DbSet<MiddlemanVendor> MiddlemanVendors => Set<MiddlemanVendor>();
        public DbSet<MiddlemanCustomer> MiddlemanCustomers => Set<MiddlemanCustomer>();
        public DbSet<MiddlemanVendorSale> MiddlemanVendorSales => Set<MiddlemanVendorSale>();
        public DbSet<MiddlemanConfirmation> MiddlemanConfirmations => Set<MiddlemanConfirmation>();
        public DbSet<MiddlemanPurchase> MiddlemanPurchases => Set<MiddlemanPurchase>();
        public DbSet<MiddlemanSale> MiddlemanSales => Set<MiddlemanSale>();
        public DbSet<MiddlemanNotification> MiddlemanNotifications => Set<MiddlemanNotification>();
        public DbSet<MiddlemanPayment> MiddlemanPayments => Set<MiddlemanPayment>();
        public DbSet<FarmerCrop> FarmerCrops => Set<FarmerCrop>();
        public DbSet<FarmerCropYieldLog> FarmerCropYieldLogs => Set<FarmerCropYieldLog>();
        public DbSet<FarmerSale> FarmerSales => Set<FarmerSale>();
        public DbSet<FarmerSellProduct> FarmerSellProducts => Set<FarmerSellProduct>();
        public DbSet<FarmerMySale> FarmerMySales => Set<FarmerMySale>();
        public DbSet<FarmerNotification> FarmerNotifications => Set<FarmerNotification>();
        public DbSet<DailyMandiMarketPrice> DailyMandiMarketPrices => Set<DailyMandiMarketPrice>();

        protected override void OnModelCreating(ModelBuilder modelBuilder)
        {
            base.OnModelCreating(modelBuilder);

            // Users
            modelBuilder.Entity<User>(entity =>
            {
                entity.ToTable("Users");

                entity.HasKey(e => e.Id);

                entity.Property(e => e.Id)
                    .HasColumnName("Id")
                    .ValueGeneratedOnAdd();

                entity.Property(e => e.FullName)
                    .HasColumnName("FullName")
                    .IsRequired()
                    .HasMaxLength(100);

                entity.Property(e => e.Email)
                    .HasColumnName("Email")
                    .IsRequired(false)
                    .HasMaxLength(100);

                entity.HasIndex(e => e.Email)
                    .IsUnique();

                entity.Property(e => e.Mobile)
                    .HasColumnName("Mobile")
                    .IsRequired()
                    .HasMaxLength(10);

                entity.HasIndex(e => e.Mobile)
                    .IsUnique();

                entity.Property(e => e.PasswordHash)
                    .HasColumnName("PasswordHash")
                    .IsRequired()
                    .HasMaxLength(255);

                entity.Property(e => e.Role)
                    .HasColumnName("Role")
                    .IsRequired()
                    .HasMaxLength(20)
                    .HasConversion<string>();

                entity.Property(e => e.IsActive)
                    .HasColumnName("IsActive")
                    .HasDefaultValue(true);

                entity.Property(e => e.CreatedAt)
                    .HasColumnName("CreatedAt")
                    .HasDefaultValueSql("CURRENT_TIMESTAMP(6)");

                entity.Property(e => e.UpdatedAt)
                    .HasColumnName("UpdatedAt")
                    .HasDefaultValueSql(
                        "CURRENT_TIMESTAMP(6) ON UPDATE CURRENT_TIMESTAMP(6)");

                entity.Property(e => e.FailedLoginAttempts)
                    .HasColumnName("failed_login_attempts")
                    .HasDefaultValue(0);

                entity.Property(e => e.LockoutEnd)
                    .HasColumnName("lockout_end");
            });

            // Farmers
            modelBuilder.Entity<Farmer>(entity =>
            {
                entity.ToTable("Farmers");
                entity.HasKey(e => e.Id);

                entity.Property(e => e.Id)
                    .ValueGeneratedOnAdd();

                entity.Property(e => e.FarmerCode)
                    .IsRequired()
                    .HasMaxLength(30);

                entity.HasIndex(e => e.FarmerCode)
                    .IsUnique()
                    .HasDatabaseName("IX_Farmers_FarmerCode");

                entity.Property(e => e.UserId).IsRequired();

                entity.HasIndex(e => e.UserId)
                    .IsUnique()
                    .HasDatabaseName("IX_Farmers_UserId");

                entity.HasOne(e => e.User)
                    .WithOne(u => u.Farmer)
                    .HasForeignKey<Farmer>(e => e.UserId)
                    .OnDelete(DeleteBehavior.Cascade);

                // Farm Location & Landholding
                entity.Property(e => e.FarmName).HasMaxLength(150);
                entity.Property(e => e.TotalLandArea).HasMaxLength(100);
                entity.Property(e => e.SoilType).HasMaxLength(100);
                entity.Property(e => e.PrimaryCrops).HasMaxLength(255);
                entity.Property(e => e.Village).HasMaxLength(100);
                entity.Property(e => e.Mandal).HasMaxLength(100);
                entity.Property(e => e.District).HasMaxLength(100);
                entity.Property(e => e.State).HasMaxLength(100);
                entity.Property(e => e.PinCode).HasMaxLength(10);
                entity.Property(e => e.Address).HasMaxLength(500);
                entity.Property(e => e.Mobile).HasMaxLength(10);
                entity.Property(e => e.ProfilePicture).HasColumnType("longtext");
                entity.Property(e => e.AlternateMobile).HasMaxLength(10);
                entity.HasOne(e => e.BankAccount)
                    .WithOne(b => b.Farmer)
                    .HasForeignKey<FarmerBankAccount>(b => b.FarmerId)
                    .OnDelete(DeleteBehavior.Cascade);

                entity.Property(e => e.CreatedAt)
                    .HasDefaultValueSql("CURRENT_TIMESTAMP(6)");

                entity.Property(e => e.UpdatedAt)
                    .HasDefaultValueSql(
                        "CURRENT_TIMESTAMP(6) ON UPDATE CURRENT_TIMESTAMP(6)");
            });


            // Customers
            modelBuilder.Entity<Customer>(entity =>
            {
                entity.ToTable("Customers");
                entity.HasKey(e => e.Id);

                entity.Property(e => e.Id)
                    .ValueGeneratedOnAdd();

                entity.Property(e => e.CustomerCode)
                    .IsRequired()
                    .HasMaxLength(30);

                entity.HasIndex(e => e.CustomerCode)
                    .IsUnique()
                    .HasDatabaseName("IX_Customers_CustomerCode");

                entity.Property(e => e.UserId).IsRequired();

                entity.HasIndex(e => e.UserId)
                    .IsUnique()
                    .HasDatabaseName("IX_Customers_UserId");

                entity.HasOne(e => e.User)
                    .WithOne(u => u.Customer)
                    .HasForeignKey<Customer>(e => e.UserId)
                    .OnDelete(DeleteBehavior.Cascade);

                entity.Property(e => e.CreatedAt)
                    .HasDefaultValueSql("CURRENT_TIMESTAMP(6)");

                entity.Property(e => e.UpdatedAt)
                    .HasDefaultValueSql(
                        "CURRENT_TIMESTAMP(6) ON UPDATE CURRENT_TIMESTAMP(6)");
            });

            // CustomerProfiles
            modelBuilder.Entity<CustomerProfileEntity>(entity =>
            {
                entity.ToTable("customer_profiles");
                entity.HasKey(e => e.Id);
                entity.Property(e => e.Id).HasColumnName("id").ValueGeneratedOnAdd();
                entity.Property(e => e.UserId).HasColumnName("user_id").IsRequired();
                entity.HasIndex(e => e.UserId).IsUnique().HasDatabaseName("UQ_customer_profiles_user_id");
                entity.Property(e => e.AlternateMobile).HasColumnName("alternate_mobile").HasMaxLength(15);
                entity.Property(e => e.Address).HasColumnName("address").HasMaxLength(500).HasDefaultValue(string.Empty);
                entity.Property(e => e.District).HasColumnName("district").HasMaxLength(100).HasDefaultValue(string.Empty);
                entity.Property(e => e.State).HasColumnName("state").HasMaxLength(100).HasDefaultValue(string.Empty);
                entity.Property(e => e.PinCode).HasColumnName("pin_code").HasMaxLength(10).HasDefaultValue(string.Empty);
                entity.Property(e => e.ProfilePhoto).HasColumnName("profile_photo");
                entity.Property(e => e.CreatedAt).HasColumnName("created_at").HasDefaultValueSql("CURRENT_TIMESTAMP(6)");
                entity.Property(e => e.UpdatedAt).HasColumnName("updated_at").HasDefaultValueSql("CURRENT_TIMESTAMP(6) ON UPDATE CURRENT_TIMESTAMP(6)");
            });


            // Middleman
            modelBuilder.Entity<Middleman>(entity =>
            {
                entity.ToTable("Middleman");
                entity.HasKey(e => e.Id);

                entity.Property(e => e.Id)
                    .ValueGeneratedOnAdd();

                entity.Property(e => e.MiddlemanPortalId)
                    .IsRequired()
                    .HasMaxLength(30);

                entity.HasIndex(e => e.MiddlemanPortalId)
                    .IsUnique()
                    .HasDatabaseName("IX_Middleman_MiddlemanPortalId");

                entity.Property(e => e.UserId).IsRequired();

                entity.HasIndex(e => e.UserId)
                    .IsUnique()
                    .HasDatabaseName("IX_Middleman_UserId");

                entity.HasOne(e => e.User)
                    .WithOne(u => u.Middleman)
                    .HasForeignKey<Middleman>(e => e.UserId)
                    .OnDelete(DeleteBehavior.Cascade);

                entity.Property(e => e.CreatedAt)
                    .HasDefaultValueSql("CURRENT_TIMESTAMP(6)");

                entity.Property(e => e.UpdatedAt)
                    .HasDefaultValueSql(
                        "CURRENT_TIMESTAMP(6) ON UPDATE CURRENT_TIMESTAMP(6)");
            });


            // MiddlemanProfile
            modelBuilder.Entity<MiddlemanProfile>(entity =>
            {
                entity.ToTable("MiddlemanProfiles");
                entity.HasKey(e => e.Id);

                entity.Property(e => e.Id)
                    .ValueGeneratedOnAdd();

                entity.Property(e => e.MiddlemanPortalId)
                    .IsRequired()
                    .HasMaxLength(30);

                entity.HasIndex(e => e.MiddlemanPortalId)
                    .IsUnique()
                    .HasDatabaseName("IX_MiddlemanProfiles_PortalId");

                entity.Property(e => e.UserId).IsRequired();

                entity.HasIndex(e => e.UserId)
                    .IsUnique()
                    .HasDatabaseName("IX_MiddlemanProfiles_UserId");

                entity.HasOne(e => e.User)
                    .WithOne(u => u.MiddlemanProfile)
                    .HasForeignKey<MiddlemanProfile>(e => e.UserId)
                    .OnDelete(DeleteBehavior.Cascade);

                // Contact details are mirrored here for the profile record and
                // synchronized with the central Users authentication record.
                entity.Property(e => e.OwnerName)
                    .IsRequired()
                    .HasMaxLength(100);
                entity.Property(e => e.Mobile)
                    .IsRequired()
                    .HasMaxLength(10);
                entity.Property(e => e.Email)
                    .IsRequired(false)
                    .HasMaxLength(100);

                entity.Property(e => e.BusinessLogoUrl).IsRequired(false);
                entity.Property(e => e.RegisteredBusinessName)
                    .HasMaxLength(150);

                entity.Property(e => e.RegistrationLicenseNo).HasMaxLength(100);
                entity.Property(e => e.Gstin).HasMaxLength(15);
                entity.Property(e => e.PremisesAddress).HasMaxLength(500);
                entity.Property(e => e.VillageArea).HasMaxLength(100);
                entity.Property(e => e.Mandal).HasMaxLength(100);
                entity.Property(e => e.District).HasMaxLength(100);
                entity.Property(e => e.State).HasMaxLength(100);
                entity.Property(e => e.PinCode).HasMaxLength(6);
                entity.Property(e => e.Country).HasMaxLength(100);
                entity.Property(e => e.Latitude).HasPrecision(10, 7);
                entity.Property(e => e.Longitude).HasPrecision(10, 7);
                entity.Property(e => e.AccountHolderName).HasMaxLength(150);
                entity.Property(e => e.BankName).HasMaxLength(100);
                entity.Property(e => e.AccountNumber).HasMaxLength(34);
                entity.Property(e => e.IfscCode).HasMaxLength(11);
                entity.Property(e => e.BranchName).HasMaxLength(100);
                entity.Property(e => e.UpiId).HasColumnName("UpiId").HasMaxLength(255);

                entity.Property(e => e.CreatedAt)
                    .HasDefaultValueSql("CURRENT_TIMESTAMP(6)");

                entity.Property(e => e.UpdatedAt)
                    .HasDefaultValueSql(
                        "CURRENT_TIMESTAMP(6) ON UPDATE CURRENT_TIMESTAMP(6)");
            });


            // Vendors
            modelBuilder.Entity<Vendor>(entity =>
            {
                entity.ToTable("Vendors");
                entity.HasKey(e => e.Id);

                entity.Property(e => e.Id)
                    .ValueGeneratedOnAdd();

                entity.Property(e => e.VendorCode)
                    .IsRequired()
                    .HasMaxLength(30);

                entity.HasIndex(e => e.VendorCode)
                    .IsUnique()
                    .HasDatabaseName("IX_Vendors_VendorCode");

                entity.Property(e => e.UserId).IsRequired();

                entity.HasIndex(e => e.UserId)
                    .IsUnique()
                    .HasDatabaseName("IX_Vendors_UserId");

                entity.HasOne(e => e.User)
                    .WithOne(u => u.Vendor)
                    .HasForeignKey<Vendor>(e => e.UserId)
                    .OnDelete(DeleteBehavior.Cascade);

                entity.Property(e => e.CreatedAt)
                    .HasDefaultValueSql("CURRENT_TIMESTAMP(6)");

                entity.Property(e => e.UpdatedAt)
                    .HasDefaultValueSql(
                        "CURRENT_TIMESTAMP(6) ON UPDATE CURRENT_TIMESTAMP(6)");
            });


            // Vendor profile tables are separate from the existing vendor identity table.
            modelBuilder.Entity<VendorProfile>(entity =>
            {
                entity.ToTable("vendor_profiles");
                entity.HasKey(e => e.Id);
                entity.Property(e => e.Id).HasColumnName("id").ValueGeneratedOnAdd();
                entity.Property(e => e.VendorId).HasColumnName("vendor_id");
                entity.Property(e => e.VendorCode).HasColumnName("vendor_code").IsRequired().HasMaxLength(30);
                entity.HasIndex(e => e.VendorCode).IsUnique().HasDatabaseName("UX_vendor_profiles_code");
                entity.HasIndex(e => e.VendorId).IsUnique().HasDatabaseName("UX_vendor_profiles_vendor_id");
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
                    .WithOne(v => v.Profile)
                    .HasForeignKey<VendorProfile>(e => e.VendorId)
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
                entity.Property(e => e.UpiId).HasColumnName("upi_id").HasMaxLength(255);
                entity.Property(e => e.IsPrimary).HasColumnName("is_primary").HasDefaultValue(true);
                entity.Property(e => e.CreatedAt).HasColumnName("created_at").HasDefaultValueSql("CURRENT_TIMESTAMP(6)");
                entity.Property(e => e.UpdatedAt).HasColumnName("updated_at").HasDefaultValueSql("CURRENT_TIMESTAMP(6) ON UPDATE CURRENT_TIMESTAMP(6)");
                entity.HasOne(e => e.VendorProfile)
                    .WithMany()
                    .HasForeignKey(e => e.VendorProfileId)
                    .OnDelete(DeleteBehavior.Cascade);
            });

            // OTP verification
            modelBuilder.Entity<UserOtp>(entity =>
            {
                entity.ToTable("otp_verifications");

                entity.HasKey(e => e.Id);

                entity.Property(e => e.Id)
                    .HasColumnName("id")
                    .ValueGeneratedOnAdd();

                entity.Property(e => e.Email)
                    .HasColumnName("email")
                    .IsRequired(false)
                    .HasMaxLength(150);

                entity.Property(e => e.Mobile)
                    .HasColumnName("mobile")
                    .HasMaxLength(15);

                entity.Property(e => e.OtpHash)
                    .HasColumnName("otp_hash")
                    .IsRequired()
                    .HasMaxLength(255);

                entity.Property(e => e.Purpose)
                    .HasColumnName("purpose")
                    .IsRequired()
                    .HasMaxLength(50);

                entity.Property(e => e.ExpiresAt)
                    .HasColumnName("expires_at")
                    .IsRequired();

                entity.Property(e => e.Attempts)
                    .HasColumnName("attempts")
                    .HasDefaultValue(0);

                entity.Property(e => e.VerifiedAt)
                    .HasColumnName("verified_at");

                entity.Property(e => e.CreatedAt)
                    .HasColumnName("created_at")
                    .HasDefaultValueSql("CURRENT_TIMESTAMP(6)");
            });

            // FarmerBankAccounts
            modelBuilder.Entity<FarmerBankAccount>(entity =>
            {
                entity.ToTable("FarmerBankAccounts");
                entity.HasKey(e => e.Id);
                entity.Property(e => e.Id).ValueGeneratedOnAdd();
                entity.Property(e => e.FarmerId).IsRequired();
                entity.HasIndex(e => e.FarmerId).IsUnique().HasDatabaseName("IX_FarmerBankAccounts_FarmerId");
                entity.Property(e => e.BankName).HasMaxLength(100);
                entity.Property(e => e.AccountHolderName).HasMaxLength(200);
                entity.Property(e => e.AccountNumber).HasMaxLength(50);
                entity.Property(e => e.IfscCode).HasMaxLength(20);
                entity.Property(e => e.BranchName).HasMaxLength(100);
                entity.Property(e => e.AccountType).HasMaxLength(50);
                entity.Property(e => e.UpiId).HasMaxLength(100);
                entity.Property(e => e.CreatedAt).HasDefaultValueSql("CURRENT_TIMESTAMP(6)");
                entity.Property(e => e.UpdatedAt).HasDefaultValueSql("CURRENT_TIMESTAMP(6) ON UPDATE CURRENT_TIMESTAMP(6)");
            });

            // FarmerMobileHistories
            modelBuilder.Entity<FarmerMobileHistory>(entity =>
            {
                entity.ToTable("FarmerMobileHistories");
                entity.HasKey(e => e.Id);
                entity.Property(e => e.Id).ValueGeneratedOnAdd();
                entity.Property(e => e.FarmerId).IsRequired();
                entity.Property(e => e.UserId).IsRequired();
                entity.Property(e => e.OldMobile).IsRequired().HasMaxLength(10);
                entity.Property(e => e.NewMobile).IsRequired().HasMaxLength(10);
                entity.Property(e => e.OldMobileStatus).IsRequired().HasMaxLength(20).HasDefaultValue("Inactive");
                entity.Property(e => e.NewMobileStatus).IsRequired().HasMaxLength(20).HasDefaultValue("Active");
                entity.Property(e => e.ChangedAt).HasDefaultValueSql("CURRENT_TIMESTAMP(6)");
                entity.HasOne(e => e.Farmer)
                    .WithMany()
                    .HasForeignKey(e => e.FarmerId)
                    .OnDelete(DeleteBehavior.Cascade);
                entity.HasOne(e => e.User)
                    .WithMany()
                    .HasForeignKey(e => e.UserId)
                    .OnDelete(DeleteBehavior.Cascade);
            });

            // CustomerDeliveryAddresses
            modelBuilder.Entity<CustomerDeliveryAddressEntity>(entity =>
            {
                entity.ToTable("customer_delivery_addresses");
                entity.HasKey(e => e.Id);
                entity.Property(e => e.Id).HasColumnName("id").ValueGeneratedOnAdd();
                entity.Property(e => e.UserId).HasColumnName("user_id").IsRequired();
                entity.Property(e => e.AddressName).HasColumnName("address_name").HasMaxLength(150).IsRequired();
                entity.Property(e => e.ContactPerson).HasColumnName("contact_person").HasMaxLength(100).IsRequired();
                entity.Property(e => e.PhoneNumber).HasColumnName("phone_number").HasMaxLength(15).IsRequired();
                entity.Property(e => e.FullAddress).HasColumnName("full_address").HasMaxLength(500).IsRequired();
                entity.Property(e => e.District).HasColumnName("district").HasMaxLength(100).IsRequired();
                entity.Property(e => e.State).HasColumnName("state").HasMaxLength(100).IsRequired();
                entity.Property(e => e.PinCode).HasColumnName("pin_code").HasMaxLength(10).IsRequired();
                entity.Property(e => e.Latitude).HasColumnName("latitude").HasPrecision(10, 7);
                entity.Property(e => e.Longitude).HasColumnName("longitude").HasPrecision(10, 7);
                entity.Property(e => e.IsDefault).HasColumnName("is_default").HasDefaultValue(false);
                entity.Property(e => e.CreatedAt).HasColumnName("created_at").HasDefaultValueSql("CURRENT_TIMESTAMP(6)");
                entity.Property(e => e.UpdatedAt).HasColumnName("updated_at").HasDefaultValueSql("CURRENT_TIMESTAMP(6) ON UPDATE CURRENT_TIMESTAMP(6)");
                entity.HasIndex(e => new { e.UserId, e.IsDefault }).HasDatabaseName("IX_customer_delivery_addresses_user_default");
            });

            // UserMobileHistories
            modelBuilder.Entity<UserMobileHistory>(entity =>
            {
                entity.ToTable("UserMobileHistories");
                entity.HasKey(e => e.Id);
                entity.Property(e => e.Id).ValueGeneratedOnAdd();
                entity.Property(e => e.UserId).IsRequired();
                entity.Property(e => e.OldMobile).IsRequired().HasMaxLength(10);
                entity.Property(e => e.NewMobile).IsRequired().HasMaxLength(10);
                entity.Property(e => e.OldMobileStatus).IsRequired().HasMaxLength(20).HasDefaultValue("Inactive");
                entity.Property(e => e.NewMobileStatus).IsRequired().HasMaxLength(20).HasDefaultValue("Active");
                entity.Property(e => e.ChangedAt).HasDefaultValueSql("CURRENT_TIMESTAMP(6)");
                entity.HasOne(e => e.User)
                    .WithMany(u => u.MobileHistories)
                    .HasForeignKey(e => e.UserId)
                    .OnDelete(DeleteBehavior.Cascade);
            });

            // VendorFinishedProducts (read-only catalogue mapping to existing shared table)
            modelBuilder.Entity<VendorFinishedProduct>(entity =>
            {
                entity.ToTable("vendor_finished_products");
                entity.HasKey(e => e.Id);
                entity.Property(e => e.Id).HasColumnName("Id").ValueGeneratedOnAdd();
                entity.Property(e => e.VendorId).HasColumnName("VendorId").IsRequired();
                entity.Property(e => e.ProductCode).HasColumnName("ProductCode").IsRequired().HasMaxLength(50);
                entity.Property(e => e.ProductName).HasColumnName("ProductName").IsRequired().HasMaxLength(150);
                entity.Property(e => e.Category).HasColumnName("Category").IsRequired().HasMaxLength(100);
                entity.Property(e => e.SourceRawMaterial).HasColumnName("SourceRawMaterial").IsRequired().HasMaxLength(100);
                entity.Property(e => e.BrandName).HasColumnName("BrandName").IsRequired().HasMaxLength(150);
                entity.Property(e => e.Packaging).HasColumnName("Packaging").IsRequired().HasMaxLength(100);
                entity.Property(e => e.AvailableQuantity).HasColumnName("AvailableQuantity").HasPrecision(12, 2);
                entity.Property(e => e.SoldQuantity).HasColumnName("SoldQuantity").HasPrecision(12, 2);
                entity.Property(e => e.Unit).HasColumnName("Unit").IsRequired().HasMaxLength(20);
                entity.Property(e => e.MfgDate).HasColumnName("MfgDate");
                entity.Property(e => e.ExpiryDate).HasColumnName("ExpiryDate");
                entity.Property(e => e.ProductionCost).HasColumnName("ProductionCost").HasPrecision(14, 2);
                entity.Property(e => e.SellingPrice).HasColumnName("SellingPrice").HasPrecision(14, 2);
                entity.Property(e => e.ProfitMarginPercentage).HasColumnName("ProfitMarginPercentage").HasPrecision(6, 2);
                entity.Property(e => e.MinThresholdQuantity).HasColumnName("MinThresholdQuantity").HasPrecision(12, 2);
                entity.Property(e => e.Status).HasColumnName("Status").IsRequired().HasMaxLength(20);
                entity.Property(e => e.ImageUrl).HasColumnName("ImageUrl").HasMaxLength(500);
                entity.Property(e => e.CreatedAt).HasColumnName("CreatedAt");
                entity.Property(e => e.UpdatedAt).HasColumnName("UpdatedAt");
            });

            // VpSales (read-only mapping to existing shared `vp_sales` table for Customer Purchase History)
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

            // VpSaleItems (read-only mapping to existing shared `vp_sale_items` table; excludes `cost_per_unit`)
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

            // CustomerNotifications (dedicated `customer_notifications` table scoped to Customer Users.Id)
            modelBuilder.Entity<CustomerNotification>(entity =>
            {
                entity.ToTable("customer_notifications");
                entity.HasKey(e => e.Id);
                entity.Property(e => e.Id).HasColumnName("id").ValueGeneratedOnAdd();
                entity.Property(e => e.CustomerUserId).HasColumnName("customer_user_id").IsRequired();
                entity.Property(e => e.Title).HasColumnName("title").IsRequired().HasMaxLength(200);
                entity.Property(e => e.Message).HasColumnName("message").IsRequired().HasMaxLength(1000);
                entity.Property(e => e.Type).HasColumnName("type").IsRequired().HasMaxLength(80);
                entity.Property(e => e.Priority).HasColumnName("priority").IsRequired().HasMaxLength(20).HasDefaultValue("Medium");
                entity.Property(e => e.OrderCode).HasColumnName("order_code").HasMaxLength(50);
                entity.Property(e => e.TransactionCode).HasColumnName("transaction_code").HasMaxLength(50);
                entity.Property(e => e.IsRead).HasColumnName("is_read").IsRequired().HasDefaultValue(false);
                entity.Property(e => e.ReadAt).HasColumnName("read_at");
                entity.Property(e => e.CreatedAt).HasColumnName("created_at").HasDefaultValueSql("CURRENT_TIMESTAMP(6)");

                entity.HasIndex(e => e.CustomerUserId)
                    .HasDatabaseName("IX_customer_notifications_user_id");
                entity.HasIndex(e => new { e.CustomerUserId, e.IsRead })
                    .HasDatabaseName("IX_customer_notifications_user_read");
                entity.HasIndex(e => new { e.CustomerUserId, e.CreatedAt })
                    .HasDatabaseName("IX_customer_notifications_user_created");
                entity.HasIndex(e => new { e.CustomerUserId, e.Priority, e.IsRead })
                    .HasDatabaseName("IX_customer_notifications_user_priority_read");
                entity.HasIndex(e => new { e.CustomerUserId, e.Type })
                    .HasDatabaseName("IX_customer_notifications_user_type");

                entity.HasOne(e => e.CustomerUser)
                    .WithMany()
                    .HasForeignKey(e => e.CustomerUserId)
                    .HasConstraintName("FK_customer_notifications_users")
                    .OnDelete(DeleteBehavior.Cascade);
            });

            // CustomerCartItems (dedicated `customer_cart_items` table scoped to Customer Users.Id)
            modelBuilder.Entity<CustomerCartItem>(entity =>
            {
                entity.ToTable("customer_cart_items");
                entity.HasKey(e => e.Id);
                entity.Property(e => e.Id).HasColumnName("id").ValueGeneratedOnAdd();
                entity.Property(e => e.CustomerUserId).HasColumnName("customer_user_id").IsRequired();
                entity.Property(e => e.ProductId).HasColumnName("product_id").IsRequired();
                entity.Property(e => e.Quantity).HasColumnName("quantity").HasPrecision(12, 2).HasDefaultValue(1.00m);
                entity.Property(e => e.CreatedAt).HasColumnName("created_at").HasDefaultValueSql("CURRENT_TIMESTAMP(6)");
                entity.Property(e => e.UpdatedAt).HasColumnName("updated_at").HasDefaultValueSql("CURRENT_TIMESTAMP(6) ON UPDATE CURRENT_TIMESTAMP(6)");

                entity.HasIndex(e => new { e.CustomerUserId, e.ProductId })
                    .IsUnique()
                    .HasDatabaseName("UQ_customer_cart_user_product");
                entity.HasIndex(e => e.CustomerUserId)
                    .HasDatabaseName("IX_customer_cart_customer_user_id");
                entity.HasIndex(e => e.ProductId)
                    .HasDatabaseName("IX_customer_cart_product_id");

                entity.HasOne(e => e.CustomerUser)
                    .WithMany()
                    .HasForeignKey(e => e.CustomerUserId)
                    .HasConstraintName("FK_customer_cart_user")
                    .OnDelete(DeleteBehavior.Cascade);

                entity.HasOne(e => e.Product)
                    .WithMany()
                    .HasForeignKey(e => e.ProductId)
                    .HasConstraintName("FK_customer_cart_product")
                    .OnDelete(DeleteBehavior.Cascade);
            });

            // VpOtpConfirmations (mapping to existing shared MariaDB table `vp_otp_confirmations`)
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

                entity.HasOne(e => e.Sale)
                    .WithMany()
                    .HasForeignKey(e => e.SaleId)
                    .OnDelete(DeleteBehavior.Restrict);
            });
            // FarmerCrops
            modelBuilder.Entity<FarmerCrop>(entity =>
            {
                entity.ToTable("farmer_crops");
                entity.HasKey(e => e.Id);
                entity.Property(e => e.Id).HasColumnName("id").ValueGeneratedOnAdd();
                entity.Property(e => e.CropCode).HasColumnName("crop_code").IsRequired().HasMaxLength(50);
                entity.HasIndex(e => e.CropCode).IsUnique().HasDatabaseName("uk_crop_code");
                entity.Property(e => e.FarmerId).HasColumnName("farmer_id").IsRequired();
                entity.HasIndex(e => e.FarmerId).HasDatabaseName("idx_farmer_id");
                entity.Property(e => e.CropName).HasColumnName("crop_name").IsRequired().HasMaxLength(100);
                entity.Property(e => e.CropCategory).HasColumnName("crop_category").IsRequired().HasMaxLength(60);
                entity.Property(e => e.CropVariety).HasColumnName("crop_variety").IsRequired().HasMaxLength(150);
                entity.Property(e => e.Season).HasColumnName("season").IsRequired().HasMaxLength(50);
                entity.Property(e => e.CultivationAreaAcres).HasColumnName("cultivation_area_acres").HasPrecision(8, 2);
                entity.Property(e => e.HarvestDate).HasColumnName("harvest_date");
                entity.Property(e => e.HarvestedQuantity).HasColumnName("harvested_quantity").HasPrecision(12, 2);
                entity.Property(e => e.AvailableQuantity).HasColumnName("available_quantity").HasPrecision(12, 2);
                entity.Property(e => e.SoldQuantity).HasColumnName("sold_quantity").HasPrecision(12, 2).HasDefaultValue(0.00m);
                entity.Property(e => e.Unit).HasColumnName("unit").HasMaxLength(20).HasDefaultValue("Quintals");
                entity.Property(e => e.ExpectedSellingPrice).HasColumnName("expected_selling_price").HasPrecision(12, 2);
                entity.Property(e => e.QualityGrade).HasColumnName("quality_grade").HasMaxLength(100);
                entity.Property(e => e.StorageLocation).HasColumnName("storage_location").IsRequired().HasMaxLength(255);
                entity.Property(e => e.CropDescription).HasColumnName("crop_description");
                entity.Property(e => e.Status).HasColumnName("status").HasMaxLength(50).HasDefaultValue("Ready to Sell");
                entity.Property(e => e.IsActive).HasColumnName("is_active").HasDefaultValue(true);
                entity.Property(e => e.CreatedAt).HasColumnName("created_at").HasDefaultValueSql("CURRENT_TIMESTAMP");
                entity.Property(e => e.UpdatedAt).HasColumnName("updated_at").HasDefaultValueSql("CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP");

                entity.HasOne(e => e.Farmer)
                    .WithMany()
                    .HasForeignKey(e => e.FarmerId)
                    .OnDelete(DeleteBehavior.Cascade);
            });

            // FarmerCropYieldLogs
            modelBuilder.Entity<FarmerCropYieldLog>(entity =>
            {
                entity.ToTable("farmer_crop_yield_logs");
                entity.HasKey(e => e.Id);
                entity.Property(e => e.Id).HasColumnName("id").ValueGeneratedOnAdd();
                entity.Property(e => e.FarmerCropId).HasColumnName("farmer_crop_id").IsRequired();
                entity.HasIndex(e => e.FarmerCropId).HasDatabaseName("idx_yield_crop_id");
                entity.Property(e => e.AdditionalQuantity).HasColumnName("additional_quantity").HasPrecision(12, 2).IsRequired();
                entity.Property(e => e.PreviousAvailableQuantity).HasColumnName("previous_available_quantity").HasPrecision(12, 2).IsRequired();
                entity.Property(e => e.NewAvailableQuantity).HasColumnName("new_available_quantity").HasPrecision(12, 2).IsRequired();
                entity.Property(e => e.CreatedAt).HasColumnName("created_at").HasDefaultValueSql("CURRENT_TIMESTAMP");

                entity.HasOne(e => e.FarmerCrop)
                    .WithMany()
                    .HasForeignKey(e => e.FarmerCropId)
                    .OnDelete(DeleteBehavior.Cascade);
            });

            // FarmerSales
            modelBuilder.Entity<FarmerSale>(entity =>
            {
                entity.ToTable("farmer_sales");
                entity.HasKey(e => e.Id);
                entity.Property(e => e.Id).HasColumnName("id").ValueGeneratedOnAdd();
                entity.Property(e => e.SaleCode).HasColumnName("sale_code").IsRequired().HasMaxLength(50);
                entity.HasIndex(e => e.SaleCode).IsUnique().HasDatabaseName("uk_sale_code");
                entity.Property(e => e.FarmerId).HasColumnName("farmer_id").IsRequired();
                entity.HasIndex(e => e.FarmerId).HasDatabaseName("idx_sales_farmer_id");
                entity.Property(e => e.CropId).HasColumnName("crop_id").IsRequired();
                entity.HasIndex(e => e.CropId).HasDatabaseName("idx_sales_crop_id");
                entity.Property(e => e.BuyerCategory).HasColumnName("buyer_category").IsRequired().HasMaxLength(50);
                entity.Property(e => e.BuyerName).HasColumnName("buyer_name").IsRequired().HasMaxLength(150);
                entity.Property(e => e.BuyerMobile).HasColumnName("buyer_mobile").IsRequired().HasMaxLength(15);
                entity.HasIndex(e => e.BuyerMobile).HasDatabaseName("idx_sales_buyer_mobile");
                entity.Property(e => e.CropName).HasColumnName("crop_name").IsRequired().HasMaxLength(100);
                entity.Property(e => e.CropVariety).HasColumnName("crop_variety").IsRequired().HasMaxLength(150);
                entity.Property(e => e.QualityGrade).HasColumnName("quality_grade").HasMaxLength(100);
                entity.Property(e => e.SellingQuantity).HasColumnName("selling_quantity").HasPrecision(12, 2);
                entity.Property(e => e.Unit).HasColumnName("unit").HasMaxLength(30).HasDefaultValue("Quintals");
                entity.Property(e => e.PricePerUnit).HasColumnName("price_per_unit").HasPrecision(12, 2);
                entity.Property(e => e.TotalAmount).HasColumnName("total_amount").HasPrecision(14, 2);
                entity.Property(e => e.PickupLocation).HasColumnName("pickup_location").IsRequired().HasMaxLength(255);
                entity.Property(e => e.ExpectedPickupDate).HasColumnName("expected_pickup_date");
                entity.Property(e => e.Notes).HasColumnName("notes");
                entity.Property(e => e.Status).HasColumnName("status").HasMaxLength(50).HasDefaultValue("Pending OTP Confirmation");
                entity.HasIndex(e => e.Status).HasDatabaseName("idx_sales_status");
                entity.Property(e => e.OtpCode).HasColumnName("otp_code").HasMaxLength(10);
                entity.Property(e => e.OtpStatus).HasColumnName("otp_status").HasMaxLength(20).HasDefaultValue("Pending");
                entity.Property(e => e.OtpExpiresAt).HasColumnName("otp_expires_at");
                entity.Property(e => e.ConfirmedAt).HasColumnName("confirmed_at");
                entity.Property(e => e.IsActive).HasColumnName("is_active").HasDefaultValue(true);
                entity.Property(e => e.CreatedAt).HasColumnName("created_at").HasDefaultValueSql("CURRENT_TIMESTAMP");
                entity.Property(e => e.UpdatedAt).HasColumnName("updated_at").HasDefaultValueSql("CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP");

                entity.HasOne(e => e.Farmer)
                    .WithMany()
                    .HasForeignKey(e => e.FarmerId)
                    .OnDelete(DeleteBehavior.Cascade);

                entity.HasOne(e => e.FarmerCrop)
                    .WithMany()
                    .HasForeignKey(e => e.CropId)
                    .OnDelete(DeleteBehavior.Restrict);
            });

            // FarmerSellProducts (Table: farmer_sell_products)
            modelBuilder.Entity<FarmerSellProduct>(entity =>
            {
                entity.ToTable("farmer_sell_products");
                entity.HasKey(e => e.Id);
                entity.Property(e => e.Id).HasColumnName("id").ValueGeneratedOnAdd();
                entity.Property(e => e.SaleCode).HasColumnName("sale_code").IsRequired().HasMaxLength(50);
                entity.HasIndex(e => e.SaleCode).IsUnique().HasDatabaseName("ux_farmer_sell_products_code");
                entity.Property(e => e.FarmerId).HasColumnName("farmer_id").IsRequired();
                entity.HasIndex(e => e.FarmerId).HasDatabaseName("ix_farmer_sell_products_farmer");
                entity.Property(e => e.CropId).HasColumnName("crop_id").IsRequired();
                entity.HasIndex(e => e.CropId).HasDatabaseName("ix_farmer_sell_products_crop");
                entity.Property(e => e.BuyerCategory).HasColumnName("buyer_category").IsRequired().HasMaxLength(50);
                entity.Property(e => e.BuyerName).HasColumnName("buyer_name").IsRequired().HasMaxLength(150);
                entity.Property(e => e.BuyerMobile).HasColumnName("buyer_mobile").IsRequired().HasMaxLength(20);
                entity.Property(e => e.CropName).HasColumnName("crop_name").IsRequired().HasMaxLength(100);
                entity.Property(e => e.CropVariety).HasColumnName("crop_variety").IsRequired().HasMaxLength(100);
                entity.Property(e => e.QualityGrade).HasColumnName("quality_grade").HasMaxLength(100);
                entity.Property(e => e.SellingQuantity).HasColumnName("selling_quantity").HasPrecision(12, 2);
                entity.Property(e => e.Unit).HasColumnName("unit").HasMaxLength(50).HasDefaultValue("Quintals");
                entity.Property(e => e.PricePerUnit).HasColumnName("price_per_unit").HasPrecision(12, 2);
                entity.Property(e => e.TotalAmount).HasColumnName("total_amount").HasPrecision(14, 2);
                entity.Property(e => e.PickupLocation).HasColumnName("pickup_location").IsRequired().HasMaxLength(255);
                entity.Property(e => e.ExpectedPickupDate).HasColumnName("expected_pickup_date");
                entity.Property(e => e.Notes).HasColumnName("notes");
                entity.Property(e => e.Status).HasColumnName("status").HasMaxLength(50).HasDefaultValue("Pending OTP Confirmation");
                entity.Property(e => e.OtpCode).HasColumnName("otp_code").HasMaxLength(10);
                entity.Property(e => e.OtpStatus).HasColumnName("otp_status").HasMaxLength(50).HasDefaultValue("Pending");
                entity.Property(e => e.OtpExpiresAt).HasColumnName("otp_expires_at");
                entity.Property(e => e.ConfirmedAt).HasColumnName("confirmed_at");
                entity.Property(e => e.IsActive).HasColumnName("is_active").HasDefaultValue(true);
                entity.Property(e => e.CreatedAt).HasColumnName("created_at").HasDefaultValueSql("CURRENT_TIMESTAMP");
                entity.Property(e => e.UpdatedAt).HasColumnName("updated_at").HasDefaultValueSql("CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP");

                entity.HasOne(e => e.Farmer)
                    .WithMany()
                    .HasForeignKey(e => e.FarmerId)
                    .OnDelete(DeleteBehavior.Cascade);

                entity.HasOne(e => e.FarmerCrop)
                    .WithMany()
                    .HasForeignKey(e => e.CropId)
                    .OnDelete(DeleteBehavior.Restrict);
            });

            // FarmerMySales (Table: farmer_my_sales)
            modelBuilder.Entity<FarmerMySale>(entity =>
            {
                entity.ToTable("farmer_my_sales");
                entity.HasKey(e => e.Id);
                entity.Property(e => e.Id).HasColumnName("id").ValueGeneratedOnAdd();
                entity.Property(e => e.SellProductId).HasColumnName("sell_product_id");
                entity.Property(e => e.SaleCode).HasColumnName("sale_code").IsRequired().HasMaxLength(50);
                entity.HasIndex(e => e.SaleCode).IsUnique().HasDatabaseName("ux_farmer_my_sales_code");
                entity.Property(e => e.FarmerId).HasColumnName("farmer_id").IsRequired();
                entity.HasIndex(e => e.FarmerId).HasDatabaseName("ix_farmer_my_sales_farmer");
                entity.Property(e => e.CropId).HasColumnName("crop_id").IsRequired();
                entity.HasIndex(e => e.CropId).HasDatabaseName("ix_farmer_my_sales_crop");
                entity.Property(e => e.CropName).HasColumnName("crop_name").IsRequired().HasMaxLength(100);
                entity.Property(e => e.CropVariety).HasColumnName("crop_variety").IsRequired().HasMaxLength(100);
                entity.Property(e => e.QualityGrade).HasColumnName("quality_grade").HasMaxLength(100);
                entity.Property(e => e.BuyerCategory).HasColumnName("buyer_category").IsRequired().HasMaxLength(50);
                entity.Property(e => e.BuyerName).HasColumnName("buyer_name").IsRequired().HasMaxLength(150);
                entity.Property(e => e.BuyerMobile).HasColumnName("buyer_mobile").IsRequired().HasMaxLength(20);
                entity.Property(e => e.QuantityDispatched).HasColumnName("quantity_dispatched").HasPrecision(12, 2);
                entity.Property(e => e.Unit).HasColumnName("unit").HasMaxLength(50).HasDefaultValue("Quintals");
                entity.Property(e => e.SellingRate).HasColumnName("selling_rate").HasPrecision(12, 2);
                entity.Property(e => e.TotalRevenue).HasColumnName("total_revenue").HasPrecision(14, 2);
                entity.Property(e => e.Status).HasColumnName("status").HasMaxLength(50).HasDefaultValue("Confirmed");
                entity.Property(e => e.PaymentStatus).HasColumnName("payment_status").HasMaxLength(50).HasDefaultValue("Pending");
                entity.Property(e => e.DeliveryStatus).HasColumnName("delivery_status").HasMaxLength(50).HasDefaultValue("Scheduled");
                entity.Property(e => e.PickupLocation).HasColumnName("pickup_location").IsRequired().HasMaxLength(255);
                entity.Property(e => e.ExpectedPaymentDate).HasColumnName("expected_payment_date");
                entity.Property(e => e.ConfirmedAt).HasColumnName("confirmed_at").HasDefaultValueSql("CURRENT_TIMESTAMP");
                entity.Property(e => e.Notes).HasColumnName("notes");
                entity.Property(e => e.IsActive).HasColumnName("is_active").HasDefaultValue(true);
                entity.Property(e => e.CreatedAt).HasColumnName("created_at").HasDefaultValueSql("CURRENT_TIMESTAMP");
                entity.Property(e => e.UpdatedAt).HasColumnName("updated_at").HasDefaultValueSql("CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP");

                entity.HasOne(e => e.Farmer)
                    .WithMany()
                    .HasForeignKey(e => e.FarmerId)
                    .OnDelete(DeleteBehavior.Cascade);

                entity.HasOne(e => e.FarmerCrop)
                    .WithMany()
                    .HasForeignKey(e => e.CropId)
                    .OnDelete(DeleteBehavior.Restrict);
            });

            // 17. Farmer Notifications
            modelBuilder.Entity<FarmerNotification>(entity =>
            {
                entity.ToTable("farmer_notifications");
                entity.HasKey(e => e.Id);
                entity.Property(e => e.Id).HasColumnName("id");
                entity.Property(e => e.NotificationCode).HasColumnName("notification_code").HasMaxLength(50).IsRequired();
                entity.Property(e => e.FarmerId).HasColumnName("farmer_id").IsRequired();
                entity.Property(e => e.Title).HasColumnName("title").HasMaxLength(200).IsRequired();
                entity.Property(e => e.Detail).HasColumnName("detail").IsRequired();
                entity.Property(e => e.Category).HasColumnName("category").HasMaxLength(50).HasDefaultValue("general");
                entity.Property(e => e.Type).HasColumnName("type").HasMaxLength(50).HasDefaultValue("info");
                entity.Property(e => e.TargetPage).HasColumnName("target_page").HasMaxLength(50);
                entity.Property(e => e.TargetId).HasColumnName("target_id").HasMaxLength(100);
                entity.Property(e => e.IsRead).HasColumnName("is_read").HasDefaultValue(false);
                entity.Property(e => e.ReadAt).HasColumnName("read_at");
                entity.Property(e => e.IsActive).HasColumnName("is_active").HasDefaultValue(true);
                entity.Property(e => e.CreatedAt).HasColumnName("created_at").HasDefaultValueSql("CURRENT_TIMESTAMP");
                entity.Property(e => e.UpdatedAt).HasColumnName("updated_at").HasDefaultValueSql("CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP");
            });

            // 18. Daily Mandi Market Prices
            modelBuilder.Entity<DailyMandiMarketPrice>(entity =>
            {
                entity.ToTable("daily_mandi_market_prices");
                entity.HasKey(e => e.Id);
                entity.Property(e => e.Id).HasColumnName("id");
                entity.Property(e => e.PriceCode).HasColumnName("price_code").HasMaxLength(50).IsRequired();
                entity.Property(e => e.Crop).HasColumnName("crop").HasMaxLength(100).IsRequired();
                entity.Property(e => e.Category).HasColumnName("category").HasMaxLength(50).HasDefaultValue("Cereal");
                entity.Property(e => e.Market).HasColumnName("market").HasMaxLength(150).IsRequired();
                entity.Property(e => e.State).HasColumnName("state").HasMaxLength(50).HasDefaultValue("AP");
                entity.Property(e => e.Location).HasColumnName("location").HasMaxLength(200);
                entity.Property(e => e.TodayPrice).HasColumnName("today_price").HasPrecision(12, 2);
                entity.Property(e => e.PrevPrice).HasColumnName("prev_price").HasPrecision(12, 2);
                entity.Property(e => e.DailyChange).HasColumnName("daily_change").HasMaxLength(20);
                entity.Property(e => e.Trend).HasColumnName("trend").HasMaxLength(20).HasDefaultValue("up");
                entity.Property(e => e.MinPrice).HasColumnName("min_price").HasPrecision(12, 2);
                entity.Property(e => e.MaxPrice).HasColumnName("max_price").HasPrecision(12, 2);
                entity.Property(e => e.AvgPrice).HasColumnName("avg_price").HasPrecision(12, 2);
                entity.Property(e => e.Unit).HasColumnName("unit").HasMaxLength(50).HasDefaultValue("qtl");
                entity.Property(e => e.PriceHistory).HasColumnName("price_history");
                entity.Property(e => e.UpdatedLabel).HasColumnName("updated_label").HasMaxLength(100);
                entity.Property(e => e.IsActive).HasColumnName("is_active").HasDefaultValue(true);
                entity.Property(e => e.CreatedAt).HasColumnName("created_at").HasDefaultValueSql("CURRENT_TIMESTAMP");
                entity.Property(e => e.UpdatedAt).HasColumnName("updated_at").HasDefaultValueSql("CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP");
            });

            // 19. Customer Farmer Cart Items (Option A)
            modelBuilder.Entity<CustomerFarmerCartItem>(entity =>
            {
                entity.ToTable("customer_farmer_cart_items");
                entity.HasKey(e => e.Id);
                entity.Property(e => e.Id).HasColumnName("id");
                entity.Property(e => e.CustomerUserId).HasColumnName("customer_user_id").IsRequired();
                entity.Property(e => e.FarmerCropId).HasColumnName("farmer_crop_id").IsRequired();
                entity.Property(e => e.Quantity).HasColumnName("quantity").HasPrecision(12, 2).IsRequired();
                entity.Property(e => e.CreatedAt).HasColumnName("created_at").HasDefaultValueSql("CURRENT_TIMESTAMP");
                entity.Property(e => e.UpdatedAt).HasColumnName("updated_at").HasDefaultValueSql("CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP");

                entity.HasIndex(e => new { e.CustomerUserId, e.FarmerCropId })
                    .IsUnique()
                    .HasDatabaseName("UQ_cfci_user_crop");
                entity.HasIndex(e => e.CustomerUserId)
                    .HasDatabaseName("IX_cfci_customer_user");

                entity.HasOne(e => e.CustomerUser)
                    .WithMany()
                    .HasForeignKey(e => e.CustomerUserId)
                    .OnDelete(DeleteBehavior.Restrict);

                entity.HasOne(e => e.FarmerCrop)
                    .WithMany()
                    .HasForeignKey(e => e.FarmerCropId)
                    .OnDelete(DeleteBehavior.Restrict);
            });

            // 20. Customer Farmer Order Links (Option A)
            modelBuilder.Entity<CustomerFarmerOrderLink>(entity =>
            {
                entity.ToTable("customer_farmer_order_links");
                entity.HasKey(e => e.Id);
                entity.Property(e => e.Id).HasColumnName("id");
                entity.Property(e => e.CustomerUserId).HasColumnName("customer_user_id").IsRequired();
                entity.Property(e => e.FarmerSellProductId).HasColumnName("farmer_sell_product_id").IsRequired();
                entity.Property(e => e.FarmerMySaleId).HasColumnName("farmer_my_sale_id");
                entity.Property(e => e.OrderCode).HasColumnName("order_code").HasMaxLength(64).IsRequired();
                entity.Property(e => e.CreatedAt).HasColumnName("created_at").HasDefaultValueSql("CURRENT_TIMESTAMP");
                entity.Property(e => e.UpdatedAt).HasColumnName("updated_at").HasDefaultValueSql("CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP");

                entity.HasIndex(e => e.FarmerSellProductId).IsUnique().HasDatabaseName("UQ_cfol_sell_product");
                entity.HasIndex(e => e.FarmerMySaleId).IsUnique().HasDatabaseName("UQ_cfol_my_sale");
                entity.HasIndex(e => e.OrderCode).IsUnique().HasDatabaseName("UQ_cfol_order_code");
                entity.HasIndex(e => e.CustomerUserId).HasDatabaseName("IX_cfol_customer_user");

                entity.HasOne(e => e.CustomerUser)
                    .WithMany()
                    .HasForeignKey(e => e.CustomerUserId)
                    .OnDelete(DeleteBehavior.Restrict);

                entity.HasOne(e => e.FarmerSellProduct)
                    .WithMany()
                    .HasForeignKey(e => e.FarmerSellProductId)
                    .OnDelete(DeleteBehavior.Restrict);

                entity.HasOne(e => e.FarmerMySale)
                    .WithMany()
                    .HasForeignKey(e => e.FarmerMySaleId)
                    .OnDelete(DeleteBehavior.Restrict);
            });

            // 21. Customer Payments
            modelBuilder.Entity<CustomerPayment>(entity =>
            {
                entity.ToTable("customer_payments");
                entity.HasKey(e => e.Id);
                entity.Property(e => e.Id).HasColumnName("id");
                entity.Property(e => e.CustomerFarmerOrderLinkId).HasColumnName("customer_farmer_order_link_id");
                entity.Property(e => e.SellerType).HasColumnName("seller_type").HasMaxLength(20).IsRequired();
                entity.Property(e => e.SellerId).HasColumnName("seller_id").IsRequired();
                entity.Property(e => e.OrderCode).HasColumnName("order_code").HasMaxLength(64).IsRequired();
                entity.Property(e => e.SaleId).HasColumnName("sale_id");
                entity.Property(e => e.CustomerUserId).HasColumnName("customer_user_id").IsRequired();
                entity.Property(e => e.PaymentMethod).HasColumnName("payment_method").HasMaxLength(30).IsRequired();
                entity.Property(e => e.PaymentMode).HasColumnName("payment_mode").HasMaxLength(20).IsRequired();
                entity.Property(e => e.PaymentStatus).HasColumnName("payment_status").HasMaxLength(30).IsRequired();
                entity.Property(e => e.Amount).HasColumnName("amount").HasPrecision(12, 2).IsRequired();
                entity.Property(e => e.LegacyConfirmedBaseline).HasColumnName("legacy_confirmed_baseline").HasPrecision(18, 2).IsRequired();
                entity.Property(e => e.BaselineCutoffAttemptId).HasColumnName("baseline_cutoff_attempt_id");
                entity.Property(e => e.LatestTransactionReference).HasColumnName("latest_transaction_reference").HasMaxLength(128);
                entity.Property(e => e.LatestTransactionDate).HasColumnName("latest_transaction_date");
                entity.Property(e => e.RejectionReason).HasColumnName("rejection_reason").HasMaxLength(500);
                entity.Property(e => e.VerifiedByUserId).HasColumnName("verified_by_user_id");
                entity.Property(e => e.VerifiedAt).HasColumnName("verified_at");
                entity.Property(e => e.CreatedAt).HasColumnName("created_at").HasDefaultValueSql("CURRENT_TIMESTAMP");
                entity.Property(e => e.UpdatedAt).HasColumnName("updated_at").HasDefaultValueSql("CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP");

                entity.HasIndex(e => new { e.SellerType, e.OrderCode })
                    .IsUnique()
                    .HasDatabaseName("UQ_customer_payments_seller_order");
                entity.HasIndex(e => e.CustomerUserId).HasDatabaseName("IX_cp_customer_user");
                entity.HasIndex(e => e.CustomerFarmerOrderLinkId).HasDatabaseName("IX_cp_link_id");

                entity.HasOne(e => e.CustomerFarmerOrderLink)
                    .WithMany()
                    .HasForeignKey(e => e.CustomerFarmerOrderLinkId)
                    .OnDelete(DeleteBehavior.Restrict);

                entity.HasOne(e => e.CustomerUser)
                    .WithMany()
                    .HasForeignKey(e => e.CustomerUserId)
                    .OnDelete(DeleteBehavior.Restrict);
            });

            // 22. Customer Payment Attempts
            modelBuilder.Entity<CustomerPaymentAttempt>(entity =>
            {
                entity.ToTable("customer_payment_attempts");
                entity.HasKey(e => e.Id);
                entity.Property(e => e.Id).HasColumnName("id");
                entity.Property(e => e.CustomerPaymentId).HasColumnName("customer_payment_id").IsRequired();
                entity.Property(e => e.SellerType).HasColumnName("seller_type").HasMaxLength(20).IsRequired();
                entity.Property(e => e.SellerId).HasColumnName("seller_id").IsRequired();
                entity.Property(e => e.AttemptNumber).HasColumnName("attempt_number").IsRequired();
                entity.Property(e => e.PaymentMethod).HasColumnName("payment_method").HasMaxLength(30).IsRequired();
                entity.Property(e => e.Amount).HasColumnName("amount").HasPrecision(18, 2).IsRequired();
                entity.Property(e => e.AttemptSource).HasColumnName("attempt_source").HasMaxLength(30).IsRequired();
                entity.Property(e => e.ClientRequestId).HasColumnName("client_request_id").HasMaxLength(64);
                entity.Property(e => e.ActiveUtrKey).HasColumnName("active_utr_key").HasMaxLength(64).ValueGeneratedOnAddOrUpdate();
                entity.Property(e => e.TransactionReference).HasColumnName("transaction_reference").HasMaxLength(128);
                entity.Property(e => e.TransactionDate).HasColumnName("transaction_date");
                entity.Property(e => e.AttemptStatus).HasColumnName("attempt_status").HasMaxLength(30).IsRequired();
                entity.Property(e => e.RejectionReason).HasColumnName("rejection_reason").HasMaxLength(500);
                entity.Property(e => e.SubmittedAt).HasColumnName("submitted_at").HasDefaultValueSql("CURRENT_TIMESTAMP");
                entity.Property(e => e.ReviewedByUserId).HasColumnName("reviewed_by_user_id");
                entity.Property(e => e.ReviewedAt).HasColumnName("reviewed_at");

                entity.HasIndex(e => new { e.CustomerPaymentId, e.AttemptNumber })
                    .IsUnique()
                    .HasDatabaseName("UQ_customer_payment_attempts_num");

                entity.HasOne(e => e.CustomerPayment)
                    .WithMany()
                    .HasForeignKey(e => e.CustomerPaymentId)
                    .OnDelete(DeleteBehavior.Restrict);
            });
        }
    }
}
