-- ============================================================================
-- Vendor & Middleman UPI ID + QR Payment Support Migration & Stored Procedures
-- Safe to re-run (idempotent schema alterations & CREATE/REPLACE procedures).
-- DO NOT execute directly against production without operator review & backup.
--
-- Execution Order:
--   1. CustomerRemainingPaymentsAndPartialPayments.sql
--   2. VendorMiddlemanUpiSupport.sql  (this script)
--
-- Preserves all existing records, FarmerBankAccounts.UpiId, bank transfer,
-- COD, checkout, ledger, and remaining-payment workflows.
-- ============================================================================

SET @db_name = DATABASE();

-- 1. Add nullable vendor_bank_accounts.upi_id VARCHAR(255) NULL
SET @col_exists = (
    SELECT COUNT(*)
    FROM INFORMATION_SCHEMA.COLUMNS
    WHERE TABLE_SCHEMA = @db_name
      AND TABLE_NAME = 'vendor_bank_accounts'
      AND COLUMN_NAME = 'upi_id'
);
SET @sql = IF(
    @col_exists = 0,
    'ALTER TABLE `vendor_bank_accounts` ADD COLUMN `upi_id` VARCHAR(255) NULL AFTER `ifsc_code`',
    'SELECT ''vendor_bank_accounts.upi_id already exists'' AS status'
);
PREPARE arppb_stmt FROM @sql;
EXECUTE arppb_stmt;
DEALLOCATE PREPARE arppb_stmt;

-- 2. Add nullable MiddlemanProfiles.UpiId VARCHAR(255) NULL
SET @col_exists = (
    SELECT COUNT(*)
    FROM INFORMATION_SCHEMA.COLUMNS
    WHERE TABLE_SCHEMA = @db_name
      AND TABLE_NAME = 'MiddlemanProfiles'
      AND COLUMN_NAME = 'UpiId'
);
SET @sql = IF(
    @col_exists = 0,
    'ALTER TABLE `MiddlemanProfiles` ADD COLUMN `UpiId` VARCHAR(255) NULL AFTER `BranchName`',
    'SELECT ''MiddlemanProfiles.UpiId already exists'' AS status'
);
PREPARE arppb_stmt FROM @sql;
EXECUTE arppb_stmt;
DEALLOCATE PREPARE arppb_stmt;

DELIMITER $$

-- ----------------------------------------------------------------------------
-- 3. Vendor Profile Bank & UPI Stored Procedures
-- ----------------------------------------------------------------------------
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
        `upi_id` AS UpiId,
        `is_primary` AS IsPrimary,
        `created_at` AS CreatedAt,
        `updated_at` AS UpdatedAt
    FROM `vendor_bank_accounts`
    WHERE `is_primary` = 1
    ORDER BY `id`;
END$$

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
        `upi_id` AS UpiId,
        `is_primary` AS IsPrimary,
        `created_at` AS CreatedAt,
        `updated_at` AS UpdatedAt
    FROM `vendor_bank_accounts`
    WHERE `vendor_profile_id` = p_vendor_profile_id AND `is_primary` = 1
    ORDER BY `id`
    LIMIT 1;
END$$

DROP PROCEDURE IF EXISTS `sp_VendorProfile_UpsertBank`$$
CREATE PROCEDURE `sp_VendorProfile_UpsertBank`(
    IN p_vendor_profile_id BIGINT,
    IN p_account_holder_name VARCHAR(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_bank_name VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_branch_name VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_account_number VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_ifsc_code VARCHAR(11) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_upi_id VARCHAR(255) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
)
BEGIN
    DECLARE v_bank_id BIGINT DEFAULT NULL;
    DECLARE v_clean_upi VARCHAR(255) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL;

    SET v_clean_upi = NULLIF(TRIM(COALESCE(p_upi_id, '')), '');

    SELECT `id` INTO v_bank_id
    FROM `vendor_bank_accounts`
    WHERE `vendor_profile_id` = p_vendor_profile_id AND `is_primary` = 1
    ORDER BY `id`
    LIMIT 1;

    IF v_bank_id IS NULL THEN
        INSERT INTO `vendor_bank_accounts` (
            `vendor_profile_id`, `account_holder_name`, `bank_name`, `branch_name`,
            `account_number`, `ifsc_code`, `upi_id`, `is_primary`, `created_at`, `updated_at`
        ) VALUES (
            p_vendor_profile_id, p_account_holder_name, p_bank_name, p_branch_name,
            p_account_number, p_ifsc_code, v_clean_upi, 1, UTC_TIMESTAMP(6), UTC_TIMESTAMP(6)
        );
    ELSE
        UPDATE `vendor_bank_accounts`
        SET `account_holder_name` = p_account_holder_name,
            `bank_name` = p_bank_name,
            `branch_name` = p_branch_name,
            `account_number` = p_account_number,
            `ifsc_code` = p_ifsc_code,
            `upi_id` = v_clean_upi,
            `updated_at` = UTC_TIMESTAMP(6)
        WHERE `id` = v_bank_id;
    END IF;

    SELECT 1 AS Success;
END$$

DROP PROCEDURE IF EXISTS `sp_VendorProfile_UpsertUpi`$$
CREATE PROCEDURE `sp_VendorProfile_UpsertUpi`(
    IN p_vendor_profile_id BIGINT,
    IN p_upi_id VARCHAR(255) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
)
BEGIN
    DECLARE v_bank_id BIGINT DEFAULT NULL;
    DECLARE v_clean_upi VARCHAR(255) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL;

    SET v_clean_upi = NULLIF(TRIM(COALESCE(p_upi_id, '')), '');

    SELECT `id` INTO v_bank_id
    FROM `vendor_bank_accounts`
    WHERE `vendor_profile_id` = p_vendor_profile_id AND `is_primary` = 1
    ORDER BY `id`
    LIMIT 1;

    IF v_bank_id IS NULL THEN
        -- Allows Vendor to configure UPI ID before entering full bank account details.
        -- Empty strings keep existing NOT NULL bank columns intact while API checks
        -- treat blank account_number/ifsc_code as isBankTransferAvailable = false.
        INSERT INTO `vendor_bank_accounts` (
            `vendor_profile_id`, `account_holder_name`, `bank_name`, `branch_name`,
            `account_number`, `ifsc_code`, `upi_id`, `is_primary`, `created_at`, `updated_at`
        ) VALUES (
            p_vendor_profile_id, '', '', '',
            '', '', v_clean_upi, 1, UTC_TIMESTAMP(6), UTC_TIMESTAMP(6)
        );
    ELSE
        UPDATE `vendor_bank_accounts`
        SET `upi_id` = v_clean_upi,
            `updated_at` = UTC_TIMESTAMP(6)
        WHERE `id` = v_bank_id;
    END IF;

    SELECT 1 AS Success;
END$$

-- ----------------------------------------------------------------------------
-- 4. Middleman Profile UPI & Payment Settings Stored Procedures
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_MiddlemanProfile_GetPaymentSettings`$$
CREATE PROCEDURE `sp_MiddlemanProfile_GetPaymentSettings`(
    IN p_user_id BIGINT
)
BEGIN
    SELECT
        mp.`Id`,
        mp.`UserId`,
        mp.`RegisteredBusinessName`,
        mp.`OwnerName`,
        mp.`AccountHolderName`,
        mp.`BankName`,
        mp.`BranchName`,
        mp.`AccountNumber`,
        mp.`IfscCode`,
        mp.`UpiId`,
        mp.`UpdatedAt`
    FROM `MiddlemanProfiles` mp
    WHERE mp.`UserId` = p_user_id
    LIMIT 1;
END$$

DROP PROCEDURE IF EXISTS `sp_MiddlemanProfile_UpsertUpi`$$
CREATE PROCEDURE `sp_MiddlemanProfile_UpsertUpi`(
    IN p_user_id BIGINT,
    IN p_upi_id VARCHAR(255) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
)
BEGIN
    DECLARE v_clean_upi VARCHAR(255) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_exists BIGINT DEFAULT NULL;

    SET v_clean_upi = NULLIF(TRIM(COALESCE(p_upi_id, '')), '');

    SELECT `Id` INTO v_exists
    FROM `MiddlemanProfiles`
    WHERE `UserId` = p_user_id
    LIMIT 1;

    IF v_exists IS NULL THEN
        SELECT 0 AS Success;
    ELSE
        UPDATE `MiddlemanProfiles`
        SET `UpiId` = v_clean_upi,
            `UpdatedAt` = UTC_TIMESTAMP(6)
        WHERE `Id` = v_exists
          AND `UserId` = p_user_id;

        SELECT 1 AS Success;
    END IF;
END$$

DROP PROCEDURE IF EXISTS `sp_MiddlemanProfile_GetAll`$$
CREATE PROCEDURE `sp_MiddlemanProfile_GetAll`(
    IN p_status VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_district VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_search VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_page INT,
    IN p_page_size INT
)
BEGIN
    DECLARE v_status VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_district VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_search VARCHAR(160) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL;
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
        mp.`UpiId` AS `UpiId`,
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

-- ----------------------------------------------------------------------------
-- 5. Customer Checkout Seller Payment Options (Vendor, Farmer, Middleman)
--    GET /api/v1/customer/cart/payment-options
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_customer_cart_seller_payment_options_get`$$
CREATE PROCEDURE `sp_customer_cart_seller_payment_options_get`(
    IN p_vendor_ids VARCHAR(2000) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_farmer_ids VARCHAR(2000) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_middleman_ids VARCHAR(2000) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
)
BEGIN
    DECLARE v_vendors VARCHAR(2000) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT TRIM(COALESCE(p_vendor_ids, ''));
    DECLARE v_farmers VARCHAR(2000) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT TRIM(COALESCE(p_farmer_ids, ''));
    DECLARE v_middlemen VARCHAR(2000) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT TRIM(COALESCE(p_middleman_ids, ''));

    -- Result Set 1: Vendors (matches vendor_id first, then profile id; strictly returns each seller's own primary account)
    SELECT
        COALESCE(
            CASE WHEN vp.`vendor_id` IS NOT NULL AND FIND_IN_SET(CAST(vp.`vendor_id` AS CHAR) COLLATE utf8mb4_unicode_ci, v_vendors) > 0 THEN vp.`vendor_id` ELSE NULL END,
            vp.`id`
        ) AS `requested_id`,
        vp.`id` AS `profile_id`,
        vp.`vendor_id` AS `seller_id`,
        COALESCE(vp.`business_name`, '') COLLATE utf8mb4_unicode_ci AS `seller_name`,
        NULLIF(TRIM(b.`upi_id`), '') COLLATE utf8mb4_unicode_ci AS `upi_id`,
        NULLIF(TRIM(b.`account_holder_name`), '') COLLATE utf8mb4_unicode_ci AS `account_holder_name`,
        NULLIF(TRIM(b.`bank_name`), '') COLLATE utf8mb4_unicode_ci AS `bank_name`,
        NULLIF(TRIM(b.`branch_name`), '') COLLATE utf8mb4_unicode_ci AS `branch_name`,
        NULLIF(TRIM(b.`account_number`), '') COLLATE utf8mb4_unicode_ci AS `account_number`,
        NULLIF(TRIM(b.`ifsc_code`), '') COLLATE utf8mb4_unicode_ci AS `ifsc_code`,
        COALESCE(b.`is_primary`, 0) AS `is_primary`
      FROM `vendor_profiles` vp
      LEFT JOIN `vendor_bank_accounts` b
        ON b.`id` = (
            SELECT vb2.`id`
              FROM `vendor_bank_accounts` vb2
             WHERE vb2.`vendor_profile_id` = vp.`id`
             ORDER BY vb2.`is_primary` DESC, vb2.`updated_at` DESC, vb2.`id` DESC
             LIMIT 1
        )
     WHERE v_vendors <> ''
       AND (
           (vp.`vendor_id` IS NOT NULL AND FIND_IN_SET(CAST(vp.`vendor_id` AS CHAR) COLLATE utf8mb4_unicode_ci, v_vendors) > 0)
           OR FIND_IN_SET(CAST(vp.`id` AS CHAR) COLLATE utf8mb4_unicode_ci, v_vendors) > 0
       )
     ORDER BY
        CASE WHEN vp.`vendor_id` IS NOT NULL AND FIND_IN_SET(CAST(vp.`vendor_id` AS CHAR) COLLATE utf8mb4_unicode_ci, v_vendors) > 0 THEN 0 ELSE 1 END,
        vp.`id` ASC;

    -- Result Set 2: Farmers
    SELECT
        f.`Id` AS `seller_id`,
        COALESCE(NULLIF(TRIM(f.`FarmName`), ''), NULLIF(TRIM(u.`FullName`), ''), '') COLLATE utf8mb4_unicode_ci AS `seller_name`,
        NULLIF(TRIM(fb.`UpiId`), '') COLLATE utf8mb4_unicode_ci AS `upi_id`,
        NULLIF(TRIM(fb.`AccountHolderName`), '') COLLATE utf8mb4_unicode_ci AS `account_holder_name`,
        NULLIF(TRIM(fb.`BankName`), '') COLLATE utf8mb4_unicode_ci AS `bank_name`,
        NULLIF(TRIM(fb.`BranchName`), '') COLLATE utf8mb4_unicode_ci AS `branch_name`,
        NULLIF(TRIM(fb.`AccountNumber`), '') COLLATE utf8mb4_unicode_ci AS `account_number`,
        NULLIF(TRIM(fb.`IfscCode`), '') COLLATE utf8mb4_unicode_ci AS `ifsc_code`
      FROM `Farmers` f
      LEFT JOIN `Users` u ON u.`Id` = f.`UserId`
      LEFT JOIN `FarmerBankAccounts` fb ON fb.`FarmerId` = f.`Id`
     WHERE v_farmers <> ''
       AND FIND_IN_SET(CAST(f.`Id` AS CHAR) COLLATE utf8mb4_unicode_ci, v_farmers) > 0
     ORDER BY f.`Id` ASC;

    -- Result Set 3: Middlemen (matches UserId first, then profile Id)
    SELECT
        COALESCE(
            CASE WHEN FIND_IN_SET(CAST(mp.`UserId` AS CHAR) COLLATE utf8mb4_unicode_ci, v_middlemen) > 0 THEN mp.`UserId` ELSE NULL END,
            mp.`Id`
        ) AS `requested_id`,
        mp.`UserId` AS `seller_id`,
        COALESCE(NULLIF(TRIM(mp.`RegisteredBusinessName`), ''), NULLIF(TRIM(mp.`OwnerName`), ''), CONCAT('Middleman #', mp.`UserId`)) COLLATE utf8mb4_unicode_ci AS `seller_name`,
        NULLIF(TRIM(mp.`UpiId`), '') COLLATE utf8mb4_unicode_ci AS `upi_id`,
        NULLIF(TRIM(mp.`AccountHolderName`), '') COLLATE utf8mb4_unicode_ci AS `account_holder_name`,
        NULLIF(TRIM(mp.`BankName`), '') COLLATE utf8mb4_unicode_ci AS `bank_name`,
        NULLIF(TRIM(mp.`BranchName`), '') COLLATE utf8mb4_unicode_ci AS `branch_name`,
        NULLIF(TRIM(mp.`AccountNumber`), '') COLLATE utf8mb4_unicode_ci AS `account_number`,
        NULLIF(TRIM(mp.`IfscCode`), '') COLLATE utf8mb4_unicode_ci AS `ifsc_code`
      FROM `MiddlemanProfiles` mp
     WHERE v_middlemen <> ''
       AND (
           FIND_IN_SET(CAST(mp.`UserId` AS CHAR) COLLATE utf8mb4_unicode_ci, v_middlemen) > 0
           OR FIND_IN_SET(CAST(mp.`Id` AS CHAR) COLLATE utf8mb4_unicode_ci, v_middlemen) > 0
       )
     ORDER BY
        CASE WHEN FIND_IN_SET(CAST(mp.`UserId` AS CHAR) COLLATE utf8mb4_unicode_ci, v_middlemen) > 0 THEN 0 ELSE 1 END,
        mp.`Id` ASC;
END$$

-- ----------------------------------------------------------------------------
-- 6. Customer Order Payment Details (now returns UPI ID for Vendor, Farmer, Middleman)
--    GET /api/v1/customer/orders/{id}/payment-details
-- ----------------------------------------------------------------------------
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

    -- Fetch Seller-specific UPI & bank details
    IF v_seller_type = 'Vendor' THEN
        SELECT vp.`id`
          INTO v_vendor_profile_id
          FROM `vendor_profiles` vp
         WHERE vp.`vendor_id` = v_seller_id
         ORDER BY vp.`id` ASC
         LIMIT 1;

        IF v_vendor_profile_id IS NOT NULL THEN
            SELECT
                NULLIF(TRIM(b.`upi_id`), '') COLLATE utf8mb4_unicode_ci,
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
            NULLIF(TRIM(mp.`UpiId`), '') COLLATE utf8mb4_unicode_ci,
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

-- ============================================================================
-- ROLLBACK INSTRUCTIONS (Manual operator execution only — do NOT auto-run)
-- ============================================================================
-- DROP PROCEDURE IF EXISTS `sp_VendorProfile_UpsertUpi`;
-- DROP PROCEDURE IF EXISTS `sp_MiddlemanProfile_GetPaymentSettings`;
-- DROP PROCEDURE IF EXISTS `sp_MiddlemanProfile_UpsertUpi`;
-- DROP PROCEDURE IF EXISTS `sp_customer_cart_seller_payment_options_get`;
-- -- Restore prior definitions of sp_VendorProfile_GetAllPrimaryBanks,
-- -- sp_VendorProfile_GetPrimaryBank, sp_VendorProfile_UpsertBank,
-- -- sp_MiddlemanProfile_GetAll, and sp_customer_order_payment_details_get.
-- -- Only drop columns if reverting application code AND no saved UPI IDs must be kept:
-- -- ALTER TABLE `vendor_bank_accounts` DROP COLUMN `upi_id`;
-- -- ALTER TABLE `MiddlemanProfiles` DROP COLUMN `UpiId`;
