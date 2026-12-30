-- ============================================================================
-- ARPPB: AgriConnect POS Billing System — Schema & Stored Procedures
-- File:   Backend/DatabaseScripts/PosBillingSetup.sql
-- Target: MariaDB 12.3.4-MariaDB-log / MySQL 8.0+
-- Date:   2026-12-30
--
-- DESIGN:
--   - Reuses existing `vendor_finished_products` as the SINGLE inventory source.
--     Zero duplicate POS stock tables.
--   - Reuses existing `Users`, `Vendors`, `vendor_profiles`, and
--     `vendor_bank_accounts` for identity, branding, and UPI/bank config.
--   - Strict explicit authorization via `pos_user_permissions` (or direct
--     `Vendors.UserId` ownership). Ordinary Customers get NO automatic access.
--   - Concurrency-safe invoice numbering (`POS-000001`, ...), idempotency keys,
--     atomic stock deduction, stock movement audit ledger, sales returns,
--     and payment attempt verification history.
--   - Safe to re-run (idempotent CREATE TABLE IF NOT EXISTS / DROP+CREATE SP).
--   - Zero DEFINER clauses, explicit utf8mb4_unicode_ci collation.
--   - DO NOT execute against production without explicit operator approval.
--
-- ROLLBACK (manual only — drops ONLY new POS tables & procedures):
--   DROP PROCEDURE IF EXISTS `sp_pos_session_get`;
--   DROP PROCEDURE IF EXISTS `sp_pos_stores_get`;
--   DROP PROCEDURE IF EXISTS `sp_pos_categories_get`;
--   DROP PROCEDURE IF EXISTS `sp_pos_products_get`;
--   DROP PROCEDURE IF EXISTS `sp_pos_product_by_barcode_get`;
--   DROP PROCEDURE IF EXISTS `sp_pos_customers_search`;
--   DROP PROCEDURE IF EXISTS `sp_pos_customer_create`;
--   DROP PROCEDURE IF EXISTS `sp_pos_orders_get`;
--   DROP PROCEDURE IF EXISTS `sp_pos_dashboard_get`;
--   DROP PROCEDURE IF EXISTS `sp_pos_returns_get`;
-- ============================================================================

CREATE TABLE IF NOT EXISTS `pos_stores` (
    `id` BIGINT NOT NULL AUTO_INCREMENT,
    `vendor_id` BIGINT NOT NULL,
    `store_code` VARCHAR(40) NOT NULL,
    `store_name` VARCHAR(200) NOT NULL,
    `address` VARCHAR(500) NULL,
    `phone` VARCHAR(20) NULL,
    `gstin` VARCHAR(20) NULL,
    `is_default` TINYINT(1) NOT NULL DEFAULT 0,
    `is_active` TINYINT(1) NOT NULL DEFAULT 1,
    `created_at` DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
    `updated_at` DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6) ON UPDATE CURRENT_TIMESTAMP(6),
    PRIMARY KEY (`id`),
    UNIQUE KEY `UQ_pos_stores_vendor_code` (`vendor_id`, `store_code`),
    KEY `IX_pos_stores_vendor` (`vendor_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS `pos_user_permissions` (
    `id` BIGINT NOT NULL AUTO_INCREMENT,
    `user_id` BIGINT NOT NULL,
    `vendor_id` BIGINT NOT NULL,
    `store_id` BIGINT NULL,
    `pos_role` VARCHAR(30) NOT NULL DEFAULT 'Cashier',
    `is_active` TINYINT(1) NOT NULL DEFAULT 1,
    `granted_by_user_id` BIGINT NULL,
    `created_at` DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
    `updated_at` DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6) ON UPDATE CURRENT_TIMESTAMP(6),
    PRIMARY KEY (`id`),
    UNIQUE KEY `UQ_pos_perm_user_vendor_store` (`user_id`, `vendor_id`, `store_id`),
    KEY `IX_pos_perm_user` (`user_id`),
    KEY `IX_pos_perm_vendor` (`vendor_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS `pos_product_barcodes` (
    `id` BIGINT NOT NULL AUTO_INCREMENT,
    `vendor_id` BIGINT NOT NULL,
    `product_id` BIGINT NOT NULL,
    `barcode` VARCHAR(100) NOT NULL,
    `barcode_format` VARCHAR(30) NULL,
    `is_primary` TINYINT(1) NOT NULL DEFAULT 1,
    `created_at` DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
    PRIMARY KEY (`id`),
    UNIQUE KEY `UQ_pos_barcode_vendor_code` (`vendor_id`, `barcode`),
    KEY `IX_pos_barcode_product` (`product_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS `pos_invoice_sequences` (
    `vendor_id` BIGINT NOT NULL,
    `next_seq` BIGINT NOT NULL DEFAULT 1,
    `updated_at` DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6) ON UPDATE CURRENT_TIMESTAMP(6),
    PRIMARY KEY (`vendor_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS `pos_customers` (
    `id` BIGINT NOT NULL AUTO_INCREMENT,
    `vendor_id` BIGINT NOT NULL,
    `linked_user_id` BIGINT NULL,
    `customer_name` VARCHAR(150) NOT NULL,
    `mobile` VARCHAR(20) NOT NULL,
    `email` VARCHAR(150) NULL,
    `address` VARCHAR(500) NULL,
    `gstin` VARCHAR(20) NULL,
    `is_walk_in` TINYINT(1) NOT NULL DEFAULT 1,
    `created_at` DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
    `updated_at` DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6) ON UPDATE CURRENT_TIMESTAMP(6),
    PRIMARY KEY (`id`),
    KEY `IX_pos_customers_vendor_mobile` (`vendor_id`, `mobile`),
    KEY `IX_pos_customers_linked_user` (`linked_user_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS `pos_orders` (
    `id` BIGINT NOT NULL AUTO_INCREMENT,
    `vendor_id` BIGINT NOT NULL,
    `store_id` BIGINT NULL,
    `cashier_user_id` BIGINT NOT NULL,
    `pos_customer_id` BIGINT NULL,
    `customer_user_id` BIGINT NULL,
    `customer_name` VARCHAR(150) NOT NULL DEFAULT 'Walk-in Customer',
    `customer_mobile` VARCHAR(20) NULL,
    `invoice_number` VARCHAR(40) NOT NULL,
    `order_source` VARCHAR(20) NOT NULL DEFAULT 'POS',
    `idempotency_key` VARCHAR(100) NULL,
    `subtotal` DECIMAL(14,2) NOT NULL DEFAULT 0.00,
    `discount_amount` DECIMAL(14,2) NOT NULL DEFAULT 0.00,
    `tax_amount` DECIMAL(14,2) NOT NULL DEFAULT 0.00,
    `additional_charges` DECIMAL(14,2) NOT NULL DEFAULT 0.00,
    `grand_total` DECIMAL(14,2) NOT NULL DEFAULT 0.00,
    `verified_paid_amount` DECIMAL(14,2) NOT NULL DEFAULT 0.00,
    `pending_verification_amount` DECIMAL(14,2) NOT NULL DEFAULT 0.00,
    `remaining_balance` DECIMAL(14,2) NOT NULL DEFAULT 0.00,
    `payment_status` VARCHAR(30) NOT NULL DEFAULT 'Pending',
    `order_status` VARCHAR(30) NOT NULL DEFAULT 'Completed',
    `notes` VARCHAR(500) NULL,
    `created_at` DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
    `updated_at` DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6) ON UPDATE CURRENT_TIMESTAMP(6),
    PRIMARY KEY (`id`),
    UNIQUE KEY `UQ_pos_orders_vendor_invoice` (`vendor_id`, `invoice_number`),
    UNIQUE KEY `UQ_pos_orders_vendor_idemp` (`vendor_id`, `idempotency_key`),
    KEY `IX_pos_orders_vendor_created` (`vendor_id`, `created_at`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS `pos_order_items` (
    `id` BIGINT NOT NULL AUTO_INCREMENT,
    `pos_order_id` BIGINT NOT NULL,
    `product_id` BIGINT NOT NULL,
    `product_code` VARCHAR(50) NOT NULL,
    `product_name` VARCHAR(150) NOT NULL,
    `category` VARCHAR(100) NULL,
    `unit` VARCHAR(20) NOT NULL,
    `quantity` DECIMAL(12,3) NOT NULL,
    `returned_quantity` DECIMAL(12,3) NOT NULL DEFAULT 0.000,
    `unit_price` DECIMAL(14,2) NOT NULL,
    `discount_amount` DECIMAL(14,2) NOT NULL DEFAULT 0.00,
    `tax_rate` DECIMAL(5,2) NOT NULL DEFAULT 0.00,
    `tax_amount` DECIMAL(14,2) NOT NULL DEFAULT 0.00,
    `line_total` DECIMAL(14,2) NOT NULL,
    `created_at` DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
    PRIMARY KEY (`id`),
    KEY `IX_pos_order_items_order` (`pos_order_id`),
    KEY `IX_pos_order_items_product` (`product_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS `pos_payments` (
    `id` BIGINT NOT NULL AUTO_INCREMENT,
    `pos_order_id` BIGINT NOT NULL,
    `vendor_id` BIGINT NOT NULL,
    `payment_method` VARCHAR(30) NOT NULL,
    `amount` DECIMAL(14,2) NOT NULL,
    `received_amount` DECIMAL(14,2) NOT NULL DEFAULT 0.00,
    `change_amount` DECIMAL(14,2) NOT NULL DEFAULT 0.00,
    `transaction_reference` VARCHAR(128) NULL,
    `verification_status` VARCHAR(30) NOT NULL DEFAULT 'Pending',
    `rejection_reason` VARCHAR(500) NULL,
    `recorded_by_user_id` BIGINT NOT NULL,
    `verified_by_user_id` BIGINT NULL,
    `verified_at` DATETIME(6) NULL,
    `idempotency_key` VARCHAR(100) NULL,
    `created_at` DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
    PRIMARY KEY (`id`),
    UNIQUE KEY `UQ_pos_payments_vendor_ref` (`vendor_id`, `transaction_reference`),
    KEY `IX_pos_payments_order` (`pos_order_id`),
    KEY `IX_pos_payments_vendor_status` (`vendor_id`, `verification_status`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS `pos_stock_movements` (
    `id` BIGINT NOT NULL AUTO_INCREMENT,
    `vendor_id` BIGINT NOT NULL,
    `product_id` BIGINT NOT NULL,
    `movement_type` VARCHAR(40) NOT NULL,
    `quantity_delta` DECIMAL(12,3) NOT NULL,
    `stock_before` DECIMAL(12,3) NOT NULL,
    `stock_after` DECIMAL(12,3) NOT NULL,
    `reference_type` VARCHAR(40) NULL,
    `reference_id` VARCHAR(64) NULL,
    `performed_by_user_id` BIGINT NOT NULL,
    `notes` VARCHAR(300) NULL,
    `created_at` DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
    PRIMARY KEY (`id`),
    KEY `IX_pos_stock_mov_vendor_prod` (`vendor_id`, `product_id`, `created_at`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS `pos_sales_returns` (
    `id` BIGINT NOT NULL AUTO_INCREMENT,
    `vendor_id` BIGINT NOT NULL,
    `pos_order_id` BIGINT NOT NULL,
    `invoice_number` VARCHAR(40) NOT NULL,
    `return_number` VARCHAR(40) NOT NULL,
    `total_refund_amount` DECIMAL(14,2) NOT NULL,
    `refund_status` VARCHAR(30) NOT NULL DEFAULT 'Processed',
    `reason` VARCHAR(500) NOT NULL,
    `processed_by_user_id` BIGINT NOT NULL,
    `created_at` DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
    PRIMARY KEY (`id`),
    UNIQUE KEY `UQ_pos_returns_vendor_num` (`vendor_id`, `return_number`),
    KEY `IX_pos_returns_order` (`pos_order_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS `pos_sales_return_items` (
    `id` BIGINT NOT NULL AUTO_INCREMENT,
    `return_id` BIGINT NOT NULL,
    `pos_order_item_id` BIGINT NOT NULL,
    `product_id` BIGINT NOT NULL,
    `quantity_returned` DECIMAL(12,3) NOT NULL,
    `refund_amount` DECIMAL(14,2) NOT NULL,
    `restored_to_stock` TINYINT(1) NOT NULL DEFAULT 1,
    `created_at` DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
    PRIMARY KEY (`id`),
    KEY `IX_pos_return_items_return` (`return_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS `pos_audit_logs` (
    `id` BIGINT NOT NULL AUTO_INCREMENT,
    `vendor_id` BIGINT NOT NULL,
    `user_id` BIGINT NOT NULL,
    `action` VARCHAR(80) NOT NULL,
    `entity_type` VARCHAR(60) NULL,
    `entity_id` VARCHAR(64) NULL,
    `details` VARCHAR(1000) NULL,
    `created_at` DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
    PRIMARY KEY (`id`),
    KEY `IX_pos_audit_vendor_created` (`vendor_id`, `created_at`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

DELIMITER $$

-- 1. Resolve authorized POS session (Vendor owner OR explicit pos_user_permissions)
DROP PROCEDURE IF EXISTS `sp_pos_session_get`$$
CREATE PROCEDURE `sp_pos_session_get`(IN p_user_id BIGINT)
BEGIN
    SELECT
        v.`Id` AS `vendor_id`,
        COALESCE(vp.`business_name`, u.`FullName`) COLLATE utf8mb4_unicode_ci AS `business_name`,
        vp.`gstin` COLLATE utf8mb4_unicode_ci AS `gstin`,
        vp.`business_address` COLLATE utf8mb4_unicode_ci AS `business_address`,
        vp.`mobile` COLLATE utf8mb4_unicode_ci AS `phone`,
        'Owner' AS `pos_role`,
        CAST(NULL AS SIGNED) AS `store_id`
      FROM `Vendors` v
      INNER JOIN `Users` u ON u.`Id` = v.`UserId`
      LEFT JOIN `vendor_profiles` vp ON vp.`vendor_id` = v.`Id`
     WHERE v.`UserId` = p_user_id
       AND u.`IsActive` = 1

    UNION ALL

    SELECT
        p.`vendor_id`,
        COALESCE(vp.`business_name`, CONCAT('Store #', p.`vendor_id`)) COLLATE utf8mb4_unicode_ci AS `business_name`,
        vp.`gstin` COLLATE utf8mb4_unicode_ci AS `gstin`,
        vp.`business_address` COLLATE utf8mb4_unicode_ci AS `business_address`,
        vp.`mobile` COLLATE utf8mb4_unicode_ci AS `phone`,
        p.`pos_role` COLLATE utf8mb4_unicode_ci AS `pos_role`,
        p.`store_id`
      FROM `pos_user_permissions` p
      LEFT JOIN `vendor_profiles` vp ON vp.`vendor_id` = p.`vendor_id`
     WHERE p.`user_id` = p_user_id
       AND p.`is_active` = 1
     LIMIT 1;
END$$

-- 2. Stores for an authorized vendor
DROP PROCEDURE IF EXISTS `sp_pos_stores_get`$$
CREATE PROCEDURE `sp_pos_stores_get`(IN p_vendor_id BIGINT)
BEGIN
    SELECT `id`, `vendor_id`, `store_code`, `store_name`, `address`, `phone`, `gstin`, `is_default`, `is_active`
      FROM `pos_stores`
     WHERE `vendor_id` = p_vendor_id
       AND `is_active` = 1
     ORDER BY `is_default` DESC, `id` ASC;
END$$

-- 3. Categories from shared vendor_finished_products
DROP PROCEDURE IF EXISTS `sp_pos_categories_get`$$
CREATE PROCEDURE `sp_pos_categories_get`(IN p_vendor_id BIGINT)
BEGIN
    SELECT `Category` AS `category`, COUNT(*) AS `product_count`
      FROM `vendor_finished_products`
     WHERE `VendorId` = p_vendor_id
       AND LOWER(TRIM(COALESCE(`Status`, ''))) = 'active'
     GROUP BY `Category`
     ORDER BY `Category` ASC;
END$$

-- 4. Paginated POS product catalog from shared vendor_finished_products
DROP PROCEDURE IF EXISTS `sp_pos_products_get`$$
CREATE PROCEDURE `sp_pos_products_get`(
    IN p_vendor_id BIGINT,
    IN p_search VARCHAR(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_category VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_page INT,
    IN p_page_size INT
)
BEGIN
    DECLARE v_search VARCHAR(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULLIF(LOWER(TRIM(COALESCE(p_search, ''))), '');
    DECLARE v_cat VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULLIF(LOWER(TRIM(COALESCE(p_category, ''))), '');
    DECLARE v_page INT DEFAULT GREATEST(1, COALESCE(p_page, 1));
    DECLARE v_size INT DEFAULT LEAST(100, GREATEST(1, COALESCE(p_page_size, 20)));
    DECLARE v_offset INT DEFAULT (v_page - 1) * v_size;

    SELECT COUNT(*) AS `total_count`
      FROM `vendor_finished_products` p
     WHERE p.`VendorId` = p_vendor_id
       AND LOWER(TRIM(COALESCE(p.`Status`, ''))) = 'active'
       AND (v_cat IS NULL OR LOWER(p.`Category`) COLLATE utf8mb4_unicode_ci = v_cat)
       AND (v_search IS NULL
            OR LOWER(p.`ProductName`) COLLATE utf8mb4_unicode_ci LIKE CONCAT('%', v_search, '%')
            OR LOWER(p.`ProductCode`) COLLATE utf8mb4_unicode_ci LIKE CONCAT('%', v_search, '%')
            OR LOWER(p.`BrandName`) COLLATE utf8mb4_unicode_ci LIKE CONCAT('%', v_search, '%'));

    SELECT
        p.`Id` AS `id`,
        p.`ProductCode` AS `sku`,
        p.`ProductName` AS `name`,
        p.`Category` AS `category`,
        p.`BrandName` AS `brand_name`,
        p.`Unit` AS `unit`,
        p.`AvailableQuantity` AS `available_stock`,
        p.`SoldQuantity` AS `sold_quantity`,
        p.`SellingPrice` AS `selling_price`,
        p.`ImageUrl` AS `image_url`,
        p.`Status` AS `status`,
        (SELECT b.`barcode` FROM `pos_product_barcodes` b WHERE b.`vendor_id` = p_vendor_id AND b.`product_id` = p.`Id` ORDER BY b.`is_primary` DESC, b.`id` ASC LIMIT 1) AS `barcode`
      FROM `vendor_finished_products` p
     WHERE p.`VendorId` = p_vendor_id
       AND LOWER(TRIM(COALESCE(p.`Status`, ''))) = 'active'
       AND (v_cat IS NULL OR LOWER(p.`Category`) COLLATE utf8mb4_unicode_ci = v_cat)
       AND (v_search IS NULL
            OR LOWER(p.`ProductName`) COLLATE utf8mb4_unicode_ci LIKE CONCAT('%', v_search, '%')
            OR LOWER(p.`ProductCode`) COLLATE utf8mb4_unicode_ci LIKE CONCAT('%', v_search, '%')
            OR LOWER(p.`BrandName`) COLLATE utf8mb4_unicode_ci LIKE CONCAT('%', v_search, '%'))
     ORDER BY p.`AvailableQuantity` DESC, p.`ProductName` ASC
     LIMIT v_size OFFSET v_offset;
END$$

-- 5. Barcode / SKU lookup strictly isolated to p_vendor_id
DROP PROCEDURE IF EXISTS `sp_pos_product_by_barcode_get`$$
CREATE PROCEDURE `sp_pos_product_by_barcode_get`(
    IN p_vendor_id BIGINT,
    IN p_barcode VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
)
BEGIN
    DECLARE v_code VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT LOWER(TRIM(COALESCE(p_barcode, '')));

    SELECT
        p.`Id` AS `id`,
        p.`ProductCode` AS `sku`,
        p.`ProductName` AS `name`,
        p.`Category` AS `category`,
        p.`BrandName` AS `brand_name`,
        p.`Unit` AS `unit`,
        p.`AvailableQuantity` AS `available_stock`,
        p.`SellingPrice` AS `selling_price`,
        p.`ImageUrl` AS `image_url`,
        p.`Status` AS `status`,
        COALESCE(b.`barcode`, p.`ProductCode`) AS `barcode`
      FROM `vendor_finished_products` p
      LEFT JOIN `pos_product_barcodes` b
             ON b.`vendor_id` = p_vendor_id
            AND b.`product_id` = p.`Id`
            AND LOWER(TRIM(b.`barcode`)) COLLATE utf8mb4_unicode_ci = v_code
     WHERE p.`VendorId` = p_vendor_id
       AND LOWER(TRIM(COALESCE(p.`Status`, ''))) = 'active'
       AND (b.`id` IS NOT NULL OR LOWER(TRIM(p.`ProductCode`)) COLLATE utf8mb4_unicode_ci = v_code)
     LIMIT 1;
END$$

-- 6. Walk-in customer search
DROP PROCEDURE IF EXISTS `sp_pos_customers_search`$$
CREATE PROCEDURE `sp_pos_customers_search`(
    IN p_vendor_id BIGINT,
    IN p_search VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
)
BEGIN
    DECLARE v_q VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULLIF(LOWER(TRIM(COALESCE(p_search, ''))), '');
    SELECT `id`, `vendor_id`, `linked_user_id`, `customer_name`, `mobile`, `email`, `address`, `gstin`, `is_walk_in`, `created_at`
      FROM `pos_customers`
     WHERE `vendor_id` = p_vendor_id
       AND (v_q IS NULL
            OR LOWER(`customer_name`) COLLATE utf8mb4_unicode_ci LIKE CONCAT('%', v_q, '%')
            OR LOWER(`mobile`) COLLATE utf8mb4_unicode_ci LIKE CONCAT('%', v_q, '%'))
     ORDER BY `updated_at` DESC, `id` DESC
     LIMIT 50;
END$$

-- 7. POS Orders listing
DROP PROCEDURE IF EXISTS `sp_pos_orders_get`$$
CREATE PROCEDURE `sp_pos_orders_get`(
    IN p_vendor_id BIGINT,
    IN p_search VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_page INT,
    IN p_page_size INT
)
BEGIN
    DECLARE v_q VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULLIF(LOWER(TRIM(COALESCE(p_search, ''))), '');
    DECLARE v_page INT DEFAULT GREATEST(1, COALESCE(p_page, 1));
    DECLARE v_size INT DEFAULT LEAST(100, GREATEST(1, COALESCE(p_page_size, 20)));
    DECLARE v_offset INT DEFAULT (v_page - 1) * v_size;

    SELECT COUNT(*) AS `total_count`
      FROM `pos_orders` o
     WHERE o.`vendor_id` = p_vendor_id
       AND (v_q IS NULL
            OR LOWER(o.`invoice_number`) COLLATE utf8mb4_unicode_ci LIKE CONCAT('%', v_q, '%')
            OR LOWER(o.`customer_name`) COLLATE utf8mb4_unicode_ci LIKE CONCAT('%', v_q, '%')
            OR LOWER(COALESCE(o.`customer_mobile`, '')) COLLATE utf8mb4_unicode_ci LIKE CONCAT('%', v_q, '%'));

    SELECT `id`, `invoice_number`, `order_source`, `customer_name`, `customer_mobile`,
           `subtotal`, `discount_amount`, `tax_amount`, `additional_charges`, `grand_total`,
           `verified_paid_amount`, `pending_verification_amount`, `remaining_balance`,
           `payment_status`, `order_status`, `cashier_user_id`, `created_at`
      FROM `pos_orders` o
     WHERE o.`vendor_id` = p_vendor_id
       AND (v_q IS NULL
            OR LOWER(o.`invoice_number`) COLLATE utf8mb4_unicode_ci LIKE CONCAT('%', v_q, '%')
            OR LOWER(o.`customer_name`) COLLATE utf8mb4_unicode_ci LIKE CONCAT('%', v_q, '%')
            OR LOWER(COALESCE(o.`customer_mobile`, '')) COLLATE utf8mb4_unicode_ci LIKE CONCAT('%', v_q, '%'))
     ORDER BY o.`created_at` DESC, o.`id` DESC
     LIMIT v_size OFFSET v_offset;
END$$

-- 8. POS Dashboard KPIs
DROP PROCEDURE IF EXISTS `sp_pos_dashboard_get`$$
CREATE PROCEDURE `sp_pos_dashboard_get`(
    IN p_vendor_id BIGINT,
    IN p_today DATE
)
BEGIN
    SELECT
        COALESCE(SUM(CASE WHEN DATE(`created_at`) = p_today THEN `grand_total` ELSE 0 END), 0.00) AS `today_pos_sales`,
        COUNT(CASE WHEN DATE(`created_at`) = p_today THEN 1 END) AS `today_orders`,
        COUNT(*) AS `total_orders`,
        COALESCE(SUM(CASE WHEN `payment_status` IN ('Pending', 'Pending Verification', 'Partially Paid') THEN `remaining_balance` ELSE 0 END), 0.00) AS `pending_amount`,
        (SELECT COUNT(*) FROM `vendor_finished_products` p WHERE p.`VendorId` = p_vendor_id AND p.`AvailableQuantity` > 0 AND p.`AvailableQuantity` <= 20) AS `low_stock_count`,
        (SELECT COUNT(*) FROM `vendor_finished_products` p WHERE p.`VendorId` = p_vendor_id AND p.`AvailableQuantity` <= 0) AS `out_of_stock_count`
      FROM `pos_orders`
     WHERE `vendor_id` = p_vendor_id
       AND LOWER(`order_status`) <> 'cancelled';

    SELECT
        LOWER(`payment_method`) AS `method`,
        COALESCE(SUM(CASE WHEN `verification_status` = 'Verified' THEN `amount` ELSE 0 END), 0.00) AS `verified_total`
      FROM `pos_payments`
     WHERE `vendor_id` = p_vendor_id
       AND DATE(`created_at`) = p_today
     GROUP BY LOWER(`payment_method`);
END$$

-- 9. POS Sales Returns list
DROP PROCEDURE IF EXISTS `sp_pos_returns_get`$$
CREATE PROCEDURE `sp_pos_returns_get`(IN p_vendor_id BIGINT)
BEGIN
    SELECT `id`, `pos_order_id`, `invoice_number`, `return_number`, `total_refund_amount`, `refund_status`, `reason`, `processed_by_user_id`, `created_at`
      FROM `pos_sales_returns`
     WHERE `vendor_id` = p_vendor_id
     ORDER BY `created_at` DESC, `id` DESC
     LIMIT 100;
END$$

DELIMITER ;
