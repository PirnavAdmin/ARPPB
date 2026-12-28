-- ============================================================================
-- Vendor Profile & Bank Account Stored Procedures
-- Author: Backend Team
-- ============================================================================

DROP PROCEDURE IF EXISTS `sp_VendorProfile_GetOrCreateByUserId`;
DROP PROCEDURE IF EXISTS `sp_VendorProfile_GetAll`;
DROP PROCEDURE IF EXISTS `sp_VendorProfile_GetById`;
DROP PROCEDURE IF EXISTS `sp_VendorProfile_Update`;
DROP PROCEDURE IF EXISTS `sp_VendorProfile_GetAllPrimaryBanks`;
DROP PROCEDURE IF EXISTS `sp_VendorProfile_GetPrimaryBank`;
DROP PROCEDURE IF EXISTS `sp_VendorProfile_UpsertBank`;
DROP PROCEDURE IF EXISTS `sp_VendorProfile_IsMobileInUse`;
DROP PROCEDURE IF EXISTS `sp_VendorProfile_HasRecentMobileOtp`;
DROP PROCEDURE IF EXISTS `sp_VendorProfile_UpdateMobileWithHistory`;

DELIMITER $$

-- 1. sp_VendorProfile_GetOrCreateByUserId
CREATE PROCEDURE `sp_VendorProfile_GetOrCreateByUserId`(
    IN p_user_id BIGINT
)
BEGIN
    DECLARE v_user_id BIGINT DEFAULT NULL;
    DECLARE v_full_name VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_mobile VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_email VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_is_active TINYINT(1);
    DECLARE v_created_at DATETIME(6);
    DECLARE v_vendor_id BIGINT DEFAULT NULL;
    DECLARE v_vendor_code VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_profile_id BIGINT DEFAULT NULL;

    SELECT `Id`, `FullName`, `Mobile`, COALESCE(`Email`, ''), `IsActive`, `CreatedAt`
    INTO v_user_id, v_full_name, v_mobile, v_email, v_is_active, v_created_at
    FROM `Users`
    WHERE `Id` = p_user_id AND LOWER(`Role`) = 'vendor'
    LIMIT 1;

    IF v_user_id IS NOT NULL THEN
        SELECT `Id`, `VendorCode`
        INTO v_vendor_id, v_vendor_code
        FROM `Vendors`
        WHERE `UserId` = p_user_id
        LIMIT 1;

        IF v_vendor_id IS NULL THEN
            SET v_vendor_code = CONCAT('VEN-', YEAR(v_created_at), '-', LPAD(v_user_id, 4, '0'));
            INSERT INTO `Vendors` (`UserId`, `VendorCode`, `CreatedAt`, `UpdatedAt`)
            VALUES (v_user_id, v_vendor_code, v_created_at, UTC_TIMESTAMP(6));
            SET v_vendor_id = LAST_INSERT_ID();
        END IF;

        -- Normalize any legacy empty-string GSTIN to NULL so UX_vendor_profiles_gstin never collides on ''
        UPDATE `vendor_profiles` SET `gstin` = NULL WHERE `gstin` = '';

        -- The vendor's own profile is the one linked by vendor id. An unlinked row is adopted only when both the
        -- code and the mobile match, so a new vendor never inherits someone else's profile or bank details.
        SELECT `id`
        INTO v_profile_id
        FROM `vendor_profiles`
        WHERE `vendor_id` = v_vendor_id
        LIMIT 1;

        IF v_profile_id IS NULL THEN
            SELECT `id`
            INTO v_profile_id
            FROM `vendor_profiles`
            WHERE `vendor_id` IS NULL
              AND `vendor_code` COLLATE utf8mb4_unicode_ci = v_vendor_code
              AND `mobile` COLLATE utf8mb4_unicode_ci = LEFT(v_mobile, 10)
            LIMIT 1;
        END IF;

        IF v_profile_id IS NULL THEN
            -- Vendor codes are unique per profile: if another row already holds this one, add the vendor id.
            IF EXISTS (SELECT 1 FROM `vendor_profiles`
                       WHERE `vendor_code` COLLATE utf8mb4_unicode_ci = v_vendor_code) THEN
                SET v_vendor_code = LEFT(CONCAT(v_vendor_code, '-', v_vendor_id), 30);
            END IF;

            INSERT INTO `vendor_profiles` (
                `vendor_id`, `vendor_code`, `business_name`, `owner_name`, `mobile`, `email`,
                `gstin`, `business_reg_number`, `ApmcLicenseNumber`, `business_type`, `business_address`,
                `district`, `state`, `pin_code`, `is_active`, `is_verified`,
                `otp_security_enabled`, `gst_billing_enabled`, `created_at`, `updated_at`
            ) VALUES (
                v_vendor_id, v_vendor_code, v_full_name, v_full_name, LEFT(v_mobile, 10), v_email,
                NULL, '', NULL, '', '',
                '', '', '', v_is_active, 0,
                1, 0, UTC_TIMESTAMP(6), UTC_TIMESTAMP(6)
            );
            SET v_profile_id = LAST_INSERT_ID();
        ELSE
            UPDATE `vendor_profiles`
            SET `vendor_id` = COALESCE(`vendor_id`, v_vendor_id),
                `mobile` = v_mobile,
                `owner_name` = v_full_name,
                `email` = v_email,
                `updated_at` = UTC_TIMESTAMP(6)
            WHERE `id` = v_profile_id
              AND (`vendor_id` IS NULL
                OR `mobile` COLLATE utf8mb4_unicode_ci <> v_mobile
                OR `owner_name` COLLATE utf8mb4_unicode_ci <> v_full_name
                OR `email` COLLATE utf8mb4_unicode_ci <> v_email);
        END IF;

        SELECT
            vp.`id` AS Id,
            vp.`vendor_id` AS VendorId,
            vp.`vendor_code` AS VendorCode,
            vp.`business_name` AS BusinessName,
            vp.`owner_name` AS OwnerName,
            vp.`mobile` AS Mobile,
            vp.`email` AS Email,
            vp.`gstin` AS Gstin,
            vp.`business_reg_number` AS BusinessRegNumber,
            vp.`ApmcLicenseNumber` AS ApmcLicenseNumber,
            vp.`business_type` AS BusinessType,
            vp.`business_address` AS BusinessAddress,
            vp.`district` AS District,
            vp.`state` AS State,
            vp.`pin_code` AS PinCode,
            vp.`is_active` AS IsActive,
            vp.`is_verified` AS IsVerified,
            vp.`otp_security_enabled` AS OtpSecurityEnabled,
            vp.`gst_billing_enabled` AS GstBillingEnabled,
            vp.`compliance_updated_at` AS ComplianceUpdatedAt,
            vp.`created_at` AS CreatedAt,
            vp.`updated_at` AS UpdatedAt,
            v.`UserId` AS VendorUserId
        FROM `vendor_profiles` vp
        LEFT JOIN `Vendors` v ON v.`Id` = vp.`vendor_id`
        WHERE vp.`id` = v_profile_id
        LIMIT 1;
    END IF;
END$$

-- 2. sp_VendorProfile_GetAll
CREATE PROCEDURE `sp_VendorProfile_GetAll`()
BEGIN
    SELECT
        vp.`id` AS Id,
        vp.`vendor_id` AS VendorId,
        vp.`vendor_code` AS VendorCode,
        vp.`business_name` AS BusinessName,
        vp.`owner_name` AS OwnerName,
        vp.`mobile` AS Mobile,
        vp.`email` AS Email,
        vp.`gstin` AS Gstin,
        vp.`business_reg_number` AS BusinessRegNumber,
        vp.`ApmcLicenseNumber` AS ApmcLicenseNumber,
        vp.`business_type` AS BusinessType,
        vp.`business_address` AS BusinessAddress,
        vp.`district` AS District,
        vp.`state` AS State,
        vp.`pin_code` AS PinCode,
        vp.`is_active` AS IsActive,
        vp.`is_verified` AS IsVerified,
        vp.`otp_security_enabled` AS OtpSecurityEnabled,
        vp.`gst_billing_enabled` AS GstBillingEnabled,
        vp.`compliance_updated_at` AS ComplianceUpdatedAt,
        vp.`created_at` AS CreatedAt,
        vp.`updated_at` AS UpdatedAt,
        v.`UserId` AS VendorUserId
    FROM `vendor_profiles` vp
    LEFT JOIN `Vendors` v ON v.`Id` = vp.`vendor_id`
    ORDER BY vp.`id`;
END$$

-- 3. sp_VendorProfile_GetById
CREATE PROCEDURE `sp_VendorProfile_GetById`(
    IN p_id BIGINT
)
BEGIN
    SELECT
        vp.`id` AS Id,
        vp.`vendor_id` AS VendorId,
        vp.`vendor_code` AS VendorCode,
        vp.`business_name` AS BusinessName,
        vp.`owner_name` AS OwnerName,
        vp.`mobile` AS Mobile,
        vp.`email` AS Email,
        vp.`gstin` AS Gstin,
        vp.`business_reg_number` AS BusinessRegNumber,
        vp.`ApmcLicenseNumber` AS ApmcLicenseNumber,
        vp.`business_type` AS BusinessType,
        vp.`business_address` AS BusinessAddress,
        vp.`district` AS District,
        vp.`state` AS State,
        vp.`pin_code` AS PinCode,
        vp.`is_active` AS IsActive,
        vp.`is_verified` AS IsVerified,
        vp.`otp_security_enabled` AS OtpSecurityEnabled,
        vp.`gst_billing_enabled` AS GstBillingEnabled,
        vp.`compliance_updated_at` AS ComplianceUpdatedAt,
        vp.`created_at` AS CreatedAt,
        vp.`updated_at` AS UpdatedAt,
        v.`UserId` AS VendorUserId
    FROM `vendor_profiles` vp
    LEFT JOIN `Vendors` v ON v.`Id` = vp.`vendor_id`
    WHERE vp.`id` = p_id
    LIMIT 1;
END$$

-- 4. sp_VendorProfile_Update
CREATE PROCEDURE `sp_VendorProfile_Update`(
    IN p_id BIGINT,
    IN p_owner_name VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_email VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_business_name VARCHAR(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_gstin VARCHAR(15) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_business_reg_number VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_apmc_license_number VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_business_type VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_business_address VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_district VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_state VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_pin_code VARCHAR(10) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
)
BEGIN
    DECLARE v_exists BIGINT DEFAULT NULL;
    DECLARE v_vendor_id BIGINT DEFAULT NULL;
    DECLARE v_user_id BIGINT DEFAULT NULL;
    DECLARE v_clean_gstin VARCHAR(15) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_clean_email VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_clean_owner VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; RESIGNAL; END;

    START TRANSACTION;

    SELECT vp.`id`, vp.`vendor_id`, v.`UserId`
      INTO v_exists, v_vendor_id, v_user_id
      FROM `vendor_profiles` vp
      LEFT JOIN `Vendors` v ON v.`Id` = vp.`vendor_id`
     WHERE vp.`id` = p_id
     LIMIT 1
     FOR UPDATE;

    IF v_exists IS NOT NULL THEN
        SET v_clean_gstin = NULLIF(UPPER(TRIM(COALESCE(p_gstin, ''))), '');
        SET v_clean_email = NULLIF(TRIM(COALESCE(p_email, '')), '');
        SET v_clean_owner = NULLIF(TRIM(COALESCE(p_owner_name, '')), '');

        IF v_clean_gstin IS NOT NULL AND EXISTS (
            SELECT 1 FROM `vendor_profiles` WHERE `id` <> p_id AND `gstin` COLLATE utf8mb4_unicode_ci = v_clean_gstin
        ) THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '409|This GSTIN is already registered to another vendor.';
        END IF;

        IF v_user_id IS NOT NULL THEN
            IF v_clean_email IS NOT NULL AND EXISTS (
                SELECT 1 FROM `Users` WHERE `Id` <> v_user_id AND LOWER(`Email`) COLLATE utf8mb4_unicode_ci = LOWER(v_clean_email)
            ) THEN
                SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '409|This email address is already registered to another account.';
            END IF;

            UPDATE `Users`
               SET `Email` = COALESCE(v_clean_email, `Email`),
                   `FullName` = COALESCE(v_clean_owner, `FullName`),
                   `UpdatedAt` = UTC_TIMESTAMP(6)
             WHERE `Id` = v_user_id
               AND ((v_clean_email IS NOT NULL AND COALESCE(`Email`, '') COLLATE utf8mb4_unicode_ci <> v_clean_email)
                 OR (v_clean_owner IS NOT NULL AND `FullName` COLLATE utf8mb4_unicode_ci <> v_clean_owner));
        END IF;

        UPDATE `vendor_profiles`
           SET `owner_name` = COALESCE(v_clean_owner, `owner_name`),
               `email` = COALESCE(v_clean_email, `email`),
               `business_name` = TRIM(COALESCE(p_business_name, '')),
               `gstin` = v_clean_gstin,
               `business_reg_number` = TRIM(COALESCE(p_business_reg_number, '')),
               `ApmcLicenseNumber` = NULLIF(TRIM(COALESCE(p_apmc_license_number, '')), ''),
               `business_type` = TRIM(COALESCE(p_business_type, '')),
               `business_address` = TRIM(COALESCE(p_business_address, '')),
               `district` = TRIM(COALESCE(p_district, '')),
               `state` = TRIM(COALESCE(p_state, '')),
               `pin_code` = LEFT(TRIM(COALESCE(p_pin_code, '')), 6),
               `gst_billing_enabled` = CASE WHEN v_clean_gstin IS NOT NULL THEN 1 ELSE 0 END,
               `compliance_updated_at` = UTC_TIMESTAMP(6),
               `updated_at` = UTC_TIMESTAMP(6)
         WHERE `id` = p_id;
    END IF;

    COMMIT;

    IF v_exists IS NOT NULL THEN
        CALL `sp_VendorProfile_GetById`(p_id);
    END IF;
END$$

-- 5. sp_VendorProfile_GetAllPrimaryBanks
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

-- 6. sp_VendorProfile_GetPrimaryBank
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

-- 7. sp_VendorProfile_UpsertBank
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

-- 7b. sp_VendorProfile_UpsertUpi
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

-- 8. sp_VendorProfile_IsMobileInUse
CREATE PROCEDURE `sp_VendorProfile_IsMobileInUse`(
    IN p_user_id BIGINT,
    IN p_mobile VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
)
BEGIN
    DECLARE v_vendor_id BIGINT DEFAULT 0;

    SELECT COALESCE(`Id`, 0) INTO v_vendor_id
    FROM `Vendors`
    WHERE `UserId` = p_user_id
    LIMIT 1;

    SELECT CASE
        WHEN EXISTS (SELECT 1 FROM `Users` WHERE `Mobile` COLLATE utf8mb4_unicode_ci = p_mobile AND `Id` <> p_user_id)
          OR EXISTS (SELECT 1 FROM `vendor_profiles` WHERE `mobile` COLLATE utf8mb4_unicode_ci = p_mobile AND COALESCE(`vendor_id`, 0) <> v_vendor_id)
        THEN 1
        ELSE 0
    END AS IsInUse;
END$$

-- 9. sp_VendorProfile_HasRecentMobileOtp
CREATE PROCEDURE `sp_VendorProfile_HasRecentMobileOtp`(
    IN p_purpose VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_since_utc DATETIME(6)
)
BEGIN
    SELECT CASE
        WHEN EXISTS (SELECT 1 FROM `otp_verifications` WHERE `purpose` COLLATE utf8mb4_unicode_ci = p_purpose AND `created_at` >= p_since_utc)
        THEN 1
        ELSE 0
    END AS HasRecent;
END$$

-- 10. sp_VendorProfile_UpdateMobileWithHistory
CREATE PROCEDURE `sp_VendorProfile_UpdateMobileWithHistory`(
    IN p_user_id BIGINT,
    IN p_new_mobile VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
)
BEGIN
    DECLARE v_old_mobile VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_vendor_id BIGINT DEFAULT NULL;
    DECLARE v_profile_id BIGINT DEFAULT NULL;

    SELECT `Mobile` INTO v_old_mobile
    FROM `Users`
    WHERE `Id` = p_user_id AND LOWER(`Role`) = 'vendor'
    LIMIT 1;

    SELECT `Id` INTO v_vendor_id
    FROM `Vendors`
    WHERE `UserId` = p_user_id
    LIMIT 1;

    IF v_vendor_id IS NOT NULL THEN
        SELECT `id` INTO v_profile_id
        FROM `vendor_profiles`
        WHERE `vendor_id` = v_vendor_id
        LIMIT 1;
    END IF;

    IF v_old_mobile IS NULL OR v_vendor_id IS NULL OR v_profile_id IS NULL OR v_old_mobile = p_new_mobile THEN
        SELECT 0 AS Updated;
    ELSE
        INSERT INTO `UserMobileHistories` (`UserId`, `OldMobile`, `NewMobile`, `OldMobileStatus`, `NewMobileStatus`, `ChangedAt`)
        VALUES (p_user_id, v_old_mobile, p_new_mobile, 'Inactive', 'Active', UTC_TIMESTAMP(6));

        UPDATE `Users`
        SET `Mobile` = p_new_mobile, `UpdatedAt` = UTC_TIMESTAMP(6)
        WHERE `Id` = p_user_id;

        UPDATE `vendor_profiles`
        SET `mobile` = p_new_mobile, `updated_at` = UTC_TIMESTAMP(6)
        WHERE `id` = v_profile_id;

        SELECT 1 AS Updated;
    END IF;
END$$

DELIMITER ;
