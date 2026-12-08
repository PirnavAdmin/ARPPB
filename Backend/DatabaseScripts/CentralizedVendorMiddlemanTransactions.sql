-- ============================================================================
-- ARPPB - Centralized Inter-Portal Transaction Management (Vendor & Middleman)
-- Strict Scope: Vendor Portal & Middleman Portal ONLY.
-- Additive, idempotent deployment script.
-- ============================================================================

-- 1. Centralized Vendor <-> Middleman Transaction Registry
CREATE TABLE IF NOT EXISTS `vm_centralized_transactions` (
    `id` BIGINT NOT NULL AUTO_INCREMENT,
    `transaction_id` VARCHAR(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL,
    `source_type` VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL DEFAULT 'VendorPurchase',
    `order_reference` VARCHAR(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NULL,
    `sender_role` VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL,
    `sender_user_id` BIGINT NULL,
    `sender_entity_id` BIGINT NULL,
    `sender_name` VARCHAR(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL,
    `sender_code` VARCHAR(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NULL,
    `sender_mobile` VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NULL,
    `receiver_role` VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL,
    `receiver_user_id` BIGINT NULL,
    `receiver_entity_id` BIGINT NULL,
    `receiver_name` VARCHAR(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL,
    `receiver_code` VARCHAR(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NULL,
    `receiver_mobile` VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NULL,
    `product_name` VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL,
    `variety` VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL DEFAULT 'Standard',
    `quantity` DECIMAL(12,2) NOT NULL,
    `unit` VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL DEFAULT 'Quintal',
    `unit_price` DECIMAL(12,2) NOT NULL,
    `total_amount` DECIMAL(14,2) NOT NULL,
    `paid_amount` DECIMAL(14,2) NOT NULL DEFAULT 0.00,
    `outstanding_amount` DECIMAL(14,2) NOT NULL DEFAULT 0.00,
    `transaction_status` VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL DEFAULT 'Pending',
    `payment_status` VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL DEFAULT 'Pending',
    `otp_status` VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NULL DEFAULT 'Pending',
    `rejection_reason` VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NULL,
    `transaction_date` DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
    `decision_at` DATETIME(6) NULL,
    `created_at` DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
    `updated_at` DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6) ON UPDATE CURRENT_TIMESTAMP(6),
    PRIMARY KEY (`id`),
    UNIQUE KEY `ux_vm_central_txn_id` (`transaction_id`),
    KEY `ix_vm_central_sender` (`sender_role`, `sender_user_id`, `sender_entity_id`, `transaction_date`),
    KEY `ix_vm_central_receiver` (`receiver_role`, `receiver_user_id`, `receiver_entity_id`, `transaction_date`),
    KEY `ix_vm_central_status` (`transaction_status`, `payment_status`, `transaction_date`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- 2. Additive columns on vendor_middleman_purchases for synchronized OrderStatus
DELIMITER $$
DROP PROCEDURE IF EXISTS `sp_EnsureVMCentralizedColumns`$$
CREATE PROCEDURE `sp_EnsureVMCentralizedColumns`()
BEGIN
    IF NOT EXISTS (
        SELECT 1 FROM information_schema.COLUMNS
        WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'vendor_middleman_purchases' AND COLUMN_NAME = 'OrderStatus'
    ) THEN
        ALTER TABLE `vendor_middleman_purchases`
            ADD COLUMN `OrderStatus` VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL DEFAULT 'Pending' AFTER `PaymentStatus`;
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM information_schema.COLUMNS
        WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'vendor_middleman_purchases' AND COLUMN_NAME = 'RejectionReason'
    ) THEN
        ALTER TABLE `vendor_middleman_purchases`
            ADD COLUMN `RejectionReason` VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NULL AFTER `OrderStatus`;
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM information_schema.COLUMNS
        WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'vendor_middleman_purchases' AND COLUMN_NAME = 'DecisionAt'
    ) THEN
        ALTER TABLE `vendor_middleman_purchases`
            ADD COLUMN `DecisionAt` DATETIME(6) NULL AFTER `RejectionReason`;
    END IF;
END$$
CALL `sp_EnsureVMCentralizedColumns`()$$
DROP PROCEDURE IF EXISTS `sp_EnsureVMCentralizedColumns`$$

-- ============================================================================
-- 3. Upsert Centralized Transaction Record
-- ============================================================================
DROP PROCEDURE IF EXISTS `sp_VM_UpsertCentralizedTransaction`$$
CREATE PROCEDURE `sp_VM_UpsertCentralizedTransaction`(
    IN p_transaction_id VARCHAR(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_source_type VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_order_reference VARCHAR(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_sender_role VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_sender_user_id BIGINT,
    IN p_sender_entity_id BIGINT,
    IN p_sender_name VARCHAR(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_sender_code VARCHAR(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_sender_mobile VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_receiver_role VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_receiver_user_id BIGINT,
    IN p_receiver_entity_id BIGINT,
    IN p_receiver_name VARCHAR(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_receiver_code VARCHAR(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_receiver_mobile VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_product_name VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_variety VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_quantity DECIMAL(12,2),
    IN p_unit VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_unit_price DECIMAL(12,2),
    IN p_total_amount DECIMAL(14,2),
    IN p_paid_amount DECIMAL(14,2),
    IN p_outstanding_amount DECIMAL(14,2),
    IN p_transaction_status VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_payment_status VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_otp_status VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_rejection_reason VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_transaction_date DATETIME(6),
    IN p_decision_at DATETIME(6)
)
BEGIN
    DECLARE v_clean_txn VARCHAR(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT TRIM(COALESCE(p_transaction_id, ''));
    DECLARE v_norm_pay VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    IF v_clean_txn = '' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '400|TransactionId is required.';
    END IF;

    SET v_norm_pay = CASE
        WHEN LOWER(COALESCE(p_payment_status, '')) = 'cancelled' THEN 'Cancelled'
        WHEN COALESCE(p_outstanding_amount, 0) <= 0.001 AND COALESCE(p_total_amount, 0) > 0 THEN 'Paid'
        WHEN COALESCE(p_paid_amount, 0) > 0 THEN 'Partially Paid'
        WHEN LOWER(COALESCE(p_payment_status, '')) IN ('partial', 'partially paid') THEN 'Partially Paid'
        WHEN LOWER(COALESCE(p_payment_status, '')) = 'paid' THEN 'Paid'
        ELSE 'Pending'
    END;

    INSERT INTO `vm_centralized_transactions` (
        `transaction_id`, `source_type`, `order_reference`,
        `sender_role`, `sender_user_id`, `sender_entity_id`, `sender_name`, `sender_code`, `sender_mobile`,
        `receiver_role`, `receiver_user_id`, `receiver_entity_id`, `receiver_name`, `receiver_code`, `receiver_mobile`,
        `product_name`, `variety`, `quantity`, `unit`, `unit_price`,
        `total_amount`, `paid_amount`, `outstanding_amount`,
        `transaction_status`, `payment_status`, `otp_status`, `rejection_reason`,
        `transaction_date`, `decision_at`, `created_at`, `updated_at`
    ) VALUES (
        v_clean_txn,
        COALESCE(NULLIF(TRIM(p_source_type), ''), 'VendorPurchase'),
        NULLIF(TRIM(COALESCE(p_order_reference, '')), ''),
        COALESCE(NULLIF(TRIM(p_sender_role), ''), 'Vendor'),
        p_sender_user_id,
        p_sender_entity_id,
        COALESCE(NULLIF(TRIM(p_sender_name), ''), 'Partner'),
        NULLIF(TRIM(COALESCE(p_sender_code, '')), ''),
        NULLIF(TRIM(COALESCE(p_sender_mobile, '')), ''),
        COALESCE(NULLIF(TRIM(p_receiver_role), ''), 'Middleman'),
        p_receiver_user_id,
        p_receiver_entity_id,
        COALESCE(NULLIF(TRIM(p_receiver_name), ''), 'Partner'),
        NULLIF(TRIM(COALESCE(p_receiver_code, '')), ''),
        NULLIF(TRIM(COALESCE(p_receiver_mobile, '')), ''),
        COALESCE(NULLIF(TRIM(p_product_name), ''), 'Commodity'),
        COALESCE(NULLIF(TRIM(p_variety), ''), 'Standard'),
        COALESCE(p_quantity, 0),
        COALESCE(NULLIF(TRIM(p_unit), ''), 'Quintal'),
        COALESCE(p_unit_price, 0),
        COALESCE(p_total_amount, 0),
        COALESCE(p_paid_amount, 0),
        COALESCE(p_outstanding_amount, 0),
        COALESCE(NULLIF(TRIM(p_transaction_status), ''), 'Pending'),
        v_norm_pay,
        COALESCE(NULLIF(TRIM(p_otp_status), ''), 'Pending'),
        NULLIF(TRIM(COALESCE(p_rejection_reason, '')), ''),
        COALESCE(p_transaction_date, UTC_TIMESTAMP(6)),
        p_decision_at,
        UTC_TIMESTAMP(6),
        UTC_TIMESTAMP(6)
    )
    ON DUPLICATE KEY UPDATE
        `order_reference` = COALESCE(VALUES(`order_reference`), `order_reference`),
        `sender_user_id` = COALESCE(VALUES(`sender_user_id`), `sender_user_id`),
        `sender_entity_id` = COALESCE(VALUES(`sender_entity_id`), `sender_entity_id`),
        `sender_name` = COALESCE(NULLIF(VALUES(`sender_name`), 'Partner'), `sender_name`),
        `sender_code` = COALESCE(VALUES(`sender_code`), `sender_code`),
        `sender_mobile` = COALESCE(VALUES(`sender_mobile`), `sender_mobile`),
        `receiver_user_id` = COALESCE(VALUES(`receiver_user_id`), `receiver_user_id`),
        `receiver_entity_id` = COALESCE(VALUES(`receiver_entity_id`), `receiver_entity_id`),
        `receiver_name` = COALESCE(NULLIF(VALUES(`receiver_name`), 'Partner'), `receiver_name`),
        `receiver_code` = COALESCE(VALUES(`receiver_code`), `receiver_code`),
        `receiver_mobile` = COALESCE(VALUES(`receiver_mobile`), `receiver_mobile`),
        `paid_amount` = VALUES(`paid_amount`),
        `outstanding_amount` = VALUES(`outstanding_amount`),
        `transaction_status` = VALUES(`transaction_status`),
        `payment_status` = VALUES(`payment_status`),
        `otp_status` = COALESCE(VALUES(`otp_status`), `otp_status`),
        `rejection_reason` = COALESCE(VALUES(`rejection_reason`), `rejection_reason`),
        `decision_at` = COALESCE(VALUES(`decision_at`), `decision_at`),
        `updated_at` = UTC_TIMESTAMP(6);
END$$

-- ============================================================================
-- 4. Backfill Existing Vendor <-> Middleman Transactions Idempotently
-- ============================================================================
DROP PROCEDURE IF EXISTS `sp_VM_BackfillCentralizedTransactions`$$
CREATE PROCEDURE `sp_VM_BackfillCentralizedTransactions`()
BEGIN
    -- Backfill from vendor_middleman_purchases
    INSERT IGNORE INTO `vm_centralized_transactions` (
        `transaction_id`, `source_type`, `order_reference`,
        `sender_role`, `sender_user_id`, `sender_entity_id`, `sender_name`, `sender_code`, `sender_mobile`,
        `receiver_role`, `receiver_user_id`, `receiver_entity_id`, `receiver_name`, `receiver_code`, `receiver_mobile`,
        `product_name`, `variety`, `quantity`, `unit`, `unit_price`,
        `total_amount`, `paid_amount`, `outstanding_amount`,
        `transaction_status`, `payment_status`, `otp_status`, `rejection_reason`,
        `transaction_date`, `decision_at`, `created_at`, `updated_at`
    )
    SELECT
        p.`PurchaseCode`,
        CASE WHEN mvs.`id` IS NOT NULL THEN 'MiddlemanSale' ELSE 'VendorPurchase' END,
        COALESCE(NULLIF(TRIM(p.`BillNumber`), ''), p.`PurchaseCode`),
        CASE WHEN mvs.`id` IS NOT NULL THEN 'Middleman' ELSE 'Vendor' END,
        CASE WHEN mvs.`id` IS NOT NULL THEN mvs.`middleman_id` ELSE v.`UserId` END,
        CASE WHEN mvs.`id` IS NOT NULL THEN mvs.`middleman_id` ELSE v.`Id` END,
        CASE WHEN mvs.`id` IS NOT NULL THEN COALESCE(NULLIF(TRIM(vm.`BusinessName`), ''), vm.`FullName`)
             ELSE COALESCE(NULLIF(TRIM(vp.`BusinessName`), ''), u_v.`FullName`, CONCAT('Vendor #', v.`Id`)) END,
        CASE WHEN mvs.`id` IS NOT NULL THEN COALESCE(mp.`MiddlemanPortalId`, vm.`MiddlemanCode`)
             ELSE COALESCE(v.`VendorCode`, vp.`VendorCode`) END,
        CASE WHEN mvs.`id` IS NOT NULL THEN vm.`MobileNumber` ELSE COALESCE(vp.`Mobile`, u_v.`Mobile`) END,
        CASE WHEN mvs.`id` IS NOT NULL THEN 'Vendor' ELSE 'Middleman' END,
        CASE WHEN mvs.`id` IS NOT NULL THEN v.`UserId` ELSE COALESCE(u_m.`Id`, mp.`UserId`, mm.`UserId`) END,
        CASE WHEN mvs.`id` IS NOT NULL THEN v.`Id` ELSE vm.`Id` END,
        CASE WHEN mvs.`id` IS NOT NULL THEN COALESCE(NULLIF(TRIM(vp.`BusinessName`), ''), u_v.`FullName`, CONCAT('Vendor #', v.`Id`))
             ELSE COALESCE(NULLIF(TRIM(vm.`BusinessName`), ''), vm.`FullName`) END,
        CASE WHEN mvs.`id` IS NOT NULL THEN COALESCE(v.`VendorCode`, vp.`VendorCode`)
             ELSE COALESCE(mp.`MiddlemanPortalId`, vm.`MiddlemanCode`) END,
        CASE WHEN mvs.`id` IS NOT NULL THEN COALESCE(vp.`Mobile`, u_v.`Mobile`) ELSE vm.`MobileNumber` END,
        p.`CropName`,
        COALESCE(NULLIF(TRIM(p.`CropVariety`), ''), 'Standard'),
        p.`Quantity`,
        COALESCE(NULLIF(TRIM(p.`Unit`), ''), 'Quintal'),
        p.`RatePerUnit`,
        p.`TotalAmount`,
        GREATEST(0, p.`TotalAmount` - p.`DueAmount`),
        GREATEST(0, p.`DueAmount`),
        COALESCE(d.`order_status`, NULLIF(TRIM(p.`OrderStatus`), ''),
                 CASE WHEN mvs.`id` IS NOT NULL AND LOWER(COALESCE(mvs.`otp_status`, '')) IN ('verified', 'confirmed') THEN 'Accepted'
                      WHEN LOWER(COALESCE(p.`PaymentStatus`, '')) = 'cancelled' THEN 'Rejected'
                      ELSE 'Pending' END),
        CASE WHEN LOWER(COALESCE(p.`PaymentStatus`, '')) = 'cancelled' THEN 'Cancelled'
             WHEN p.`DueAmount` <= 0.001 AND p.`TotalAmount` > 0 THEN 'Paid'
             WHEN (p.`TotalAmount` - p.`DueAmount`) > 0 THEN 'Partially Paid'
             ELSE 'Pending' END,
        COALESCE(o.`otp_status`, mvs.`otp_status`, 'Pending'),
        COALESCE(d.`rejection_reason`, p.`RejectionReason`),
        p.`PurchaseDate`,
        COALESCE(d.`decision_at`, p.`DecisionAt`),
        p.`CreatedAt`,
        UTC_TIMESTAMP(6)
    FROM `vendor_middleman_purchases` p
    INNER JOIN `vendor_middlemen` vm ON vm.`Id` = p.`MiddlemanId`
    INNER JOIN `Vendors` v ON v.`Id` = vm.`VendorId`
    LEFT JOIN `Users` u_v ON u_v.`Id` = v.`UserId`
    LEFT JOIN `VendorProfiles` vp ON vp.`VendorId` = v.`Id`
    LEFT JOIN `middleman_incoming_order_decisions` d ON d.`order_source` = 'Vendor' AND d.`source_order_id` = p.`Id`
    LEFT JOIN `middleman_vendor_sales` mvs ON LOWER(TRIM(mvs.`sale_id`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(p.`PurchaseCode`)) COLLATE utf8mb4_unicode_ci
    LEFT JOIN `MiddlemanProfiles` mp ON RIGHT(REGEXP_REPLACE(COALESCE(mp.`Mobile`, ''), '[^0-9]', ''), 10) = RIGHT(REGEXP_REPLACE(COALESCE(vm.`MobileNumber`, ''), '[^0-9]', ''), 10)
    LEFT JOIN `Middleman` mm ON LOWER(TRIM(COALESCE(mm.`MiddlemanPortalId`, ''))) = LOWER(TRIM(COALESCE(vm.`MiddlemanCode`, '')))
    LEFT JOIN `Users` u_m ON RIGHT(REGEXP_REPLACE(COALESCE(u_m.`Mobile`, ''), '[^0-9]', ''), 10) = RIGHT(REGEXP_REPLACE(COALESCE(vm.`MobileNumber`, ''), '[^0-9]', ''), 10)
                          AND u_m.`Role` = 2
    LEFT JOIN `vp_otp_confirmations` o ON o.`vendor_id` = v.`Id` AND LOWER(TRIM(o.`transaction_code`)) = LOWER(TRIM(p.`PurchaseCode`))
    WHERE LOWER(COALESCE(p.`PaymentStatus`, '')) <> 'draft';
END$$

-- ============================================================================
-- 5. Unified Query for Vendor & Middleman Portals
-- ============================================================================
DROP PROCEDURE IF EXISTS `sp_VM_GetTransactions`$$
CREATE PROCEDURE `sp_VM_GetTransactions`(
    IN p_portal_role VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_user_id BIGINT,
    IN p_direction VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_search VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_transaction_status VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_payment_status VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_sender_role VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_receiver_role VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_product VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_from_date DATETIME(6),
    IN p_to_date DATETIME(6),
    IN p_page INT,
    IN p_page_size INT
)
BEGIN
    DECLARE v_role VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT TRIM(COALESCE(p_portal_role, ''));
    DECLARE v_vendor_id BIGINT DEFAULT 0;
    DECLARE v_vendor_user_id BIGINT DEFAULT 0;
    DECLARE v_mob VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_dir VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT LOWER(TRIM(COALESCE(p_direction, 'all')));
    DECLARE v_txn_st VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT LOWER(TRIM(COALESCE(p_transaction_status, 'all')));
    DECLARE v_pay_st VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT LOWER(TRIM(COALESCE(p_payment_status, 'all')));
    DECLARE v_snd_role VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT LOWER(TRIM(COALESCE(p_sender_role, 'all')));
    DECLARE v_rcv_role VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT LOWER(TRIM(COALESCE(p_receiver_role, 'all')));
    DECLARE v_prod VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT LOWER(TRIM(COALESCE(p_product, '')));
    DECLARE v_search VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT LOWER(TRIM(COALESCE(p_search, '')));
    DECLARE v_offset INT DEFAULT 0;

    IF p_page IS NULL OR p_page < 1 THEN SET p_page = 1; END IF;
    IF p_page_size IS NULL OR p_page_size < 1 THEN SET p_page_size = 50; END IF;
    IF p_page_size > 500 THEN SET p_page_size = 500; END IF;
    SET v_offset = (p_page - 1) * p_page_size;

    CALL `sp_VM_BackfillCentralizedTransactions`();

    IF LOWER(v_role) = 'vendor' THEN
        SELECT `Id`, `UserId` INTO v_vendor_id, v_vendor_user_id
          FROM `Vendors` WHERE `Id` = p_user_id OR `UserId` = p_user_id LIMIT 1;
        IF v_vendor_user_id IS NULL OR v_vendor_user_id = 0 THEN
            SET v_vendor_user_id = p_user_id;
        END IF;
        SELECT RIGHT(REGEXP_REPLACE(COALESCE(`Mobile`, ''), '[^0-9]', ''), 10)
          INTO v_mob FROM `Users` WHERE `Id` = v_vendor_user_id LIMIT 1;
    ELSE
        SELECT RIGHT(REGEXP_REPLACE(COALESCE(`Mobile`, ''), '[^0-9]', ''), 10)
          INTO v_mob FROM `Users` WHERE `Id` = p_user_id LIMIT 1;
    END IF;

    DROP TEMPORARY TABLE IF EXISTS tmp_vm_scoped;
    CREATE TEMPORARY TABLE tmp_vm_scoped ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci AS
    SELECT
        t.*,
        CASE
            WHEN LOWER(v_role) = 'vendor' AND LOWER(t.`sender_role`) = 'vendor' THEN 'Outgoing'
            WHEN LOWER(v_role) = 'vendor' AND LOWER(t.`receiver_role`) = 'vendor' THEN 'Incoming'
            WHEN LOWER(v_role) = 'middleman' AND LOWER(t.`sender_role`) = 'middleman' THEN 'Outgoing'
            ELSE 'Incoming'
        END AS `direction`
    FROM `vm_centralized_transactions` t
    WHERE (
        (LOWER(v_role) = 'vendor' AND (
            (LOWER(t.`sender_role`) = 'vendor' AND (t.`sender_entity_id` = v_vendor_id OR t.`sender_user_id` = v_vendor_user_id OR (v_mob <> '' AND RIGHT(REGEXP_REPLACE(COALESCE(t.`sender_mobile`, ''), '[^0-9]', ''), 10) = v_mob)))
            OR (LOWER(t.`receiver_role`) = 'vendor' AND (t.`receiver_entity_id` = v_vendor_id OR t.`receiver_user_id` = v_vendor_user_id OR (v_mob <> '' AND RIGHT(REGEXP_REPLACE(COALESCE(t.`receiver_mobile`, ''), '[^0-9]', ''), 10) = v_mob)))
        ))
        OR
        (LOWER(v_role) = 'middleman' AND (
            (LOWER(t.`sender_role`) = 'middleman' AND (t.`sender_user_id` = p_user_id OR t.`sender_entity_id` = p_user_id OR (v_mob <> '' AND RIGHT(REGEXP_REPLACE(COALESCE(t.`sender_mobile`, ''), '[^0-9]', ''), 10) = v_mob)))
            OR (LOWER(t.`receiver_role`) = 'middleman' AND (t.`receiver_user_id` = p_user_id OR (v_mob <> '' AND RIGHT(REGEXP_REPLACE(COALESCE(t.`receiver_mobile`, ''), '[^0-9]', ''), 10) = v_mob)))
        ))
    );

    -- Summary Result Set
    SELECT
        COUNT(*) AS TotalCount,
        SUM(CASE WHEN `transaction_status` = 'Pending' THEN 1 ELSE 0 END) AS PendingCount,
        SUM(CASE WHEN `transaction_status` = 'Accepted' THEN 1 ELSE 0 END) AS AcceptedCount,
        SUM(CASE WHEN `transaction_status` = 'Rejected' THEN 1 ELSE 0 END) AS RejectedCount,
        SUM(CASE WHEN `direction` = 'Incoming' THEN 1 ELSE 0 END) AS IncomingCount,
        SUM(CASE WHEN `direction` = 'Outgoing' THEN 1 ELSE 0 END) AS OutgoingCount,
        COALESCE(SUM(CASE WHEN `transaction_status` <> 'Rejected' AND `transaction_status` <> 'Cancelled' THEN `total_amount` ELSE 0 END), 0) AS TotalVolume,
        COALESCE(SUM(CASE WHEN `transaction_status` <> 'Rejected' AND `transaction_status` <> 'Cancelled' THEN `paid_amount` ELSE 0 END), 0) AS TotalPaid,
        COALESCE(SUM(CASE WHEN `transaction_status` <> 'Rejected' AND `transaction_status` <> 'Cancelled' THEN `outstanding_amount` ELSE 0 END), 0) AS TotalOutstanding
    FROM tmp_vm_scoped;

    -- Filtered Items Result Set
    SELECT
        `id` AS Id,
        `transaction_id` AS TransactionId,
        `source_type` AS SourceType,
        `order_reference` AS OrderReference,
        `direction` AS Direction,
        `sender_role` AS SenderRole,
        `sender_user_id` AS SenderUserId,
        `sender_entity_id` AS SenderEntityId,
        `sender_name` AS SenderName,
        `sender_code` AS SenderCode,
        `sender_mobile` AS SenderMobile,
        `receiver_role` AS ReceiverRole,
        `receiver_user_id` AS ReceiverUserId,
        `receiver_entity_id` AS ReceiverEntityId,
        `receiver_name` AS ReceiverName,
        `receiver_code` AS ReceiverCode,
        `receiver_mobile` AS ReceiverMobile,
        `product_name` AS ProductName,
        `variety` AS Variety,
        `quantity` AS Quantity,
        `unit` AS Unit,
        `unit_price` AS UnitPrice,
        `total_amount` AS TotalAmount,
        `paid_amount` AS PaidAmount,
        `outstanding_amount` AS OutstandingAmount,
        `transaction_status` AS TransactionStatus,
        `payment_status` AS PaymentStatus,
        `otp_status` AS OtpStatus,
        `rejection_reason` AS RejectionReason,
        `transaction_date` AS TransactionDate,
        `decision_at` AS DecisionAt
    FROM tmp_vm_scoped
    WHERE (v_dir = '' OR v_dir = 'all' OR LOWER(`direction`) = v_dir)
      AND (v_txn_st = '' OR v_txn_st = 'all' OR LOWER(`transaction_status`) = v_txn_st)
      AND (v_pay_st = '' OR v_pay_st = 'all'
           OR LOWER(`payment_status`) = v_pay_st
           OR (v_pay_st IN ('partial', 'partially paid') AND LOWER(`payment_status`) IN ('partial', 'partially paid'))
           OR (v_pay_st IN ('unpaid', 'pending') AND LOWER(`payment_status`) IN ('unpaid', 'pending')))
      AND (v_snd_role = '' OR v_snd_role = 'all' OR LOWER(`sender_role`) = v_snd_role)
      AND (v_rcv_role = '' OR v_rcv_role = 'all' OR LOWER(`receiver_role`) = v_rcv_role)
      AND (v_prod = '' OR v_prod = 'all' OR LOWER(`product_name`) LIKE CONCAT('%', v_prod, '%'))
      AND (p_from_date IS NULL OR `transaction_date` >= p_from_date)
      AND (p_to_date IS NULL OR `transaction_date` < p_to_date)
      AND (v_search = '' OR
           LOWER(`transaction_id`) LIKE CONCAT('%', v_search, '%') OR
           LOWER(COALESCE(`order_reference`, '')) LIKE CONCAT('%', v_search, '%') OR
           LOWER(`sender_name`) LIKE CONCAT('%', v_search, '%') OR
           LOWER(`receiver_name`) LIKE CONCAT('%', v_search, '%') OR
           LOWER(COALESCE(`sender_code`, '')) LIKE CONCAT('%', v_search, '%') OR
           LOWER(COALESCE(`receiver_code`, '')) LIKE CONCAT('%', v_search, '%') OR
           LOWER(`product_name`) LIKE CONCAT('%', v_search, '%'))
    ORDER BY `transaction_date` DESC, `id` DESC
    LIMIT p_page_size OFFSET v_offset;

    DROP TEMPORARY TABLE IF EXISTS tmp_vm_scoped;
END$$

-- ============================================================================
-- 6. Bidirectional Atomic Payment & Ledger Synchronization
-- ============================================================================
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

    -- 1. Resolve authoritative total and current paid from vendor_middleman_purchases or vm_centralized_transactions
    SELECT `TotalAmount`, GREATEST(0, `TotalAmount` - `DueAmount`), `MiddlemanId`
      INTO v_total, v_cur_paid, v_vm_id
      FROM `vendor_middleman_purchases`
     WHERE LOWER(TRIM(`PurchaseCode`)) COLLATE utf8mb4_unicode_ci = LOWER(v_clean_txn) COLLATE utf8mb4_unicode_ci
     LIMIT 1;

    IF v_total IS NULL OR v_total <= 0 THEN
        SELECT `total_amount`, `paid_amount`
          INTO v_total, v_cur_paid
          FROM `vm_centralized_transactions`
         WHERE LOWER(TRIM(`transaction_id`)) COLLATE utf8mb4_unicode_ci = LOWER(v_clean_txn) COLLATE utf8mb4_unicode_ci
         LIMIT 1;
    END IF;

    IF v_total IS NULL OR v_total <= 0 THEN
        LEAVE proc_sync;
    END IF;

    SET v_new_paid = LEAST(v_total, COALESCE(v_cur_paid, 0) + p_payment_delta);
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

    -- 4. If payment came from Middleman Portal, also sync vp_ledger_entries & vendor_middleman_payments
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

    -- 5. If payment came from Vendor Portal, also sync middleman_ledger & middleman_payments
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

-- ============================================================================
-- 7. Updated sp_Vendor_CreateMiddlemanPurchase (Deferred Stock for Portal Middlemen)
-- ============================================================================
DROP PROCEDURE IF EXISTS `sp_Vendor_CreateMiddlemanPurchase`$$
CREATE PROCEDURE `sp_Vendor_CreateMiddlemanPurchase`(
    IN p_vendor_id BIGINT,
    IN p_middleman_id BIGINT,
    IN p_purchase_code VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_bill_number VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_crop_name VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_crop_variety VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_quantity DECIMAL(12,2),
    IN p_unit VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_rate_per_unit DECIMAL(12,2),
    IN p_total_amount DECIMAL(14,2),
    IN p_due_amount DECIMAL(14,2),
    IN p_payment_status VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_purchase_date DATETIME(6)
)
BEGIN
    DECLARE v_new_id BIGINT;
    DECLARE v_agency_name VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_mid_code VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_mid_mobile VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_mm_norm_mob VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_mm_portal_user_id BIGINT DEFAULT NULL;
    DECLARE v_vendor_user_id BIGINT DEFAULT NULL;
    DECLARE v_vendor_name VARCHAR(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_vendor_code VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_vendor_mob VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_order_status VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT 'Accepted';
    DECLARE v_stock_id BIGINT;
    DECLARE v_stock_code VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_batch_num VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_mov_code VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_stock_cnt INT DEFAULT 0;
    DECLARE v_mov_cnt INT DEFAULT 0;
    DECLARE v_vch_cnt INT DEFAULT 0;
    DECLARE v_vch_code VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_otpc_cnt INT DEFAULT 0;
    DECLARE v_otpc_code VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;

    IF NOT EXISTS (SELECT 1 FROM `vendor_middlemen` WHERE `Id` = p_middleman_id AND `VendorId` = p_vendor_id) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Middleman not found for this vendor.';
    END IF;

    IF p_purchase_date IS NULL THEN
        SET p_purchase_date = CURRENT_TIMESTAMP(6);
    END IF;

    SELECT COALESCE(NULLIF(TRIM(`BusinessName`), ''), `FullName`), `MiddlemanCode`, `MobileNumber`
      INTO v_agency_name, v_mid_code, v_mid_mobile
      FROM `vendor_middlemen`
     WHERE `Id` = p_middleman_id;

    SET v_mm_norm_mob = RIGHT(REGEXP_REPLACE(COALESCE(v_mid_mobile, ''), '[^0-9]', ''), 10);

    -- Check if this Middleman is a registered portal user
    SELECT COALESCE(
        (SELECT vml.`MiddlemanId` FROM `vendor_middleman_links` vml WHERE vml.`VendorMiddlemanId` = p_middleman_id LIMIT 1),
        (SELECT mp.`UserId` FROM `MiddlemanProfiles` mp WHERE (v_mm_norm_mob <> '' AND RIGHT(REGEXP_REPLACE(COALESCE(mp.`Mobile`, ''), '[^0-9]', ''), 10) = v_mm_norm_mob) OR (v_mid_code <> '' AND LOWER(TRIM(mp.`MiddlemanPortalId`)) = LOWER(TRIM(v_mid_code))) LIMIT 1),
        (SELECT u.`Id` FROM `Users` u WHERE u.`Role` = 2 AND v_mm_norm_mob <> '' AND RIGHT(REGEXP_REPLACE(COALESCE(u.`Mobile`, ''), '[^0-9]', ''), 10) = v_mm_norm_mob LIMIT 1)
    ) INTO v_mm_portal_user_id;

    IF v_mm_portal_user_id IS NOT NULL AND v_mm_portal_user_id > 0 THEN
        SET v_order_status = 'Pending';
    END IF;

    INSERT INTO `vendor_middleman_purchases` (
        `MiddlemanId`, `PurchaseCode`, `BillNumber`, `CropName`, `CropVariety`,
        `Quantity`, `Unit`, `RatePerUnit`, `TotalAmount`, `DueAmount`,
        `PaymentStatus`, `OrderStatus`, `PurchaseDate`, `CreatedAt`
    ) VALUES (
        p_middleman_id, p_purchase_code, p_bill_number, p_crop_name, p_crop_variety,
        p_quantity, p_unit, p_rate_per_unit, p_total_amount, p_due_amount,
        p_payment_status, v_order_status, p_purchase_date, CURRENT_TIMESTAMP(6)
    );

    SET v_new_id = LAST_INSERT_ID();

    -- Only add immediate stock & ledger if offline Middleman (portal Middlemen confirm via Accept/Reject)
    IF v_order_status = 'Accepted' THEN
        SELECT COUNT(*) INTO v_stock_cnt FROM `vendor_raw_material_stocks`;
        SET v_stock_code = CONCAT('STK-', LPAD(v_stock_cnt + 1, 4, '0'));
        SET v_batch_num = CONCAT('BCH-', UPPER(LEFT(REPLACE(p_crop_name, ' ', ''), 3)), '-', LPAD(v_stock_cnt + 1, 3, '0'));

        INSERT INTO `vendor_raw_material_stocks` (
            `VendorId`, `StockCode`, `CropName`, `CropVariety`, `SupplierName`,
            `SupplierCategory`, `PurchaseId`, `BatchNumber`, `PurchaseDate`,
            `PurchasedQuantity`, `ProcessedQuantity`, `AvailableQuantity`, `Unit`,
            `AverageCost`, `QualityGrade`, `Status`, `MinThresholdQuantity`,
            `CreatedAt`, `UpdatedAt`
        ) VALUES (
            p_vendor_id, v_stock_code, p_crop_name, COALESCE(p_crop_variety, 'Standard'), COALESCE(v_agency_name, 'Middleman'),
            'Middleman', p_purchase_code, v_batch_num, p_purchase_date,
            p_quantity, 0.00, p_quantity, p_unit,
            p_rate_per_unit, 'Grade A (Standard FAQ)', 'In Stock', 15.00,
            CURRENT_TIMESTAMP(6), CURRENT_TIMESTAMP(6)
        );
        SET v_stock_id = LAST_INSERT_ID();

        SELECT COUNT(*) INTO v_mov_cnt FROM `vendor_stock_movements`;
        SET v_mov_code = CONCAT('MOV-', LPAD(v_mov_cnt + 1, 4, '0'));
        INSERT INTO `vendor_stock_movements` (
            `StockId`, `MovementCode`, `MovementDate`, `BatchNumber`, `CropName`,
            `MovementType`, `ReferenceId`, `QuantityChange`, `Unit`, `BalanceAfter`,
            `Remarks`, `CreatedAt`
        ) VALUES (
            v_stock_id, v_mov_code, CURRENT_TIMESTAMP(6), v_batch_num, p_crop_name,
            'Purchase Inward', p_purchase_code, p_quantity, p_unit, p_quantity,
            CONCAT('Stock inward for ', p_crop_name, ' (Middleman purchase from ', COALESCE(v_agency_name, 'Middleman'), ')'),
            CURRENT_TIMESTAMP(6)
        );

        SELECT COUNT(*) INTO v_vch_cnt FROM `vp_ledger_entries`;
        SET v_vch_code = CONCAT('VCH-', LPAD(v_vch_cnt + 1, 4, '0'));
        INSERT INTO `vp_ledger_entries` (
            `vendor_id`, `voucher_code`, `transaction_code`, `entry_date`,
            `description`, `party_name`, `party_code`, `party_category`,
            `ledger_category`, `debit`, `credit`, `expected_payment_date`,
            `status`, `settled_amount`, `created_at`, `updated_at`
        ) VALUES (
            p_vendor_id, v_vch_code, p_purchase_code, p_purchase_date,
            CONCAT('Middleman Procurement - ', p_crop_name, ' (', p_quantity, ' ', p_unit, ')'),
            COALESCE(v_agency_name, 'Middleman'), v_mid_code, 'Middleman',
            'Purchase', 0.00, p_total_amount, DATE(p_purchase_date),
            CASE WHEN p_due_amount <= 0 THEN 'Paid' WHEN p_due_amount < p_total_amount THEN 'Partial' ELSE 'Unpaid' END,
            p_total_amount - p_due_amount, CURRENT_TIMESTAMP(6), CURRENT_TIMESTAMP(6)
        );
    END IF;

    -- Fetch Vendor identity for centralized registry
    SELECT v.`UserId`, COALESCE(v.`VendorCode`, vp.`VendorCode`, CONCAT('VEN-', v.`Id`)),
           COALESCE(NULLIF(TRIM(vp.`BusinessName`), ''), u.`FullName`, 'Vendor'),
           COALESCE(vp.`Mobile`, u.`Mobile`, '')
      INTO v_vendor_user_id, v_vendor_code, v_vendor_name, v_vendor_mob
      FROM `Vendors` v
      LEFT JOIN `Users` u ON u.`Id` = v.`UserId`
      LEFT JOIN `VendorProfiles` vp ON vp.`VendorId` = v.`Id`
     WHERE v.`Id` = p_vendor_id
     LIMIT 1;

    CALL `sp_VM_UpsertCentralizedTransaction`(
        p_purchase_code, 'VendorPurchase', p_bill_number,
        'Vendor', v_vendor_user_id, p_vendor_id, v_vendor_name, v_vendor_code, v_vendor_mob,
        'Middleman', v_mm_portal_user_id, p_middleman_id, v_agency_name, v_mid_code, v_mid_mobile,
        p_crop_name, COALESCE(p_crop_variety, 'Standard'), p_quantity, p_unit, p_rate_per_unit,
        p_total_amount, GREATEST(0, p_total_amount - p_due_amount), p_due_amount,
        v_order_status, p_payment_status, IF(v_order_status = 'Pending', 'Pending', 'Verified'), NULL,
        p_purchase_date, IF(v_order_status = 'Accepted', UTC_TIMESTAMP(6), NULL)
    );

    SELECT
        p.`Id`, p.`PurchaseCode`, 'Middleman' AS SupplierCategory, m.`Id` AS SupplierId,
        m.`MiddlemanCode` AS SupplierCode, m.`FullName` AS SupplierName, m.`MobileNumber` AS MobileNumber,
        p.`BillNumber`, p.`CropName`, p.`CropVariety`, p.`Quantity`, p.`Unit`, p.`RatePerUnit`,
        p.`TotalAmount`, p.`DueAmount`, (p.`TotalAmount` - p.`DueAmount`) AS PaidAmount,
        p.`PaymentStatus`, p.`OrderStatus`, p.`RejectionReason`, p.`DecisionAt`, p.`PurchaseDate`, p.`CreatedAt`
    FROM `vendor_middleman_purchases` p
    INNER JOIN `vendor_middlemen` m ON p.`MiddlemanId` = m.`Id`
    WHERE p.`Id` = v_new_id;
END$$

-- ============================================================================
-- 8. Synchronized Accept & Reject for Incoming Vendor Orders
-- ============================================================================
DROP PROCEDURE IF EXISTS `sp_MiddlemanAcceptIncomingVendorOrder`$$
CREATE PROCEDURE `sp_MiddlemanAcceptIncomingVendorOrder`(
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
    DECLARE v_order_id BIGINT DEFAULT NULL;
    DECLARE v_order_code VARCHAR(50) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_existing_status VARCHAR(20) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_vendor_id BIGINT DEFAULT 0;
    DECLARE v_vendor_user_id BIGINT DEFAULT 0;
    DECLARE v_vendor_code VARCHAR(50) COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_vendor_name VARCHAR(200) COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_vendor_mob VARCHAR(20) COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_mid_id BIGINT DEFAULT 0;
    DECLARE v_mid_name VARCHAR(200) COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_mid_code VARCHAR(50) COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_mid_mob VARCHAR(20) COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_crop_name VARCHAR(150) COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_crop_variety VARCHAR(100) COLLATE utf8mb4_unicode_ci DEFAULT 'Standard';
    DECLARE v_qty DECIMAL(12,2) DEFAULT 0.00;
    DECLARE v_unit VARCHAR(30) COLLATE utf8mb4_unicode_ci DEFAULT 'Quintal';
    DECLARE v_rate DECIMAL(12,2) DEFAULT 0.00;
    DECLARE v_total DECIMAL(14,2) DEFAULT 0.00;
    DECLARE v_due DECIMAL(14,2) DEFAULT 0.00;
    DECLARE v_paid DECIMAL(14,2) DEFAULT 0.00;
    DECLARE v_pay_status VARCHAR(30) COLLATE utf8mb4_unicode_ci DEFAULT 'Pending';
    DECLARE v_pdate DATETIME(6);
    DECLARE v_stock_cnt INT DEFAULT 0;
    DECLARE v_stock_id BIGINT DEFAULT 0;
    DECLARE v_stock_code VARCHAR(50) COLLATE utf8mb4_unicode_ci;
    DECLARE v_batch_num VARCHAR(50) COLLATE utf8mb4_unicode_ci;
    DECLARE v_mov_cnt INT DEFAULT 0;
    DECLARE v_mov_code VARCHAR(50) COLLATE utf8mb4_unicode_ci;
    DECLARE v_vch_cnt INT DEFAULT 0;
    DECLARE v_vch_code VARCHAR(30) COLLATE utf8mb4_unicode_ci;
    DECLARE v_mm_ldg_cnt INT DEFAULT 0;
    DECLARE v_mm_ldg_code VARCHAR(50) COLLATE utf8mb4_unicode_ci;
    DECLARE v_msg VARCHAR(255) COLLATE utf8mb4_unicode_ci;

    DECLARE EXIT HANDLER FOR 1062
    BEGIN
        ROLLBACK;
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '409|Order decision has already been recorded.';
    END;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        RESIGNAL;
    END;

    IF v_clean_id = '' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '400|Order identifier is required.';
    END IF;

    SELECT RIGHT(REGEXP_REPLACE(COALESCE(`Mobile`, ''), '[^0-9]', ''), 10)
      INTO v_mm_mob_user FROM `Users` WHERE `Id` = p_middleman_user_id LIMIT 1;

    SELECT RIGHT(REGEXP_REPLACE(COALESCE(`Mobile`, ''), '[^0-9]', ''), 10), COALESCE(`MiddlemanPortalId`, '')
      INTO v_mm_mob_prof, v_mm_code_prof FROM `MiddlemanProfiles` WHERE `UserId` = p_middleman_user_id LIMIT 1;

    SELECT `Id`, COALESCE(`MiddlemanPortalId`, '')
      INTO v_mm_row_id, v_mm_code_tbl FROM `Middleman` WHERE `UserId` = p_middleman_user_id LIMIT 1;

    START TRANSACTION;

    SELECT p.`Id`, p.`PurchaseCode`, p.`MiddlemanId`, vm.`VendorId`,
           COALESCE(NULLIF(TRIM(vm.`BusinessName`), ''), vm.`FullName`), vm.`MiddlemanCode`, vm.`MobileNumber`,
           p.`CropName`, COALESCE(NULLIF(TRIM(p.`CropVariety`), ''), 'Standard'),
           p.`Quantity`, COALESCE(NULLIF(TRIM(p.`Unit`), ''), 'Quintal'),
           p.`RatePerUnit`, p.`TotalAmount`, p.`DueAmount`, p.`PaymentStatus`, p.`PurchaseDate`
      INTO v_order_id, v_order_code, v_mid_id, v_vendor_id,
           v_mid_name, v_mid_code, v_mid_mob,
           v_crop_name, v_crop_variety, v_qty, v_unit,
           v_rate, v_total, v_due, v_pay_status, v_pdate
      FROM `vendor_middleman_purchases` p
      INNER JOIN `vendor_middlemen` vm ON vm.`Id` = p.`MiddlemanId`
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
           OR (v_mm_row_id > 0 AND EXISTS (
               SELECT 1 FROM `vendor_middleman_links` vml
               WHERE vml.`VendorMiddlemanId` = vm.`Id` AND vml.`MiddlemanId` = v_mm_row_id
           ))
       )
       AND NOT EXISTS (
           SELECT 1 FROM `middleman_vendor_sales` mvs
           WHERE mvs.`middleman_id` = p_middleman_user_id
             AND LOWER(TRIM(mvs.`sale_id`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(p.`PurchaseCode`)) COLLATE utf8mb4_unicode_ci
       )
     LIMIT 1
     FOR UPDATE;

    IF v_order_id IS NULL THEN
        ROLLBACK;
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '404|Incoming vendor order not found.';
    END IF;

    SELECT `order_status` INTO v_existing_status
      FROM `middleman_incoming_order_decisions`
     WHERE `order_source` = 'Vendor' AND `source_order_id` = v_order_id
     LIMIT 1
     FOR UPDATE;

    IF v_existing_status IS NOT NULL THEN
        ROLLBACK;
        SET v_msg = CONCAT('409|Only pending orders can be accepted. This order is already ', v_existing_status, '.');
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = v_msg;
    END IF;

    SET v_paid = GREATEST(0.00, v_total - v_due);

    -- 1. Record decision & update vendor_middleman_purchases
    INSERT INTO `middleman_incoming_order_decisions` (
        `order_source`, `source_order_id`, `order_code`, `middleman_user_id`,
        `order_status`, `rejection_reason`, `decision_at`, `decision_by_user_id`,
        `created_at`, `updated_at`
    ) VALUES (
        'Vendor', v_order_id, v_order_code, p_middleman_user_id,
        'Accepted', NULL, UTC_TIMESTAMP(6), p_middleman_user_id,
        UTC_TIMESTAMP(6), UTC_TIMESTAMP(6)
    );

    UPDATE `vendor_middleman_purchases`
       SET `OrderStatus` = 'Accepted',
           `RejectionReason` = NULL,
           `DecisionAt` = UTC_TIMESTAMP(6)
     WHERE `Id` = v_order_id;

    -- 2. Deduct Middleman Inventory FIFO (idempotent & atomic)
    CALL `sp_MiddlemanConsumeInventoryForSale`(
        p_middleman_user_id, v_order_code, 'VENDOR_SALE',
        v_crop_name, v_crop_variety, v_qty, v_unit
    );

    -- 3. Add Vendor Raw Material Stock idempotently
    IF NOT EXISTS (
        SELECT 1 FROM `vendor_raw_material_stocks`
         WHERE `VendorId` = v_vendor_id AND LOWER(TRIM(`PurchaseId`)) = LOWER(TRIM(v_order_code))
    ) THEN
        SELECT COUNT(*) INTO v_stock_cnt FROM `vendor_raw_material_stocks`;
        SET v_stock_code = CONCAT('STK-', LPAD(v_stock_cnt + 1, 4, '0'));
        SET v_batch_num = CONCAT('BCH-', UPPER(LEFT(REPLACE(v_crop_name, ' ', ''), 3)), '-', LPAD(v_stock_cnt + 1, 3, '0'));

        INSERT INTO `vendor_raw_material_stocks` (
            `VendorId`, `StockCode`, `CropName`, `CropVariety`, `SupplierName`,
            `SupplierCategory`, `PurchaseId`, `BatchNumber`, `PurchaseDate`,
            `PurchasedQuantity`, `ProcessedQuantity`, `AvailableQuantity`, `Unit`,
            `AverageCost`, `QualityGrade`, `Status`, `MinThresholdQuantity`,
            `CreatedAt`, `UpdatedAt`
        ) VALUES (
            v_vendor_id, v_stock_code, v_crop_name, v_crop_variety, COALESCE(v_mid_name, 'Middleman'),
            'Middleman', v_order_code, v_batch_num, COALESCE(v_pdate, UTC_TIMESTAMP(6)),
            v_qty, 0.00, v_qty, v_unit,
            v_rate, 'Grade A (Standard FAQ)', 'In Stock', 15.00,
            UTC_TIMESTAMP(6), UTC_TIMESTAMP(6)
        );
        SET v_stock_id = LAST_INSERT_ID();

        SELECT COUNT(*) INTO v_mov_cnt FROM `vendor_stock_movements`;
        SET v_mov_code = CONCAT('MOV-', LPAD(v_mov_cnt + 1, 4, '0'));
        INSERT INTO `vendor_stock_movements` (
            `StockId`, `MovementCode`, `MovementDate`, `BatchNumber`, `CropName`,
            `MovementType`, `ReferenceId`, `QuantityChange`, `Unit`, `BalanceAfter`,
            `Remarks`, `CreatedAt`
        ) VALUES (
            v_stock_id, v_mov_code, UTC_TIMESTAMP(6), v_batch_num, v_crop_name,
            'Purchase Inward', v_order_code, v_qty, v_unit, v_qty,
            CONCAT('Confirmed stock inward for ', v_crop_name, ' (', v_order_code, ')'),
            UTC_TIMESTAMP(6)
        );
    END IF;

    -- 4. Resolve Vendor Identity
    SELECT v.`UserId`, COALESCE(v.`VendorCode`, vp.`VendorCode`, CONCAT('VEN-', v.`Id`)),
           COALESCE(NULLIF(TRIM(vp.`BusinessName`), ''), u.`FullName`, 'Vendor'),
           COALESCE(vp.`Mobile`, u.`Mobile`, '')
      INTO v_vendor_user_id, v_vendor_code, v_vendor_name, v_vendor_mob
      FROM `Vendors` v
      LEFT JOIN `Users` u ON u.`Id` = v.`UserId`
      LEFT JOIN `VendorProfiles` vp ON vp.`VendorId` = v.`Id`
     WHERE v.`Id` = v_vendor_id
     LIMIT 1;

    -- 5. Sync Middleman Vendor Sales table (if not already present)
    IF NOT EXISTS (
        SELECT 1 FROM `middleman_vendor_sales`
         WHERE `middleman_id` = p_middleman_user_id AND LOWER(TRIM(`sale_id`)) = LOWER(TRIM(v_order_code))
    ) THEN
        INSERT INTO `middleman_vendor_sales` (
            `middleman_id`, `sale_id`, `vendor_id`, `vendor_name`, `owner_name`, `mobile`, `business_name`,
            `crop_name`, `variety`, `quality_grade`, `quantity`, `unit`, `rate`, `subtotal`,
            `transportation_charges`, `other_charges`, `total_amount`, `sales_date`,
            `otp_status`, `confirmation_date`, `status`, `notes`, `created_at`, `updated_at`
        ) VALUES (
            p_middleman_user_id, v_order_code, v_vendor_code, v_vendor_name, v_vendor_name, v_vendor_mob, v_vendor_name,
            v_crop_name, v_crop_variety, 'Grade A', v_qty, v_unit, v_rate, v_total,
            0.00, 0.00, v_total, COALESCE(v_pdate, UTC_TIMESTAMP(6)),
            'Verified', UTC_TIMESTAMP(6), 'Completed', CONCAT('Accepted incoming vendor order ', v_order_code),
            UTC_TIMESTAMP(6), UTC_TIMESTAMP(6)
        );
    END IF;

    -- 6. Post/Sync Middleman Ledger (Receivable) idempotently
    IF NOT EXISTS (
        SELECT 1 FROM `middleman_ledger`
         WHERE `middleman_id` = p_middleman_user_id
           AND LOWER(TRIM(COALESCE(`transaction_id`, ''))) = LOWER(TRIM(v_order_code))
           AND `party_category` = 'Vendor'
    ) THEN
        SELECT COUNT(*) INTO v_mm_ldg_cnt FROM `middleman_ledger`;
        SET v_mm_ldg_code = CONCAT('MLDG-', LPAD(v_mm_ldg_cnt + 1, 4, '0'));
        INSERT INTO `middleman_ledger` (
            `middleman_id`, `ledger_code`, `date`, `transaction_id`, `category`, `description`,
            `party_id`, `party_name`, `party_category`, `debit`, `credit`, `processing_expenses`,
            `status`, `settled_amount`, `outstanding_amount`, `created_at`, `updated_at`
        ) VALUES (
            p_middleman_user_id, v_mm_ldg_code, COALESCE(v_pdate, UTC_TIMESTAMP(6)), v_order_code,
            'Vendor Sale', CONCAT('Sale to ', v_vendor_name, ' - ', v_crop_name, ' (', v_qty, ' ', v_unit, ')'),
            v_vendor_code, v_vendor_name, 'Vendor', v_total, 0.00, 0.00,
            IF(v_due <= 0.001, 'Paid', IF(v_paid > 0, 'Partially Paid', 'Pending')),
            v_paid, v_due, UTC_TIMESTAMP(6), UTC_TIMESTAMP(6)
        );
    END IF;

    -- 7. Post/Sync Vendor Ledger (Payable) idempotently
    IF NOT EXISTS (
        SELECT 1 FROM `vp_ledger_entries`
         WHERE `vendor_id` = v_vendor_id
           AND LOWER(TRIM(`transaction_code`)) = LOWER(TRIM(v_order_code))
           AND `ledger_category` = 'Purchase'
    ) THEN
        SELECT COUNT(*) INTO v_vch_cnt FROM `vp_ledger_entries`;
        SET v_vch_code = CONCAT('VCH-', LPAD(v_vch_cnt + 1, 4, '0'));
        INSERT INTO `vp_ledger_entries` (
            `vendor_id`, `voucher_code`, `transaction_code`, `entry_date`,
            `description`, `party_name`, `party_code`, `party_category`,
            `ledger_category`, `debit`, `credit`, `expected_payment_date`,
            `status`, `settled_amount`, `created_at`, `updated_at`
        ) VALUES (
            v_vendor_id, v_vch_code, v_order_code, COALESCE(v_pdate, UTC_TIMESTAMP(6)),
            CONCAT('Middleman Procurement - ', v_crop_name, ' (', v_qty, ' ', v_unit, ')'),
            COALESCE(v_mid_name, 'Middleman'), v_mid_code, 'Middleman',
            'Purchase', 0.00, v_total, DATE(COALESCE(v_pdate, UTC_TIMESTAMP(6))),
            IF(v_due <= 0.001, 'Paid', IF(v_paid > 0, 'Partial', 'Unpaid')),
            v_paid, UTC_TIMESTAMP(6), UTC_TIMESTAMP(6)
        );
    END IF;

    -- 8. Sync OTP Confirmations
    UPDATE `vp_otp_confirmations`
       SET `otp_status` = 'Verified', `confirmed_at` = UTC_TIMESTAMP(6), `updated_at` = UTC_TIMESTAMP(6)
     WHERE `vendor_id` = v_vendor_id AND LOWER(TRIM(`transaction_code`)) = LOWER(TRIM(v_order_code));

    -- 9. Update Centralized Registry
    CALL `sp_VM_UpsertCentralizedTransaction`(
        v_order_code, 'VendorPurchase', NULL,
        'Vendor', v_vendor_user_id, v_vendor_id, v_vendor_name, v_vendor_code, v_vendor_mob,
        'Middleman', p_middleman_user_id, v_mid_id, v_mid_name, v_mid_code, v_mid_mob,
        v_crop_name, v_crop_variety, v_qty, v_unit, v_rate,
        v_total, v_paid, v_due,
        'Accepted', IF(v_due <= 0.001, 'Paid', IF(v_paid > 0, 'Partially Paid', 'Pending')),
        'Verified', NULL, v_pdate, UTC_TIMESTAMP(6)
    );

    COMMIT;

    CALL `sp_MiddlemanGetIncomingVendorOrderById`(p_middleman_user_id, CAST(v_order_id AS CHAR));
END$$

DROP PROCEDURE IF EXISTS `sp_MiddlemanRejectIncomingVendorOrder`$$
CREATE PROCEDURE `sp_MiddlemanRejectIncomingVendorOrder`(
    IN p_middleman_user_id BIGINT,
    IN p_order_identifier VARCHAR(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_rejection_reason VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
)
BEGIN
    DECLARE v_mm_mob_user VARCHAR(20) COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_mm_mob_prof VARCHAR(20) COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_mm_code_prof VARCHAR(50) COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_mm_code_tbl VARCHAR(50) COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_mm_row_id BIGINT DEFAULT 0;
    DECLARE v_clean_id VARCHAR(64) COLLATE utf8mb4_unicode_ci DEFAULT TRIM(COALESCE(p_order_identifier, ''));
    DECLARE v_clean_reason VARCHAR(500) COLLATE utf8mb4_unicode_ci DEFAULT TRIM(COALESCE(p_rejection_reason, ''));
    DECLARE v_order_id BIGINT DEFAULT NULL;
    DECLARE v_order_code VARCHAR(50) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_vendor_id BIGINT DEFAULT 0;
    DECLARE v_existing_status VARCHAR(20) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_msg VARCHAR(255) COLLATE utf8mb4_unicode_ci;

    DECLARE EXIT HANDLER FOR 1062
    BEGIN
        ROLLBACK;
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '409|Order decision has already been recorded.';
    END;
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

    SELECT RIGHT(REGEXP_REPLACE(COALESCE(`Mobile`, ''), '[^0-9]', ''), 10)
      INTO v_mm_mob_user FROM `Users` WHERE `Id` = p_middleman_user_id LIMIT 1;

    SELECT RIGHT(REGEXP_REPLACE(COALESCE(`Mobile`, ''), '[^0-9]', ''), 10), COALESCE(`MiddlemanPortalId`, '')
      INTO v_mm_mob_prof, v_mm_code_prof FROM `MiddlemanProfiles` WHERE `UserId` = p_middleman_user_id LIMIT 1;

    SELECT `Id`, COALESCE(`MiddlemanPortalId`, '')
      INTO v_mm_row_id, v_mm_code_tbl FROM `Middleman` WHERE `UserId` = p_middleman_user_id LIMIT 1;

    START TRANSACTION;

    SELECT p.`Id`, p.`PurchaseCode`, vm.`VendorId`
      INTO v_order_id, v_order_code, v_vendor_id
      FROM `vendor_middleman_purchases` p
      INNER JOIN `vendor_middlemen` vm ON vm.`Id` = p.`MiddlemanId`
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
           OR (v_mm_row_id > 0 AND EXISTS (
               SELECT 1 FROM `vendor_middleman_links` vml
               WHERE vml.`VendorMiddlemanId` = vm.`Id` AND vml.`MiddlemanId` = v_mm_row_id
           ))
       )
       AND NOT EXISTS (
           SELECT 1 FROM `middleman_vendor_sales` mvs
           WHERE mvs.`middleman_id` = p_middleman_user_id
             AND LOWER(TRIM(mvs.`sale_id`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(p.`PurchaseCode`)) COLLATE utf8mb4_unicode_ci
       )
     LIMIT 1
     FOR UPDATE;

    IF v_order_id IS NULL THEN
        ROLLBACK;
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '404|Incoming vendor order not found.';
    END IF;

    SELECT `order_status` INTO v_existing_status
      FROM `middleman_incoming_order_decisions`
     WHERE `order_source` = 'Vendor' AND `source_order_id` = v_order_id
     LIMIT 1
     FOR UPDATE;

    IF v_existing_status IS NOT NULL THEN
        ROLLBACK;
        SET v_msg = CONCAT('409|Only pending orders can be rejected. This order is already ', v_existing_status, '.');
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = v_msg;
    END IF;

    INSERT INTO `middleman_incoming_order_decisions` (
        `order_source`, `source_order_id`, `order_code`, `middleman_user_id`,
        `order_status`, `rejection_reason`, `decision_at`, `decision_by_user_id`,
        `created_at`, `updated_at`
    ) VALUES (
        'Vendor', v_order_id, v_order_code, p_middleman_user_id,
        'Rejected', v_clean_reason, UTC_TIMESTAMP(6), p_middleman_user_id,
        UTC_TIMESTAMP(6), UTC_TIMESTAMP(6)
    );

    UPDATE `vendor_middleman_purchases`
       SET `OrderStatus` = 'Rejected',
           `RejectionReason` = v_clean_reason,
           `DecisionAt` = UTC_TIMESTAMP(6),
           `PaymentStatus` = 'Cancelled',
           `DueAmount` = 0.00
     WHERE `Id` = v_order_id;

    -- Ensure NO stock impact in either portal for rejected order
    DELETE FROM `vendor_stock_movements`
     WHERE LOWER(TRIM(`ReferenceId`)) = LOWER(TRIM(v_order_code));
    DELETE FROM `vendor_raw_material_stocks`
     WHERE `VendorId` = v_vendor_id AND LOWER(TRIM(`PurchaseId`)) = LOWER(TRIM(v_order_code));

    -- Mark any Vendor ledger / OTP entries as Cancelled / Rejected
    UPDATE `vp_ledger_entries`
       SET `status` = 'Cancelled', `updated_at` = UTC_TIMESTAMP(6)
     WHERE `vendor_id` = v_vendor_id AND LOWER(TRIM(`transaction_code`)) = LOWER(TRIM(v_order_code));

    UPDATE `vp_otp_confirmations`
       SET `otp_status` = 'Cancelled', `updated_at` = UTC_TIMESTAMP(6)
     WHERE `vendor_id` = v_vendor_id AND LOWER(TRIM(`transaction_code`)) = LOWER(TRIM(v_order_code));

    UPDATE `vm_centralized_transactions`
       SET `transaction_status` = 'Rejected',
           `payment_status` = 'Cancelled',
           `otp_status` = 'Cancelled',
           `rejection_reason` = v_clean_reason,
           `outstanding_amount` = 0.00,
           `decision_at` = UTC_TIMESTAMP(6),
           `updated_at` = UTC_TIMESTAMP(6)
     WHERE LOWER(TRIM(`transaction_id`)) = LOWER(TRIM(v_order_code));

    COMMIT;

    CALL `sp_MiddlemanGetIncomingVendorOrderById`(p_middleman_user_id, CAST(v_order_id AS CHAR));
END$$

-- ============================================================================
-- 9. Update sp_Vendor_GetPurchases to expose OrderStatus, RejectionReason, DecisionAt
-- ============================================================================
DROP PROCEDURE IF EXISTS `sp_Vendor_GetPurchases`$$
CREATE PROCEDURE `sp_Vendor_GetPurchases`(
    IN p_vendor_id BIGINT,
    IN p_supplier_category VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_payment_status VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_crop VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_search VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_from_date DATETIME(6),
    IN p_to_date DATETIME(6),
    IN p_page_number INT,
    IN p_page_size INT
)
BEGIN
    DECLARE v_offset INT DEFAULT 0;
    DECLARE v_norm_status VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    IF p_page_number < 1 THEN SET p_page_number = 1; END IF;
    IF p_page_size < 1 THEN SET p_page_size = 200; END IF;
    SET v_offset = (p_page_number - 1) * p_page_size;
    SET v_norm_status = LOWER(COALESCE(p_payment_status, ''));

    DROP TEMPORARY TABLE IF EXISTS tmp_vendor_purchases;
    CREATE TEMPORARY TABLE tmp_vendor_purchases (
        `Id` BIGINT, `PurchaseCode` VARCHAR(50), `SupplierCategory` VARCHAR(30),
        `SupplierId` BIGINT, `SupplierCode` VARCHAR(50), `SupplierName` VARCHAR(200),
        `MobileNumber` VARCHAR(20), `BillNumber` VARCHAR(50), `CropName` VARCHAR(100),
        `CropVariety` VARCHAR(100), `Quantity` DECIMAL(12,2), `Unit` VARCHAR(20),
        `RatePerUnit` DECIMAL(12,2), `TotalAmount` DECIMAL(14,2), `DueAmount` DECIMAL(14,2),
        `PaidAmount` DECIMAL(14,2), `PaymentStatus` VARCHAR(30), `OrderStatus` VARCHAR(30),
        `RejectionReason` VARCHAR(500), `DecisionAt` DATETIME(6),
        `PurchaseDate` DATETIME(6), `CreatedAt` DATETIME(6)
    ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

    IF p_supplier_category IS NULL OR LOWER(p_supplier_category) = 'all' OR LOWER(p_supplier_category) = 'farmer' THEN
        INSERT INTO tmp_vendor_purchases
        SELECT p.`Id`, p.`PurchaseCode`, 'Farmer', f.`Id`, f.`FarmerCode`, f.`FullName`, f.`MobileNumber`,
               p.`BillNumber`, p.`CropName`, p.`CropVariety`, p.`Quantity`, p.`Unit`, p.`RatePerUnit`,
               p.`TotalAmount`, p.`DueAmount`, (p.`TotalAmount` - p.`DueAmount`), p.`PaymentStatus`,
               'Accepted', NULL, NULL, p.`PurchaseDate`, p.`CreatedAt`
        FROM `vendor_farmer_purchases` p
        INNER JOIN `vendor_farmers` f ON p.`FarmerId` = f.`Id`
        WHERE f.`VendorId` = p_vendor_id
          AND (v_norm_status = '' OR v_norm_status = 'all'
               OR LOWER(p.`PaymentStatus`) = v_norm_status
               OR (v_norm_status IN ('partial', 'partially paid') AND LOWER(p.`PaymentStatus`) IN ('partial', 'partially paid'))
               OR (v_norm_status IN ('unpaid', 'pending') AND LOWER(p.`PaymentStatus`) IN ('unpaid', 'pending')))
          AND (p_crop IS NULL OR LOWER(p_crop) = 'all' OR LOWER(p.`CropName`) LIKE CONCAT('%', LOWER(p_crop), '%'))
          AND (p_from_date IS NULL OR p.`PurchaseDate` >= p_from_date)
          AND (p_to_date IS NULL OR p.`PurchaseDate` < p_to_date)
          AND (p_search IS NULL OR p_search = '' OR
               LOWER(p.`PurchaseCode`) LIKE CONCAT('%', LOWER(p_search), '%') OR
               LOWER(p.`BillNumber`) LIKE CONCAT('%', LOWER(p_search), '%') OR
               LOWER(f.`FullName`) LIKE CONCAT('%', LOWER(p_search), '%') OR
               LOWER(f.`MobileNumber`) LIKE CONCAT('%', LOWER(p_search), '%') OR
               LOWER(p.`CropName`) LIKE CONCAT('%', LOWER(p_search), '%'));
    END IF;

    IF p_supplier_category IS NULL OR LOWER(p_supplier_category) = 'all' OR LOWER(p_supplier_category) = 'middleman' THEN
        INSERT INTO tmp_vendor_purchases
        SELECT p.`Id`, p.`PurchaseCode`, 'Middleman', m.`Id`, m.`MiddlemanCode`,
               COALESCE(NULLIF(TRIM(m.`BusinessName`), ''), m.`FullName`), m.`MobileNumber`,
               p.`BillNumber`, p.`CropName`, p.`CropVariety`, p.`Quantity`, p.`Unit`, p.`RatePerUnit`,
               p.`TotalAmount`, p.`DueAmount`, (p.`TotalAmount` - p.`DueAmount`), p.`PaymentStatus`,
               COALESCE(d.`order_status`, NULLIF(TRIM(p.`OrderStatus`), ''), 'Pending'),
               COALESCE(d.`rejection_reason`, p.`RejectionReason`),
               COALESCE(d.`decision_at`, p.`DecisionAt`),
               p.`PurchaseDate`, p.`CreatedAt`
        FROM `vendor_middleman_purchases` p
        INNER JOIN `vendor_middlemen` m ON p.`MiddlemanId` = m.`Id`
        LEFT JOIN `middleman_incoming_order_decisions` d ON d.`order_source` = 'Vendor' AND d.`source_order_id` = p.`Id`
        WHERE m.`VendorId` = p_vendor_id
          AND (v_norm_status = '' OR v_norm_status = 'all'
               OR LOWER(p.`PaymentStatus`) = v_norm_status
               OR (v_norm_status IN ('partial', 'partially paid') AND LOWER(p.`PaymentStatus`) IN ('partial', 'partially paid'))
               OR (v_norm_status IN ('unpaid', 'pending') AND LOWER(p.`PaymentStatus`) IN ('unpaid', 'pending')))
          AND (p_crop IS NULL OR LOWER(p_crop) = 'all' OR LOWER(p.`CropName`) LIKE CONCAT('%', LOWER(p_crop), '%'))
          AND (p_from_date IS NULL OR p.`PurchaseDate` >= p_from_date)
          AND (p_to_date IS NULL OR p.`PurchaseDate` < p_to_date)
          AND (p_search IS NULL OR p_search = '' OR
               LOWER(p.`PurchaseCode`) LIKE CONCAT('%', LOWER(p_search), '%') OR
               LOWER(p.`BillNumber`) LIKE CONCAT('%', LOWER(p_search), '%') OR
               LOWER(m.`FullName`) LIKE CONCAT('%', LOWER(p_search), '%') OR
               LOWER(m.`BusinessName`) LIKE CONCAT('%', LOWER(p_search), '%') OR
               LOWER(m.`MobileNumber`) LIKE CONCAT('%', LOWER(p_search), '%') OR
               LOWER(p.`CropName`) LIKE CONCAT('%', LOWER(p_search), '%'));
    END IF;

    SELECT COUNT(*) AS TotalCount FROM tmp_vendor_purchases;
    SELECT * FROM tmp_vendor_purchases ORDER BY `PurchaseDate` DESC, `Id` DESC LIMIT p_page_size OFFSET v_offset;
    DROP TEMPORARY TABLE IF EXISTS tmp_vendor_purchases;
END$$

-- ============================================================================
-- 10. Get Single Centralized Transaction By ID / TransactionId
-- ============================================================================
DROP PROCEDURE IF EXISTS `sp_VM_GetTransactionById`$$
CREATE PROCEDURE `sp_VM_GetTransactionById`(
    IN p_portal_role VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_user_id BIGINT,
    IN p_transaction_id VARCHAR(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
)
BEGIN
    DECLARE v_role VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT TRIM(COALESCE(p_portal_role, ''));
    DECLARE v_vendor_id BIGINT DEFAULT 0;
    DECLARE v_vendor_user_id BIGINT DEFAULT 0;
    DECLARE v_mob VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_clean_id VARCHAR(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT TRIM(COALESCE(p_transaction_id, ''));

    CALL `sp_VM_BackfillCentralizedTransactions`();

    IF LOWER(v_role) = 'vendor' THEN
        SELECT `Id`, `UserId` INTO v_vendor_id, v_vendor_user_id
          FROM `Vendors` WHERE `Id` = p_user_id OR `UserId` = p_user_id LIMIT 1;
        IF v_vendor_user_id IS NULL OR v_vendor_user_id = 0 THEN
            SET v_vendor_user_id = p_user_id;
        END IF;
        SELECT RIGHT(REGEXP_REPLACE(COALESCE(`Mobile`, ''), '[^0-9]', ''), 10)
          INTO v_mob FROM `Users` WHERE `Id` = v_vendor_user_id LIMIT 1;
    ELSE
        SELECT RIGHT(REGEXP_REPLACE(COALESCE(`Mobile`, ''), '[^0-9]', ''), 10)
          INTO v_mob FROM `Users` WHERE `Id` = p_user_id LIMIT 1;
    END IF;

    SELECT
        t.`id` AS Id,
        t.`transaction_id` AS TransactionId,
        t.`source_type` AS SourceType,
        t.`order_reference` AS OrderReference,
        CASE
            WHEN LOWER(v_role) = 'vendor' AND LOWER(t.`sender_role`) = 'vendor' THEN 'Outgoing'
            WHEN LOWER(v_role) = 'vendor' AND LOWER(t.`receiver_role`) = 'vendor' THEN 'Incoming'
            WHEN LOWER(v_role) = 'middleman' AND LOWER(t.`sender_role`) = 'middleman' THEN 'Outgoing'
            ELSE 'Incoming'
        END AS Direction,
        t.`sender_role` AS SenderRole,
        t.`sender_user_id` AS SenderUserId,
        t.`sender_entity_id` AS SenderEntityId,
        t.`sender_name` AS SenderName,
        t.`sender_code` AS SenderCode,
        t.`sender_mobile` AS SenderMobile,
        t.`receiver_role` AS ReceiverRole,
        t.`receiver_user_id` AS ReceiverUserId,
        t.`receiver_entity_id` AS ReceiverEntityId,
        t.`receiver_name` AS ReceiverName,
        t.`receiver_code` AS ReceiverCode,
        t.`receiver_mobile` AS ReceiverMobile,
        t.`product_name` AS ProductName,
        t.`variety` AS Variety,
        t.`quantity` AS Quantity,
        t.`unit` AS Unit,
        t.`unit_price` AS UnitPrice,
        t.`total_amount` AS TotalAmount,
        t.`paid_amount` AS PaidAmount,
        t.`outstanding_amount` AS OutstandingAmount,
        t.`transaction_status` AS TransactionStatus,
        t.`payment_status` AS PaymentStatus,
        t.`otp_status` AS OtpStatus,
        t.`rejection_reason` AS RejectionReason,
        t.`transaction_date` AS TransactionDate,
        t.`decision_at` AS DecisionAt
    FROM `vm_centralized_transactions` t
    WHERE (
        (v_clean_id REGEXP '^[0-9]+$' AND t.`id` = CAST(v_clean_id AS UNSIGNED))
        OR LOWER(TRIM(t.`transaction_id`)) = LOWER(v_clean_id)
    )
    AND (
        (LOWER(v_role) = 'vendor' AND (
            (LOWER(t.`sender_role`) = 'vendor' AND (t.`sender_entity_id` = v_vendor_id OR t.`sender_user_id` = v_vendor_user_id OR (v_mob <> '' AND RIGHT(REGEXP_REPLACE(COALESCE(t.`sender_mobile`, ''), '[^0-9]', ''), 10) = v_mob)))
            OR (LOWER(t.`receiver_role`) = 'vendor' AND (t.`receiver_entity_id` = v_vendor_id OR t.`receiver_user_id` = v_vendor_user_id OR (v_mob <> '' AND RIGHT(REGEXP_REPLACE(COALESCE(t.`receiver_mobile`, ''), '[^0-9]', ''), 10) = v_mob)))
        ))
        OR
        (LOWER(v_role) = 'middleman' AND (
            (LOWER(t.`sender_role`) = 'middleman' AND (t.`sender_user_id` = p_user_id OR t.`sender_entity_id` = p_user_id OR (v_mob <> '' AND RIGHT(REGEXP_REPLACE(COALESCE(t.`sender_mobile`, ''), '[^0-9]', ''), 10) = v_mob)))
            OR (LOWER(t.`receiver_role`) = 'middleman' AND (t.`receiver_user_id` = p_user_id OR (v_mob <> '' AND RIGHT(REGEXP_REPLACE(COALESCE(t.`receiver_mobile`, ''), '[^0-9]', ''), 10) = v_mob)))
        ))
    )
    LIMIT 1;
END$$

DELIMITER ;
