-- ============================================================================
-- ARPPB: Middleman Profile Stored Procedures & UPI Schema Alignment (MariaDB 11+)
-- Safe to re-run (idempotent schema alterations & DROP/CREATE procedures).
-- Preserves sp_MiddlemanProfile_GetAll & sp_MiddlemanProfile_CheckContactAvailability
-- in MiddlemanBusinessLocationSync.sql.
-- ============================================================================
USE `u819242402_arppb`;

-- 1. Ensure nullable MiddlemanProfiles.UpiId column exists
SET @db_name = DATABASE();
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

-- 2. Get Middleman Profile by User ID
DROP PROCEDURE IF EXISTS `sp_MiddlemanProfile_GetByUserId`$$
CREATE PROCEDURE `sp_MiddlemanProfile_GetByUserId`(
    IN p_user_id BIGINT
)
BEGIN
    SELECT
        mp.`Id`,
        mp.`UserId`,
        mp.`MiddlemanPortalId`,
        mp.`BusinessLogoUrl`,
        mp.`RegisteredBusinessName`,
        mp.`RegistrationLicenseNo`,
        mp.`Gstin`,
        mp.`OwnerName`,
        mp.`Mobile`,
        mp.`Email`,
        mp.`PremisesAddress`,
        mp.`VillageArea`,
        mp.`Mandal`,
        mp.`District`,
        mp.`State`,
        mp.`PinCode`,
        mp.`Country`,
        mp.`Latitude`,
        mp.`Longitude`,
        mp.`AccountHolderName`,
        mp.`BankName`,
        mp.`AccountNumber`,
        mp.`IfscCode`,
        mp.`BranchName`,
        mp.`UpiId`,
        mp.`CreatedAt`,
        mp.`UpdatedAt`
    FROM `MiddlemanProfiles` mp
    WHERE mp.`UserId` = p_user_id
    LIMIT 1;
END$$

-- 3. Get Middleman Profile by Profile ID
DROP PROCEDURE IF EXISTS `sp_MiddlemanProfile_GetById`$$
CREATE PROCEDURE `sp_MiddlemanProfile_GetById`(
    IN p_profile_id BIGINT
)
BEGIN
    SELECT
        mp.`Id`,
        mp.`UserId`,
        mp.`MiddlemanPortalId`,
        mp.`BusinessLogoUrl`,
        mp.`RegisteredBusinessName`,
        mp.`RegistrationLicenseNo`,
        mp.`Gstin`,
        mp.`OwnerName`,
        mp.`Mobile`,
        mp.`Email`,
        mp.`PremisesAddress`,
        mp.`VillageArea`,
        mp.`Mandal`,
        mp.`District`,
        mp.`State`,
        mp.`PinCode`,
        mp.`Country`,
        mp.`Latitude`,
        mp.`Longitude`,
        mp.`AccountHolderName`,
        mp.`BankName`,
        mp.`AccountNumber`,
        mp.`IfscCode`,
        mp.`BranchName`,
        mp.`UpiId`,
        mp.`CreatedAt`,
        mp.`UpdatedAt`
    FROM `MiddlemanProfiles` mp
    WHERE mp.`Id` = p_profile_id
    LIMIT 1;
END$$

-- 4. Update Middleman Profile (Location-only or Full + User/Middleman Sync)
DROP PROCEDURE IF EXISTS `sp_MiddlemanProfile_Update`$$
CREATE PROCEDURE `sp_MiddlemanProfile_Update`(
    IN p_profile_id BIGINT,
    IN p_user_id BIGINT,
    IN p_location_only TINYINT(1),
    IN p_registered_business_name VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_business_logo_url LONGTEXT CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_registration_license_no VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_gstin VARCHAR(15) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_owner_name VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_mobile VARCHAR(10) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_email VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_premises_address VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_village_area VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_mandal VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_district VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_state VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_pin_code VARCHAR(6) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_country VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_latitude DECIMAL(10,7),
    IN p_longitude DECIMAL(10,7),
    IN p_account_holder_name VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_bank_name VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_account_number VARCHAR(34) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_ifsc_code VARCHAR(11) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_branch_name VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_update_upi TINYINT(1),
    IN p_upi_id VARCHAR(255) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
)
BEGIN
    DECLARE v_exists BIGINT DEFAULT NULL;
    DECLARE v_now DATETIME(6) DEFAULT UTC_TIMESTAMP(6);
    DECLARE v_new_owner VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_new_mobile VARCHAR(10) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_new_email VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        RESIGNAL;
    END;

    SELECT `Id` INTO v_exists
    FROM `MiddlemanProfiles`
    WHERE `Id` = p_profile_id AND `UserId` = p_user_id
    LIMIT 1;

    IF v_exists IS NOT NULL THEN
        START TRANSACTION;

        UPDATE `MiddlemanProfiles`
        SET `PremisesAddress` = NULLIF(TRIM(p_premises_address), ''),
            `VillageArea` = NULLIF(TRIM(p_village_area), ''),
            `Mandal` = NULLIF(TRIM(p_mandal), ''),
            `District` = NULLIF(TRIM(p_district), ''),
            `State` = NULLIF(TRIM(p_state), ''),
            `PinCode` = NULLIF(TRIM(p_pin_code), ''),
            `Country` = COALESCE(NULLIF(TRIM(p_country), ''), NULLIF(TRIM(`Country`), ''), 'India'),
            `Latitude` = CASE WHEN p_latitude IS NOT NULL AND p_longitude IS NOT NULL THEN ROUND(p_latitude, 7) ELSE `Latitude` END,
            `Longitude` = CASE WHEN p_latitude IS NOT NULL AND p_longitude IS NOT NULL THEN ROUND(p_longitude, 7) ELSE `Longitude` END,
            `BusinessLogoUrl` = CASE WHEN p_location_only = 0 THEN NULLIF(TRIM(p_business_logo_url), '') ELSE `BusinessLogoUrl` END,
            `RegisteredBusinessName` = CASE WHEN p_location_only = 0 THEN COALESCE(NULLIF(TRIM(p_registered_business_name), ''), `RegisteredBusinessName`) ELSE `RegisteredBusinessName` END,
            `RegistrationLicenseNo` = CASE WHEN p_location_only = 0 THEN NULLIF(TRIM(p_registration_license_no), '') ELSE `RegistrationLicenseNo` END,
            `Gstin` = CASE WHEN p_location_only = 0 THEN UPPER(NULLIF(TRIM(p_gstin), '')) ELSE `Gstin` END,
            `AccountHolderName` = CASE WHEN p_location_only = 0 THEN NULLIF(TRIM(p_account_holder_name), '') ELSE `AccountHolderName` END,
            `BankName` = CASE WHEN p_location_only = 0 THEN NULLIF(TRIM(p_bank_name), '') ELSE `BankName` END,
            `AccountNumber` = CASE WHEN p_location_only = 0 THEN NULLIF(TRIM(p_account_number), '') ELSE `AccountNumber` END,
            `IfscCode` = CASE WHEN p_location_only = 0 THEN UPPER(NULLIF(TRIM(p_ifsc_code), '')) ELSE `IfscCode` END,
            `BranchName` = CASE WHEN p_location_only = 0 THEN NULLIF(TRIM(p_branch_name), '') ELSE `BranchName` END,
            `UpiId` = CASE WHEN p_location_only = 0 AND p_update_upi = 1 THEN NULLIF(TRIM(COALESCE(p_upi_id, '')), '') ELSE `UpiId` END,
            `OwnerName` = CASE WHEN p_location_only = 0 THEN COALESCE(NULLIF(TRIM(p_owner_name), ''), `OwnerName`) ELSE `OwnerName` END,
            `Mobile` = CASE WHEN p_location_only = 0 THEN COALESCE(NULLIF(TRIM(p_mobile), ''), `Mobile`) ELSE `Mobile` END,
            `Email` = CASE WHEN p_location_only = 0 THEN NULLIF(TRIM(p_email), '') ELSE `Email` END,
            `UpdatedAt` = v_now
        WHERE `Id` = p_profile_id AND `UserId` = p_user_id;

        IF p_location_only = 0 THEN
            SELECT `OwnerName`, `Mobile`, `Email`
            INTO v_new_owner, v_new_mobile, v_new_email
            FROM `MiddlemanProfiles`
            WHERE `Id` = p_profile_id AND `UserId` = p_user_id
            LIMIT 1;

            UPDATE `Users`
            SET `FullName` = COALESCE(NULLIF(TRIM(v_new_owner), ''), `FullName`),
                `Mobile` = COALESCE(NULLIF(TRIM(v_new_mobile), ''), `Mobile`),
                `Email` = v_new_email,
                `UpdatedAt` = v_now
            WHERE `Id` = p_user_id;
        END IF;

        UPDATE `Middleman`
        SET `UpdatedAt` = v_now
        WHERE `UserId` = p_user_id;

        COMMIT;

        SELECT
            mp.`Id`,
            mp.`UserId`,
            mp.`MiddlemanPortalId`,
            mp.`BusinessLogoUrl`,
            mp.`RegisteredBusinessName`,
            mp.`RegistrationLicenseNo`,
            mp.`Gstin`,
            mp.`OwnerName`,
            mp.`Mobile`,
            mp.`Email`,
            mp.`PremisesAddress`,
            mp.`VillageArea`,
            mp.`Mandal`,
            mp.`District`,
            mp.`State`,
            mp.`PinCode`,
            mp.`Country`,
            mp.`Latitude`,
            mp.`Longitude`,
            mp.`AccountHolderName`,
            mp.`BankName`,
            mp.`AccountNumber`,
            mp.`IfscCode`,
            mp.`BranchName`,
            mp.`UpiId`,
            mp.`CreatedAt`,
            mp.`UpdatedAt`
        FROM `MiddlemanProfiles` mp
        WHERE mp.`Id` = p_profile_id AND mp.`UserId` = p_user_id
        LIMIT 1;
    ELSE
        SELECT
            mp.`Id`,
            mp.`UserId`,
            mp.`MiddlemanPortalId`,
            mp.`BusinessLogoUrl`,
            mp.`RegisteredBusinessName`,
            mp.`RegistrationLicenseNo`,
            mp.`Gstin`,
            mp.`OwnerName`,
            mp.`Mobile`,
            mp.`Email`,
            mp.`PremisesAddress`,
            mp.`VillageArea`,
            mp.`Mandal`,
            mp.`District`,
            mp.`State`,
            mp.`PinCode`,
            mp.`Country`,
            mp.`Latitude`,
            mp.`Longitude`,
            mp.`AccountHolderName`,
            mp.`BankName`,
            mp.`AccountNumber`,
            mp.`IfscCode`,
            mp.`BranchName`,
            mp.`UpiId`,
            mp.`CreatedAt`,
            mp.`UpdatedAt`
        FROM `MiddlemanProfiles` mp
        WHERE 1 = 0;
    END IF;
END$$

-- 5. Get Payment Settings (Bank + UPI)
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

-- 6. Upsert Middleman UPI ID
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

DELIMITER ;
