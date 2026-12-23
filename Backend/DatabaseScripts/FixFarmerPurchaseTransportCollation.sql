-- ============================================================================
-- Fix Collation Mismatch in Vendor-Farmer Purchase Transport Stored Procedures
-- Target DB: u819242402_arppb (MariaDB / MySQL)
-- ============================================================================

USE `u819242402_arppb`;

DELIMITER $$

DROP PROCEDURE IF EXISTS `sp_vp_purchase_farmer_transport_get`$$
CREATE PROCEDURE `sp_vp_purchase_farmer_transport_get`(
    IN p_purchase_code VARCHAR(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_purchase_id BIGINT
)
BEGIN
    SELECT
        d.`id`,
        d.`order_id`,
        d.`order_code`,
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
        d.`dispatched_at`,
        d.`delivered_at`,
        d.`tracking_status`,
        d.`tracking_session_id`,
        d.`tracking_started_at`,
        d.`tracking_paused_at`,
        d.`tracking_stopped_at`,
        d.`last_latitude`,
        d.`last_longitude`,
        d.`last_location_at`
    FROM `farmer_middleman_order_dispatches` d
    WHERE d.`order_code` IS NOT NULL
      AND p_purchase_code IS NOT NULL
      AND TRIM(p_purchase_code) <> ''
      AND d.`order_code` = TRIM(p_purchase_code) COLLATE utf8mb4_unicode_ci
    ORDER BY d.`id` DESC
    LIMIT 1;
END$$

DROP PROCEDURE IF EXISTS `sp_vp_purchase_farmer_tracking_points_get`$$
CREATE PROCEDURE `sp_vp_purchase_farmer_tracking_points_get`(
    IN p_order_id BIGINT,
    IN p_session_id VARCHAR(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
)
BEGIN
    SELECT
        `latitude`,
        `longitude`,
        `recorded_at`
    FROM `farmer_middleman_order_tracking_points`
    WHERE `order_id` = p_order_id
      AND `tracking_session_id` = p_session_id COLLATE utf8mb4_unicode_ci
    ORDER BY `recorded_at` ASC
    LIMIT 200;
END$$

DROP PROCEDURE IF EXISTS `sp_vp_purchase_farmer_confirm_receipt`$$
CREATE PROCEDURE `sp_vp_purchase_farmer_confirm_receipt`(
    IN p_purchase_code VARCHAR(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_purchase_id BIGINT,
    IN p_remarks VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
)
BEGIN
    DECLARE v_dispatch_id BIGINT DEFAULT NULL;
    DECLARE v_status VARCHAR(40) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_now DATETIME(6) DEFAULT UTC_TIMESTAMP(6);

    SELECT d.`id`, d.`shipment_status`
      INTO v_dispatch_id, v_status
      FROM `farmer_middleman_order_dispatches` d
     WHERE d.`order_code` IS NOT NULL
       AND p_purchase_code IS NOT NULL
       AND TRIM(p_purchase_code) <> ''
       AND d.`order_code` = TRIM(p_purchase_code) COLLATE utf8mb4_unicode_ci
     ORDER BY d.`id` DESC
     LIMIT 1;

    IF v_dispatch_id IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '404|Dispatch record not found for this farmer purchase.';
    END IF;

    IF v_status <> 'Dispatched' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '400|Goods can only be confirmed after dispatch.';
    END IF;

    UPDATE `farmer_middleman_order_dispatches`
       SET `shipment_status` = 'Delivered',
           `delivered_at` = COALESCE(`delivered_at`, v_now),
           `tracking_status` = 'Delivered',
           `tracking_stopped_at` = COALESCE(`tracking_stopped_at`, v_now),
           `notes` = CASE
               WHEN NULLIF(TRIM(COALESCE(p_remarks, '')), '') IS NOT NULL
               THEN CONCAT(COALESCE(`notes`, ''), IF(COALESCE(`notes`, '') = '', '', ' | '), 'Vendor receipt: ', TRIM(p_remarks))
               ELSE `notes`
           END,
           `updated_at` = v_now
     WHERE `id` = v_dispatch_id;

    SELECT
        p_purchase_id AS `purchase_id`,
        `shipment_status`,
        `tracking_status`,
        `delivered_at`,
        NULLIF(TRIM(COALESCE(p_remarks, '')), '') AS `receiving_remarks`
      FROM `farmer_middleman_order_dispatches`
     WHERE `id` = v_dispatch_id
     LIMIT 1;
END$$

DELIMITER ;
