using Microsoft.EntityFrameworkCore.Migrations;

#nullable disable

namespace AgriPurchaseBilling.Infrastructure.Migrations.Farmer
{
    /// <inheritdoc />
    public partial class FarmerBaseline : Migration
    {
        /// <inheritdoc />
        protected override void Up(MigrationBuilder migrationBuilder)
        {
            // Empty baseline: Farmer tables already exist in the shared MySQL database.
        }

        /// <inheritdoc />
        protected override void Down(MigrationBuilder migrationBuilder)
        {
            // Empty baseline: Do not drop existing Farmer business tables.
        }
    }
}
