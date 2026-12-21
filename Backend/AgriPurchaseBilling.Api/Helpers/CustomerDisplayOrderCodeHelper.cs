using System.Data.Common;
using MySqlConnector;

namespace AgriPurchaseBilling.Api.Helpers
{
    public static class CustomerDisplayOrderCodeHelper
    {
        public static async Task<string> AllocateInTransactionAsync(
            DbConnection conn,
            DbTransaction tx,
            long customerUserId,
            string sellerType,
            long sourceOrderId,
            CancellationToken ct = default)
        {
            var mysqlConn = (MySqlConnection)conn;
            var mysqlTx = (MySqlTransaction)tx;

            await using (var existingCmd = new MySqlCommand(
                "SELECT display_order_code FROM customer_display_order_codes WHERE seller_type = @st AND source_order_id = @sid LIMIT 1;",
                mysqlConn, mysqlTx))
            {
                existingCmd.Parameters.AddWithValue("@st", sellerType);
                existingCmd.Parameters.AddWithValue("@sid", sourceOrderId);
                var existing = await existingCmd.ExecuteScalarAsync(ct);
                if (existing != null && existing != DBNull.Value)
                {
                    return existing.ToString()!;
                }
            }

            await using (var initCmd = new MySqlCommand(
                "INSERT IGNORE INTO customer_order_sequences (customer_user_id, next_seq) VALUES (@uid, 1);",
                mysqlConn, mysqlTx))
            {
                initCmd.Parameters.AddWithValue("@uid", customerUserId);
                await initCmd.ExecuteNonQueryAsync(ct);
            }

            int seq = 1;
            await using (var lockCmd = new MySqlCommand(
                "SELECT next_seq FROM customer_order_sequences WHERE customer_user_id = @uid FOR UPDATE;",
                mysqlConn, mysqlTx))
            {
                lockCmd.Parameters.AddWithValue("@uid", customerUserId);
                var obj = await lockCmd.ExecuteScalarAsync(ct);
                seq = obj != null && obj != DBNull.Value ? Convert.ToInt32(obj) : 1;
            }

            string displayCode = $"ORD-{seq:D4}";

            await using (var insCmd = new MySqlCommand(
                "INSERT INTO customer_display_order_codes (customer_user_id, seller_type, source_order_id, display_order_code, created_at) VALUES (@uid, @st, @sid, @code, UTC_TIMESTAMP(6));",
                mysqlConn, mysqlTx))
            {
                insCmd.Parameters.AddWithValue("@uid", customerUserId);
                insCmd.Parameters.AddWithValue("@st", sellerType);
                insCmd.Parameters.AddWithValue("@sid", sourceOrderId);
                insCmd.Parameters.AddWithValue("@code", displayCode);
                await insCmd.ExecuteNonQueryAsync(ct);

                await using var updCmd = new MySqlCommand(
                    "UPDATE customer_order_sequences SET next_seq = next_seq + 1 WHERE customer_user_id = @uid;",
                    mysqlConn, mysqlTx);
                updCmd.Parameters.AddWithValue("@uid", customerUserId);
                await updCmd.ExecuteNonQueryAsync(ct);
            }

            return displayCode;
        }
    }
}

