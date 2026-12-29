-- ============================================================================
-- ARPPB: Middleman Vendor Order Payment Summary & UTR Verification Procedures
-- Script: MiddlemanVendorOrderPaymentVerificationStoredProcedures.sql
-- Purpose:
--   Transactional payment summary and UTR verification/rejection procedures
--   for Middleman Portal -> Sales History -> Sales to Vendors -> Order Details.
-- ============================================================================

DELIMITER $$

DROP PROCEDURE IF EXISTS `sp_mv_ensure_payment_verification_schema`$$
CREATE PROCEDURE `sp_mv_ensure_payment_verification_schema`()
BEGIN
    IF EXISTS (SELECT 1 FROM information_schema.tables WHERE table_schema = DATABASE() AND table_name = 'vendor_middleman_payments') THEN
        IF NOT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema = DATABASE() AND table_name = 'vendor_middleman_payments' AND column_name = 'PurchaseId') THEN
            ALTER TABLE `vendor_middleman_payments` ADD COLUMN `PurchaseId` BIGINT NULL AFTER `MiddlemanId`;
        END IF;
        IF NOT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema = DATABASE() AND table_name = 'vendor_middleman_payments' AND column_name = 'AttemptNumber') THEN
            ALTER TABLE `vendor_middleman_payments` ADD COLUMN `AttemptNumber` INT NULL AFTER `PurchaseId`;
        END IF;
        IF NOT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema = DATABASE() AND table_name = 'vendor_middleman_payments' AND column_name = 'AttemptStatus') THEN
            ALTER TABLE `vendor_middleman_payments` ADD COLUMN `AttemptStatus` VARCHAR(40) NULL AFTER `Status`;
        END IF;
        IF NOT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema = DATABASE() AND table_name = 'vendor_middleman_payments' AND column_name = 'RejectionReason') THEN
            ALTER TABLE `vendor_middleman_payments` ADD COLUMN `RejectionReason` VARCHAR(500) NULL AFTER `AttemptStatus`;
        END IF;
        IF NOT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema = DATABASE() AND table_name = 'vendor_middleman_payments' AND column_name = 'SubmittedAt') THEN
            ALTER TABLE `vendor_middleman_payments` ADD COLUMN `SubmittedAt` DATETIME(6) NULL AFTER `PaymentDate`;
        END IF;
        IF NOT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema = DATABASE() AND table_name = 'vendor_middleman_payments' AND column_name = 'ReviewedAt') THEN
            ALTER TABLE `vendor_middleman_payments` ADD COLUMN `ReviewedAt` DATETIME(6) NULL AFTER `SubmittedAt`;
        END IF;
        IF NOT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema = DATABASE() AND table_name = 'vendor_middleman_payments' AND column_name = 'ReviewedByUserId') THEN
            ALTER TABLE `vendor_middleman_payments` ADD COLUMN `ReviewedByUserId` BIGINT NULL AFTER `ReviewedAt`;
        END IF;
    END IF;
END$$

DROP PROCEDURE IF EXISTS `sp_mv_order_payments_get`$$
CREATE PROCEDURE `sp_mv_order_payments_get`(
    IN p_middleman_user_id BIGINT,
    IN p_order_identifier VARCHAR(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
)
BEGIN
    DECLARE v_clean_id VARCHAR(64) COLLATE utf8mb4_unicode_ci DEFAULT TRIM(COALESCE(p_order_identifier, ''));
    DECLARE v_is_numeric TINYINT(1) DEFAULT 0;
    DECLARE v_mm_mob_user VARCHAR(20) COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_mm_mob_prof VARCHAR(20) COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_mm_code_prof VARCHAR(50) COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_mm_code_tbl VARCHAR(50) COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_mm_row_id BIGINT DEFAULT 0;

    DECLARE v_purchase_id BIGINT DEFAULT NULL;
    DECLARE v_purchase_code VARCHAR(64) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_vm_id BIGINT DEFAULT NULL;
    DECLARE v_vendor_name VARCHAR(200) COLLATE utf8mb4_unicode_ci DEFAULT 'Vendor';
    DECLARE v_total_amount DECIMAL(14,2) DEFAULT 0.00;
    DECLARE v_due_amount DECIMAL(14,2) DEFAULT 0.00;
    DECLARE v_sale_payment_status VARCHAR(30) COLLATE utf8mb4_unicode_ci DEFAULT 'Unpaid';
    DECLARE v_order_status VARCHAR(40) COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_is_cancelled TINYINT(1) DEFAULT 0;

    DECLARE v_attempt_count INT DEFAULT 0;
    DECLARE v_verified_attempts DECIMAL(14,2) DEFAULT 0.00;
    DECLARE v_pending_amount DECIMAL(14,2) DEFAULT 0.00;
    DECLARE v_confirmed_paid DECIMAL(14,2) DEFAULT 0.00;
    DECLARE v_remaining DECIMAL(14,2) DEFAULT 0.00;
    DECLARE v_available_to_pay DECIMAL(14,2) DEFAULT 0.00;
    DECLARE v_payment_mode VARCHAR(20) COLLATE utf8mb4_unicode_ci DEFAULT 'Full';
    DECLARE v_resolved_pay_status VARCHAR(30) COLLATE utf8mb4_unicode_ci DEFAULT 'Unpaid';

    IF v_clean_id = '' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '404|Vendor order not found or unauthorized.';
    END IF;

    SET v_is_numeric = IF(v_clean_id REGEXP '^[0-9]+$', 1, 0);

    SELECT RIGHT(REGEXP_REPLACE(COALESCE(`Mobile`, ''), '[^0-9]', ''), 10)
      INTO v_mm_mob_user FROM `Users` WHERE `Id` = p_middleman_user_id LIMIT 1;
    SELECT RIGHT(REGEXP_REPLACE(COALESCE(`Mobile`, ''), '[^0-9]', ''), 10),
           COALESCE(`MiddlemanPortalId`, '')
      INTO v_mm_mob_prof, v_mm_code_prof FROM `MiddlemanProfiles` WHERE `UserId` = p_middleman_user_id LIMIT 1;
    SELECT `Id`, COALESCE(`MiddlemanPortalId`, '')
      INTO v_mm_row_id, v_mm_code_tbl FROM `Middleman` WHERE `UserId` = p_middleman_user_id LIMIT 1;

    SELECT
        p.`Id`, p.`PurchaseCode`, p.`MiddlemanId`,
        COALESCE(NULLIF(TRIM(vp.`business_name`), ''), NULLIF(TRIM(vu.`FullName`), ''), CONCAT('Vendor #', vm.`VendorId`)),
        COALESCE(p.`TotalAmount`, 0.00), COALESCE(p.`DueAmount`, 0.00),
        COALESCE(NULLIF(TRIM(p.`PaymentStatus`), ''), 'Unpaid'),
        COALESCE(NULLIF(TRIM(p.`OrderStatus`), ''), 'Pending')
      INTO v_purchase_id, v_purchase_code, v_vm_id, v_vendor_name,
           v_total_amount, v_due_amount, v_sale_payment_status, v_order_status
      FROM `vendor_middleman_purchases` p
      INNER JOIN `vendor_middlemen` vm ON vm.`Id` = p.`MiddlemanId`
      LEFT JOIN `Vendors` v ON v.`Id` = vm.`VendorId`
      LEFT JOIN `Users` vu ON vu.`Id` = v.`UserId`
      LEFT JOIN (
          SELECT `vendor_id`, MIN(`business_name`) AS `business_name`
          FROM `vendor_profiles` WHERE `vendor_id` IS NOT NULL GROUP BY `vendor_id`
      ) vp ON vp.`vendor_id` = vm.`VendorId`
     WHERE LOWER(COALESCE(p.`PaymentStatus`, '')) <> 'draft'
       AND (
           (v_is_numeric = 1 AND p.`Id` = CAST(v_clean_id AS UNSIGNED))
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
     LIMIT 1;

    IF v_purchase_id IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '404|Vendor order not found or unauthorized.';
    END IF;

    SET v_is_cancelled = IF(LOWER(TRIM(v_order_status)) IN ('rejected', 'cancelled'), 1, 0);

    SELECT
        COUNT(*),
        COALESCE(SUM(CASE
            WHEN LOWER(COALESCE(NULLIF(TRIM(pay.`AttemptStatus`), ''), pay.`Status`, '')) IN ('verified', 'completed', 'paid')
            THEN COALESCE(pay.`Amount`, 0.00) ELSE 0.00 END), 0.00),
        COALESCE(SUM(CASE
            WHEN v_is_cancelled = 0 AND LOWER(COALESCE(NULLIF(TRIM(pay.`AttemptStatus`), ''), pay.`Status`, '')) IN ('pending verification', 'pending', 'awaiting verification')
            THEN COALESCE(pay.`Amount`, 0.00) ELSE 0.00 END), 0.00)
      INTO v_attempt_count, v_verified_attempts, v_pending_amount
      FROM `vendor_middleman_payments` pay
     WHERE pay.`MiddlemanId` = v_vm_id
       AND (
           pay.`PurchaseId` = v_purchase_id
           OR (COALESCE(v_purchase_code, '') <> '' AND (
               LOWER(TRIM(COALESCE(pay.`ReferenceNumber`, ''))) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_purchase_code)) COLLATE utf8mb4_unicode_ci
               OR LOWER(COALESCE(pay.`Notes`, '')) COLLATE utf8mb4_unicode_ci LIKE CONCAT('%', LOWER(TRIM(v_purchase_code)), '%') COLLATE utf8mb4_unicode_ci
           ))
       );

    IF v_attempt_count > 0 THEN
        SET v_confirmed_paid = v_verified_attempts;
    ELSE
        SET v_confirmed_paid = GREATEST(0.00, v_total_amount - v_due_amount);
        SET v_pending_amount = 0.00;
    END IF;

    SET v_confirmed_paid = LEAST(v_total_amount, GREATEST(0.00, v_confirmed_paid));
    SET v_remaining = IF(v_is_cancelled = 1, 0.00, GREATEST(0.00, v_total_amount - v_confirmed_paid));
    SET v_available_to_pay = IF(v_is_cancelled = 1, 0.00, GREATEST(0.00, v_total_amount - v_confirmed_paid - v_pending_amount));
    SET v_payment_mode = IF(v_attempt_count > 1 OR ((v_confirmed_paid + v_pending_amount) > 0.00 AND (v_confirmed_paid + v_pending_amount) < v_total_amount), 'Partial', 'Full');

    IF v_is_cancelled = 1 THEN SET v_resolved_pay_status = 'Cancelled';
    ELSEIF v_total_amount > 0.00 AND v_confirmed_paid >= v_total_amount THEN SET v_resolved_pay_status = 'Paid';
    ELSEIF v_confirmed_paid > 0.00 THEN SET v_resolved_pay_status = 'Partially Paid';
    ELSEIF v_pending_amount > 0.00 THEN SET v_resolved_pay_status = 'Pending Verification';
    ELSE SET v_resolved_pay_status = COALESCE(NULLIF(TRIM(v_sale_payment_status), ''), 'Unpaid');
    END IF;

    SELECT
        v_purchase_id AS `order_id`,
        v_purchase_code AS `order_code`,
        v_vendor_name AS `vendor_name`,
        v_total_amount AS `order_total`,
        v_confirmed_paid AS `verified_paid_amount`,
        v_pending_amount AS `pending_verification_amount`,
        v_remaining AS `remaining_balance`,
        v_available_to_pay AS `available_to_pay`,
        v_payment_mode AS `payment_mode`,
        v_resolved_pay_status AS `payment_status`;

    SELECT
        pay.`Id` AS `id`,
        COALESCE(pay.`AttemptNumber`, ROW_NUMBER() OVER (ORDER BY pay.`CreatedAt` ASC, pay.`Id` ASC)) AS `attempt_number`,
        COALESCE(NULLIF(TRIM(pay.`PaymentMethod`), ''), 'RTGS/NEFT') AS `payment_method`,
        COALESCE(pay.`Amount`, 0.00) AS `amount`,
        COALESCE(NULLIF(TRIM(pay.`ReferenceNumber`), ''), pay.`PaymentCode`) AS `transaction_reference`,
        pay.`PaymentDate` AS `transaction_date`,
        CASE
            WHEN LOWER(COALESCE(NULLIF(TRIM(pay.`AttemptStatus`), ''), pay.`Status`, '')) IN ('verified', 'completed', 'paid') THEN 'Verified'
            WHEN LOWER(COALESCE(NULLIF(TRIM(pay.`AttemptStatus`), ''), pay.`Status`, '')) IN ('rejected', 'declined') THEN 'Rejected'
            ELSE 'Pending Verification'
        END AS `attempt_status`,
        pay.`RejectionReason` AS `rejection_reason`,
        COALESCE(pay.`SubmittedAt`, pay.`CreatedAt`, pay.`PaymentDate`) AS `submitted_at`,
        pay.`ReviewedAt` AS `reviewed_at`,
        v_vendor_name AS `vendor_name`
      FROM `vendor_middleman_payments` pay
     WHERE pay.`MiddlemanId` = v_vm_id
       AND (
           pay.`PurchaseId` = v_purchase_id
           OR (COALESCE(v_purchase_code, '') <> '' AND (
               LOWER(TRIM(COALESCE(pay.`ReferenceNumber`, ''))) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_purchase_code)) COLLATE utf8mb4_unicode_ci
               OR LOWER(COALESCE(pay.`Notes`, '')) COLLATE utf8mb4_unicode_ci LIKE CONCAT('%', LOWER(TRIM(v_purchase_code)), '%') COLLATE utf8mb4_unicode_ci
           ))
       )
     ORDER BY pay.`CreatedAt` DESC, pay.`Id` DESC;
END$$

DROP PROCEDURE IF EXISTS `sp_mv_order_payment_attempt_verify`$$
CREATE PROCEDURE `sp_mv_order_payment_attempt_verify`(
    IN p_middleman_user_id BIGINT,
    IN p_order_identifier VARCHAR(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_attempt_id BIGINT
)
BEGIN
    DECLARE v_now DATETIME(6) DEFAULT UTC_TIMESTAMP(6);
    DECLARE v_clean_id VARCHAR(64) COLLATE utf8mb4_unicode_ci DEFAULT TRIM(COALESCE(p_order_identifier, ''));
    DECLARE v_is_numeric TINYINT(1) DEFAULT 0;
    DECLARE v_mm_mob_user VARCHAR(20) COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_mm_mob_prof VARCHAR(20) COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_mm_code_prof VARCHAR(50) COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_mm_code_tbl VARCHAR(50) COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_mm_row_id BIGINT DEFAULT 0;

    DECLARE v_purchase_id BIGINT DEFAULT NULL;
    DECLARE v_purchase_code VARCHAR(64) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_vm_id BIGINT DEFAULT NULL;
    DECLARE v_vendor_id BIGINT DEFAULT NULL;
    DECLARE v_total_amount DECIMAL(14,2) DEFAULT 0.00;
    DECLARE v_order_status VARCHAR(40) COLLATE utf8mb4_unicode_ci DEFAULT '';

    DECLARE v_attempt_status VARCHAR(40) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_attempt_amount DECIMAL(14,2) DEFAULT 0.00;
    DECLARE v_tr_ref VARCHAR(128) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_already_verified TINYINT(1) DEFAULT 0;
    DECLARE v_verified_attempts DECIMAL(14,2) DEFAULT 0.00;
    DECLARE v_pending_amount DECIMAL(14,2) DEFAULT 0.00;
    DECLARE v_remaining_balance DECIMAL(14,2) DEFAULT 0.00;
    DECLARE v_available_to_pay DECIMAL(14,2) DEFAULT 0.00;
    DECLARE v_new_status VARCHAR(30) COLLATE utf8mb4_unicode_ci DEFAULT 'Unpaid';

    DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; RESIGNAL; END;

    SET v_is_numeric = IF(v_clean_id REGEXP '^[0-9]+$', 1, 0);
    SELECT RIGHT(REGEXP_REPLACE(COALESCE(`Mobile`, ''), '[^0-9]', ''), 10) INTO v_mm_mob_user FROM `Users` WHERE `Id` = p_middleman_user_id LIMIT 1;
    SELECT RIGHT(REGEXP_REPLACE(COALESCE(`Mobile`, ''), '[^0-9]', ''), 10), COALESCE(`MiddlemanPortalId`, '') INTO v_mm_mob_prof, v_mm_code_prof FROM `MiddlemanProfiles` WHERE `UserId` = p_middleman_user_id LIMIT 1;
    SELECT `Id`, COALESCE(`MiddlemanPortalId`, '') INTO v_mm_row_id, v_mm_code_tbl FROM `Middleman` WHERE `UserId` = p_middleman_user_id LIMIT 1;

    START TRANSACTION;
    SELECT p.`Id`, p.`PurchaseCode`, p.`MiddlemanId`, vm.`VendorId`, COALESCE(p.`TotalAmount`, 0.00), COALESCE(NULLIF(TRIM(p.`OrderStatus`), ''), 'Pending')
      INTO v_purchase_id, v_purchase_code, v_vm_id, v_vendor_id, v_total_amount, v_order_status
      FROM `vendor_middleman_purchases` p
      INNER JOIN `vendor_middlemen` vm ON vm.`Id` = p.`MiddlemanId`
     WHERE LOWER(COALESCE(p.`PaymentStatus`, '')) <> 'draft'
       AND ((v_is_numeric = 1 AND p.`Id` = CAST(v_clean_id AS UNSIGNED)) OR LOWER(TRIM(p.`PurchaseCode`)) COLLATE utf8mb4_unicode_ci = LOWER(v_clean_id) COLLATE utf8mb4_unicode_ci)
       AND (
           (v_mm_mob_user <> '' AND RIGHT(REGEXP_REPLACE(COALESCE(vm.`MobileNumber`, ''), '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci = v_mm_mob_user)
           OR (v_mm_mob_prof <> '' AND RIGHT(REGEXP_REPLACE(COALESCE(vm.`MobileNumber`, ''), '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci = v_mm_mob_prof)
           OR (v_mm_code_prof <> '' AND LOWER(TRIM(COALESCE(vm.`MiddlemanCode`, ''))) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_mm_code_prof)) COLLATE utf8mb4_unicode_ci)
           OR (v_mm_code_tbl <> '' AND LOWER(TRIM(COALESCE(vm.`MiddlemanCode`, ''))) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_mm_code_tbl)) COLLATE utf8mb4_unicode_ci)
           OR EXISTS (SELECT 1 FROM `vendor_middleman_links` vml WHERE vml.`VendorMiddlemanId` = vm.`Id` AND (vml.`MiddlemanId` = p_middleman_user_id OR (v_mm_row_id > 0 AND vml.`MiddlemanId` = v_mm_row_id)))
       )
     LIMIT 1 FOR UPDATE;

    IF v_purchase_id IS NULL THEN ROLLBACK; SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '404|Vendor order not found or unauthorized.'; END IF;
    IF LOWER(TRIM(v_order_status)) IN ('rejected', 'cancelled') THEN ROLLBACK; SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '400|Cannot verify payment for a rejected or cancelled order.'; END IF;

    SELECT COALESCE(NULLIF(TRIM(pay.`AttemptStatus`), ''), pay.`Status`, ''), COALESCE(pay.`Amount`, 0.00), COALESCE(NULLIF(TRIM(pay.`ReferenceNumber`), ''), pay.`PaymentCode`)
      INTO v_attempt_status, v_attempt_amount, v_tr_ref
      FROM `vendor_middleman_payments` pay
     WHERE pay.`Id` = p_attempt_id AND pay.`MiddlemanId` = v_vm_id
       AND (pay.`PurchaseId` = v_purchase_id OR (COALESCE(v_purchase_code, '') <> '' AND (LOWER(TRIM(COALESCE(pay.`ReferenceNumber`, ''))) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_purchase_code)) COLLATE utf8mb4_unicode_ci OR LOWER(COALESCE(pay.`Notes`, '')) COLLATE utf8mb4_unicode_ci LIKE CONCAT('%', LOWER(TRIM(v_purchase_code)), '%') COLLATE utf8mb4_unicode_ci)))
     LIMIT 1 FOR UPDATE;

    IF v_attempt_status IS NULL THEN ROLLBACK; SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '404|Payment attempt not found for this order.'; END IF;
    IF LOWER(v_attempt_status) IN ('verified', 'completed', 'paid') THEN SET v_already_verified = 1;
    ELSEIF LOWER(v_attempt_status) IN ('rejected', 'declined') THEN ROLLBACK; SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '400|Cannot verify a rejected payment attempt.';
    ELSE
        UPDATE `vendor_middleman_payments` SET `Status` = 'Completed', `AttemptStatus` = 'Verified', `PurchaseId` = COALESCE(`PurchaseId`, v_purchase_id), `ReviewedAt` = v_now, `ReviewedByUserId` = p_middleman_user_id WHERE `Id` = p_attempt_id;
    END IF;

    SELECT
        COALESCE(SUM(CASE WHEN LOWER(COALESCE(NULLIF(TRIM(pay.`AttemptStatus`), ''), pay.`Status`, '')) IN ('verified', 'completed', 'paid') THEN COALESCE(pay.`Amount`, 0.00) ELSE 0.00 END), 0.00),
        COALESCE(SUM(CASE WHEN LOWER(COALESCE(NULLIF(TRIM(pay.`AttemptStatus`), ''), pay.`Status`, '')) IN ('pending verification', 'pending', 'awaiting verification') THEN COALESCE(pay.`Amount`, 0.00) ELSE 0.00 END), 0.00)
      INTO v_verified_attempts, v_pending_amount
      FROM `vendor_middleman_payments` pay
     WHERE pay.`MiddlemanId` = v_vm_id
       AND (pay.`PurchaseId` = v_purchase_id OR (COALESCE(v_purchase_code, '') <> '' AND (LOWER(TRIM(COALESCE(pay.`ReferenceNumber`, ''))) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_purchase_code)) COLLATE utf8mb4_unicode_ci OR LOWER(COALESCE(pay.`Notes`, '')) COLLATE utf8mb4_unicode_ci LIKE CONCAT('%', LOWER(TRIM(v_purchase_code)), '%') COLLATE utf8mb4_unicode_ci)));

    SET v_verified_attempts = LEAST(v_total_amount, GREATEST(0.00, v_verified_attempts));
    SET v_remaining_balance = GREATEST(0.00, v_total_amount - v_verified_attempts);
    SET v_available_to_pay = GREATEST(0.00, v_total_amount - v_verified_attempts - v_pending_amount);
    SET v_new_status = CASE WHEN v_total_amount > 0.00 AND v_verified_attempts >= v_total_amount THEN 'Paid' WHEN v_verified_attempts > 0.00 THEN 'Partially Paid' WHEN v_pending_amount > 0.00 THEN 'Pending Verification' ELSE 'Unpaid' END;

    UPDATE `vendor_middleman_purchases` SET `DueAmount` = v_remaining_balance, `PaymentStatus` = v_new_status WHERE `Id` = v_purchase_id;
    UPDATE `vm_centralized_transactions` SET `paid_amount` = v_verified_attempts, `outstanding_amount` = v_remaining_balance, `payment_status` = v_new_status WHERE LOWER(TRIM(COALESCE(`transaction_code`, ''))) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(COALESCE(v_purchase_code, ''))) COLLATE utf8mb4_unicode_ci;
    COMMIT;

    SELECT p_attempt_id AS `attempt_id`, 'Verified' AS `attempt_status`, v_new_status AS `payment_status`, v_verified_attempts AS `verified_paid_amount`, v_pending_amount AS `pending_verification_amount`, v_remaining_balance AS `remaining_balance`, v_available_to_pay AS `available_to_pay`, v_already_verified AS `already_verified`, v_vendor_id AS `vendor_id`, v_purchase_code AS `order_code`, v_tr_ref AS `transaction_reference`, v_attempt_amount AS `effective_amount`;
END$$

DROP PROCEDURE IF EXISTS `sp_mv_order_payment_attempt_reject`$$
CREATE PROCEDURE `sp_mv_order_payment_attempt_reject`(
    IN p_middleman_user_id BIGINT,
    IN p_order_identifier VARCHAR(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_attempt_id BIGINT,
    IN p_reason VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
)
BEGIN
    DECLARE v_now DATETIME(6) DEFAULT UTC_TIMESTAMP(6);
    DECLARE v_clean_id VARCHAR(64) COLLATE utf8mb4_unicode_ci DEFAULT TRIM(COALESCE(p_order_identifier, ''));
    DECLARE v_clean_reason VARCHAR(500) COLLATE utf8mb4_unicode_ci DEFAULT LEFT(TRIM(COALESCE(p_reason, 'Rejected by middleman')), 500);
    DECLARE v_is_numeric TINYINT(1) DEFAULT 0;
    DECLARE v_mm_mob_user VARCHAR(20) COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_mm_mob_prof VARCHAR(20) COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_mm_code_prof VARCHAR(50) COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_mm_code_tbl VARCHAR(50) COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_mm_row_id BIGINT DEFAULT 0;

    DECLARE v_purchase_id BIGINT DEFAULT NULL;
    DECLARE v_purchase_code VARCHAR(64) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_vm_id BIGINT DEFAULT NULL;
    DECLARE v_vendor_id BIGINT DEFAULT NULL;
    DECLARE v_total_amount DECIMAL(14,2) DEFAULT 0.00;
    DECLARE v_attempt_status VARCHAR(40) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_attempt_amount DECIMAL(14,2) DEFAULT 0.00;
    DECLARE v_tr_ref VARCHAR(128) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_verified_attempts DECIMAL(14,2) DEFAULT 0.00;
    DECLARE v_pending_amount DECIMAL(14,2) DEFAULT 0.00;
    DECLARE v_remaining_balance DECIMAL(14,2) DEFAULT 0.00;
    DECLARE v_available_to_pay DECIMAL(14,2) DEFAULT 0.00;
    DECLARE v_new_status VARCHAR(30) COLLATE utf8mb4_unicode_ci DEFAULT 'Unpaid';

    DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; RESIGNAL; END;

    IF v_clean_reason = '' THEN SET v_clean_reason = 'Rejected by middleman'; END IF;
    SET v_is_numeric = IF(v_clean_id REGEXP '^[0-9]+$', 1, 0);
    SELECT RIGHT(REGEXP_REPLACE(COALESCE(`Mobile`, ''), '[^0-9]', ''), 10) INTO v_mm_mob_user FROM `Users` WHERE `Id` = p_middleman_user_id LIMIT 1;
    SELECT RIGHT(REGEXP_REPLACE(COALESCE(`Mobile`, ''), '[^0-9]', ''), 10), COALESCE(`MiddlemanPortalId`, '') INTO v_mm_mob_prof, v_mm_code_prof FROM `MiddlemanProfiles` WHERE `UserId` = p_middleman_user_id LIMIT 1;
    SELECT `Id`, COALESCE(`MiddlemanPortalId`, '') INTO v_mm_row_id, v_mm_code_tbl FROM `Middleman` WHERE `UserId` = p_middleman_user_id LIMIT 1;

    START TRANSACTION;
    SELECT p.`Id`, p.`PurchaseCode`, p.`MiddlemanId`, vm.`VendorId`, COALESCE(p.`TotalAmount`, 0.00)
      INTO v_purchase_id, v_purchase_code, v_vm_id, v_vendor_id, v_total_amount
      FROM `vendor_middleman_purchases` p
      INNER JOIN `vendor_middlemen` vm ON vm.`Id` = p.`MiddlemanId`
     WHERE LOWER(COALESCE(p.`PaymentStatus`, '')) <> 'draft'
       AND ((v_is_numeric = 1 AND p.`Id` = CAST(v_clean_id AS UNSIGNED)) OR LOWER(TRIM(p.`PurchaseCode`)) COLLATE utf8mb4_unicode_ci = LOWER(v_clean_id) COLLATE utf8mb4_unicode_ci)
       AND (
           (v_mm_mob_user <> '' AND RIGHT(REGEXP_REPLACE(COALESCE(vm.`MobileNumber`, ''), '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci = v_mm_mob_user)
           OR (v_mm_mob_prof <> '' AND RIGHT(REGEXP_REPLACE(COALESCE(vm.`MobileNumber`, ''), '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci = v_mm_mob_prof)
           OR (v_mm_code_prof <> '' AND LOWER(TRIM(COALESCE(vm.`MiddlemanCode`, ''))) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_mm_code_prof)) COLLATE utf8mb4_unicode_ci)
           OR (v_mm_code_tbl <> '' AND LOWER(TRIM(COALESCE(vm.`MiddlemanCode`, ''))) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_mm_code_tbl)) COLLATE utf8mb4_unicode_ci)
           OR EXISTS (SELECT 1 FROM `vendor_middleman_links` vml WHERE vml.`VendorMiddlemanId` = vm.`Id` AND (vml.`MiddlemanId` = p_middleman_user_id OR (v_mm_row_id > 0 AND vml.`MiddlemanId` = v_mm_row_id)))
       )
     LIMIT 1 FOR UPDATE;

    IF v_purchase_id IS NULL THEN ROLLBACK; SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '404|Vendor order not found or unauthorized.'; END IF;

    SELECT COALESCE(NULLIF(TRIM(pay.`AttemptStatus`), ''), pay.`Status`, ''), COALESCE(pay.`Amount`, 0.00), COALESCE(NULLIF(TRIM(pay.`ReferenceNumber`), ''), pay.`PaymentCode`)
      INTO v_attempt_status, v_attempt_amount, v_tr_ref
      FROM `vendor_middleman_payments` pay
     WHERE pay.`Id` = p_attempt_id AND pay.`MiddlemanId` = v_vm_id
       AND (pay.`PurchaseId` = v_purchase_id OR (COALESCE(v_purchase_code, '') <> '' AND (LOWER(TRIM(COALESCE(pay.`ReferenceNumber`, ''))) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_purchase_code)) COLLATE utf8mb4_unicode_ci OR LOWER(COALESCE(pay.`Notes`, '')) COLLATE utf8mb4_unicode_ci LIKE CONCAT('%', LOWER(TRIM(v_purchase_code)), '%') COLLATE utf8mb4_unicode_ci)))
     LIMIT 1 FOR UPDATE;

    IF v_attempt_status IS NULL THEN ROLLBACK; SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '404|Payment attempt not found for this order.'; END IF;
    IF LOWER(v_attempt_status) IN ('verified', 'completed', 'paid') THEN ROLLBACK; SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '400|Cannot reject an already verified payment attempt.'; END IF;

    UPDATE `vendor_middleman_payments` SET `Status` = 'Rejected', `AttemptStatus` = 'Rejected', `PurchaseId` = COALESCE(`PurchaseId`, v_purchase_id), `RejectionReason` = v_clean_reason, `ReviewedAt` = v_now, `ReviewedByUserId` = p_middleman_user_id WHERE `Id` = p_attempt_id;

    SELECT
        COALESCE(SUM(CASE WHEN LOWER(COALESCE(NULLIF(TRIM(pay.`AttemptStatus`), ''), pay.`Status`, '')) IN ('verified', 'completed', 'paid') THEN COALESCE(pay.`Amount`, 0.00) ELSE 0.00 END), 0.00),
        COALESCE(SUM(CASE WHEN LOWER(COALESCE(NULLIF(TRIM(pay.`AttemptStatus`), ''), pay.`Status`, '')) IN ('pending verification', 'pending', 'awaiting verification') THEN COALESCE(pay.`Amount`, 0.00) ELSE 0.00 END), 0.00)
      INTO v_verified_attempts, v_pending_amount
      FROM `vendor_middleman_payments` pay
     WHERE pay.`MiddlemanId` = v_vm_id
       AND (pay.`PurchaseId` = v_purchase_id OR (COALESCE(v_purchase_code, '') <> '' AND (LOWER(TRIM(COALESCE(pay.`ReferenceNumber`, ''))) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_purchase_code)) COLLATE utf8mb4_unicode_ci OR LOWER(COALESCE(pay.`Notes`, '')) COLLATE utf8mb4_unicode_ci LIKE CONCAT('%', LOWER(TRIM(v_purchase_code)), '%') COLLATE utf8mb4_unicode_ci)));

    SET v_verified_attempts = LEAST(v_total_amount, GREATEST(0.00, v_verified_attempts));
    SET v_remaining_balance = GREATEST(0.00, v_total_amount - v_verified_attempts);
    SET v_available_to_pay = GREATEST(0.00, v_total_amount - v_verified_attempts - v_pending_amount);
    SET v_new_status = CASE WHEN v_total_amount > 0.00 AND v_verified_attempts >= v_total_amount THEN 'Paid' WHEN v_verified_attempts > 0.00 THEN 'Partially Paid' WHEN v_pending_amount > 0.00 THEN 'Pending Verification' ELSE 'Unpaid' END;

    UPDATE `vendor_middleman_purchases` SET `DueAmount` = v_remaining_balance, `PaymentStatus` = v_new_status WHERE `Id` = v_purchase_id;
    UPDATE `vm_centralized_transactions` SET `paid_amount` = v_verified_attempts, `outstanding_amount` = v_remaining_balance, `payment_status` = v_new_status WHERE LOWER(TRIM(COALESCE(`transaction_code`, ''))) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(COALESCE(v_purchase_code, ''))) COLLATE utf8mb4_unicode_ci;
    COMMIT;

    SELECT p_attempt_id AS `attempt_id`, 'Rejected' AS `attempt_status`, v_new_status AS `payment_status`, v_verified_attempts AS `verified_paid_amount`, v_pending_amount AS `pending_verification_amount`, v_remaining_balance AS `remaining_balance`, v_available_to_pay AS `available_to_pay`, 0 AS `already_verified`, v_vendor_id AS `vendor_id`, v_purchase_code AS `order_code`, v_tr_ref AS `transaction_reference`, v_attempt_amount AS `effective_amount`;
END$$

DELIMITER ;
