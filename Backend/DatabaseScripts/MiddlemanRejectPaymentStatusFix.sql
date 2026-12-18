-- ============================================================================
-- ARPPB: Middleman Reject / Cancel Payment Status & Due Balance Synchronization
-- Script: MiddlemanRejectPaymentStatusFix.sql
-- Purpose:
--   1. Ensure rejecting an incoming Customer order updates vp_sales.payment_status,
--      vp_ledger_entries, middleman_ledger, and vm_centralized_transactions to Cancelled / 0 due.
--   2. Ensure sp_MiddlemanGetIncomingVendorOrders & sp_MiddlemanGetIncomingVendorOrderById
--      return PaymentStatus='Cancelled' and DueAmount=0.00 for Rejected/Cancelled orders.
--   3. Ensure sp_MiddlemanGetIncomingCustomerOrders & sp_MiddlemanGetIncomingCustomerOrderById
--      return PaymentStatus='Cancelled' for Rejected/Cancelled orders.
--   4. Backfill existing historical Rejected/Cancelled orders so PaymentStatus='Cancelled'
--      and DueAmount/outstanding_amount = 0.00.
-- ============================================================================

DELIMITER $$

-- ----------------------------------------------------------------------------
-- 1. Historical Data Backfill (idempotent via temporary procedure)
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_BackfillRejectedOrderPaymentStatuses`$$
CREATE PROCEDURE `sp_BackfillRejectedOrderPaymentStatuses`()
BEGIN
    -- Incoming Vendor purchases rejected/cancelled
    UPDATE `vendor_middleman_purchases`
       SET `PaymentStatus` = 'Cancelled',
           `DueAmount` = 0.00
     WHERE LOWER(COALESCE(`OrderStatus`, '')) IN ('rejected', 'cancelled')
       AND (LOWER(COALESCE(`PaymentStatus`, '')) <> 'cancelled' OR COALESCE(`DueAmount`, 0.00) <> 0.00);

    -- Incoming Customer orders in vp_sales rejected/cancelled
    UPDATE `vp_sales`
       SET `payment_status` = 'Cancelled',
           `updated_at` = UTC_TIMESTAMP(6)
     WHERE (LOWER(COALESCE(`order_status`, '')) IN ('rejected', 'cancelled')
            OR LOWER(COALESCE(`otp_status`, '')) IN ('rejected', 'cancelled'))
       AND LOWER(COALESCE(`payment_status`, '')) <> 'cancelled';

    -- Centralized transactions rejected/cancelled
    UPDATE `vm_centralized_transactions`
       SET `payment_status` = 'Cancelled',
           `outstanding_amount` = 0.00,
           `updated_at` = UTC_TIMESTAMP(6)
     WHERE LOWER(COALESCE(`transaction_status`, '')) IN ('rejected', 'cancelled')
       AND (LOWER(COALESCE(`payment_status`, '')) <> 'cancelled' OR COALESCE(`outstanding_amount`, 0.00) <> 0.00);

    -- Middleman ledger entries tied to rejected/cancelled orders
    UPDATE `middleman_ledger` l
       SET l.`status` = 'Cancelled',
           l.`outstanding_amount` = 0.00,
           l.`updated_at` = UTC_TIMESTAMP(6)
     WHERE LOWER(COALESCE(l.`status`, '')) NOT IN ('paid', 'settled', 'cancelled')
       AND (
           EXISTS (
               SELECT 1 FROM `middleman_purchases` mp
                WHERE mp.`purchase_code` = l.`transaction_id`
                  AND (LOWER(COALESCE(mp.`status`, '')) IN ('rejected', 'cancelled')
                       OR LOWER(COALESCE(mp.`otp_status`, '')) IN ('rejected', 'cancelled'))
           )
           OR EXISTS (
               SELECT 1 FROM `middleman_vendor_sales` mvs
                WHERE mvs.`sale_id` = l.`transaction_id`
                  AND (LOWER(COALESCE(mvs.`status`, '')) IN ('rejected', 'cancelled')
                       OR LOWER(COALESCE(mvs.`otp_status`, '')) IN ('rejected', 'cancelled'))
           )
           OR EXISTS (
               SELECT 1 FROM `middleman_sales` ms
                WHERE ms.`sale_code` = l.`transaction_id`
                  AND (LOWER(COALESCE(ms.`status`, '')) IN ('rejected', 'cancelled')
                       OR LOWER(COALESCE(ms.`otp_status`, '')) IN ('rejected', 'cancelled'))
           )
           OR EXISTS (
               SELECT 1 FROM `vendor_middleman_purchases` vmp
                WHERE vmp.`PurchaseCode` = l.`transaction_id`
                  AND LOWER(COALESCE(vmp.`OrderStatus`, '')) IN ('rejected', 'cancelled')
           )
       );
END$$

CALL `sp_BackfillRejectedOrderPaymentStatuses`()$$
DROP PROCEDURE IF EXISTS `sp_BackfillRejectedOrderPaymentStatuses`$$

-- ----------------------------------------------------------------------------
-- 2. sp_MiddlemanRejectIncomingCustomerOrder (sync payment_status & centralized)
-- ----------------------------------------------------------------------------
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
    DECLARE v_vp_sale_code VARCHAR(50) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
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

    SELECT v.`id`, COALESCE(NULLIF(TRIM(v.`order_code`), ''), v.`sale_code`), v.`sale_code`, v.`order_status`
      INTO v_vp_id, v_vp_code, v_vp_sale_code, v_vp_status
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
               `payment_status` = 'Cancelled',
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
                OR LOWER(TRIM(`transaction_code`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_vp_code)) COLLATE utf8mb4_unicode_ci
                OR (v_vp_sale_code IS NOT NULL AND LOWER(TRIM(`transaction_code`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_vp_sale_code)) COLLATE utf8mb4_unicode_ci))
           AND LOWER(COALESCE(`otp_status`, '')) NOT IN ('verified', 'confirmed');

        UPDATE `middleman_confirmations`
           SET `otp_status` = 'Cancelled',
               `notes` = CONCAT('Rejected by middleman: ', v_clean_reason),
               `updated_at` = v_now
         WHERE `middleman_id` = p_middleman_user_id
           AND (LOWER(TRIM(`transaction_id`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_vp_code)) COLLATE utf8mb4_unicode_ci
                OR (v_vp_sale_code IS NOT NULL AND LOWER(TRIM(`transaction_id`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_vp_sale_code)) COLLATE utf8mb4_unicode_ci))
           AND LOWER(COALESCE(`otp_status`, '')) NOT IN ('confirmed', 'verified', 'rejected');

        UPDATE `vp_ledger_entries`
           SET `status` = 'Cancelled',
               `updated_at` = v_now
         WHERE LOWER(TRIM(`transaction_code`)) COLLATE utf8mb4_unicode_ci IN (
               LOWER(TRIM(v_vp_code)) COLLATE utf8mb4_unicode_ci,
               LOWER(TRIM(COALESCE(v_vp_sale_code, v_vp_code))) COLLATE utf8mb4_unicode_ci
         );

        UPDATE `middleman_ledger`
           SET `status` = 'Cancelled',
               `outstanding_amount` = 0.00,
               `updated_at` = v_now
         WHERE `middleman_id` = p_middleman_user_id
           AND LOWER(TRIM(`transaction_id`)) COLLATE utf8mb4_unicode_ci IN (
               LOWER(TRIM(v_vp_code)) COLLATE utf8mb4_unicode_ci,
               LOWER(TRIM(COALESCE(v_vp_sale_code, v_vp_code))) COLLATE utf8mb4_unicode_ci
           );

        UPDATE `vm_centralized_transactions`
           SET `transaction_status` = 'Rejected',
               `payment_status` = 'Cancelled',
               `otp_status` = 'Cancelled',
               `rejection_reason` = v_clean_reason,
               `outstanding_amount` = 0.00,
               `decision_at` = v_now,
               `updated_at` = v_now
         WHERE LOWER(TRIM(`transaction_id`)) COLLATE utf8mb4_unicode_ci IN (
               LOWER(TRIM(v_vp_code)) COLLATE utf8mb4_unicode_ci,
               LOWER(TRIM(COALESCE(v_vp_sale_code, v_vp_code))) COLLATE utf8mb4_unicode_ci
         );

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

        UPDATE `middleman_ledger`
           SET `status` = 'Cancelled',
               `outstanding_amount` = 0.00,
               `updated_at` = v_now
         WHERE `middleman_id` = p_middleman_user_id
           AND LOWER(TRIM(`transaction_id`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_ms_code)) COLLATE utf8mb4_unicode_ci;

        UPDATE `vm_centralized_transactions`
           SET `transaction_status` = 'Rejected',
               `payment_status` = 'Cancelled',
               `otp_status` = 'Cancelled',
               `rejection_reason` = v_clean_reason,
               `outstanding_amount` = 0.00,
               `decision_at` = v_now,
               `updated_at` = v_now
         WHERE LOWER(TRIM(`transaction_id`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_ms_code)) COLLATE utf8mb4_unicode_ci;

        COMMIT;
        CALL `sp_MiddlemanGetIncomingCustomerOrderById`(p_middleman_user_id, v_ms_code);
    END IF;
END$$

-- ----------------------------------------------------------------------------
-- 3. sp_MiddlemanGetIncomingVendorOrders (return Cancelled & 0 due on reject)
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_MiddlemanGetIncomingVendorOrders`$$
CREATE PROCEDURE `sp_MiddlemanGetIncomingVendorOrders`(
    IN p_middleman_user_id BIGINT,
    IN p_status VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_start_date DATETIME(6),
    IN p_end_date DATETIME(6),
    IN p_search VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_history_only TINYINT(1),
    IN p_page INT,
    IN p_page_size INT
)
BEGIN
    DECLARE v_mm_mob_user VARCHAR(20) COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_mm_mob_prof VARCHAR(20) COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_mm_code_prof VARCHAR(50) COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_mm_code_tbl VARCHAR(50) COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_mm_row_id BIGINT DEFAULT 0;
    DECLARE v_status VARCHAR(20) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_search VARCHAR(160) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_page INT DEFAULT 1;
    DECLARE v_size INT DEFAULT 20;
    DECLARE v_offset INT DEFAULT 0;

    IF p_page IS NOT NULL AND p_page > 0 THEN SET v_page = p_page; END IF;
    IF p_page_size IS NOT NULL AND p_page_size > 0 THEN SET v_size = LEAST(p_page_size, 100); END IF;
    SET v_offset = (v_page - 1) * v_size;

    IF p_status IS NOT NULL AND TRIM(p_status) <> '' AND LOWER(TRIM(p_status)) <> 'all' THEN
        SET v_status = TRIM(p_status);
    END IF;
    IF p_search IS NOT NULL AND TRIM(p_search) <> '' THEN
        SET v_search = CONCAT('%', LOWER(TRIM(p_search)), '%');
    END IF;

    SELECT RIGHT(REGEXP_REPLACE(COALESCE(`Mobile`, ''), '[^0-9]', ''), 10)
      INTO v_mm_mob_user FROM `Users` WHERE `Id` = p_middleman_user_id LIMIT 1;

    SELECT RIGHT(REGEXP_REPLACE(COALESCE(`Mobile`, ''), '[^0-9]', ''), 10),
           COALESCE(`MiddlemanPortalId`, '')
      INTO v_mm_mob_prof, v_mm_code_prof FROM `MiddlemanProfiles` WHERE `UserId` = p_middleman_user_id LIMIT 1;

    SELECT `Id`, COALESCE(`MiddlemanPortalId`, '')
      INTO v_mm_row_id, v_mm_code_tbl FROM `Middleman` WHERE `UserId` = p_middleman_user_id LIMIT 1;

    -- Result Set 1: Filtered counts
    SELECT
        COUNT(*) AS TotalCount,
        COALESCE(SUM(CASE WHEN base.OrderStatus = 'Pending' THEN 1 ELSE 0 END), 0) AS PendingCount,
        COALESCE(SUM(CASE WHEN base.OrderStatus = 'Accepted' THEN 1 ELSE 0 END), 0) AS AcceptedCount,
        COALESCE(SUM(CASE WHEN base.OrderStatus = 'Rejected' THEN 1 ELSE 0 END), 0) AS RejectedCount
    FROM (
        SELECT
            p.`Id`,
            p.`PurchaseCode`,
            p.`CropName`,
            p.`CropVariety`,
            p.`PurchaseDate`,
            COALESCE(NULLIF(TRIM(p.`OrderStatus`), ''), 'Pending') COLLATE utf8mb4_unicode_ci AS OrderStatus,
            COALESCE(NULLIF(TRIM(vp.`business_name`), ''), NULLIF(TRIM(vu.`FullName`), ''), CONCAT('Vendor #', vm.`VendorId`)) COLLATE utf8mb4_unicode_ci AS VendorName,
            COALESCE(NULLIF(TRIM(v.`VendorCode`), ''), NULLIF(TRIM(vp.`vendor_code`), ''), CONCAT('VEN-', LPAD(vm.`VendorId`, 4, '0'))) COLLATE utf8mb4_unicode_ci AS VendorCode,
            COALESCE(NULLIF(TRIM(vp.`mobile`), ''), NULLIF(TRIM(vu.`Mobile`), ''), '') COLLATE utf8mb4_unicode_ci AS VendorMobile
        FROM `vendor_middleman_purchases` p
        INNER JOIN `vendor_middlemen` vm ON vm.`Id` = p.`MiddlemanId`
        LEFT JOIN `Vendors` v ON v.`Id` = vm.`VendorId`
        LEFT JOIN `Users` vu ON vu.`Id` = v.`UserId`
        LEFT JOIN (
            SELECT `vendor_id`, MIN(`vendor_code`) AS `vendor_code`, MIN(`business_name`) AS `business_name`, MIN(`mobile`) AS `mobile`
            FROM `vendor_profiles` WHERE `vendor_id` IS NOT NULL GROUP BY `vendor_id`
        ) vp ON vp.`vendor_id` = vm.`VendorId`
        WHERE LOWER(COALESCE(p.`PaymentStatus`, '')) <> 'draft'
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
          AND (p_start_date IS NULL OR p.`PurchaseDate` >= p_start_date)
          AND (p_end_date IS NULL OR p.`PurchaseDate` < p_end_date)
    ) base
    WHERE (p_history_only = 0 OR base.OrderStatus IN ('Accepted', 'Rejected'))
      AND (v_status IS NULL OR LOWER(base.OrderStatus) = LOWER(v_status))
      AND (
          v_search IS NULL
          OR LOWER(base.`PurchaseCode`) COLLATE utf8mb4_unicode_ci LIKE v_search
          OR LOWER(base.VendorName) COLLATE utf8mb4_unicode_ci LIKE v_search
          OR LOWER(base.VendorCode) COLLATE utf8mb4_unicode_ci LIKE v_search
          OR LOWER(base.VendorMobile) COLLATE utf8mb4_unicode_ci LIKE v_search
          OR LOWER(base.`CropName`) COLLATE utf8mb4_unicode_ci LIKE v_search
          OR LOWER(COALESCE(base.`CropVariety`, '')) COLLATE utf8mb4_unicode_ci LIKE v_search
      );

    -- Result Set 2: Paginated Vendor incoming order rows
    SELECT
        p.`Id` AS OrderId,
        p.`PurchaseCode` AS OrderCode,
        p.`PurchaseDate` AS OrderDate,
        'Vendor' AS OrderSource,
        vm.`VendorId` AS VendorId,
        COALESCE(NULLIF(TRIM(v.`VendorCode`), ''), NULLIF(TRIM(vp.`vendor_code`), ''), CONCAT('VEN-', LPAD(vm.`VendorId`, 4, '0'))) AS VendorCode,
        COALESCE(NULLIF(TRIM(vp.`business_name`), ''), NULLIF(TRIM(vu.`FullName`), ''), CONCAT('Vendor #', vm.`VendorId`)) AS VendorName,
        COALESCE(NULLIF(TRIM(vp.`mobile`), ''), NULLIF(TRIM(vu.`Mobile`), ''), '') AS VendorMobile,
        CAST(NULL AS SIGNED) AS ProductId,
        p.`CropName` AS ProductName,
        NULLIF(TRIM(p.`CropVariety`), '') AS ProductDescription,
        p.`Quantity` AS Quantity,
        p.`Unit` AS Unit,
        p.`RatePerUnit` AS UnitPrice,
        p.`TotalAmount` AS TotalAmount,
        CASE
            WHEN LOWER(COALESCE(p.`OrderStatus`, '')) IN ('rejected', 'cancelled') THEN 0.00
            ELSE ROUND(GREATEST(0, p.`TotalAmount` - p.`DueAmount`), 2)
        END AS PaidAmount,
        CASE
            WHEN LOWER(COALESCE(p.`OrderStatus`, '')) IN ('rejected', 'cancelled') THEN 0.00
            ELSE p.`DueAmount`
        END AS DueAmount,
        CASE
            WHEN LOWER(COALESCE(p.`OrderStatus`, '')) IN ('rejected', 'cancelled') THEN 'Cancelled'
            ELSE p.`PaymentStatus`
        END AS PaymentStatus,
        COALESCE(NULLIF(TRIM(p.`OrderStatus`), ''), 'Pending') AS OrderStatus,
        p.`RejectionReason` AS RejectionReason,
        p.`DecisionAt` AS DecisionAt,
        p.`DecisionByUserId` AS DecisionByUserId,
        du.`FullName` AS DecisionByName
    FROM `vendor_middleman_purchases` p
    INNER JOIN `vendor_middlemen` vm ON vm.`Id` = p.`MiddlemanId`
    LEFT JOIN `Vendors` v ON v.`Id` = vm.`VendorId`
    LEFT JOIN `Users` vu ON vu.`Id` = v.`UserId`
    LEFT JOIN (
        SELECT `vendor_id`, MIN(`vendor_code`) AS `vendor_code`, MIN(`business_name`) AS `business_name`, MIN(`mobile`) AS `mobile`
        FROM `vendor_profiles` WHERE `vendor_id` IS NOT NULL GROUP BY `vendor_id`
    ) vp ON vp.`vendor_id` = vm.`VendorId`
    LEFT JOIN `Users` du ON du.`Id` = p.`DecisionByUserId`
    WHERE LOWER(COALESCE(p.`PaymentStatus`, '')) <> 'draft'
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
      AND (p_start_date IS NULL OR p.`PurchaseDate` >= p_start_date)
      AND (p_end_date IS NULL OR p.`PurchaseDate` < p_end_date)
      AND (p_history_only = 0 OR COALESCE(NULLIF(TRIM(p.`OrderStatus`), ''), 'Pending') IN ('Accepted', 'Rejected'))
      AND (v_status IS NULL OR LOWER(COALESCE(NULLIF(TRIM(p.`OrderStatus`), ''), 'Pending')) COLLATE utf8mb4_unicode_ci = LOWER(v_status) COLLATE utf8mb4_unicode_ci)
      AND (
          v_search IS NULL
          OR LOWER(p.`PurchaseCode`) COLLATE utf8mb4_unicode_ci LIKE v_search
          OR LOWER(COALESCE(NULLIF(TRIM(vp.`business_name`), ''), NULLIF(TRIM(vu.`FullName`), ''), '')) COLLATE utf8mb4_unicode_ci LIKE v_search
          OR LOWER(COALESCE(NULLIF(TRIM(v.`VendorCode`), ''), NULLIF(TRIM(vp.`vendor_code`), ''), '')) COLLATE utf8mb4_unicode_ci LIKE v_search
          OR LOWER(COALESCE(NULLIF(TRIM(vp.`mobile`), ''), NULLIF(TRIM(vu.`Mobile`), ''), '')) COLLATE utf8mb4_unicode_ci LIKE v_search
          OR LOWER(p.`CropName`) COLLATE utf8mb4_unicode_ci LIKE v_search
          OR LOWER(COALESCE(p.`CropVariety`, '')) COLLATE utf8mb4_unicode_ci LIKE v_search
      )
    ORDER BY p.`PurchaseDate` DESC, p.`Id` DESC
    LIMIT v_size OFFSET v_offset;
END$$

-- ----------------------------------------------------------------------------
-- 4. sp_MiddlemanGetIncomingVendorOrderById
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_MiddlemanGetIncomingVendorOrderById`$$
CREATE PROCEDURE `sp_MiddlemanGetIncomingVendorOrderById`(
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

    SELECT RIGHT(REGEXP_REPLACE(COALESCE(`Mobile`, ''), '[^0-9]', ''), 10)
      INTO v_mm_mob_user FROM `Users` WHERE `Id` = p_middleman_user_id LIMIT 1;

    SELECT RIGHT(REGEXP_REPLACE(COALESCE(`Mobile`, ''), '[^0-9]', ''), 10),
           COALESCE(`MiddlemanPortalId`, '')
      INTO v_mm_mob_prof, v_mm_code_prof FROM `MiddlemanProfiles` WHERE `UserId` = p_middleman_user_id LIMIT 1;

    SELECT `Id`, COALESCE(`MiddlemanPortalId`, '')
      INTO v_mm_row_id, v_mm_code_tbl FROM `Middleman` WHERE `UserId` = p_middleman_user_id LIMIT 1;

    SELECT
        p.`Id` AS OrderId,
        p.`PurchaseCode` AS OrderCode,
        p.`PurchaseDate` AS OrderDate,
        'Vendor' AS OrderSource,
        vm.`VendorId` AS VendorId,
        COALESCE(NULLIF(TRIM(v.`VendorCode`), ''), NULLIF(TRIM(vp.`vendor_code`), ''), CONCAT('VEN-', LPAD(vm.`VendorId`, 4, '0'))) AS VendorCode,
        COALESCE(NULLIF(TRIM(vp.`business_name`), ''), NULLIF(TRIM(vu.`FullName`), ''), CONCAT('Vendor #', vm.`VendorId`)) AS VendorName,
        COALESCE(NULLIF(TRIM(vp.`owner_name`), ''), NULLIF(TRIM(vu.`FullName`), ''), '') AS VendorContactPerson,
        COALESCE(NULLIF(TRIM(vp.`mobile`), ''), NULLIF(TRIM(vu.`Mobile`), ''), '') AS VendorMobile,
        COALESCE(NULLIF(TRIM(vp.`email`), ''), NULLIF(TRIM(vu.`Email`), ''), '') AS VendorEmail,
        CAST(NULL AS SIGNED) AS ProductId,
        p.`CropName` AS ProductName,
        NULLIF(TRIM(p.`CropVariety`), '') AS ProductDescription,
        p.`Quantity` AS Quantity,
        p.`Unit` AS Unit,
        p.`RatePerUnit` AS UnitPrice,
        p.`TotalAmount` AS TotalAmount,
        CASE
            WHEN LOWER(COALESCE(p.`OrderStatus`, '')) IN ('rejected', 'cancelled') THEN 0.00
            ELSE ROUND(GREATEST(0, p.`TotalAmount` - p.`DueAmount`), 2)
        END AS PaidAmount,
        CASE
            WHEN LOWER(COALESCE(p.`OrderStatus`, '')) IN ('rejected', 'cancelled') THEN 0.00
            ELSE p.`DueAmount`
        END AS DueAmount,
        CASE
            WHEN LOWER(COALESCE(p.`OrderStatus`, '')) IN ('rejected', 'cancelled') THEN 'Cancelled'
            ELSE p.`PaymentStatus`
        END AS PaymentStatus,
        p.`BillNumber` AS BillNumber,
        NULLIF(TRIM(CONCAT_WS(', ',
            NULLIF(TRIM(vp.`business_address`), ''),
            NULLIF(TRIM(vp.`district`), ''),
            NULLIF(TRIM(vp.`state`), ''),
            NULLIF(TRIM(vp.`pin_code`), '')
        )), '') AS DeliveryAddress,
        (SELECT vo.`otp_status`
           FROM `vp_otp_confirmations` vo
          WHERE vo.`party_category` = 'Middleman'
            AND LOWER(TRIM(vo.`transaction_code`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(p.`PurchaseCode`)) COLLATE utf8mb4_unicode_ci
          ORDER BY vo.`id` DESC LIMIT 1) AS OtpStatus,
        COALESCE(NULLIF(TRIM(p.`OrderStatus`), ''), 'Pending') AS OrderStatus,
        CAST(NULL AS CHAR) AS OrderNotes,
        CAST(NULL AS CHAR) AS SupportingDocuments,
        p.`RejectionReason` AS RejectionReason,
        p.`DecisionAt` AS DecisionAt,
        p.`DecisionByUserId` AS DecisionByUserId,
        du.`FullName` AS DecisionByName,
        p.`CreatedAt` AS CreatedAt
    FROM `vendor_middleman_purchases` p
    INNER JOIN `vendor_middlemen` vm ON vm.`Id` = p.`MiddlemanId`
    LEFT JOIN `Vendors` v ON v.`Id` = vm.`VendorId`
    LEFT JOIN `Users` vu ON vu.`Id` = v.`UserId`
    LEFT JOIN (
        SELECT `vendor_id`, MIN(`vendor_code`) AS `vendor_code`, MIN(`business_name`) AS `business_name`,
               MIN(`owner_name`) AS `owner_name`, MIN(`mobile`) AS `mobile`, MIN(`email`) AS `email`,
               MIN(`business_address`) AS `business_address`, MIN(`district`) AS `district`,
               MIN(`state`) AS `state`, MIN(`pin_code`) AS `pin_code`
        FROM `vendor_profiles` WHERE `vendor_id` IS NOT NULL GROUP BY `vendor_id`
    ) vp ON vp.`vendor_id` = vm.`VendorId`
    LEFT JOIN `Users` du ON du.`Id` = p.`DecisionByUserId`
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
    LIMIT 1;
END$$

-- ----------------------------------------------------------------------------
-- 5. sp_MiddlemanGetIncomingCustomerOrders (return Cancelled on reject)
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_MiddlemanGetIncomingCustomerOrders`$$
CREATE PROCEDURE `sp_MiddlemanGetIncomingCustomerOrders`(
    IN p_middleman_user_id BIGINT,
    IN p_status VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_start_date DATETIME(6),
    IN p_end_date DATETIME(6),
    IN p_search VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_history_only TINYINT(1),
    IN p_page INT,
    IN p_page_size INT
)
BEGIN
    DECLARE v_status VARCHAR(20) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_search VARCHAR(160) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_page INT DEFAULT 1;
    DECLARE v_size INT DEFAULT 20;
    DECLARE v_offset INT DEFAULT 0;

    IF p_page IS NOT NULL AND p_page > 0 THEN SET v_page = p_page; END IF;
    IF p_page_size IS NOT NULL AND p_page_size > 0 THEN SET v_size = LEAST(p_page_size, 100); END IF;
    SET v_offset = (v_page - 1) * v_size;

    IF p_status IS NOT NULL AND TRIM(p_status) <> '' AND LOWER(TRIM(p_status)) <> 'all' THEN
        SET v_status = TRIM(p_status);
    END IF;
    IF p_search IS NOT NULL AND TRIM(p_search) <> '' THEN
        SET v_search = CONCAT('%', LOWER(TRIM(p_search)), '%');
    END IF;

    -- Result Set 1: Filtered counts from existing vp_sales (middleman_id) + middleman_sales (Customer Portal)
    SELECT
        COUNT(*) AS TotalCount,
        COALESCE(SUM(CASE WHEN unified.OrderStatus = 'Pending' THEN 1 ELSE 0 END), 0) AS PendingCount,
        COALESCE(SUM(CASE WHEN unified.OrderStatus = 'Accepted' THEN 1 ELSE 0 END), 0) AS AcceptedCount,
        COALESCE(SUM(CASE WHEN unified.OrderStatus = 'Rejected' THEN 1 ELSE 0 END), 0) AS RejectedCount
    FROM (
        SELECT
            v.`id` AS OrderId,
            COALESCE(NULLIF(TRIM(v.`order_code`), ''), v.`sale_code`) COLLATE utf8mb4_unicode_ci AS OrderCode,
            CAST(v.`sale_date` AS DATETIME(6)) AS OrderDate,
            COALESCE(NULLIF(TRIM(v.`customer_code`), ''), CONCAT('CUST-', LPAD(v.`customer_user_id`, 4, '0'))) COLLATE utf8mb4_unicode_ci AS CustomerCode,
            v.`customer_name` COLLATE utf8mb4_unicode_ci AS CustomerName,
            COALESCE(v.`customer_mobile`, '') COLLATE utf8mb4_unicode_ci AS CustomerMobile,
            COALESCE(si.`product_name`, 'Agricultural Produce') COLLATE utf8mb4_unicode_ci AS ProductName,
            COALESCE(si.`batch_code`, '') COLLATE utf8mb4_unicode_ci AS ProductDescription,
            CASE
                WHEN LOWER(COALESCE(v.`order_status`, '')) IN ('accepted', 'confirmed', 'processing', 'packed', 'shipped', 'delivered', 'completed') THEN 'Accepted'
                WHEN LOWER(COALESCE(v.`order_status`, '')) IN ('rejected', 'cancelled') OR LOWER(COALESCE(v.`otp_status`, '')) = 'rejected' THEN 'Rejected'
                ELSE 'Pending'
            END COLLATE utf8mb4_unicode_ci AS OrderStatus
        FROM `vp_sales` v
        LEFT JOIN (
            SELECT `sale_id`, MIN(`product_name`) AS `product_name`, MIN(`batch_code`) AS `batch_code`
            FROM `vp_sale_items` GROUP BY `sale_id`
        ) si ON si.`sale_id` = v.`id`
        WHERE v.`middleman_id` = p_middleman_user_id
          AND v.`vendor_id` = 0
          AND LOWER(COALESCE(v.`order_status`, '')) <> 'draft'
          AND NOT EXISTS (
              SELECT 1 FROM `middleman_sales` ms
              WHERE ms.`middleman_id` = p_middleman_user_id
                AND LOWER(TRIM(ms.`sale_code`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v.`sale_code`)) COLLATE utf8mb4_unicode_ci
          )
        UNION ALL
        SELECT
            ms.`id` AS OrderId,
            ms.`sale_code` COLLATE utf8mb4_unicode_ci AS OrderCode,
            CAST(ms.`sale_date` AS DATETIME(6)) AS OrderDate,
            ms.`buyer_id` COLLATE utf8mb4_unicode_ci AS CustomerCode,
            ms.`buyer_name` COLLATE utf8mb4_unicode_ci AS CustomerName,
            COALESCE(ms.`buyer_mobile`, '') COLLATE utf8mb4_unicode_ci AS CustomerMobile,
            ms.`crop_name` COLLATE utf8mb4_unicode_ci AS ProductName,
            COALESCE(ms.`variety`, '') COLLATE utf8mb4_unicode_ci AS ProductDescription,
            CASE
                WHEN LOWER(COALESCE(ms.`status`, '')) IN ('accepted', 'confirmed', 'completed')
                  OR LOWER(COALESCE(ms.`otp_status`, '')) IN ('confirmed', 'verified') THEN 'Accepted'
                WHEN LOWER(COALESCE(ms.`status`, '')) IN ('rejected', 'cancelled')
                  OR LOWER(COALESCE(ms.`otp_status`, '')) = 'rejected' THEN 'Rejected'
                ELSE 'Pending'
            END COLLATE utf8mb4_unicode_ci AS OrderStatus
        FROM `middleman_sales` ms
        WHERE ms.`middleman_id` = p_middleman_user_id
          AND LOWER(COALESCE(ms.`buyer_type`, '')) = 'customer'
          AND LOWER(COALESCE(ms.`order_source`, '')) = 'customer portal'
          AND LOWER(COALESCE(ms.`status`, '')) <> 'draft'
    ) unified
    WHERE (p_start_date IS NULL OR unified.OrderDate >= p_start_date)
      AND (p_end_date IS NULL OR unified.OrderDate < p_end_date)
      AND (p_history_only = 0 OR unified.OrderStatus IN ('Accepted', 'Rejected'))
      AND (v_status IS NULL OR LOWER(unified.OrderStatus) = LOWER(v_status))
      AND (
          v_search IS NULL
          OR LOWER(unified.OrderCode) COLLATE utf8mb4_unicode_ci LIKE v_search
          OR LOWER(unified.CustomerName) COLLATE utf8mb4_unicode_ci LIKE v_search
          OR LOWER(unified.CustomerCode) COLLATE utf8mb4_unicode_ci LIKE v_search
          OR LOWER(unified.CustomerMobile) COLLATE utf8mb4_unicode_ci LIKE v_search
          OR LOWER(unified.ProductName) COLLATE utf8mb4_unicode_ci LIKE v_search
          OR LOWER(unified.ProductDescription) COLLATE utf8mb4_unicode_ci LIKE v_search
      );

    -- Result Set 2: Paginated Customer incoming orders
    SELECT * FROM (
        SELECT
            v.`id` AS OrderId,
            COALESCE(NULLIF(TRIM(v.`order_code`), ''), v.`sale_code`) COLLATE utf8mb4_unicode_ci AS OrderCode,
            CAST(v.`sale_date` AS DATETIME(6)) AS OrderDate,
            'Customer' AS OrderSource,
            v.`customer_user_id` AS CustomerId,
            COALESCE(NULLIF(TRIM(v.`customer_code`), ''), NULLIF(TRIM(c.`CustomerCode`), ''), CONCAT('CUST-', LPAD(v.`customer_user_id`, 4, '0'))) COLLATE utf8mb4_unicode_ci AS CustomerCode,
            COALESCE(NULLIF(TRIM(v.`customer_name`), ''), cu.`FullName`, CONCAT('Customer #', v.`customer_user_id`)) COLLATE utf8mb4_unicode_ci AS CustomerName,
            COALESCE(NULLIF(TRIM(v.`customer_mobile`), ''), cu.`Mobile`, '') COLLATE utf8mb4_unicode_ci AS CustomerMobile,
            si.`finished_batch_id` AS ProductId,
            COALESCE(si.`product_name`, 'Agricultural Produce') COLLATE utf8mb4_unicode_ci AS ProductName,
            NULLIF(TRIM(si.`batch_code`), '') COLLATE utf8mb4_unicode_ci AS ProductDescription,
            COALESCE(si.`total_qty`, 0.00) AS Quantity,
            COALESCE(NULLIF(TRIM(si.`unit`), ''), 'Quintal') COLLATE utf8mb4_unicode_ci AS Unit,
            COALESCE(si.`price_per_unit`, 0.00) AS UnitPrice,
            v.`total_amount` AS TotalAmount,
            CASE
                WHEN LOWER(COALESCE(v.`order_status`, '')) IN ('rejected', 'cancelled')
                  OR LOWER(COALESCE(v.`otp_status`, '')) IN ('rejected', 'cancelled') THEN 'Cancelled'
                ELSE v.`payment_status`
            END COLLATE utf8mb4_unicode_ci AS PaymentStatus,
            CASE
                WHEN LOWER(COALESCE(v.`order_status`, '')) IN ('accepted', 'confirmed', 'processing', 'packed', 'shipped', 'delivered', 'completed') THEN 'Accepted'
                WHEN LOWER(COALESCE(v.`order_status`, '')) IN ('rejected', 'cancelled') OR LOWER(COALESCE(v.`otp_status`, '')) = 'rejected' THEN 'Rejected'
                ELSE 'Pending'
            END COLLATE utf8mb4_unicode_ci AS OrderStatus,
            v.`cancel_reason` COLLATE utf8mb4_unicode_ci AS RejectionReason,
            CASE
                WHEN LOWER(COALESCE(v.`order_status`, '')) IN ('accepted', 'confirmed', 'processing', 'packed', 'shipped', 'delivered', 'completed', 'rejected', 'cancelled') THEN v.`updated_at`
                ELSE NULL
            END AS DecisionAt,
            CASE
                WHEN LOWER(COALESCE(v.`order_status`, '')) IN ('accepted', 'confirmed', 'processing', 'packed', 'shipped', 'delivered', 'completed', 'rejected', 'cancelled') THEN v.`middleman_id`
                ELSE NULL
            END AS DecisionByUserId,
            CASE
                WHEN LOWER(COALESCE(v.`order_status`, '')) IN ('accepted', 'confirmed', 'processing', 'packed', 'shipped', 'delivered', 'completed', 'rejected', 'cancelled') THEN mu.`FullName`
                ELSE NULL
            END COLLATE utf8mb4_unicode_ci AS DecisionByName
        FROM `vp_sales` v
        LEFT JOIN (
            SELECT `sale_id`,
                   MIN(`finished_batch_id`) AS `finished_batch_id`,
                   MIN(`product_name`) AS `product_name`,
                   MIN(`batch_code`) AS `batch_code`,
                   SUM(`quantity`) AS `total_qty`,
                   MIN(`unit`) AS `unit`,
                   MIN(`price_per_unit`) AS `price_per_unit`
            FROM `vp_sale_items` GROUP BY `sale_id`
        ) si ON si.`sale_id` = v.`id`
        LEFT JOIN `Users` cu ON cu.`Id` = v.`customer_user_id`
        LEFT JOIN `Customers` c ON c.`UserId` = v.`customer_user_id`
        LEFT JOIN `Users` mu ON mu.`Id` = v.`middleman_id`
        WHERE v.`middleman_id` = p_middleman_user_id
          AND v.`vendor_id` = 0
          AND LOWER(COALESCE(v.`order_status`, '')) <> 'draft'
          AND NOT EXISTS (
              SELECT 1 FROM `middleman_sales` ms
              WHERE ms.`middleman_id` = p_middleman_user_id
                AND LOWER(TRIM(ms.`sale_code`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v.`sale_code`)) COLLATE utf8mb4_unicode_ci
          )
        UNION ALL
        SELECT
            ms.`id` AS OrderId,
            ms.`sale_code` COLLATE utf8mb4_unicode_ci AS OrderCode,
            CAST(ms.`sale_date` AS DATETIME(6)) AS OrderDate,
            'Customer' AS OrderSource,
            COALESCE(c.`UserId`, 0) AS CustomerId,
            ms.`buyer_id` COLLATE utf8mb4_unicode_ci AS CustomerCode,
            ms.`buyer_name` COLLATE utf8mb4_unicode_ci AS CustomerName,
            COALESCE(ms.`buyer_mobile`, '') COLLATE utf8mb4_unicode_ci AS CustomerMobile,
            CAST(NULL AS SIGNED) AS ProductId,
            ms.`crop_name` COLLATE utf8mb4_unicode_ci AS ProductName,
            NULLIF(TRIM(ms.`variety`), '') COLLATE utf8mb4_unicode_ci AS ProductDescription,
            ms.`quantity` AS Quantity,
            ms.`unit` COLLATE utf8mb4_unicode_ci AS Unit,
            ms.`price_per_unit` AS UnitPrice,
            ms.`total_amount` AS TotalAmount,
            CASE
                WHEN LOWER(COALESCE(ms.`status`, '')) IN ('rejected', 'cancelled')
                  OR LOWER(COALESCE(ms.`otp_status`, '')) IN ('rejected', 'cancelled') THEN 'Cancelled'
                ELSE 'Unpaid'
            END COLLATE utf8mb4_unicode_ci AS PaymentStatus,
            CASE
                WHEN LOWER(COALESCE(ms.`status`, '')) IN ('accepted', 'confirmed', 'completed')
                  OR LOWER(COALESCE(ms.`otp_status`, '')) IN ('confirmed', 'verified') THEN 'Accepted'
                WHEN LOWER(COALESCE(ms.`status`, '')) IN ('rejected', 'cancelled')
                  OR LOWER(COALESCE(ms.`otp_status`, '')) = 'rejected' THEN 'Rejected'
                ELSE 'Pending'
            END COLLATE utf8mb4_unicode_ci AS OrderStatus,
            ms.`rejection_reason` COLLATE utf8mb4_unicode_ci AS RejectionReason,
            ms.`decision_at` AS DecisionAt,
            ms.`decision_by_user_id` AS DecisionByUserId,
            du.`FullName` COLLATE utf8mb4_unicode_ci AS DecisionByName
        FROM `middleman_sales` ms
        LEFT JOIN `Customers` c ON LOWER(TRIM(c.`CustomerCode`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(ms.`buyer_id`)) COLLATE utf8mb4_unicode_ci
        LEFT JOIN `Users` du ON du.`Id` = ms.`decision_by_user_id`
        WHERE ms.`middleman_id` = p_middleman_user_id
          AND LOWER(COALESCE(ms.`buyer_type`, '')) = 'customer'
          AND LOWER(COALESCE(ms.`order_source`, '')) = 'customer portal'
          AND LOWER(COALESCE(ms.`status`, '')) <> 'draft'
    ) unified
    WHERE (p_start_date IS NULL OR unified.OrderDate >= p_start_date)
      AND (p_end_date IS NULL OR unified.OrderDate < p_end_date)
      AND (p_history_only = 0 OR unified.OrderStatus IN ('Accepted', 'Rejected'))
      AND (v_status IS NULL OR LOWER(unified.OrderStatus) = LOWER(v_status))
      AND (
          v_search IS NULL
          OR LOWER(unified.OrderCode) COLLATE utf8mb4_unicode_ci LIKE v_search
          OR LOWER(unified.CustomerName) COLLATE utf8mb4_unicode_ci LIKE v_search
          OR LOWER(unified.CustomerCode) COLLATE utf8mb4_unicode_ci LIKE v_search
          OR LOWER(unified.CustomerMobile) COLLATE utf8mb4_unicode_ci LIKE v_search
          OR LOWER(unified.ProductName) COLLATE utf8mb4_unicode_ci LIKE v_search
          OR LOWER(COALESCE(unified.ProductDescription, '')) COLLATE utf8mb4_unicode_ci LIKE v_search
      )
    ORDER BY unified.OrderDate DESC, unified.OrderId DESC
    LIMIT v_size OFFSET v_offset;
END$$

-- ----------------------------------------------------------------------------
-- 6. sp_MiddlemanGetIncomingCustomerOrderById
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_MiddlemanGetIncomingCustomerOrderById`$$
CREATE PROCEDURE `sp_MiddlemanGetIncomingCustomerOrderById`(
    IN p_middleman_user_id BIGINT,
    IN p_order_identifier VARCHAR(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
)
BEGIN
    DECLARE v_clean_id VARCHAR(64) COLLATE utf8mb4_unicode_ci DEFAULT TRIM(COALESCE(p_order_identifier, ''));

    SELECT * FROM (
        SELECT
            v.`id` AS OrderId,
            COALESCE(NULLIF(TRIM(v.`order_code`), ''), v.`sale_code`) COLLATE utf8mb4_unicode_ci AS OrderCode,
            CAST(v.`sale_date` AS DATETIME(6)) AS OrderDate,
            'Customer' AS OrderSource,
            v.`customer_user_id` AS CustomerId,
            COALESCE(NULLIF(TRIM(v.`customer_code`), ''), NULLIF(TRIM(c.`CustomerCode`), ''), CONCAT('CUST-', LPAD(v.`customer_user_id`, 4, '0'))) COLLATE utf8mb4_unicode_ci AS CustomerCode,
            COALESCE(NULLIF(TRIM(v.`customer_name`), ''), cu.`FullName`, CONCAT('Customer #', v.`customer_user_id`)) COLLATE utf8mb4_unicode_ci AS CustomerName,
            COALESCE(NULLIF(TRIM(v.`customer_mobile`), ''), cu.`Mobile`, '') COLLATE utf8mb4_unicode_ci AS CustomerMobile,
            COALESCE(NULLIF(TRIM(v.`customer_email`), ''), cu.`Email`, '') COLLATE utf8mb4_unicode_ci AS CustomerEmail,
            si.`finished_batch_id` AS ProductId,
            COALESCE(si.`product_name`, 'Agricultural Produce') COLLATE utf8mb4_unicode_ci AS ProductName,
            NULLIF(TRIM(si.`batch_code`), '') COLLATE utf8mb4_unicode_ci AS ProductDescription,
            COALESCE(si.`total_qty`, 0.00) AS Quantity,
            COALESCE(NULLIF(TRIM(si.`unit`), ''), 'Quintal') COLLATE utf8mb4_unicode_ci AS Unit,
            COALESCE(si.`price_per_unit`, 0.00) AS UnitPrice,
            v.`total_amount` AS TotalAmount,
            COALESCE(NULLIF(TRIM(v.`delivery_address`), ''),
                     NULLIF(TRIM(CONCAT_WS(', ', NULLIF(TRIM(cp.`address`), ''), NULLIF(TRIM(cp.`district`), ''), NULLIF(TRIM(cp.`state`), ''), NULLIF(TRIM(cp.`pin_code`), ''))), '')) COLLATE utf8mb4_unicode_ci AS DeliveryAddress,
            v.`payment_terms` COLLATE utf8mb4_unicode_ci AS PaymentMethod,
            CASE
                WHEN LOWER(COALESCE(v.`order_status`, '')) IN ('rejected', 'cancelled')
                  OR LOWER(COALESCE(v.`otp_status`, '')) IN ('rejected', 'cancelled') THEN 'Cancelled'
                ELSE v.`payment_status`
            END COLLATE utf8mb4_unicode_ci AS PaymentStatus,
            CASE
                WHEN LOWER(COALESCE(v.`order_status`, '')) IN ('accepted', 'confirmed', 'processing', 'packed', 'shipped', 'delivered', 'completed') THEN 'Accepted'
                WHEN LOWER(COALESCE(v.`order_status`, '')) IN ('rejected', 'cancelled') OR LOWER(COALESCE(v.`otp_status`, '')) = 'rejected' THEN 'Rejected'
                ELSE 'Pending'
            END COLLATE utf8mb4_unicode_ci AS OrderStatus,
            v.`notes` COLLATE utf8mb4_unicode_ci AS OrderNotes,
            CAST(NULL AS CHAR) COLLATE utf8mb4_unicode_ci AS SupportingDocuments,
            v.`cancel_reason` COLLATE utf8mb4_unicode_ci AS RejectionReason,
            CASE
                WHEN LOWER(COALESCE(v.`order_status`, '')) IN ('accepted', 'confirmed', 'processing', 'packed', 'shipped', 'delivered', 'completed', 'rejected', 'cancelled') THEN v.`updated_at`
                ELSE NULL
            END AS DecisionAt,
            CASE
                WHEN LOWER(COALESCE(v.`order_status`, '')) IN ('accepted', 'confirmed', 'processing', 'packed', 'shipped', 'delivered', 'completed', 'rejected', 'cancelled') THEN v.`middleman_id`
                ELSE NULL
            END AS DecisionByUserId,
            CASE
                WHEN LOWER(COALESCE(v.`order_status`, '')) IN ('accepted', 'confirmed', 'processing', 'packed', 'shipped', 'delivered', 'completed', 'rejected', 'cancelled') THEN mu.`FullName`
                ELSE NULL
            END COLLATE utf8mb4_unicode_ci AS DecisionByName,
            v.`created_at` AS CreatedAt
        FROM `vp_sales` v
        LEFT JOIN (
            SELECT `sale_id`,
                   MIN(`finished_batch_id`) AS `finished_batch_id`,
                   MIN(`product_name`) AS `product_name`,
                   MIN(`batch_code`) AS `batch_code`,
                   SUM(`quantity`) AS `total_qty`,
                   MIN(`unit`) AS `unit`,
                   MIN(`price_per_unit`) AS `price_per_unit`
            FROM `vp_sale_items` GROUP BY `sale_id`
        ) si ON si.`sale_id` = v.`id`
        LEFT JOIN `Users` cu ON cu.`Id` = v.`customer_user_id`
        LEFT JOIN `Customers` c ON c.`UserId` = v.`customer_user_id`
        LEFT JOIN `customer_profiles` cp ON cp.`user_id` = v.`customer_user_id`
        LEFT JOIN `Users` mu ON mu.`Id` = v.`middleman_id`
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
        UNION ALL
        SELECT
            ms.`id` AS OrderId,
            ms.`sale_code` COLLATE utf8mb4_unicode_ci AS OrderCode,
            CAST(ms.`sale_date` AS DATETIME(6)) AS OrderDate,
            'Customer' AS OrderSource,
            COALESCE(c.`UserId`, 0) AS CustomerId,
            ms.`buyer_id` COLLATE utf8mb4_unicode_ci AS CustomerCode,
            ms.`buyer_name` COLLATE utf8mb4_unicode_ci AS CustomerName,
            COALESCE(ms.`buyer_mobile`, '') COLLATE utf8mb4_unicode_ci AS CustomerMobile,
            COALESCE(cu.`Email`, '') COLLATE utf8mb4_unicode_ci AS CustomerEmail,
            CAST(NULL AS SIGNED) AS ProductId,
            ms.`crop_name` COLLATE utf8mb4_unicode_ci AS ProductName,
            NULLIF(TRIM(ms.`variety`), '') COLLATE utf8mb4_unicode_ci AS ProductDescription,
            ms.`quantity` AS Quantity,
            ms.`unit` COLLATE utf8mb4_unicode_ci AS Unit,
            ms.`price_per_unit` AS UnitPrice,
            ms.`total_amount` AS TotalAmount,
            ms.`delivery_address` COLLATE utf8mb4_unicode_ci AS DeliveryAddress,
            CAST(NULL AS CHAR) COLLATE utf8mb4_unicode_ci AS PaymentMethod,
            CASE
                WHEN LOWER(COALESCE(ms.`status`, '')) IN ('rejected', 'cancelled')
                  OR LOWER(COALESCE(ms.`otp_status`, '')) IN ('rejected', 'cancelled') THEN 'Cancelled'
                ELSE 'Unpaid'
            END COLLATE utf8mb4_unicode_ci AS PaymentStatus,
            CASE
                WHEN LOWER(COALESCE(ms.`status`, '')) IN ('accepted', 'confirmed', 'completed')
                  OR LOWER(COALESCE(ms.`otp_status`, '')) IN ('confirmed', 'verified') THEN 'Accepted'
                WHEN LOWER(COALESCE(ms.`status`, '')) IN ('rejected', 'cancelled')
                  OR LOWER(COALESCE(ms.`otp_status`, '')) = 'rejected' THEN 'Rejected'
                ELSE 'Pending'
            END COLLATE utf8mb4_unicode_ci AS OrderStatus,
            ms.`notes` COLLATE utf8mb4_unicode_ci AS OrderNotes,
            CAST(NULL AS CHAR) COLLATE utf8mb4_unicode_ci AS SupportingDocuments,
            ms.`rejection_reason` COLLATE utf8mb4_unicode_ci AS RejectionReason,
            ms.`decision_at` AS DecisionAt,
            ms.`decision_by_user_id` AS DecisionByUserId,
            du.`FullName` COLLATE utf8mb4_unicode_ci AS DecisionByName,
            ms.`created_at` AS CreatedAt
        FROM `middleman_sales` ms
        LEFT JOIN `Customers` c ON LOWER(TRIM(c.`CustomerCode`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(ms.`buyer_id`)) COLLATE utf8mb4_unicode_ci
        LEFT JOIN `Users` cu ON cu.`Id` = c.`UserId`
        LEFT JOIN `Users` du ON du.`Id` = ms.`decision_by_user_id`
        WHERE ms.`middleman_id` = p_middleman_user_id
          AND LOWER(COALESCE(ms.`buyer_type`, '')) = 'customer'
          AND LOWER(COALESCE(ms.`order_source`, '')) = 'customer portal'
          AND LOWER(COALESCE(ms.`status`, '')) <> 'draft'
          AND (
              (v_clean_id REGEXP '^[0-9]+$' AND ms.`id` = CAST(v_clean_id AS UNSIGNED))
              OR LOWER(TRIM(ms.`sale_code`)) COLLATE utf8mb4_unicode_ci = LOWER(v_clean_id) COLLATE utf8mb4_unicode_ci
          )
    ) unified
    LIMIT 1;
END$$

DELIMITER ;
