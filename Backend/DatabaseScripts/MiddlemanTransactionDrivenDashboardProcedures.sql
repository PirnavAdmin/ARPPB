-- Dashboard reporting uses only the authenticated middleman's recorded data.
-- Run this script after all other Middleman database scripts so these
-- transaction-driven reporting procedures are the active definitions.

DROP PROCEDURE IF EXISTS `sp_MiddlemanGetDashboardUserCounts`;
DELIMITER $$
CREATE PROCEDURE `sp_MiddlemanGetDashboardUserCounts`()
BEGIN
    SELECT
        COUNT(*) AS TotalMiddlemen,
        COALESCE(SUM(CASE WHEN `IsActive` = 1 THEN 1 ELSE 0 END), 0) AS ActiveMiddlemen,
        COUNT(*) - COALESCE(SUM(CASE WHEN `IsActive` = 1 THEN 1 ELSE 0 END), 0) AS InactiveMiddlemen
    FROM `Users`
    WHERE `Role` = 2 OR LOWER(CAST(`Role` AS CHAR) COLLATE utf8mb4_unicode_ci) = 'middleman';
END$$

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
        COALESCE(mp.`District`, '') AS District,
        COALESCE(mp.`State`, '') AS State
    FROM `Users` u
    LEFT JOIN `MiddlemanProfiles` mp ON mp.`UserId` = u.`Id`
    WHERE u.`Id` = p_middleman_id;
END$$

DROP PROCEDURE IF EXISTS `sp_MiddlemanGetDashboardMetrics`$$
CREATE PROCEDURE `sp_MiddlemanGetDashboardMetrics`(IN p_middleman_id BIGINT)
BEGIN
    DECLARE v_total_farmers INT DEFAULT 0;
    DECLARE v_total_vendors INT DEFAULT 0;
    DECLARE v_total_customers INT DEFAULT 0;
    DECLARE v_total_purchases_count INT DEFAULT 0;
    DECLARE v_total_sales_count INT DEFAULT 0;
    DECLARE v_available_inventory DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_total_purchase_value DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_total_sales_value DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_total_cogs DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_expected_receivables DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_expected_payables DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_amount_received DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_amount_paid DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_pending_confirmations INT DEFAULT 0;
    DECLARE v_unread_notifications INT DEFAULT 0;

    SELECT COUNT(*) INTO v_total_farmers
    FROM `middleman_farmers`
    WHERE `middleman_id` = p_middleman_id;

    SELECT COUNT(*) INTO v_total_vendors
    FROM `middleman_vendors`
    WHERE `middleman_id` = p_middleman_id;

    SELECT COUNT(*) INTO v_total_customers
    FROM `middleman_customers`
    WHERE `middleman_id` = p_middleman_id;

    SELECT COUNT(*), COALESCE(SUM(`total_amount`), 0.00)
    INTO v_total_purchases_count, v_total_purchase_value
    FROM `middleman_purchases`
    WHERE `middleman_id` = p_middleman_id
      AND (LOWER(`otp_status`) IN ('verified', 'confirmed')
           OR LOWER(`status`) IN ('completed', 'confirmed'));

    SELECT COUNT(*), COALESCE(SUM(`total_amount`), 0.00), COALESCE(SUM(`cogs`), 0.00)
    INTO v_total_sales_count, v_total_sales_value, v_total_cogs
    FROM `middleman_vendor_sales`
    WHERE `middleman_id` = p_middleman_id
      AND (LOWER(`otp_status`) IN ('verified', 'confirmed')
           OR LOWER(`status`) IN ('completed', 'confirmed'));

    SELECT
        v_total_sales_count + COUNT(*),
        v_total_sales_value + COALESCE(SUM(`total_amount`), 0.00),
        v_total_cogs + COALESCE(SUM(`cogs`), 0.00)
    INTO v_total_sales_count, v_total_sales_value, v_total_cogs
    FROM `middleman_sales`
    WHERE `middleman_id` = p_middleman_id
      AND (LOWER(`otp_status`) IN ('verified', 'confirmed')
           OR LOWER(`status`) IN ('completed', 'confirmed'));

    SELECT COALESCE(SUM(`available_quantity`), 0.00)
    INTO v_available_inventory
    FROM `middleman_inventory`
    WHERE `middleman_id` = p_middleman_id;

    SELECT
        COALESCE(SUM(CASE WHEN LOWER(`party_category`) IN ('vendor', 'customer')
            THEN `outstanding_amount` ELSE 0.00 END), 0.00),
        COALESCE(SUM(CASE WHEN LOWER(`party_category`) = 'farmer'
            THEN `outstanding_amount` ELSE 0.00 END), 0.00),
        COALESCE(SUM(CASE WHEN LOWER(`party_category`) IN ('vendor', 'customer')
            THEN `settled_amount` ELSE 0.00 END), 0.00),
        COALESCE(SUM(CASE WHEN LOWER(`party_category`) = 'farmer'
            THEN `settled_amount` ELSE 0.00 END), 0.00)
    INTO v_expected_receivables, v_expected_payables, v_amount_received, v_amount_paid
    FROM `middleman_ledger`
    WHERE `middleman_id` = p_middleman_id;

    SELECT COUNT(*) INTO v_pending_confirmations
    FROM `middleman_confirmations`
    WHERE `middleman_id` = p_middleman_id
      AND LOWER(`otp_status`) = 'pending';

    SELECT COUNT(*) INTO v_unread_notifications
    FROM `MiddlemanNotifications`
    WHERE `UserId` = p_middleman_id
      AND `IsRead` = 0;

    SELECT
        v_total_farmers AS TotalFarmers,
        v_total_vendors AS TotalVendors,
        v_total_customers AS TotalCustomers,
        v_total_purchases_count AS TotalPurchasesCount,
        v_total_sales_count AS TotalSalesCount,
        v_available_inventory AS AvailableInventory,
        v_available_inventory AS AvailableInventoryUnits,
        v_available_inventory AS TotalAvailableInventory,
        v_available_inventory AS TotalStockQuantity,
        v_total_purchase_value AS TotalPurchaseValue,
        v_total_sales_value AS TotalSalesValue,
        v_expected_receivables AS ExpectedReceivables,
        v_expected_payables AS ExpectedPayables,
        v_amount_received AS AmountReceived,
        v_amount_paid AS AmountPaid,
        v_total_cogs AS TotalCogs,
        v_total_sales_value - v_total_cogs AS GrossProfit,
        CASE WHEN v_total_sales_value > 0
            THEN ROUND((v_total_sales_value - v_total_cogs) / v_total_sales_value * 100, 1)
            ELSE 0.00
        END AS MarginPercentage,
        v_expected_receivables - v_expected_payables AS NetOutstanding,
        v_pending_confirmations AS PendingConfirmationsCount,
        v_unread_notifications AS UnreadNotificationsCount,
        v_total_farmers AS ActiveFarmersCount,
        v_total_vendors AS ActiveVendorsCount,
        v_total_customers AS ActiveCustomersCount;
END$$

DROP PROCEDURE IF EXISTS `sp_MiddlemanGetPurchaseVsSalesComparison`$$
CREATE PROCEDURE `sp_MiddlemanGetPurchaseVsSalesComparison`(IN p_middleman_id BIGINT)
BEGIN
    SELECT
        DATE_FORMAT(t.TransactionDate, '%b') AS Month,
        DATE_FORMAT(t.TransactionDate, '%Y-%m') AS MonthKey,
        DATE_FORMAT(t.TransactionDate, '%b %Y') AS MonthLabel,
        SUM(CASE WHEN t.TransactionType = 'Farmer Purchase' THEN t.Amount ELSE 0.00 END) AS Purchases,
        SUM(CASE WHEN t.TransactionType = 'Farmer Purchase' THEN t.Amount ELSE 0.00 END) AS FarmerPurchases,
        SUM(CASE WHEN t.TransactionType = 'Vendor Sale' THEN t.Amount ELSE 0.00 END) AS VendorSales,
        SUM(CASE WHEN t.TransactionType = 'Customer Sale' THEN t.Amount ELSE 0.00 END) AS CustomerSales,
        SUM(CASE WHEN t.TransactionType IN ('Vendor Sale', 'Customer Sale') THEN t.Amount ELSE 0.00 END) AS TotalSales,
        COUNT(*) AS TransactionCount
    FROM (
        SELECT `purchase_date` AS TransactionDate, 'Farmer Purchase' AS TransactionType, `total_amount` AS Amount
        FROM `middleman_purchases`
        WHERE `middleman_id` = p_middleman_id
          AND (LOWER(`otp_status`) IN ('verified', 'confirmed')
               OR LOWER(`status`) IN ('completed', 'confirmed'))
        UNION ALL
        SELECT `sales_date`, 'Vendor Sale', `total_amount`
        FROM `middleman_vendor_sales`
        WHERE `middleman_id` = p_middleman_id
          AND (LOWER(`otp_status`) IN ('verified', 'confirmed')
               OR LOWER(`status`) IN ('completed', 'confirmed'))
        UNION ALL
        SELECT `sale_date`, 'Customer Sale', `total_amount`
        FROM `middleman_sales`
        WHERE `middleman_id` = p_middleman_id
          AND (LOWER(`otp_status`) IN ('verified', 'confirmed')
               OR LOWER(`status`) IN ('completed', 'confirmed'))
    ) t
    GROUP BY DATE_FORMAT(t.TransactionDate, '%Y-%m'), DATE_FORMAT(t.TransactionDate, '%b %Y')
    ORDER BY DATE_FORMAT(t.TransactionDate, '%Y-%m') DESC
    LIMIT 6;
END$$

DROP PROCEDURE IF EXISTS `sp_MiddlemanGetCropwiseInventory`$$
CREATE PROCEDURE `sp_MiddlemanGetCropwiseInventory`(IN p_middleman_id BIGINT)
BEGIN
    SELECT
        MIN(`id`) AS Id,
        MIN(`stock_code`) AS StockId,
        `crop_name` AS CropName,
        MIN(`crop_variety`) AS Variety,
        MIN(`unit`) AS Unit,
        SUM(`available_quantity`) AS AvailableStock,
        SUM(`available_quantity`) AS AvailableQuantity,
        SUM(`purchased_quantity`) AS PurchasedQuantity,
        SUM(`sold_quantity`) AS SoldQuantity,
        SUM(`available_quantity`) AS StockQuantity,
        ROUND(AVG(`average_cost`), 2) AS AverageCost,
        ROUND(AVG(`average_cost`) / 100, 2) AS PricePerKg,
        MIN(`quality_grade`) AS Quality,
        IF(SUM(`available_quantity`) > 20, 'In Stock', 'Low Stock') AS Status,
        CASE LOWER(`crop_name`)
            WHEN 'chilli' THEN '#EF4444'
            WHEN 'paddy' THEN '#0F766E'
            WHEN 'maize' THEN '#EAB308'
            WHEN 'cotton' THEN '#14B8A6'
            WHEN 'wheat' THEN '#F59E0B'
            WHEN 'groundnut' THEN '#84CC16'
            ELSE '#3B82F6'
        END AS Color,
        ROUND(SUM(`available_quantity` * `average_cost`), 2) AS TotalValue
    FROM `middleman_inventory`
    WHERE `middleman_id` = p_middleman_id
    GROUP BY `crop_name`
    ORDER BY TotalValue DESC;
END$$

DROP PROCEDURE IF EXISTS `sp_MiddlemanGetPendingConfirmations`$$
CREATE PROCEDURE `sp_MiddlemanGetPendingConfirmations`(IN p_middleman_id BIGINT)
BEGIN
    SELECT
        `id` AS Id,
        `confirmation_code` AS ConfirmationId,
        `confirmation_code` AS ConfirmationCode,
        `transaction_id` AS TransactionId,
        `transaction_id` AS TransactionReference,
        `transaction_type` AS TransactionType,
        `party_type` AS PartyType,
        `party_id` AS PartyId,
        `party_name` AS PartyName,
        COALESCE(`party_mobile`, '') AS PartyMobile,
        `crop` AS Crop,
        `crop` AS CropName,
        `crop` AS ProductName,
        `variety` AS Variety,
        `quantity` AS Quantity,
        `unit` AS Unit,
        `price_per_unit` AS PricePerUnit,
        `price_per_unit` AS Rate,
        `transaction_amount` AS TransactionAmount,
        `transaction_amount` AS Amount,
        `otp_status` AS OtpStatus,
        'Pending OTP' AS OrderStatus,
        'Pending OTP' AS Status,
        DATE_FORMAT(`request_date`, '%d %b %Y') AS RequestDate,
        `request_date` AS TransactionDate,
        DATE_FORMAT(COALESCE(`expiry_date`, DATE_ADD(`request_date`, INTERVAL 7 DAY)), '%d %b %Y') AS ExpectedPaymentDate,
        COALESCE(`notes`, 'Awaiting OTP verification') AS Notes
    FROM `middleman_confirmations`
    WHERE `middleman_id` = p_middleman_id
      AND LOWER(`otp_status`) = 'pending'
    ORDER BY `request_date` DESC, `id` DESC
    LIMIT 10;
END$$

DROP PROCEDURE IF EXISTS `sp_MiddlemanGetRecentTransactions`$$
CREATE PROCEDURE `sp_MiddlemanGetRecentTransactions`(
    IN p_middleman_id BIGINT,
    IN p_limit INT
)
BEGIN
    DECLARE v_limit INT DEFAULT 10;

    IF p_limit IS NOT NULL AND p_limit > 0 THEN
        SET v_limit = p_limit;
    END IF;

    SELECT
        t.Id,
        t.TxnId,
        t.SaleId,
        t.PurchaseId,
        t.TxnId AS TransactionId,
        t.TxnId AS TransactionReference,
        DATE_FORMAT(t.TransactionDate, '%d %b %Y') AS Date,
        t.TransactionDate,
        t.TransactionDate AS SalesDate,
        t.TransactionDate AS PurchaseDate,
        t.TransactionType AS Type,
        t.TransactionType,
        t.PartyName,
        t.FarmerName,
        t.VendorName,
        t.CustomerName,
        t.BusinessName,
        t.CropName AS Crop,
        t.CropName,
        t.CropName AS ProductName,
        t.Variety,
        t.Quantity,
        t.Unit,
        t.Rate,
        t.TotalAmount,
        t.TotalAmount AS FinalAmount,
        t.TotalAmount AS Amount,
        t.OtpStatus,
        DATE_FORMAT(t.PaymentDueDate, '%d %b %Y') AS PaymentDue,
        t.PaymentDueDate AS ExpectedPaymentDate,
        t.Status,
        COALESCE(l.`settled_amount`, 0.00) AS PaidAmount,
        COALESCE(l.`outstanding_amount`, t.TotalAmount) AS OutstandingAmount,
        CASE
            WHEN l.`id` IS NOT NULL AND l.`outstanding_amount` <= 0.001 AND t.TotalAmount > 0 THEN 'Paid'
            WHEN l.`id` IS NOT NULL AND l.`settled_amount` > 0 THEN 'Partially Paid'
            ELSE 'Unpaid'
        END AS PaymentStatus,
        IF(LOWER(t.OtpStatus) = 'pending', 'Verify', 'View') AS Action
    FROM (
        SELECT
            p.`id` AS Id,
            p.`purchase_code` AS TxnId,
            NULL AS SaleId,
            p.`purchase_code` AS PurchaseId,
            p.`purchase_date` AS TransactionDate,
            'Farmer Purchase' AS TransactionType,
            p.`farmer_name` AS PartyName,
            p.`farmer_name` AS FarmerName,
            NULL AS VendorName,
            NULL AS CustomerName,
            NULL AS BusinessName,
            p.`crop_name` AS CropName,
            p.`variety` AS Variety,
            p.`quantity` AS Quantity,
            p.`unit` AS Unit,
            p.`rate` AS Rate,
            p.`total_amount` AS TotalAmount,
            p.`otp_status` AS OtpStatus,
            p.`expected_payment_date` AS PaymentDueDate,
            p.`status` AS Status
        FROM `middleman_purchases` p
        WHERE p.`middleman_id` = p_middleman_id
        UNION ALL
        SELECT
            s.`id`,
            s.`sale_id`,
            s.`sale_id`,
            NULL,
            s.`sales_date`,
            'Vendor Sale',
            COALESCE(s.`business_name`, s.`vendor_name`),
            NULL,
            s.`vendor_name`,
            NULL,
            s.`business_name`,
            s.`crop_name`,
            s.`variety`,
            s.`quantity`,
            s.`unit`,
            s.`rate`,
            s.`total_amount`,
            s.`otp_status`,
            s.`expected_payment_date`,
            s.`status`
        FROM `middleman_vendor_sales` s
        WHERE s.`middleman_id` = p_middleman_id
        UNION ALL
        SELECT
            c.`id`,
            c.`sale_code`,
            c.`sale_code`,
            NULL,
            c.`sale_date`,
            CONCAT(COALESCE(c.`buyer_type`, 'Customer'), ' Sale'),
            c.`buyer_name`,
            NULL,
            NULL,
            c.`buyer_name`,
            c.`buyer_name`,
            c.`crop_name`,
            c.`variety`,
            c.`quantity`,
            c.`unit`,
            c.`price_per_unit`,
            c.`total_amount`,
            c.`otp_status`,
            c.`expected_payment_date`,
            c.`status`
        FROM `middleman_sales` c
        WHERE c.`middleman_id` = p_middleman_id
    ) t
    LEFT JOIN `middleman_ledger` l ON l.`middleman_id` = p_middleman_id
        AND l.`transaction_id` = t.TxnId
    ORDER BY t.TransactionDate DESC, t.Id DESC
    LIMIT v_limit;
END$$
DELIMITER ;
