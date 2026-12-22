-- ============================================================================
-- Live Vehicle Tracking: Vendor & Customer Portals
-- ============================================================================

ALTER TABLE `vendor_order_dispatches`
    ADD COLUMN IF NOT EXISTS `tracking_status` VARCHAR(40) NOT NULL DEFAULT 'Tracking Not Started',
    ADD COLUMN IF NOT EXISTS `tracking_session_id` VARCHAR(64) NULL,
    ADD COLUMN IF NOT EXISTS `tracking_started_at` DATETIME(6) NULL,
    ADD COLUMN IF NOT EXISTS `tracking_paused_at` DATETIME(6) NULL,
    ADD COLUMN IF NOT EXISTS `tracking_stopped_at` DATETIME(6) NULL,
    ADD COLUMN IF NOT EXISTS `last_latitude` DECIMAL(10,7) NULL,
    ADD COLUMN IF NOT EXISTS `last_longitude` DECIMAL(10,7) NULL,
    ADD COLUMN IF NOT EXISTS `last_location_at` DATETIME(6) NULL,
    ADD COLUMN IF NOT EXISTS `receiving_remarks` VARCHAR(500) NULL;

CREATE TABLE IF NOT EXISTS `vendor_order_tracking_points` (
    `id` BIGINT NOT NULL AUTO_INCREMENT,
    `order_id` BIGINT NOT NULL,
    `tracking_session_id` VARCHAR(64) NOT NULL,
    `latitude` DECIMAL(10,7) NOT NULL,
    `longitude` DECIMAL(10,7) NOT NULL,
    `recorded_at` DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
    PRIMARY KEY (`id`),
    KEY `ix_votp_order_session` (`order_id`, `tracking_session_id`, `recorded_at`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

DELIMITER $$

DROP PROCEDURE IF EXISTS `sp_vp_order_tracking_get_for_vendor`$$
CREATE PROCEDURE `sp_vp_order_tracking_get_for_vendor`(
    IN p_vendor BIGINT,
    IN p_order_id BIGINT
)
BEGIN
    SELECT
        d.`order_id`,
        d.`vendor_id`,
        d.`transporter_name`,
        d.`vehicle_number`,
        d.`driver_name`,
        d.`driver_contact`,
        d.`lr_number`,
        d.`dispatch_date`,
        d.`expected_delivery_date`,
        d.`shipment_status`,
        d.`tracking_status`,
        d.`tracking_session_id`,
        d.`tracking_started_at`,
        d.`tracking_paused_at`,
        d.`tracking_stopped_at`,
        d.`last_latitude`,
        d.`last_longitude`,
        d.`last_location_at`
    FROM `vendor_order_dispatches` d
    WHERE d.`order_id` = p_order_id
      AND d.`vendor_id` = p_vendor
    LIMIT 1;
END$$

DROP PROCEDURE IF EXISTS `sp_vp_order_tracking_start`$$
CREATE PROCEDURE `sp_vp_order_tracking_start`(
    IN p_vendor BIGINT,
    IN p_order_id BIGINT,
    IN p_session_id VARCHAR(64)
)
BEGIN
    DECLARE v_shipment VARCHAR(40);
    DECLARE v_now DATETIME(6);
    SET v_now = UTC_TIMESTAMP(6);

    SELECT `shipment_status` INTO v_shipment
      FROM `vendor_order_dispatches`
     WHERE `order_id` = p_order_id AND `vendor_id` = p_vendor
     LIMIT 1;

    IF v_shipment IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '400|Please save transport details before starting live tracking.';
    END IF;

    IF v_shipment = 'Delivered' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '409|Order has already been delivered.';
    END IF;

    UPDATE `vendor_order_dispatches`
       SET `tracking_status` = 'Live Tracking',
           `tracking_session_id` = p_session_id,
           `tracking_started_at` = COALESCE(`tracking_started_at`, v_now),
           `tracking_paused_at` = NULL,
           `tracking_stopped_at` = NULL,
           `updated_at` = v_now
     WHERE `order_id` = p_order_id AND `vendor_id` = p_vendor;

    CALL `sp_vp_order_tracking_get_for_vendor`(p_vendor, p_order_id);
END$$

DROP PROCEDURE IF EXISTS `sp_vp_order_tracking_pause`$$
CREATE PROCEDURE `sp_vp_order_tracking_pause`(
    IN p_vendor BIGINT,
    IN p_order_id BIGINT
)
BEGIN
    DECLARE v_now DATETIME(6);
    SET v_now = UTC_TIMESTAMP(6);

    UPDATE `vendor_order_dispatches`
       SET `tracking_status` = 'Paused',
           `tracking_paused_at` = v_now,
           `updated_at` = v_now
     WHERE `order_id` = p_order_id AND `vendor_id` = p_vendor
       AND `tracking_status` = 'Live Tracking';

    CALL `sp_vp_order_tracking_get_for_vendor`(p_vendor, p_order_id);
END$$

DROP PROCEDURE IF EXISTS `sp_vp_order_tracking_resume`$$
CREATE PROCEDURE `sp_vp_order_tracking_resume`(
    IN p_vendor BIGINT,
    IN p_order_id BIGINT
)
BEGIN
    DECLARE v_now DATETIME(6);
    SET v_now = UTC_TIMESTAMP(6);

    UPDATE `vendor_order_dispatches`
       SET `tracking_status` = 'Live Tracking',
           `tracking_paused_at` = NULL,
           `updated_at` = v_now
     WHERE `order_id` = p_order_id AND `vendor_id` = p_vendor
       AND `tracking_status` = 'Paused';

    CALL `sp_vp_order_tracking_get_for_vendor`(p_vendor, p_order_id);
END$$

DROP PROCEDURE IF EXISTS `sp_vp_order_tracking_stop`$$
CREATE PROCEDURE `sp_vp_order_tracking_stop`(
    IN p_vendor BIGINT,
    IN p_order_id BIGINT
)
BEGIN
    DECLARE v_now DATETIME(6);
    SET v_now = UTC_TIMESTAMP(6);

    UPDATE `vendor_order_dispatches`
       SET `tracking_status` = 'Tracking Stopped',
           `tracking_stopped_at` = v_now,
           `updated_at` = v_now
     WHERE `order_id` = p_order_id AND `vendor_id` = p_vendor;

    CALL `sp_vp_order_tracking_get_for_vendor`(p_vendor, p_order_id);
END$$

DROP PROCEDURE IF EXISTS `sp_vp_order_tracking_push_location`$$
CREATE PROCEDURE `sp_vp_order_tracking_push_location`(
    IN p_vendor BIGINT,
    IN p_order_id BIGINT,
    IN p_session_id VARCHAR(64),
    IN p_lat DECIMAL(10,7),
    IN p_lng DECIMAL(10,7)
)
BEGIN
    DECLARE v_status VARCHAR(40);
    DECLARE v_active_session VARCHAR(64);
    DECLARE v_now DATETIME(6);
    SET v_now = UTC_TIMESTAMP(6);

    IF p_lat IS NULL OR p_lat < -90 OR p_lat > 90 OR p_lng IS NULL OR p_lng < -180 OR p_lng > 180 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '400|Invalid GPS coordinates.';
    END IF;

    SELECT `tracking_status`, `tracking_session_id`
      INTO v_status, v_active_session
      FROM `vendor_order_dispatches`
     WHERE `order_id` = p_order_id AND `vendor_id` = p_vendor
     LIMIT 1;

    IF v_status IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '404|Dispatch record not found.';
    END IF;

    IF v_status <> 'Live Tracking' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '409|Live tracking is not active for this order.';
    END IF;

    IF p_session_id IS NOT NULL AND p_session_id <> '' AND v_active_session IS NOT NULL AND p_session_id <> v_active_session THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '409|Tracking session mismatch.';
    END IF;

    UPDATE `vendor_order_dispatches`
       SET `last_latitude` = p_lat,
           `last_longitude` = p_lng,
           `last_location_at` = v_now,
           `updated_at` = v_now
     WHERE `order_id` = p_order_id AND `vendor_id` = p_vendor;

    INSERT INTO `vendor_order_tracking_points` (
        `order_id`, `tracking_session_id`, `latitude`, `longitude`, `recorded_at`
    ) VALUES (
        p_order_id, COALESCE(v_active_session, p_session_id, ''), p_lat, p_lng, v_now
    );

    CALL `sp_vp_order_tracking_get_for_vendor`(p_vendor, p_order_id);
END$$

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
        d.`delivered_at`,
        d.`receiving_remarks`
    FROM `vp_sales` s
    LEFT JOIN `vendor_order_dispatches` d ON d.`order_id` = s.`id`
    WHERE s.`id` = p_order_id
      AND s.`customer_user_id` = p_customer_user_id
    LIMIT 1;
END$$

DELIMITER ;
