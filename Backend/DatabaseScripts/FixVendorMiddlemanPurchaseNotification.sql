-- Fix sp_Vendor_CreateMiddlemanPurchase to insert into existing MiddlemanNotifications table
USE `u819242402_arppb`;
DELIMITER 
-- 5. Vendor -> Middleman Order Creation (`sp_Vendor_CreateMiddlemanPurchase`)
--    Uses Net Available Stock (with FOR UPDATE lock & pending deduction)
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_Vendor_CreateMiddlemanPurchase`$$
CREATE PROCEDURE `sp_Vendor_CreateMiddlemanPurchase`(
    IN p_vendor_id BIGINT,
    IN p_middleman_id BIGINT,
    IN p_purchase_code VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_bill_number VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_crop_name VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_crop_variety VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_quantity DECIMAL(12,2),
    IN p_unit VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_rate_per_unit DECIMAL(12,2),
    IN p_total_amount DECIMAL(14,2),
    IN p_due_amount DECIMAL(14,2),
    IN p_payment_status VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_purchase_date DATETIME(6)
)
BEGIN
    DECLARE v_new_id BIGINT;
    DECLARE v_resolved_mid_id BIGINT DEFAULT NULL;
    DECLARE v_agency_name VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_mid_code VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_mid_mobile VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_mm_norm_mob VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_mm_portal_user_id BIGINT DEFAULT NULL;
    DECLARE v_plat_uid BIGINT DEFAULT NULL;
    DECLARE v_plat_code VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_plat_name VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_plat_biz VARCHAR(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_plat_email VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_plat_mob VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_plat_city VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_plat_state VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_mm_avail_qty DECIMAL(18,4) DEFAULT 0.0000;
    DECLARE v_clean_unit VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_vendor_user_id BIGINT DEFAULT NULL;
    DECLARE v_vendor_name VARCHAR(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_vendor_code VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_vendor_mob VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_order_status VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT 'Accepted';
    DECLARE v_stock_id BIGINT;
    DECLARE v_stock_code VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_batch_num VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_mov_code VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_stock_cnt INT DEFAULT 0;
    DECLARE v_mov_cnt INT DEFAULT 0;
    DECLARE v_vch_cnt INT DEFAULT 0;
    DECLARE v_vch_code VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_msg VARCHAR(255) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        RESIGNAL;
    END;

    IF p_crop_name IS NULL OR TRIM(p_crop_name) = '' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '400|Product/crop name is required.';
    END IF;
    IF p_quantity IS NULL OR p_quantity <= 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '400|Order quantity must be greater than zero.';
    END IF;
    IF p_rate_per_unit IS NULL OR p_rate_per_unit < 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '400|Rate per unit cannot be negative.';
    END IF;
    IF p_total_amount IS NULL OR p_total_amount < 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '400|Total amount cannot be negative.';
    END IF;

    SET v_clean_unit = COALESCE(NULLIF(TRIM(p_unit), ''), 'Quintal');

    SELECT `Id` INTO v_resolved_mid_id
      FROM `vendor_middlemen`
     WHERE `Id` = p_middleman_id AND `VendorId` = p_vendor_id
     LIMIT 1;

    IF v_resolved_mid_id IS NULL THEN
        SELECT u.`Id`,
               COALESCE(NULLIF(TRIM(mp.`MiddlemanPortalId`), ''), CONCAT('MID-', YEAR(u.`CreatedAt`), '-', LPAD(u.`Id`, 4, '0'))),
               COALESCE(NULLIF(TRIM(u.`FullName`), ''), 'Middleman'),
               COALESCE(NULLIF(TRIM(mp.`RegisteredBusinessName`), ''), NULLIF(TRIM(u.`FullName`), ''), 'Middleman'),
               u.`Email`,
               COALESCE(NULLIF(TRIM(u.`Mobile`), ''), COALESCE(mp.`Mobile`, '')),
               COALESCE(NULLIF(TRIM(mp.`District`), ''), COALESCE(mp.`VillageArea`, '')),
               COALESCE(NULLIF(TRIM(mp.`State`), ''), 'Andhra Pradesh')
          INTO v_plat_uid, v_plat_code, v_plat_name, v_plat_biz, v_plat_email, v_plat_mob, v_plat_city, v_plat_state
          FROM `Users` u
          LEFT JOIN `MiddlemanProfiles` mp ON mp.`UserId` = u.`Id`
         WHERE u.`Role` IN ('Middleman', '2')
           AND u.`IsActive` = 1
           AND (u.`Id` = p_middleman_id OR mp.`Id` = p_middleman_id)
         LIMIT 1;

        IF v_plat_uid IS NULL THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '404|Middleman not found for this vendor.';
        END IF;

        SET v_mm_portal_user_id = v_plat_uid;

        SELECT `Id` INTO v_resolved_mid_id
          FROM `vendor_middlemen`
         WHERE `VendorId` = p_vendor_id
           AND (
               (`MiddlemanCode` COLLATE utf8mb4_unicode_ci = v_plat_code COLLATE utf8mb4_unicode_ci)
               OR (v_plat_mob IS NOT NULL AND v_plat_mob <> ''
                   AND RIGHT(REGEXP_REPLACE(COALESCE(`MobileNumber`, ''), '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci = RIGHT(REGEXP_REPLACE(v_plat_mob, '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci)
           )
         LIMIT 1;

        IF v_resolved_mid_id IS NULL THEN
            INSERT INTO `vendor_middlemen` (
                `VendorId`, `MiddlemanCode`, `FullName`, `BusinessName`, `Email`, `MobileNumber`,
                `District`, `State`, `Status`, `RegisteredAt`, `CreatedAt`, `UpdatedAt`
            ) VALUES (
                p_vendor_id, v_plat_code, v_plat_name, v_plat_biz, v_plat_email, COALESCE(v_plat_mob, ''),
                COALESCE(v_plat_city, ''), COALESCE(v_plat_state, 'Andhra Pradesh'),
                'Active', UTC_TIMESTAMP(6), UTC_TIMESTAMP(6), UTC_TIMESTAMP(6)
            );
            SET v_resolved_mid_id = LAST_INSERT_ID();
        END IF;

        INSERT IGNORE INTO `vendor_middleman_links` (`VendorMiddlemanId`, `MiddlemanId`, `LinkedBy`, `CreatedAt`)
        VALUES (v_resolved_mid_id, v_plat_uid, 'Auto', UTC_TIMESTAMP(6));
    END IF;

    SET p_middleman_id = v_resolved_mid_id;

    IF p_purchase_date IS NULL THEN
        SET p_purchase_date = CURRENT_TIMESTAMP(6);
    END IF;

    SELECT COALESCE(NULLIF(TRIM(`BusinessName`), ''), `FullName`), `MiddlemanCode`, `MobileNumber`
      INTO v_agency_name, v_mid_code, v_mid_mobile
      FROM `vendor_middlemen`
     WHERE `Id` = p_middleman_id;

    SET v_mm_norm_mob = RIGHT(REGEXP_REPLACE(COALESCE(v_mid_mobile, ''), '[^0-9]', ''), 10);

    IF v_mm_portal_user_id IS NULL THEN
        SELECT COALESCE(
            (SELECT vml.`MiddlemanId` FROM `vendor_middleman_links` vml WHERE vml.`VendorMiddlemanId` = p_middleman_id LIMIT 1),
            (SELECT mp.`UserId` FROM `MiddlemanProfiles` mp WHERE (v_mm_norm_mob <> '' AND RIGHT(REGEXP_REPLACE(COALESCE(mp.`Mobile`, ''), '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci = v_mm_norm_mob) OR (v_mid_code <> '' AND LOWER(TRIM(mp.`MiddlemanPortalId`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_mid_code)) COLLATE utf8mb4_unicode_ci) LIMIT 1),
            (SELECT u.`Id` FROM `Users` u WHERE u.`Role` IN ('Middleman', '2') AND v_mm_norm_mob <> '' AND RIGHT(REGEXP_REPLACE(COALESCE(u.`Mobile`, ''), '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci = v_mm_norm_mob LIMIT 1)
        ) INTO v_mm_portal_user_id;
    END IF;

    -- Sync confirmed Farmer purchases BEFORE opening main purchase transaction
    IF v_mm_portal_user_id IS NOT NULL AND v_mm_portal_user_id > 0 AND LOWER(COALESCE(p_payment_status, '')) <> 'draft' THEN
        CALL `sp_MiddlemanSyncConfirmedPurchasesToInventory`(v_mm_portal_user_id);
    END IF;

    START TRANSACTION;

    IF v_mm_portal_user_id IS NOT NULL AND v_mm_portal_user_id > 0 THEN
        SET v_order_status = 'Pending';

        IF LOWER(COALESCE(p_payment_status, '')) <> 'draft' THEN
            CALL `sp_MiddlemanGetNetAvailableCropStock`(v_mm_portal_user_id, p_crop_name, v_clean_unit, v_mm_avail_qty);

            IF ROUND(v_mm_avail_qty, 2) <= 0 OR ROUND(v_mm_avail_qty, 2) + 0.0001 < p_quantity THEN
                ROLLBACK;
                SET v_msg = CONCAT('409|Insufficient available stock. Only ', FORMAT(ROUND(v_mm_avail_qty, 2), 2), ' ', v_clean_unit, ' are available.');
                SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = v_msg;
            END IF;
        END IF;
    END IF;

    INSERT INTO `vendor_middleman_purchases` (
        `MiddlemanId`, `PurchaseCode`, `BillNumber`, `CropName`, `CropVariety`,
        `Quantity`, `Unit`, `RatePerUnit`, `TotalAmount`, `DueAmount`,
        `PaymentStatus`, `OrderStatus`, `PurchaseDate`, `CreatedAt`
    ) VALUES (
        p_middleman_id, p_purchase_code, p_bill_number, TRIM(p_crop_name), COALESCE(NULLIF(TRIM(p_crop_variety), ''), 'Standard'),
        p_quantity, v_clean_unit, p_rate_per_unit, p_total_amount, p_due_amount,
        p_payment_status, v_order_status, p_purchase_date, CURRENT_TIMESTAMP(6)
    );

    SET v_new_id = LAST_INSERT_ID();

    IF v_order_status = 'Accepted' THEN
        SELECT COALESCE(MAX(`Id`), 0) INTO v_stock_cnt FROM `vendor_raw_material_stocks`;
        SET v_stock_code = CONCAT('STK-', LPAD(v_stock_cnt + 1, 4, '0'));
        SET v_batch_num = CONCAT('BCH-', UPPER(LEFT(REPLACE(TRIM(p_crop_name), ' ', ''), 3)), '-', LPAD(v_stock_cnt + 1, 3, '0'));

        INSERT INTO `vendor_raw_material_stocks` (
            `VendorId`, `StockCode`, `CropName`, `CropVariety`, `SupplierName`,
            `SupplierCategory`, `PurchaseId`, `BatchNumber`, `PurchaseDate`,
            `PurchasedQuantity`, `ProcessedQuantity`, `AvailableQuantity`, `Unit`,
            `AverageCost`, `QualityGrade`, `Status`, `MinThresholdQuantity`,
            `CreatedAt`, `UpdatedAt`
        ) VALUES (
            p_vendor_id, v_stock_code, TRIM(p_crop_name), COALESCE(NULLIF(TRIM(p_crop_variety), ''), 'Standard'), COALESCE(v_agency_name, 'Middleman'),
            'Middleman', p_purchase_code, v_batch_num, p_purchase_date,
            p_quantity, 0.00, p_quantity, v_clean_unit,
            p_rate_per_unit, 'Grade A (Standard FAQ)', 'In Stock', 15.00,
            CURRENT_TIMESTAMP(6), CURRENT_TIMESTAMP(6)
        );
        SET v_stock_id = LAST_INSERT_ID();

        SELECT COALESCE(MAX(`Id`), 0) INTO v_mov_cnt FROM `vendor_stock_movements`;
        SET v_mov_code = CONCAT('MOV-', LPAD(v_mov_cnt + 1, 4, '0'));
        INSERT INTO `vendor_stock_movements` (
            `StockId`, `MovementCode`, `MovementDate`, `BatchNumber`, `CropName`,
            `MovementType`, `ReferenceId`, `QuantityChange`, `Unit`, `BalanceAfter`,
            `Remarks`, `CreatedAt`
        ) VALUES (
            v_stock_id, v_mov_code, CURRENT_TIMESTAMP(6), v_batch_num, TRIM(p_crop_name),
            'Purchase Inward', p_purchase_code, p_quantity, v_clean_unit, p_quantity,
            CONCAT('Stock inward for ', TRIM(p_crop_name), ' (Middleman purchase from ', COALESCE(v_agency_name, 'Middleman'), ')'),
            CURRENT_TIMESTAMP(6)
        );

        SELECT COALESCE(MAX(`id`), 0) INTO v_vch_cnt FROM `vp_ledger_entries`;
        SET v_vch_code = CONCAT('VCH-', LPAD(v_vch_cnt + 1, 4, '0'));
        INSERT INTO `vp_ledger_entries` (
            `vendor_id`, `voucher_code`, `transaction_code`, `entry_date`,
            `description`, `party_name`, `party_code`, `party_category`,
            `ledger_category`, `debit`, `credit`, `expected_payment_date`,
            `status`, `settled_amount`, `created_at`, `updated_at`
        ) VALUES (
            p_vendor_id, v_vch_code, p_purchase_code, p_purchase_date,
            CONCAT('Middleman Procurement - ', TRIM(p_crop_name), ' (', p_quantity, ' ', v_clean_unit, ')'),
            COALESCE(v_agency_name, 'Middleman'), v_mid_code, 'Middleman',
            'Purchase', 0.00, p_total_amount, DATE(p_purchase_date),
            CASE WHEN p_due_amount <= 0 THEN 'Paid' WHEN p_due_amount < p_total_amount THEN 'Partial' ELSE 'Unpaid' END,
            p_total_amount - p_due_amount, CURRENT_TIMESTAMP(6), CURRENT_TIMESTAMP(6)
        );
    END IF;

    SELECT v.`UserId`, COALESCE(v.`VendorCode`, vp.`vendor_code`, CONCAT('VEN-', v.`Id`)),
           COALESCE(NULLIF(TRIM(vp.`business_name`), ''), u.`FullName`, 'Vendor'),
           COALESCE(vp.`mobile`, u.`Mobile`, '')
      INTO v_vendor_user_id, v_vendor_code, v_vendor_name, v_vendor_mob
      FROM `Vendors` v
      LEFT JOIN `Users` u ON u.`Id` = v.`UserId`
      LEFT JOIN `vendor_profiles` vp ON vp.`vendor_id` = v.`Id`
     WHERE v.`Id` = p_vendor_id
     LIMIT 1;

    CALL `sp_VM_UpsertCentralizedTransaction`(
        p_purchase_code, 'VendorPurchase', p_bill_number,
        'Vendor', v_vendor_user_id, p_vendor_id, v_vendor_name, v_vendor_code, v_vendor_mob,
        'Middleman', v_mm_portal_user_id, p_middleman_id, v_agency_name, v_mid_code, v_mid_mobile,
        TRIM(p_crop_name), COALESCE(NULLIF(TRIM(p_crop_variety), ''), 'Standard'), p_quantity, v_clean_unit, p_rate_per_unit,
        p_total_amount, GREATEST(0, p_total_amount - p_due_amount), p_due_amount,
        v_order_status, p_payment_status, IF(v_order_status = 'Pending', 'Pending', 'Verified'), NULL,
        p_purchase_date, IF(v_order_status = 'Accepted', UTC_TIMESTAMP(6), NULL)
    );

    IF v_mm_portal_user_id IS NOT NULL AND v_mm_portal_user_id > 0 THEN
        INSERT INTO `MiddlemanNotifications` (
            `UserId`, `Title`, `Description`, `Category`, `Priority`,
            `ActorName`, `ReferenceNumber`, `ModuleUrl`, `IsRead`, `CreatedAt`
        ) VALUES (
            v_mm_portal_user_id,
            CONCAT('New Vendor Purchase Order - ', p_purchase_code),
            CONCAT(COALESCE(v_vendor_name, 'Vendor'), ' placed order ', p_purchase_code, ' for ', p_quantity, ' ', v_clean_unit, ' of ', TRIM(p_crop_name), '.'),
            'Sales', 'High', COALESCE(v_vendor_name, 'Vendor'), p_purchase_code, '/middleman/vendor-sales', 0, NOW(6)
        );
    END IF;

    COMMIT;

    SELECT
        p.`Id`, p.`PurchaseCode`, 'Middleman' AS SupplierCategory, m.`Id` AS SupplierId,
        m.`MiddlemanCode` AS SupplierCode, m.`FullName` AS SupplierName, m.`MobileNumber` AS MobileNumber,
        p.`BillNumber`, p.`CropName`, p.`CropVariety`, p.`Quantity`, p.`Unit`, p.`RatePerUnit`,
        p.`TotalAmount`, p.`DueAmount`, (p.`TotalAmount` - p.`DueAmount`) AS PaidAmount,
        p.`PaymentStatus`, p.`OrderStatus`, p.`RejectionReason`, p.`DecisionAt`, p.`PurchaseDate`, p.`CreatedAt`
    FROM `vendor_middleman_purchases` p
    INNER JOIN `vendor_middlemen` m ON p.`MiddlemanId` = m.`Id`
    WHERE p.`Id` = v_new_id;
END$$

DELIMITER ;

