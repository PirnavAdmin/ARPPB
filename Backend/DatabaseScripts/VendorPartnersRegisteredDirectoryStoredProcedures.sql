-- ============================================================================
-- Vendor Partners: Registered Directory Stored Procedures
-- Includes all existing & newly registered Middlemen, Farmers, and Customers
-- from the platform registration tables (Users, Farmers, Middleman,
-- MiddlemanProfiles, Customers, customer_profiles) alongside vendor-specific
-- partner records (vendor_farmers, vendor_middlemen, vendor_customers),
-- deduplicated per vendor with zero duplicate candidates.
--
-- No new tables created. No table schemas modified. No API contracts changed.
-- Safe to re-run: drops and recreates only the Vendor Partners directory SPs.
-- ============================================================================

DELIMITER $$

-- ============================================================================
-- 1. FARMERS DIRECTORY & PROFILE
-- ============================================================================

DROP PROCEDURE IF EXISTS `sp_VendorPartners_GetFarmersOverview`$$
CREATE PROCEDURE `sp_VendorPartners_GetFarmersOverview`(
    IN p_vendor_id BIGINT
)
BEGIN
    SELECT
        COUNT(*) AS TotalFarmers,
        COALESCE(SUM(CASE WHEN LOWER(all_f.`Status`) = 'active' THEN 1 ELSE 0 END), 0) AS ActiveFarmers,
        COALESCE(SUM(CASE WHEN LOWER(all_f.`Status`) <> 'active' THEN 1 ELSE 0 END), 0) AS InactiveFarmers,
        (SELECT COUNT(*)
           FROM `vendor_farmer_purchases` p
           INNER JOIN `vendor_farmers` vf ON vf.`Id` = p.`FarmerId`
          WHERE vf.`VendorId` = p_vendor_id) AS TotalPurchases,
        (SELECT COALESCE(SUM(p.`Quantity`), 0)
           FROM `vendor_farmer_purchases` p
           INNER JOIN `vendor_farmers` vf ON vf.`Id` = p.`FarmerId`
          WHERE vf.`VendorId` = p_vendor_id) AS TotalQuantityProcured,
        'Qtl' AS QuantityUnit,
        (SELECT COALESCE(SUM(p.`TotalAmount`), 0)
           FROM `vendor_farmer_purchases` p
           INNER JOIN `vendor_farmers` vf ON vf.`Id` = p.`FarmerId`
          WHERE vf.`VendorId` = p_vendor_id) AS TotalPurchaseAmount,
        (SELECT COALESCE(SUM(p.`DueAmount`), 0)
           FROM `vendor_farmer_purchases` p
           INNER JOIN `vendor_farmers` vf ON vf.`Id` = p.`FarmerId`
          WHERE vf.`VendorId` = p_vendor_id) AS TotalPayablesDue
    FROM (
        SELECT
            vf.`FarmerCode` COLLATE utf8mb4_unicode_ci AS PartnerKey,
            COALESCE(NULLIF(TRIM(vf.`Status`), ''), 'Active') COLLATE utf8mb4_unicode_ci AS `Status`
        FROM `vendor_farmers` vf
        WHERE vf.`VendorId` = p_vendor_id

        UNION ALL

        SELECT
            COALESCE(NULLIF(TRIM(rf.`FarmerCode`), ''), CONCAT('FAR-', YEAR(u.`CreatedAt`), '-', LPAD(u.`Id`, 4, '0'))) COLLATE utf8mb4_unicode_ci AS PartnerKey,
            CASE WHEN u.`IsActive` = 1 THEN 'Active' ELSE 'Inactive' END COLLATE utf8mb4_unicode_ci AS `Status`
        FROM `Users` u
        LEFT JOIN `Farmers` rf ON rf.`UserId` = u.`Id`
        WHERE u.`Role` = 'Farmer'
          AND NOT EXISTS (
              SELECT 1
              FROM `vendor_farmers` vf2
              WHERE vf2.`VendorId` = p_vendor_id
                AND (
                    (NULLIF(TRIM(u.`Mobile`), '') IS NOT NULL
                     AND TRIM(vf2.`MobileNumber`) COLLATE utf8mb4_unicode_ci = TRIM(u.`Mobile`) COLLATE utf8mb4_unicode_ci)
                    OR (rf.`FarmerCode` IS NOT NULL
                        AND TRIM(vf2.`FarmerCode`) COLLATE utf8mb4_unicode_ci = TRIM(rf.`FarmerCode`) COLLATE utf8mb4_unicode_ci)
                )
          )
    ) all_f;
END$$

DROP PROCEDURE IF EXISTS `sp_VendorPartners_GetFarmers`$$
CREATE PROCEDURE `sp_VendorPartners_GetFarmers`(
    IN p_vendor_id BIGINT,
    IN p_search VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_district VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_state VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_crop VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_status VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
)
BEGIN
    SELECT *
    FROM (
        SELECT
            f.`Id`,
            f.`FarmerCode` COLLATE utf8mb4_unicode_ci AS `FarmerCode`,
            f.`FullName` COLLATE utf8mb4_unicode_ci AS `FarmerName`,
            f.`FatherOrSpouseName` COLLATE utf8mb4_unicode_ci AS `FatherOrSpouseName`,
            COALESCE(f.`RegisteredCrops`, '') COLLATE utf8mb4_unicode_ci AS `RegisteredCrops`,
            COALESCE(f.`MobileNumber`, '') COLLATE utf8mb4_unicode_ci AS `MobileNumber`,
            f.`Email` COLLATE utf8mb4_unicode_ci AS `Email`,
            COALESCE(f.`Village`, '') COLLATE utf8mb4_unicode_ci AS `Village`,
            f.`Mandal` COLLATE utf8mb4_unicode_ci AS `Mandal`,
            f.`Address` COLLATE utf8mb4_unicode_ci AS `Address`,
            COALESCE(f.`District`, '') COLLATE utf8mb4_unicode_ci AS `District`,
            COALESCE(f.`State`, '') COLLATE utf8mb4_unicode_ci AS `State`,
            f.`PinCode` COLLATE utf8mb4_unicode_ci AS `PinCode`,
            COALESCE(f.`LandAcres`, 0.00) AS `LandAcres`,
            f.`BankAccountNumber` COLLATE utf8mb4_unicode_ci AS `BankAccountNumber`,
            f.`AccountHolderName` COLLATE utf8mb4_unicode_ci AS `AccountHolderName`,
            f.`BankName` COLLATE utf8mb4_unicode_ci AS `BankName`,
            f.`IfscCode` COLLATE utf8mb4_unicode_ci AS `IfscCode`,
            f.`BranchName` COLLATE utf8mb4_unicode_ci AS `BranchName`,
            f.`AadhaarNumber` COLLATE utf8mb4_unicode_ci AS `AadhaarNumber`,
            COUNT(p.`Id`) AS `TotalPurchases`,
            COALESCE(SUM(p.`Quantity`), 0.00) AS `TotalPurchaseQuantity`,
            'Qtl' COLLATE utf8mb4_unicode_ci AS `QuantityUnit`,
            COALESCE(SUM(p.`TotalAmount`), 0.00) AS `TotalPurchaseAmount`,
            COALESCE(SUM(p.`DueAmount`), 0.00) AS `DueAmount`,
            COALESCE(NULLIF(TRIM(f.`Status`), ''), 'Active') COLLATE utf8mb4_unicode_ci AS `Status`,
            f.`RegisteredAt`
        FROM `vendor_farmers` f
        LEFT JOIN `vendor_farmer_purchases` p ON p.`FarmerId` = f.`Id`
        WHERE f.`VendorId` = p_vendor_id
        GROUP BY
            f.`Id`, f.`FarmerCode`, f.`FullName`, f.`FatherOrSpouseName`, f.`RegisteredCrops`,
            f.`MobileNumber`, f.`Email`, f.`Village`, f.`Mandal`, f.`Address`, f.`District`,
            f.`State`, f.`PinCode`, f.`LandAcres`, f.`BankAccountNumber`, f.`AccountHolderName`,
            f.`BankName`, f.`IfscCode`, f.`BranchName`, f.`AadhaarNumber`, f.`Status`, f.`RegisteredAt`

        UNION ALL

        SELECT
            u.`Id`,
            COALESCE(NULLIF(TRIM(rf.`FarmerCode`), ''), CONCAT('FAR-', YEAR(u.`CreatedAt`), '-', LPAD(u.`Id`, 4, '0'))) COLLATE utf8mb4_unicode_ci AS `FarmerCode`,
            COALESCE(NULLIF(TRIM(u.`FullName`), ''), 'Registered Farmer') COLLATE utf8mb4_unicode_ci AS `FarmerName`,
            CAST(NULL AS CHAR(150)) COLLATE utf8mb4_unicode_ci AS `FatherOrSpouseName`,
            COALESCE(NULLIF(TRIM(rf.`PrimaryCrops`), ''), '') COLLATE utf8mb4_unicode_ci AS `RegisteredCrops`,
            COALESCE(NULLIF(TRIM(u.`Mobile`), ''), COALESCE(rf.`Mobile`, '')) COLLATE utf8mb4_unicode_ci AS `MobileNumber`,
            u.`Email` COLLATE utf8mb4_unicode_ci AS `Email`,
            COALESCE(rf.`Village`, '') COLLATE utf8mb4_unicode_ci AS `Village`,
            rf.`Mandal` COLLATE utf8mb4_unicode_ci AS `Mandal`,
            rf.`Address` COLLATE utf8mb4_unicode_ci AS `Address`,
            COALESCE(rf.`District`, '') COLLATE utf8mb4_unicode_ci AS `District`,
            COALESCE(rf.`State`, '') COLLATE utf8mb4_unicode_ci AS `State`,
            rf.`PinCode` COLLATE utf8mb4_unicode_ci AS `PinCode`,
            COALESCE(rf.`TotalLandArea`, 0.00) AS `LandAcres`,
            CAST(NULL AS CHAR(50)) COLLATE utf8mb4_unicode_ci AS `BankAccountNumber`,
            CAST(NULL AS CHAR(150)) COLLATE utf8mb4_unicode_ci AS `AccountHolderName`,
            CAST(NULL AS CHAR(100)) COLLATE utf8mb4_unicode_ci AS `BankName`,
            CAST(NULL AS CHAR(20)) COLLATE utf8mb4_unicode_ci AS `IfscCode`,
            CAST(NULL AS CHAR(100)) COLLATE utf8mb4_unicode_ci AS `BranchName`,
            CAST(NULL AS CHAR(20)) COLLATE utf8mb4_unicode_ci AS `AadhaarNumber`,
            0 AS `TotalPurchases`,
            0.00 AS `TotalPurchaseQuantity`,
            'Qtl' COLLATE utf8mb4_unicode_ci AS `QuantityUnit`,
            0.00 AS `TotalPurchaseAmount`,
            0.00 AS `DueAmount`,
            CASE WHEN u.`IsActive` = 1 THEN 'Active' ELSE 'Inactive' END COLLATE utf8mb4_unicode_ci AS `Status`,
            u.`CreatedAt` AS `RegisteredAt`
        FROM `Users` u
        LEFT JOIN (
            SELECT
                `UserId`,
                MAX(`FarmerCode`) AS `FarmerCode`,
                MAX(`Mobile`) AS `Mobile`,
                MAX(`TotalLandArea`) AS `TotalLandArea`,
                MAX(`Village`) AS `Village`,
                MAX(`Mandal`) AS `Mandal`,
                MAX(`District`) AS `District`,
                MAX(`State`) AS `State`,
                MAX(`PinCode`) AS `PinCode`,
                MAX(`Address`) AS `Address`,
                MAX(`PrimaryCrops`) AS `PrimaryCrops`
            FROM `Farmers`
            GROUP BY `UserId`
        ) rf ON rf.`UserId` = u.`Id`
        WHERE u.`Role` = 'Farmer'
          AND NOT EXISTS (
              SELECT 1
              FROM `vendor_farmers` vf2
              WHERE vf2.`VendorId` = p_vendor_id
                AND (
                    (NULLIF(TRIM(u.`Mobile`), '') IS NOT NULL
                     AND TRIM(vf2.`MobileNumber`) COLLATE utf8mb4_unicode_ci = TRIM(u.`Mobile`) COLLATE utf8mb4_unicode_ci)
                    OR (rf.`FarmerCode` IS NOT NULL
                        AND TRIM(vf2.`FarmerCode`) COLLATE utf8mb4_unicode_ci = TRIM(rf.`FarmerCode`) COLLATE utf8mb4_unicode_ci)
                )
          )
    ) combined_farmers
    WHERE (p_district IS NULL OR p_district = '' OR LOWER(p_district) = 'all' OR LOWER(combined_farmers.`District`) = LOWER(p_district))
      AND (p_state IS NULL OR p_state = '' OR LOWER(p_state) = 'all' OR LOWER(combined_farmers.`State`) = LOWER(p_state))
      AND (p_status IS NULL OR p_status = '' OR LOWER(p_status) = 'all' OR LOWER(combined_farmers.`Status`) = LOWER(p_status))
      AND (
          p_crop IS NULL OR p_crop = '' OR LOWER(p_crop) = 'all'
          OR LOWER(combined_farmers.`RegisteredCrops`) LIKE CONCAT('%', LOWER(p_crop), '%')
          OR EXISTS (
              SELECT 1
                FROM `farmer_crops` fc
                INNER JOIN `Farmers` fl ON fl.`Id` = fc.`farmer_id`
                INNER JOIN `Users` ul ON ul.`Id` = fl.`UserId` AND ul.`Role` = 'Farmer'
               WHERE fc.`is_active` = 1
                 AND LOWER(fc.`crop_name`) LIKE CONCAT('%', LOWER(p_crop), '%')
                 AND (
                       (NULLIF(TRIM(fl.`FarmerCode`), '') IS NOT NULL AND TRIM(fl.`FarmerCode`) COLLATE utf8mb4_unicode_ci = TRIM(combined_farmers.`FarmerCode`) COLLATE utf8mb4_unicode_ci)
                    OR (NULLIF(TRIM(ul.`Mobile`), '') IS NOT NULL AND RIGHT(REGEXP_REPLACE(ul.`Mobile`, '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci = RIGHT(REGEXP_REPLACE(COALESCE(combined_farmers.`MobileNumber`, ''), '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci)
                 )
          )
      )
      AND (
          p_search IS NULL OR p_search = '' OR
          LOWER(combined_farmers.`FarmerCode`) LIKE CONCAT('%', LOWER(p_search), '%') OR
          LOWER(combined_farmers.`FarmerName`) LIKE CONCAT('%', LOWER(p_search), '%') OR
          LOWER(combined_farmers.`MobileNumber`) LIKE CONCAT('%', LOWER(p_search), '%') OR
          LOWER(combined_farmers.`Village`) LIKE CONCAT('%', LOWER(p_search), '%') OR
          LOWER(combined_farmers.`District`) LIKE CONCAT('%', LOWER(p_search), '%')
      )
    ORDER BY combined_farmers.`RegisteredAt` DESC, combined_farmers.`FarmerCode`;
END$$

DROP PROCEDURE IF EXISTS `sp_VendorPartners_GetFarmerById`$$
CREATE PROCEDURE `sp_VendorPartners_GetFarmerById`(
    IN p_vendor_id BIGINT,
    IN p_farmer_id_or_code VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
)
BEGIN
    DECLARE v_farmer_id BIGINT DEFAULT NULL;
    DECLARE v_user_id BIGINT DEFAULT NULL;

    SELECT f.`Id` INTO v_farmer_id
    FROM `vendor_farmers` f
    WHERE f.`VendorId` = p_vendor_id
      AND (f.`FarmerCode` COLLATE utf8mb4_unicode_ci = p_farmer_id_or_code OR CAST(f.`Id` AS CHAR) COLLATE utf8mb4_unicode_ci = p_farmer_id_or_code)
    LIMIT 1;

    IF v_farmer_id IS NOT NULL THEN
        -- Result Set 1: Vendor-scoped Farmer Detail
        SELECT
            f.`Id`, f.`FarmerCode`, f.`FullName`, f.`FatherOrSpouseName`, f.`MobileNumber`,
            f.`Email`, f.`Village`, f.`Mandal`, f.`District`, f.`State`, f.`Address`,
            f.`PinCode`, f.`LandAcres`, f.`RegisteredCrops`, f.`BankAccountNumber`,
            f.`IfscCode`, f.`BankName`, f.`AccountHolderName`, f.`BranchName`,
            f.`AadhaarNumber`, f.`Status`, f.`RegisteredAt`
        FROM `vendor_farmers` f
        WHERE f.`Id` = v_farmer_id;

        -- Result Set 2: Purchases
        SELECT
            p.`Id`, p.`PurchaseCode`, p.`BillNumber`, p.`CropName`, p.`CropVariety`,
            p.`Quantity`, p.`Unit`, p.`RatePerUnit`, p.`TotalAmount`, p.`DueAmount`,
            p.`PaymentStatus`, p.`PurchaseDate`
        FROM `vendor_farmer_purchases` p
        WHERE p.`FarmerId` = v_farmer_id
        ORDER BY p.`PurchaseDate` DESC;

        -- Result Set 3: Payments
        SELECT
            pay.`Id`, pay.`PaymentCode`, pay.`VoucherNumber`, pay.`Amount`, pay.`PaymentMethod`,
            pay.`PaymentDate`, pay.`ReferenceNumber`, pay.`Status`, pay.`Notes`
        FROM `vendor_farmer_payments` pay
        WHERE pay.`FarmerId` = v_farmer_id
        ORDER BY pay.`PaymentDate` DESC;

        -- Result Set 4: OTP Logs
        SELECT
            o.`Id`, o.`OtpCode`, o.`Purpose`, o.`ActionDetails`, o.`Status`,
            o.`VerifiedAt`, o.`CreatedAt`
        FROM `vendor_farmer_otp_logs` o
        WHERE o.`FarmerId` = v_farmer_id
        ORDER BY o.`CreatedAt` DESC;
    ELSE
        SELECT u.`Id` INTO v_user_id
        FROM `Users` u
        LEFT JOIN `Farmers` rf ON rf.`UserId` = u.`Id`
        WHERE u.`Role` = 'Farmer'
          AND (
              COALESCE(NULLIF(TRIM(rf.`FarmerCode`), ''), CONCAT('FAR-', YEAR(u.`CreatedAt`), '-', LPAD(u.`Id`, 4, '0'))) COLLATE utf8mb4_unicode_ci = p_farmer_id_or_code
              OR CAST(u.`Id` AS CHAR) COLLATE utf8mb4_unicode_ci = p_farmer_id_or_code
          )
        LIMIT 1;

        -- Result Set 1: Platform-registered Farmer Detail
        SELECT
            u.`Id`,
            COALESCE(NULLIF(TRIM(rf.`FarmerCode`), ''), CONCAT('FAR-', YEAR(u.`CreatedAt`), '-', LPAD(u.`Id`, 4, '0'))) AS `FarmerCode`,
            u.`FullName`,
            CAST(NULL AS CHAR(150)) AS `FatherOrSpouseName`,
            COALESCE(NULLIF(TRIM(u.`Mobile`), ''), COALESCE(rf.`Mobile`, '')) AS `MobileNumber`,
            u.`Email`,
            COALESCE(rf.`Village`, '') AS `Village`,
            rf.`Mandal`,
            COALESCE(rf.`District`, '') AS `District`,
            COALESCE(rf.`State`, '') AS `State`,
            rf.`Address`,
            rf.`PinCode`,
            COALESCE(rf.`TotalLandArea`, 0.00) AS `LandAcres`,
            COALESCE(rf.`PrimaryCrops`, '') AS `RegisteredCrops`,
            CAST(NULL AS CHAR(50)) AS `BankAccountNumber`,
            CAST(NULL AS CHAR(20)) AS `IfscCode`,
            CAST(NULL AS CHAR(100)) AS `BankName`,
            CAST(NULL AS CHAR(150)) AS `AccountHolderName`,
            CAST(NULL AS CHAR(100)) AS `BranchName`,
            CAST(NULL AS CHAR(20)) AS `AadhaarNumber`,
            CASE WHEN u.`IsActive` = 1 THEN 'Active' ELSE 'Inactive' END AS `Status`,
            u.`CreatedAt` AS `RegisteredAt`
        FROM `Users` u
        LEFT JOIN `Farmers` rf ON rf.`UserId` = u.`Id`
        WHERE u.`Id` = v_user_id
        LIMIT 1;

        -- Result Set 2: Purchases (empty for unlinked platform farmer)
        SELECT
            p.`Id`, p.`PurchaseCode`, p.`BillNumber`, p.`CropName`, p.`CropVariety`,
            p.`Quantity`, p.`Unit`, p.`RatePerUnit`, p.`TotalAmount`, p.`DueAmount`,
            p.`PaymentStatus`, p.`PurchaseDate`
        FROM `vendor_farmer_purchases` p
        WHERE 1 = 0;

        -- Result Set 3: Payments
        SELECT
            pay.`Id`, pay.`PaymentCode`, pay.`VoucherNumber`, pay.`Amount`, pay.`PaymentMethod`,
            pay.`PaymentDate`, pay.`ReferenceNumber`, pay.`Status`, pay.`Notes`
        FROM `vendor_farmer_payments` pay
        WHERE 1 = 0;

        -- Result Set 4: OTP Logs
        SELECT
            o.`Id`, o.`OtpCode`, o.`Purpose`, o.`ActionDetails`, o.`Status`,
            o.`VerifiedAt`, o.`CreatedAt`
        FROM `vendor_farmer_otp_logs` o
        WHERE 1 = 0;
    END IF;
END$$

-- ============================================================================
-- 2. MIDDLEMEN DIRECTORY & PROFILE
-- ============================================================================

DROP PROCEDURE IF EXISTS `sp_VendorPartners_GetMiddlemenOverview`$$
CREATE PROCEDURE `sp_VendorPartners_GetMiddlemenOverview`(
    IN p_vendor_id BIGINT
)
BEGIN
    SELECT
        COUNT(*) AS TotalMiddlemen,
        COALESCE(SUM(CASE WHEN LOWER(all_m.`Status`) = 'active' THEN 1 ELSE 0 END), 0) AS ActiveMiddlemen,
        COALESCE(SUM(CASE WHEN LOWER(all_m.`Status`) <> 'active' THEN 1 ELSE 0 END), 0) AS InactiveMiddlemen,
        (SELECT COUNT(*)
           FROM `vendor_middleman_purchases` p
           INNER JOIN `vendor_middlemen` vm ON vm.`Id` = p.`MiddlemanId`
          WHERE vm.`VendorId` = p_vendor_id) AS TotalTransactions,
        (SELECT COALESCE(SUM(p.`Quantity`), 0)
           FROM `vendor_middleman_purchases` p
           INNER JOIN `vendor_middlemen` vm ON vm.`Id` = p.`MiddlemanId`
          WHERE vm.`VendorId` = p_vendor_id) AS TotalQuantityProcured,
        'Qtl' AS QuantityUnit,
        (SELECT COALESCE(SUM(p.`TotalAmount`), 0)
           FROM `vendor_middleman_purchases` p
           INNER JOIN `vendor_middlemen` vm ON vm.`Id` = p.`MiddlemanId`
          WHERE vm.`VendorId` = p_vendor_id) AS TotalTransactionAmount,
        (SELECT COALESCE(SUM(p.`DueAmount`), 0)
           FROM `vendor_middleman_purchases` p
           INNER JOIN `vendor_middlemen` vm ON vm.`Id` = p.`MiddlemanId`
          WHERE vm.`VendorId` = p_vendor_id) AS TotalPayablesDue
    FROM (
        SELECT
            vm.`MiddlemanCode` COLLATE utf8mb4_unicode_ci AS PartnerKey,
            COALESCE(NULLIF(TRIM(vm.`Status`), ''), 'Active') COLLATE utf8mb4_unicode_ci AS `Status`
        FROM `vendor_middlemen` vm
        WHERE vm.`VendorId` = p_vendor_id

        UNION ALL

        SELECT
            COALESCE(NULLIF(TRIM(rm.`MiddlemanPortalId`), ''), CONCAT('MID-', YEAR(u.`CreatedAt`), '-', LPAD(u.`Id`, 4, '0'))) COLLATE utf8mb4_unicode_ci AS PartnerKey,
            CASE WHEN u.`IsActive` = 1 THEN 'Active' ELSE 'Inactive' END COLLATE utf8mb4_unicode_ci AS `Status`
        FROM `Users` u
        LEFT JOIN `Middleman` rm ON rm.`UserId` = u.`Id`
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
    ) all_m;
END$$

DROP PROCEDURE IF EXISTS `sp_VendorPartners_GetMiddlemen`$$
CREATE PROCEDURE `sp_VendorPartners_GetMiddlemen`(
    IN p_vendor_id BIGINT,
    IN p_search VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_district VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_state VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_status VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
)
BEGIN
    SELECT *
    FROM (
        SELECT
            m.`Id`,
            m.`MiddlemanCode` COLLATE utf8mb4_unicode_ci AS `MiddlemanCode`,
            m.`FullName` COLLATE utf8mb4_unicode_ci AS `MiddlemanName`,
            m.`Email` COLLATE utf8mb4_unicode_ci AS `Email`,
            COALESCE(m.`MobileNumber`, '') COLLATE utf8mb4_unicode_ci AS `MobileNumber`,
            COALESCE(m.`BusinessName`, '') COLLATE utf8mb4_unicode_ci AS `BusinessName`,
            COALESCE(m.`Gstin`, '') COLLATE utf8mb4_unicode_ci AS `Gstin`,
            COALESCE(m.`Pan`, '') COLLATE utf8mb4_unicode_ci AS `Pan`,
            COALESCE(m.`MarketYardLocation`, '') COLLATE utf8mb4_unicode_ci AS `MarketYardLocation`,
            COALESCE(m.`District`, '') COLLATE utf8mb4_unicode_ci AS `District`,
            COALESCE(m.`State`, '') COLLATE utf8mb4_unicode_ci AS `State`,
            m.`PinCode` COLLATE utf8mb4_unicode_ci AS `PinCode`,
            COALESCE(m.`OpeningBalance`, 0.00) AS `OpeningBalance`,
            m.`BankAccountNumber` COLLATE utf8mb4_unicode_ci AS `BankAccountNumber`,
            m.`AccountHolderName` COLLATE utf8mb4_unicode_ci AS `AccountHolderName`,
            m.`BankName` COLLATE utf8mb4_unicode_ci AS `BankName`,
            m.`IfscCode` COLLATE utf8mb4_unicode_ci AS `IfscCode`,
            m.`BranchName` COLLATE utf8mb4_unicode_ci AS `BranchName`,
            COUNT(p.`Id`) AS `TotalTransactions`,
            COALESCE(SUM(p.`Quantity`), 0.00) AS `TotalTransactionQuantity`,
            'Qtl' COLLATE utf8mb4_unicode_ci AS `QuantityUnit`,
            COALESCE(SUM(p.`TotalAmount`), 0.00) AS `TotalTransactionAmount`,
            COALESCE(SUM(p.`DueAmount`), 0.00) AS `DueAmount`,
            COALESCE(NULLIF(TRIM(m.`Status`), ''), 'Active') COLLATE utf8mb4_unicode_ci AS `Status`,
            m.`RegisteredAt`
        FROM `vendor_middlemen` m
        LEFT JOIN `vendor_middleman_purchases` p ON p.`MiddlemanId` = m.`Id`
        WHERE m.`VendorId` = p_vendor_id
        GROUP BY
            m.`Id`, m.`MiddlemanCode`, m.`FullName`, m.`Email`, m.`MobileNumber`,
            m.`BusinessName`, m.`Gstin`, m.`Pan`, m.`MarketYardLocation`, m.`District`,
            m.`State`, m.`PinCode`, m.`OpeningBalance`, m.`BankAccountNumber`,
            m.`AccountHolderName`, m.`BankName`, m.`IfscCode`, m.`BranchName`,
            m.`Status`, m.`RegisteredAt`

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
            COALESCE(NULLIF(TRIM(mp.`VillageArea`), ''), NULLIF(TRIM(mp.`PremisesAddress`), ''), '') COLLATE utf8mb4_unicode_ci AS `MarketYardLocation`,
            COALESCE(mp.`District`, '') COLLATE utf8mb4_unicode_ci AS `District`,
            COALESCE(mp.`State`, '') COLLATE utf8mb4_unicode_ci AS `State`,
            mp.`PinCode` COLLATE utf8mb4_unicode_ci AS `PinCode`,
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
                MAX(`District`) AS `District`,
                MAX(`State`) AS `State`,
                MAX(`PinCode`) AS `PinCode`,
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

DROP PROCEDURE IF EXISTS `sp_VendorPartners_GetMiddlemanById`$$
CREATE PROCEDURE `sp_VendorPartners_GetMiddlemanById`(
    IN p_vendor_id BIGINT,
    IN p_middleman_id_or_code VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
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
        -- Result Set 1: Vendor-scoped Middleman Detail
        SELECT
            m.`Id`, m.`MiddlemanCode`, m.`FullName`, m.`Email`, m.`MobileNumber`,
            m.`BusinessName`, m.`Gstin`, m.`Pan`, m.`MarketYardLocation`, m.`District`,
            m.`State`, m.`PinCode`, m.`OpeningBalance`, m.`BankAccountNumber`,
            m.`AccountHolderName`, m.`BankName`, m.`IfscCode`, m.`BranchName`,
            m.`Status`, m.`RegisteredAt`
        FROM `vendor_middlemen` m
        WHERE m.`Id` = v_mid_id;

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
            COALESCE(NULLIF(TRIM(mp.`VillageArea`), ''), NULLIF(TRIM(mp.`PremisesAddress`), ''), '') AS `MarketYardLocation`,
            COALESCE(mp.`District`, '') AS `District`,
            COALESCE(mp.`State`, '') AS `State`,
            mp.`PinCode`,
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

-- ============================================================================
-- 3. CUSTOMERS DIRECTORY & PROFILE
-- ============================================================================

DROP PROCEDURE IF EXISTS `sp_VendorPartners_GetCustomersOverview`$$
CREATE PROCEDURE `sp_VendorPartners_GetCustomersOverview`(
    IN p_vendor_id BIGINT
)
BEGIN
    SELECT
        COUNT(*) AS TotalCustomers,
        COALESCE(SUM(CASE WHEN LOWER(all_c.`Status`) = 'active' THEN 1 ELSE 0 END), 0) AS ActiveCustomers,
        COALESCE(SUM(CASE WHEN LOWER(all_c.`Status`) <> 'active' THEN 1 ELSE 0 END), 0) AS InactiveCustomers,
        (SELECT COUNT(*)
           FROM `vp_sales` s
          WHERE s.`vendor_id` = p_vendor_id AND s.`order_status` NOT IN ('Draft', 'Cancelled')) AS TotalOrders,
        (SELECT COALESCE(SUM(s.`total_amount`), 0)
           FROM `vp_sales` s
          WHERE s.`vendor_id` = p_vendor_id AND s.`order_status` NOT IN ('Draft', 'Cancelled')) AS TotalSalesAmount,
        COALESCE(SUM(all_c.`OpeningBalance`), 0) + (
            SELECT COALESCE(SUM(GREATEST(0, s.`total_amount` - s.`amount_received`)), 0)
              FROM `vp_sales` s
             WHERE s.`vendor_id` = p_vendor_id AND s.`order_status` NOT IN ('Draft', 'Cancelled')
        ) AS TotalReceivablesDue
    FROM (
        SELECT
            vc.`CustomerCode` COLLATE utf8mb4_unicode_ci AS PartnerKey,
            COALESCE(vc.`OpeningBalance`, 0.00) AS `OpeningBalance`,
            COALESCE(NULLIF(TRIM(vc.`Status`), ''), 'Active') COLLATE utf8mb4_unicode_ci AS `Status`
        FROM `vendor_customers` vc
        WHERE vc.`VendorId` = p_vendor_id

        UNION ALL

        SELECT
            COALESCE(NULLIF(TRIM(rc.`CustomerCode`), ''), CONCAT('CUST-', YEAR(u.`CreatedAt`), '-', LPAD(u.`Id`, 4, '0'))) COLLATE utf8mb4_unicode_ci AS PartnerKey,
            COALESCE(cs.`opening_due`, 0.00) AS `OpeningBalance`,
            CASE WHEN u.`IsActive` = 1 THEN 'Active' ELSE 'Inactive' END COLLATE utf8mb4_unicode_ci AS `Status`
        FROM `Users` u
        LEFT JOIN `Customers` rc ON rc.`UserId` = u.`Id`
        LEFT JOIN `vp_customer_settings` cs ON cs.`vendor_id` = p_vendor_id AND cs.`customer_user_id` = u.`Id`
        WHERE u.`Role` = 'Customer'
          AND NOT EXISTS (
              SELECT 1
              FROM `vendor_customers` vc2
              WHERE vc2.`VendorId` = p_vendor_id
                AND (
                    (NULLIF(TRIM(u.`Mobile`), '') IS NOT NULL
                     AND TRIM(vc2.`MobileNumber`) COLLATE utf8mb4_unicode_ci = TRIM(u.`Mobile`) COLLATE utf8mb4_unicode_ci)
                    OR (rc.`CustomerCode` IS NOT NULL
                        AND TRIM(vc2.`CustomerCode`) COLLATE utf8mb4_unicode_ci = TRIM(rc.`CustomerCode`) COLLATE utf8mb4_unicode_ci)
                )
          )
    ) all_c;
END$$

DROP PROCEDURE IF EXISTS `sp_VendorPartners_GetCustomers`$$
CREATE PROCEDURE `sp_VendorPartners_GetCustomers`(
    IN p_vendor_id BIGINT,
    IN p_search VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_district VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_state VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_status VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
)
BEGIN
    SELECT *
    FROM (
        SELECT
            c.`Id`,
            c.`CustomerCode` COLLATE utf8mb4_unicode_ci AS `CustomerCode`,
            c.`CustomerName` COLLATE utf8mb4_unicode_ci AS `CustomerName`,
            COALESCE(c.`BusinessName`, '') COLLATE utf8mb4_unicode_ci AS `BusinessName`,
            COALESCE(NULLIF(TRIM(c.`CustomerType`), ''), 'Wholesaler') COLLATE utf8mb4_unicode_ci AS `CustomerType`,
            COALESCE(c.`MobileNumber`, '') COLLATE utf8mb4_unicode_ci AS `MobileNumber`,
            c.`Email` COLLATE utf8mb4_unicode_ci AS `Email`,
            COALESCE(c.`Address`, '') COLLATE utf8mb4_unicode_ci AS `Address`,
            COALESCE(c.`District`, '') COLLATE utf8mb4_unicode_ci AS `District`,
            COALESCE(c.`State`, '') COLLATE utf8mb4_unicode_ci AS `State`,
            c.`PinCode` COLLATE utf8mb4_unicode_ci AS `PinCode`,
            c.`Gstin` COLLATE utf8mb4_unicode_ci AS `Gstin`,
            c.`Pan` COLLATE utf8mb4_unicode_ci AS `Pan`,
            COALESCE(c.`CreditLimit`, 0.00) AS `CreditLimit`,
            COALESCE(c.`OpeningBalance`, 0.00) AS `OpeningBalance`,
            c.`BankAccountNumber` COLLATE utf8mb4_unicode_ci AS `BankAccountNumber`,
            c.`AccountHolderName` COLLATE utf8mb4_unicode_ci AS `AccountHolderName`,
            c.`BankName` COLLATE utf8mb4_unicode_ci AS `BankName`,
            c.`IfscCode` COLLATE utf8mb4_unicode_ci AS `IfscCode`,
            c.`BranchName` COLLATE utf8mb4_unicode_ci AS `BranchName`,
            COALESCE((
                SELECT COUNT(*) FROM `vp_sales` s
                 WHERE s.`vendor_id` = p_vendor_id AND s.`order_status` NOT IN ('Draft', 'Cancelled')
                   AND s.`customer_code` COLLATE utf8mb4_unicode_ci = c.`CustomerCode` COLLATE utf8mb4_unicode_ci
            ), 0) AS `TotalOrders`,
            COALESCE((
                SELECT SUM(si.`quantity`) FROM `vp_sale_items` si
                INNER JOIN `vp_sales` s ON s.`id` = si.`sale_id`
                 WHERE s.`vendor_id` = p_vendor_id AND s.`order_status` NOT IN ('Draft', 'Cancelled')
                   AND s.`customer_code` COLLATE utf8mb4_unicode_ci = c.`CustomerCode` COLLATE utf8mb4_unicode_ci
            ), 0.00) AS `TotalPurchaseQuantity`,
            COALESCE((
                SELECT si.`unit` COLLATE utf8mb4_unicode_ci FROM `vp_sale_items` si
                INNER JOIN `vp_sales` s ON s.`id` = si.`sale_id`
                 WHERE s.`vendor_id` = p_vendor_id AND s.`order_status` NOT IN ('Draft', 'Cancelled')
                   AND s.`customer_code` COLLATE utf8mb4_unicode_ci = c.`CustomerCode` COLLATE utf8mb4_unicode_ci
                 LIMIT 1
            ), 'Quintal') COLLATE utf8mb4_unicode_ci AS `QuantityUnit`,
            COALESCE((
                SELECT SUM(s.`total_amount`) FROM `vp_sales` s
                 WHERE s.`vendor_id` = p_vendor_id AND s.`order_status` NOT IN ('Draft', 'Cancelled')
                   AND s.`customer_code` COLLATE utf8mb4_unicode_ci = c.`CustomerCode` COLLATE utf8mb4_unicode_ci
            ), 0.00) AS `TotalSalesAmount`,
            COALESCE(c.`OpeningBalance`, 0.00) + COALESCE((
                SELECT SUM(GREATEST(0, s.`total_amount` - s.`amount_received`)) FROM `vp_sales` s
                 WHERE s.`vendor_id` = p_vendor_id AND s.`order_status` NOT IN ('Draft', 'Cancelled')
                   AND s.`customer_code` COLLATE utf8mb4_unicode_ci = c.`CustomerCode` COLLATE utf8mb4_unicode_ci
            ), 0.00) AS `ReceivableAmount`,
            COALESCE(NULLIF(TRIM(c.`Status`), ''), 'Active') COLLATE utf8mb4_unicode_ci AS `Status`,
            c.`CreatedAt`
        FROM `vendor_customers` c
        WHERE c.`VendorId` = p_vendor_id

        UNION ALL

        SELECT
            u.`Id`,
            COALESCE(NULLIF(TRIM(rc.`CustomerCode`), ''), CONCAT('CUST-', YEAR(u.`CreatedAt`), '-', LPAD(u.`Id`, 4, '0'))) COLLATE utf8mb4_unicode_ci AS `CustomerCode`,
            COALESCE(NULLIF(TRIM(u.`FullName`), ''), 'Registered Customer') COLLATE utf8mb4_unicode_ci AS `CustomerName`,
            COALESCE(cs.`business_name`, '') COLLATE utf8mb4_unicode_ci AS `BusinessName`,
            COALESCE(NULLIF(TRIM(cs.`customer_type`), ''), 'Individual') COLLATE utf8mb4_unicode_ci AS `CustomerType`,
            COALESCE(u.`Mobile`, '') COLLATE utf8mb4_unicode_ci AS `MobileNumber`,
            u.`Email` COLLATE utf8mb4_unicode_ci AS `Email`,
            COALESCE(cp.`address`, '') COLLATE utf8mb4_unicode_ci AS `Address`,
            COALESCE(cp.`district`, '') COLLATE utf8mb4_unicode_ci AS `District`,
            COALESCE(cp.`state`, '') COLLATE utf8mb4_unicode_ci AS `State`,
            cp.`pin_code` COLLATE utf8mb4_unicode_ci AS `PinCode`,
            cs.`gstin` COLLATE utf8mb4_unicode_ci AS `Gstin`,
            CAST(NULL AS CHAR(20)) COLLATE utf8mb4_unicode_ci AS `Pan`,
            COALESCE(cs.`credit_limit`, 0.00) AS `CreditLimit`,
            COALESCE(cs.`opening_due`, 0.00) AS `OpeningBalance`,
            CAST(NULL AS CHAR(50)) COLLATE utf8mb4_unicode_ci AS `BankAccountNumber`,
            CAST(NULL AS CHAR(150)) COLLATE utf8mb4_unicode_ci AS `AccountHolderName`,
            CAST(NULL AS CHAR(100)) COLLATE utf8mb4_unicode_ci AS `BankName`,
            CAST(NULL AS CHAR(20)) COLLATE utf8mb4_unicode_ci AS `IfscCode`,
            CAST(NULL AS CHAR(100)) COLLATE utf8mb4_unicode_ci AS `BranchName`,
            COALESCE((
                SELECT COUNT(*) FROM `vp_sales` s
                 WHERE s.`vendor_id` = p_vendor_id AND s.`order_status` NOT IN ('Draft', 'Cancelled')
                   AND (
                       s.`customer_user_id` = u.`Id`
                       OR (rc.`CustomerCode` IS NOT NULL AND s.`customer_code` COLLATE utf8mb4_unicode_ci = rc.`CustomerCode` COLLATE utf8mb4_unicode_ci)
                   )
            ), 0) AS `TotalOrders`,
            COALESCE((
                SELECT SUM(si.`quantity`) FROM `vp_sale_items` si
                INNER JOIN `vp_sales` s ON s.`id` = si.`sale_id`
                 WHERE s.`vendor_id` = p_vendor_id AND s.`order_status` NOT IN ('Draft', 'Cancelled')
                   AND (
                       s.`customer_user_id` = u.`Id`
                       OR (rc.`CustomerCode` IS NOT NULL AND s.`customer_code` COLLATE utf8mb4_unicode_ci = rc.`CustomerCode` COLLATE utf8mb4_unicode_ci)
                   )
            ), 0.00) AS `TotalPurchaseQuantity`,
            COALESCE((
                SELECT si.`unit` COLLATE utf8mb4_unicode_ci FROM `vp_sale_items` si
                INNER JOIN `vp_sales` s ON s.`id` = si.`sale_id`
                 WHERE s.`vendor_id` = p_vendor_id AND s.`order_status` NOT IN ('Draft', 'Cancelled')
                   AND (
                       s.`customer_user_id` = u.`Id`
                       OR (rc.`CustomerCode` IS NOT NULL AND s.`customer_code` COLLATE utf8mb4_unicode_ci = rc.`CustomerCode` COLLATE utf8mb4_unicode_ci)
                   )
                 LIMIT 1
            ), 'Quintal') COLLATE utf8mb4_unicode_ci AS `QuantityUnit`,
            COALESCE((
                SELECT SUM(s.`total_amount`) FROM `vp_sales` s
                 WHERE s.`vendor_id` = p_vendor_id AND s.`order_status` NOT IN ('Draft', 'Cancelled')
                   AND (
                       s.`customer_user_id` = u.`Id`
                       OR (rc.`CustomerCode` IS NOT NULL AND s.`customer_code` COLLATE utf8mb4_unicode_ci = rc.`CustomerCode` COLLATE utf8mb4_unicode_ci)
                   )
            ), 0.00) AS `TotalSalesAmount`,
            COALESCE(cs.`opening_due`, 0.00) + COALESCE((
                SELECT SUM(GREATEST(0, s.`total_amount` - s.`amount_received`)) FROM `vp_sales` s
                 WHERE s.`vendor_id` = p_vendor_id AND s.`order_status` NOT IN ('Draft', 'Cancelled')
                   AND (
                       s.`customer_user_id` = u.`Id`
                       OR (rc.`CustomerCode` IS NOT NULL AND s.`customer_code` COLLATE utf8mb4_unicode_ci = rc.`CustomerCode` COLLATE utf8mb4_unicode_ci)
                   )
            ), 0.00) AS `ReceivableAmount`,
            CASE WHEN u.`IsActive` = 1 THEN 'Active' ELSE 'Inactive' END COLLATE utf8mb4_unicode_ci AS `Status`,
            u.`CreatedAt`
        FROM `Users` u
        LEFT JOIN (
            SELECT `UserId`, MAX(`CustomerCode`) AS `CustomerCode`
            FROM `Customers`
            GROUP BY `UserId`
        ) rc ON rc.`UserId` = u.`Id`
        LEFT JOIN (
            SELECT
                `user_id`,
                MAX(`address`) AS `address`,
                MAX(`district`) AS `district`,
                MAX(`state`) AS `state`,
                MAX(`pin_code`) AS `pin_code`
            FROM `customer_profiles`
            GROUP BY `user_id`
        ) cp ON cp.`user_id` = u.`Id`
        LEFT JOIN `vp_customer_settings` cs ON cs.`vendor_id` = p_vendor_id AND cs.`customer_user_id` = u.`Id`
        WHERE u.`Role` = 'Customer'
          AND NOT EXISTS (
              SELECT 1
              FROM `vendor_customers` vc2
              WHERE vc2.`VendorId` = p_vendor_id
                AND (
                    (NULLIF(TRIM(u.`Mobile`), '') IS NOT NULL
                     AND TRIM(vc2.`MobileNumber`) COLLATE utf8mb4_unicode_ci = TRIM(u.`Mobile`) COLLATE utf8mb4_unicode_ci)
                    OR (rc.`CustomerCode` IS NOT NULL
                        AND TRIM(vc2.`CustomerCode`) COLLATE utf8mb4_unicode_ci = TRIM(rc.`CustomerCode`) COLLATE utf8mb4_unicode_ci)
                )
          )
    ) combined_customers
    WHERE (p_district IS NULL OR p_district = '' OR LOWER(p_district) = 'all' OR LOWER(combined_customers.`District`) = LOWER(p_district))
      AND (p_state IS NULL OR p_state = '' OR LOWER(p_state) = 'all' OR LOWER(combined_customers.`State`) = LOWER(p_state))
      AND (p_status IS NULL OR p_status = '' OR LOWER(p_status) = 'all' OR LOWER(combined_customers.`Status`) = LOWER(p_status))
      AND (
          p_search IS NULL OR p_search = '' OR
          LOWER(combined_customers.`CustomerCode`) LIKE CONCAT('%', LOWER(p_search), '%') OR
          LOWER(combined_customers.`CustomerName`) LIKE CONCAT('%', LOWER(p_search), '%') OR
          LOWER(combined_customers.`BusinessName`) LIKE CONCAT('%', LOWER(p_search), '%') OR
          LOWER(combined_customers.`MobileNumber`) LIKE CONCAT('%', LOWER(p_search), '%') OR
          LOWER(combined_customers.`District`) LIKE CONCAT('%', LOWER(p_search), '%')
      )
    ORDER BY combined_customers.`CreatedAt` DESC, combined_customers.`CustomerCode`;
END$$

DROP PROCEDURE IF EXISTS `sp_VendorPartners_GetCustomerById`$$
CREATE PROCEDURE `sp_VendorPartners_GetCustomerById`(
    IN p_vendor_id BIGINT,
    IN p_customer_id_or_code VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
)
BEGIN
    DECLARE v_cust_id BIGINT DEFAULT NULL;
    DECLARE v_cust_code VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_user_id BIGINT DEFAULT NULL;

    SELECT c.`Id`, c.`CustomerCode` INTO v_cust_id, v_cust_code
    FROM `vendor_customers` c
    WHERE c.`VendorId` = p_vendor_id
      AND (c.`CustomerCode` COLLATE utf8mb4_unicode_ci = p_customer_id_or_code OR CAST(c.`Id` AS CHAR) COLLATE utf8mb4_unicode_ci = p_customer_id_or_code)
    LIMIT 1;

    IF v_cust_id IS NOT NULL THEN
        SELECT
            c.`Id`, c.`CustomerCode`, c.`CustomerName`, c.`BusinessName`, c.`CustomerType`,
            c.`MobileNumber`, c.`Email`, c.`Address`, c.`District`, c.`State`, c.`PinCode`,
            c.`Gstin`, c.`Pan`, c.`CreditLimit`, c.`OpeningBalance`,
            c.`BankAccountNumber`, c.`AccountHolderName`, c.`BankName`, c.`IfscCode`, c.`BranchName`,
            c.`Status`
        FROM `vendor_customers` c
        WHERE c.`Id` = v_cust_id;

        SELECT
            s.`id` AS `Id`,
            s.`order_code` AS `OrderCode`,
            COALESCE((
                SELECT GROUP_CONCAT(CONCAT(si.product_name, ' (', si.quantity, ' ', si.unit, ')') SEPARATOR ', ')
                FROM `vp_sale_items` si WHERE si.sale_id = s.id
            ), 'General Produce') AS `ProductName`,
            COALESCE((SELECT SUM(si.quantity) FROM `vp_sale_items` si WHERE si.sale_id = s.id), 0.00) AS `Quantity`,
            COALESCE((SELECT si.unit FROM `vp_sale_items` si WHERE si.sale_id = s.id LIMIT 1), 'Quintal') AS `Unit`,
            s.`total_amount` AS `TotalAmount`,
            GREATEST(0, s.`total_amount` - s.`amount_received`) AS `DueAmount`,
            s.`order_status` AS `OrderStatus`,
            s.`created_at` AS `OrderDate`
        FROM `vp_sales` s
        WHERE s.`vendor_id` = p_vendor_id
          AND s.`order_status` NOT IN ('Draft', 'Cancelled')
          AND s.`customer_code` COLLATE utf8mb4_unicode_ci = v_cust_code COLLATE utf8mb4_unicode_ci
        ORDER BY s.`created_at` DESC;
    ELSE
        SELECT u.`Id`,
               COALESCE(NULLIF(TRIM(rc.`CustomerCode`), ''), CONCAT('CUST-', YEAR(u.`CreatedAt`), '-', LPAD(u.`Id`, 4, '0')))
          INTO v_user_id, v_cust_code
        FROM `Users` u
        LEFT JOIN `Customers` rc ON rc.`UserId` = u.`Id`
        WHERE u.`Role` = 'Customer'
          AND (
              COALESCE(NULLIF(TRIM(rc.`CustomerCode`), ''), CONCAT('CUST-', YEAR(u.`CreatedAt`), '-', LPAD(u.`Id`, 4, '0'))) COLLATE utf8mb4_unicode_ci = p_customer_id_or_code
              OR CAST(u.`Id` AS CHAR) COLLATE utf8mb4_unicode_ci = p_customer_id_or_code
          )
        LIMIT 1;

        SELECT
            u.`Id`,
            COALESCE(NULLIF(TRIM(rc.`CustomerCode`), ''), CONCAT('CUST-', YEAR(u.`CreatedAt`), '-', LPAD(u.`Id`, 4, '0'))) AS `CustomerCode`,
            u.`FullName` AS `CustomerName`,
            COALESCE(cs.`business_name`, '') AS `BusinessName`,
            COALESCE(NULLIF(TRIM(cs.`customer_type`), ''), 'Individual') AS `CustomerType`,
            COALESCE(u.`Mobile`, '') AS `MobileNumber`,
            u.`Email`,
            COALESCE(cp.`address`, '') AS `Address`,
            COALESCE(cp.`district`, '') AS `District`,
            COALESCE(cp.`state`, '') AS `State`,
            cp.`pin_code` AS `PinCode`,
            cs.`gstin` AS `Gstin`,
            CAST(NULL AS CHAR(20)) AS `Pan`,
            COALESCE(cs.`credit_limit`, 0.00) AS `CreditLimit`,
            COALESCE(cs.`opening_due`, 0.00) AS `OpeningBalance`,
            CAST(NULL AS CHAR(50)) AS `BankAccountNumber`,
            CAST(NULL AS CHAR(150)) AS `AccountHolderName`,
            CAST(NULL AS CHAR(100)) AS `BankName`,
            CAST(NULL AS CHAR(20)) AS `IfscCode`,
            CAST(NULL AS CHAR(100)) AS `BranchName`,
            CASE WHEN u.`IsActive` = 1 THEN 'Active' ELSE 'Inactive' END AS `Status`
        FROM `Users` u
        LEFT JOIN `Customers` rc ON rc.`UserId` = u.`Id`
        LEFT JOIN (
            SELECT
                `user_id`,
                MAX(`address`) AS `address`,
                MAX(`district`) AS `district`,
                MAX(`state`) AS `state`,
                MAX(`pin_code`) AS `pin_code`
            FROM `customer_profiles`
            GROUP BY `user_id`
        ) cp ON cp.`user_id` = u.`Id`
        LEFT JOIN `vp_customer_settings` cs ON cs.`vendor_id` = p_vendor_id AND cs.`customer_user_id` = u.`Id`
        WHERE u.`Id` = v_user_id
        LIMIT 1;

        SELECT
            s.`id` AS `Id`,
            s.`order_code` AS `OrderCode`,
            COALESCE((
                SELECT GROUP_CONCAT(CONCAT(si.product_name, ' (', si.quantity, ' ', si.unit, ')') SEPARATOR ', ')
                FROM `vp_sale_items` si WHERE si.sale_id = s.id
            ), 'General Produce') AS `ProductName`,
            COALESCE((SELECT SUM(si.quantity) FROM `vp_sale_items` si WHERE si.sale_id = s.id), 0.00) AS `Quantity`,
            COALESCE((SELECT si.unit FROM `vp_sale_items` si WHERE si.sale_id = s.id LIMIT 1), 'Quintal') AS `Unit`,
            s.`total_amount` AS `TotalAmount`,
            GREATEST(0, s.`total_amount` - s.`amount_received`) AS `DueAmount`,
            s.`order_status` AS `OrderStatus`,
            s.`created_at` AS `OrderDate`
        FROM `vp_sales` s
        WHERE s.`vendor_id` = p_vendor_id
          AND s.`order_status` NOT IN ('Draft', 'Cancelled')
          AND (
              (v_user_id IS NOT NULL AND s.`customer_user_id` = v_user_id)
              OR (v_cust_code IS NOT NULL AND s.`customer_code` COLLATE utf8mb4_unicode_ci = v_cust_code COLLATE utf8mb4_unicode_ci)
          )
        ORDER BY s.`created_at` DESC;
    END IF;
END$$

DELIMITER ;
