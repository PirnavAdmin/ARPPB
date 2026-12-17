-- ============================================================================
-- Vendor Order Payment Verification Stored Procedures & Idempotent Schema Guard
-- Moves GetOrderPayments, VerifyPaymentAttempt, and RejectPaymentAttempt out of
-- VendorOrdersController into transactional MySQL stored procedures.
-- ============================================================================

DELIMITER $$

DROP PROCEDURE IF EXISTS `sp_vp_ensure_payment_verification_schema`$$
CREATE PROCEDURE `sp_vp_ensure_payment_verification_schema`()
BEGIN
    -- customer_payments additional columns (idempotent)
    IF EXISTS (SELECT 1 FROM information_schema.tables WHERE table_schema = DATABASE() AND table_name = 'customer_payments') THEN
        IF NOT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema = DATABASE() AND table_name = 'customer_payments' AND column_name = 'payment_mode') THEN
            ALTER TABLE `customer_payments` ADD COLUMN `payment_mode` VARCHAR(20) NOT NULL DEFAULT 'Full' AFTER `payment_method`;
        END IF;
        IF NOT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema = DATABASE() AND table_name = 'customer_payments' AND column_name = 'legacy_confirmed_baseline') THEN
            ALTER TABLE `customer_payments` ADD COLUMN `legacy_confirmed_baseline` DECIMAL(12,2) NOT NULL DEFAULT 0.00 AFTER `amount`;
        END IF;
        IF NOT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema = DATABASE() AND table_name = 'customer_payments' AND column_name = 'baseline_cutoff_attempt_id') THEN
            ALTER TABLE `customer_payments` ADD COLUMN `baseline_cutoff_attempt_id` INT NULL AFTER `legacy_confirmed_baseline`;
        END IF;
    END IF;

    -- customer_payment_attempts additional columns (idempotent)
    IF EXISTS (SELECT 1 FROM information_schema.tables WHERE table_schema = DATABASE() AND table_name = 'customer_payment_attempts') THEN
        IF NOT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema = DATABASE() AND table_name = 'customer_payment_attempts' AND column_name = 'seller_type') THEN
            ALTER TABLE `customer_payment_attempts` ADD COLUMN `seller_type` VARCHAR(20) NOT NULL DEFAULT 'Vendor' AFTER `customer_payment_id`;
        END IF;
        IF NOT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema = DATABASE() AND table_name = 'customer_payment_attempts' AND column_name = 'seller_id') THEN
            ALTER TABLE `customer_payment_attempts` ADD COLUMN `seller_id` BIGINT NOT NULL DEFAULT 0 AFTER `seller_type`;
        END IF;
        IF NOT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema = DATABASE() AND table_name = 'customer_payment_attempts' AND column_name = 'amount') THEN
            ALTER TABLE `customer_payment_attempts` ADD COLUMN `amount` DECIMAL(12,2) NOT NULL DEFAULT 0.00 AFTER `payment_method`;
        END IF;
        IF NOT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema = DATABASE() AND table_name = 'customer_payment_attempts' AND column_name = 'attempt_source') THEN
            ALTER TABLE `customer_payment_attempts` ADD COLUMN `attempt_source` VARCHAR(30) NOT NULL DEFAULT 'Checkout' AFTER `attempt_status`;
        END IF;
        IF NOT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema = DATABASE() AND table_name = 'customer_payment_attempts' AND column_name = 'client_request_id') THEN
            ALTER TABLE `customer_payment_attempts` ADD COLUMN `client_request_id` VARCHAR(64) NULL AFTER `attempt_source`;
        END IF;
        IF NOT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema = DATABASE() AND table_name = 'customer_payment_attempts' AND column_name = 'active_utr_key') THEN
            ALTER TABLE `customer_payment_attempts` ADD COLUMN `active_utr_key` VARCHAR(128) NULL AFTER `client_request_id`;
        END IF;
    END IF;
END$$

-- ----------------------------------------------------------------------------
-- 1. Get order payment summary and attempts for a Vendor order
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_vp_order_payments_get`$$
CREATE PROCEDURE `sp_vp_order_payments_get`(
    IN p_vendor_id BIGINT,
    IN p_sale_id BIGINT
)
BEGIN
    DECLARE v_order_code VARCHAR(64) DEFAULT NULL;
    DECLARE v_total_amount DECIMAL(14,2) DEFAULT 0.00;
    DECLARE v_amount_received DECIMAL(14,2) DEFAULT 0.00;
    DECLARE v_sale_payment_status VARCHAR(30) DEFAULT 'Pending';
    DECLARE v_payment_id BIGINT DEFAULT NULL;
    DECLARE v_payment_mode VARCHAR(20) DEFAULT 'Full';
    DECLARE v_payment_status VARCHAR(30) DEFAULT NULL;
    DECLARE v_legacy_baseline DECIMAL(12,2) DEFAULT 0.00;
    DECLARE v_cutoff_attempt_id INT DEFAULT NULL;
    DECLARE v_verified_attempts DECIMAL(14,2) DEFAULT 0.00;
    DECLARE v_pending_amount DECIMAL(14,2) DEFAULT 0.00;
    DECLARE v_confirmed_paid DECIMAL(14,2) DEFAULT 0.00;
    DECLARE v_remaining DECIMAL(14,2) DEFAULT 0.00;

    SELECT `order_code`, `total_amount`, `amount_received`, `payment_status`
      INTO v_order_code, v_total_amount, v_amount_received, v_sale_payment_status
      FROM `vp_sales`
     WHERE `id` = p_sale_id
       AND `vendor_id` = p_vendor_id
     LIMIT 1;

    IF v_order_code IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '404|Order not found.';
    END IF;

    SELECT `id`, COALESCE(NULLIF(TRIM(`payment_mode`), ''), 'Full'), `payment_status`,
           COALESCE(`legacy_confirmed_baseline`, 0.00), `baseline_cutoff_attempt_id`
      INTO v_payment_id, v_payment_mode, v_payment_status, v_legacy_baseline, v_cutoff_attempt_id
      FROM `customer_payments`
     WHERE `seller_type` = 'Vendor'
       AND `seller_id` = p_vendor_id
       AND (`sale_id` = p_sale_id OR `order_code` = v_order_code)
     LIMIT 1;

    IF v_payment_id IS NOT NULL THEN
        SELECT
            COALESCE(SUM(CASE
                WHEN `attempt_status` = 'Verified'
                 AND (v_cutoff_attempt_id IS NULL OR `id` > v_cutoff_attempt_id)
                THEN `amount` ELSE 0.00 END), 0.00),
            COALESCE(SUM(CASE
                WHEN `attempt_status` = 'Pending Verification'
                THEN `amount` ELSE 0.00 END), 0.00)
          INTO v_verified_attempts, v_pending_amount
          FROM `customer_payment_attempts`
         WHERE `customer_payment_id` = v_payment_id;

        SET v_confirmed_paid = v_legacy_baseline + v_verified_attempts;
    ELSE
        SET v_confirmed_paid = COALESCE(v_amount_received, 0.00);
        SET v_pending_amount = 0.00;
    END IF;

    SET v_remaining = GREATEST(0.00, COALESCE(v_total_amount, 0.00) - v_confirmed_paid);

    -- Result set 1: summary
    SELECT
        p_sale_id AS `order_id`,
        v_order_code AS `order_code`,
        COALESCE(v_total_amount, 0.00) AS `order_total`,
        v_confirmed_paid AS `verified_paid_amount`,
        v_pending_amount AS `pending_verification_amount`,
        v_remaining AS `remaining_balance`,
        COALESCE(v_payment_mode, 'Full') AS `payment_mode`,
        COALESCE(v_payment_status, v_sale_payment_status) AS `payment_status`;

    -- Result set 2: payment attempts
    SELECT
        `id`,
        `attempt_number`,
        `payment_method`,
        `amount`,
        `transaction_reference`,
        `transaction_date`,
        `attempt_status`,
        `rejection_reason`,
        `submitted_at`,
        `reviewed_at`
      FROM `customer_payment_attempts`
     WHERE v_payment_id IS NOT NULL
       AND `customer_payment_id` = v_payment_id
     ORDER BY `submitted_at` DESC;
END$$

-- ----------------------------------------------------------------------------
-- 2. Verify a pending customer payment attempt (transactional with FOR UPDATE)
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_vp_order_payment_attempt_verify`$$
CREATE PROCEDURE `sp_vp_order_payment_attempt_verify`(
    IN p_vendor_id BIGINT,
    IN p_sale_id BIGINT,
    IN p_attempt_id BIGINT
)
BEGIN
    DECLARE v_now DATETIME(6) DEFAULT UTC_TIMESTAMP(6);
    DECLARE v_order_code VARCHAR(64) DEFAULT NULL;
    DECLARE v_total_amount DECIMAL(14,2) DEFAULT 0.00;
    DECLARE v_payment_id BIGINT DEFAULT NULL;
    DECLARE v_payment_status VARCHAR(30) DEFAULT NULL;
    DECLARE v_legacy_baseline DECIMAL(12,2) DEFAULT 0.00;
    DECLARE v_cutoff_attempt_id INT DEFAULT NULL;
    DECLARE v_attempt_status VARCHAR(30) DEFAULT NULL;
    DECLARE v_verified_attempts DECIMAL(14,2) DEFAULT 0.00;
    DECLARE v_pending_count INT DEFAULT 0;
    DECLARE v_confirmed_paid DECIMAL(14,2) DEFAULT 0.00;
    DECLARE v_new_status VARCHAR(30) DEFAULT 'Unpaid';
    DECLARE v_err_msg VARCHAR(255);

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        RESIGNAL;
    END;

    START TRANSACTION;

    SELECT `order_code`, `total_amount`
      INTO v_order_code, v_total_amount
      FROM `vp_sales`
     WHERE `id` = p_sale_id
       AND `vendor_id` = p_vendor_id
     LIMIT 1
     FOR UPDATE;

    IF v_order_code IS NULL THEN
        ROLLBACK;
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '404|Order not found.';
    END IF;

    SELECT `id`, `payment_status`, COALESCE(`legacy_confirmed_baseline`, 0.00), `baseline_cutoff_attempt_id`
      INTO v_payment_id, v_payment_status, v_legacy_baseline, v_cutoff_attempt_id
      FROM `customer_payments`
     WHERE `seller_type` = 'Vendor'
       AND `seller_id` = p_vendor_id
       AND (`sale_id` = p_sale_id OR `order_code` = v_order_code)
     LIMIT 1
     FOR UPDATE;

    IF v_payment_id IS NULL THEN
        ROLLBACK;
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '404|Payment record not found.';
    END IF;

    SELECT `attempt_status`
      INTO v_attempt_status
      FROM `customer_payment_attempts`
     WHERE `id` = p_attempt_id
       AND `customer_payment_id` = v_payment_id
     LIMIT 1
     FOR UPDATE;

    IF v_attempt_status IS NULL THEN
        ROLLBACK;
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '404|Payment attempt not found.';
    END IF;

    IF v_attempt_status = 'Verified' THEN
        SELECT COALESCE(SUM(CASE
                    WHEN `attempt_status` = 'Verified'
                     AND (v_cutoff_attempt_id IS NULL OR `id` > v_cutoff_attempt_id)
                    THEN `amount` ELSE 0.00 END), 0.00)
          INTO v_verified_attempts
          FROM `customer_payment_attempts`
         WHERE `customer_payment_id` = v_payment_id;

        SET v_confirmed_paid = v_legacy_baseline + v_verified_attempts;
        COMMIT;

        SELECT
            p_attempt_id AS `attempt_id`,
            v_attempt_status AS `attempt_status`,
            v_payment_status AS `payment_status`,
            v_confirmed_paid AS `verified_paid_amount`,
            GREATEST(0.00, COALESCE(v_total_amount, 0.00) - v_confirmed_paid) AS `remaining_balance`,
            1 AS `already_verified`;
    ELSEIF v_attempt_status <> 'Pending Verification' THEN
        SET v_err_msg = CONCAT('400|Cannot verify attempt in status ''', v_attempt_status, '''.');
        ROLLBACK;
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = v_err_msg;
    ELSE
        UPDATE `customer_payment_attempts`
           SET `attempt_status` = 'Verified',
               `reviewed_at` = v_now
         WHERE `id` = p_attempt_id
           AND `customer_payment_id` = v_payment_id;

        SELECT
            COALESCE(SUM(CASE
                WHEN `attempt_status` = 'Verified'
                 AND (v_cutoff_attempt_id IS NULL OR `id` > v_cutoff_attempt_id)
                THEN `amount` ELSE 0.00 END), 0.00),
            SUM(CASE WHEN `attempt_status` = 'Pending Verification' THEN 1 ELSE 0 END)
          INTO v_verified_attempts, v_pending_count
          FROM `customer_payment_attempts`
         WHERE `customer_payment_id` = v_payment_id;

        SET v_confirmed_paid = v_legacy_baseline + v_verified_attempts;
        SET v_new_status = CASE
            WHEN v_confirmed_paid >= COALESCE(v_total_amount, 0.00) THEN 'Paid'
            WHEN v_confirmed_paid > 0.00 THEN 'Partial'
            WHEN COALESCE(v_pending_count, 0) > 0 THEN 'Pending Verification'
            ELSE 'Unpaid'
        END;

        UPDATE `customer_payments`
           SET `payment_status` = v_new_status,
               `verified_at` = v_now,
               `updated_at` = v_now
         WHERE `id` = v_payment_id;

        UPDATE `vp_sales`
           SET `amount_received` = LEAST(COALESCE(v_total_amount, 0.00), v_confirmed_paid),
               `payment_status` = v_new_status,
               `updated_at` = v_now
         WHERE `id` = p_sale_id
           AND `vendor_id` = p_vendor_id;

        -- Keep Vendor Ledger receivable entry synchronized with verified paid amount
        UPDATE `vp_ledger_entries`
           SET `settled_amount` = LEAST(`debit`, v_confirmed_paid),
               `status` = CASE
                   WHEN v_confirmed_paid >= `debit` THEN 'Settled'
                   WHEN v_confirmed_paid > 0.00 THEN 'Partial'
                   ELSE 'Pending'
               END,
               `updated_at` = v_now
         WHERE `vendor_id` = p_vendor_id
           AND `sale_id` = p_sale_id
           AND `debit` > 0.00;

        COMMIT;

        SELECT
            p_attempt_id AS `attempt_id`,
            'Verified' AS `attempt_status`,
            v_new_status AS `payment_status`,
            v_confirmed_paid AS `verified_paid_amount`,
            GREATEST(0.00, COALESCE(v_total_amount, 0.00) - v_confirmed_paid) AS `remaining_balance`,
            0 AS `already_verified`;
    END IF;
END$$

-- ----------------------------------------------------------------------------
-- 3. Reject a pending customer payment attempt (transactional with FOR UPDATE)
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_vp_order_payment_attempt_reject`$$
CREATE PROCEDURE `sp_vp_order_payment_attempt_reject`(
    IN p_vendor_id BIGINT,
    IN p_sale_id BIGINT,
    IN p_attempt_id BIGINT,
    IN p_reason VARCHAR(500)
)
BEGIN
    DECLARE v_now DATETIME(6) DEFAULT UTC_TIMESTAMP(6);
    DECLARE v_order_code VARCHAR(64) DEFAULT NULL;
    DECLARE v_total_amount DECIMAL(14,2) DEFAULT 0.00;
    DECLARE v_payment_id BIGINT DEFAULT NULL;
    DECLARE v_legacy_baseline DECIMAL(12,2) DEFAULT 0.00;
    DECLARE v_cutoff_attempt_id INT DEFAULT NULL;
    DECLARE v_attempt_status VARCHAR(30) DEFAULT NULL;
    DECLARE v_verified_attempts DECIMAL(14,2) DEFAULT 0.00;
    DECLARE v_pending_count INT DEFAULT 0;
    DECLARE v_confirmed_paid DECIMAL(14,2) DEFAULT 0.00;
    DECLARE v_new_status VARCHAR(30) DEFAULT 'Rejected';
    DECLARE v_clean_reason VARCHAR(500) DEFAULT COALESCE(NULLIF(TRIM(p_reason), ''), 'Rejected by vendor');
    DECLARE v_err_msg VARCHAR(255);

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        RESIGNAL;
    END;

    START TRANSACTION;

    SELECT `order_code`, `total_amount`
      INTO v_order_code, v_total_amount
      FROM `vp_sales`
     WHERE `id` = p_sale_id
       AND `vendor_id` = p_vendor_id
     LIMIT 1
     FOR UPDATE;

    IF v_order_code IS NULL THEN
        ROLLBACK;
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '404|Order not found.';
    END IF;

    SELECT `id`, COALESCE(`legacy_confirmed_baseline`, 0.00), `baseline_cutoff_attempt_id`
      INTO v_payment_id, v_legacy_baseline, v_cutoff_attempt_id
      FROM `customer_payments`
     WHERE `seller_type` = 'Vendor'
       AND `seller_id` = p_vendor_id
       AND (`sale_id` = p_sale_id OR `order_code` = v_order_code)
     LIMIT 1
     FOR UPDATE;

    IF v_payment_id IS NULL THEN
        ROLLBACK;
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '404|Payment record not found.';
    END IF;

    SELECT `attempt_status`
      INTO v_attempt_status
      FROM `customer_payment_attempts`
     WHERE `id` = p_attempt_id
       AND `customer_payment_id` = v_payment_id
     LIMIT 1
     FOR UPDATE;

    IF v_attempt_status IS NULL THEN
        ROLLBACK;
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '404|Payment attempt not found.';
    END IF;

    IF v_attempt_status <> 'Pending Verification' THEN
        SET v_err_msg = CONCAT('400|Cannot reject attempt in status ''', v_attempt_status, '''.');
        ROLLBACK;
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = v_err_msg;
    END IF;

    UPDATE `customer_payment_attempts`
       SET `attempt_status` = 'Rejected',
           `rejection_reason` = v_clean_reason,
           `reviewed_at` = v_now
     WHERE `id` = p_attempt_id
       AND `customer_payment_id` = v_payment_id;

    SELECT
        COALESCE(SUM(CASE
            WHEN `attempt_status` = 'Verified'
             AND (v_cutoff_attempt_id IS NULL OR `id` > v_cutoff_attempt_id)
            THEN `amount` ELSE 0.00 END), 0.00),
        SUM(CASE WHEN `attempt_status` = 'Pending Verification' THEN 1 ELSE 0 END)
      INTO v_verified_attempts, v_pending_count
      FROM `customer_payment_attempts`
     WHERE `customer_payment_id` = v_payment_id;

    SET v_confirmed_paid = v_legacy_baseline + v_verified_attempts;
    SET v_new_status = CASE
        WHEN v_confirmed_paid >= COALESCE(v_total_amount, 0.00) THEN 'Paid'
        WHEN v_confirmed_paid > 0.00 THEN 'Partial'
        WHEN COALESCE(v_pending_count, 0) > 0 THEN 'Pending Verification'
        ELSE 'Rejected'
    END;

    UPDATE `customer_payments`
       SET `payment_status` = v_new_status,
           `rejection_reason` = v_clean_reason,
           `updated_at` = v_now
     WHERE `id` = v_payment_id;

    UPDATE `vp_sales`
       SET `amount_received` = LEAST(COALESCE(v_total_amount, 0.00), v_confirmed_paid),
           `payment_status` = v_new_status,
           `updated_at` = v_now
     WHERE `id` = p_sale_id
       AND `vendor_id` = p_vendor_id;

    COMMIT;

    SELECT
        p_attempt_id AS `attempt_id`,
        'Rejected' AS `attempt_status`,
        v_new_status AS `payment_status`,
        v_confirmed_paid AS `verified_paid_amount`,
        GREATEST(0.00, COALESCE(v_total_amount, 0.00) - v_confirmed_paid) AS `remaining_balance`,
        0 AS `already_verified`;
END$$

DELIMITER ;

CALL `sp_vp_ensure_payment_verification_schema`();

