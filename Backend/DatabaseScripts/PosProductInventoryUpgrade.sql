-- ============================================================================
-- ARPPB Unified POS — Product Management, Pending Pricing & Inventory Upgrade
-- File:   Backend/DatabaseScripts/PosProductInventoryUpgrade.sql
-- Target: u819242402_arppb (MariaDB 12.3+ / MySQL 8.0+)
-- Date:   2026-12-30
--
-- DESIGN:
--   - Reuses existing `pos_independent_stores`, `pos_store_settings`,
--     `pos_arppb_purchase_imports`.
--   - Zero destructive operations (no DROP TABLE, TRUNCATE, DELETE, DEFINER).
--   - Idempotent (`CREATE TABLE IF NOT EXISTS`).
-- ============================================================================

CREATE TABLE IF NOT EXISTS `pos_retail_products` (
    `id` BIGINT NOT NULL AUTO_INCREMENT,
    `store_id` BIGINT NOT NULL,
    `owner_user_id` BIGINT NOT NULL,
    `source_type` VARCHAR(30) NOT NULL DEFAULT 'MANUAL',
    `sku` VARCHAR(64) NOT NULL,
    `barcode` VARCHAR(100) NULL,
    `product_name` VARCHAR(200) NOT NULL,
    `brand` VARCHAR(120) NULL,
    `category` VARCHAR(120) NULL,
    `unit` VARCHAR(30) NOT NULL DEFAULT 'Kg',
    `purchase_price` DECIMAL(14,2) NOT NULL DEFAULT 0.00,
    `mrp` DECIMAL(14,2) NOT NULL DEFAULT 0.00,
    `selling_price` DECIMAL(14,2) NOT NULL DEFAULT 0.00,
    `gst_percentage` DECIMAL(5,2) NOT NULL DEFAULT 0.00,
    `physical_stock` DECIMAL(14,3) NOT NULL DEFAULT 0.000,
    `pending_pricing_stock` DECIMAL(14,3) NOT NULL DEFAULT 0.000,
    `available_stock` DECIMAL(14,3) NOT NULL DEFAULT 0.000,
    `min_stock` DECIMAL(14,3) NOT NULL DEFAULT 5.000,
    `supplier_name` VARCHAR(200) NULL,
    `batch_number` VARCHAR(80) NULL,
    `expiry_date` DATE NULL,
    `image_url` VARCHAR(500) NULL,
    `status` VARCHAR(30) NOT NULL DEFAULT 'Draft',
    `created_at` DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
    `updated_at` DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6) ON UPDATE CURRENT_TIMESTAMP(6),
    PRIMARY KEY (`id`),
    UNIQUE KEY `UQ_pos_rp_store_sku` (`store_id`, `sku`),
    UNIQUE KEY `UQ_pos_rp_store_barcode` (`store_id`, `barcode`),
    KEY `IX_pos_rp_owner_status` (`owner_user_id`, `status`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS `pos_pending_pricing` (
    `id` BIGINT NOT NULL AUTO_INCREMENT,
    `store_id` BIGINT NOT NULL,
    `owner_user_id` BIGINT NOT NULL,
    `source_type` VARCHAR(30) NOT NULL DEFAULT 'ARPPB_FARMER',
    `source_order_id` VARCHAR(80) NULL,
    `source_order_item_id` VARCHAR(80) NULL,
    `source_event_id` VARCHAR(100) NULL,
    `seller_name` VARCHAR(200) NULL,
    `product_name` VARCHAR(200) NOT NULL,
    `category` VARCHAR(120) NULL,
    `unit` VARCHAR(30) NOT NULL DEFAULT 'Kg',
    `received_qty` DECIMAL(14,3) NOT NULL DEFAULT 0.000,
    `purchase_price` DECIMAL(14,2) NOT NULL DEFAULT 0.00,
    `mrp` DECIMAL(14,2) NOT NULL DEFAULT 0.00,
    `selling_price` DECIMAL(14,2) NOT NULL DEFAULT 0.00,
    `gst_percentage` DECIMAL(5,2) NOT NULL DEFAULT 0.00,
    `barcode` VARCHAR(100) NULL,
    `image_url` VARCHAR(500) NULL,
    `status` VARCHAR(30) NOT NULL DEFAULT 'Pending Pricing',
    `activated_product_id` BIGINT NULL,
    `delivery_date` DATETIME(6) NULL,
    `created_at` DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
    `updated_at` DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6) ON UPDATE CURRENT_TIMESTAMP(6),
    PRIMARY KEY (`id`),
    UNIQUE KEY `UQ_pos_pp_idem` (`store_id`, `source_order_id`, `source_order_item_id`, `source_event_id`),
    KEY `IX_pos_pp_owner_status` (`owner_user_id`, `status`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS `pos_retail_stock_movements` (
    `id` BIGINT NOT NULL AUTO_INCREMENT,
    `store_id` BIGINT NOT NULL,
    `product_id` BIGINT NOT NULL,
    `movement_type` VARCHAR(40) NOT NULL,
    `quantity_delta` DECIMAL(14,3) NOT NULL,
    `reference_id` VARCHAR(80) NULL,
    `notes` VARCHAR(500) NULL,
    `created_at` DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
    PRIMARY KEY (`id`),
    KEY `IX_pos_rsm_store_prod` (`store_id`, `product_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;
