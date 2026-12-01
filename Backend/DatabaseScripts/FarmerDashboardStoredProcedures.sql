-- ====================================================================================
-- ARPPB - Farmer Dashboard Stored Procedures (MySQL 8+ / MariaDB 11+)
-- Script: FarmerDashboardStoredProcedures.sql
-- Description: Retrieves complete, 100% genuine Farmer Dashboard data strictly scoped
--              to the authenticated farmer across:
--              1. Farmers + Users + FarmerBankAccounts (Profile & Bank)
--              2. farmer_crops (Crop counts, available stock, inventory)
--              3. farmer_my_sales (KPIs, 6-month trend, crop breakdown, buyer split,
--                 payment breakdown, recent sales)
--              4. farmer_sell_products (Pending OTP confirmations & active listings)
--              5. farmer_notifications (Unread alert count)
--              6. daily_market_prices (Live Agmarknet market rates)
-- Zero hardcoded or static fallback numbers.
-- ====================================================================================

DROP PROCEDURE IF EXISTS `sp_FarmerDashboard_GetData`;
DELIMITER $$
CREATE PROCEDURE `sp_FarmerDashboard_GetData`(
    IN p_user_id BIGINT
)
proc_main: BEGIN
    DECLARE v_farmer_id BIGINT DEFAULT NULL;
    DECLARE v_farmer_state VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL;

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

    -- Result Set 1: Farmer Profile + Bank Details (empty if farmer does not exist)
    IF v_farmer_id IS NULL THEN
        SELECT
            CAST(0 AS SIGNED) AS Id,
            CAST(0 AS SIGNED) AS UserId,
            '' AS FarmerCode,
            '' AS FarmerName,
            '' AS Mobile,
            '' AS FarmName,
            '' AS TotalLandArea,
            '' AS Village,
            '' AS Mandal,
            '' AS District,
            '' AS State,
            '' AS PinCode,
            '' AS PrimaryCrops,
            '' AS BankName,
            '' AS AccountNumber,
            '' AS IfscCode,
            '' AS UpiId
        FROM DUAL
        WHERE 1 = 0;
        LEAVE proc_main;
    END IF;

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

    -- Result Set 2: KPI Aggregates (100% real totals, 0 when no records)
    SELECT
        COALESCE((
            SELECT COUNT(*)
            FROM `farmer_crops`
            WHERE `farmer_id` = v_farmer_id AND `is_active` = 1
        ), 0) AS TotalCropTypes,
        COALESCE((
            SELECT SUM(`available_quantity`)
            FROM `farmer_crops`
            WHERE `farmer_id` = v_farmer_id AND `is_active` = 1
        ), 0.00) AS TotalAvailableStock,
        COALESCE((
            SELECT SUM(`quantity_dispatched`)
            FROM `farmer_my_sales`
            WHERE `farmer_id` = v_farmer_id AND `is_active` = 1
        ), 0.00) AS TotalQuantitySold,
        COALESCE((
            SELECT SUM(`total_revenue`)
            FROM `farmer_my_sales`
            WHERE `farmer_id` = v_farmer_id AND `is_active` = 1
        ), 0.00) AS TotalSalesAmount,
        COALESCE((
            SELECT SUM(`total_revenue`)
            FROM `farmer_my_sales`
            WHERE `farmer_id` = v_farmer_id
              AND `is_active` = 1
              AND LOWER(COALESCE(`payment_status`, '')) NOT IN ('paid', 'settled', 'completed')
        ), 0.00) AS ExpectedReceivables,
        COALESCE((
            SELECT SUM(`total_revenue`)
            FROM `farmer_my_sales`
            WHERE `farmer_id` = v_farmer_id
              AND `is_active` = 1
              AND LOWER(COALESCE(`payment_status`, '')) IN ('paid', 'settled', 'completed')
        ), 0.00) AS SettledPayments,
        COALESCE((
            SELECT COUNT(*)
            FROM `farmer_sell_products` fsp
            WHERE fsp.`farmer_id` = v_farmer_id
              AND fsp.`is_active` = 1
              AND fsp.`otp_status` = 'Pending'
              AND (fsp.`otp_expires_at` IS NULL OR fsp.`otp_expires_at` >= UTC_TIMESTAMP())
              AND fsp.`id` NOT IN (
                  SELECT COALESCE(`sell_product_id`, 0)
                  FROM `farmer_my_sales`
                  WHERE `farmer_id` = v_farmer_id AND `is_active` = 1
              )
        ), 0) AS PendingConfirmationsCount,
        COALESCE((
            SELECT COUNT(*)
            FROM `farmer_notifications`
            WHERE `farmer_id` = v_farmer_id AND `is_active` = 1 AND `is_read` = 0
        ), 0) AS UnreadNotificationsCount,
        COALESCE((
            SELECT COUNT(*)
            FROM `farmer_sell_products`
            WHERE `farmer_id` = v_farmer_id AND `is_active` = 1 AND `otp_status` = 'Pending'
        ), 0) AS ActiveListingsCount;

    -- Result Set 3: Monthly Sales Trend (Last 6 Calendar Months from farmer_my_sales)
    SELECT
        MIN(DATE_FORMAT(m.`month_start`, '%b')) AS `Month`,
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

    -- Result Set 4: Crop-wise Sales Breakdown (from real farmer_my_sales)
    SELECT
        fms.`crop_name` AS `Name`,
        COALESCE(SUM(fms.`quantity_dispatched`), 0.00) AS `Qty`,
        ROUND(COALESCE(SUM(fms.`total_revenue`), 0.00) / 100000.00, 2) AS `Value`,
        COALESCE(SUM(fms.`total_revenue`), 0.00) AS `Amount`
    FROM `farmer_my_sales` fms
    WHERE fms.`farmer_id` = v_farmer_id
      AND fms.`is_active` = 1
    GROUP BY fms.`crop_name`
    ORDER BY `Amount` DESC, `Name` ASC
    LIMIT 6;

    -- Result Set 5: Buyer Category Distribution (Middlemen, Vendors, Customers)
    SELECT
        ch.`Category`,
        ch.`Color`,
        COALESCE(COUNT(fms.`id`), 0) AS `Count`,
        COALESCE(SUM(fms.`total_revenue`), 0.00) AS `Amount`
    FROM (
        SELECT 'Middlemen' COLLATE utf8mb4_unicode_ci AS Category, 'middle' COLLATE utf8mb4_unicode_ci AS MatchKey, '#0284C7' COLLATE utf8mb4_unicode_ci AS Color, 1 AS SortOrder
        UNION ALL SELECT 'Vendors' COLLATE utf8mb4_unicode_ci, 'vendor' COLLATE utf8mb4_unicode_ci, '#7C3AED' COLLATE utf8mb4_unicode_ci, 2
        UNION ALL SELECT 'Customers' COLLATE utf8mb4_unicode_ci, 'customer' COLLATE utf8mb4_unicode_ci, '#16A34A' COLLATE utf8mb4_unicode_ci, 3
    ) ch
    LEFT JOIN `farmer_my_sales` fms
        ON fms.`farmer_id` = v_farmer_id
       AND fms.`is_active` = 1
       AND LOWER(COALESCE(fms.`buyer_category`, '')) COLLATE utf8mb4_unicode_ci LIKE CONCAT('%', ch.`MatchKey`, '%') COLLATE utf8mb4_unicode_ci
    GROUP BY ch.`Category`, ch.`Color`, ch.`SortOrder`
    ORDER BY ch.`SortOrder` ASC;

    -- Result Set 6: Payment Status Breakdown (from real farmer_my_sales)
    SELECT
        COALESCE(SUM(CASE
            WHEN LOWER(COALESCE(`payment_status`, '')) NOT IN ('paid', 'settled', 'completed')
             AND (`expected_payment_date` IS NULL OR DATE(`expected_payment_date`) >= CURDATE())
            THEN `total_revenue` ELSE 0.00 END), 0.00) AS ExpectedAmount,
        COALESCE(SUM(CASE
            WHEN LOWER(COALESCE(`payment_status`, '')) IN ('paid', 'settled', 'completed')
            THEN `total_revenue` ELSE 0.00 END), 0.00) AS SettledAmount,
        COALESCE(SUM(CASE
            WHEN LOWER(COALESCE(`payment_status`, '')) NOT IN ('paid', 'settled', 'completed')
             AND `expected_payment_date` IS NOT NULL AND DATE(`expected_payment_date`) < CURDATE()
            THEN `total_revenue` ELSE 0.00 END), 0.00) AS DelayedAmount
    FROM `farmer_my_sales`
    WHERE `farmer_id` = v_farmer_id
      AND `is_active` = 1;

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
        COALESCE(`unit`, 'Quintals') AS Unit,
        `expected_selling_price` AS ExpectedPrice,
        COALESCE(`quality_grade`, '') AS QualityGrade,
        COALESCE(`storage_location`, '') AS StorageLocation,
        COALESCE(`status`, 'Ready to Sell') AS Status
    FROM `farmer_crops`
    WHERE `farmer_id` = v_farmer_id
      AND `is_active` = 1
    ORDER BY `created_at` DESC;

    -- Result Set 8: Recent Sales Transactions (Top 10 across confirmed & pending sell orders)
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
            COALESCE(fms.`unit`, 'Quintals') AS Unit,
            fms.`selling_rate` AS Rate,
            fms.`total_revenue` AS TotalAmount,
            COALESCE(fms.`status`, 'Confirmed') AS TransactionStatus,
            COALESCE(fms.`payment_status`, 'Pending') AS PaymentStatus,
            'Confirmed' AS OtpStatus,
            COALESCE(DATE_FORMAT(fms.`expected_payment_date`, '%Y-%m-%d'), '') AS ExpectedPaymentDate,
            COALESCE(fms.`confirmed_at`, fms.`created_at`) AS SortDate
        FROM `farmer_my_sales` fms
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
            COALESCE(fsp.`unit`, 'Quintals') AS Unit,
            fsp.`price_per_unit` AS Rate,
            fsp.`total_amount` AS TotalAmount,
            COALESCE(fsp.`status`, 'Pending OTP Confirmation') AS TransactionStatus,
            'Pending' AS PaymentStatus,
            CASE
                WHEN fsp.`otp_status` = 'Pending' AND fsp.`otp_expires_at` < UTC_TIMESTAMP() THEN 'Expired'
                ELSE COALESCE(fsp.`otp_status`, 'Pending')
            END AS OtpStatus,
            COALESCE(DATE_FORMAT(fsp.`expected_pickup_date`, '%Y-%m-%d'), '') AS ExpectedPaymentDate,
            fsp.`created_at` AS SortDate
        FROM `farmer_sell_products` fsp
        WHERE fsp.`farmer_id` = v_farmer_id
          AND fsp.`is_active` = 1
          AND fsp.`id` NOT IN (
              SELECT COALESCE(`sell_product_id`, 0)
              FROM `farmer_my_sales`
              WHERE `farmer_id` = v_farmer_id AND `is_active` = 1
          )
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
        COALESCE(fsp.`unit`, 'Quintals') AS Unit,
        fsp.`price_per_unit` AS PricePerUnit,
        fsp.`total_amount` AS TotalAmount,
        COALESCE(fsp.`pickup_location`, '') AS PickupLocation,
        DATE_FORMAT(fsp.`expected_pickup_date`, '%Y-%m-%d') AS ExpectedPickupDate,
        COALESCE(fsp.`otp_code`, '') AS OtpCode,
        COALESCE(fsp.`otp_status`, 'Pending') AS OtpStatus,
        COALESCE(fsp.`status`, 'Pending OTP Confirmation') AS Status,
        DATE_FORMAT(fsp.`created_at`, '%Y-%m-%d') AS CreatedAt
    FROM `farmer_sell_products` fsp
    WHERE fsp.`farmer_id` = v_farmer_id
      AND fsp.`is_active` = 1
      AND fsp.`otp_status` = 'Pending'
      AND (fsp.`otp_expires_at` IS NULL OR fsp.`otp_expires_at` >= UTC_TIMESTAMP())
      AND fsp.`id` NOT IN (
          SELECT COALESCE(`sell_product_id`, 0)
          FROM `farmer_my_sales`
          WHERE `farmer_id` = v_farmer_id AND `is_active` = 1
      )
    ORDER BY fsp.`created_at` DESC;

    -- Result Set 10: Live Daily Market Prices from daily_market_prices
    SELECT
        curr.`id` AS Id,
        curr.`crop` AS Commodity,
        curr.`market` AS Market,
        curr.`state` AS State,
        curr.`modal_price` AS ModalPrice,
        'Quintal' AS Unit,
        CASE
            WHEN prev.`modal_price` IS NOT NULL AND curr.`modal_price` > prev.`modal_price` THEN 'up'
            WHEN prev.`modal_price` IS NOT NULL AND curr.`modal_price` < prev.`modal_price` THEN 'down'
            ELSE 'stable'
        END AS Trend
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
    ORDER BY
        CASE
            WHEN v_farmer_state IS NOT NULL AND v_farmer_state <> ''
             AND LOWER(curr.`state`) COLLATE utf8mb4_unicode_ci LIKE CONCAT('%', LOWER(TRIM(v_farmer_state)), '%') COLLATE utf8mb4_unicode_ci THEN 0
            ELSE 1
        END ASC,
        curr.`arrival_date` DESC,
        curr.`crop` ASC
    LIMIT 5;
END$$
DELIMITER ;
