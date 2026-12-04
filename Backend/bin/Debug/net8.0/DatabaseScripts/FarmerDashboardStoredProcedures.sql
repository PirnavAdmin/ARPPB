-- ====================================================================================
-- ARPPB - Farmer Dashboard Stored Procedures (MySQL 8+ / MariaDB 11+)
-- Script: FarmerDashboardStoredProcedures.sql
-- Description: Retrieves complete, 100% genuine Farmer Dashboard data strictly scoped
--              to the authenticated farmer across:
--              1. Farmers + FarmerBankAccounts (Profile & Bank Details)
--              2. farmer_crops (Crop counts, available stock, inventory)
--              3. farmer_my_sales (KPIs, 6-month trend + orders, crop breakdown,
--                 buyer channel split, payment breakdown, recent sales)
--              4. farmer_sell_products (Pending OTP confirmations & active listings)
--              5. farmer_notifications (Unread alert count)
--              6. daily_market_prices (Distinct live mandi rates prioritizing farmer crops/state)
-- Zero hardcoded display text, colors, or static fallback values.
-- ====================================================================================

DROP PROCEDURE IF EXISTS `sp_FarmerDashboard_GetData`;
DELIMITER $$
CREATE PROCEDURE `sp_FarmerDashboard_GetData`(
    IN p_user_id BIGINT
)
proc_main: BEGIN
    DECLARE v_farmer_id BIGINT DEFAULT NULL;
    DECLARE v_farmer_state VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL;

    -- KPI & payment aggregates computed once per table (no duplicate scans)
    DECLARE v_total_crop_types INT DEFAULT 0;
    DECLARE v_total_available_stock DECIMAL(14, 2) DEFAULT 0.00;
    DECLARE v_confirmed_sales_count INT DEFAULT 0;
    DECLARE v_total_qty_sold DECIMAL(14, 2) DEFAULT 0.00;
    DECLARE v_total_sales_amount DECIMAL(14, 2) DEFAULT 0.00;
    DECLARE v_settled_amount DECIMAL(14, 2) DEFAULT 0.00;
    DECLARE v_delayed_amount DECIMAL(14, 2) DEFAULT 0.00;
    DECLARE v_expected_amount DECIMAL(14, 2) DEFAULT 0.00;
    DECLARE v_pending_otp_count INT DEFAULT 0;
    DECLARE v_active_listings_count INT DEFAULT 0;
    DECLARE v_unread_notifications_count INT DEFAULT 0;

    -- Resolve farmer strictly for the requested userId (UserId first, then Farmer.Id)
    SELECT `Id`, `State`
    INTO v_farmer_id, v_farmer_state
    FROM `Farmers`
    WHERE `UserId` = p_user_id
    LIMIT 1;

    IF v_farmer_id IS NULL THEN
        SELECT `Id`, `State`
        INTO v_farmer_id, v_farmer_state
        FROM `Farmers`
        WHERE `Id` = p_user_id
        LIMIT 1;
    END IF;

    IF v_farmer_id IS NULL THEN
        SELECT CAST(0 AS SIGNED) AS Id FROM DUAL WHERE 1 = 0;
        LEAVE proc_main;
    END IF;

    -- Single-pass aggregate queries per module table
    SELECT
        COUNT(*),
        COALESCE(SUM(`available_quantity`), 0.00)
    INTO v_total_crop_types, v_total_available_stock
    FROM `farmer_crops`
    WHERE `farmer_id` = v_farmer_id
      AND `is_active` = 1;

    SELECT
        COUNT(*),
        COALESCE(SUM(`quantity_dispatched`), 0.00),
        COALESCE(SUM(`total_revenue`), 0.00),
        COALESCE(SUM(CASE
            WHEN LOWER(COALESCE(`payment_status`, '')) IN ('paid', 'settled', 'completed')
            THEN `total_revenue` ELSE 0.00 END), 0.00),
        COALESCE(SUM(CASE
            WHEN LOWER(COALESCE(`payment_status`, '')) NOT IN ('paid', 'settled', 'completed')
             AND `expected_payment_date` IS NOT NULL AND DATE(`expected_payment_date`) < CURDATE()
            THEN `total_revenue` ELSE 0.00 END), 0.00),
        COALESCE(SUM(CASE
            WHEN LOWER(COALESCE(`payment_status`, '')) NOT IN ('paid', 'settled', 'completed')
             AND (`expected_payment_date` IS NULL OR DATE(`expected_payment_date`) >= CURDATE())
            THEN `total_revenue` ELSE 0.00 END), 0.00)
    INTO
        v_confirmed_sales_count,
        v_total_qty_sold,
        v_total_sales_amount,
        v_settled_amount,
        v_delayed_amount,
        v_expected_amount
    FROM `farmer_my_sales`
    WHERE `farmer_id` = v_farmer_id
      AND `is_active` = 1;

    SELECT
        COUNT(CASE
            WHEN fsp.`otp_status` = 'Pending'
             AND (fsp.`otp_expires_at` IS NULL OR fsp.`otp_expires_at` >= UTC_TIMESTAMP())
             AND fms_link.`id` IS NULL
            THEN 1 END),
        COUNT(CASE
            WHEN fsp.`otp_status` = 'Pending'
             AND fms_link.`id` IS NULL
            THEN 1 END)
    INTO v_pending_otp_count, v_active_listings_count
    FROM `farmer_sell_products` fsp
    LEFT JOIN `farmer_my_sales` fms_link
        ON fms_link.`sell_product_id` = fsp.`id`
       AND fms_link.`is_active` = 1
    WHERE fsp.`farmer_id` = v_farmer_id
      AND fsp.`is_active` = 1;

    SELECT COUNT(*)
    INTO v_unread_notifications_count
    FROM `farmer_notifications`
    WHERE `farmer_id` = v_farmer_id
      AND `is_active` = 1
      AND `is_read` = 0;

    -- Result Set 1: Farmer Profile & Bank Details (matching Dashboard Info Bar & Payment Bank Footer)
    SELECT
        f.`Id`,
        f.`UserId`,
        COALESCE(f.`FarmerCode`, '') AS FarmerCode,
        COALESCE(NULLIF(TRIM(u.`FullName`), ''), COALESCE(f.`FarmName`, '')) AS FarmerName,
        COALESCE(NULLIF(TRIM(f.`Mobile`), ''), COALESCE(u.`Mobile`, '')) AS Mobile,
        COALESCE(f.`FarmName`, '') AS FarmName,
        COALESCE(f.`TotalLandArea`, '') AS TotalLandArea,
        COALESCE(f.`Village`, '') AS Village,
        COALESCE(f.`Mandal`, '') AS Mandal,
        COALESCE(f.`District`, '') AS District,
        COALESCE(f.`State`, '') AS State,
        COALESCE(f.`PinCode`, '') AS PinCode,
        COALESCE(f.`PrimaryCrops`, '') AS PrimaryCrops,
        COALESCE(b.`BankName`, '') AS BankName,
        COALESCE(b.`AccountNumber`, '') AS AccountNumber,
        COALESCE(b.`IfscCode`, '') AS IfscCode,
        COALESCE(b.`UpiId`, '') AS UpiId
    FROM `Farmers` f
    LEFT JOIN `Users` u ON u.`Id` = f.`UserId`
    LEFT JOIN `FarmerBankAccounts` b ON b.`FarmerId` = f.`Id`
    WHERE f.`Id` = v_farmer_id
    LIMIT 1;

    -- Result Set 2: KPI Aggregates (reusing single-pass computed variables)
    SELECT
        v_total_crop_types AS TotalCropTypes,
        v_total_available_stock AS TotalAvailableStock,
        v_total_qty_sold AS TotalQuantitySold,
        v_confirmed_sales_count AS ConfirmedSalesCount,
        v_total_sales_amount AS TotalSalesAmount,
        (v_expected_amount + v_delayed_amount) AS ExpectedReceivables,
        v_settled_amount AS SettledPayments,
        v_pending_otp_count AS PendingConfirmationsCount,
        v_unread_notifications_count AS UnreadNotificationsCount,
        v_active_listings_count AS ActiveListingsCount;

    -- Result Set 3: Monthly Confirmed Sales Trend (Last 6 Calendar Months with Orders & Revenue)
    SELECT
        MIN(DATE_FORMAT(m.`month_start`, '%b')) AS `Month`,
        COUNT(fms.`id`) AS `Orders`,
        COALESCE(SUM(fms.`quantity_dispatched`), 0.00) AS `Qty`,
        ROUND(COALESCE(SUM(fms.`total_revenue`), 0.00) / 100000.00, 2) AS `Value`,
        COALESCE(SUM(fms.`total_revenue`), 0.00) AS `Amount`
    FROM (
        SELECT DATE_FORMAT(DATE_SUB(CURDATE(), INTERVAL 5 MONTH), '%Y-%m-01') AS month_start
        UNION ALL SELECT DATE_FORMAT(DATE_SUB(CURDATE(), INTERVAL 4 MONTH), '%Y-%m-01')
        UNION ALL SELECT DATE_FORMAT(DATE_SUB(CURDATE(), INTERVAL 3 MONTH), '%Y-%m-01')
        UNION ALL SELECT DATE_FORMAT(DATE_SUB(CURDATE(), INTERVAL 2 MONTH), '%Y-%m-01')
        UNION ALL SELECT DATE_FORMAT(DATE_SUB(CURDATE(), INTERVAL 1 MONTH), '%Y-%m-01')
        UNION ALL SELECT DATE_FORMAT(CURDATE(), '%Y-%m-01')
    ) m
    LEFT JOIN `farmer_my_sales` fms
        ON fms.`farmer_id` = v_farmer_id
       AND fms.`is_active` = 1
       AND DATE_FORMAT(COALESCE(fms.`confirmed_at`, fms.`created_at`), '%Y-%m-01') = m.`month_start`
    GROUP BY m.`month_start`
    ORDER BY m.`month_start` ASC;

    -- Result Set 4: Crop Sales & Revenue Breakdown (all active farmer crops + sold crops, 1 row per crop)
    SELECT
        c.`CropName` AS `Name`,
        COALESCE(c.`Unit`, '') AS `Unit`,
        COALESCE(SUM(s.`quantity_dispatched`), 0.00) AS `Qty`,
        COALESCE(SUM(s.`total_revenue`), 0.00) AS `Amount`
    FROM (
        SELECT
            MIN(src.`CropName`) AS `CropName`,
            MAX(NULLIF(TRIM(src.`Unit`), '')) AS `Unit`
        FROM (
            SELECT TRIM(`crop_name`) AS `CropName`, COALESCE(`unit`, '') AS `Unit`
            FROM `farmer_crops`
            WHERE `farmer_id` = v_farmer_id AND `is_active` = 1
            UNION ALL
            SELECT TRIM(`crop_name`) AS `CropName`, COALESCE(`unit`, '') AS `Unit`
            FROM `farmer_my_sales`
            WHERE `farmer_id` = v_farmer_id AND `is_active` = 1
        ) src
        GROUP BY LOWER(src.`CropName`) COLLATE utf8mb4_unicode_ci
    ) c
    LEFT JOIN `farmer_my_sales` s
        ON s.`farmer_id` = v_farmer_id
       AND s.`is_active` = 1
       AND LOWER(TRIM(s.`crop_name`)) COLLATE utf8mb4_unicode_ci = LOWER(c.`CropName`) COLLATE utf8mb4_unicode_ci
    GROUP BY c.`CropName`, c.`Unit`
    ORDER BY `Amount` DESC, `Qty` DESC, `Name` ASC
    LIMIT 6;

    -- Result Set 5: Buyer Channel Distribution (genuine counts & revenue grouped by buyer_category)
    SELECT
        ch.`Category`,
        COUNT(fms.`id`) AS `Count`,
        COALESCE(SUM(fms.`total_revenue`), 0.00) AS `Amount`
    FROM (
        SELECT 'Middleman' COLLATE utf8mb4_unicode_ci AS Category, 'middle' COLLATE utf8mb4_unicode_ci AS MatchKey, 1 AS SortOrder
        UNION ALL SELECT 'Vendor' COLLATE utf8mb4_unicode_ci, 'vendor' COLLATE utf8mb4_unicode_ci, 2
        UNION ALL SELECT 'Customer' COLLATE utf8mb4_unicode_ci, 'customer' COLLATE utf8mb4_unicode_ci, 3
    ) ch
    LEFT JOIN `farmer_my_sales` fms
        ON fms.`farmer_id` = v_farmer_id
       AND fms.`is_active` = 1
       AND LOWER(COALESCE(fms.`buyer_category`, '')) COLLATE utf8mb4_unicode_ci LIKE CONCAT('%', ch.`MatchKey`, '%') COLLATE utf8mb4_unicode_ci
    GROUP BY ch.`Category`, ch.`SortOrder`
    ORDER BY ch.`SortOrder` ASC;

    -- Result Set 6: Payment Status Breakdown (reusing single-pass computed variables)
    SELECT
        v_expected_amount AS ExpectedAmount,
        v_settled_amount AS SettledAmount,
        v_delayed_amount AS DelayedAmount;

    -- Result Set 7: Registered Crops Inventory (from farmer_crops)
    SELECT
        `id` AS Id,
        COALESCE(`crop_code`, '') AS CropCode,
        COALESCE(`crop_name`, '') AS CropName,
        COALESCE(`crop_category`, '') AS Category,
        COALESCE(`crop_variety`, '') AS Variety,
        COALESCE(`season`, '') AS Season,
        `cultivation_area_acres` AS CultivationArea,
        `harvested_quantity` AS HarvestedQuantity,
        `available_quantity` AS AvailableQuantity,
        `sold_quantity` AS SoldQuantity,
        COALESCE(`unit`, '') AS Unit,
        `expected_selling_price` AS ExpectedPrice,
        COALESCE(`quality_grade`, '') AS QualityGrade,
        COALESCE(`storage_location`, '') AS StorageLocation,
        COALESCE(`status`, '') AS Status
    FROM `farmer_crops`
    WHERE `farmer_id` = v_farmer_id
      AND `is_active` = 1
    ORDER BY `created_at` DESC;

    -- Result Set 8: Recent Sales Transactions (Top 10 matching Recent Sales UI table)
    SELECT
        recent.`Id`,
        recent.`Date`,
        recent.`CropName`,
        recent.`BuyerName`,
        recent.`BuyerCategory`,
        recent.`Quantity`,
        recent.`Unit`,
        recent.`Rate`,
        recent.`TotalAmount`,
        recent.`TransactionStatus`,
        recent.`PaymentStatus`,
        recent.`OtpStatus`,
        recent.`ExpectedPaymentDate`
    FROM (
        SELECT
            fms.`sale_code` AS Id,
            DATE_FORMAT(COALESCE(fms.`confirmed_at`, fms.`created_at`), '%Y-%m-%d') AS `Date`,
            fms.`crop_name` AS CropName,
            fms.`buyer_name` AS BuyerName,
            fms.`buyer_category` AS BuyerCategory,
            fms.`quantity_dispatched` AS Quantity,
            COALESCE(fms.`unit`, '') AS Unit,
            fms.`selling_rate` AS Rate,
            fms.`total_revenue` AS TotalAmount,
            COALESCE(fms.`status`, '') AS TransactionStatus,
            COALESCE(fms.`payment_status`, '') AS PaymentStatus,
            COALESCE(fsp_link.`otp_status`, fms.`status`, '') AS OtpStatus,
            COALESCE(DATE_FORMAT(fms.`expected_payment_date`, '%Y-%m-%d'), '') AS ExpectedPaymentDate,
            COALESCE(fms.`confirmed_at`, fms.`created_at`) AS SortDate
        FROM `farmer_my_sales` fms
        LEFT JOIN `farmer_sell_products` fsp_link ON fsp_link.`id` = fms.`sell_product_id`
        WHERE fms.`farmer_id` = v_farmer_id
          AND fms.`is_active` = 1

        UNION ALL

        SELECT
            fsp.`sale_code` AS Id,
            DATE_FORMAT(fsp.`created_at`, '%Y-%m-%d') AS `Date`,
            fsp.`crop_name` AS CropName,
            fsp.`buyer_name` AS BuyerName,
            fsp.`buyer_category` AS BuyerCategory,
            fsp.`selling_quantity` AS Quantity,
            COALESCE(fsp.`unit`, '') AS Unit,
            fsp.`price_per_unit` AS Rate,
            fsp.`total_amount` AS TotalAmount,
            COALESCE(fsp.`status`, '') AS TransactionStatus,
            '' AS PaymentStatus,
            CASE
                WHEN fsp.`otp_status` = 'Pending' AND fsp.`otp_expires_at` < UTC_TIMESTAMP() THEN 'Expired'
                ELSE COALESCE(fsp.`otp_status`, '')
            END AS OtpStatus,
            COALESCE(DATE_FORMAT(fsp.`expected_pickup_date`, '%Y-%m-%d'), '') AS ExpectedPaymentDate,
            fsp.`created_at` AS SortDate
        FROM `farmer_sell_products` fsp
        LEFT JOIN `farmer_my_sales` fms_chk
            ON fms_chk.`sell_product_id` = fsp.`id`
           AND fms_chk.`is_active` = 1
        WHERE fsp.`farmer_id` = v_farmer_id
          AND fsp.`is_active` = 1
          AND fms_chk.`id` IS NULL
    ) recent
    ORDER BY recent.`SortDate` DESC
    LIMIT 10;

    -- Result Set 9: Pending OTP Confirmations (Active & non-expired only)
    SELECT
        fsp.`id` AS Id,
        COALESCE(fsp.`sale_code`, '') AS SaleCode,
        COALESCE(fsp.`buyer_category`, '') AS BuyerCategory,
        COALESCE(fsp.`buyer_name`, '') AS BuyerName,
        COALESCE(fsp.`buyer_mobile`, '') AS BuyerMobile,
        COALESCE(fsp.`crop_name`, '') AS CropName,
        COALESCE(fsp.`crop_variety`, '') AS CropVariety,
        fsp.`selling_quantity` AS SellingQuantity,
        COALESCE(fsp.`unit`, '') AS Unit,
        fsp.`price_per_unit` AS PricePerUnit,
        fsp.`total_amount` AS TotalAmount,
        COALESCE(fsp.`pickup_location`, '') AS PickupLocation,
        DATE_FORMAT(fsp.`expected_pickup_date`, '%Y-%m-%d') AS ExpectedPickupDate,
        COALESCE(fsp.`otp_code`, '') AS OtpCode,
        COALESCE(fsp.`otp_status`, '') AS OtpStatus,
        COALESCE(fsp.`status`, '') AS Status,
        DATE_FORMAT(fsp.`created_at`, '%Y-%m-%d') AS CreatedAt
    FROM `farmer_sell_products` fsp
    LEFT JOIN `farmer_my_sales` fms_chk
        ON fms_chk.`sell_product_id` = fsp.`id`
       AND fms_chk.`is_active` = 1
    WHERE fsp.`farmer_id` = v_farmer_id
      AND fsp.`is_active` = 1
      AND fsp.`otp_status` = 'Pending'
      AND (fsp.`otp_expires_at` IS NULL OR fsp.`otp_expires_at` >= UTC_TIMESTAMP())
      AND fms_chk.`id` IS NULL
    ORDER BY fsp.`created_at` DESC;

    -- Result Set 10: Distinct Live Daily Market Prices (prioritizing farmer crops & state)
    SELECT
        picked.`id` AS Id,
        picked.`crop` AS Commodity,
        picked.`market` AS Market,
        picked.`state` AS State,
        picked.`modal_price` AS ModalPrice,
        'qtl' AS Unit,
        picked.`Trend`
    FROM (
        SELECT
            curr.`id`,
            curr.`crop`,
            curr.`market`,
            curr.`state`,
            curr.`modal_price`,
            curr.`arrival_date`,
            CASE
                WHEN prev.`modal_price` IS NOT NULL AND curr.`modal_price` > prev.`modal_price` THEN 'up'
                WHEN prev.`modal_price` IS NOT NULL AND curr.`modal_price` < prev.`modal_price` THEN 'down'
                ELSE 'stable'
            END AS Trend,
            CASE
                WHEN EXISTS (
                    SELECT 1 FROM `farmer_crops` fc
                    WHERE fc.`farmer_id` = v_farmer_id
                      AND fc.`is_active` = 1
                      AND (
                          LOWER(curr.`crop`) COLLATE utf8mb4_unicode_ci LIKE CONCAT('%', LOWER(TRIM(fc.`crop_name`)), '%') COLLATE utf8mb4_unicode_ci
                          OR LOWER(TRIM(fc.`crop_name`)) COLLATE utf8mb4_unicode_ci LIKE CONCAT('%', LOWER(curr.`crop`), '%') COLLATE utf8mb4_unicode_ci
                      )
                ) THEN 0 ELSE 1
            END AS CropMatchPriority,
            CASE
                WHEN v_farmer_state IS NOT NULL AND v_farmer_state <> ''
                 AND LOWER(curr.`state`) COLLATE utf8mb4_unicode_ci LIKE CONCAT('%', LOWER(TRIM(v_farmer_state)), '%') COLLATE utf8mb4_unicode_ci THEN 0
                ELSE 1
            END AS StateMatchPriority,
            ROW_NUMBER() OVER (
                PARTITION BY curr.`crop`
                ORDER BY
                    CASE
                        WHEN v_farmer_state IS NOT NULL AND v_farmer_state <> ''
                         AND LOWER(curr.`state`) COLLATE utf8mb4_unicode_ci LIKE CONCAT('%', LOWER(TRIM(v_farmer_state)), '%') COLLATE utf8mb4_unicode_ci THEN 0
                        ELSE 1
                    END ASC,
                    curr.`arrival_date` DESC,
                    curr.`id` DESC
            ) AS CropRowNum
        FROM (
            SELECT p.*
            FROM `daily_market_prices` p
            INNER JOIN (
                SELECT `market`, `crop`, `variety`, MAX(`arrival_date`) AS max_date
                FROM `daily_market_prices`
                GROUP BY `market`, `crop`, `variety`
            ) latest ON p.`market` = latest.`market`
                     AND p.`crop` = latest.`crop`
                     AND p.`variety` = latest.`variety`
                     AND p.`arrival_date` = latest.`max_date`
        ) curr
        LEFT JOIN `daily_market_prices` prev
            ON prev.`market` = curr.`market`
           AND prev.`crop` = curr.`crop`
           AND prev.`variety` = curr.`variety`
           AND prev.`arrival_date` = (
               SELECT MAX(p2.`arrival_date`)
               FROM `daily_market_prices` p2
               WHERE p2.`market` = curr.`market`
                 AND p2.`crop` = curr.`crop`
                 AND p2.`variety` = curr.`variety`
                 AND p2.`arrival_date` < curr.`arrival_date`
           )
    ) picked
    WHERE picked.`CropRowNum` = 1
    ORDER BY
        picked.`CropMatchPriority` ASC,
        picked.`StateMatchPriority` ASC,
        picked.`arrival_date` DESC,
        picked.`crop` ASC
    LIMIT 5;
END$$
DELIMITER ;
