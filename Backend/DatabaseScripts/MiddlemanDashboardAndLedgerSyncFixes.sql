-- ============================================================================
-- ARPPB - Middleman Dashboard Metrics, Charts, COGS & Ledger Sync Fixes
--
-- Fixes:
--   1. `sp_MiddlemanGetDashboardMetrics` & `sp_MiddlemanGetPurchaseVsSalesComparison`:
--      - Include all confirmed cross-portal purchases & sales (`Accepted`,
--        `Confirmed`, `Completed`, `Verified`), including `farmer_my_sales`,
--        `farmer_sell_products`, `vendor_middleman_purchases`, and `vp_sales`
--        (`vendor_id = 0, middleman_id = p_middleman_id`).
--      - Compute `TotalCogs`, `GrossProfit`, and `MarginPercentage` from
--        authoritative `middleman_inventory_movements` (`OUT`) FIFO deductions.
--   2. `sp_MiddlemanGetCropwiseInventory`:
--      - Show `Exhausted` instead of `Low Stock` when `available_quantity = 0`.
--   3. `sp_MiddlemanGetRecentTransactions`:
--      - Include incoming Vendor/Customer/Farmer portal orders and mark
--        rejected/cancelled rows as `PaymentStatus = 'Cancelled'` (not `Paid`).
--   4. Shared Ledger Sync Helpers (`sp_MiddlemanEnsureLedgerForCustomerOrder`,
--      `sp_MiddlemanEnsureLedgerForFarmerPurchase`) wired into
--      `sp_MiddlemanAcceptIncomingCustomerOrder`, `sp_CustomerVerifyMiddlemanOrder`,
--      and `sp_MiddlemanRecordPurchaseStock`, plus
--      `sp_MiddlemanSyncMissingLedgerEntries` to reconcile existing vouchers.
--
-- Zero new tables created. Operates strictly on existing tables.
-- ============================================================================

DELIMITER $$

-- ----------------------------------------------------------------------------
-- 1. Shared Helper: Idempotent Ledger Posting for Customer Portal Orders
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_MiddlemanEnsureLedgerForCustomerOrder`$$
CREATE PROCEDURE `sp_MiddlemanEnsureLedgerForCustomerOrder`(
    IN p_middleman_id BIGINT,
    IN p_vp_sale_id BIGINT
)
proc: BEGIN
    DECLARE v_txn_code VARCHAR(50) COLLATE utf8mb4_unicode_ci;
    DECLARE v_sale_code VARCHAR(50) COLLATE utf8mb4_unicode_ci;
    DECLARE v_cust_code VARCHAR(50) COLLATE utf8mb4_unicode_ci;
    DECLARE v_cust_name VARCHAR(150) COLLATE utf8mb4_unicode_ci;
    DECLARE v_total DECIMAL(14,2) DEFAULT 0.00;
    DECLARE v_paid DECIMAL(14,2) DEFAULT 0.00;
    DECLARE v_due DECIMAL(14,2) DEFAULT 0.00;
    DECLARE v_sale_date DATE;
    DECLARE v_crop_summary VARCHAR(200) COLLATE utf8mb4_unicode_ci;
    DECLARE v_total_qty DECIMAL(14,2) DEFAULT 0.00;
    DECLARE v_unit VARCHAR(30) COLLATE utf8mb4_unicode_ci DEFAULT 'Quintal';
    DECLARE v_ldg_cnt INT DEFAULT 0;
    DECLARE v_ldg_code VARCHAR(50) COLLATE utf8mb4_unicode_ci;

    IF p_middleman_id IS NULL OR p_middleman_id <= 0 OR p_vp_sale_id IS NULL OR p_vp_sale_id <= 0 THEN
        LEAVE proc;
    END IF;

    SELECT
        COALESCE(NULLIF(TRIM(v.`order_code`), ''), v.`sale_code`),
        v.`sale_code`,
        COALESCE(NULLIF(TRIM(v.`customer_code`), ''), CONCAT('CUST-', v.`customer_user_id`)),
        COALESCE(NULLIF(TRIM(v.`customer_name`), ''), 'Customer'),
        COALESCE(v.`total_amount`, 0.00),
        LEAST(COALESCE(v.`total_amount`, 0.00), GREATEST(0.00, COALESCE(v.`amount_received`, 0.00))),
        v.`sale_date`
      INTO v_txn_code, v_sale_code, v_cust_code, v_cust_name, v_total, v_paid, v_sale_date
      FROM `vp_sales` v
     WHERE v.`id` = p_vp_sale_id
       AND v.`middleman_id` = p_middleman_id
       AND v.`vendor_id` = 0
     LIMIT 1;

    IF v_txn_code IS NULL OR TRIM(v_txn_code) = '' THEN
        LEAVE proc;
    END IF;

    IF EXISTS (
        SELECT 1 FROM `middleman_ledger`
         WHERE `middleman_id` = p_middleman_id
           AND `party_category` = 'Customer'
           AND LOWER(TRIM(COALESCE(`transaction_id`, ''))) COLLATE utf8mb4_unicode_ci IN (
               LOWER(TRIM(v_txn_code)) COLLATE utf8mb4_unicode_ci,
               LOWER(TRIM(v_sale_code)) COLLATE utf8mb4_unicode_ci
           )
    ) THEN
        LEAVE proc;
    END IF;

    SELECT COALESCE(GROUP_CONCAT(DISTINCT TRIM(`product_name`) SEPARATOR ', '), 'Agricultural Produce'),
           COALESCE(SUM(`quantity`), 0.00),
           COALESCE(MIN(NULLIF(TRIM(`unit`), '')), 'Quintal')
      INTO v_crop_summary, v_total_qty, v_unit
      FROM `vp_sale_items`
     WHERE `sale_id` = p_vp_sale_id;

    SET v_due = GREATEST(0.00, v_total - v_paid);
    SELECT COALESCE(MAX(`id`), 0) INTO v_ldg_cnt FROM `middleman_ledger`;
    SET v_ldg_code = CONCAT('MLDG-', LPAD(v_ldg_cnt + 1, 4, '0'));

    INSERT INTO `middleman_ledger` (
        `middleman_id`, `ledger_code`, `date`, `transaction_id`, `category`, `description`,
        `party_id`, `party_name`, `party_category`, `debit`, `credit`, `processing_expenses`,
        `status`, `settled_amount`, `outstanding_amount`, `created_at`, `updated_at`
    ) VALUES (
        p_middleman_id, v_ldg_code, COALESCE(v_sale_date, UTC_DATE()), v_txn_code,
        'Customer Sale', CONCAT('Sale to ', v_cust_name, ' - ', v_crop_summary, ' (', v_total_qty, ' ', v_unit, ')'),
        v_cust_code, v_cust_name, 'Customer', v_total, 0.00, 0.00,
        IF(v_due <= 0.001, 'Paid', IF(v_paid > 0.001, 'Partially Paid', 'Unpaid')),
        v_paid, v_due, UTC_TIMESTAMP(6), UTC_TIMESTAMP(6)
    );
END$$

-- ----------------------------------------------------------------------------
-- 2. Shared Helper: Idempotent Ledger Posting for Farmer-Initiated Purchases
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_MiddlemanEnsureLedgerForFarmerPurchase`$$
CREATE PROCEDURE `sp_MiddlemanEnsureLedgerForFarmerPurchase`(
    IN p_middleman_id BIGINT,
    IN p_transaction_id VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_farmer_id VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_farmer_name VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_crop_name VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_quantity DECIMAL(18,2),
    IN p_unit VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_total_amount DECIMAL(18,2),
    IN p_purchase_date DATETIME
)
proc: BEGIN
    DECLARE v_clean_txn VARCHAR(50) COLLATE utf8mb4_unicode_ci DEFAULT TRIM(COALESCE(p_transaction_id, ''));
    DECLARE v_amt DECIMAL(14,2) DEFAULT GREATEST(0.00, COALESCE(p_total_amount, 0.00));
    DECLARE v_ldg_cnt INT DEFAULT 0;
    DECLARE v_ldg_code VARCHAR(50) COLLATE utf8mb4_unicode_ci;

    IF p_middleman_id IS NULL OR p_middleman_id <= 0 OR v_clean_txn = '' OR v_amt <= 0 THEN
        LEAVE proc;
    END IF;

    IF EXISTS (
        SELECT 1 FROM `middleman_ledger`
         WHERE `middleman_id` = p_middleman_id
           AND `party_category` = 'Farmer'
           AND LOWER(TRIM(COALESCE(`transaction_id`, ''))) COLLATE utf8mb4_unicode_ci = LOWER(v_clean_txn) COLLATE utf8mb4_unicode_ci
    ) THEN
        LEAVE proc;
    END IF;

    SELECT COALESCE(MAX(`id`), 0) INTO v_ldg_cnt FROM `middleman_ledger`;
    SET v_ldg_code = CONCAT('MLDG-', LPAD(v_ldg_cnt + 1, 4, '0'));

    INSERT INTO `middleman_ledger` (
        `middleman_id`, `ledger_code`, `date`, `transaction_id`, `category`, `description`,
        `party_id`, `party_name`, `party_category`, `debit`, `credit`, `processing_expenses`,
        `status`, `settled_amount`, `outstanding_amount`, `created_at`, `updated_at`
    ) VALUES (
        p_middleman_id, v_ldg_code, COALESCE(DATE(p_purchase_date), UTC_DATE()), v_clean_txn,
        'Farmer Purchase',
        CONCAT('Purchase from ', COALESCE(NULLIF(TRIM(p_farmer_name), ''), 'Farmer'), ' - ',
               COALESCE(NULLIF(TRIM(p_crop_name), ''), 'Crop'), ' (', COALESCE(p_quantity, 0.00), ' ',
               COALESCE(NULLIF(TRIM(p_unit), ''), 'Quintal'), ')'),
        COALESCE(NULLIF(TRIM(p_farmer_id), ''), 'Farmer'),
        COALESCE(NULLIF(TRIM(p_farmer_name), ''), 'Farmer'),
        'Farmer', 0.00, v_amt, 0.00,
        'Unpaid', 0.00, v_amt, UTC_TIMESTAMP(6), UTC_TIMESTAMP(6)
    );
END$$

-- ----------------------------------------------------------------------------
-- 3. Update `sp_MiddlemanRecordPurchaseStock` to Also Post Ledger Entry
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_MiddlemanRecordPurchaseStock`$$
CREATE PROCEDURE `sp_MiddlemanRecordPurchaseStock`(
    IN p_middleman_id BIGINT,
    IN p_transaction_id VARCHAR(50),
    IN p_farmer_id VARCHAR(50),
    IN p_farmer_name VARCHAR(150),
    IN p_crop_name VARCHAR(100),
    IN p_variety VARCHAR(100),
    IN p_quality VARCHAR(100),
    IN p_quantity DECIMAL(18,2),
    IN p_unit VARCHAR(30),
    IN p_purchase_rate DECIMAL(18,2),
    IN p_purchase_date DATETIME,
    IN p_storage_location VARCHAR(255)
)
proc: BEGIN
    DECLARE v_transaction_row_id BIGINT DEFAULT NULL;
    DECLARE v_inventory_id BIGINT DEFAULT NULL;
    DECLARE v_temp_stock_code VARCHAR(80);
    DECLARE v_total_cost DECIMAL(14,2) DEFAULT 0.00;

    IF p_middleman_id IS NULL OR p_middleman_id <= 0
       OR p_transaction_id IS NULL OR TRIM(p_transaction_id) = ''
       OR p_crop_name IS NULL OR TRIM(p_crop_name) = ''
       OR p_quantity IS NULL OR p_quantity <= 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Invalid confirmed purchase stock details.';
    END IF;

    SET v_total_cost = ROUND(p_quantity * COALESCE(p_purchase_rate, 0), 2);

    IF EXISTS (
        SELECT 1
        FROM `middleman_inventory_transactions`
        WHERE `middleman_id` = p_middleman_id
          AND `transaction_id` COLLATE utf8mb4_unicode_ci = TRIM(p_transaction_id) COLLATE utf8mb4_unicode_ci
          AND `transaction_type` COLLATE utf8mb4_unicode_ci = 'PURCHASE' COLLATE utf8mb4_unicode_ci
    ) THEN
        CALL `sp_MiddlemanEnsureLedgerForFarmerPurchase`(
            p_middleman_id, p_transaction_id, p_farmer_id, p_farmer_name,
            p_crop_name, p_quantity, p_unit, v_total_cost, p_purchase_date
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
        INSERT IGNORE INTO `middleman_inventory_movements` (
            `inventory_transaction_id`, `middleman_id`, `inventory_id`, `direction`, `quantity`
        ) VALUES (
            v_transaction_row_id, p_middleman_id, v_inventory_id, 'IN', p_quantity
        );
        CALL `sp_MiddlemanEnsureLedgerForFarmerPurchase`(
            p_middleman_id, p_transaction_id, p_farmer_id, p_farmer_name,
            p_crop_name, p_quantity, p_unit, v_total_cost, p_purchase_date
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
        COALESCE(p_purchase_rate, 0), 0,
        COALESCE(p_purchase_rate, 0), v_total_cost,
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
        p_crop_name, p_quantity, p_unit, v_total_cost, p_purchase_date
    );
END$$

-- ----------------------------------------------------------------------------
-- 4. Update `sp_MiddlemanAcceptIncomingCustomerOrder` to Also Post Ledger
-- ----------------------------------------------------------------------------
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
    DECLARE v_ms_crop VARCHAR(150) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_ms_var VARCHAR(100) COLLATE utf8mb4_unicode_ci DEFAULT 'Standard';
    DECLARE v_ms_qty DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_ms_unit VARCHAR(30) COLLATE utf8mb4_unicode_ci DEFAULT 'Quintal';
    DECLARE v_item_id BIGINT;
    DECLARE v_item_cnt INT DEFAULT 0;
    DECLARE v_item_prod VARCHAR(150) COLLATE utf8mb4_unicode_ci;
    DECLARE v_item_var VARCHAR(100) COLLATE utf8mb4_unicode_ci;
    DECLARE v_item_qty DECIMAL(18,2);
    DECLARE v_item_unit VARCHAR(30) COLLATE utf8mb4_unicode_ci;
    DECLARE v_item_txn VARCHAR(50) COLLATE utf8mb4_unicode_ci;
    DECLARE v_done TINYINT DEFAULT 0;
    DECLARE v_now DATETIME(6);
    DECLARE v_msg VARCHAR(255) COLLATE utf8mb4_unicode_ci;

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

    IF v_clean_id = '' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '400|Order identifier is required.';
    END IF;

    CALL `sp_MiddlemanSyncConfirmedPurchasesToInventory`(p_middleman_user_id);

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

        SELECT COUNT(*) INTO v_item_cnt FROM `vp_sale_items` WHERE `sale_id` = v_vp_id AND `quantity` > 0;

        SET v_done = 0;
        OPEN item_cursor;
        item_loop: LOOP
            FETCH item_cursor INTO v_item_id, v_item_prod, v_item_var, v_item_qty, v_item_unit;
            IF v_done = 1 THEN
                LEAVE item_loop;
            END IF;

            SET v_item_txn = IF(v_item_cnt <= 1, LEFT(v_vp_code, 50), LEFT(CONCAT(v_vp_code, '#', v_item_id), 50));
            CALL `sp_MiddlemanConsumeInventoryForSale`(
                p_middleman_user_id, v_item_txn, 'CUSTOMER_SALE',
                v_item_prod, v_item_var, v_item_qty, v_item_unit
            );
        END LOOP;
        CLOSE item_cursor;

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

        CALL `sp_MiddlemanEnsureLedgerForCustomerOrder`(p_middleman_user_id, v_vp_id);

        COMMIT;
        CALL `sp_MiddlemanGetIncomingCustomerOrderById`(p_middleman_user_id, v_vp_code);
    ELSE
        SELECT ms.`id`, ms.`sale_code`, ms.`status`, ms.`otp_status`,
               ms.`crop_name`, COALESCE(NULLIF(TRIM(ms.`variety`), ''), 'Standard'),
               ms.`quantity`, COALESCE(NULLIF(TRIM(ms.`unit`), ''), 'Quintal')
          INTO v_ms_id, v_ms_code, v_ms_status, v_ms_otp,
               v_ms_crop, v_ms_var, v_ms_qty, v_ms_unit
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

        IF v_ms_qty > 0 THEN
            CALL `sp_MiddlemanConsumeInventoryForSale`(
                p_middleman_user_id, v_ms_code, 'CUSTOMER_SALE',
                v_ms_crop, v_ms_var, v_ms_qty, v_ms_unit
            );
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

-- ----------------------------------------------------------------------------
-- 5. Update `sp_CustomerVerifyMiddlemanOrder` to Also Post Ledger Entry
-- ----------------------------------------------------------------------------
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

        CALL `sp_MiddlemanEnsureLedgerForCustomerOrder`(v_mm_id, v_vp_id);

        COMMIT;
        SELECT v_vp_id AS Id, v_vp_order_code AS OrderId, 'Accepted' AS OrderStatus, 'Verified' AS OtpStatus, v_now AS ConfirmedAt;
    END IF;
END$$

-- ----------------------------------------------------------------------------
-- 6. Fix `sp_MiddlemanGetCropwiseInventory` (`Exhausted` for 0 available stock)
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_MiddlemanGetCropwiseInventory`$$
CREATE PROCEDURE `sp_MiddlemanGetCropwiseInventory`(IN p_middleman_id BIGINT)
BEGIN
    SELECT
        MIN(`id`) AS Id,
        MIN(`stock_code`) AS StockId,
        `crop_name` AS CropName,
        MIN(`crop_variety`) AS Variety,
        MIN(`unit`) AS Unit,
        SUM(`available_quantity`) AS AvailableStock,
        SUM(`available_quantity`) AS AvailableQuantity,
        SUM(`purchased_quantity`) AS PurchasedQuantity,
        SUM(`sold_quantity`) AS SoldQuantity,
        SUM(`available_quantity`) AS StockQuantity,
        ROUND(
            CASE WHEN SUM(`available_quantity`) > 0
                THEN SUM(`available_quantity` * `average_cost`) / SUM(`available_quantity`)
                ELSE AVG(`average_cost`)
            END, 2
        ) AS AverageCost,
        ROUND(
            CASE WHEN SUM(`available_quantity`) > 0
                THEN (SUM(`available_quantity` * `average_cost`) / SUM(`available_quantity`)) / 100
                ELSE AVG(`average_cost`) / 100
            END, 2
        ) AS PricePerKg,
        MIN(`quality_grade`) AS Quality,
        CASE
            WHEN SUM(`available_quantity`) <= 0 THEN 'Exhausted'
            WHEN SUM(`available_quantity`) <= 15 THEN 'Low Stock'
            ELSE 'In Stock'
        END AS Status,
        CASE LOWER(`crop_name`)
            WHEN 'chilli' THEN '#EF4444'
            WHEN 'paddy' THEN '#0F766E'
            WHEN 'maize' THEN '#EAB308'
            WHEN 'cotton' THEN '#14B8A6'
            WHEN 'wheat' THEN '#F59E0B'
            WHEN 'groundnut' THEN '#84CC16'
            ELSE '#3B82F6'
        END AS Color,
        ROUND(SUM(`available_quantity` * `average_cost`), 2) AS TotalValue
    FROM `middleman_inventory`
    WHERE `middleman_id` = p_middleman_id
    GROUP BY `crop_name`
    ORDER BY AvailableQuantity DESC, TotalValue DESC;
END$$

-- ----------------------------------------------------------------------------
-- 7. Fix `sp_MiddlemanGetDashboardMetrics` (Full Cross-Portal + FIFO COGS)
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_MiddlemanGetDashboardMetrics`$$
CREATE PROCEDURE `sp_MiddlemanGetDashboardMetrics`(IN p_middleman_id BIGINT)
BEGIN
    DECLARE v_total_farmers INT DEFAULT 0;
    DECLARE v_total_vendors INT DEFAULT 0;
    DECLARE v_total_customers INT DEFAULT 0;
    DECLARE v_total_purchases_count INT DEFAULT 0;
    DECLARE v_total_sales_count INT DEFAULT 0;
    DECLARE v_available_inventory DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_total_purchase_value DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_total_sales_value DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_total_cogs DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_mov_cogs DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_legacy_cogs DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_expected_receivables DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_expected_payables DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_amount_received DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_amount_paid DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_pending_confirmations INT DEFAULT 0;
    DECLARE v_unread_notifications INT DEFAULT 0;
    DECLARE v_mm_mob_user VARCHAR(20) COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_mm_mob_prof VARCHAR(20) COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_mm_code_prof VARCHAR(50) COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_mm_code_tbl VARCHAR(50) COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_mm_row_id BIGINT DEFAULT 0;

    SELECT RIGHT(REGEXP_REPLACE(COALESCE(`Mobile`, ''), '[^0-9]', ''), 10)
      INTO v_mm_mob_user FROM `Users` WHERE `Id` = p_middleman_id LIMIT 1;

    SELECT RIGHT(REGEXP_REPLACE(COALESCE(`Mobile`, ''), '[^0-9]', ''), 10), COALESCE(`MiddlemanPortalId`, '')
      INTO v_mm_mob_prof, v_mm_code_prof FROM `MiddlemanProfiles` WHERE `UserId` = p_middleman_id OR `Id` = p_middleman_id LIMIT 1;

    SELECT `Id`, COALESCE(`MiddlemanPortalId`, '')
      INTO v_mm_row_id, v_mm_code_tbl FROM `Middleman` WHERE `UserId` = p_middleman_id LIMIT 1;

    -- Total Farmers: Portal Farmers (Users.Role='Farmer') + non-duplicate offline middleman_farmers
    SELECT
        (SELECT COUNT(*) FROM `Users` WHERE `Role` = 'Farmer')
        +
        (SELECT COUNT(*) FROM (
            SELECT DISTINCT LOWER(TRIM(mf.`mobile`)) COLLATE utf8mb4_unicode_ci AS mob_key
            FROM `middleman_farmers` mf
            WHERE mf.`middleman_id` = p_middleman_id
              AND mf.`mobile` IS NOT NULL AND TRIM(mf.`mobile`) <> ''
              AND NOT EXISTS (
                  SELECT 1 FROM `Users` u
                  WHERE u.`Role` = 'Farmer'
                    AND LOWER(TRIM(COALESCE(u.`Mobile`, ''))) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(mf.`mobile`)) COLLATE utf8mb4_unicode_ci
              )
        ) dedup_mob)
        +
        (SELECT COUNT(*) FROM `middleman_farmers` mf
         WHERE mf.`middleman_id` = p_middleman_id
           AND (mf.`mobile` IS NULL OR TRIM(mf.`mobile`) = ''))
    INTO v_total_farmers;

    -- Total Vendors: Portal Vendors (Users.Role='Vendor') + non-duplicate offline middleman_vendors
    SELECT
        (SELECT COUNT(*) FROM `Users` WHERE `Role` = 'Vendor')
        +
        (SELECT COUNT(*) FROM (
            SELECT DISTINCT LOWER(TRIM(mv.`mobile`)) COLLATE utf8mb4_unicode_ci AS mob_key
            FROM `middleman_vendors` mv
            WHERE mv.`middleman_id` = p_middleman_id
              AND mv.`mobile` IS NOT NULL AND TRIM(mv.`mobile`) <> ''
              AND NOT EXISTS (
                  SELECT 1 FROM `Users` u
                  WHERE u.`Role` = 'Vendor'
                    AND LOWER(TRIM(COALESCE(u.`Mobile`, ''))) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(mv.`mobile`)) COLLATE utf8mb4_unicode_ci
              )
        ) dedup_mob)
        +
        (SELECT COUNT(*) FROM `middleman_vendors` mv
         WHERE mv.`middleman_id` = p_middleman_id
           AND (mv.`mobile` IS NULL OR TRIM(mv.`mobile`) = ''))
    INTO v_total_vendors;

    -- Total Customers: Portal Customers (Users.Role='Customer') + non-duplicate offline middleman_customers
    SELECT
        (SELECT COUNT(*) FROM `Users` WHERE `Role` = 'Customer')
        +
        (SELECT COUNT(*) FROM (
            SELECT DISTINCT LOWER(TRIM(mc.`mobile`)) COLLATE utf8mb4_unicode_ci AS mob_key
            FROM `middleman_customers` mc
            WHERE mc.`middleman_id` = p_middleman_id
              AND mc.`mobile` IS NOT NULL AND TRIM(mc.`mobile`) <> ''
              AND NOT EXISTS (
                  SELECT 1 FROM `Users` u
                  WHERE u.`Role` = 'Customer'
                    AND LOWER(TRIM(COALESCE(u.`Mobile`, ''))) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(mc.`mobile`)) COLLATE utf8mb4_unicode_ci
              )
        ) dedup_mob)
        +
        (SELECT COUNT(*) FROM `middleman_customers` mc
         WHERE mc.`middleman_id` = p_middleman_id
           AND (mc.`mobile` IS NULL OR TRIM(mc.`mobile`) = ''))
    INTO v_total_customers;

    -- Confirmed Purchases (middleman_purchases + farmer_my_sales + farmer_sell_products, deduplicated)
    SELECT COUNT(*), COALESCE(SUM(p_src.`amt`), 0.00)
      INTO v_total_purchases_count, v_total_purchase_value
      FROM (
          SELECT mp.`total_amount` AS `amt`
            FROM `middleman_purchases` mp
           WHERE mp.`middleman_id` = p_middleman_id
             AND LOWER(COALESCE(mp.`status`, '')) NOT IN ('rejected', 'cancelled')
             AND LOWER(COALESCE(mp.`otp_status`, '')) NOT IN ('rejected', 'cancelled')
             AND (
                 LOWER(COALESCE(mp.`otp_status`, '')) IN ('verified', 'confirmed')
                 OR LOWER(COALESCE(mp.`status`, '')) IN ('completed', 'confirmed', 'accepted', 'processing', 'packed', 'shipped', 'dispatched', 'in transit', 'delivered')
                 OR EXISTS (
                     SELECT 1 FROM `farmer_my_sales` fms
                      WHERE fms.`is_active` = 1 AND LOWER(COALESCE(fms.`buyer_category`, '')) = 'middleman'
                        AND LOWER(TRIM(fms.`sale_code`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(mp.`purchase_code`)) COLLATE utf8mb4_unicode_ci
                        AND LOWER(COALESCE(fms.`status`, '')) NOT IN ('rejected', 'cancelled')
                 )
             )
          UNION ALL
          SELECT fms.`total_revenue` AS `amt`
            FROM `farmer_my_sales` fms
           WHERE fms.`is_active` = 1
             AND LOWER(COALESCE(fms.`buyer_category`, '')) = 'middleman'
             AND LOWER(COALESCE(fms.`status`, '')) IN ('accepted', 'confirmed', 'completed', 'processing', 'packed', 'shipped', 'dispatched', 'in transit', 'delivered')
             AND RIGHT(REGEXP_REPLACE(COALESCE(fms.`buyer_mobile`, ''), '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci IN (v_mm_mob_user, v_mm_mob_prof)
             AND RIGHT(REGEXP_REPLACE(COALESCE(fms.`buyer_mobile`, ''), '[^0-9]', ''), 10) <> ''
             AND NOT EXISTS (
                 SELECT 1 FROM `middleman_purchases` mp2
                  WHERE mp2.`middleman_id` = p_middleman_id
                    AND LOWER(TRIM(mp2.`purchase_code`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(fms.`sale_code`)) COLLATE utf8mb4_unicode_ci
             )
          UNION ALL
          SELECT fsp.`total_amount` AS `amt`
            FROM `farmer_sell_products` fsp
           WHERE fsp.`is_active` = 1
             AND LOWER(COALESCE(fsp.`buyer_category`, '')) = 'middleman'
             AND LOWER(COALESCE(fsp.`status`, '')) NOT IN ('rejected', 'cancelled')
             AND (LOWER(COALESCE(fsp.`status`, '')) IN ('accepted', 'confirmed', 'completed', 'processing', 'packed', 'shipped', 'dispatched', 'in transit', 'delivered')
                  OR LOWER(COALESCE(fsp.`otp_status`, '')) IN ('verified', 'confirmed'))
             AND RIGHT(REGEXP_REPLACE(COALESCE(fsp.`buyer_mobile`, ''), '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci IN (v_mm_mob_user, v_mm_mob_prof)
             AND RIGHT(REGEXP_REPLACE(COALESCE(fsp.`buyer_mobile`, ''), '[^0-9]', ''), 10) <> ''
             AND NOT EXISTS (
                 SELECT 1 FROM `middleman_purchases` mp3
                  WHERE mp3.`middleman_id` = p_middleman_id
                    AND LOWER(TRIM(mp3.`purchase_code`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(fsp.`sale_code`)) COLLATE utf8mb4_unicode_ci
             )
             AND NOT EXISTS (
                 SELECT 1 FROM `farmer_my_sales` fms2
                  WHERE fms2.`is_active` = 1 AND LOWER(COALESCE(fms2.`buyer_category`, '')) = 'middleman'
                    AND LOWER(COALESCE(fms2.`status`, '')) IN ('accepted', 'confirmed', 'completed', 'processing', 'packed', 'shipped', 'dispatched', 'in transit', 'delivered')
                    AND LOWER(TRIM(fms2.`sale_code`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(fsp.`sale_code`)) COLLATE utf8mb4_unicode_ci
             )
      ) p_src;

    -- Confirmed Sales (Vendor + Customer direct & portal orders, deduplicated)
    SELECT COUNT(*), COALESCE(SUM(s_src.`amt`), 0.00), COALESCE(SUM(s_src.`leg_cogs`), 0.00)
      INTO v_total_sales_count, v_total_sales_value, v_legacy_cogs
      FROM (
          SELECT mvs.`total_amount` AS `amt`, mvs.`cogs` AS `leg_cogs`
            FROM `middleman_vendor_sales` mvs
           WHERE mvs.`middleman_id` = p_middleman_id
             AND LOWER(COALESCE(mvs.`status`, '')) NOT IN ('rejected', 'cancelled')
             AND LOWER(COALESCE(mvs.`otp_status`, '')) NOT IN ('rejected', 'cancelled')
             AND (
                 LOWER(COALESCE(mvs.`otp_status`, '')) IN ('verified', 'confirmed')
                 OR LOWER(COALESCE(mvs.`status`, '')) IN ('completed', 'confirmed', 'accepted', 'processing', 'packed', 'shipped', 'dispatched', 'in transit', 'delivered')
                 OR EXISTS (
                     SELECT 1 FROM `vp_otp_confirmations` vo
                      WHERE vo.`party_category` = 'Middleman'
                        AND LOWER(TRIM(vo.`transaction_code`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(mvs.`sale_id`)) COLLATE utf8mb4_unicode_ci
                        AND LOWER(COALESCE(vo.`otp_status`, '')) IN ('verified', 'confirmed')
                 )
             )
          UNION ALL
          SELECT DISTINCT vp_ord.`TotalAmount` AS `amt`, 0.00 AS `leg_cogs`
            FROM (
                SELECT vp.`Id`, vp.`PurchaseCode`, vp.`TotalAmount`
                  FROM `vendor_middleman_purchases` vp
                  INNER JOIN `vendor_middlemen` vm ON vm.`Id` = vp.`MiddlemanId`
                 WHERE COALESCE(vp.`PaymentStatus`, '') <> 'Draft'
                   AND (
                       EXISTS (
                           SELECT 1 FROM `vendor_middleman_links` vml
                            WHERE vml.`VendorMiddlemanId` = vm.`Id`
                              AND (vml.`MiddlemanId` = p_middleman_id OR (v_mm_row_id > 0 AND vml.`MiddlemanId` = v_mm_row_id))
                       )
                       OR (v_mm_mob_user <> '' AND RIGHT(REGEXP_REPLACE(COALESCE(vm.`MobileNumber`, ''), '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci = v_mm_mob_user)
                       OR (v_mm_mob_prof <> '' AND RIGHT(REGEXP_REPLACE(COALESCE(vm.`MobileNumber`, ''), '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci = v_mm_mob_prof)
                       OR (v_mm_code_prof <> '' AND LOWER(TRIM(COALESCE(vm.`MiddlemanCode`, ''))) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_mm_code_prof)) COLLATE utf8mb4_unicode_ci)
                       OR (v_mm_code_tbl <> '' AND LOWER(TRIM(COALESCE(vm.`MiddlemanCode`, ''))) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_mm_code_tbl)) COLLATE utf8mb4_unicode_ci)
                   )
                   AND LOWER(COALESCE(vp.`OrderStatus`, '')) NOT IN ('rejected', 'cancelled')
                   AND (
                       LOWER(COALESCE(vp.`OrderStatus`, '')) IN ('accepted', 'confirmed', 'processing', 'packed', 'shipped', 'dispatched', 'in transit', 'delivered', 'completed')
                       OR EXISTS (
                           SELECT 1 FROM `vp_otp_confirmations` vo2
                            WHERE vo2.`party_category` = 'Middleman'
                              AND LOWER(TRIM(vo2.`transaction_code`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(vp.`PurchaseCode`)) COLLATE utf8mb4_unicode_ci
                              AND LOWER(COALESCE(vo2.`otp_status`, '')) IN ('verified', 'confirmed')
                       )
                   )
                   AND NOT EXISTS (
                       SELECT 1 FROM `middleman_vendor_sales` mvs2
                        WHERE mvs2.`middleman_id` = p_middleman_id
                          AND LOWER(TRIM(mvs2.`sale_id`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(vp.`PurchaseCode`)) COLLATE utf8mb4_unicode_ci
                   )
            ) vp_ord
          UNION ALL
          SELECT ms.`total_amount` AS `amt`, ms.`cogs` AS `leg_cogs`
            FROM `middleman_sales` ms
           WHERE ms.`middleman_id` = p_middleman_id
             AND LOWER(COALESCE(ms.`buyer_type`, '')) = 'customer'
             AND LOWER(COALESCE(ms.`status`, '')) NOT IN ('rejected', 'cancelled')
             AND LOWER(COALESCE(ms.`otp_status`, '')) NOT IN ('rejected', 'cancelled')
             AND (
                 LOWER(COALESCE(ms.`otp_status`, '')) IN ('verified', 'confirmed')
                 OR LOWER(COALESCE(ms.`status`, '')) IN ('completed', 'confirmed', 'accepted', 'processing', 'packed', 'shipped', 'dispatched', 'in transit', 'delivered')
             )
          UNION ALL
          SELECT v.`total_amount` AS `amt`, 0.00 AS `leg_cogs`
            FROM `vp_sales` v
           WHERE v.`middleman_id` = p_middleman_id
             AND v.`vendor_id` = 0
             AND LOWER(COALESCE(v.`order_status`, '')) <> 'draft'
             AND LOWER(COALESCE(v.`order_status`, '')) NOT IN ('rejected', 'cancelled')
             AND LOWER(COALESCE(v.`otp_status`, '')) NOT IN ('rejected', 'cancelled')
             AND (
                 LOWER(COALESCE(v.`order_status`, '')) IN ('accepted', 'confirmed', 'processing', 'packed', 'shipped', 'dispatched', 'in transit', 'delivered', 'completed')
                 OR LOWER(COALESCE(v.`otp_status`, '')) IN ('verified', 'confirmed')
             )
             AND NOT EXISTS (
                 SELECT 1 FROM `middleman_sales` ms2
                  WHERE ms2.`middleman_id` = p_middleman_id
                    AND LOWER(TRIM(ms2.`sale_code`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v.`sale_code`)) COLLATE utf8mb4_unicode_ci
             )
      ) s_src;

    SELECT COALESCE(ROUND(SUM(mim.`quantity` * mi.`average_cost`), 2), 0.00)
      INTO v_mov_cogs
      FROM `middleman_inventory_movements` mim
      INNER JOIN `middleman_inventory` mi ON mi.`id` = mim.`inventory_id`
     WHERE mim.`middleman_id` = p_middleman_id
       AND mim.`direction` = 'OUT';

    SET v_total_cogs = IF(v_mov_cogs > 0, v_mov_cogs, COALESCE(v_legacy_cogs, 0.00));

    SELECT COALESCE(SUM(`available_quantity`), 0.00)
      INTO v_available_inventory
      FROM `middleman_inventory`
     WHERE `middleman_id` = p_middleman_id;

    SELECT
        COALESCE(SUM(CASE WHEN LOWER(`party_category`) IN ('vendor', 'customer') AND LOWER(COALESCE(`status`, '')) NOT IN ('paid', 'cancelled')
            THEN `outstanding_amount` ELSE 0.00 END), 0.00),
        COALESCE(SUM(CASE WHEN LOWER(`party_category`) IN ('farmer', 'logistics', 'transporter', 'service provider') AND LOWER(COALESCE(`status`, '')) NOT IN ('paid', 'cancelled')
            THEN `outstanding_amount` ELSE 0.00 END), 0.00),
        COALESCE(SUM(CASE WHEN LOWER(`party_category`) IN ('vendor', 'customer')
            THEN `settled_amount` ELSE 0.00 END), 0.00),
        COALESCE(SUM(CASE WHEN LOWER(`party_category`) IN ('farmer', 'logistics', 'transporter', 'service provider')
            THEN `settled_amount` ELSE 0.00 END), 0.00)
      INTO v_expected_receivables, v_expected_payables, v_amount_received, v_amount_paid
      FROM `middleman_ledger`
     WHERE `middleman_id` = p_middleman_id;

    SELECT COUNT(*) INTO v_pending_confirmations
      FROM `middleman_confirmations`
     WHERE `middleman_id` = p_middleman_id
       AND LOWER(`otp_status`) = 'pending';

    SELECT COUNT(*) INTO v_unread_notifications
      FROM `MiddlemanNotifications`
     WHERE `UserId` = p_middleman_id
       AND `IsRead` = 0;

    SELECT
        v_total_farmers AS TotalFarmers,
        v_total_vendors AS TotalVendors,
        v_total_customers AS TotalCustomers,
        v_total_purchases_count AS TotalPurchasesCount,
        v_total_sales_count AS TotalSalesCount,
        v_available_inventory AS AvailableInventory,
        v_available_inventory AS AvailableInventoryUnits,
        v_available_inventory AS TotalAvailableInventory,
        v_available_inventory AS TotalStockQuantity,
        v_total_purchase_value AS TotalPurchaseValue,
        v_total_sales_value AS TotalSalesValue,
        v_expected_receivables AS ExpectedReceivables,
        v_expected_payables AS ExpectedPayables,
        v_amount_received AS AmountReceived,
        v_amount_paid AS AmountPaid,
        v_total_cogs AS TotalCogs,
        v_total_sales_value - v_total_cogs AS GrossProfit,
        CASE WHEN v_total_sales_value > 0
            THEN ROUND((v_total_sales_value - v_total_cogs) / v_total_sales_value * 100, 1)
            ELSE 0.00
        END AS MarginPercentage,
        v_expected_receivables - v_expected_payables AS NetOutstanding,
        v_pending_confirmations AS PendingConfirmationsCount,
        v_unread_notifications AS UnreadNotificationsCount,
        v_total_farmers AS ActiveFarmersCount,
        v_total_vendors AS ActiveVendorsCount,
        v_total_customers AS ActiveCustomersCount;
END$$

-- ----------------------------------------------------------------------------
-- 8. Fix `sp_MiddlemanGetPurchaseVsSalesComparison` (All Cross-Portal Sources)
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_MiddlemanGetPurchaseVsSalesComparison`$$
CREATE PROCEDURE `sp_MiddlemanGetPurchaseVsSalesComparison`(IN p_middleman_id BIGINT)
BEGIN
    DECLARE v_mm_mob_user VARCHAR(20) COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_mm_mob_prof VARCHAR(20) COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_mm_code_prof VARCHAR(50) COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_mm_code_tbl VARCHAR(50) COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_mm_row_id BIGINT DEFAULT 0;

    SELECT RIGHT(REGEXP_REPLACE(COALESCE(`Mobile`, ''), '[^0-9]', ''), 10)
      INTO v_mm_mob_user FROM `Users` WHERE `Id` = p_middleman_id LIMIT 1;

    SELECT RIGHT(REGEXP_REPLACE(COALESCE(`Mobile`, ''), '[^0-9]', ''), 10), COALESCE(`MiddlemanPortalId`, '')
      INTO v_mm_mob_prof, v_mm_code_prof FROM `MiddlemanProfiles` WHERE `UserId` = p_middleman_id OR `Id` = p_middleman_id LIMIT 1;

    SELECT `Id`, COALESCE(`MiddlemanPortalId`, '')
      INTO v_mm_row_id, v_mm_code_tbl FROM `Middleman` WHERE `UserId` = p_middleman_id LIMIT 1;

    SELECT * FROM (
        SELECT
            DATE_FORMAT(t.TransactionDate, '%b') AS Month,
            DATE_FORMAT(t.TransactionDate, '%Y-%m') AS MonthKey,
            DATE_FORMAT(t.TransactionDate, '%b %Y') AS MonthLabel,
            SUM(CASE WHEN t.TransactionType = 'Farmer Purchase' THEN t.Amount ELSE 0.00 END) AS Purchases,
            SUM(CASE WHEN t.TransactionType = 'Farmer Purchase' THEN t.Amount ELSE 0.00 END) AS FarmerPurchases,
            SUM(CASE WHEN t.TransactionType = 'Vendor Sale' THEN t.Amount ELSE 0.00 END) AS VendorSales,
            SUM(CASE WHEN t.TransactionType = 'Customer Sale' THEN t.Amount ELSE 0.00 END) AS CustomerSales,
            SUM(CASE WHEN t.TransactionType IN ('Vendor Sale', 'Customer Sale') THEN t.Amount ELSE 0.00 END) AS TotalSales,
            COUNT(*) AS TransactionCount
        FROM (
            SELECT mp.`purchase_date` AS TransactionDate, 'Farmer Purchase' AS TransactionType, mp.`total_amount` AS Amount
              FROM `middleman_purchases` mp
             WHERE mp.`middleman_id` = p_middleman_id
               AND LOWER(COALESCE(mp.`status`, '')) NOT IN ('rejected', 'cancelled')
               AND LOWER(COALESCE(mp.`otp_status`, '')) NOT IN ('rejected', 'cancelled')
               AND (
                   LOWER(COALESCE(mp.`otp_status`, '')) IN ('verified', 'confirmed')
                   OR LOWER(COALESCE(mp.`status`, '')) IN ('completed', 'confirmed', 'accepted', 'processing', 'packed', 'shipped', 'dispatched', 'in transit', 'delivered')
                   OR EXISTS (
                       SELECT 1 FROM `farmer_my_sales` fms
                        WHERE fms.`is_active` = 1 AND LOWER(COALESCE(fms.`buyer_category`, '')) = 'middleman'
                          AND LOWER(TRIM(fms.`sale_code`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(mp.`purchase_code`)) COLLATE utf8mb4_unicode_ci
                          AND LOWER(COALESCE(fms.`status`, '')) NOT IN ('rejected', 'cancelled')
                   )
               )
            UNION ALL
            SELECT COALESCE(DATE(fms.`confirmed_at`), DATE(fms.`created_at`)), 'Farmer Purchase', fms.`total_revenue`
              FROM `farmer_my_sales` fms
             WHERE fms.`is_active` = 1
               AND LOWER(COALESCE(fms.`buyer_category`, '')) = 'middleman'
               AND LOWER(COALESCE(fms.`status`, '')) IN ('accepted', 'confirmed', 'completed', 'processing', 'packed', 'shipped', 'dispatched', 'in transit', 'delivered')
               AND RIGHT(REGEXP_REPLACE(COALESCE(fms.`buyer_mobile`, ''), '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci IN (v_mm_mob_user, v_mm_mob_prof)
               AND RIGHT(REGEXP_REPLACE(COALESCE(fms.`buyer_mobile`, ''), '[^0-9]', ''), 10) <> ''
               AND NOT EXISTS (
                   SELECT 1 FROM `middleman_purchases` mp2
                    WHERE mp2.`middleman_id` = p_middleman_id
                      AND LOWER(TRIM(mp2.`purchase_code`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(fms.`sale_code`)) COLLATE utf8mb4_unicode_ci
               )
            UNION ALL
            SELECT COALESCE(DATE(fsp.`confirmed_at`), DATE(fsp.`created_at`)), 'Farmer Purchase', fsp.`total_amount`
              FROM `farmer_sell_products` fsp
             WHERE fsp.`is_active` = 1
               AND LOWER(COALESCE(fsp.`buyer_category`, '')) = 'middleman'
               AND LOWER(COALESCE(fsp.`status`, '')) NOT IN ('rejected', 'cancelled')
               AND (LOWER(COALESCE(fsp.`status`, '')) IN ('accepted', 'confirmed', 'completed', 'processing', 'packed', 'shipped', 'dispatched', 'in transit', 'delivered')
                    OR LOWER(COALESCE(fsp.`otp_status`, '')) IN ('verified', 'confirmed'))
               AND RIGHT(REGEXP_REPLACE(COALESCE(fsp.`buyer_mobile`, ''), '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci IN (v_mm_mob_user, v_mm_mob_prof)
               AND RIGHT(REGEXP_REPLACE(COALESCE(fsp.`buyer_mobile`, ''), '[^0-9]', ''), 10) <> ''
               AND NOT EXISTS (
                   SELECT 1 FROM `middleman_purchases` mp3
                    WHERE mp3.`middleman_id` = p_middleman_id
                      AND LOWER(TRIM(mp3.`purchase_code`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(fsp.`sale_code`)) COLLATE utf8mb4_unicode_ci
               )
               AND NOT EXISTS (
                   SELECT 1 FROM `farmer_my_sales` fms2
                    WHERE fms2.`is_active` = 1 AND LOWER(COALESCE(fms2.`buyer_category`, '')) = 'middleman'
                      AND LOWER(COALESCE(fms2.`status`, '')) IN ('accepted', 'confirmed', 'completed', 'processing', 'packed', 'shipped', 'dispatched', 'in transit', 'delivered')
                      AND LOWER(TRIM(fms2.`sale_code`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(fsp.`sale_code`)) COLLATE utf8mb4_unicode_ci
               )
            UNION ALL
            SELECT mvs.`sales_date`, 'Vendor Sale', mvs.`total_amount`
              FROM `middleman_vendor_sales` mvs
             WHERE mvs.`middleman_id` = p_middleman_id
               AND LOWER(COALESCE(mvs.`status`, '')) NOT IN ('rejected', 'cancelled')
               AND LOWER(COALESCE(mvs.`otp_status`, '')) NOT IN ('rejected', 'cancelled')
               AND (
                   LOWER(COALESCE(mvs.`otp_status`, '')) IN ('verified', 'confirmed')
                   OR LOWER(COALESCE(mvs.`status`, '')) IN ('completed', 'confirmed', 'accepted', 'processing', 'packed', 'shipped', 'dispatched', 'in transit', 'delivered')
                   OR EXISTS (
                       SELECT 1 FROM `vp_otp_confirmations` vo
                        WHERE vo.`party_category` = 'Middleman'
                          AND LOWER(TRIM(vo.`transaction_code`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(mvs.`sale_id`)) COLLATE utf8mb4_unicode_ci
                          AND LOWER(COALESCE(vo.`otp_status`, '')) IN ('verified', 'confirmed')
                   )
               )
            UNION ALL
            SELECT DISTINCT vp_ord.`PurchaseDate`, 'Vendor Sale', vp_ord.`TotalAmount`
              FROM (
                  SELECT vp.`Id`, vp.`PurchaseDate`, vp.`TotalAmount`
                    FROM `vendor_middleman_purchases` vp
                    INNER JOIN `vendor_middlemen` vm ON vm.`Id` = vp.`MiddlemanId`
                   WHERE COALESCE(vp.`PaymentStatus`, '') <> 'Draft'
                     AND (
                         EXISTS (
                             SELECT 1 FROM `vendor_middleman_links` vml
                              WHERE vml.`VendorMiddlemanId` = vm.`Id`
                                AND (vml.`MiddlemanId` = p_middleman_id OR (v_mm_row_id > 0 AND vml.`MiddlemanId` = v_mm_row_id))
                         )
                         OR (v_mm_mob_user <> '' AND RIGHT(REGEXP_REPLACE(COALESCE(vm.`MobileNumber`, ''), '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci = v_mm_mob_user)
                         OR (v_mm_mob_prof <> '' AND RIGHT(REGEXP_REPLACE(COALESCE(vm.`MobileNumber`, ''), '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci = v_mm_mob_prof)
                         OR (v_mm_code_prof <> '' AND LOWER(TRIM(COALESCE(vm.`MiddlemanCode`, ''))) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_mm_code_prof)) COLLATE utf8mb4_unicode_ci)
                         OR (v_mm_code_tbl <> '' AND LOWER(TRIM(COALESCE(vm.`MiddlemanCode`, ''))) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_mm_code_tbl)) COLLATE utf8mb4_unicode_ci)
                     )
                     AND LOWER(COALESCE(vp.`OrderStatus`, '')) NOT IN ('rejected', 'cancelled')
                     AND (
                         LOWER(COALESCE(vp.`OrderStatus`, '')) IN ('accepted', 'confirmed', 'processing', 'packed', 'shipped', 'dispatched', 'in transit', 'delivered', 'completed')
                         OR EXISTS (
                             SELECT 1 FROM `vp_otp_confirmations` vo2
                              WHERE vo2.`party_category` = 'Middleman'
                                AND LOWER(TRIM(vo2.`transaction_code`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(vp.`PurchaseCode`)) COLLATE utf8mb4_unicode_ci
                                AND LOWER(COALESCE(vo2.`otp_status`, '')) IN ('verified', 'confirmed')
                         )
                     )
                     AND NOT EXISTS (
                         SELECT 1 FROM `middleman_vendor_sales` mvs2
                          WHERE mvs2.`middleman_id` = p_middleman_id
                            AND LOWER(TRIM(mvs2.`sale_id`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(vp.`PurchaseCode`)) COLLATE utf8mb4_unicode_ci
                     )
              ) vp_ord
            UNION ALL
            SELECT ms.`sale_date`, 'Customer Sale', ms.`total_amount`
              FROM `middleman_sales` ms
             WHERE ms.`middleman_id` = p_middleman_id
               AND LOWER(COALESCE(ms.`buyer_type`, '')) = 'customer'
               AND LOWER(COALESCE(ms.`status`, '')) NOT IN ('rejected', 'cancelled')
               AND LOWER(COALESCE(ms.`otp_status`, '')) NOT IN ('rejected', 'cancelled')
               AND (
                   LOWER(COALESCE(ms.`otp_status`, '')) IN ('verified', 'confirmed')
                   OR LOWER(COALESCE(ms.`status`, '')) IN ('completed', 'confirmed', 'accepted', 'processing', 'packed', 'shipped', 'dispatched', 'in transit', 'delivered')
               )
            UNION ALL
            SELECT v.`sale_date`, 'Customer Sale', v.`total_amount`
              FROM `vp_sales` v
             WHERE v.`middleman_id` = p_middleman_id
               AND v.`vendor_id` = 0
               AND LOWER(COALESCE(v.`order_status`, '')) <> 'draft'
               AND LOWER(COALESCE(v.`order_status`, '')) NOT IN ('rejected', 'cancelled')
               AND LOWER(COALESCE(v.`otp_status`, '')) NOT IN ('rejected', 'cancelled')
               AND (
                   LOWER(COALESCE(v.`order_status`, '')) IN ('accepted', 'confirmed', 'processing', 'packed', 'shipped', 'dispatched', 'in transit', 'delivered', 'completed')
                   OR LOWER(COALESCE(v.`otp_status`, '')) IN ('verified', 'confirmed')
               )
               AND NOT EXISTS (
                   SELECT 1 FROM `middleman_sales` ms2
                    WHERE ms2.`middleman_id` = p_middleman_id
                      AND LOWER(TRIM(ms2.`sale_code`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v.`sale_code`)) COLLATE utf8mb4_unicode_ci
               )
        ) t
        GROUP BY DATE_FORMAT(t.TransactionDate, '%Y-%m'), DATE_FORMAT(t.TransactionDate, '%b %Y'), DATE_FORMAT(t.TransactionDate, '%b')
        ORDER BY MonthKey DESC
        LIMIT 6
    ) latest_months
    ORDER BY MonthKey ASC;
END$$

-- ----------------------------------------------------------------------------
-- 9. Fix `sp_MiddlemanGetRecentTransactions` (Cross-Portal + Cancelled Status)
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_MiddlemanGetRecentTransactions`$$
CREATE PROCEDURE `sp_MiddlemanGetRecentTransactions`(
    IN p_middleman_id BIGINT,
    IN p_limit INT
)
BEGIN
    DECLARE v_limit INT DEFAULT 10;
    DECLARE v_mm_mob_user VARCHAR(20) COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_mm_mob_prof VARCHAR(20) COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_mm_code_prof VARCHAR(50) COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_mm_code_tbl VARCHAR(50) COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_mm_row_id BIGINT DEFAULT 0;

    IF p_limit IS NOT NULL AND p_limit > 0 THEN
        SET v_limit = p_limit;
    END IF;

    SELECT RIGHT(REGEXP_REPLACE(COALESCE(`Mobile`, ''), '[^0-9]', ''), 10)
      INTO v_mm_mob_user FROM `Users` WHERE `Id` = p_middleman_id LIMIT 1;

    SELECT RIGHT(REGEXP_REPLACE(COALESCE(`Mobile`, ''), '[^0-9]', ''), 10), COALESCE(`MiddlemanPortalId`, '')
      INTO v_mm_mob_prof, v_mm_code_prof FROM `MiddlemanProfiles` WHERE `UserId` = p_middleman_id OR `Id` = p_middleman_id LIMIT 1;

    SELECT `Id`, COALESCE(`MiddlemanPortalId`, '')
      INTO v_mm_row_id, v_mm_code_tbl FROM `Middleman` WHERE `UserId` = p_middleman_id LIMIT 1;

    SELECT
        t.Id,
        t.TxnId,
        t.SaleId,
        t.PurchaseId,
        t.TxnId AS TransactionId,
        t.TxnId AS TransactionReference,
        DATE_FORMAT(t.TransactionDate, '%d %b %Y') AS Date,
        t.TransactionDate,
        t.TransactionDate AS SalesDate,
        t.TransactionDate AS PurchaseDate,
        t.TransactionType AS Type,
        t.TransactionType,
        t.PartyName,
        t.FarmerName,
        t.VendorName,
        t.CustomerName,
        t.BusinessName,
        t.CropName AS Crop,
        t.CropName,
        t.CropName AS ProductName,
        t.Variety,
        t.Quantity,
        t.Unit,
        t.Rate,
        t.TotalAmount,
        t.TotalAmount AS FinalAmount,
        t.TotalAmount AS Amount,
        t.OtpStatus,
        DATE_FORMAT(t.PaymentDueDate, '%d %b %Y') AS PaymentDue,
        t.PaymentDueDate AS ExpectedPaymentDate,
        t.Status,
        COALESCE(l.`settled_amount`, t.FallbackPaid, 0.00) AS PaidAmount,
        CASE
            WHEN LOWER(COALESCE(t.Status, '')) IN ('rejected', 'cancelled')
              OR LOWER(COALESCE(t.OtpStatus, '')) IN ('rejected', 'cancelled')
            THEN 0.00
            ELSE COALESCE(l.`outstanding_amount`, GREATEST(0.00, t.TotalAmount - COALESCE(t.FallbackPaid, 0.00)))
        END AS OutstandingAmount,
        CASE
            WHEN LOWER(COALESCE(t.Status, '')) IN ('rejected', 'cancelled')
              OR LOWER(COALESCE(t.OtpStatus, '')) IN ('rejected', 'cancelled')
            THEN 'Cancelled'
            WHEN COALESCE(l.`outstanding_amount`, GREATEST(0.00, t.TotalAmount - COALESCE(t.FallbackPaid, 0.00))) <= 0.001 AND t.TotalAmount > 0
            THEN 'Paid'
            WHEN COALESCE(l.`settled_amount`, t.FallbackPaid, 0.00) > 0
            THEN 'Partially Paid'
            ELSE 'Unpaid'
        END AS PaymentStatus,
        IF(LOWER(t.OtpStatus) = 'pending', 'Verify', 'View') AS Action
    FROM (
        SELECT
            p.`id` AS Id,
            p.`purchase_code` COLLATE utf8mb4_unicode_ci AS TxnId,
            CAST(NULL AS CHAR(50)) COLLATE utf8mb4_unicode_ci AS SaleId,
            p.`purchase_code` COLLATE utf8mb4_unicode_ci AS PurchaseId,
            p.`purchase_date` AS TransactionDate,
            'Farmer Purchase' COLLATE utf8mb4_unicode_ci AS TransactionType,
            p.`farmer_name` COLLATE utf8mb4_unicode_ci AS PartyName,
            p.`farmer_name` COLLATE utf8mb4_unicode_ci AS FarmerName,
            CAST(NULL AS CHAR(150)) COLLATE utf8mb4_unicode_ci AS VendorName,
            CAST(NULL AS CHAR(150)) COLLATE utf8mb4_unicode_ci AS CustomerName,
            CAST(NULL AS CHAR(150)) COLLATE utf8mb4_unicode_ci AS BusinessName,
            p.`crop_name` COLLATE utf8mb4_unicode_ci AS CropName,
            p.`variety` COLLATE utf8mb4_unicode_ci AS Variety,
            p.`quantity` AS Quantity,
            p.`unit` COLLATE utf8mb4_unicode_ci AS Unit,
            p.`rate` AS Rate,
            p.`total_amount` AS TotalAmount,
            p.`otp_status` COLLATE utf8mb4_unicode_ci AS OtpStatus,
            p.`expected_payment_date` AS PaymentDueDate,
            p.`status` COLLATE utf8mb4_unicode_ci AS Status,
            0.00 AS FallbackPaid
        FROM `middleman_purchases` p
        WHERE p.`middleman_id` = p_middleman_id

        UNION ALL

        SELECT
            fms.`id`,
            fms.`sale_code` COLLATE utf8mb4_unicode_ci,
            NULL,
            fms.`sale_code` COLLATE utf8mb4_unicode_ci,
            COALESCE(DATE(fms.`confirmed_at`), DATE(fms.`created_at`)),
            'Farmer Purchase',
            COALESCE(u.`FullName`, f.`FarmName`, 'Farmer') COLLATE utf8mb4_unicode_ci,
            COALESCE(u.`FullName`, f.`FarmName`, 'Farmer') COLLATE utf8mb4_unicode_ci,
            NULL, NULL, NULL,
            fms.`crop_name` COLLATE utf8mb4_unicode_ci,
            COALESCE(fms.`crop_variety`, 'Standard') COLLATE utf8mb4_unicode_ci,
            fms.`quantity_dispatched`,
            COALESCE(fms.`unit`, 'Quintal') COLLATE utf8mb4_unicode_ci,
            fms.`selling_rate`,
            fms.`total_revenue`,
            'Confirmed',
            fms.`expected_payment_date`,
            fms.`status` COLLATE utf8mb4_unicode_ci,
            0.00
        FROM `farmer_my_sales` fms
        LEFT JOIN `Farmers` f ON f.`Id` = fms.`farmer_id`
        LEFT JOIN `Users` u ON u.`Id` = f.`UserId`
        WHERE fms.`is_active` = 1
          AND LOWER(COALESCE(fms.`buyer_category`, '')) = 'middleman'
          AND RIGHT(REGEXP_REPLACE(COALESCE(fms.`buyer_mobile`, ''), '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci IN (v_mm_mob_user, v_mm_mob_prof)
          AND RIGHT(REGEXP_REPLACE(COALESCE(fms.`buyer_mobile`, ''), '[^0-9]', ''), 10) <> ''
          AND NOT EXISTS (
              SELECT 1 FROM `middleman_purchases` mp2
               WHERE mp2.`middleman_id` = p_middleman_id
                 AND LOWER(TRIM(mp2.`purchase_code`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(fms.`sale_code`)) COLLATE utf8mb4_unicode_ci
          )

        UNION ALL

        SELECT
            s.`id`,
            s.`sale_id` COLLATE utf8mb4_unicode_ci,
            s.`sale_id` COLLATE utf8mb4_unicode_ci,
            NULL,
            s.`sales_date`,
            'Vendor Sale',
            COALESCE(s.`business_name`, s.`vendor_name`) COLLATE utf8mb4_unicode_ci,
            NULL,
            s.`vendor_name` COLLATE utf8mb4_unicode_ci,
            NULL,
            s.`business_name` COLLATE utf8mb4_unicode_ci,
            s.`crop_name` COLLATE utf8mb4_unicode_ci,
            s.`variety` COLLATE utf8mb4_unicode_ci,
            s.`quantity`,
            s.`unit` COLLATE utf8mb4_unicode_ci,
            s.`rate`,
            s.`total_amount`,
            s.`otp_status` COLLATE utf8mb4_unicode_ci,
            s.`expected_payment_date`,
            s.`status` COLLATE utf8mb4_unicode_ci,
            0.00
        FROM `middleman_vendor_sales` s
        WHERE s.`middleman_id` = p_middleman_id

        UNION ALL

        SELECT DISTINCT
            vp.`Id`,
            vp.`PurchaseCode` COLLATE utf8mb4_unicode_ci,
            vp.`PurchaseCode` COLLATE utf8mb4_unicode_ci,
            NULL,
            vp.`PurchaseDate`,
            'Vendor Sale',
            COALESCE(NULLIF(TRIM(vprof.`business_name`), ''), vu.`FullName`, 'Portal Vendor') COLLATE utf8mb4_unicode_ci,
            NULL,
            COALESCE(NULLIF(TRIM(vprof.`business_name`), ''), vu.`FullName`, 'Portal Vendor') COLLATE utf8mb4_unicode_ci,
            NULL,
            COALESCE(NULLIF(TRIM(vprof.`business_name`), ''), vu.`FullName`, 'Portal Vendor') COLLATE utf8mb4_unicode_ci,
            vp.`CropName` COLLATE utf8mb4_unicode_ci,
            COALESCE(vp.`CropVariety`, 'Standard') COLLATE utf8mb4_unicode_ci,
            vp.`Quantity`,
            vp.`Unit` COLLATE utf8mb4_unicode_ci,
            vp.`RatePerUnit`,
            vp.`TotalAmount`,
            IF(LOWER(COALESCE(vp.`OrderStatus`, '')) IN ('accepted', 'confirmed', 'processing', 'packed', 'shipped', 'dispatched', 'in transit', 'delivered', 'completed'), 'Confirmed', IF(LOWER(COALESCE(vp.`OrderStatus`, '')) IN ('rejected', 'cancelled'), 'Rejected', 'Pending')),
            DATE(vp.`PurchaseDate`),
            vp.`OrderStatus` COLLATE utf8mb4_unicode_ci,
            GREATEST(0.00, vp.`TotalAmount` - vp.`DueAmount`)
        FROM `vendor_middleman_purchases` vp
        INNER JOIN `vendor_middlemen` vm ON vm.`Id` = vp.`MiddlemanId`
        LEFT JOIN `Vendors` vtbl ON vtbl.`Id` = vm.`VendorId`
        LEFT JOIN `Users` vu ON vu.`Id` = vtbl.`UserId`
        LEFT JOIN `vendor_profiles` vprof ON vprof.`vendor_id` = vm.`VendorId`
        WHERE COALESCE(vp.`PaymentStatus`, '') <> 'Draft'
          AND (
              EXISTS (
                  SELECT 1 FROM `vendor_middleman_links` vml
                   WHERE vml.`VendorMiddlemanId` = vm.`Id`
                     AND (vml.`MiddlemanId` = p_middleman_id OR (v_mm_row_id > 0 AND vml.`MiddlemanId` = v_mm_row_id))
              )
              OR (v_mm_mob_user <> '' AND RIGHT(REGEXP_REPLACE(COALESCE(vm.`MobileNumber`, ''), '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci = v_mm_mob_user)
              OR (v_mm_mob_prof <> '' AND RIGHT(REGEXP_REPLACE(COALESCE(vm.`MobileNumber`, ''), '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci = v_mm_mob_prof)
              OR (v_mm_code_prof <> '' AND LOWER(TRIM(COALESCE(vm.`MiddlemanCode`, ''))) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_mm_code_prof)) COLLATE utf8mb4_unicode_ci)
              OR (v_mm_code_tbl <> '' AND LOWER(TRIM(COALESCE(vm.`MiddlemanCode`, ''))) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_mm_code_tbl)) COLLATE utf8mb4_unicode_ci)
          )
          AND NOT EXISTS (
              SELECT 1 FROM `middleman_vendor_sales` mvs2
               WHERE mvs2.`middleman_id` = p_middleman_id
                 AND LOWER(TRIM(mvs2.`sale_id`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(vp.`PurchaseCode`)) COLLATE utf8mb4_unicode_ci
          )

        UNION ALL

        SELECT
            c.`id`,
            c.`sale_code` COLLATE utf8mb4_unicode_ci,
            c.`sale_code` COLLATE utf8mb4_unicode_ci,
            NULL,
            c.`sale_date`,
            'Customer Sale',
            c.`buyer_name` COLLATE utf8mb4_unicode_ci,
            NULL, NULL,
            c.`buyer_name` COLLATE utf8mb4_unicode_ci,
            c.`buyer_name` COLLATE utf8mb4_unicode_ci,
            c.`crop_name` COLLATE utf8mb4_unicode_ci,
            c.`variety` COLLATE utf8mb4_unicode_ci,
            c.`quantity`,
            c.`unit` COLLATE utf8mb4_unicode_ci,
            c.`price_per_unit`,
            c.`total_amount`,
            c.`otp_status` COLLATE utf8mb4_unicode_ci,
            c.`expected_payment_date`,
            c.`status` COLLATE utf8mb4_unicode_ci,
            0.00
        FROM `middleman_sales` c
        WHERE c.`middleman_id` = p_middleman_id
          AND LOWER(COALESCE(c.`buyer_type`, '')) = 'customer'

        UNION ALL

        SELECT
            v.`id`,
            COALESCE(NULLIF(TRIM(v.`order_code`), ''), v.`sale_code`) COLLATE utf8mb4_unicode_ci,
            COALESCE(NULLIF(TRIM(v.`order_code`), ''), v.`sale_code`) COLLATE utf8mb4_unicode_ci,
            NULL,
            v.`sale_date`,
            'Customer Sale',
            v.`customer_name` COLLATE utf8mb4_unicode_ci,
            NULL, NULL,
            v.`customer_name` COLLATE utf8mb4_unicode_ci,
            v.`customer_name` COLLATE utf8mb4_unicode_ci,
            COALESCE((SELECT MIN(i.`product_name`) FROM `vp_sale_items` i WHERE i.`sale_id` = v.`id`), 'Agricultural Produce') COLLATE utf8mb4_unicode_ci,
            COALESCE((SELECT MIN(i.`batch_code`) FROM `vp_sale_items` i WHERE i.`sale_id` = v.`id`), 'Standard') COLLATE utf8mb4_unicode_ci,
            COALESCE((SELECT SUM(i.`quantity`) FROM `vp_sale_items` i WHERE i.`sale_id` = v.`id`), 0.00),
            COALESCE((SELECT MIN(i.`unit`) FROM `vp_sale_items` i WHERE i.`sale_id` = v.`id`), 'Quintal') COLLATE utf8mb4_unicode_ci,
            COALESCE((SELECT MIN(i.`price_per_unit`) FROM `vp_sale_items` i WHERE i.`sale_id` = v.`id`), 0.00),
            v.`total_amount`,
            v.`otp_status` COLLATE utf8mb4_unicode_ci,
            v.`expected_payment_date`,
            v.`order_status` COLLATE utf8mb4_unicode_ci,
            COALESCE(v.`amount_received`, 0.00)
        FROM `vp_sales` v
        WHERE v.`middleman_id` = p_middleman_id
          AND v.`vendor_id` = 0
          AND LOWER(COALESCE(v.`order_status`, '')) <> 'draft'
          AND NOT EXISTS (
              SELECT 1 FROM `middleman_sales` ms2
               WHERE ms2.`middleman_id` = p_middleman_id
                 AND LOWER(TRIM(ms2.`sale_code`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v.`sale_code`)) COLLATE utf8mb4_unicode_ci
          )
    ) t
    LEFT JOIN `middleman_ledger` l ON l.`middleman_id` = p_middleman_id
        AND LOWER(TRIM(COALESCE(l.`transaction_id`, ''))) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(t.TxnId)) COLLATE utf8mb4_unicode_ci
    ORDER BY t.TransactionDate DESC, t.Id DESC
    LIMIT v_limit;
END$$

-- ----------------------------------------------------------------------------
-- 10. Backfill / Reconcile Missing `middleman_ledger` Rows for Cross-Portal Txns
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_MiddlemanSyncMissingLedgerEntries`$$
CREATE PROCEDURE `sp_MiddlemanSyncMissingLedgerEntries`(
    IN p_middleman_id BIGINT
)
BEGIN
    DECLARE v_mm_mob_user VARCHAR(20) COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_mm_mob_prof VARCHAR(20) COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_mm_code_prof VARCHAR(50) COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_mm_code_tbl VARCHAR(50) COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_mm_row_id BIGINT DEFAULT 0;
    DECLARE v_done TINYINT DEFAULT 0;
    DECLARE v_vp_id BIGINT;
    DECLARE v_txn VARCHAR(50) COLLATE utf8mb4_unicode_ci;
    DECLARE v_party_id VARCHAR(50) COLLATE utf8mb4_unicode_ci;
    DECLARE v_party_name VARCHAR(150) COLLATE utf8mb4_unicode_ci;
    DECLARE v_crop VARCHAR(100) COLLATE utf8mb4_unicode_ci;
    DECLARE v_qty DECIMAL(18,2);
    DECLARE v_unit VARCHAR(30) COLLATE utf8mb4_unicode_ci;
    DECLARE v_amt DECIMAL(14,2);
    DECLARE v_paid DECIMAL(14,2);
    DECLARE v_due DECIMAL(14,2);
    DECLARE v_dt DATETIME;
    DECLARE v_ldg_cnt INT DEFAULT 0;
    DECLARE v_ldg_code VARCHAR(50) COLLATE utf8mb4_unicode_ci;

    -- Cursor A: Confirmed Farmer-initiated purchases missing from middleman_ledger
    DECLARE farmer_cursor CURSOR FOR
        SELECT
            src.`txn_id`, src.`farmer_code`, src.`farmer_name`,
            src.`crop_name`, src.`qty`, src.`unit`, src.`amt`, src.`dt`
        FROM (
            SELECT
                fms.`sale_code` COLLATE utf8mb4_unicode_ci AS `txn_id`,
                COALESCE(f.`FarmerCode`, CAST(fms.`farmer_id` AS CHAR)) COLLATE utf8mb4_unicode_ci AS `farmer_code`,
                COALESCE(NULLIF(u.`FullName`, ''), NULLIF(f.`FarmName`, ''), 'Farmer') COLLATE utf8mb4_unicode_ci AS `farmer_name`,
                fms.`crop_name` COLLATE utf8mb4_unicode_ci AS `crop_name`,
                fms.`quantity_dispatched` AS `qty`,
                COALESCE(fms.`unit`, 'Quintal') COLLATE utf8mb4_unicode_ci AS `unit`,
                fms.`total_revenue` AS `amt`,
                COALESCE(fms.`confirmed_at`, fms.`created_at`) AS `dt`
              FROM `farmer_my_sales` fms
              LEFT JOIN `Farmers` f ON f.`Id` = fms.`farmer_id`
              LEFT JOIN `Users` u ON u.`Id` = f.`UserId`
             WHERE fms.`is_active` = 1
               AND LOWER(COALESCE(fms.`buyer_category`, '')) = 'middleman'
               AND LOWER(COALESCE(fms.`status`, '')) IN ('accepted', 'confirmed', 'completed', 'processing', 'packed', 'shipped', 'dispatched', 'in transit', 'delivered')
               AND RIGHT(REGEXP_REPLACE(COALESCE(fms.`buyer_mobile`, ''), '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci IN (v_mm_mob_user, v_mm_mob_prof)
               AND RIGHT(REGEXP_REPLACE(COALESCE(fms.`buyer_mobile`, ''), '[^0-9]', ''), 10) <> ''
            UNION ALL
            SELECT
                fsp.`sale_code` COLLATE utf8mb4_unicode_ci,
                COALESCE(f.`FarmerCode`, CAST(fsp.`farmer_id` AS CHAR)) COLLATE utf8mb4_unicode_ci,
                COALESCE(NULLIF(u.`FullName`, ''), NULLIF(f.`FarmName`, ''), 'Farmer') COLLATE utf8mb4_unicode_ci,
                fsp.`crop_name` COLLATE utf8mb4_unicode_ci,
                fsp.`selling_quantity`,
                COALESCE(fsp.`unit`, 'Quintal') COLLATE utf8mb4_unicode_ci,
                fsp.`total_amount`,
                COALESCE(fsp.`confirmed_at`, fsp.`created_at`)
              FROM `farmer_sell_products` fsp
              LEFT JOIN `Farmers` f ON f.`Id` = fsp.`farmer_id`
              LEFT JOIN `Users` u ON u.`Id` = f.`UserId`
             WHERE fsp.`is_active` = 1
               AND LOWER(COALESCE(fsp.`buyer_category`, '')) = 'middleman'
               AND LOWER(COALESCE(fsp.`status`, '')) NOT IN ('rejected', 'cancelled')
               AND (LOWER(COALESCE(fsp.`status`, '')) IN ('accepted', 'confirmed', 'completed', 'processing', 'packed', 'shipped', 'dispatched', 'in transit', 'delivered')
                    OR LOWER(COALESCE(fsp.`otp_status`, '')) IN ('verified', 'confirmed'))
               AND RIGHT(REGEXP_REPLACE(COALESCE(fsp.`buyer_mobile`, ''), '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci IN (v_mm_mob_user, v_mm_mob_prof)
               AND RIGHT(REGEXP_REPLACE(COALESCE(fsp.`buyer_mobile`, ''), '[^0-9]', ''), 10) <> ''
               AND NOT EXISTS (
                   SELECT 1 FROM `farmer_my_sales` fms2
                    WHERE fms2.`is_active` = 1 AND LOWER(COALESCE(fms2.`buyer_category`, '')) = 'middleman'
                      AND LOWER(COALESCE(fms2.`status`, '')) IN ('accepted', 'confirmed', 'completed', 'processing', 'packed', 'shipped', 'dispatched', 'in transit', 'delivered')
                      AND LOWER(TRIM(fms2.`sale_code`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(fsp.`sale_code`)) COLLATE utf8mb4_unicode_ci
               )
        ) src
        WHERE NOT EXISTS (
            SELECT 1 FROM `middleman_ledger` l
             WHERE l.`middleman_id` = p_middleman_id
               AND l.`party_category` = 'Farmer'
               AND LOWER(TRIM(COALESCE(l.`transaction_id`, ''))) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(src.`txn_id`)) COLLATE utf8mb4_unicode_ci
        );

    -- Cursor B: Accepted Vendor -> Middleman orders missing from middleman_ledger
    DECLARE vendor_cursor CURSOR FOR
        SELECT DISTINCT
            vp.`PurchaseCode` COLLATE utf8mb4_unicode_ci,
            COALESCE(vtbl.`VendorCode`, vprof.`vendor_code`, CONCAT('VEN-', vm.`VendorId`)) COLLATE utf8mb4_unicode_ci,
            COALESCE(NULLIF(TRIM(vprof.`business_name`), ''), vu.`FullName`, 'Vendor') COLLATE utf8mb4_unicode_ci,
            vp.`CropName` COLLATE utf8mb4_unicode_ci,
            vp.`Quantity`,
            COALESCE(vp.`Unit`, 'Quintal') COLLATE utf8mb4_unicode_ci,
            vp.`TotalAmount`,
            GREATEST(0.00, vp.`TotalAmount` - vp.`DueAmount`),
            vp.`DueAmount`,
            vp.`PurchaseDate`
          FROM `vendor_middleman_purchases` vp
          INNER JOIN `vendor_middlemen` vm ON vm.`Id` = vp.`MiddlemanId`
          LEFT JOIN `Vendors` vtbl ON vtbl.`Id` = vm.`VendorId`
          LEFT JOIN `Users` vu ON vu.`Id` = vtbl.`UserId`
          LEFT JOIN `vendor_profiles` vprof ON vprof.`vendor_id` = vm.`VendorId`
         WHERE COALESCE(vp.`PaymentStatus`, '') <> 'Draft'
           AND LOWER(COALESCE(vp.`OrderStatus`, '')) IN ('accepted', 'confirmed', 'processing', 'packed', 'shipped', 'dispatched', 'in transit', 'delivered', 'completed')
           AND (
               EXISTS (
                   SELECT 1 FROM `vendor_middleman_links` vml
                    WHERE vml.`VendorMiddlemanId` = vm.`Id`
                      AND (vml.`MiddlemanId` = p_middleman_id OR (v_mm_row_id > 0 AND vml.`MiddlemanId` = v_mm_row_id))
               )
               OR (v_mm_mob_user <> '' AND RIGHT(REGEXP_REPLACE(COALESCE(vm.`MobileNumber`, ''), '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci = v_mm_mob_user)
               OR (v_mm_mob_prof <> '' AND RIGHT(REGEXP_REPLACE(COALESCE(vm.`MobileNumber`, ''), '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci = v_mm_mob_prof)
               OR (v_mm_code_prof <> '' AND LOWER(TRIM(COALESCE(vm.`MiddlemanCode`, ''))) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_mm_code_prof)) COLLATE utf8mb4_unicode_ci)
               OR (v_mm_code_tbl <> '' AND LOWER(TRIM(COALESCE(vm.`MiddlemanCode`, ''))) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_mm_code_tbl)) COLLATE utf8mb4_unicode_ci)
           )
           AND NOT EXISTS (
               SELECT 1 FROM `middleman_ledger` l
                WHERE l.`middleman_id` = p_middleman_id
                  AND l.`party_category` = 'Vendor'
                  AND LOWER(TRIM(COALESCE(l.`transaction_id`, ''))) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(vp.`PurchaseCode`)) COLLATE utf8mb4_unicode_ci
           );

    -- Cursor C: Accepted/Verified Customer Portal orders (`vp_sales`) missing from middleman_ledger
    DECLARE cust_cursor CURSOR FOR
        SELECT v.`id`
          FROM `vp_sales` v
         WHERE v.`middleman_id` = p_middleman_id
           AND v.`vendor_id` = 0
           AND LOWER(COALESCE(v.`order_status`, '')) <> 'draft'
           AND LOWER(COALESCE(v.`order_status`, '')) NOT IN ('rejected', 'cancelled')
           AND LOWER(COALESCE(v.`otp_status`, '')) NOT IN ('rejected', 'cancelled')
           AND (
               LOWER(COALESCE(v.`order_status`, '')) IN ('accepted', 'confirmed', 'processing', 'packed', 'shipped', 'dispatched', 'in transit', 'delivered', 'completed')
               OR LOWER(COALESCE(v.`otp_status`, '')) IN ('verified', 'confirmed')
           )
           AND NOT EXISTS (
               SELECT 1 FROM `middleman_ledger` l
                WHERE l.`middleman_id` = p_middleman_id
                  AND l.`party_category` = 'Customer'
                  AND LOWER(TRIM(COALESCE(l.`transaction_id`, ''))) COLLATE utf8mb4_unicode_ci IN (
                      LOWER(TRIM(COALESCE(NULLIF(TRIM(v.`order_code`), ''), v.`sale_code`))) COLLATE utf8mb4_unicode_ci,
                      LOWER(TRIM(v.`sale_code`)) COLLATE utf8mb4_unicode_ci
                  )
           );

    DECLARE CONTINUE HANDLER FOR NOT FOUND SET v_done = 1;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        RESIGNAL;
    END;

    SELECT RIGHT(REGEXP_REPLACE(COALESCE(`Mobile`, ''), '[^0-9]', ''), 10)
      INTO v_mm_mob_user FROM `Users` WHERE `Id` = p_middleman_id LIMIT 1;

    SELECT RIGHT(REGEXP_REPLACE(COALESCE(`Mobile`, ''), '[^0-9]', ''), 10), COALESCE(`MiddlemanPortalId`, '')
      INTO v_mm_mob_prof, v_mm_code_prof FROM `MiddlemanProfiles` WHERE `UserId` = p_middleman_id OR `Id` = p_middleman_id LIMIT 1;

    SELECT `Id`, COALESCE(`MiddlemanPortalId`, '')
      INTO v_mm_row_id, v_mm_code_tbl FROM `Middleman` WHERE `UserId` = p_middleman_id LIMIT 1;

    START TRANSACTION;

    SET v_done = 0;
    OPEN farmer_cursor;
    farmer_loop: LOOP
        FETCH farmer_cursor INTO v_txn, v_party_id, v_party_name, v_crop, v_qty, v_unit, v_amt, v_dt;
        IF v_done = 1 THEN
            LEAVE farmer_loop;
        END IF;
        CALL `sp_MiddlemanEnsureLedgerForFarmerPurchase`(
            p_middleman_id, v_txn, v_party_id, v_party_name, v_crop, v_qty, v_unit, v_amt, v_dt
        );
    END LOOP;
    CLOSE farmer_cursor;

    SET v_done = 0;
    OPEN vendor_cursor;
    vendor_loop: LOOP
        FETCH vendor_cursor INTO v_txn, v_party_id, v_party_name, v_crop, v_qty, v_unit, v_amt, v_paid, v_due, v_dt;
        IF v_done = 1 THEN
            LEAVE vendor_loop;
        END IF;
        SELECT COALESCE(MAX(`id`), 0) INTO v_ldg_cnt FROM `middleman_ledger`;
        SET v_ldg_code = CONCAT('MLDG-', LPAD(v_ldg_cnt + 1, 4, '0'));
        INSERT INTO `middleman_ledger` (
            `middleman_id`, `ledger_code`, `date`, `transaction_id`, `category`, `description`,
            `party_id`, `party_name`, `party_category`, `debit`, `credit`, `processing_expenses`,
            `status`, `settled_amount`, `outstanding_amount`, `created_at`, `updated_at`
        ) VALUES (
            p_middleman_id, v_ldg_code, COALESCE(DATE(v_dt), UTC_DATE()), v_txn,
            'Vendor Sale', CONCAT('Sale to ', v_party_name, ' - ', v_crop, ' (', v_qty, ' ', v_unit, ')'),
            v_party_id, v_party_name, 'Vendor', v_amt, 0.00, 0.00,
            IF(v_due <= 0.001, 'Paid', IF(v_paid > 0.001, 'Partially Paid', 'Pending')),
            v_paid, v_due, UTC_TIMESTAMP(6), UTC_TIMESTAMP(6)
        );
    END LOOP;
    CLOSE vendor_cursor;

    SET v_done = 0;
    OPEN cust_cursor;
    cust_loop: LOOP
        FETCH cust_cursor INTO v_vp_id;
        IF v_done = 1 THEN
            LEAVE cust_loop;
        END IF;
        CALL `sp_MiddlemanEnsureLedgerForCustomerOrder`(p_middleman_id, v_vp_id);
    END LOOP;
    CLOSE cust_cursor;

    COMMIT;
END$$

-- ----------------------------------------------------------------------------
-- 11. Cross-Portal Transaction History Tab Badge Counts (Farmer / Vendor / Customer)
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_MiddlemanGetTransactionHistoryCounts`$$
CREATE PROCEDURE `sp_MiddlemanGetTransactionHistoryCounts`(
    IN p_middleman_id BIGINT
)
BEGIN
    DECLARE v_mm_mob_user VARCHAR(20) COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_mm_mob_prof VARCHAR(20) COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_mm_code_prof VARCHAR(50) COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_mm_code_tbl VARCHAR(50) COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_mm_row_id BIGINT DEFAULT 0;

    DECLARE v_farmer_cnt INT DEFAULT 0;
    DECLARE v_vendor_cnt INT DEFAULT 0;
    DECLARE v_customer_cnt INT DEFAULT 0;

    SELECT RIGHT(REGEXP_REPLACE(COALESCE(`Mobile`, ''), '[^0-9]', ''), 10)
      INTO v_mm_mob_user FROM `Users` WHERE `Id` = p_middleman_id LIMIT 1;

    SELECT RIGHT(REGEXP_REPLACE(COALESCE(`Mobile`, ''), '[^0-9]', ''), 10), COALESCE(`MiddlemanPortalId`, '')
      INTO v_mm_mob_prof, v_mm_code_prof FROM `MiddlemanProfiles` WHERE `UserId` = p_middleman_id OR `Id` = p_middleman_id LIMIT 1;

    SELECT `Id`, COALESCE(`MiddlemanPortalId`, '')
      INTO v_mm_row_id, v_mm_code_tbl FROM `Middleman` WHERE `UserId` = p_middleman_id LIMIT 1;

    -- Farmer tab: middleman_purchases + deduplicated cross-portal farmer_my_sales & farmer_sell_products
    SELECT
        (SELECT COUNT(*) FROM `middleman_purchases` WHERE `middleman_id` = p_middleman_id)
        +
        (SELECT COUNT(*)
           FROM `farmer_my_sales` fms
          WHERE fms.`is_active` = 1
            AND LOWER(COALESCE(fms.`buyer_category`, '')) = 'middleman'
            AND RIGHT(REGEXP_REPLACE(COALESCE(fms.`buyer_mobile`, ''), '[^0-9]', ''), 10) <> ''
            AND RIGHT(REGEXP_REPLACE(COALESCE(fms.`buyer_mobile`, ''), '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci IN (v_mm_mob_user, v_mm_mob_prof)
            AND NOT EXISTS (
                SELECT 1 FROM `middleman_purchases` mp2
                 WHERE mp2.`middleman_id` = p_middleman_id
                   AND LOWER(TRIM(mp2.`purchase_code`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(fms.`sale_code`)) COLLATE utf8mb4_unicode_ci
            ))
        +
        (SELECT COUNT(*)
           FROM `farmer_sell_products` fsp
          WHERE fsp.`is_active` = 1
            AND LOWER(COALESCE(fsp.`buyer_category`, '')) = 'middleman'
            AND RIGHT(REGEXP_REPLACE(COALESCE(fsp.`buyer_mobile`, ''), '[^0-9]', ''), 10) <> ''
            AND RIGHT(REGEXP_REPLACE(COALESCE(fsp.`buyer_mobile`, ''), '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci IN (v_mm_mob_user, v_mm_mob_prof)
            AND NOT EXISTS (
                SELECT 1 FROM `middleman_purchases` mp3
                 WHERE mp3.`middleman_id` = p_middleman_id
                   AND LOWER(TRIM(mp3.`purchase_code`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(fsp.`sale_code`)) COLLATE utf8mb4_unicode_ci
            )
            AND NOT EXISTS (
                SELECT 1 FROM `farmer_my_sales` fms2
                 WHERE fms2.`is_active` = 1
                   AND LOWER(COALESCE(fms2.`buyer_category`, '')) = 'middleman'
                   AND LOWER(TRIM(fms2.`sale_code`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(fsp.`sale_code`)) COLLATE utf8mb4_unicode_ci
            ))
      INTO v_farmer_cnt;

    -- Vendor tab: middleman_vendor_sales + deduplicated cross-portal vendor_middleman_purchases
    SELECT
        (SELECT COUNT(*) FROM `middleman_vendor_sales` WHERE `middleman_id` = p_middleman_id)
        +
        (SELECT COUNT(DISTINCT vp.`PurchaseCode`)
           FROM `vendor_middleman_purchases` vp
           INNER JOIN `vendor_middlemen` vm ON vm.`Id` = vp.`MiddlemanId`
          WHERE COALESCE(vp.`PaymentStatus`, '') <> 'Draft'
            AND (
                EXISTS (
                    SELECT 1 FROM `vendor_middleman_links` vml
                     WHERE vml.`VendorMiddlemanId` = vm.`Id`
                       AND (vml.`MiddlemanId` = p_middleman_id OR (v_mm_row_id > 0 AND vml.`MiddlemanId` = v_mm_row_id))
                )
                OR (v_mm_mob_user <> '' AND RIGHT(REGEXP_REPLACE(COALESCE(vm.`MobileNumber`, ''), '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci = v_mm_mob_user)
                OR (v_mm_mob_prof <> '' AND RIGHT(REGEXP_REPLACE(COALESCE(vm.`MobileNumber`, ''), '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci = v_mm_mob_prof)
                OR (v_mm_code_prof <> '' AND LOWER(TRIM(COALESCE(vm.`MiddlemanCode`, ''))) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_mm_code_prof)) COLLATE utf8mb4_unicode_ci)
                OR (v_mm_code_tbl <> '' AND LOWER(TRIM(COALESCE(vm.`MiddlemanCode`, ''))) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_mm_code_tbl)) COLLATE utf8mb4_unicode_ci)
            )
            AND NOT EXISTS (
                SELECT 1 FROM `middleman_vendor_sales` mvs2
                 WHERE mvs2.`middleman_id` = p_middleman_id
                   AND LOWER(TRIM(mvs2.`sale_id`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(vp.`PurchaseCode`)) COLLATE utf8mb4_unicode_ci
            ))
      INTO v_vendor_cnt;

    -- Customer tab: middleman_sales (Customer) + deduplicated cross-portal vp_sales (vendor_id = 0)
    SELECT
        (SELECT COUNT(*) FROM `middleman_sales` WHERE `middleman_id` = p_middleman_id AND LOWER(COALESCE(`buyer_type`, '')) = 'customer')
        +
        (SELECT COUNT(*)
           FROM `vp_sales` v
          WHERE v.`middleman_id` = p_middleman_id
            AND v.`vendor_id` = 0
            AND LOWER(COALESCE(v.`order_status`, '')) <> 'draft'
            AND NOT EXISTS (
                SELECT 1 FROM `middleman_sales` ms2
                 WHERE ms2.`middleman_id` = p_middleman_id
                   AND LOWER(COALESCE(ms2.`buyer_type`, '')) = 'customer'
                   AND (
                       LOWER(TRIM(ms2.`sale_code`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v.`sale_code`)) COLLATE utf8mb4_unicode_ci
                       OR (NULLIF(TRIM(v.`order_code`), '') IS NOT NULL
                           AND LOWER(TRIM(ms2.`sale_code`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v.`order_code`)) COLLATE utf8mb4_unicode_ci)
                   )
            ))
      INTO v_customer_cnt;

    SELECT v_farmer_cnt AS FarmerCount, v_vendor_cnt AS VendorCount, v_customer_cnt AS CustomerCount;
END$$

DELIMITER ;
