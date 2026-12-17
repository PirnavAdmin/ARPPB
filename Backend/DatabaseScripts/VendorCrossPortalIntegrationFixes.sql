-- ============================================================================
-- Vendor Cross-Portal Integration Fixes (Consolidated Stored Procedures)
-- Fixes verified audit items:
--   CV-6 : sp_vp_customer_order_sync (direct sales OTP verify -> ledger & notif)
--   CV-7 : sp_vp_order_dispatch_update_status (sync vp_sales.order_status/delivered_at)
--   CV-8 : sp_customer_order_tracking_get (return s.order_code instead of s.sale_code)
--   MV-3 : sp_vp_otp_list (include 'Pending' in Sent/Pending & Expired filters)
--   MV-4 : sp_mv_order_vendor_confirm_receipt (signal 400 if not Dispatched)
--   MV-5 : sp_mv_order_tracking_push_location (fallback to dispatch tracking_session_id)
--   FV-3 : sp_fm_order_dispatch_upsert (preserve/update order_code on upsert)
-- ============================================================================

DELIMITER $$

-- ----------------------------------------------------------------------------
-- 0. Idempotent Schema Guard: Ensure vendor_farmer_purchases has OrderStatus columns (FV-2)
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_vp_ensure_cross_portal_schema`$$
CREATE PROCEDURE `sp_vp_ensure_cross_portal_schema`()
BEGIN
    IF EXISTS (SELECT 1 FROM information_schema.tables WHERE table_schema = DATABASE() AND table_name = 'vendor_farmer_purchases') THEN
        IF NOT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema = DATABASE() AND table_name = 'vendor_farmer_purchases' AND column_name = 'OrderStatus') THEN
            ALTER TABLE `vendor_farmer_purchases` ADD COLUMN `OrderStatus` VARCHAR(30) NOT NULL DEFAULT 'Accepted' AFTER `PaymentStatus`;
        END IF;
        IF NOT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema = DATABASE() AND table_name = 'vendor_farmer_purchases' AND column_name = 'RejectionReason') THEN
            ALTER TABLE `vendor_farmer_purchases` ADD COLUMN `RejectionReason` VARCHAR(500) NULL AFTER `OrderStatus`;
        END IF;
        IF NOT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema = DATABASE() AND table_name = 'vendor_farmer_purchases' AND column_name = 'DecisionAt') THEN
            ALTER TABLE `vendor_farmer_purchases` ADD COLUMN `DecisionAt` DATETIME(6) NULL AFTER `RejectionReason`;
        END IF;
    END IF;
END$$

-- ----------------------------------------------------------------------------
-- 1. CV-6: sp_vp_customer_order_sync (sync both customer orders & direct sales)
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_vp_customer_order_sync`$$
CREATE PROCEDURE `sp_vp_customer_order_sync`(IN p_sale BIGINT, IN p_mark_read TINYINT)
BEGIN
  INSERT INTO `vp_notifications` (`vendor_id`, `title`, `description`, `category`, `priority`, `reference_code`, `module_link`, `is_read`, `created_at`)
  SELECT s.`vendor_id`, CONCAT('New Customer Order Received - ', s.`order_code`),
         CONCAT(s.`customer_name`, ' placed order ', s.`order_code`, ' of Rs. ', FORMAT(s.`total_amount`, 2), '.'),
         'Customer Order Received', 'High', s.`order_code`, '/vendor/orders', p_mark_read, s.`created_at`
    FROM `vp_sales` s
   WHERE (p_sale IS NULL OR s.`id` = p_sale) AND s.`order_status` <> 'Draft'
     AND EXISTS (SELECT 1 FROM `vp_sale_items` i WHERE i.`sale_id` = s.`id` AND i.`processing_batch_ref` = 'CUSTOMER-ORDER')
     AND NOT EXISTS (SELECT 1 FROM `vp_notifications` n WHERE n.`vendor_id` = s.`vendor_id`
                       AND n.`reference_code` = s.`order_code` AND n.`category` = 'Customer Order Received');

  INSERT INTO `vp_notifications` (`vendor_id`, `title`, `description`, `category`, `priority`, `reference_code`, `module_link`, `is_read`, `created_at`)
  SELECT s.`vendor_id`, CONCAT('Order Confirmed - ', s.`order_code`),
         CONCAT(s.`customer_name`, ' verified OTP for ', s.`order_code`, '.'),
         'Sale Confirmed', 'High', s.`order_code`, '/vendor/orders', p_mark_read, c.`confirmed_at`
    FROM `vp_sales` s
    JOIN (SELECT `sale_id`, MIN(`confirmed_at`) AS `confirmed_at` FROM `vp_otp_confirmations`
           WHERE `confirmed_at` IS NOT NULL GROUP BY `sale_id`) c ON c.`sale_id` = s.`id`
   WHERE (p_sale IS NULL OR s.`id` = p_sale) AND s.`order_status` <> 'Draft'
     AND NOT EXISTS (SELECT 1 FROM `vp_notifications` n WHERE n.`vendor_id` = s.`vendor_id`
                       AND n.`reference_code` = s.`order_code` AND n.`category` = 'Sale Confirmed');

  INSERT INTO `vp_ledger_entries`
    (`vendor_id`, `transaction_code`, `entry_date`, `description`, `party_name`, `party_code`, `party_category`, `ledger_category`,
     `debit`, `credit`, `expected_payment_date`, `status`, `settled_amount`, `sale_id`)
  SELECT s.`vendor_id`, s.`sale_code`, c.`confirmed_at`,
         LEFT(CONCAT('Customer order ', s.`order_code`, ' confirmed by ', s.`customer_name`), 500),
         s.`customer_name`, s.`customer_code`, 'Customer', 'Sale',
         s.`total_amount`, 0, s.`expected_payment_date`,
         CASE WHEN s.`amount_received` <= 0 THEN 'Unpaid'
              WHEN s.`amount_received` >= s.`total_amount` THEN 'Paid'
              ELSE 'Partial' END,
         LEAST(s.`amount_received`, s.`total_amount`), s.`id`
    FROM `vp_sales` s
    JOIN (SELECT `sale_id`, MIN(`confirmed_at`) AS `confirmed_at` FROM `vp_otp_confirmations`
           WHERE `confirmed_at` IS NOT NULL GROUP BY `sale_id`) c ON c.`sale_id` = s.`id`
   WHERE (p_sale IS NULL OR s.`id` = p_sale) AND s.`order_status` NOT IN ('Draft', 'Cancelled')
     AND NOT EXISTS (SELECT 1 FROM `vp_ledger_entries` l WHERE l.`sale_id` = s.`id` AND l.`ledger_category` = 'Sale');

  UPDATE `vp_ledger_entries` SET `voucher_code` = CONCAT('VCH-', LPAD(`id`, 4, '0'))
   WHERE `voucher_code` IS NULL AND `ledger_category` = 'Sale' AND (p_sale IS NULL OR `sale_id` = p_sale);
END$$

-- ----------------------------------------------------------------------------
-- 2. CV-7: sp_vp_order_dispatch_update_status (sync vp_sales status & delivered_at)
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_vp_order_dispatch_update_status`$$
CREATE PROCEDURE `sp_vp_order_dispatch_update_status`(
    IN p_vendor BIGINT,
    IN p_order_id BIGINT,
    IN p_status VARCHAR(40)
)
BEGIN
    DECLARE v_current VARCHAR(40);
    DECLARE v_now DATETIME(6);
    SET v_now = UTC_TIMESTAMP(6);

    SELECT `shipment_status` INTO v_current
      FROM `vendor_order_dispatches`
     WHERE `order_id` = p_order_id
       AND `vendor_id` = p_vendor
     LIMIT 1;

    IF v_current IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '400|Please save transport details before updating shipment status.';
    END IF;

    IF p_status = 'Dispatched' THEN
        IF v_current = 'Delivered' THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '409|Order has already been delivered.';
        END IF;
        UPDATE `vendor_order_dispatches`
           SET `shipment_status` = 'Dispatched',
               `dispatched_at` = COALESCE(`dispatched_at`, v_now),
               `updated_at` = v_now
         WHERE `order_id` = p_order_id AND `vendor_id` = p_vendor;

        UPDATE `vp_sales`
           SET `order_status` = 'Shipped',
               `updated_at` = v_now
         WHERE `id` = p_order_id
           AND `vendor_id` = p_vendor
           AND `order_status` NOT IN ('Delivered', 'Completed', 'Cancelled');
    ELSEIF p_status = 'Delivered' THEN
        IF v_current <> 'Dispatched' AND v_current <> 'Delivered' THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '409|Order must be marked as Dispatched before marking as Delivered.';
        END IF;
        UPDATE `vendor_order_dispatches`
           SET `shipment_status` = 'Delivered',
               `dispatched_at` = COALESCE(`dispatched_at`, v_now),
               `delivered_at` = COALESCE(`delivered_at`, v_now),
               `updated_at` = v_now
         WHERE `order_id` = p_order_id AND `vendor_id` = p_vendor;

        UPDATE `vp_sales`
           SET `order_status` = 'Delivered',
               `delivered_at` = COALESCE(`delivered_at`, v_now),
               `updated_at` = v_now
         WHERE `id` = p_order_id
           AND `vendor_id` = p_vendor
           AND `order_status` NOT IN ('Completed', 'Cancelled');
    ELSE
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '400|Invalid shipment status.';
    END IF;

    CALL `sp_vp_order_dispatch_get`(p_vendor, p_order_id);
END$$

-- ----------------------------------------------------------------------------
-- 3. CV-8: sp_customer_order_tracking_get (return s.order_code)
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_customer_order_tracking_get`$$
CREATE PROCEDURE `sp_customer_order_tracking_get`(
    IN p_customer_user_id BIGINT,
    IN p_order_id BIGINT
)
BEGIN
    SELECT
        s.`id` AS `order_id`,
        COALESCE(NULLIF(TRIM(s.`order_code`), ''), s.`sale_code`) AS `order_code`,
        s.`customer_user_id`,
        s.`delivery_address`,
        d.`transporter_name`,
        d.`vehicle_number`,
        d.`driver_name`,
        d.`driver_contact`,
        d.`lr_number`,
        d.`dispatch_date`,
        d.`expected_delivery_date`,
        d.`shipment_status`,
        CASE
            WHEN d.`shipment_status` = 'Delivered' THEN 'Delivered'
            ELSE COALESCE(d.`tracking_status`, 'Tracking Not Started')
        END AS `tracking_status`,
        d.`tracking_session_id`,
        d.`last_latitude`,
        d.`last_longitude`,
        d.`last_location_at`,
        d.`dispatched_at`,
        d.`delivered_at`
    FROM `vp_sales` s
    LEFT JOIN `vendor_order_dispatches` d ON d.`order_id` = s.`id`
    WHERE s.`id` = p_order_id
      AND s.`customer_user_id` = p_customer_user_id
    LIMIT 1;
END$$

-- ----------------------------------------------------------------------------
-- 4. MV-3: sp_vp_otp_list (include 'Pending' alongside 'Sent')
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_vp_otp_list`$$
CREATE PROCEDURE `sp_vp_otp_list`(
  IN p_vendor BIGINT, IN p_id BIGINT,
  IN p_category VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
  IN p_status VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
  IN p_search VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
  IN p_from DATETIME, IN p_to_excl DATETIME, IN p_page INT, IN p_size INT, IN p_asc TINYINT)
BEGIN
  DECLARE v_off INT;
  SET v_off = (GREATEST(p_page, 1) - 1) * p_size;

  SELECT COUNT(*) AS total
    FROM `vp_otp_confirmations` c
    LEFT JOIN `vp_sales` s ON s.`id` = c.`sale_id`
   WHERE c.`vendor_id` = p_vendor AND (p_id IS NULL OR c.`id` = p_id)
     AND (p_category IS NULL OR c.`party_category` = p_category)
     AND (p_status IS NULL
          OR (p_status IN ('Sent', 'Pending')
              AND c.`otp_status` IN ('Sent', 'Pending') AND c.`expires_at` > UTC_TIMESTAMP(6)
              AND NOT COALESCE(s.`order_status` = 'Cancelled' AND c.`otp_status` <> 'Verified', 0))
          OR (p_status = 'Expired'
              AND (c.`otp_status` = 'Expired' OR (c.`otp_status` IN ('Sent', 'Pending') AND c.`expires_at` <= UTC_TIMESTAMP(6)))
              AND NOT COALESCE(s.`order_status` = 'Cancelled' AND c.`otp_status` <> 'Verified', 0))
          OR (p_status = 'Cancelled'
              AND COALESCE(s.`order_status` = 'Cancelled' AND c.`otp_status` <> 'Verified', 0))
          OR (p_status NOT IN ('Sent', 'Pending', 'Expired', 'Cancelled')
              AND c.`otp_status` = p_status
              AND NOT COALESCE(s.`order_status` = 'Cancelled' AND c.`otp_status` <> 'Verified', 0)))
     AND (p_search IS NULL OR c.`transaction_code` LIKE CONCAT('%', p_search, '%') OR c.`party_name` LIKE CONCAT('%', p_search, '%')
          OR c.`mobile` LIKE CONCAT('%', p_search, '%') OR c.`product` LIKE CONCAT('%', p_search, '%')
          OR c.`confirmation_code` LIKE CONCAT('%', p_search, '%'))
     AND (p_from IS NULL OR c.`sent_at` >= p_from) AND (p_to_excl IS NULL OR c.`sent_at` < p_to_excl);

  SELECT c.*,
         s.`order_status` AS `sale_order_status`,
         s.`order_code` AS `sale_order_code`
    FROM `vp_otp_confirmations` c
    LEFT JOIN `vp_sales` s ON s.`id` = c.`sale_id`
   WHERE c.`vendor_id` = p_vendor AND (p_id IS NULL OR c.`id` = p_id)
     AND (p_category IS NULL OR c.`party_category` = p_category)
     AND (p_status IS NULL
          OR (p_status IN ('Sent', 'Pending')
              AND c.`otp_status` IN ('Sent', 'Pending') AND c.`expires_at` > UTC_TIMESTAMP(6)
              AND NOT COALESCE(s.`order_status` = 'Cancelled' AND c.`otp_status` <> 'Verified', 0))
          OR (p_status = 'Expired'
              AND (c.`otp_status` = 'Expired' OR (c.`otp_status` IN ('Sent', 'Pending') AND c.`expires_at` <= UTC_TIMESTAMP(6)))
              AND NOT COALESCE(s.`order_status` = 'Cancelled' AND c.`otp_status` <> 'Verified', 0))
          OR (p_status = 'Cancelled'
              AND COALESCE(s.`order_status` = 'Cancelled' AND c.`otp_status` <> 'Verified', 0))
          OR (p_status NOT IN ('Sent', 'Pending', 'Expired', 'Cancelled')
              AND c.`otp_status` = p_status
              AND NOT COALESCE(s.`order_status` = 'Cancelled' AND c.`otp_status` <> 'Verified', 0)))
     AND (p_search IS NULL OR c.`transaction_code` LIKE CONCAT('%', p_search, '%') OR c.`party_name` LIKE CONCAT('%', p_search, '%')
          OR c.`mobile` LIKE CONCAT('%', p_search, '%') OR c.`product` LIKE CONCAT('%', p_search, '%')
          OR c.`confirmation_code` LIKE CONCAT('%', p_search, '%'))
     AND (p_from IS NULL OR c.`sent_at` >= p_from) AND (p_to_excl IS NULL OR c.`sent_at` < p_to_excl)
   ORDER BY IF(p_asc = 1, c.`sent_at`, NULL) ASC, c.`sent_at` DESC, c.`id` DESC
   LIMIT p_size OFFSET v_off;
END$$

-- ----------------------------------------------------------------------------
-- 5. MV-4: sp_mv_order_vendor_confirm_receipt (enforce Dispatched state)
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_mv_order_vendor_confirm_receipt`$$
CREATE PROCEDURE `sp_mv_order_vendor_confirm_receipt`(
    IN p_vendor_id BIGINT,
    IN p_purchase_id BIGINT,
    IN p_remarks VARCHAR(500)
)
BEGIN
    UPDATE `middleman_vendor_order_dispatches`
    SET `shipment_status` = 'Delivered',
        `delivered_at` = COALESCE(`delivered_at`, NOW(6)),
        `tracking_status` = 'Delivered',
        `tracking_stopped_at` = COALESCE(`tracking_stopped_at`, NOW(6)),
        `receiving_remarks` = NULLIF(TRIM(COALESCE(p_remarks, '')), ''),
        `received_by_vendor_id` = p_vendor_id,
        `updated_at` = NOW(6)
    WHERE `purchase_id` = p_purchase_id
      AND `vendor_id` = p_vendor_id
      AND `shipment_status` = 'Dispatched';

    IF ROW_COUNT() = 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '400|Goods can only be confirmed after dispatch.';
    END IF;

    -- MV-6: Notify Middleman that Vendor confirmed goods receipt
    INSERT INTO `middleman_notifications` (`middleman_id`, `title`, `message`, `type`, `priority`, `related_id`, `is_read`, `created_at`)
    SELECT d.`middleman_user_id`,
           CONCAT('Goods Received - ', COALESCE(d.`purchase_code`, CAST(p_purchase_id AS CHAR))),
           CONCAT('Vendor confirmed goods receipt for order ', COALESCE(d.`purchase_code`, CAST(p_purchase_id AS CHAR)), '.'),
           'order', 'medium', COALESCE(d.`purchase_code`, CAST(p_purchase_id AS CHAR)), 0, UTC_TIMESTAMP(6)
      FROM `middleman_vendor_order_dispatches` d
     WHERE d.`purchase_id` = p_purchase_id
       AND d.`vendor_id` = p_vendor_id
     LIMIT 1;

    CALL `sp_mv_order_tracking_get_for_vendor`(p_vendor_id, p_purchase_id);
END$$

-- ----------------------------------------------------------------------------
-- 6. MV-5: sp_mv_order_tracking_push_location (fallback to dispatch session_id)
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_mv_order_tracking_push_location`$$
CREATE PROCEDURE `sp_mv_order_tracking_push_location`(
    IN p_middleman_user_id BIGINT,
    IN p_purchase_id BIGINT,
    IN p_session_id VARCHAR(64),
    IN p_lat DECIMAL(10,7),
    IN p_lng DECIMAL(10,7)
)
BEGIN
    DECLARE v_session_id VARCHAR(64) DEFAULT NULL;
    DECLARE v_active INT DEFAULT 0;

    SELECT COUNT(*), MAX(`tracking_session_id`)
      INTO v_active, v_session_id
      FROM `middleman_vendor_order_dispatches`
     WHERE `purchase_id` = p_purchase_id
       AND `middleman_user_id` = p_middleman_user_id
       AND `tracking_status` = 'Live Tracking';

    IF v_active > 0 THEN
        UPDATE `middleman_vendor_order_dispatches`
        SET `last_latitude` = p_lat,
            `last_longitude` = p_lng,
            `last_location_at` = NOW(6),
            `updated_at` = NOW(6)
        WHERE `purchase_id` = p_purchase_id
          AND `middleman_user_id` = p_middleman_user_id;

        INSERT INTO `middleman_vendor_order_tracking_points` (
            `purchase_id`, `tracking_session_id`, `latitude`, `longitude`, `recorded_at`
        )
        VALUES (
            p_purchase_id,
            COALESCE(NULLIF(TRIM(p_session_id), ''), COALESCE(v_session_id, '')),
            p_lat, p_lng, NOW(6)
        );
    END IF;

    CALL `sp_mv_order_dispatch_get`(p_middleman_user_id, p_purchase_id);
END$$

-- ----------------------------------------------------------------------------
-- 7. FV-3: sp_fm_order_dispatch_upsert (preserve/update order_code on upsert)
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_fm_order_dispatch_upsert`$$
CREATE PROCEDURE `sp_fm_order_dispatch_upsert`(
    IN p_farmer_user_id BIGINT,
    IN p_order_id BIGINT,
    IN p_order_code VARCHAR(64),
    IN p_transporter VARCHAR(150),
    IN p_vehicle VARCHAR(40),
    IN p_driver VARCHAR(120),
    IN p_contact VARCHAR(20),
    IN p_lr VARCHAR(80),
    IN p_dispatch_date DATE,
    IN p_expected_date DATE,
    IN p_charges DECIMAL(14,2),
    IN p_notes VARCHAR(500)
)
BEGIN
    INSERT INTO `farmer_middleman_order_dispatches` (
        `order_id`, `order_code`, `farmer_user_id`,
        `transporter_name`, `vehicle_number`, `driver_name`, `driver_contact`,
        `lr_number`, `dispatch_date`, `expected_delivery_date`, `transport_charges`,
        `notes`, `shipment_status`, `details_saved_at`
    )
    VALUES (
        p_order_id, NULLIF(TRIM(p_order_code), ''), p_farmer_user_id,
        p_transporter, p_vehicle, p_driver, p_contact,
        p_lr, p_dispatch_date, p_expected_date, p_charges,
        p_notes, 'Transport Details Added', NOW(6)
    )
    ON DUPLICATE KEY UPDATE
        `order_code` = COALESCE(NULLIF(TRIM(VALUES(`order_code`)), ''), `order_code`),
        `transporter_name` = VALUES(`transporter_name`),
        `vehicle_number` = VALUES(`vehicle_number`),
        `driver_name` = VALUES(`driver_name`),
        `driver_contact` = VALUES(`driver_contact`),
        `lr_number` = VALUES(`lr_number`),
        `dispatch_date` = VALUES(`dispatch_date`),
        `expected_delivery_date` = VALUES(`expected_delivery_date`),
        `transport_charges` = VALUES(`transport_charges`),
        `notes` = VALUES(`notes`),
        `updated_at` = NOW(6);

    CALL `sp_fm_order_dispatch_get`(p_farmer_user_id, p_order_id);
END$$

-- ----------------------------------------------------------------------------
-- 8. MV-2 & FV-2: Canonical sp_Vendor_GetPurchases (always returns OrderStatus, RejectionReason, DecisionAt)
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_Vendor_GetPurchases`$$
CREATE PROCEDURE `sp_Vendor_GetPurchases`(
    IN p_vendor_id BIGINT,
    IN p_supplier_category VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_payment_status VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_crop VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_search VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_from_date DATETIME(6),
    IN p_to_date DATETIME(6),
    IN p_page_number INT,
    IN p_page_size INT
)
BEGIN
    DECLARE v_offset INT DEFAULT 0;
    DECLARE v_norm_status VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    IF p_page_number < 1 THEN SET p_page_number = 1; END IF;
    IF p_page_size < 1 THEN SET p_page_size = 200; END IF;
    SET v_offset = (p_page_number - 1) * p_page_size;
    SET v_norm_status = LOWER(COALESCE(p_payment_status, ''));

    DROP TEMPORARY TABLE IF EXISTS tmp_vendor_purchases;
    CREATE TEMPORARY TABLE tmp_vendor_purchases (
        `Id` BIGINT, `PurchaseCode` VARCHAR(50), `SupplierCategory` VARCHAR(30),
        `SupplierId` BIGINT, `SupplierCode` VARCHAR(50), `SupplierName` VARCHAR(200),
        `MobileNumber` VARCHAR(20), `BillNumber` VARCHAR(50), `CropName` VARCHAR(100),
        `CropVariety` VARCHAR(100), `Quantity` DECIMAL(12,2), `Unit` VARCHAR(20),
        `RatePerUnit` DECIMAL(12,2), `TotalAmount` DECIMAL(14,2), `DueAmount` DECIMAL(14,2),
        `PaidAmount` DECIMAL(14,2), `PaymentStatus` VARCHAR(30), `OrderStatus` VARCHAR(30),
        `RejectionReason` VARCHAR(500), `DecisionAt` DATETIME(6),
        `PurchaseDate` DATETIME(6), `CreatedAt` DATETIME(6)
    ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

    IF p_supplier_category IS NULL OR LOWER(p_supplier_category) = 'all' OR LOWER(p_supplier_category) = 'farmer' THEN
        INSERT INTO tmp_vendor_purchases
        SELECT p.`Id`, p.`PurchaseCode`, 'Farmer', f.`Id`, f.`FarmerCode`, f.`FullName`, f.`MobileNumber`,
               p.`BillNumber`, p.`CropName`, p.`CropVariety`, p.`Quantity`, p.`Unit`, p.`RatePerUnit`,
               p.`TotalAmount`, p.`DueAmount`, (p.`TotalAmount` - p.`DueAmount`), p.`PaymentStatus`,
               COALESCE(NULLIF(TRIM(p.`OrderStatus`), ''), 'Accepted'), p.`RejectionReason`, p.`DecisionAt`,
               p.`PurchaseDate`, p.`CreatedAt`
        FROM `vendor_farmer_purchases` p
        INNER JOIN `vendor_farmers` f ON p.`FarmerId` = f.`Id`
        WHERE f.`VendorId` = p_vendor_id
          AND (v_norm_status = '' OR v_norm_status = 'all'
               OR LOWER(p.`PaymentStatus`) = v_norm_status
               OR (v_norm_status IN ('partial', 'partially paid') AND LOWER(p.`PaymentStatus`) IN ('partial', 'partially paid'))
               OR (v_norm_status IN ('unpaid', 'pending') AND LOWER(p.`PaymentStatus`) IN ('unpaid', 'pending')))
          AND (p_crop IS NULL OR LOWER(p_crop) = 'all' OR LOWER(p.`CropName`) LIKE CONCAT('%', LOWER(p_crop), '%'))
          AND (p_from_date IS NULL OR p.`PurchaseDate` >= p_from_date)
          AND (p_to_date IS NULL OR p.`PurchaseDate` < p_to_date)
          AND (p_search IS NULL OR p_search = '' OR
               LOWER(p.`PurchaseCode`) LIKE CONCAT('%', LOWER(p_search), '%') OR
               LOWER(p.`BillNumber`) LIKE CONCAT('%', LOWER(p_search), '%') OR
               LOWER(f.`FullName`) LIKE CONCAT('%', LOWER(p_search), '%') OR
               LOWER(f.`MobileNumber`) LIKE CONCAT('%', LOWER(p_search), '%') OR
               LOWER(p.`CropName`) LIKE CONCAT('%', LOWER(p_search), '%'));
    END IF;

    IF p_supplier_category IS NULL OR LOWER(p_supplier_category) = 'all' OR LOWER(p_supplier_category) = 'middleman' THEN
        INSERT INTO tmp_vendor_purchases
        SELECT p.`Id`, p.`PurchaseCode`, 'Middleman', m.`Id`, m.`MiddlemanCode`,
               COALESCE(NULLIF(TRIM(m.`BusinessName`), ''), m.`FullName`), m.`MobileNumber`,
               p.`BillNumber`, p.`CropName`, p.`CropVariety`, p.`Quantity`, p.`Unit`, p.`RatePerUnit`,
               p.`TotalAmount`, p.`DueAmount`, (p.`TotalAmount` - p.`DueAmount`), p.`PaymentStatus`,
               COALESCE(NULLIF(TRIM(p.`OrderStatus`), ''), 'Pending'), p.`RejectionReason`, p.`DecisionAt`,
               p.`PurchaseDate`, p.`CreatedAt`
        FROM `vendor_middleman_purchases` p
        INNER JOIN `vendor_middlemen` m ON p.`MiddlemanId` = m.`Id`
        WHERE m.`VendorId` = p_vendor_id
          AND (v_norm_status = '' OR v_norm_status = 'all'
               OR LOWER(p.`PaymentStatus`) = v_norm_status
               OR (v_norm_status IN ('partial', 'partially paid') AND LOWER(p.`PaymentStatus`) IN ('partial', 'partially paid'))
               OR (v_norm_status IN ('unpaid', 'pending') AND LOWER(p.`PaymentStatus`) IN ('unpaid', 'pending')))
          AND (p_crop IS NULL OR LOWER(p_crop) = 'all' OR LOWER(p.`CropName`) LIKE CONCAT('%', LOWER(p_crop), '%'))
          AND (p_from_date IS NULL OR p.`PurchaseDate` >= p_from_date)
          AND (p_to_date IS NULL OR p.`PurchaseDate` < p_to_date)
          AND (p_search IS NULL OR p_search = '' OR
               LOWER(p.`PurchaseCode`) LIKE CONCAT('%', LOWER(p_search), '%') OR
               LOWER(p.`BillNumber`) LIKE CONCAT('%', LOWER(p_search), '%') OR
               LOWER(m.`FullName`) LIKE CONCAT('%', LOWER(p_search), '%') OR
               LOWER(m.`BusinessName`) LIKE CONCAT('%', LOWER(p_search), '%') OR
               LOWER(m.`MobileNumber`) LIKE CONCAT('%', LOWER(p_search), '%') OR
               LOWER(p.`CropName`) LIKE CONCAT('%', LOWER(p_search), '%'));
    END IF;

    SELECT COUNT(*) AS TotalCount FROM tmp_vendor_purchases;
    SELECT * FROM tmp_vendor_purchases ORDER BY `PurchaseDate` DESC, `Id` DESC LIMIT p_page_size OFFSET v_offset;
    DROP TEMPORARY TABLE IF EXISTS tmp_vendor_purchases;
END$$

DELIMITER ;

CALL `sp_vp_ensure_cross_portal_schema`();

