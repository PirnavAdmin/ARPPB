-- ============================================================================
-- ARPPB (AgriConnect) - Middleman Principal Place of Business & Location Sync
-- ============================================================================
-- Strict compliance:
--   * ZERO new database tables created
--   * ZERO existing tables or columns dropped
--   * ZERO existing records deleted
--   * Adds only nullable Mandal & Country columns to existing MiddlemanProfiles
--   * Updates existing SPs: sp_MiddlemanGetDashboardProfile,
--     sp_VendorPartners_GetMiddlemen, sp_VendorPartners_GetMiddlemanById
--   * Idempotent & safe for repeated execution on MariaDB / MySQL
-- ============================================================================

DELIMITER $$

DROP PROCEDURE IF EXISTS `sp_temp_add_middleman_location_cols`$$
CREATE PROCEDURE `sp_temp_add_middleman_location_cols`()
BEGIN
    IF NOT EXISTS (
        SELECT 1
        FROM `INFORMATION_SCHEMA`.`COLUMNS`
        WHERE `TABLE_SCHEMA` = DATABASE()
          AND `TABLE_NAME` = 'MiddlemanProfiles'
          AND `COLUMN_NAME` = 'Mandal'
    ) THEN
        ALTER TABLE `MiddlemanProfiles`
            ADD COLUMN `Mandal` VARCHAR(100) NULL AFTER `VillageArea`;
    END IF;

    IF NOT EXISTS (
        SELECT 1
        FROM `INFORMATION_SCHEMA`.`COLUMNS`
        WHERE `TABLE_SCHEMA` = DATABASE()
          AND `TABLE_NAME` = 'MiddlemanProfiles'
          AND `COLUMN_NAME` = 'Country'
    ) THEN
        ALTER TABLE `MiddlemanProfiles`
            ADD COLUMN `Country` VARCHAR(100) NULL DEFAULT 'India' AFTER `PinCode`;
    END IF;

    IF NOT EXISTS (
        SELECT 1
        FROM `INFORMATION_SCHEMA`.`COLUMNS`
        WHERE `TABLE_SCHEMA` = DATABASE()
          AND `TABLE_NAME` = 'MiddlemanProfiles'
          AND `COLUMN_NAME` = 'Latitude'
    ) THEN
        ALTER TABLE `MiddlemanProfiles`
            ADD COLUMN `Latitude` DECIMAL(10,7) NULL;
    END IF;

    IF NOT EXISTS (
        SELECT 1
        FROM `INFORMATION_SCHEMA`.`COLUMNS`
        WHERE `TABLE_SCHEMA` = DATABASE()
          AND `TABLE_NAME` = 'MiddlemanProfiles'
          AND `COLUMN_NAME` = 'Longitude'
    ) THEN
        ALTER TABLE `MiddlemanProfiles`
            ADD COLUMN `Longitude` DECIMAL(10,7) NULL;
    END IF;
END$$

CALL `sp_temp_add_middleman_location_cols`()$$
DROP PROCEDURE IF EXISTS `sp_temp_add_middleman_location_cols`$$

-- Backfill NULL Country to 'India' only where an address or state is already present
UPDATE `MiddlemanProfiles`
SET `Country` = 'India'
WHERE `Country` IS NULL
  AND (`State` IS NOT NULL OR `District` IS NOT NULL OR `PremisesAddress` IS NOT NULL)$$

-- ============================================================================
-- 1. Update sp_MiddlemanGetDashboardProfile to expose complete business location
-- ============================================================================
DROP PROCEDURE IF EXISTS `sp_MiddlemanGetDashboardProfile`$$
CREATE PROCEDURE `sp_MiddlemanGetDashboardProfile`(IN p_middleman_id BIGINT)
BEGIN
    SELECT
        u.`Id` AS Id,
        u.`Id` AS UserId,
        COALESCE(mp.`MiddlemanPortalId`, '') AS MiddlemanId,
        COALESCE(mp.`MiddlemanPortalId`, '') AS MiddlemenCode,
        COALESCE(mp.`RegisteredBusinessName`, '') AS BusinessName,
        COALESCE(mp.`RegisteredBusinessName`, '') AS RegisteredBusinessName,
        COALESCE(mp.`OwnerName` COLLATE utf8mb4_unicode_ci, u.`FullName` COLLATE utf8mb4_unicode_ci, '') AS OwnerName,
        COALESCE(mp.`OwnerName` COLLATE utf8mb4_unicode_ci, u.`FullName` COLLATE utf8mb4_unicode_ci, '') AS FullName,
        COALESCE(mp.`Email` COLLATE utf8mb4_unicode_ci, u.`Email` COLLATE utf8mb4_unicode_ci, '') AS Email,
        COALESCE(mp.`Mobile` COLLATE utf8mb4_unicode_ci, u.`Mobile` COLLATE utf8mb4_unicode_ci, '') AS Mobile,
        COALESCE(CAST(u.`Role` AS CHAR) COLLATE utf8mb4_unicode_ci, '') AS Role,
        COALESCE(u.`IsActive`, 0) AS IsActive,
        COALESCE(mp.`Gstin`, '') AS Gstin,
        COALESCE(mp.`PremisesAddress`, '') AS PremisesAddress,
        COALESCE(mp.`VillageArea`, '') AS VillageArea,
        COALESCE(mp.`Mandal`, '') AS Mandal,
        COALESCE(mp.`District`, '') AS District,
        COALESCE(mp.`State`, '') AS State,
        COALESCE(mp.`PinCode`, '') AS PinCode,
        COALESCE(NULLIF(TRIM(mp.`Country`), ''), 'India') AS Country,
        mp.`Latitude` AS Latitude,
        mp.`Longitude` AS Longitude
    FROM `Users` u
    LEFT JOIN `MiddlemanProfiles` mp ON mp.`UserId` = u.`Id`
    WHERE u.`Id` = p_middleman_id;
END$$

-- ============================================================================
-- 2. Update sp_VendorPartners_GetMiddlemen to surface live MiddlemanProfiles location
-- ============================================================================
DROP PROCEDURE IF EXISTS `sp_VendorPartners_GetMiddlemen`$$
CREATE PROCEDURE `sp_VendorPartners_GetMiddlemen`(
    IN p_vendor_id BIGINT,
    IN p_search VARCHAR(255),
    IN p_district VARCHAR(120),
    IN p_state VARCHAR(120),
    IN p_status VARCHAR(40)
)
BEGIN
    SELECT *
    FROM (
        SELECT
            m.`Id`,
            m.`MiddlemanCode` COLLATE utf8mb4_unicode_ci AS `MiddlemanCode`,
            COALESCE(NULLIF(TRIM(mp_linked.`OwnerName`), ''), m.`FullName`) COLLATE utf8mb4_unicode_ci AS `MiddlemanName`,
            COALESCE(NULLIF(TRIM(mp_linked.`Email`), ''), m.`Email`) COLLATE utf8mb4_unicode_ci AS `Email`,
            COALESCE(NULLIF(TRIM(mp_linked.`Mobile`), ''), m.`MobileNumber`, '') COLLATE utf8mb4_unicode_ci AS `MobileNumber`,
            COALESCE(NULLIF(TRIM(mp_linked.`RegisteredBusinessName`), ''), m.`BusinessName`, '') COLLATE utf8mb4_unicode_ci AS `BusinessName`,
            COALESCE(NULLIF(TRIM(mp_linked.`Gstin`), ''), m.`Gstin`, '') COLLATE utf8mb4_unicode_ci AS `Gstin`,
            COALESCE(m.`Pan`, '') COLLATE utf8mb4_unicode_ci AS `Pan`,
            COALESCE(NULLIF(TRIM(mp_linked.`PremisesAddress`), ''), NULLIF(TRIM(mp_linked.`VillageArea`), ''), m.`MarketYardLocation`, '') COLLATE utf8mb4_unicode_ci AS `MarketYardLocation`,
            COALESCE(NULLIF(TRIM(mp_linked.`PremisesAddress`), ''), m.`MarketYardLocation`, '') COLLATE utf8mb4_unicode_ci AS `PremisesAddress`,
            COALESCE(NULLIF(TRIM(mp_linked.`VillageArea`), ''), '') COLLATE utf8mb4_unicode_ci AS `VillageArea`,
            COALESCE(NULLIF(TRIM(mp_linked.`Mandal`), ''), '') COLLATE utf8mb4_unicode_ci AS `Mandal`,
            COALESCE(NULLIF(TRIM(mp_linked.`District`), ''), m.`District`, '') COLLATE utf8mb4_unicode_ci AS `District`,
            COALESCE(NULLIF(TRIM(mp_linked.`State`), ''), m.`State`, '') COLLATE utf8mb4_unicode_ci AS `State`,
            COALESCE(NULLIF(TRIM(mp_linked.`PinCode`), ''), m.`PinCode`) COLLATE utf8mb4_unicode_ci AS `PinCode`,
            COALESCE(NULLIF(TRIM(mp_linked.`Country`), ''), 'India') COLLATE utf8mb4_unicode_ci AS `Country`,
            mp_linked.`Latitude` AS `Latitude`,
            mp_linked.`Longitude` AS `Longitude`,
            COALESCE(m.`OpeningBalance`, 0.00) AS `OpeningBalance`,
            COALESCE(NULLIF(TRIM(mp_linked.`AccountNumber`), ''), m.`BankAccountNumber`) COLLATE utf8mb4_unicode_ci AS `BankAccountNumber`,
            COALESCE(NULLIF(TRIM(mp_linked.`AccountHolderName`), ''), m.`AccountHolderName`) COLLATE utf8mb4_unicode_ci AS `AccountHolderName`,
            COALESCE(NULLIF(TRIM(mp_linked.`BankName`), ''), m.`BankName`) COLLATE utf8mb4_unicode_ci AS `BankName`,
            COALESCE(NULLIF(TRIM(mp_linked.`IfscCode`), ''), m.`IfscCode`) COLLATE utf8mb4_unicode_ci AS `IfscCode`,
            COALESCE(NULLIF(TRIM(mp_linked.`BranchName`), ''), m.`BranchName`) COLLATE utf8mb4_unicode_ci AS `BranchName`,
            COUNT(p.`Id`) AS `TotalTransactions`,
            COALESCE(SUM(p.`Quantity`), 0.00) AS `TotalTransactionQuantity`,
            'Qtl' COLLATE utf8mb4_unicode_ci AS `QuantityUnit`,
            COALESCE(SUM(p.`TotalAmount`), 0.00) AS `TotalTransactionAmount`,
            COALESCE(SUM(p.`DueAmount`), 0.00) AS `DueAmount`,
            COALESCE(NULLIF(TRIM(m.`Status`), ''), 'Active') COLLATE utf8mb4_unicode_ci AS `Status`,
            m.`RegisteredAt`
        FROM `vendor_middlemen` m
        LEFT JOIN `vendor_middleman_links` vml ON vml.`VendorMiddlemanId` = m.`Id`
        LEFT JOIN `MiddlemanProfiles` mp_linked ON mp_linked.`UserId` = vml.`MiddlemanId`
        LEFT JOIN `vendor_middleman_purchases` p ON p.`MiddlemanId` = m.`Id`
        WHERE m.`VendorId` = p_vendor_id
        GROUP BY
            m.`Id`, m.`MiddlemanCode`, m.`FullName`, m.`Email`, m.`MobileNumber`,
            m.`BusinessName`, m.`Gstin`, m.`Pan`, m.`MarketYardLocation`, m.`District`,
            m.`State`, m.`PinCode`, m.`OpeningBalance`, m.`BankAccountNumber`,
            m.`AccountHolderName`, m.`BankName`, m.`IfscCode`, m.`BranchName`,
            m.`Status`, m.`RegisteredAt`,
            mp_linked.`RegisteredBusinessName`, mp_linked.`Gstin`,
            mp_linked.`PremisesAddress`, mp_linked.`VillageArea`, mp_linked.`Mandal`,
            mp_linked.`District`, mp_linked.`State`, mp_linked.`PinCode`,
            mp_linked.`Country`, mp_linked.`Latitude`, mp_linked.`Longitude`

        UNION ALL

        SELECT
            u.`Id`,
            COALESCE(NULLIF(TRIM(rm.`MiddlemanPortalId`), ''), NULLIF(TRIM(mp.`MiddlemanPortalId`), ''), CONCAT('MID-', YEAR(u.`CreatedAt`), '-', LPAD(u.`Id`, 4, '0'))) COLLATE utf8mb4_unicode_ci AS `MiddlemanCode`,
            COALESCE(NULLIF(TRIM(mp.`OwnerName`), ''), NULLIF(TRIM(u.`FullName`), ''), 'Registered Middleman') COLLATE utf8mb4_unicode_ci AS `MiddlemanName`,
            COALESCE(NULLIF(TRIM(mp.`Email`), ''), u.`Email`) COLLATE utf8mb4_unicode_ci AS `Email`,
            COALESCE(NULLIF(TRIM(u.`Mobile`), ''), COALESCE(mp.`Mobile`, '')) COLLATE utf8mb4_unicode_ci AS `MobileNumber`,
            COALESCE(NULLIF(TRIM(mp.`RegisteredBusinessName`), ''), NULLIF(TRIM(u.`FullName`), ''), '') COLLATE utf8mb4_unicode_ci AS `BusinessName`,
            COALESCE(mp.`Gstin`, '') COLLATE utf8mb4_unicode_ci AS `Gstin`,
            '' COLLATE utf8mb4_unicode_ci AS `Pan`,
            COALESCE(NULLIF(TRIM(mp.`PremisesAddress`), ''), NULLIF(TRIM(mp.`VillageArea`), ''), '') COLLATE utf8mb4_unicode_ci AS `MarketYardLocation`,
            COALESCE(mp.`PremisesAddress`, '') COLLATE utf8mb4_unicode_ci AS `PremisesAddress`,
            COALESCE(mp.`VillageArea`, '') COLLATE utf8mb4_unicode_ci AS `VillageArea`,
            COALESCE(mp.`Mandal`, '') COLLATE utf8mb4_unicode_ci AS `Mandal`,
            COALESCE(mp.`District`, '') COLLATE utf8mb4_unicode_ci AS `District`,
            COALESCE(mp.`State`, '') COLLATE utf8mb4_unicode_ci AS `State`,
            mp.`PinCode` COLLATE utf8mb4_unicode_ci AS `PinCode`,
            COALESCE(NULLIF(TRIM(mp.`Country`), ''), 'India') COLLATE utf8mb4_unicode_ci AS `Country`,
            mp.`Latitude` AS `Latitude`,
            mp.`Longitude` AS `Longitude`,
            0.00 AS `OpeningBalance`,
            mp.`AccountNumber` COLLATE utf8mb4_unicode_ci AS `BankAccountNumber`,
            mp.`AccountHolderName` COLLATE utf8mb4_unicode_ci AS `AccountHolderName`,
            mp.`BankName` COLLATE utf8mb4_unicode_ci AS `BankName`,
            mp.`IfscCode` COLLATE utf8mb4_unicode_ci AS `IfscCode`,
            mp.`BranchName` COLLATE utf8mb4_unicode_ci AS `BranchName`,
            0 AS `TotalTransactions`,
            0.00 AS `TotalTransactionQuantity`,
            'Qtl' COLLATE utf8mb4_unicode_ci AS `QuantityUnit`,
            0.00 AS `TotalTransactionAmount`,
            0.00 AS `DueAmount`,
            CASE WHEN u.`IsActive` = 1 THEN 'Active' ELSE 'Inactive' END COLLATE utf8mb4_unicode_ci AS `Status`,
            u.`CreatedAt` AS `RegisteredAt`
        FROM `Users` u
        LEFT JOIN (
            SELECT `UserId`, MAX(`MiddlemanPortalId`) AS `MiddlemanPortalId`
            FROM `Middleman`
            GROUP BY `UserId`
        ) rm ON rm.`UserId` = u.`Id`
        LEFT JOIN (
            SELECT
                `UserId`,
                MAX(`MiddlemanPortalId`) AS `MiddlemanPortalId`,
                MAX(`RegisteredBusinessName`) AS `RegisteredBusinessName`,
                MAX(`Gstin`) AS `Gstin`,
                MAX(`PremisesAddress`) AS `PremisesAddress`,
                MAX(`VillageArea`) AS `VillageArea`,
                MAX(`Mandal`) AS `Mandal`,
                MAX(`District`) AS `District`,
                MAX(`State`) AS `State`,
                MAX(`PinCode`) AS `PinCode`,
                MAX(`Country`) AS `Country`,
                MAX(`Latitude`) AS `Latitude`,
                MAX(`Longitude`) AS `Longitude`,
                MAX(`AccountHolderName`) AS `AccountHolderName`,
                MAX(`BankName`) AS `BankName`,
                MAX(`AccountNumber`) AS `AccountNumber`,
                MAX(`IfscCode`) AS `IfscCode`,
                MAX(`BranchName`) AS `BranchName`,
                MAX(`Email`) AS `Email`,
                MAX(`Mobile`) AS `Mobile`,
                MAX(`OwnerName`) AS `OwnerName`
            FROM `MiddlemanProfiles`
            GROUP BY `UserId`
        ) mp ON mp.`UserId` = u.`Id`
        WHERE u.`Role` = 'Middleman'
          AND NOT EXISTS (
              SELECT 1
              FROM `vendor_middlemen` vm2
              WHERE vm2.`VendorId` = p_vendor_id
                AND (
                    (NULLIF(TRIM(u.`Mobile`), '') IS NOT NULL
                     AND TRIM(vm2.`MobileNumber`) COLLATE utf8mb4_unicode_ci = TRIM(u.`Mobile`) COLLATE utf8mb4_unicode_ci)
                    OR (rm.`MiddlemanPortalId` IS NOT NULL
                        AND TRIM(vm2.`MiddlemanCode`) COLLATE utf8mb4_unicode_ci = TRIM(rm.`MiddlemanPortalId`) COLLATE utf8mb4_unicode_ci)
                )
          )
    ) combined_middlemen
    WHERE (p_district IS NULL OR p_district = '' OR LOWER(p_district) = 'all' OR LOWER(combined_middlemen.`District`) = LOWER(p_district))
      AND (p_state IS NULL OR p_state = '' OR LOWER(p_state) = 'all' OR LOWER(combined_middlemen.`State`) = LOWER(p_state))
      AND (p_status IS NULL OR p_status = '' OR LOWER(p_status) = 'all' OR LOWER(combined_middlemen.`Status`) = LOWER(p_status))
      AND (
          p_search IS NULL OR p_search = '' OR
          LOWER(combined_middlemen.`MiddlemanCode`) LIKE CONCAT('%', LOWER(p_search), '%') OR
          LOWER(combined_middlemen.`MiddlemanName`) LIKE CONCAT('%', LOWER(p_search), '%') OR
          LOWER(combined_middlemen.`BusinessName`) LIKE CONCAT('%', LOWER(p_search), '%') OR
          LOWER(combined_middlemen.`MobileNumber`) LIKE CONCAT('%', LOWER(p_search), '%') OR
          LOWER(combined_middlemen.`Gstin`) LIKE CONCAT('%', LOWER(p_search), '%')
      )
    ORDER BY combined_middlemen.`RegisteredAt` DESC, combined_middlemen.`MiddlemanCode`;
END$$

-- ============================================================================
-- 3. Update sp_VendorPartners_GetMiddlemanById to surface live MiddlemanProfiles location
-- ============================================================================
DROP PROCEDURE IF EXISTS `sp_VendorPartners_GetMiddlemanById`$$
CREATE PROCEDURE `sp_VendorPartners_GetMiddlemanById`(
    IN p_vendor_id BIGINT,
    IN p_middleman_id_or_code VARCHAR(100)
)
BEGIN
    DECLARE v_mid_id BIGINT DEFAULT NULL;
    DECLARE v_user_id BIGINT DEFAULT NULL;

    SELECT m.`Id` INTO v_mid_id
    FROM `vendor_middlemen` m
    WHERE m.`VendorId` = p_vendor_id
      AND (m.`MiddlemanCode` COLLATE utf8mb4_unicode_ci = p_middleman_id_or_code OR CAST(m.`Id` AS CHAR) COLLATE utf8mb4_unicode_ci = p_middleman_id_or_code)
    LIMIT 1;

    IF v_mid_id IS NOT NULL THEN
        -- Result Set 1: Vendor-scoped Middleman Detail (with live MiddlemanProfiles location)
        SELECT
            m.`Id`, m.`MiddlemanCode`, m.`FullName`, m.`Email`, m.`MobileNumber`,
            COALESCE(NULLIF(TRIM(mp.`RegisteredBusinessName`), ''), m.`BusinessName`) AS `BusinessName`,
            COALESCE(NULLIF(TRIM(mp.`Gstin`), ''), m.`Gstin`) AS `Gstin`,
            m.`Pan`,
            COALESCE(NULLIF(TRIM(mp.`PremisesAddress`), ''), NULLIF(TRIM(mp.`VillageArea`), ''), m.`MarketYardLocation`) AS `MarketYardLocation`,
            COALESCE(NULLIF(TRIM(mp.`PremisesAddress`), ''), m.`MarketYardLocation`, '') AS `PremisesAddress`,
            COALESCE(NULLIF(TRIM(mp.`VillageArea`), ''), '') AS `VillageArea`,
            COALESCE(NULLIF(TRIM(mp.`Mandal`), ''), '') AS `Mandal`,
            COALESCE(NULLIF(TRIM(mp.`District`), ''), m.`District`) AS `District`,
            COALESCE(NULLIF(TRIM(mp.`State`), ''), m.`State`) AS `State`,
            COALESCE(NULLIF(TRIM(mp.`PinCode`), ''), m.`PinCode`) AS `PinCode`,
            COALESCE(NULLIF(TRIM(mp.`Country`), ''), 'India') AS `Country`,
            mp.`Latitude` AS `Latitude`,
            mp.`Longitude` AS `Longitude`,
            m.`OpeningBalance`, m.`BankAccountNumber`,
            m.`AccountHolderName`, m.`BankName`, m.`IfscCode`, m.`BranchName`,
            m.`Status`, m.`RegisteredAt`
        FROM `vendor_middlemen` m
        LEFT JOIN `vendor_middleman_links` vml ON vml.`VendorMiddlemanId` = m.`Id`
        LEFT JOIN `MiddlemanProfiles` mp ON mp.`UserId` = vml.`MiddlemanId`
        WHERE m.`Id` = v_mid_id
        LIMIT 1;

        -- Result Set 2: Purchases
        SELECT
            p.`Id`, p.`PurchaseCode`, p.`BillNumber`, p.`CropName`, p.`CropVariety`,
            p.`Quantity`, p.`Unit`, p.`RatePerUnit`, p.`TotalAmount`, p.`DueAmount`,
            p.`PaymentStatus`, p.`PurchaseDate`
        FROM `vendor_middleman_purchases` p
        WHERE p.`MiddlemanId` = v_mid_id
        ORDER BY p.`PurchaseDate` DESC;

        -- Result Set 3: Payments
        SELECT
            pay.`Id`, pay.`PaymentCode`, pay.`VoucherNumber`, pay.`Amount`, pay.`PaymentMethod`,
            pay.`PaymentDate`, pay.`ReferenceNumber`, pay.`Status`, pay.`Notes`
        FROM `vendor_middleman_payments` pay
        WHERE pay.`MiddlemanId` = v_mid_id
        ORDER BY pay.`PaymentDate` DESC;

        -- Result Set 4: OTP Logs
        SELECT
            o.`Id`, o.`OtpCode`, o.`Purpose`, o.`ActionDetails`, o.`Status`,
            o.`VerifiedAt`, o.`CreatedAt`
        FROM `vendor_middleman_otp_logs` o
        WHERE o.`MiddlemanId` = v_mid_id
        ORDER BY o.`CreatedAt` DESC;
    ELSE
        SELECT u.`Id` INTO v_user_id
        FROM `Users` u
        LEFT JOIN `Middleman` rm ON rm.`UserId` = u.`Id`
        LEFT JOIN `MiddlemanProfiles` mp ON mp.`UserId` = u.`Id`
        WHERE u.`Role` = 'Middleman'
          AND (
              COALESCE(NULLIF(TRIM(rm.`MiddlemanPortalId`), ''), NULLIF(TRIM(mp.`MiddlemanPortalId`), ''), CONCAT('MID-', YEAR(u.`CreatedAt`), '-', LPAD(u.`Id`, 4, '0'))) COLLATE utf8mb4_unicode_ci = p_middleman_id_or_code
              OR CAST(u.`Id` AS CHAR) COLLATE utf8mb4_unicode_ci = p_middleman_id_or_code
          )
        LIMIT 1;

        -- Result Set 1: Platform-registered Middleman Detail
        SELECT
            u.`Id`,
            COALESCE(NULLIF(TRIM(rm.`MiddlemanPortalId`), ''), NULLIF(TRIM(mp.`MiddlemanPortalId`), ''), CONCAT('MID-', YEAR(u.`CreatedAt`), '-', LPAD(u.`Id`, 4, '0'))) AS `MiddlemanCode`,
            COALESCE(NULLIF(TRIM(mp.`OwnerName`), ''), u.`FullName`) AS `FullName`,
            COALESCE(NULLIF(TRIM(mp.`Email`), ''), u.`Email`) AS `Email`,
            COALESCE(NULLIF(TRIM(u.`Mobile`), ''), COALESCE(mp.`Mobile`, '')) AS `MobileNumber`,
            COALESCE(NULLIF(TRIM(mp.`RegisteredBusinessName`), ''), u.`FullName`) AS `BusinessName`,
            COALESCE(mp.`Gstin`, '') AS `Gstin`,
            '' AS `Pan`,
            COALESCE(NULLIF(TRIM(mp.`PremisesAddress`), ''), NULLIF(TRIM(mp.`VillageArea`), ''), '') AS `MarketYardLocation`,
            COALESCE(mp.`PremisesAddress`, '') AS `PremisesAddress`,
            COALESCE(mp.`VillageArea`, '') AS `VillageArea`,
            COALESCE(mp.`Mandal`, '') AS `Mandal`,
            COALESCE(mp.`District`, '') AS `District`,
            COALESCE(mp.`State`, '') AS `State`,
            mp.`PinCode`,
            COALESCE(NULLIF(TRIM(mp.`Country`), ''), 'India') AS `Country`,
            mp.`Latitude` AS `Latitude`,
            mp.`Longitude` AS `Longitude`,
            0.00 AS `OpeningBalance`,
            mp.`AccountNumber` AS `BankAccountNumber`,
            mp.`AccountHolderName`,
            mp.`BankName`,
            mp.`IfscCode`,
            mp.`BranchName`,
            CASE WHEN u.`IsActive` = 1 THEN 'Active' ELSE 'Inactive' END AS `Status`,
            u.`CreatedAt` AS `RegisteredAt`
        FROM `Users` u
        LEFT JOIN `Middleman` rm ON rm.`UserId` = u.`Id`
        LEFT JOIN `MiddlemanProfiles` mp ON mp.`UserId` = u.`Id`
        WHERE u.`Id` = v_user_id
        LIMIT 1;

        -- Result Set 2: Purchases (empty)
        SELECT
            p.`Id`, p.`PurchaseCode`, p.`BillNumber`, p.`CropName`, p.`CropVariety`,
            p.`Quantity`, p.`Unit`, p.`RatePerUnit`, p.`TotalAmount`, p.`DueAmount`,
            p.`PaymentStatus`, p.`PurchaseDate`
        FROM `vendor_middleman_purchases` p
        WHERE 1 = 0;

        -- Result Set 3: Payments (empty)
        SELECT
            pay.`Id`, pay.`PaymentCode`, pay.`VoucherNumber`, pay.`Amount`, pay.`PaymentMethod`,
            pay.`PaymentDate`, pay.`ReferenceNumber`, pay.`Status`, pay.`Notes`
        FROM `vendor_middleman_payments` pay
        WHERE 1 = 0;

        -- Result Set 4: OTP Logs (empty)
        SELECT
            o.`Id`, o.`OtpCode`, o.`Purpose`, o.`ActionDetails`, o.`Status`,
            o.`VerifiedAt`, o.`CreatedAt`
        FROM `vendor_middleman_otp_logs` o
        WHERE 1 = 0;
    END IF;
END$$

-- ----------------------------------------------------------------------------
-- 4. Paginated Middleman profile directory list (replaces inline Users EF)
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_MiddlemanProfile_GetAll`$$
CREATE PROCEDURE `sp_MiddlemanProfile_GetAll`(
    IN p_status VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_district VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_search VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_page INT,
    IN p_page_size INT
)
BEGIN
    DECLARE v_status VARCHAR(20) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_district VARCHAR(100) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_search VARCHAR(160) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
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

    -- Result Set 1: Total count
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

    -- Result Set 2: Paginated profiles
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
-- 5. Check current user mobile + mobile/email uniqueness for profile updates
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_MiddlemanProfile_CheckContactAvailability`$$
CREATE PROCEDURE `sp_MiddlemanProfile_CheckContactAvailability`(
    IN p_user_id BIGINT,
    IN p_mobile VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_email VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
)
BEGIN
    DECLARE v_clean_mobile VARCHAR(20) COLLATE utf8mb4_unicode_ci DEFAULT TRIM(COALESCE(p_mobile, ''));
    DECLARE v_clean_email VARCHAR(100) COLLATE utf8mb4_unicode_ci DEFAULT TRIM(COALESCE(p_email, ''));
    DECLARE v_current_mobile VARCHAR(20) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_mobile_conflict TINYINT(1) DEFAULT 0;
    DECLARE v_email_conflict TINYINT(1) DEFAULT 0;

    SELECT u.`Mobile`
      INTO v_current_mobile
      FROM `Users` u
     WHERE u.`Id` = p_user_id
     LIMIT 1;

    IF v_clean_mobile <> '' THEN
        SELECT CASE WHEN EXISTS (
            SELECT 1 FROM `Users` u
             WHERE u.`Id` <> p_user_id
               AND COALESCE(u.`Mobile`, '') COLLATE utf8mb4_unicode_ci = v_clean_mobile COLLATE utf8mb4_unicode_ci
        ) THEN 1 ELSE 0 END
          INTO v_mobile_conflict;
    END IF;

    IF v_clean_email <> '' THEN
        SELECT CASE WHEN EXISTS (
            SELECT 1 FROM `Users` u
             WHERE u.`Id` <> p_user_id
               AND LOWER(COALESCE(u.`Email`, '')) COLLATE utf8mb4_unicode_ci = LOWER(v_clean_email) COLLATE utf8mb4_unicode_ci
        ) THEN 1 ELSE 0 END
          INTO v_email_conflict;
    END IF;

    SELECT
        v_current_mobile AS `CurrentMobile`,
        v_mobile_conflict AS `MobileConflict`,
        v_email_conflict AS `EmailConflict`;
END$$

DELIMITER ;
