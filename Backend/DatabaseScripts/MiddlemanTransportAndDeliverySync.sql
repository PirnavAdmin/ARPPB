-- ============================================================================
-- ARPPB: Middleman Portal Transport Tracking & Delivery Completion Sync
-- Script: MiddlemanTransportAndDeliverySync.sql
-- Purpose:
--   1. Allow Middleman Portal to view Farmer -> Middleman transport & live
--      vehicle GPS tracking and confirm goods receipt on Farmer purchases.
--   2. Allow Middleman Portal to mark incoming Vendor/Customer dispatches as
--      Delivered (stopping any active GPS tracking session).
-- ============================================================================

DELIMITER $$

-- ----------------------------------------------------------------------------
-- 1. Safely extend farmer_middleman_order_dispatches for receipt remarks
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_EnsureFarmerMiddlemanDispatchReceiptCols`$$
CREATE PROCEDURE `sp_EnsureFarmerMiddlemanDispatchReceiptCols`()
BEGIN
    IF NOT EXISTS (
        SELECT 1 FROM information_schema.COLUMNS
        WHERE TABLE_SCHEMA = DATABASE()
          AND TABLE_NAME = 'farmer_middleman_order_dispatches'
          AND COLUMN_NAME = 'receiving_remarks'
    ) THEN
        ALTER TABLE `farmer_middleman_order_dispatches`
            ADD COLUMN `receiving_remarks` VARCHAR(500) NULL AFTER `last_location_at`;
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM information_schema.COLUMNS
        WHERE TABLE_SCHEMA = DATABASE()
          AND TABLE_NAME = 'farmer_middleman_order_dispatches'
          AND COLUMN_NAME = 'received_by_user_id'
    ) THEN
        ALTER TABLE `farmer_middleman_order_dispatches`
            ADD COLUMN `received_by_user_id` BIGINT NULL AFTER `receiving_remarks`;
    END IF;

    IF EXISTS (SELECT 1 FROM information_schema.TABLES WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'vendor_order_dispatches')
       AND NOT EXISTS (
           SELECT 1 FROM information_schema.COLUMNS
           WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'vendor_order_dispatches' AND COLUMN_NAME = 'receiving_remarks'
       ) THEN
        ALTER TABLE `vendor_order_dispatches`
            ADD COLUMN `receiving_remarks` VARCHAR(500) NULL AFTER `last_location_at`;
    END IF;

    IF EXISTS (SELECT 1 FROM information_schema.TABLES WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'middleman_customer_order_dispatches')
       AND NOT EXISTS (
           SELECT 1 FROM information_schema.COLUMNS
           WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'middleman_customer_order_dispatches' AND COLUMN_NAME = 'receiving_remarks'
       ) THEN
        ALTER TABLE `middleman_customer_order_dispatches`
            ADD COLUMN `receiving_remarks` VARCHAR(500) NULL AFTER `last_location_at`;
    END IF;
END$$

CALL `sp_EnsureFarmerMiddlemanDispatchReceiptCols`()$$
DROP PROCEDURE IF EXISTS `sp_EnsureFarmerMiddlemanDispatchReceiptCols`$$

-- ----------------------------------------------------------------------------
-- 2. Middleman: Fetch Farmer -> Middleman transport & live GPS tracking
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_mm_farmer_purchase_tracking_get`$$
CREATE PROCEDURE `sp_mm_farmer_purchase_tracking_get`(
    IN `p_middleman_id` BIGINT,
    IN `p_purchase_id` BIGINT,
    IN `p_purchase_code` VARCHAR(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
)
BEGIN
    DECLARE v_dispatch_order_id BIGINT DEFAULT NULL;
    DECLARE v_session_id VARCHAR(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL;

    SELECT d.`order_id`, d.`tracking_session_id`
      INTO v_dispatch_order_id, v_session_id
      FROM `farmer_middleman_order_dispatches` d
     WHERE ((`p_purchase_code` IS NOT NULL AND TRIM(`p_purchase_code`) <> '' AND d.`order_code` = TRIM(`p_purchase_code`))
        OR (`p_purchase_id` > 0 AND d.`order_id` = `p_purchase_id`))
     ORDER BY d.`id` DESC
     LIMIT 1;

    -- ResultSet 1: Dispatch summary
    SELECT
        d.`id`,
        d.`order_id`,
        d.`order_code`,
        d.`farmer_user_id`,
        d.`transporter_name`,
        d.`vehicle_number`,
        d.`driver_name`,
        d.`driver_contact`,
        d.`lr_number`,
        d.`dispatch_date`,
        d.`expected_delivery_date`,
        d.`transport_charges`,
        d.`notes`,
        d.`shipment_status`,
        d.`details_saved_at`,
        d.`dispatched_at`,
        d.`delivered_at`,
        d.`tracking_status`,
        d.`tracking_session_id`,
        d.`tracking_started_at`,
        d.`tracking_paused_at`,
        d.`tracking_stopped_at`,
        d.`last_latitude`,
        d.`last_longitude`,
        d.`last_location_at`,
        d.`receiving_remarks`,
        d.`received_by_user_id`
    FROM `farmer_middleman_order_dispatches` d
    WHERE ((`p_purchase_code` IS NOT NULL AND TRIM(`p_purchase_code`) <> '' AND d.`order_code` = TRIM(`p_purchase_code`))
       OR (`p_purchase_id` > 0 AND d.`order_id` = `p_purchase_id`))
    ORDER BY d.`id` DESC
    LIMIT 1;

    -- ResultSet 2: Recorded GPS polyline points for the active session
    SELECT
        p.`latitude`,
        p.`longitude`,
        p.`recorded_at`
    FROM `farmer_middleman_order_tracking_points` p
    WHERE v_dispatch_order_id IS NOT NULL
      AND v_session_id IS NOT NULL
      AND TRIM(v_session_id) <> ''
      AND p.`order_id` = v_dispatch_order_id
      AND p.`tracking_session_id` = v_session_id
    ORDER BY p.`recorded_at` ASC
    LIMIT 200;
END$$

-- ----------------------------------------------------------------------------
-- 3. Middleman: Confirm Goods Receipt on a Farmer -> Middleman dispatch
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_mm_farmer_purchase_confirm_receipt`$$
CREATE PROCEDURE `sp_mm_farmer_purchase_confirm_receipt`(
    IN `p_middleman_id` BIGINT,
    IN `p_purchase_id` BIGINT,
    IN `p_purchase_code` VARCHAR(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN `p_remarks` VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
)
BEGIN
    DECLARE v_id BIGINT DEFAULT NULL;
    DECLARE v_order_id BIGINT DEFAULT NULL;
    DECLARE v_order_code VARCHAR(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_shipment_status VARCHAR(40) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL;

    SELECT d.`id`, d.`order_id`, d.`order_code`, d.`shipment_status`
      INTO v_id, v_order_id, v_order_code, v_shipment_status
      FROM `farmer_middleman_order_dispatches` d
     WHERE ((`p_purchase_code` IS NOT NULL AND TRIM(`p_purchase_code`) <> '' AND d.`order_code` = TRIM(`p_purchase_code`))
        OR (`p_purchase_id` > 0 AND d.`order_id` = `p_purchase_id`))
     ORDER BY d.`id` DESC
     LIMIT 1;

    IF v_id IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '404|Transport details have not been added by the farmer yet.';
    END IF;

    IF v_shipment_status NOT IN ('Dispatched', 'Delivered') THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '400|Goods receipt can only be confirmed after the farmer marks the order as Dispatched.';
    END IF;

    UPDATE `farmer_middleman_order_dispatches`
       SET `shipment_status` = 'Delivered',
           `delivered_at` = COALESCE(`delivered_at`, NOW(6)),
           `tracking_status` = CASE
               WHEN `tracking_status` IN ('Live Tracking', 'Paused', 'Tracking Stopped') THEN 'Delivered'
               ELSE `tracking_status`
           END,
           `tracking_stopped_at` = COALESCE(`tracking_stopped_at`, NOW(6)),
           `receiving_remarks` = COALESCE(NULLIF(TRIM(COALESCE(`p_remarks`, '')), ''), `receiving_remarks`),
           `received_by_user_id` = `p_middleman_id`,
           `updated_at` = NOW(6)
     WHERE `id` = v_id;

    -- Keep farmer_my_sales delivery status synchronized when linked
    UPDATE `farmer_my_sales`
       SET `delivery_status` = 'Delivered',
           `updated_at` = NOW(6)
     WHERE (`sell_product_id` = v_order_id
        OR (v_order_code IS NOT NULL AND `sale_code` = v_order_code));

    SELECT
        d.`id`,
        d.`order_id`,
        d.`order_code`,
        d.`shipment_status`,
        d.`tracking_status`,
        d.`delivered_at`,
        d.`receiving_remarks`
    FROM `farmer_middleman_order_dispatches` d
    WHERE d.`id` = v_id
    LIMIT 1;
END$$

-- ----------------------------------------------------------------------------
-- 4. Middleman: Mark Incoming Vendor Order Dispatch as Delivered
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_mv_order_dispatch_mark_delivered`$$
CREATE PROCEDURE `sp_mv_order_dispatch_mark_delivered`(
    IN `p_middleman_user_id` BIGINT,
    IN `p_purchase_id` BIGINT
)
BEGIN
    DECLARE v_status VARCHAR(40) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL;

    SELECT `shipment_status`
      INTO v_status
      FROM `middleman_vendor_order_dispatches`
     WHERE `purchase_id` = `p_purchase_id`
       AND `middleman_user_id` = `p_middleman_user_id`
     LIMIT 1;

    IF v_status IS NOT NULL AND v_status NOT IN ('Dispatched', 'Delivered') THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '400|Order must be marked as Dispatched before marking as Delivered.';
    END IF;

    UPDATE `middleman_vendor_order_dispatches`
       SET `shipment_status` = 'Delivered',
           `delivered_at` = COALESCE(`delivered_at`, NOW(6)),
           `tracking_status` = CASE
               WHEN `tracking_status` IN ('Live Tracking', 'Paused', 'Tracking Stopped') THEN 'Delivered'
               ELSE `tracking_status`
           END,
           `tracking_stopped_at` = COALESCE(`tracking_stopped_at`, NOW(6)),
           `updated_at` = NOW(6)
     WHERE `purchase_id` = `p_purchase_id`
       AND `middleman_user_id` = `p_middleman_user_id`
       AND `shipment_status` IN ('Dispatched', 'Delivered');

    CALL `sp_mv_order_dispatch_get`(`p_middleman_user_id`, `p_purchase_id`);
END$$

-- ----------------------------------------------------------------------------
-- 5. Middleman: Mark Incoming Customer Order Dispatch as Delivered
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_mc_order_dispatch_mark_delivered`$$
CREATE PROCEDURE `sp_mc_order_dispatch_mark_delivered`(
    IN `p_middleman_user_id` BIGINT,
    IN `p_sale_id` BIGINT
)
BEGIN
    DECLARE v_status VARCHAR(40) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL;

    SELECT `shipment_status`
      INTO v_status
      FROM `middleman_customer_order_dispatches`
     WHERE `sale_id` = `p_sale_id`
       AND `middleman_user_id` = `p_middleman_user_id`
     LIMIT 1;

    IF v_status IS NOT NULL AND v_status NOT IN ('Dispatched', 'Delivered') THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '400|Order must be marked as Dispatched before marking as Delivered.';
    END IF;

    UPDATE `middleman_customer_order_dispatches`
       SET `shipment_status` = 'Delivered',
           `delivered_at` = COALESCE(`delivered_at`, NOW(6)),
           `tracking_status` = CASE
               WHEN `tracking_status` IN ('Live Tracking', 'Paused', 'Tracking Stopped') THEN 'Delivered'
               ELSE `tracking_status`
           END,
           `tracking_stopped_at` = COALESCE(`tracking_stopped_at`, NOW(6)),
           `updated_at` = NOW(6)
     WHERE `sale_id` = `p_sale_id`
       AND `middleman_user_id` = `p_middleman_user_id`
       AND `shipment_status` IN ('Dispatched', 'Delivered');

    CALL `sp_mc_order_dispatch_get`(`p_middleman_user_id`, `p_sale_id`);
END$$

-- ----------------------------------------------------------------------------
-- 6. Customer Portal: Confirm Goods Receipt across Vendor / Middleman / Farmer
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_customer_order_confirm_receipt`$$
CREATE PROCEDURE `sp_customer_order_confirm_receipt`(
    IN `p_customer_user_id` BIGINT,
    IN `p_order_identifier` VARCHAR(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN `p_txn` VARCHAR(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN `p_remarks` VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
)
BEGIN
    DECLARE v_now DATETIME(6) DEFAULT UTC_TIMESTAMP(6);
    DECLARE v_clean_id VARCHAR(64) COLLATE utf8mb4_unicode_ci DEFAULT TRIM(COALESCE(`p_order_identifier`, ''));
    DECLARE v_clean_txn VARCHAR(64) COLLATE utf8mb4_unicode_ci DEFAULT TRIM(COALESCE(`p_txn`, ''));
    DECLARE v_clean_remarks VARCHAR(500) COLLATE utf8mb4_unicode_ci DEFAULT NULLIF(TRIM(COALESCE(`p_remarks`, '')), '');
    DECLARE v_is_numeric TINYINT(1) DEFAULT 0;
    DECLARE v_num_id BIGINT DEFAULT 0;

    DECLARE v_vp_id BIGINT DEFAULT NULL;
    DECLARE v_vp_vendor_id BIGINT DEFAULT 0;
    DECLARE v_vp_order_code VARCHAR(64) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_vp_sale_code VARCHAR(64) COLLATE utf8mb4_unicode_ci DEFAULT NULL;

    DECLARE v_dispatch_id BIGINT DEFAULT NULL;
    DECLARE v_shipment_status VARCHAR(40) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_res_order_id BIGINT DEFAULT NULL;
    DECLARE v_res_order_code VARCHAR(64) COLLATE utf8mb4_unicode_ci DEFAULT NULL;

    DECLARE v_cust_code VARCHAR(50) COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_cust_mob VARCHAR(20) COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_ms_id BIGINT DEFAULT NULL;
    DECLARE v_ms_sale_code VARCHAR(64) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_farmer_sell_id BIGINT DEFAULT NULL;
    DECLARE v_farmer_sale_code VARCHAR(64) COLLATE utf8mb4_unicode_ci DEFAULT NULL;

    IF `p_customer_user_id` IS NULL OR `p_customer_user_id` <= 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '401|Invalid authenticated customer identity.';
    END IF;
    IF v_clean_id = '' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '400|Order identifier is required.';
    END IF;

    SET v_is_numeric = IF(v_clean_id REGEXP '^[0-9]+$', 1, 0);
    IF v_is_numeric = 1 THEN
        SET v_num_id = CAST(v_clean_id AS UNSIGNED);
    END IF;

    -- 1. Try authorized vp_sales record first (covers Vendor -> Customer and Middleman Checkout -> Customer)
    SELECT `id`, COALESCE(`vendor_id`, 0), `order_code`, `sale_code`
      INTO v_vp_id, v_vp_vendor_id, v_vp_order_code, v_vp_sale_code
      FROM `vp_sales`
     WHERE `customer_user_id` = `p_customer_user_id`
       AND (
           (v_is_numeric = 1 AND `id` = v_num_id)
           OR LOWER(TRIM(COALESCE(`order_code`, ''))) COLLATE utf8mb4_unicode_ci = LOWER(v_clean_id) COLLATE utf8mb4_unicode_ci
           OR LOWER(TRIM(COALESCE(`sale_code`, ''))) COLLATE utf8mb4_unicode_ci = LOWER(v_clean_id) COLLATE utf8mb4_unicode_ci
           OR (v_clean_txn <> '' AND (
               LOWER(TRIM(COALESCE(`order_code`, ''))) COLLATE utf8mb4_unicode_ci = LOWER(v_clean_txn) COLLATE utf8mb4_unicode_ci
               OR LOWER(TRIM(COALESCE(`sale_code`, ''))) COLLATE utf8mb4_unicode_ci = LOWER(v_clean_txn) COLLATE utf8mb4_unicode_ci
           ))
       )
     ORDER BY `id` DESC
     LIMIT 1;

    -- 1a. Vendor -> Customer dispatch in vendor_order_dispatches
    IF v_vp_id IS NOT NULL THEN
        SELECT d.`id`, d.`shipment_status`
          INTO v_dispatch_id, v_shipment_status
          FROM `vendor_order_dispatches` d
         WHERE d.`order_id` = v_vp_id
         ORDER BY d.`id` DESC
         LIMIT 1;

        IF v_dispatch_id IS NOT NULL THEN
            IF v_shipment_status NOT IN ('Dispatched', 'Delivered') THEN
                SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '400|Goods receipt can only be confirmed after the seller marks the order as Dispatched.';
            END IF;

            UPDATE `vendor_order_dispatches`
               SET `shipment_status` = 'Delivered',
                   `delivered_at` = COALESCE(`delivered_at`, v_now),
                   `tracking_status` = CASE
                       WHEN `tracking_status` IN ('Live Tracking', 'Paused', 'Tracking Stopped') THEN 'Delivered'
                       ELSE `tracking_status`
                   END,
                   `tracking_stopped_at` = COALESCE(`tracking_stopped_at`, v_now),
                   `receiving_remarks` = COALESCE(v_clean_remarks, `receiving_remarks`),
                   `updated_at` = v_now
             WHERE `id` = v_dispatch_id;

            UPDATE `vp_sales`
               SET `order_status` = 'Delivered',
                   `updated_at` = v_now
             WHERE `id` = v_vp_id
               AND `customer_user_id` = `p_customer_user_id`
               AND LOWER(COALESCE(`order_status`, '')) NOT IN ('cancelled', 'rejected');

            SELECT
                v_vp_id AS `order_id`,
                COALESCE(NULLIF(TRIM(v_vp_order_code), ''), v_vp_sale_code, CAST(v_vp_id AS CHAR)) AS `order_code`,
                d.`shipment_status`,
                d.`tracking_status`,
                d.`delivered_at`,
                d.`receiving_remarks`
            FROM `vendor_order_dispatches` d
            WHERE d.`id` = v_dispatch_id
            LIMIT 1;
        ELSE
            -- 1b. Middleman -> Customer dispatch linked to vp_sales (vendor_id = 0)
            SELECT d.`id`, d.`sale_id`, COALESCE(NULLIF(TRIM(d.`sale_code`), ''), NULLIF(TRIM(v_vp_order_code), ''), v_vp_sale_code, CONCAT('MM-', d.`sale_id`)), d.`shipment_status`
              INTO v_dispatch_id, v_res_order_id, v_res_order_code, v_shipment_status
              FROM `middleman_customer_order_dispatches` d
             WHERE d.`sale_id` = v_vp_id
                OR (d.`sale_code` IS NOT NULL AND (
                    LOWER(TRIM(d.`sale_code`)) COLLATE utf8mb4_unicode_ci = LOWER(COALESCE(NULLIF(TRIM(v_vp_order_code), ''), '')) COLLATE utf8mb4_unicode_ci
                    OR LOWER(TRIM(d.`sale_code`)) COLLATE utf8mb4_unicode_ci = LOWER(COALESCE(NULLIF(TRIM(v_vp_sale_code), ''), '')) COLLATE utf8mb4_unicode_ci
                    OR LOWER(TRIM(d.`sale_code`)) COLLATE utf8mb4_unicode_ci = LOWER(v_clean_id) COLLATE utf8mb4_unicode_ci
                    OR (v_clean_txn <> '' AND LOWER(TRIM(d.`sale_code`)) COLLATE utf8mb4_unicode_ci = LOWER(v_clean_txn) COLLATE utf8mb4_unicode_ci)
                ))
             ORDER BY d.`id` DESC
             LIMIT 1;

            IF v_dispatch_id IS NOT NULL THEN
                IF v_shipment_status NOT IN ('Dispatched', 'Delivered') THEN
                    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '400|Goods receipt can only be confirmed after the seller marks the order as Dispatched.';
                END IF;

                UPDATE `middleman_customer_order_dispatches`
                   SET `shipment_status` = 'Delivered',
                       `delivered_at` = COALESCE(`delivered_at`, v_now),
                       `tracking_status` = CASE
                           WHEN `tracking_status` IN ('Live Tracking', 'Paused', 'Tracking Stopped') THEN 'Delivered'
                           ELSE `tracking_status`
                       END,
                       `tracking_stopped_at` = COALESCE(`tracking_stopped_at`, v_now),
                       `receiving_remarks` = COALESCE(v_clean_remarks, `receiving_remarks`),
                       `updated_at` = v_now
                 WHERE `id` = v_dispatch_id;

                UPDATE `vp_sales`
                   SET `order_status` = 'Delivered',
                       `updated_at` = v_now
                 WHERE `id` = v_vp_id
                   AND `customer_user_id` = `p_customer_user_id`
                   AND LOWER(COALESCE(`order_status`, '')) NOT IN ('cancelled', 'rejected');

                CALL `sp_mc_order_log_fulfilment_event`(
                    v_res_order_code,
                    'Delivered',
                    CONCAT('Customer confirmed goods receipt.', IF(v_clean_remarks IS NOT NULL, CONCAT(' Remarks: ', v_clean_remarks), ''))
                );

                SELECT
                    v_res_order_id AS `order_id`,
                    v_res_order_code AS `order_code`,
                    d.`shipment_status`,
                    d.`tracking_status`,
                    d.`delivered_at`,
                    d.`receiving_remarks`
                FROM `middleman_customer_order_dispatches` d
                WHERE d.`id` = v_dispatch_id
                LIMIT 1;
            END IF;
        END IF;
    END IF;

    -- 2. Direct Middleman-recorded sale (middleman_sales) -> middleman_customer_order_dispatches
    IF v_dispatch_id IS NULL THEN
        SELECT COALESCE(NULLIF(TRIM(c.`CustomerCode`), ''), ''),
               RIGHT(REGEXP_REPLACE(COALESCE(NULLIF(TRIM(u.`Mobile`), ''), ''), '[^0-9]', ''), 10)
          INTO v_cust_code, v_cust_mob
          FROM `Users` u
          LEFT JOIN `Customers` c ON c.`UserId` = u.`Id`
         WHERE u.`Id` = `p_customer_user_id`
         LIMIT 1;

        SELECT ms.`id`, ms.`sale_code`
          INTO v_ms_id, v_ms_sale_code
          FROM `middleman_sales` ms
         WHERE LOWER(COALESCE(ms.`buyer_type`, '')) = 'customer'
           AND (
               TRIM(COALESCE(ms.`buyer_id`, '')) COLLATE utf8mb4_unicode_ci = CAST(`p_customer_user_id` AS CHAR) COLLATE utf8mb4_unicode_ci
               OR (v_cust_code <> '' AND LOWER(TRIM(COALESCE(ms.`buyer_id`, ''))) COLLATE utf8mb4_unicode_ci = LOWER(v_cust_code) COLLATE utf8mb4_unicode_ci)
               OR (v_cust_mob <> '' AND RIGHT(REGEXP_REPLACE(COALESCE(ms.`buyer_mobile`, ''), '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci = v_cust_mob)
           )
           AND (
               (v_is_numeric = 1 AND ms.`id` = v_num_id)
               OR LOWER(TRIM(COALESCE(ms.`sale_code`, ''))) COLLATE utf8mb4_unicode_ci = LOWER(v_clean_id) COLLATE utf8mb4_unicode_ci
               OR (v_clean_txn <> '' AND LOWER(TRIM(COALESCE(ms.`sale_code`, ''))) COLLATE utf8mb4_unicode_ci = LOWER(v_clean_txn) COLLATE utf8mb4_unicode_ci)
           )
         ORDER BY ms.`id` DESC
         LIMIT 1;

        IF v_ms_id IS NOT NULL THEN
            SELECT d.`id`, d.`sale_id`, COALESCE(NULLIF(TRIM(d.`sale_code`), ''), v_ms_sale_code, CONCAT('MM-', d.`sale_id`)), d.`shipment_status`
              INTO v_dispatch_id, v_res_order_id, v_res_order_code, v_shipment_status
              FROM `middleman_customer_order_dispatches` d
             WHERE d.`sale_id` = v_ms_id
                OR (v_ms_sale_code IS NOT NULL AND d.`sale_code` IS NOT NULL AND LOWER(TRIM(d.`sale_code`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_ms_sale_code)) COLLATE utf8mb4_unicode_ci)
             ORDER BY d.`id` DESC
             LIMIT 1;

            IF v_dispatch_id IS NOT NULL THEN
                IF v_shipment_status NOT IN ('Dispatched', 'Delivered') THEN
                    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '400|Goods receipt can only be confirmed after the seller marks the order as Dispatched.';
                END IF;

                UPDATE `middleman_customer_order_dispatches`
                   SET `shipment_status` = 'Delivered',
                       `delivered_at` = COALESCE(`delivered_at`, v_now),
                       `tracking_status` = CASE
                           WHEN `tracking_status` IN ('Live Tracking', 'Paused', 'Tracking Stopped') THEN 'Delivered'
                           ELSE `tracking_status`
                       END,
                       `tracking_stopped_at` = COALESCE(`tracking_stopped_at`, v_now),
                       `receiving_remarks` = COALESCE(v_clean_remarks, `receiving_remarks`),
                       `updated_at` = v_now
                 WHERE `id` = v_dispatch_id;

                UPDATE `middleman_sales`
                   SET `status` = 'Completed',
                       `updated_at` = v_now
                 WHERE `id` = v_ms_id
                   AND LOWER(COALESCE(`status`, '')) NOT IN ('rejected', 'cancelled');

                CALL `sp_mc_order_log_fulfilment_event`(
                    v_res_order_code,
                    'Delivered',
                    CONCAT('Customer confirmed goods receipt.', IF(v_clean_remarks IS NOT NULL, CONCAT(' Remarks: ', v_clean_remarks), ''))
                );

                SELECT
                    v_res_order_id AS `order_id`,
                    v_res_order_code AS `order_code`,
                    d.`shipment_status`,
                    d.`tracking_status`,
                    d.`delivered_at`,
                    d.`receiving_remarks`
                FROM `middleman_customer_order_dispatches` d
                WHERE d.`id` = v_dispatch_id
                LIMIT 1;
            END IF;
        END IF;
    END IF;

    -- 3. Farmer -> Customer dispatch via customer_farmer_order_links
    IF v_dispatch_id IS NULL THEN
        SELECT fsp.`id`, fsp.`sale_code`
          INTO v_farmer_sell_id, v_farmer_sale_code
          FROM `customer_farmer_order_links` l
          INNER JOIN `farmer_sell_products` fsp ON fsp.`id` = l.`farmer_sell_product_id`
         WHERE l.`customer_user_id` = `p_customer_user_id`
           AND (
               (v_is_numeric = 1 AND fsp.`id` = v_num_id)
               OR LOWER(TRIM(COALESCE(fsp.`sale_code`, ''))) COLLATE utf8mb4_unicode_ci = LOWER(v_clean_id) COLLATE utf8mb4_unicode_ci
               OR (v_clean_txn <> '' AND LOWER(TRIM(COALESCE(fsp.`sale_code`, ''))) COLLATE utf8mb4_unicode_ci = LOWER(v_clean_txn) COLLATE utf8mb4_unicode_ci)
           )
         ORDER BY fsp.`id` DESC
         LIMIT 1;

        IF v_farmer_sell_id IS NOT NULL THEN
            SELECT d.`id`, d.`order_id`, COALESCE(NULLIF(TRIM(d.`order_code`), ''), v_farmer_sale_code, CONCAT('FS-', d.`order_id`)), d.`shipment_status`
              INTO v_dispatch_id, v_res_order_id, v_res_order_code, v_shipment_status
              FROM `farmer_middleman_order_dispatches` d
             WHERE d.`order_id` = v_farmer_sell_id
                OR (v_farmer_sale_code IS NOT NULL AND d.`order_code` IS NOT NULL AND LOWER(TRIM(d.`order_code`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_farmer_sale_code)) COLLATE utf8mb4_unicode_ci)
             ORDER BY d.`id` DESC
             LIMIT 1;

            IF v_dispatch_id IS NOT NULL THEN
                IF v_shipment_status NOT IN ('Dispatched', 'Delivered') THEN
                    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '400|Goods receipt can only be confirmed after the seller marks the order as Dispatched.';
                END IF;

                UPDATE `farmer_middleman_order_dispatches`
                   SET `shipment_status` = 'Delivered',
                       `delivered_at` = COALESCE(`delivered_at`, v_now),
                       `tracking_status` = CASE
                           WHEN `tracking_status` IN ('Live Tracking', 'Paused', 'Tracking Stopped') THEN 'Delivered'
                           ELSE `tracking_status`
                       END,
                       `tracking_stopped_at` = COALESCE(`tracking_stopped_at`, v_now),
                       `receiving_remarks` = COALESCE(v_clean_remarks, `receiving_remarks`),
                       `received_by_user_id` = `p_customer_user_id`,
                       `updated_at` = v_now
                 WHERE `id` = v_dispatch_id;

                UPDATE `farmer_my_sales`
                   SET `delivery_status` = 'Delivered',
                       `updated_at` = v_now
                 WHERE `sell_product_id` = v_farmer_sell_id
                    OR (v_farmer_sale_code IS NOT NULL AND COALESCE(`sale_code`, '') COLLATE utf8mb4_unicode_ci = v_farmer_sale_code COLLATE utf8mb4_unicode_ci);

                SELECT
                    v_res_order_id AS `order_id`,
                    v_res_order_code AS `order_code`,
                    d.`shipment_status`,
                    d.`tracking_status`,
                    d.`delivered_at`,
                    d.`receiving_remarks`
                FROM `farmer_middleman_order_dispatches` d
                WHERE d.`id` = v_dispatch_id
                LIMIT 1;
            END IF;
        END IF;
    END IF;

    IF v_dispatch_id IS NULL THEN
        IF v_vp_id IS NULL AND v_ms_id IS NULL AND v_farmer_sell_id IS NULL THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '404|Order not found.';
        ELSE
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '404|Transport details have not been added by the seller yet.';
        END IF;
    END IF;
END$$

DELIMITER ;
