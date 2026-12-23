-- ============================================================================
-- ARPPB (AgriConnect) - Inter-Portal Product Selection, Available Stock &
-- Order Quantity Management (Existing Tables & Stored Procedures Only)
-- ============================================================================
-- Rules enforced:
--   * ZERO new database tables created.
--   * Reuses existing tables and stored procedures only.
--   * Farmer -> Middleman & Farmer -> Vendor:
--       - Exposes registered crops directly from `farmer_crops` (active crops).
--       - Validates selected crop against farmer's active registered crops.
--       - Does NOT require farmer final available stock maintenance on
--         Middleman/Vendor orders (skips insufficient-stock rejection in
--         sp_FarmerOrderAccept / sp_FarmerSellVerifyOtpAndDeductStock for
--         Middleman & Vendor buyers, while preserving Customer flow untouched).
--   * Middleman -> Vendor:
--       - Auto-resolves & links platform Middlemen in sp_Vendor_CreateMiddlemanPurchase.
--       - Syncs confirmed purchases to middleman_inventory and validates
--         requested quantity <= authoritative available stock on submission
--         (using fn_mm_norm_crop & fn_mm_convert_qty).
--       - Deduction remains strictly atomic & single-execution at Middleman Accept.
--   * Middleman -> Customer:
--       - Fixes sp_CustomerVerifyMiddlemanOrder to match by CustomerUserId,
--         CustomerCode, or normalized 10-digit Mobile.
--   * Vendor -> Customer:
--       - Syncs vp_finished_product_batches.quantity_available with
--         vendor_finished_products.AvailableQuantity on Customer checkout & cancel.
-- ============================================================================

DELIMITER $$

-- ----------------------------------------------------------------------------
-- 1. sp_VendorPartners_GetFarmers (enrich RegisteredCrops from farmer_crops)
-- ----------------------------------------------------------------------------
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
            COALESCE(
                NULLIF(
                    (
                        SELECT GROUP_CONCAT(DISTINCT TRIM(fc.`crop_name`) ORDER BY TRIM(fc.`crop_name`) SEPARATOR ', ')
                        FROM `Farmers` rf_m
                        INNER JOIN `Users` u_m ON u_m.`Id` = rf_m.`UserId` AND u_m.`Role` = 'Farmer'
                        INNER JOIN `farmer_crops` fc ON fc.`farmer_id` = rf_m.`Id` AND fc.`is_active` = 1 AND NULLIF(TRIM(fc.`crop_name`), '') IS NOT NULL
                        WHERE (
                            (NULLIF(TRIM(f.`FarmerCode`), '') IS NOT NULL
                             AND TRIM(rf_m.`FarmerCode`) COLLATE utf8mb4_unicode_ci = TRIM(f.`FarmerCode`) COLLATE utf8mb4_unicode_ci)
                            OR (NULLIF(TRIM(f.`MobileNumber`), '') IS NOT NULL
                                AND RIGHT(REGEXP_REPLACE(COALESCE(u_m.`Mobile`, ''), '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci = RIGHT(REGEXP_REPLACE(COALESCE(f.`MobileNumber`, ''), '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci)
                        )
                    ),
                    ''
                ),
                NULLIF(TRIM(f.`RegisteredCrops`), ''),
                ''
            ) COLLATE utf8mb4_unicode_ci AS `RegisteredCrops`,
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
            COALESCE(NULLIF(fc_agg.`CropList`, ''), NULLIF(TRIM(rf.`PrimaryCrops`), ''), '') COLLATE utf8mb4_unicode_ci AS `RegisteredCrops`,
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
                MAX(`Id`) AS `FarmerProfileId`,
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
        LEFT JOIN (
            SELECT
                fc.`farmer_id`,
                GROUP_CONCAT(DISTINCT TRIM(fc.`crop_name`) ORDER BY TRIM(fc.`crop_name`) SEPARATOR ', ') AS `CropList`
            FROM `farmer_crops` fc
            WHERE fc.`is_active` = 1
              AND NULLIF(TRIM(fc.`crop_name`), '') IS NOT NULL
            GROUP BY fc.`farmer_id`
        ) fc_agg ON fc_agg.`farmer_id` = rf.`FarmerProfileId`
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
      AND (p_crop IS NULL OR p_crop = '' OR LOWER(p_crop) = 'all' OR LOWER(combined_farmers.`RegisteredCrops`) LIKE CONCAT('%', LOWER(p_crop), '%'))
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

-- ----------------------------------------------------------------------------
-- 2. sp_VendorPartners_GetFarmerById (enrich RegisteredCrops from farmer_crops)
-- ----------------------------------------------------------------------------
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
        SELECT
            f.`Id`, f.`FarmerCode`, f.`FullName`, f.`FatherOrSpouseName`, f.`MobileNumber`,
            f.`Email`, f.`Village`, f.`Mandal`, f.`District`, f.`State`, f.`Address`,
            f.`PinCode`, f.`LandAcres`,
            COALESCE(
                NULLIF(
                    (
                        SELECT GROUP_CONCAT(DISTINCT TRIM(fc.`crop_name`) ORDER BY TRIM(fc.`crop_name`) SEPARATOR ', ')
                        FROM `Farmers` rf_m
                        INNER JOIN `Users` u_m ON u_m.`Id` = rf_m.`UserId` AND u_m.`Role` = 'Farmer'
                        INNER JOIN `farmer_crops` fc ON fc.`farmer_id` = rf_m.`Id` AND fc.`is_active` = 1 AND NULLIF(TRIM(fc.`crop_name`), '') IS NOT NULL
                        WHERE (
                            (NULLIF(TRIM(f.`FarmerCode`), '') IS NOT NULL
                             AND TRIM(rf_m.`FarmerCode`) COLLATE utf8mb4_unicode_ci = TRIM(f.`FarmerCode`) COLLATE utf8mb4_unicode_ci)
                            OR (NULLIF(TRIM(f.`MobileNumber`), '') IS NOT NULL
                                AND RIGHT(REGEXP_REPLACE(COALESCE(u_m.`Mobile`, ''), '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci = RIGHT(REGEXP_REPLACE(COALESCE(f.`MobileNumber`, ''), '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci)
                        )
                    ),
                    ''
                ),
                NULLIF(TRIM(f.`RegisteredCrops`), ''),
                ''
            ) COLLATE utf8mb4_unicode_ci AS `RegisteredCrops`,
            f.`BankAccountNumber`,
            f.`IfscCode`, f.`BankName`, f.`AccountHolderName`, f.`BranchName`,
            f.`AadhaarNumber`, f.`Status`, f.`RegisteredAt`
        FROM `vendor_farmers` f
        WHERE f.`Id` = v_farmer_id;

        SELECT
            p.`Id`, p.`PurchaseCode`, p.`BillNumber`, p.`CropName`, p.`CropVariety`,
            p.`Quantity`, p.`Unit`, p.`RatePerUnit`, p.`TotalAmount`, p.`DueAmount`,
            p.`PaymentStatus`, p.`PurchaseDate`
        FROM `vendor_farmer_purchases` p
        WHERE p.`FarmerId` = v_farmer_id
        ORDER BY p.`PurchaseDate` DESC;

        SELECT
            pay.`Id`, pay.`PaymentCode`, pay.`VoucherNumber`, pay.`Amount`, pay.`PaymentMethod`,
            pay.`PaymentDate`, pay.`ReferenceNumber`, pay.`Status`, pay.`Notes`
        FROM `vendor_farmer_payments` pay
        WHERE pay.`FarmerId` = v_farmer_id
        ORDER BY pay.`PaymentDate` DESC;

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
            COALESCE(
                NULLIF(
                    (
                        SELECT GROUP_CONCAT(DISTINCT TRIM(fc.`crop_name`) ORDER BY TRIM(fc.`crop_name`) SEPARATOR ', ')
                        FROM `farmer_crops` fc
                        WHERE fc.`farmer_id` = rf.`Id`
                          AND fc.`is_active` = 1
                          AND NULLIF(TRIM(fc.`crop_name`), '') IS NOT NULL
                    ),
                    ''
                ),
                NULLIF(TRIM(rf.`PrimaryCrops`), ''),
                ''
            ) COLLATE utf8mb4_unicode_ci AS `RegisteredCrops`,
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

        SELECT
            p.`Id`, p.`PurchaseCode`, p.`BillNumber`, p.`CropName`, p.`CropVariety`,
            p.`Quantity`, p.`Unit`, p.`RatePerUnit`, p.`TotalAmount`, p.`DueAmount`,
            p.`PaymentStatus`, p.`PurchaseDate`
        FROM `vendor_farmer_purchases` p
        WHERE 1 = 0;

        SELECT
            pay.`Id`, pay.`PaymentCode`, pay.`VoucherNumber`, pay.`Amount`, pay.`PaymentMethod`,
            pay.`PaymentDate`, pay.`ReferenceNumber`, pay.`Status`, pay.`Notes`
        FROM `vendor_farmer_payments` pay
        WHERE 1 = 0;

        SELECT
            o.`Id`, o.`OtpCode`, o.`Purpose`, o.`ActionDetails`, o.`Status`,
            o.`VerifiedAt`, o.`CreatedAt`
        FROM `vendor_farmer_otp_logs` o
        WHERE 1 = 0;
    END IF;
END$$

-- ----------------------------------------------------------------------------
-- 3. sp_Vendor_CreateFarmerPurchase
--    Validates crop against farmer's registered crops (farmer_crops) when
--    the farmer has registered crops; does NOT enforce farmer stock limits;
--    persists matched crop_id into farmer_sell_products.
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_Vendor_CreateFarmerPurchase`$$
CREATE PROCEDURE `sp_Vendor_CreateFarmerPurchase`(
    IN p_vendor_id BIGINT,
    IN p_farmer_id BIGINT,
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
    DECLARE v_farmer_name VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_farmer_code VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_farmer_mobile VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_stock_id BIGINT;
    DECLARE v_stock_code VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_batch_num VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_mov_id BIGINT;
    DECLARE v_purchase_ledger_id BIGINT;
    DECLARE v_pay_ledger_id BIGINT;
    DECLARE v_vch_code VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_paid_now DECIMAL(14,2) DEFAULT 0.00;
    DECLARE v_clean_due DECIMAL(14,2) DEFAULT 0.00;
    DECLARE v_clean_status VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_next_stock_seq BIGINT DEFAULT 1;
    DECLARE v_resolved_farmer_id BIGINT DEFAULT NULL;
    DECLARE v_reg_farmer_id BIGINT DEFAULT NULL;
    DECLARE v_reg_code VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_reg_name VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_reg_email VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_reg_mobile VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_reg_village VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_reg_district VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_reg_state VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_reg_pin VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_farmer_crop_cnt INT DEFAULT 0;
    DECLARE v_matched_crop_id BIGINT DEFAULT 0;
    DECLARE v_msg VARCHAR(255) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; RESIGNAL; END;

    IF p_crop_name IS NULL OR TRIM(p_crop_name) = '' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '400|Crop name is required.';
    END IF;
    IF p_quantity IS NULL OR p_quantity <= 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '400|Purchase quantity must be greater than zero.';
    END IF;
    IF p_rate_per_unit IS NULL OR p_rate_per_unit < 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '400|Rate per unit cannot be negative.';
    END IF;
    IF p_total_amount IS NULL OR p_total_amount < 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '400|Total amount cannot be negative.';
    END IF;

    SELECT `Id` INTO v_resolved_farmer_id
      FROM `vendor_farmers`
     WHERE `Id` = p_farmer_id AND `VendorId` = p_vendor_id
     LIMIT 1;

    IF v_resolved_farmer_id IS NULL THEN
        SELECT f.`Id`, f.`FarmerCode`, u.`FullName`, u.`Email`, u.`Mobile`,
               f.`Village`, f.`District`, f.`State`, f.`PinCode`
          INTO v_reg_farmer_id, v_reg_code, v_reg_name, v_reg_email, v_reg_mobile,
               v_reg_village, v_reg_district, v_reg_state, v_reg_pin
          FROM `Farmers` f
          INNER JOIN `Users` u ON u.`Id` = f.`UserId`
         WHERE (f.`Id` = p_farmer_id OR f.`UserId` = p_farmer_id)
           AND u.`IsActive` = 1
         LIMIT 1;

        IF v_reg_farmer_id IS NULL THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '404|Farmer not found for this vendor.';
        END IF;

        SELECT `Id` INTO v_resolved_farmer_id
          FROM `vendor_farmers`
         WHERE `VendorId` = p_vendor_id
           AND (
               (`FarmerCode` COLLATE utf8mb4_unicode_ci = v_reg_code COLLATE utf8mb4_unicode_ci)
               OR (v_reg_mobile IS NOT NULL AND v_reg_mobile <> '' AND RIGHT(REGEXP_REPLACE(COALESCE(`MobileNumber`, ''), '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci = RIGHT(REGEXP_REPLACE(v_reg_mobile, '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci)
           )
         LIMIT 1;

        IF v_resolved_farmer_id IS NULL THEN
            INSERT INTO `vendor_farmers` (
                `VendorId`, `FarmerCode`, `FullName`, `Email`, `MobileNumber`,
                `Village`, `District`, `State`, `PinCode`,
                `Status`, `RegisteredAt`, `CreatedAt`, `UpdatedAt`
            ) VALUES (
                p_vendor_id, v_reg_code, COALESCE(v_reg_name, 'Farmer'), v_reg_email, COALESCE(v_reg_mobile, ''),
                COALESCE(v_reg_village, ''), COALESCE(v_reg_district, ''), COALESCE(v_reg_state, 'Andhra Pradesh'), v_reg_pin,
                'Active', UTC_TIMESTAMP(6), UTC_TIMESTAMP(6), UTC_TIMESTAMP(6)
            );
            SET v_resolved_farmer_id = LAST_INSERT_ID();
        END IF;
    ELSE
        SELECT f.`Id`
          INTO v_reg_farmer_id
          FROM `vendor_farmers` vf
          INNER JOIN `Farmers` f ON (
              (vf.`FarmerCode` IS NOT NULL AND vf.`FarmerCode` <> '' AND f.`FarmerCode` COLLATE utf8mb4_unicode_ci = vf.`FarmerCode` COLLATE utf8mb4_unicode_ci)
              OR EXISTS (
                  SELECT 1 FROM `Users` u
                  WHERE u.`Id` = f.`UserId`
                    AND u.`IsActive` = 1
                    AND vf.`MobileNumber` IS NOT NULL AND vf.`MobileNumber` <> ''
                    AND RIGHT(REGEXP_REPLACE(COALESCE(u.`Mobile`, ''), '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci = RIGHT(REGEXP_REPLACE(vf.`MobileNumber`, '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci
              )
          )
         WHERE vf.`Id` = v_resolved_farmer_id
         LIMIT 1;
    END IF;

    -- Validate crop eligibility against farmer's registered crops (NO final-stock limit enforced)
    IF v_reg_farmer_id IS NOT NULL AND LOWER(COALESCE(p_payment_status, '')) <> 'draft' THEN
        SELECT COUNT(*) INTO v_farmer_crop_cnt
          FROM `farmer_crops` fc
         WHERE fc.`farmer_id` = v_reg_farmer_id
           AND fc.`is_active` = 1
           AND NULLIF(TRIM(fc.`crop_name`), '') IS NOT NULL;

        IF v_farmer_crop_cnt > 0 THEN
            SELECT fc.`id` INTO v_matched_crop_id
              FROM `farmer_crops` fc
             WHERE fc.`farmer_id` = v_reg_farmer_id
               AND fc.`is_active` = 1
               AND (
                   LOWER(TRIM(fc.`crop_name`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(p_crop_name)) COLLATE utf8mb4_unicode_ci
                   OR `fn_mm_norm_crop`(fc.`crop_name`) COLLATE utf8mb4_unicode_ci = `fn_mm_norm_crop`(p_crop_name) COLLATE utf8mb4_unicode_ci
               )
             ORDER BY fc.`id` DESC
             LIMIT 1;

            IF v_matched_crop_id IS NULL OR v_matched_crop_id = 0 THEN
                SET v_msg = CONCAT('400|Crop "', TRIM(p_crop_name), '" is not registered by the selected farmer.');
                SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = v_msg;
            END IF;
        END IF;
    END IF;

    SET p_farmer_id = v_resolved_farmer_id;

    IF p_purchase_date IS NULL THEN
        SET p_purchase_date = UTC_TIMESTAMP(6);
    END IF;

    SET v_clean_due = LEAST(p_total_amount, GREATEST(0, COALESCE(p_due_amount, p_total_amount)));
    SET v_paid_now = ROUND(p_total_amount - v_clean_due, 2);
    SET v_clean_status = CASE
        WHEN LOWER(COALESCE(p_payment_status, '')) = 'draft' THEN 'Draft'
        WHEN v_clean_due <= 0 THEN 'Paid'
        WHEN v_clean_due < p_total_amount THEN 'Partial'
        ELSE 'Pending'
    END;

    START TRANSACTION;

    INSERT INTO `vendor_farmer_purchases` (
        `FarmerId`, `PurchaseCode`, `BillNumber`, `CropName`, `CropVariety`,
        `Quantity`, `Unit`, `RatePerUnit`, `TotalAmount`, `DueAmount`,
        `PaymentStatus`, `PurchaseDate`, `CreatedAt`
    ) VALUES (
        p_farmer_id, p_purchase_code, p_bill_number, TRIM(p_crop_name), COALESCE(NULLIF(TRIM(p_crop_variety), ''), 'Standard'),
        p_quantity, COALESCE(NULLIF(TRIM(p_unit), ''), 'Quintal'), p_rate_per_unit, p_total_amount, v_clean_due,
        v_clean_status, p_purchase_date, UTC_TIMESTAMP(6)
    );
    SET v_new_id = LAST_INSERT_ID();

    SELECT `FullName`, `FarmerCode`, `MobileNumber`
      INTO v_farmer_name, v_farmer_code, v_farmer_mobile
      FROM `vendor_farmers`
     WHERE `Id` = p_farmer_id;

    SET v_stock_id = NULL;
    SELECT `Id` INTO v_stock_id
      FROM `vendor_raw_material_stocks`
     WHERE `VendorId` = p_vendor_id AND `PurchaseId` = p_purchase_code
     ORDER BY `Id` ASC
     LIMIT 1;

    IF v_clean_status = 'Draft' THEN
        IF v_stock_id IS NOT NULL THEN
            DELETE FROM `vendor_stock_movements` WHERE `StockId` = v_stock_id;
            DELETE FROM `vendor_raw_material_stocks` WHERE `Id` = v_stock_id;
            SET v_stock_id = NULL;
        END IF;
    ELSE
        IF v_stock_id IS NULL THEN
            SELECT COALESCE(MAX(`Id`), 0) + 1 INTO v_next_stock_seq FROM `vendor_raw_material_stocks`;
            SET v_stock_code = CONCAT('STK-', LPAD(v_next_stock_seq, 4, '0'));
            SET v_batch_num = CONCAT('BCH-', UPPER(LEFT(REPLACE(TRIM(p_crop_name), ' ', ''), 3)), '-', LPAD(v_next_stock_seq, 4, '0'));

            INSERT INTO `vendor_raw_material_stocks` (
                `VendorId`, `StockCode`, `CropName`, `CropVariety`, `SupplierName`,
                `SupplierCategory`, `PurchaseId`, `BatchNumber`, `PurchaseDate`,
                `PurchasedQuantity`, `ProcessedQuantity`, `AvailableQuantity`, `Unit`,
                `AverageCost`, `QualityGrade`, `Status`, `MinThresholdQuantity`,
                `CreatedAt`, `UpdatedAt`
            ) VALUES (
                p_vendor_id, v_stock_code, TRIM(p_crop_name), COALESCE(NULLIF(TRIM(p_crop_variety), ''), 'Standard'), COALESCE(v_farmer_name, 'Farmer'),
                'Farmer', p_purchase_code, v_batch_num, p_purchase_date,
                p_quantity, 0.00, p_quantity, COALESCE(NULLIF(TRIM(p_unit), ''), 'Quintal'),
                p_rate_per_unit, 'Grade A (Standard FAQ)', 'In Stock', 15.00,
                UTC_TIMESTAMP(6), UTC_TIMESTAMP(6)
            );
            SET v_stock_id = LAST_INSERT_ID();

            INSERT INTO `vendor_stock_movements` (
                `StockId`, `MovementCode`, `MovementDate`, `BatchNumber`, `CropName`,
                `MovementType`, `ReferenceId`, `QuantityChange`, `Unit`, `BalanceAfter`,
                `Remarks`, `CreatedAt`
            ) VALUES (
                v_stock_id, CONCAT('TMP-MOV-', v_stock_id), UTC_TIMESTAMP(6), v_batch_num, TRIM(p_crop_name),
                'Purchase Inward', p_purchase_code, p_quantity, COALESCE(NULLIF(TRIM(p_unit), ''), 'Quintal'), p_quantity,
                CONCAT('Stock inward for ', TRIM(p_crop_name), ' (Farmer purchase from ', COALESCE(v_farmer_name, 'Farmer'), ')'),
                UTC_TIMESTAMP(6)
            );
            SET v_mov_id = LAST_INSERT_ID();
            UPDATE `vendor_stock_movements` SET `MovementCode` = CONCAT('MOV-', LPAD(v_mov_id, 4, '0')) WHERE `Id` = v_mov_id;
        END IF;

        IF NOT EXISTS (SELECT 1 FROM `vendor_stock_source_links` WHERE `StockId` = v_stock_id AND `FarmerPurchaseId` = v_new_id) THEN
            INSERT INTO `vendor_stock_source_links` (`StockId`, `FarmerPurchaseId`, `MiddlemanPurchaseId`, `CreatedAt`)
            VALUES (v_stock_id, v_new_id, NULL, UTC_TIMESTAMP(6));
        END IF;
    END IF;

    INSERT INTO `vp_ledger_entries` (
        `vendor_id`, `voucher_code`, `transaction_code`, `entry_date`,
        `description`, `party_name`, `party_code`, `party_category`,
        `ledger_category`, `debit`, `credit`, `expected_payment_date`,
        `status`, `settled_amount`, `created_at`, `updated_at`
    ) VALUES (
        p_vendor_id, CONCAT('TMP-VCH-', v_new_id), p_purchase_code, p_purchase_date,
        CONCAT('Farmer Procurement - ', TRIM(p_crop_name), ' (', p_quantity, ' ', COALESCE(NULLIF(TRIM(p_unit), ''), 'Quintal'), ')'),
        COALESCE(v_farmer_name, 'Farmer'), v_farmer_code, 'Farmer',
        'Purchase', 0.00, p_total_amount, DATE(p_purchase_date),
        CASE WHEN v_clean_due <= 0 THEN 'Paid' WHEN v_clean_due < p_total_amount THEN 'Partial' ELSE 'Unpaid' END,
        v_paid_now, UTC_TIMESTAMP(6), UTC_TIMESTAMP(6)
    );
    SET v_purchase_ledger_id = LAST_INSERT_ID();
    SET v_vch_code = CONCAT('VCH-', LPAD(v_purchase_ledger_id, 4, '0'));
    UPDATE `vp_ledger_entries` SET `voucher_code` = v_vch_code WHERE `id` = v_purchase_ledger_id;

    IF v_paid_now > 0 THEN
        INSERT INTO `vp_ledger_entries` (
            `vendor_id`, `voucher_code`, `transaction_code`, `entry_date`,
            `description`, `party_name`, `party_code`, `party_category`,
            `ledger_category`, `debit`, `credit`, `status`, `settled_amount`,
            `payment_mode`, `reference_no`, `related_entry_id`, `created_at`, `updated_at`
        ) VALUES (
            p_vendor_id, CONCAT('TMP-PAY-', v_purchase_ledger_id), p_purchase_code, p_purchase_date,
            CONCAT('Initial payment against ', p_purchase_code),
            COALESCE(v_farmer_name, 'Farmer'), v_farmer_code, 'Farmer',
            'Payment', v_paid_now, 0.00, 'Paid', v_paid_now,
            'Bank Transfer', p_purchase_code, v_purchase_ledger_id, UTC_TIMESTAMP(6), UTC_TIMESTAMP(6)
        );
        SET v_pay_ledger_id = LAST_INSERT_ID();
        UPDATE `vp_ledger_entries` SET `voucher_code` = CONCAT('VCH-', LPAD(v_pay_ledger_id, 4, '0')) WHERE `id` = v_pay_ledger_id;

        INSERT INTO `vendor_farmer_payments` (
            `FarmerId`, `PaymentCode`, `VoucherNumber`, `Amount`,
            `PaymentMethod`, `PaymentDate`, `ReferenceNumber`, `Status`,
            `Notes`, `CreatedAt`
        ) VALUES (
            p_farmer_id, CONCAT('PAY-F-L', v_pay_ledger_id), CONCAT('VCH-', LPAD(v_pay_ledger_id, 4, '0')), v_paid_now,
            'Bank Transfer', p_purchase_date, p_purchase_code, 'Completed',
            CONCAT('Initial payment for purchase ', p_purchase_code), UTC_TIMESTAMP(6)
        );
    END IF;

    -- FV-2: Keep farmer_sell_products inside the transaction (atomic) + notify Farmer (FV-6)
    IF v_reg_farmer_id IS NOT NULL AND v_clean_status <> 'Draft' THEN
        UPDATE `vendor_farmer_purchases`
           SET `OrderStatus` = 'Pending'
         WHERE `Id` = v_new_id;

        INSERT IGNORE INTO `farmer_sell_products` (
            `sale_code`, `farmer_id`, `crop_id`, `buyer_category`, `buyer_name`, `buyer_mobile`,
            `crop_name`, `crop_variety`, `quality_grade`, `selling_quantity`, `unit`,
            `price_per_unit`, `total_amount`, `pickup_location`, `expected_pickup_date`,
            `notes`, `status`, `otp_status`, `is_active`, `created_at`, `updated_at`
        )
        SELECT
            p_purchase_code,
            v_reg_farmer_id,
            COALESCE(v_matched_crop_id, 0),
            'Vendor',
            COALESCE(NULLIF(TRIM(vp.`business_name`), ''), u_v.`FullName`, 'Vendor'),
            COALESCE(vp.`mobile`, u_v.`Mobile`, ''),
            TRIM(p_crop_name),
            COALESCE(NULLIF(TRIM(p_crop_variety), ''), 'Standard'),
            'Standard',
            p_quantity,
            COALESCE(NULLIF(TRIM(p_unit), ''), 'Quintal'),
            p_rate_per_unit,
            p_total_amount,
            COALESCE(NULLIF(TRIM(vp.`business_address`), ''), 'Vendor Warehouse'),
            p_purchase_date,
            CONCAT('Vendor purchase order ', p_purchase_code),
            'Pending OTP Confirmation',
            'Pending',
            1,
            UTC_TIMESTAMP(6),
            UTC_TIMESTAMP(6)
        FROM `Vendors` v
        LEFT JOIN `Users` u_v ON u_v.`Id` = v.`UserId`
        LEFT JOIN `vendor_profiles` vp ON vp.`vendor_id` = v.`Id`
        WHERE v.`Id` = p_vendor_id
        LIMIT 1;

        INSERT INTO `farmer_notifications` (`farmer_id`, `title`, `message`, `category`, `severity`, `target_section`, `reference_code`, `is_read`, `created_at`, `updated_at`)
        SELECT f.`UserId`,
               CONCAT('New Vendor Order - ', p_purchase_code),
               CONCAT('Vendor placed purchase order ', p_purchase_code, ' for ', p_quantity, ' ', COALESCE(NULLIF(TRIM(p_unit), ''), 'Quintal'), ' of ', TRIM(p_crop_name), '.'),
               'orders', 'info', 'orders', p_purchase_code, 0, UTC_TIMESTAMP(6), UTC_TIMESTAMP(6)
          FROM `Farmers` f
         WHERE f.`Id` = v_reg_farmer_id
         LIMIT 1;
    END IF;

    COMMIT;

    SELECT
        p.`Id`, p.`PurchaseCode`, 'Farmer' AS SupplierCategory,
        f.`Id` AS SupplierId, f.`FarmerCode` AS SupplierCode, f.`FullName` AS SupplierName, f.`MobileNumber` AS MobileNumber,
        p.`BillNumber`, p.`CropName`, p.`CropVariety`, p.`Quantity`, p.`Unit`, p.`RatePerUnit`,
        p.`TotalAmount`, p.`DueAmount`, (p.`TotalAmount` - p.`DueAmount`) AS PaidAmount,
        p.`PaymentStatus`, p.`PurchaseDate`, p.`CreatedAt`
    FROM `vendor_farmer_purchases` p
    INNER JOIN `vendor_farmers` f ON p.`FarmerId` = f.`Id`
    WHERE p.`Id` = v_new_id;
END$$

-- ----------------------------------------------------------------------------
-- 4. sp_Vendor_CreateMiddlemanPurchase
--    Auto-resolves platform Middleman, syncs middleman_inventory, validates
--    quantity > 0 and quantity <= authoritative available stock on submission.
-- ----------------------------------------------------------------------------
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
    DECLARE v_resolved_mid_id BIGINT DEFAULT NULL;
    DECLARE v_agency_name VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_mid_code VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_mid_mobile VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_mm_norm_mob VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_mm_portal_user_id BIGINT DEFAULT NULL;
    DECLARE v_plat_uid BIGINT DEFAULT NULL;
    DECLARE v_plat_code VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_plat_name VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_plat_biz VARCHAR(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_plat_email VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_plat_mob VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_plat_city VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_plat_state VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_mm_avail_qty DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_clean_unit VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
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
    DECLARE v_msg VARCHAR(255) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;

    IF p_crop_name IS NULL OR TRIM(p_crop_name) = '' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '400|Product/crop name is required.';
    END IF;
    IF p_quantity IS NULL OR p_quantity <= 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '400|Order quantity must be greater than zero.';
    END IF;
    IF p_rate_per_unit IS NULL OR p_rate_per_unit < 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '400|Rate per unit cannot be negative.';
    END IF;
    IF p_total_amount IS NULL OR p_total_amount < 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '400|Total amount cannot be negative.';
    END IF;

    SET v_clean_unit = COALESCE(NULLIF(TRIM(p_unit), ''), 'Quintal');

    -- 1. Try vendor_middlemen scoped to this vendor
    SELECT `Id` INTO v_resolved_mid_id
      FROM `vendor_middlemen`
     WHERE `Id` = p_middleman_id AND `VendorId` = p_vendor_id
     LIMIT 1;

    -- 2. Fallback: auto-resolve & link registered platform Middleman (Users.Id or MiddlemanProfiles.Id)
    IF v_resolved_mid_id IS NULL THEN
        SELECT u.`Id`,
               COALESCE(NULLIF(TRIM(mp.`MiddlemanPortalId`), ''), CONCAT('MID-', YEAR(u.`CreatedAt`), '-', LPAD(u.`Id`, 4, '0'))),
               COALESCE(NULLIF(TRIM(u.`FullName`), ''), 'Middleman'),
               COALESCE(NULLIF(TRIM(mp.`RegisteredBusinessName`), ''), NULLIF(TRIM(u.`FullName`), ''), 'Middleman'),
               u.`Email`,
               COALESCE(NULLIF(TRIM(u.`Mobile`), ''), COALESCE(mp.`Mobile`, '')),
               COALESCE(NULLIF(TRIM(mp.`District`), ''), COALESCE(mp.`VillageArea`, '')),
               COALESCE(NULLIF(TRIM(mp.`State`), ''), 'Andhra Pradesh')
          INTO v_plat_uid, v_plat_code, v_plat_name, v_plat_biz, v_plat_email, v_plat_mob, v_plat_city, v_plat_state
          FROM `Users` u
          LEFT JOIN `MiddlemanProfiles` mp ON mp.`UserId` = u.`Id`
         WHERE u.`Role` IN ('Middleman', '2')
           AND u.`IsActive` = 1
           AND (u.`Id` = p_middleman_id OR mp.`Id` = p_middleman_id)
         LIMIT 1;

        IF v_plat_uid IS NULL THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '404|Middleman not found for this vendor.';
        END IF;

        SET v_mm_portal_user_id = v_plat_uid;

        SELECT `Id` INTO v_resolved_mid_id
          FROM `vendor_middlemen`
         WHERE `VendorId` = p_vendor_id
           AND (
               (`MiddlemanCode` COLLATE utf8mb4_unicode_ci = v_plat_code COLLATE utf8mb4_unicode_ci)
               OR (v_plat_mob IS NOT NULL AND v_plat_mob <> ''
                   AND RIGHT(REGEXP_REPLACE(COALESCE(`MobileNumber`, ''), '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci = RIGHT(REGEXP_REPLACE(v_plat_mob, '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci)
           )
         LIMIT 1;

        IF v_resolved_mid_id IS NULL THEN
            INSERT INTO `vendor_middlemen` (
                `VendorId`, `MiddlemanCode`, `FullName`, `BusinessName`, `Email`, `MobileNumber`,
                `District`, `State`, `Status`, `RegisteredAt`, `CreatedAt`, `UpdatedAt`
            ) VALUES (
                p_vendor_id, v_plat_code, v_plat_name, v_plat_biz, v_plat_email, COALESCE(v_plat_mob, ''),
                COALESCE(v_plat_city, ''), COALESCE(v_plat_state, 'Andhra Pradesh'),
                'Active', UTC_TIMESTAMP(6), UTC_TIMESTAMP(6), UTC_TIMESTAMP(6)
            );
            SET v_resolved_mid_id = LAST_INSERT_ID();
        END IF;

        INSERT IGNORE INTO `vendor_middleman_links` (`VendorMiddlemanId`, `MiddlemanId`, `LinkedBy`, `CreatedAt`)
        VALUES (v_resolved_mid_id, v_plat_uid, 'Auto', UTC_TIMESTAMP(6));
    END IF;

    SET p_middleman_id = v_resolved_mid_id;

    IF p_purchase_date IS NULL THEN
        SET p_purchase_date = CURRENT_TIMESTAMP(6);
    END IF;

    SELECT COALESCE(NULLIF(TRIM(`BusinessName`), ''), `FullName`), `MiddlemanCode`, `MobileNumber`
      INTO v_agency_name, v_mid_code, v_mid_mobile
      FROM `vendor_middlemen`
     WHERE `Id` = p_middleman_id;

    SET v_mm_norm_mob = RIGHT(REGEXP_REPLACE(COALESCE(v_mid_mobile, ''), '[^0-9]', ''), 10);

    IF v_mm_portal_user_id IS NULL THEN
        SELECT COALESCE(
            (SELECT vml.`MiddlemanId` FROM `vendor_middleman_links` vml WHERE vml.`VendorMiddlemanId` = p_middleman_id LIMIT 1),
            (SELECT mp.`UserId` FROM `MiddlemanProfiles` mp WHERE (v_mm_norm_mob <> '' AND RIGHT(REGEXP_REPLACE(COALESCE(mp.`Mobile`, ''), '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci = v_mm_norm_mob) OR (v_mid_code <> '' AND LOWER(TRIM(mp.`MiddlemanPortalId`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_mid_code)) COLLATE utf8mb4_unicode_ci) LIMIT 1),
            (SELECT u.`Id` FROM `Users` u WHERE u.`Role` IN ('Middleman', '2') AND v_mm_norm_mob <> '' AND RIGHT(REGEXP_REPLACE(COALESCE(u.`Mobile`, ''), '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci = v_mm_norm_mob LIMIT 1)
        ) INTO v_mm_portal_user_id;
    END IF;

    IF v_mm_portal_user_id IS NOT NULL AND v_mm_portal_user_id > 0 THEN
        SET v_order_status = 'Pending';

        -- Sync confirmed/accepted farmer purchases to middleman_inventory before stock check
        IF LOWER(COALESCE(p_payment_status, '')) <> 'draft' THEN
            CALL `sp_MiddlemanSyncConfirmedPurchasesToInventory`(v_mm_portal_user_id);

            SELECT COALESCE(SUM(`fn_mm_convert_qty`(mi.`available_quantity`, mi.`unit`, v_clean_unit)), 0.00)
              INTO v_mm_avail_qty
              FROM `middleman_inventory` mi
             WHERE mi.`middleman_id` = v_mm_portal_user_id
               AND mi.`available_quantity` > 0
               AND `fn_mm_norm_crop`(mi.`crop_name`) COLLATE utf8mb4_unicode_ci = `fn_mm_norm_crop`(p_crop_name) COLLATE utf8mb4_unicode_ci;

            IF v_mm_avail_qty + 0.0001 < p_quantity THEN
                SET v_msg = CONCAT('409|Insufficient available stock. Only ', FORMAT(v_mm_avail_qty, 2), ' ', v_clean_unit, ' are available.');
                SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = v_msg;
            END IF;
        END IF;
    END IF;

    INSERT INTO `vendor_middleman_purchases` (
        `MiddlemanId`, `PurchaseCode`, `BillNumber`, `CropName`, `CropVariety`,
        `Quantity`, `Unit`, `RatePerUnit`, `TotalAmount`, `DueAmount`,
        `PaymentStatus`, `OrderStatus`, `PurchaseDate`, `CreatedAt`
    ) VALUES (
        p_middleman_id, p_purchase_code, p_bill_number, TRIM(p_crop_name), COALESCE(NULLIF(TRIM(p_crop_variety), ''), 'Standard'),
        p_quantity, v_clean_unit, p_rate_per_unit, p_total_amount, p_due_amount,
        p_payment_status, v_order_status, p_purchase_date, CURRENT_TIMESTAMP(6)
    );

    SET v_new_id = LAST_INSERT_ID();

    IF v_order_status = 'Accepted' THEN
        SELECT COALESCE(MAX(`Id`), 0) INTO v_stock_cnt FROM `vendor_raw_material_stocks`;
        SET v_stock_code = CONCAT('STK-', LPAD(v_stock_cnt + 1, 4, '0'));
        SET v_batch_num = CONCAT('BCH-', UPPER(LEFT(REPLACE(TRIM(p_crop_name), ' ', ''), 3)), '-', LPAD(v_stock_cnt + 1, 3, '0'));

        INSERT INTO `vendor_raw_material_stocks` (
            `VendorId`, `StockCode`, `CropName`, `CropVariety`, `SupplierName`,
            `SupplierCategory`, `PurchaseId`, `BatchNumber`, `PurchaseDate`,
            `PurchasedQuantity`, `ProcessedQuantity`, `AvailableQuantity`, `Unit`,
            `AverageCost`, `QualityGrade`, `Status`, `MinThresholdQuantity`,
            `CreatedAt`, `UpdatedAt`
        ) VALUES (
            p_vendor_id, v_stock_code, TRIM(p_crop_name), COALESCE(NULLIF(TRIM(p_crop_variety), ''), 'Standard'), COALESCE(v_agency_name, 'Middleman'),
            'Middleman', p_purchase_code, v_batch_num, p_purchase_date,
            p_quantity, 0.00, p_quantity, v_clean_unit,
            p_rate_per_unit, 'Grade A (Standard FAQ)', 'In Stock', 15.00,
            CURRENT_TIMESTAMP(6), CURRENT_TIMESTAMP(6)
        );
        SET v_stock_id = LAST_INSERT_ID();

        SELECT COALESCE(MAX(`Id`), 0) INTO v_mov_cnt FROM `vendor_stock_movements`;
        SET v_mov_code = CONCAT('MOV-', LPAD(v_mov_cnt + 1, 4, '0'));
        INSERT INTO `vendor_stock_movements` (
            `StockId`, `MovementCode`, `MovementDate`, `BatchNumber`, `CropName`,
            `MovementType`, `ReferenceId`, `QuantityChange`, `Unit`, `BalanceAfter`,
            `Remarks`, `CreatedAt`
        ) VALUES (
            v_stock_id, v_mov_code, CURRENT_TIMESTAMP(6), v_batch_num, TRIM(p_crop_name),
            'Purchase Inward', p_purchase_code, p_quantity, v_clean_unit, p_quantity,
            CONCAT('Stock inward for ', TRIM(p_crop_name), ' (Middleman purchase from ', COALESCE(v_agency_name, 'Middleman'), ')'),
            CURRENT_TIMESTAMP(6)
        );

        SELECT COALESCE(MAX(`id`), 0) INTO v_vch_cnt FROM `vp_ledger_entries`;
        SET v_vch_code = CONCAT('VCH-', LPAD(v_vch_cnt + 1, 4, '0'));
        INSERT INTO `vp_ledger_entries` (
            `vendor_id`, `voucher_code`, `transaction_code`, `entry_date`,
            `description`, `party_name`, `party_code`, `party_category`,
            `ledger_category`, `debit`, `credit`, `expected_payment_date`,
            `status`, `settled_amount`, `created_at`, `updated_at`
        ) VALUES (
            p_vendor_id, v_vch_code, p_purchase_code, p_purchase_date,
            CONCAT('Middleman Procurement - ', TRIM(p_crop_name), ' (', p_quantity, ' ', v_clean_unit, ')'),
            COALESCE(v_agency_name, 'Middleman'), v_mid_code, 'Middleman',
            'Purchase', 0.00, p_total_amount, DATE(p_purchase_date),
            CASE WHEN p_due_amount <= 0 THEN 'Paid' WHEN p_due_amount < p_total_amount THEN 'Partial' ELSE 'Unpaid' END,
            p_total_amount - p_due_amount, CURRENT_TIMESTAMP(6), CURRENT_TIMESTAMP(6)
        );
    END IF;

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
        TRIM(p_crop_name), COALESCE(NULLIF(TRIM(p_crop_variety), ''), 'Standard'), p_quantity, v_clean_unit, p_rate_per_unit,
        p_total_amount, GREATEST(0, p_total_amount - p_due_amount), p_due_amount,
        v_order_status, p_payment_status, IF(v_order_status = 'Pending', 'Pending', 'Verified'), NULL,
        p_purchase_date, IF(v_order_status = 'Accepted', UTC_TIMESTAMP(6), NULL)
    );

    -- MV-6: Notify Middleman Portal of incoming Vendor purchase order
    IF v_mm_portal_user_id IS NOT NULL AND v_mm_portal_user_id > 0 THEN
        INSERT INTO `MiddlemanNotifications` (
            `UserId`, `Title`, `Description`, `Category`, `Priority`,
            `ActorName`, `ReferenceNumber`, `ModuleUrl`, `IsRead`, `CreatedAt`
        ) VALUES (
            v_mm_portal_user_id,
            CONCAT('New Vendor Purchase Order - ', p_purchase_code),
            CONCAT(COALESCE(v_vendor_name, 'Vendor'), ' placed order ', p_purchase_code, ' for ', p_quantity, ' ', v_clean_unit, ' of ', TRIM(p_crop_name), '.'),
            'Sales', 'High', COALESCE(v_vendor_name, 'Vendor'), p_purchase_code, '/middleman/vendor-sales', 0, NOW(6)
        );
    END IF;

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

-- ----------------------------------------------------------------------------
-- 5. sp_FarmerOrderAccept
--    For Middleman & Vendor buyers, Farmers are NOT required to maintain a
--    final available stock quantity; accept succeeds without insufficient-stock
--    rejection. Customer buyer flow & stock validation remains 100% intact.
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_FarmerOrderAccept`$$
CREATE PROCEDURE `sp_FarmerOrderAccept`(
    IN p_farmer_id BIGINT,
    IN p_order_identifier VARCHAR(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
)
BEGIN
    DECLARE v_clean_id VARCHAR(64) COLLATE utf8mb4_unicode_ci DEFAULT TRIM(COALESCE(p_order_identifier, ''));
    DECLARE v_sale_id BIGINT DEFAULT NULL;
    DECLARE v_sell_id BIGINT DEFAULT NULL;
    DECLARE v_sale_code VARCHAR(50) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_status VARCHAR(50) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_otp_status VARCHAR(50) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_crop_id BIGINT DEFAULT NULL;
    DECLARE v_qty DECIMAL(12,2) DEFAULT 0.00;
    DECLARE v_crop_name VARCHAR(100) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_crop_variety VARCHAR(100) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_quality_grade VARCHAR(100) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_buyer_category VARCHAR(50) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_buyer_name VARCHAR(150) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_buyer_mobile VARCHAR(20) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_unit VARCHAR(50) COLLATE utf8mb4_unicode_ci DEFAULT 'Quintals';
    DECLARE v_price_per_unit DECIMAL(12,2) DEFAULT 0.00;
    DECLARE v_total_amount DECIMAL(14,2) DEFAULT 0.00;
    DECLARE v_pickup_location VARCHAR(255) COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_expected_pickup_date DATETIME DEFAULT NULL;
    DECLARE v_notes TEXT COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_confirmed_at DATETIME DEFAULT NULL;
    DECLARE v_has_cust_link TINYINT DEFAULT 0;
    DECLARE v_crop_stock DECIMAL(12,2) DEFAULT 0.00;
    DECLARE v_new_avail DECIMAL(12,2) DEFAULT 0.00;
    DECLARE v_is_manual_buyer TINYINT DEFAULT 0;
    DECLARE v_now DATETIME DEFAULT UTC_TIMESTAMP();
    DECLARE v_msg VARCHAR(255) COLLATE utf8mb4_unicode_ci;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        RESIGNAL;
    END;

    IF p_farmer_id IS NULL OR p_farmer_id <= 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '401|Invalid farmer identity.';
    END IF;
    IF v_clean_id = '' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '400|Order identifier is required.';
    END IF;

    START TRANSACTION;

    IF v_clean_id REGEXP '^[0-9]+$' THEN
        SELECT s.`id`, s.`sell_product_id`, s.`sale_code`, s.`status`
          INTO v_sale_id, v_sell_id, v_sale_code, v_status
          FROM `farmer_my_sales` s
         WHERE s.`id` = CAST(v_clean_id AS UNSIGNED) AND s.`farmer_id` = p_farmer_id AND s.`is_active` = 1
         LIMIT 1
         FOR UPDATE;

        IF v_sale_id IS NOT NULL AND v_sell_id IS NOT NULL THEN
            SELECT `otp_status`, `crop_id`, `selling_quantity`, `crop_name`, `crop_variety`, `quality_grade`,
                   `buyer_category`, `buyer_name`, `buyer_mobile`, `unit`, `price_per_unit`, `total_amount`,
                   `pickup_location`, `expected_pickup_date`, `notes`, `confirmed_at`
              INTO v_otp_status, v_crop_id, v_qty, v_crop_name, v_crop_variety, v_quality_grade,
                   v_buyer_category, v_buyer_name, v_buyer_mobile, v_unit, v_price_per_unit, v_total_amount,
                   v_pickup_location, v_expected_pickup_date, v_notes, v_confirmed_at
              FROM `farmer_sell_products`
             WHERE `id` = v_sell_id AND `farmer_id` = p_farmer_id AND `is_active` = 1
             LIMIT 1
             FOR UPDATE;
        ELSEIF v_sale_id IS NULL THEN
            SELECT p.`id`, p.`sale_code`, p.`status`, p.`otp_status`, p.`crop_id`, p.`selling_quantity`,
                   p.`crop_name`, p.`crop_variety`, p.`quality_grade`, p.`buyer_category`, p.`buyer_name`,
                   p.`buyer_mobile`, p.`unit`, p.`price_per_unit`, p.`total_amount`, p.`pickup_location`,
                   p.`expected_pickup_date`, p.`notes`, p.`confirmed_at`
              INTO v_sell_id, v_sale_code, v_status, v_otp_status, v_crop_id, v_qty,
                   v_crop_name, v_crop_variety, v_quality_grade, v_buyer_category, v_buyer_name,
                   v_buyer_mobile, v_unit, v_price_per_unit, v_total_amount, v_pickup_location,
                   v_expected_pickup_date, v_notes, v_confirmed_at
              FROM `farmer_sell_products` p
             WHERE p.`id` = CAST(v_clean_id AS UNSIGNED) AND p.`farmer_id` = p_farmer_id AND p.`is_active` = 1
             LIMIT 1
             FOR UPDATE;

            IF v_sell_id IS NOT NULL THEN
                SELECT s.`id`, s.`status`
                  INTO v_sale_id, v_status
                  FROM `farmer_my_sales` s
                 WHERE (s.`sell_product_id` = v_sell_id OR LOWER(TRIM(s.`sale_code`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_sale_code)) COLLATE utf8mb4_unicode_ci)
                   AND s.`farmer_id` = p_farmer_id AND s.`is_active` = 1
                 LIMIT 1
                 FOR UPDATE;
            END IF;
        END IF;
    ELSE
        SELECT s.`id`, s.`sell_product_id`, s.`sale_code`, s.`status`
          INTO v_sale_id, v_sell_id, v_sale_code, v_status
          FROM `farmer_my_sales` s
         WHERE LOWER(TRIM(s.`sale_code`)) COLLATE utf8mb4_unicode_ci = LOWER(v_clean_id) COLLATE utf8mb4_unicode_ci
           AND s.`farmer_id` = p_farmer_id AND s.`is_active` = 1
         LIMIT 1
         FOR UPDATE;

        SELECT p.`id`, COALESCE(v_sale_code, p.`sale_code`), COALESCE(v_status, p.`status`), p.`otp_status`,
               p.`crop_id`, p.`selling_quantity`, p.`crop_name`, p.`crop_variety`, p.`quality_grade`,
               p.`buyer_category`, p.`buyer_name`, p.`buyer_mobile`, p.`unit`, p.`price_per_unit`,
               p.`total_amount`, p.`pickup_location`, p.`expected_pickup_date`, p.`notes`, p.`confirmed_at`
          INTO v_sell_id, v_sale_code, v_status, v_otp_status,
               v_crop_id, v_qty, v_crop_name, v_crop_variety, v_quality_grade,
               v_buyer_category, v_buyer_name, v_buyer_mobile, v_unit, v_price_per_unit,
               v_total_amount, v_pickup_location, v_expected_pickup_date, v_notes, v_confirmed_at
          FROM `farmer_sell_products` p
         WHERE LOWER(TRIM(p.`sale_code`)) COLLATE utf8mb4_unicode_ci = LOWER(v_clean_id) COLLATE utf8mb4_unicode_ci
           AND p.`farmer_id` = p_farmer_id AND p.`is_active` = 1
         LIMIT 1
         FOR UPDATE;
    END IF;

    IF v_sale_id IS NULL AND v_sell_id IS NULL THEN
        ROLLBACK;
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '404|Order not found.';
    END IF;

    IF LOWER(COALESCE(v_status, '')) IN ('rejected', 'cancelled') THEN
        ROLLBACK;
        SET v_msg = CONCAT('409|Cannot accept an order that is already ', v_status, '.');
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = v_msg;
    END IF;

    IF LOWER(COALESCE(v_status, '')) IN ('processing', 'packed', 'shipped', 'delivered', 'completed', 'accepted')
       OR (LOWER(COALESCE(v_status, '')) = 'confirmed' AND LOWER(COALESCE(v_otp_status, '')) IN ('verified', 'confirmed')) THEN
        ROLLBACK;
        SET v_msg = CONCAT('409|Order has already been accepted. Current status is ', v_status, '.');
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = v_msg;
    END IF;

    SET v_is_manual_buyer = IF(LOWER(COALESCE(v_buyer_category, '')) IN ('middleman', 'vendor'), 1, 0);

    IF v_sale_id IS NULL AND v_sell_id IS NOT NULL THEN
        SELECT COUNT(*) INTO v_has_cust_link
          FROM `customer_farmer_order_links`
         WHERE `farmer_sell_product_id` = v_sell_id;

        IF v_has_cust_link = 0
           AND LOWER(COALESCE(v_otp_status, '')) NOT IN ('verified', 'confirmed')
           AND v_qty > 0 THEN
            SET v_crop_stock = NULL;

            IF v_crop_id IS NOT NULL AND v_crop_id > 0 THEN
                SELECT `available_quantity` INTO v_crop_stock
                  FROM `farmer_crops`
                 WHERE `id` = v_crop_id AND `farmer_id` = p_farmer_id
                 LIMIT 1
                 FOR UPDATE;
            END IF;

            IF v_crop_stock IS NULL AND v_crop_name IS NOT NULL AND TRIM(v_crop_name) <> '' THEN
                SELECT `id`, `available_quantity`
                  INTO v_crop_id, v_crop_stock
                  FROM `farmer_crops`
                 WHERE `farmer_id` = p_farmer_id
                   AND (
                       LOWER(TRIM(`crop_name`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_crop_name)) COLLATE utf8mb4_unicode_ci
                       OR `fn_mm_norm_crop`(`crop_name`) COLLATE utf8mb4_unicode_ci = `fn_mm_norm_crop`(v_crop_name) COLLATE utf8mb4_unicode_ci
                   )
                 ORDER BY `is_active` DESC, `available_quantity` DESC, `id` DESC
                 LIMIT 1
                 FOR UPDATE;
            END IF;

            IF v_is_manual_buyer = 1 THEN
                -- Middleman / Vendor orders: Farmers are NOT required to maintain final available stock.
                IF v_crop_id IS NOT NULL AND v_crop_id > 0 AND v_crop_stock IS NOT NULL THEN
                    SET v_new_avail = GREATEST(0.00, v_crop_stock - v_qty);
                    UPDATE `farmer_crops`
                       SET `available_quantity` = v_new_avail,
                           `sold_quantity` = `sold_quantity` + v_qty,
                           `updated_at` = v_now
                     WHERE `id` = v_crop_id AND `farmer_id` = p_farmer_id;
                END IF;
            ELSE
                -- Customer / direct farmer sales: preserve existing strict stock validation
                IF v_crop_stock IS NULL OR v_crop_stock < v_qty THEN
                    ROLLBACK;
                    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '409|Insufficient crop stock to accept this order.';
                END IF;

                SET v_new_avail = v_crop_stock - v_qty;
                UPDATE `farmer_crops`
                   SET `available_quantity` = v_new_avail,
                       `sold_quantity` = `sold_quantity` + v_qty,
                       `status` = CASE
                           WHEN v_new_avail <= 0 THEN 'Out of Stock'
                           WHEN v_new_avail <= 50 THEN 'Low Stock'
                           ELSE 'Ready to Sell'
                       END,
                       `updated_at` = v_now
                 WHERE `id` = v_crop_id AND `farmer_id` = p_farmer_id;
            END IF;
        END IF;

        IF NOT EXISTS (
            SELECT 1 FROM `farmer_my_sales`
            WHERE (`sell_product_id` = v_sell_id OR LOWER(TRIM(`sale_code`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_sale_code)) COLLATE utf8mb4_unicode_ci)
              AND `farmer_id` = p_farmer_id
              AND `is_active` = 1
        ) THEN
            INSERT INTO `farmer_my_sales` (
                `sell_product_id`, `sale_code`, `farmer_id`, `crop_id`, `crop_name`, `crop_variety`,
                `quality_grade`, `buyer_category`, `buyer_name`, `buyer_mobile`, `quantity_dispatched`,
                `unit`, `selling_rate`, `total_revenue`, `status`, `payment_status`, `delivery_status`,
                `pickup_location`, `expected_payment_date`, `confirmed_at`, `notes`, `is_active`,
                `created_at`, `updated_at`
            ) VALUES (
                v_sell_id, v_sale_code, p_farmer_id, COALESCE(v_crop_id, 0), v_crop_name, v_crop_variety,
                v_quality_grade, v_buyer_category, v_buyer_name, v_buyer_mobile, v_qty,
                v_unit, v_price_per_unit, v_total_amount, 'Accepted', 'Pending', 'Scheduled',
                COALESCE(v_pickup_location, ''), v_expected_pickup_date, COALESCE(v_confirmed_at, v_now), v_notes, 1,
                v_now, v_now
            );
            SET v_sale_id = LAST_INSERT_ID();
        END IF;
    END IF;

    IF v_sale_id IS NOT NULL THEN
        UPDATE `farmer_my_sales`
           SET `status` = 'Accepted',
               `confirmed_at` = COALESCE(`confirmed_at`, v_now),
               `updated_at` = v_now
         WHERE `id` = v_sale_id AND `farmer_id` = p_farmer_id;
    END IF;

    IF v_sell_id IS NOT NULL THEN
        UPDATE `farmer_sell_products`
           SET `status` = 'Accepted',
               `otp_status` = IF(LOWER(COALESCE(`otp_status`, '')) IN ('verified', 'confirmed'), 'Verified', 'Not Required'),
               `otp_code` = NULL,
               `confirmed_at` = COALESCE(`confirmed_at`, v_now),
               `updated_at` = v_now
         WHERE `id` = v_sell_id AND `farmer_id` = p_farmer_id;
    END IF;

    IF v_sale_code IS NOT NULL THEN
        UPDATE `middleman_confirmations`
           SET `otp_status` = IF(LOWER(COALESCE(`otp_status`, '')) IN ('verified', 'confirmed'), `otp_status`, 'Not Required'),
               `confirmation_date` = COALESCE(`confirmation_date`, v_now),
               `updated_at` = v_now
         WHERE LOWER(TRIM(`transaction_id`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_sale_code)) COLLATE utf8mb4_unicode_ci
           AND LOWER(COALESCE(`otp_status`, '')) NOT IN ('confirmed', 'verified', 'rejected', 'cancelled', 'not required', 'bypassed');

        UPDATE `middleman_purchases`
           SET `status` = 'Accepted',
               `otp_status` = IF(LOWER(COALESCE(`otp_status`, '')) IN ('verified', 'confirmed'), 'Verified', 'Not Required'),
               `confirmation_date` = COALESCE(`confirmation_date`, v_now),
               `updated_at` = v_now
         WHERE LOWER(TRIM(`purchase_code`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_sale_code)) COLLATE utf8mb4_unicode_ci
           AND LOWER(COALESCE(`status`, '')) NOT IN ('rejected', 'cancelled', 'completed');

        UPDATE `vp_otp_confirmations`
           SET `otp_status` = IF(LOWER(COALESCE(`otp_status`, '')) IN ('verified', 'confirmed'), 'Verified', 'Not Required'),
               `confirmed_at` = COALESCE(`confirmed_at`, v_now),
               `updated_at` = v_now
         WHERE LOWER(TRIM(`transaction_code`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_sale_code)) COLLATE utf8mb4_unicode_ci
           AND LOWER(COALESCE(`otp_status`, '')) NOT IN ('verified', 'confirmed', 'rejected', 'cancelled', 'not required', 'bypassed');

        UPDATE `vendor_farmer_otp_logs`
           SET `Status` = IF(LOWER(COALESCE(`Status`, '')) IN ('verified', 'confirmed'), 'Verified', 'Not Required'),
               `VerifiedAt` = COALESCE(`VerifiedAt`, v_now)
         WHERE `ActionDetails` LIKE CONCAT('%', v_sale_code, '%')
           AND LOWER(COALESCE(`Status`, '')) NOT IN ('verified', 'confirmed', 'rejected', 'cancelled', 'not required', 'bypassed');
    END IF;

    COMMIT;
    SELECT v_sale_id AS SaleId, v_sell_id AS SellProductId, v_sale_code AS SaleCode, 'Accepted' AS OrderStatus;
END$$

-- ----------------------------------------------------------------------------
-- 6. sp_FarmerSellVerifyOtpAndDeductStock
--    Skip farmer stock limit rejection for Middleman & Vendor buyers; preserve
--    strict stock validation for Customer / direct sales.
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_FarmerSellVerifyOtpAndDeductStock`$$
CREATE PROCEDURE `sp_FarmerSellVerifyOtpAndDeductStock`(
    IN p_sale_id BIGINT,
    IN p_farmer_id BIGINT,
    IN p_otp_code VARCHAR(10) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
)
BEGIN
    DECLARE v_status VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_otp_status VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_otp_code VARCHAR(10) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_otp_expires_at DATETIME;
    DECLARE v_crop_id BIGINT;
    DECLARE v_quantity DECIMAL(12, 2);
    DECLARE v_crop_stock DECIMAL(12, 2);
    DECLARE v_new_avail DECIMAL(12, 2);
    DECLARE v_is_manual_buyer TINYINT DEFAULT 0;
    DECLARE v_now DATETIME;
    DECLARE v_sale_code VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_crop_name VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_crop_variety VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_quality_grade VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_buyer_category VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_buyer_name VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_buyer_mobile VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_unit VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_price_per_unit DECIMAL(12, 2);
    DECLARE v_total_amount DECIMAL(14, 2);
    DECLARE v_pickup_location VARCHAR(255) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_expected_pickup_date DATETIME;
    DECLARE v_notes TEXT CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        RESIGNAL;
    END;

    SET v_now = UTC_TIMESTAMP();

    START TRANSACTION;

    SELECT
        status, otp_status, otp_code, otp_expires_at, crop_id, selling_quantity,
        sale_code, crop_name, crop_variety, quality_grade, buyer_category, buyer_name,
        buyer_mobile, unit, price_per_unit, total_amount, pickup_location, expected_pickup_date, notes
    INTO
        v_status, v_otp_status, v_otp_code, v_otp_expires_at, v_crop_id, v_quantity,
        v_sale_code, v_crop_name, v_crop_variety, v_quality_grade, v_buyer_category, v_buyer_name,
        v_buyer_mobile, v_unit, v_price_per_unit, v_total_amount, v_pickup_location, v_expected_pickup_date, v_notes
    FROM `farmer_sell_products`
    WHERE `id` = p_sale_id AND `farmer_id` = p_farmer_id AND `is_active` = 1
    FOR UPDATE;

    IF v_status IS NULL THEN
        ROLLBACK;
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Sell order not found.';
    END IF;

    IF LOWER(COALESCE(v_status, '')) IN ('rejected', 'cancelled') OR LOWER(COALESCE(v_otp_status, '')) IN ('rejected', 'cancelled') THEN
        ROLLBACK;
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Rejected or cancelled order cannot be verified.';
    END IF;

    IF LOWER(COALESCE(v_status, '')) IN ('accepted', 'confirmed', 'processing', 'packed', 'shipped', 'delivered', 'completed')
       OR LOWER(COALESCE(v_otp_status, '')) IN ('verified', 'confirmed', 'not required', 'bypassed') THEN
        ROLLBACK;
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Order has already been accepted or finalized.';
    END IF;

    IF v_otp_expires_at IS NOT NULL AND v_otp_expires_at < v_now THEN
        ROLLBACK;
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'OTP has expired. Please request a new OTP.';
    END IF;

    IF TRIM(COALESCE(v_otp_code, '')) <> TRIM(COALESCE(p_otp_code, '')) THEN
        ROLLBACK;
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Invalid OTP code entered. Please check and try again.';
    END IF;

    SET v_is_manual_buyer = IF(LOWER(COALESCE(v_buyer_category, '')) IN ('middleman', 'vendor'), 1, 0);
    SET v_crop_stock = NULL;

    IF v_crop_id IS NOT NULL AND v_crop_id > 0 THEN
        SELECT `available_quantity` INTO v_crop_stock
        FROM `farmer_crops`
        WHERE `id` = v_crop_id AND `farmer_id` = p_farmer_id
        LIMIT 1
        FOR UPDATE;
    END IF;

    IF v_is_manual_buyer = 1 THEN
        IF v_crop_id IS NOT NULL AND v_crop_id > 0 AND v_crop_stock IS NOT NULL THEN
            SET v_new_avail = GREATEST(0.00, v_crop_stock - v_quantity);
            UPDATE `farmer_crops`
            SET `available_quantity` = v_new_avail,
                `sold_quantity` = `sold_quantity` + v_quantity,
                `updated_at` = v_now
            WHERE `id` = v_crop_id AND `farmer_id` = p_farmer_id;
        END IF;
    ELSE
        IF v_crop_stock IS NULL OR v_crop_stock < v_quantity THEN
            ROLLBACK;
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Insufficient crop stock to fulfill this order.';
        END IF;

        SET v_new_avail = v_crop_stock - v_quantity;
        UPDATE `farmer_crops`
        SET `available_quantity` = v_new_avail,
            `sold_quantity` = `sold_quantity` + v_quantity,
            `status` = CASE
                WHEN v_new_avail <= 0 THEN 'Out of Stock'
                WHEN v_new_avail <= 50 THEN 'Low Stock'
                ELSE 'Ready to Sell'
            END,
            `updated_at` = v_now
        WHERE `id` = v_crop_id AND `farmer_id` = p_farmer_id;
    END IF;

    UPDATE `farmer_sell_products`
    SET `status` = 'Accepted',
        `otp_status` = 'Verified',
        `otp_code` = NULL,
        `confirmed_at` = v_now,
        `updated_at` = v_now
    WHERE `id` = p_sale_id AND `farmer_id` = p_farmer_id;

    IF NOT EXISTS (
        SELECT 1 FROM `farmer_my_sales`
        WHERE (`sell_product_id` = p_sale_id OR LOWER(TRIM(`sale_code`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_sale_code)) COLLATE utf8mb4_unicode_ci)
          AND `farmer_id` = p_farmer_id
          AND `is_active` = 1
    ) THEN
        INSERT INTO `farmer_my_sales` (
            `sell_product_id`, `sale_code`, `farmer_id`, `crop_id`, `crop_name`, `crop_variety`,
            `quality_grade`, `buyer_category`, `buyer_name`, `buyer_mobile`, `quantity_dispatched`,
            `unit`, `selling_rate`, `total_revenue`, `status`, `payment_status`, `delivery_status`,
            `pickup_location`, `expected_payment_date`, `confirmed_at`, `notes`, `is_active`,
            `created_at`, `updated_at`
        ) VALUES (
            p_sale_id, v_sale_code, p_farmer_id, COALESCE(v_crop_id, 0), v_crop_name, v_crop_variety,
            v_quality_grade, v_buyer_category, v_buyer_name, v_buyer_mobile, v_quantity,
            v_unit, v_price_per_unit, v_total_amount, 'Accepted', 'Pending', 'Scheduled',
            v_pickup_location, v_expected_pickup_date, v_now, v_notes, 1,
            v_now, v_now
        );
    END IF;

    IF LOWER(COALESCE(v_buyer_category, '')) = 'middleman' AND v_sale_code IS NOT NULL THEN
        UPDATE `middleman_confirmations`
           SET `otp_status` = 'Verified',
               `confirmation_date` = v_now,
               `updated_at` = v_now
         WHERE LOWER(TRIM(`transaction_id`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_sale_code)) COLLATE utf8mb4_unicode_ci
           AND LOWER(COALESCE(`otp_status`, '')) NOT IN ('confirmed', 'verified', 'rejected', 'cancelled', 'not required', 'bypassed');

        UPDATE `middleman_purchases`
           SET `status` = 'Accepted',
               `otp_status` = 'Verified',
               `confirmation_date` = v_now,
               `updated_at` = v_now
         WHERE LOWER(TRIM(`purchase_code`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_sale_code)) COLLATE utf8mb4_unicode_ci
           AND LOWER(COALESCE(`status`, '')) NOT IN ('rejected', 'cancelled', 'completed');
    END IF;

    COMMIT;

    SELECT
        fsp.`id`,
        fsp.`sale_code` AS SaleCode,
        fsp.`farmer_id` AS FarmerId,
        fsp.`crop_id` AS CropId,
        fsp.`buyer_category` AS BuyerCategory,
        fsp.`buyer_name` AS BuyerName,
        fsp.`buyer_mobile` AS BuyerMobile,
        fsp.`crop_name` AS CropName,
        fsp.`crop_variety` AS CropVariety,
        fsp.`quality_grade` AS QualityGrade,
        fsp.`selling_quantity` AS SellingQuantity,
        fsp.`unit` AS Unit,
        fsp.`price_per_unit` AS PricePerUnit,
        fsp.`total_amount` AS TotalAmount,
        fsp.`pickup_location` AS PickupLocation,
        fsp.`expected_pickup_date` AS ExpectedPickupDate,
        fsp.`notes` AS Notes,
        fsp.`status` AS Status,
        fsp.`otp_code` AS OtpCode,
        fsp.`otp_status` AS OtpStatus,
        fsp.`otp_expires_at` AS OtpExpiresAt,
        fsp.`confirmed_at` AS ConfirmedAt,
        fsp.`created_at` AS CreatedAt
    FROM `farmer_sell_products` fsp
    WHERE fsp.`id` = p_sale_id;
END$$

-- ----------------------------------------------------------------------------
-- 7. sp_CustomerVerifyMiddlemanOrder
--    Matches customer by UserId, CustomerCode, or normalized 10-digit Mobile.
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_CustomerVerifyMiddlemanOrder`$$
CREATE PROCEDURE `sp_CustomerVerifyMiddlemanOrder`(
    IN p_customer_user_id BIGINT,
    IN p_order_identifier VARCHAR(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
)
BEGIN
    DECLARE v_clean_id VARCHAR(64) COLLATE utf8mb4_unicode_ci DEFAULT TRIM(COALESCE(p_order_identifier, ''));
    DECLARE v_cust_code VARCHAR(50) COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_cust_mob VARCHAR(20) COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_ms_id BIGINT DEFAULT NULL;
    DECLARE v_sale_code VARCHAR(50) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_status VARCHAR(50) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_otp_status VARCHAR(50) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_now DATETIME DEFAULT UTC_TIMESTAMP();

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        RESIGNAL;
    END;

    IF p_customer_user_id IS NULL OR p_customer_user_id <= 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '401|Invalid authenticated customer identity.';
    END IF;
    IF v_clean_id = '' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '400|Order identifier is required.';
    END IF;

    SELECT COALESCE(NULLIF(TRIM(c.`CustomerCode`), ''), ''),
           RIGHT(REGEXP_REPLACE(COALESCE(NULLIF(TRIM(u.`Mobile`), ''), COALESCE(c.`Mobile`, ''), ''), '[^0-9]', ''), 10)
      INTO v_cust_code, v_cust_mob
      FROM `Users` u
      LEFT JOIN `Customers` c ON c.`UserId` = u.`Id`
     WHERE u.`Id` = p_customer_user_id
     LIMIT 1;

    START TRANSACTION;

    SELECT `id`, `sale_code`, `status`, `otp_status`
      INTO v_ms_id, v_sale_code, v_status, v_otp_status
      FROM `middleman_sales`
     WHERE `buyer_type` = 'Customer'
       AND (
           TRIM(COALESCE(`buyer_id`, '')) COLLATE utf8mb4_unicode_ci = CAST(p_customer_user_id AS CHAR) COLLATE utf8mb4_unicode_ci
           OR (v_cust_code <> '' AND LOWER(TRIM(COALESCE(`buyer_id`, ''))) COLLATE utf8mb4_unicode_ci = LOWER(v_cust_code) COLLATE utf8mb4_unicode_ci)
           OR (v_cust_mob <> '' AND RIGHT(REGEXP_REPLACE(COALESCE(`buyer_mobile`, ''), '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci = v_cust_mob)
       )
       AND (
           LOWER(TRIM(`sale_code`)) COLLATE utf8mb4_unicode_ci = LOWER(v_clean_id) COLLATE utf8mb4_unicode_ci
           OR (v_clean_id REGEXP '^[0-9]+$' AND `id` = CAST(v_clean_id AS UNSIGNED))
       )
     LIMIT 1
     FOR UPDATE;

    IF v_ms_id IS NULL THEN
        ROLLBACK;
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '404|Middleman order not found.';
    END IF;

    IF LOWER(COALESCE(v_otp_status, '')) IN ('verified', 'confirmed', 'not required', 'bypassed')
       OR LOWER(COALESCE(v_status, '')) IN ('confirmed', 'completed', 'accepted') THEN
        ROLLBACK;
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '409|Order is already accepted or confirmed.';
    END IF;

    IF LOWER(COALESCE(v_otp_status, '')) IN ('rejected', 'cancelled')
       OR LOWER(COALESCE(v_status, '')) IN ('rejected', 'cancelled') THEN
        ROLLBACK;
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '409|Rejected or cancelled order cannot be verified.';
    END IF;

    UPDATE `middleman_sales`
       SET `status` = 'Accepted',
           `otp_status` = 'Verified',
           `confirmation_date` = v_now,
           `decision_at` = v_now,
           `decision_by_user_id` = p_customer_user_id,
           `updated_at` = v_now
     WHERE `id` = v_ms_id;

    UPDATE `middleman_confirmations`
       SET `otp_status` = 'Verified',
           `confirmation_date` = COALESCE(`confirmation_date`, v_now),
           `updated_at` = v_now
     WHERE LOWER(TRIM(`transaction_id`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_sale_code)) COLLATE utf8mb4_unicode_ci
       AND LOWER(COALESCE(`otp_status`, '')) NOT IN ('verified', 'confirmed', 'rejected', 'cancelled', 'not required', 'bypassed');

    COMMIT;
    SELECT v_ms_id AS Id, v_sale_code AS OrderId, 'Accepted' AS OrderStatus, 'Verified' AS OtpStatus, v_now AS ConfirmedAt;
END$$

-- ----------------------------------------------------------------------------
-- 8. sp_vp_customer_order_placed
--    Syncs vp_finished_product_batches.quantity_available with
--    vendor_finished_products.AvailableQuantity after customer checkout.
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_vp_customer_order_placed`$$
CREATE PROCEDURE `sp_vp_customer_order_placed`(
    IN p_sale BIGINT
)
BEGIN
    INSERT INTO `vendor_finished_product_movements`
      (`FinishedProductId`, `MovementCode`, `MovementType`, `ReferenceId`, `QuantityChange`, `Unit`, `BalanceAfter`, `MovementDate`, `Remarks`, `CreatedAt`)
    SELECT p.`Id`, CONCAT('TMP-FMOV-', i.`id`), 'Sales Dispatch', s.`order_code`, -i.`quantity`, i.`unit`,
           p.`AvailableQuantity`, UTC_TIMESTAMP(6),
           LEFT(CONCAT('Sold via ', s.`order_code`, ' to ', s.`customer_name`), 500), UTC_TIMESTAMP(6)
      FROM `vp_sales` s
      JOIN `vp_sale_items` i ON i.`sale_id` = s.`id` AND i.`processing_batch_ref` = 'CUSTOMER-ORDER'
      JOIN `vendor_finished_products` p ON p.`Id` = i.`finished_batch_id` AND p.`VendorId` = s.`vendor_id`
     WHERE s.`id` = p_sale
       AND NOT EXISTS (SELECT 1 FROM `vendor_finished_product_movements` m
                        WHERE m.`FinishedProductId` = p.`Id` AND m.`ReferenceId` = s.`order_code` AND m.`QuantityChange` < 0);

    UPDATE `vendor_finished_product_movements` m
      JOIN `vp_sales` s ON s.`order_code` = m.`ReferenceId`
       SET m.`MovementCode` = CONCAT('FMOV-', LPAD(m.`Id`, 4, '0'))
     WHERE s.`id` = p_sale AND m.`MovementCode` LIKE 'TMP-FMOV-%';

    -- Keep vp_finished_product_batches in sync with vendor_finished_products
    UPDATE `vp_finished_product_batches` b
      JOIN `vp_sale_items` i ON i.`sale_id` = p_sale AND i.`processing_batch_ref` = 'CUSTOMER-ORDER'
      JOIN `vp_sales` s ON s.`id` = i.`sale_id`
      JOIN `vendor_finished_products` p ON p.`Id` = i.`finished_batch_id` AND p.`VendorId` = s.`vendor_id`
       SET b.`quantity_available` = p.`AvailableQuantity`,
           b.`updated_at` = UTC_TIMESTAMP(6)
     WHERE b.`vendor_id` = s.`vendor_id`
       AND LOWER(TRIM(b.`batch_code`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(p.`ProductCode`)) COLLATE utf8mb4_unicode_ci;

    CALL `sp_vp_customer_order_sync`(p_sale, 0);
END$$

-- ----------------------------------------------------------------------------
-- 9. sp_vp_order_cancel
--    Restores vp_finished_product_batches.quantity_available cleanly for
--    CUSTOMER-ORDER cancellations as well as vendor-created sales.
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_vp_order_cancel`$$
CREATE PROCEDURE `sp_vp_order_cancel`(
    IN p_vendor BIGINT,
    IN p_id BIGINT,
    IN p_reason VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
)
BEGIN
    DECLARE v_cur VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_received DECIMAL(18,2);
    DECLARE v_order_code VARCHAR(40) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_sale_code VARCHAR(40) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_cust VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_msg VARCHAR(255) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; RESIGNAL; END;

    START TRANSACTION;
    SELECT `order_status`, `amount_received`, `order_code`, `sale_code`, `customer_name`
      INTO v_cur, v_received, v_order_code, v_sale_code, v_cust
      FROM `vp_sales` WHERE `id` = p_id AND `vendor_id` = p_vendor AND `order_status` <> 'Draft' FOR UPDATE;
    IF v_cur IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '404|Order not found.';
    END IF;
    IF v_cur NOT IN ('New', 'Confirmed', 'Processing', 'Packed') THEN
        SET v_msg = CONCAT('409|A ', v_cur, ' order cannot be cancelled.');
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = v_msg;
    END IF;
    IF v_received > 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '409|Payments are already recorded against this order and it cannot be cancelled.';
    END IF;

    UPDATE `vp_finished_product_batches` b
      JOIN (SELECT `finished_batch_id`, SUM(`quantity`) AS qty FROM `vp_sale_items`
             WHERE `sale_id` = p_id AND COALESCE(`processing_batch_ref`, '') <> 'CUSTOMER-ORDER'
             GROUP BY `finished_batch_id`) i ON i.`finished_batch_id` = b.`id`
       SET b.`quantity_available` = b.`quantity_available` + i.`qty`, b.`updated_at` = UTC_TIMESTAMP(6)
     WHERE b.`vendor_id` = p_vendor;

    BEGIN
        DECLARE v_done INT DEFAULT 0;
        DECLARE v_item_ref BIGINT;
        DECLARE v_source VARCHAR(40) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
        DECLARE v_pname VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
        DECLARE v_pqty DECIMAL(18,3);
        DECLARE v_punit VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
        DECLARE v_fp_id BIGINT DEFAULT NULL;
        DECLARE v_fp_code VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL;
        DECLARE v_fp_avail DECIMAL(18,3) DEFAULT 0;
        DECLARE v_fmov_id BIGINT;
        DECLARE cur CURSOR FOR
            SELECT `finished_batch_id`, COALESCE(`processing_batch_ref`, ''), `product_name`, `quantity`, `unit`
              FROM `vp_sale_items` WHERE `sale_id` = p_id ORDER BY `id`;
        DECLARE CONTINUE HANDLER FOR NOT FOUND SET v_done = 1;
        OPEN cur;
        restore_loop: LOOP
            FETCH cur INTO v_item_ref, v_source, v_pname, v_pqty, v_punit;
            IF v_done = 1 THEN LEAVE restore_loop; END IF;
            SET v_fp_id = NULL;
            SET v_fp_code = NULL;
            IF v_source = 'CUSTOMER-ORDER' THEN
                SELECT `Id`, `ProductCode`, `AvailableQuantity` INTO v_fp_id, v_fp_code, v_fp_avail
                  FROM `vendor_finished_products` WHERE `VendorId` = p_vendor AND `Id` = v_item_ref LIMIT 1 FOR UPDATE;
            ELSE
                SELECT `Id`, `ProductCode`, `AvailableQuantity` INTO v_fp_id, v_fp_code, v_fp_avail
                  FROM `vendor_finished_products`
                 WHERE `VendorId` = p_vendor AND LOWER(TRIM(`ProductName`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_pname)) COLLATE utf8mb4_unicode_ci LIMIT 1 FOR UPDATE;
            END IF;

            SET v_done = 0;
            IF v_fp_id IS NOT NULL THEN
                SET v_fp_avail = v_fp_avail + v_pqty;
                UPDATE `vendor_finished_products`
                   SET `AvailableQuantity` = v_fp_avail,
                       `SoldQuantity` = GREATEST(0, `SoldQuantity` - v_pqty),
                       `UpdatedAt` = UTC_TIMESTAMP(6)
                 WHERE `Id` = v_fp_id;

                IF v_source = 'CUSTOMER-ORDER' AND v_fp_code IS NOT NULL THEN
                    UPDATE `vp_finished_product_batches`
                       SET `quantity_available` = v_fp_avail,
                           `updated_at` = UTC_TIMESTAMP(6)
                     WHERE `vendor_id` = p_vendor
                       AND LOWER(TRIM(`batch_code`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_fp_code)) COLLATE utf8mb4_unicode_ci;
                END IF;

                INSERT INTO `vendor_finished_product_movements`
                  (`FinishedProductId`, `MovementCode`, `MovementType`, `ReferenceId`, `QuantityChange`, `Unit`, `BalanceAfter`, `MovementDate`, `Remarks`, `CreatedAt`)
                VALUES
                  (v_fp_id, CONCAT('TMP-FMOV-', v_fp_id), 'Order Cancellation Restoration', v_order_code, v_pqty, COALESCE(v_punit, 'Quintal'),
                   v_fp_avail, UTC_TIMESTAMP(6), CONCAT('Stock restored on cancellation of ', v_order_code), UTC_TIMESTAMP(6));
                SET v_fmov_id = LAST_INSERT_ID();
                UPDATE `vendor_finished_product_movements` SET `MovementCode` = CONCAT('FMOV-', LPAD(v_fmov_id, 4, '0')) WHERE `Id` = v_fmov_id;
            END IF;
        END LOOP;
        CLOSE cur;
    END;

    UPDATE `vp_ledger_entries` SET `status` = 'Cancelled', `updated_at` = UTC_TIMESTAMP(6) WHERE `vendor_id` = p_vendor AND `sale_id` = p_id;
    UPDATE `vp_otp_confirmations` SET `otp_status` = 'Failed', `updated_at` = UTC_TIMESTAMP(6)
     WHERE `vendor_id` = p_vendor AND `sale_id` = p_id AND `otp_status` = 'Sent';
    UPDATE `vp_sales` SET `otp_status` = IF(`otp_status` = 'Sent', 'Failed', `otp_status`), `order_status` = 'Cancelled',
           `cancel_reason` = NULLIF(TRIM(p_reason), ''), `updated_at` = UTC_TIMESTAMP(6)
     WHERE `id` = p_id;
    UPDATE `vendor_customer_orders` o
    INNER JOIN `vendor_customers` c ON c.`Id` = o.`CustomerId`
       SET o.`OrderStatus` = 'Cancelled', o.`DueAmount` = 0
     WHERE c.`VendorId` = p_vendor AND (o.`OrderCode` = v_order_code OR o.`OrderCode` = v_sale_code);

    INSERT INTO `vp_notifications` (`vendor_id`, `title`, `description`, `category`, `priority`, `reference_code`, `module_link`)
    VALUES (p_vendor, CONCAT('Order Cancelled - ', v_order_code),
            CONCAT('Order ', v_order_code, ' for ', v_cust, ' was cancelled; stock restored.'),
            'Order Update', 'Medium', v_order_code, '/vendor/orders');
    COMMIT;
    CALL `sp_vp_sale_get`(p_vendor, p_id, 'orders');
END$$

-- ----------------------------------------------------------------------------
-- 10. sp_MiddlemanAcceptIncomingVendorOrder
--     Restores atomic FOR UPDATE authoritative inventory check + single FIFO
--     deduction (via sp_MiddlemanConsumeInventoryForSale) while preserving
--     Centralized Transactions sync (sp_VM_UpsertCentralizedTransaction).
--     Prevents concurrent overselling or silent acceptance without stock.
-- ----------------------------------------------------------------------------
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
    DECLARE v_mm_avail DECIMAL(18,4) DEFAULT 0.0000;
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

    -- Sync confirmed/accepted farmer purchases to middleman_inventory before locking
    CALL `sp_MiddlemanSyncConfirmedPurchasesToInventory`(p_middleman_user_id);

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

    -- Lock eligible middleman inventory rows & verify authoritative unit-converted stock
    SELECT COALESCE(SUM(`fn_mm_convert_qty`(i.`available_quantity`, i.`unit`, v_unit)), 0.0000)
      INTO v_mm_avail
      FROM `middleman_inventory` i
     WHERE i.`middleman_id` = p_middleman_user_id
       AND i.`available_quantity` > 0
       AND `fn_mm_norm_crop`(i.`crop_name`) COLLATE utf8mb4_unicode_ci = `fn_mm_norm_crop`(v_crop_name) COLLATE utf8mb4_unicode_ci
       AND `fn_mm_convert_qty`(i.`available_quantity`, i.`unit`, v_unit) > 0
     FOR UPDATE;

    IF ROUND(v_mm_avail, 2) + 0.0001 < v_qty THEN
        ROLLBACK;
        SET v_msg = CONCAT(
            '409|Insufficient available stock. Only ',
            FORMAT(ROUND(v_mm_avail, 2), 2), ' ', v_unit, ' are available.'
        );
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = v_msg;
    END IF;

    SET v_paid = GREATEST(0.00, v_total - v_due);
    SET v_now = UTC_TIMESTAMP(6);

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

    -- Atomic, idempotent FIFO inventory deduction (strictly once)
    CALL `sp_MiddlemanConsumeInventoryForSale`(
        p_middleman_user_id, v_order_code, 'VENDOR_SALE',
        v_crop_name, v_crop_variety, v_qty, v_unit
    );

    -- Add Vendor Raw Material Stock idempotently
    IF NOT EXISTS (
        SELECT 1 FROM `vendor_raw_material_stocks`
         WHERE `VendorId` = v_vendor_id AND LOWER(TRIM(`PurchaseId`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_order_code)) COLLATE utf8mb4_unicode_ci
    ) THEN
        SELECT COALESCE(MAX(`Id`), 0) INTO v_stock_cnt FROM `vendor_raw_material_stocks`;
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

        SELECT COALESCE(MAX(`Id`), 0) INTO v_mov_cnt FROM `vendor_stock_movements`;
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

    SELECT v.`UserId`, COALESCE(v.`VendorCode`, vp.`vendor_code`, CONCAT('VEN-', v.`Id`)),
           COALESCE(NULLIF(TRIM(vp.`business_name`), ''), u.`FullName`, 'Vendor'),
           COALESCE(vp.`mobile`, u.`Mobile`, '')
      INTO v_vendor_user_id, v_vendor_code, v_vendor_name, v_vendor_mob
      FROM `Vendors` v
      LEFT JOIN `Users` u ON u.`Id` = v.`UserId`
      LEFT JOIN `vendor_profiles` vp ON vp.`vendor_id` = v.`Id`
     WHERE v.`Id` = v_vendor_id
     LIMIT 1;

    IF NOT EXISTS (
        SELECT 1 FROM `middleman_ledger`
         WHERE `middleman_id` = p_middleman_user_id
           AND LOWER(TRIM(COALESCE(`transaction_id`, ''))) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_order_code)) COLLATE utf8mb4_unicode_ci
           AND `party_category` = 'Vendor'
    ) THEN
        SELECT COALESCE(MAX(`id`), 0) INTO v_mm_ldg_cnt FROM `middleman_ledger`;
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

    IF NOT EXISTS (
        SELECT 1 FROM `vp_ledger_entries`
         WHERE `vendor_id` = v_vendor_id
           AND LOWER(TRIM(`transaction_code`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_order_code)) COLLATE utf8mb4_unicode_ci
           AND `ledger_category` = 'Purchase'
    ) THEN
        SELECT COALESCE(MAX(`id`), 0) INTO v_vch_cnt FROM `vp_ledger_entries`;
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

    UPDATE `vp_otp_confirmations`
       SET `otp_status` = 'Verified', `confirmed_at` = UTC_TIMESTAMP(6), `updated_at` = UTC_TIMESTAMP(6)
     WHERE `vendor_id` = v_vendor_id AND LOWER(TRIM(`transaction_code`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_order_code)) COLLATE utf8mb4_unicode_ci;

    UPDATE `vendor_middleman_otp_logs`
       SET `Status` = 'Verified', `VerifiedAt` = UTC_TIMESTAMP(6)
     WHERE `MiddlemanId` = v_mid_id AND `ActionDetails` LIKE CONCAT('%', v_order_code, '%')
       AND LOWER(COALESCE(`Status`, '')) NOT IN ('verified', 'confirmed');

    INSERT INTO `vp_notifications` (`vendor_id`, `title`, `description`, `category`, `priority`, `reference_code`, `module_link`, `is_read`, `created_at`)
    VALUES (v_vendor_id, CONCAT('Purchase Accepted - ', v_order_code),
            CONCAT(COALESCE(v_mid_name, 'Middleman'), ' accepted purchase order ', v_order_code, ' (', v_qty, ' ', v_unit, ' ', v_crop_name, ').'),
            'Purchase', 'Medium', v_order_code, '/vendor/purchases', 0, UTC_TIMESTAMP(6));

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

DELIMITER ;
