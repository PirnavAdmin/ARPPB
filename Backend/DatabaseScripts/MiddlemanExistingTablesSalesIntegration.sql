-- ============================================================================
-- ARPPB (AgriConnect) - Existing Database Tables Integration for Middleman Sales History
-- STRICTLY ZERO NEW TABLES CREATED. ZERO TABLES/COLUMNS/RECORDS DELETED.
-- Only additive columns/indexes on existing tables + transactional backfill +
-- stored procedures operating exclusively on existing tables.
-- ============================================================================

DELIMITER $$

-- 1. Idempotent additive columns & indexes on EXISTING tables only
DROP PROCEDURE IF EXISTS `sp_ApplyExistingTablesSalesColumns`$$
CREATE PROCEDURE `sp_ApplyExistingTablesSalesColumns`()
BEGIN
    -- A. vendor_middleman_purchases: add order decision tracking columns
    IF NOT EXISTS (
        SELECT 1 FROM information_schema.COLUMNS
        WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'vendor_middleman_purchases' AND COLUMN_NAME = 'OrderStatus'
    ) THEN
        ALTER TABLE `vendor_middleman_purchases`
            ADD COLUMN `OrderStatus` VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL DEFAULT 'Pending' AFTER `PaymentStatus`;
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM information_schema.COLUMNS
        WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'vendor_middleman_purchases' AND COLUMN_NAME = 'RejectionReason'
    ) THEN
        ALTER TABLE `vendor_middleman_purchases`
            ADD COLUMN `RejectionReason` VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NULL AFTER `OrderStatus`;
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM information_schema.COLUMNS
        WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'vendor_middleman_purchases' AND COLUMN_NAME = 'DecisionAt'
    ) THEN
        ALTER TABLE `vendor_middleman_purchases`
            ADD COLUMN `DecisionAt` DATETIME(6) NULL AFTER `RejectionReason`;
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM information_schema.COLUMNS
        WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'vendor_middleman_purchases' AND COLUMN_NAME = 'DecisionByUserId'
    ) THEN
        ALTER TABLE `vendor_middleman_purchases`
            ADD COLUMN `DecisionByUserId` BIGINT NULL AFTER `DecisionAt`;
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM information_schema.STATISTICS
        WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'vendor_middleman_purchases' AND INDEX_NAME = 'ix_vmp_mid_status_date'
    ) THEN
        ALTER TABLE `vendor_middleman_purchases`
            ADD INDEX `ix_vmp_mid_status_date` (`MiddlemanId`, `OrderStatus`, `PurchaseDate`);
    END IF;

    -- B. middleman_vendor_sales: add explicit source & decision tracking columns
    IF NOT EXISTS (
        SELECT 1 FROM information_schema.COLUMNS
        WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'middleman_vendor_sales' AND COLUMN_NAME = 'order_source'
    ) THEN
        ALTER TABLE `middleman_vendor_sales`
            ADD COLUMN `order_source` VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL DEFAULT 'Middleman Portal' AFTER `status`;
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM information_schema.COLUMNS
        WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'middleman_vendor_sales' AND COLUMN_NAME = 'rejection_reason'
    ) THEN
        ALTER TABLE `middleman_vendor_sales`
            ADD COLUMN `rejection_reason` VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NULL AFTER `order_source`;
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM information_schema.COLUMNS
        WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'middleman_vendor_sales' AND COLUMN_NAME = 'decision_at'
    ) THEN
        ALTER TABLE `middleman_vendor_sales`
            ADD COLUMN `decision_at` DATETIME(6) NULL AFTER `rejection_reason`;
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM information_schema.COLUMNS
        WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'middleman_vendor_sales' AND COLUMN_NAME = 'decision_by_user_id'
    ) THEN
        ALTER TABLE `middleman_vendor_sales`
            ADD COLUMN `decision_by_user_id` BIGINT NULL AFTER `decision_at`;
    END IF;

    -- C. middleman_sales: add explicit source & decision tracking columns
    IF NOT EXISTS (
        SELECT 1 FROM information_schema.COLUMNS
        WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'middleman_sales' AND COLUMN_NAME = 'order_source'
    ) THEN
        ALTER TABLE `middleman_sales`
            ADD COLUMN `order_source` VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL DEFAULT 'Middleman Portal' AFTER `status`;
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM information_schema.COLUMNS
        WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'middleman_sales' AND COLUMN_NAME = 'rejection_reason'
    ) THEN
        ALTER TABLE `middleman_sales`
            ADD COLUMN `rejection_reason` VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NULL AFTER `order_source`;
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM information_schema.COLUMNS
        WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'middleman_sales' AND COLUMN_NAME = 'decision_at'
    ) THEN
        ALTER TABLE `middleman_sales`
            ADD COLUMN `decision_at` DATETIME(6) NULL AFTER `rejection_reason`;
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM information_schema.COLUMNS
        WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'middleman_sales' AND COLUMN_NAME = 'decision_by_user_id'
    ) THEN
        ALTER TABLE `middleman_sales`
            ADD COLUMN `decision_by_user_id` BIGINT NULL AFTER `decision_at`;
    END IF;

    -- D. vp_sales: add nullable middleman_id for Customer Portal <-> Middleman orders
    IF NOT EXISTS (
        SELECT 1 FROM information_schema.COLUMNS
        WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'vp_sales' AND COLUMN_NAME = 'middleman_id'
    ) THEN
        ALTER TABLE `vp_sales`
            ADD COLUMN `middleman_id` BIGINT NULL AFTER `vendor_id`;
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM information_schema.STATISTICS
        WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'vp_sales' AND INDEX_NAME = 'ix_vp_sales_mid_status_date'
    ) THEN
        ALTER TABLE `vp_sales`
            ADD INDEX `ix_vp_sales_mid_status_date` (`middleman_id`, `order_status`, `sale_date`);
    END IF;
END$$

CALL `sp_ApplyExistingTablesSalesColumns`()$$
DROP PROCEDURE IF EXISTS `sp_ApplyExistingTablesSalesColumns`$$

-- 2. Transactional, non-destructive backfill of existing records
DROP PROCEDURE IF EXISTS `sp_BackfillExistingMiddlemanSalesData`$$
CREATE PROCEDURE `sp_BackfillExistingMiddlemanSalesData`()
BEGIN
    DECLARE v_has_dec_table INT DEFAULT 0;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        RESIGNAL;
    END;

    SELECT COUNT(*) INTO v_has_dec_table
      FROM information_schema.TABLES
     WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'middleman_incoming_order_decisions';

    START TRANSACTION;

    -- 2a. Preserve any live decision previously recorded in middleman_incoming_order_decisions into vendor_middleman_purchases
    IF v_has_dec_table > 0 THEN
        UPDATE `vendor_middleman_purchases` p
        INNER JOIN `middleman_incoming_order_decisions` d
            ON d.`order_source` = 'Vendor' AND d.`source_order_id` = p.`Id`
           SET p.`OrderStatus` = d.`order_status`,
               p.`RejectionReason` = d.`rejection_reason`,
               p.`DecisionAt` = d.`decision_at`,
               p.`DecisionByUserId` = d.`decision_by_user_id`
         WHERE p.`OrderStatus` = 'Pending';
    END IF;

    -- 2b. Sync mirrored confirmed Middleman->Vendor sales on vendor_middleman_purchases
    UPDATE `vendor_middleman_purchases` p
    INNER JOIN `middleman_vendor_sales` mvs
        ON LOWER(TRIM(mvs.`sale_id`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(p.`PurchaseCode`)) COLLATE utf8mb4_unicode_ci
       SET p.`OrderStatus` = CASE
               WHEN LOWER(COALESCE(mvs.`otp_status`, '')) IN ('confirmed', 'verified')
                 OR LOWER(COALESCE(mvs.`status`, '')) IN ('completed', 'confirmed', 'accepted') THEN 'Accepted'
               WHEN LOWER(COALESCE(mvs.`otp_status`, '')) = 'rejected'
                 OR LOWER(COALESCE(mvs.`status`, '')) IN ('cancelled', 'rejected') THEN 'Rejected'
               ELSE p.`OrderStatus`
           END,
           p.`DecisionAt` = COALESCE(p.`DecisionAt`, mvs.`confirmation_date`),
           p.`DecisionByUserId` = COALESCE(p.`DecisionByUserId`, mvs.`middleman_id`)
     WHERE p.`OrderStatus` = 'Pending';

    -- 2c. Backfill decision_at / decision_by_user_id on already-confirmed middleman_vendor_sales
    UPDATE `middleman_vendor_sales`
       SET `decision_at` = COALESCE(`decision_at`, `confirmation_date`, `updated_at`),
           `decision_by_user_id` = COALESCE(`decision_by_user_id`, `middleman_id`)
     WHERE `decision_at` IS NULL
       AND (LOWER(COALESCE(`otp_status`, '')) IN ('confirmed', 'verified', 'rejected')
            OR LOWER(COALESCE(`status`, '')) IN ('completed', 'confirmed', 'accepted', 'cancelled', 'rejected'));

    -- 2d. Backfill decision_at / decision_by_user_id on already-confirmed middleman_sales
    UPDATE `middleman_sales`
       SET `decision_at` = COALESCE(`decision_at`, `confirmation_date`, `updated_at`),
           `decision_by_user_id` = COALESCE(`decision_by_user_id`, `middleman_id`)
     WHERE `decision_at` IS NULL
       AND (LOWER(COALESCE(`otp_status`, '')) IN ('confirmed', 'verified', 'rejected')
            OR LOWER(COALESCE(`status`, '')) IN ('completed', 'confirmed', 'accepted', 'cancelled', 'rejected'));

    -- 2e. Backfill vp_sales.middleman_id for existing Middleman-mirrored customer sales (vendor_id = 0)
    UPDATE `vp_sales` v
    INNER JOIN `middleman_sales` ms
        ON LOWER(TRIM(ms.`sale_code`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v.`sale_code`)) COLLATE utf8mb4_unicode_ci
       SET v.`middleman_id` = ms.`middleman_id`
     WHERE v.`vendor_id` = 0 AND v.`middleman_id` IS NULL;

    COMMIT;
END$$

CALL `sp_BackfillExistingMiddlemanSalesData`()$$
DROP PROCEDURE IF EXISTS `sp_BackfillExistingMiddlemanSalesData`$$

-- ============================================================================
-- 3. VENDOR INCOMING ORDERS SPs (EXISTING TABLE: vendor_middleman_purchases)
-- ============================================================================

DROP PROCEDURE IF EXISTS `sp_MiddlemanGetIncomingVendorOrders`$$
CREATE PROCEDURE `sp_MiddlemanGetIncomingVendorOrders`(
    IN p_middleman_user_id BIGINT,
    IN p_status VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_start_date DATETIME(6),
    IN p_end_date DATETIME(6),
    IN p_search VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_history_only TINYINT(1),
    IN p_page INT,
    IN p_page_size INT
)
BEGIN
    DECLARE v_mm_mob_user VARCHAR(20) COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_mm_mob_prof VARCHAR(20) COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_mm_code_prof VARCHAR(50) COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_mm_code_tbl VARCHAR(50) COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_mm_row_id BIGINT DEFAULT 0;
    DECLARE v_status VARCHAR(20) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_search VARCHAR(160) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_page INT DEFAULT 1;
    DECLARE v_size INT DEFAULT 20;
    DECLARE v_offset INT DEFAULT 0;

    IF p_page IS NOT NULL AND p_page > 0 THEN SET v_page = p_page; END IF;
    IF p_page_size IS NOT NULL AND p_page_size > 0 THEN SET v_size = LEAST(p_page_size, 100); END IF;
    SET v_offset = (v_page - 1) * v_size;

    IF p_status IS NOT NULL AND TRIM(p_status) <> '' AND LOWER(TRIM(p_status)) <> 'all' THEN
        SET v_status = TRIM(p_status);
    END IF;
    IF p_search IS NOT NULL AND TRIM(p_search) <> '' THEN
        SET v_search = CONCAT('%', LOWER(TRIM(p_search)), '%');
    END IF;

    SELECT RIGHT(REGEXP_REPLACE(COALESCE(`Mobile`, ''), '[^0-9]', ''), 10)
      INTO v_mm_mob_user FROM `Users` WHERE `Id` = p_middleman_user_id LIMIT 1;

    SELECT RIGHT(REGEXP_REPLACE(COALESCE(`Mobile`, ''), '[^0-9]', ''), 10),
           COALESCE(`MiddlemanPortalId`, '')
      INTO v_mm_mob_prof, v_mm_code_prof FROM `MiddlemanProfiles` WHERE `UserId` = p_middleman_user_id LIMIT 1;

    SELECT `Id`, COALESCE(`MiddlemanPortalId`, '')
      INTO v_mm_row_id, v_mm_code_tbl FROM `Middleman` WHERE `UserId` = p_middleman_user_id LIMIT 1;

    -- Result Set 1: Filtered counts
    SELECT
        COUNT(*) AS TotalCount,
        COALESCE(SUM(CASE WHEN base.OrderStatus = 'Pending' THEN 1 ELSE 0 END), 0) AS PendingCount,
        COALESCE(SUM(CASE WHEN base.OrderStatus = 'Accepted' THEN 1 ELSE 0 END), 0) AS AcceptedCount,
        COALESCE(SUM(CASE WHEN base.OrderStatus = 'Rejected' THEN 1 ELSE 0 END), 0) AS RejectedCount
    FROM (
        SELECT
            p.`Id`,
            p.`PurchaseCode`,
            p.`CropName`,
            p.`CropVariety`,
            p.`PurchaseDate`,
            COALESCE(NULLIF(TRIM(p.`OrderStatus`), ''), 'Pending') COLLATE utf8mb4_unicode_ci AS OrderStatus,
            COALESCE(NULLIF(TRIM(vp.`business_name`), ''), NULLIF(TRIM(vu.`FullName`), ''), CONCAT('Vendor #', vm.`VendorId`)) COLLATE utf8mb4_unicode_ci AS VendorName,
            COALESCE(NULLIF(TRIM(v.`VendorCode`), ''), NULLIF(TRIM(vp.`vendor_code`), ''), CONCAT('VEN-', LPAD(vm.`VendorId`, 4, '0'))) COLLATE utf8mb4_unicode_ci AS VendorCode,
            COALESCE(NULLIF(TRIM(vp.`mobile`), ''), NULLIF(TRIM(vu.`Mobile`), ''), '') COLLATE utf8mb4_unicode_ci AS VendorMobile
        FROM `vendor_middleman_purchases` p
        INNER JOIN `vendor_middlemen` vm ON vm.`Id` = p.`MiddlemanId`
        LEFT JOIN `Vendors` v ON v.`Id` = vm.`VendorId`
        LEFT JOIN `Users` vu ON vu.`Id` = v.`UserId`
        LEFT JOIN (
            SELECT `vendor_id`, MIN(`vendor_code`) AS `vendor_code`, MIN(`business_name`) AS `business_name`, MIN(`mobile`) AS `mobile`
            FROM `vendor_profiles` WHERE `vendor_id` IS NOT NULL GROUP BY `vendor_id`
        ) vp ON vp.`vendor_id` = vm.`VendorId`
        WHERE LOWER(COALESCE(p.`PaymentStatus`, '')) <> 'draft'
          AND (
              (v_mm_mob_user <> '' AND RIGHT(REGEXP_REPLACE(COALESCE(vm.`MobileNumber`, ''), '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci = v_mm_mob_user)
              OR (v_mm_mob_prof <> '' AND RIGHT(REGEXP_REPLACE(COALESCE(vm.`MobileNumber`, ''), '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci = v_mm_mob_prof)
              OR (v_mm_code_prof <> '' AND LOWER(TRIM(COALESCE(vm.`MiddlemanCode`, ''))) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_mm_code_prof)) COLLATE utf8mb4_unicode_ci)
              OR (v_mm_code_tbl <> '' AND LOWER(TRIM(COALESCE(vm.`MiddlemanCode`, ''))) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_mm_code_tbl)) COLLATE utf8mb4_unicode_ci)
              OR EXISTS (
                  SELECT 1 FROM `vendor_middleman_links` vml
                   WHERE vml.`VendorMiddlemanId` = vm.`Id`
                     AND (vml.`MiddlemanId` = p_middleman_user_id OR (v_mm_row_id > 0 AND vml.`MiddlemanId` = v_mm_row_id))
              )
          )
          AND NOT EXISTS (
              SELECT 1 FROM `middleman_vendor_sales` mvs
              WHERE mvs.`middleman_id` = p_middleman_user_id
                AND LOWER(TRIM(mvs.`sale_id`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(p.`PurchaseCode`)) COLLATE utf8mb4_unicode_ci
          )
          AND (p_start_date IS NULL OR p.`PurchaseDate` >= p_start_date)
          AND (p_end_date IS NULL OR p.`PurchaseDate` < p_end_date)
    ) base
    WHERE (p_history_only = 0 OR base.OrderStatus IN ('Accepted', 'Rejected'))
      AND (v_status IS NULL OR LOWER(base.OrderStatus) = LOWER(v_status))
      AND (
          v_search IS NULL
          OR LOWER(base.`PurchaseCode`) COLLATE utf8mb4_unicode_ci LIKE v_search
          OR LOWER(base.VendorName) COLLATE utf8mb4_unicode_ci LIKE v_search
          OR LOWER(base.VendorCode) COLLATE utf8mb4_unicode_ci LIKE v_search
          OR LOWER(base.VendorMobile) COLLATE utf8mb4_unicode_ci LIKE v_search
          OR LOWER(base.`CropName`) COLLATE utf8mb4_unicode_ci LIKE v_search
          OR LOWER(COALESCE(base.`CropVariety`, '')) COLLATE utf8mb4_unicode_ci LIKE v_search
      );

    -- Result Set 2: Paginated Vendor incoming order rows
    SELECT
        p.`Id` AS OrderId,
        p.`PurchaseCode` AS OrderCode,
        p.`PurchaseDate` AS OrderDate,
        'Vendor' AS OrderSource,
        vm.`VendorId` AS VendorId,
        COALESCE(NULLIF(TRIM(v.`VendorCode`), ''), NULLIF(TRIM(vp.`vendor_code`), ''), CONCAT('VEN-', LPAD(vm.`VendorId`, 4, '0'))) AS VendorCode,
        COALESCE(NULLIF(TRIM(vp.`business_name`), ''), NULLIF(TRIM(vu.`FullName`), ''), CONCAT('Vendor #', vm.`VendorId`)) AS VendorName,
        COALESCE(NULLIF(TRIM(vp.`mobile`), ''), NULLIF(TRIM(vu.`Mobile`), ''), '') AS VendorMobile,
        CAST(NULL AS SIGNED) AS ProductId,
        p.`CropName` AS ProductName,
        NULLIF(TRIM(p.`CropVariety`), '') AS ProductDescription,
        p.`Quantity` AS Quantity,
        p.`Unit` AS Unit,
        p.`RatePerUnit` AS UnitPrice,
        p.`TotalAmount` AS TotalAmount,
        p.`PaymentStatus` AS PaymentStatus,
        COALESCE(NULLIF(TRIM(p.`OrderStatus`), ''), 'Pending') AS OrderStatus,
        p.`RejectionReason` AS RejectionReason,
        p.`DecisionAt` AS DecisionAt,
        p.`DecisionByUserId` AS DecisionByUserId,
        du.`FullName` AS DecisionByName
    FROM `vendor_middleman_purchases` p
    INNER JOIN `vendor_middlemen` vm ON vm.`Id` = p.`MiddlemanId`
    LEFT JOIN `Vendors` v ON v.`Id` = vm.`VendorId`
    LEFT JOIN `Users` vu ON vu.`Id` = v.`UserId`
    LEFT JOIN (
        SELECT `vendor_id`, MIN(`vendor_code`) AS `vendor_code`, MIN(`business_name`) AS `business_name`, MIN(`mobile`) AS `mobile`
        FROM `vendor_profiles` WHERE `vendor_id` IS NOT NULL GROUP BY `vendor_id`
    ) vp ON vp.`vendor_id` = vm.`VendorId`
    LEFT JOIN `Users` du ON du.`Id` = p.`DecisionByUserId`
    WHERE LOWER(COALESCE(p.`PaymentStatus`, '')) <> 'draft'
      AND (
          (v_mm_mob_user <> '' AND RIGHT(REGEXP_REPLACE(COALESCE(vm.`MobileNumber`, ''), '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci = v_mm_mob_user)
          OR (v_mm_mob_prof <> '' AND RIGHT(REGEXP_REPLACE(COALESCE(vm.`MobileNumber`, ''), '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci = v_mm_mob_prof)
          OR (v_mm_code_prof <> '' AND LOWER(TRIM(COALESCE(vm.`MiddlemanCode`, ''))) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_mm_code_prof)) COLLATE utf8mb4_unicode_ci)
          OR (v_mm_code_tbl <> '' AND LOWER(TRIM(COALESCE(vm.`MiddlemanCode`, ''))) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_mm_code_tbl)) COLLATE utf8mb4_unicode_ci)
          OR EXISTS (
              SELECT 1 FROM `vendor_middleman_links` vml
               WHERE vml.`VendorMiddlemanId` = vm.`Id`
                 AND (vml.`MiddlemanId` = p_middleman_user_id OR (v_mm_row_id > 0 AND vml.`MiddlemanId` = v_mm_row_id))
          )
      )
      AND NOT EXISTS (
          SELECT 1 FROM `middleman_vendor_sales` mvs
          WHERE mvs.`middleman_id` = p_middleman_user_id
            AND LOWER(TRIM(mvs.`sale_id`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(p.`PurchaseCode`)) COLLATE utf8mb4_unicode_ci
      )
      AND (p_start_date IS NULL OR p.`PurchaseDate` >= p_start_date)
      AND (p_end_date IS NULL OR p.`PurchaseDate` < p_end_date)
      AND (p_history_only = 0 OR COALESCE(NULLIF(TRIM(p.`OrderStatus`), ''), 'Pending') IN ('Accepted', 'Rejected'))
      AND (v_status IS NULL OR LOWER(COALESCE(NULLIF(TRIM(p.`OrderStatus`), ''), 'Pending')) COLLATE utf8mb4_unicode_ci = LOWER(v_status) COLLATE utf8mb4_unicode_ci)
      AND (
          v_search IS NULL
          OR LOWER(p.`PurchaseCode`) COLLATE utf8mb4_unicode_ci LIKE v_search
          OR LOWER(COALESCE(NULLIF(TRIM(vp.`business_name`), ''), NULLIF(TRIM(vu.`FullName`), ''), '')) COLLATE utf8mb4_unicode_ci LIKE v_search
          OR LOWER(COALESCE(NULLIF(TRIM(v.`VendorCode`), ''), NULLIF(TRIM(vp.`vendor_code`), ''), '')) COLLATE utf8mb4_unicode_ci LIKE v_search
          OR LOWER(COALESCE(NULLIF(TRIM(vp.`mobile`), ''), NULLIF(TRIM(vu.`Mobile`), ''), '')) COLLATE utf8mb4_unicode_ci LIKE v_search
          OR LOWER(p.`CropName`) COLLATE utf8mb4_unicode_ci LIKE v_search
          OR LOWER(COALESCE(p.`CropVariety`, '')) COLLATE utf8mb4_unicode_ci LIKE v_search
      )
    ORDER BY p.`PurchaseDate` DESC, p.`Id` DESC
    LIMIT v_size OFFSET v_offset;
END$$

DROP PROCEDURE IF EXISTS `sp_MiddlemanGetIncomingVendorOrderById`$$
CREATE PROCEDURE `sp_MiddlemanGetIncomingVendorOrderById`(
    IN p_middleman_user_id BIGINT,
    IN p_order_identifier VARCHAR(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
)
BEGIN
    DECLARE v_mm_mob_user VARCHAR(20) COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_mm_mob_prof VARCHAR(20) COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_mm_code_prof VARCHAR(50) COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_mm_code_tbl VARCHAR(50) COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_mm_row_id BIGINT DEFAULT 0;
    DECLARE v_clean_id VARCHAR(64) COLLATE utf8mb4_unicode_ci DEFAULT TRIM(COALESCE(p_order_identifier, ''));

    SELECT RIGHT(REGEXP_REPLACE(COALESCE(`Mobile`, ''), '[^0-9]', ''), 10)
      INTO v_mm_mob_user FROM `Users` WHERE `Id` = p_middleman_user_id LIMIT 1;

    SELECT RIGHT(REGEXP_REPLACE(COALESCE(`Mobile`, ''), '[^0-9]', ''), 10),
           COALESCE(`MiddlemanPortalId`, '')
      INTO v_mm_mob_prof, v_mm_code_prof FROM `MiddlemanProfiles` WHERE `UserId` = p_middleman_user_id LIMIT 1;

    SELECT `Id`, COALESCE(`MiddlemanPortalId`, '')
      INTO v_mm_row_id, v_mm_code_tbl FROM `Middleman` WHERE `UserId` = p_middleman_user_id LIMIT 1;

    SELECT
        p.`Id` AS OrderId,
        p.`PurchaseCode` AS OrderCode,
        p.`PurchaseDate` AS OrderDate,
        'Vendor' AS OrderSource,
        vm.`VendorId` AS VendorId,
        COALESCE(NULLIF(TRIM(v.`VendorCode`), ''), NULLIF(TRIM(vp.`vendor_code`), ''), CONCAT('VEN-', LPAD(vm.`VendorId`, 4, '0'))) AS VendorCode,
        COALESCE(NULLIF(TRIM(vp.`business_name`), ''), NULLIF(TRIM(vu.`FullName`), ''), CONCAT('Vendor #', vm.`VendorId`)) AS VendorName,
        COALESCE(NULLIF(TRIM(vp.`owner_name`), ''), NULLIF(TRIM(vu.`FullName`), ''), '') AS VendorContactPerson,
        COALESCE(NULLIF(TRIM(vp.`mobile`), ''), NULLIF(TRIM(vu.`Mobile`), ''), '') AS VendorMobile,
        COALESCE(NULLIF(TRIM(vp.`email`), ''), NULLIF(TRIM(vu.`Email`), ''), '') AS VendorEmail,
        CAST(NULL AS SIGNED) AS ProductId,
        p.`CropName` AS ProductName,
        NULLIF(TRIM(p.`CropVariety`), '') AS ProductDescription,
        p.`Quantity` AS Quantity,
        p.`Unit` AS Unit,
        p.`RatePerUnit` AS UnitPrice,
        p.`TotalAmount` AS TotalAmount,
        ROUND(GREATEST(0, p.`TotalAmount` - p.`DueAmount`), 2) AS PaidAmount,
        p.`DueAmount` AS DueAmount,
        p.`PaymentStatus` AS PaymentStatus,
        p.`BillNumber` AS BillNumber,
        NULLIF(TRIM(CONCAT_WS(', ',
            NULLIF(TRIM(vp.`business_address`), ''),
            NULLIF(TRIM(vp.`district`), ''),
            NULLIF(TRIM(vp.`state`), ''),
            NULLIF(TRIM(vp.`pin_code`), '')
        )), '') AS DeliveryAddress,
        (SELECT vo.`otp_status`
           FROM `vp_otp_confirmations` vo
          WHERE vo.`party_category` = 'Middleman'
            AND LOWER(TRIM(vo.`transaction_code`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(p.`PurchaseCode`)) COLLATE utf8mb4_unicode_ci
          ORDER BY vo.`id` DESC LIMIT 1) AS OtpStatus,
        COALESCE(NULLIF(TRIM(p.`OrderStatus`), ''), 'Pending') AS OrderStatus,
        CAST(NULL AS CHAR) AS OrderNotes,
        CAST(NULL AS CHAR) AS SupportingDocuments,
        p.`RejectionReason` AS RejectionReason,
        p.`DecisionAt` AS DecisionAt,
        p.`DecisionByUserId` AS DecisionByUserId,
        du.`FullName` AS DecisionByName,
        p.`CreatedAt` AS CreatedAt
    FROM `vendor_middleman_purchases` p
    INNER JOIN `vendor_middlemen` vm ON vm.`Id` = p.`MiddlemanId`
    LEFT JOIN `Vendors` v ON v.`Id` = vm.`VendorId`
    LEFT JOIN `Users` vu ON vu.`Id` = v.`UserId`
    LEFT JOIN (
        SELECT `vendor_id`, MIN(`vendor_code`) AS `vendor_code`, MIN(`business_name`) AS `business_name`,
               MIN(`owner_name`) AS `owner_name`, MIN(`mobile`) AS `mobile`, MIN(`email`) AS `email`,
               MIN(`business_address`) AS `business_address`, MIN(`district`) AS `district`,
               MIN(`state`) AS `state`, MIN(`pin_code`) AS `pin_code`
        FROM `vendor_profiles` WHERE `vendor_id` IS NOT NULL GROUP BY `vendor_id`
    ) vp ON vp.`vendor_id` = vm.`VendorId`
    LEFT JOIN `Users` du ON du.`Id` = p.`DecisionByUserId`
    WHERE LOWER(COALESCE(p.`PaymentStatus`, '')) <> 'draft'
      AND (
          (v_clean_id REGEXP '^[0-9]+$' AND p.`Id` = CAST(v_clean_id AS UNSIGNED))
          OR LOWER(TRIM(p.`PurchaseCode`)) COLLATE utf8mb4_unicode_ci = LOWER(v_clean_id) COLLATE utf8mb4_unicode_ci
      )
      AND (
          (v_mm_mob_user <> '' AND RIGHT(REGEXP_REPLACE(COALESCE(vm.`MobileNumber`, ''), '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci = v_mm_mob_user)
          OR (v_mm_mob_prof <> '' AND RIGHT(REGEXP_REPLACE(COALESCE(vm.`MobileNumber`, ''), '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci = v_mm_mob_prof)
          OR (v_mm_code_prof <> '' AND LOWER(TRIM(COALESCE(vm.`MiddlemanCode`, ''))) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_mm_code_prof)) COLLATE utf8mb4_unicode_ci)
          OR (v_mm_code_tbl <> '' AND LOWER(TRIM(COALESCE(vm.`MiddlemanCode`, ''))) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_mm_code_tbl)) COLLATE utf8mb4_unicode_ci)
          OR EXISTS (
              SELECT 1 FROM `vendor_middleman_links` vml
               WHERE vml.`VendorMiddlemanId` = vm.`Id`
                 AND (vml.`MiddlemanId` = p_middleman_user_id OR (v_mm_row_id > 0 AND vml.`MiddlemanId` = v_mm_row_id))
          )
      )
      AND NOT EXISTS (
          SELECT 1 FROM `middleman_vendor_sales` mvs
          WHERE mvs.`middleman_id` = p_middleman_user_id
            AND LOWER(TRIM(mvs.`sale_id`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(p.`PurchaseCode`)) COLLATE utf8mb4_unicode_ci
      )
    LIMIT 1;
END$$

DROP PROCEDURE IF EXISTS `sp_MiddlemanAcceptIncomingVendorOrder`$$
CREATE PROCEDURE `sp_MiddlemanAcceptIncomingVendorOrder`(
    IN p_middleman_user_id BIGINT,
    IN p_order_identifier VARCHAR(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
)
BEGIN
    DECLARE v_mm_mob_user VARCHAR(20) COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_mm_mob_prof VARCHAR(20) COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_mm_code_prof VARCHAR(50) COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_mm_code_tbl VARCHAR(50) COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_mm_row_id BIGINT DEFAULT 0;
    DECLARE v_clean_id VARCHAR(64) COLLATE utf8mb4_unicode_ci DEFAULT TRIM(COALESCE(p_order_identifier, ''));
    DECLARE v_order_id BIGINT DEFAULT NULL;
    DECLARE v_order_code VARCHAR(50) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_cur_status VARCHAR(20) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_now DATETIME(6);
    DECLARE v_msg VARCHAR(255) COLLATE utf8mb4_unicode_ci;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        RESIGNAL;
    END;

    IF v_clean_id = '' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '400|Order identifier is required.';
    END IF;

    SELECT RIGHT(REGEXP_REPLACE(COALESCE(`Mobile`, ''), '[^0-9]', ''), 10)
      INTO v_mm_mob_user FROM `Users` WHERE `Id` = p_middleman_user_id LIMIT 1;

    SELECT RIGHT(REGEXP_REPLACE(COALESCE(`Mobile`, ''), '[^0-9]', ''), 10),
           COALESCE(`MiddlemanPortalId`, '')
      INTO v_mm_mob_prof, v_mm_code_prof FROM `MiddlemanProfiles` WHERE `UserId` = p_middleman_user_id LIMIT 1;

    SELECT `Id`, COALESCE(`MiddlemanPortalId`, '')
      INTO v_mm_row_id, v_mm_code_tbl FROM `Middleman` WHERE `UserId` = p_middleman_user_id LIMIT 1;

    START TRANSACTION;

    SELECT p.`Id`, p.`PurchaseCode`, COALESCE(NULLIF(TRIM(p.`OrderStatus`), ''), 'Pending')
      INTO v_order_id, v_order_code, v_cur_status
      FROM `vendor_middleman_purchases` p
      INNER JOIN `vendor_middlemen` vm ON vm.`Id` = p.`MiddlemanId`
     WHERE LOWER(COALESCE(p.`PaymentStatus`, '')) <> 'draft'
       AND (
           (v_clean_id REGEXP '^[0-9]+$' AND p.`Id` = CAST(v_clean_id AS UNSIGNED))
           OR LOWER(TRIM(p.`PurchaseCode`)) COLLATE utf8mb4_unicode_ci = LOWER(v_clean_id) COLLATE utf8mb4_unicode_ci
       )
       AND (
           (v_mm_mob_user <> '' AND RIGHT(REGEXP_REPLACE(COALESCE(vm.`MobileNumber`, ''), '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci = v_mm_mob_user)
           OR (v_mm_mob_prof <> '' AND RIGHT(REGEXP_REPLACE(COALESCE(vm.`MobileNumber`, ''), '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci = v_mm_mob_prof)
           OR (v_mm_code_prof <> '' AND LOWER(TRIM(COALESCE(vm.`MiddlemanCode`, ''))) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_mm_code_prof)) COLLATE utf8mb4_unicode_ci)
           OR (v_mm_code_tbl <> '' AND LOWER(TRIM(COALESCE(vm.`MiddlemanCode`, ''))) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_mm_code_tbl)) COLLATE utf8mb4_unicode_ci)
           OR (v_mm_row_id > 0 AND EXISTS (
               SELECT 1 FROM `vendor_middleman_links` vml WHERE vml.`VendorMiddlemanId` = vm.`Id` AND vml.`MiddlemanId` = v_mm_row_id
           ))
       )
       AND NOT EXISTS (
           SELECT 1 FROM `middleman_vendor_sales` mvs
           WHERE mvs.`middleman_id` = p_middleman_user_id
             AND LOWER(TRIM(mvs.`sale_id`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(p.`PurchaseCode`)) COLLATE utf8mb4_unicode_ci
       )
     LIMIT 1
     FOR UPDATE;

    IF v_order_id IS NULL THEN
        ROLLBACK;
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '404|Incoming vendor order not found.';
    END IF;

    IF LOWER(v_cur_status) <> 'pending' THEN
        ROLLBACK;
        SET v_msg = CONCAT('409|Only pending orders can be accepted. This order is already ', v_cur_status, '.');
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = v_msg;
    END IF;

    SET v_now = UTC_TIMESTAMP(6);

    UPDATE `vendor_middleman_purchases`
       SET `OrderStatus` = 'Accepted',
           `RejectionReason` = NULL,
           `DecisionAt` = v_now,
           `DecisionByUserId` = p_middleman_user_id
     WHERE `Id` = v_order_id
       AND COALESCE(NULLIF(TRIM(`OrderStatus`), ''), 'Pending') = 'Pending';

    IF ROW_COUNT() = 0 THEN
        ROLLBACK;
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '409|Order is no longer pending.';
    END IF;

    -- Keep existing vp_otp_confirmations status in sync
    UPDATE `vp_otp_confirmations`
       SET `otp_status` = 'Confirmed',
           `confirmed_at` = COALESCE(`confirmed_at`, v_now),
           `updated_at` = v_now
     WHERE `party_category` = 'Middleman'
       AND LOWER(TRIM(`transaction_code`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_order_code)) COLLATE utf8mb4_unicode_ci
       AND LOWER(COALESCE(`otp_status`, '')) NOT IN ('confirmed', 'verified', 'rejected');

    COMMIT;

    CALL `sp_MiddlemanGetIncomingVendorOrderById`(p_middleman_user_id, CAST(v_order_id AS CHAR));
END$$

DROP PROCEDURE IF EXISTS `sp_MiddlemanRejectIncomingVendorOrder`$$
CREATE PROCEDURE `sp_MiddlemanRejectIncomingVendorOrder`(
    IN p_middleman_user_id BIGINT,
    IN p_order_identifier VARCHAR(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_rejection_reason VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
)
BEGIN
    DECLARE v_mm_mob_user VARCHAR(20) COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_mm_mob_prof VARCHAR(20) COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_mm_code_prof VARCHAR(50) COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_mm_code_tbl VARCHAR(50) COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_mm_row_id BIGINT DEFAULT 0;
    DECLARE v_clean_id VARCHAR(64) COLLATE utf8mb4_unicode_ci DEFAULT TRIM(COALESCE(p_order_identifier, ''));
    DECLARE v_clean_reason VARCHAR(500) COLLATE utf8mb4_unicode_ci DEFAULT TRIM(COALESCE(p_rejection_reason, ''));
    DECLARE v_order_id BIGINT DEFAULT NULL;
    DECLARE v_order_code VARCHAR(50) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_cur_status VARCHAR(20) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_now DATETIME(6);
    DECLARE v_msg VARCHAR(255) COLLATE utf8mb4_unicode_ci;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        RESIGNAL;
    END;

    IF v_clean_id = '' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '400|Order identifier is required.';
    END IF;
    IF CHAR_LENGTH(v_clean_reason) < 3 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '400|A valid rejection reason (at least 3 characters) is required.';
    END IF;

    SELECT RIGHT(REGEXP_REPLACE(COALESCE(`Mobile`, ''), '[^0-9]', ''), 10)
      INTO v_mm_mob_user FROM `Users` WHERE `Id` = p_middleman_user_id LIMIT 1;

    SELECT RIGHT(REGEXP_REPLACE(COALESCE(`Mobile`, ''), '[^0-9]', ''), 10),
           COALESCE(`MiddlemanPortalId`, '')
      INTO v_mm_mob_prof, v_mm_code_prof FROM `MiddlemanProfiles` WHERE `UserId` = p_middleman_user_id LIMIT 1;

    SELECT `Id`, COALESCE(`MiddlemanPortalId`, '')
      INTO v_mm_row_id, v_mm_code_tbl FROM `Middleman` WHERE `UserId` = p_middleman_user_id LIMIT 1;

    START TRANSACTION;

    SELECT p.`Id`, p.`PurchaseCode`, COALESCE(NULLIF(TRIM(p.`OrderStatus`), ''), 'Pending')
      INTO v_order_id, v_order_code, v_cur_status
      FROM `vendor_middleman_purchases` p
      INNER JOIN `vendor_middlemen` vm ON vm.`Id` = p.`MiddlemanId`
     WHERE LOWER(COALESCE(p.`PaymentStatus`, '')) <> 'draft'
       AND (
           (v_clean_id REGEXP '^[0-9]+$' AND p.`Id` = CAST(v_clean_id AS UNSIGNED))
           OR LOWER(TRIM(p.`PurchaseCode`)) COLLATE utf8mb4_unicode_ci = LOWER(v_clean_id) COLLATE utf8mb4_unicode_ci
       )
       AND (
           (v_mm_mob_user <> '' AND RIGHT(REGEXP_REPLACE(COALESCE(vm.`MobileNumber`, ''), '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci = v_mm_mob_user)
           OR (v_mm_mob_prof <> '' AND RIGHT(REGEXP_REPLACE(COALESCE(vm.`MobileNumber`, ''), '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci = v_mm_mob_prof)
           OR (v_mm_code_prof <> '' AND LOWER(TRIM(COALESCE(vm.`MiddlemanCode`, ''))) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_mm_code_prof)) COLLATE utf8mb4_unicode_ci)
           OR (v_mm_code_tbl <> '' AND LOWER(TRIM(COALESCE(vm.`MiddlemanCode`, ''))) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_mm_code_tbl)) COLLATE utf8mb4_unicode_ci)
           OR (v_mm_row_id > 0 AND EXISTS (
               SELECT 1 FROM `vendor_middleman_links` vml WHERE vml.`VendorMiddlemanId` = vm.`Id` AND vml.`MiddlemanId` = v_mm_row_id
           ))
       )
       AND NOT EXISTS (
           SELECT 1 FROM `middleman_vendor_sales` mvs
           WHERE mvs.`middleman_id` = p_middleman_user_id
             AND LOWER(TRIM(mvs.`sale_id`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(p.`PurchaseCode`)) COLLATE utf8mb4_unicode_ci
       )
     LIMIT 1
     FOR UPDATE;

    IF v_order_id IS NULL THEN
        ROLLBACK;
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '404|Incoming vendor order not found.';
    END IF;

    IF LOWER(v_cur_status) <> 'pending' THEN
        ROLLBACK;
        SET v_msg = CONCAT('409|Only pending orders can be rejected. This order is already ', v_cur_status, '.');
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = v_msg;
    END IF;

    SET v_now = UTC_TIMESTAMP(6);

    UPDATE `vendor_middleman_purchases`
       SET `OrderStatus` = 'Rejected',
           `RejectionReason` = v_clean_reason,
           `DecisionAt` = v_now,
           `DecisionByUserId` = p_middleman_user_id
     WHERE `Id` = v_order_id
       AND COALESCE(NULLIF(TRIM(`OrderStatus`), ''), 'Pending') = 'Pending';

    IF ROW_COUNT() = 0 THEN
        ROLLBACK;
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '409|Order is no longer pending.';
    END IF;

    UPDATE `vp_otp_confirmations`
       SET `otp_status` = 'Rejected',
           `updated_at` = v_now
     WHERE `party_category` = 'Middleman'
       AND LOWER(TRIM(`transaction_code`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_order_code)) COLLATE utf8mb4_unicode_ci
       AND LOWER(COALESCE(`otp_status`, '')) NOT IN ('confirmed', 'verified', 'rejected');

    COMMIT;

    CALL `sp_MiddlemanGetIncomingVendorOrderById`(p_middleman_user_id, CAST(v_order_id AS CHAR));
END$$

-- ============================================================================
-- 4. CUSTOMER INCOMING ORDERS SPs (EXISTING TABLES: vp_sales + middleman_sales)
--    Reads Customer-originated orders linked to Middleman via vp_sales.middleman_id
--    (vendor_id = 0) or middleman_sales (buyer_type='Customer', order_source='Customer Portal').
-- ============================================================================

DROP PROCEDURE IF EXISTS `sp_MiddlemanGetIncomingCustomerOrders`$$
CREATE PROCEDURE `sp_MiddlemanGetIncomingCustomerOrders`(
    IN p_middleman_user_id BIGINT,
    IN p_status VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_start_date DATETIME(6),
    IN p_end_date DATETIME(6),
    IN p_search VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_history_only TINYINT(1),
    IN p_page INT,
    IN p_page_size INT
)
BEGIN
    DECLARE v_status VARCHAR(20) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_search VARCHAR(160) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_page INT DEFAULT 1;
    DECLARE v_size INT DEFAULT 20;
    DECLARE v_offset INT DEFAULT 0;

    IF p_page IS NOT NULL AND p_page > 0 THEN SET v_page = p_page; END IF;
    IF p_page_size IS NOT NULL AND p_page_size > 0 THEN SET v_size = LEAST(p_page_size, 100); END IF;
    SET v_offset = (v_page - 1) * v_size;

    IF p_status IS NOT NULL AND TRIM(p_status) <> '' AND LOWER(TRIM(p_status)) <> 'all' THEN
        SET v_status = TRIM(p_status);
    END IF;
    IF p_search IS NOT NULL AND TRIM(p_search) <> '' THEN
        SET v_search = CONCAT('%', LOWER(TRIM(p_search)), '%');
    END IF;

    -- Result Set 1: Filtered counts from existing vp_sales (middleman_id) + middleman_sales (Customer Portal)
    SELECT
        COUNT(*) AS TotalCount,
        COALESCE(SUM(CASE WHEN unified.OrderStatus = 'Pending' THEN 1 ELSE 0 END), 0) AS PendingCount,
        COALESCE(SUM(CASE WHEN unified.OrderStatus = 'Accepted' THEN 1 ELSE 0 END), 0) AS AcceptedCount,
        COALESCE(SUM(CASE WHEN unified.OrderStatus = 'Rejected' THEN 1 ELSE 0 END), 0) AS RejectedCount
    FROM (
        SELECT
            v.`id` AS OrderId,
            COALESCE(NULLIF(TRIM(v.`order_code`), ''), v.`sale_code`) COLLATE utf8mb4_unicode_ci AS OrderCode,
            CAST(v.`sale_date` AS DATETIME(6)) AS OrderDate,
            COALESCE(NULLIF(TRIM(v.`customer_code`), ''), CONCAT('CUST-', LPAD(v.`customer_user_id`, 4, '0'))) COLLATE utf8mb4_unicode_ci AS CustomerCode,
            v.`customer_name` COLLATE utf8mb4_unicode_ci AS CustomerName,
            COALESCE(v.`customer_mobile`, '') COLLATE utf8mb4_unicode_ci AS CustomerMobile,
            COALESCE(si.`product_name`, 'Agricultural Produce') COLLATE utf8mb4_unicode_ci AS ProductName,
            COALESCE(si.`batch_code`, '') COLLATE utf8mb4_unicode_ci AS ProductDescription,
            CASE
                WHEN LOWER(COALESCE(v.`order_status`, '')) IN ('accepted', 'confirmed', 'processing', 'packed', 'shipped', 'delivered', 'completed') THEN 'Accepted'
                WHEN LOWER(COALESCE(v.`order_status`, '')) IN ('rejected', 'cancelled') OR LOWER(COALESCE(v.`otp_status`, '')) = 'rejected' THEN 'Rejected'
                ELSE 'Pending'
            END COLLATE utf8mb4_unicode_ci AS OrderStatus
        FROM `vp_sales` v
        LEFT JOIN (
            SELECT `sale_id`, MIN(`product_name`) AS `product_name`, MIN(`batch_code`) AS `batch_code`
            FROM `vp_sale_items` GROUP BY `sale_id`
        ) si ON si.`sale_id` = v.`id`
        WHERE v.`middleman_id` = p_middleman_user_id
          AND v.`vendor_id` = 0
          AND LOWER(COALESCE(v.`order_status`, '')) <> 'draft'
          AND NOT EXISTS (
              SELECT 1 FROM `middleman_sales` ms
              WHERE ms.`middleman_id` = p_middleman_user_id
                AND LOWER(TRIM(ms.`sale_code`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v.`sale_code`)) COLLATE utf8mb4_unicode_ci
          )
        UNION ALL
        SELECT
            ms.`id` AS OrderId,
            ms.`sale_code` COLLATE utf8mb4_unicode_ci AS OrderCode,
            CAST(ms.`sale_date` AS DATETIME(6)) AS OrderDate,
            ms.`buyer_id` COLLATE utf8mb4_unicode_ci AS CustomerCode,
            ms.`buyer_name` COLLATE utf8mb4_unicode_ci AS CustomerName,
            COALESCE(ms.`buyer_mobile`, '') COLLATE utf8mb4_unicode_ci AS CustomerMobile,
            ms.`crop_name` COLLATE utf8mb4_unicode_ci AS ProductName,
            COALESCE(ms.`variety`, '') COLLATE utf8mb4_unicode_ci AS ProductDescription,
            CASE
                WHEN LOWER(COALESCE(ms.`status`, '')) IN ('accepted', 'confirmed', 'completed')
                  OR LOWER(COALESCE(ms.`otp_status`, '')) IN ('confirmed', 'verified') THEN 'Accepted'
                WHEN LOWER(COALESCE(ms.`status`, '')) IN ('rejected', 'cancelled')
                  OR LOWER(COALESCE(ms.`otp_status`, '')) = 'rejected' THEN 'Rejected'
                ELSE 'Pending'
            END COLLATE utf8mb4_unicode_ci AS OrderStatus
        FROM `middleman_sales` ms
        WHERE ms.`middleman_id` = p_middleman_user_id
          AND LOWER(COALESCE(ms.`buyer_type`, '')) = 'customer'
          AND LOWER(COALESCE(ms.`order_source`, '')) = 'customer portal'
          AND LOWER(COALESCE(ms.`status`, '')) <> 'draft'
    ) unified
    WHERE (p_start_date IS NULL OR unified.OrderDate >= p_start_date)
      AND (p_end_date IS NULL OR unified.OrderDate < p_end_date)
      AND (p_history_only = 0 OR unified.OrderStatus IN ('Accepted', 'Rejected'))
      AND (v_status IS NULL OR LOWER(unified.OrderStatus) = LOWER(v_status))
      AND (
          v_search IS NULL
          OR LOWER(unified.OrderCode) COLLATE utf8mb4_unicode_ci LIKE v_search
          OR LOWER(unified.CustomerName) COLLATE utf8mb4_unicode_ci LIKE v_search
          OR LOWER(unified.CustomerCode) COLLATE utf8mb4_unicode_ci LIKE v_search
          OR LOWER(unified.CustomerMobile) COLLATE utf8mb4_unicode_ci LIKE v_search
          OR LOWER(unified.ProductName) COLLATE utf8mb4_unicode_ci LIKE v_search
          OR LOWER(unified.ProductDescription) COLLATE utf8mb4_unicode_ci LIKE v_search
      );

    -- Result Set 2: Paginated Customer incoming orders
    SELECT * FROM (
        SELECT
            v.`id` AS OrderId,
            COALESCE(NULLIF(TRIM(v.`order_code`), ''), v.`sale_code`) COLLATE utf8mb4_unicode_ci AS OrderCode,
            CAST(v.`sale_date` AS DATETIME(6)) AS OrderDate,
            'Customer' AS OrderSource,
            v.`customer_user_id` AS CustomerId,
            COALESCE(NULLIF(TRIM(v.`customer_code`), ''), NULLIF(TRIM(c.`CustomerCode`), ''), CONCAT('CUST-', LPAD(v.`customer_user_id`, 4, '0'))) COLLATE utf8mb4_unicode_ci AS CustomerCode,
            COALESCE(NULLIF(TRIM(v.`customer_name`), ''), cu.`FullName`, CONCAT('Customer #', v.`customer_user_id`)) COLLATE utf8mb4_unicode_ci AS CustomerName,
            COALESCE(NULLIF(TRIM(v.`customer_mobile`), ''), cu.`Mobile`, '') COLLATE utf8mb4_unicode_ci AS CustomerMobile,
            si.`finished_batch_id` AS ProductId,
            COALESCE(si.`product_name`, 'Agricultural Produce') COLLATE utf8mb4_unicode_ci AS ProductName,
            NULLIF(TRIM(si.`batch_code`), '') COLLATE utf8mb4_unicode_ci AS ProductDescription,
            COALESCE(si.`total_qty`, 0.00) AS Quantity,
            COALESCE(NULLIF(TRIM(si.`unit`), ''), 'Quintal') COLLATE utf8mb4_unicode_ci AS Unit,
            COALESCE(si.`price_per_unit`, 0.00) AS UnitPrice,
            v.`total_amount` AS TotalAmount,
            v.`payment_status` COLLATE utf8mb4_unicode_ci AS PaymentStatus,
            CASE
                WHEN LOWER(COALESCE(v.`order_status`, '')) IN ('accepted', 'confirmed', 'processing', 'packed', 'shipped', 'delivered', 'completed') THEN 'Accepted'
                WHEN LOWER(COALESCE(v.`order_status`, '')) IN ('rejected', 'cancelled') OR LOWER(COALESCE(v.`otp_status`, '')) = 'rejected' THEN 'Rejected'
                ELSE 'Pending'
            END COLLATE utf8mb4_unicode_ci AS OrderStatus,
            v.`cancel_reason` COLLATE utf8mb4_unicode_ci AS RejectionReason,
            CASE
                WHEN LOWER(COALESCE(v.`order_status`, '')) IN ('accepted', 'confirmed', 'processing', 'packed', 'shipped', 'delivered', 'completed', 'rejected', 'cancelled') THEN v.`updated_at`
                ELSE NULL
            END AS DecisionAt,
            CASE
                WHEN LOWER(COALESCE(v.`order_status`, '')) IN ('accepted', 'confirmed', 'processing', 'packed', 'shipped', 'delivered', 'completed', 'rejected', 'cancelled') THEN v.`middleman_id`
                ELSE NULL
            END AS DecisionByUserId,
            CASE
                WHEN LOWER(COALESCE(v.`order_status`, '')) IN ('accepted', 'confirmed', 'processing', 'packed', 'shipped', 'delivered', 'completed', 'rejected', 'cancelled') THEN mu.`FullName`
                ELSE NULL
            END COLLATE utf8mb4_unicode_ci AS DecisionByName
        FROM `vp_sales` v
        LEFT JOIN (
            SELECT `sale_id`,
                   MIN(`finished_batch_id`) AS `finished_batch_id`,
                   MIN(`product_name`) AS `product_name`,
                   MIN(`batch_code`) AS `batch_code`,
                   SUM(`quantity`) AS `total_qty`,
                   MIN(`unit`) AS `unit`,
                   MIN(`price_per_unit`) AS `price_per_unit`
            FROM `vp_sale_items` GROUP BY `sale_id`
        ) si ON si.`sale_id` = v.`id`
        LEFT JOIN `Users` cu ON cu.`Id` = v.`customer_user_id`
        LEFT JOIN `Customers` c ON c.`UserId` = v.`customer_user_id`
        LEFT JOIN `Users` mu ON mu.`Id` = v.`middleman_id`
        WHERE v.`middleman_id` = p_middleman_user_id
          AND v.`vendor_id` = 0
          AND LOWER(COALESCE(v.`order_status`, '')) <> 'draft'
          AND NOT EXISTS (
              SELECT 1 FROM `middleman_sales` ms
              WHERE ms.`middleman_id` = p_middleman_user_id
                AND LOWER(TRIM(ms.`sale_code`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v.`sale_code`)) COLLATE utf8mb4_unicode_ci
          )
        UNION ALL
        SELECT
            ms.`id` AS OrderId,
            ms.`sale_code` COLLATE utf8mb4_unicode_ci AS OrderCode,
            CAST(ms.`sale_date` AS DATETIME(6)) AS OrderDate,
            'Customer' AS OrderSource,
            COALESCE(c.`UserId`, 0) AS CustomerId,
            ms.`buyer_id` COLLATE utf8mb4_unicode_ci AS CustomerCode,
            ms.`buyer_name` COLLATE utf8mb4_unicode_ci AS CustomerName,
            COALESCE(ms.`buyer_mobile`, '') COLLATE utf8mb4_unicode_ci AS CustomerMobile,
            CAST(NULL AS SIGNED) AS ProductId,
            ms.`crop_name` COLLATE utf8mb4_unicode_ci AS ProductName,
            NULLIF(TRIM(ms.`variety`), '') COLLATE utf8mb4_unicode_ci AS ProductDescription,
            ms.`quantity` AS Quantity,
            ms.`unit` COLLATE utf8mb4_unicode_ci AS Unit,
            ms.`price_per_unit` AS UnitPrice,
            ms.`total_amount` AS TotalAmount,
            'Unpaid' COLLATE utf8mb4_unicode_ci AS PaymentStatus,
            CASE
                WHEN LOWER(COALESCE(ms.`status`, '')) IN ('accepted', 'confirmed', 'completed')
                  OR LOWER(COALESCE(ms.`otp_status`, '')) IN ('confirmed', 'verified') THEN 'Accepted'
                WHEN LOWER(COALESCE(ms.`status`, '')) IN ('rejected', 'cancelled')
                  OR LOWER(COALESCE(ms.`otp_status`, '')) = 'rejected' THEN 'Rejected'
                ELSE 'Pending'
            END COLLATE utf8mb4_unicode_ci AS OrderStatus,
            ms.`rejection_reason` COLLATE utf8mb4_unicode_ci AS RejectionReason,
            ms.`decision_at` AS DecisionAt,
            ms.`decision_by_user_id` AS DecisionByUserId,
            du.`FullName` COLLATE utf8mb4_unicode_ci AS DecisionByName
        FROM `middleman_sales` ms
        LEFT JOIN `Customers` c ON LOWER(TRIM(c.`CustomerCode`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(ms.`buyer_id`)) COLLATE utf8mb4_unicode_ci
        LEFT JOIN `Users` du ON du.`Id` = ms.`decision_by_user_id`
        WHERE ms.`middleman_id` = p_middleman_user_id
          AND LOWER(COALESCE(ms.`buyer_type`, '')) = 'customer'
          AND LOWER(COALESCE(ms.`order_source`, '')) = 'customer portal'
          AND LOWER(COALESCE(ms.`status`, '')) <> 'draft'
    ) unified
    WHERE (p_start_date IS NULL OR unified.OrderDate >= p_start_date)
      AND (p_end_date IS NULL OR unified.OrderDate < p_end_date)
      AND (p_history_only = 0 OR unified.OrderStatus IN ('Accepted', 'Rejected'))
      AND (v_status IS NULL OR LOWER(unified.OrderStatus) = LOWER(v_status))
      AND (
          v_search IS NULL
          OR LOWER(unified.OrderCode) COLLATE utf8mb4_unicode_ci LIKE v_search
          OR LOWER(unified.CustomerName) COLLATE utf8mb4_unicode_ci LIKE v_search
          OR LOWER(unified.CustomerCode) COLLATE utf8mb4_unicode_ci LIKE v_search
          OR LOWER(unified.CustomerMobile) COLLATE utf8mb4_unicode_ci LIKE v_search
          OR LOWER(unified.ProductName) COLLATE utf8mb4_unicode_ci LIKE v_search
          OR LOWER(COALESCE(unified.ProductDescription, '')) COLLATE utf8mb4_unicode_ci LIKE v_search
      )
    ORDER BY unified.OrderDate DESC, unified.OrderId DESC
    LIMIT v_size OFFSET v_offset;
END$$

DROP PROCEDURE IF EXISTS `sp_MiddlemanGetIncomingCustomerOrderById`$$
CREATE PROCEDURE `sp_MiddlemanGetIncomingCustomerOrderById`(
    IN p_middleman_user_id BIGINT,
    IN p_order_identifier VARCHAR(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
)
BEGIN
    DECLARE v_clean_id VARCHAR(64) COLLATE utf8mb4_unicode_ci DEFAULT TRIM(COALESCE(p_order_identifier, ''));

    SELECT * FROM (
        SELECT
            v.`id` AS OrderId,
            COALESCE(NULLIF(TRIM(v.`order_code`), ''), v.`sale_code`) COLLATE utf8mb4_unicode_ci AS OrderCode,
            CAST(v.`sale_date` AS DATETIME(6)) AS OrderDate,
            'Customer' AS OrderSource,
            v.`customer_user_id` AS CustomerId,
            COALESCE(NULLIF(TRIM(v.`customer_code`), ''), NULLIF(TRIM(c.`CustomerCode`), ''), CONCAT('CUST-', LPAD(v.`customer_user_id`, 4, '0'))) COLLATE utf8mb4_unicode_ci AS CustomerCode,
            COALESCE(NULLIF(TRIM(v.`customer_name`), ''), cu.`FullName`, CONCAT('Customer #', v.`customer_user_id`)) COLLATE utf8mb4_unicode_ci AS CustomerName,
            COALESCE(NULLIF(TRIM(v.`customer_mobile`), ''), cu.`Mobile`, '') COLLATE utf8mb4_unicode_ci AS CustomerMobile,
            COALESCE(NULLIF(TRIM(v.`customer_email`), ''), cu.`Email`, '') COLLATE utf8mb4_unicode_ci AS CustomerEmail,
            si.`finished_batch_id` AS ProductId,
            COALESCE(si.`product_name`, 'Agricultural Produce') COLLATE utf8mb4_unicode_ci AS ProductName,
            NULLIF(TRIM(si.`batch_code`), '') COLLATE utf8mb4_unicode_ci AS ProductDescription,
            COALESCE(si.`total_qty`, 0.00) AS Quantity,
            COALESCE(NULLIF(TRIM(si.`unit`), ''), 'Quintal') COLLATE utf8mb4_unicode_ci AS Unit,
            COALESCE(si.`price_per_unit`, 0.00) AS UnitPrice,
            v.`total_amount` AS TotalAmount,
            COALESCE(NULLIF(TRIM(v.`delivery_address`), ''),
                     NULLIF(TRIM(CONCAT_WS(', ', NULLIF(TRIM(cp.`address`), ''), NULLIF(TRIM(cp.`district`), ''), NULLIF(TRIM(cp.`state`), ''), NULLIF(TRIM(cp.`pin_code`), ''))), '')) COLLATE utf8mb4_unicode_ci AS DeliveryAddress,
            v.`payment_terms` COLLATE utf8mb4_unicode_ci AS PaymentMethod,
            v.`payment_status` COLLATE utf8mb4_unicode_ci AS PaymentStatus,
            CASE
                WHEN LOWER(COALESCE(v.`order_status`, '')) IN ('accepted', 'confirmed', 'processing', 'packed', 'shipped', 'delivered', 'completed') THEN 'Accepted'
                WHEN LOWER(COALESCE(v.`order_status`, '')) IN ('rejected', 'cancelled') OR LOWER(COALESCE(v.`otp_status`, '')) = 'rejected' THEN 'Rejected'
                ELSE 'Pending'
            END COLLATE utf8mb4_unicode_ci AS OrderStatus,
            v.`notes` COLLATE utf8mb4_unicode_ci AS OrderNotes,
            CAST(NULL AS CHAR) COLLATE utf8mb4_unicode_ci AS SupportingDocuments,
            v.`cancel_reason` COLLATE utf8mb4_unicode_ci AS RejectionReason,
            CASE
                WHEN LOWER(COALESCE(v.`order_status`, '')) IN ('accepted', 'confirmed', 'processing', 'packed', 'shipped', 'delivered', 'completed', 'rejected', 'cancelled') THEN v.`updated_at`
                ELSE NULL
            END AS DecisionAt,
            CASE
                WHEN LOWER(COALESCE(v.`order_status`, '')) IN ('accepted', 'confirmed', 'processing', 'packed', 'shipped', 'delivered', 'completed', 'rejected', 'cancelled') THEN v.`middleman_id`
                ELSE NULL
            END AS DecisionByUserId,
            CASE
                WHEN LOWER(COALESCE(v.`order_status`, '')) IN ('accepted', 'confirmed', 'processing', 'packed', 'shipped', 'delivered', 'completed', 'rejected', 'cancelled') THEN mu.`FullName`
                ELSE NULL
            END COLLATE utf8mb4_unicode_ci AS DecisionByName,
            v.`created_at` AS CreatedAt
        FROM `vp_sales` v
        LEFT JOIN (
            SELECT `sale_id`,
                   MIN(`finished_batch_id`) AS `finished_batch_id`,
                   MIN(`product_name`) AS `product_name`,
                   MIN(`batch_code`) AS `batch_code`,
                   SUM(`quantity`) AS `total_qty`,
                   MIN(`unit`) AS `unit`,
                   MIN(`price_per_unit`) AS `price_per_unit`
            FROM `vp_sale_items` GROUP BY `sale_id`
        ) si ON si.`sale_id` = v.`id`
        LEFT JOIN `Users` cu ON cu.`Id` = v.`customer_user_id`
        LEFT JOIN `Customers` c ON c.`UserId` = v.`customer_user_id`
        LEFT JOIN `customer_profiles` cp ON cp.`user_id` = v.`customer_user_id`
        LEFT JOIN `Users` mu ON mu.`Id` = v.`middleman_id`
        WHERE v.`middleman_id` = p_middleman_user_id
          AND v.`vendor_id` = 0
          AND LOWER(COALESCE(v.`order_status`, '')) <> 'draft'
          AND (
              (v_clean_id REGEXP '^[0-9]+$' AND v.`id` = CAST(v_clean_id AS UNSIGNED))
              OR LOWER(TRIM(v.`order_code`)) COLLATE utf8mb4_unicode_ci = LOWER(v_clean_id) COLLATE utf8mb4_unicode_ci
              OR LOWER(TRIM(v.`sale_code`)) COLLATE utf8mb4_unicode_ci = LOWER(v_clean_id) COLLATE utf8mb4_unicode_ci
          )
          AND NOT EXISTS (
              SELECT 1 FROM `middleman_sales` ms
              WHERE ms.`middleman_id` = p_middleman_user_id
                AND LOWER(TRIM(ms.`sale_code`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v.`sale_code`)) COLLATE utf8mb4_unicode_ci
          )
        UNION ALL
        SELECT
            ms.`id` AS OrderId,
            ms.`sale_code` COLLATE utf8mb4_unicode_ci AS OrderCode,
            CAST(ms.`sale_date` AS DATETIME(6)) AS OrderDate,
            'Customer' AS OrderSource,
            COALESCE(c.`UserId`, 0) AS CustomerId,
            ms.`buyer_id` COLLATE utf8mb4_unicode_ci AS CustomerCode,
            ms.`buyer_name` COLLATE utf8mb4_unicode_ci AS CustomerName,
            COALESCE(ms.`buyer_mobile`, '') COLLATE utf8mb4_unicode_ci AS CustomerMobile,
            COALESCE(cu.`Email`, '') COLLATE utf8mb4_unicode_ci AS CustomerEmail,
            CAST(NULL AS SIGNED) AS ProductId,
            ms.`crop_name` COLLATE utf8mb4_unicode_ci AS ProductName,
            NULLIF(TRIM(ms.`variety`), '') COLLATE utf8mb4_unicode_ci AS ProductDescription,
            ms.`quantity` AS Quantity,
            ms.`unit` COLLATE utf8mb4_unicode_ci AS Unit,
            ms.`price_per_unit` AS UnitPrice,
            ms.`total_amount` AS TotalAmount,
            ms.`delivery_address` COLLATE utf8mb4_unicode_ci AS DeliveryAddress,
            CAST(NULL AS CHAR) COLLATE utf8mb4_unicode_ci AS PaymentMethod,
            'Unpaid' COLLATE utf8mb4_unicode_ci AS PaymentStatus,
            CASE
                WHEN LOWER(COALESCE(ms.`status`, '')) IN ('accepted', 'confirmed', 'completed')
                  OR LOWER(COALESCE(ms.`otp_status`, '')) IN ('confirmed', 'verified') THEN 'Accepted'
                WHEN LOWER(COALESCE(ms.`status`, '')) IN ('rejected', 'cancelled')
                  OR LOWER(COALESCE(ms.`otp_status`, '')) = 'rejected' THEN 'Rejected'
                ELSE 'Pending'
            END COLLATE utf8mb4_unicode_ci AS OrderStatus,
            ms.`notes` COLLATE utf8mb4_unicode_ci AS OrderNotes,
            CAST(NULL AS CHAR) COLLATE utf8mb4_unicode_ci AS SupportingDocuments,
            ms.`rejection_reason` COLLATE utf8mb4_unicode_ci AS RejectionReason,
            ms.`decision_at` AS DecisionAt,
            ms.`decision_by_user_id` AS DecisionByUserId,
            du.`FullName` COLLATE utf8mb4_unicode_ci AS DecisionByName,
            ms.`created_at` AS CreatedAt
        FROM `middleman_sales` ms
        LEFT JOIN `Customers` c ON LOWER(TRIM(c.`CustomerCode`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(ms.`buyer_id`)) COLLATE utf8mb4_unicode_ci
        LEFT JOIN `Users` cu ON cu.`Id` = c.`UserId`
        LEFT JOIN `Users` du ON du.`Id` = ms.`decision_by_user_id`
        WHERE ms.`middleman_id` = p_middleman_user_id
          AND LOWER(COALESCE(ms.`buyer_type`, '')) = 'customer'
          AND LOWER(COALESCE(ms.`order_source`, '')) = 'customer portal'
          AND LOWER(COALESCE(ms.`status`, '')) <> 'draft'
          AND (
              (v_clean_id REGEXP '^[0-9]+$' AND ms.`id` = CAST(v_clean_id AS UNSIGNED))
              OR LOWER(TRIM(ms.`sale_code`)) COLLATE utf8mb4_unicode_ci = LOWER(v_clean_id) COLLATE utf8mb4_unicode_ci
          )
    ) unified
    LIMIT 1;
END$$

DROP PROCEDURE IF EXISTS `sp_MiddlemanAcceptIncomingCustomerOrder`$$
CREATE PROCEDURE `sp_MiddlemanAcceptIncomingCustomerOrder`(
    IN p_middleman_user_id BIGINT,
    IN p_order_identifier VARCHAR(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
)
BEGIN
    DECLARE v_clean_id VARCHAR(64) COLLATE utf8mb4_unicode_ci DEFAULT TRIM(COALESCE(p_order_identifier, ''));
    DECLARE v_vp_id BIGINT DEFAULT NULL;
    DECLARE v_vp_code VARCHAR(50) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_vp_status VARCHAR(30) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_ms_id BIGINT DEFAULT NULL;
    DECLARE v_ms_code VARCHAR(50) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_ms_status VARCHAR(50) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_ms_otp VARCHAR(50) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_now DATETIME(6);
    DECLARE v_msg VARCHAR(255) COLLATE utf8mb4_unicode_ci;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        RESIGNAL;
    END;

    IF v_clean_id = '' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '400|Order identifier is required.';
    END IF;

    START TRANSACTION;

    -- Check vp_sales first (existing Customer Portal order table with middleman_id)
    SELECT v.`id`, COALESCE(NULLIF(TRIM(v.`order_code`), ''), v.`sale_code`), v.`order_status`
      INTO v_vp_id, v_vp_code, v_vp_status
      FROM `vp_sales` v
     WHERE v.`middleman_id` = p_middleman_user_id
       AND v.`vendor_id` = 0
       AND LOWER(COALESCE(v.`order_status`, '')) <> 'draft'
       AND (
           (v_clean_id REGEXP '^[0-9]+$' AND v.`id` = CAST(v_clean_id AS UNSIGNED))
           OR LOWER(TRIM(v.`order_code`)) COLLATE utf8mb4_unicode_ci = LOWER(v_clean_id) COLLATE utf8mb4_unicode_ci
           OR LOWER(TRIM(v.`sale_code`)) COLLATE utf8mb4_unicode_ci = LOWER(v_clean_id) COLLATE utf8mb4_unicode_ci
       )
       AND NOT EXISTS (
           SELECT 1 FROM `middleman_sales` ms
           WHERE ms.`middleman_id` = p_middleman_user_id
             AND LOWER(TRIM(ms.`sale_code`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v.`sale_code`)) COLLATE utf8mb4_unicode_ci
       )
     LIMIT 1
     FOR UPDATE;

    IF v_vp_id IS NOT NULL THEN
        IF LOWER(COALESCE(v_vp_status, '')) NOT IN ('new', 'pending', 'pending confirmation') THEN
            ROLLBACK;
            SET v_msg = CONCAT('409|Only pending orders can be accepted. This order is already ', v_vp_status, '.');
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = v_msg;
        END IF;

        SET v_now = UTC_TIMESTAMP(6);
        UPDATE `vp_sales`
           SET `order_status` = 'Accepted',
               `otp_status` = 'Confirmed',
               `cancel_reason` = NULL,
               `updated_at` = v_now
         WHERE `id` = v_vp_id
           AND `middleman_id` = p_middleman_user_id
           AND LOWER(COALESCE(`order_status`, '')) IN ('new', 'pending', 'pending confirmation');

        IF ROW_COUNT() = 0 THEN
            ROLLBACK;
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '409|Order is no longer pending.';
        END IF;

        COMMIT;
        CALL `sp_MiddlemanGetIncomingCustomerOrderById`(p_middleman_user_id, v_vp_code);
    ELSE
        -- Check middleman_sales (existing Customer sales table where order_source = 'Customer Portal')
        SELECT ms.`id`, ms.`sale_code`, ms.`status`, ms.`otp_status`
          INTO v_ms_id, v_ms_code, v_ms_status, v_ms_otp
          FROM `middleman_sales` ms
         WHERE ms.`middleman_id` = p_middleman_user_id
           AND LOWER(COALESCE(ms.`buyer_type`, '')) = 'customer'
           AND LOWER(COALESCE(ms.`order_source`, '')) = 'customer portal'
           AND LOWER(COALESCE(ms.`status`, '')) <> 'draft'
           AND (
               (v_clean_id REGEXP '^[0-9]+$' AND ms.`id` = CAST(v_clean_id AS UNSIGNED))
               OR LOWER(TRIM(ms.`sale_code`)) COLLATE utf8mb4_unicode_ci = LOWER(v_clean_id) COLLATE utf8mb4_unicode_ci
           )
         LIMIT 1
         FOR UPDATE;

        IF v_ms_id IS NULL THEN
            ROLLBACK;
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '404|Incoming customer order not found.';
        END IF;

        IF LOWER(COALESCE(v_ms_status, '')) IN ('accepted', 'confirmed', 'completed', 'rejected', 'cancelled')
           OR LOWER(COALESCE(v_ms_otp, '')) IN ('confirmed', 'verified', 'rejected') THEN
            ROLLBACK;
            SET v_msg = CONCAT('409|Only pending orders can be accepted. This order is already ', v_ms_status, '.');
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = v_msg;
        END IF;

        SET v_now = UTC_TIMESTAMP(6);
        UPDATE `middleman_sales`
           SET `status` = 'Accepted',
               `otp_status` = 'Confirmed',
               `confirmation_date` = v_now,
               `rejection_reason` = NULL,
               `decision_at` = v_now,
               `decision_by_user_id` = p_middleman_user_id,
               `updated_at` = v_now
         WHERE `id` = v_ms_id
           AND `middleman_id` = p_middleman_user_id
           AND LOWER(COALESCE(`status`, '')) NOT IN ('accepted', 'confirmed', 'completed', 'rejected', 'cancelled');

        IF ROW_COUNT() = 0 THEN
            ROLLBACK;
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '409|Order is no longer pending.';
        END IF;

        COMMIT;
        CALL `sp_MiddlemanGetIncomingCustomerOrderById`(p_middleman_user_id, v_ms_code);
    END IF;
END$$

DROP PROCEDURE IF EXISTS `sp_MiddlemanRejectIncomingCustomerOrder`$$
CREATE PROCEDURE `sp_MiddlemanRejectIncomingCustomerOrder`(
    IN p_middleman_user_id BIGINT,
    IN p_order_identifier VARCHAR(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_rejection_reason VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
)
BEGIN
    DECLARE v_clean_id VARCHAR(64) COLLATE utf8mb4_unicode_ci DEFAULT TRIM(COALESCE(p_order_identifier, ''));
    DECLARE v_clean_reason VARCHAR(500) COLLATE utf8mb4_unicode_ci DEFAULT TRIM(COALESCE(p_rejection_reason, ''));
    DECLARE v_vp_id BIGINT DEFAULT NULL;
    DECLARE v_vp_code VARCHAR(50) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_vp_status VARCHAR(30) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_ms_id BIGINT DEFAULT NULL;
    DECLARE v_ms_code VARCHAR(50) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_ms_status VARCHAR(50) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_ms_otp VARCHAR(50) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_now DATETIME(6);
    DECLARE v_msg VARCHAR(255) COLLATE utf8mb4_unicode_ci;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        RESIGNAL;
    END;

    IF v_clean_id = '' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '400|Order identifier is required.';
    END IF;
    IF CHAR_LENGTH(v_clean_reason) < 3 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '400|A valid rejection reason (at least 3 characters) is required.';
    END IF;

    START TRANSACTION;

    SELECT v.`id`, COALESCE(NULLIF(TRIM(v.`order_code`), ''), v.`sale_code`), v.`order_status`
      INTO v_vp_id, v_vp_code, v_vp_status
      FROM `vp_sales` v
     WHERE v.`middleman_id` = p_middleman_user_id
       AND v.`vendor_id` = 0
       AND LOWER(COALESCE(v.`order_status`, '')) <> 'draft'
       AND (
           (v_clean_id REGEXP '^[0-9]+$' AND v.`id` = CAST(v_clean_id AS UNSIGNED))
           OR LOWER(TRIM(v.`order_code`)) COLLATE utf8mb4_unicode_ci = LOWER(v_clean_id) COLLATE utf8mb4_unicode_ci
           OR LOWER(TRIM(v.`sale_code`)) COLLATE utf8mb4_unicode_ci = LOWER(v_clean_id) COLLATE utf8mb4_unicode_ci
       )
       AND NOT EXISTS (
           SELECT 1 FROM `middleman_sales` ms
           WHERE ms.`middleman_id` = p_middleman_user_id
             AND LOWER(TRIM(ms.`sale_code`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v.`sale_code`)) COLLATE utf8mb4_unicode_ci
       )
     LIMIT 1
     FOR UPDATE;

    IF v_vp_id IS NOT NULL THEN
        IF LOWER(COALESCE(v_vp_status, '')) NOT IN ('new', 'pending', 'pending confirmation') THEN
            ROLLBACK;
            SET v_msg = CONCAT('409|Only pending orders can be rejected. This order is already ', v_vp_status, '.');
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = v_msg;
        END IF;

        SET v_now = UTC_TIMESTAMP(6);
        UPDATE `vp_sales`
           SET `order_status` = 'Rejected',
               `otp_status` = 'Rejected',
               `cancel_reason` = v_clean_reason,
               `updated_at` = v_now
         WHERE `id` = v_vp_id
           AND `middleman_id` = p_middleman_user_id
           AND LOWER(COALESCE(`order_status`, '')) IN ('new', 'pending', 'pending confirmation');

        IF ROW_COUNT() = 0 THEN
            ROLLBACK;
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '409|Order is no longer pending.';
        END IF;

        COMMIT;
        CALL `sp_MiddlemanGetIncomingCustomerOrderById`(p_middleman_user_id, v_vp_code);
    ELSE
        SELECT ms.`id`, ms.`sale_code`, ms.`status`, ms.`otp_status`
          INTO v_ms_id, v_ms_code, v_ms_status, v_ms_otp
          FROM `middleman_sales` ms
         WHERE ms.`middleman_id` = p_middleman_user_id
           AND LOWER(COALESCE(ms.`buyer_type`, '')) = 'customer'
           AND LOWER(COALESCE(ms.`order_source`, '')) = 'customer portal'
           AND LOWER(COALESCE(ms.`status`, '')) <> 'draft'
           AND (
               (v_clean_id REGEXP '^[0-9]+$' AND ms.`id` = CAST(v_clean_id AS UNSIGNED))
               OR LOWER(TRIM(ms.`sale_code`)) COLLATE utf8mb4_unicode_ci = LOWER(v_clean_id) COLLATE utf8mb4_unicode_ci
           )
         LIMIT 1
         FOR UPDATE;

        IF v_ms_id IS NULL THEN
            ROLLBACK;
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '404|Incoming customer order not found.';
        END IF;

        IF LOWER(COALESCE(v_ms_status, '')) IN ('accepted', 'confirmed', 'completed', 'rejected', 'cancelled')
           OR LOWER(COALESCE(v_ms_otp, '')) IN ('confirmed', 'verified', 'rejected') THEN
            ROLLBACK;
            SET v_msg = CONCAT('409|Only pending orders can be rejected. This order is already ', v_ms_status, '.');
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = v_msg;
        END IF;

        SET v_now = UTC_TIMESTAMP(6);
        UPDATE `middleman_sales`
           SET `status` = 'Rejected',
               `otp_status` = 'Rejected',
               `rejection_reason` = v_clean_reason,
               `decision_at` = v_now,
               `decision_by_user_id` = p_middleman_user_id,
               `updated_at` = v_now
         WHERE `id` = v_ms_id
           AND `middleman_id` = p_middleman_user_id
           AND LOWER(COALESCE(`status`, '')) NOT IN ('accepted', 'confirmed', 'completed', 'rejected', 'cancelled');

        IF ROW_COUNT() = 0 THEN
            ROLLBACK;
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '409|Order is no longer pending.';
        END IF;

        COMMIT;
        CALL `sp_MiddlemanGetIncomingCustomerOrderById`(p_middleman_user_id, v_ms_code);
    END IF;
END$$

DELIMITER ;
