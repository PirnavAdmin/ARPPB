-- ============================================================================
-- ARPPB: Rollback Script for CustomerPaymentConsolidatedDeployment_20261228.sql
-- File:   Backend/DatabaseScripts/CustomerPaymentProcedures_Rollback_20261228.sql
-- Source: Read-only SHOW CREATE PROCEDURE snapshots captured 2026-12-28
--         from MariaDB 12.3.4-MariaDB-log (DEFINER stripped, LF normalized).
--
-- DO NOT execute unless rolling back CustomerPaymentConsolidatedDeployment_20261228.sql.
--
-- SCOPE:
--   1. Drops the 12 newly added stored procedures.
--   2. Restores the exact pre-deployment definitions of the 7 overwritten
--      stored procedures.
--   3. Leaves sp_vp_order_payments_get, sp_vp_order_payment_attempt_verify,
--      sp_vp_order_payment_attempt_reject, and sp_vp_ensure_payment_verification_schema
--      UNTOUCHED (they were already deployed and identical prior to 2026-12-28).
--   4. Leaves nullable UPI columns intact to prevent accidental data loss.
--      Manual DROP COLUMN statements are included as comments at the bottom.
-- ============================================================================

-- 1. Drop the 12 newly added stored procedures

DROP PROCEDURE IF EXISTS `sp_customer_resolve_order_core`;
DROP PROCEDURE IF EXISTS `sp_customer_order_payments_get`;
DROP PROCEDURE IF EXISTS `sp_customer_order_payment_details_get`;
DROP PROCEDURE IF EXISTS `sp_customer_order_payment_submit`;
DROP PROCEDURE IF EXISTS `sp_customer_order_payment_summaries_batch`;
DROP PROCEDURE IF EXISTS `sp_farmer_order_payments_get`;
DROP PROCEDURE IF EXISTS `sp_farmer_order_payment_attempt_verify`;
DROP PROCEDURE IF EXISTS `sp_farmer_order_payment_attempt_reject`;
DROP PROCEDURE IF EXISTS `sp_VendorProfile_UpsertUpi`;
DROP PROCEDURE IF EXISTS `sp_MiddlemanProfile_GetPaymentSettings`;
DROP PROCEDURE IF EXISTS `sp_MiddlemanProfile_UpsertUpi`;
DROP PROCEDURE IF EXISTS `sp_customer_cart_seller_payment_options_get`;

-- 2. Restore the 7 overwritten stored procedures to exact pre-deploy definitions
DELIMITER $$

-- Restore pre-deploy: sp_mc_order_payments_get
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

    
    SELECT
        v_sale_id AS `order_id`,
        v_resolved_order_code AS `order_code`,
        COALESCE(v_total_amount, 0.00) AS `order_total`,
        v_confirmed_paid AS `verified_paid_amount`,
        v_pending_amount AS `pending_verification_amount`,
        v_remaining AS `remaining_balance`,
        COALESCE(v_payment_mode, 'Full') AS `payment_mode`,
        v_resolved_pay_status AS `payment_status`;

    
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

-- Restore pre-deploy: sp_mc_order_payment_attempt_verify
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

-- Restore pre-deploy: sp_mc_order_payment_attempt_reject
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

-- Restore pre-deploy: sp_VendorProfile_GetAllPrimaryBanks
DROP PROCEDURE IF EXISTS `sp_VendorProfile_GetAllPrimaryBanks`$$
CREATE PROCEDURE `sp_VendorProfile_GetAllPrimaryBanks`()
BEGIN
    SELECT
        `id` AS Id,
        `vendor_profile_id` AS VendorProfileId,
        `account_holder_name` AS AccountHolderName,
        `bank_name` AS BankName,
        `branch_name` AS BranchName,
        `account_number` AS AccountNumber,
        `ifsc_code` AS IfscCode,
        `is_primary` AS IsPrimary,
        `created_at` AS CreatedAt,
        `updated_at` AS UpdatedAt
    FROM `vendor_bank_accounts`
    WHERE `is_primary` = 1
    ORDER BY `id`;
END$$

-- Restore pre-deploy: sp_VendorProfile_GetPrimaryBank
DROP PROCEDURE IF EXISTS `sp_VendorProfile_GetPrimaryBank`$$
CREATE PROCEDURE `sp_VendorProfile_GetPrimaryBank`(
    IN p_vendor_profile_id BIGINT
)
BEGIN
    SELECT
        `id` AS Id,
        `vendor_profile_id` AS VendorProfileId,
        `account_holder_name` AS AccountHolderName,
        `bank_name` AS BankName,
        `branch_name` AS BranchName,
        `account_number` AS AccountNumber,
        `ifsc_code` AS IfscCode,
        `is_primary` AS IsPrimary,
        `created_at` AS CreatedAt,
        `updated_at` AS UpdatedAt
    FROM `vendor_bank_accounts`
    WHERE `vendor_profile_id` = p_vendor_profile_id AND `is_primary` = 1
    ORDER BY `id`
    LIMIT 1;
END$$

-- Restore pre-deploy: sp_VendorProfile_UpsertBank
DROP PROCEDURE IF EXISTS `sp_VendorProfile_UpsertBank`$$
CREATE PROCEDURE `sp_VendorProfile_UpsertBank`(
    IN p_vendor_profile_id BIGINT,
    IN p_account_holder_name VARCHAR(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_bank_name VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_branch_name VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_account_number VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_ifsc_code VARCHAR(11) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
)
BEGIN
    DECLARE v_bank_id BIGINT DEFAULT NULL;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; RESIGNAL; END;

    START TRANSACTION;

    SELECT `id` INTO v_bank_id
      FROM `vendor_bank_accounts`
     WHERE `vendor_profile_id` = p_vendor_profile_id AND `is_primary` = 1
     ORDER BY `id`
     LIMIT 1
     FOR UPDATE;

    IF v_bank_id IS NULL THEN
        INSERT INTO `vendor_bank_accounts` (
            `vendor_profile_id`, `account_holder_name`, `bank_name`, `branch_name`,
            `account_number`, `ifsc_code`, `is_primary`, `created_at`, `updated_at`
        ) VALUES (
            p_vendor_profile_id, TRIM(p_account_holder_name), TRIM(p_bank_name), TRIM(p_branch_name),
            TRIM(p_account_number), UPPER(TRIM(p_ifsc_code)), 1, UTC_TIMESTAMP(6), UTC_TIMESTAMP(6)
        );
    ELSE
        UPDATE `vendor_bank_accounts`
           SET `account_holder_name` = TRIM(p_account_holder_name),
               `bank_name` = TRIM(p_bank_name),
               `branch_name` = TRIM(p_branch_name),
               `account_number` = TRIM(p_account_number),
               `ifsc_code` = UPPER(TRIM(p_ifsc_code)),
               `updated_at` = UTC_TIMESTAMP(6)
         WHERE `id` = v_bank_id;
    END IF;

    COMMIT;
    SELECT 1 AS Success;
END$$

-- Restore pre-deploy: sp_MiddlemanProfile_GetAll
DROP PROCEDURE IF EXISTS `sp_MiddlemanProfile_GetAll`$$
CREATE PROCEDURE `sp_MiddlemanProfile_GetAll`(
    IN p_status VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_district VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_search VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_page INT,
    IN p_page_size INT
)
BEGIN
    DECLARE v_status VARCHAR(20) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_district VARCHAR(100) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_search VARCHAR(160) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_page INT DEFAULT 1;
    DECLARE v_size INT DEFAULT 10;
    DECLARE v_offset INT DEFAULT 0;

    IF p_page IS NOT NULL AND p_page > 0 THEN SET v_page = p_page; END IF;
    IF p_page_size IS NOT NULL AND p_page_size > 0 THEN SET v_size = LEAST(p_page_size, 100); END IF;
    SET v_offset = (v_page - 1) * v_size;

    IF p_status IS NOT NULL AND TRIM(p_status) <> '' AND LOWER(TRIM(p_status)) <> 'all' THEN
        SET v_status = TRIM(p_status);
    END IF;
    IF p_district IS NOT NULL AND TRIM(p_district) <> '' AND LOWER(TRIM(p_district)) <> 'all' THEN
        SET v_district = TRIM(p_district);
    END IF;
    IF p_search IS NOT NULL AND TRIM(p_search) <> '' THEN
        SET v_search = CONCAT('%', LOWER(TRIM(p_search)), '%');
    END IF;

    
    SELECT COUNT(*) AS `TotalItems`
      FROM `Users` u
      LEFT JOIN `Middleman` rm ON rm.`UserId` = u.`Id`
      LEFT JOIN `MiddlemanProfiles` mp ON mp.`UserId` = u.`Id`
     WHERE LOWER(TRIM(COALESCE(u.`Role`, ''))) COLLATE utf8mb4_unicode_ci = 'middleman'
       AND (v_status IS NULL OR (LOWER(v_status) = 'active' AND u.`IsActive` = 1) OR (LOWER(v_status) <> 'active' AND u.`IsActive` = 0))
       AND (v_district IS NULL OR COALESCE(mp.`District`, '') COLLATE utf8mb4_unicode_ci = v_district COLLATE utf8mb4_unicode_ci)
       AND (
           v_search IS NULL
           OR LOWER(COALESCE(u.`FullName`, '')) COLLATE utf8mb4_unicode_ci LIKE v_search
           OR LOWER(COALESCE(u.`Mobile`, '')) COLLATE utf8mb4_unicode_ci LIKE v_search
           OR LOWER(COALESCE(u.`Email`, '')) COLLATE utf8mb4_unicode_ci LIKE v_search
           OR LOWER(COALESCE(rm.`MiddlemanPortalId`, '')) COLLATE utf8mb4_unicode_ci LIKE v_search
           OR LOWER(COALESCE(mp.`RegisteredBusinessName`, '')) COLLATE utf8mb4_unicode_ci LIKE v_search
           OR LOWER(COALESCE(mp.`District`, '')) COLLATE utf8mb4_unicode_ci LIKE v_search
       );

    
    SELECT
        COALESCE(mp.`Id`, u.`Id`) AS `Id`,
        u.`Id` AS `UserId`,
        COALESCE(rm.`MiddlemanPortalId`, mp.`MiddlemanPortalId`, CONCAT('MID-', LPAD(u.`Id`, 4, '0'))) AS `MiddlemanPortalId`,
        mp.`BusinessLogoUrl` AS `BusinessLogoUrl`,
        COALESCE(NULLIF(mp.`RegisteredBusinessName`, ''), u.`FullName`) AS `RegisteredBusinessName`,
        mp.`RegistrationLicenseNo` AS `RegistrationLicenseNo`,
        mp.`Gstin` AS `Gstin`,
        COALESCE(mp.`OwnerName`, u.`FullName`) AS `OwnerName`,
        u.`Mobile` AS `Mobile`,
        u.`Email` AS `Email`,
        mp.`PremisesAddress` AS `PremisesAddress`,
        mp.`VillageArea` AS `VillageArea`,
        mp.`Mandal` AS `Mandal`,
        mp.`District` AS `District`,
        COALESCE(mp.`State`, 'Andhra Pradesh') AS `State`,
        mp.`PinCode` AS `PinCode`,
        COALESCE(NULLIF(mp.`Country`, ''), 'India') AS `Country`,
        mp.`Latitude` AS `Latitude`,
        mp.`Longitude` AS `Longitude`,
        mp.`AccountHolderName` AS `AccountHolderName`,
        mp.`BankName` AS `BankName`,
        mp.`AccountNumber` AS `AccountNumber`,
        mp.`IfscCode` AS `IfscCode`,
        mp.`BranchName` AS `BranchName`,
        CASE WHEN u.`IsActive` = 1 THEN 'Active' ELSE 'Inactive' END AS `Status`,
        u.`CreatedAt` AS `CreatedAt`,
        u.`UpdatedAt` AS `UpdatedAt`
      FROM `Users` u
      LEFT JOIN `Middleman` rm ON rm.`UserId` = u.`Id`
      LEFT JOIN `MiddlemanProfiles` mp ON mp.`UserId` = u.`Id`
     WHERE LOWER(TRIM(COALESCE(u.`Role`, ''))) COLLATE utf8mb4_unicode_ci = 'middleman'
       AND (v_status IS NULL OR (LOWER(v_status) = 'active' AND u.`IsActive` = 1) OR (LOWER(v_status) <> 'active' AND u.`IsActive` = 0))
       AND (v_district IS NULL OR COALESCE(mp.`District`, '') COLLATE utf8mb4_unicode_ci = v_district COLLATE utf8mb4_unicode_ci)
       AND (
           v_search IS NULL
           OR LOWER(COALESCE(u.`FullName`, '')) COLLATE utf8mb4_unicode_ci LIKE v_search
           OR LOWER(COALESCE(u.`Mobile`, '')) COLLATE utf8mb4_unicode_ci LIKE v_search
           OR LOWER(COALESCE(u.`Email`, '')) COLLATE utf8mb4_unicode_ci LIKE v_search
           OR LOWER(COALESCE(rm.`MiddlemanPortalId`, '')) COLLATE utf8mb4_unicode_ci LIKE v_search
           OR LOWER(COALESCE(mp.`RegisteredBusinessName`, '')) COLLATE utf8mb4_unicode_ci LIKE v_search
           OR LOWER(COALESCE(mp.`District`, '')) COLLATE utf8mb4_unicode_ci LIKE v_search
       )
     ORDER BY u.`CreatedAt` DESC
     LIMIT v_size OFFSET v_offset;
END$$

DELIMITER ;

-- ============================================================================
-- 3. OPTIONAL: Drop nullable UPI columns ONLY if reverting backend code AND
--    confirming zero saved UPI IDs need to be retained.
-- ============================================================================
-- SELECT COUNT(*) AS saved_vendor_upis FROM `vendor_bank_accounts` WHERE NULLIF(TRIM(COALESCE(`upi_id`, '')), '') IS NOT NULL;
-- SELECT COUNT(*) AS saved_middleman_upis FROM `MiddlemanProfiles` WHERE NULLIF(TRIM(COALESCE(`UpiId`, '')), '') IS NOT NULL;
-- ALTER TABLE `vendor_bank_accounts` DROP COLUMN `upi_id`;
-- ALTER TABLE `MiddlemanProfiles` DROP COLUMN `UpiId`;
