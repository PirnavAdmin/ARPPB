-- ============================================================================
-- Fix Vendor-to-Middleman Double Payment Deduction in sp_VM_SyncPaymentByTransactionId
-- Target DB: u819242402_arppb (MariaDB / MySQL)
-- ============================================================================

USE `u819242402_arppb`;

DELIMITER $$

DROP PROCEDURE IF EXISTS `sp_VM_SyncPaymentByTransactionId`$$
CREATE PROCEDURE `sp_VM_SyncPaymentByTransactionId`(
    IN p_transaction_id VARCHAR(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_payment_delta DECIMAL(14,2),
    IN p_payment_mode VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_reference_no VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_source_portal VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
)
proc_sync: BEGIN
    DECLARE v_clean_txn VARCHAR(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT TRIM(COALESCE(p_transaction_id, ''));
    DECLARE v_total DECIMAL(14,2) DEFAULT 0.00;
    DECLARE v_cur_paid DECIMAL(14,2) DEFAULT 0.00;
    DECLARE v_new_paid DECIMAL(14,2) DEFAULT 0.00;
    DECLARE v_new_due DECIMAL(14,2) DEFAULT 0.00;
    DECLARE v_vp_status VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_mm_status VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_mm_ledger_id BIGINT DEFAULT NULL;
    DECLARE v_mm_user_id BIGINT DEFAULT NULL;
    DECLARE v_party_id VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_party_name VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_vm_id BIGINT DEFAULT NULL;
    DECLARE v_vch_code VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL;

    IF v_clean_txn = '' OR COALESCE(p_payment_delta, 0) <= 0 THEN
        LEAVE proc_sync;
    END IF;

    -- 1. Resolve pre-sync total and paid_amount from vm_centralized_transactions first
    --    (sp_vp_ledger_pay_core already decrements vendor_middleman_purchases.DueAmount before calling this proc)
    SELECT `total_amount`, `paid_amount`
      INTO v_total, v_cur_paid
      FROM `vm_centralized_transactions`
     WHERE LOWER(TRIM(`transaction_id`)) COLLATE utf8mb4_unicode_ci = LOWER(v_clean_txn) COLLATE utf8mb4_unicode_ci
     LIMIT 1;

    SELECT `MiddlemanId`
      INTO v_vm_id
      FROM `vendor_middleman_purchases`
     WHERE LOWER(TRIM(`PurchaseCode`)) COLLATE utf8mb4_unicode_ci = LOWER(v_clean_txn) COLLATE utf8mb4_unicode_ci
     LIMIT 1;

    IF v_total IS NULL OR v_total <= 0 THEN
        SELECT `TotalAmount`, GREATEST(0, `TotalAmount` - `DueAmount`)
          INTO v_total, v_cur_paid
          FROM `vendor_middleman_purchases`
         WHERE LOWER(TRIM(`PurchaseCode`)) COLLATE utf8mb4_unicode_ci = LOWER(v_clean_txn) COLLATE utf8mb4_unicode_ci
         LIMIT 1;

        IF v_total IS NULL OR v_total <= 0 THEN
            LEAVE proc_sync;
        END IF;

        IF LOWER(COALESCE(p_source_portal, '')) = 'vendor' THEN
            SET v_new_paid = LEAST(v_total, COALESCE(v_cur_paid, 0));
        ELSE
            SET v_new_paid = LEAST(v_total, COALESCE(v_cur_paid, 0) + p_payment_delta);
        END IF;
    ELSE
        SET v_new_paid = LEAST(v_total, COALESCE(v_cur_paid, 0) + p_payment_delta);
    END IF;

    SET v_new_due = GREATEST(0.00, v_total - v_new_paid);

    IF v_new_due <= 0.001 THEN
        SET v_new_due = 0.00;
        SET v_new_paid = v_total;
        SET v_vp_status = 'Paid';
        SET v_mm_status = 'Paid';
    ELSEIF v_new_paid > 0 THEN
        SET v_vp_status = 'Partial';
        SET v_mm_status = 'Partially Paid';
    ELSE
        SET v_vp_status = 'Unpaid';
        SET v_mm_status = 'Pending';
    END IF;

    -- 2. Sync vm_centralized_transactions
    UPDATE `vm_centralized_transactions`
       SET `paid_amount` = v_new_paid,
           `outstanding_amount` = v_new_due,
           `payment_status` = v_mm_status,
           `updated_at` = UTC_TIMESTAMP(6)
     WHERE LOWER(TRIM(`transaction_id`)) COLLATE utf8mb4_unicode_ci = LOWER(v_clean_txn) COLLATE utf8mb4_unicode_ci;

    -- 3. Sync vendor_middleman_purchases
    UPDATE `vendor_middleman_purchases`
       SET `DueAmount` = v_new_due,
           `PaymentStatus` = CASE WHEN v_vp_status = 'Unpaid' THEN 'Pending' ELSE v_vp_status END
     WHERE LOWER(TRIM(`PurchaseCode`)) COLLATE utf8mb4_unicode_ci = LOWER(v_clean_txn) COLLATE utf8mb4_unicode_ci;

    -- 4. If payment originated in Middleman Portal -> sync Vendor ledger & payments
    IF LOWER(COALESCE(p_source_portal, '')) = 'middleman' THEN
        UPDATE `vp_ledger_entries`
           SET `settled_amount` = LEAST(`credit`, v_new_paid),
               `status` = v_vp_status,
               `updated_at` = UTC_TIMESTAMP(6)
         WHERE LOWER(TRIM(`transaction_code`)) COLLATE utf8mb4_unicode_ci = LOWER(v_clean_txn) COLLATE utf8mb4_unicode_ci
           AND `ledger_category` = 'Purchase'
           AND `status` <> 'Cancelled';

        SELECT `voucher_code` INTO v_vch_code
          FROM `vp_ledger_entries`
         WHERE LOWER(TRIM(`transaction_code`)) COLLATE utf8mb4_unicode_ci = LOWER(v_clean_txn) COLLATE utf8mb4_unicode_ci
         LIMIT 1;

        IF v_vm_id IS NOT NULL THEN
            INSERT INTO `vendor_middleman_payments` (
                `MiddlemanId`, `PaymentCode`, `VoucherNumber`, `Amount`,
                `PaymentMethod`, `PaymentDate`, `ReferenceNumber`, `Status`,
                `Notes`, `CreatedAt`
            ) VALUES (
                v_vm_id,
                CONCAT('PAY-SYNC-', DATE_FORMAT(UTC_TIMESTAMP(), '%Y%m%d%H%i%s')),
                COALESCE(v_vch_code, v_clean_txn),
                p_payment_delta,
                COALESCE(NULLIF(TRIM(p_payment_mode), ''), 'NEFT / RTGS'),
                UTC_TIMESTAMP(6),
                COALESCE(NULLIF(TRIM(p_reference_no), ''), v_clean_txn),
                'Completed',
                CONCAT('Synced settlement from Middleman Portal for ', v_clean_txn),
                UTC_TIMESTAMP(6)
            );
        END IF;
    END IF;

    -- 5. If payment originated in Vendor Portal -> sync Middleman ledger & payments
    IF LOWER(COALESCE(p_source_portal, '')) = 'vendor' THEN
        SELECT `id`, `middleman_id`, `party_id`, `party_name`
          INTO v_mm_ledger_id, v_mm_user_id, v_party_id, v_party_name
          FROM `middleman_ledger`
         WHERE LOWER(TRIM(`transaction_id`)) COLLATE utf8mb4_unicode_ci = LOWER(v_clean_txn) COLLATE utf8mb4_unicode_ci
           AND `party_category` = 'Vendor'
         LIMIT 1;

        IF v_mm_ledger_id IS NOT NULL THEN
            UPDATE `middleman_ledger`
               SET `settled_amount` = v_new_paid,
                   `outstanding_amount` = v_new_due,
                   `status` = v_mm_status,
                   `updated_at` = UTC_TIMESTAMP(6)
             WHERE `id` = v_mm_ledger_id;

            INSERT INTO `middleman_payments` (
                `middleman_id`, `payment_code`, `ledger_id`, `transaction_id`,
                `party_category`, `party_id`, `party_name`, `payment_direction`,
                `original_amount`, `payment_amount`, `total_paid_after`, `balance_after`,
                `payment_mode`, `reference_no`, `status`, `notes`,
                `payment_date`, `created_at`, `updated_at`
            ) VALUES (
                v_mm_user_id,
                CONCAT('PAY-SYNC-', DATE_FORMAT(UTC_TIMESTAMP(), '%Y%m%d%H%i%s')),
                v_mm_ledger_id,
                v_clean_txn,
                'Vendor',
                v_party_id,
                COALESCE(v_party_name, 'Vendor'),
                'Received',
                v_total,
                p_payment_delta,
                v_new_paid,
                v_new_due,
                COALESCE(NULLIF(TRIM(p_payment_mode), ''), 'Bank Transfer'),
                COALESCE(NULLIF(TRIM(p_reference_no), ''), v_clean_txn),
                'Successful',
                CONCAT('Synced payment from Vendor Portal for ', v_clean_txn),
                UTC_TIMESTAMP(6),
                UTC_TIMESTAMP(6),
                UTC_TIMESTAMP(6)
            );
        END IF;
    END IF;
END$$

DELIMITER ;
