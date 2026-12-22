using Microsoft.EntityFrameworkCore.Migrations;

#nullable disable

namespace AgriPurchaseBilling.Infrastructure.Migrations.Vendor
{
    /// <summary>
    /// EMPTY BASELINE for the Vendor module.
    ///
    /// The Vendor tables already exist in the shared database (created by the raw SQL scripts under
    /// DatabaseScripts/: VendorOperationsSetup.sql, VendorPortalTables.sql, ...) and hold business data.
    /// This migration therefore performs NO schema operation: Up() and Down() are intentionally empty.
    /// Its only purpose is to give EF Core a starting point: the companion Designer file and
    /// VendorDbContextModelSnapshot describe the schema as it exists today, so the NEXT Vendor migration
    /// contains only the delta.
    ///
    /// When applied (not done as part of this task), the only effect is creating the history table
    /// `__VendorMigrationsHistory` and inserting the row for this migration.
    ///
    /// Fresh / empty databases: this baseline cannot create tables. Create them first with
    /// DatabaseScripts/Vendor/VendorFreshDatabaseSchema.sql (generated from the original, non-empty form
    /// of this baseline) or the existing raw SQL scripts, then apply Vendor migrations.
    /// </summary>
    public partial class VendorBaseline : Migration
    {
        /// <inheritdoc />
        protected override void Up(MigrationBuilder migrationBuilder)
        {
            // Intentionally empty: schema already exists in the shared database.
        }

        /// <inheritdoc />
        protected override void Down(MigrationBuilder migrationBuilder)
        {
            // Intentionally empty: rolling back the baseline must never drop Vendor business tables.
        }
    }
}
