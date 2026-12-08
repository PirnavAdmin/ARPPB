-- ============================================================================
-- ARPPB (AgriConnect) - Middleman Sales History: Incoming Orders Setup
-- Additive, idempotent deployment script.
-- Does NOT drop existing tables, delete records, or modify unrelated columns.
-- ============================================================================

-- 1. Decision tracking table for incoming Vendor & Customer orders
CREATE TABLE IF NOT EXISTS `middleman_incoming_order_decisions` (
    `id` BIGINT NOT NULL AUTO_INCREMENT,
    `order_source` VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL,
    `source_order_id` BIGINT NOT NULL,
    `order_code` VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL,
    `middleman_user_id` BIGINT NOT NULL,
    `order_status` VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL,
    `rejection_reason` VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NULL,
    `decision_at` DATETIME(6) NOT NULL,
    `decision_by_user_id` BIGINT NOT NULL,
    `created_at` DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
    `updated_at` DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6) ON UPDATE CURRENT_TIMESTAMP(6),
    PRIMARY KEY (`id`),
    UNIQUE KEY `ux_mm_inc_dec_source_order` (`order_source`, `source_order_id`),
    KEY `ix_mm_inc_dec_mid_src_status` (`middleman_user_id`, `order_source`, `order_status`, `decision_at`),
    KEY `ix_mm_inc_dec_code` (`order_source`, `order_code`),
    CONSTRAINT `fk_mm_inc_dec_middleman_user` FOREIGN KEY (`middleman_user_id`) REFERENCES `Users` (`Id`) ON DELETE RESTRICT,
    CONSTRAINT `fk_mm_inc_dec_decision_by_user` FOREIGN KEY (`decision_by_user_id`) REFERENCES `Users` (`Id`) ON DELETE RESTRICT
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- 2. Dedicated table for Customer-originated orders assigned to a Middleman
--    (Customer Portal checkout currently targets Vendors in vp_sales; this table provides
--     the normalized persistence contract for Customer -> Middleman incoming orders.)
CREATE TABLE IF NOT EXISTS `middleman_customer_incoming_orders` (
    `id` BIGINT NOT NULL AUTO_INCREMENT,
    `order_code` VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL,
    `middleman_user_id` BIGINT NOT NULL,
    `customer_user_id` BIGINT NOT NULL,
    `customer_code` VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NULL,
    `customer_name` VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL,
    `customer_mobile` VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NULL,
    `customer_email` VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NULL,
    `product_id` BIGINT NULL,
    `product_name` VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL,
    `product_description` VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NULL,
    `quantity` DECIMAL(12,2) NOT NULL,
    `unit` VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL DEFAULT 'Quintal',
    `unit_price` DECIMAL(12,2) NOT NULL,
    `total_amount` DECIMAL(14,2) NOT NULL,
    `delivery_address` VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NULL,
    `payment_method` VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NULL,
    `payment_status` VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL DEFAULT 'Unpaid',
    `order_status` VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL DEFAULT 'Pending',
    `order_notes` VARCHAR(1000) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NULL,
    `supporting_documents` TEXT CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NULL,
    `rejection_reason` VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NULL,
    `decision_at` DATETIME(6) NULL,
    `decision_by_user_id` BIGINT NULL,
    `order_date` DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
    `created_at` DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
    `updated_at` DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6) ON UPDATE CURRENT_TIMESTAMP(6),
    PRIMARY KEY (`id`),
    UNIQUE KEY `ux_mm_cust_inc_order_code` (`order_code`),
    KEY `ix_mm_cust_inc_mid_status_date` (`middleman_user_id`, `order_status`, `order_date`),
    KEY `ix_mm_cust_inc_cust_date` (`customer_user_id`, `order_date`),
    CONSTRAINT `fk_mm_cust_inc_middleman_user` FOREIGN KEY (`middleman_user_id`) REFERENCES `Users` (`Id`) ON DELETE RESTRICT,
    CONSTRAINT `fk_mm_cust_inc_customer_user` FOREIGN KEY (`customer_user_id`) REFERENCES `Users` (`Id`) ON DELETE RESTRICT,
    CONSTRAINT `fk_mm_cust_inc_decision_by_user` FOREIGN KEY (`decision_by_user_id`) REFERENCES `Users` (`Id`) ON DELETE RESTRICT
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- 3. Additive index on vendor_middleman_purchases for MiddlemanId + PurchaseDate range filtering
DELIMITER $$
DROP PROCEDURE IF EXISTS `sp_EnsureMiddlemanIncomingOrdersIndexes`$$
CREATE PROCEDURE `sp_EnsureMiddlemanIncomingOrdersIndexes`()
BEGIN
    IF NOT EXISTS (
        SELECT 1 FROM information_schema.STATISTICS
        WHERE TABLE_SCHEMA = DATABASE()
          AND TABLE_NAME = 'vendor_middleman_purchases'
          AND INDEX_NAME = 'ix_vmp_mid_date'
    ) THEN
        ALTER TABLE `vendor_middleman_purchases`
            ADD INDEX `ix_vmp_mid_date` (`MiddlemanId`, `PurchaseDate`);
    END IF;
END$$
CALL `sp_EnsureMiddlemanIncomingOrdersIndexes`()$$
DROP PROCEDURE IF EXISTS `sp_EnsureMiddlemanIncomingOrdersIndexes`$$

-- ============================================================================
-- 4. VENDOR INCOMING ORDERS STORED PROCEDURES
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
      INTO v_mm_mob_user
      FROM `Users` WHERE `Id` = p_middleman_user_id LIMIT 1;

    SELECT RIGHT(REGEXP_REPLACE(COALESCE(`Mobile`, ''), '[^0-9]', ''), 10),
           COALESCE(`MiddlemanPortalId`, '')
      INTO v_mm_mob_prof, v_mm_code_prof
      FROM `MiddlemanProfiles` WHERE `UserId` = p_middleman_user_id LIMIT 1;

    SELECT `Id`, COALESCE(`MiddlemanPortalId`, '')
      INTO v_mm_row_id, v_mm_code_tbl
      FROM `Middleman` WHERE `UserId` = p_middleman_user_id LIMIT 1;

    -- Result Set 1: Filtered total count + status breakdown for this Middleman's Vendor incoming orders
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
            COALESCE(d.`order_status`, 'Pending') COLLATE utf8mb4_unicode_ci AS OrderStatus,
            COALESCE(NULLIF(TRIM(vp.`business_name`), ''), NULLIF(TRIM(vu.`FullName`), ''), CONCAT('Vendor #', vm.`VendorId`)) COLLATE utf8mb4_unicode_ci AS VendorName,
            COALESCE(NULLIF(TRIM(v.`VendorCode`), ''), NULLIF(TRIM(vp.`vendor_code`), ''), CONCAT('VEN-', LPAD(vm.`VendorId`, 4, '0'))) COLLATE utf8mb4_unicode_ci AS VendorCode,
            COALESCE(NULLIF(TRIM(vp.`mobile`), ''), NULLIF(TRIM(vu.`Mobile`), ''), '') COLLATE utf8mb4_unicode_ci AS VendorMobile
        FROM `vendor_middleman_purchases` p
        INNER JOIN `vendor_middlemen` vm ON vm.`Id` = p.`MiddlemanId`
        LEFT JOIN `Vendors` v ON v.`Id` = vm.`VendorId`
        LEFT JOIN `Users` vu ON vu.`Id` = v.`UserId`
        LEFT JOIN (
            SELECT `vendor_id`,
                   MIN(`vendor_code`) AS `vendor_code`,
                   MIN(`business_name`) AS `business_name`,
                   MIN(`mobile`) AS `mobile`
            FROM `vendor_profiles`
            WHERE `vendor_id` IS NOT NULL
            GROUP BY `vendor_id`
        ) vp ON vp.`vendor_id` = vm.`VendorId`
        LEFT JOIN `middleman_incoming_order_decisions` d
            ON d.`order_source` = 'Vendor' AND d.`source_order_id` = p.`Id`
        WHERE LOWER(COALESCE(p.`PaymentStatus`, '')) <> 'draft'
          AND (
              (v_mm_mob_user <> '' AND RIGHT(REGEXP_REPLACE(COALESCE(vm.`MobileNumber`, ''), '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci = v_mm_mob_user)
              OR (v_mm_mob_prof <> '' AND RIGHT(REGEXP_REPLACE(COALESCE(vm.`MobileNumber`, ''), '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci = v_mm_mob_prof)
              OR (v_mm_code_prof <> '' AND LOWER(TRIM(COALESCE(vm.`MiddlemanCode`, ''))) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_mm_code_prof)) COLLATE utf8mb4_unicode_ci)
              OR (v_mm_code_tbl <> '' AND LOWER(TRIM(COALESCE(vm.`MiddlemanCode`, ''))) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_mm_code_tbl)) COLLATE utf8mb4_unicode_ci)
              OR (v_mm_row_id > 0 AND EXISTS (
                  SELECT 1 FROM `vendor_middleman_links` vml
                  WHERE vml.`VendorMiddlemanId` = vm.`Id` AND vml.`MiddlemanId` = v_mm_row_id
              ))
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
        COALESCE(d.`order_status`, 'Pending') AS OrderStatus,
        d.`rejection_reason` AS RejectionReason,
        d.`decision_at` AS DecisionAt,
        d.`decision_by_user_id` AS DecisionByUserId,
        du.`FullName` AS DecisionByName
    FROM `vendor_middleman_purchases` p
    INNER JOIN `vendor_middlemen` vm ON vm.`Id` = p.`MiddlemanId`
    LEFT JOIN `Vendors` v ON v.`Id` = vm.`VendorId`
    LEFT JOIN `Users` vu ON vu.`Id` = v.`UserId`
    LEFT JOIN (
        SELECT `vendor_id`,
               MIN(`vendor_code`) AS `vendor_code`,
               MIN(`business_name`) AS `business_name`,
               MIN(`mobile`) AS `mobile`
        FROM `vendor_profiles`
        WHERE `vendor_id` IS NOT NULL
        GROUP BY `vendor_id`
    ) vp ON vp.`vendor_id` = vm.`VendorId`
    LEFT JOIN `middleman_incoming_order_decisions` d
        ON d.`order_source` = 'Vendor' AND d.`source_order_id` = p.`Id`
    LEFT JOIN `Users` du ON du.`Id` = d.`decision_by_user_id`
    WHERE LOWER(COALESCE(p.`PaymentStatus`, '')) <> 'draft'
      AND (
          (v_mm_mob_user <> '' AND RIGHT(REGEXP_REPLACE(COALESCE(vm.`MobileNumber`, ''), '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci = v_mm_mob_user)
          OR (v_mm_mob_prof <> '' AND RIGHT(REGEXP_REPLACE(COALESCE(vm.`MobileNumber`, ''), '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci = v_mm_mob_prof)
          OR (v_mm_code_prof <> '' AND LOWER(TRIM(COALESCE(vm.`MiddlemanCode`, ''))) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_mm_code_prof)) COLLATE utf8mb4_unicode_ci)
          OR (v_mm_code_tbl <> '' AND LOWER(TRIM(COALESCE(vm.`MiddlemanCode`, ''))) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_mm_code_tbl)) COLLATE utf8mb4_unicode_ci)
          OR (v_mm_row_id > 0 AND EXISTS (
              SELECT 1 FROM `vendor_middleman_links` vml
              WHERE vml.`VendorMiddlemanId` = vm.`Id` AND vml.`MiddlemanId` = v_mm_row_id
          ))
      )
      AND NOT EXISTS (
          SELECT 1 FROM `middleman_vendor_sales` mvs
          WHERE mvs.`middleman_id` = p_middleman_user_id
            AND LOWER(TRIM(mvs.`sale_id`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(p.`PurchaseCode`)) COLLATE utf8mb4_unicode_ci
      )
      AND (p_start_date IS NULL OR p.`PurchaseDate` >= p_start_date)
      AND (p_end_date IS NULL OR p.`PurchaseDate` < p_end_date)
      AND (p_history_only = 0 OR COALESCE(d.`order_status`, 'Pending') IN ('Accepted', 'Rejected'))
      AND (v_status IS NULL OR LOWER(COALESCE(d.`order_status`, 'Pending')) COLLATE utf8mb4_unicode_ci = LOWER(v_status) COLLATE utf8mb4_unicode_ci)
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
      INTO v_mm_mob_user
      FROM `Users` WHERE `Id` = p_middleman_user_id LIMIT 1;

    SELECT RIGHT(REGEXP_REPLACE(COALESCE(`Mobile`, ''), '[^0-9]', ''), 10),
           COALESCE(`MiddlemanPortalId`, '')
      INTO v_mm_mob_prof, v_mm_code_prof
      FROM `MiddlemanProfiles` WHERE `UserId` = p_middleman_user_id LIMIT 1;

    SELECT `Id`, COALESCE(`MiddlemanPortalId`, '')
      INTO v_mm_row_id, v_mm_code_tbl
      FROM `Middleman` WHERE `UserId` = p_middleman_user_id LIMIT 1;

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
        COALESCE(d.`order_status`, 'Pending') AS OrderStatus,
        CAST(NULL AS CHAR) AS OrderNotes,
        CAST(NULL AS CHAR) AS SupportingDocuments,
        d.`rejection_reason` AS RejectionReason,
        d.`decision_at` AS DecisionAt,
        d.`decision_by_user_id` AS DecisionByUserId,
        du.`FullName` AS DecisionByName,
        p.`CreatedAt` AS CreatedAt
    FROM `vendor_middleman_purchases` p
    INNER JOIN `vendor_middlemen` vm ON vm.`Id` = p.`MiddlemanId`
    LEFT JOIN `Vendors` v ON v.`Id` = vm.`VendorId`
    LEFT JOIN `Users` vu ON vu.`Id` = v.`UserId`
    LEFT JOIN (
        SELECT `vendor_id`,
               MIN(`vendor_code`) AS `vendor_code`,
               MIN(`business_name`) AS `business_name`,
               MIN(`owner_name`) AS `owner_name`,
               MIN(`mobile`) AS `mobile`,
               MIN(`email`) AS `email`,
               MIN(`business_address`) AS `business_address`,
               MIN(`district`) AS `district`,
               MIN(`state`) AS `state`,
               MIN(`pin_code`) AS `pin_code`
        FROM `vendor_profiles`
        WHERE `vendor_id` IS NOT NULL
        GROUP BY `vendor_id`
    ) vp ON vp.`vendor_id` = vm.`VendorId`
    LEFT JOIN `middleman_incoming_order_decisions` d
        ON d.`order_source` = 'Vendor' AND d.`source_order_id` = p.`Id`
    LEFT JOIN `Users` du ON du.`Id` = d.`decision_by_user_id`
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
              SELECT 1 FROM `vendor_middleman_links` vml
              WHERE vml.`VendorMiddlemanId` = vm.`Id` AND vml.`MiddlemanId` = v_mm_row_id
          ))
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
    DECLARE v_existing_status VARCHAR(20) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_msg VARCHAR(255) COLLATE utf8mb4_unicode_ci;

    DECLARE EXIT HANDLER FOR 1062
    BEGIN
        ROLLBACK;
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '409|Order decision has already been recorded.';
    END;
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

    SELECT p.`Id`, p.`PurchaseCode`
      INTO v_order_id, v_order_code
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
               SELECT 1 FROM `vendor_middleman_links` vml
               WHERE vml.`VendorMiddlemanId` = vm.`Id` AND vml.`MiddlemanId` = v_mm_row_id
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

    SELECT `order_status` INTO v_existing_status
      FROM `middleman_incoming_order_decisions`
     WHERE `order_source` = 'Vendor' AND `source_order_id` = v_order_id
     LIMIT 1
     FOR UPDATE;

    IF v_existing_status IS NOT NULL THEN
        ROLLBACK;
        SET v_msg = CONCAT('409|Only pending orders can be accepted. This order is already ', v_existing_status, '.');
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = v_msg;
    END IF;

    INSERT INTO `middleman_incoming_order_decisions` (
        `order_source`, `source_order_id`, `order_code`, `middleman_user_id`,
        `order_status`, `rejection_reason`, `decision_at`, `decision_by_user_id`,
        `created_at`, `updated_at`
    ) VALUES (
        'Vendor', v_order_id, v_order_code, p_middleman_user_id,
        'Accepted', NULL, UTC_TIMESTAMP(6), p_middleman_user_id,
        UTC_TIMESTAMP(6), UTC_TIMESTAMP(6)
    );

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
    DECLARE v_existing_status VARCHAR(20) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_msg VARCHAR(255) COLLATE utf8mb4_unicode_ci;

    DECLARE EXIT HANDLER FOR 1062
    BEGIN
        ROLLBACK;
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '409|Order decision has already been recorded.';
    END;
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

    SELECT p.`Id`, p.`PurchaseCode`
      INTO v_order_id, v_order_code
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
               SELECT 1 FROM `vendor_middleman_links` vml
               WHERE vml.`VendorMiddlemanId` = vm.`Id` AND vml.`MiddlemanId` = v_mm_row_id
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

    SELECT `order_status` INTO v_existing_status
      FROM `middleman_incoming_order_decisions`
     WHERE `order_source` = 'Vendor' AND `source_order_id` = v_order_id
     LIMIT 1
     FOR UPDATE;

    IF v_existing_status IS NOT NULL THEN
        ROLLBACK;
        SET v_msg = CONCAT('409|Only pending orders can be rejected. This order is already ', v_existing_status, '.');
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = v_msg;
    END IF;

    INSERT INTO `middleman_incoming_order_decisions` (
        `order_source`, `source_order_id`, `order_code`, `middleman_user_id`,
        `order_status`, `rejection_reason`, `decision_at`, `decision_by_user_id`,
        `created_at`, `updated_at`
    ) VALUES (
        'Vendor', v_order_id, v_order_code, p_middleman_user_id,
        'Rejected', v_clean_reason, UTC_TIMESTAMP(6), p_middleman_user_id,
        UTC_TIMESTAMP(6), UTC_TIMESTAMP(6)
    );

    COMMIT;

    CALL `sp_MiddlemanGetIncomingVendorOrderById`(p_middleman_user_id, CAST(v_order_id AS CHAR));
END$$

-- ============================================================================
-- 5. CUSTOMER INCOMING ORDERS STORED PROCEDURES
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

    -- Result Set 1: Filtered total count + status breakdown
    SELECT
        COUNT(*) AS TotalCount,
        COALESCE(SUM(CASE WHEN o.`order_status` = 'Pending' THEN 1 ELSE 0 END), 0) AS PendingCount,
        COALESCE(SUM(CASE WHEN o.`order_status` = 'Accepted' THEN 1 ELSE 0 END), 0) AS AcceptedCount,
        COALESCE(SUM(CASE WHEN o.`order_status` = 'Rejected' THEN 1 ELSE 0 END), 0) AS RejectedCount
    FROM `middleman_customer_incoming_orders` o
    WHERE o.`middleman_user_id` = p_middleman_user_id
      AND (p_start_date IS NULL OR o.`order_date` >= p_start_date)
      AND (p_end_date IS NULL OR o.`order_date` < p_end_date)
      AND (p_history_only = 0 OR o.`order_status` IN ('Accepted', 'Rejected'))
      AND (v_status IS NULL OR LOWER(o.`order_status`) COLLATE utf8mb4_unicode_ci = LOWER(v_status) COLLATE utf8mb4_unicode_ci)
      AND (
          v_search IS NULL
          OR LOWER(o.`order_code`) COLLATE utf8mb4_unicode_ci LIKE v_search
          OR LOWER(o.`customer_name`) COLLATE utf8mb4_unicode_ci LIKE v_search
          OR LOWER(COALESCE(o.`customer_code`, '')) COLLATE utf8mb4_unicode_ci LIKE v_search
          OR LOWER(COALESCE(o.`customer_mobile`, '')) COLLATE utf8mb4_unicode_ci LIKE v_search
          OR LOWER(o.`product_name`) COLLATE utf8mb4_unicode_ci LIKE v_search
          OR LOWER(COALESCE(o.`product_description`, '')) COLLATE utf8mb4_unicode_ci LIKE v_search
      );

    -- Result Set 2: Paginated Customer incoming orders
    SELECT
        o.`id` AS OrderId,
        o.`order_code` AS OrderCode,
        o.`order_date` AS OrderDate,
        'Customer' AS OrderSource,
        o.`customer_user_id` AS CustomerId,
        COALESCE(NULLIF(TRIM(o.`customer_code`), ''), NULLIF(TRIM(c.`CustomerCode`), ''), CONCAT('CUST-', LPAD(o.`customer_user_id`, 4, '0'))) AS CustomerCode,
        COALESCE(NULLIF(TRIM(o.`customer_name`), ''), cu.`FullName`, CONCAT('Customer #', o.`customer_user_id`)) AS CustomerName,
        COALESCE(NULLIF(TRIM(o.`customer_mobile`), ''), cu.`Mobile`, '') AS CustomerMobile,
        o.`product_id` AS ProductId,
        o.`product_name` AS ProductName,
        o.`product_description` AS ProductDescription,
        o.`quantity` AS Quantity,
        o.`unit` AS Unit,
        o.`unit_price` AS UnitPrice,
        o.`total_amount` AS TotalAmount,
        o.`payment_status` AS PaymentStatus,
        o.`order_status` AS OrderStatus,
        o.`rejection_reason` AS RejectionReason,
        o.`decision_at` AS DecisionAt,
        o.`decision_by_user_id` AS DecisionByUserId,
        du.`FullName` AS DecisionByName
    FROM `middleman_customer_incoming_orders` o
    LEFT JOIN `Users` cu ON cu.`Id` = o.`customer_user_id`
    LEFT JOIN `Customers` c ON c.`UserId` = o.`customer_user_id`
    LEFT JOIN `Users` du ON du.`Id` = o.`decision_by_user_id`
    WHERE o.`middleman_user_id` = p_middleman_user_id
      AND (p_start_date IS NULL OR o.`order_date` >= p_start_date)
      AND (p_end_date IS NULL OR o.`order_date` < p_end_date)
      AND (p_history_only = 0 OR o.`order_status` IN ('Accepted', 'Rejected'))
      AND (v_status IS NULL OR LOWER(o.`order_status`) COLLATE utf8mb4_unicode_ci = LOWER(v_status) COLLATE utf8mb4_unicode_ci)
      AND (
          v_search IS NULL
          OR LOWER(o.`order_code`) COLLATE utf8mb4_unicode_ci LIKE v_search
          OR LOWER(o.`customer_name`) COLLATE utf8mb4_unicode_ci LIKE v_search
          OR LOWER(COALESCE(o.`customer_code`, '')) COLLATE utf8mb4_unicode_ci LIKE v_search
          OR LOWER(COALESCE(o.`customer_mobile`, '')) COLLATE utf8mb4_unicode_ci LIKE v_search
          OR LOWER(o.`product_name`) COLLATE utf8mb4_unicode_ci LIKE v_search
          OR LOWER(COALESCE(o.`product_description`, '')) COLLATE utf8mb4_unicode_ci LIKE v_search
      )
    ORDER BY o.`order_date` DESC, o.`id` DESC
    LIMIT v_size OFFSET v_offset;
END$$

DROP PROCEDURE IF EXISTS `sp_MiddlemanGetIncomingCustomerOrderById`$$
CREATE PROCEDURE `sp_MiddlemanGetIncomingCustomerOrderById`(
    IN p_middleman_user_id BIGINT,
    IN p_order_identifier VARCHAR(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
)
BEGIN
    DECLARE v_clean_id VARCHAR(64) COLLATE utf8mb4_unicode_ci DEFAULT TRIM(COALESCE(p_order_identifier, ''));

    SELECT
        o.`id` AS OrderId,
        o.`order_code` AS OrderCode,
        o.`order_date` AS OrderDate,
        'Customer' AS OrderSource,
        o.`customer_user_id` AS CustomerId,
        COALESCE(NULLIF(TRIM(o.`customer_code`), ''), NULLIF(TRIM(c.`CustomerCode`), ''), CONCAT('CUST-', LPAD(o.`customer_user_id`, 4, '0'))) AS CustomerCode,
        COALESCE(NULLIF(TRIM(o.`customer_name`), ''), cu.`FullName`, CONCAT('Customer #', o.`customer_user_id`)) AS CustomerName,
        COALESCE(NULLIF(TRIM(o.`customer_mobile`), ''), cu.`Mobile`, '') AS CustomerMobile,
        COALESCE(NULLIF(TRIM(o.`customer_email`), ''), cu.`Email`, '') AS CustomerEmail,
        o.`product_id` AS ProductId,
        o.`product_name` AS ProductName,
        o.`product_description` AS ProductDescription,
        o.`quantity` AS Quantity,
        o.`unit` AS Unit,
        o.`unit_price` AS UnitPrice,
        o.`total_amount` AS TotalAmount,
        COALESCE(NULLIF(TRIM(o.`delivery_address`), ''),
                 NULLIF(TRIM(CONCAT_WS(', ', NULLIF(TRIM(cp.`address`), ''), NULLIF(TRIM(cp.`district`), ''), NULLIF(TRIM(cp.`state`), ''), NULLIF(TRIM(cp.`pin_code`), ''))), '')) AS DeliveryAddress,
        o.`payment_method` AS PaymentMethod,
        o.`payment_status` AS PaymentStatus,
        o.`order_status` AS OrderStatus,
        o.`order_notes` AS OrderNotes,
        o.`supporting_documents` AS SupportingDocuments,
        o.`rejection_reason` AS RejectionReason,
        o.`decision_at` AS DecisionAt,
        o.`decision_by_user_id` AS DecisionByUserId,
        du.`FullName` AS DecisionByName,
        o.`created_at` AS CreatedAt
    FROM `middleman_customer_incoming_orders` o
    LEFT JOIN `Users` cu ON cu.`Id` = o.`customer_user_id`
    LEFT JOIN `Customers` c ON c.`UserId` = o.`customer_user_id`
    LEFT JOIN `customer_profiles` cp ON cp.`user_id` = o.`customer_user_id`
    LEFT JOIN `Users` du ON du.`Id` = o.`decision_by_user_id`
    WHERE o.`middleman_user_id` = p_middleman_user_id
      AND (
          (v_clean_id REGEXP '^[0-9]+$' AND o.`id` = CAST(v_clean_id AS UNSIGNED))
          OR LOWER(TRIM(o.`order_code`)) COLLATE utf8mb4_unicode_ci = LOWER(v_clean_id) COLLATE utf8mb4_unicode_ci
      )
    LIMIT 1;
END$$

DROP PROCEDURE IF EXISTS `sp_MiddlemanAcceptIncomingCustomerOrder`$$
CREATE PROCEDURE `sp_MiddlemanAcceptIncomingCustomerOrder`(
    IN p_middleman_user_id BIGINT,
    IN p_order_identifier VARCHAR(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
)
BEGIN
    DECLARE v_clean_id VARCHAR(64) COLLATE utf8mb4_unicode_ci DEFAULT TRIM(COALESCE(p_order_identifier, ''));
    DECLARE v_order_id BIGINT DEFAULT NULL;
    DECLARE v_order_code VARCHAR(50) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_cur_status VARCHAR(20) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_now DATETIME(6);
    DECLARE v_msg VARCHAR(255) COLLATE utf8mb4_unicode_ci;

    DECLARE EXIT HANDLER FOR 1062
    BEGIN
        ROLLBACK;
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '409|Order decision has already been recorded.';
    END;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        RESIGNAL;
    END;

    IF v_clean_id = '' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '400|Order identifier is required.';
    END IF;

    START TRANSACTION;

    SELECT `id`, `order_code`, `order_status`
      INTO v_order_id, v_order_code, v_cur_status
      FROM `middleman_customer_incoming_orders`
     WHERE `middleman_user_id` = p_middleman_user_id
       AND (
           (v_clean_id REGEXP '^[0-9]+$' AND `id` = CAST(v_clean_id AS UNSIGNED))
           OR LOWER(TRIM(`order_code`)) COLLATE utf8mb4_unicode_ci = LOWER(v_clean_id) COLLATE utf8mb4_unicode_ci
       )
     LIMIT 1
     FOR UPDATE;

    IF v_order_id IS NULL THEN
        ROLLBACK;
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '404|Incoming customer order not found.';
    END IF;

    IF LOWER(COALESCE(v_cur_status, '')) <> 'pending' THEN
        ROLLBACK;
        SET v_msg = CONCAT('409|Only pending orders can be accepted. This order is already ', v_cur_status, '.');
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = v_msg;
    END IF;

    SET v_now = UTC_TIMESTAMP(6);

    UPDATE `middleman_customer_incoming_orders`
       SET `order_status` = 'Accepted',
           `rejection_reason` = NULL,
           `decision_at` = v_now,
           `decision_by_user_id` = p_middleman_user_id,
           `updated_at` = v_now
     WHERE `id` = v_order_id
       AND `middleman_user_id` = p_middleman_user_id
       AND `order_status` = 'Pending';

    IF ROW_COUNT() = 0 THEN
        ROLLBACK;
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '409|Order is no longer pending.';
    END IF;

    INSERT INTO `middleman_incoming_order_decisions` (
        `order_source`, `source_order_id`, `order_code`, `middleman_user_id`,
        `order_status`, `rejection_reason`, `decision_at`, `decision_by_user_id`,
        `created_at`, `updated_at`
    ) VALUES (
        'Customer', v_order_id, v_order_code, p_middleman_user_id,
        'Accepted', NULL, v_now, p_middleman_user_id,
        v_now, v_now
    );

    COMMIT;

    CALL `sp_MiddlemanGetIncomingCustomerOrderById`(p_middleman_user_id, CAST(v_order_id AS CHAR));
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
    DECLARE v_order_id BIGINT DEFAULT NULL;
    DECLARE v_order_code VARCHAR(50) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_cur_status VARCHAR(20) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_now DATETIME(6);
    DECLARE v_msg VARCHAR(255) COLLATE utf8mb4_unicode_ci;

    DECLARE EXIT HANDLER FOR 1062
    BEGIN
        ROLLBACK;
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '409|Order decision has already been recorded.';
    END;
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

    SELECT `id`, `order_code`, `order_status`
      INTO v_order_id, v_order_code, v_cur_status
      FROM `middleman_customer_incoming_orders`
     WHERE `middleman_user_id` = p_middleman_user_id
       AND (
           (v_clean_id REGEXP '^[0-9]+$' AND `id` = CAST(v_clean_id AS UNSIGNED))
           OR LOWER(TRIM(`order_code`)) COLLATE utf8mb4_unicode_ci = LOWER(v_clean_id) COLLATE utf8mb4_unicode_ci
       )
     LIMIT 1
     FOR UPDATE;

    IF v_order_id IS NULL THEN
        ROLLBACK;
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '404|Incoming customer order not found.';
    END IF;

    IF LOWER(COALESCE(v_cur_status, '')) <> 'pending' THEN
        ROLLBACK;
        SET v_msg = CONCAT('409|Only pending orders can be rejected. This order is already ', v_cur_status, '.');
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = v_msg;
    END IF;

    SET v_now = UTC_TIMESTAMP(6);

    UPDATE `middleman_customer_incoming_orders`
       SET `order_status` = 'Rejected',
           `rejection_reason` = v_clean_reason,
           `decision_at` = v_now,
           `decision_by_user_id` = p_middleman_user_id,
           `updated_at` = v_now
     WHERE `id` = v_order_id
       AND `middleman_user_id` = p_middleman_user_id
       AND `order_status` = 'Pending';

    IF ROW_COUNT() = 0 THEN
        ROLLBACK;
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '409|Order is no longer pending.';
    END IF;

    INSERT INTO `middleman_incoming_order_decisions` (
        `order_source`, `source_order_id`, `order_code`, `middleman_user_id`,
        `order_status`, `rejection_reason`, `decision_at`, `decision_by_user_id`,
        `created_at`, `updated_at`
    ) VALUES (
        'Customer', v_order_id, v_order_code, p_middleman_user_id,
        'Rejected', v_clean_reason, v_now, p_middleman_user_id,
        v_now, v_now
    );

    COMMIT;

    CALL `sp_MiddlemanGetIncomingCustomerOrderById`(p_middleman_user_id, CAST(v_order_id AS CHAR));
END$$

DELIMITER ;
