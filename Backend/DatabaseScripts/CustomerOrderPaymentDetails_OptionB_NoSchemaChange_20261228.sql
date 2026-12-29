-- ============================================================================
-- ARPPB: Customer Order Payment Details Stored Procedure (Option B — Zero Schema Changes)
-- File:   Backend/DatabaseScripts/CustomerOrderPaymentDetails_OptionB_NoSchemaChange_20261228.sql
-- Target: MariaDB 12.3.4-MariaDB-log (u819242402_arppb)
-- Date:   2026-12-28
--
-- PURPOSE:
--   Unblocks GET /api/v1/customer/orders/{id}/payment-details WITHOUT altering
--   vendor_bank_accounts or MiddlemanProfiles tables.
--
-- DIFFERENCE FROM CustomerRemainingPaymentsAndPartialPayments.sql:
--   - Vendor and Middleman branches return CAST(NULL AS CHAR(255)) for upi_id
--     because vendor_bank_accounts.upi_id and MiddlemanProfiles.UpiId do not
--     exist on production yet.
--   - Farmer branch PRESERVES FarmerBankAccounts.UpiId exactly as-is.
--   - All bank transfer fields, financial calculations, and response column
--     names/order are 100% preserved.
--
-- PREREQUISITE:
--   - sp_customer_resolve_order_core (already deployed on 2026-12-28).
--
-- SAFETY:
--   - Pure read-only SELECT procedure (no INSERT/UPDATE/DELETE/ALTER).
--   - Zero DEFINER clause.
--   - Rollback: DROP PROCEDURE IF EXISTS `sp_customer_order_payment_details_get`;
-- ============================================================================

DELIMITER $$

DROP PROCEDURE IF EXISTS `sp_customer_order_payment_details_get`$$
CREATE PROCEDURE `sp_customer_order_payment_details_get`(
    IN p_customer_user_id BIGINT,
    IN p_order_identifier VARCHAR(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
)
BEGIN
    DECLARE v_found TINYINT(1) DEFAULT 0;
    DECLARE v_ambiguous TINYINT(1) DEFAULT 0;
    DECLARE v_seller_type VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_seller_id BIGINT DEFAULT 0;
    DECLARE v_seller_user_id BIGINT DEFAULT 0;
    DECLARE v_seller_name VARCHAR(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_order_id BIGINT DEFAULT 0;
    DECLARE v_order_code VARCHAR(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_sale_code VARCHAR(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_link_id BIGINT DEFAULT NULL;
    DECLARE v_vp_sale_id BIGINT DEFAULT NULL;
    DECLARE v_farmer_my_sale_id BIGINT DEFAULT NULL;
    DECLARE v_is_legacy_mm TINYINT(1) DEFAULT 0;
    DECLARE v_order_total DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_order_amt_received DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_order_status VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_otp_status VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_payment_terms VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_order_pay_status VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_is_cancelled TINYINT(1) DEFAULT 0;

    DECLARE v_payment_id BIGINT DEFAULT NULL;
    DECLARE v_payment_method VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_payment_mode VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT 'Full';
    DECLARE v_cp_status VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_cp_amount DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_legacy_baseline DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_cutoff_attempt_id INT DEFAULT NULL;
    DECLARE v_zero_amt_count INT DEFAULT 0;
    DECLARE v_nonzero_count INT DEFAULT 0;
    DECLARE v_verified_attempts DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_pending_amount DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_verified_paid DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_remaining_balance DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_available_to_pay DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_resolved_method VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_resolved_status VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT 'Unpaid';
    DECLARE v_can_make_payment TINYINT(1) DEFAULT 0;
    DECLARE v_restriction_reason VARCHAR(255) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL;

    DECLARE v_upi_id VARCHAR(255) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_account_holder VARCHAR(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_bank_name VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_branch_name VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_account_number VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_ifsc_code VARCHAR(25) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_vendor_profile_id BIGINT DEFAULT NULL;

    CALL `sp_customer_resolve_order_core`(
        p_customer_user_id, p_order_identifier,
        v_found, v_ambiguous, v_seller_type, v_seller_id, v_seller_user_id, v_seller_name,
        v_order_id, v_order_code, v_sale_code, v_link_id, v_vp_sale_id, v_farmer_my_sale_id,
        v_is_legacy_mm, v_order_total, v_order_amt_received, v_order_status, v_otp_status,
        v_payment_terms, v_order_pay_status, v_is_cancelled
    );

    IF v_ambiguous = 1 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '409|Ambiguous numeric order ID across multiple seller types. Please specify the full order code.';
    END IF;
    IF v_found = 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '404|Order not found.';
    END IF;

    SELECT
        cp.`id`,
        NULLIF(TRIM(cp.`payment_method`), '') COLLATE utf8mb4_unicode_ci,
        COALESCE(NULLIF(TRIM(cp.`payment_mode`), ''), 'Full') COLLATE utf8mb4_unicode_ci,
        NULLIF(TRIM(cp.`payment_status`), '') COLLATE utf8mb4_unicode_ci,
        COALESCE(cp.`amount`, 0.00),
        COALESCE(cp.`legacy_confirmed_baseline`, 0.00),
        cp.`baseline_cutoff_attempt_id`
      INTO
        v_payment_id, v_payment_method, v_payment_mode, v_cp_status,
        v_cp_amount, v_legacy_baseline, v_cutoff_attempt_id
      FROM `customer_payments` cp
     WHERE cp.`customer_user_id` = p_customer_user_id
       AND LOWER(TRIM(cp.`seller_type`)) COLLATE utf8mb4_unicode_ci = LOWER(v_seller_type)
       AND (
           LOWER(TRIM(cp.`order_code`)) COLLATE utf8mb4_unicode_ci = LOWER(v_order_code)
           OR (v_sale_code <> '' AND LOWER(TRIM(cp.`order_code`)) COLLATE utf8mb4_unicode_ci = LOWER(v_sale_code))
           OR (v_vp_sale_id IS NOT NULL AND cp.`sale_id` = v_vp_sale_id)
           OR (v_link_id IS NOT NULL AND cp.`customer_farmer_order_link_id` = v_link_id)
           OR (v_farmer_my_sale_id IS NOT NULL AND v_seller_type = 'Farmer' AND cp.`sale_id` = v_farmer_my_sale_id)
       )
     ORDER BY cp.`updated_at` DESC, cp.`id` DESC
     LIMIT 1;

    IF v_payment_id IS NOT NULL THEN
        SELECT
            SUM(CASE WHEN `amount` <= 0.00 THEN 1 ELSE 0 END),
            SUM(CASE WHEN `amount` > 0.00 THEN 1 ELSE 0 END)
          INTO v_zero_amt_count, v_nonzero_count
          FROM `customer_payment_attempts`
         WHERE `customer_payment_id` = v_payment_id;

        SET v_zero_amt_count = COALESCE(v_zero_amt_count, 0);
        SET v_nonzero_count = COALESCE(v_nonzero_count, 0);

        SELECT
            COALESCE(SUM(CASE
                WHEN LOWER(TRIM(`attempt_status`)) = 'verified'
                 AND (v_cutoff_attempt_id IS NULL OR `id` > v_cutoff_attempt_id)
                THEN CASE
                    WHEN `amount` > 0.00 THEN `amount`
                    WHEN v_zero_amt_count = 1 AND v_nonzero_count = 0 AND v_cp_amount > 0.00 THEN v_cp_amount
                    WHEN v_zero_amt_count = 1 AND v_nonzero_count = 0 THEN GREATEST(0.00, v_order_total)
                    ELSE 0.00
                END
                ELSE 0.00 END), 0.00),
            COALESCE(SUM(CASE
                WHEN v_is_cancelled = 0 AND LOWER(TRIM(`attempt_status`)) IN ('pending verification', 'pending')
                THEN CASE
                    WHEN `amount` > 0.00 THEN `amount`
                    WHEN v_zero_amt_count = 1 AND v_nonzero_count = 0 AND v_cp_amount > 0.00 THEN v_cp_amount
                    WHEN v_zero_amt_count = 1 AND v_nonzero_count = 0 THEN GREATEST(0.00, v_order_total)
                    ELSE 0.00
                END
                ELSE 0.00 END), 0.00)
          INTO v_verified_attempts, v_pending_amount
          FROM `customer_payment_attempts`
         WHERE `customer_payment_id` = v_payment_id;

        SET v_verified_paid = COALESCE(v_legacy_baseline, 0.00) + COALESCE(v_verified_attempts, 0.00);
        IF v_verified_paid <= 0.00 AND v_order_amt_received > 0.00 THEN
            SET v_verified_paid = v_order_amt_received;
        END IF;
    ELSE
        SET v_verified_paid = COALESCE(v_order_amt_received, 0.00);
        SET v_pending_amount = 0.00;
    END IF;

    SET v_verified_paid = LEAST(GREATEST(0.00, v_order_total), GREATEST(0.00, v_verified_paid));
    SET v_remaining_balance = IF(v_is_cancelled = 1, 0.00, GREATEST(0.00, v_order_total - v_verified_paid));
    SET v_available_to_pay = IF(v_is_cancelled = 1, 0.00, GREATEST(0.00, v_order_total - v_verified_paid - v_pending_amount));

    IF v_payment_method IS NOT NULL THEN
        SET v_resolved_method = v_payment_method;
    ELSEIF v_payment_terms IS NOT NULL THEN
        IF LOWER(TRIM(v_payment_terms)) = 'cod' OR LOWER(v_payment_terms) LIKE '%cash on delivery%' THEN
            SET v_resolved_method = 'COD';
        ELSEIF LOWER(TRIM(v_payment_terms)) = 'banktransfer' OR LOWER(v_payment_terms) LIKE '%bank transfer%' THEN
            SET v_resolved_method = 'BankTransfer';
        ELSEIF LOWER(TRIM(v_payment_terms)) = 'upi' THEN
            SET v_resolved_method = 'UPI';
        END IF;
    END IF;

    IF v_is_cancelled = 1 THEN
        SET v_resolved_status = 'Cancelled';
        SET v_can_make_payment = 0;
        SET v_restriction_reason = 'Cannot submit payment for a cancelled or rejected order.';
    ELSEIF v_verified_paid >= v_order_total AND v_order_total > 0.00 THEN
        SET v_resolved_status = 'Paid';
        SET v_can_make_payment = 0;
        SET v_restriction_reason = 'This order is already paid in full.';
    ELSEIF v_verified_paid > 0.00 THEN
        SET v_resolved_status = 'Partially Paid';
        IF UPPER(COALESCE(v_resolved_method, '')) = 'COD' THEN
            SET v_can_make_payment = 0;
            SET v_restriction_reason = 'Cash on Delivery orders do not accept online or partial UTR payments.';
        ELSEIF v_available_to_pay <= 0.00 THEN
            SET v_can_make_payment = 0;
            SET v_restriction_reason = 'Full remaining balance is already pending seller verification.';
        ELSE
            SET v_can_make_payment = 1;
        END IF;
    ELSEIF UPPER(COALESCE(v_resolved_method, '')) = 'COD' THEN
        SET v_resolved_status = COALESCE(v_cp_status, v_order_pay_status, 'Unpaid');
        SET v_can_make_payment = 0;
        SET v_restriction_reason = 'Cash on Delivery orders do not accept online or partial UTR payments.';
    ELSEIF v_pending_amount > 0.00 THEN
        SET v_resolved_status = 'Pending Verification';
        IF v_available_to_pay <= 0.00 THEN
            SET v_can_make_payment = 0;
            SET v_restriction_reason = 'Full remaining balance is already pending seller verification.';
        ELSE
            SET v_can_make_payment = 1;
        END IF;
    ELSE
        SET v_resolved_status = COALESCE(NULLIF(v_cp_status, ''), NULLIF(v_order_pay_status, ''), 'Unpaid');
        SET v_can_make_payment = IF(v_available_to_pay > 0.00, 1, 0);
        IF v_can_make_payment = 0 THEN
            SET v_restriction_reason = 'No remaining balance is payable for this order.';
        END IF;
    END IF;

    -- Fetch Seller-specific bank details (UPI preserved for Farmer; NULL for Vendor/Middleman until UPI columns exist)
    IF v_seller_type = 'Vendor' THEN
        SELECT vp.`id`
          INTO v_vendor_profile_id
          FROM `vendor_profiles` vp
         WHERE vp.`vendor_id` = v_seller_id
         ORDER BY vp.`id` ASC
         LIMIT 1;

        IF v_vendor_profile_id IS NOT NULL THEN
            SELECT
                NULL,
                NULLIF(TRIM(b.`account_holder_name`), '') COLLATE utf8mb4_unicode_ci,
                NULLIF(TRIM(b.`bank_name`), '') COLLATE utf8mb4_unicode_ci,
                NULLIF(TRIM(b.`branch_name`), '') COLLATE utf8mb4_unicode_ci,
                NULLIF(TRIM(b.`account_number`), '') COLLATE utf8mb4_unicode_ci,
                NULLIF(TRIM(b.`ifsc_code`), '') COLLATE utf8mb4_unicode_ci
              INTO v_upi_id, v_account_holder, v_bank_name, v_branch_name, v_account_number, v_ifsc_code
              FROM `vendor_bank_accounts` b
             WHERE b.`vendor_profile_id` = v_vendor_profile_id
             ORDER BY b.`is_primary` DESC, b.`id` ASC
             LIMIT 1;
        END IF;
    ELSEIF v_seller_type = 'Farmer' THEN
        SELECT
            NULLIF(TRIM(fb.`UpiId`), '') COLLATE utf8mb4_unicode_ci,
            NULLIF(TRIM(fb.`AccountHolderName`), '') COLLATE utf8mb4_unicode_ci,
            NULLIF(TRIM(fb.`BankName`), '') COLLATE utf8mb4_unicode_ci,
            NULLIF(TRIM(fb.`BranchName`), '') COLLATE utf8mb4_unicode_ci,
            NULLIF(TRIM(fb.`AccountNumber`), '') COLLATE utf8mb4_unicode_ci,
            NULLIF(TRIM(fb.`IfscCode`), '') COLLATE utf8mb4_unicode_ci
          INTO v_upi_id, v_account_holder, v_bank_name, v_branch_name, v_account_number, v_ifsc_code
          FROM `FarmerBankAccounts` fb
         WHERE fb.`FarmerId` = v_seller_id
         LIMIT 1;
    ELSEIF v_seller_type = 'Middleman' THEN
        SELECT
            NULL,
            NULLIF(TRIM(mp.`AccountHolderName`), '') COLLATE utf8mb4_unicode_ci,
            NULLIF(TRIM(mp.`BankName`), '') COLLATE utf8mb4_unicode_ci,
            NULLIF(TRIM(mp.`BranchName`), '') COLLATE utf8mb4_unicode_ci,
            NULLIF(TRIM(mp.`AccountNumber`), '') COLLATE utf8mb4_unicode_ci,
            NULLIF(TRIM(mp.`IfscCode`), '') COLLATE utf8mb4_unicode_ci
          INTO v_upi_id, v_account_holder, v_bank_name, v_branch_name, v_account_number, v_ifsc_code
          FROM `MiddlemanProfiles` mp
         WHERE mp.`UserId` = v_seller_id
         LIMIT 1;
    END IF;

    SELECT
        v_order_code AS `order_code`,
        v_seller_id AS `seller_id`,
        v_seller_type AS `seller_type`,
        v_seller_name AS `seller_name`,
        v_upi_id AS `upi_id`,
        COALESCE(v_account_holder, v_seller_name) AS `account_holder_name`,
        v_bank_name AS `bank_name`,
        v_branch_name AS `branch_name`,
        v_account_number AS `account_number`,
        v_ifsc_code AS `ifsc_code`,
        v_order_total AS `order_total`,
        v_verified_paid AS `verified_paid_amount`,
        v_pending_amount AS `pending_verification_amount`,
        v_remaining_balance AS `remaining_balance`,
        v_available_to_pay AS `available_to_pay`,
        v_resolved_method AS `payment_method`,
        IF(v_payment_mode = 'Partial' OR (v_verified_paid > 0.00 AND v_verified_paid < v_order_total) OR (v_pending_amount > 0.00 AND v_pending_amount < v_order_total), 'Partial', 'Full') AS `payment_mode`,
        v_resolved_status AS `payment_status`,
        v_can_make_payment AS `can_make_payment`,
        v_restriction_reason AS `payment_restriction_reason`;
END$$

DELIMITER ;
