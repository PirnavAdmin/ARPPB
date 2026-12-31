-- ============================================================================
-- ARPPB (AgriConnect) — Seller Ratings & Reviews (Farmer, Vendor, Middleman)
-- File:   Backend/DatabaseScripts/SellerRatingsReviewsSetup.sql
-- Target: u819242402_arppb (MariaDB 12.3+ / MySQL 8.0+)
-- Safe to re-run (idempotent). Zero DEFINER clauses.
-- ============================================================================

CREATE TABLE IF NOT EXISTS `seller_review_replies` (
    `id` BIGINT NOT NULL AUTO_INCREMENT,
    `review_id` BIGINT NOT NULL,
    `seller_type` VARCHAR(20) NOT NULL,
    `seller_user_id` BIGINT NOT NULL,
    `reply_text` VARCHAR(1000) NOT NULL,
    `is_deleted` TINYINT(1) NOT NULL DEFAULT 0,
    `created_at` DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
    `updated_at` DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6) ON UPDATE CURRENT_TIMESTAMP(6),
    PRIMARY KEY (`id`),
    UNIQUE KEY `UQ_srr_review_seller` (`review_id`, `seller_type`, `seller_user_id`),
    KEY `IX_srr_seller` (`seller_type`, `seller_user_id`, `is_deleted`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;
