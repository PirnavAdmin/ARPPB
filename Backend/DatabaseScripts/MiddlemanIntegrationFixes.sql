-- ============================================================================
-- MiddlemanIntegrationFixes.sql
-- Stored Procedures and Schema Updates for:
--   1. Middleman Business Logo persistence (MiddlemanProfiles.BusinessLogoUrl)
--   2. Safe Delete SPs (Farmers, Vendors, Customers, Inventory Batches, Ledger)
--   3. Draft Lifecycle SPs (Update & Delete Draft Purchases / Vendor Sales / Customer Sales)
--   4. Partner History SPs (Vendor History & Customer History)
--   5. Existing pending plaintext vp_otp_confirmations.otp_hash normalization
-- ============================================================================

DELIMITER $$

-- ----------------------------------------------------------------------------
-- 1. Ensure MiddlemanProfiles.BusinessLogoUrl supports large Data URLs / URLs
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_EnsureMiddlemanIntegrationSchema`$$
CREATE PROCEDURE `sp_EnsureMiddlemanIntegrationSchema`()
BEGIN
    IF EXISTS (
        SELECT 1 FROM information_schema.COLUMNS
        WHERE TABLE_SCHEMA = DATABASE()
          AND TABLE_NAME = 'MiddlemanProfiles'
          AND COLUMN_NAME = 'BusinessLogoUrl'
          AND DATA_TYPE IN ('varchar', 'char')
    ) THEN
        ALTER TABLE `MiddlemanProfiles` MODIFY COLUMN `BusinessLogoUrl` LONGTEXT NULL;
    END IF;

    -- Normalize any legacy 6-digit plaintext otp_hash in vp_otp_confirmations to SHA2-256
    -- so sp_vp_otp_verify succeeds on previously created Vendor/Customer OTP rows
    UPDATE `vp_otp_confirmations`
       SET `otp_hash` = LOWER(SHA2(TRIM(`otp_hash`), 256)),
           `updated_at` = UTC_TIMESTAMP(6)
     WHERE `otp_hash` IS NOT NULL
       AND LOCATE(':', `otp_hash`) = 0
       AND CHAR_LENGTH(TRIM(`otp_hash`)) = 6
       AND TRIM(`otp_hash`) REGEXP '^[0-9]{6}$';
END$$

CALL `sp_EnsureMiddlemanIntegrationSchema`()$$
DROP PROCEDURE IF EXISTS `sp_EnsureMiddlemanIntegrationSchema`$$

-- ----------------------------------------------------------------------------
-- 2. Profile Business Logo Update Stored Procedure
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_Middleman_UpdateBusinessLogo`$$
CREATE PROCEDURE `sp_Middleman_UpdateBusinessLogo`(
    IN `p_profile_id` BIGINT,
    IN `p_user_id` BIGINT,
    IN `p_logo_url` LONGTEXT CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
)
BEGIN
    UPDATE `MiddlemanProfiles`
       SET `BusinessLogoUrl` = NULLIF(TRIM(`p_logo_url`), ''),
           `UpdatedAt` = UTC_TIMESTAMP(6)
     WHERE `UserId` = `p_user_id`
       AND (`Id` = `p_profile_id` OR `p_profile_id` <= 0);
END$$

-- ----------------------------------------------------------------------------
-- 3. Safe Delete Stored Procedures (Farmers, Vendors, Customers, Inventory, Ledger)
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_Middleman_DeleteFarmer`$$
CREATE PROCEDURE `sp_Middleman_DeleteFarmer`(
    IN `p_middleman_id` BIGINT,
    IN `p_farmer_id` VARCHAR(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
)
BEGIN
    DECLARE v_row_id BIGINT DEFAULT 0;
    DECLARE v_code VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_name VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_ref_count INT DEFAULT 0;

    SELECT `id`, `farmer_code`, `name`
      INTO v_row_id, v_code, v_name
      FROM `middleman_farmers`
     WHERE `middleman_id` = `p_middleman_id`
       AND (`farmer_code` = `p_farmer_id` OR CAST(`id` AS CHAR) = `p_farmer_id`)
     LIMIT 1;

    IF v_row_id = 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '404|Farmer not found or belongs to Portal Users (cannot be deleted here).';
    END IF;

    SELECT (
        (SELECT COUNT(*) FROM `middleman_purchases`
          WHERE `middleman_id` = `p_middleman_id`
            AND (`farmer_id` = v_code OR `farmer_id` = CAST(v_row_id AS CHAR)))
        +
        (SELECT COUNT(*) FROM `middleman_ledger`
          WHERE `middleman_id` = `p_middleman_id`
            AND `party_category` = 'Farmer'
            AND (`party_id` = v_code OR `party_id` = CAST(v_row_id AS CHAR)))
    ) INTO v_ref_count;

    IF v_ref_count > 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '409|Cannot delete farmer with existing purchases or ledger entries. Set status to Inactive instead.';
    END IF;

    DELETE FROM `middleman_farmers` WHERE `id` = v_row_id AND `middleman_id` = `p_middleman_id`;
    SELECT v_row_id AS deleted_id, v_code AS deleted_code, v_name AS deleted_name;
END$$

DROP PROCEDURE IF EXISTS `sp_Middleman_DeleteVendor`$$
CREATE PROCEDURE `sp_Middleman_DeleteVendor`(
    IN `p_middleman_id` BIGINT,
    IN `p_vendor_id` VARCHAR(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
)
BEGIN
    DECLARE v_row_id BIGINT DEFAULT 0;
    DECLARE v_code VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_name VARCHAR(255) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_ref_count INT DEFAULT 0;

    SELECT `id`, `vendor_id`, `business_name`
      INTO v_row_id, v_code, v_name
      FROM `middleman_vendors`
     WHERE `middleman_id` = `p_middleman_id`
       AND (`vendor_id` = `p_vendor_id` OR CAST(`id` AS CHAR) = `p_vendor_id`)
     LIMIT 1;

    IF v_row_id = 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '404|Vendor not found or belongs to Portal Vendors (cannot be deleted here).';
    END IF;

    SELECT (
        (SELECT COUNT(*) FROM `middleman_vendor_sales`
          WHERE `middleman_id` = `p_middleman_id`
            AND (`vendor_id` = v_code OR `vendor_id` = CAST(v_row_id AS CHAR)))
        +
        (SELECT COUNT(*) FROM `middleman_ledger`
          WHERE `middleman_id` = `p_middleman_id`
            AND `party_category` = 'Vendor'
            AND (`party_id` = v_code OR `party_id` = CAST(v_row_id AS CHAR)))
    ) INTO v_ref_count;

    IF v_ref_count > 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '409|Cannot delete vendor with existing sales or ledger entries. Set status to Inactive instead.';
    END IF;

    DELETE FROM `middleman_vendors` WHERE `id` = v_row_id AND `middleman_id` = `p_middleman_id`;
    SELECT v_row_id AS deleted_id, v_code AS deleted_code, v_name AS deleted_name;
END$$

DROP PROCEDURE IF EXISTS `sp_Middleman_DeleteCustomer`$$
CREATE PROCEDURE `sp_Middleman_DeleteCustomer`(
    IN `p_middleman_id` BIGINT,
    IN `p_customer_id` VARCHAR(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
)
BEGIN
    DECLARE v_row_id BIGINT DEFAULT 0;
    DECLARE v_code VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_name VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_ref_count INT DEFAULT 0;

    SELECT `id`, `customer_id`, `name`
      INTO v_row_id, v_code, v_name
      FROM `middleman_customers`
     WHERE `middleman_id` = `p_middleman_id`
       AND (`customer_id` = `p_customer_id` OR CAST(`id` AS CHAR) = `p_customer_id`)
     LIMIT 1;

    IF v_row_id = 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '404|Customer not found or belongs to Portal Customers (cannot be deleted here).';
    END IF;

    SELECT (
        (SELECT COUNT(*) FROM `middleman_sales`
          WHERE `middleman_id` = `p_middleman_id`
            AND `buyer_type` = 'Customer'
            AND (`buyer_id` = v_code OR `buyer_id` = CAST(v_row_id AS CHAR)))
        +
        (SELECT COUNT(*) FROM `middleman_ledger`
          WHERE `middleman_id` = `p_middleman_id`
            AND `party_category` = 'Customer'
            AND (`party_id` = v_code OR `party_id` = CAST(v_row_id AS CHAR)))
    ) INTO v_ref_count;

    IF v_ref_count > 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '409|Cannot delete customer with existing orders or ledger entries. Set status to Inactive instead.';
    END IF;

    DELETE FROM `middleman_customers` WHERE `id` = v_row_id AND `middleman_id` = `p_middleman_id`;
    SELECT v_row_id AS deleted_id, v_code AS deleted_code, v_name AS deleted_name;
END$$

DROP PROCEDURE IF EXISTS `sp_Middleman_DeleteInventoryBatch`$$
CREATE PROCEDURE `sp_Middleman_DeleteInventoryBatch`(
    IN `p_middleman_id` BIGINT,
    IN `p_batch_id` VARCHAR(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
)
BEGIN
    DECLARE v_row_id BIGINT DEFAULT 0;
    DECLARE v_code VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_sold DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_mov_count INT DEFAULT 0;

    SELECT `id`, `stock_code`, `sold_quantity`
      INTO v_row_id, v_code, v_sold
      FROM `middleman_inventory`
     WHERE `middleman_id` = `p_middleman_id`
       AND (`stock_code` = `p_batch_id` OR CAST(`id` AS CHAR) = `p_batch_id`)
     LIMIT 1;

    IF v_row_id = 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '404|Inventory batch not found.';
    END IF;

    SELECT COUNT(*) INTO v_mov_count
      FROM `middleman_inventory_movements`
     WHERE `inventory_id` = v_row_id;

    IF v_sold > 0 OR v_mov_count > 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '409|Cannot delete inventory batch that has sales or stock movement history.';
    END IF;

    DELETE FROM `middleman_inventory` WHERE `id` = v_row_id AND `middleman_id` = `p_middleman_id`;
    SELECT v_row_id AS deleted_id, v_code AS deleted_code;
END$$

DROP PROCEDURE IF EXISTS `sp_Middleman_DeleteLedgerEntry`$$
CREATE PROCEDURE `sp_Middleman_DeleteLedgerEntry`(
    IN `p_middleman_id` BIGINT,
    IN `p_ledger_id` BIGINT
)
BEGIN
    DECLARE v_exists INT DEFAULT 0;
    DECLARE v_settled DECIMAL(14,2) DEFAULT 0.00;
    DECLARE v_txn_id VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_status VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_pmt_count INT DEFAULT 0;
    DECLARE v_trade_count INT DEFAULT 0;

    SELECT COUNT(*), MAX(`settled_amount`), MAX(`transaction_id`), MAX(`status`)
      INTO v_exists, v_settled, v_txn_id, v_status
      FROM `middleman_ledger`
     WHERE `id` = `p_ledger_id` AND `middleman_id` = `p_middleman_id`;

    IF v_exists = 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '404|Ledger entry not found.';
    END IF;

    SELECT COUNT(*) INTO v_pmt_count
      FROM `middleman_payments`
     WHERE `middleman_id` = `p_middleman_id` AND `ledger_id` = `p_ledger_id`;

    IF v_settled > 0 OR v_pmt_count > 0 OR LOWER(COALESCE(v_status, '')) = 'paid' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '409|Cannot delete a ledger entry that already has recorded settlement payments.';
    END IF;

    IF v_txn_id IS NOT NULL AND v_txn_id <> '' THEN
        SELECT (
            (SELECT COUNT(*) FROM `middleman_purchases` WHERE `middleman_id` = `p_middleman_id` AND `purchase_code` = v_txn_id)
            +
            (SELECT COUNT(*) FROM `middleman_vendor_sales` WHERE `middleman_id` = `p_middleman_id` AND `sale_id` = v_txn_id)
            +
            (SELECT COUNT(*) FROM `middleman_sales` WHERE `middleman_id` = `p_middleman_id` AND `sale_code` = v_txn_id)
        ) INTO v_trade_count;

        IF v_trade_count > 0 THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '409|Trade-linked ledger vouchers cannot be deleted directly.';
        END IF;
    END IF;

    DELETE FROM `middleman_ledger` WHERE `id` = `p_ledger_id` AND `middleman_id` = `p_middleman_id`;
    SELECT `p_ledger_id` AS deleted_id;
END$$

-- ----------------------------------------------------------------------------
-- 4. Draft Update & Delete Stored Procedures (Purchases, Vendor Sales, Customer Sales)
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_Middleman_UpdateDraftPurchase`$$
CREATE PROCEDURE `sp_Middleman_UpdateDraftPurchase`(
    IN `p_middleman_id` BIGINT,
    IN `p_purchase_id` VARCHAR(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN `p_farmer_id` VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN `p_farmer_name` VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN `p_farmer_mobile` VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN `p_crop_name` VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN `p_variety` VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN `p_quality_grade` VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN `p_quantity` DECIMAL(18,2),
    IN `p_unit` VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN `p_rate` DECIMAL(18,2),
    IN `p_subtotal` DECIMAL(18,2),
    IN `p_transport` DECIMAL(18,2),
    IN `p_loading` DECIMAL(18,2),
    IN `p_other` DECIMAL(18,2),
    IN `p_additional` DECIMAL(18,2),
    IN `p_total` DECIMAL(18,2),
    IN `p_purchase_date` DATETIME,
    IN `p_expected_payment_date` DATETIME,
    IN `p_pickup_location` VARCHAR(255) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN `p_delivery_date` DATETIME,
    IN `p_status` VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN `p_otp_status` VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN `p_notes` TEXT CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
)
BEGIN
    DECLARE v_row_id BIGINT DEFAULT 0;
    DECLARE v_curr_status VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_curr_otp VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;

    SELECT `id`, `status`, `otp_status`
      INTO v_row_id, v_curr_status, v_curr_otp
      FROM `middleman_purchases`
     WHERE `middleman_id` = `p_middleman_id`
       AND (`purchase_code` = `p_purchase_id` OR CAST(`id` AS CHAR) = `p_purchase_id`)
     LIMIT 1
     FOR UPDATE;

    IF v_row_id = 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '404|Purchase draft not found.';
    END IF;

    IF LOWER(COALESCE(v_curr_status, '')) <> 'draft' AND LOWER(COALESCE(v_curr_otp, '')) <> 'draft' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '409|Only draft purchases can be edited.';
    END IF;

    UPDATE `middleman_purchases`
       SET `farmer_id` = COALESCE(`p_farmer_id`, ''),
           `farmer_name` = COALESCE(`p_farmer_name`, 'Unknown Farmer'),
           `farmer_mobile` = `p_farmer_mobile`,
           `crop_name` = COALESCE(`p_crop_name`, ''),
           `variety` = COALESCE(NULLIF(`p_variety`, ''), 'Standard'),
           `quality_grade` = COALESCE(NULLIF(`p_quality_grade`, ''), 'Grade A'),
           `quantity` = `p_quantity`,
           `unit` = COALESCE(NULLIF(`p_unit`, ''), 'Quintal'),
           `rate` = `p_rate`,
           `subtotal` = `p_subtotal`,
           `transportation_charges` = `p_transport`,
           `loading_charges` = `p_loading`,
           `other_charges` = `p_other`,
           `additional_charges` = `p_additional`,
           `total_amount` = `p_total`,
           `purchase_date` = `p_purchase_date`,
           `expected_payment_date` = `p_expected_payment_date`,
           `pickup_location` = `p_pickup_location`,
           `delivery_date` = `p_delivery_date`,
           `status` = `p_status`,
           `otp_status` = `p_otp_status`,
           `notes` = `p_notes`,
           `updated_at` = UTC_TIMESTAMP(6)
     WHERE `id` = v_row_id;

    SELECT v_row_id AS updated_id;
END$$

DROP PROCEDURE IF EXISTS `sp_Middleman_DeleteDraftPurchase`$$
CREATE PROCEDURE `sp_Middleman_DeleteDraftPurchase`(
    IN `p_middleman_id` BIGINT,
    IN `p_purchase_id` VARCHAR(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
)
BEGIN
    DECLARE v_row_id BIGINT DEFAULT 0;
    DECLARE v_curr_status VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_curr_otp VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;

    SELECT `id`, `status`, `otp_status`
      INTO v_row_id, v_curr_status, v_curr_otp
      FROM `middleman_purchases`
     WHERE `middleman_id` = `p_middleman_id`
       AND (`purchase_code` = `p_purchase_id` OR CAST(`id` AS CHAR) = `p_purchase_id`)
     LIMIT 1;

    IF v_row_id = 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '404|Purchase draft not found.';
    END IF;

    IF LOWER(COALESCE(v_curr_status, '')) <> 'draft' AND LOWER(COALESCE(v_curr_otp, '')) <> 'draft' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '409|Only draft purchases can be deleted.';
    END IF;

    DELETE FROM `middleman_purchases` WHERE `id` = v_row_id AND `middleman_id` = `p_middleman_id`;
    SELECT v_row_id AS deleted_id;
END$$

DROP PROCEDURE IF EXISTS `sp_Middleman_UpdateDraftVendorSale`$$
CREATE PROCEDURE `sp_Middleman_UpdateDraftVendorSale`(
    IN `p_middleman_id` BIGINT,
    IN `p_sale_id` VARCHAR(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN `p_vendor_id` VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN `p_vendor_name` VARCHAR(255) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN `p_owner_name` VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN `p_mobile` VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN `p_business_name` VARCHAR(255) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN `p_crop_name` VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN `p_variety` VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN `p_quality_grade` VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN `p_quantity` DECIMAL(18,2),
    IN `p_unit` VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN `p_rate` DECIMAL(18,2),
    IN `p_subtotal` DECIMAL(18,2),
    IN `p_transport` DECIMAL(18,2),
    IN `p_other` DECIMAL(18,2),
    IN `p_total` DECIMAL(18,2),
    IN `p_sales_date` DATETIME,
    IN `p_expected_delivery_date` DATETIME,
    IN `p_expected_payment_date` DATETIME,
    IN `p_delivery_location` VARCHAR(255) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN `p_status` VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN `p_otp_status` VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN `p_notes` TEXT CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
)
BEGIN
    DECLARE v_row_id BIGINT DEFAULT 0;
    DECLARE v_curr_status VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_curr_otp VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;

    SELECT `id`, `status`, `otp_status`
      INTO v_row_id, v_curr_status, v_curr_otp
      FROM `middleman_vendor_sales`
     WHERE `middleman_id` = `p_middleman_id`
       AND (`sale_id` = `p_sale_id` OR CAST(`id` AS CHAR) = `p_sale_id`)
     LIMIT 1
     FOR UPDATE;

    IF v_row_id = 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '404|Vendor sale draft not found.';
    END IF;

    IF LOWER(COALESCE(v_curr_status, '')) <> 'draft' AND LOWER(COALESCE(v_curr_otp, '')) <> 'draft' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '409|Only draft vendor sales can be edited.';
    END IF;

    UPDATE `middleman_vendor_sales`
       SET `vendor_id` = COALESCE(`p_vendor_id`, ''),
           `vendor_name` = COALESCE(`p_vendor_name`, 'Registered Buyer'),
           `owner_name` = `p_owner_name`,
           `mobile` = `p_mobile`,
           `business_name` = COALESCE(`p_business_name`, `p_vendor_name`),
           `crop_name` = COALESCE(`p_crop_name`, ''),
           `variety` = COALESCE(NULLIF(`p_variety`, ''), 'Standard'),
           `quality_grade` = COALESCE(NULLIF(`p_quality_grade`, ''), 'Grade A'),
           `quantity` = `p_quantity`,
           `unit` = COALESCE(NULLIF(`p_unit`, ''), 'Quintal'),
           `rate` = `p_rate`,
           `subtotal` = `p_subtotal`,
           `transportation_charges` = `p_transport`,
           `other_charges` = `p_other`,
           `total_amount` = `p_total`,
           `sales_date` = `p_sales_date`,
           `expected_delivery_date` = `p_expected_delivery_date`,
           `expected_payment_date` = `p_expected_payment_date`,
           `delivery_location` = `p_delivery_location`,
           `status` = `p_status`,
           `otp_status` = `p_otp_status`,
           `notes` = `p_notes`,
           `updated_at` = UTC_TIMESTAMP(6)
     WHERE `id` = v_row_id;

    SELECT v_row_id AS updated_id;
END$$

DROP PROCEDURE IF EXISTS `sp_Middleman_DeleteDraftVendorSale`$$
CREATE PROCEDURE `sp_Middleman_DeleteDraftVendorSale`(
    IN `p_middleman_id` BIGINT,
    IN `p_sale_id` VARCHAR(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
)
BEGIN
    DECLARE v_row_id BIGINT DEFAULT 0;
    DECLARE v_curr_status VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_curr_otp VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;

    SELECT `id`, `status`, `otp_status`
      INTO v_row_id, v_curr_status, v_curr_otp
      FROM `middleman_vendor_sales`
     WHERE `middleman_id` = `p_middleman_id`
       AND (`sale_id` = `p_sale_id` OR CAST(`id` AS CHAR) = `p_sale_id`)
     LIMIT 1;

    IF v_row_id = 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '404|Vendor sale draft not found.';
    END IF;

    IF LOWER(COALESCE(v_curr_status, '')) <> 'draft' AND LOWER(COALESCE(v_curr_otp, '')) <> 'draft' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '409|Only draft vendor sales can be deleted.';
    END IF;

    DELETE FROM `middleman_vendor_sales` WHERE `id` = v_row_id AND `middleman_id` = `p_middleman_id`;
    SELECT v_row_id AS deleted_id;
END$$

DROP PROCEDURE IF EXISTS `sp_Middleman_UpdateDraftCustomerSale`$$
CREATE PROCEDURE `sp_Middleman_UpdateDraftCustomerSale`(
    IN `p_middleman_id` BIGINT,
    IN `p_sale_id` VARCHAR(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN `p_buyer_id` VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN `p_buyer_name` VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN `p_buyer_mobile` VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN `p_crop_name` VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN `p_variety` VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN `p_quality_grade` VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN `p_quantity` DECIMAL(18,2),
    IN `p_unit` VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN `p_rate` DECIMAL(18,2),
    IN `p_subtotal` DECIMAL(18,2),
    IN `p_delivery_charges` DECIMAL(18,2),
    IN `p_delivery_address` VARCHAR(255) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN `p_total` DECIMAL(18,2),
    IN `p_sale_date` DATETIME,
    IN `p_expected_payment_date` DATETIME,
    IN `p_expected_delivery_date` DATETIME,
    IN `p_status` VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN `p_otp_status` VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN `p_notes` TEXT CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
)
BEGIN
    DECLARE v_row_id BIGINT DEFAULT 0;
    DECLARE v_curr_status VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_curr_otp VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;

    SELECT `id`, `status`, `otp_status`
      INTO v_row_id, v_curr_status, v_curr_otp
      FROM `middleman_sales`
     WHERE `middleman_id` = `p_middleman_id`
       AND `buyer_type` = 'Customer'
       AND (`sale_code` = `p_sale_id` OR CAST(`id` AS CHAR) = `p_sale_id`)
     LIMIT 1
     FOR UPDATE;

    IF v_row_id = 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '404|Customer sale draft not found.';
    END IF;

    IF LOWER(COALESCE(v_curr_status, '')) <> 'draft' AND LOWER(COALESCE(v_curr_otp, '')) <> 'draft' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '409|Only draft customer sales can be edited.';
    END IF;

    UPDATE `middleman_sales`
       SET `buyer_id` = COALESCE(`p_buyer_id`, 'CUS-0001'),
           `buyer_name` = COALESCE(`p_buyer_name`, 'Direct Customer'),
           `buyer_mobile` = `p_buyer_mobile`,
           `crop_name` = COALESCE(`p_crop_name`, ''),
           `variety` = COALESCE(NULLIF(`p_variety`, ''), 'Standard'),
           `quality_grade` = COALESCE(NULLIF(`p_quality_grade`, ''), 'Grade A'),
           `quantity` = `p_quantity`,
           `unit` = COALESCE(NULLIF(`p_unit`, ''), 'Quintal'),
           `price_per_unit` = `p_rate`,
           `subtotal` = `p_subtotal`,
           `delivery_charges` = `p_delivery_charges`,
           `delivery_address` = `p_delivery_address`,
           `total_amount` = `p_total`,
           `sale_date` = `p_sale_date`,
           `expected_payment_date` = `p_expected_payment_date`,
           `expected_delivery_date` = `p_expected_delivery_date`,
           `status` = `p_status`,
           `otp_status` = `p_otp_status`,
           `notes` = `p_notes`,
           `updated_at` = UTC_TIMESTAMP(6)
     WHERE `id` = v_row_id;

    SELECT v_row_id AS updated_id;
END$$

DROP PROCEDURE IF EXISTS `sp_Middleman_DeleteDraftCustomerSale`$$
CREATE PROCEDURE `sp_Middleman_DeleteDraftCustomerSale`(
    IN `p_middleman_id` BIGINT,
    IN `p_sale_id` VARCHAR(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
)
BEGIN
    DECLARE v_row_id BIGINT DEFAULT 0;
    DECLARE v_curr_status VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_curr_otp VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;

    SELECT `id`, `status`, `otp_status`
      INTO v_row_id, v_curr_status, v_curr_otp
      FROM `middleman_sales`
     WHERE `middleman_id` = `p_middleman_id`
       AND `buyer_type` = 'Customer'
       AND (`sale_code` = `p_sale_id` OR CAST(`id` AS CHAR) = `p_sale_id`)
     LIMIT 1;

    IF v_row_id = 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '404|Customer sale draft not found.';
    END IF;

    IF LOWER(COALESCE(v_curr_status, '')) <> 'draft' AND LOWER(COALESCE(v_curr_otp, '')) <> 'draft' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '409|Only draft customer sales can be deleted.';
    END IF;

    DELETE FROM `middleman_sales` WHERE `id` = v_row_id AND `middleman_id` = `p_middleman_id`;
    SELECT v_row_id AS deleted_id;
END$$

-- ----------------------------------------------------------------------------
-- 5. Partner History Stored Procedures (Vendors & Customers)
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_Middleman_GetVendorHistory`$$
CREATE PROCEDURE `sp_Middleman_GetVendorHistory`(
    IN `p_middleman_id` BIGINT,
    IN `p_vendor_code` VARCHAR(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN `p_vendor_name` VARCHAR(255) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN `p_mobile_last10` VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
)
BEGIN
    -- Result Set 1: Local middleman_vendor_sales + ledger payment totals
    SELECT
        s.`id`,
        s.`middleman_id`,
        s.`sale_id`,
        s.`vendor_id`,
        s.`vendor_name`,
        s.`owner_name`,
        s.`mobile`,
        s.`business_name`,
        s.`crop_name`,
        s.`variety`,
        s.`quality_grade`,
        s.`quantity`,
        s.`unit`,
        s.`rate`,
        s.`subtotal`,
        s.`transportation_charges`,
        s.`other_charges`,
        s.`total_amount`,
        s.`sales_date`,
        s.`expected_delivery_date`,
        s.`expected_payment_date`,
        s.`delivery_location`,
        s.`otp_status`,
        s.`confirmation_date`,
        s.`status`,
        s.`order_source`,
        s.`rejection_reason`,
        s.`decision_at`,
        s.`notes`,
        s.`created_at`,
        s.`updated_at`,
        COALESCE(l.`settled_amount`, 0.00) AS `paid_amount`,
        COALESCE(l.`outstanding_amount`, s.`total_amount`) AS `outstanding_amount`
    FROM `middleman_vendor_sales` s
    LEFT JOIN `middleman_ledger` l
      ON l.`middleman_id` = s.`middleman_id`
     AND l.`transaction_id` = s.`sale_id`
    WHERE s.`middleman_id` = `p_middleman_id`
      AND (
            (`p_vendor_code` IS NOT NULL AND `p_vendor_code` <> '' AND LOWER(s.`vendor_id`) = LOWER(`p_vendor_code`))
         OR (`p_vendor_name` IS NOT NULL AND `p_vendor_name` <> '' AND (LOWER(COALESCE(s.`business_name`, '')) = LOWER(`p_vendor_name`) OR LOWER(COALESCE(s.`vendor_name`, '')) = LOWER(`p_vendor_name`)))
         OR (`p_mobile_last10` IS NOT NULL AND `p_mobile_last10` <> '' AND RIGHT(REGEXP_REPLACE(COALESCE(s.`mobile`, ''), '[^0-9]', ''), 10) = `p_mobile_last10`)
      )
    ORDER BY s.`sales_date` DESC, s.`id` DESC;

    -- Result Set 2: Vendor-side ledger entries
    SELECT
        `id`, `ledger_code`, `date`, `transaction_id`, `category`, `description`,
        `party_id`, `party_name`, `party_category`, `debit`, `credit`,
        `processing_expenses`, `settled_amount`, `outstanding_amount`,
        `expected_payment_date`, `status`
    FROM `middleman_ledger`
    WHERE `middleman_id` = `p_middleman_id`
      AND `party_category` = 'Vendor'
      AND (
            (`p_vendor_code` IS NOT NULL AND `p_vendor_code` <> '' AND LOWER(COALESCE(`party_id`, '')) = LOWER(`p_vendor_code`))
         OR (`p_vendor_name` IS NOT NULL AND `p_vendor_name` <> '' AND LOWER(COALESCE(`party_name`, '')) = LOWER(`p_vendor_name`))
      )
    ORDER BY `date` DESC, `id` DESC;
END$$

DROP PROCEDURE IF EXISTS `sp_Middleman_GetCustomerHistory`$$
CREATE PROCEDURE `sp_Middleman_GetCustomerHistory`(
    IN `p_middleman_id` BIGINT,
    IN `p_customer_code` VARCHAR(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN `p_customer_name` VARCHAR(255) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN `p_mobile_last10` VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
)
BEGIN
    -- Result Set 1: Customer sales (middleman_sales + customer-originated vp_sales)
    SELECT
        ms.`id`,
        ms.`middleman_id`,
        ms.`sale_code`,
        ms.`buyer_id`,
        ms.`buyer_name`,
        ms.`buyer_mobile`,
        ms.`crop_name`,
        ms.`variety`,
        ms.`quality_grade`,
        ms.`quantity`,
        ms.`unit`,
        ms.`price_per_unit`,
        ms.`subtotal`,
        ms.`delivery_charges`,
        ms.`delivery_address`,
        ms.`total_amount`,
        ms.`sale_date`,
        ms.`expected_payment_date`,
        ms.`expected_delivery_date`,
        ms.`status`,
        ms.`otp_status`,
        ms.`confirmation_date`,
        ms.`order_source`,
        ms.`rejection_reason`,
        ms.`decision_at`,
        ms.`notes`,
        ms.`created_at`,
        ms.`updated_at`,
        COALESCE(l.`settled_amount`, 0.00) AS `paid_amount`,
        COALESCE(l.`outstanding_amount`, ms.`total_amount`) AS `outstanding_amount`
    FROM `middleman_sales` ms
    LEFT JOIN `middleman_ledger` l
      ON l.`middleman_id` = ms.`middleman_id`
     AND l.`transaction_id` = ms.`sale_code`
    WHERE ms.`middleman_id` = `p_middleman_id`
      AND ms.`buyer_type` = 'Customer'
      AND (
            (`p_customer_code` IS NOT NULL AND `p_customer_code` <> '' AND LOWER(ms.`buyer_id`) = LOWER(`p_customer_code`))
         OR (`p_customer_name` IS NOT NULL AND `p_customer_name` <> '' AND LOWER(ms.`buyer_name`) = LOWER(`p_customer_name`))
         OR (`p_mobile_last10` IS NOT NULL AND `p_mobile_last10` <> '' AND RIGHT(REGEXP_REPLACE(COALESCE(ms.`buyer_mobile`, ''), '[^0-9]', ''), 10) = `p_mobile_last10`)
      )
    ORDER BY ms.`sale_date` DESC, ms.`id` DESC;

    -- Result Set 2: Customer-side ledger entries
    SELECT
        `id`, `ledger_code`, `date`, `transaction_id`, `category`, `description`,
        `party_id`, `party_name`, `party_category`, `debit`, `credit`,
        `processing_expenses`, `settled_amount`, `outstanding_amount`,
        `expected_payment_date`, `status`
    FROM `middleman_ledger`
    WHERE `middleman_id` = `p_middleman_id`
      AND `party_category` = 'Customer'
      AND (
            (`p_customer_code` IS NOT NULL AND `p_customer_code` <> '' AND LOWER(COALESCE(`party_id`, '')) = LOWER(`p_customer_code`))
         OR (`p_customer_name` IS NOT NULL AND `p_customer_name` <> '' AND LOWER(COALESCE(`party_name`, '')) = LOWER(`p_customer_name`))
      )
    ORDER BY `date` DESC, `id` DESC;
END$$

DELIMITER ;
