-- ============================================================================
-- ARPPB: Separate Farmer Payable & Landed Logistics Payments (MariaDB 11+)
-- Reuses existing tables (middleman_purchases, middleman_ledger,
-- middleman_payments, middleman_inventory) and updates existing SPs cleanly.
-- Only adds 1 nullable column (middleman_purchases.logistics_allocations_json)
-- to preserve draft/form logistics recipient & payment allocations.
-- ============================================================================
USE `u819242402_arppb`;

-- 1. Idempotently add middleman_purchases.logistics_allocations_json
SET @db_name = DATABASE();
SET @col_exists = (
    SELECT COUNT(*)
    FROM INFORMATION_SCHEMA.COLUMNS
    WHERE TABLE_SCHEMA = @db_name
      AND TABLE_NAME = 'middleman_purchases'
      AND COLUMN_NAME = 'logistics_allocations_json'
);
SET @sql = IF(
    @col_exists = 0,
    'ALTER TABLE `middleman_purchases` ADD COLUMN `logistics_allocations_json` LONGTEXT NULL AFTER `notes`',
    'SELECT ''middleman_purchases.logistics_allocations_json already exists'' AS status'
);
PREPARE arppb_stmt FROM @sql;
EXECUTE arppb_stmt;
DEALLOCATE PREPARE arppb_stmt;

DELIMITER $$

-- 2. Update sp_Middleman_UpdateDraftPurchase to persist logistics_allocations_json
DROP PROCEDURE IF EXISTS `sp_Middleman_UpdateDraftPurchase`$$
CREATE PROCEDURE `sp_Middleman_UpdateDraftPurchase`(
    IN `p_middleman_id` BIGINT,
    IN `p_purchase_id` VARCHAR(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN `p_farmer_id` VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN `p_farmer_name` VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN `p_farmer_mobile` VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN `p_crop_name` VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN `p_variety` VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN `p_quality_grade` VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN `p_quantity` DECIMAL(18,2),
    IN `p_unit` VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN `p_rate` DECIMAL(18,2),
    IN `p_subtotal` DECIMAL(18,2),
    IN `p_transport` DECIMAL(18,2),
    IN `p_loading` DECIMAL(18,2),
    IN `p_other` DECIMAL(18,2),
    IN `p_additional` DECIMAL(18,2),
    IN `p_total` DECIMAL(18,2),
    IN `p_purchase_date` DATETIME,
    IN `p_expected_payment_date` DATETIME,
    IN `p_pickup_location` VARCHAR(255) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN `p_delivery_date` DATETIME,
    IN `p_status` VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN `p_otp_status` VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN `p_notes` TEXT CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN `p_logistics_allocations_json` LONGTEXT CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
)
BEGIN
    DECLARE v_row_id BIGINT DEFAULT 0;
    DECLARE v_curr_status VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_curr_otp VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;

    SELECT `id`, `status`, `otp_status`
      INTO v_row_id, v_curr_status, v_curr_otp
      FROM `middleman_purchases`
     WHERE `middleman_id` = `p_middleman_id`
       AND (`purchase_code` = `p_purchase_id` OR CAST(`id` AS CHAR) = `p_purchase_id`)
     LIMIT 1
     FOR UPDATE;

    IF v_row_id = 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '404|Purchase draft not found.';
    END IF;

    IF LOWER(COALESCE(v_curr_status, '')) <> 'draft' AND LOWER(COALESCE(v_curr_otp, '')) <> 'draft' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '409|Only draft purchases can be edited.';
    END IF;

    UPDATE `middleman_purchases`
       SET `farmer_id` = COALESCE(`p_farmer_id`, ''),
           `farmer_name` = COALESCE(`p_farmer_name`, 'Unknown Farmer'),
           `farmer_mobile` = `p_farmer_mobile`,
           `crop_name` = COALESCE(`p_crop_name`, ''),
           `variety` = COALESCE(NULLIF(`p_variety`, ''), 'Standard'),
           `quality_grade` = COALESCE(NULLIF(`p_quality_grade`, ''), 'Grade A'),
           `quantity` = `p_quantity`,
           `unit` = COALESCE(NULLIF(`p_unit`, ''), 'Quintal'),
           `rate` = `p_rate`,
           `subtotal` = `p_subtotal`,
           `transportation_charges` = `p_transport`,
           `loading_charges` = `p_loading`,
           `other_charges` = `p_other`,
           `additional_charges` = `p_additional`,
           `total_amount` = `p_total`,
           `purchase_date` = `p_purchase_date`,
           `expected_payment_date` = `p_expected_payment_date`,
           `pickup_location` = `p_pickup_location`,
           `delivery_date` = `p_delivery_date`,
           `status` = `p_status`,
           `otp_status` = `p_otp_status`,
           `notes` = `p_notes`,
           `logistics_allocations_json` = `p_logistics_allocations_json`,
           `updated_at` = UTC_TIMESTAMP(6)
     WHERE `id` = v_row_id;

    SELECT v_row_id AS updated_id;
END$$

-- 3. Update sp_MiddlemanRecordPurchaseStock so:
--    - Inventory batch valuation uses Total Landed Cost (Product Subtotal + Allocated Logistics Charges)
--    - Farmer ledger fallback uses Product Subtotal ONLY (excludes logistics)
DROP PROCEDURE IF EXISTS `sp_MiddlemanRecordPurchaseStock`$$
CREATE PROCEDURE `sp_MiddlemanRecordPurchaseStock`(
    IN p_middleman_id BIGINT,
    IN p_transaction_id VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_farmer_id VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_farmer_name VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_crop_name VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_variety VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_quality VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_quantity DECIMAL(18,2),
    IN p_unit VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_purchase_rate DECIMAL(18,2),
    IN p_purchase_date DATETIME,
    IN p_storage_location VARCHAR(255) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
)
proc: BEGIN
    DECLARE v_transaction_row_id BIGINT DEFAULT NULL;
    DECLARE v_inventory_id BIGINT DEFAULT NULL;
    DECLARE v_temp_stock_code VARCHAR(80) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_product_cost DECIMAL(14,2) DEFAULT 0.00;
    DECLARE v_alloc_charges DECIMAL(12,2) DEFAULT 0.00;
    DECLARE v_landed_cost DECIMAL(14,2) DEFAULT 0.00;
    DECLARE v_avg_landed_cost DECIMAL(12,2) DEFAULT 0.00;

    IF p_middleman_id IS NULL OR p_middleman_id <= 0
       OR p_transaction_id IS NULL OR TRIM(p_transaction_id) = ''
       OR p_crop_name IS NULL OR TRIM(p_crop_name) = ''
       OR p_quantity IS NULL OR p_quantity <= 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Invalid confirmed purchase stock details.';
    END IF;

    SELECT COALESCE(`additional_charges`, 0.00)
      INTO v_alloc_charges
      FROM `middleman_purchases`
     WHERE `middleman_id` = p_middleman_id
       AND LOWER(TRIM(`purchase_code`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(p_transaction_id)) COLLATE utf8mb4_unicode_ci
     LIMIT 1;

    SET v_alloc_charges = GREATEST(0.00, COALESCE(v_alloc_charges, 0.00));
    SET v_product_cost = ROUND(p_quantity * COALESCE(p_purchase_rate, 0.00), 2);
    SET v_landed_cost = v_product_cost + v_alloc_charges;
    SET v_avg_landed_cost = ROUND(v_landed_cost / p_quantity, 2);

    IF EXISTS (
        SELECT 1
        FROM `middleman_inventory_transactions`
        WHERE `middleman_id` = p_middleman_id
          AND `transaction_id` COLLATE utf8mb4_unicode_ci = TRIM(p_transaction_id) COLLATE utf8mb4_unicode_ci
          AND `transaction_type` COLLATE utf8mb4_unicode_ci = 'PURCHASE' COLLATE utf8mb4_unicode_ci
    ) THEN
        IF v_alloc_charges > 0 THEN
            UPDATE `middleman_inventory`
               SET `allocated_charges` = v_alloc_charges,
                   `total_purchase_cost` = (`purchased_quantity` * `purchase_rate`) + v_alloc_charges,
                   `average_cost` = CASE WHEN `purchased_quantity` > 0
                                         THEN ROUND(((`purchased_quantity` * `purchase_rate`) + v_alloc_charges) / `purchased_quantity`, 2)
                                         ELSE `average_cost` END,
                   `updated_at` = NOW()
             WHERE `middleman_id` = p_middleman_id
               AND `purchase_id` COLLATE utf8mb4_unicode_ci = TRIM(p_transaction_id) COLLATE utf8mb4_unicode_ci
               AND `allocated_charges` = 0;
        END IF;

        CALL `sp_MiddlemanEnsureLedgerForFarmerPurchase`(
            p_middleman_id, p_transaction_id, p_farmer_id, p_farmer_name,
            p_crop_name, p_quantity, p_unit, v_product_cost, p_purchase_date
        );
        LEAVE proc;
    END IF;

    INSERT IGNORE INTO `middleman_inventory_transactions` (
        `middleman_id`, `transaction_id`, `transaction_type`, `crop_name`, `quantity`, `unit`
    ) VALUES (
        p_middleman_id, TRIM(p_transaction_id), 'PURCHASE', TRIM(p_crop_name),
        p_quantity, COALESCE(NULLIF(TRIM(p_unit), ''), 'Quintal')
    );

    SELECT `id` INTO v_transaction_row_id
    FROM `middleman_inventory_transactions`
    WHERE `middleman_id` = p_middleman_id
      AND `transaction_id` COLLATE utf8mb4_unicode_ci = TRIM(p_transaction_id) COLLATE utf8mb4_unicode_ci
      AND `transaction_type` COLLATE utf8mb4_unicode_ci = 'PURCHASE' COLLATE utf8mb4_unicode_ci
    LIMIT 1;

    IF v_transaction_row_id IS NULL OR v_transaction_row_id <= 0 THEN
        LEAVE proc;
    END IF;

    SELECT MIN(`id`) INTO v_inventory_id
    FROM `middleman_inventory`
    WHERE `middleman_id` = p_middleman_id
      AND `purchase_id` COLLATE utf8mb4_unicode_ci = TRIM(p_transaction_id) COLLATE utf8mb4_unicode_ci;

    IF v_inventory_id IS NOT NULL THEN
        IF v_alloc_charges > 0 THEN
            UPDATE `middleman_inventory`
               SET `allocated_charges` = v_alloc_charges,
                   `total_purchase_cost` = (`purchased_quantity` * `purchase_rate`) + v_alloc_charges,
                   `average_cost` = CASE WHEN `purchased_quantity` > 0
                                         THEN ROUND(((`purchased_quantity` * `purchase_rate`) + v_alloc_charges) / `purchased_quantity`, 2)
                                         ELSE `average_cost` END,
                   `updated_at` = NOW()
             WHERE `id` = v_inventory_id
               AND `allocated_charges` = 0;
        END IF;

        INSERT IGNORE INTO `middleman_inventory_movements` (
            `inventory_transaction_id`, `middleman_id`, `inventory_id`, `direction`, `quantity`
        ) VALUES (
            v_transaction_row_id, p_middleman_id, v_inventory_id, 'IN', p_quantity
        );
        CALL `sp_MiddlemanEnsureLedgerForFarmerPurchase`(
            p_middleman_id, p_transaction_id, p_farmer_id, p_farmer_name,
            p_crop_name, p_quantity, p_unit, v_product_cost, p_purchase_date
        );
        LEAVE proc;
    END IF;

    SET v_temp_stock_code = CONCAT('STK-AUTO-', UUID());

    INSERT INTO `middleman_inventory` (
        `middleman_id`, `stock_code`, `crop_name`, `crop_variety`,
        `supplier_id`, `supplier_name`, `supplier_category`, `purchase_id`,
        `batch_number`, `purchase_date`, `purchased_quantity`, `processed_quantity`,
        `sold_quantity`, `available_quantity`, `minimum_threshold`, `unit`,
        `purchase_rate`, `allocated_charges`, `average_cost`, `total_purchase_cost`,
        `quality_grade`, `storage_location`, `status`, `created_at`, `updated_at`
    ) VALUES (
        p_middleman_id, v_temp_stock_code, TRIM(p_crop_name),
        COALESCE(NULLIF(TRIM(p_variety), ''), 'Standard'),
        COALESCE(NULLIF(TRIM(p_farmer_id), ''), 'Farmer'),
        COALESCE(NULLIF(TRIM(p_farmer_name), ''), 'Farmer'),
        'Farmer', TRIM(p_transaction_id),
        CONCAT('BATCH-', TRIM(p_transaction_id)), COALESCE(p_purchase_date, NOW()),
        p_quantity, 0, 0, p_quantity, 10,
        COALESCE(NULLIF(TRIM(p_unit), ''), 'Quintal'),
        COALESCE(p_purchase_rate, 0), v_alloc_charges,
        v_avg_landed_cost, v_landed_cost,
        COALESCE(NULLIF(TRIM(p_quality), ''), 'Grade A'),
        COALESCE(NULLIF(TRIM(p_storage_location), ''), 'Main Middleman Warehouse'),
        IF(p_quantity <= 10, 'Low Stock', 'In Stock'), NOW(), NOW()
    );

    SELECT `id` INTO v_inventory_id
    FROM `middleman_inventory`
    WHERE `middleman_id` = p_middleman_id
      AND `stock_code` COLLATE utf8mb4_unicode_ci = v_temp_stock_code COLLATE utf8mb4_unicode_ci
    ORDER BY `id` DESC
    LIMIT 1;

    UPDATE `middleman_inventory`
    SET `stock_code` = CONCAT('STK-AUTO-', v_inventory_id),
        `updated_at` = NOW()
    WHERE `id` = v_inventory_id;

    INSERT IGNORE INTO `middleman_inventory_movements` (
        `inventory_transaction_id`, `middleman_id`, `inventory_id`, `direction`, `quantity`
    ) VALUES (
        v_transaction_row_id, p_middleman_id, v_inventory_id, 'IN', p_quantity
    );

    CALL `sp_MiddlemanEnsureLedgerForFarmerPurchase`(
        p_middleman_id, p_transaction_id, p_farmer_id, p_farmer_name,
        p_crop_name, p_quantity, p_unit, v_product_cost, p_purchase_date
    );
END$$

-- 4. Update sp_MiddlemanSettleLedgerEntry so Logistics / Transporter payments use
--    payment_direction = 'Paid' and Cancelled/Rejected entries cannot be settled.
DROP PROCEDURE IF EXISTS `sp_MiddlemanSettleLedgerEntry`$$
CREATE PROCEDURE `sp_MiddlemanSettleLedgerEntry`(
    IN p_entry_id BIGINT,
    IN p_middleman_id BIGINT,
    IN p_settle_amount DECIMAL(18,2),
    IN p_payment_mode VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_notes VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_reference_no VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
)
BEGIN
    DECLARE v_current_settled DECIMAL(18,2);
    DECLARE v_total DECIMAL(18,2);
    DECLARE v_new_settled DECIMAL(18,2);
    DECLARE v_new_outstanding DECIMAL(18,2);
    DECLARE v_new_status VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_existing_status VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_effective_payment DECIMAL(18,2);
    DECLARE v_txn_id VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_party_id VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_party_name VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_party_cat VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_payment_code VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_payment_dir VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_effective_mm_id BIGINT;

    SELECT
        `middleman_id`, `transaction_id`, `party_id`, `party_name`, `party_category`,
        `settled_amount`, GREATEST(`debit`, `credit`), `status`
    INTO
        v_effective_mm_id, v_txn_id, v_party_id, v_party_name, v_party_cat,
        v_current_settled, v_total, v_existing_status
    FROM `middleman_ledger`
    WHERE `id` = p_entry_id AND (`middleman_id` = p_middleman_id OR p_middleman_id = 0)
    LIMIT 1;

    IF v_total IS NOT NULL AND LOWER(COALESCE(v_existing_status, '')) IN ('cancelled', 'rejected') THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '409|Cancelled or rejected ledger entry cannot be settled.';
    END IF;

    IF v_total IS NOT NULL THEN
        IF p_middleman_id > 0 THEN
            SET v_effective_mm_id = p_middleman_id;
        END IF;

        IF v_current_settled IS NULL THEN
            SET v_current_settled = 0;
        END IF;

        IF p_settle_amount IS NULL OR p_settle_amount <= 0 THEN
            SET v_effective_payment = GREATEST(0, v_total - v_current_settled);
        ELSE
            SET v_effective_payment = LEAST(p_settle_amount, GREATEST(0, v_total - v_current_settled));
        END IF;

        IF v_effective_payment > 0 THEN
            SET v_new_settled = v_current_settled + v_effective_payment;
            SET v_new_outstanding = GREATEST(0, v_total - v_new_settled);
            SET v_new_status = IF(v_new_outstanding = 0, 'Paid', 'Partially Paid');

            UPDATE `middleman_ledger`
            SET `settled_amount` = v_new_settled,
                `outstanding_amount` = v_new_outstanding,
                `status` = v_new_status,
                `description` = IF(p_notes IS NOT NULL AND p_notes != '',
                                   CONCAT(COALESCE(`description`, ''), ' | ', COALESCE(p_payment_mode, 'Payment'), ': ', p_notes),
                                   `description`),
                `updated_at` = NOW()
            WHERE `id` = p_entry_id;

            SET v_payment_dir = IF(
                LOWER(COALESCE(v_party_cat, '')) IN ('farmer', 'logistics', 'transporter', 'service provider'),
                'Paid',
                'Received'
            );
            SET v_payment_code = CONCAT('PAY-', DATE_FORMAT(NOW(), '%Y%m%d'), '-', LPAD(FLOOR(RAND() * 9000 + 1000), 4, '0'));

            INSERT INTO `middleman_payments` (
                `middleman_id`, `payment_code`, `ledger_id`, `transaction_id`,
                `party_category`, `party_id`, `party_name`, `payment_direction`,
                `original_amount`, `payment_amount`, `total_paid_after`, `balance_after`,
                `payment_mode`, `reference_no`, `status`, `notes`,
                `payment_date`, `created_at`, `updated_at`
            ) VALUES (
                v_effective_mm_id,
                v_payment_code,
                p_entry_id,
                COALESCE(v_txn_id, CONCAT('TXN-', p_entry_id)),
                COALESCE(v_party_cat, 'Other'),
                v_party_id,
                COALESCE(v_party_name, 'Unknown Party'),
                v_payment_dir,
                v_total,
                v_effective_payment,
                v_new_settled,
                v_new_outstanding,
                COALESCE(p_payment_mode, 'NEFT / RTGS'),
                COALESCE(p_reference_no, CONCAT('REF-', v_payment_code)),
                'Successful',
                COALESCE(p_notes, 'Settlement installment'),
                NOW(),
                NOW(),
                NOW()
            );

            IF LOWER(v_party_cat) = 'farmer' AND v_party_id IS NOT NULL AND v_party_id != '' THEN
                UPDATE `middleman_farmers` f
                SET f.`outstanding_payables` = (
                    SELECT COALESCE(SUM(l.`outstanding_amount`), 0)
                    FROM `middleman_ledger` l
                    WHERE (l.`party_id` COLLATE utf8mb4_unicode_ci = v_party_id OR l.`party_name` COLLATE utf8mb4_unicode_ci = v_party_name)
                      AND l.`party_category` COLLATE utf8mb4_unicode_ci = 'Farmer'
                      AND LOWER(COALESCE(l.`status`, '')) NOT IN ('cancelled', 'rejected')
                      AND (l.`middleman_id` = v_effective_mm_id OR l.`middleman_id` = 0)
                ),
                f.`updated_at` = NOW()
                WHERE (f.`farmer_code` COLLATE utf8mb4_unicode_ci = v_party_id OR CAST(f.`id` AS CHAR) COLLATE utf8mb4_unicode_ci = v_party_id)
                  AND (f.`middleman_id` = v_effective_mm_id OR f.`middleman_id` = 0);
            ELSEIF LOWER(v_party_cat) = 'vendor' AND v_party_id IS NOT NULL AND v_party_id != '' THEN
                UPDATE `middleman_vendors` v
                SET v.`outstanding_receivables` = (
                    SELECT COALESCE(SUM(l.`outstanding_amount`), 0)
                    FROM `middleman_ledger` l
                    WHERE (l.`party_id` COLLATE utf8mb4_unicode_ci = v_party_id OR l.`party_name` COLLATE utf8mb4_unicode_ci = v_party_name)
                      AND l.`party_category` COLLATE utf8mb4_unicode_ci = 'Vendor'
                      AND LOWER(COALESCE(l.`status`, '')) NOT IN ('cancelled', 'rejected')
                      AND (l.`middleman_id` = v_effective_mm_id OR l.`middleman_id` = 0)
                ),
                v.`updated_at` = NOW()
                WHERE (v.`vendor_id` COLLATE utf8mb4_unicode_ci = v_party_id OR CAST(v.`id` AS CHAR) COLLATE utf8mb4_unicode_ci = v_party_id)
                  AND (v.`middleman_id` = v_effective_mm_id OR v.`middleman_id` = 0);
            ELSEIF LOWER(v_party_cat) = 'customer' AND v_party_id IS NOT NULL AND v_party_id != '' THEN
                UPDATE `middleman_customers` c
                SET c.`outstanding_receivables` = (
                    SELECT COALESCE(SUM(l.`outstanding_amount`), 0)
                    FROM `middleman_ledger` l
                    WHERE (l.`party_id` COLLATE utf8mb4_unicode_ci = v_party_id OR l.`party_name` COLLATE utf8mb4_unicode_ci = v_party_name)
                      AND l.`party_category` COLLATE utf8mb4_unicode_ci = 'Customer'
                      AND LOWER(COALESCE(l.`status`, '')) NOT IN ('cancelled', 'rejected')
                      AND (l.`middleman_id` = v_effective_mm_id OR l.`middleman_id` = 0)
                ),
                c.`updated_at` = NOW()
                WHERE (c.`customer_id` COLLATE utf8mb4_unicode_ci = v_party_id OR CAST(c.`id` AS CHAR) COLLATE utf8mb4_unicode_ci = v_party_id)
                  AND (c.`middleman_id` = v_effective_mm_id OR c.`middleman_id` = 0);
            END IF;
        END IF;
    END IF;

    SELECT
        `id` AS Id,
        `middleman_id` AS MiddlemanId,
        `ledger_code` AS LedgerCode,
        `date` AS Date,
        `transaction_id` AS TransactionId,
        `category` AS Category,
        `description` AS Description,
        `party_id` AS PartyId,
        `party_name` AS PartyName,
        `party_category` AS PartyCategory,
        `debit` AS Debit,
        `credit` AS Credit,
        `settled_amount` AS SettledAmount,
        `outstanding_amount` AS OutstandingAmount,
        `status` AS Status,
        `updated_at` AS UpdatedAt
    FROM `middleman_ledger`
    WHERE `id` = p_entry_id;
END$$

DELIMITER ;
