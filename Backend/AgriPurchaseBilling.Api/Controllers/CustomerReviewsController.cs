using System.Security.Claims;
using AgriPurchaseBilling.Application.DTOs;
using AgriPurchaseBilling.Infrastructure.Data;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using Microsoft.EntityFrameworkCore;
using MySqlConnector;

namespace AgriPurchaseBilling.Api.Controllers
{
    public sealed class CreateCustomerReviewRequest
    {
        public string OrderSource { get; set; } = "Vendor";
        public string OrderId { get; set; } = string.Empty;
        public string OrderItemId { get; set; } = string.Empty;
        public long? ProductId { get; set; }
        public long? SellerId { get; set; }
        public string SellerType { get; set; } = "Vendor";
        public int OverallRating { get; set; }
        public int? FreshnessRating { get; set; }
        public int? PackagingRating { get; set; }
        public int? DeliveryRating { get; set; }
        public int? SellerRating { get; set; }
        public string? ReviewText { get; set; }
    }

    [ApiController]
    [Authorize]
    [Route("api/v1/customer/reviews")]
    [Produces("application/json")]
    public sealed class CustomerReviewsController : ControllerBase
    {
        private readonly AppDbContext _db;

        public CustomerReviewsController(AppDbContext db)
        {
            _db = db;
        }

        private long GetUserId()
        {
            var raw = User.FindFirstValue(ClaimTypes.NameIdentifier);
            return long.TryParse(raw, out var id) && id > 0 ? id : 0;
        }

        private string ConnStr => _db.Database.GetConnectionString()
            ?? throw new InvalidOperationException("Database connection string is not configured.");

        [HttpPost]
        public async Task<IActionResult> CreateReview([FromBody] CreateCustomerReviewRequest req, CancellationToken ct)
        {
            var uid = GetUserId();
            if (uid <= 0) return Unauthorized(ApiResponse<object>.Fail("Authentication required."));
            if (req.OverallRating < 1 || req.OverallRating > 5)
                return BadRequest(ApiResponse<object>.Fail("Overall rating must be between 1 and 5."));
            if (string.IsNullOrWhiteSpace(req.OrderId) || string.IsNullOrWhiteSpace(req.OrderItemId))
                return BadRequest(ApiResponse<object>.Fail("OrderId and OrderItemId are required."));
            if (req.ReviewText?.Length > 1000)
                return BadRequest(ApiResponse<object>.Fail("Review text cannot exceed 1000 characters."));

            try
            {
                await using var conn = new MySqlConnection(ConnStr);
                await conn.OpenAsync(ct);
                await using var cmd = new MySqlCommand(
                    "CALL sp_customer_review_create(@uid, @src, @oid, @iid, @pid, @sid, @stype, @overall, @fresh, @pack, @deliv, @seller, @text);",
                    conn);
                cmd.Parameters.AddWithValue("@uid", uid);
                cmd.Parameters.AddWithValue("@src", req.OrderSource?.Trim() ?? "Vendor");
                cmd.Parameters.AddWithValue("@oid", req.OrderId.Trim());
                cmd.Parameters.AddWithValue("@iid", req.OrderItemId.Trim());
                cmd.Parameters.AddWithValue("@pid", (object?)req.ProductId ?? DBNull.Value);
                cmd.Parameters.AddWithValue("@sid", (object?)req.SellerId ?? DBNull.Value);
                cmd.Parameters.AddWithValue("@stype", req.SellerType?.Trim() ?? "Vendor");
                cmd.Parameters.AddWithValue("@overall", req.OverallRating);
                cmd.Parameters.AddWithValue("@fresh", (object?)req.FreshnessRating ?? DBNull.Value);
                cmd.Parameters.AddWithValue("@pack", (object?)req.PackagingRating ?? DBNull.Value);
                cmd.Parameters.AddWithValue("@deliv", (object?)req.DeliveryRating ?? DBNull.Value);
                cmd.Parameters.AddWithValue("@seller", (object?)req.SellerRating ?? DBNull.Value);
                cmd.Parameters.AddWithValue("@text", (object?)req.ReviewText?.Trim() ?? DBNull.Value);
                var id = await cmd.ExecuteScalarAsync(ct);
                return StatusCode(201, ApiResponse<object>.Ok(new { id }, "Thank you! Your review has been submitted successfully."));
            }
            catch (MySqlException ex) when (ex.Message.Contains("DUPLICATE_REVIEW", StringComparison.OrdinalIgnoreCase))
            {
                return Conflict(ApiResponse<object>.Fail("You have already reviewed this order item."));
            }
        }

        [HttpPut("{reviewId:long}")]
        public async Task<IActionResult> UpdateReview([FromRoute] long reviewId, [FromBody] CreateCustomerReviewRequest req, CancellationToken ct)
        {
            var uid = GetUserId();
            if (uid <= 0) return Unauthorized(ApiResponse<object>.Fail("Authentication required."));
            if (req.OverallRating < 1 || req.OverallRating > 5)
                return BadRequest(ApiResponse<object>.Fail("Overall rating must be between 1 and 5."));
            if (req.ReviewText?.Length > 1000)
                return BadRequest(ApiResponse<object>.Fail("Review text cannot exceed 1000 characters."));

            await using var conn = new MySqlConnection(ConnStr);
            await conn.OpenAsync(ct);
            await using var cmd = new MySqlCommand(
                "UPDATE `customer_product_reviews` SET `overall_rating` = @overall, `freshness_rating` = @fresh, " +
                "`packaging_rating` = @pack, `delivery_rating` = @deliv, `seller_rating` = @seller, " +
                "`review_text` = @text, `updated_at` = UTC_TIMESTAMP(6) " +
                "WHERE `id` = @rid AND `customer_user_id` = @uid AND `is_deleted` = 0;", conn);
            cmd.Parameters.AddWithValue("@rid", reviewId);
            cmd.Parameters.AddWithValue("@uid", uid);
            cmd.Parameters.AddWithValue("@overall", req.OverallRating);
            cmd.Parameters.AddWithValue("@fresh", (object?)req.FreshnessRating ?? DBNull.Value);
            cmd.Parameters.AddWithValue("@pack", (object?)req.PackagingRating ?? DBNull.Value);
            cmd.Parameters.AddWithValue("@deliv", (object?)req.DeliveryRating ?? DBNull.Value);
            cmd.Parameters.AddWithValue("@seller", (object?)req.SellerRating ?? DBNull.Value);
            cmd.Parameters.AddWithValue("@text", (object?)req.ReviewText?.Trim() ?? DBNull.Value);
            var affected = await cmd.ExecuteNonQueryAsync(ct);
            return affected > 0
                ? Ok(ApiResponse<object>.Ok(new { id = reviewId }, "Review updated successfully."))
                : NotFound(ApiResponse<object>.Fail("Review not found or not authorized."));
        }

        [HttpGet("products/{productId:long}")]
        [AllowAnonymous]
        public async Task<IActionResult> GetProductReviews(
            [FromRoute] long productId,
            [FromQuery] string sellerType = "Vendor",
            [FromQuery] long? sellerId = null,
            [FromQuery] int? rating = null,
            [FromQuery] string sortBy = "recent",
            [FromQuery] int pageNumber = 1,
            [FromQuery] int pageSize = 10,
            CancellationToken ct = default)
        {
            var offset = (Math.Max(1, pageNumber) - 1) * Math.Clamp(pageSize, 1, 50);
            var orderClause = sortBy?.ToLowerInvariant() switch
            {
                "highest" => "r.`overall_rating` DESC, r.`created_at` DESC",
                "lowest" => "r.`overall_rating` ASC, r.`created_at` DESC",
                _ => "r.`created_at` DESC"
            };

            var items = new List<object>();
            await using var conn = new MySqlConnection(ConnStr);
            await conn.OpenAsync(ct);
            await using var cmd = new MySqlCommand(
                $"SELECT r.`id`, r.`overall_rating`, r.`review_text`, r.`created_at`, " +
                $"COALESCE(u.`FullName`, 'Verified Customer') AS `customer_name`, " +
                $"(SELECT COUNT(*) FROM `customer_review_helpful_votes` v WHERE v.`review_id` = r.`id`) AS `helpful_count` " +
                $"FROM `customer_product_reviews` r " +
                $"LEFT JOIN `Users` u ON u.`Id` = r.`customer_user_id` " +
                $"WHERE r.`product_id` = @pid AND r.`seller_type` = @stype " +
                $"AND (@sid IS NULL OR r.`seller_id` = @sid) " +
                $"AND (@rating IS NULL OR r.`overall_rating` = @rating) " +
                $"AND r.`is_deleted` = 0 AND r.`status` = 'Active' " +
                $"ORDER BY {orderClause} LIMIT @limit OFFSET @offset;", conn);
            cmd.Parameters.AddWithValue("@pid", productId);
            cmd.Parameters.AddWithValue("@stype", sellerType);
            cmd.Parameters.AddWithValue("@sid", (object?)sellerId ?? DBNull.Value);
            cmd.Parameters.AddWithValue("@rating", (object?)rating ?? DBNull.Value);
            cmd.Parameters.AddWithValue("@limit", Math.Clamp(pageSize, 1, 50));
            cmd.Parameters.AddWithValue("@offset", offset);
            await using var r = await cmd.ExecuteReaderAsync(ct);
            while (await r.ReadAsync(ct))
            {
                items.Add(new
                {
                    id = Convert.ToInt64(r["id"]),
                    overallRating = Convert.ToInt32(r["overall_rating"]),
                    reviewText = r["review_text"] == DBNull.Value ? null : r["review_text"]?.ToString(),
                    createdAt = Convert.ToDateTime(r["created_at"]),
                    customerName = r["customer_name"]?.ToString() ?? "Verified Customer",
                    helpfulCount = Convert.ToInt32(r["helpful_count"])
                });
            }
            return Ok(ApiResponse<object>.Ok(items));
        }

        [HttpPost("{reviewId:long}/helpful")]
        public async Task<IActionResult> AddHelpfulVote([FromRoute] long reviewId, CancellationToken ct)
        {
            var uid = GetUserId();
            if (uid <= 0) return Unauthorized(ApiResponse<object>.Fail("Authentication required."));

            await using var conn = new MySqlConnection(ConnStr);
            await conn.OpenAsync(ct);
            await using (var ownerCmd = new MySqlCommand("SELECT `customer_user_id` FROM `customer_product_reviews` WHERE `id` = @rid AND `is_deleted` = 0 LIMIT 1;", conn))
            {
                ownerCmd.Parameters.AddWithValue("@rid", reviewId);
                var owner = await ownerCmd.ExecuteScalarAsync(ct);
                if (owner == null || owner == DBNull.Value) return NotFound(ApiResponse<object>.Fail("Review not found."));
                if (Convert.ToInt64(owner) == uid) return BadRequest(ApiResponse<object>.Fail("You cannot vote on your own review."));
            }
            await using var cmd = new MySqlCommand(
                "INSERT IGNORE INTO `customer_review_helpful_votes` (`review_id`, `customer_user_id`) VALUES (@rid, @uid);", conn);
            cmd.Parameters.AddWithValue("@rid", reviewId);
            cmd.Parameters.AddWithValue("@uid", uid);
            await cmd.ExecuteNonQueryAsync(ct);
            return Ok(ApiResponse<object>.Ok(new { reviewId }, "Helpful vote recorded."));
        }

        [HttpDelete("{reviewId:long}/helpful")]
        public async Task<IActionResult> RemoveHelpfulVote([FromRoute] long reviewId, CancellationToken ct)
        {
            var uid = GetUserId();
            if (uid <= 0) return Unauthorized(ApiResponse<object>.Fail("Authentication required."));

            await using var conn = new MySqlConnection(ConnStr);
            await conn.OpenAsync(ct);
            await using var cmd = new MySqlCommand(
                "DELETE FROM `customer_review_helpful_votes` WHERE `review_id` = @rid AND `customer_user_id` = @uid;", conn);
            cmd.Parameters.AddWithValue("@rid", reviewId);
            cmd.Parameters.AddWithValue("@uid", uid);
            await cmd.ExecuteNonQueryAsync(ct);
            return Ok(ApiResponse<object>.Ok(new { reviewId }, "Helpful vote removed."));
        }

        [HttpPost("products/bulk-summary")]
        [AllowAnonymous]
        public async Task<IActionResult> GetBulkProductSummaries(CancellationToken ct)
        {
            var result = new Dictionary<string, object>();
            await using var conn = new MySqlConnection(ConnStr);
            await conn.OpenAsync(ct);
            await using var cmd = new MySqlCommand(
                "SELECT `product_id`, `seller_type`, COALESCE(`seller_id`, 0) AS `sid`, " +
                "COUNT(*) AS `total_reviews`, ROUND(AVG(`overall_rating`), 2) AS `average_rating` " +
                "FROM `customer_product_reviews` " +
                "WHERE `is_deleted` = 0 AND `status` = 'Active' AND `product_id` IS NOT NULL " +
                "GROUP BY `product_id`, `seller_type`, COALESCE(`seller_id`, 0);", conn);
            await using var r = await cmd.ExecuteReaderAsync(ct);
            while (await r.ReadAsync(ct))
            {
                var key = $"{r["seller_type"]}:{Convert.ToInt64(r["sid"])}:{Convert.ToInt64(r["product_id"])}";
                result[key] = new
                {
                    totalReviews = Convert.ToInt32(r["total_reviews"]),
                    averageRating = Convert.ToDecimal(r["average_rating"])
                };
            }
            return Ok(ApiResponse<object>.Ok(result));
        }

        [HttpPost("{reviewId:long}/images")]
        [RequestSizeLimit(26_214_400)]
        public async Task<IActionResult> UploadReviewImages([FromRoute] long reviewId, [FromForm] List<IFormFile> files, CancellationToken ct)
        {
            var uid = GetUserId();
            if (uid <= 0) return Unauthorized(ApiResponse<object>.Fail("Authentication required."));
            if (files == null || files.Count == 0) return BadRequest(ApiResponse<object>.Fail("No images provided."));
            if (files.Count > 5) return BadRequest(ApiResponse<object>.Fail("Maximum 5 images allowed."));

            var allowedExt = new HashSet<string>(StringComparer.OrdinalIgnoreCase) { ".jpg", ".jpeg", ".png", ".webp" };
            await using var conn = new MySqlConnection(ConnStr);
            await conn.OpenAsync(ct);

            await using (var ownCmd = new MySqlCommand("SELECT COUNT(*) FROM `customer_product_reviews` WHERE `id` = @rid AND `customer_user_id` = @uid AND `is_deleted` = 0;", conn))
            {
                ownCmd.Parameters.AddWithValue("@rid", reviewId);
                ownCmd.Parameters.AddWithValue("@uid", uid);
                if (Convert.ToInt32(await ownCmd.ExecuteScalarAsync(ct)) == 0)
                    return NotFound(ApiResponse<object>.Fail("Review not found or not authorized."));
            }

            var uploadDir = Path.Combine(Directory.GetCurrentDirectory(), "wwwroot", "uploads", "reviews");
            Directory.CreateDirectory(uploadDir);
            var savedPaths = new List<string>();

            for (int i = 0; i < files.Count; i++)
            {
                var file = files[i];
                var ext = Path.GetExtension(file.FileName);
                if (string.IsNullOrWhiteSpace(ext) || !allowedExt.Contains(ext))
                    return BadRequest(ApiResponse<object>.Fail($"Unsupported file type: {ext}"));
                if (file.Length <= 0 || file.Length > 5 * 1024 * 1024)
                    return StatusCode(413, ApiResponse<object>.Fail("Each image must be 5 MB or less."));

                var safeName = $"{reviewId}_{Guid.NewGuid():N}{ext.ToLowerInvariant()}";
                var fullPath = Path.Combine(uploadDir, safeName);
                await using (var fs = System.IO.File.Create(fullPath))
                {
                    await file.CopyToAsync(fs, ct);
                }
                var relPath = $"/uploads/reviews/{safeName}";
                savedPaths.Add(relPath);

                await using var ins = new MySqlCommand(
                    "INSERT INTO `customer_review_images` (`review_id`, `image_path`, `display_order`) VALUES (@rid, @path, @ord);", conn);
                ins.Parameters.AddWithValue("@rid", reviewId);
                ins.Parameters.AddWithValue("@path", relPath);
                ins.Parameters.AddWithValue("@ord", i);
                await ins.ExecuteNonQueryAsync(ct);
            }

            return Ok(ApiResponse<object>.Ok(savedPaths, "Review images uploaded."));
        }

        [HttpDelete("{reviewId:long}")]
        public async Task<IActionResult> DeleteReview([FromRoute] long reviewId, CancellationToken ct)
        {
            var uid = GetUserId();
            if (uid <= 0) return Unauthorized(ApiResponse<object>.Fail("Authentication required."));

            await using var conn = new MySqlConnection(ConnStr);
            await conn.OpenAsync(ct);
            await using var cmd = new MySqlCommand("CALL sp_customer_review_delete(@rid, @uid);", conn);
            cmd.Parameters.AddWithValue("@rid", reviewId);
            cmd.Parameters.AddWithValue("@uid", uid);
            var affected = Convert.ToInt32(await cmd.ExecuteScalarAsync(ct));
            return affected > 0
                ? Ok(ApiResponse<object>.Ok(new { reviewId }, "Review deleted."))
                : NotFound(ApiResponse<object>.Fail("Review not found or not authorized."));
        }

        [HttpGet("my-reviews")]
        public async Task<IActionResult> GetMyReviews(CancellationToken ct)
        {
            var uid = GetUserId();
            if (uid <= 0) return Unauthorized(ApiResponse<object>.Fail("Authentication required."));

            var items = new List<object>();
            await using var conn = new MySqlConnection(ConnStr);
            await conn.OpenAsync(ct);
            await using var cmd = new MySqlCommand(
                "SELECT `id`, `order_source`, `order_id`, `order_item_id`, `product_id`, `seller_id`, `seller_type`, " +
                "`overall_rating`, `freshness_rating`, `packaging_rating`, `delivery_rating`, `seller_rating`, `review_text`, `created_at` " +
                "FROM `customer_product_reviews` WHERE `customer_user_id` = @uid AND `is_deleted` = 0 ORDER BY `created_at` DESC;", conn);
            cmd.Parameters.AddWithValue("@uid", uid);
            await using var r = await cmd.ExecuteReaderAsync(ct);
            while (await r.ReadAsync(ct))
            {
                items.Add(new
                {
                    id = Convert.ToInt64(r["id"]),
                    orderSource = r["order_source"]?.ToString(),
                    orderId = r["order_id"]?.ToString(),
                    orderItemId = r["order_item_id"]?.ToString(),
                    productId = r["product_id"] == DBNull.Value ? (long?)null : Convert.ToInt64(r["product_id"]),
                    sellerId = r["seller_id"] == DBNull.Value ? (long?)null : Convert.ToInt64(r["seller_id"]),
                    sellerType = r["seller_type"]?.ToString(),
                    overallRating = Convert.ToInt32(r["overall_rating"]),
                    freshnessRating = r["freshness_rating"] == DBNull.Value ? (int?)null : Convert.ToInt32(r["freshness_rating"]),
                    packagingRating = r["packaging_rating"] == DBNull.Value ? (int?)null : Convert.ToInt32(r["packaging_rating"]),
                    deliveryRating = r["delivery_rating"] == DBNull.Value ? (int?)null : Convert.ToInt32(r["delivery_rating"]),
                    sellerRating = r["seller_rating"] == DBNull.Value ? (int?)null : Convert.ToInt32(r["seller_rating"]),
                    reviewText = r["review_text"] == DBNull.Value ? null : r["review_text"]?.ToString(),
                    createdAt = Convert.ToDateTime(r["created_at"])
                });
            }
            return Ok(ApiResponse<object>.Ok(items));
        }

        [HttpGet("products/{productId:long}/summary")]
        [AllowAnonymous]
        public async Task<IActionResult> GetProductSummary(
            [FromRoute] long productId,
            [FromQuery] string sellerType = "Vendor",
            [FromQuery] long? sellerId = null,
            CancellationToken ct = default)
        {
            await using var conn = new MySqlConnection(ConnStr);
            await conn.OpenAsync(ct);
            await using var cmd = new MySqlCommand("CALL sp_customer_product_rating_summary_get(@pid, @stype, @sid);", conn);
            cmd.Parameters.AddWithValue("@pid", productId);
            cmd.Parameters.AddWithValue("@stype", sellerType);
            cmd.Parameters.AddWithValue("@sid", (object?)sellerId ?? DBNull.Value);
            await using var r = await cmd.ExecuteReaderAsync(ct);
            if (!await r.ReadAsync(ct))
                return Ok(ApiResponse<object>.Ok(new { totalReviews = 0, averageRating = 0m }));

            return Ok(ApiResponse<object>.Ok(new
            {
                totalReviews = Convert.ToInt32(r["total_reviews"]),
                averageRating = Convert.ToDecimal(r["average_rating"]),
                avgFreshness = Convert.ToDecimal(r["avg_freshness"]),
                avgPackaging = Convert.ToDecimal(r["avg_packaging"]),
                avgDelivery = Convert.ToDecimal(r["avg_delivery"]),
                avgSeller = Convert.ToDecimal(r["avg_seller"]),
                star5 = Convert.ToInt32(r["star_5"]),
                star4 = Convert.ToInt32(r["star_4"]),
                star3 = Convert.ToInt32(r["star_3"]),
                star2 = Convert.ToInt32(r["star_2"]),
                star1 = Convert.ToInt32(r["star_1"])
            }));
        }
    }
}
