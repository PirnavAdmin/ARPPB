using System;
using Microsoft.EntityFrameworkCore.Metadata;
using Microsoft.EntityFrameworkCore.Migrations;

#nullable disable

namespace AgriPurchaseBilling.Infrastructure.Migrations
{
    /// <inheritdoc />
    public partial class AddCustomerFarmerCartItems : Migration
    {
        /// <inheritdoc />
        protected override void Up(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.CreateTable(
                name: "customer_farmer_cart_items",
                columns: table => new
                {
                    id = table.Column<long>(type: "bigint", nullable: false)
                        .Annotation("MySql:ValueGenerationStrategy", MySqlValueGenerationStrategy.IdentityColumn),
                    customer_user_id = table.Column<long>(type: "bigint", nullable: false),
                    farmer_crop_id = table.Column<long>(type: "bigint", nullable: false),
                    quantity = table.Column<decimal>(type: "decimal(12,2)", precision: 12, scale: 2, nullable: false),
                    created_at = table.Column<DateTime>(type: "datetime(6)", nullable: false, defaultValueSql: "CURRENT_TIMESTAMP(6)"),
                    updated_at = table.Column<DateTime>(type: "datetime(6)", nullable: false, defaultValueSql: "CURRENT_TIMESTAMP(6) ON UPDATE CURRENT_TIMESTAMP(6)")
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_customer_farmer_cart_items", x => x.id);
                    table.CheckConstraint("CHK_cfci_quantity_positive", "quantity > 0");
                    table.ForeignKey(
                        name: "FK_cfci_customer_user",
                        column: x => x.customer_user_id,
                        principalTable: "Users",
                        principalColumn: "Id",
                        onDelete: ReferentialAction.Restrict);
                    table.ForeignKey(
                        name: "FK_cfci_farmer_crop",
                        column: x => x.farmer_crop_id,
                        principalTable: "farmer_crops",
                        principalColumn: "id",
                        onDelete: ReferentialAction.Restrict);
                })
                .Annotation("MySql:CharSet", "utf8mb4");

            migrationBuilder.CreateIndex(
                name: "IX_cfci_customer_user",
                table: "customer_farmer_cart_items",
                column: "customer_user_id");

            migrationBuilder.CreateIndex(
                name: "IX_customer_farmer_cart_items_farmer_crop_id",
                table: "customer_farmer_cart_items",
                column: "farmer_crop_id");

            migrationBuilder.CreateIndex(
                name: "UQ_cfci_user_crop",
                table: "customer_farmer_cart_items",
                columns: new[] { "customer_user_id", "farmer_crop_id" },
                unique: true);
        }

        /// <inheritdoc />
        protected override void Down(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.DropTable(
                name: "customer_farmer_cart_items");
        }
    }
}
