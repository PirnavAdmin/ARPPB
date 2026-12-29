-- ============================================================================
-- ARPPB: Separate Farmer Payable and Additional Service-Provider Expenses
-- in Vendor Portal (MySQL 8+ / MariaDB 11+)
-- ============================================================================
-- Reuses existing tables (vendor_farmer_purchases, vendor_raw_material_stocks,
-- vp_ledger_entries, vendor_farmer_payments, farmer_sell_products).
-- Adds only nullable/default columns on vendor_farmer_purchases to track
-- separated service-provider expenses without creating new tables.
-- ============================================================================
USE `u819242402_arppb`;

-- 1. Idempotently add separated additional-charge tracking columns on vendor_farmer_purchases
SET @db_name = DATABASE();

SET @c1 = (SELECT COUNT(*) FROM INFORMATION_SCHEMA.COLUMNS WHERE TABLE_SCHEMA = @db_name AND TABLE_NAME = 'vendor_farmer_purchases' AND COLUMN_NAME = 'additional_charges');
SET @s1 = IF(@c1 = 0, 'ALTER TABLE `vendor_farmer_purchases` ADD COLUMN `additional_charges` DECIMAL(14,2) NOT NULL DEFAULT 0.00 AFTER `TotalAmount`', 'SELECT ''additional_charges exists''');
PREPARE st1 FROM @s1; EXECUTE st1; DEALLOCATE PREPARE st1;

SET @c2 = (SELECT COUNT(*) FROM INFORMATION_SCHEMA.COLUMNS WHERE TABLE_SCHEMA = @db_name AND TABLE_NAME = 'vendor_farmer_purchases' AND COLUMN_NAME = 'charges_json');
SET @s2 = IF(@c2 = 0, 'ALTER TABLE `vendor_farmer_purchases` ADD COLUMN `charges_json` LONGTEXT NULL AFTER `additional_charges`', 'SELECT ''charges_json exists''');
PREPARE st2 FROM @s2; EXECUTE st2; DEALLOCATE PREPARE st2;

DELIMITER $$

-- ----------------------------------------------------------------------------
-- 2. sp_Vendor_CreateFarmerPurchase
--    - Farmer Payable (vendor_farmer_purchases.TotalAmount & DueAmount,
--      vp_ledger_entries Farmer Purchase row, farmer_sell_products.total_amount)
--      = Product Subtotal (Quantity * RatePerUnit) ONLY.
--    - Additional Expenses (Transportation, Loading/Weighing, Other) are
--      recorded separately as 'Transporter' / 'Service Provider' ledger entries
--      and included in vendor_raw_material_stocks.AverageCost (Landed Cost).
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_Vendor_CreateFarmerPurchase`$$
CREATE PROCEDURE `sp_Vendor_CreateFarmerPurchase`(
    IN p_vendor_id BIGINT,
    IN p_farmer_id BIGINT,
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
    IN p_purchase_date DATETIME(6),
    IN p_additional_charges DECIMAL(14,2),
    IN p_charges_json LONGTEXT CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_payment_mode VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
)
BEGIN
    DECLARE v_new_id BIGINT;
    DECLARE v_farmer_name VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_farmer_code VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_farmer_mobile VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_stock_id BIGINT;
    DECLARE v_stock_code VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_batch_num VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_mov_id BIGINT;
    DECLARE v_purchase_ledger_id BIGINT;
    DECLARE v_pay_ledger_id BIGINT;
    DECLARE v_vch_code VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_paid_now DECIMAL(14,2) DEFAULT 0.00;
    DECLARE v_clean_due DECIMAL(14,2) DEFAULT 0.00;
    DECLARE v_clean_status VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_next_stock_seq BIGINT DEFAULT 1;
    DECLARE v_resolved_farmer_id BIGINT DEFAULT NULL;
    DECLARE v_reg_farmer_id BIGINT DEFAULT NULL;
    DECLARE v_reg_code VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_reg_name VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_reg_email VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_reg_mobile VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_reg_village VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_reg_district VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_reg_state VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_reg_pin VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_farmer_crop_cnt INT DEFAULT 0;
    DECLARE v_matched_crop_id BIGINT DEFAULT 0;
    DECLARE v_product_subtotal DECIMAL(14,2) DEFAULT 0.00;
    DECLARE v_additional_charges DECIMAL(14,2) DEFAULT 0.00;
    DECLARE v_procurement_cost DECIMAL(14,2) DEFAULT 0.00;
    DECLARE v_landed_avg_cost DECIMAL(14,2) DEFAULT 0.00;
    DECLARE v_farmer_pay_mode VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_msg VARCHAR(255) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;

    -- JSON loop variables for separated service-provider expense vouchers
    DECLARE v_exp_idx INT DEFAULT 0;
    DECLARE v_exp_cnt INT DEFAULT 0;
    DECLARE v_exp_type VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_exp_recipient VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_exp_amt DECIMAL(14,2);
    DECLARE v_exp_status VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_exp_mode VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_exp_party_cat VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_exp_party_code VARCHAR(40) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_exp_paid DECIMAL(14,2);
    DECLARE v_exp_ledger_id BIGINT;
    DECLARE v_exp_pay_id BIGINT;
    DECLARE v_exp_fallback_amt DECIMAL(14,2);

    DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; RESIGNAL; END;

    IF p_crop_name IS NULL OR TRIM(p_crop_name) = '' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '400|Crop name is required.';
    END IF;
    IF p_quantity IS NULL OR p_quantity <= 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '400|Purchase quantity must be greater than zero.';
    END IF;
    IF p_rate_per_unit IS NULL OR p_rate_per_unit < 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '400|Rate per unit cannot be negative.';
    END IF;
    IF p_additional_charges IS NOT NULL AND p_additional_charges < 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '400|Additional charges cannot be negative.';
    END IF;

    SET v_product_subtotal = ROUND(p_quantity * p_rate_per_unit, 2);
    SET v_additional_charges = ROUND(GREATEST(0.00, COALESCE(p_additional_charges, 0.00)), 2);
    SET v_procurement_cost = v_product_subtotal + v_additional_charges;
    SET v_landed_avg_cost = CASE WHEN p_quantity > 0 THEN ROUND(v_procurement_cost / p_quantity, 2) ELSE p_rate_per_unit END;
    SET v_farmer_pay_mode = COALESCE(NULLIF(TRIM(p_payment_mode), ''), 'Bank Transfer');

    SELECT `Id` INTO v_resolved_farmer_id
      FROM `vendor_farmers`
     WHERE `Id` = p_farmer_id AND `VendorId` = p_vendor_id
     LIMIT 1;

    IF v_resolved_farmer_id IS NULL THEN
        SELECT f.`Id`, f.`FarmerCode`, u.`FullName`, u.`Email`, u.`Mobile`,
               f.`Village`, f.`District`, f.`State`, f.`PinCode`
          INTO v_reg_farmer_id, v_reg_code, v_reg_name, v_reg_email, v_reg_mobile,
               v_reg_village, v_reg_district, v_reg_state, v_reg_pin
          FROM `Farmers` f
          INNER JOIN `Users` u ON u.`Id` = f.`UserId`
         WHERE (f.`Id` = p_farmer_id OR f.`UserId` = p_farmer_id)
           AND u.`IsActive` = 1
         LIMIT 1;

        IF v_reg_farmer_id IS NULL THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '404|Farmer not found for this vendor.';
        END IF;

        SELECT `Id` INTO v_resolved_farmer_id
          FROM `vendor_farmers`
         WHERE `VendorId` = p_vendor_id
           AND (
               (`FarmerCode` COLLATE utf8mb4_unicode_ci = v_reg_code COLLATE utf8mb4_unicode_ci)
               OR (v_reg_mobile IS NOT NULL AND v_reg_mobile <> '' AND RIGHT(REGEXP_REPLACE(COALESCE(`MobileNumber`, ''), '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci = RIGHT(REGEXP_REPLACE(v_reg_mobile, '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci)
           )
         LIMIT 1;

        IF v_resolved_farmer_id IS NULL THEN
            INSERT INTO `vendor_farmers` (
                `VendorId`, `FarmerCode`, `FullName`, `Email`, `MobileNumber`,
                `Village`, `District`, `State`, `PinCode`,
                `Status`, `RegisteredAt`, `CreatedAt`, `UpdatedAt`
            ) VALUES (
                p_vendor_id, v_reg_code, COALESCE(v_reg_name, 'Farmer'), v_reg_email, COALESCE(v_reg_mobile, ''),
                COALESCE(v_reg_village, ''), COALESCE(v_reg_district, ''), COALESCE(v_reg_state, 'Andhra Pradesh'), v_reg_pin,
                'Active', UTC_TIMESTAMP(6), UTC_TIMESTAMP(6), UTC_TIMESTAMP(6)
            );
            SET v_resolved_farmer_id = LAST_INSERT_ID();
        END IF;
    ELSE
        SELECT f.`Id`
          INTO v_reg_farmer_id
          FROM `vendor_farmers` vf
          INNER JOIN `Farmers` f ON (
              (vf.`FarmerCode` IS NOT NULL AND vf.`FarmerCode` <> '' AND f.`FarmerCode` COLLATE utf8mb4_unicode_ci = vf.`FarmerCode` COLLATE utf8mb4_unicode_ci)
              OR EXISTS (
                  SELECT 1 FROM `Users` u
                  WHERE u.`Id` = f.`UserId`
                    AND u.`IsActive` = 1
                    AND vf.`MobileNumber` IS NOT NULL AND vf.`MobileNumber` <> ''
                    AND RIGHT(REGEXP_REPLACE(COALESCE(u.`Mobile`, ''), '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci = RIGHT(REGEXP_REPLACE(vf.`MobileNumber`, '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci
              )
          )
         WHERE vf.`Id` = v_resolved_farmer_id
         LIMIT 1;
    END IF;

    IF v_reg_farmer_id IS NOT NULL AND LOWER(COALESCE(p_payment_status, '')) <> 'draft' THEN
        SELECT COUNT(*) INTO v_farmer_crop_cnt
          FROM `farmer_crops` fc
         WHERE fc.`farmer_id` = v_reg_farmer_id
           AND fc.`is_active` = 1
           AND NULLIF(TRIM(fc.`crop_name`), '') IS NOT NULL;

        IF v_farmer_crop_cnt > 0 THEN
            SELECT fc.`id` INTO v_matched_crop_id
              FROM `farmer_crops` fc
             WHERE fc.`farmer_id` = v_reg_farmer_id
               AND fc.`is_active` = 1
               AND (
                   LOWER(TRIM(fc.`crop_name`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(p_crop_name)) COLLATE utf8mb4_unicode_ci
                   OR `fn_mm_norm_crop`(fc.`crop_name`) COLLATE utf8mb4_unicode_ci = `fn_mm_norm_crop`(p_crop_name) COLLATE utf8mb4_unicode_ci
               )
             ORDER BY fc.`id` DESC
             LIMIT 1;

            IF v_matched_crop_id IS NULL OR v_matched_crop_id = 0 THEN
                SET v_msg = CONCAT('400|Crop "', TRIM(p_crop_name), '" is not registered by the selected farmer.');
                SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = v_msg;
            END IF;
        END IF;
    END IF;

    SET p_farmer_id = v_resolved_farmer_id;

    IF p_purchase_date IS NULL THEN
        SET p_purchase_date = UTC_TIMESTAMP(6);
    END IF;

    -- Farmer Due/Paid are strictly computed against Product Subtotal (excludes Additional Charges)
    SET v_clean_due = LEAST(v_product_subtotal, GREATEST(0.00, COALESCE(p_due_amount, v_product_subtotal)));
    SET v_paid_now = ROUND(v_product_subtotal - v_clean_due, 2);
    SET v_clean_status = CASE
        WHEN LOWER(COALESCE(p_payment_status, '')) = 'draft' THEN 'Draft'
        WHEN v_clean_due <= 0 THEN 'Paid'
        WHEN v_clean_due < v_product_subtotal THEN 'Partial'
        ELSE 'Pending'
    END;

    START TRANSACTION;

    INSERT INTO `vendor_farmer_purchases` (
        `FarmerId`, `PurchaseCode`, `BillNumber`, `CropName`, `CropVariety`,
        `Quantity`, `Unit`, `RatePerUnit`, `TotalAmount`, `additional_charges`, `charges_json`,
        `DueAmount`, `PaymentStatus`, `PurchaseDate`, `CreatedAt`
    ) VALUES (
        p_farmer_id, p_purchase_code, p_bill_number, TRIM(p_crop_name), COALESCE(NULLIF(TRIM(p_crop_variety), ''), 'Standard'),
        p_quantity, COALESCE(NULLIF(TRIM(p_unit), ''), 'Quintal'), p_rate_per_unit,
        v_product_subtotal, v_additional_charges, p_charges_json,
        v_clean_due, v_clean_status, p_purchase_date, UTC_TIMESTAMP(6)
    );
    SET v_new_id = LAST_INSERT_ID();

    SELECT `FullName`, `FarmerCode`, `MobileNumber`
      INTO v_farmer_name, v_farmer_code, v_farmer_mobile
      FROM `vendor_farmers`
     WHERE `Id` = p_farmer_id;

    SET v_stock_id = NULL;
    SELECT `Id` INTO v_stock_id
      FROM `vendor_raw_material_stocks`
     WHERE `VendorId` = p_vendor_id AND `PurchaseId` = p_purchase_code
     ORDER BY `Id` ASC
     LIMIT 1;

    IF v_clean_status = 'Draft' THEN
        IF v_stock_id IS NOT NULL THEN
            DELETE FROM `vendor_stock_movements` WHERE `StockId` = v_stock_id;
            DELETE FROM `vendor_raw_material_stocks` WHERE `Id` = v_stock_id;
            SET v_stock_id = NULL;
        END IF;
    ELSE
        IF v_stock_id IS NULL THEN
            SELECT COALESCE(MAX(`Id`), 0) + 1 INTO v_next_stock_seq FROM `vendor_raw_material_stocks`;
            SET v_stock_code = CONCAT('STK-', LPAD(v_next_stock_seq, 4, '0'));
            SET v_batch_num = CONCAT('BCH-', UPPER(LEFT(REPLACE(TRIM(p_crop_name), ' ', ''), 3)), '-', LPAD(v_next_stock_seq, 4, '0'));

            INSERT INTO `vendor_raw_material_stocks` (
                `VendorId`, `StockCode`, `CropName`, `CropVariety`, `SupplierName`,
                `SupplierCategory`, `PurchaseId`, `BatchNumber`, `PurchaseDate`,
                `PurchasedQuantity`, `ProcessedQuantity`, `AvailableQuantity`, `Unit`,
                `AverageCost`, `QualityGrade`, `Status`, `MinThresholdQuantity`,
                `CreatedAt`, `UpdatedAt`
            ) VALUES (
                p_vendor_id, v_stock_code, TRIM(p_crop_name), COALESCE(NULLIF(TRIM(p_crop_variety), ''), 'Standard'), COALESCE(v_farmer_name, 'Farmer'),
                'Farmer', p_purchase_code, v_batch_num, p_purchase_date,
                p_quantity, 0.00, p_quantity, COALESCE(NULLIF(TRIM(p_unit), ''), 'Quintal'),
                v_landed_avg_cost, 'Grade A (Standard FAQ)', 'In Stock', 15.00,
                UTC_TIMESTAMP(6), UTC_TIMESTAMP(6)
            );
            SET v_stock_id = LAST_INSERT_ID();

            INSERT INTO `vendor_stock_movements` (
                `StockId`, `MovementCode`, `MovementDate`, `BatchNumber`, `CropName`,
                `MovementType`, `ReferenceId`, `QuantityChange`, `Unit`, `BalanceAfter`,
                `Remarks`, `CreatedAt`
            ) VALUES (
                v_stock_id, CONCAT('TMP-MOV-', v_stock_id), UTC_TIMESTAMP(6), v_batch_num, TRIM(p_crop_name),
                'Purchase Inward', p_purchase_code, p_quantity, COALESCE(NULLIF(TRIM(p_unit), ''), 'Quintal'), p_quantity,
                CONCAT('Stock inward for ', TRIM(p_crop_name), ' (Farmer purchase from ', COALESCE(v_farmer_name, 'Farmer'), ')'),
                UTC_TIMESTAMP(6)
            );
            SET v_mov_id = LAST_INSERT_ID();
            UPDATE `vendor_stock_movements` SET `MovementCode` = CONCAT('MOV-', LPAD(v_mov_id, 4, '0')) WHERE `Id` = v_mov_id;
        END IF;

        IF NOT EXISTS (SELECT 1 FROM `vendor_stock_source_links` WHERE `StockId` = v_stock_id AND `FarmerPurchaseId` = v_new_id) THEN
            INSERT INTO `vendor_stock_source_links` (`StockId`, `FarmerPurchaseId`, `MiddlemanPurchaseId`, `CreatedAt`)
            VALUES (v_stock_id, v_new_id, NULL, UTC_TIMESTAMP(6));
        END IF;
    END IF;

    -- Entry 1: Farmer Product Payable ONLY (Product Subtotal)
    INSERT INTO `vp_ledger_entries` (
        `vendor_id`, `voucher_code`, `transaction_code`, `entry_date`,
        `description`, `party_name`, `party_code`, `party_category`,
        `ledger_category`, `debit`, `credit`, `expected_payment_date`,
        `status`, `settled_amount`, `created_at`, `updated_at`
    ) VALUES (
        p_vendor_id, CONCAT('TMP-VCH-', v_new_id), p_purchase_code, p_purchase_date,
        CONCAT('Farmer Procurement (Produce Only) - ', TRIM(p_crop_name), ' (', p_quantity, ' ', COALESCE(NULLIF(TRIM(p_unit), ''), 'Quintal'), ')'),
        COALESCE(v_farmer_name, 'Farmer'), v_farmer_code, 'Farmer',
        'Purchase', 0.00, v_product_subtotal, DATE(p_purchase_date),
        CASE WHEN v_clean_due <= 0 THEN 'Paid' WHEN v_clean_due < v_product_subtotal THEN 'Partial' ELSE 'Unpaid' END,
        v_paid_now, UTC_TIMESTAMP(6), UTC_TIMESTAMP(6)
    );
    SET v_purchase_ledger_id = LAST_INSERT_ID();
    SET v_vch_code = CONCAT('VCH-', LPAD(v_purchase_ledger_id, 4, '0'));
    UPDATE `vp_ledger_entries` SET `voucher_code` = v_vch_code WHERE `id` = v_purchase_ledger_id;

    IF v_paid_now > 0 THEN
        INSERT INTO `vp_ledger_entries` (
            `vendor_id`, `voucher_code`, `transaction_code`, `entry_date`,
            `description`, `party_name`, `party_code`, `party_category`,
            `ledger_category`, `debit`, `credit`, `status`, `settled_amount`,
            `payment_mode`, `reference_no`, `related_entry_id`, `created_at`, `updated_at`
        ) VALUES (
            p_vendor_id, CONCAT('TMP-PAY-', v_purchase_ledger_id), p_purchase_code, p_purchase_date,
            CONCAT('Initial farmer product payment against ', p_purchase_code),
            COALESCE(v_farmer_name, 'Farmer'), v_farmer_code, 'Farmer',
            'Payment', v_paid_now, 0.00, 'Paid', v_paid_now,
            v_farmer_pay_mode, p_purchase_code, v_purchase_ledger_id, UTC_TIMESTAMP(6), UTC_TIMESTAMP(6)
        );
        SET v_pay_ledger_id = LAST_INSERT_ID();
        UPDATE `vp_ledger_entries` SET `voucher_code` = CONCAT('VCH-', LPAD(v_pay_ledger_id, 4, '0')) WHERE `id` = v_pay_ledger_id;

        INSERT INTO `vendor_farmer_payments` (
            `FarmerId`, `PaymentCode`, `VoucherNumber`, `Amount`,
            `PaymentMethod`, `PaymentDate`, `ReferenceNumber`, `Status`,
            `Notes`, `CreatedAt`
        ) VALUES (
            p_farmer_id, CONCAT('PAY-F-L', v_pay_ledger_id), CONCAT('VCH-', LPAD(v_pay_ledger_id, 4, '0')), v_paid_now,
            v_farmer_pay_mode, p_purchase_date, p_purchase_code, 'Completed',
            CONCAT('Initial product payment for purchase ', p_purchase_code), UTC_TIMESTAMP(6)
        );
    END IF;

    -- Entries 2..N: Separate Service-Provider Expense Payables (when non-draft and additional charges > 0)
    IF v_clean_status <> 'Draft' AND v_additional_charges > 0 THEN
        IF p_charges_json IS NOT NULL AND JSON_VALID(p_charges_json) AND JSON_TYPE(p_charges_json) = 'ARRAY' THEN
            SET v_exp_cnt = JSON_LENGTH(p_charges_json);
        ELSE
            SET v_exp_cnt = 0;
        END IF;

        SET v_exp_idx = 0;
        SET v_exp_fallback_amt = 0.00;
        WHILE v_exp_idx < v_exp_cnt DO
            SET v_exp_type = COALESCE(NULLIF(TRIM(JSON_UNQUOTE(JSON_EXTRACT(p_charges_json, CONCAT('$[', v_exp_idx, '].expenseType')))), ''), 'Service Expense');
            SET v_exp_recipient = NULLIF(TRIM(JSON_UNQUOTE(JSON_EXTRACT(p_charges_json, CONCAT('$[', v_exp_idx, '].recipientName')))), '');
            SET v_exp_amt = ROUND(GREATEST(0.00, COALESCE(CAST(JSON_UNQUOTE(JSON_EXTRACT(p_charges_json, CONCAT('$[', v_exp_idx, '].amount'))) AS DECIMAL(14,2)), 0.00)), 2);
            SET v_exp_status = COALESCE(NULLIF(TRIM(JSON_UNQUOTE(JSON_EXTRACT(p_charges_json, CONCAT('$[', v_exp_idx, '].paymentStatus')))), ''), 'Pending');
            SET v_exp_mode = COALESCE(NULLIF(TRIM(JSON_UNQUOTE(JSON_EXTRACT(p_charges_json, CONCAT('$[', v_exp_idx, '].paymentMode')))), ''), 'Cash');

            IF v_exp_amt > 0 THEN
                SET v_exp_fallback_amt = v_exp_fallback_amt + v_exp_amt;
                SET v_exp_party_cat = IF(LOWER(v_exp_type) LIKE '%transport%', 'Transporter', 'Service Provider');
                SET v_exp_party_code = CASE
                    WHEN LOWER(v_exp_type) LIKE '%transport%' THEN 'SP-TRN'
                    WHEN LOWER(v_exp_type) LIKE '%load%' OR LOWER(v_exp_type) LIKE '%weigh%' OR LOWER(v_exp_type) LIKE '%hamali%' THEN 'SP-LOD'
                    ELSE 'SP-OTH'
                END;
                SET v_exp_recipient = COALESCE(v_exp_recipient, CONCAT('Pending ', v_exp_party_cat, ' Assignment'));
                SET v_exp_paid = IF(LOWER(v_exp_status) = 'paid', v_exp_amt, 0.00);

                INSERT INTO `vp_ledger_entries` (
                    `vendor_id`, `voucher_code`, `transaction_code`, `entry_date`,
                    `description`, `party_name`, `party_code`, `party_category`,
                    `ledger_category`, `debit`, `credit`, `expected_payment_date`,
                    `status`, `settled_amount`, `created_at`, `updated_at`
                ) VALUES (
                    p_vendor_id, CONCAT('TMP-SP-', v_new_id, '-', v_exp_idx), p_purchase_code, p_purchase_date,
                    CONCAT(v_exp_type, ' for ', p_purchase_code, ' (', TRIM(p_crop_name), ') - ', v_exp_recipient),
                    v_exp_recipient, v_exp_party_code, v_exp_party_cat,
                    'Service Expense', 0.00, v_exp_amt, DATE(p_purchase_date),
                    IF(v_exp_paid >= v_exp_amt, 'Paid', 'Unpaid'), v_exp_paid, UTC_TIMESTAMP(6), UTC_TIMESTAMP(6)
                );
                SET v_exp_ledger_id = LAST_INSERT_ID();
                UPDATE `vp_ledger_entries` SET `voucher_code` = CONCAT('VCH-', LPAD(v_exp_ledger_id, 4, '0')) WHERE `id` = v_exp_ledger_id;

                IF v_exp_paid > 0 THEN
                    INSERT INTO `vp_ledger_entries` (
                        `vendor_id`, `voucher_code`, `transaction_code`, `entry_date`,
                        `description`, `party_name`, `party_code`, `party_category`,
                        `ledger_category`, `debit`, `credit`, `status`, `settled_amount`,
                        `payment_mode`, `reference_no`, `related_entry_id`, `created_at`, `updated_at`
                    ) VALUES (
                        p_vendor_id, CONCAT('TMP-SPP-', v_exp_ledger_id), p_purchase_code, p_purchase_date,
                        CONCAT(v_exp_type, ' payment to ', v_exp_recipient, ' for ', p_purchase_code),
                        v_exp_recipient, v_exp_party_code, v_exp_party_cat,
                        'Payment', v_exp_paid, 0.00, 'Paid', v_exp_paid,
                        v_exp_mode, p_purchase_code, v_exp_ledger_id, UTC_TIMESTAMP(6), UTC_TIMESTAMP(6)
                    );
                    SET v_exp_pay_id = LAST_INSERT_ID();
                    UPDATE `vp_ledger_entries` SET `voucher_code` = CONCAT('VCH-', LPAD(v_exp_pay_id, 4, '0')) WHERE `id` = v_exp_pay_id;
                END IF;
            END IF;

            SET v_exp_idx = v_exp_idx + 1;
        END WHILE;

        -- Fallback aggregate service expense entry if caller provided additional_charges without breakdown items
        IF v_exp_fallback_amt = 0.00 THEN
            INSERT INTO `vp_ledger_entries` (
                `vendor_id`, `voucher_code`, `transaction_code`, `entry_date`,
                `description`, `party_name`, `party_code`, `party_category`,
                `ledger_category`, `debit`, `credit`, `expected_payment_date`,
                `status`, `settled_amount`, `created_at`, `updated_at`
            ) VALUES (
                p_vendor_id, CONCAT('TMP-SP-', v_new_id), p_purchase_code, p_purchase_date,
                CONCAT('Additional Procurement Expenses for ', p_purchase_code, ' (', TRIM(p_crop_name), ')'),
                'Pending Service Provider Assignment', 'SP-OTH', 'Service Provider',
                'Service Expense', 0.00, v_additional_charges, DATE(p_purchase_date),
                'Unpaid', 0.00, UTC_TIMESTAMP(6), UTC_TIMESTAMP(6)
            );
            SET v_exp_ledger_id = LAST_INSERT_ID();
            UPDATE `vp_ledger_entries` SET `voucher_code` = CONCAT('VCH-', LPAD(v_exp_ledger_id, 4, '0')) WHERE `id` = v_exp_ledger_id;
        END IF;
    END IF;

    -- Farmer-facing sell order exposes Product Subtotal (Farmer Payable) ONLY
    IF v_reg_farmer_id IS NOT NULL AND v_clean_status <> 'Draft' THEN
        UPDATE `vendor_farmer_purchases`
           SET `OrderStatus` = 'Pending'
         WHERE `Id` = v_new_id;

        INSERT IGNORE INTO `farmer_sell_products` (
            `sale_code`, `farmer_id`, `crop_id`, `buyer_category`, `buyer_name`, `buyer_mobile`,
            `crop_name`, `crop_variety`, `quality_grade`, `selling_quantity`, `unit`,
            `price_per_unit`, `total_amount`, `pickup_location`, `expected_pickup_date`,
            `notes`, `status`, `otp_status`, `is_active`, `created_at`, `updated_at`
        )
        SELECT
            p_purchase_code,
            v_reg_farmer_id,
            COALESCE(v_matched_crop_id, 0),
            'Vendor',
            COALESCE(NULLIF(TRIM(vp.`business_name`), ''), u_v.`FullName`, 'Vendor'),
            COALESCE(vp.`mobile`, u_v.`Mobile`, ''),
            TRIM(p_crop_name),
            COALESCE(NULLIF(TRIM(p_crop_variety), ''), 'Standard'),
            'Standard',
            p_quantity,
            COALESCE(NULLIF(TRIM(p_unit), ''), 'Quintal'),
            p_rate_per_unit,
            v_product_subtotal,
            COALESCE(NULLIF(TRIM(vp.`business_address`), ''), 'Vendor Warehouse'),
            p_purchase_date,
            CONCAT('Vendor purchase order ', p_purchase_code),
            'Pending OTP Confirmation',
            'Pending',
            1,
            UTC_TIMESTAMP(6),
            UTC_TIMESTAMP(6)
        FROM `Vendors` v
        LEFT JOIN `Users` u_v ON u_v.`Id` = v.`UserId`
        LEFT JOIN `vendor_profiles` vp ON vp.`vendor_id` = v.`Id`
        WHERE v.`Id` = p_vendor_id
        LIMIT 1;

        INSERT INTO `farmer_notifications` (`farmer_id`, `title`, `message`, `category`, `severity`, `target_section`, `reference_code`, `is_read`, `created_at`, `updated_at`)
        SELECT f.`UserId`,
               CONCAT('New Vendor Order - ', p_purchase_code),
               CONCAT('Vendor placed purchase order ', p_purchase_code, ' for ', p_quantity, ' ', COALESCE(NULLIF(TRIM(p_unit), ''), 'Quintal'), ' of ', TRIM(p_crop_name), '.'),
               'orders', 'info', 'orders', p_purchase_code, 0, UTC_TIMESTAMP(6), UTC_TIMESTAMP(6)
          FROM `Farmers` f
         WHERE f.`Id` = v_reg_farmer_id
         LIMIT 1;
    END IF;

    COMMIT;

    SELECT
        p.`Id`, p.`PurchaseCode`, 'Farmer' AS SupplierCategory,
        f.`Id` AS SupplierId, f.`FarmerCode` AS SupplierCode, f.`FullName` AS SupplierName, f.`MobileNumber` AS MobileNumber,
        p.`BillNumber`, p.`CropName`, p.`CropVariety`, p.`Quantity`, p.`Unit`, p.`RatePerUnit`,
        ROUND(p.`Quantity` * p.`RatePerUnit`, 2) AS ItemsSubtotal,
        COALESCE(p.`additional_charges`, 0.00) AS AdditionalCharges,
        ROUND(p.`TotalAmount` + COALESCE(p.`additional_charges`, 0.00), 2) AS TotalProcurementCost,
        p.`charges_json` AS ChargesJson,
        p.`TotalAmount`, p.`DueAmount`, (p.`TotalAmount` - p.`DueAmount`) AS PaidAmount,
        p.`PaymentStatus`, p.`PurchaseDate`, p.`CreatedAt`
    FROM `vendor_farmer_purchases` p
    INNER JOIN `vendor_farmers` f ON p.`FarmerId` = f.`Id`
    WHERE p.`Id` = v_new_id;
END$$

-- ----------------------------------------------------------------------------
-- 3. sp_Vendor_GetPurchases & sp_Vendor_GetPurchaseById & sp_Vendor_GetPurchasesSummary
--    Surface ItemsSubtotal, AdditionalCharges, TotalProcurementCost, ChargesJson
--    while keeping Farmer Payable (TotalAmount & DueAmount) separate.
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_Vendor_GetPurchasesSummary`$$
CREATE PROCEDURE `sp_Vendor_GetPurchasesSummary`(
    IN p_vendor_id BIGINT,
    IN p_from_date DATETIME(6),
    IN p_to_date DATETIME(6)
)
BEGIN
    SELECT
        COALESCE((
            SELECT COUNT(*)
            FROM `vendor_farmer_purchases` p
            INNER JOIN `vendor_farmers` f ON p.`FarmerId` = f.`Id`
            WHERE f.`VendorId` = p_vendor_id
              AND (p_from_date IS NULL OR p.`PurchaseDate` >= p_from_date)
              AND (p_to_date IS NULL OR p.`PurchaseDate` < p_to_date)
        ), 0) AS FarmerPurchaseCount,

        COALESCE((
            SELECT SUM(p.`Quantity`)
            FROM `vendor_farmer_purchases` p
            INNER JOIN `vendor_farmers` f ON p.`FarmerId` = f.`Id`
            WHERE f.`VendorId` = p_vendor_id
              AND (p_from_date IS NULL OR p.`PurchaseDate` >= p_from_date)
              AND (p_to_date IS NULL OR p.`PurchaseDate` < p_to_date)
        ), 0.00) AS FarmerPurchaseQuantity,

        COALESCE((
            SELECT SUM(p.`TotalAmount` + COALESCE(p.`additional_charges`, 0.00))
            FROM `vendor_farmer_purchases` p
            INNER JOIN `vendor_farmers` f ON p.`FarmerId` = f.`Id`
            WHERE f.`VendorId` = p_vendor_id
              AND (p_from_date IS NULL OR p.`PurchaseDate` >= p_from_date)
              AND (p_to_date IS NULL OR p.`PurchaseDate` < p_to_date)
        ), 0.00) AS FarmerPurchaseAmount,

        COALESCE((
            SELECT SUM(p.`DueAmount`)
            FROM `vendor_farmer_purchases` p
            INNER JOIN `vendor_farmers` f ON p.`FarmerId` = f.`Id`
            WHERE f.`VendorId` = p_vendor_id
              AND (p_from_date IS NULL OR p.`PurchaseDate` >= p_from_date)
              AND (p_to_date IS NULL OR p.`PurchaseDate` < p_to_date)
        ), 0.00) AS FarmerDueAmount,

        COALESCE((
            SELECT COUNT(*)
            FROM `vendor_middleman_purchases` p
            INNER JOIN `vendor_middlemen` m ON p.`MiddlemanId` = m.`Id`
            WHERE m.`VendorId` = p_vendor_id
              AND (p_from_date IS NULL OR p.`PurchaseDate` >= p_from_date)
              AND (p_to_date IS NULL OR p.`PurchaseDate` < p_to_date)
        ), 0) AS MiddlemanPurchaseCount,

        COALESCE((
            SELECT SUM(p.`Quantity`)
            FROM `vendor_middleman_purchases` p
            INNER JOIN `vendor_middlemen` m ON p.`MiddlemanId` = m.`Id`
            WHERE m.`VendorId` = p_vendor_id
              AND (p_from_date IS NULL OR p.`PurchaseDate` >= p_from_date)
              AND (p_to_date IS NULL OR p.`PurchaseDate` < p_to_date)
        ), 0.00) AS MiddlemanPurchaseQuantity,

        COALESCE((
            SELECT SUM(p.`TotalAmount`)
            FROM `vendor_middleman_purchases` p
            INNER JOIN `vendor_middlemen` m ON p.`MiddlemanId` = m.`Id`
            WHERE m.`VendorId` = p_vendor_id
              AND (p_from_date IS NULL OR p.`PurchaseDate` >= p_from_date)
              AND (p_to_date IS NULL OR p.`PurchaseDate` < p_to_date)
        ), 0.00) AS MiddlemanPurchaseAmount,

        COALESCE((
            SELECT SUM(p.`DueAmount`)
            FROM `vendor_middleman_purchases` p
            INNER JOIN `vendor_middlemen` m ON p.`MiddlemanId` = m.`Id`
            WHERE m.`VendorId` = p_vendor_id
              AND (p_from_date IS NULL OR p.`PurchaseDate` >= p_from_date)
              AND (p_to_date IS NULL OR p.`PurchaseDate` < p_to_date)
        ), 0.00) AS MiddlemanDueAmount;
END$$

DROP PROCEDURE IF EXISTS `sp_Vendor_GetPurchases`$$
CREATE PROCEDURE `sp_Vendor_GetPurchases`(
    IN p_vendor_id BIGINT,
    IN p_supplier_category VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_payment_status VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_crop VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_search VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_from_date DATETIME(6),
    IN p_to_date DATETIME(6),
    IN p_page_number INT,
    IN p_page_size INT
)
BEGIN
    DECLARE v_offset INT DEFAULT 0;
    DECLARE v_norm_status VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    IF p_page_number < 1 THEN SET p_page_number = 1; END IF;
    IF p_page_size < 1 THEN SET p_page_size = 200; END IF;
    SET v_offset = (p_page_number - 1) * p_page_size;
    SET v_norm_status = LOWER(COALESCE(p_payment_status, ''));

    DROP TEMPORARY TABLE IF EXISTS tmp_vendor_purchases;
    CREATE TEMPORARY TABLE tmp_vendor_purchases (
        `Id` BIGINT, `PurchaseCode` VARCHAR(50), `SupplierCategory` VARCHAR(30),
        `SupplierId` BIGINT, `SupplierCode` VARCHAR(50), `SupplierName` VARCHAR(200),
        `MobileNumber` VARCHAR(20), `BillNumber` VARCHAR(50), `CropName` VARCHAR(100),
        `CropVariety` VARCHAR(100), `Quantity` DECIMAL(12,2), `Unit` VARCHAR(20),
        `RatePerUnit` DECIMAL(12,2),
        `ItemsSubtotal` DECIMAL(14,2), `AdditionalCharges` DECIMAL(14,2),
        `TotalProcurementCost` DECIMAL(14,2), `ChargesJson` LONGTEXT,
        `TotalAmount` DECIMAL(14,2), `DueAmount` DECIMAL(14,2),
        `PaidAmount` DECIMAL(14,2), `PaymentStatus` VARCHAR(30), `OrderStatus` VARCHAR(30),
        `RejectionReason` VARCHAR(500), `DecisionAt` DATETIME(6),
        `PurchaseDate` DATETIME(6), `CreatedAt` DATETIME(6)
    ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

    IF p_supplier_category IS NULL OR LOWER(p_supplier_category) = 'all' OR LOWER(p_supplier_category) = 'farmer' THEN
        INSERT INTO tmp_vendor_purchases
        SELECT p.`Id`, p.`PurchaseCode`, 'Farmer', f.`Id`, f.`FarmerCode`, f.`FullName`, f.`MobileNumber`,
               p.`BillNumber`, p.`CropName`, p.`CropVariety`, p.`Quantity`, p.`Unit`, p.`RatePerUnit`,
               ROUND(p.`Quantity` * p.`RatePerUnit`, 2),
               COALESCE(p.`additional_charges`, 0.00),
               ROUND(p.`TotalAmount` + COALESCE(p.`additional_charges`, 0.00), 2),
               p.`charges_json`,
               p.`TotalAmount`, p.`DueAmount`, (p.`TotalAmount` - p.`DueAmount`), p.`PaymentStatus`,
               COALESCE(NULLIF(TRIM(p.`OrderStatus`), ''), 'Accepted'), p.`RejectionReason`, p.`DecisionAt`, p.`PurchaseDate`, p.`CreatedAt`
        FROM `vendor_farmer_purchases` p
        INNER JOIN `vendor_farmers` f ON p.`FarmerId` = f.`Id`
        WHERE f.`VendorId` = p_vendor_id
          AND (v_norm_status = '' OR v_norm_status = 'all'
               OR LOWER(p.`PaymentStatus`) = v_norm_status
               OR (v_norm_status IN ('partial', 'partially paid') AND LOWER(p.`PaymentStatus`) IN ('partial', 'partially paid'))
               OR (v_norm_status IN ('unpaid', 'pending') AND LOWER(p.`PaymentStatus`) IN ('unpaid', 'pending')))
          AND (p_crop IS NULL OR LOWER(p_crop) = 'all' OR LOWER(p.`CropName`) LIKE CONCAT('%', LOWER(p_crop), '%'))
          AND (p_from_date IS NULL OR p.`PurchaseDate` >= p_from_date)
          AND (p_to_date IS NULL OR p.`PurchaseDate` < p_to_date)
          AND (p_search IS NULL OR p_search = '' OR
               LOWER(p.`PurchaseCode`) LIKE CONCAT('%', LOWER(p_search), '%') OR
               LOWER(p.`BillNumber`) LIKE CONCAT('%', LOWER(p_search), '%') OR
               LOWER(f.`FullName`) LIKE CONCAT('%', LOWER(p_search), '%') OR
               LOWER(f.`MobileNumber`) LIKE CONCAT('%', LOWER(p_search), '%') OR
               LOWER(p.`CropName`) LIKE CONCAT('%', LOWER(p_search), '%'));
    END IF;

    IF p_supplier_category IS NULL OR LOWER(p_supplier_category) = 'all' OR LOWER(p_supplier_category) = 'middleman' THEN
        INSERT INTO tmp_vendor_purchases
        SELECT p.`Id`, p.`PurchaseCode`, 'Middleman', m.`Id`, m.`MiddlemanCode`,
               COALESCE(NULLIF(TRIM(m.`BusinessName`), ''), m.`FullName`), m.`MobileNumber`,
               p.`BillNumber`, p.`CropName`, p.`CropVariety`, p.`Quantity`, p.`Unit`, p.`RatePerUnit`,
               ROUND(p.`Quantity` * p.`RatePerUnit`, 2),
               GREATEST(0.00, p.`TotalAmount` - ROUND(p.`Quantity` * p.`RatePerUnit`, 2)),
               p.`TotalAmount`,
               NULL,
               p.`TotalAmount`, p.`DueAmount`, (p.`TotalAmount` - p.`DueAmount`), p.`PaymentStatus`,
               COALESCE(NULLIF(TRIM(p.`OrderStatus`), ''), 'Pending'),
               p.`RejectionReason`,
               p.`DecisionAt`,
               p.`PurchaseDate`, p.`CreatedAt`
        FROM `vendor_middleman_purchases` p
        INNER JOIN `vendor_middlemen` m ON p.`MiddlemanId` = m.`Id`
        WHERE m.`VendorId` = p_vendor_id
          AND (v_norm_status = '' OR v_norm_status = 'all'
               OR LOWER(p.`PaymentStatus`) = v_norm_status
               OR (v_norm_status IN ('partial', 'partially paid') AND LOWER(p.`PaymentStatus`) IN ('partial', 'partially paid'))
               OR (v_norm_status IN ('unpaid', 'pending') AND LOWER(p.`PaymentStatus`) IN ('unpaid', 'pending')))
          AND (p_crop IS NULL OR LOWER(p_crop) = 'all' OR LOWER(p.`CropName`) LIKE CONCAT('%', LOWER(p_crop), '%'))
          AND (p_from_date IS NULL OR p.`PurchaseDate` >= p_from_date)
          AND (p_to_date IS NULL OR p.`PurchaseDate` < p_to_date)
          AND (p_search IS NULL OR p_search = '' OR
               LOWER(p.`PurchaseCode`) LIKE CONCAT('%', LOWER(p_search), '%') OR
               LOWER(p.`BillNumber`) LIKE CONCAT('%', LOWER(p_search), '%') OR
               LOWER(m.`FullName`) LIKE CONCAT('%', LOWER(p_search), '%') OR
               LOWER(m.`BusinessName`) LIKE CONCAT('%', LOWER(p_search), '%') OR
               LOWER(m.`MobileNumber`) LIKE CONCAT('%', LOWER(p_search), '%') OR
               LOWER(p.`CropName`) LIKE CONCAT('%', LOWER(p_search), '%'));
    END IF;

    SELECT COUNT(*) AS TotalCount FROM tmp_vendor_purchases;
    SELECT * FROM tmp_vendor_purchases ORDER BY `PurchaseDate` DESC, `Id` DESC LIMIT p_page_size OFFSET v_offset;
    DROP TEMPORARY TABLE IF EXISTS tmp_vendor_purchases;
END$$

DROP PROCEDURE IF EXISTS `sp_Vendor_GetPurchaseById`$$
CREATE PROCEDURE `sp_Vendor_GetPurchaseById`(
    IN p_vendor_id BIGINT,
    IN p_purchase_id VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_supplier_category VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
)
BEGIN
    DECLARE v_clean_id VARCHAR(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_numeric_id BIGINT DEFAULT NULL;

    SET v_clean_id = TRIM(COALESCE(p_purchase_id, ''));
    IF v_clean_id REGEXP '^[0-9]+$' THEN
        SET v_numeric_id = CAST(v_clean_id AS UNSIGNED);
    END IF;

    IF LOWER(TRIM(COALESCE(p_supplier_category, ''))) = 'middleman' THEN
        SELECT
            p.`Id`, p.`PurchaseCode`, 'Middleman' AS SupplierCategory,
            m.`Id` AS SupplierId, m.`MiddlemanCode` AS SupplierCode, m.`FullName` AS SupplierName,
            m.`BusinessName` AS SupplierBusinessName, m.`MobileNumber` AS MobileNumber, m.`Email` AS Email,
            m.`Gstin`, m.`MarketYardLocation` AS VillageOrMarket, m.`District`, m.`State`,
            p.`BillNumber`, p.`CropName`, p.`CropVariety`, p.`Quantity`, p.`Unit`, p.`RatePerUnit`,
            ROUND(p.`Quantity` * p.`RatePerUnit`, 2) AS ItemsSubtotal,
            GREATEST(0.00, p.`TotalAmount` - ROUND(p.`Quantity` * p.`RatePerUnit`, 2)) AS AdditionalCharges,
            p.`TotalAmount` AS TotalProcurementCost,
            NULL AS ChargesJson,
            p.`TotalAmount`, p.`DueAmount`, (p.`TotalAmount` - p.`DueAmount`) AS PaidAmount,
            p.`PaymentStatus`, COALESCE(NULLIF(TRIM(p.`OrderStatus`), ''), 'Pending') AS OrderStatus,
            p.`RejectionReason`, p.`DecisionAt`, p.`PurchaseDate`, p.`CreatedAt`
        FROM `vendor_middleman_purchases` p
        INNER JOIN `vendor_middlemen` m ON p.`MiddlemanId` = m.`Id`
        WHERE m.`VendorId` = p_vendor_id
          AND (
              (v_numeric_id IS NOT NULL AND p.`Id` = v_numeric_id)
              OR p.`PurchaseCode` = v_clean_id
          )
        LIMIT 1;
    ELSE
        SELECT
            p.`Id`, p.`PurchaseCode`, 'Farmer' AS SupplierCategory,
            f.`Id` AS SupplierId, f.`FarmerCode` AS SupplierCode, f.`FullName` AS SupplierName,
            f.`FullName` AS SupplierBusinessName, f.`MobileNumber` AS MobileNumber, f.`Email` AS Email,
            '' AS Gstin, f.`Village` AS VillageOrMarket, f.`District`, f.`State`,
            p.`BillNumber`, p.`CropName`, p.`CropVariety`, p.`Quantity`, p.`Unit`, p.`RatePerUnit`,
            ROUND(p.`Quantity` * p.`RatePerUnit`, 2) AS ItemsSubtotal,
            COALESCE(p.`additional_charges`, 0.00) AS AdditionalCharges,
            ROUND(p.`TotalAmount` + COALESCE(p.`additional_charges`, 0.00), 2) AS TotalProcurementCost,
            p.`charges_json` AS ChargesJson,
            p.`TotalAmount`, p.`DueAmount`, (p.`TotalAmount` - p.`DueAmount`) AS PaidAmount,
            p.`PaymentStatus`, COALESCE(NULLIF(TRIM(p.`OrderStatus`), ''), 'Accepted') AS OrderStatus,
            p.`RejectionReason`, p.`DecisionAt`,
            p.`PurchaseDate`, p.`CreatedAt`
        FROM `vendor_farmer_purchases` p
        INNER JOIN `vendor_farmers` f ON p.`FarmerId` = f.`Id`
        WHERE f.`VendorId` = p_vendor_id
          AND (
              (v_numeric_id IS NOT NULL AND p.`Id` = v_numeric_id)
              OR p.`PurchaseCode` = v_clean_id
          )
        LIMIT 1;
    END IF;
END$$

-- ----------------------------------------------------------------------------
-- 4. sp_VendorDashboard_GetSummary
--    Ensure FarmerPurchaseAmount includes applicable additional procurement expenses
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_VendorDashboard_GetSummary`$$
CREATE PROCEDURE `sp_VendorDashboard_GetSummary`(
    IN p_vendor_id BIGINT,
    IN p_from_date DATETIME(6),
    IN p_to_date DATETIME(6)
)
BEGIN
    SELECT
        (SELECT COUNT(DISTINCT `Id`) FROM `vendor_farmers` WHERE `VendorId` = p_vendor_id) AS TotalFarmers,
        (SELECT COUNT(DISTINCT `Id`) FROM `vendor_farmers` WHERE `VendorId` = p_vendor_id AND LOWER(COALESCE(`Status`, 'active')) = 'active') AS ActiveFarmers,
        (SELECT COUNT(DISTINCT `Id`) FROM `vendor_middlemen` WHERE `VendorId` = p_vendor_id) AS TotalMiddlemen,
        (SELECT COUNT(DISTINCT `Id`) FROM `vendor_middlemen` WHERE `VendorId` = p_vendor_id AND LOWER(COALESCE(`Status`, 'active')) = 'active') AS ActiveMiddlemen,
        (SELECT COUNT(DISTINCT `Id`) FROM `vendor_customers` WHERE `VendorId` = p_vendor_id) AS TotalCustomers,
        (SELECT COUNT(DISTINCT `Id`) FROM `vendor_customers` WHERE `VendorId` = p_vendor_id AND LOWER(COALESCE(`Status`, 'active')) = 'active') AS ActiveCustomers,

        COALESCE((
            SELECT COUNT(*) FROM `vendor_farmer_purchases` p
            INNER JOIN `vendor_farmers` f ON p.`FarmerId` = f.`Id`
            WHERE f.`VendorId` = p_vendor_id AND LOWER(COALESCE(p.`PaymentStatus`, '')) <> 'draft'
              AND (p_from_date IS NULL OR p.`PurchaseDate` >= p_from_date)
              AND (p_to_date IS NULL OR p.`PurchaseDate` < p_to_date)
        ), 0) AS FarmerPurchaseCount,
        COALESCE((
            SELECT SUM(p.`Quantity`) FROM `vendor_farmer_purchases` p
            INNER JOIN `vendor_farmers` f ON p.`FarmerId` = f.`Id`
            WHERE f.`VendorId` = p_vendor_id AND LOWER(COALESCE(p.`PaymentStatus`, '')) <> 'draft'
              AND (p_from_date IS NULL OR p.`PurchaseDate` >= p_from_date)
              AND (p_to_date IS NULL OR p.`PurchaseDate` < p_to_date)
        ), 0.00) AS FarmerPurchaseQuantity,
        COALESCE((
            SELECT SUM(p.`TotalAmount` + COALESCE(p.`additional_charges`, 0.00)) FROM `vendor_farmer_purchases` p
            INNER JOIN `vendor_farmers` f ON p.`FarmerId` = f.`Id`
            WHERE f.`VendorId` = p_vendor_id AND LOWER(COALESCE(p.`PaymentStatus`, '')) <> 'draft'
              AND (p_from_date IS NULL OR p.`PurchaseDate` >= p_from_date)
              AND (p_to_date IS NULL OR p.`PurchaseDate` < p_to_date)
        ), 0.00) AS FarmerPurchaseAmount,

        COALESCE((
            SELECT COUNT(*) FROM `vendor_middleman_purchases` p
            INNER JOIN `vendor_middlemen` m ON p.`MiddlemanId` = m.`Id`
            WHERE m.`VendorId` = p_vendor_id AND LOWER(COALESCE(p.`PaymentStatus`, '')) <> 'draft'
              AND (p_from_date IS NULL OR p.`PurchaseDate` >= p_from_date)
              AND (p_to_date IS NULL OR p.`PurchaseDate` < p_to_date)
        ), 0) AS MiddlemanPurchaseCount,
        COALESCE((
            SELECT SUM(p.`Quantity`) FROM `vendor_middleman_purchases` p
            INNER JOIN `vendor_middlemen` m ON p.`MiddlemanId` = m.`Id`
            WHERE m.`VendorId` = p_vendor_id AND LOWER(COALESCE(p.`PaymentStatus`, '')) <> 'draft'
              AND (p_from_date IS NULL OR p.`PurchaseDate` >= p_from_date)
              AND (p_to_date IS NULL OR p.`PurchaseDate` < p_to_date)
        ), 0.00) AS MiddlemanPurchaseQuantity,
        COALESCE((
            SELECT SUM(p.`TotalAmount`) FROM `vendor_middleman_purchases` p
            INNER JOIN `vendor_middlemen` m ON p.`MiddlemanId` = m.`Id`
            WHERE m.`VendorId` = p_vendor_id AND LOWER(COALESCE(p.`PaymentStatus`, '')) <> 'draft'
              AND (p_from_date IS NULL OR p.`PurchaseDate` >= p_from_date)
              AND (p_to_date IS NULL OR p.`PurchaseDate` < p_to_date)
        ), 0.00) AS MiddlemanPurchaseAmount,

        COALESCE((
            SELECT COUNT(*) FROM `vp_sales` s
            WHERE s.`vendor_id` = p_vendor_id AND s.`order_status` NOT IN ('Draft', 'Cancelled')
              AND (p_from_date IS NULL OR s.`sale_date` >= DATE(p_from_date))
              AND (p_to_date IS NULL OR s.`sale_date` < DATE(p_to_date))
        ), 0) AS TotalOrders,
        COALESCE((
            SELECT SUM(si.`quantity`) FROM `vp_sale_items` si
            INNER JOIN `vp_sales` s ON s.`id` = si.`sale_id`
            WHERE s.`vendor_id` = p_vendor_id AND s.`order_status` NOT IN ('Draft', 'Cancelled')
              AND (p_from_date IS NULL OR s.`sale_date` >= DATE(p_from_date))
              AND (p_to_date IS NULL OR s.`sale_date` < DATE(p_to_date))
        ), 0.00) AS SalesVolume,
        COALESCE((
            SELECT SUM(s.`total_amount`) FROM `vp_sales` s
            WHERE s.`vendor_id` = p_vendor_id AND s.`order_status` NOT IN ('Draft', 'Cancelled')
              AND (p_from_date IS NULL OR s.`sale_date` >= DATE(p_from_date))
              AND (p_to_date IS NULL OR s.`sale_date` < DATE(p_to_date))
        ), 0.00) AS TotalSales,

        COALESCE((
            SELECT SUM(`ProcessingExpenses`) FROM `vendor_processing_batches`
            WHERE `VendorId` = p_vendor_id
              AND (p_from_date IS NULL OR `ProcessingDate` >= p_from_date)
              AND (p_to_date IS NULL OR `ProcessingDate` < p_to_date)
        ), 0.00) AS ProcessingExpenses,

        COALESCE((
            SELECT SUM(si.`quantity` * si.`cost_per_unit`)
            FROM `vp_sale_items` si
            INNER JOIN `vp_sales` s ON s.`id` = si.`sale_id`
            WHERE s.`vendor_id` = p_vendor_id AND s.`order_status` NOT IN ('Draft', 'Cancelled')
              AND (p_from_date IS NULL OR s.`sale_date` >= DATE(p_from_date))
              AND (p_to_date IS NULL OR s.`sale_date` < DATE(p_to_date))
        ), 0.00) AS RawMaterialCost;

    SELECT dates.`PeriodStart`,
           COALESCE(SUM(dates.`FarmerAmount`), 0.00) AS FarmerPurchaseAmount,
           COALESCE(SUM(dates.`FarmerQty`), 0.00) AS FarmerPurchaseQuantity,
           COALESCE(SUM(dates.`MiddlemanAmount`), 0.00) AS MiddlemanPurchaseAmount,
           COALESCE(SUM(dates.`MiddlemanQty`), 0.00) AS MiddlemanPurchaseQuantity
    FROM (
        SELECT DATE(p.`PurchaseDate`) AS PeriodStart, (p.`TotalAmount` + COALESCE(p.`additional_charges`, 0.00)) AS FarmerAmount, p.`Quantity` AS FarmerQty, 0.00 AS MiddlemanAmount, 0.00 AS MiddlemanQty
        FROM `vendor_farmer_purchases` p INNER JOIN `vendor_farmers` f ON p.`FarmerId` = f.`Id`
        WHERE f.`VendorId` = p_vendor_id AND LOWER(COALESCE(p.`PaymentStatus`, '')) <> 'draft'
          AND (p_from_date IS NULL OR p.`PurchaseDate` >= p_from_date) AND (p_to_date IS NULL OR p.`PurchaseDate` < p_to_date)
        UNION ALL
        SELECT DATE(p.`PurchaseDate`) AS PeriodStart, 0.00, 0.00, p.`TotalAmount`, p.`Quantity`
        FROM `vendor_middleman_purchases` p INNER JOIN `vendor_middlemen` m ON p.`MiddlemanId` = m.`Id`
        WHERE m.`VendorId` = p_vendor_id AND LOWER(COALESCE(p.`PaymentStatus`, '')) <> 'draft'
          AND (p_from_date IS NULL OR p.`PurchaseDate` >= p_from_date) AND (p_to_date IS NULL OR p.`PurchaseDate` < p_to_date)
    ) dates
    GROUP BY dates.`PeriodStart` ORDER BY dates.`PeriodStart` ASC;

    SELECT `CropName`, `Unit`, COALESCE(SUM(`AvailableQuantity`), 0.00) AS AvailableQuantity
    FROM `vendor_raw_material_stocks` WHERE `VendorId` = p_vendor_id
    GROUP BY `CropName`, `Unit` ORDER BY AvailableQuantity DESC;

    SELECT `ProductCode` AS ProductId, `ProductName`, `BrandName`, `AvailableQuantity`, `SoldQuantity`,
           `Unit`, `SellingPrice`, `MinThresholdQuantity`, (`AvailableQuantity` <= `MinThresholdQuantity`) AS IsLowStock
    FROM `vendor_finished_products` WHERE `VendorId` = p_vendor_id ORDER BY `ProductName` ASC;

    SELECT s.`sale_date` AS PeriodStart, COALESCE(SUM(s.`total_amount`), 0.00) AS Revenue
    FROM `vp_sales` s
    WHERE s.`vendor_id` = p_vendor_id AND s.`order_status` NOT IN ('Draft', 'Cancelled')
      AND (p_from_date IS NULL OR s.`sale_date` >= DATE(p_from_date))
      AND (p_to_date IS NULL OR s.`sale_date` < DATE(p_to_date))
    GROUP BY s.`sale_date` ORDER BY PeriodStart ASC;

    SELECT si.`product_name` AS ProductName, COALESCE(SUM(si.`line_total`), 0.00) AS Revenue
    FROM `vp_sale_items` si INNER JOIN `vp_sales` s ON s.`id` = si.`sale_id`
    WHERE s.`vendor_id` = p_vendor_id AND s.`order_status` NOT IN ('Draft', 'Cancelled')
      AND (p_from_date IS NULL OR s.`sale_date` >= DATE(p_from_date))
      AND (p_to_date IS NULL OR s.`sale_date` < DATE(p_to_date))
    GROUP BY si.`product_name` ORDER BY Revenue DESC;
END$$

-- ----------------------------------------------------------------------------
-- 5. Vendor Ledger SPs: support independent Transporter / Service Provider
--    expense payables & settlements without altering Farmer purchase dues.
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_vp_ledger_list`$$
CREATE PROCEDURE `sp_vp_ledger_list`(
  IN p_vendor BIGINT, IN p_id BIGINT,
  IN p_tab VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
  IN p_ledger_cat VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
  IN p_party_cat VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
  IN p_party VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
  IN p_status VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
  IN p_entry_type VARCHAR(10) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
  IN p_search VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
  IN p_from DATETIME, IN p_to_excl DATETIME, IN p_page INT, IN p_size INT, IN p_asc TINYINT)
BEGIN
  DECLARE v_off INT;
  SET v_off = (GREATEST(p_page, 1) - 1) * p_size;

  SELECT COUNT(*) AS total FROM vp_ledger_entries e
   WHERE e.vendor_id = p_vendor AND (p_id IS NULL OR e.id = p_id)
     AND (p_tab IS NULL OR (p_tab = 'suppliers' AND e.party_category IN ('Farmer', 'Middleman', 'Transporter', 'Service Provider'))
          OR (p_tab = 'customers' AND e.party_category = 'Customer')
          OR (p_tab = 'processing' AND e.ledger_category = 'Processing Expense'))
     AND (p_ledger_cat IS NULL OR e.ledger_category = p_ledger_cat)
     AND (p_party_cat IS NULL OR e.party_category = p_party_cat)
     AND (p_party IS NULL OR e.party_name = p_party OR e.party_code = p_party)
     AND (p_status IS NULL
          OR e.status = CASE p_status WHEN 'Pending' THEN 'Unpaid' WHEN 'Partially Paid' THEN 'Partial' ELSE p_status END
          OR (p_status = 'Overdue' AND e.status IN ('Unpaid', 'Partial') AND e.expected_payment_date < UTC_DATE()))
     AND (p_entry_type IS NULL OR (p_entry_type = 'debit' AND e.debit > 0) OR (p_entry_type = 'credit' AND e.credit > 0))
     AND (p_search IS NULL OR e.voucher_code LIKE CONCAT('%', p_search, '%') OR e.transaction_code LIKE CONCAT('%', p_search, '%')
          OR e.party_name LIKE CONCAT('%', p_search, '%') OR e.description LIKE CONCAT('%', p_search, '%'))
     AND (p_from IS NULL OR e.entry_date >= p_from) AND (p_to_excl IS NULL OR e.entry_date < p_to_excl);

  WITH r AS (
    SELECT x.id,
           SUM(CASE WHEN x.status = 'Cancelled' THEN 0
                    WHEN x.party_category IN ('Farmer', 'Middleman', 'Transporter', 'Service Provider') THEN x.credit - x.debit
                    ELSE x.debit - x.credit END)
             OVER (PARTITION BY x.party_category, x.party_name ORDER BY x.entry_date, x.id) AS running_balance
      FROM vp_ledger_entries x WHERE x.vendor_id = p_vendor)
  SELECT e.*, COALESCE(r.running_balance, 0) AS running_balance
    FROM vp_ledger_entries e LEFT JOIN r ON r.id = e.id
   WHERE e.vendor_id = p_vendor AND (p_id IS NULL OR e.id = p_id)
     AND (p_tab IS NULL OR (p_tab = 'suppliers' AND e.party_category IN ('Farmer', 'Middleman', 'Transporter', 'Service Provider'))
          OR (p_tab = 'customers' AND e.party_category = 'Customer')
          OR (p_tab = 'processing' AND e.ledger_category = 'Processing Expense'))
     AND (p_ledger_cat IS NULL OR e.ledger_category = p_ledger_cat)
     AND (p_party_cat IS NULL OR e.party_category = p_party_cat)
     AND (p_party IS NULL OR e.party_name = p_party OR e.party_code = p_party)
     AND (p_status IS NULL
          OR e.status = CASE p_status WHEN 'Pending' THEN 'Unpaid' WHEN 'Partially Paid' THEN 'Partial' ELSE p_status END
          OR (p_status = 'Overdue' AND e.status IN ('Unpaid', 'Partial') AND e.expected_payment_date < UTC_DATE()))
     AND (p_entry_type IS NULL OR (p_entry_type = 'debit' AND e.debit > 0) OR (p_entry_type = 'credit' AND e.credit > 0))
     AND (p_search IS NULL OR e.voucher_code LIKE CONCAT('%', p_search, '%') OR e.transaction_code LIKE CONCAT('%', p_search, '%')
          OR e.party_name LIKE CONCAT('%', p_search, '%') OR e.description LIKE CONCAT('%', p_search, '%'))
     AND (p_from IS NULL OR e.entry_date >= p_from) AND (p_to_excl IS NULL OR e.entry_date < p_to_excl)
   ORDER BY IF(p_asc = 1, e.entry_date, NULL) ASC, IF(p_asc = 1, e.id, NULL) ASC, e.entry_date DESC, e.id DESC
   LIMIT p_size OFFSET v_off;
END$$

DROP PROCEDURE IF EXISTS `sp_vp_ledger_day_totals`$$
CREATE PROCEDURE `sp_vp_ledger_day_totals`(
  IN p_vendor BIGINT, IN p_days INT,
  IN p_tab VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci)
BEGIN
  SELECT DATE(e.entry_date) AS day_date, COUNT(*) AS vouchers,
         COALESCE(SUM(e.debit), 0) AS debit, COALESCE(SUM(e.credit), 0) AS credit
    FROM vp_ledger_entries e
   WHERE e.vendor_id = p_vendor AND e.status <> 'Cancelled'
     AND e.entry_date >= DATE_SUB(UTC_DATE(), INTERVAL (LEAST(GREATEST(p_days, 1), 365) - 1) DAY)
     AND (p_tab IS NULL OR (p_tab = 'suppliers' AND e.party_category IN ('Farmer', 'Middleman', 'Transporter', 'Service Provider'))
          OR (p_tab = 'customers' AND e.party_category = 'Customer')
          OR (p_tab = 'processing' AND e.ledger_category = 'Processing Expense'))
   GROUP BY DATE(e.entry_date) ORDER BY day_date DESC;
END$$

DROP PROCEDURE IF EXISTS `sp_vp_ledger_filter_options`$$
CREATE PROCEDURE `sp_vp_ledger_filter_options`(IN p_vendor BIGINT)
BEGIN
  SELECT e.party_name, MIN(e.party_code) AS party_code, e.party_category, COUNT(*) AS vouchers
    FROM vp_ledger_entries e
   WHERE e.vendor_id = p_vendor
   GROUP BY e.party_name, e.party_category
   ORDER BY e.party_name;

  SELECT COUNT(*) AS all_entries,
         COALESCE(SUM(e.party_category IN ('Farmer', 'Middleman', 'Transporter', 'Service Provider')), 0) AS payables,
         COALESCE(SUM(e.party_category = 'Customer'), 0) AS receivables,
         COALESCE(SUM(e.ledger_category = 'Processing Expense'), 0) AS expenses
    FROM vp_ledger_entries e
   WHERE e.vendor_id = p_vendor;
END$$

DROP PROCEDURE IF EXISTS `sp_vp_ledger_resolve_payable`$$
CREATE PROCEDURE `sp_vp_ledger_resolve_payable`(
  IN p_vendor BIGINT,
  IN p_ref VARCHAR(60) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci)
BEGIN
  SELECT e.id AS ledger_entry_id
    FROM vp_ledger_entries e
   WHERE e.vendor_id = p_vendor
     AND e.ledger_category IN ('Purchase', 'Service Expense', 'Logistics Expense')
     AND e.status <> 'Cancelled'
     AND e.credit - e.settled_amount > 0
     AND (e.voucher_code = TRIM(p_ref) OR e.transaction_code = TRIM(p_ref) OR CAST(e.id AS CHAR) COLLATE utf8mb4_unicode_ci = TRIM(p_ref))
   ORDER BY e.id
   LIMIT 1;
END$$

DROP PROCEDURE IF EXISTS `sp_vp_ledger_pay_core`$$
CREATE PROCEDURE `sp_vp_ledger_pay_core`(
  IN p_vendor BIGINT,
  IN p_entry BIGINT,
  IN p_party VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
  IN p_amount DECIMAL(18,2),
  IN p_mode VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
  IN p_ref VARCHAR(80) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
  OUT p_applied DECIMAL(18,2)
)
BEGIN
  DECLARE v_cat VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
  DECLARE v_status VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
  DECLARE v_total DECIMAL(18,2);
  DECLARE v_left DECIMAL(18,2);
  DECLARE v_party_name VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
  DECLARE v_txn VARCHAR(40) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
  DECLARE v_msg VARCHAR(255) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
  DECLARE v_p_code VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
  DECLARE v_p_party_cat VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
  DECLARE v_p_party_code VARCHAR(40) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
  DECLARE v_p_party_name VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;

  IF p_entry IS NOT NULL THEN
    SET v_cat = NULL;
    SELECT ledger_category, status INTO v_cat, v_status FROM vp_ledger_entries WHERE id = p_entry AND vendor_id = p_vendor;
    IF v_cat IS NULL THEN
      SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '404|Payable entry not found.';
    END IF;
    IF v_cat NOT IN ('Purchase', 'Service Expense', 'Logistics Expense') OR v_status = 'Cancelled' THEN
      SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '400|The selected entry is not an open payable.';
    END IF;
  ELSEIF NULLIF(TRIM(COALESCE(p_party, '')), '') IS NULL THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '400|Provide LedgerEntryId or PartyName.';
  END IF;

  SELECT COALESCE(SUM(credit - settled_amount), 0), MIN(party_name), MIN(transaction_code)
    INTO v_total, v_party_name, v_txn
    FROM vp_ledger_entries
   WHERE vendor_id = p_vendor
     AND ledger_category IN ('Purchase', 'Service Expense', 'Logistics Expense')
     AND status <> 'Cancelled'
     AND credit - settled_amount > 0
     AND ((p_entry IS NOT NULL AND id = p_entry) OR (p_entry IS NULL AND party_name = TRIM(p_party)));

  IF v_total <= 0 THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '409|There are no pending payables to settle.';
  END IF;
  IF p_amount > v_total THEN
    SET v_msg = CONCAT('400|Amount exceeds the pending payable of ', fn_vp_money(v_total), '.');
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = v_msg;
  END IF;

  SET v_left = p_amount;
  BEGIN
    DECLARE v_done INT DEFAULT 0;
    DECLARE v_id BIGINT;
    DECLARE v_credit DECIMAL(18,2);
    DECLARE v_settled DECIMAL(18,2);
    DECLARE v_piece DECIMAL(18,2);
    DECLARE v_new_settled DECIMAL(18,2);
    DECLARE v_new_status VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_new BIGINT;
    DECLARE cur CURSOR FOR
      SELECT id, credit, settled_amount FROM vp_ledger_entries
       WHERE vendor_id = p_vendor
         AND ledger_category IN ('Purchase', 'Service Expense', 'Logistics Expense')
         AND status <> 'Cancelled'
         AND credit - settled_amount > 0
         AND ((p_entry IS NOT NULL AND id = p_entry) OR (p_entry IS NULL AND party_name = TRIM(p_party)))
       ORDER BY entry_date, id;
    DECLARE CONTINUE HANDLER FOR NOT FOUND SET v_done = 1;
    OPEN cur;
    pay_loop: LOOP
      FETCH cur INTO v_id, v_credit, v_settled;
      IF v_done = 1 OR v_left <= 0 THEN LEAVE pay_loop; END IF;
      SET v_piece = LEAST(v_left, v_credit - v_settled);
      SET v_new_settled = ROUND(v_settled + v_piece, 2);
      SET v_new_status = IF(v_new_settled >= v_credit, 'Paid', 'Partial');

      UPDATE vp_ledger_entries
         SET settled_amount = v_new_settled,
             status = v_new_status,
             updated_at = UTC_TIMESTAMP(6)
       WHERE id = v_id AND vendor_id = p_vendor;

      INSERT INTO vp_ledger_entries
        (vendor_id, transaction_code, entry_date, description, party_name, party_code, party_category, ledger_category,
         debit, credit, status, settled_amount, payment_mode, reference_no, related_entry_id)
      SELECT p_vendor, transaction_code, UTC_TIMESTAMP(6), CONCAT('Payment against ', transaction_code), party_name, party_code,
             party_category, 'Payment', v_piece, 0, 'Paid', v_piece, NULLIF(TRIM(p_mode), ''), NULLIF(TRIM(p_ref), ''), id
        FROM vp_ledger_entries WHERE id = v_id;
      SET v_new = LAST_INSERT_ID();
      UPDATE vp_ledger_entries SET voucher_code = CONCAT('VCH-', LPAD(v_new, 4, '0')) WHERE id = v_new;
      INSERT INTO tmp_posted (id) VALUES (v_new);

      SET v_p_code = NULL;
      SET v_p_party_cat = NULL;
      SET v_p_party_code = NULL;
      SET v_p_party_name = NULL;
      SELECT transaction_code, party_category, party_code, party_name
        INTO v_p_code, v_p_party_cat, v_p_party_code, v_p_party_name
        FROM vp_ledger_entries WHERE id = v_id LIMIT 1;

      IF v_p_code IS NOT NULL THEN
        -- Strict category guard: Transporter / Service Provider settlements NEVER alter Farmer/Middleman purchase dues
        IF LOWER(COALESCE(v_p_party_cat, '')) = 'farmer' THEN
          UPDATE vendor_farmer_purchases p
          INNER JOIN vendor_farmers f ON f.Id = p.FarmerId
             SET p.PaymentStatus = IF(GREATEST(0, p.DueAmount - v_piece) <= 0, 'Paid',
                                   IF(GREATEST(0, p.DueAmount - v_piece) < p.TotalAmount, 'Partial', 'Pending')),
                 p.DueAmount = GREATEST(0, p.DueAmount - v_piece)
           WHERE f.VendorId = p_vendor AND p.PurchaseCode = v_p_code;

          UPDATE farmer_my_sales
             SET payment_status = IF(v_new_status = 'Paid', 'Paid', 'Partially Paid'),
                 updated_at = UTC_TIMESTAMP(6)
           WHERE sale_code COLLATE utf8mb4_unicode_ci = v_p_code COLLATE utf8mb4_unicode_ci
             AND is_active = 1;

          INSERT INTO vendor_farmer_payments
            (FarmerId, PaymentCode, VoucherNumber, Amount, PaymentMethod, PaymentDate, ReferenceNumber, Status, Notes, CreatedAt)
          SELECT f.Id, CONCAT('PAY-F-L', v_new), CONCAT('VCH-', LPAD(v_new, 4, '0')), v_piece,
                 COALESCE(NULLIF(TRIM(p_mode), ''), 'Bank Transfer'), UTC_TIMESTAMP(6), NULLIF(TRIM(p_ref), ''), 'Completed',
                 CONCAT('Settlement against ', v_p_code), UTC_TIMESTAMP(6)
            FROM vendor_farmers f
           WHERE f.VendorId = p_vendor
             AND ((v_p_party_code IS NOT NULL AND f.FarmerCode = v_p_party_code) OR f.FullName = v_p_party_name)
           ORDER BY (v_p_party_code IS NOT NULL AND f.FarmerCode = v_p_party_code) DESC
           LIMIT 1;
        ELSEIF LOWER(COALESCE(v_p_party_cat, '')) = 'middleman' THEN
          UPDATE vendor_middleman_purchases p
          INNER JOIN vendor_middlemen m ON m.Id = p.MiddlemanId
             SET p.PaymentStatus = IF(GREATEST(0, p.DueAmount - v_piece) <= 0, 'Paid',
                                   IF(GREATEST(0, p.DueAmount - v_piece) < p.TotalAmount, 'Partial', 'Pending')),
                 p.DueAmount = GREATEST(0, p.DueAmount - v_piece)
           WHERE m.VendorId = p_vendor AND p.PurchaseCode = v_p_code;

          INSERT INTO vendor_middleman_payments
            (MiddlemanId, PaymentCode, VoucherNumber, Amount, PaymentMethod, PaymentDate, ReferenceNumber, Status, Notes, CreatedAt)
          SELECT m.Id, CONCAT('PAY-M-L', v_new), CONCAT('VCH-', LPAD(v_new, 4, '0')), v_piece,
                 COALESCE(NULLIF(TRIM(p_mode), ''), 'Bank Transfer'), UTC_TIMESTAMP(6), NULLIF(TRIM(p_ref), ''), 'Completed',
                 CONCAT('Settlement against ', v_p_code), UTC_TIMESTAMP(6)
            FROM vendor_middlemen m
           WHERE m.VendorId = p_vendor
             AND ((v_p_party_code IS NOT NULL AND m.MiddlemanCode = v_p_party_code)
                  OR m.BusinessName = v_p_party_name OR m.FullName = v_p_party_name)
           ORDER BY (v_p_party_code IS NOT NULL AND m.MiddlemanCode = v_p_party_code) DESC
           LIMIT 1;
        END IF;
      END IF;

      SET v_left = v_left - v_piece;
    END LOOP;
    CLOSE cur;
  END;

  SET p_applied = p_amount - v_left;
  INSERT INTO vp_notifications (vendor_id, title, description, category, priority, reference_code, module_link)
  VALUES (p_vendor, 'Payable Payment Recorded', CONCAT(fn_vp_money(p_applied), ' paid to ', v_party_name, '.'),
          'Payment', 'Medium', v_txn, '/vendor/ledger');
END$$

DROP PROCEDURE IF EXISTS `sp_vp_ledger_settle`$$
CREATE PROCEDURE `sp_vp_ledger_settle`(
  IN p_vendor BIGINT, IN p_id BIGINT, IN p_amount DECIMAL(18,2), IN p_mode VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci, IN p_ref VARCHAR(80) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci)
BEGIN
  DECLARE v_cat VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL;
  DECLARE v_status VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
  DECLARE v_pending DECIMAL(18,2);
  DECLARE v_sale BIGINT;
  DECLARE v_txn VARCHAR(40) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
  DECLARE v_amount DECIMAL(18,2);
  SELECT ledger_category, status, sale_id, transaction_code,
         CASE
           WHEN ledger_category IN ('Purchase', 'Service Expense', 'Logistics Expense') THEN credit - settled_amount
           WHEN ledger_category = 'Sale' THEN debit - settled_amount
           ELSE 0
         END
    INTO v_cat, v_status, v_sale, v_txn, v_pending
    FROM vp_ledger_entries WHERE id = p_id AND vendor_id = p_vendor;
  IF v_cat IS NULL THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '404|Ledger voucher not found.';
  END IF;
  IF v_status = 'Cancelled' OR v_pending <= 0 THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '409|This entry has nothing pending to settle.';
  END IF;
  SET v_amount = COALESCE(p_amount, v_pending);
  IF v_cat IN ('Purchase', 'Service Expense', 'Logistics Expense') THEN
    CALL sp_vp_ledger_pay_supplier(p_vendor, p_id, NULL, v_amount, p_mode, p_ref);
  ELSEIF v_cat = 'Sale' THEN
    IF v_sale IS NULL AND v_txn IS NOT NULL THEN
      SELECT id INTO v_sale FROM vp_sales WHERE vendor_id = p_vendor AND (sale_code = v_txn OR order_code = v_txn) LIMIT 1;
    END IF;
    CALL sp_vp_ledger_record_receipt(p_vendor, v_sale, NULL, v_amount, p_mode, p_ref);
  ELSE
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '400|Only purchase payables, service expenses and sale receivables can be settled.';
  END IF;
END$$

DROP PROCEDURE IF EXISTS `sp_vp_ledger_summary`$$
CREATE PROCEDURE `sp_vp_ledger_summary`(IN p_vendor BIGINT)
BEGIN
  DECLARE v_purchases DECIMAL(18,2);
  DECLARE v_payables DECIMAL(18,2);
  DECLARE v_sales DECIMAL(18,2);
  DECLARE v_expenses DECIMAL(18,2);
  DECLARE v_received DECIMAL(18,2);
  DECLARE v_vouchers INT;
  DECLARE v_opening DECIMAL(18,2);
  DECLARE v_cogs DECIMAL(18,2);

  SELECT COALESCE(SUM(CASE WHEN ledger_category IN ('Purchase', 'Service Expense', 'Logistics Expense') THEN credit END), 0),
         COALESCE(SUM(CASE WHEN ledger_category IN ('Purchase', 'Service Expense', 'Logistics Expense') THEN credit - settled_amount END), 0),
         COALESCE(SUM(CASE WHEN ledger_category = 'Sale' THEN debit END), 0),
         COALESCE(SUM(CASE WHEN ledger_category = 'Processing Expense' THEN debit END), 0),
         COALESCE(SUM(CASE WHEN ledger_category = 'Receipt' THEN credit END), 0),
         COUNT(*)
    INTO v_purchases, v_payables, v_sales, v_expenses, v_received, v_vouchers
    FROM vp_ledger_entries WHERE vendor_id = p_vendor AND status <> 'Cancelled';

  SELECT COALESCE(SUM(opening_due), 0) INTO v_opening FROM vp_customer_settings WHERE vendor_id = p_vendor AND is_active = 1;

  SELECT COALESCE(SUM(i.quantity * i.cost_per_unit), 0) INTO v_cogs
    FROM vp_sale_items i JOIN vp_sales s ON s.id = i.sale_id
   WHERE s.vendor_id = p_vendor AND s.otp_status = 'Verified' AND s.order_status <> 'Cancelled';

  SELECT v_purchases AS total_purchases, v_sales AS total_sales, v_expenses AS processing_expenses,
         v_payables AS total_payables, v_sales + v_opening AS total_receivables, v_received AS amount_received,
         (v_sales + v_opening) - v_received AS outstanding_amount, v_sales - v_cogs - v_expenses AS estimated_profit,
         v_vouchers AS voucher_count;
END$$

DELIMITER ;
