-- ============================================================================
-- ARPPB: AgriConnect POS — Independent Customer-Owned Store Upgrade
-- File:   Backend/DatabaseScripts/PosIndependentStoreUpgrade.sql
-- Target: MariaDB 12.3+ / MySQL 8.0+
-- Date:   2026-12-30
--
-- DESIGN:
--   - Extends existing `pos_stores` to support independent Customer-owned
--     stores alongside existing Vendor-owned stores.
--   - Zero destructive operations (no DROP TABLE, TRUNCATE, DELETE, DEFINER).
--   - Safe to re-run (idempotent).
--   - DO NOT execute against production without explicit operator approval.
-- ============================================================================

-- 1. Independent store settings (currency, invoice prefix, receipt size, tax, payment config)
CREATE TABLE IF NOT EXISTS `pos_store_settings` (
    `id` BIGINT NOT NULL AUTO_INCREMENT,
    `store_id` BIGINT NOT NULL,
    `currency` VARCHAR(10) NOT NULL DEFAULT 'INR',
    `invoice_prefix` VARCHAR(20) NOT NULL DEFAULT 'POS',
    `receipt_size` VARCHAR(10) NOT NULL DEFAULT '80mm',
    `tax_mode` VARCHAR(20) NOT NULL DEFAULT 'Inclusive',
    `default_tax_rate` DECIMAL(5,2) NOT NULL DEFAULT 0.00,
    `default_discount` DECIMAL(10,2) NOT NULL DEFAULT 0.00,
    `low_stock_threshold` DECIMAL(12,3) NOT NULL DEFAULT 10.000,
    `receipt_footer` VARCHAR(500) NULL DEFAULT 'Thank you for shopping with us!',
    `enable_cash` TINYINT(1) NOT NULL DEFAULT 1,
    `enable_upi` TINYINT(1) NOT NULL DEFAULT 0,
    `enable_card` TINYINT(1) NOT NULL DEFAULT 0,
    `upi_id` VARCHAR(120) NULL,
    `account_holder_name` VARCHAR(150) NULL,
    `bank_name` VARCHAR(150) NULL,
    `account_number` VARCHAR(64) NULL,
    `ifsc_code` VARCHAR(20) NULL,
    `updated_at` DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6) ON UPDATE CURRENT_TIMESTAMP(6),
    PRIMARY KEY (`id`),
    UNIQUE KEY `UQ_pos_store_settings_store` (`store_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- 2. Billing counters per store (Counter 01 created automatically on onboarding)
CREATE TABLE IF NOT EXISTS `pos_counters` (
    `id` BIGINT NOT NULL AUTO_INCREMENT,
    `store_id` BIGINT NOT NULL,
    `counter_code` VARCHAR(30) NOT NULL,
    `counter_name` VARCHAR(100) NOT NULL,
    `is_active` TINYINT(1) NOT NULL DEFAULT 1,
    `created_at` DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
    PRIMARY KEY (`id`),
    UNIQUE KEY `UQ_pos_counters_store_code` (`store_id`, `counter_code`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- 3. Idempotent ARPPB purchase-to-POS inventory imports
CREATE TABLE IF NOT EXISTS `pos_arppb_purchase_imports` (
    `id` BIGINT NOT NULL AUTO_INCREMENT,
    `store_id` BIGINT NOT NULL,
    `owner_user_id` BIGINT NOT NULL,
    `source_order_id` VARCHAR(80) NOT NULL,
    `source_order_item_id` VARCHAR(80) NOT NULL,
    `seller_type` VARCHAR(30) NOT NULL,
    `product_name` VARCHAR(200) NOT NULL,
    `imported_quantity` DECIMAL(14,3) NOT NULL,
    `unit` VARCHAR(30) NOT NULL DEFAULT 'Kg',
    `purchase_price` DECIMAL(14,2) NOT NULL DEFAULT 0.00,
    `selling_price` DECIMAL(14,2) NOT NULL DEFAULT 0.00,
    `barcode` VARCHAR(100) NULL,
    `imported_at` DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
    PRIMARY KEY (`id`),
    UNIQUE KEY `UQ_pos_arppb_import_idempotent` (`store_id`, `source_order_id`, `source_order_item_id`),
    KEY `IX_pos_arppb_import_owner` (`owner_user_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- 4. Store owner mapping table for independent Customer-owned stores
--    (keeps existing `pos_stores` schema untouched for zero-risk compatibility)
CREATE TABLE IF NOT EXISTS `pos_independent_stores` (
    `id` BIGINT NOT NULL AUTO_INCREMENT,
    `owner_user_id` BIGINT NOT NULL,
    `owner_type` VARCHAR(20) NOT NULL DEFAULT 'Customer',
    `store_code` VARCHAR(40) NOT NULL,
    `store_name` VARCHAR(200) NOT NULL,
    `business_name` VARCHAR(200) NULL,
    `owner_name` VARCHAR(150) NOT NULL,
    `business_type` VARCHAR(60) NOT NULL DEFAULT 'Retail Store',
    `mobile` VARCHAR(20) NOT NULL,
    `email` VARCHAR(150) NULL,
    `gstin` VARCHAR(20) NULL,
    `business_reg_no` VARCHAR(80) NULL,
    `address` VARCHAR(500) NULL,
    `city` VARCHAR(120) NULL,
    `district` VARCHAR(120) NULL,
    `state` VARCHAR(120) NULL,
    `pincode` VARCHAR(15) NULL,
    `country` VARCHAR(80) NOT NULL DEFAULT 'India',
    `is_active` TINYINT(1) NOT NULL DEFAULT 1,
    `created_at` DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
    `updated_at` DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6) ON UPDATE CURRENT_TIMESTAMP(6),
    PRIMARY KEY (`id`),
    UNIQUE KEY `UQ_pos_ind_store_code` (`store_code`),
    KEY `IX_pos_ind_store_owner` (`owner_user_id`, `is_active`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

DELIMITER $$

-- 5. Updated session resolver supporting Vendor owners, explicit permissions, AND Customer-owned independent stores
DROP PROCEDURE IF EXISTS `sp_pos_session_get`$$
CREATE PROCEDURE `sp_pos_session_get`(IN p_user_id BIGINT)
BEGIN
    -- Priority 1: Direct Vendor Owner
    SELECT
        v.`Id` AS `vendor_id`,
        COALESCE(vp.`business_name`, u.`FullName`) COLLATE utf8mb4_unicode_ci AS `business_name`,
        vp.`gstin` COLLATE utf8mb4_unicode_ci AS `gstin`,
        vp.`business_address` COLLATE utf8mb4_unicode_ci AS `business_address`,
        vp.`mobile` COLLATE utf8mb4_unicode_ci AS `phone`,
        'Owner' COLLATE utf8mb4_unicode_ci AS `pos_role`,
        CAST(NULL AS SIGNED) AS `store_id`
      FROM `Vendors` v
      INNER JOIN `Users` u ON u.`Id` = v.`UserId`
      LEFT JOIN `vendor_profiles` vp ON vp.`vendor_id` = v.`Id`
     WHERE v.`UserId` = p_user_id
       AND u.`IsActive` = 1

    UNION ALL

    -- Priority 2: Explicit Vendor Store Permission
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

    UNION ALL

    -- Priority 3: Customer-Owned Independent POS Store
    SELECT
        CAST(0 AS SIGNED) AS `vendor_id`,
        s.`store_name` COLLATE utf8mb4_unicode_ci AS `business_name`,
        s.`gstin` COLLATE utf8mb4_unicode_ci AS `gstin`,
        s.`address` COLLATE utf8mb4_unicode_ci AS `business_address`,
        s.`mobile` COLLATE utf8mb4_unicode_ci AS `phone`,
        'Owner' COLLATE utf8mb4_unicode_ci AS `pos_role`,
        s.`id` AS `store_id`
      FROM `pos_independent_stores` s
     WHERE s.`owner_user_id` = p_user_id
       AND s.`is_active` = 1
     LIMIT 1;
END$$

-- 6. Create an independent Customer-owned POS store atomically with default settings & Counter 01
DROP PROCEDURE IF EXISTS `sp_pos_independent_store_create`$$
CREATE PROCEDURE `sp_pos_independent_store_create`(
    IN p_owner_user_id BIGINT,
    IN p_store_code VARCHAR(40),
    IN p_store_name VARCHAR(200),
    IN p_business_name VARCHAR(200),
    IN p_owner_name VARCHAR(150),
    IN p_business_type VARCHAR(60),
    IN p_mobile VARCHAR(20),
    IN p_email VARCHAR(150),
    IN p_gstin VARCHAR(20),
    IN p_business_reg_no VARCHAR(80),
    IN p_address VARCHAR(500),
    IN p_city VARCHAR(120),
    IN p_district VARCHAR(120),
    IN p_state VARCHAR(120),
    IN p_pincode VARCHAR(15),
    IN p_country VARCHAR(80),
    IN p_invoice_prefix VARCHAR(20),
    IN p_receipt_size VARCHAR(10),
    IN p_tax_mode VARCHAR(20),
    IN p_upi_id VARCHAR(120)
)
BEGIN
    DECLARE v_store_id BIGINT;

    INSERT INTO `pos_independent_stores` (
        `owner_user_id`, `owner_type`, `store_code`, `store_name`, `business_name`,
        `owner_name`, `business_type`, `mobile`, `email`, `gstin`, `business_reg_no`,
        `address`, `city`, `district`, `state`, `pincode`, `country`, `is_active`
    ) VALUES (
        p_owner_user_id, 'Customer', p_store_code, p_store_name, p_business_name,
        p_owner_name, COALESCE(NULLIF(p_business_type, ''), 'Retail Store'), p_mobile,
        p_email, p_gstin, p_business_reg_no, p_address, p_city, p_district, p_state,
        p_pincode, COALESCE(NULLIF(p_country, ''), 'India'), 1
    );

    SET v_store_id = LAST_INSERT_ID();

    INSERT INTO `pos_store_settings` (
        `store_id`, `invoice_prefix`, `receipt_size`, `tax_mode`, `enable_upi`, `upi_id`
    ) VALUES (
        v_store_id,
        COALESCE(NULLIF(p_invoice_prefix, ''), 'POS'),
        COALESCE(NULLIF(p_receipt_size, ''), '80mm'),
        COALESCE(NULLIF(p_tax_mode, ''), 'Inclusive'),
        CASE WHEN p_upi_id IS NOT NULL AND TRIM(p_upi_id) <> '' THEN 1 ELSE 0 END,
        NULLIF(TRIM(COALESCE(p_upi_id, '')), '')
    );

    INSERT INTO `pos_counters` (`store_id`, `counter_code`, `counter_name`, `is_active`)
    VALUES (v_store_id, 'CTR-01', 'Counter 01', 1);

    SELECT v_store_id AS `store_id`, p_store_code AS `store_code`, p_store_name AS `store_name`;
END$$

DELIMITER ;
