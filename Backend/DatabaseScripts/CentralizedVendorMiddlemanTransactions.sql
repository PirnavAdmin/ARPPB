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
-- 4. Backfill Existing & Live Inter-Portal Transactions (All 4 Portals)
--    Vendor <-> Middleman, Farmer <-> Middleman/Vendor/Customer,
--    Customer <-> Middleman/Vendor
-- ============================================================================
DROP PROCEDURE IF EXISTS `sp_VM_BackfillCentralizedTransactions`$$
CREATE PROCEDURE `sp_VM_BackfillCentralizedTransactions`()
BEGIN
    -- A. Vendor <-> Middleman (vendor_middleman_purchases + middleman_vendor_sales)
    INSERT INTO `vm_centralized_transactions` (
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
             ELSE COALESCE(NULLIF(TRIM(vp.`business_name`), ''), u_v.`FullName`, CONCAT('Vendor #', v.`Id`)) END,
        CASE WHEN mvs.`id` IS NOT NULL THEN COALESCE(mp.`MiddlemanPortalId`, vm.`MiddlemanCode`)
             ELSE COALESCE(v.`VendorCode`, vp.`vendor_code`) END,
        CASE WHEN mvs.`id` IS NOT NULL THEN vm.`MobileNumber` ELSE COALESCE(vp.`mobile`, u_v.`Mobile`) END,
        CASE WHEN mvs.`id` IS NOT NULL THEN 'Vendor' ELSE 'Middleman' END,
        CASE WHEN mvs.`id` IS NOT NULL THEN v.`UserId` ELSE COALESCE(u_m.`Id`, mp.`UserId`, mm.`UserId`) END,
        CASE WHEN mvs.`id` IS NOT NULL THEN v.`Id` ELSE vm.`Id` END,
        CASE WHEN mvs.`id` IS NOT NULL THEN COALESCE(NULLIF(TRIM(vp.`business_name`), ''), u_v.`FullName`, CONCAT('Vendor #', v.`Id`))
             ELSE COALESCE(NULLIF(TRIM(vm.`BusinessName`), ''), vm.`FullName`) END,
        CASE WHEN mvs.`id` IS NOT NULL THEN COALESCE(v.`VendorCode`, vp.`vendor_code`)
             ELSE COALESCE(mp.`MiddlemanPortalId`, vm.`MiddlemanCode`) END,
        CASE WHEN mvs.`id` IS NOT NULL THEN COALESCE(vp.`mobile`, u_v.`Mobile`) ELSE vm.`MobileNumber` END,
        p.`CropName`,
        COALESCE(NULLIF(TRIM(p.`CropVariety`), ''), 'Standard'),
        p.`Quantity`,
        COALESCE(NULLIF(TRIM(p.`Unit`), ''), 'Quintal'),
        p.`RatePerUnit`,
        p.`TotalAmount`,
        GREATEST(0, p.`TotalAmount` - p.`DueAmount`),
        GREATEST(0, p.`DueAmount`),
        COALESCE(NULLIF(TRIM(p.`OrderStatus`), ''),
                 CASE WHEN mvs.`id` IS NOT NULL AND LOWER(COALESCE(mvs.`otp_status`, '')) IN ('verified', 'confirmed') THEN 'Accepted'
                      WHEN LOWER(COALESCE(p.`PaymentStatus`, '')) = 'cancelled' THEN 'Rejected'
                      ELSE 'Pending' END),
        CASE WHEN LOWER(COALESCE(p.`PaymentStatus`, '')) = 'cancelled' THEN 'Cancelled'
             WHEN p.`DueAmount` <= 0.001 AND p.`TotalAmount` > 0 THEN 'Paid'
             WHEN (p.`TotalAmount` - p.`DueAmount`) > 0 THEN 'Partially Paid'
             ELSE 'Pending' END,
        COALESCE(o.`otp_status`, mvs.`otp_status`, 'Pending'),
        p.`RejectionReason`,
        p.`PurchaseDate`,
        p.`DecisionAt`,
        p.`CreatedAt`,
        UTC_TIMESTAMP(6)
    FROM `vendor_middleman_purchases` p
    INNER JOIN `vendor_middlemen` vm ON vm.`Id` = p.`MiddlemanId`
    INNER JOIN `Vendors` v ON v.`Id` = vm.`VendorId`
    LEFT JOIN `Users` u_v ON u_v.`Id` = v.`UserId`
    LEFT JOIN `vendor_profiles` vp ON vp.`vendor_id` = v.`Id`
    LEFT JOIN `middleman_vendor_sales` mvs ON LOWER(TRIM(mvs.`sale_id`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(p.`PurchaseCode`)) COLLATE utf8mb4_unicode_ci
    LEFT JOIN `MiddlemanProfiles` mp ON mp.`Id` = (
        SELECT mp2.`Id` FROM `MiddlemanProfiles` mp2
        WHERE RIGHT(REGEXP_REPLACE(COALESCE(mp2.`Mobile`, ''), '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci = RIGHT(REGEXP_REPLACE(COALESCE(vm.`MobileNumber`, ''), '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci
        ORDER BY mp2.`Id` LIMIT 1
    )
    LEFT JOIN `Middleman` mm ON mm.`Id` = (
        SELECT mm2.`Id` FROM `Middleman` mm2
        WHERE LOWER(TRIM(COALESCE(mm2.`MiddlemanPortalId`, ''))) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(COALESCE(vm.`MiddlemanCode`, ''))) COLLATE utf8mb4_unicode_ci
        ORDER BY mm2.`Id` LIMIT 1
    )
    LEFT JOIN `Users` u_m ON u_m.`Id` = (
        SELECT u2.`Id` FROM `Users` u2
        WHERE RIGHT(REGEXP_REPLACE(COALESCE(u2.`Mobile`, ''), '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci = RIGHT(REGEXP_REPLACE(COALESCE(vm.`MobileNumber`, ''), '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci
          AND LOWER(u2.`Role`) = 'middleman'
        ORDER BY u2.`Id` LIMIT 1
    )
    LEFT JOIN `vp_otp_confirmations` o ON o.`id` = (
        SELECT o2.`id` FROM `vp_otp_confirmations` o2
        WHERE o2.`vendor_id` = v.`Id`
          AND LOWER(TRIM(o2.`transaction_code`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(p.`PurchaseCode`)) COLLATE utf8mb4_unicode_ci
        ORDER BY o2.`id` DESC LIMIT 1
    )
    WHERE LOWER(COALESCE(p.`PaymentStatus`, '')) <> 'draft'
    ON DUPLICATE KEY UPDATE
        `sender_user_id` = COALESCE(VALUES(`sender_user_id`), `vm_centralized_transactions`.`sender_user_id`),
        `receiver_user_id` = COALESCE(VALUES(`receiver_user_id`), `vm_centralized_transactions`.`receiver_user_id`),
        `paid_amount` = VALUES(`paid_amount`),
        `outstanding_amount` = VALUES(`outstanding_amount`),
        `transaction_status` = VALUES(`transaction_status`),
        `payment_status` = VALUES(`payment_status`),
        `otp_status` = VALUES(`otp_status`),
        `rejection_reason` = COALESCE(VALUES(`rejection_reason`), `vm_centralized_transactions`.`rejection_reason`),
        `decision_at` = COALESCE(VALUES(`decision_at`), `vm_centralized_transactions`.`decision_at`),
        `updated_at` = UTC_TIMESTAMP(6);

    -- B. Middleman -> Farmer Purchases (middleman_purchases synced with farmer_sell_products/farmer_my_sales)
    INSERT INTO `vm_centralized_transactions` (
        `transaction_id`, `source_type`, `order_reference`,
        `sender_role`, `sender_user_id`, `sender_entity_id`, `sender_name`, `sender_code`, `sender_mobile`,
        `receiver_role`, `receiver_user_id`, `receiver_entity_id`, `receiver_name`, `receiver_code`, `receiver_mobile`,
        `product_name`, `variety`, `quantity`, `unit`, `unit_price`,
        `total_amount`, `paid_amount`, `outstanding_amount`,
        `transaction_status`, `payment_status`, `otp_status`, `rejection_reason`,
        `transaction_date`, `decision_at`, `created_at`, `updated_at`
    )
    SELECT
        mp.`purchase_code`,
        'MiddlemanPurchase',
        mp.`purchase_code`,
        'Middleman',
        mp.`middleman_id`,
        mp.`middleman_id`,
        COALESCE(NULLIF(TRIM(mprof.`RegisteredBusinessName`), ''), NULLIF(TRIM(mprof.`OwnerName`), ''), u_m.`FullName`, 'Middleman'),
        COALESCE(mprof.`MiddlemanPortalId`, CONCAT('MID-', mp.`middleman_id`)),
        COALESCE(mprof.`Mobile`, u_m.`Mobile`),
        'Farmer',
        f.`UserId`,
        f.`Id`,
        COALESCE(NULLIF(TRIM(f.`FarmName`), ''), u_f.`FullName`, mp.`farmer_name`, 'Farmer'),
        COALESCE(f.`FarmerCode`, mp.`farmer_id`),
        COALESCE(u_f.`Mobile`, f.`Mobile`, mp.`farmer_mobile`),
        mp.`crop_name`,
        COALESCE(NULLIF(TRIM(mp.`variety`), ''), 'Standard'),
        mp.`quantity`,
        COALESCE(NULLIF(TRIM(mp.`unit`), ''), 'Quintal'),
        mp.`rate`,
        mp.`total_amount`,
        CASE WHEN LOWER(COALESCE(fms.`payment_status`, '')) = 'paid' THEN COALESCE(fms.`total_revenue`, mp.`total_amount`) ELSE 0.00 END,
        CASE WHEN LOWER(COALESCE(fms.`payment_status`, '')) = 'paid' THEN 0.00 ELSE mp.`total_amount` END,
        CASE
            WHEN LOWER(COALESCE(fms.`status`, fsp.`status`, mp.`status`, '')) IN ('accepted', 'completed', 'processing', 'packed', 'shipped', 'delivered') THEN
                COALESCE(fms.`status`, fsp.`status`, mp.`status`)
            WHEN LOWER(COALESCE(fsp.`status`, mp.`status`, '')) = 'confirmed'
                 AND LOWER(COALESCE(fsp.`otp_status`, mp.`otp_status`, '')) IN ('verified', 'confirmed', 'not required', 'bypassed') THEN 'Accepted'
            WHEN LOWER(COALESCE(fsp.`status`, mp.`status`, '')) IN ('rejected', 'cancelled') THEN
                COALESCE(fsp.`status`, mp.`status`)
            ELSE 'Pending'
        END,
        COALESCE(NULLIF(TRIM(fms.`payment_status`), ''), 'Pending'),
        CASE
            WHEN LOWER(COALESCE(fsp.`otp_status`, mp.`otp_status`, '')) IN ('pending otp', 'pending', '') THEN 'Pending'
            ELSE COALESCE(fsp.`otp_status`, mp.`otp_status`)
        END,
        CASE WHEN LOWER(COALESCE(fsp.`status`, mp.`status`, '')) IN ('rejected', 'cancelled')
             THEN COALESCE(NULLIF(TRIM(fsp.`notes`), ''), mp.`notes`) ELSE NULL END,
        CAST(mp.`purchase_date` AS DATETIME(6)),
        COALESCE(fsp.`confirmed_at`, mp.`confirmation_date`),
        mp.`created_at`,
        UTC_TIMESTAMP(6)
    FROM `middleman_purchases` mp
    LEFT JOIN `Users` u_m ON u_m.`Id` = mp.`middleman_id`
    LEFT JOIN `MiddlemanProfiles` mprof ON mprof.`UserId` = mp.`middleman_id`
    LEFT JOIN `farmer_sell_products` fsp ON fsp.`id` = (
        SELECT fsp2.`id` FROM `farmer_sell_products` fsp2
        WHERE LOWER(TRIM(fsp2.`sale_code`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(mp.`purchase_code`)) COLLATE utf8mb4_unicode_ci
          AND fsp2.`is_active` = 1
        ORDER BY fsp2.`id` DESC LIMIT 1
    )
    LEFT JOIN `farmer_my_sales` fms ON fms.`id` = (
        SELECT fms2.`id` FROM `farmer_my_sales` fms2
        WHERE LOWER(TRIM(fms2.`sale_code`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(mp.`purchase_code`)) COLLATE utf8mb4_unicode_ci
          AND fms2.`is_active` = 1
        ORDER BY fms2.`id` DESC LIMIT 1
    )
    LEFT JOIN `Farmers` f ON f.`Id` = COALESCE(
        fsp.`farmer_id`,
        fms.`farmer_id`,
        (SELECT f2.`Id` FROM `Farmers` f2
         WHERE LOWER(TRIM(f2.`FarmerCode`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(mp.`farmer_id`)) COLLATE utf8mb4_unicode_ci
            OR (mp.`farmer_mobile` IS NOT NULL AND mp.`farmer_mobile` <> ''
                AND RIGHT(REGEXP_REPLACE(COALESCE(f2.`Mobile`, ''), '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci = RIGHT(REGEXP_REPLACE(mp.`farmer_mobile`, '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci)
         ORDER BY f2.`Id` LIMIT 1)
    )
    LEFT JOIN `Users` u_f ON u_f.`Id` = f.`UserId`
    WHERE LOWER(COALESCE(mp.`status`, '')) <> 'draft'
      AND TRIM(COALESCE(mp.`purchase_code`, '')) <> ''
    ON DUPLICATE KEY UPDATE
        `sender_user_id` = COALESCE(VALUES(`sender_user_id`), `vm_centralized_transactions`.`sender_user_id`),
        `receiver_user_id` = COALESCE(VALUES(`receiver_user_id`), `vm_centralized_transactions`.`receiver_user_id`),
        `receiver_entity_id` = COALESCE(VALUES(`receiver_entity_id`), `vm_centralized_transactions`.`receiver_entity_id`),
        `paid_amount` = VALUES(`paid_amount`),
        `outstanding_amount` = VALUES(`outstanding_amount`),
        `transaction_status` = VALUES(`transaction_status`),
        `payment_status` = VALUES(`payment_status`),
        `otp_status` = VALUES(`otp_status`),
        `rejection_reason` = COALESCE(VALUES(`rejection_reason`), `vm_centralized_transactions`.`rejection_reason`),
        `decision_at` = COALESCE(VALUES(`decision_at`), `vm_centralized_transactions`.`decision_at`),
        `updated_at` = UTC_TIMESTAMP(6);

    -- C. Customer -> Farmer Orders (customer_farmer_order_links + farmer_sell_products)
    INSERT INTO `vm_centralized_transactions` (
        `transaction_id`, `source_type`, `order_reference`,
        `sender_role`, `sender_user_id`, `sender_entity_id`, `sender_name`, `sender_code`, `sender_mobile`,
        `receiver_role`, `receiver_user_id`, `receiver_entity_id`, `receiver_name`, `receiver_code`, `receiver_mobile`,
        `product_name`, `variety`, `quantity`, `unit`, `unit_price`,
        `total_amount`, `paid_amount`, `outstanding_amount`,
        `transaction_status`, `payment_status`, `otp_status`, `rejection_reason`,
        `transaction_date`, `decision_at`, `created_at`, `updated_at`
    )
    SELECT
        fsp.`sale_code`,
        'CustomerFarmerOrder',
        COALESCE(l.`order_code`, fsp.`sale_code`),
        'Customer',
        l.`customer_user_id`,
        c.`Id`,
        COALESCE(NULLIF(TRIM(u_c.`FullName`), ''), fsp.`buyer_name`, 'Customer'),
        COALESCE(c.`CustomerCode`, CONCAT('CUST-', l.`customer_user_id`)),
        COALESCE(u_c.`Mobile`, fsp.`buyer_mobile`),
        'Farmer',
        f.`UserId`,
        f.`Id`,
        COALESCE(NULLIF(TRIM(f.`FarmName`), ''), u_f.`FullName`, 'Farmer'),
        f.`FarmerCode`,
        COALESCE(u_f.`Mobile`, f.`Mobile`),
        fsp.`crop_name`,
        COALESCE(NULLIF(TRIM(fsp.`crop_variety`), ''), 'Standard'),
        fsp.`selling_quantity`,
        COALESCE(NULLIF(TRIM(fsp.`unit`), ''), 'Quintal'),
        fsp.`price_per_unit`,
        fsp.`total_amount`,
        CASE WHEN LOWER(COALESCE(fms.`payment_status`, '')) = 'paid' THEN fsp.`total_amount` ELSE 0.00 END,
        CASE WHEN LOWER(COALESCE(fms.`payment_status`, '')) = 'paid' THEN 0.00 ELSE fsp.`total_amount` END,
        CASE
            WHEN LOWER(COALESCE(fms.`status`, fsp.`status`, '')) IN ('new', 'pending', 'pending confirmation', 'pending otp confirmation') THEN 'Pending'
            ELSE COALESCE(fms.`status`, fsp.`status`)
        END,
        COALESCE(NULLIF(TRIM(fms.`payment_status`), ''), 'Pending'),
        COALESCE(NULLIF(TRIM(fsp.`otp_status`), ''), 'Pending'),
        CASE WHEN LOWER(COALESCE(fms.`status`, fsp.`status`, '')) IN ('rejected', 'cancelled')
             THEN COALESCE(NULLIF(TRIM(fms.`notes`), ''), fsp.`notes`) ELSE NULL END,
        fsp.`created_at`,
        COALESCE(fms.`confirmed_at`, fsp.`confirmed_at`),
        fsp.`created_at`,
        UTC_TIMESTAMP(6)
    FROM `customer_farmer_order_links` l
    INNER JOIN `farmer_sell_products` fsp ON fsp.`id` = l.`farmer_sell_product_id` AND fsp.`is_active` = 1
    INNER JOIN `Farmers` f ON f.`Id` = fsp.`farmer_id`
    LEFT JOIN `Users` u_f ON u_f.`Id` = f.`UserId`
    LEFT JOIN `Users` u_c ON u_c.`Id` = l.`customer_user_id`
    LEFT JOIN `Customers` c ON c.`UserId` = l.`customer_user_id`
    LEFT JOIN `farmer_my_sales` fms ON fms.`id` = COALESCE(
        l.`farmer_my_sale_id`,
        (SELECT fms2.`id` FROM `farmer_my_sales` fms2
         WHERE LOWER(TRIM(fms2.`sale_code`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(fsp.`sale_code`)) COLLATE utf8mb4_unicode_ci
           AND fms2.`is_active` = 1
         ORDER BY fms2.`id` DESC LIMIT 1)
    )
    WHERE TRIM(COALESCE(fsp.`sale_code`, '')) <> ''
    ON DUPLICATE KEY UPDATE
        `paid_amount` = VALUES(`paid_amount`),
        `outstanding_amount` = VALUES(`outstanding_amount`),
        `transaction_status` = VALUES(`transaction_status`),
        `payment_status` = VALUES(`payment_status`),
        `otp_status` = VALUES(`otp_status`),
        `rejection_reason` = COALESCE(VALUES(`rejection_reason`), `vm_centralized_transactions`.`rejection_reason`),
        `decision_at` = COALESCE(VALUES(`decision_at`), `vm_centralized_transactions`.`decision_at`),
        `updated_at` = UTC_TIMESTAMP(6);

    -- D. Vendor -> Farmer Direct Purchases (vendor_farmer_purchases not in farmer_sell_products)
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
        vfp.`PurchaseCode`,
        'VendorFarmerPurchase',
        COALESCE(NULLIF(TRIM(vfp.`BillNumber`), ''), vfp.`PurchaseCode`),
        'Vendor',
        v.`UserId`,
        v.`Id`,
        COALESCE(NULLIF(TRIM(vp.`business_name`), ''), u_v.`FullName`, CONCAT('Vendor #', v.`Id`)),
        COALESCE(v.`VendorCode`, vp.`vendor_code`),
        COALESCE(vp.`mobile`, u_v.`Mobile`),
        'Farmer',
        f.`UserId`,
        COALESCE(f.`Id`, vf.`Id`),
        COALESCE(NULLIF(TRIM(f.`FarmName`), ''), vf.`FullName`, 'Farmer'),
        COALESCE(f.`FarmerCode`, vf.`FarmerCode`),
        vf.`MobileNumber`,
        vfp.`CropName`,
        COALESCE(NULLIF(TRIM(vfp.`CropVariety`), ''), 'Standard'),
        vfp.`Quantity`,
        COALESCE(NULLIF(TRIM(vfp.`Unit`), ''), 'Quintal'),
        vfp.`RatePerUnit`,
        vfp.`TotalAmount`,
        GREATEST(0, vfp.`TotalAmount` - vfp.`DueAmount`),
        GREATEST(0, vfp.`DueAmount`),
        CASE WHEN LOWER(COALESCE(vfp.`PaymentStatus`, '')) = 'cancelled' THEN 'Rejected' ELSE 'Accepted' END,
        CASE WHEN LOWER(COALESCE(vfp.`PaymentStatus`, '')) = 'cancelled' THEN 'Cancelled'
             WHEN vfp.`DueAmount` <= 0.001 AND vfp.`TotalAmount` > 0 THEN 'Paid'
             WHEN (vfp.`TotalAmount` - vfp.`DueAmount`) > 0 THEN 'Partially Paid'
             ELSE 'Pending' END,
        'Not Required',
        NULL,
        vfp.`PurchaseDate`,
        vfp.`PurchaseDate`,
        vfp.`CreatedAt`,
        UTC_TIMESTAMP(6)
    FROM `vendor_farmer_purchases` vfp
    INNER JOIN `vendor_farmers` vf ON vf.`Id` = vfp.`FarmerId`
    INNER JOIN `Vendors` v ON v.`Id` = vf.`VendorId`
    LEFT JOIN `Users` u_v ON u_v.`Id` = v.`UserId`
    LEFT JOIN `vendor_profiles` vp ON vp.`vendor_id` = v.`Id`
    LEFT JOIN `Farmers` f ON f.`Id` = (
        SELECT f2.`Id` FROM `Farmers` f2
        LEFT JOIN `Users` uf2 ON uf2.`Id` = f2.`UserId`
        WHERE RIGHT(REGEXP_REPLACE(COALESCE(uf2.`Mobile`, f2.`Mobile`, ''), '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci =
              RIGHT(REGEXP_REPLACE(COALESCE(vf.`MobileNumber`, ''), '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci
        ORDER BY f2.`Id` LIMIT 1
    )
    WHERE LOWER(COALESCE(vfp.`PaymentStatus`, '')) <> 'draft'
      AND TRIM(COALESCE(vfp.`PurchaseCode`, '')) <> ''
      AND NOT EXISTS (
          SELECT 1 FROM `vm_centralized_transactions` existing
          WHERE LOWER(TRIM(existing.`transaction_id`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(vfp.`PurchaseCode`)) COLLATE utf8mb4_unicode_ci
      );

    -- E. Farmer-Initiated Direct Sell Orders (farmer_sell_products not in B/C)
    INSERT INTO `vm_centralized_transactions` (
        `transaction_id`, `source_type`, `order_reference`,
        `sender_role`, `sender_user_id`, `sender_entity_id`, `sender_name`, `sender_code`, `sender_mobile`,
        `receiver_role`, `receiver_user_id`, `receiver_entity_id`, `receiver_name`, `receiver_code`, `receiver_mobile`,
        `product_name`, `variety`, `quantity`, `unit`, `unit_price`,
        `total_amount`, `paid_amount`, `outstanding_amount`,
        `transaction_status`, `payment_status`, `otp_status`, `rejection_reason`,
        `transaction_date`, `decision_at`, `created_at`, `updated_at`
    )
    SELECT
        fsp.`sale_code`,
        'FarmerSale',
        fsp.`sale_code`,
        'Farmer',
        f.`UserId`,
        f.`Id`,
        COALESCE(NULLIF(TRIM(f.`FarmName`), ''), u_f.`FullName`, 'Farmer'),
        f.`FarmerCode`,
        COALESCE(u_f.`Mobile`, f.`Mobile`),
        CASE WHEN LOWER(fsp.`buyer_category`) = 'vendor' THEN 'Vendor'
             WHEN LOWER(fsp.`buyer_category`) = 'customer' THEN 'Customer'
             ELSE 'Middleman' END,
        u_rec.`Id`,
        CASE WHEN LOWER(fsp.`buyer_category`) = 'vendor' THEN v_rec.`Id`
             WHEN LOWER(fsp.`buyer_category`) = 'customer' THEN c_rec.`Id`
             ELSE u_rec.`Id` END,
        fsp.`buyer_name`,
        CASE WHEN LOWER(fsp.`buyer_category`) = 'vendor' THEN v_rec.`VendorCode`
             WHEN LOWER(fsp.`buyer_category`) = 'customer' THEN c_rec.`CustomerCode`
             ELSE mp_rec.`MiddlemanPortalId` END,
        fsp.`buyer_mobile`,
        fsp.`crop_name`,
        COALESCE(NULLIF(TRIM(fsp.`crop_variety`), ''), 'Standard'),
        fsp.`selling_quantity`,
        COALESCE(NULLIF(TRIM(fsp.`unit`), ''), 'Quintal'),
        fsp.`price_per_unit`,
        fsp.`total_amount`,
        CASE WHEN LOWER(COALESCE(fms.`payment_status`, '')) = 'paid' THEN fsp.`total_amount` ELSE 0.00 END,
        CASE WHEN LOWER(COALESCE(fms.`payment_status`, '')) = 'paid' THEN 0.00 ELSE fsp.`total_amount` END,
        CASE
            WHEN LOWER(COALESCE(fms.`status`, fsp.`status`, '')) IN ('new', 'pending', 'pending confirmation', 'pending otp confirmation') THEN 'Pending'
            WHEN LOWER(COALESCE(fsp.`status`, '')) = 'confirmed' AND LOWER(COALESCE(fsp.`otp_status`, '')) IN ('pending', '') THEN 'Pending'
            WHEN LOWER(COALESCE(fsp.`status`, '')) = 'confirmed' THEN 'Accepted'
            ELSE COALESCE(fms.`status`, fsp.`status`)
        END,
        COALESCE(NULLIF(TRIM(fms.`payment_status`), ''), 'Pending'),
        COALESCE(NULLIF(TRIM(fsp.`otp_status`), ''), 'Pending'),
        CASE WHEN LOWER(COALESCE(fms.`status`, fsp.`status`, '')) IN ('rejected', 'cancelled')
             THEN COALESCE(NULLIF(TRIM(fms.`notes`), ''), fsp.`notes`) ELSE NULL END,
        fsp.`created_at`,
        COALESCE(fms.`confirmed_at`, fsp.`confirmed_at`),
        fsp.`created_at`,
        UTC_TIMESTAMP(6)
    FROM `farmer_sell_products` fsp
    INNER JOIN `Farmers` f ON f.`Id` = fsp.`farmer_id`
    LEFT JOIN `Users` u_f ON u_f.`Id` = f.`UserId`
    LEFT JOIN `farmer_my_sales` fms ON fms.`id` = (
        SELECT fms2.`id` FROM `farmer_my_sales` fms2
        WHERE (fms2.`sell_product_id` = fsp.`id`
               OR LOWER(TRIM(fms2.`sale_code`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(fsp.`sale_code`)) COLLATE utf8mb4_unicode_ci)
          AND fms2.`is_active` = 1
        ORDER BY fms2.`id` DESC LIMIT 1
    )
    LEFT JOIN `Users` u_rec ON u_rec.`Id` = (
        SELECT u2.`Id` FROM `Users` u2
        WHERE LOWER(u2.`Role`) = CASE WHEN LOWER(fsp.`buyer_category`) = 'vendor' THEN 'vendor'
                                      WHEN LOWER(fsp.`buyer_category`) = 'customer' THEN 'customer'
                                      ELSE 'middleman' END
          AND RIGHT(REGEXP_REPLACE(COALESCE(u2.`Mobile`, ''), '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci =
              RIGHT(REGEXP_REPLACE(COALESCE(fsp.`buyer_mobile`, ''), '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci
        ORDER BY u2.`Id` LIMIT 1
    )
    LEFT JOIN `Vendors` v_rec ON v_rec.`UserId` = u_rec.`Id`
    LEFT JOIN `Customers` c_rec ON c_rec.`UserId` = u_rec.`Id`
    LEFT JOIN `MiddlemanProfiles` mp_rec ON mp_rec.`UserId` = u_rec.`Id`
    WHERE fsp.`is_active` = 1
      AND TRIM(COALESCE(fsp.`sale_code`, '')) <> ''
      AND NOT EXISTS (
          SELECT 1 FROM `middleman_purchases` mp_ex
          WHERE LOWER(TRIM(mp_ex.`purchase_code`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(fsp.`sale_code`)) COLLATE utf8mb4_unicode_ci
      )
      AND NOT EXISTS (
          SELECT 1 FROM `customer_farmer_order_links` cfol_ex
          WHERE cfol_ex.`farmer_sell_product_id` = fsp.`id`
      )
      AND NOT EXISTS (
          SELECT 1 FROM `vendor_farmer_purchases` vfp_ex
          WHERE LOWER(TRIM(vfp_ex.`PurchaseCode`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(fsp.`sale_code`)) COLLATE utf8mb4_unicode_ci
      )
    ON DUPLICATE KEY UPDATE
        `receiver_user_id` = COALESCE(VALUES(`receiver_user_id`), `vm_centralized_transactions`.`receiver_user_id`),
        `paid_amount` = VALUES(`paid_amount`),
        `outstanding_amount` = VALUES(`outstanding_amount`),
        `transaction_status` = VALUES(`transaction_status`),
        `payment_status` = VALUES(`payment_status`),
        `otp_status` = VALUES(`otp_status`),
        `rejection_reason` = COALESCE(VALUES(`rejection_reason`), `vm_centralized_transactions`.`rejection_reason`),
        `decision_at` = COALESCE(VALUES(`decision_at`), `vm_centralized_transactions`.`decision_at`),
        `updated_at` = UTC_TIMESTAMP(6);

    -- F. Customer <-> Middleman (middleman_sales where buyer_type = 'Customer')
    INSERT INTO `vm_centralized_transactions` (
        `transaction_id`, `source_type`, `order_reference`,
        `sender_role`, `sender_user_id`, `sender_entity_id`, `sender_name`, `sender_code`, `sender_mobile`,
        `receiver_role`, `receiver_user_id`, `receiver_entity_id`, `receiver_name`, `receiver_code`, `receiver_mobile`,
        `product_name`, `variety`, `quantity`, `unit`, `unit_price`,
        `total_amount`, `paid_amount`, `outstanding_amount`,
        `transaction_status`, `payment_status`, `otp_status`, `rejection_reason`,
        `transaction_date`, `decision_at`, `created_at`, `updated_at`
    )
    SELECT
        ms.`sale_code`,
        CASE WHEN LOWER(COALESCE(ms.`order_source`, '')) = 'customer portal' THEN 'CustomerMiddlemanOrder' ELSE 'MiddlemanCustomerSale' END,
        ms.`sale_code`,
        CASE WHEN LOWER(COALESCE(ms.`order_source`, '')) = 'customer portal' THEN 'Customer' ELSE 'Middleman' END,
        CASE WHEN LOWER(COALESCE(ms.`order_source`, '')) = 'customer portal' THEN COALESCE(u_c.`Id`, CASE WHEN ms.`buyer_id` REGEXP '^[0-9]+$' THEN CAST(ms.`buyer_id` AS UNSIGNED) ELSE NULL END) ELSE ms.`middleman_id` END,
        CASE WHEN LOWER(COALESCE(ms.`order_source`, '')) = 'customer portal' THEN c.`Id` ELSE ms.`middleman_id` END,
        CASE WHEN LOWER(COALESCE(ms.`order_source`, '')) = 'customer portal' THEN COALESCE(NULLIF(TRIM(u_c.`FullName`), ''), ms.`buyer_name`, 'Customer') ELSE COALESCE(NULLIF(TRIM(mprof.`RegisteredBusinessName`), ''), NULLIF(TRIM(mprof.`OwnerName`), ''), u_m.`FullName`, 'Middleman') END,
        CASE WHEN LOWER(COALESCE(ms.`order_source`, '')) = 'customer portal' THEN COALESCE(c.`CustomerCode`, CONCAT('CUST-', COALESCE(u_c.`Id`, ms.`buyer_id`))) ELSE COALESCE(mprof.`MiddlemanPortalId`, CONCAT('MID-', ms.`middleman_id`)) END,
        CASE WHEN LOWER(COALESCE(ms.`order_source`, '')) = 'customer portal' THEN COALESCE(u_c.`Mobile`, ms.`buyer_mobile`) ELSE COALESCE(mprof.`Mobile`, u_m.`Mobile`) END,
        CASE WHEN LOWER(COALESCE(ms.`order_source`, '')) = 'customer portal' THEN 'Middleman' ELSE 'Customer' END,
        CASE WHEN LOWER(COALESCE(ms.`order_source`, '')) = 'customer portal' THEN ms.`middleman_id` ELSE COALESCE(u_c.`Id`, CASE WHEN ms.`buyer_id` REGEXP '^[0-9]+$' THEN CAST(ms.`buyer_id` AS UNSIGNED) ELSE NULL END) END,
        CASE WHEN LOWER(COALESCE(ms.`order_source`, '')) = 'customer portal' THEN ms.`middleman_id` ELSE c.`Id` END,
        CASE WHEN LOWER(COALESCE(ms.`order_source`, '')) = 'customer portal' THEN COALESCE(NULLIF(TRIM(mprof.`RegisteredBusinessName`), ''), NULLIF(TRIM(mprof.`OwnerName`), ''), u_m.`FullName`, 'Middleman') ELSE COALESCE(NULLIF(TRIM(u_c.`FullName`), ''), ms.`buyer_name`, 'Customer') END,
        CASE WHEN LOWER(COALESCE(ms.`order_source`, '')) = 'customer portal' THEN COALESCE(mprof.`MiddlemanPortalId`, CONCAT('MID-', ms.`middleman_id`)) ELSE COALESCE(c.`CustomerCode`, CONCAT('CUST-', COALESCE(u_c.`Id`, ms.`buyer_id`))) END,
        CASE WHEN LOWER(COALESCE(ms.`order_source`, '')) = 'customer portal' THEN COALESCE(mprof.`Mobile`, u_m.`Mobile`) ELSE COALESCE(u_c.`Mobile`, ms.`buyer_mobile`) END,
        ms.`crop_name`,
        COALESCE(NULLIF(TRIM(ms.`variety`), ''), 'Standard'),
        ms.`quantity`,
        COALESCE(NULLIF(TRIM(ms.`unit`), ''), 'Quintal'),
        ms.`price_per_unit`,
        ms.`total_amount`,
        CASE WHEN LOWER(COALESCE(ms.`status`, '')) IN ('completed', 'accepted', 'confirmed') THEN ms.`total_amount` ELSE 0.00 END,
        CASE WHEN LOWER(COALESCE(ms.`status`, '')) IN ('completed', 'accepted', 'confirmed') THEN 0.00 ELSE ms.`total_amount` END,
        CASE
            WHEN LOWER(COALESCE(ms.`status`, '')) IN ('pending', 'pending confirmation', 'pending otp confirmation', 'new') THEN 'Pending'
            WHEN LOWER(COALESCE(ms.`status`, '')) = 'confirmed' THEN 'Accepted'
            ELSE ms.`status`
        END,
        CASE WHEN LOWER(COALESCE(ms.`status`, '')) IN ('rejected', 'cancelled') THEN 'Cancelled'
             WHEN LOWER(COALESCE(ms.`status`, '')) IN ('completed', 'accepted', 'confirmed') THEN 'Paid'
             ELSE 'Pending' END,
        COALESCE(NULLIF(TRIM(mc.`otp_status`), ''), ms.`otp_status`, 'Pending'),
        ms.`rejection_reason`,
        CAST(ms.`sale_date` AS DATETIME(6)),
        COALESCE(ms.`decision_at`, ms.`confirmation_date`),
        ms.`created_at`,
        UTC_TIMESTAMP(6)
    FROM `middleman_sales` ms
    LEFT JOIN `Users` u_m ON u_m.`Id` = ms.`middleman_id`
    LEFT JOIN `MiddlemanProfiles` mprof ON mprof.`UserId` = ms.`middleman_id`
    LEFT JOIN `Users` u_c ON u_c.`Id` = (
        CASE WHEN ms.`buyer_id` REGEXP '^[0-9]+$' THEN CAST(ms.`buyer_id` AS UNSIGNED)
             ELSE (SELECT u2.`Id` FROM `Users` u2
                   WHERE LOWER(u2.`Role`) = 'customer'
                     AND ms.`buyer_mobile` IS NOT NULL AND ms.`buyer_mobile` <> ''
                     AND RIGHT(REGEXP_REPLACE(COALESCE(u2.`Mobile`, ''), '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci =
                         RIGHT(REGEXP_REPLACE(ms.`buyer_mobile`, '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci
                   ORDER BY u2.`Id` LIMIT 1)
        END
    )
    LEFT JOIN `Customers` c ON c.`UserId` = u_c.`Id`
    LEFT JOIN `middleman_confirmations` mc ON mc.`id` = (
        SELECT mc2.`id` FROM `middleman_confirmations` mc2
        WHERE LOWER(TRIM(mc2.`transaction_id`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(ms.`sale_code`)) COLLATE utf8mb4_unicode_ci
        ORDER BY mc2.`id` DESC LIMIT 1
    )
    WHERE LOWER(COALESCE(ms.`buyer_type`, '')) = 'customer'
      AND LOWER(COALESCE(ms.`status`, '')) <> 'draft'
      AND TRIM(COALESCE(ms.`sale_code`, '')) <> ''
    ON DUPLICATE KEY UPDATE
        `transaction_status` = VALUES(`transaction_status`),
        `payment_status` = VALUES(`payment_status`),
        `otp_status` = VALUES(`otp_status`),
        `rejection_reason` = COALESCE(VALUES(`rejection_reason`), `vm_centralized_transactions`.`rejection_reason`),
        `decision_at` = COALESCE(VALUES(`decision_at`), `vm_centralized_transactions`.`decision_at`),
        `updated_at` = UTC_TIMESTAMP(6);

    -- G. Customer -> Vendor Orders (vp_sales + vp_sale_items + vp_otp_confirmations)
    INSERT INTO `vm_centralized_transactions` (
        `transaction_id`, `source_type`, `order_reference`,
        `sender_role`, `sender_user_id`, `sender_entity_id`, `sender_name`, `sender_code`, `sender_mobile`,
        `receiver_role`, `receiver_user_id`, `receiver_entity_id`, `receiver_name`, `receiver_code`, `receiver_mobile`,
        `product_name`, `variety`, `quantity`, `unit`, `unit_price`,
        `total_amount`, `paid_amount`, `outstanding_amount`,
        `transaction_status`, `payment_status`, `otp_status`, `rejection_reason`,
        `transaction_date`, `decision_at`, `created_at`, `updated_at`
    )
    SELECT
        COALESCE(NULLIF(TRIM(s.`sale_code`), ''), s.`order_code`),
        'CustomerVendorOrder',
        s.`order_code`,
        'Customer',
        s.`customer_user_id`,
        c.`Id`,
        COALESCE(NULLIF(TRIM(s.`customer_name`), ''), u_c.`FullName`, 'Customer'),
        COALESCE(c.`CustomerCode`, s.`customer_code`, CONCAT('CUST-', s.`customer_user_id`)),
        COALESCE(NULLIF(TRIM(s.`customer_mobile`), ''), u_c.`Mobile`),
        'Vendor',
        v.`UserId`,
        v.`Id`,
        COALESCE(NULLIF(TRIM(vp.`business_name`), ''), u_v.`FullName`, CONCAT('Vendor #', v.`Id`)),
        COALESCE(v.`VendorCode`, vp.`vendor_code`),
        COALESCE(vp.`mobile`, u_v.`Mobile`),
        COALESCE(it.`product_name`, 'Processed Commodity'),
        COALESCE(it.`batch_code`, 'Standard'),
        COALESCE(it.`qty`, 1.00),
        COALESCE(it.`unit`, 'Quintal'),
        CASE WHEN COALESCE(it.`qty`, 0) > 0 THEN ROUND(s.`total_amount` / it.`qty`, 2) ELSE COALESCE(it.`unit_price`, s.`total_amount`) END,
        s.`total_amount`,
        s.`amount_received`,
        GREATEST(0, s.`total_amount` - s.`amount_received`),
        CASE
            WHEN LOWER(COALESCE(s.`order_status`, '')) = 'new' THEN 'Pending'
            WHEN LOWER(COALESCE(s.`order_status`, '')) = 'confirmed' AND LOWER(COALESCE(o.`otp_status`, s.`otp_status`, '')) = 'verified' THEN 'Accepted'
            WHEN LOWER(COALESCE(s.`order_status`, '')) = 'confirmed' THEN 'Pending'
            WHEN LOWER(COALESCE(s.`order_status`, '')) = 'processing' THEN 'Accepted'
            ELSE s.`order_status`
        END,
        CASE
            WHEN LOWER(COALESCE(s.`order_status`, '')) IN ('cancelled', 'rejected') THEN 'Cancelled'
            WHEN LOWER(COALESCE(s.`payment_status`, '')) = 'paid' OR (s.`total_amount` > 0 AND s.`amount_received` >= s.`total_amount`) THEN 'Paid'
            WHEN s.`amount_received` > 0 OR LOWER(COALESCE(s.`payment_status`, '')) IN ('partial', 'partially paid') THEN 'Partially Paid'
            ELSE 'Pending'
        END,
        CASE
            WHEN LOWER(COALESCE(o.`otp_status`, s.`otp_status`, '')) IN ('notsent', 'not sent', '') THEN 'Pending'
            ELSE COALESCE(o.`otp_status`, s.`otp_status`)
        END,
        s.`cancel_reason`,
        CAST(s.`sale_date` AS DATETIME(6)),
        COALESCE(o.`confirmed_at`, CASE WHEN LOWER(COALESCE(s.`order_status`, '')) <> 'new' THEN s.`updated_at` ELSE NULL END),
        s.`created_at`,
        UTC_TIMESTAMP(6)
    FROM `vp_sales` s
    INNER JOIN `Vendors` v ON v.`Id` = s.`vendor_id`
    LEFT JOIN `Users` u_v ON u_v.`Id` = v.`UserId`
    LEFT JOIN `vendor_profiles` vp ON vp.`vendor_id` = v.`Id`
    LEFT JOIN `Users` u_c ON u_c.`Id` = s.`customer_user_id`
    LEFT JOIN `Customers` c ON c.`UserId` = s.`customer_user_id`
    LEFT JOIN `vp_otp_confirmations` o ON o.`id` = (
        SELECT o2.`id` FROM `vp_otp_confirmations` o2
        WHERE o2.`sale_id` = s.`id`
        ORDER BY o2.`id` DESC LIMIT 1
    )
    LEFT JOIN (
        SELECT
            si.`sale_id`,
            CASE WHEN COUNT(*) > 1 THEN CONCAT(MIN(si.`product_name`), ' (+', COUNT(*) - 1, ' more)') ELSE MIN(si.`product_name`) END AS `product_name`,
            MIN(NULLIF(TRIM(si.`batch_code`), '')) AS `batch_code`,
            SUM(si.`quantity`) AS `qty`,
            MIN(si.`unit`) AS `unit`,
            MIN(si.`price_per_unit`) AS `unit_price`
        FROM `vp_sale_items` si
        GROUP BY si.`sale_id`
    ) it ON it.`sale_id` = s.`id`
    WHERE LOWER(COALESCE(s.`order_status`, '')) <> 'draft'
      AND s.`customer_user_id` > 0
      AND TRIM(COALESCE(NULLIF(TRIM(s.`sale_code`), ''), s.`order_code`, '')) <> ''
    ON DUPLICATE KEY UPDATE
        `paid_amount` = VALUES(`paid_amount`),
        `outstanding_amount` = VALUES(`outstanding_amount`),
        `transaction_status` = VALUES(`transaction_status`),
        `payment_status` = VALUES(`payment_status`),
        `otp_status` = VALUES(`otp_status`),
        `rejection_reason` = COALESCE(VALUES(`rejection_reason`), `vm_centralized_transactions`.`rejection_reason`),
        `decision_at` = COALESCE(VALUES(`decision_at`), `vm_centralized_transactions`.`decision_at`),
        `updated_at` = UTC_TIMESTAMP(6);

    -- H. Customer -> Middleman Orders stored in vp_sales (vendor_id = 0, middleman_id > 0)
    INSERT INTO `vm_centralized_transactions` (
        `transaction_id`, `source_type`, `order_reference`,
        `sender_role`, `sender_user_id`, `sender_entity_id`, `sender_name`, `sender_code`, `sender_mobile`,
        `receiver_role`, `receiver_user_id`, `receiver_entity_id`, `receiver_name`, `receiver_code`, `receiver_mobile`,
        `product_name`, `variety`, `quantity`, `unit`, `unit_price`,
        `total_amount`, `paid_amount`, `outstanding_amount`,
        `transaction_status`, `payment_status`, `otp_status`, `rejection_reason`,
        `transaction_date`, `decision_at`, `created_at`, `updated_at`
    )
    SELECT
        COALESCE(NULLIF(TRIM(s.`sale_code`), ''), s.`order_code`),
        'CustomerMiddlemanOrder',
        s.`order_code`,
        'Customer',
        s.`customer_user_id`,
        c.`Id`,
        COALESCE(NULLIF(TRIM(s.`customer_name`), ''), u_c.`FullName`, 'Customer'),
        COALESCE(c.`CustomerCode`, s.`customer_code`, CONCAT('CUST-', s.`customer_user_id`)),
        COALESCE(NULLIF(TRIM(s.`customer_mobile`), ''), u_c.`Mobile`),
        'Middleman',
        s.`middleman_id`,
        mp.`Id`,
        COALESCE(NULLIF(TRIM(mp.`RegisteredBusinessName`), ''), NULLIF(TRIM(mp.`OwnerName`), ''), u_m.`FullName`, CONCAT('Middleman #', s.`middleman_id`)),
        COALESCE(mp.`MiddlemanPortalId`, CONCAT('MID-', s.`middleman_id`)),
        COALESCE(mp.`Mobile`, u_m.`Mobile`),
        COALESCE(it.`product_name`, 'Agricultural Commodity'),
        COALESCE(it.`batch_code`, 'Standard'),
        COALESCE(it.`qty`, 1.00),
        COALESCE(it.`unit`, 'Quintal'),
        CASE WHEN COALESCE(it.`qty`, 0) > 0 THEN ROUND(s.`total_amount` / it.`qty`, 2) ELSE COALESCE(it.`unit_price`, s.`total_amount`) END,
        s.`total_amount`,
        s.`amount_received`,
        GREATEST(0, s.`total_amount` - s.`amount_received`),
        CASE
            WHEN LOWER(COALESCE(s.`order_status`, '')) IN ('new', 'pending', 'pending confirmation') THEN 'Pending'
            WHEN LOWER(COALESCE(s.`order_status`, '')) IN ('accepted', 'confirmed', 'processing', 'packed', 'shipped', 'delivered', 'completed') THEN 'Accepted'
            WHEN LOWER(COALESCE(s.`order_status`, '')) IN ('rejected', 'cancelled') THEN 'Rejected'
            ELSE s.`order_status`
        END,
        CASE
            WHEN LOWER(COALESCE(s.`order_status`, '')) IN ('cancelled', 'rejected') THEN 'Cancelled'
            WHEN LOWER(COALESCE(s.`payment_status`, '')) = 'paid' OR (s.`total_amount` > 0 AND s.`amount_received` >= s.`total_amount`) THEN 'Paid'
            WHEN s.`amount_received` > 0 OR LOWER(COALESCE(s.`payment_status`, '')) IN ('partial', 'partially paid') THEN 'Partially Paid'
            ELSE 'Pending'
        END,
        CASE
            WHEN LOWER(COALESCE(o.`otp_status`, s.`otp_status`, '')) IN ('notsent', 'not sent', '') THEN 'Pending'
            ELSE COALESCE(o.`otp_status`, s.`otp_status`)
        END,
        s.`cancel_reason`,
        CAST(s.`sale_date` AS DATETIME(6)),
        COALESCE(o.`confirmed_at`, CASE WHEN LOWER(COALESCE(s.`order_status`, '')) NOT IN ('new', 'pending') THEN s.`updated_at` ELSE NULL END),
        s.`created_at`,
        UTC_TIMESTAMP(6)
    FROM `vp_sales` s
    LEFT JOIN `Users` u_m ON u_m.`Id` = s.`middleman_id`
    LEFT JOIN `MiddlemanProfiles` mp ON mp.`UserId` = s.`middleman_id`
    LEFT JOIN `Users` u_c ON u_c.`Id` = s.`customer_user_id`
    LEFT JOIN `Customers` c ON c.`UserId` = s.`customer_user_id`
    LEFT JOIN `vp_otp_confirmations` o ON o.`id` = (
        SELECT o2.`id` FROM `vp_otp_confirmations` o2
        WHERE o2.`sale_id` = s.`id`
        ORDER BY o2.`id` DESC LIMIT 1
    )
    LEFT JOIN (
        SELECT
            si.`sale_id`,
            CASE WHEN COUNT(*) > 1 THEN CONCAT(MIN(si.`product_name`), ' (+', COUNT(*) - 1, ' more)') ELSE MIN(si.`product_name`) END AS `product_name`,
            MIN(NULLIF(TRIM(si.`batch_code`), '')) AS `batch_code`,
            SUM(si.`quantity`) AS `qty`,
            MIN(si.`unit`) AS `unit`,
            MIN(si.`price_per_unit`) AS `unit_price`
        FROM `vp_sale_items` si
        GROUP BY si.`sale_id`
    ) it ON it.`sale_id` = s.`id`
    WHERE s.`vendor_id` = 0
      AND s.`middleman_id` > 0
      AND LOWER(COALESCE(s.`order_status`, '')) <> 'draft'
      AND s.`customer_user_id` > 0
      AND TRIM(COALESCE(NULLIF(TRIM(s.`sale_code`), ''), s.`order_code`, '')) <> ''
      AND NOT EXISTS (
          SELECT 1 FROM `middleman_sales` ms2
          WHERE ms2.`middleman_id` = s.`middleman_id`
            AND LOWER(TRIM(ms2.`sale_code`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(s.`sale_code`)) COLLATE utf8mb4_unicode_ci
      )
    ON DUPLICATE KEY UPDATE
        `paid_amount` = VALUES(`paid_amount`),
        `outstanding_amount` = VALUES(`outstanding_amount`),
        `transaction_status` = VALUES(`transaction_status`),
        `payment_status` = VALUES(`payment_status`),
        `otp_status` = VALUES(`otp_status`),
        `rejection_reason` = COALESCE(VALUES(`rejection_reason`), `vm_centralized_transactions`.`rejection_reason`),
        `decision_at` = COALESCE(VALUES(`decision_at`), `vm_centralized_transactions`.`decision_at`),
        `updated_at` = UTC_TIMESTAMP(6);
END$$

-- ============================================================================
-- 5. Unified Query Across All 4 Portals (Vendor, Middleman, Farmer, Customer)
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
    DECLARE v_role VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT LOWER(TRIM(COALESCE(p_portal_role, '')));
    DECLARE v_entity_id BIGINT DEFAULT 0;
    DECLARE v_resolved_user_id BIGINT DEFAULT p_user_id;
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

    IF v_role = 'vendor' THEN
        SELECT `Id`, `UserId` INTO v_entity_id, v_resolved_user_id
          FROM `Vendors` WHERE `Id` = p_user_id OR `UserId` = p_user_id LIMIT 1;
        IF v_resolved_user_id IS NULL OR v_resolved_user_id = 0 THEN
            SET v_resolved_user_id = p_user_id;
        END IF;
        SELECT RIGHT(REGEXP_REPLACE(COALESCE(u.`Mobile` COLLATE utf8mb4_unicode_ci, vp.`mobile` COLLATE utf8mb4_unicode_ci, ''), '[^0-9]', ''), 10)
          INTO v_mob
          FROM `Users` u
          LEFT JOIN `vendor_profiles` vp ON vp.`vendor_id` = v_entity_id
         WHERE u.`Id` = v_resolved_user_id LIMIT 1;
    ELSEIF v_role = 'farmer' THEN
        SELECT `Id`, `UserId` INTO v_entity_id, v_resolved_user_id
          FROM `Farmers` WHERE `UserId` = p_user_id OR `Id` = p_user_id LIMIT 1;
        IF v_resolved_user_id IS NULL OR v_resolved_user_id = 0 THEN
            SET v_resolved_user_id = p_user_id;
        END IF;
        SELECT RIGHT(REGEXP_REPLACE(COALESCE(u.`Mobile` COLLATE utf8mb4_unicode_ci, f.`Mobile` COLLATE utf8mb4_unicode_ci, ''), '[^0-9]', ''), 10)
          INTO v_mob
          FROM `Users` u
          LEFT JOIN `Farmers` f ON f.`Id` = v_entity_id
         WHERE u.`Id` = v_resolved_user_id LIMIT 1;
    ELSEIF v_role = 'customer' THEN
        SELECT `Id`, `UserId` INTO v_entity_id, v_resolved_user_id
          FROM `Customers` WHERE `UserId` = p_user_id OR `Id` = p_user_id LIMIT 1;
        IF v_resolved_user_id IS NULL OR v_resolved_user_id = 0 THEN
            SET v_resolved_user_id = p_user_id;
        END IF;
        SELECT RIGHT(REGEXP_REPLACE(COALESCE(`Mobile` COLLATE utf8mb4_unicode_ci, ''), '[^0-9]', ''), 10)
          INTO v_mob FROM `Users` WHERE `Id` = v_resolved_user_id LIMIT 1;
    ELSE
        SELECT `Id` INTO v_entity_id FROM `MiddlemanProfiles` WHERE `UserId` = p_user_id LIMIT 1;
        SET v_resolved_user_id = p_user_id;
        SELECT RIGHT(REGEXP_REPLACE(COALESCE(u.`Mobile` COLLATE utf8mb4_unicode_ci, mp.`Mobile` COLLATE utf8mb4_unicode_ci, ''), '[^0-9]', ''), 10)
          INTO v_mob
          FROM `Users` u
          LEFT JOIN `MiddlemanProfiles` mp ON mp.`UserId` = u.`Id`
         WHERE u.`Id` = p_user_id LIMIT 1;
    END IF;

    DROP TEMPORARY TABLE IF EXISTS tmp_vm_scoped;
    CREATE TEMPORARY TABLE tmp_vm_scoped ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci AS
    SELECT
        t.*,
        CAST(
            CASE
                WHEN LOWER(t.`sender_role`) = v_role THEN 'Outgoing'
                ELSE 'Incoming'
            END AS CHAR(20)
        ) COLLATE utf8mb4_unicode_ci AS `direction`
    FROM `vm_centralized_transactions` t
    WHERE (
        (LOWER(t.`sender_role`) = v_role AND (
            t.`sender_user_id` = v_resolved_user_id
            OR t.`sender_user_id` = p_user_id
            OR (v_entity_id > 0 AND t.`sender_entity_id` = v_entity_id)
            OR (v_mob <> '' AND RIGHT(REGEXP_REPLACE(COALESCE(t.`sender_mobile`, ''), '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci = v_mob)
        ))
        OR
        (LOWER(t.`receiver_role`) = v_role AND (
            t.`receiver_user_id` = v_resolved_user_id
            OR t.`receiver_user_id` = p_user_id
            OR (v_entity_id > 0 AND t.`receiver_entity_id` = v_entity_id)
            OR (v_mob <> '' AND RIGHT(REGEXP_REPLACE(COALESCE(t.`receiver_mobile`, ''), '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci = v_mob)
        ))
    );

    -- Summary Result Set
    SELECT
        COUNT(*) AS TotalCount,
        COALESCE(SUM(CASE WHEN LOWER(`transaction_status`) IN ('pending', 'new', 'pending confirmation', 'pending otp confirmation') THEN 1 ELSE 0 END), 0) AS PendingCount,
        COALESCE(SUM(CASE WHEN LOWER(`transaction_status`) IN ('accepted', 'confirmed', 'processing', 'packed', 'shipped', 'delivered', 'completed') THEN 1 ELSE 0 END), 0) AS AcceptedCount,
        COALESCE(SUM(CASE WHEN LOWER(`transaction_status`) IN ('rejected', 'cancelled') THEN 1 ELSE 0 END), 0) AS RejectedCount,
        COALESCE(SUM(CASE WHEN `direction` = 'Incoming' THEN 1 ELSE 0 END), 0) AS IncomingCount,
        COALESCE(SUM(CASE WHEN `direction` = 'Outgoing' THEN 1 ELSE 0 END), 0) AS OutgoingCount,
        COALESCE(SUM(CASE WHEN LOWER(`transaction_status`) NOT IN ('rejected', 'cancelled') THEN `total_amount` ELSE 0 END), 0) AS TotalVolume,
        COALESCE(SUM(CASE WHEN LOWER(`transaction_status`) NOT IN ('rejected', 'cancelled') THEN `paid_amount` ELSE 0 END), 0) AS TotalPaid,
        COALESCE(SUM(CASE WHEN LOWER(`transaction_status`) NOT IN ('rejected', 'cancelled') THEN `outstanding_amount` ELSE 0 END), 0) AS TotalOutstanding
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
        (SELECT mp.`UserId` FROM `MiddlemanProfiles` mp WHERE (v_mm_norm_mob <> '' AND RIGHT(REGEXP_REPLACE(COALESCE(mp.`Mobile`, ''), '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci = v_mm_norm_mob) OR (v_mid_code <> '' AND LOWER(TRIM(mp.`MiddlemanPortalId`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_mid_code)) COLLATE utf8mb4_unicode_ci) LIMIT 1),
        (SELECT u.`Id` FROM `Users` u WHERE u.`Role` = 2 AND v_mm_norm_mob <> '' AND RIGHT(REGEXP_REPLACE(COALESCE(u.`Mobile`, ''), '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci = v_mm_norm_mob LIMIT 1)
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
    SELECT v.`UserId`, COALESCE(v.`VendorCode`, vp.`vendor_code`, CONCAT('VEN-', v.`Id`)),
           COALESCE(NULLIF(TRIM(vp.`business_name`), ''), u.`FullName`, 'Vendor'),
           COALESCE(vp.`mobile`, u.`Mobile`, '')
      INTO v_vendor_user_id, v_vendor_code, v_vendor_name, v_vendor_mob
      FROM `Vendors` v
      LEFT JOIN `Users` u ON u.`Id` = v.`UserId`
      LEFT JOIN `vendor_profiles` vp ON vp.`vendor_id` = v.`Id`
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
    DECLARE v_mm_avail DECIMAL(18,2) DEFAULT 0.00;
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

    SELECT RIGHT(REGEXP_REPLACE(COALESCE(`Mobile`, ''), '[^0-9]', ''), 10)
      INTO v_mm_mob_user FROM `Users` WHERE `Id` = p_middleman_user_id LIMIT 1;

    SELECT RIGHT(REGEXP_REPLACE(COALESCE(`Mobile`, ''), '[^0-9]', ''), 10), COALESCE(`MiddlemanPortalId`, '')
      INTO v_mm_mob_prof, v_mm_code_prof FROM `MiddlemanProfiles` WHERE `UserId` = p_middleman_user_id LIMIT 1;

    SELECT `Id`, COALESCE(`MiddlemanPortalId`, '')
      INTO v_mm_row_id, v_mm_code_tbl FROM `Middleman` WHERE `UserId` = p_middleman_user_id LIMIT 1;

    START TRANSACTION;

    SELECT p.`Id`, p.`PurchaseCode`, COALESCE(NULLIF(TRIM(p.`OrderStatus`), ''), 'Pending'),
           p.`MiddlemanId`, vm.`VendorId`,
           COALESCE(NULLIF(TRIM(vm.`BusinessName`), ''), vm.`FullName`), vm.`MiddlemanCode`, vm.`MobileNumber`,
           p.`CropName`, COALESCE(NULLIF(TRIM(p.`CropVariety`), ''), 'Standard'),
           p.`Quantity`, COALESCE(NULLIF(TRIM(p.`Unit`), ''), 'Quintal'),
           p.`RatePerUnit`, p.`TotalAmount`, p.`DueAmount`, p.`PaymentStatus`, p.`PurchaseDate`
      INTO v_order_id, v_order_code, v_existing_status,
           v_mid_id, v_vendor_id,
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

    IF LOWER(COALESCE(v_existing_status, 'Pending')) <> 'pending' THEN
        ROLLBACK;
        SET v_msg = CONCAT('409|Only pending orders can be accepted. This order is already ', v_existing_status, '.');
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = v_msg;
    END IF;

    SET v_paid = GREATEST(0.00, v_total - v_due);
    SET v_now = UTC_TIMESTAMP(6);

    -- 1. Update existing vendor_middleman_purchases atomically
    UPDATE `vendor_middleman_purchases`
       SET `OrderStatus` = 'Accepted',
           `RejectionReason` = NULL,
           `DecisionAt` = v_now,
           `DecisionByUserId` = p_middleman_user_id
     WHERE `Id` = v_order_id
       AND LOWER(COALESCE(NULLIF(TRIM(`OrderStatus`), ''), 'Pending')) = 'pending';

    IF ROW_COUNT() = 0 THEN
        ROLLBACK;
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '409|Order is no longer pending.';
    END IF;

    -- 2. Deduct Middleman Inventory FIFO when matching stock is available (idempotent & atomic)
    SELECT COALESCE(SUM(`available_quantity`), 0) INTO v_mm_avail
      FROM `middleman_inventory`
     WHERE `middleman_id` = p_middleman_user_id
       AND LOWER(TRIM(`crop_name`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_crop_name)) COLLATE utf8mb4_unicode_ci
       AND LOWER(TRIM(COALESCE(NULLIF(`crop_variety`, ''), 'Standard'))) COLLATE utf8mb4_unicode_ci =
           LOWER(TRIM(COALESCE(NULLIF(v_crop_variety, ''), 'Standard'))) COLLATE utf8mb4_unicode_ci
       AND LOWER(TRIM(REPLACE(`unit`, 's', ''))) COLLATE utf8mb4_unicode_ci =
           LOWER(TRIM(REPLACE(COALESCE(NULLIF(v_unit, ''), 'Quintal'), 's', ''))) COLLATE utf8mb4_unicode_ci;

    IF v_mm_avail >= v_qty THEN
        CALL `sp_MiddlemanConsumeInventoryForSale`(
            p_middleman_user_id, v_order_code, 'VENDOR_SALE',
            v_crop_name, v_crop_variety, v_qty, v_unit
        );
    END IF;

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
    SELECT v.`UserId`, COALESCE(v.`VendorCode`, vp.`vendor_code`, CONCAT('VEN-', v.`Id`)),
           COALESCE(NULLIF(TRIM(vp.`business_name`), ''), u.`FullName`, 'Vendor'),
           COALESCE(vp.`mobile`, u.`Mobile`, '')
      INTO v_vendor_user_id, v_vendor_code, v_vendor_name, v_vendor_mob
      FROM `Vendors` v
      LEFT JOIN `Users` u ON u.`Id` = v.`UserId`
      LEFT JOIN `vendor_profiles` vp ON vp.`vendor_id` = v.`Id`
     WHERE v.`Id` = v_vendor_id
     LIMIT 1;

    -- 5. Keep existing vendor_middleman_purchases as single source of truth (no duplicate row in middleman_vendor_sales)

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

    SELECT RIGHT(REGEXP_REPLACE(COALESCE(`Mobile`, ''), '[^0-9]', ''), 10)
      INTO v_mm_mob_user FROM `Users` WHERE `Id` = p_middleman_user_id LIMIT 1;

    SELECT RIGHT(REGEXP_REPLACE(COALESCE(`Mobile`, ''), '[^0-9]', ''), 10), COALESCE(`MiddlemanPortalId`, '')
      INTO v_mm_mob_prof, v_mm_code_prof FROM `MiddlemanProfiles` WHERE `UserId` = p_middleman_user_id LIMIT 1;

    SELECT `Id`, COALESCE(`MiddlemanPortalId`, '')
      INTO v_mm_row_id, v_mm_code_tbl FROM `Middleman` WHERE `UserId` = p_middleman_user_id LIMIT 1;

    START TRANSACTION;

    SELECT p.`Id`, p.`PurchaseCode`, vm.`VendorId`, COALESCE(NULLIF(TRIM(p.`OrderStatus`), ''), 'Pending')
      INTO v_order_id, v_order_code, v_vendor_id, v_existing_status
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

    IF LOWER(COALESCE(v_existing_status, 'Pending')) <> 'pending' THEN
        ROLLBACK;
        SET v_msg = CONCAT('409|Only pending orders can be rejected. This order is already ', v_existing_status, '.');
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = v_msg;
    END IF;

    SET v_now = UTC_TIMESTAMP(6);

    UPDATE `vendor_middleman_purchases`
       SET `OrderStatus` = 'Rejected',
           `RejectionReason` = v_clean_reason,
           `DecisionAt` = v_now,
           `DecisionByUserId` = p_middleman_user_id,
           `PaymentStatus` = 'Cancelled',
           `DueAmount` = 0.00
     WHERE `Id` = v_order_id
       AND LOWER(COALESCE(NULLIF(TRIM(`OrderStatus`), ''), 'Pending')) = 'pending';

    IF ROW_COUNT() = 0 THEN
        ROLLBACK;
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '409|Order is no longer pending.';
    END IF;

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
               COALESCE(NULLIF(TRIM(p.`OrderStatus`), ''), 'Pending'),
               p.`RejectionReason`,
               p.`DecisionAt`,
               p.`PurchaseDate`, p.`CreatedAt`
        FROM `vendor_middleman_purchases` p
        INNER JOIN `vendor_middlemen` m ON p.`MiddlemanId` = m.`Id`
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
    DECLARE v_role VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT LOWER(TRIM(COALESCE(p_portal_role, '')));
    DECLARE v_entity_id BIGINT DEFAULT 0;
    DECLARE v_resolved_user_id BIGINT DEFAULT p_user_id;
    DECLARE v_mob VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_clean_id VARCHAR(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT TRIM(COALESCE(p_transaction_id, ''));

    CALL `sp_VM_BackfillCentralizedTransactions`();

    IF v_role = 'vendor' THEN
        SELECT `Id`, `UserId` INTO v_entity_id, v_resolved_user_id
          FROM `Vendors` WHERE `Id` = p_user_id OR `UserId` = p_user_id LIMIT 1;
        IF v_resolved_user_id IS NULL OR v_resolved_user_id = 0 THEN
            SET v_resolved_user_id = p_user_id;
        END IF;
        SELECT RIGHT(REGEXP_REPLACE(COALESCE(u.`Mobile` COLLATE utf8mb4_unicode_ci, vp.`mobile` COLLATE utf8mb4_unicode_ci, ''), '[^0-9]', ''), 10)
          INTO v_mob
          FROM `Users` u
          LEFT JOIN `vendor_profiles` vp ON vp.`vendor_id` = v_entity_id
         WHERE u.`Id` = v_resolved_user_id LIMIT 1;
    ELSEIF v_role = 'farmer' THEN
        SELECT `Id`, `UserId` INTO v_entity_id, v_resolved_user_id
          FROM `Farmers` WHERE `UserId` = p_user_id OR `Id` = p_user_id LIMIT 1;
        IF v_resolved_user_id IS NULL OR v_resolved_user_id = 0 THEN
            SET v_resolved_user_id = p_user_id;
        END IF;
        SELECT RIGHT(REGEXP_REPLACE(COALESCE(u.`Mobile` COLLATE utf8mb4_unicode_ci, f.`Mobile` COLLATE utf8mb4_unicode_ci, ''), '[^0-9]', ''), 10)
          INTO v_mob
          FROM `Users` u
          LEFT JOIN `Farmers` f ON f.`Id` = v_entity_id
         WHERE u.`Id` = v_resolved_user_id LIMIT 1;
    ELSEIF v_role = 'customer' THEN
        SELECT `Id`, `UserId` INTO v_entity_id, v_resolved_user_id
          FROM `Customers` WHERE `UserId` = p_user_id OR `Id` = p_user_id LIMIT 1;
        IF v_resolved_user_id IS NULL OR v_resolved_user_id = 0 THEN
            SET v_resolved_user_id = p_user_id;
        END IF;
        SELECT RIGHT(REGEXP_REPLACE(COALESCE(`Mobile` COLLATE utf8mb4_unicode_ci, ''), '[^0-9]', ''), 10)
          INTO v_mob FROM `Users` WHERE `Id` = v_resolved_user_id LIMIT 1;
    ELSE
        SELECT `Id` INTO v_entity_id FROM `MiddlemanProfiles` WHERE `UserId` = p_user_id LIMIT 1;
        SET v_resolved_user_id = p_user_id;
        SELECT RIGHT(REGEXP_REPLACE(COALESCE(u.`Mobile` COLLATE utf8mb4_unicode_ci, mp.`Mobile` COLLATE utf8mb4_unicode_ci, ''), '[^0-9]', ''), 10)
          INTO v_mob
          FROM `Users` u
          LEFT JOIN `MiddlemanProfiles` mp ON mp.`UserId` = u.`Id`
         WHERE u.`Id` = p_user_id LIMIT 1;
    END IF;

    SELECT
        t.`id` AS Id,
        t.`transaction_id` AS TransactionId,
        t.`source_type` AS SourceType,
        t.`order_reference` AS OrderReference,
        CASE
            WHEN LOWER(t.`sender_role`) = v_role THEN 'Outgoing'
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
        OR LOWER(TRIM(COALESCE(t.`order_reference`, ''))) = LOWER(v_clean_id)
    )
    AND (
        (LOWER(t.`sender_role`) = v_role AND (
            t.`sender_user_id` = v_resolved_user_id
            OR t.`sender_user_id` = p_user_id
            OR (v_entity_id > 0 AND t.`sender_entity_id` = v_entity_id)
            OR (v_mob <> '' AND RIGHT(REGEXP_REPLACE(COALESCE(t.`sender_mobile`, ''), '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci = v_mob)
        ))
        OR
        (LOWER(t.`receiver_role`) = v_role AND (
            t.`receiver_user_id` = v_resolved_user_id
            OR t.`receiver_user_id` = p_user_id
            OR (v_entity_id > 0 AND t.`receiver_entity_id` = v_entity_id)
            OR (v_mob <> '' AND RIGHT(REGEXP_REPLACE(COALESCE(t.`receiver_mobile`, ''), '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci = v_mob)
        ))
    )
    LIMIT 1;
END$$

DELIMITER ;
