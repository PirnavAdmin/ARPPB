-- ============================================================================
-- ARPPB (AgriConnect) — Customer Portal Ratings & Reviews Setup
-- File:   Backend/DatabaseScripts/CustomerRatingsReviewsSetup.sql
-- Target: u819242402_arppb (MariaDB 12.3+ / MySQL 8.0+)
-- Safe to re-run (idempotent). Zero DEFINER clauses. Zero destructive DDL.
-- ============================================================================

CREATE TABLE IF NOT EXISTS `customer_product_reviews` (
    `id` BIGINT NOT NULL AUTO_INCREMENT,
    `customer_user_id` BIGINT NOT NULL,
    `order_source` VARCHAR(20) NOT NULL DEFAULT 'Vendor', -- Farmer | Middleman | Vendor
    `order_id` VARCHAR(80) NOT NULL,
    `order_item_id` VARCHAR(80) NOT NULL,
    `product_id` BIGINT NULL,
    `seller_id` BIGINT NULL,
    `seller_type` VARCHAR(20) NOT NULL DEFAULT 'Vendor',
    `overall_rating` TINYINT NOT NULL,
    `freshness_rating` TINYINT NULL,
    `packaging_rating` TINYINT NULL,
    `delivery_rating` TINYINT NULL,
    `seller_rating` TINYINT NULL,
    `review_text` VARCHAR(1000) NULL,
    `status` VARCHAR(20) NOT NULL DEFAULT 'Active',
    `is_deleted` TINYINT(1) NOT NULL DEFAULT 0,
    `created_at` DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
    `updated_at` DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6) ON UPDATE CURRENT_TIMESTAMP(6),
    PRIMARY KEY (`id`),
    KEY `IX_cpr_product_seller` (`product_id`, `seller_type`, `seller_id`, `is_deleted`),
    KEY `IX_cpr_customer` (`customer_user_id`, `is_deleted`, `created_at`),
    KEY `IX_cpr_order_item` (`order_source`, `order_id`, `order_item_id`, `is_deleted`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS `customer_review_images` (
    `id` BIGINT NOT NULL AUTO_INCREMENT,
    `review_id` BIGINT NOT NULL,
    `image_path` VARCHAR(500) NOT NULL,
    `display_order` INT NOT NULL DEFAULT 0,
    `created_at` DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
    PRIMARY KEY (`id`),
    KEY `IX_cri_review` (`review_id`),
    CONSTRAINT `FK_cri_review` FOREIGN KEY (`review_id`) REFERENCES `customer_product_reviews` (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS `customer_review_helpful_votes` (
    `id` BIGINT NOT NULL AUTO_INCREMENT,
    `review_id` BIGINT NOT NULL,
    `customer_user_id` BIGINT NOT NULL,
    `created_at` DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
    PRIMARY KEY (`id`),
    UNIQUE KEY `UQ_crhv_review_user` (`review_id`, `customer_user_id`),
    CONSTRAINT `FK_crhv_review` FOREIGN KEY (`review_id`) REFERENCES `customer_product_reviews` (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

DELIMITER $$

DROP PROCEDURE IF EXISTS `sp_customer_review_create`$$
CREATE PROCEDURE `sp_customer_review_create`(
    IN p_customer_user_id BIGINT,
    IN p_order_source VARCHAR(20),
    IN p_order_id VARCHAR(80),
    IN p_order_item_id VARCHAR(80),
    IN p_product_id BIGINT,
    IN p_seller_id BIGINT,
    IN p_seller_type VARCHAR(20),
    IN p_overall_rating TINYINT,
    IN p_freshness_rating TINYINT,
    IN p_packaging_rating TINYINT,
    IN p_delivery_rating TINYINT,
    IN p_seller_rating TINYINT,
    IN p_review_text VARCHAR(1000)
)
BEGIN
    DECLARE v_existing BIGINT DEFAULT 0;
    SELECT COUNT(*) INTO v_existing
      FROM `customer_product_reviews`
     WHERE `customer_user_id` = p_customer_user_id
       AND `order_source` = p_order_source
       AND `order_id` = p_order_id
       AND `order_item_id` = p_order_item_id
       AND `is_deleted` = 0;

    IF v_existing > 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'DUPLICATE_REVIEW';
    END IF;

    INSERT INTO `customer_product_reviews` (
        `customer_user_id`, `order_source`, `order_id`, `order_item_id`,
        `product_id`, `seller_id`, `seller_type`,
        `overall_rating`, `freshness_rating`, `packaging_rating`, `delivery_rating`, `seller_rating`,
        `review_text`, `status`, `is_deleted`
    ) VALUES (
        p_customer_user_id, p_order_source, p_order_id, p_order_item_id,
        p_product_id, p_seller_id, p_seller_type,
        p_overall_rating, p_freshness_rating, p_packaging_rating, p_delivery_rating, p_seller_rating,
        p_review_text, 'Active', 0
    );

    SELECT LAST_INSERT_ID() AS `id`;
END$$

DROP PROCEDURE IF EXISTS `sp_customer_product_rating_summary_get`$$
CREATE PROCEDURE `sp_customer_product_rating_summary_get`(
    IN p_product_id BIGINT,
    IN p_seller_type VARCHAR(20),
    IN p_seller_id BIGINT
)
BEGIN
    SELECT
        COUNT(*) AS `total_reviews`,
        COALESCE(ROUND(AVG(`overall_rating`), 2), 0) AS `average_rating`,
        COALESCE(ROUND(AVG(`freshness_rating`), 2), 0) AS `avg_freshness`,
        COALESCE(ROUND(AVG(`packaging_rating`), 2), 0) AS `avg_packaging`,
        COALESCE(ROUND(AVG(`delivery_rating`), 2), 0) AS `avg_delivery`,
        COALESCE(ROUND(AVG(`seller_rating`), 2), 0) AS `avg_seller`,
        COALESCE(SUM(CASE WHEN `overall_rating` = 5 THEN 1 ELSE 0 END), 0) AS `star_5`,
        COALESCE(SUM(CASE WHEN `overall_rating` = 4 THEN 1 ELSE 0 END), 0) AS `star_4`,
        COALESCE(SUM(CASE WHEN `overall_rating` = 3 THEN 1 ELSE 0 END), 0) AS `star_3`,
        COALESCE(SUM(CASE WHEN `overall_rating` = 2 THEN 1 ELSE 0 END), 0) AS `star_2`,
        COALESCE(SUM(CASE WHEN `overall_rating` = 1 THEN 1 ELSE 0 END), 0) AS `star_1`
      FROM `customer_product_reviews`
     WHERE `product_id` = p_product_id
       AND `seller_type` = p_seller_type
       AND (`seller_id` = p_seller_id OR p_seller_id IS NULL)
       AND `is_deleted` = 0
       AND `status` = 'Active';
END$$

DROP PROCEDURE IF EXISTS `sp_customer_review_delete`$$
CREATE PROCEDURE `sp_customer_review_delete`(
    IN p_review_id BIGINT,
    IN p_customer_user_id BIGINT
)
BEGIN
    UPDATE `customer_product_reviews`
       SET `is_deleted` = 1, `status` = 'Deleted', `updated_at` = UTC_TIMESTAMP(6)
     WHERE `id` = p_review_id
       AND `customer_user_id` = p_customer_user_id
       AND `is_deleted` = 0;
    SELECT ROW_COUNT() AS `affected`;
END$$

DELIMITER ;
