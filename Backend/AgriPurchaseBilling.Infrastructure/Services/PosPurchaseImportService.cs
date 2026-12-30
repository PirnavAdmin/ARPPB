using AgriPurchaseBilling.Application.Interfaces;
using AgriPurchaseBilling.Infrastructure.Data;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Logging;
using MySqlConnector;

namespace AgriPurchaseBilling.Infrastructure.Services
{
    public sealed class PosPurchaseImportService : IPosPurchaseImportService
    {
        private readonly AppDbContext _db;
        private readonly ILogger<PosPurchaseImportService> _logger;

        public PosPurchaseImportService(AppDbContext db, ILogger<PosPurchaseImportService> logger)
        {
            _db = db;
            _logger = logger;
        }

        public async Task ImportDeliveredOrderAsync(PosDeliveredItemInput input, CancellationToken ct = default)
        {
            try
            {
                if (input.CustomerUserId <= 0 || input.ReceivedQty <= 0 || string.IsNullOrWhiteSpace(input.SourceOrderId))
                    return;

                var connStr = _db.Database.GetConnectionString();
                if (string.IsNullOrWhiteSpace(connStr)) return;

                await using var conn = new MySqlConnection(connStr);
                await conn.OpenAsync(ct);

                // Resolve Customer's active independent POS store (if none yet, safely skip without failing delivery)
                long storeId = 0;
                await using (var sCmd = new MySqlCommand(
                    "SELECT `id` FROM `pos_independent_stores` WHERE `owner_user_id` = @uid AND `is_active` = 1 ORDER BY `id` ASC LIMIT 1;", conn))
                {
                    sCmd.Parameters.AddWithValue("@uid", input.CustomerUserId);
                    var val = await sCmd.ExecuteScalarAsync(ct);
                    if (val == null || val == DBNull.Value) return;
                    storeId = Convert.ToInt64(val);
                }

                var itemId = string.IsNullOrWhiteSpace(input.SourceOrderItemId) ? "1" : input.SourceOrderItemId.Trim();
                var eventId = string.IsNullOrWhiteSpace(input.SourceEventId) ? $"{input.SourceOrderId}-DELIVERED" : input.SourceEventId.Trim();

                // Idempotent insert into pos_pending_pricing (UQ_pos_pp_idem prevents duplicates across retries & Delivered->Completed)
                await using (var cmd = new MySqlCommand(
                    "INSERT IGNORE INTO `pos_pending_pricing` (" +
                    "`store_id`, `owner_user_id`, `source_type`, `source_order_id`, `source_order_item_id`, `source_event_id`, " +
                    "`seller_name`, `product_name`, `category`, `unit`, `received_qty`, `purchase_price`, `image_url`, `status`, `delivery_date`" +
                    ") VALUES (" +
                    "@sid, @uid, @src, @oid, @iid, @eid, @sname, @pname, @cat, @unit, @qty, @pp, @img, 'Pending Pricing', @dd);", conn))
                {
                    cmd.Parameters.AddWithValue("@sid", storeId);
                    cmd.Parameters.AddWithValue("@uid", input.CustomerUserId);
                    cmd.Parameters.AddWithValue("@src", input.SellerType);
                    cmd.Parameters.AddWithValue("@oid", input.SourceOrderId.Trim());
                    cmd.Parameters.AddWithValue("@iid", itemId);
                    cmd.Parameters.AddWithValue("@eid", eventId);
                    cmd.Parameters.AddWithValue("@sname", (object?)input.SellerName?.Trim() ?? DBNull.Value);
                    cmd.Parameters.AddWithValue("@pname", input.ProductName.Trim());
                    cmd.Parameters.AddWithValue("@cat", (object?)input.Category?.Trim() ?? DBNull.Value);
                    cmd.Parameters.AddWithValue("@unit", string.IsNullOrWhiteSpace(input.Unit) ? "Kg" : input.Unit.Trim());
                    cmd.Parameters.AddWithValue("@qty", input.ReceivedQty);
                    cmd.Parameters.AddWithValue("@pp", input.PurchasePrice);
                    cmd.Parameters.AddWithValue("@img", (object?)input.ImageUrl?.Trim() ?? DBNull.Value);
                    cmd.Parameters.AddWithValue("@dd", (object?)input.DeliveryDate ?? DateTime.UtcNow);
                    await cmd.ExecuteNonQueryAsync(ct);
                }

                // Idempotent audit record in pos_arppb_purchase_imports
                await using (var impCmd = new MySqlCommand(
                    "INSERT IGNORE INTO `pos_arppb_purchase_imports` (" +
                    "`store_id`, `owner_user_id`, `source_order_id`, `source_order_item_id`, `seller_type`, `product_name`, `imported_quantity`, `unit`, `purchase_price`" +
                    ") VALUES (" +
                    "@sid, @uid, @oid, @iid, @src, @pname, @qty, @unit, @pp);", conn))
                {
                    impCmd.Parameters.AddWithValue("@sid", storeId);
                    impCmd.Parameters.AddWithValue("@uid", input.CustomerUserId);
                    impCmd.Parameters.AddWithValue("@oid", input.SourceOrderId.Trim());
                    impCmd.Parameters.AddWithValue("@iid", itemId);
                    impCmd.Parameters.AddWithValue("@src", input.SellerType);
                    impCmd.Parameters.AddWithValue("@pname", input.ProductName.Trim());
                    impCmd.Parameters.AddWithValue("@qty", input.ReceivedQty);
                    impCmd.Parameters.AddWithValue("@unit", string.IsNullOrWhiteSpace(input.Unit) ? "Kg" : input.Unit.Trim());
                    impCmd.Parameters.AddWithValue("@pp", input.PurchasePrice);
                    await impCmd.ExecuteNonQueryAsync(ct);
                }
            }
            catch (Exception ex)
            {
                // Never allow POS sync failures to corrupt an existing delivery confirmation transaction
                _logger.LogWarning(ex, "POS delivered-order import skipped for order {OrderId} (customer {CustomerUserId}).", input.SourceOrderId, input.CustomerUserId);
            }
        }

        public async Task ImportFarmerDeliveredOrderAsync(string orderIdentifier, CancellationToken ct = default)
        {
            try
            {
                if (string.IsNullOrWhiteSpace(orderIdentifier)) return;
                var connStr = _db.Database.GetConnectionString();
                if (string.IsNullOrWhiteSpace(connStr)) return;

                await using var conn = new MySqlConnection(connStr);
                await conn.OpenAsync(ct);

                PosDeliveredItemInput? item = null;
                await using (var cmd = new MySqlCommand(
                    "SELECT s.`id`, s.`transaction_ref`, s.`buyer_user_id`, s.`product_name`, s.`unit`, s.`quantity`, s.`unit_price`, s.`seller_name` " +
                    "FROM `farmer_my_sales` s " +
                    "WHERE s.`id` = @oid OR s.`transaction_ref` = @oidStr LIMIT 1;", conn))
                {
                    long.TryParse(orderIdentifier, out var oidNum);
                    cmd.Parameters.AddWithValue("@oid", oidNum);
                    cmd.Parameters.AddWithValue("@oidStr", orderIdentifier.Trim());
                    await using var r = await cmd.ExecuteReaderAsync(ct);
                    if (await r.ReadAsync(ct))
                    {
                        var buyerId = r["buyer_user_id"] == DBNull.Value ? 0 : Convert.ToInt64(r["buyer_user_id"]);
                        if (buyerId > 0)
                        {
                            var orderRef = r["transaction_ref"] == DBNull.Value ? r["id"].ToString()! : r["transaction_ref"].ToString()!;
                            item = new PosDeliveredItemInput
                            {
                                CustomerUserId = buyerId,
                                SourceOrderId = orderRef,
                                SourceOrderItemId = r["id"].ToString()!,
                                SourceEventId = $"{orderRef}-DELIVERED",
                                SellerType = "ARPPB_FARMER",
                                SellerName = r["seller_name"] == DBNull.Value ? "ARPPB Farmer" : r["seller_name"].ToString(),
                                ProductName = r["product_name"] == DBNull.Value ? "Delivered Crop" : r["product_name"].ToString()!,
                                Unit = r["unit"] == DBNull.Value ? "Kg" : r["unit"].ToString()!,
                                ReceivedQty = r["quantity"] == DBNull.Value ? 0 : Convert.ToDecimal(r["quantity"]),
                                PurchasePrice = r["unit_price"] == DBNull.Value ? 0 : Convert.ToDecimal(r["unit_price"]),
                                DeliveryDate = DateTime.UtcNow
                            };
                        }
                    }
                }

                if (item != null && item.ReceivedQty > 0)
                {
                    await ImportDeliveredOrderAsync(item, ct);
                }
            }
            catch (Exception ex)
            {
                _logger.LogWarning(ex, "POS farmer delivered-order import skipped for order identifier {OrderIdentifier}.", orderIdentifier);
            }
        }
    }
}
