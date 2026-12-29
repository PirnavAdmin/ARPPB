-- ============================================================================
-- Order Accept & Reject Workflow Fixes (ARPPB Project)
-- Covers:
--   1. Guard trg_vendor_middleman_purchases_ai_stock so Pending portal orders
--      never add premature stock to Vendor Raw Material Inventory.
--   2. Update sp_vp_otp_verify to keep vm_centralized_transactions.otp_status
--      in sync without bypassing Middleman acceptance.
--   3. Harden sp_MiddlemanAcceptIncomingVendorOrder (strict stock check + log sync),
--      sp_MiddlemanRejectIncomingVendorOrder (consistent Rejected OTP status),
--      sp_MiddlemanAcceptIncomingCustomerOrder & sp_MiddlemanRejectIncomingCustomerOrder
--      (allow Confirmed vp_sales orders + atomic status & reason sync).
--   4. Create sp_FarmerOrderAccept, sp_FarmerOrderReject, sp_FarmerOtpReject
--      with FOR UPDATE locking, duplicate/state guards, FarmerCrops stock
--      restoration, and cross-portal Middleman/Customer synchronization.
-- ============================================================================

DELIMITER $$

-- ----------------------------------------------------------------------------
-- 1. Guard Vendor <- Middleman purchase insert trigger against Pending orders
-- ----------------------------------------------------------------------------
DROP TRIGGER IF EXISTS `trg_vendor_middleman_purchases_ai_stock`$$
CREATE TRIGGER `trg_vendor_middleman_purchases_ai_stock`
AFTER INSERT ON `vendor_middleman_purchases`
FOR EACH ROW
BEGIN
    DECLARE v_middleman_name VARCHAR(150);
    DECLARE v_vendor_id BIGINT;
    DECLARE v_max_stock_id BIGINT;
    DECLARE v_stock_count BIGINT;
    DECLARE v_stock_code VARCHAR(50);
    DECLARE v_batch_num VARCHAR(50);
    DECLARE v_stock_id BIGINT;
    DECLARE v_mov_code VARCHAR(50);

    IF LOWER(COALESCE(NEW.`OrderStatus`, 'Pending')) IN ('accepted', 'confirmed', 'completed')
       AND NOT EXISTS (
           SELECT 1 FROM `vendor_raw_material_stocks`
           WHERE LOWER(TRIM(`PurchaseId`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(NEW.`PurchaseCode`)) COLLATE utf8mb4_unicode_ci
       ) THEN
        SELECT COALESCE(NULLIF(`BusinessName`, ''), `FullName`), `VendorId`
          INTO v_middleman_name, v_vendor_id
          FROM `vendor_middlemen`
         WHERE `Id` = NEW.`MiddlemanId`
         LIMIT 1;

        IF v_middleman_name IS NOT NULL THEN
            SELECT COALESCE(MAX(`Id`), 0) INTO v_max_stock_id FROM `vendor_raw_material_stocks`;
            SELECT COUNT(*) INTO v_stock_count FROM `vendor_raw_material_stocks` WHERE `VendorId` = v_vendor_id;

            SET v_stock_code = CONCAT('STK-', LPAD(v_max_stock_id + 1, 4, '0'));
            SET v_batch_num = CONCAT('BCH-', UPPER(LEFT(REPLACE(NEW.`CropName`, ' ', ''), 3)), '-', DATE_FORMAT(COALESCE(NEW.`PurchaseDate`, NOW()), '%Y'), '-', LPAD(v_stock_count + 1, 3, '0'));

            INSERT INTO `vendor_raw_material_stocks` (
                `VendorId`, `StockCode`, `CropName`, `CropVariety`, `SupplierName`, `SupplierCategory`,
                `PurchaseId`, `BatchNumber`, `PurchaseDate`, `PurchasedQuantity`, `ProcessedQuantity`,
                `AvailableQuantity`, `Unit`, `AverageCost`, `QualityGrade`, `Status`, `MinThresholdQuantity`,
                `CreatedAt`, `UpdatedAt`
            ) VALUES (
                v_vendor_id, v_stock_code, NEW.`CropName`, COALESCE(NEW.`CropVariety`, 'Standard'), v_middleman_name,
                'Middleman', NEW.`PurchaseCode`, v_batch_num, COALESCE(NEW.`PurchaseDate`, CURRENT_TIMESTAMP(6)),
                NEW.`Quantity`, 0.00, NEW.`Quantity`, COALESCE(NEW.`Unit`, 'Quintal'), NEW.`RatePerUnit`,
                'Grade A (Standard FAQ)', 'In Stock', GREATEST(5.00, ROUND(NEW.`Quantity` * 0.15, 2)),
                CURRENT_TIMESTAMP(6), CURRENT_TIMESTAMP(6)
            );

            SET v_stock_id = LAST_INSERT_ID();
            SET v_mov_code = CONCAT('MOV-', LPAD(COALESCE((SELECT MAX(`Id`) FROM `vendor_stock_movements`), 0) + 1, 4, '0'));

            INSERT INTO `vendor_stock_movements` (
                `StockId`, `MovementCode`, `MovementDate`, `BatchNumber`, `CropName`,
                `MovementType`, `ReferenceId`, `QuantityChange`, `Unit`, `BalanceAfter`, `Remarks`, `CreatedAt`
            ) VALUES (
                v_stock_id, v_mov_code, COALESCE(NEW.`PurchaseDate`, CURRENT_TIMESTAMP(6)),
                CONCAT(v_batch_num, ' / ', v_stock_code), NEW.`CropName`, 'Purchase Inward',
                NEW.`PurchaseCode`, NEW.`Quantity`, COALESCE(NEW.`Unit`, 'Quintal'), NEW.`Quantity`,
                CONCAT('Confirmed Middleman procurement from ', v_middleman_name), CURRENT_TIMESTAMP(6)
            );
        END IF;
    END IF;
END$$

-- ----------------------------------------------------------------------------
-- 2. Sync vm_centralized_transactions.otp_status when sp_vp_otp_verify succeeds
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_vp_otp_verify`$$
CREATE PROCEDURE `sp_vp_otp_verify`(
    IN p_vendor BIGINT,
    IN p_id BIGINT,
    IN p_otp VARCHAR(10) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
)
BEGIN
    DECLARE v_status VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_hash VARCHAR(255) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_attempts INT;
    DECLARE v_expires DATETIME(6);
    DECLARE v_sale BIGINT;
    DECLARE v_txn VARCHAR(40) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_party VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_party_code VARCHAR(40) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_party_cat VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_type VARCHAR(40) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_sale_status VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_left INT;
    DECLARE v_ok TINYINT DEFAULT 0;
    DECLARE v_msg VARCHAR(255) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_voucher_id BIGINT;
    DECLARE v_total DECIMAL(18,2);
    DECLARE v_exp_pay DATE;
    DECLARE v_cust VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_cust_code VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_order_code VARCHAR(40) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_desc VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_qty DECIMAL(18,3);
    DECLARE v_unit VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_product VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;

    START TRANSACTION;

    SELECT otp_status, otp_hash, attempts, expires_at, sale_id, transaction_code, party_name, party_code, party_category, transaction_type
      INTO v_status, v_hash, v_attempts, v_expires, v_sale, v_txn, v_party, v_party_code, v_party_cat, v_type
      FROM vp_otp_confirmations WHERE id = p_id AND vendor_id = p_vendor FOR UPDATE;

    IF v_status IS NULL THEN
        ROLLBACK;
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '404|OTP confirmation not found.';
    END IF;
    IF LOWER(v_status) IN ('verified', 'confirmed') THEN
        ROLLBACK;
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '409|This transaction is already verified.';
    END IF;
    IF LOWER(v_status) IN ('not required', 'bypassed') THEN
        ROLLBACK;
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '409|Order has already been accepted without OTP.';
    END IF;
    IF LOWER(v_status) IN ('rejected', 'cancelled') THEN
        ROLLBACK;
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '409|Rejected or cancelled order cannot be verified.';
    END IF;

    IF v_sale IS NOT NULL THEN
        SET v_sale_status = NULL;
        SELECT order_status INTO v_sale_status FROM vp_sales WHERE id = v_sale AND vendor_id = p_vendor FOR UPDATE;
        IF LOWER(COALESCE(v_sale_status, '')) IN ('cancelled', 'rejected') THEN
            ROLLBACK;
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '409|The related order is rejected or cancelled.';
        END IF;
        IF LOWER(COALESCE(v_sale_status, '')) IN ('processing', 'accepted', 'packed', 'shipped', 'delivered', 'completed') THEN
            ROLLBACK;
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '409|The related order has already been accepted.';
        END IF;
    END IF;

    IF v_status = 'Failed' THEN
        ROLLBACK;
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '409|Too many failed attempts. Resend a new OTP.';
    END IF;

    IF v_status = 'Expired' OR (v_expires IS NOT NULL AND v_expires <= UTC_TIMESTAMP(6)) THEN
        UPDATE vp_otp_confirmations SET otp_status = 'Expired', updated_at = UTC_TIMESTAMP(6) WHERE id = p_id;
        IF v_sale IS NOT NULL THEN
            UPDATE vp_sales SET otp_status = 'Expired', updated_at = UTC_TIMESTAMP(6) WHERE id = v_sale AND vendor_id = p_vendor;
        END IF;
        COMMIT;
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '400|OTP has expired. Please resend a new OTP.';
    END IF;

    IF (v_hash IS NOT NULL AND LOCATE(':', v_hash) > 0
       AND LOWER(SUBSTRING_INDEX(v_hash, ':', -1)) = CONVERT(SHA2(CONCAT(SUBSTRING_INDEX(v_hash, ':', 1), TRIM(p_otp)), 256) USING utf8mb4) COLLATE utf8mb4_unicode_ci)
       OR (v_hash IS NOT NULL AND LOCATE(':', v_hash) = 0 AND LOWER(v_hash) = LOWER(CONVERT(SHA2(TRIM(p_otp), 256) USING utf8mb4)))
    THEN
        SET v_ok = 1;
    END IF;

    IF v_ok = 0 THEN
        SET v_attempts = v_attempts + 1;
        SET v_left = 5 - v_attempts;
        UPDATE vp_otp_confirmations
           SET attempts = v_attempts, otp_status = IF(v_left <= 0, 'Failed', otp_status), updated_at = UTC_TIMESTAMP(6)
         WHERE id = p_id;
        IF v_left <= 0 AND v_sale IS NOT NULL THEN
            UPDATE vp_sales SET otp_status = 'Failed', updated_at = UTC_TIMESTAMP(6) WHERE id = v_sale AND vendor_id = p_vendor;
        END IF;
        COMMIT;
        IF v_left <= 0 THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '400|Too many failed attempts. Resend a new OTP.';
        END IF;
        SET v_msg = CONCAT('400|Invalid OTP. ', v_left, ' attempt(s) remaining.');
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = v_msg;
    END IF;

    UPDATE vp_otp_confirmations
       SET otp_status = 'Verified', confirmed_at = UTC_TIMESTAMP(6), updated_at = UTC_TIMESTAMP(6)
     WHERE id = p_id;

    IF v_party_cat = 'Farmer' AND v_txn IS NOT NULL THEN
        UPDATE `vendor_farmer_otp_logs` l
        INNER JOIN `vendor_farmers` f ON f.`Id` = l.`FarmerId`
           SET l.`Status` = 'Verified', l.`VerifiedAt` = UTC_TIMESTAMP(6)
         WHERE f.`VendorId` = p_vendor
           AND (f.`FarmerCode` = v_party_code OR f.`FullName` = v_party)
           AND l.`ActionDetails` LIKE CONCAT('%', v_txn, '%');
    ELSEIF v_party_cat = 'Middleman' AND v_txn IS NOT NULL THEN
        UPDATE `vendor_middleman_otp_logs` l
        INNER JOIN `vendor_middlemen` m ON m.`Id` = l.`MiddlemanId`
           SET l.`Status` = 'Verified', l.`VerifiedAt` = UTC_TIMESTAMP(6)
         WHERE m.`VendorId` = p_vendor
           AND (m.`MiddlemanCode` = v_party_code OR m.`BusinessName` = v_party OR m.`FullName` = v_party)
           AND l.`ActionDetails` LIKE CONCAT('%', v_txn, '%');

        UPDATE `vm_centralized_transactions`
           SET `otp_status` = 'Verified', `transaction_status` = 'Accepted', `updated_at` = UTC_TIMESTAMP(6)
         WHERE LOWER(TRIM(`transaction_id`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_txn)) COLLATE utf8mb4_unicode_ci;

        -- MV-3: Sync Middleman-initiated sales & purchases on Vendor OTP verify
        UPDATE `vendor_middleman_purchases` p
        INNER JOIN `vendor_middlemen` m ON m.`Id` = p.`MiddlemanId`
           SET p.`OrderStatus` = 'Accepted', p.`DecisionAt` = COALESCE(p.`DecisionAt`, UTC_TIMESTAMP(6))
         WHERE m.`VendorId` = p_vendor
           AND LOWER(TRIM(p.`PurchaseCode`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_txn)) COLLATE utf8mb4_unicode_ci
           AND LOWER(COALESCE(NULLIF(TRIM(p.`OrderStatus`), ''), 'Pending')) = 'pending';

        UPDATE `middleman_confirmations`
           SET `otp_status` = 'Confirmed', `updated_at` = UTC_TIMESTAMP(6)
         WHERE LOWER(TRIM(`transaction_id`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_txn)) COLLATE utf8mb4_unicode_ci
           AND LOWER(COALESCE(`otp_status`, '')) IN ('pending', 'sent');

        IF NOT EXISTS (
            SELECT 1 FROM `vp_ledger_entries`
             WHERE `vendor_id` = p_vendor
               AND LOWER(TRIM(`transaction_code`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_txn)) COLLATE utf8mb4_unicode_ci
               AND `ledger_category` = 'Purchase'
        ) THEN
            INSERT INTO `vp_ledger_entries`
              (`vendor_id`, `transaction_code`, `entry_date`, `description`, `party_name`, `party_code`, `party_category`, `ledger_category`,
               `debit`, `credit`, `expected_payment_date`, `status`, `settled_amount`, `created_at`, `updated_at`)
            SELECT p_vendor, p.`PurchaseCode`, COALESCE(p.`PurchaseDate`, UTC_TIMESTAMP(6)),
                   CONCAT('Middleman Purchase - ', p.`CropName`, ' (', p.`Quantity`, ' ', p.`Unit`, ')'),
                   COALESCE(NULLIF(TRIM(m.`BusinessName`), ''), m.`FullName`), m.`MiddlemanCode`, 'Middleman', 'Purchase',
                   0.00, p.`TotalAmount`, DATE(COALESCE(p.`PurchaseDate`, UTC_TIMESTAMP(6))),
                   IF(p.`DueAmount` <= 0.001, 'Paid', IF(p.`DueAmount` < p.`TotalAmount`, 'Partial', 'Unpaid')),
                   GREATEST(0.00, p.`TotalAmount` - p.`DueAmount`), UTC_TIMESTAMP(6), UTC_TIMESTAMP(6)
              FROM `vendor_middleman_purchases` p
              INNER JOIN `vendor_middlemen` m ON m.`Id` = p.`MiddlemanId`
             WHERE m.`VendorId` = p_vendor
               AND LOWER(TRIM(p.`PurchaseCode`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_txn)) COLLATE utf8mb4_unicode_ci
             LIMIT 1;
            UPDATE `vp_ledger_entries` SET `voucher_code` = CONCAT('VCH-', LPAD(`id`, 4, '0'))
             WHERE `voucher_code` IS NULL AND `vendor_id` = p_vendor AND `transaction_code` = v_txn;
        END IF;

        IF NOT EXISTS (
            SELECT 1 FROM `vendor_raw_material_stocks`
             WHERE `VendorId` = p_vendor
               AND LOWER(TRIM(`PurchaseId`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_txn)) COLLATE utf8mb4_unicode_ci
        ) THEN
            INSERT INTO `vendor_raw_material_stocks`
              (`VendorId`, `StockCode`, `PurchaseId`, `CropName`, `CropVariety`, `SupplierType`, `SupplierName`,
               `Quantity`, `AvailableQuantity`, `Unit`, `RatePerUnit`, `TotalValue`, `QualityGrade`, `Status`, `PurchaseDate`, `CreatedAt`, `UpdatedAt`)
            SELECT p_vendor, CONCAT('RMS-', DATE_FORMAT(UTC_TIMESTAMP(6), '%Y%m%d%H%i%s')), p.`PurchaseCode`,
                   p.`CropName`, COALESCE(NULLIF(TRIM(p.`CropVariety`), ''), 'Standard'), 'Middleman',
                   COALESCE(NULLIF(TRIM(m.`BusinessName`), ''), m.`FullName`),
                   p.`Quantity`, p.`Quantity`, p.`Unit`, p.`RatePerUnit`, p.`TotalAmount`, 'Grade A', 'In Stock',
                   COALESCE(p.`PurchaseDate`, UTC_TIMESTAMP(6)), UTC_TIMESTAMP(6), UTC_TIMESTAMP(6)
              FROM `vendor_middleman_purchases` p
              INNER JOIN `vendor_middlemen` m ON m.`Id` = p.`MiddlemanId`
             WHERE m.`VendorId` = p_vendor
               AND LOWER(TRIM(p.`PurchaseCode`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_txn)) COLLATE utf8mb4_unicode_ci
             LIMIT 1;
        END IF;
    END IF;

    IF v_sale IS NOT NULL THEN
        SELECT total_amount, expected_payment_date, customer_name, customer_code, order_code
          INTO v_total, v_exp_pay, v_cust, v_cust_code, v_order_code
          FROM vp_sales WHERE id = v_sale AND vendor_id = p_vendor;

        UPDATE vp_sales
           SET otp_status = 'Verified',
               order_status = IF(order_status IN ('New', 'Confirmed'), 'Processing', order_status),
               updated_at = UTC_TIMESTAMP(6)
         WHERE id = v_sale;

        SELECT COALESCE(SUM(quantity), 0), MIN(unit), MIN(product_name) INTO v_qty, v_unit, v_product
          FROM vp_sale_items WHERE sale_id = v_sale;
        SET v_desc = CONCAT('Confirmed sale of ', fn_vp_num(v_qty), ' ', COALESCE(v_unit, ''), ' ', COALESCE(v_product, ''), ' to ', v_cust);

        UPDATE vendor_customer_orders o
        INNER JOIN vendor_customers c ON c.Id = o.CustomerId
           SET o.OrderStatus = IF(o.OrderStatus IN ('New', 'Draft', 'Confirmed'), 'Processing', o.OrderStatus)
         WHERE c.VendorId = p_vendor AND o.OrderCode = v_order_code;

        SET v_voucher_id = NULL;
        SELECT id INTO v_voucher_id FROM vp_ledger_entries
         WHERE vendor_id = p_vendor AND sale_id = v_sale AND ledger_category = 'Sale' AND status <> 'Cancelled'
         LIMIT 1;

        IF v_voucher_id IS NULL THEN
            INSERT INTO vp_ledger_entries
              (vendor_id, transaction_code, entry_date, description, party_name, party_code, party_category, ledger_category,
               debit, credit, expected_payment_date, status, settled_amount, sale_id)
            VALUES (p_vendor, v_txn, UTC_TIMESTAMP(6), v_desc, v_cust, v_cust_code, 'Customer', 'Sale',
                    v_total, 0, v_exp_pay, 'Unpaid', 0, v_sale);
            SET v_voucher_id = LAST_INSERT_ID();
            UPDATE vp_ledger_entries SET voucher_code = CONCAT('VCH-', LPAD(v_voucher_id, 4, '0')) WHERE id = v_voucher_id;
        ELSE
            UPDATE vp_ledger_entries
               SET description = v_desc, expected_payment_date = v_exp_pay, updated_at = UTC_TIMESTAMP(6)
             WHERE id = v_voucher_id;
        END IF;

        INSERT INTO vp_notifications (vendor_id, title, description, category, priority, reference_code, module_link)
        VALUES (p_vendor, CONCAT('Order Confirmed - ', v_order_code),
                CONCAT(v_cust, ' verified OTP for ', v_order_code, ' (', fn_vp_money(v_total), ').'),
                'Sale Confirmed', 'High', v_order_code, '/vendor/orders');
    ELSE
        INSERT INTO vp_notifications (vendor_id, title, description, category, priority, reference_code, module_link)
        VALUES (p_vendor, CONCAT('OTP Verified - ', v_txn), CONCAT(v_party, ' verified ', v_type, '.'),
                'OTP Confirmation', 'Medium', v_txn, '/vendor/confirmations');
    END IF;

    COMMIT;
    SELECT * FROM vp_otp_confirmations WHERE id = p_id;
END$$

-- ----------------------------------------------------------------------------
-- 3. Harden Middleman Incoming Vendor & Customer Order Accept/Reject SPs
-- ----------------------------------------------------------------------------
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
    DECLARE v_vendor_id BIGINT DEFAULT 0;
    DECLARE v_vendor_user_id BIGINT DEFAULT 0;
    DECLARE v_vendor_code VARCHAR(50) COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_vendor_name VARCHAR(200) COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_vendor_mob VARCHAR(20) COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_mid_id BIGINT DEFAULT 0;
    DECLARE v_mid_name VARCHAR(200) COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_mid_code VARCHAR(50) COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_mid_mob VARCHAR(20) COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_crop_name VARCHAR(150) COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_crop_variety VARCHAR(100) COLLATE utf8mb4_unicode_ci DEFAULT 'Standard';
    DECLARE v_qty DECIMAL(12,2) DEFAULT 0.00;
    DECLARE v_unit VARCHAR(30) COLLATE utf8mb4_unicode_ci DEFAULT 'Quintal';
    DECLARE v_rate DECIMAL(12,2) DEFAULT 0.00;
    DECLARE v_total DECIMAL(14,2) DEFAULT 0.00;
    DECLARE v_due DECIMAL(14,2) DEFAULT 0.00;
    DECLARE v_paid DECIMAL(14,2) DEFAULT 0.00;
    DECLARE v_pay_status VARCHAR(30) COLLATE utf8mb4_unicode_ci DEFAULT 'Pending';
    DECLARE v_pdate DATETIME(6);
    DECLARE v_stock_cnt INT DEFAULT 0;
    DECLARE v_stock_id BIGINT DEFAULT 0;
    DECLARE v_stock_code VARCHAR(50) COLLATE utf8mb4_unicode_ci;
    DECLARE v_batch_num VARCHAR(50) COLLATE utf8mb4_unicode_ci;
    DECLARE v_mov_cnt INT DEFAULT 0;
    DECLARE v_mov_code VARCHAR(50) COLLATE utf8mb4_unicode_ci;
    DECLARE v_vch_cnt INT DEFAULT 0;
    DECLARE v_vch_code VARCHAR(30) COLLATE utf8mb4_unicode_ci;
    DECLARE v_mm_ldg_cnt INT DEFAULT 0;
    DECLARE v_mm_ldg_code VARCHAR(50) COLLATE utf8mb4_unicode_ci;
    DECLARE v_mm_avail DECIMAL(18,2) DEFAULT 0.00;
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

    SELECT RIGHT(REGEXP_REPLACE(COALESCE(`Mobile`, ''), '[^0-9]', ''), 10), COALESCE(`MiddlemanPortalId`, '')
      INTO v_mm_mob_prof, v_mm_code_prof FROM `MiddlemanProfiles` WHERE `UserId` = p_middleman_user_id LIMIT 1;

    SELECT `Id`, COALESCE(`MiddlemanPortalId`, '')
      INTO v_mm_row_id, v_mm_code_tbl FROM `Middleman` WHERE `UserId` = p_middleman_user_id LIMIT 1;

    START TRANSACTION;

    SELECT p.`Id`, p.`PurchaseCode`, COALESCE(NULLIF(TRIM(p.`OrderStatus`), ''), 'Pending'),
           p.`MiddlemanId`, vm.`VendorId`,
           COALESCE(NULLIF(TRIM(vm.`BusinessName`), ''), vm.`FullName`), vm.`MiddlemanCode`, vm.`MobileNumber`,
           p.`CropName`, COALESCE(NULLIF(TRIM(p.`CropVariety`), ''), 'Standard'),
           p.`Quantity`, COALESCE(NULLIF(TRIM(p.`Unit`), ''), 'Quintal'),
           p.`RatePerUnit`, p.`TotalAmount`, p.`DueAmount`, p.`PaymentStatus`, p.`PurchaseDate`
      INTO v_order_id, v_order_code, v_existing_status,
           v_mid_id, v_vendor_id,
           v_mid_name, v_mid_code, v_mid_mob,
           v_crop_name, v_crop_variety, v_qty, v_unit,
           v_rate, v_total, v_due, v_pay_status, v_pdate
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
     LIMIT 1
     FOR UPDATE;

    IF v_order_id IS NULL THEN
        ROLLBACK;
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '404|Incoming vendor order not found.';
    END IF;

    IF LOWER(COALESCE(v_existing_status, 'Pending')) <> 'pending' THEN
        ROLLBACK;
        SET v_msg = CONCAT('409|Only pending orders can be accepted. This order is already ', v_existing_status, '.');
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = v_msg;
    END IF;

    -- Lock eligible middleman inventory rows & verify authoritative unit-converted stock
    SELECT COALESCE(SUM(`fn_mm_convert_qty`(i.`available_quantity`, i.`unit`, v_unit)), 0.0000)
      INTO v_mm_avail
      FROM `middleman_inventory` i
     WHERE i.`middleman_id` = p_middleman_user_id
       AND i.`available_quantity` > 0
       AND `fn_mm_norm_crop`(i.`crop_name`) COLLATE utf8mb4_unicode_ci = `fn_mm_norm_crop`(v_crop_name) COLLATE utf8mb4_unicode_ci
       AND `fn_mm_convert_qty`(i.`available_quantity`, i.`unit`, v_unit) > 0
     FOR UPDATE;

    IF ROUND(v_mm_avail, 2) + 0.0001 < v_qty THEN
        ROLLBACK;
        SET v_msg = CONCAT(
            '409|Insufficient available stock. Only ',
            FORMAT(ROUND(v_mm_avail, 2), 2), ' ', v_unit, ' are available.'
        );
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = v_msg;
    END IF;

    SET v_paid = GREATEST(0.00, v_total - v_due);
    SET v_now = UTC_TIMESTAMP(6);

    UPDATE `vendor_middleman_purchases`
       SET `OrderStatus` = 'Accepted',
           `RejectionReason` = NULL,
           `DecisionAt` = v_now,
           `DecisionByUserId` = p_middleman_user_id
     WHERE `Id` = v_order_id
       AND LOWER(COALESCE(NULLIF(TRIM(`OrderStatus`), ''), 'Pending')) = 'pending';

    IF ROW_COUNT() = 0 THEN
        ROLLBACK;
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '409|Order is no longer pending.';
    END IF;

    CALL `sp_MiddlemanConsumeInventoryForSale`(
        p_middleman_user_id, v_order_code, 'VENDOR_SALE',
        v_crop_name, v_crop_variety, v_qty, v_unit
    );

    IF NOT EXISTS (
        SELECT 1 FROM `vendor_raw_material_stocks`
         WHERE `VendorId` = v_vendor_id AND LOWER(TRIM(`PurchaseId`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_order_code)) COLLATE utf8mb4_unicode_ci
    ) THEN
        SELECT COALESCE(MAX(`Id`), 0) INTO v_stock_cnt FROM `vendor_raw_material_stocks`;
        SET v_stock_code = CONCAT('STK-', LPAD(v_stock_cnt + 1, 4, '0'));
        SET v_batch_num = CONCAT('BCH-', UPPER(LEFT(REPLACE(v_crop_name, ' ', ''), 3)), '-', LPAD(v_stock_cnt + 1, 3, '0'));

        INSERT INTO `vendor_raw_material_stocks` (
            `VendorId`, `StockCode`, `CropName`, `CropVariety`, `SupplierName`,
            `SupplierCategory`, `PurchaseId`, `BatchNumber`, `PurchaseDate`,
            `PurchasedQuantity`, `ProcessedQuantity`, `AvailableQuantity`, `Unit`,
            `AverageCost`, `QualityGrade`, `Status`, `MinThresholdQuantity`,
            `CreatedAt`, `UpdatedAt`
        ) VALUES (
            v_vendor_id, v_stock_code, v_crop_name, v_crop_variety, COALESCE(v_mid_name, 'Middleman'),
            'Middleman', v_order_code, v_batch_num, COALESCE(v_pdate, v_now),
            v_qty, 0.00, v_qty, v_unit,
            v_rate, 'Grade A (Standard FAQ)', 'In Stock', 15.00,
            v_now, v_now
        );
        SET v_stock_id = LAST_INSERT_ID();

        SELECT COALESCE(MAX(`Id`), 0) INTO v_mov_cnt FROM `vendor_stock_movements`;
        SET v_mov_code = CONCAT('MOV-', LPAD(v_mov_cnt + 1, 4, '0'));
        INSERT INTO `vendor_stock_movements` (
            `StockId`, `MovementCode`, `MovementDate`, `BatchNumber`, `CropName`,
            `MovementType`, `ReferenceId`, `QuantityChange`, `Unit`, `BalanceAfter`,
            `Remarks`, `CreatedAt`
        ) VALUES (
            v_stock_id, v_mov_code, v_now, v_batch_num, v_crop_name,
            'Purchase Inward', v_order_code, v_qty, v_unit, v_qty,
            CONCAT('Confirmed stock inward for ', v_crop_name, ' (', v_order_code, ')'),
            v_now
        );
    END IF;

    SELECT v.`UserId`, COALESCE(v.`VendorCode`, vp.`vendor_code`, CONCAT('VEN-', v.`Id`)),
           COALESCE(NULLIF(TRIM(vp.`business_name`), ''), u.`FullName`, 'Vendor'),
           COALESCE(vp.`mobile`, u.`Mobile`, '')
      INTO v_vendor_user_id, v_vendor_code, v_vendor_name, v_vendor_mob
      FROM `Vendors` v
      LEFT JOIN `Users` u ON u.`Id` = v.`UserId`
      LEFT JOIN `vendor_profiles` vp ON vp.`vendor_id` = v.`Id`
     WHERE v.`Id` = v_vendor_id
     LIMIT 1;

    IF NOT EXISTS (
        SELECT 1 FROM `middleman_ledger`
         WHERE `middleman_id` = p_middleman_user_id
           AND LOWER(TRIM(COALESCE(`transaction_id`, ''))) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_order_code)) COLLATE utf8mb4_unicode_ci
           AND `party_category` = 'Vendor'
    ) THEN
        SELECT COALESCE(MAX(`id`), 0) INTO v_mm_ldg_cnt FROM `middleman_ledger`;
        SET v_mm_ldg_code = CONCAT('MLDG-', LPAD(v_mm_ldg_cnt + 1, 4, '0'));
        INSERT INTO `middleman_ledger` (
            `middleman_id`, `ledger_code`, `date`, `transaction_id`, `category`, `description`,
            `party_id`, `party_name`, `party_category`, `debit`, `credit`, `processing_expenses`,
            `status`, `settled_amount`, `outstanding_amount`, `created_at`, `updated_at`
        ) VALUES (
            p_middleman_user_id, v_mm_ldg_code, COALESCE(v_pdate, v_now), v_order_code,
            'Vendor Sale', CONCAT('Sale to ', v_vendor_name, ' - ', v_crop_name, ' (', v_qty, ' ', v_unit, ')'),
            v_vendor_code, v_vendor_name, 'Vendor', v_total, 0.00, 0.00,
            IF(v_due <= 0.001, 'Paid', IF(v_paid > 0, 'Partially Paid', 'Pending')),
            v_paid, v_due, v_now, v_now
        );
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM `vp_ledger_entries`
         WHERE `vendor_id` = v_vendor_id
           AND LOWER(TRIM(`transaction_code`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_order_code)) COLLATE utf8mb4_unicode_ci
           AND `ledger_category` = 'Purchase'
    ) THEN
        SELECT COALESCE(MAX(`id`), 0) INTO v_vch_cnt FROM `vp_ledger_entries`;
        SET v_vch_code = CONCAT('VCH-', LPAD(v_vch_cnt + 1, 4, '0'));
        INSERT INTO `vp_ledger_entries` (
            `vendor_id`, `voucher_code`, `transaction_code`, `entry_date`,
            `description`, `party_name`, `party_code`, `party_category`,
            `ledger_category`, `debit`, `credit`, `expected_payment_date`,
            `status`, `settled_amount`, `created_at`, `updated_at`
        ) VALUES (
            v_vendor_id, v_vch_code, v_order_code, COALESCE(v_pdate, v_now),
            CONCAT('Middleman Procurement - ', v_crop_name, ' (', v_qty, ' ', v_unit, ')'),
            COALESCE(v_mid_name, 'Middleman'), v_mid_code, 'Middleman',
            'Purchase', 0.00, v_total, DATE(COALESCE(v_pdate, v_now)),
            IF(v_due <= 0.001, 'Paid', IF(v_paid > 0, 'Partial', 'Unpaid')),
            v_paid, v_now, v_now
        );
    END IF;

    UPDATE `vp_otp_confirmations`
       SET `otp_status` = IF(LOWER(COALESCE(`otp_status`, '')) IN ('verified', 'confirmed'), `otp_status`, 'Not Required'),
           `confirmed_at` = COALESCE(`confirmed_at`, v_now),
           `updated_at` = v_now
     WHERE `vendor_id` = v_vendor_id
       AND LOWER(TRIM(`transaction_code`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_order_code)) COLLATE utf8mb4_unicode_ci;

    UPDATE `vendor_middleman_otp_logs`
       SET `Status` = IF(LOWER(COALESCE(`Status`, '')) IN ('verified', 'confirmed'), `Status`, 'Not Required'),
           `VerifiedAt` = COALESCE(`VerifiedAt`, v_now)
     WHERE `MiddlemanId` = v_mid_id AND `ActionDetails` LIKE CONCAT('%', v_order_code, '%');

    UPDATE `middleman_confirmations`
       SET `otp_status` = IF(LOWER(COALESCE(`otp_status`, '')) IN ('confirmed', 'verified'), `otp_status`, 'Not Required'),
           `confirmation_date` = COALESCE(`confirmation_date`, v_now),
           `updated_at` = v_now
     WHERE `middleman_id` = p_middleman_user_id
       AND LOWER(TRIM(`transaction_id`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_order_code)) COLLATE utf8mb4_unicode_ci
       AND LOWER(COALESCE(`otp_status`, '')) NOT IN ('confirmed', 'verified', 'rejected');

    INSERT INTO `vp_notifications` (`vendor_id`, `title`, `description`, `category`, `priority`, `reference_code`, `module_link`, `is_read`, `created_at`)
    SELECT v_vendor_id, CONCAT('Purchase Accepted - ', v_order_code),
           CONCAT(COALESCE(v_mid_name, 'Middleman'), ' accepted purchase order ', v_order_code, ' (', v_qty, ' ', v_unit, ' ', v_crop_name, ').'),
           'Purchase', 'Medium', v_order_code, '/vendor/purchases', 0, v_now
      FROM DUAL
     WHERE NOT EXISTS (
         SELECT 1 FROM `vp_notifications` n
          WHERE n.`vendor_id` = v_vendor_id
            AND n.`reference_code` = v_order_code
            AND n.`title` = CONCAT('Purchase Accepted - ', v_order_code)
     );

    CALL `sp_VM_UpsertCentralizedTransaction`(
        v_order_code, 'VendorPurchase', NULL,
        'Vendor', v_vendor_user_id, v_vendor_id, v_vendor_name, v_vendor_code, v_vendor_mob,
        'Middleman', p_middleman_user_id, v_mid_id, v_mid_name, v_mid_code, v_mid_mob,
        v_crop_name, v_crop_variety, v_qty, v_unit, v_rate,
        v_total, v_paid, v_due,
        'Accepted', IF(v_due <= 0.001, 'Paid', IF(v_paid > 0, 'Partially Paid', 'Pending')),
        'Not Required', NULL, v_pdate, v_now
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
    DECLARE v_vendor_id BIGINT DEFAULT 0;
    DECLARE v_mid_id BIGINT DEFAULT 0;
    DECLARE v_existing_status VARCHAR(20) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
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

    SELECT RIGHT(REGEXP_REPLACE(COALESCE(`Mobile`, ''), '[^0-9]', ''), 10), COALESCE(`MiddlemanPortalId`, '')
      INTO v_mm_mob_prof, v_mm_code_prof FROM `MiddlemanProfiles` WHERE `UserId` = p_middleman_user_id LIMIT 1;

    SELECT `Id`, COALESCE(`MiddlemanPortalId`, '')
      INTO v_mm_row_id, v_mm_code_tbl FROM `Middleman` WHERE `UserId` = p_middleman_user_id LIMIT 1;

    START TRANSACTION;

    SELECT p.`Id`, p.`PurchaseCode`, p.`MiddlemanId`, vm.`VendorId`, COALESCE(NULLIF(TRIM(p.`OrderStatus`), ''), 'Pending')
      INTO v_order_id, v_order_code, v_mid_id, v_vendor_id, v_existing_status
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
     LIMIT 1
     FOR UPDATE;

    IF v_order_id IS NULL THEN
        ROLLBACK;
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '404|Incoming vendor order not found.';
    END IF;

    IF LOWER(COALESCE(v_existing_status, 'Pending')) <> 'pending' THEN
        ROLLBACK;
        SET v_msg = CONCAT('409|Only pending orders can be rejected. This order is already ', v_existing_status, '.');
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = v_msg;
    END IF;

    SET v_now = UTC_TIMESTAMP(6);

    UPDATE `vendor_middleman_purchases`
       SET `OrderStatus` = 'Rejected',
           `RejectionReason` = v_clean_reason,
           `DecisionAt` = v_now,
           `DecisionByUserId` = p_middleman_user_id
     WHERE `Id` = v_order_id
       AND LOWER(COALESCE(NULLIF(TRIM(`OrderStatus`), ''), 'Pending')) = 'pending';

    IF ROW_COUNT() = 0 THEN
        ROLLBACK;
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '409|Order is no longer pending.';
    END IF;

    DELETE FROM `vendor_stock_movements`
     WHERE LOWER(TRIM(`ReferenceId`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_order_code)) COLLATE utf8mb4_unicode_ci;
    DELETE FROM `vendor_raw_material_stocks`
     WHERE `VendorId` = v_vendor_id AND LOWER(TRIM(`PurchaseId`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_order_code)) COLLATE utf8mb4_unicode_ci;

    UPDATE `vp_ledger_entries`
       SET `status` = 'Cancelled', `updated_at` = v_now
     WHERE `vendor_id` = v_vendor_id AND LOWER(TRIM(`transaction_code`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_order_code)) COLLATE utf8mb4_unicode_ci;

    UPDATE `vp_otp_confirmations`
       SET `otp_status` = 'Cancelled', `updated_at` = v_now
     WHERE `vendor_id` = v_vendor_id AND LOWER(TRIM(`transaction_code`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_order_code)) COLLATE utf8mb4_unicode_ci
       AND LOWER(COALESCE(`otp_status`, '')) NOT IN ('verified', 'confirmed');

    UPDATE `vendor_middleman_otp_logs`
       SET `Status` = 'Cancelled'
     WHERE `MiddlemanId` = v_mid_id AND `ActionDetails` LIKE CONCAT('%', v_order_code, '%')
       AND LOWER(COALESCE(`Status`, '')) NOT IN ('verified', 'confirmed');

    UPDATE `middleman_confirmations`
       SET `otp_status` = 'Cancelled', `notes` = CONCAT('Rejected by middleman: ', v_clean_reason), `updated_at` = v_now
     WHERE `middleman_id` = p_middleman_user_id
       AND LOWER(TRIM(`transaction_id`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_order_code)) COLLATE utf8mb4_unicode_ci
       AND LOWER(COALESCE(`otp_status`, '')) NOT IN ('confirmed', 'verified', 'rejected');

    UPDATE `vm_centralized_transactions`
       SET `transaction_status` = 'Rejected',
           `payment_status` = 'Cancelled',
           `otp_status` = 'Cancelled',
           `rejection_reason` = v_clean_reason,
           `outstanding_amount` = 0.00,
           `decision_at` = v_now,
           `updated_at` = v_now
     WHERE LOWER(TRIM(`transaction_id`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_order_code)) COLLATE utf8mb4_unicode_ci;

    INSERT INTO `vp_notifications` (`vendor_id`, `title`, `description`, `category`, `priority`, `reference_code`, `module_link`, `is_read`, `created_at`)
    VALUES (v_vendor_id, CONCAT('Purchase Rejected - ', v_order_code),
            CONCAT('Middleman rejected purchase order ', v_order_code, '. Reason: ', v_clean_reason),
            'Purchase', 'High', v_order_code, '/vendor/purchases', 0, v_now);

    COMMIT;

    CALL `sp_MiddlemanGetIncomingVendorOrderById`(p_middleman_user_id, CAST(v_order_id AS CHAR));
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
        IF LOWER(COALESCE(v_vp_status, '')) NOT IN ('new', 'pending', 'pending confirmation', 'confirmed') THEN
            ROLLBACK;
            SET v_msg = CONCAT('409|Only pending orders can be accepted. This order is already ', v_vp_status, '.');
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = v_msg;
        END IF;

        SET v_now = UTC_TIMESTAMP(6);
        UPDATE `vp_sales`
           SET `order_status` = 'Accepted',
               `otp_status` = IF(LOWER(COALESCE(`otp_status`, '')) IN ('verified', 'confirmed'), `otp_status`, 'Not Required'),
               `cancel_reason` = NULL,
               `updated_at` = v_now
         WHERE `id` = v_vp_id
           AND `middleman_id` = p_middleman_user_id
           AND LOWER(COALESCE(`order_status`, '')) IN ('new', 'pending', 'pending confirmation', 'confirmed');

        IF ROW_COUNT() = 0 THEN
            ROLLBACK;
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '409|Order is no longer pending.';
        END IF;

        UPDATE `vp_otp_confirmations`
           SET `otp_status` = IF(LOWER(COALESCE(`otp_status`, '')) IN ('verified', 'confirmed'), `otp_status`, 'Not Required'),
               `confirmed_at` = COALESCE(`confirmed_at`, v_now),
               `updated_at` = v_now
         WHERE `sale_id` = v_vp_id
            OR LOWER(TRIM(`transaction_code`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_vp_code)) COLLATE utf8mb4_unicode_ci;

        UPDATE `middleman_confirmations`
           SET `otp_status` = IF(LOWER(COALESCE(`otp_status`, '')) IN ('confirmed', 'verified'), `otp_status`, 'Not Required'),
               `confirmation_date` = COALESCE(`confirmation_date`, v_now),
               `updated_at` = v_now
         WHERE `middleman_id` = p_middleman_user_id
           AND LOWER(TRIM(`transaction_id`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_vp_code)) COLLATE utf8mb4_unicode_ci
           AND LOWER(COALESCE(`otp_status`, '')) NOT IN ('confirmed', 'verified', 'rejected');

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
            SET v_msg = CONCAT('409|Only pending orders can be accepted. This order is already ', v_ms_status, '.');
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = v_msg;
        END IF;

        SET v_now = UTC_TIMESTAMP(6);
        UPDATE `middleman_sales`
           SET `status` = 'Accepted',
               `otp_status` = IF(LOWER(COALESCE(`otp_status`, '')) IN ('verified', 'confirmed'), `otp_status`, 'Not Required'),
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

        UPDATE `middleman_confirmations`
           SET `otp_status` = IF(LOWER(COALESCE(`otp_status`, '')) IN ('confirmed', 'verified'), `otp_status`, 'Not Required'),
               `confirmation_date` = COALESCE(`confirmation_date`, v_now),
               `updated_at` = v_now
         WHERE `middleman_id` = p_middleman_user_id
           AND LOWER(TRIM(`transaction_id`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_ms_code)) COLLATE utf8mb4_unicode_ci
           AND LOWER(COALESCE(`otp_status`, '')) NOT IN ('confirmed', 'verified', 'rejected');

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
        IF LOWER(COALESCE(v_vp_status, '')) NOT IN ('new', 'pending', 'pending confirmation', 'confirmed') THEN
            ROLLBACK;
            SET v_msg = CONCAT('409|Only pending orders can be rejected. This order is already ', v_vp_status, '.');
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = v_msg;
        END IF;

        SET v_now = UTC_TIMESTAMP(6);
        UPDATE `vp_sales`
           SET `order_status` = 'Rejected',
               `otp_status` = 'Cancelled',
               `cancel_reason` = v_clean_reason,
               `updated_at` = v_now
         WHERE `id` = v_vp_id
           AND `middleman_id` = p_middleman_user_id
           AND LOWER(COALESCE(`order_status`, '')) IN ('new', 'pending', 'pending confirmation', 'confirmed');

        IF ROW_COUNT() = 0 THEN
            ROLLBACK;
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '409|Order is no longer pending.';
        END IF;

        UPDATE `vp_otp_confirmations`
           SET `otp_status` = 'Cancelled',
               `updated_at` = v_now
         WHERE (`sale_id` = v_vp_id
                OR LOWER(TRIM(`transaction_code`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_vp_code)) COLLATE utf8mb4_unicode_ci)
           AND LOWER(COALESCE(`otp_status`, '')) NOT IN ('verified', 'confirmed');

        UPDATE `middleman_confirmations`
           SET `otp_status` = 'Cancelled',
               `notes` = CONCAT('Rejected by middleman: ', v_clean_reason),
               `updated_at` = v_now
         WHERE `middleman_id` = p_middleman_user_id
           AND LOWER(TRIM(`transaction_id`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_vp_code)) COLLATE utf8mb4_unicode_ci
           AND LOWER(COALESCE(`otp_status`, '')) NOT IN ('confirmed', 'verified', 'rejected');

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
               `otp_status` = 'Cancelled',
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

        UPDATE `middleman_confirmations`
           SET `otp_status` = 'Cancelled',
               `notes` = CONCAT('Rejected by middleman: ', v_clean_reason),
               `updated_at` = v_now
         WHERE `middleman_id` = p_middleman_user_id
           AND LOWER(TRIM(`transaction_id`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_ms_code)) COLLATE utf8mb4_unicode_ci
           AND LOWER(COALESCE(`otp_status`, '')) NOT IN ('confirmed', 'verified', 'rejected');

        COMMIT;
        CALL `sp_MiddlemanGetIncomingCustomerOrderById`(p_middleman_user_id, v_ms_code);
    END IF;
END$$

-- ----------------------------------------------------------------------------
-- 4. Farmer Order Accept, Reject & OTP Reject Stored Procedures
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_FarmerOrderAccept`$$
CREATE PROCEDURE `sp_FarmerOrderAccept`(
    IN p_farmer_id BIGINT,
    IN p_order_identifier VARCHAR(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
)
BEGIN
    DECLARE v_clean_id VARCHAR(64) COLLATE utf8mb4_unicode_ci DEFAULT TRIM(COALESCE(p_order_identifier, ''));
    DECLARE v_sale_id BIGINT DEFAULT NULL;
    DECLARE v_sell_id BIGINT DEFAULT NULL;
    DECLARE v_sale_code VARCHAR(50) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_status VARCHAR(50) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_otp_status VARCHAR(50) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_crop_id BIGINT DEFAULT NULL;
    DECLARE v_qty DECIMAL(12,2) DEFAULT 0.00;
    DECLARE v_crop_name VARCHAR(100) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_crop_variety VARCHAR(100) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_quality_grade VARCHAR(100) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_buyer_category VARCHAR(50) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_buyer_name VARCHAR(150) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_buyer_mobile VARCHAR(20) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_unit VARCHAR(50) COLLATE utf8mb4_unicode_ci DEFAULT 'Quintals';
    DECLARE v_price_per_unit DECIMAL(12,2) DEFAULT 0.00;
    DECLARE v_total_amount DECIMAL(14,2) DEFAULT 0.00;
    DECLARE v_pickup_location VARCHAR(255) COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_expected_pickup_date DATETIME DEFAULT NULL;
    DECLARE v_notes TEXT COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_confirmed_at DATETIME DEFAULT NULL;
    DECLARE v_has_cust_link TINYINT DEFAULT 0;
    DECLARE v_crop_stock DECIMAL(12,2) DEFAULT 0.00;
    DECLARE v_new_avail DECIMAL(12,2) DEFAULT 0.00;
    DECLARE v_now DATETIME DEFAULT UTC_TIMESTAMP();
    DECLARE v_msg VARCHAR(255) COLLATE utf8mb4_unicode_ci;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        RESIGNAL;
    END;

    IF p_farmer_id IS NULL OR p_farmer_id <= 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '401|Invalid farmer identity.';
    END IF;
    IF v_clean_id = '' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '400|Order identifier is required.';
    END IF;

    START TRANSACTION;

    -- Resolve code first (prevents numeric ID collisions between farmer_my_sales and farmer_sell_products)
    IF v_clean_id REGEXP '^[0-9]+$' THEN
        SELECT s.`id`, s.`sell_product_id`, s.`sale_code`, s.`status`
          INTO v_sale_id, v_sell_id, v_sale_code, v_status
          FROM `farmer_my_sales` s
         WHERE s.`id` = CAST(v_clean_id AS UNSIGNED) AND s.`farmer_id` = p_farmer_id AND s.`is_active` = 1
         LIMIT 1
         FOR UPDATE;

        IF v_sale_id IS NOT NULL AND v_sell_id IS NOT NULL THEN
            SELECT `otp_status`, `crop_id`, `selling_quantity`, `crop_name`, `crop_variety`, `quality_grade`,
                   `buyer_category`, `buyer_name`, `buyer_mobile`, `unit`, `price_per_unit`, `total_amount`,
                   `pickup_location`, `expected_pickup_date`, `notes`, `confirmed_at`
              INTO v_otp_status, v_crop_id, v_qty, v_crop_name, v_crop_variety, v_quality_grade,
                   v_buyer_category, v_buyer_name, v_buyer_mobile, v_unit, v_price_per_unit, v_total_amount,
                   v_pickup_location, v_expected_pickup_date, v_notes, v_confirmed_at
              FROM `farmer_sell_products`
             WHERE `id` = v_sell_id AND `farmer_id` = p_farmer_id AND `is_active` = 1
             LIMIT 1
             FOR UPDATE;
        ELSEIF v_sale_id IS NULL THEN
            SELECT p.`id`, p.`sale_code`, p.`status`, p.`otp_status`, p.`crop_id`, p.`selling_quantity`,
                   p.`crop_name`, p.`crop_variety`, p.`quality_grade`, p.`buyer_category`, p.`buyer_name`,
                   p.`buyer_mobile`, p.`unit`, p.`price_per_unit`, p.`total_amount`, p.`pickup_location`,
                   p.`expected_pickup_date`, p.`notes`, p.`confirmed_at`
              INTO v_sell_id, v_sale_code, v_status, v_otp_status, v_crop_id, v_qty,
                   v_crop_name, v_crop_variety, v_quality_grade, v_buyer_category, v_buyer_name,
                   v_buyer_mobile, v_unit, v_price_per_unit, v_total_amount, v_pickup_location,
                   v_expected_pickup_date, v_notes, v_confirmed_at
              FROM `farmer_sell_products` p
             WHERE p.`id` = CAST(v_clean_id AS UNSIGNED) AND p.`farmer_id` = p_farmer_id AND p.`is_active` = 1
             LIMIT 1
             FOR UPDATE;

            IF v_sell_id IS NOT NULL THEN
                SELECT s.`id`, s.`status`
                  INTO v_sale_id, v_status
                  FROM `farmer_my_sales` s
                 WHERE (s.`sell_product_id` = v_sell_id OR LOWER(TRIM(s.`sale_code`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_sale_code)) COLLATE utf8mb4_unicode_ci)
                   AND s.`farmer_id` = p_farmer_id AND s.`is_active` = 1
                 LIMIT 1
                 FOR UPDATE;
            END IF;
        END IF;
    ELSE
        SELECT s.`id`, s.`sell_product_id`, s.`sale_code`, s.`status`
          INTO v_sale_id, v_sell_id, v_sale_code, v_status
          FROM `farmer_my_sales` s
         WHERE LOWER(TRIM(s.`sale_code`)) COLLATE utf8mb4_unicode_ci = LOWER(v_clean_id) COLLATE utf8mb4_unicode_ci
           AND s.`farmer_id` = p_farmer_id AND s.`is_active` = 1
         LIMIT 1
         FOR UPDATE;

        SELECT p.`id`, COALESCE(v_sale_code, p.`sale_code`), COALESCE(v_status, p.`status`), p.`otp_status`,
               p.`crop_id`, p.`selling_quantity`, p.`crop_name`, p.`crop_variety`, p.`quality_grade`,
               p.`buyer_category`, p.`buyer_name`, p.`buyer_mobile`, p.`unit`, p.`price_per_unit`,
               p.`total_amount`, p.`pickup_location`, p.`expected_pickup_date`, p.`notes`, p.`confirmed_at`
          INTO v_sell_id, v_sale_code, v_status, v_otp_status,
               v_crop_id, v_qty, v_crop_name, v_crop_variety, v_quality_grade,
               v_buyer_category, v_buyer_name, v_buyer_mobile, v_unit, v_price_per_unit,
               v_total_amount, v_pickup_location, v_expected_pickup_date, v_notes, v_confirmed_at
          FROM `farmer_sell_products` p
         WHERE LOWER(TRIM(p.`sale_code`)) COLLATE utf8mb4_unicode_ci = LOWER(v_clean_id) COLLATE utf8mb4_unicode_ci
           AND p.`farmer_id` = p_farmer_id AND p.`is_active` = 1
         LIMIT 1
         FOR UPDATE;
    END IF;

    IF v_sale_id IS NULL AND v_sell_id IS NULL THEN
        ROLLBACK;
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '404|Order not found.';
    END IF;

    IF LOWER(COALESCE(v_status, '')) IN ('rejected', 'cancelled') THEN
        ROLLBACK;
        SET v_msg = CONCAT('409|Cannot accept an order that is already ', v_status, '.');
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = v_msg;
    END IF;

    IF LOWER(COALESCE(v_status, '')) IN ('processing', 'packed', 'shipped', 'delivered', 'completed', 'accepted')
       OR (LOWER(COALESCE(v_status, '')) = 'confirmed' AND LOWER(COALESCE(v_otp_status, '')) IN ('verified', 'confirmed')) THEN
        ROLLBACK;
        SET v_msg = CONCAT('409|Order has already been accepted. Current status is ', v_status, '.');
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = v_msg;
    END IF;

    -- Direct Accept confirms pending orders instead of requiring OTP:
    -- deduct stock only if not already deducted (non-Customer checkout & not yet in farmer_my_sales)
    IF v_sale_id IS NULL AND v_sell_id IS NOT NULL THEN
        SELECT COUNT(*) INTO v_has_cust_link
          FROM `customer_farmer_order_links`
         WHERE `farmer_sell_product_id` = v_sell_id;

        IF v_has_cust_link = 0
           AND LOWER(COALESCE(v_otp_status, '')) NOT IN ('verified', 'confirmed')
           AND v_qty > 0 THEN
            SET v_crop_stock = NULL;

            IF v_crop_id IS NOT NULL AND v_crop_id > 0 THEN
                SELECT `available_quantity` INTO v_crop_stock
                  FROM `farmer_crops`
                 WHERE `id` = v_crop_id AND `farmer_id` = p_farmer_id
                 LIMIT 1
                 FOR UPDATE;
            END IF;

            IF v_crop_stock IS NULL AND v_crop_name IS NOT NULL AND TRIM(v_crop_name) <> '' THEN
                SELECT `id`, `available_quantity`
                  INTO v_crop_id, v_crop_stock
                  FROM `farmer_crops`
                 WHERE `farmer_id` = p_farmer_id
                   AND LOWER(TRIM(`crop_name`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_crop_name)) COLLATE utf8mb4_unicode_ci
                 ORDER BY `available_quantity` DESC, `id` DESC
                 LIMIT 1
                 FOR UPDATE;
            END IF;

            IF v_crop_stock IS NULL OR v_crop_stock < v_qty THEN
                ROLLBACK;
                SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '409|Insufficient crop stock to accept this order.';
            END IF;

            SET v_new_avail = v_crop_stock - v_qty;
            UPDATE `farmer_crops`
               SET `available_quantity` = v_new_avail,
                   `sold_quantity` = `sold_quantity` + v_qty,
                   `status` = CASE
                       WHEN v_new_avail <= 0 THEN 'Out of Stock'
                       WHEN v_new_avail <= 50 THEN 'Low Stock'
                       ELSE 'Ready to Sell'
                   END,
                   `updated_at` = v_now
             WHERE `id` = v_crop_id AND `farmer_id` = p_farmer_id;
        END IF;

        IF NOT EXISTS (
            SELECT 1 FROM `farmer_my_sales`
            WHERE (`sell_product_id` = v_sell_id OR LOWER(TRIM(`sale_code`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_sale_code)) COLLATE utf8mb4_unicode_ci)
              AND `farmer_id` = p_farmer_id
              AND `is_active` = 1
        ) THEN
            INSERT INTO `farmer_my_sales` (
                `sell_product_id`, `sale_code`, `farmer_id`, `crop_id`, `crop_name`, `crop_variety`,
                `quality_grade`, `buyer_category`, `buyer_name`, `buyer_mobile`, `quantity_dispatched`,
                `unit`, `selling_rate`, `total_revenue`, `status`, `payment_status`, `delivery_status`,
                `pickup_location`, `expected_payment_date`, `confirmed_at`, `notes`, `is_active`,
                `created_at`, `updated_at`
            ) VALUES (
                v_sell_id, v_sale_code, p_farmer_id, v_crop_id, v_crop_name, v_crop_variety,
                v_quality_grade, v_buyer_category, v_buyer_name, v_buyer_mobile, v_qty,
                v_unit, v_price_per_unit, v_total_amount, 'Accepted', 'Pending', 'Scheduled',
                COALESCE(v_pickup_location, ''), v_expected_pickup_date, COALESCE(v_confirmed_at, v_now), v_notes, 1,
                v_now, v_now
            );
            SET v_sale_id = LAST_INSERT_ID();
        END IF;
    END IF;

    IF v_sale_id IS NOT NULL THEN
        UPDATE `farmer_my_sales`
           SET `status` = 'Accepted',
               `confirmed_at` = COALESCE(`confirmed_at`, v_now),
               `updated_at` = v_now
         WHERE `id` = v_sale_id AND `farmer_id` = p_farmer_id;
    END IF;

    IF v_sell_id IS NOT NULL THEN
        UPDATE `farmer_sell_products`
           SET `status` = 'Accepted',
               `otp_status` = IF(LOWER(COALESCE(`otp_status`, '')) IN ('verified', 'confirmed'), 'Verified', 'Not Required'),
               `otp_code` = NULL,
               `confirmed_at` = COALESCE(`confirmed_at`, v_now),
               `updated_at` = v_now
         WHERE `id` = v_sell_id AND `farmer_id` = p_farmer_id;
    END IF;

    IF v_sale_code IS NOT NULL THEN
        UPDATE `middleman_confirmations`
           SET `otp_status` = IF(LOWER(COALESCE(`otp_status`, '')) IN ('verified', 'confirmed'), `otp_status`, 'Not Required'),
               `confirmation_date` = COALESCE(`confirmation_date`, v_now),
               `updated_at` = v_now
         WHERE LOWER(TRIM(`transaction_id`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_sale_code)) COLLATE utf8mb4_unicode_ci
           AND LOWER(COALESCE(`otp_status`, '')) NOT IN ('confirmed', 'verified', 'rejected', 'cancelled', 'not required', 'bypassed');

        UPDATE `middleman_purchases`
           SET `status` = 'Accepted',
               `otp_status` = IF(LOWER(COALESCE(`otp_status`, '')) IN ('verified', 'confirmed'), 'Verified', 'Not Required'),
               `confirmation_date` = COALESCE(`confirmation_date`, v_now),
               `updated_at` = v_now
         WHERE LOWER(TRIM(`purchase_code`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_sale_code)) COLLATE utf8mb4_unicode_ci
           AND LOWER(COALESCE(`status`, '')) NOT IN ('rejected', 'cancelled', 'completed');

        UPDATE `vp_otp_confirmations`
           SET `otp_status` = IF(LOWER(COALESCE(`otp_status`, '')) IN ('verified', 'confirmed'), 'Verified', 'Not Required'),
               `confirmed_at` = COALESCE(`confirmed_at`, v_now),
               `updated_at` = v_now
         WHERE LOWER(TRIM(`transaction_code`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_sale_code)) COLLATE utf8mb4_unicode_ci
           AND LOWER(COALESCE(`otp_status`, '')) NOT IN ('verified', 'confirmed', 'rejected', 'cancelled', 'not required', 'bypassed');

        UPDATE `vendor_farmer_otp_logs`
           SET `Status` = IF(LOWER(COALESCE(`Status`, '')) IN ('verified', 'confirmed'), 'Verified', 'Not Required'),
               `VerifiedAt` = COALESCE(`VerifiedAt`, v_now)
         WHERE `ActionDetails` LIKE CONCAT('%', v_sale_code, '%')
           AND LOWER(COALESCE(`Status`, '')) NOT IN ('verified', 'confirmed', 'rejected', 'cancelled', 'not required', 'bypassed');

        -- FV-2 & FV-6: Sync vendor_farmer_purchases.OrderStatus and notify Vendor
        UPDATE `vendor_farmer_purchases`
           SET `OrderStatus` = 'Accepted',
               `DecisionAt` = COALESCE(`DecisionAt`, v_now)
         WHERE LOWER(TRIM(`PurchaseCode`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_sale_code)) COLLATE utf8mb4_unicode_ci;

        INSERT INTO `vp_notifications` (`vendor_id`, `title`, `description`, `category`, `priority`, `reference_code`, `module_link`, `is_read`, `created_at`)
        SELECT f.`VendorId`, CONCAT('Farmer Accepted Purchase - ', p.`PurchaseCode`),
               CONCAT(f.`FullName`, ' accepted purchase order ', p.`PurchaseCode`, ' (', p.`Quantity`, ' ', p.`Unit`, ' ', p.`CropName`, ').'),
               'Purchase', 'Medium', p.`PurchaseCode`, '/vendor/purchases', 0, v_now
          FROM `vendor_farmer_purchases` p
          INNER JOIN `vendor_farmers` f ON f.`Id` = p.`FarmerId`
         WHERE LOWER(TRIM(p.`PurchaseCode`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_sale_code)) COLLATE utf8mb4_unicode_ci
           AND NOT EXISTS (
               SELECT 1 FROM `vp_notifications` n
                WHERE n.`vendor_id` = f.`VendorId`
                  AND n.`reference_code` = p.`PurchaseCode`
                  AND n.`title` = CONCAT('Farmer Accepted Purchase - ', p.`PurchaseCode`)
           )
         LIMIT 1;
    END IF;

    COMMIT;
    SELECT v_sale_id AS SaleId, v_sell_id AS SellProductId, v_sale_code AS SaleCode, 'Accepted' AS OrderStatus;
END$$

DROP PROCEDURE IF EXISTS `sp_FarmerOrderReject`$$
CREATE PROCEDURE `sp_FarmerOrderReject`(
    IN p_farmer_id BIGINT,
    IN p_order_identifier VARCHAR(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_reason VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_target_status VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
)
BEGIN
    DECLARE v_clean_id VARCHAR(64) COLLATE utf8mb4_unicode_ci DEFAULT TRIM(COALESCE(p_order_identifier, ''));
    DECLARE v_clean_reason VARCHAR(500) COLLATE utf8mb4_unicode_ci DEFAULT TRIM(COALESCE(p_reason, ''));
    DECLARE v_target VARCHAR(20) COLLATE utf8mb4_unicode_ci DEFAULT IF(LOWER(TRIM(COALESCE(p_target_status, 'Rejected'))) = 'cancelled', 'Cancelled', 'Rejected');
    DECLARE v_sale_id BIGINT DEFAULT NULL;
    DECLARE v_sell_id BIGINT DEFAULT NULL;
    DECLARE v_sale_code VARCHAR(50) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_status VARCHAR(50) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_pay_status VARCHAR(50) COLLATE utf8mb4_unicode_ci DEFAULT 'Pending';
    DECLARE v_crop_id BIGINT DEFAULT NULL;
    DECLARE v_qty DECIMAL(12,2) DEFAULT 0.00;
    DECLARE v_has_cust_link TINYINT DEFAULT 0;
    DECLARE v_should_restore TINYINT DEFAULT 0;
    DECLARE v_avail DECIMAL(12,2) DEFAULT 0.00;
    DECLARE v_sold DECIMAL(12,2) DEFAULT 0.00;
    DECLARE v_new_avail DECIMAL(12,2) DEFAULT 0.00;
    DECLARE v_now DATETIME DEFAULT UTC_TIMESTAMP();
    DECLARE v_msg VARCHAR(255) COLLATE utf8mb4_unicode_ci;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        RESIGNAL;
    END;

    IF p_farmer_id IS NULL OR p_farmer_id <= 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '401|Invalid farmer identity.';
    END IF;
    IF v_clean_id = '' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '400|Order identifier is required.';
    END IF;
    IF CHAR_LENGTH(v_clean_reason) < 2 OR CHAR_LENGTH(v_clean_reason) > 500 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '400|A valid rejection reason (2 to 500 characters) is required.';
    END IF;

    START TRANSACTION;

    IF v_clean_id REGEXP '^[0-9]+$' THEN
        SELECT s.`id`, s.`sell_product_id`, s.`sale_code`, s.`status`, COALESCE(s.`payment_status`, 'Pending'), s.`crop_id`, s.`quantity_dispatched`
          INTO v_sale_id, v_sell_id, v_sale_code, v_status, v_pay_status, v_crop_id, v_qty
          FROM `farmer_my_sales` s
         WHERE s.`id` = CAST(v_clean_id AS UNSIGNED) AND s.`farmer_id` = p_farmer_id AND s.`is_active` = 1
         LIMIT 1
         FOR UPDATE;

        IF v_sale_id IS NOT NULL AND v_sell_id IS NOT NULL THEN
            SELECT `status` INTO v_status
              FROM `farmer_sell_products`
             WHERE `id` = v_sell_id AND `farmer_id` = p_farmer_id AND `is_active` = 1
             LIMIT 1
             FOR UPDATE;
        ELSEIF v_sale_id IS NULL THEN
            SELECT p.`id`, p.`sale_code`, p.`status`, p.`crop_id`, p.`selling_quantity`
              INTO v_sell_id, v_sale_code, v_status, v_crop_id, v_qty
              FROM `farmer_sell_products` p
             WHERE p.`id` = CAST(v_clean_id AS UNSIGNED) AND p.`farmer_id` = p_farmer_id AND p.`is_active` = 1
             LIMIT 1
             FOR UPDATE;

            IF v_sell_id IS NOT NULL THEN
                SELECT s.`id`, COALESCE(s.`payment_status`, 'Pending')
                  INTO v_sale_id, v_pay_status
                  FROM `farmer_my_sales` s
                 WHERE (s.`sell_product_id` = v_sell_id OR LOWER(TRIM(s.`sale_code`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_sale_code)) COLLATE utf8mb4_unicode_ci)
                   AND s.`farmer_id` = p_farmer_id AND s.`is_active` = 1
                 LIMIT 1
                 FOR UPDATE;
            END IF;
        END IF;
    ELSE
        SELECT s.`id`, s.`sell_product_id`, s.`sale_code`, s.`status`, COALESCE(s.`payment_status`, 'Pending'), s.`crop_id`, s.`quantity_dispatched`
          INTO v_sale_id, v_sell_id, v_sale_code, v_status, v_pay_status, v_crop_id, v_qty
          FROM `farmer_my_sales` s
         WHERE LOWER(TRIM(s.`sale_code`)) COLLATE utf8mb4_unicode_ci = LOWER(v_clean_id) COLLATE utf8mb4_unicode_ci
           AND s.`farmer_id` = p_farmer_id AND s.`is_active` = 1
         LIMIT 1
         FOR UPDATE;

        SELECT p.`id`, COALESCE(v_sale_code, p.`sale_code`), COALESCE(v_status, p.`status`), COALESCE(v_crop_id, p.`crop_id`), IF(v_qty > 0, v_qty, p.`selling_quantity`)
          INTO v_sell_id, v_sale_code, v_status, v_crop_id, v_qty
          FROM `farmer_sell_products` p
         WHERE LOWER(TRIM(p.`sale_code`)) COLLATE utf8mb4_unicode_ci = LOWER(v_clean_id) COLLATE utf8mb4_unicode_ci
           AND p.`farmer_id` = p_farmer_id AND p.`is_active` = 1
         LIMIT 1
         FOR UPDATE;
    END IF;

    IF v_sale_id IS NULL AND v_sell_id IS NULL THEN
        ROLLBACK;
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '404|Order not found.';
    END IF;

    IF LOWER(COALESCE(v_status, '')) IN ('rejected', 'cancelled', 'completed', 'delivered') THEN
        ROLLBACK;
        SET v_msg = CONCAT('409|Order is already ', v_status, ' and cannot be ', LOWER(v_target), '.');
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = v_msg;
    END IF;

    IF v_target = 'Rejected' AND LOWER(COALESCE(v_status, '')) IN ('processing', 'packed', 'shipped', 'accepted') THEN
        ROLLBACK;
        SET v_msg = CONCAT('409|Accepted order (', v_status, ') cannot be rejected.');
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = v_msg;
    END IF;

    IF LOWER(COALESCE(v_pay_status, '')) = 'paid' THEN
        ROLLBACK;
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '409|Paid orders cannot be rejected or cancelled.';
    END IF;

    -- Determine whether crop stock was previously deducted
    IF v_sell_id IS NOT NULL THEN
        SELECT COUNT(*) INTO v_has_cust_link
          FROM `customer_farmer_order_links`
         WHERE `farmer_sell_product_id` = v_sell_id;
    END IF;

    IF v_sale_id IS NOT NULL OR v_has_cust_link > 0 THEN
        SET v_should_restore = 1;
    END IF;

    IF v_sale_id IS NOT NULL THEN
        UPDATE `farmer_my_sales`
           SET `status` = v_target,
               `notes` = IF(COALESCE(TRIM(`notes`), '') = '', CONCAT(v_target, ' Reason: ', v_clean_reason), CONCAT(`notes`, ' | ', v_target, ' Reason: ', v_clean_reason)),
               `updated_at` = v_now
         WHERE `id` = v_sale_id AND `farmer_id` = p_farmer_id;
    END IF;

    IF v_sell_id IS NOT NULL THEN
        UPDATE `farmer_sell_products`
           SET `status` = v_target,
               `otp_status` = IF(LOWER(COALESCE(`otp_status`, '')) IN ('verified', 'confirmed'), `otp_status`, 'Cancelled'),
               `otp_code` = NULL,
               `notes` = IF(COALESCE(TRIM(`notes`), '') = '', CONCAT(v_target, ' Reason: ', v_clean_reason), CONCAT(`notes`, ' | ', v_target, ' Reason: ', v_clean_reason)),
               `updated_at` = v_now
         WHERE `id` = v_sell_id AND `farmer_id` = p_farmer_id;
    END IF;

    IF v_should_restore = 1 AND v_crop_id IS NOT NULL AND v_qty > 0 THEN
        SELECT `available_quantity`, `sold_quantity`
          INTO v_avail, v_sold
          FROM `farmer_crops`
         WHERE `id` = v_crop_id AND `farmer_id` = p_farmer_id
         LIMIT 1
         FOR UPDATE;

        IF v_avail IS NOT NULL THEN
            SET v_new_avail = v_avail + v_qty;
            UPDATE `farmer_crops`
               SET `available_quantity` = v_new_avail,
                   `sold_quantity` = GREATEST(0, v_sold - v_qty),
                   `status` = CASE
                       WHEN v_new_avail <= 0 THEN 'Out of Stock'
                       WHEN v_new_avail <= 50 THEN 'Low Stock'
                       ELSE 'Ready to Sell'
                   END,
                   `updated_at` = v_now
             WHERE `id` = v_crop_id AND `farmer_id` = p_farmer_id;
        END IF;
    END IF;

    IF v_sale_code IS NOT NULL THEN
        UPDATE `middleman_purchases`
           SET `status` = v_target,
               `otp_status` = IF(LOWER(COALESCE(`otp_status`, '')) IN ('verified', 'confirmed'), `otp_status`, 'Cancelled'),
               `notes` = IF(COALESCE(TRIM(`notes`), '') = '', CONCAT(v_target, ' by farmer: ', v_clean_reason), CONCAT(`notes`, ' | ', v_target, ' by farmer: ', v_clean_reason)),
               `updated_at` = v_now
         WHERE LOWER(TRIM(`purchase_code`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_sale_code)) COLLATE utf8mb4_unicode_ci
           AND LOWER(COALESCE(`status`, '')) NOT IN ('rejected', 'cancelled', 'completed');

        UPDATE `middleman_confirmations`
           SET `otp_status` = 'Cancelled',
               `notes` = CONCAT(v_target, ' by farmer: ', v_clean_reason),
               `updated_at` = v_now
         WHERE LOWER(TRIM(`transaction_id`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_sale_code)) COLLATE utf8mb4_unicode_ci
           AND LOWER(COALESCE(`otp_status`, '')) NOT IN ('confirmed', 'verified', 'rejected', 'cancelled');

        UPDATE `middleman_ledger`
           SET `status` = 'Cancelled',
               `outstanding_amount` = 0.00,
               `updated_at` = v_now
         WHERE LOWER(TRIM(`transaction_id`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_sale_code)) COLLATE utf8mb4_unicode_ci
           AND LOWER(COALESCE(`status`, '')) NOT IN ('paid', 'settled', 'cancelled');

        UPDATE `vp_otp_confirmations`
           SET `otp_status` = 'Cancelled',
               `updated_at` = v_now
         WHERE LOWER(TRIM(`transaction_code`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_sale_code)) COLLATE utf8mb4_unicode_ci
           AND LOWER(COALESCE(`otp_status`, '')) NOT IN ('verified', 'confirmed', 'rejected', 'cancelled');

        -- FV-2 & FV-6: Sync vendor_farmer_purchases, reverse stock/ledger/payments, cancel OTP logs, notify Vendor
        UPDATE `vendor_farmer_purchases`
           SET `OrderStatus` = v_target,
               `RejectionReason` = v_clean_reason,
               `DecisionAt` = v_now
         WHERE LOWER(TRIM(`PurchaseCode`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_sale_code)) COLLATE utf8mb4_unicode_ci;

        UPDATE `vendor_farmer_otp_logs`
           SET `Status` = 'Cancelled'
         WHERE `ActionDetails` LIKE CONCAT('%', v_sale_code, '%')
           AND LOWER(COALESCE(`Status`, '')) NOT IN ('verified', 'confirmed', 'rejected', 'cancelled');

        DELETE FROM `vendor_stock_movements`
         WHERE LOWER(TRIM(`ReferenceId`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_sale_code)) COLLATE utf8mb4_unicode_ci;

        DELETE FROM `vendor_raw_material_stocks`
         WHERE LOWER(TRIM(`PurchaseId`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_sale_code)) COLLATE utf8mb4_unicode_ci;

        UPDATE `vp_ledger_entries`
           SET `status` = 'Cancelled', `updated_at` = v_now
         WHERE LOWER(TRIM(`transaction_code`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_sale_code)) COLLATE utf8mb4_unicode_ci;

        UPDATE `vendor_farmer_payments`
           SET `Status` = 'Cancelled'
         WHERE LOWER(TRIM(`ReferenceNumber`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_sale_code)) COLLATE utf8mb4_unicode_ci;

        INSERT INTO `vp_notifications` (`vendor_id`, `title`, `description`, `category`, `priority`, `reference_code`, `module_link`, `is_read`, `created_at`)
        SELECT f.`VendorId`, CONCAT('Farmer ', v_target, ' Purchase - ', p.`PurchaseCode`),
               CONCAT(f.`FullName`, ' ', LOWER(v_target), ' purchase order ', p.`PurchaseCode`, '. Reason: ', v_clean_reason),
               'Purchase', 'High', p.`PurchaseCode`, '/vendor/purchases', 0, v_now
          FROM `vendor_farmer_purchases` p
          INNER JOIN `vendor_farmers` f ON f.`Id` = p.`FarmerId`
         WHERE LOWER(TRIM(p.`PurchaseCode`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_sale_code)) COLLATE utf8mb4_unicode_ci
         LIMIT 1;
    END IF;

    COMMIT;
    SELECT v_sale_id AS SaleId, v_sell_id AS SellProductId, v_sale_code AS SaleCode, v_target AS OrderStatus;
END$$

DROP PROCEDURE IF EXISTS `sp_FarmerOtpReject`$$
CREATE PROCEDURE `sp_FarmerOtpReject`(
    IN p_farmer_id BIGINT,
    IN p_sale_id BIGINT,
    IN p_reason VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
)
BEGIN
    CALL `sp_FarmerOrderReject`(
        p_farmer_id,
        CAST(p_sale_id AS CHAR),
        COALESCE(NULLIF(TRIM(p_reason), ''), 'Declined by farmer'),
        'Rejected'
    );
END$$

-- ----------------------------------------------------------------------------
-- 5. Customer Order Reject (Farmer / Middleman) & Verify (Middleman) SPs
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_CustomerRejectFarmerOrder`$$
CREATE PROCEDURE `sp_CustomerRejectFarmerOrder`(
    IN p_customer_user_id BIGINT,
    IN p_order_identifier VARCHAR(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_reason VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
)
BEGIN
    DECLARE v_clean_id VARCHAR(64) COLLATE utf8mb4_unicode_ci DEFAULT TRIM(COALESCE(p_order_identifier, ''));
    DECLARE v_clean_reason VARCHAR(500) COLLATE utf8mb4_unicode_ci DEFAULT COALESCE(NULLIF(TRIM(COALESCE(p_reason, '')), ''), 'Declined by customer');
    DECLARE v_sell_id BIGINT DEFAULT NULL;
    DECLARE v_sale_code VARCHAR(50) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_crop_id BIGINT DEFAULT NULL;
    DECLARE v_qty DECIMAL(12,2) DEFAULT 0.00;
    DECLARE v_status VARCHAR(50) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_otp_status VARCHAR(50) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_avail DECIMAL(12,2) DEFAULT 0.00;
    DECLARE v_sold DECIMAL(12,2) DEFAULT 0.00;
    DECLARE v_new_avail DECIMAL(12,2) DEFAULT 0.00;
    DECLARE v_now DATETIME DEFAULT UTC_TIMESTAMP();

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        RESIGNAL;
    END;

    IF p_customer_user_id IS NULL OR p_customer_user_id <= 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '401|Invalid authenticated customer identity.';
    END IF;
    IF v_clean_id = '' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '400|Order identifier is required.';
    END IF;

    START TRANSACTION;

    SELECT l.`farmer_sell_product_id`, l.`order_code`
      INTO v_sell_id, v_sale_code
      FROM `customer_farmer_order_links` l
     WHERE l.`customer_user_id` = p_customer_user_id
       AND (
           LOWER(TRIM(l.`order_code`)) COLLATE utf8mb4_unicode_ci = LOWER(v_clean_id) COLLATE utf8mb4_unicode_ci
           OR (v_clean_id REGEXP '^[0-9]+$' AND l.`farmer_sell_product_id` = CAST(v_clean_id AS UNSIGNED))
       )
     LIMIT 1;

    IF v_sell_id IS NULL THEN
        ROLLBACK;
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '404|Farmer order not found.';
    END IF;

    SELECT `status`, `otp_status`, `crop_id`, `selling_quantity`
      INTO v_status, v_otp_status, v_crop_id, v_qty
      FROM `farmer_sell_products`
     WHERE `id` = v_sell_id AND `is_active` = 1
     LIMIT 1
     FOR UPDATE;

    IF v_status IS NULL THEN
        ROLLBACK;
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '404|Farmer order not found.';
    END IF;

    IF LOWER(COALESCE(v_otp_status, '')) IN ('verified', 'confirmed', 'rejected', 'cancelled', 'not required', 'bypassed')
       OR LOWER(COALESCE(v_status, '')) IN ('confirmed', 'accepted', 'rejected', 'cancelled', 'completed', 'processing', 'packed', 'shipped', 'delivered') THEN
        ROLLBACK;
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '409|Confirmed or already decided order cannot be rejected.';
    END IF;

    UPDATE `farmer_sell_products`
       SET `status` = 'Rejected',
           `otp_status` = 'Cancelled',
           `otp_code` = NULL,
           `notes` = IF(COALESCE(TRIM(`notes`), '') = '', v_clean_reason, CONCAT(`notes`, ' | ', v_clean_reason)),
           `updated_at` = v_now
     WHERE `id` = v_sell_id;

    IF v_crop_id IS NOT NULL AND v_qty > 0 THEN
        SELECT `available_quantity`, `sold_quantity`
          INTO v_avail, v_sold
          FROM `farmer_crops`
         WHERE `id` = v_crop_id
         LIMIT 1
         FOR UPDATE;

        IF v_avail IS NOT NULL THEN
            SET v_new_avail = v_avail + v_qty;
            UPDATE `farmer_crops`
               SET `available_quantity` = v_new_avail,
                   `sold_quantity` = GREATEST(0, v_sold - v_qty),
                   `status` = CASE
                       WHEN v_new_avail <= 0 THEN 'Out of Stock'
                       WHEN v_new_avail <= 50 THEN 'Low Stock'
                       ELSE 'Ready to Sell'
                   END,
                   `updated_at` = v_now
             WHERE `id` = v_crop_id;
        END IF;
    END IF;

    COMMIT;
    SELECT v_sell_id AS SellProductId, v_sale_code AS OrderCode, 'Cancelled' AS OtpStatus, v_clean_reason AS RejectionReason;
END$$

DROP PROCEDURE IF EXISTS `sp_CustomerVerifyMiddlemanOrder`$$
CREATE PROCEDURE `sp_CustomerVerifyMiddlemanOrder`(
    IN p_customer_user_id BIGINT,
    IN p_order_identifier VARCHAR(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
)
BEGIN
    DECLARE v_clean_id VARCHAR(64) COLLATE utf8mb4_unicode_ci DEFAULT TRIM(COALESCE(p_order_identifier, ''));
    DECLARE v_cust_code VARCHAR(50) COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_cust_mob VARCHAR(20) COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_ms_id BIGINT DEFAULT NULL;
    DECLARE v_mm_id BIGINT DEFAULT NULL;
    DECLARE v_sale_code VARCHAR(50) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_status VARCHAR(50) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_otp_status VARCHAR(50) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_ms_crop VARCHAR(150) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_ms_var VARCHAR(100) COLLATE utf8mb4_unicode_ci DEFAULT 'Standard';
    DECLARE v_ms_qty DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_ms_unit VARCHAR(30) COLLATE utf8mb4_unicode_ci DEFAULT 'Quintal';
    DECLARE v_vp_id BIGINT DEFAULT NULL;
    DECLARE v_vp_order_code VARCHAR(50) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_vp_sale_code VARCHAR(50) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_vp_status VARCHAR(30) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_vp_otp VARCHAR(30) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_item_id BIGINT;
    DECLARE v_item_cnt INT DEFAULT 0;
    DECLARE v_item_prod VARCHAR(150) COLLATE utf8mb4_unicode_ci;
    DECLARE v_item_var VARCHAR(100) COLLATE utf8mb4_unicode_ci;
    DECLARE v_item_qty DECIMAL(18,2);
    DECLARE v_item_unit VARCHAR(30) COLLATE utf8mb4_unicode_ci;
    DECLARE v_item_txn VARCHAR(50) COLLATE utf8mb4_unicode_ci;
    DECLARE v_done TINYINT DEFAULT 0;
    DECLARE v_now DATETIME DEFAULT UTC_TIMESTAMP();

    DECLARE item_cursor CURSOR FOR
        SELECT `id`, `product_name`, COALESCE(NULLIF(TRIM(`batch_code`), ''), 'Standard'),
               `quantity`, COALESCE(NULLIF(TRIM(`unit`), ''), 'Quintal')
          FROM `vp_sale_items`
         WHERE `sale_id` = v_vp_id
           AND `quantity` > 0
         ORDER BY `id` ASC;

    DECLARE CONTINUE HANDLER FOR NOT FOUND SET v_done = 1;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        RESIGNAL;
    END;

    IF p_customer_user_id IS NULL OR p_customer_user_id <= 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '401|Invalid authenticated customer identity.';
    END IF;
    IF v_clean_id = '' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '400|Order identifier is required.';
    END IF;

    SELECT COALESCE(NULLIF(TRIM(c.`CustomerCode`), ''), ''),
           RIGHT(REGEXP_REPLACE(COALESCE(u.`Mobile`, ''), '[^0-9]', ''), 10)
      INTO v_cust_code, v_cust_mob
      FROM `Users` u
      LEFT JOIN `Customers` c ON c.`UserId` = u.`Id`
     WHERE u.`Id` = p_customer_user_id
     LIMIT 1;

    -- Pre-resolve Middleman ID for inventory sync before opening transaction
    SELECT COALESCE(
        (SELECT `middleman_id` FROM `middleman_sales`
          WHERE `buyer_type` = 'Customer'
            AND (
                TRIM(COALESCE(`buyer_id`, '')) COLLATE utf8mb4_unicode_ci = CAST(p_customer_user_id AS CHAR) COLLATE utf8mb4_unicode_ci
                OR (v_cust_code <> '' AND LOWER(TRIM(COALESCE(`buyer_id`, ''))) COLLATE utf8mb4_unicode_ci = LOWER(v_cust_code) COLLATE utf8mb4_unicode_ci)
                OR (v_cust_mob <> '' AND RIGHT(REGEXP_REPLACE(COALESCE(`buyer_mobile`, ''), '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci = v_cust_mob)
            )
            AND (
                LOWER(TRIM(`sale_code`)) COLLATE utf8mb4_unicode_ci = LOWER(v_clean_id) COLLATE utf8mb4_unicode_ci
                OR (v_clean_id REGEXP '^[0-9]+$' AND `id` = CAST(v_clean_id AS UNSIGNED))
            )
          LIMIT 1),
        (SELECT `middleman_id` FROM `vp_sales`
          WHERE `customer_user_id` = p_customer_user_id
            AND `vendor_id` = 0
            AND `middleman_id` > 0
            AND LOWER(COALESCE(`order_status`, '')) <> 'draft'
            AND (
                LOWER(TRIM(`order_code`)) COLLATE utf8mb4_unicode_ci = LOWER(v_clean_id) COLLATE utf8mb4_unicode_ci
                OR LOWER(TRIM(`sale_code`)) COLLATE utf8mb4_unicode_ci = LOWER(v_clean_id) COLLATE utf8mb4_unicode_ci
                OR (v_clean_id REGEXP '^[0-9]+$' AND `id` = CAST(v_clean_id AS UNSIGNED))
            )
          LIMIT 1)
    ) INTO v_mm_id;

    IF v_mm_id IS NOT NULL AND v_mm_id > 0 THEN
        CALL `sp_MiddlemanSyncConfirmedPurchasesToInventory`(v_mm_id);
    END IF;

    START TRANSACTION;

    SELECT `id`, `middleman_id`, `sale_code`, `status`, `otp_status`,
           `crop_name`, COALESCE(NULLIF(TRIM(`variety`), ''), 'Standard'),
           `quantity`, COALESCE(NULLIF(TRIM(`unit`), ''), 'Quintal')
      INTO v_ms_id, v_mm_id, v_sale_code, v_status, v_otp_status,
           v_ms_crop, v_ms_var, v_ms_qty, v_ms_unit
      FROM `middleman_sales`
     WHERE `buyer_type` = 'Customer'
       AND (
           TRIM(COALESCE(`buyer_id`, '')) COLLATE utf8mb4_unicode_ci = CAST(p_customer_user_id AS CHAR) COLLATE utf8mb4_unicode_ci
           OR (v_cust_code <> '' AND LOWER(TRIM(COALESCE(`buyer_id`, ''))) COLLATE utf8mb4_unicode_ci = LOWER(v_cust_code) COLLATE utf8mb4_unicode_ci)
           OR (v_cust_mob <> '' AND RIGHT(REGEXP_REPLACE(COALESCE(`buyer_mobile`, ''), '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci = v_cust_mob)
       )
       AND (
           LOWER(TRIM(`sale_code`)) COLLATE utf8mb4_unicode_ci = LOWER(v_clean_id) COLLATE utf8mb4_unicode_ci
           OR (v_clean_id REGEXP '^[0-9]+$' AND `id` = CAST(v_clean_id AS UNSIGNED))
       )
     LIMIT 1
     FOR UPDATE;

    IF v_ms_id IS NOT NULL THEN
        IF LOWER(COALESCE(v_otp_status, '')) IN ('verified', 'confirmed', 'not required', 'bypassed')
           OR LOWER(COALESCE(v_status, '')) IN ('confirmed', 'completed', 'accepted') THEN
            ROLLBACK;
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '409|Order is already accepted or confirmed.';
        END IF;

        IF LOWER(COALESCE(v_otp_status, '')) IN ('rejected', 'cancelled')
           OR LOWER(COALESCE(v_status, '')) IN ('rejected', 'cancelled') THEN
            ROLLBACK;
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '409|Rejected or cancelled order cannot be verified.';
        END IF;

        IF v_ms_qty > 0 AND v_mm_id IS NOT NULL AND v_mm_id > 0 THEN
            CALL `sp_MiddlemanConsumeInventoryForSale`(
                v_mm_id, v_sale_code, 'CUSTOMER_SALE',
                v_ms_crop, v_ms_var, v_ms_qty, v_ms_unit
            );
        END IF;

        UPDATE `middleman_sales`
           SET `status` = 'Accepted',
               `otp_status` = 'Verified',
               `confirmation_date` = v_now,
               `decision_at` = v_now,
               `decision_by_user_id` = p_customer_user_id,
               `updated_at` = v_now
         WHERE `id` = v_ms_id;

        UPDATE `middleman_confirmations`
           SET `otp_status` = 'Verified',
               `confirmation_date` = COALESCE(`confirmation_date`, v_now),
               `updated_at` = v_now
         WHERE LOWER(TRIM(`transaction_id`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_sale_code)) COLLATE utf8mb4_unicode_ci
           AND LOWER(COALESCE(`otp_status`, '')) NOT IN ('verified', 'confirmed', 'rejected', 'cancelled', 'not required', 'bypassed');

        COMMIT;
        SELECT v_ms_id AS Id, v_sale_code AS OrderId, 'Accepted' AS OrderStatus, 'Verified' AS OtpStatus, v_now AS ConfirmedAt;
    ELSE
        SELECT v.`id`, v.`middleman_id`, COALESCE(NULLIF(TRIM(v.`order_code`), ''), v.`sale_code`),
               v.`sale_code`, v.`order_status`, v.`otp_status`
          INTO v_vp_id, v_mm_id, v_vp_order_code, v_vp_sale_code, v_vp_status, v_vp_otp
          FROM `vp_sales` v
         WHERE v.`customer_user_id` = p_customer_user_id
           AND v.`vendor_id` = 0
           AND v.`middleman_id` > 0
           AND LOWER(COALESCE(v.`order_status`, '')) <> 'draft'
           AND (
               LOWER(TRIM(v.`order_code`)) COLLATE utf8mb4_unicode_ci = LOWER(v_clean_id) COLLATE utf8mb4_unicode_ci
               OR LOWER(TRIM(v.`sale_code`)) COLLATE utf8mb4_unicode_ci = LOWER(v_clean_id) COLLATE utf8mb4_unicode_ci
               OR (v_clean_id REGEXP '^[0-9]+$' AND v.`id` = CAST(v_clean_id AS UNSIGNED))
           )
         LIMIT 1
         FOR UPDATE;

        IF v_vp_id IS NULL THEN
            ROLLBACK;
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '404|Middleman order not found.';
        END IF;

        IF LOWER(COALESCE(v_vp_otp, '')) IN ('verified', 'confirmed', 'not required', 'bypassed')
           OR LOWER(COALESCE(v_vp_status, '')) IN ('confirmed', 'completed', 'accepted') THEN
            ROLLBACK;
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '409|Order is already accepted or confirmed.';
        END IF;

        IF LOWER(COALESCE(v_vp_otp, '')) IN ('rejected', 'cancelled')
           OR LOWER(COALESCE(v_vp_status, '')) IN ('rejected', 'cancelled') THEN
            ROLLBACK;
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '409|Rejected or cancelled order cannot be verified.';
        END IF;

        SELECT COUNT(*) INTO v_item_cnt FROM `vp_sale_items` WHERE `sale_id` = v_vp_id AND `quantity` > 0;
        SET v_done = 0;
        OPEN item_cursor;
        item_loop: LOOP
            FETCH item_cursor INTO v_item_id, v_item_prod, v_item_var, v_item_qty, v_item_unit;
            IF v_done = 1 THEN
                LEAVE item_loop;
            END IF;

            SET v_item_txn = IF(v_item_cnt <= 1, LEFT(v_vp_order_code, 50), LEFT(CONCAT(v_vp_order_code, '#', v_item_id), 50));
            CALL `sp_MiddlemanConsumeInventoryForSale`(
                v_mm_id, v_item_txn, 'CUSTOMER_SALE',
                v_item_prod, v_item_var, v_item_qty, v_item_unit
            );
        END LOOP;
        CLOSE item_cursor;

        UPDATE `vp_sales`
           SET `order_status` = 'Accepted',
               `otp_status` = 'Verified',
               `cancel_reason` = NULL,
               `updated_at` = v_now
         WHERE `id` = v_vp_id;

        UPDATE `vp_otp_confirmations`
           SET `otp_status` = 'Verified',
               `confirmed_at` = COALESCE(`confirmed_at`, v_now),
               `updated_at` = v_now
         WHERE `sale_id` = v_vp_id
            OR LOWER(TRIM(`transaction_code`)) COLLATE utf8mb4_unicode_ci IN (
                LOWER(TRIM(v_vp_order_code)) COLLATE utf8mb4_unicode_ci,
                LOWER(TRIM(v_vp_sale_code)) COLLATE utf8mb4_unicode_ci
            );

        UPDATE `middleman_confirmations`
           SET `otp_status` = 'Verified',
               `confirmation_date` = COALESCE(`confirmation_date`, v_now),
               `updated_at` = v_now
         WHERE LOWER(TRIM(`transaction_id`)) COLLATE utf8mb4_unicode_ci IN (
             LOWER(TRIM(v_vp_order_code)) COLLATE utf8mb4_unicode_ci,
             LOWER(TRIM(v_vp_sale_code)) COLLATE utf8mb4_unicode_ci
         )
           AND LOWER(COALESCE(`otp_status`, '')) NOT IN ('verified', 'confirmed', 'rejected', 'cancelled', 'not required', 'bypassed');

        COMMIT;
        SELECT v_vp_id AS Id, v_vp_order_code AS OrderId, 'Accepted' AS OrderStatus, 'Verified' AS OtpStatus, v_now AS ConfirmedAt;
    END IF;
END$$

DROP PROCEDURE IF EXISTS `sp_CustomerRejectMiddlemanOrder`$$
CREATE PROCEDURE `sp_CustomerRejectMiddlemanOrder`(
    IN p_customer_user_id BIGINT,
    IN p_order_identifier VARCHAR(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_reason VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
)
BEGIN
    DECLARE v_clean_id VARCHAR(64) COLLATE utf8mb4_unicode_ci DEFAULT TRIM(COALESCE(p_order_identifier, ''));
    DECLARE v_clean_reason VARCHAR(500) COLLATE utf8mb4_unicode_ci DEFAULT COALESCE(NULLIF(TRIM(COALESCE(p_reason, '')), ''), 'Declined by customer');
    DECLARE v_cust_code VARCHAR(50) COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_cust_mob VARCHAR(20) COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_ms_id BIGINT DEFAULT NULL;
    DECLARE v_mm_id BIGINT DEFAULT NULL;
    DECLARE v_sale_code VARCHAR(50) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_status VARCHAR(50) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_otp_status VARCHAR(50) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_vp_id BIGINT DEFAULT NULL;
    DECLARE v_vp_order_code VARCHAR(50) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_vp_sale_code VARCHAR(50) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_vp_status VARCHAR(30) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_vp_otp VARCHAR(30) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_tx_row_id BIGINT DEFAULT NULL;
    DECLARE v_now DATETIME DEFAULT UTC_TIMESTAMP();

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        RESIGNAL;
    END;

    IF p_customer_user_id IS NULL OR p_customer_user_id <= 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '401|Invalid authenticated customer identity.';
    END IF;
    IF v_clean_id = '' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '400|Order identifier is required.';
    END IF;

    SELECT COALESCE(NULLIF(TRIM(c.`CustomerCode`), ''), ''),
           RIGHT(REGEXP_REPLACE(COALESCE(u.`Mobile`, ''), '[^0-9]', ''), 10)
      INTO v_cust_code, v_cust_mob
      FROM `Users` u
      LEFT JOIN `Customers` c ON c.`UserId` = u.`Id`
     WHERE u.`Id` = p_customer_user_id
     LIMIT 1;

    START TRANSACTION;

    SELECT `id`, `middleman_id`, `sale_code`, `status`, `otp_status`
      INTO v_ms_id, v_mm_id, v_sale_code, v_status, v_otp_status
      FROM `middleman_sales`
     WHERE `buyer_type` = 'Customer'
       AND (
           TRIM(COALESCE(`buyer_id`, '')) COLLATE utf8mb4_unicode_ci = CAST(p_customer_user_id AS CHAR) COLLATE utf8mb4_unicode_ci
           OR (v_cust_code <> '' AND LOWER(TRIM(COALESCE(`buyer_id`, ''))) COLLATE utf8mb4_unicode_ci = LOWER(v_cust_code) COLLATE utf8mb4_unicode_ci)
           OR (v_cust_mob <> '' AND RIGHT(REGEXP_REPLACE(COALESCE(`buyer_mobile`, ''), '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci = v_cust_mob)
       )
       AND (
           LOWER(TRIM(`sale_code`)) COLLATE utf8mb4_unicode_ci = LOWER(v_clean_id) COLLATE utf8mb4_unicode_ci
           OR (v_clean_id REGEXP '^[0-9]+$' AND `id` = CAST(v_clean_id AS UNSIGNED))
       )
     LIMIT 1
     FOR UPDATE;

    IF v_ms_id IS NOT NULL THEN
        IF LOWER(COALESCE(v_otp_status, '')) IN ('verified', 'confirmed', 'rejected', 'cancelled', 'not required', 'bypassed')
           OR LOWER(COALESCE(v_status, '')) IN ('confirmed', 'completed', 'accepted', 'rejected', 'cancelled') THEN
            ROLLBACK;
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '409|Order is already cancelled, rejected, or accepted.';
        END IF;

        UPDATE `middleman_sales`
           SET `status` = 'Rejected',
               `otp_status` = 'Cancelled',
               `rejection_reason` = v_clean_reason,
               `decision_at` = v_now,
               `decision_by_user_id` = p_customer_user_id,
               `notes` = IF(COALESCE(TRIM(`notes`), '') = '', v_clean_reason, CONCAT(`notes`, ' | ', v_clean_reason)),
               `updated_at` = v_now
         WHERE `id` = v_ms_id;

        UPDATE `middleman_confirmations`
           SET `otp_status` = 'Cancelled',
               `notes` = v_clean_reason,
               `updated_at` = v_now
         WHERE LOWER(TRIM(`transaction_id`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_sale_code)) COLLATE utf8mb4_unicode_ci
           AND LOWER(COALESCE(`otp_status`, '')) NOT IN ('verified', 'confirmed', 'rejected', 'cancelled');

        SELECT `id` INTO v_tx_row_id
          FROM `middleman_inventory_transactions`
         WHERE `middleman_id` = v_mm_id
           AND LOWER(TRIM(`transaction_id`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_sale_code)) COLLATE utf8mb4_unicode_ci
           AND `transaction_type` = 'CUSTOMER_SALE'
         LIMIT 1
         FOR UPDATE;

        IF v_tx_row_id IS NOT NULL THEN
            UPDATE `middleman_inventory` mi
            INNER JOIN (
                SELECT `inventory_id`, SUM(`quantity`) AS qty
                  FROM `middleman_inventory_movements`
                 WHERE `inventory_transaction_id` = v_tx_row_id AND `direction` = 'OUT'
                 GROUP BY `inventory_id`
            ) mv ON mv.`inventory_id` = mi.`id`
               SET mi.`available_quantity` = mi.`available_quantity` + mv.qty,
                   mi.`sold_quantity` = GREATEST(0, mi.`sold_quantity` - mv.qty),
                   mi.`status` = CASE
                       WHEN (mi.`available_quantity` + mv.qty) <= 0 THEN 'Exhausted'
                       WHEN (mi.`available_quantity` + mv.qty) <= mi.`minimum_threshold` THEN 'Low Stock'
                       ELSE 'In Stock'
                   END,
                   mi.`updated_at` = v_now;

            DELETE FROM `middleman_inventory_movements` WHERE `inventory_transaction_id` = v_tx_row_id;
            DELETE FROM `middleman_inventory_transactions` WHERE `id` = v_tx_row_id;
        END IF;

        COMMIT;
        SELECT v_ms_id AS Id, v_sale_code AS OrderId, 'Cancelled' AS OtpStatus, v_clean_reason AS RejectionReason;
    ELSE
        SELECT v.`id`, v.`middleman_id`, COALESCE(NULLIF(TRIM(v.`order_code`), ''), v.`sale_code`),
               v.`sale_code`, v.`order_status`, v.`otp_status`
          INTO v_vp_id, v_mm_id, v_vp_order_code, v_vp_sale_code, v_vp_status, v_vp_otp
          FROM `vp_sales` v
         WHERE v.`customer_user_id` = p_customer_user_id
           AND v.`vendor_id` = 0
           AND v.`middleman_id` > 0
           AND LOWER(COALESCE(v.`order_status`, '')) <> 'draft'
           AND (
               LOWER(TRIM(v.`order_code`)) COLLATE utf8mb4_unicode_ci = LOWER(v_clean_id) COLLATE utf8mb4_unicode_ci
               OR LOWER(TRIM(v.`sale_code`)) COLLATE utf8mb4_unicode_ci = LOWER(v_clean_id) COLLATE utf8mb4_unicode_ci
               OR (v_clean_id REGEXP '^[0-9]+$' AND v.`id` = CAST(v_clean_id AS UNSIGNED))
           )
         LIMIT 1
         FOR UPDATE;

        IF v_vp_id IS NULL THEN
            ROLLBACK;
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '404|Middleman order not found.';
        END IF;

        IF LOWER(COALESCE(v_vp_otp, '')) IN ('verified', 'confirmed', 'rejected', 'cancelled', 'not required', 'bypassed')
           OR LOWER(COALESCE(v_vp_status, '')) IN ('confirmed', 'completed', 'accepted', 'rejected', 'cancelled') THEN
            ROLLBACK;
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '409|Order is already cancelled, rejected, or accepted.';
        END IF;

        UPDATE `vp_sales`
           SET `order_status` = 'Rejected',
               `otp_status` = 'Cancelled',
               `cancel_reason` = v_clean_reason,
               `updated_at` = v_now
         WHERE `id` = v_vp_id;

        UPDATE `vp_otp_confirmations`
           SET `otp_status` = 'Cancelled',
               `updated_at` = v_now
         WHERE `sale_id` = v_vp_id
            OR LOWER(TRIM(`transaction_code`)) COLLATE utf8mb4_unicode_ci IN (
                LOWER(TRIM(v_vp_order_code)) COLLATE utf8mb4_unicode_ci,
                LOWER(TRIM(v_vp_sale_code)) COLLATE utf8mb4_unicode_ci
            );

        UPDATE `middleman_confirmations`
           SET `otp_status` = 'Cancelled',
               `notes` = v_clean_reason,
               `updated_at` = v_now
         WHERE LOWER(TRIM(`transaction_id`)) COLLATE utf8mb4_unicode_ci IN (
             LOWER(TRIM(v_vp_order_code)) COLLATE utf8mb4_unicode_ci,
             LOWER(TRIM(v_vp_sale_code)) COLLATE utf8mb4_unicode_ci
         )
           AND LOWER(COALESCE(`otp_status`, '')) NOT IN ('verified', 'confirmed', 'rejected', 'cancelled');

        COMMIT;
        SELECT v_vp_id AS Id, v_vp_order_code AS OrderId, 'Cancelled' AS OtpStatus, v_clean_reason AS RejectionReason;
    END IF;
END$$

-- ----------------------------------------------------------------------------
-- 6. Vendor Purchase Details SP: include OrderStatus, RejectionReason, DecisionAt
-- ----------------------------------------------------------------------------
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
-- 7. Farmer Sell OTP Verify: sync middleman_purchases/confirmations & avoid duplicate sales
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_FarmerSellVerifyOtpAndDeductStock`$$
CREATE PROCEDURE `sp_FarmerSellVerifyOtpAndDeductStock`(
    IN p_sale_id BIGINT,
    IN p_farmer_id BIGINT,
    IN p_otp_code VARCHAR(10) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
)
BEGIN
    DECLARE v_status VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_otp_status VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_otp_code VARCHAR(10) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_otp_expires_at DATETIME;
    DECLARE v_crop_id BIGINT;
    DECLARE v_quantity DECIMAL(12, 2);
    DECLARE v_crop_stock DECIMAL(12, 2);
    DECLARE v_new_avail DECIMAL(12, 2);
    DECLARE v_now DATETIME;
    DECLARE v_sale_code VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_crop_name VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_crop_variety VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_quality_grade VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_buyer_category VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_buyer_name VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_buyer_mobile VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_unit VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_price_per_unit DECIMAL(12, 2);
    DECLARE v_total_amount DECIMAL(14, 2);
    DECLARE v_pickup_location VARCHAR(255) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_expected_pickup_date DATETIME;
    DECLARE v_notes TEXT CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        RESIGNAL;
    END;

    SET v_now = UTC_TIMESTAMP();

    START TRANSACTION;

    SELECT
        status, otp_status, otp_code, otp_expires_at, crop_id, selling_quantity,
        sale_code, crop_name, crop_variety, quality_grade, buyer_category, buyer_name,
        buyer_mobile, unit, price_per_unit, total_amount, pickup_location, expected_pickup_date, notes
    INTO
        v_status, v_otp_status, v_otp_code, v_otp_expires_at, v_crop_id, v_quantity,
        v_sale_code, v_crop_name, v_crop_variety, v_quality_grade, v_buyer_category, v_buyer_name,
        v_buyer_mobile, v_unit, v_price_per_unit, v_total_amount, v_pickup_location, v_expected_pickup_date, v_notes
    FROM `farmer_sell_products`
    WHERE `id` = p_sale_id AND `farmer_id` = p_farmer_id AND `is_active` = 1
    FOR UPDATE;

    IF v_status IS NULL THEN
        ROLLBACK;
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Sell order not found.';
    END IF;

    IF LOWER(COALESCE(v_status, '')) IN ('rejected', 'cancelled') OR LOWER(COALESCE(v_otp_status, '')) IN ('rejected', 'cancelled') THEN
        ROLLBACK;
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Rejected or cancelled order cannot be verified.';
    END IF;

    IF LOWER(COALESCE(v_status, '')) IN ('accepted', 'confirmed', 'processing', 'packed', 'shipped', 'delivered', 'completed')
       OR LOWER(COALESCE(v_otp_status, '')) IN ('verified', 'confirmed', 'not required', 'bypassed') THEN
        ROLLBACK;
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Order has already been accepted or finalized.';
    END IF;

    IF v_otp_expires_at IS NOT NULL AND v_otp_expires_at < v_now THEN
        ROLLBACK;
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'OTP has expired. Please request a new OTP.';
    END IF;

    IF TRIM(COALESCE(v_otp_code, '')) <> TRIM(COALESCE(p_otp_code, '')) THEN
        ROLLBACK;
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Invalid OTP code entered. Please check and try again.';
    END IF;

    SELECT `available_quantity` INTO v_crop_stock
    FROM `farmer_crops`
    WHERE `id` = v_crop_id AND `farmer_id` = p_farmer_id
    FOR UPDATE;

    IF v_crop_stock IS NULL OR v_crop_stock < v_quantity THEN
        ROLLBACK;
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Insufficient crop stock to fulfill this order.';
    END IF;

    SET v_new_avail = v_crop_stock - v_quantity;

    UPDATE `farmer_crops`
    SET `available_quantity` = v_new_avail,
        `sold_quantity` = `sold_quantity` + v_quantity,
        `status` = CASE
            WHEN v_new_avail <= 0 THEN 'Out of Stock'
            WHEN v_new_avail <= 50 THEN 'Low Stock'
            ELSE 'Ready to Sell'
        END,
        `updated_at` = v_now
    WHERE `id` = v_crop_id AND `farmer_id` = p_farmer_id;

    UPDATE `farmer_sell_products`
    SET `status` = 'Accepted',
        `otp_status` = 'Verified',
        `otp_code` = NULL,
        `confirmed_at` = v_now,
        `updated_at` = v_now
    WHERE `id` = p_sale_id AND `farmer_id` = p_farmer_id;

    IF NOT EXISTS (
        SELECT 1 FROM `farmer_my_sales`
        WHERE (`sell_product_id` = p_sale_id OR LOWER(TRIM(`sale_code`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_sale_code)) COLLATE utf8mb4_unicode_ci)
          AND `farmer_id` = p_farmer_id
          AND `is_active` = 1
    ) THEN
        INSERT INTO `farmer_my_sales` (
            `sell_product_id`, `sale_code`, `farmer_id`, `crop_id`, `crop_name`, `crop_variety`,
            `quality_grade`, `buyer_category`, `buyer_name`, `buyer_mobile`, `quantity_dispatched`,
            `unit`, `selling_rate`, `total_revenue`, `status`, `payment_status`, `delivery_status`,
            `pickup_location`, `expected_payment_date`, `confirmed_at`, `notes`, `is_active`,
            `created_at`, `updated_at`
        ) VALUES (
            p_sale_id, v_sale_code, p_farmer_id, v_crop_id, v_crop_name, v_crop_variety,
            v_quality_grade, v_buyer_category, v_buyer_name, v_buyer_mobile, v_quantity,
            v_unit, v_price_per_unit, v_total_amount, 'Accepted', 'Pending', 'Scheduled',
            v_pickup_location, v_expected_pickup_date, v_now, v_notes, 1,
            v_now, v_now
        );
    END IF;

    IF LOWER(COALESCE(v_buyer_category, '')) = 'middleman' AND v_sale_code IS NOT NULL THEN
        UPDATE `middleman_confirmations`
           SET `otp_status` = 'Verified',
               `confirmation_date` = v_now,
               `updated_at` = v_now
         WHERE LOWER(TRIM(`transaction_id`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_sale_code)) COLLATE utf8mb4_unicode_ci
           AND LOWER(COALESCE(`otp_status`, '')) NOT IN ('confirmed', 'verified', 'rejected', 'cancelled', 'not required', 'bypassed');

        UPDATE `middleman_purchases`
           SET `status` = 'Accepted',
               `otp_status` = 'Verified',
               `confirmation_date` = v_now,
               `updated_at` = v_now
         WHERE LOWER(TRIM(`purchase_code`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_sale_code)) COLLATE utf8mb4_unicode_ci
           AND LOWER(COALESCE(`status`, '')) NOT IN ('rejected', 'cancelled', 'completed');
    ELSEIF LOWER(COALESCE(v_buyer_category, '')) = 'vendor' AND v_sale_code IS NOT NULL THEN
        -- FV-5: Sync Farmer-to-Vendor OTP verification & mirror direct sales into Vendor Portal
        UPDATE `vp_otp_confirmations`
           SET `otp_status` = 'Verified', `confirmed_at` = v_now, `updated_at` = v_now
         WHERE LOWER(TRIM(`transaction_code`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_sale_code)) COLLATE utf8mb4_unicode_ci
           AND LOWER(COALESCE(`otp_status`, '')) NOT IN ('verified', 'confirmed', 'rejected', 'cancelled');

        UPDATE `vendor_farmer_otp_logs`
           SET `Status` = 'Verified', `VerifiedAt` = v_now
         WHERE `ActionDetails` LIKE CONCAT('%', v_sale_code, '%')
           AND LOWER(COALESCE(`Status`, '')) NOT IN ('verified', 'confirmed', 'rejected', 'cancelled');

        UPDATE `vendor_farmer_purchases`
           SET `OrderStatus` = 'Accepted', `DecisionAt` = COALESCE(`DecisionAt`, v_now)
         WHERE LOWER(TRIM(`PurchaseCode`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_sale_code)) COLLATE utf8mb4_unicode_ci;

        -- Mirror Farmer-initiated direct sale into Vendor Portal if no purchase record exists yet
        BEGIN
            DECLARE v_portal_vid BIGINT DEFAULT NULL;
            DECLARE v_vf_id BIGINT DEFAULT NULL;
            DECLARE v_f_code VARCHAR(50) DEFAULT NULL;
            DECLARE v_f_name VARCHAR(200) DEFAULT 'Farmer';
            DECLARE v_f_mob VARCHAR(20) DEFAULT '';

            SELECT v.`Id` INTO v_portal_vid
              FROM `Vendors` v
              LEFT JOIN `Users` u ON u.`Id` = v.`UserId`
              LEFT JOIN `vendor_profiles` vp ON vp.`vendor_id` = v.`Id`
             WHERE (v_buyer_mobile IS NOT NULL AND TRIM(v_buyer_mobile) <> ''
                    AND (RIGHT(REGEXP_REPLACE(COALESCE(u.`Mobile`, ''), '[^0-9]', ''), 10) = RIGHT(REGEXP_REPLACE(v_buyer_mobile, '[^0-9]', ''), 10)
                         OR RIGHT(REGEXP_REPLACE(COALESCE(vp.`mobile`, ''), '[^0-9]', ''), 10) = RIGHT(REGEXP_REPLACE(v_buyer_mobile, '[^0-9]', ''), 10)))
                OR (v_buyer_name IS NOT NULL AND TRIM(v_buyer_name) <> ''
                    AND (LOWER(TRIM(COALESCE(vp.`business_name`, ''))) = LOWER(TRIM(v_buyer_name))
                         OR LOWER(TRIM(COALESCE(u.`FullName`, ''))) = LOWER(TRIM(v_buyer_name))))
             LIMIT 1;

            IF v_portal_vid IS NOT NULL AND NOT EXISTS (
                SELECT 1 FROM `vendor_farmer_purchases`
                 WHERE LOWER(TRIM(`PurchaseCode`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_sale_code)) COLLATE utf8mb4_unicode_ci
            ) THEN
                SELECT COALESCE(NULLIF(TRIM(f.`FarmerCode`), ''), CONCAT('FAR-', LPAD(f.`Id`, 4, '0'))),
                       COALESCE(NULLIF(TRIM(u.`FullName`), ''), 'Farmer'),
                       COALESCE(NULLIF(TRIM(u.`Mobile`), ''), '')
                  INTO v_f_code, v_f_name, v_f_mob
                  FROM `Farmers` f
                  LEFT JOIN `Users` u ON u.`Id` = f.`UserId`
                 WHERE f.`Id` = p_farmer_id
                 LIMIT 1;

                SELECT `Id` INTO v_vf_id
                  FROM `vendor_farmers`
                 WHERE `VendorId` = v_portal_vid
                   AND (`FarmerCode` = v_f_code OR (v_f_mob <> '' AND RIGHT(REGEXP_REPLACE(COALESCE(`MobileNumber`, ''), '[^0-9]', ''), 10) = RIGHT(REGEXP_REPLACE(v_f_mob, '[^0-9]', ''), 10)))
                 LIMIT 1;

                IF v_vf_id IS NULL THEN
                    INSERT INTO `vendor_farmers` (`VendorId`, `FarmerCode`, `FullName`, `MobileNumber`, `Village`, `District`, `State`, `Status`, `RegisteredAt`, `CreatedAt`, `UpdatedAt`)
                    VALUES (v_portal_vid, COALESCE(v_f_code, CONCAT('FAR-', LPAD(p_farmer_id, 4, '0'))), v_f_name, v_f_mob, '', '', 'Andhra Pradesh', 'Active', v_now, v_now, v_now);
                    SET v_vf_id = LAST_INSERT_ID();
                END IF;

                INSERT INTO `vendor_farmer_purchases`
                  (`FarmerId`, `PurchaseCode`, `BillNumber`, `CropName`, `CropVariety`, `Quantity`, `Unit`, `RatePerUnit`, `TotalAmount`, `DueAmount`, `PaymentStatus`, `OrderStatus`, `DecisionAt`, `PurchaseDate`, `CreatedAt`)
                VALUES
                  (v_vf_id, v_sale_code, v_sale_code, v_crop_name, COALESCE(v_crop_variety, 'Standard'), v_quantity, COALESCE(v_unit, 'Quintal'), v_price_per_unit, v_total_amount, v_total_amount, 'Pending', 'Accepted', v_now, v_now, v_now);

                INSERT INTO `vendor_raw_material_stocks`
                  (`VendorId`, `StockCode`, `PurchaseId`, `CropName`, `CropVariety`, `SupplierType`, `SupplierName`, `Quantity`, `AvailableQuantity`, `Unit`, `RatePerUnit`, `TotalValue`, `QualityGrade`, `Status`, `PurchaseDate`, `CreatedAt`, `UpdatedAt`)
                VALUES
                  (v_portal_vid, CONCAT('RMS-', DATE_FORMAT(v_now, '%Y%m%d%H%i%s')), v_sale_code, v_crop_name, COALESCE(v_crop_variety, 'Standard'), 'Farmer', v_f_name, v_quantity, v_quantity, COALESCE(v_unit, 'Quintal'), v_price_per_unit, v_total_amount, COALESCE(v_quality_grade, 'Grade A'), 'In Stock', v_now, v_now, v_now);

                INSERT INTO `vp_ledger_entries`
                  (`vendor_id`, `transaction_code`, `entry_date`, `description`, `party_name`, `party_code`, `party_category`, `ledger_category`, `debit`, `credit`, `expected_payment_date`, `status`, `settled_amount`, `created_at`, `updated_at`)
                VALUES
                  (v_portal_vid, v_sale_code, v_now, CONCAT('Farmer Direct Sale - ', v_crop_name, ' (', v_quantity, ' ', COALESCE(v_unit, 'Quintal'), ')'), v_f_name, v_f_code, 'Farmer', 'Purchase', 0.00, v_total_amount, DATE(v_now), 'Unpaid', 0.00, v_now, v_now);
                UPDATE `vp_ledger_entries` SET `voucher_code` = CONCAT('VCH-', LPAD(`id`, 4, '0'))
                 WHERE `voucher_code` IS NULL AND `vendor_id` = v_portal_vid AND `transaction_code` = v_sale_code;

                INSERT INTO `vp_notifications` (`vendor_id`, `title`, `description`, `category`, `priority`, `reference_code`, `module_link`, `is_read`, `created_at`)
                VALUES (v_portal_vid, CONCAT('Farmer Direct Sale Confirmed - ', v_sale_code),
                        CONCAT(v_f_name, ' confirmed direct sale ', v_sale_code, ' (', v_quantity, ' ', COALESCE(v_unit, 'Quintal'), ' ', v_crop_name, ').'),
                        'Purchase', 'High', v_sale_code, '/vendor/purchases', 0, v_now);
            END IF;
        END;
    END IF;

    COMMIT;

    SELECT
        fsp.`id`,
        fsp.`sale_code` AS SaleCode,
        fsp.`farmer_id` AS FarmerId,
        fsp.`crop_id` AS CropId,
        fsp.`buyer_category` AS BuyerCategory,
        fsp.`buyer_name` AS BuyerName,
        fsp.`buyer_mobile` AS BuyerMobile,
        fsp.`crop_name` AS CropName,
        fsp.`crop_variety` AS CropVariety,
        fsp.`quality_grade` AS QualityGrade,
        fsp.`selling_quantity` AS SellingQuantity,
        fsp.`unit` AS Unit,
        fsp.`price_per_unit` AS PricePerUnit,
        fsp.`total_amount` AS TotalAmount,
        fsp.`pickup_location` AS PickupLocation,
        fsp.`expected_pickup_date` AS ExpectedPickupDate,
        fsp.`notes` AS Notes,
        fsp.`status` AS Status,
        fsp.`otp_code` AS OtpCode,
        fsp.`otp_status` AS OtpStatus,
        fsp.`otp_expires_at` AS OtpExpiresAt,
        fsp.`confirmed_at` AS ConfirmedAt,
        fsp.`created_at` AS CreatedAt
    FROM `farmer_sell_products` fsp
    WHERE fsp.`id` = p_sale_id;
END$$

-- ----------------------------------------------------------------------------
-- 8. Vendor Order Accept & Reject: two-way accept / independent reject
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_vp_order_accept`$$
CREATE PROCEDURE `sp_vp_order_accept`(IN p_vendor BIGINT, IN p_id BIGINT)
BEGIN
  DECLARE v_cur VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL;
  DECLARE v_order_code VARCHAR(40) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
  DECLARE v_sale_code VARCHAR(40) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
  DECLARE v_cust VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
  DECLARE v_cust_code VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
  DECLARE v_total DECIMAL(18,2) DEFAULT 0.00;
  DECLARE v_exp_pay DATE;
  DECLARE v_qty DECIMAL(18,3) DEFAULT 0;
  DECLARE v_unit VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
  DECLARE v_product VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
  DECLARE v_desc VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
  DECLARE v_voucher_id BIGINT DEFAULT NULL;
  DECLARE v_now DATETIME(6) DEFAULT UTC_TIMESTAMP(6);
  DECLARE v_msg VARCHAR(255) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
  DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; RESIGNAL; END;

  START TRANSACTION;

  SELECT order_status, order_code, sale_code, customer_name, customer_code, total_amount, expected_payment_date
    INTO v_cur, v_order_code, v_sale_code, v_cust, v_cust_code, v_total, v_exp_pay
    FROM vp_sales
   WHERE id = p_id AND vendor_id = p_vendor AND order_status <> 'Draft'
   FOR UPDATE;

  IF v_cur IS NULL THEN
    ROLLBACK;
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '404|Order not found.';
  END IF;

  IF v_cur NOT IN ('New', 'Confirmed') THEN
    ROLLBACK;
    SET v_msg = CONCAT('409|Only pending orders can be accepted. This order is ', v_cur, '.');
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = v_msg;
  END IF;

  UPDATE `vp_sales`
     SET `order_status` = 'Processing',
         `otp_status` = IF(LOWER(COALESCE(`otp_status`, '')) IN ('verified', 'confirmed'), 'Verified', 'Not Required'),
         `updated_at` = v_now
   WHERE `id` = p_id AND `vendor_id` = p_vendor;

  UPDATE `vp_otp_confirmations`
     SET `otp_status` = IF(LOWER(COALESCE(`otp_status`, '')) IN ('verified', 'confirmed'), 'Verified', 'Not Required'),
         `confirmed_at` = COALESCE(`confirmed_at`, v_now),
         `updated_at` = v_now
   WHERE `vendor_id` = p_vendor
     AND (
         `sale_id` = p_id
         OR (v_sale_code IS NOT NULL AND LOWER(TRIM(`transaction_code`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_sale_code)) COLLATE utf8mb4_unicode_ci)
         OR (v_order_code IS NOT NULL AND LOWER(TRIM(`transaction_code`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_order_code)) COLLATE utf8mb4_unicode_ci)
     )
     AND LOWER(COALESCE(`otp_status`, '')) NOT IN ('verified', 'confirmed', 'rejected', 'cancelled', 'not required', 'bypassed');

  UPDATE `vendor_customer_orders` o
  INNER JOIN `vendor_customers` c ON c.`Id` = o.`CustomerId`
     SET o.`OrderStatus` = 'Processing'
   WHERE c.`VendorId` = p_vendor
     AND (o.`OrderCode` = v_order_code OR o.`OrderCode` = v_sale_code);

  SELECT `id` INTO v_voucher_id FROM `vp_ledger_entries`
   WHERE `vendor_id` = p_vendor AND `sale_id` = p_id AND `ledger_category` = 'Sale' AND `status` <> 'Cancelled'
   LIMIT 1;

  IF v_voucher_id IS NULL THEN
    SELECT COALESCE(SUM(`quantity`), 0), MIN(`unit`), MIN(`product_name`)
      INTO v_qty, v_unit, v_product
      FROM `vp_sale_items` WHERE `sale_id` = p_id;
    SET v_desc = CONCAT('Confirmed sale of ', fn_vp_num(v_qty), ' ', COALESCE(v_unit, ''), ' ', COALESCE(v_product, ''), ' to ', v_cust);

    INSERT INTO `vp_ledger_entries`
      (`vendor_id`, `transaction_code`, `entry_date`, `description`, `party_name`, `party_code`, `party_category`, `ledger_category`,
       `debit`, `credit`, `expected_payment_date`, `status`, `settled_amount`, `sale_id`)
    VALUES (p_vendor, COALESCE(NULLIF(TRIM(v_sale_code), ''), v_order_code), v_now, v_desc, v_cust, v_cust_code, 'Customer', 'Sale',
            v_total, 0, v_exp_pay, 'Unpaid', 0, p_id);
    SET v_voucher_id = LAST_INSERT_ID();
    UPDATE `vp_ledger_entries` SET `voucher_code` = CONCAT('VCH-', LPAD(v_voucher_id, 4, '0')) WHERE `id` = v_voucher_id;
  END IF;

  INSERT INTO `vp_notifications` (`vendor_id`, `title`, `description`, `category`, `priority`, `reference_code`, `module_link`)
  VALUES (p_vendor, CONCAT('Order Processing - ', v_order_code),
          CONCAT('Order ', v_order_code, ' for ', v_cust, ' was accepted by the vendor.'),
          'Order Update', 'Low', v_order_code, '/vendor/orders');

  COMMIT;
  CALL `sp_vp_sale_get`(p_vendor, p_id, 'orders');
END$$

DROP PROCEDURE IF EXISTS `sp_vp_order_reject`$$
CREATE PROCEDURE `sp_vp_order_reject`(
  IN p_vendor BIGINT,
  IN p_id BIGINT,
  IN p_reason VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
)
BEGIN
  DECLARE v_cur VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL;
  DECLARE v_received DECIMAL(18,2) DEFAULT 0.00;
  DECLARE v_order_code VARCHAR(40) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
  DECLARE v_sale_code VARCHAR(40) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
  DECLARE v_cust VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
  DECLARE v_reason VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
  DECLARE v_msg VARCHAR(255) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
  DECLARE v_now DATETIME(6) DEFAULT UTC_TIMESTAMP(6);
  DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; RESIGNAL; END;

  SET v_reason = NULLIF(TRIM(p_reason), '');
  IF v_reason IS NULL THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '400|A rejection reason is required.';
  END IF;

  START TRANSACTION;
  SELECT `order_status`, `amount_received`, `order_code`, `sale_code`, `customer_name`
    INTO v_cur, v_received, v_order_code, v_sale_code, v_cust
    FROM `vp_sales`
   WHERE `id` = p_id AND `vendor_id` = p_vendor AND `order_status` <> 'Draft'
   FOR UPDATE;

  IF v_cur IS NULL THEN
    ROLLBACK;
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '404|Order not found.';
  END IF;
  IF v_cur NOT IN ('New', 'Confirmed') THEN
    ROLLBACK;
    SET v_msg = CONCAT('409|Only pending orders can be rejected. This order is ', v_cur, '.');
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = v_msg;
  END IF;
  IF v_received > 0 THEN
    ROLLBACK;
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '409|Payments are already recorded against this order and it cannot be rejected.';
  END IF;

  UPDATE `vp_finished_product_batches` b
    JOIN (
      SELECT `finished_batch_id`, SUM(`quantity`) AS qty
      FROM `vp_sale_items`
      WHERE `sale_id` = p_id AND COALESCE(`processing_batch_ref`, '') <> 'CUSTOMER-ORDER'
      GROUP BY `finished_batch_id`
    ) i ON i.`finished_batch_id` = b.`id`
     SET b.`quantity_available` = b.`quantity_available` + i.qty,
         b.`updated_at` = v_now
   WHERE b.`vendor_id` = p_vendor;

  BEGIN
    DECLARE v_done INT DEFAULT 0;
    DECLARE v_item_ref BIGINT;
    DECLARE v_source VARCHAR(40) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_pname VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_pqty DECIMAL(18,3);
    DECLARE v_punit VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_fp_id BIGINT DEFAULT NULL;
    DECLARE v_fp_avail DECIMAL(18,3) DEFAULT 0;
    DECLARE v_fmov_id BIGINT;
    DECLARE cur CURSOR FOR
      SELECT `finished_batch_id`, COALESCE(`processing_batch_ref`, ''), `product_name`, `quantity`, `unit`
        FROM `vp_sale_items` WHERE `sale_id` = p_id ORDER BY `id`;
    DECLARE CONTINUE HANDLER FOR NOT FOUND SET v_done = 1;
    OPEN cur;
    restore_loop: LOOP
      FETCH cur INTO v_item_ref, v_source, v_pname, v_pqty, v_punit;
      IF v_done = 1 THEN LEAVE restore_loop; END IF;
      SET v_fp_id = NULL;
      IF v_source = 'CUSTOMER-ORDER' THEN
        SELECT `Id`, `AvailableQuantity` INTO v_fp_id, v_fp_avail
          FROM `vendor_finished_products`
         WHERE `VendorId` = p_vendor AND `Id` = v_item_ref
         LIMIT 1 FOR UPDATE;
      ELSE
        SELECT `Id`, `AvailableQuantity` INTO v_fp_id, v_fp_avail
          FROM `vendor_finished_products`
         WHERE `VendorId` = p_vendor AND LOWER(TRIM(`ProductName`)) = LOWER(TRIM(v_pname))
         LIMIT 1 FOR UPDATE;
      END IF;
      SET v_done = 0;

      IF v_fp_id IS NOT NULL THEN
        SET v_fp_avail = v_fp_avail + v_pqty;
        UPDATE `vendor_finished_products`
           SET `AvailableQuantity` = v_fp_avail,
               `SoldQuantity` = GREATEST(0, `SoldQuantity` - v_pqty),
               `UpdatedAt` = v_now
         WHERE `Id` = v_fp_id;
        INSERT INTO `vendor_finished_product_movements`
          (`FinishedProductId`, `MovementCode`, `MovementType`, `ReferenceId`, `QuantityChange`, `Unit`, `BalanceAfter`, `MovementDate`, `Remarks`, `CreatedAt`)
        VALUES
          (v_fp_id, CONCAT('TMP-FMOV-', v_fp_id), 'Order Cancellation Restoration', v_order_code, v_pqty, COALESCE(v_punit, 'Quintal'),
           v_fp_avail, v_now, CONCAT('Stock restored on rejection of ', v_order_code), v_now);
        SET v_fmov_id = LAST_INSERT_ID();
        UPDATE `vendor_finished_product_movements` SET `MovementCode` = CONCAT('FMOV-', LPAD(v_fmov_id, 4, '0')) WHERE `Id` = v_fmov_id;
      END IF;
    END LOOP;
    CLOSE cur;
  END;

  UPDATE `vp_ledger_entries`
     SET `status` = 'Cancelled', `updated_at` = v_now
   WHERE `vendor_id` = p_vendor AND `sale_id` = p_id;

  UPDATE `vp_otp_confirmations`
     SET `otp_status` = 'Cancelled',
         `updated_at` = v_now
   WHERE `vendor_id` = p_vendor
     AND (
         `sale_id` = p_id
         OR (v_sale_code IS NOT NULL AND LOWER(TRIM(`transaction_code`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_sale_code)) COLLATE utf8mb4_unicode_ci)
         OR (v_order_code IS NOT NULL AND LOWER(TRIM(`transaction_code`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_order_code)) COLLATE utf8mb4_unicode_ci)
     )
     AND LOWER(COALESCE(`otp_status`, '')) NOT IN ('verified', 'confirmed', 'rejected', 'cancelled', 'not required', 'bypassed');

  UPDATE `vp_sales`
     SET `otp_status` = IF(LOWER(COALESCE(`otp_status`, '')) IN ('verified', 'confirmed'), `otp_status`, 'Cancelled'),
         `order_status` = 'Cancelled',
         `cancel_reason` = v_reason,
         `updated_at` = v_now
   WHERE `id` = p_id;

  UPDATE `vendor_customer_orders` o
  INNER JOIN `vendor_customers` c ON c.`Id` = o.`CustomerId`
     SET o.`OrderStatus` = 'Cancelled', o.`DueAmount` = 0
   WHERE c.`VendorId` = p_vendor AND (o.`OrderCode` = v_order_code OR o.`OrderCode` = v_sale_code);

  INSERT INTO `vp_notifications` (`vendor_id`, `title`, `description`, `category`, `priority`, `reference_code`, `module_link`)
  VALUES (p_vendor, CONCAT('Order Cancelled - ', v_order_code),
          LEFT(CONCAT('Order ', v_order_code, ' for ', v_cust, ' was rejected: ', v_reason), 500),
          'Order Update', 'Medium', v_order_code, '/vendor/orders');

  COMMIT;
  CALL `sp_vp_sale_get`(p_vendor, p_id, 'orders');
END$$

DROP PROCEDURE IF EXISTS `sp_vp_customer_order_reject`$$
CREATE PROCEDURE `sp_vp_customer_order_reject`(
  IN p_customer BIGINT,
  IN p_sale BIGINT,
  IN p_reason VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
)
BEGIN
  DECLARE v_vendor BIGINT DEFAULT NULL;
  DECLARE v_status VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL;
  DECLARE v_otp_status VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL;
  DECLARE v_order_code VARCHAR(40) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
  DECLARE v_cust VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
  DECLARE v_msg VARCHAR(255) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;

  SELECT `vendor_id`, `order_status`, `otp_status`, `order_code`, `customer_name`
    INTO v_vendor, v_status, v_otp_status, v_order_code, v_cust
    FROM `vp_sales`
   WHERE `id` = p_sale
     AND (`customer_user_id` = p_customer OR `customer_code` = CONCAT('CUST-2026-', LPAD(p_customer, 4, '0')));

  IF v_vendor IS NULL THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '404|Order not found.';
  END IF;

  IF LOWER(COALESCE(v_otp_status, '')) IN ('verified', 'confirmed', 'not required', 'bypassed')
     OR LOWER(COALESCE(v_status, '')) NOT IN ('new', 'confirmed') THEN
    SET v_msg = CONCAT('409|Order cannot be rejected in its current state (', COALESCE(v_status, 'Unknown'), ').');
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = v_msg;
  END IF;

  CALL `sp_vp_order_reject`(v_vendor, p_sale, p_reason);

  UPDATE `vp_notifications`
     SET `description` = LEFT(CONCAT(v_cust, ' declined order ', v_order_code, ': ', TRIM(p_reason)), 500)
   WHERE `vendor_id` = v_vendor AND `reference_code` = v_order_code AND `title` = CONCAT('Order Cancelled - ', v_order_code);
END$$

-- ----------------------------------------------------------------------------
-- 9. Inventory Triggers: include 'accepted' alongside 'confirmed', 'completed'
-- ----------------------------------------------------------------------------
DROP TRIGGER IF EXISTS `trg_farmer_my_sales_inventory_ai`$$
CREATE TRIGGER `trg_farmer_my_sales_inventory_ai` AFTER INSERT ON `farmer_my_sales` FOR EACH ROW
BEGIN
    DECLARE v_middleman_id BIGINT DEFAULT NULL;
    DECLARE v_farmer_id VARCHAR(50);
    DECLARE v_farmer_name VARCHAR(150);
    IF LOWER(COALESCE(NEW.`buyer_category`, '')) = 'middleman'
       AND LOWER(COALESCE(NEW.`status`, '')) IN ('confirmed', 'completed', 'accepted')
       AND NEW.`is_active` = 1
       AND LENGTH(RIGHT(REGEXP_REPLACE(COALESCE(NEW.`buyer_mobile`, ''), '[^0-9]', ''), 10)) = 10 THEN
        SET v_middleman_id = (
            SELECT mm_user.`Id`
            FROM `Users` mm_user
            LEFT JOIN `MiddlemanProfiles` mp ON mp.`UserId` = mm_user.`Id`
            WHERE (mm_user.`Role` = 2 OR LOWER(CAST(mm_user.`Role` AS CHAR) COLLATE utf8mb4_unicode_ci) = 'middleman')
              AND (
                  RIGHT(REGEXP_REPLACE(COALESCE(mp.`Mobile`, ''), '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci =
                      RIGHT(REGEXP_REPLACE(COALESCE(NEW.`buyer_mobile`, ''), '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci
                  OR RIGHT(REGEXP_REPLACE(COALESCE(mm_user.`Mobile`, ''), '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci =
                      RIGHT(REGEXP_REPLACE(COALESCE(NEW.`buyer_mobile`, ''), '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci
              )
            ORDER BY mm_user.`Id`
            LIMIT 1
        );

        IF v_middleman_id IS NOT NULL THEN
            SET v_farmer_id = COALESCE(
                (SELECT f.`FarmerCode` COLLATE utf8mb4_unicode_ci FROM `Farmers` f WHERE f.`Id` = NEW.`farmer_id` LIMIT 1),
                CAST(NEW.`farmer_id` AS CHAR) COLLATE utf8mb4_unicode_ci
            );
            SET v_farmer_name = COALESCE(
                (SELECT COALESCE(NULLIF(u.`FullName` COLLATE utf8mb4_unicode_ci, ''), NULLIF(f.`FarmName` COLLATE utf8mb4_unicode_ci, ''))
                 FROM `Farmers` f
                 LEFT JOIN `Users` u ON u.`Id` = f.`UserId`
                 WHERE f.`Id` = NEW.`farmer_id`
                 LIMIT 1),
                'Farmer'
            );

            CALL `sp_MiddlemanRecordPurchaseStock`(
                v_middleman_id, NEW.`sale_code`, v_farmer_id, v_farmer_name,
                NEW.`crop_name`, NEW.`crop_variety`, NEW.`quality_grade`,
                NEW.`quantity_dispatched`, NEW.`unit`, NEW.`selling_rate`,
                NEW.`confirmed_at`, NEW.`pickup_location`
            );
        END IF;
    END IF;
END$$

DROP TRIGGER IF EXISTS `trg_farmer_sell_products_inventory_au`$$
CREATE TRIGGER `trg_farmer_sell_products_inventory_au` AFTER UPDATE ON `farmer_sell_products` FOR EACH ROW
BEGIN
    DECLARE v_middleman_id BIGINT DEFAULT NULL;
    DECLARE v_farmer_id VARCHAR(50);
    DECLARE v_farmer_name VARCHAR(150);

    IF LOWER(COALESCE(NEW.`buyer_category`, '')) = 'middleman'
       AND NEW.`is_active` = 1
       AND LENGTH(RIGHT(REGEXP_REPLACE(COALESCE(NEW.`buyer_mobile`, ''), '[^0-9]', ''), 10)) = 10
       AND (LOWER(COALESCE(NEW.`status`, '')) IN ('confirmed', 'completed', 'accepted')
            OR LOWER(COALESCE(NEW.`otp_status`, '')) IN ('confirmed', 'verified'))
       AND NOT (
           LOWER(COALESCE(OLD.`status`, '')) IN ('confirmed', 'completed', 'accepted')
           OR LOWER(COALESCE(OLD.`otp_status`, '')) IN ('confirmed', 'verified')
       ) THEN
        SET v_middleman_id = (
            SELECT mm_user.`Id`
            FROM `Users` mm_user
            LEFT JOIN `MiddlemanProfiles` mp ON mp.`UserId` = mm_user.`Id`
            WHERE (mm_user.`Role` = 2 OR LOWER(CAST(mm_user.`Role` AS CHAR) COLLATE utf8mb4_unicode_ci) = 'middleman')
              AND (
                  RIGHT(REGEXP_REPLACE(COALESCE(mp.`Mobile`, ''), '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci =
                      RIGHT(REGEXP_REPLACE(COALESCE(NEW.`buyer_mobile`, ''), '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci
                  OR RIGHT(REGEXP_REPLACE(COALESCE(mm_user.`Mobile`, ''), '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci =
                      RIGHT(REGEXP_REPLACE(COALESCE(NEW.`buyer_mobile`, ''), '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci
              )
            ORDER BY mm_user.`Id`
            LIMIT 1
        );

        IF v_middleman_id IS NOT NULL THEN
            SET v_farmer_id = COALESCE(
                (SELECT f.`FarmerCode` COLLATE utf8mb4_unicode_ci FROM `Farmers` f WHERE f.`Id` = NEW.`farmer_id` LIMIT 1),
                CAST(NEW.`farmer_id` AS CHAR) COLLATE utf8mb4_unicode_ci
            );
            SET v_farmer_name = COALESCE(
                (SELECT COALESCE(NULLIF(u.`FullName` COLLATE utf8mb4_unicode_ci, ''), NULLIF(f.`FarmName` COLLATE utf8mb4_unicode_ci, ''))
                 FROM `Farmers` f
                 LEFT JOIN `Users` u ON u.`Id` = f.`UserId`
                 WHERE f.`Id` = NEW.`farmer_id`
                 LIMIT 1),
                'Farmer'
            );

            CALL `sp_MiddlemanRecordPurchaseStock`(
                v_middleman_id, NEW.`sale_code`, v_farmer_id, v_farmer_name,
                NEW.`crop_name`, NEW.`crop_variety`, NEW.`quality_grade`,
                NEW.`selling_quantity`, NEW.`unit`, NEW.`price_per_unit`,
                NEW.`confirmed_at`, NEW.`pickup_location`
            );
        END IF;
    END IF;
END$$

DROP TRIGGER IF EXISTS `trg_middleman_purchases_inventory_au`$$
CREATE TRIGGER `trg_middleman_purchases_inventory_au` AFTER UPDATE ON `middleman_purchases` FOR EACH ROW
BEGIN
    IF (LOWER(COALESCE(NEW.`status`, '')) IN ('confirmed', 'completed', 'accepted')
        OR LOWER(COALESCE(NEW.`otp_status`, '')) IN ('confirmed', 'verified'))
       AND NOT (
           LOWER(COALESCE(OLD.`status`, '')) IN ('confirmed', 'completed', 'accepted')
           OR LOWER(COALESCE(OLD.`otp_status`, '')) IN ('confirmed', 'verified')
       ) THEN
        CALL `sp_MiddlemanRecordPurchaseStock`(
            NEW.`middleman_id`, NEW.`purchase_code`, NEW.`farmer_id`, NEW.`farmer_name`,
            NEW.`crop_name`, NEW.`variety`, NEW.`quality_grade`, NEW.`quantity`,
            NEW.`unit`, NEW.`rate`, NEW.`purchase_date`, NEW.`pickup_location`
        );
    END IF;
END$$

DROP TRIGGER IF EXISTS `trg_middleman_sales_inventory_au`$$
CREATE TRIGGER `trg_middleman_sales_inventory_au` AFTER UPDATE ON `middleman_sales` FOR EACH ROW
BEGIN
    IF LOWER(COALESCE(NEW.`buyer_type`, '')) = 'customer'
       AND (LOWER(COALESCE(NEW.`status`, '')) IN ('confirmed', 'completed', 'accepted')
            OR LOWER(COALESCE(NEW.`otp_status`, '')) IN ('confirmed', 'verified'))
       AND NOT (
           LOWER(COALESCE(OLD.`status`, '')) IN ('confirmed', 'completed', 'accepted')
           OR LOWER(COALESCE(OLD.`otp_status`, '')) IN ('confirmed', 'verified')
       ) THEN
        CALL `sp_MiddlemanConsumeInventoryForSale`(
            NEW.`middleman_id`, NEW.`sale_code`, 'CUSTOMER_SALE',
            NEW.`crop_name`, NEW.`variety`, NEW.`quantity`, NEW.`unit`
        );
    END IF;
END$$

DROP TRIGGER IF EXISTS `trg_middleman_vendor_sales_inventory_au`$$
CREATE TRIGGER `trg_middleman_vendor_sales_inventory_au` AFTER UPDATE ON `middleman_vendor_sales` FOR EACH ROW
BEGIN
    IF (LOWER(COALESCE(NEW.`status`, '')) IN ('confirmed', 'completed', 'accepted')
        OR LOWER(COALESCE(NEW.`otp_status`, '')) IN ('confirmed', 'verified'))
       AND NOT (
           LOWER(COALESCE(OLD.`status`, '')) IN ('confirmed', 'completed', 'accepted')
           OR LOWER(COALESCE(OLD.`otp_status`, '')) IN ('confirmed', 'verified')
       ) THEN
        CALL `sp_MiddlemanConsumeInventoryForSale`(
            NEW.`middleman_id`, NEW.`sale_id`, 'VENDOR_SALE',
            NEW.`crop_name`, NEW.`variety`, NEW.`quantity`, NEW.`unit`
        );
    END IF;
END$$

DELIMITER ;
