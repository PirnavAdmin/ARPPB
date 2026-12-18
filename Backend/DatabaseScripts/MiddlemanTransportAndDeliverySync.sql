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

DELIMITER ;
