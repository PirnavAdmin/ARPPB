-- ============================================================================
-- ARPPB: Vendor Portal Buyer Payment Summary & Partial Payment Stored Procedures
-- Script: VendorMiddlemanBuyerPaymentsStoredProcedures.sql
-- Purpose:
--   Provides buyer-side payment summary, payment history, and partial/remaining
--   payment submission (with UTR) for Vendor Portal -> Purchases -> Middleman
--   Purchase Details, matching the Customer Portal partial payment workflow.
-- ============================================================================

DELIMITER $$

-- ----------------------------------------------------------------------------
-- 1. Get payment summary & attempt history for Vendor Portal (Buyer view)
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_mv_order_payments_get_for_vendor`$$
CREATE PROCEDURE `sp_mv_order_payments_get_for_vendor`(
    IN p_vendor_id BIGINT,
    IN p_purchase_id BIGINT
)
BEGIN
    DECLARE v_purchase_id BIGINT DEFAULT NULL;
    DECLARE v_purchase_code VARCHAR(64) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_vm_id BIGINT DEFAULT NULL;
    DECLARE v_seller_name VARCHAR(200) COLLATE utf8mb4_unicode_ci DEFAULT 'Middleman';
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
    DECLARE v_payment_method VARCHAR(50) COLLATE utf8mb4_unicode_ci DEFAULT 'Bank Transfer';
    DECLARE v_resolved_pay_status VARCHAR(30) COLLATE utf8mb4_unicode_ci DEFAULT 'Unpaid';
    DECLARE v_can_make_payment TINYINT(1) DEFAULT 0;

    SELECT
        p.`Id`,
        p.`PurchaseCode`,
        p.`MiddlemanId`,
        COALESCE(NULLIF(TRIM(vm.`BusinessName`), ''), NULLIF(TRIM(vm.`FullName`), ''), 'Middleman'),
        COALESCE(p.`TotalAmount`, 0.00),
        COALESCE(p.`DueAmount`, 0.00),
        COALESCE(NULLIF(TRIM(p.`PaymentStatus`), ''), 'Unpaid'),
        COALESCE(NULLIF(TRIM(p.`OrderStatus`), ''), 'Pending')
      INTO v_purchase_id, v_purchase_code, v_vm_id, v_seller_name,
           v_total_amount, v_due_amount, v_sale_payment_status, v_order_status
      FROM `vendor_middleman_purchases` p
      INNER JOIN `vendor_middlemen` vm ON vm.`Id` = p.`MiddlemanId`
     WHERE p.`Id` = p_purchase_id
       AND vm.`VendorId` = p_vendor_id
     LIMIT 1;

    IF v_purchase_id IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '404|Purchase order not found for this vendor.';
    END IF;

    SET v_is_cancelled = IF(
        LOWER(TRIM(v_order_status)) IN ('rejected', 'cancelled')
        OR LOWER(TRIM(v_sale_payment_status)) IN ('draft', 'cancelled'),
        1, 0
    );

    SELECT
        COUNT(*),
        COALESCE(SUM(CASE
            WHEN LOWER(COALESCE(NULLIF(TRIM(pay.`AttemptStatus`), ''), pay.`Status`, '')) IN ('verified', 'completed', 'paid')
            THEN COALESCE(pay.`Amount`, 0.00)
            ELSE 0.00 END), 0.00),
        COALESCE(SUM(CASE
            WHEN v_is_cancelled = 0
             AND LOWER(COALESCE(NULLIF(TRIM(pay.`AttemptStatus`), ''), pay.`Status`, '')) IN ('pending verification', 'pending', 'awaiting verification')
            THEN COALESCE(pay.`Amount`, 0.00)
            ELSE 0.00 END), 0.00),
        COALESCE(MAX(NULLIF(TRIM(pay.`PaymentMethod`), '')), 'Bank Transfer')
      INTO v_attempt_count, v_verified_attempts, v_pending_amount, v_payment_method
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
    SET v_can_make_payment = IF(v_is_cancelled = 0 AND v_available_to_pay > 0.00, 1, 0);

    IF v_attempt_count > 1 OR ((v_confirmed_paid + v_pending_amount) > 0.00 AND (v_confirmed_paid + v_pending_amount) < v_total_amount) THEN
        SET v_payment_mode = 'Partial';
    ELSE
        SET v_payment_mode = 'Full';
    END IF;

    IF v_is_cancelled = 1 THEN
        SET v_resolved_pay_status = IF(LOWER(TRIM(v_sale_payment_status)) = 'draft', 'Draft', 'Cancelled');
    ELSEIF v_total_amount > 0.00 AND v_confirmed_paid >= v_total_amount THEN
        SET v_resolved_pay_status = 'Paid';
    ELSEIF v_confirmed_paid > 0.00 THEN
        SET v_resolved_pay_status = 'Partially Paid';
    ELSEIF v_pending_amount > 0.00 THEN
        SET v_resolved_pay_status = 'Pending Verification';
    ELSE
        SET v_resolved_pay_status = COALESCE(NULLIF(TRIM(v_sale_payment_status), ''), 'Unpaid');
    END IF;

    -- Result set 1: Buyer Payment Summary
    SELECT
        v_purchase_id AS `order_id`,
        v_purchase_code AS `order_code`,
        v_seller_name AS `seller_name`,
        v_total_amount AS `order_total`,
        v_confirmed_paid AS `verified_paid_amount`,
        v_pending_amount AS `pending_verification_amount`,
        v_remaining AS `remaining_balance`,
        v_available_to_pay AS `available_to_pay`,
        v_payment_method AS `payment_method`,
        v_payment_mode AS `payment_mode`,
        v_resolved_pay_status AS `payment_status`,
        v_can_make_payment AS `can_make_payment`;

    -- Result set 2: Attempt history
    SELECT
        pay.`Id` AS `attempt_id`,
        COALESCE(pay.`AttemptNumber`, ROW_NUMBER() OVER (ORDER BY pay.`CreatedAt` ASC, pay.`Id` ASC)) AS `attempt_number`,
        COALESCE(NULLIF(TRIM(pay.`PaymentMethod`), ''), 'Bank Transfer') AS `payment_method`,
        COALESCE(pay.`Amount`, 0.00) AS `amount`,
        COALESCE(NULLIF(TRIM(pay.`ReferenceNumber`), ''), pay.`PaymentCode`) AS `transaction_reference`,
        pay.`PaymentDate` AS `transaction_date`,
        CASE
            WHEN LOWER(COALESCE(NULLIF(TRIM(pay.`AttemptStatus`), ''), pay.`Status`, '')) IN ('verified', 'completed', 'paid') THEN 'Verified'
            WHEN LOWER(COALESCE(NULLIF(TRIM(pay.`AttemptStatus`), ''), pay.`Status`, '')) IN ('rejected', 'declined') THEN 'Rejected'
            ELSE 'Pending Verification'
        END AS `verification_status`,
        pay.`RejectionReason` AS `rejection_reason`,
        COALESCE(pay.`SubmittedAt`, pay.`CreatedAt`, pay.`PaymentDate`) AS `submitted_at`,
        pay.`ReviewedAt` AS `reviewed_at`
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

-- ----------------------------------------------------------------------------
-- 2. Submit a partial or full remaining payment with UTR from Vendor Portal
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_mv_order_payment_attempt_submit_for_vendor`$$
CREATE PROCEDURE `sp_mv_order_payment_attempt_submit_for_vendor`(
    IN p_vendor_id BIGINT,
    IN p_purchase_id BIGINT,
    IN p_amount DECIMAL(14,2),
    IN p_payment_method VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_utr_reference VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_notes VARCHAR(255) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
)
BEGIN
    DECLARE v_now DATETIME(6) DEFAULT UTC_TIMESTAMP(6);
    DECLARE v_purchase_id BIGINT DEFAULT NULL;
    DECLARE v_purchase_code VARCHAR(64) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_vm_id BIGINT DEFAULT NULL;
    DECLARE v_total_amount DECIMAL(14,2) DEFAULT 0.00;
    DECLARE v_due_amount DECIMAL(14,2) DEFAULT 0.00;
    DECLARE v_order_status VARCHAR(40) COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_sale_payment_status VARCHAR(30) COLLATE utf8mb4_unicode_ci DEFAULT '';

    DECLARE v_attempt_count INT DEFAULT 0;
    DECLARE v_verified_attempts DECIMAL(14,2) DEFAULT 0.00;
    DECLARE v_pending_amount DECIMAL(14,2) DEFAULT 0.00;
    DECLARE v_confirmed_paid DECIMAL(14,2) DEFAULT 0.00;
    DECLARE v_available_to_pay DECIMAL(14,2) DEFAULT 0.00;
    DECLARE v_next_attempt_no INT DEFAULT 1;
    DECLARE v_dup_count INT DEFAULT 0;
    DECLARE v_clean_utr VARCHAR(100) COLLATE utf8mb4_unicode_ci DEFAULT TRIM(COALESCE(p_utr_reference, ''));
    DECLARE v_clean_method VARCHAR(50) COLLATE utf8mb4_unicode_ci DEFAULT COALESCE(NULLIF(TRIM(p_payment_method), ''), 'Bank Transfer');
    DECLARE v_clean_notes VARCHAR(255) COLLATE utf8mb4_unicode_ci DEFAULT TRIM(COALESCE(p_notes, ''));
    DECLARE v_pay_code VARCHAR(50) COLLATE utf8mb4_unicode_ci DEFAULT '';

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        RESIGNAL;
    END;

    IF p_amount IS NULL OR p_amount <= 0.00 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '400|Payment amount must be greater than zero.';
    END IF;

    IF v_clean_utr = '' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '400|UTR / Transaction reference number is required.';
    END IF;

    START TRANSACTION;

    SELECT p.`Id`, p.`PurchaseCode`, p.`MiddlemanId`,
           COALESCE(p.`TotalAmount`, 0.00), COALESCE(p.`DueAmount`, 0.00),
           COALESCE(NULLIF(TRIM(p.`OrderStatus`), ''), 'Pending'),
           COALESCE(NULLIF(TRIM(p.`PaymentStatus`), ''), 'Unpaid')
      INTO v_purchase_id, v_purchase_code, v_vm_id,
           v_total_amount, v_due_amount, v_order_status, v_sale_payment_status
      FROM `vendor_middleman_purchases` p
      INNER JOIN `vendor_middlemen` vm ON vm.`Id` = p.`MiddlemanId`
     WHERE p.`Id` = p_purchase_id
       AND vm.`VendorId` = p_vendor_id
     LIMIT 1
     FOR UPDATE;

    IF v_purchase_id IS NULL THEN
        ROLLBACK;
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '404|Purchase order not found for this vendor.';
    END IF;

    IF LOWER(TRIM(v_order_status)) IN ('rejected', 'cancelled')
       OR LOWER(TRIM(v_sale_payment_status)) IN ('draft', 'cancelled') THEN
        ROLLBACK;
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '400|Payment cannot be submitted for a draft, rejected, or cancelled order.';
    END IF;

    SELECT
        COUNT(*),
        COALESCE(SUM(CASE
            WHEN LOWER(COALESCE(NULLIF(TRIM(pay.`AttemptStatus`), ''), pay.`Status`, '')) IN ('verified', 'completed', 'paid')
            THEN COALESCE(pay.`Amount`, 0.00)
            ELSE 0.00 END), 0.00),
        COALESCE(SUM(CASE
            WHEN LOWER(COALESCE(NULLIF(TRIM(pay.`AttemptStatus`), ''), pay.`Status`, '')) IN ('pending verification', 'pending', 'awaiting verification')
            THEN COALESCE(pay.`Amount`, 0.00)
            ELSE 0.00 END), 0.00)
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

    SET v_available_to_pay = GREATEST(0.00, v_total_amount - v_confirmed_paid - v_pending_amount);

    IF v_available_to_pay <= 0.00 THEN
        ROLLBACK;
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '400|No remaining balance is available to pay for this order.';
    END IF;

    IF p_amount > v_available_to_pay THEN
        ROLLBACK;
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '400|Payment amount exceeds the available remaining balance.';
    END IF;

    SELECT COUNT(*)
      INTO v_dup_count
      FROM `vendor_middleman_payments` pay
     WHERE pay.`MiddlemanId` = v_vm_id
       AND LOWER(TRIM(COALESCE(pay.`ReferenceNumber`, ''))) COLLATE utf8mb4_unicode_ci = LOWER(v_clean_utr) COLLATE utf8mb4_unicode_ci
       AND LOWER(COALESCE(NULLIF(TRIM(pay.`AttemptStatus`), ''), pay.`Status`, '')) NOT IN ('rejected', 'declined');

    IF v_dup_count > 0 THEN
        ROLLBACK;
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '409|This UTR / transaction reference has already been submitted.';
    END IF;

    SET v_next_attempt_no = v_attempt_count + 1;
    SET v_pay_code = CONCAT('PAY-M-', p_purchase_id, '-', v_next_attempt_no);

    INSERT INTO `vendor_middleman_payments` (
        `MiddlemanId`, `PurchaseId`, `AttemptNumber`,
        `PaymentCode`, `VoucherNumber`, `Amount`,
        `PaymentMethod`, `PaymentDate`, `SubmittedAt`,
        `ReferenceNumber`, `Status`, `AttemptStatus`,
        `Notes`, `CreatedAt`
    ) VALUES (
        v_vm_id, v_purchase_id, v_next_attempt_no,
        v_pay_code, v_pay_code, p_amount,
        v_clean_method, v_now, v_now,
        v_clean_utr, 'Pending Verification', 'Pending Verification',
        CASE
            WHEN v_clean_notes <> '' THEN CONCAT(v_clean_notes, ' | Order: ', COALESCE(v_purchase_code, CAST(v_purchase_id AS CHAR)))
            ELSE CONCAT('Payment for order ', COALESCE(v_purchase_code, CAST(v_purchase_id AS CHAR)))
        END,
        v_now
    );

    IF v_confirmed_paid <= 0.00 THEN
        UPDATE `vendor_middleman_purchases`
           SET `PaymentStatus` = 'Pending Verification'
         WHERE `Id` = v_purchase_id;
    END IF;

    COMMIT;

    CALL `sp_mv_order_payments_get_for_vendor`(p_vendor_id, p_purchase_id);
END$$

DELIMITER ;
