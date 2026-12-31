using System.Security.Claims;
using AgriPurchaseBilling.Application.DTOs;
using AgriPurchaseBilling.Infrastructure.Data;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using Microsoft.EntityFrameworkCore;
using MySqlConnector;

namespace AgriPurchaseBilling.Api.Controllers
{
    public sealed class SellerReplyRequest
    {
        public string ReplyText { get; set; } = string.Empty;
    }

    [ApiController]
    [Authorize]
    [Route("api/v1/seller/reviews")]
    [Produces("application/json")]
    public sealed class SellerReviewsController : ControllerBase
    {
        private readonly AppDbContext _db;

        public SellerReviewsController(AppDbContext db)
        {
            _db = db;
        }

        private long GetUserId()
        {
            var raw = User.FindFirstValue(ClaimTypes.NameIdentifier);
            return long.TryParse(raw, out var id) && id > 0 ? id : 0;
        }

        private string GetSellerType()
        {
            var role = (User.FindFirstValue(ClaimTypes.Role) ?? string.Empty).Trim().ToLowerInvariant();
            if (role.Contains("farmer")) return "Farmer";
            if (role.Contains("middleman")) return "Middleman";
            return "Vendor";
        }

        private string ConnStr => _db.Database.GetConnectionString()
            ?? throw new InvalidOperationException("Database connection string is not configured.");

        [HttpGet("summary")]
        public async Task<IActionResult> GetSummary(CancellationToken ct)
        {
            var uid = GetUserId();
            if (uid <= 0) return Unauthorized(ApiResponse<object>.Fail("Authentication required."));
            var stype = GetSellerType();

            await using var conn = new MySqlConnection(ConnStr);
            await conn.OpenAsync(ct);
            await using var cmd = new MySqlCommand(
                "SELECT COUNT(*) AS `total`, COALESCE(ROUND(AVG(`overall_rating`), 2), 0) AS `avg`, " +
                "COALESCE(SUM(CASE WHEN `overall_rating` = 5 THEN 1 ELSE 0 END), 0) AS `s5`, " +
                "COALESCE(SUM(CASE WHEN `overall_rating` = 4 THEN 1 ELSE 0 END), 0) AS `s4`, " +
                "COALESCE(SUM(CASE WHEN `overall_rating` = 3 THEN 1 ELSE 0 END), 0) AS `s3`, " +
                "COALESCE(SUM(CASE WHEN `overall_rating` = 2 THEN 1 ELSE 0 END), 0) AS `s2`, " +
                "COALESCE(SUM(CASE WHEN `overall_rating` = 1 THEN 1 ELSE 0 END), 0) AS `s1` " +
                "FROM `customer_product_reviews` WHERE `seller_type` = @stype AND `seller_id` = @uid AND `is_deleted` = 0 AND `status` = 'Active';", conn);
            cmd.Parameters.AddWithValue("@stype", stype);
            cmd.Parameters.AddWithValue("@uid", uid);
            await using var r = await cmd.ExecuteReaderAsync(ct);
            if (!await r.ReadAsync(ct))
                return Ok(ApiResponse<object>.Ok(new { totalReviews = 0, averageRating = 0m, sellerType = stype }));

            return Ok(ApiResponse<object>.Ok(new
            {
                sellerType = stype,
                totalReviews = Convert.ToInt32(r["total"]),
                averageRating = Convert.ToDecimal(r["avg"]),
                star5 = Convert.ToInt32(r["s5"]),
                star4 = Convert.ToInt32(r["s4"]),
                star3 = Convert.ToInt32(r["s3"]),
                star2 = Convert.ToInt32(r["s2"]),
                star1 = Convert.ToInt32(r["s1"])
            }));
        }

        [HttpGet]
        public async Task<IActionResult> GetReviews([FromQuery] int? rating = null, [FromQuery] int pageNumber = 1, [FromQuery] int pageSize = 20, CancellationToken ct = default)
        {
            var uid = GetUserId();
            if (uid <= 0) return Unauthorized(ApiResponse<object>.Fail("Authentication required."));
            var stype = GetSellerType();
            var offset = (Math.Max(1, pageNumber) - 1) * Math.Clamp(pageSize, 1, 50);

            var items = new List<object>();
            await using var conn = new MySqlConnection(ConnStr);
            await conn.OpenAsync(ct);
            await using var cmd = new MySqlCommand(
                "SELECT r.`id`, r.`order_id`, r.`product_id`, r.`overall_rating`, r.`review_text`, r.`created_at`, " +
                "COALESCE(u.`FullName`, 'Verified Customer') AS `customer_name`, " +
                "sr.`reply_text`, sr.`updated_at` AS `reply_updated_at` " +
                "FROM `customer_product_reviews` r " +
                "LEFT JOIN `Users` u ON u.`Id` = r.`customer_user_id` " +
                "LEFT JOIN `seller_review_replies` sr ON sr.`review_id` = r.`id` AND sr.`seller_type` = @stype AND sr.`seller_user_id` = @uid AND sr.`is_deleted` = 0 " +
                "WHERE r.`seller_type` = @stype AND r.`seller_id` = @uid AND r.`is_deleted` = 0 AND r.`status` = 'Active' " +
                "AND (@rating IS NULL OR r.`overall_rating` = @rating) " +
                "ORDER BY r.`created_at` DESC LIMIT @limit OFFSET @offset;", conn);
            cmd.Parameters.AddWithValue("@stype", stype);
            cmd.Parameters.AddWithValue("@uid", uid);
            cmd.Parameters.AddWithValue("@rating", (object?)rating ?? DBNull.Value);
            cmd.Parameters.AddWithValue("@limit", Math.Clamp(pageSize, 1, 50));
            cmd.Parameters.AddWithValue("@offset", offset);
            await using var r = await cmd.ExecuteReaderAsync(ct);
            while (await r.ReadAsync(ct))
            {
                items.Add(new
                {
                    id = Convert.ToInt64(r["id"]),
                    orderId = r["order_id"]?.ToString(),
                    productId = r["product_id"] == DBNull.Value ? (long?)null : Convert.ToInt64(r["product_id"]),
                    overallRating = Convert.ToInt32(r["overall_rating"]),
                    reviewText = r["review_text"] == DBNull.Value ? null : r["review_text"]?.ToString(),
                    createdAt = Convert.ToDateTime(r["created_at"]),
                    customerName = r["customer_name"]?.ToString() ?? "Verified Customer",
                    replyText = r["reply_text"] == DBNull.Value ? null : r["reply_text"]?.ToString(),
                    replyUpdatedAt = r["reply_updated_at"] == DBNull.Value ? (DateTime?)null : Convert.ToDateTime(r["reply_updated_at"])
                });
            }
            return Ok(ApiResponse<object>.Ok(items));
        }

        [HttpPost("{reviewId:long}/reply")]
        public async Task<IActionResult> UpsertReply([FromRoute] long reviewId, [FromBody] SellerReplyRequest req, CancellationToken ct)
        {
            var uid = GetUserId();
            if (uid <= 0) return Unauthorized(ApiResponse<object>.Fail("Authentication required."));
            if (string.IsNullOrWhiteSpace(req.ReplyText) || req.ReplyText.Length > 1000)
                return BadRequest(ApiResponse<object>.Fail("Reply text must be between 1 and 1000 characters."));

            var stype = GetSellerType();
            await using var conn = new MySqlConnection(ConnStr);
            await conn.OpenAsync(ct);
            await using var cmd = new MySqlCommand(
                "INSERT INTO `seller_review_replies` (`review_id`, `seller_type`, `seller_user_id`, `reply_text`, `is_deleted`) " +
                "VALUES (@rid, @stype, @uid, @txt, 0) " +
                "ON DUPLICATE KEY UPDATE `reply_text` = @txt, `is_deleted` = 0, `updated_at` = UTC_TIMESTAMP(6);", conn);
            cmd.Parameters.AddWithValue("@rid", reviewId);
            cmd.Parameters.AddWithValue("@stype", stype);
            cmd.Parameters.AddWithValue("@uid", uid);
            cmd.Parameters.AddWithValue("@txt", req.ReplyText.Trim());
            await cmd.ExecuteNonQueryAsync(ct);
            return Ok(ApiResponse<object>.Ok(new { reviewId, replyText = req.ReplyText.Trim() }, "Reply saved."));
        }

        [HttpDelete("{reviewId:long}/reply")]
        public async Task<IActionResult> DeleteReply([FromRoute] long reviewId, CancellationToken ct)
        {
            var uid = GetUserId();
            if (uid <= 0) return Unauthorized(ApiResponse<object>.Fail("Authentication required."));
            var stype = GetSellerType();

            await using var conn = new MySqlConnection(ConnStr);
            await conn.OpenAsync(ct);
            await using var cmd = new MySqlCommand(
                "UPDATE `seller_review_replies` SET `is_deleted` = 1, `updated_at` = UTC_TIMESTAMP(6) " +
                "WHERE `review_id` = @rid AND `seller_type` = @stype AND `seller_user_id` = @uid;", conn);
            cmd.Parameters.AddWithValue("@rid", reviewId);
            cmd.Parameters.AddWithValue("@stype", stype);
            cmd.Parameters.AddWithValue("@uid", uid);
            await cmd.ExecuteNonQueryAsync(ct);
            return Ok(ApiResponse<object>.Ok(new { reviewId }, "Reply deleted."));
        }
    }
}
