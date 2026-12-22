-- ============================================================================
-- ARPPB: Middleman Customer Order UTR Payment Verification Stored Procedures
-- Script: MiddlemanOrderPaymentVerificationStoredProcedures.sql
-- Purpose:
--   Moves GetCustomerOrderPayments, VerifyCustomerPaymentAttempt, and
--   RejectCustomerPaymentAttempt out of MiddlemanIncomingOrdersController into
--   transactional MySQL stored procedures (matching Vendor Portal SP design).
-- ============================================================================

DELIMITER $$

-- ----------------------------------------------------------------------------
-- 1. Get customer payment summary & UTR attempt history for a Middleman order
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_mc_order_payments_get`$$
CREATE PROCEDURE `sp_mc_order_payments_get`(
    IN p_middleman_user_id BIGINT,
    IN p_order_identifier VARCHAR(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
)
BEGIN
    DECLARE v_clean_id VARCHAR(64) COLLATE utf8mb4_unicode_ci DEFAULT TRIM(COALESCE(p_order_identifier, ''));
    DECLARE v_is_numeric TINYINT(1) DEFAULT 0;
    DECLARE v_sale_id BIGINT DEFAULT NULL;
    DECLARE v_order_code VARCHAR(64) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_sale_code VARCHAR(64) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_total_amount DECIMAL(14,2) DEFAULT 0.00;
    DECLARE v_amount_received DECIMAL(14,2) DEFAULT 0.00;
    DECLARE v_sale_payment_status VARCHAR(30) COLLATE utf8mb4_unicode_ci DEFAULT 'Unpaid';
    DECLARE v_order_status VARCHAR(40) COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_otp_status VARCHAR(40) COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_is_cancelled TINYINT(1) DEFAULT 0;

    DECLARE v_payment_id BIGINT DEFAULT NULL;
    DECLARE v_payment_amount DECIMAL(14,2) DEFAULT 0.00;
    DECLARE v_payment_mode VARCHAR(20) COLLATE utf8mb4_unicode_ci DEFAULT 'Full';
    DECLARE v_payment_status VARCHAR(30) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_legacy_baseline DECIMAL(12,2) DEFAULT 0.00;
    DECLARE v_cutoff_attempt_id INT DEFAULT NULL;

    DECLARE v_verified_attempts DECIMAL(14,2) DEFAULT 0.00;
    DECLARE v_pending_amount DECIMAL(14,2) DEFAULT 0.00;
    DECLARE v_confirmed_paid DECIMAL(14,2) DEFAULT 0.00;
    DECLARE v_remaining DECIMAL(14,2) DEFAULT 0.00;
    DECLARE v_resolved_order_code VARCHAR(64) COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_resolved_pay_status VARCHAR(30) COLLATE utf8mb4_unicode_ci DEFAULT 'Unpaid';

    IF v_clean_id = '' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '404|Customer order not found or unauthorized.';
    END IF;

    SET v_is_numeric = IF(v_clean_id REGEXP '^[0-9]+$', 1, 0);

    SELECT `id`, `order_code`, `sale_code`, `total_amount`, `amount_received`,
           `payment_status`, `order_status`, `otp_status`
      INTO v_sale_id, v_order_code, v_sale_code, v_total_amount, v_amount_received,
           v_sale_payment_status, v_order_status, v_otp_status
      FROM `vp_sales`
     WHERE `middleman_id` = p_middleman_user_id
       AND `vendor_id` = 0
       AND (
           (v_is_numeric = 1 AND `id` = CAST(v_clean_id AS UNSIGNED))
           OR (v_is_numeric = 0 AND (
               LOWER(TRIM(COALESCE(`order_code`, ''))) COLLATE utf8mb4_unicode_ci = LOWER(v_clean_id) COLLATE utf8mb4_unicode_ci
               OR LOWER(TRIM(COALESCE(`sale_code`, ''))) COLLATE utf8mb4_unicode_ci = LOWER(v_clean_id) COLLATE utf8mb4_unicode_ci
           ))
       )
     LIMIT 1;

    IF v_sale_id IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '404|Customer order not found or unauthorized.';
    END IF;

    SET v_is_cancelled = IF(
        LOWER(TRIM(COALESCE(v_order_status, ''))) IN ('rejected', 'cancelled')
        OR LOWER(TRIM(COALESCE(v_otp_status, ''))) IN ('rejected', 'cancelled'),
        1, 0
    );

    SELECT `id`, `amount`, COALESCE(NULLIF(TRIM(`payment_mode`), ''), 'Full'), `payment_status`,
           COALESCE(`legacy_confirmed_baseline`, 0.00), `baseline_cutoff_attempt_id`
      INTO v_payment_id, v_payment_amount, v_payment_mode, v_payment_status,
           v_legacy_baseline, v_cutoff_attempt_id
      FROM `customer_payments`
     WHERE LOWER(TRIM(COALESCE(`seller_type`, ''))) COLLATE utf8mb4_unicode_ci = 'middleman'
       AND `seller_id` = p_middleman_user_id
       AND (
           `sale_id` = v_sale_id
           OR (COALESCE(v_order_code, '') <> '' AND COALESCE(`order_code`, '') COLLATE utf8mb4_unicode_ci = v_order_code COLLATE utf8mb4_unicode_ci)
           OR (COALESCE(v_sale_code, '') <> '' AND COALESCE(`order_code`, '') COLLATE utf8mb4_unicode_ci = v_sale_code COLLATE utf8mb4_unicode_ci)
       )
     ORDER BY `updated_at` DESC, `id` DESC
     LIMIT 1;

    IF v_payment_id IS NOT NULL THEN
        SELECT
            COALESCE(SUM(CASE
                WHEN `attempt_status` = 'Verified'
                 AND (v_cutoff_attempt_id IS NULL OR `id` > v_cutoff_attempt_id)
                THEN CASE
                    WHEN `amount` > 0.00 THEN `amount`
                    WHEN COALESCE(v_payment_amount, 0.00) > 0.00 THEN v_payment_amount
                    ELSE GREATEST(0.00, COALESCE(v_total_amount, 0.00))
                END
                ELSE 0.00 END), 0.00),
            COALESCE(SUM(CASE
                WHEN v_is_cancelled = 0 AND `attempt_status` = 'Pending Verification'
                THEN CASE
                    WHEN `amount` > 0.00 THEN `amount`
                    WHEN COALESCE(v_payment_amount, 0.00) > 0.00 THEN v_payment_amount
                    ELSE GREATEST(0.00, COALESCE(v_total_amount, 0.00))
                END
                ELSE 0.00 END), 0.00)
          INTO v_verified_attempts, v_pending_amount
          FROM `customer_payment_attempts`
         WHERE `customer_payment_id` = v_payment_id;

        SET v_confirmed_paid = COALESCE(v_legacy_baseline, 0.00) + COALESCE(v_verified_attempts, 0.00);
    ELSE
        SET v_confirmed_paid = COALESCE(v_amount_received, 0.00);
        SET v_pending_amount = 0.00;
    END IF;

    IF v_confirmed_paid <= 0.00 AND COALESCE(v_amount_received, 0.00) > 0.00 THEN
        SET v_confirmed_paid = v_amount_received;
    END IF;
    SET v_confirmed_paid = LEAST(COALESCE(v_total_amount, 0.00), GREATEST(0.00, v_confirmed_paid));

    SET v_remaining = IF(v_is_cancelled = 1, 0.00, GREATEST(0.00, COALESCE(v_total_amount, 0.00) - v_confirmed_paid));
    SET v_resolved_order_code = COALESCE(NULLIF(TRIM(v_order_code), ''), v_sale_code);
    SET v_resolved_pay_status = IF(
        v_is_cancelled = 1,
        'Cancelled',
        COALESCE(NULLIF(TRIM(v_payment_status), ''), NULLIF(TRIM(v_sale_payment_status), ''), 'Unpaid')
    );

    -- Result set 1: Summary
    SELECT
        v_sale_id AS `order_id`,
        v_resolved_order_code AS `order_code`,
        COALESCE(v_total_amount, 0.00) AS `order_total`,
        v_confirmed_paid AS `verified_paid_amount`,
        v_pending_amount AS `pending_verification_amount`,
        v_remaining AS `remaining_balance`,
        COALESCE(v_payment_mode, 'Full') AS `payment_mode`,
        v_resolved_pay_status AS `payment_status`;

    -- Result set 2: Attempt history
    SELECT
        `id`,
        `attempt_number`,
        `payment_method`,
        CASE
            WHEN `amount` > 0.00 THEN `amount`
            WHEN COALESCE(v_payment_amount, 0.00) > 0.00 THEN v_payment_amount
            ELSE GREATEST(0.00, COALESCE(v_total_amount, 0.00))
        END AS `amount`,
        `transaction_reference`,
        `transaction_date`,
        `attempt_status`,
        `rejection_reason`,
        `submitted_at`,
        `reviewed_at`
      FROM `customer_payment_attempts`
     WHERE v_payment_id IS NOT NULL
       AND `customer_payment_id` = v_payment_id
     ORDER BY `submitted_at` DESC, `id` DESC;
END$$

-- ----------------------------------------------------------------------------
-- 2. Verify a pending customer UTR payment attempt (transactional FOR UPDATE)
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_mc_order_payment_attempt_verify`$$
CREATE PROCEDURE `sp_mc_order_payment_attempt_verify`(
    IN p_middleman_user_id BIGINT,
    IN p_order_identifier VARCHAR(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_attempt_id BIGINT
)
BEGIN
    DECLARE v_now DATETIME(6) DEFAULT UTC_TIMESTAMP(6);
    DECLARE v_clean_id VARCHAR(64) COLLATE utf8mb4_unicode_ci DEFAULT TRIM(COALESCE(p_order_identifier, ''));
    DECLARE v_is_numeric TINYINT(1) DEFAULT 0;
    DECLARE v_sale_id BIGINT DEFAULT NULL;
    DECLARE v_customer_user_id BIGINT DEFAULT NULL;
    DECLARE v_order_code VARCHAR(64) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_sale_code VARCHAR(64) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_total_amount DECIMAL(14,2) DEFAULT 0.00;
    DECLARE v_order_status VARCHAR(40) COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_otp_status VARCHAR(40) COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_resolved_order_code VARCHAR(64) COLLATE utf8mb4_unicode_ci DEFAULT '';

    DECLARE v_payment_id BIGINT DEFAULT NULL;
    DECLARE v_payment_amount DECIMAL(14,2) DEFAULT 0.00;
    DECLARE v_payment_status VARCHAR(30) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_legacy_baseline DECIMAL(12,2) DEFAULT 0.00;
    DECLARE v_cutoff_attempt_id INT DEFAULT NULL;

    DECLARE v_attempt_status VARCHAR(30) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_attempt_amount DECIMAL(14,2) DEFAULT 0.00;
    DECLARE v_tr_ref VARCHAR(128) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_effective_amount DECIMAL(14,2) DEFAULT 0.00;

    DECLARE v_verified_attempts DECIMAL(14,2) DEFAULT 0.00;
    DECLARE v_pending_count INT DEFAULT 0;
    DECLARE v_confirmed_paid DECIMAL(14,2) DEFAULT 0.00;
    DECLARE v_clamped_paid DECIMAL(14,2) DEFAULT 0.00;
    DECLARE v_remaining_balance DECIMAL(14,2) DEFAULT 0.00;
    DECLARE v_new_status VARCHAR(30) COLLATE utf8mb4_unicode_ci DEFAULT 'Unpaid';
    DECLARE v_ledger_status VARCHAR(30) COLLATE utf8mb4_unicode_ci DEFAULT 'Pending';
    DECLARE v_err_msg VARCHAR(255) COLLATE utf8mb4_unicode_ci;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        RESIGNAL;
    END;

    IF v_clean_id = '' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '404|Customer order not found or unauthorized.';
    END IF;

    SET v_is_numeric = IF(v_clean_id REGEXP '^[0-9]+$', 1, 0);

    START TRANSACTION;

    SELECT `id`, `customer_user_id`, `order_code`, `sale_code`, `total_amount`, `order_status`, `otp_status`
      INTO v_sale_id, v_customer_user_id, v_order_code, v_sale_code, v_total_amount, v_order_status, v_otp_status
      FROM `vp_sales`
     WHERE `middleman_id` = p_middleman_user_id
       AND `vendor_id` = 0
       AND (
           (v_is_numeric = 1 AND `id` = CAST(v_clean_id AS UNSIGNED))
           OR (v_is_numeric = 0 AND (
               LOWER(TRIM(COALESCE(`order_code`, ''))) COLLATE utf8mb4_unicode_ci = LOWER(v_clean_id) COLLATE utf8mb4_unicode_ci
               OR LOWER(TRIM(COALESCE(`sale_code`, ''))) COLLATE utf8mb4_unicode_ci = LOWER(v_clean_id) COLLATE utf8mb4_unicode_ci
           ))
       )
     LIMIT 1
     FOR UPDATE;

    IF v_sale_id IS NULL THEN
        ROLLBACK;
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '404|Customer order not found or unauthorized.';
    END IF;

    IF LOWER(TRIM(COALESCE(v_order_status, ''))) IN ('rejected', 'cancelled')
       OR LOWER(TRIM(COALESCE(v_otp_status, ''))) IN ('rejected', 'cancelled') THEN
        ROLLBACK;
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '400|Cannot verify payment for a rejected or cancelled order.';
    END IF;

    SET v_resolved_order_code = COALESCE(NULLIF(TRIM(v_order_code), ''), v_sale_code);

    SELECT `id`, `amount`, `payment_status`,
           COALESCE(`legacy_confirmed_baseline`, 0.00), `baseline_cutoff_attempt_id`
      INTO v_payment_id, v_payment_amount, v_payment_status, v_legacy_baseline, v_cutoff_attempt_id
      FROM `customer_payments`
     WHERE LOWER(TRIM(COALESCE(`seller_type`, ''))) COLLATE utf8mb4_unicode_ci = 'middleman'
       AND `seller_id` = p_middleman_user_id
       AND (
           `sale_id` = v_sale_id
           OR (COALESCE(v_order_code, '') <> '' AND COALESCE(`order_code`, '') COLLATE utf8mb4_unicode_ci = v_order_code COLLATE utf8mb4_unicode_ci)
           OR (COALESCE(v_sale_code, '') <> '' AND COALESCE(`order_code`, '') COLLATE utf8mb4_unicode_ci = v_sale_code COLLATE utf8mb4_unicode_ci)
       )
     ORDER BY `updated_at` DESC, `id` DESC
     LIMIT 1
     FOR UPDATE;

    IF v_payment_id IS NULL THEN
        ROLLBACK;
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '404|Payment record not found.';
    END IF;

    SELECT `attempt_status`, `amount`, `transaction_reference`
      INTO v_attempt_status, v_attempt_amount, v_tr_ref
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
        SELECT
            COALESCE(SUM(CASE
                WHEN `attempt_status` = 'Verified'
                 AND (v_cutoff_attempt_id IS NULL OR `id` > v_cutoff_attempt_id)
                THEN CASE
                    WHEN `amount` > 0.00 THEN `amount`
                    WHEN COALESCE(v_payment_amount, 0.00) > 0.00 THEN v_payment_amount
                    ELSE GREATEST(0.00, COALESCE(v_total_amount, 0.00))
                END
                ELSE 0.00 END), 0.00)
          INTO v_verified_attempts
          FROM `customer_payment_attempts`
         WHERE `customer_payment_id` = v_payment_id;

        SET v_clamped_paid = LEAST(COALESCE(v_total_amount, 0.00), GREATEST(0.00, COALESCE(v_legacy_baseline, 0.00) + COALESCE(v_verified_attempts, 0.00)));
        SET v_remaining_balance = GREATEST(0.00, COALESCE(v_total_amount, 0.00) - v_clamped_paid);

        COMMIT;

        SELECT
            p_attempt_id AS `attempt_id`,
            'Verified' AS `attempt_status`,
            COALESCE(v_payment_status, 'Paid') AS `payment_status`,
            v_clamped_paid AS `verified_paid_amount`,
            v_remaining_balance AS `remaining_balance`,
            1 AS `already_verified`,
            v_customer_user_id AS `customer_user_id`,
            v_resolved_order_code AS `order_code`,
            v_tr_ref AS `transaction_reference`,
            0.00 AS `effective_amount`;
    ELSE
        IF v_attempt_status <> 'Pending Verification' THEN
            SET v_err_msg = CONCAT('400|Cannot verify attempt in status ''', v_attempt_status, '''.');
            ROLLBACK;
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = v_err_msg;
        END IF;

        SET v_effective_amount = CASE
            WHEN COALESCE(v_attempt_amount, 0.00) > 0.00 THEN v_attempt_amount
            WHEN COALESCE(v_payment_amount, 0.00) > 0.00 THEN v_payment_amount
            ELSE GREATEST(0.00, COALESCE(v_total_amount, 0.00))
        END;

        UPDATE `customer_payment_attempts`
           SET `attempt_status` = 'Verified',
               `reviewed_by_user_id` = p_middleman_user_id,
               `reviewed_at` = v_now,
               `amount` = IF(`amount` <= 0.00 AND v_effective_amount > 0.00, v_effective_amount, `amount`),
               `seller_type` = IF(COALESCE(NULLIF(TRIM(`seller_type`), ''), '') = '', 'Middleman', `seller_type`),
               `seller_id` = IF(COALESCE(`seller_id`, 0) <= 0, p_middleman_user_id, `seller_id`)
         WHERE `id` = p_attempt_id
           AND `customer_payment_id` = v_payment_id;

        SELECT
            COALESCE(SUM(CASE
                WHEN `attempt_status` = 'Verified'
                 AND (v_cutoff_attempt_id IS NULL OR `id` > v_cutoff_attempt_id)
                THEN CASE
                    WHEN `amount` > 0.00 THEN `amount`
                    WHEN COALESCE(v_payment_amount, 0.00) > 0.00 THEN v_payment_amount
                    ELSE GREATEST(0.00, COALESCE(v_total_amount, 0.00))
                END
                ELSE 0.00 END), 0.00),
            SUM(CASE WHEN `attempt_status` = 'Pending Verification' THEN 1 ELSE 0 END)
          INTO v_verified_attempts, v_pending_count
          FROM `customer_payment_attempts`
         WHERE `customer_payment_id` = v_payment_id;

        SET v_confirmed_paid = COALESCE(v_legacy_baseline, 0.00) + COALESCE(v_verified_attempts, 0.00);
        SET v_clamped_paid = LEAST(COALESCE(v_total_amount, 0.00), GREATEST(0.00, v_confirmed_paid));
        SET v_remaining_balance = GREATEST(0.00, COALESCE(v_total_amount, 0.00) - v_clamped_paid);

        SET v_new_status = CASE
            WHEN v_clamped_paid >= COALESCE(v_total_amount, 0.00) AND COALESCE(v_total_amount, 0.00) > 0.00 THEN 'Paid'
            WHEN v_clamped_paid > 0.00 THEN 'Partial'
            WHEN COALESCE(v_pending_count, 0) > 0 THEN 'Pending Verification'
            ELSE 'Unpaid'
        END;

        UPDATE `customer_payments`
           SET `payment_status` = v_new_status,
               `verified_by_user_id` = p_middleman_user_id,
               `verified_at` = v_now,
               `rejection_reason` = NULL,
               `updated_at` = v_now
         WHERE `id` = v_payment_id;

        UPDATE `vp_sales`
           SET `amount_received` = v_clamped_paid,
               `payment_status` = v_new_status,
               `updated_at` = v_now
         WHERE `id` = v_sale_id
           AND `middleman_id` = p_middleman_user_id;

        IF COALESCE(v_order_code, '') <> '' OR COALESCE(v_sale_code, '') <> '' THEN
            SET v_ledger_status = CASE
                WHEN v_new_status = 'Paid' THEN 'Settled'
                WHEN v_new_status = 'Partial' THEN 'Partial'
                ELSE 'Pending'
            END;

            UPDATE `middleman_ledger`
               SET `settled_amount` = LEAST(GREATEST(`debit`, `credit`), v_clamped_paid),
                   `outstanding_amount` = v_remaining_balance,
                   `status` = v_ledger_status,
                   `updated_at` = v_now
             WHERE `middleman_id` = p_middleman_user_id
               AND (
                   (COALESCE(v_order_code, '') <> '' AND COALESCE(`transaction_id`, '') COLLATE utf8mb4_unicode_ci = v_order_code COLLATE utf8mb4_unicode_ci)
                   OR (COALESCE(v_sale_code, '') <> '' AND COALESCE(`transaction_id`, '') COLLATE utf8mb4_unicode_ci = v_sale_code COLLATE utf8mb4_unicode_ci)
               );

            UPDATE `vm_centralized_transactions`
               SET `paid_amount` = v_clamped_paid,
                   `outstanding_amount` = v_remaining_balance,
                   `payment_status` = v_new_status,
                   `updated_at` = v_now
             WHERE (COALESCE(v_order_code, '') <> '' AND (
                       COALESCE(`transaction_id`, '') COLLATE utf8mb4_unicode_ci = v_order_code COLLATE utf8mb4_unicode_ci
                       OR COALESCE(`order_reference`, '') COLLATE utf8mb4_unicode_ci = v_order_code COLLATE utf8mb4_unicode_ci
                   ))
                OR (COALESCE(v_sale_code, '') <> '' AND (
                       COALESCE(`transaction_id`, '') COLLATE utf8mb4_unicode_ci = v_sale_code COLLATE utf8mb4_unicode_ci
                       OR COALESCE(`order_reference`, '') COLLATE utf8mb4_unicode_ci = v_sale_code COLLATE utf8mb4_unicode_ci
                   ));
        END IF;

        COMMIT;

        SELECT
            p_attempt_id AS `attempt_id`,
            'Verified' AS `attempt_status`,
            v_new_status AS `payment_status`,
            v_clamped_paid AS `verified_paid_amount`,
            v_remaining_balance AS `remaining_balance`,
            0 AS `already_verified`,
            v_customer_user_id AS `customer_user_id`,
            v_resolved_order_code AS `order_code`,
            v_tr_ref AS `transaction_reference`,
            v_effective_amount AS `effective_amount`;
    END IF;
END$$

-- ----------------------------------------------------------------------------
-- 3. Reject a pending customer UTR payment attempt (transactional FOR UPDATE)
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_mc_order_payment_attempt_reject`$$
CREATE PROCEDURE `sp_mc_order_payment_attempt_reject`(
    IN p_middleman_user_id BIGINT,
    IN p_order_identifier VARCHAR(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_attempt_id BIGINT,
    IN p_reason VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
)
BEGIN
    DECLARE v_now DATETIME(6) DEFAULT UTC_TIMESTAMP(6);
    DECLARE v_clean_id VARCHAR(64) COLLATE utf8mb4_unicode_ci DEFAULT TRIM(COALESCE(p_order_identifier, ''));
    DECLARE v_clean_reason VARCHAR(500) COLLATE utf8mb4_unicode_ci DEFAULT COALESCE(NULLIF(TRIM(p_reason), ''), 'Rejected by middleman');
    DECLARE v_is_numeric TINYINT(1) DEFAULT 0;
    DECLARE v_sale_id BIGINT DEFAULT NULL;
    DECLARE v_customer_user_id BIGINT DEFAULT NULL;
    DECLARE v_order_code VARCHAR(64) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_sale_code VARCHAR(64) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_total_amount DECIMAL(14,2) DEFAULT 0.00;
    DECLARE v_resolved_order_code VARCHAR(64) COLLATE utf8mb4_unicode_ci DEFAULT '';

    DECLARE v_payment_id BIGINT DEFAULT NULL;
    DECLARE v_payment_amount DECIMAL(14,2) DEFAULT 0.00;
    DECLARE v_legacy_baseline DECIMAL(12,2) DEFAULT 0.00;
    DECLARE v_cutoff_attempt_id INT DEFAULT NULL;

    DECLARE v_attempt_status VARCHAR(30) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_attempt_amount DECIMAL(14,2) DEFAULT 0.00;
    DECLARE v_tr_ref VARCHAR(128) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_effective_amount DECIMAL(14,2) DEFAULT 0.00;

    DECLARE v_verified_attempts DECIMAL(14,2) DEFAULT 0.00;
    DECLARE v_pending_count INT DEFAULT 0;
    DECLARE v_confirmed_paid DECIMAL(14,2) DEFAULT 0.00;
    DECLARE v_clamped_paid DECIMAL(14,2) DEFAULT 0.00;
    DECLARE v_remaining_balance DECIMAL(14,2) DEFAULT 0.00;
    DECLARE v_new_status VARCHAR(30) COLLATE utf8mb4_unicode_ci DEFAULT 'Rejected';
    DECLARE v_ledger_status VARCHAR(30) COLLATE utf8mb4_unicode_ci DEFAULT 'Pending';
    DECLARE v_err_msg VARCHAR(255) COLLATE utf8mb4_unicode_ci;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        RESIGNAL;
    END;

    IF v_clean_id = '' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '404|Customer order not found or unauthorized.';
    END IF;

    SET v_is_numeric = IF(v_clean_id REGEXP '^[0-9]+$', 1, 0);

    START TRANSACTION;

    SELECT `id`, `customer_user_id`, `order_code`, `sale_code`, `total_amount`
      INTO v_sale_id, v_customer_user_id, v_order_code, v_sale_code, v_total_amount
      FROM `vp_sales`
     WHERE `middleman_id` = p_middleman_user_id
       AND `vendor_id` = 0
       AND (
           (v_is_numeric = 1 AND `id` = CAST(v_clean_id AS UNSIGNED))
           OR (v_is_numeric = 0 AND (
               LOWER(TRIM(COALESCE(`order_code`, ''))) COLLATE utf8mb4_unicode_ci = LOWER(v_clean_id) COLLATE utf8mb4_unicode_ci
               OR LOWER(TRIM(COALESCE(`sale_code`, ''))) COLLATE utf8mb4_unicode_ci = LOWER(v_clean_id) COLLATE utf8mb4_unicode_ci
           ))
       )
     LIMIT 1
     FOR UPDATE;

    IF v_sale_id IS NULL THEN
        ROLLBACK;
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '404|Customer order not found or unauthorized.';
    END IF;

    SET v_resolved_order_code = COALESCE(NULLIF(TRIM(v_order_code), ''), v_sale_code);

    SELECT `id`, `amount`, COALESCE(`legacy_confirmed_baseline`, 0.00), `baseline_cutoff_attempt_id`
      INTO v_payment_id, v_payment_amount, v_legacy_baseline, v_cutoff_attempt_id
      FROM `customer_payments`
     WHERE LOWER(TRIM(COALESCE(`seller_type`, ''))) COLLATE utf8mb4_unicode_ci = 'middleman'
       AND `seller_id` = p_middleman_user_id
       AND (
           `sale_id` = v_sale_id
           OR (COALESCE(v_order_code, '') <> '' AND COALESCE(`order_code`, '') COLLATE utf8mb4_unicode_ci = v_order_code COLLATE utf8mb4_unicode_ci)
           OR (COALESCE(v_sale_code, '') <> '' AND COALESCE(`order_code`, '') COLLATE utf8mb4_unicode_ci = v_sale_code COLLATE utf8mb4_unicode_ci)
       )
     ORDER BY `updated_at` DESC, `id` DESC
     LIMIT 1
     FOR UPDATE;

    IF v_payment_id IS NULL THEN
        ROLLBACK;
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '404|Payment record not found.';
    END IF;

    SELECT `attempt_status`, `amount`, `transaction_reference`
      INTO v_attempt_status, v_attempt_amount, v_tr_ref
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

    SET v_effective_amount = CASE
        WHEN COALESCE(v_attempt_amount, 0.00) > 0.00 THEN v_attempt_amount
        WHEN COALESCE(v_payment_amount, 0.00) > 0.00 THEN v_payment_amount
        ELSE GREATEST(0.00, COALESCE(v_total_amount, 0.00))
    END;

    UPDATE `customer_payment_attempts`
       SET `attempt_status` = 'Rejected',
           `rejection_reason` = v_clean_reason,
           `reviewed_by_user_id` = p_middleman_user_id,
           `reviewed_at` = v_now,
           `amount` = IF(`amount` <= 0.00 AND v_effective_amount > 0.00, v_effective_amount, `amount`),
           `seller_type` = IF(COALESCE(NULLIF(TRIM(`seller_type`), ''), '') = '', 'Middleman', `seller_type`),
           `seller_id` = IF(COALESCE(`seller_id`, 0) <= 0, p_middleman_user_id, `seller_id`)
     WHERE `id` = p_attempt_id
       AND `customer_payment_id` = v_payment_id;

    SELECT
        COALESCE(SUM(CASE
            WHEN `attempt_status` = 'Verified'
             AND (v_cutoff_attempt_id IS NULL OR `id` > v_cutoff_attempt_id)
            THEN CASE
                WHEN `amount` > 0.00 THEN `amount`
                WHEN COALESCE(v_payment_amount, 0.00) > 0.00 THEN v_payment_amount
                ELSE GREATEST(0.00, COALESCE(v_total_amount, 0.00))
            END
            ELSE 0.00 END), 0.00),
        SUM(CASE WHEN `attempt_status` = 'Pending Verification' THEN 1 ELSE 0 END)
      INTO v_verified_attempts, v_pending_count
      FROM `customer_payment_attempts`
     WHERE `customer_payment_id` = v_payment_id;

    SET v_confirmed_paid = COALESCE(v_legacy_baseline, 0.00) + COALESCE(v_verified_attempts, 0.00);
    SET v_clamped_paid = LEAST(COALESCE(v_total_amount, 0.00), GREATEST(0.00, v_confirmed_paid));
    SET v_remaining_balance = GREATEST(0.00, COALESCE(v_total_amount, 0.00) - v_clamped_paid);

    SET v_new_status = CASE
        WHEN v_clamped_paid >= COALESCE(v_total_amount, 0.00) AND COALESCE(v_total_amount, 0.00) > 0.00 THEN 'Paid'
        WHEN v_clamped_paid > 0.00 THEN 'Partial'
        WHEN COALESCE(v_pending_count, 0) > 0 THEN 'Pending Verification'
        ELSE 'Rejected'
    END;

    UPDATE `customer_payments`
       SET `payment_status` = v_new_status,
           `rejection_reason` = v_clean_reason,
           `updated_at` = v_now
     WHERE `id` = v_payment_id;

    UPDATE `vp_sales`
       SET `amount_received` = v_clamped_paid,
           `payment_status` = v_new_status,
           `updated_at` = v_now
     WHERE `id` = v_sale_id
       AND `middleman_id` = p_middleman_user_id;

    IF COALESCE(v_order_code, '') <> '' OR COALESCE(v_sale_code, '') <> '' THEN
        SET v_ledger_status = CASE
            WHEN v_new_status = 'Paid' THEN 'Settled'
            WHEN v_new_status = 'Partial' THEN 'Partial'
            ELSE 'Pending'
        END;

        UPDATE `middleman_ledger`
           SET `settled_amount` = LEAST(GREATEST(`debit`, `credit`), v_clamped_paid),
               `outstanding_amount` = v_remaining_balance,
               `status` = v_ledger_status,
               `updated_at` = v_now
         WHERE `middleman_id` = p_middleman_user_id
           AND (
               (COALESCE(v_order_code, '') <> '' AND COALESCE(`transaction_id`, '') COLLATE utf8mb4_unicode_ci = v_order_code COLLATE utf8mb4_unicode_ci)
               OR (COALESCE(v_sale_code, '') <> '' AND COALESCE(`transaction_id`, '') COLLATE utf8mb4_unicode_ci = v_sale_code COLLATE utf8mb4_unicode_ci)
           );

        UPDATE `vm_centralized_transactions`
           SET `paid_amount` = v_clamped_paid,
               `outstanding_amount` = v_remaining_balance,
               `payment_status` = v_new_status,
               `updated_at` = v_now
         WHERE (COALESCE(v_order_code, '') <> '' AND (
                   COALESCE(`transaction_id`, '') COLLATE utf8mb4_unicode_ci = v_order_code COLLATE utf8mb4_unicode_ci
                   OR COALESCE(`order_reference`, '') COLLATE utf8mb4_unicode_ci = v_order_code COLLATE utf8mb4_unicode_ci
               ))
            OR (COALESCE(v_sale_code, '') <> '' AND (
                   COALESCE(`transaction_id`, '') COLLATE utf8mb4_unicode_ci = v_sale_code COLLATE utf8mb4_unicode_ci
                   OR COALESCE(`order_reference`, '') COLLATE utf8mb4_unicode_ci = v_sale_code COLLATE utf8mb4_unicode_ci
               ));
    END IF;

    COMMIT;

    SELECT
        p_attempt_id AS `attempt_id`,
        'Rejected' AS `attempt_status`,
        v_new_status AS `payment_status`,
        v_clamped_paid AS `verified_paid_amount`,
        v_remaining_balance AS `remaining_balance`,
        0 AS `already_verified`,
        v_customer_user_id AS `customer_user_id`,
        v_resolved_order_code AS `order_code`,
        v_tr_ref AS `transaction_reference`,
        v_effective_amount AS `effective_amount`;
END$$

-- ----------------------------------------------------------------------------
-- 4. Batch payment/UTR enrichment for Middleman incoming customer orders
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_mc_orders_enrichment_get`$$
CREATE PROCEDURE `sp_mc_orders_enrichment_get`(
    IN p_middleman_user_id BIGINT,
    IN p_order_ids TEXT CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_order_codes_lower TEXT CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
)
BEGIN
    DECLARE v_ids TEXT COLLATE utf8mb4_unicode_ci DEFAULT TRIM(COALESCE(p_order_ids, ''));
    DECLARE v_codes TEXT COLLATE utf8mb4_unicode_ci DEFAULT LOWER(TRIM(COALESCE(p_order_codes_lower, '')));

    -- Result Set 1: Matching vp_sales records (paired codes + authoritative paid/status)
    SELECT
        v.`id`,
        v.`order_code`,
        v.`sale_code`,
        v.`amount_received`,
        v.`payment_status`,
        v.`order_status`
      FROM `vp_sales` v
     WHERE v.`middleman_id` = p_middleman_user_id
       AND v.`vendor_id` = 0
       AND (
           (v_ids <> '' AND FIND_IN_SET(CAST(v.`id` AS CHAR) COLLATE utf8mb4_unicode_ci, v_ids) > 0)
           OR (v_codes <> '' AND (
               (COALESCE(v.`order_code`, '') <> '' AND FIND_IN_SET(LOWER(TRIM(v.`order_code`)) COLLATE utf8mb4_unicode_ci, v_codes) > 0)
               OR (COALESCE(v.`sale_code`, '') <> '' AND FIND_IN_SET(LOWER(TRIM(v.`sale_code`)) COLLATE utf8mb4_unicode_ci, v_codes) > 0)
           ))
       );

    -- Result Set 2: Matching customer_payments with latest attempt UTR fallback
    SELECT
        cp.`id`,
        cp.`sale_id`,
        cp.`order_code`,
        NULLIF(TRIM(COALESCE(cp.`latest_transaction_reference`, '')), '') AS `latest_transaction_reference`,
        cp.`latest_transaction_date`,
        NULLIF(TRIM(COALESCE(cp.`payment_method`, '')), '') AS `payment_method`,
        (
            SELECT NULLIF(TRIM(a.`transaction_reference`), '')
              FROM `customer_payment_attempts` a
             WHERE a.`customer_payment_id` = cp.`id`
               AND NULLIF(TRIM(COALESCE(a.`transaction_reference`, '')), '') IS NOT NULL
             ORDER BY a.`submitted_at` DESC, a.`id` DESC
             LIMIT 1
        ) AS `attempt_transaction_reference`,
        (
            SELECT a.`transaction_date`
              FROM `customer_payment_attempts` a
             WHERE a.`customer_payment_id` = cp.`id`
               AND NULLIF(TRIM(COALESCE(a.`transaction_reference`, '')), '') IS NOT NULL
             ORDER BY a.`submitted_at` DESC, a.`id` DESC
             LIMIT 1
        ) AS `attempt_transaction_date`
      FROM `customer_payments` cp
     WHERE (
         LOWER(TRIM(COALESCE(cp.`seller_type`, ''))) COLLATE utf8mb4_unicode_ci = 'middleman'
         OR cp.`seller_id` = p_middleman_user_id
     )
       AND (
           (cp.`sale_id` IS NOT NULL AND (
               (v_ids <> '' AND FIND_IN_SET(CAST(cp.`sale_id` AS CHAR) COLLATE utf8mb4_unicode_ci, v_ids) > 0)
               OR EXISTS (
                   SELECT 1 FROM `vp_sales` v
                    WHERE v.`id` = cp.`sale_id`
                      AND v.`middleman_id` = p_middleman_user_id
                      AND v.`vendor_id` = 0
                      AND v_codes <> ''
                      AND (
                          (COALESCE(v.`order_code`, '') <> '' AND FIND_IN_SET(LOWER(TRIM(v.`order_code`)) COLLATE utf8mb4_unicode_ci, v_codes) > 0)
                          OR (COALESCE(v.`sale_code`, '') <> '' AND FIND_IN_SET(LOWER(TRIM(v.`sale_code`)) COLLATE utf8mb4_unicode_ci, v_codes) > 0)
                      )
               )
           ))
           OR (COALESCE(cp.`order_code`, '') <> '' AND (
               (v_codes <> '' AND FIND_IN_SET(LOWER(TRIM(cp.`order_code`)) COLLATE utf8mb4_unicode_ci, v_codes) > 0)
               OR EXISTS (
                   SELECT 1 FROM `vp_sales` v
                    WHERE v.`middleman_id` = p_middleman_user_id
                      AND v.`vendor_id` = 0
                      AND v_ids <> ''
                      AND FIND_IN_SET(CAST(v.`id` AS CHAR) COLLATE utf8mb4_unicode_ci, v_ids) > 0
                      AND (
                          LOWER(TRIM(COALESCE(v.`order_code`, ''))) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(cp.`order_code`)) COLLATE utf8mb4_unicode_ci
                          OR LOWER(TRIM(COALESCE(v.`sale_code`, ''))) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(cp.`order_code`)) COLLATE utf8mb4_unicode_ci
                      )
               )
           ))
       )
     ORDER BY cp.`updated_at` DESC, cp.`id` DESC;

    -- Result Set 3: Fallback middleman_payments reference numbers
    SELECT
        mp.`transaction_id`,
        NULLIF(TRIM(COALESCE(mp.`reference_no`, '')), '') AS `reference_no`,
        mp.`payment_date`,
        NULLIF(TRIM(COALESCE(mp.`payment_mode`, '')), '') AS `payment_mode`
      FROM `middleman_payments` mp
     WHERE mp.`middleman_id` = p_middleman_user_id
       AND NULLIF(TRIM(COALESCE(mp.`reference_no`, '')), '') IS NOT NULL
       AND (
           (v_codes <> '' AND FIND_IN_SET(LOWER(TRIM(mp.`transaction_id`)) COLLATE utf8mb4_unicode_ci, v_codes) > 0)
           OR EXISTS (
               SELECT 1 FROM `vp_sales` v
                WHERE v.`middleman_id` = p_middleman_user_id
                  AND v.`vendor_id` = 0
                  AND v_ids <> ''
                  AND FIND_IN_SET(CAST(v.`id` AS CHAR) COLLATE utf8mb4_unicode_ci, v_ids) > 0
                  AND (
                      LOWER(TRIM(COALESCE(v.`order_code`, ''))) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(mp.`transaction_id`)) COLLATE utf8mb4_unicode_ci
                      OR LOWER(TRIM(COALESCE(v.`sale_code`, ''))) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(mp.`transaction_id`)) COLLATE utf8mb4_unicode_ci
                  )
           )
       )
     ORDER BY mp.`payment_date` DESC, mp.`id` DESC;
END$$

-- ----------------------------------------------------------------------------
-- 5. Resolve Customer notification target for Middleman order status updates
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_mc_order_notification_target_get`$$
CREATE PROCEDURE `sp_mc_order_notification_target_get`(
    IN p_order_identifier VARCHAR(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
)
BEGIN
    DECLARE v_clean_id VARCHAR(64) COLLATE utf8mb4_unicode_ci DEFAULT TRIM(COALESCE(p_order_identifier, ''));
    DECLARE v_customer_user_id BIGINT DEFAULT NULL;
    DECLARE v_order_code VARCHAR(64) COLLATE utf8mb4_unicode_ci DEFAULT NULL;

    IF v_clean_id <> '' THEN
        SELECT
            CASE WHEN TRIM(COALESCE(ms.`buyer_id`, '')) REGEXP '^[0-9]+$' THEN CAST(TRIM(ms.`buyer_id`) AS UNSIGNED) ELSE NULL END,
            ms.`sale_code`
          INTO v_customer_user_id, v_order_code
          FROM `middleman_sales` ms
         WHERE LOWER(TRIM(COALESCE(ms.`buyer_type`, ''))) COLLATE utf8mb4_unicode_ci = 'customer'
           AND (
               LOWER(TRIM(COALESCE(ms.`sale_code`, ''))) COLLATE utf8mb4_unicode_ci = LOWER(v_clean_id) COLLATE utf8mb4_unicode_ci
               OR (v_clean_id REGEXP '^[0-9]+$' AND ms.`id` = CAST(v_clean_id AS UNSIGNED))
           )
         ORDER BY ms.`id` DESC
         LIMIT 1;

        IF v_customer_user_id IS NULL THEN
            SELECT v.`customer_user_id`, COALESCE(NULLIF(TRIM(v.`order_code`), ''), v.`sale_code`)
              INTO v_customer_user_id, v_order_code
              FROM `vp_sales` v
             WHERE v.`vendor_id` = 0
               AND COALESCE(v.`middleman_id`, 0) > 0
               AND COALESCE(v.`customer_user_id`, 0) > 0
               AND (
                   LOWER(TRIM(COALESCE(v.`order_code`, ''))) COLLATE utf8mb4_unicode_ci = LOWER(v_clean_id) COLLATE utf8mb4_unicode_ci
                   OR LOWER(TRIM(COALESCE(v.`sale_code`, ''))) COLLATE utf8mb4_unicode_ci = LOWER(v_clean_id) COLLATE utf8mb4_unicode_ci
                   OR (v_clean_id REGEXP '^[0-9]+$' AND v.`id` = CAST(v_clean_id AS UNSIGNED))
               )
             ORDER BY v.`id` DESC
             LIMIT 1;
        END IF;
    END IF;

    SELECT
        v_customer_user_id AS `customer_user_id`,
        v_order_code AS `order_code`;
END$$

DELIMITER ;
