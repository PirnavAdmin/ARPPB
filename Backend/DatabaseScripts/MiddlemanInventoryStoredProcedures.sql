-- ============================================================================
-- ARPPB: Middleman Inventory Stored Procedures & Seed Data (MariaDB 11+)
-- Run against database: u819242402_arppb
-- ============================================================================
USE `u819242402_arppb`;

-- ----------------------------------------------------------------------------
-- 1. ADD MISSING COLUMNS IF NEEDED
-- ----------------------------------------------------------------------------
DELIMITER $$
CREATE PROCEDURE `sp_AddInventoryColumnsIfNotExist`()
BEGIN
    IF NOT EXISTS (
        SELECT 1 FROM information_schema.COLUMNS 
        WHERE TABLE_SCHEMA = 'u819242402_arppb' 
          AND TABLE_NAME = 'middleman_inventory' 
          AND COLUMN_NAME = 'purchase_rate'
    ) THEN
        ALTER TABLE `middleman_inventory` ADD COLUMN `purchase_rate` DECIMAL(12,2) NOT NULL DEFAULT 0.00 AFTER `unit`;
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM information_schema.COLUMNS 
        WHERE TABLE_SCHEMA = 'u819242402_arppb' 
          AND TABLE_NAME = 'middleman_inventory' 
          AND COLUMN_NAME = 'allocated_charges'
    ) THEN
        ALTER TABLE `middleman_inventory` ADD COLUMN `allocated_charges` DECIMAL(12,2) NOT NULL DEFAULT 0.00 AFTER `purchase_rate`;
    END IF;
END$$
DELIMITER ;

CALL `sp_AddInventoryColumnsIfNotExist`();
DROP PROCEDURE IF EXISTS `sp_AddInventoryColumnsIfNotExist`;

-- ----------------------------------------------------------------------------
-- 2. STORED PROCEDURES
-- ----------------------------------------------------------------------------

-- Procedure 1: sp_MiddlemanGetInventorySummary
DROP PROCEDURE IF EXISTS `sp_MiddlemanGetInventorySummary`;
DELIMITER $$
CREATE PROCEDURE `sp_MiddlemanGetInventorySummary`(
    IN p_middleman_id BIGINT
)
BEGIN
    SELECT 
        p_middleman_id AS MiddlemanId,
        COALESCE(SUM(`purchased_quantity`), 0.00) AS TotalPurchasedStock,
        COALESCE(SUM(`sold_quantity`), 0.00) AS TotalSoldStock,
        COALESCE(SUM(`available_quantity`), 0.00) AS AvailableStock,
        COALESCE(SUM(CASE WHEN LOWER(`status`) = 'low stock' OR `available_quantity` <= `minimum_threshold` THEN 1 ELSE 0 END), 0) AS LowStockBatches,
        COUNT(*) AS TotalBatches
    FROM `middleman_inventory`
    WHERE `middleman_id` = p_middleman_id;
END$$
DELIMITER ;

-- Procedure 2: sp_MiddlemanGetInventoryBatches
DROP PROCEDURE IF EXISTS `sp_MiddlemanGetInventoryBatches`;
DELIMITER $$
CREATE PROCEDURE `sp_MiddlemanGetInventoryBatches`(
    IN p_middleman_id BIGINT,
    IN p_search VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_crop VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_quality VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_status VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_offset INT,
    IN p_limit INT
)
BEGIN
    SELECT 
        `id` AS Id,
        `middleman_id` AS MiddlemanId,
        `stock_code` AS StockCode,
        `crop_name` AS CropName,
        `crop_variety` AS CropVariety,
        `supplier_id` AS SupplierId,
        `supplier_name` AS SupplierName,
        `supplier_category` AS SupplierCategory,
        `purchase_id` AS PurchaseId,
        `batch_number` AS BatchNumber,
        `purchase_date` AS PurchaseDate,
        `purchased_quantity` AS PurchasedQuantity,
        `processed_quantity` AS ProcessedQuantity,
        `sold_quantity` AS SoldQuantity,
        `available_quantity` AS AvailableQuantity,
        `minimum_threshold` AS MinimumThreshold,
        `unit` AS Unit,
        `purchase_rate` AS PurchaseRate,
        `allocated_charges` AS AllocatedCharges,
        `average_cost` AS AverageCost,
        `total_purchase_cost` AS TotalPurchaseCost,
        `quality_grade` AS QualityGrade,
        `storage_location` AS StorageLocation,
        `status` AS Status,
        `created_at` AS CreatedAt,
        `updated_at` AS UpdatedAt
    FROM `middleman_inventory`
    WHERE `middleman_id` = p_middleman_id
      AND (p_crop IS NULL OR p_crop = '' OR UPPER(p_crop) = 'ALL' OR LOWER(`crop_name`) COLLATE utf8mb4_unicode_ci = LOWER(p_crop) COLLATE utf8mb4_unicode_ci)
      AND (p_quality IS NULL OR p_quality = '' OR UPPER(p_quality) = 'ALL' OR LOWER(`quality_grade`) COLLATE utf8mb4_unicode_ci = LOWER(p_quality) COLLATE utf8mb4_unicode_ci)
      AND (p_status IS NULL OR p_status = '' OR UPPER(p_status) = 'ALL' OR LOWER(`status`) COLLATE utf8mb4_unicode_ci = LOWER(p_status) COLLATE utf8mb4_unicode_ci)
      AND (
          p_search IS NULL OR p_search = '' OR
          LOWER(`stock_code`) COLLATE utf8mb4_unicode_ci LIKE CONCAT('%', LOWER(p_search), '%') COLLATE utf8mb4_unicode_ci OR
          LOWER(`crop_name`) COLLATE utf8mb4_unicode_ci LIKE CONCAT('%', LOWER(p_search), '%') COLLATE utf8mb4_unicode_ci OR
          LOWER(COALESCE(`crop_variety`,'')) COLLATE utf8mb4_unicode_ci LIKE CONCAT('%', LOWER(p_search), '%') COLLATE utf8mb4_unicode_ci OR
          LOWER(COALESCE(`supplier_name`,'')) COLLATE utf8mb4_unicode_ci LIKE CONCAT('%', LOWER(p_search), '%') COLLATE utf8mb4_unicode_ci OR
          LOWER(COALESCE(`purchase_id`,'')) COLLATE utf8mb4_unicode_ci LIKE CONCAT('%', LOWER(p_search), '%') COLLATE utf8mb4_unicode_ci
      )
    ORDER BY `id` DESC
    LIMIT p_limit OFFSET p_offset;
END$$
DELIMITER ;

-- Procedure 3: sp_MiddlemanGetInventoryBatchById
DROP PROCEDURE IF EXISTS `sp_MiddlemanGetInventoryBatchById`;
DELIMITER $$
CREATE PROCEDURE `sp_MiddlemanGetInventoryBatchById`(
    IN p_middleman_id BIGINT,
    IN p_batch_id VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
)
BEGIN
    SELECT 
        `id` AS Id,
        `middleman_id` AS MiddlemanId,
        `stock_code` AS StockCode,
        `crop_name` AS CropName,
        `crop_variety` AS CropVariety,
        `supplier_id` AS SupplierId,
        `supplier_name` AS SupplierName,
        `supplier_category` AS SupplierCategory,
        `purchase_id` AS PurchaseId,
        `batch_number` AS BatchNumber,
        `purchase_date` AS PurchaseDate,
        `purchased_quantity` AS PurchasedQuantity,
        `processed_quantity` AS ProcessedQuantity,
        `sold_quantity` AS SoldQuantity,
        `available_quantity` AS AvailableQuantity,
        `minimum_threshold` AS MinimumThreshold,
        `unit` AS Unit,
        `purchase_rate` AS PurchaseRate,
        `allocated_charges` AS AllocatedCharges,
        `average_cost` AS AverageCost,
        `total_purchase_cost` AS TotalPurchaseCost,
        `quality_grade` AS QualityGrade,
        `storage_location` AS StorageLocation,
        `status` AS Status,
        `created_at` AS CreatedAt,
        `updated_at` AS UpdatedAt
    FROM `middleman_inventory`
    WHERE `middleman_id` = p_middleman_id
      AND (
          `stock_code` COLLATE utf8mb4_unicode_ci = p_batch_id COLLATE utf8mb4_unicode_ci
          OR CAST(`id` AS CHAR) COLLATE utf8mb4_unicode_ci = p_batch_id COLLATE utf8mb4_unicode_ci
      )
    LIMIT 1;
END$$
DELIMITER ;

-- Procedure 4: sp_MiddlemanCreateInventoryBatch
DROP PROCEDURE IF EXISTS `sp_MiddlemanCreateInventoryBatch`;
DELIMITER $$
CREATE PROCEDURE `sp_MiddlemanCreateInventoryBatch`(
    IN p_middleman_id BIGINT,
    IN p_crop_name VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_crop_variety VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_supplier_id VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_supplier_name VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_purchase_id VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_purchase_date DATETIME,
    IN p_purchased_quantity DECIMAL(12,2),
    IN p_purchase_rate DECIMAL(12,2),
    IN p_allocated_charges DECIMAL(12,2),
    IN p_unit VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_quality_grade VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_storage_location VARCHAR(255) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_minimum_threshold DECIMAL(12,2)
)
BEGIN
    DECLARE v_next_num BIGINT DEFAULT 1;
    DECLARE v_stock_code VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_purchase_id VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_batch_number VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_supplier_id VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_supplier_name VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_crop_prefix VARCHAR(3) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_qty DECIMAL(12,2);
    DECLARE v_rate DECIMAL(12,2);
    DECLARE v_charges DECIMAL(12,2);
    DECLARE v_total_cost DECIMAL(14,2);
    DECLARE v_avg_cost DECIMAL(12,2);
    DECLARE v_thresh DECIMAL(12,2);
    DECLARE v_status VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_new_id BIGINT;

    SELECT COALESCE(MAX(`id`), 0) + 1 INTO v_next_num FROM `middleman_inventory`;

    SET v_stock_code = CONCAT('STK-', LPAD(v_next_num, 4, '0'));
    WHILE EXISTS (SELECT 1 FROM `middleman_inventory` WHERE `stock_code` COLLATE utf8mb4_unicode_ci = v_stock_code COLLATE utf8mb4_unicode_ci) DO
        SET v_next_num = v_next_num + 1;
        SET v_stock_code = CONCAT('STK-', LPAD(v_next_num, 4, '0'));
    END WHILE;

    SET v_purchase_id = COALESCE(NULLIF(TRIM(p_purchase_id), ''), CONCAT('PUR-', LPAD(v_next_num, 4, '0')));
    SET v_crop_prefix = UPPER(LEFT(TRIM(COALESCE(p_crop_name, 'CRP')), 3));
    SET v_batch_number = CONCAT('BATCH-', v_crop_prefix, '-', LPAD(v_next_num, 3, '0'));
    SET v_supplier_id = COALESCE(NULLIF(TRIM(p_supplier_id), ''), CONCAT('FAR-', LPAD(v_next_num, 4, '0')));
    SET v_supplier_name = COALESCE(NULLIF(TRIM(p_supplier_name), ''), 'Verified Farmer');

    SET v_qty = COALESCE(p_purchased_quantity, 0.00);
    SET v_rate = COALESCE(p_purchase_rate, 0.00);
    SET v_charges = COALESCE(p_allocated_charges, 0.00);
    SET v_total_cost = (v_qty * v_rate) + v_charges;
    SET v_avg_cost = CASE WHEN v_qty > 0 THEN ROUND(v_total_cost / v_qty, 2) ELSE v_rate END;
    SET v_thresh = CASE WHEN p_minimum_threshold IS NOT NULL AND p_minimum_threshold > 0 THEN p_minimum_threshold ELSE 10.00 END;
    SET v_status = CASE
        WHEN v_qty <= 0 THEN 'Exhausted'
        WHEN v_qty <= v_thresh THEN 'Low Stock'
        ELSE 'In Stock'
    END;

    INSERT INTO `middleman_inventory` (
        `middleman_id`, `stock_code`, `crop_name`, `crop_variety`,
        `supplier_id`, `supplier_name`, `supplier_category`, `purchase_id`, `batch_number`,
        `purchase_date`, `purchased_quantity`, `processed_quantity`, `sold_quantity`,
        `available_quantity`, `minimum_threshold`, `unit`, `purchase_rate`,
        `allocated_charges`, `average_cost`, `total_purchase_cost`, `quality_grade`,
        `storage_location`, `status`, `created_at`, `updated_at`
    ) VALUES (
        p_middleman_id, v_stock_code, TRIM(p_crop_name), COALESCE(NULLIF(TRIM(p_crop_variety), ''), 'Standard'),
        v_supplier_id, v_supplier_name, 'Farmer', v_purchase_id, v_batch_number,
        DATE(COALESCE(p_purchase_date, UTC_TIMESTAMP())), v_qty, 0.00, 0.00,
        v_qty, v_thresh, COALESCE(NULLIF(TRIM(p_unit), ''), 'Quintal'), v_rate,
        v_charges, v_avg_cost, v_total_cost, COALESCE(NULLIF(TRIM(p_quality_grade), ''), 'Grade A'),
        COALESCE(NULLIF(TRIM(p_storage_location), ''), 'Main AMC Warehouse'), v_status, UTC_TIMESTAMP(6), UTC_TIMESTAMP(6)
    );

    SET v_new_id = LAST_INSERT_ID();

    SELECT
        `id` AS Id,
        `middleman_id` AS MiddlemanId,
        `stock_code` AS StockCode,
        `crop_name` AS CropName,
        `crop_variety` AS CropVariety,
        `supplier_id` AS SupplierId,
        `supplier_name` AS SupplierName,
        `supplier_category` AS SupplierCategory,
        `purchase_id` AS PurchaseId,
        `batch_number` AS BatchNumber,
        `purchase_date` AS PurchaseDate,
        `purchased_quantity` AS PurchasedQuantity,
        `processed_quantity` AS ProcessedQuantity,
        `sold_quantity` AS SoldQuantity,
        `available_quantity` AS AvailableQuantity,
        `minimum_threshold` AS MinimumThreshold,
        `unit` AS Unit,
        `purchase_rate` AS PurchaseRate,
        `allocated_charges` AS AllocatedCharges,
        `average_cost` AS AverageCost,
        `total_purchase_cost` AS TotalPurchaseCost,
        `quality_grade` AS QualityGrade,
        `storage_location` AS StorageLocation,
        `status` AS Status,
        `created_at` AS CreatedAt,
        `updated_at` AS UpdatedAt
    FROM `middleman_inventory`
    WHERE `id` = v_new_id
    LIMIT 1;
END$$
DELIMITER ;

-- Procedure 5: sp_MiddlemanUpdateInventoryBatch
DROP PROCEDURE IF EXISTS `sp_MiddlemanUpdateInventoryBatch`;
DELIMITER $$
CREATE PROCEDURE `sp_MiddlemanUpdateInventoryBatch`(
    IN p_middleman_id BIGINT,
    IN p_id BIGINT,
    IN p_available_quantity DECIMAL(12,2),
    IN p_sold_quantity DECIMAL(12,2),
    IN p_storage_location VARCHAR(255) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_minimum_threshold DECIMAL(12,2),
    IN p_status VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
)
BEGIN
    UPDATE `middleman_inventory`
    SET 
        `available_quantity` = COALESCE(p_available_quantity, `available_quantity`),
        `sold_quantity` = COALESCE(p_sold_quantity, `sold_quantity`),
        `storage_location` = COALESCE(NULLIF(TRIM(p_storage_location), ''), `storage_location`),
        `minimum_threshold` = COALESCE(p_minimum_threshold, `minimum_threshold`),
        `status` = CASE
            WHEN NULLIF(TRIM(COALESCE(p_status, '')), '') IS NOT NULL THEN TRIM(p_status)
            WHEN COALESCE(p_available_quantity, `available_quantity`) <= 0 THEN 'Exhausted'
            WHEN COALESCE(p_available_quantity, `available_quantity`) <= COALESCE(p_minimum_threshold, `minimum_threshold`) THEN 'Low Stock'
            ELSE 'In Stock'
        END,
        `updated_at` = UTC_TIMESTAMP(6)
    WHERE `id` = p_id AND `middleman_id` = p_middleman_id;

    SELECT 
        `id` AS Id,
        `middleman_id` AS MiddlemanId,
        `stock_code` AS StockCode,
        `crop_name` AS CropName,
        `crop_variety` AS CropVariety,
        `supplier_id` AS SupplierId,
        `supplier_name` AS SupplierName,
        `supplier_category` AS SupplierCategory,
        `purchase_id` AS PurchaseId,
        `batch_number` AS BatchNumber,
        `purchase_date` AS PurchaseDate,
        `purchased_quantity` AS PurchasedQuantity,
        `processed_quantity` AS ProcessedQuantity,
        `sold_quantity` AS SoldQuantity,
        `available_quantity` AS AvailableQuantity,
        `minimum_threshold` AS MinimumThreshold,
        `unit` AS Unit,
        `purchase_rate` AS PurchaseRate,
        `allocated_charges` AS AllocatedCharges,
        `average_cost` AS AverageCost,
        `total_purchase_cost` AS TotalPurchaseCost,
        `quality_grade` AS QualityGrade,
        `storage_location` AS StorageLocation,
        `status` AS Status,
        `created_at` AS CreatedAt,
        `updated_at` AS UpdatedAt
    FROM `middleman_inventory`
    WHERE `id` = p_id AND `middleman_id` = p_middleman_id;
END$$
DELIMITER ;
