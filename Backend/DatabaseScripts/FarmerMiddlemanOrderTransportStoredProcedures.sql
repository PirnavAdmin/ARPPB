-- ============================================================================
-- ARPPB: Farmer Portal -> Middleman Orders Transport & Live Vehicle Tracking
-- Script: FarmerMiddlemanOrderTransportStoredProcedures.sql
-- ============================================================================

CREATE TABLE IF NOT EXISTS `farmer_middleman_order_dispatches` (
    `id` BIGINT NOT NULL AUTO_INCREMENT,
    `order_id` BIGINT NOT NULL,
    `order_code` VARCHAR(64) NULL,
    `farmer_user_id` BIGINT NOT NULL,
    `transporter_name` VARCHAR(150) NOT NULL,
    `vehicle_number` VARCHAR(40) NOT NULL,
    `driver_name` VARCHAR(120) NOT NULL,
    `driver_contact` VARCHAR(20) NOT NULL,
    `lr_number` VARCHAR(80) NOT NULL,
    `dispatch_date` DATE NOT NULL,
    `expected_delivery_date` DATE NOT NULL,
    `transport_charges` DECIMAL(14,2) NOT NULL DEFAULT 0.00,
    `notes` VARCHAR(500) NULL,
    `shipment_status` VARCHAR(40) NOT NULL DEFAULT 'Transport Details Added',
    `details_saved_at` DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
    `dispatched_at` DATETIME(6) NULL,
    `delivered_at` DATETIME(6) NULL,
    `tracking_status` VARCHAR(40) NOT NULL DEFAULT 'Tracking Not Started',
    `tracking_session_id` VARCHAR(64) NULL,
    `tracking_started_at` DATETIME(6) NULL,
    `tracking_paused_at` DATETIME(6) NULL,
    `tracking_stopped_at` DATETIME(6) NULL,
    `last_latitude` DECIMAL(10,7) NULL,
    `last_longitude` DECIMAL(10,7) NULL,
    `last_location_at` DATETIME(6) NULL,
    `created_at` DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
    `updated_at` DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6) ON UPDATE CURRENT_TIMESTAMP(6),
    PRIMARY KEY (`id`),
    UNIQUE KEY `ux_fmod_order_id` (`order_id`),
    KEY `ix_fmod_farmer` (`farmer_user_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS `farmer_middleman_order_tracking_points` (
    `id` BIGINT NOT NULL AUTO_INCREMENT,
    `order_id` BIGINT NOT NULL,
    `tracking_session_id` VARCHAR(64) NOT NULL,
    `latitude` DECIMAL(10,7) NOT NULL,
    `longitude` DECIMAL(10,7) NOT NULL,
    `recorded_at` DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
    PRIMARY KEY (`id`),
    KEY `ix_fmotp_order_session` (`order_id`, `tracking_session_id`, `recorded_at`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

DELIMITER $$

DROP PROCEDURE IF EXISTS `sp_fm_order_dispatch_get`$$
CREATE PROCEDURE `sp_fm_order_dispatch_get`(
    IN p_farmer_user_id BIGINT,
    IN p_order_id BIGINT
)
BEGIN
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
        d.`last_location_at`
    FROM `farmer_middleman_order_dispatches` d
    WHERE d.`order_id` = p_order_id
      AND d.`farmer_user_id` = p_farmer_user_id
    LIMIT 1;
END$$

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
        p_order_id, p_order_code, p_farmer_user_id,
        p_transporter, p_vehicle, p_driver, p_contact,
        p_lr, p_dispatch_date, p_expected_date, p_charges,
        p_notes, 'Transport Details Added', NOW(6)
    )
    ON DUPLICATE KEY UPDATE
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

DROP PROCEDURE IF EXISTS `sp_fm_order_dispatch_mark_dispatched`$$
CREATE PROCEDURE `sp_fm_order_dispatch_mark_dispatched`(
    IN p_farmer_user_id BIGINT,
    IN p_order_id BIGINT
)
BEGIN
    UPDATE `farmer_middleman_order_dispatches`
    SET `shipment_status` = 'Dispatched',
        `dispatched_at` = COALESCE(`dispatched_at`, NOW(6)),
        `updated_at` = NOW(6)
    WHERE `order_id` = p_order_id
      AND `farmer_user_id` = p_farmer_user_id
      AND `shipment_status` <> 'Delivered';

    CALL `sp_fm_order_dispatch_get`(p_farmer_user_id, p_order_id);
END$$

DROP PROCEDURE IF EXISTS `sp_fm_order_dispatch_mark_delivered`$$
CREATE PROCEDURE `sp_fm_order_dispatch_mark_delivered`(
    IN p_farmer_user_id BIGINT,
    IN p_order_id BIGINT
)
BEGIN
    UPDATE `farmer_middleman_order_dispatches`
    SET `shipment_status` = 'Delivered',
        `delivered_at` = COALESCE(`delivered_at`, NOW(6)),
        `tracking_status` = CASE WHEN `tracking_status` IN ('Live Tracking', 'Paused') THEN 'Tracking Stopped' ELSE `tracking_status` END,
        `tracking_stopped_at` = COALESCE(`tracking_stopped_at`, NOW(6)),
        `updated_at` = NOW(6)
    WHERE `order_id` = p_order_id
      AND `farmer_user_id` = p_farmer_user_id;

    CALL `sp_fm_order_dispatch_get`(p_farmer_user_id, p_order_id);
END$$

DROP PROCEDURE IF EXISTS `sp_fm_order_tracking_start`$$
CREATE PROCEDURE `sp_fm_order_tracking_start`(
    IN p_farmer_user_id BIGINT,
    IN p_order_id BIGINT,
    IN p_session_id VARCHAR(64)
)
BEGIN
    UPDATE `farmer_middleman_order_dispatches`
    SET `tracking_status` = 'Live Tracking',
        `tracking_session_id` = p_session_id,
        `tracking_started_at` = COALESCE(`tracking_started_at`, NOW(6)),
        `tracking_paused_at` = NULL,
        `tracking_stopped_at` = NULL,
        `updated_at` = NOW(6)
    WHERE `order_id` = p_order_id
      AND `farmer_user_id` = p_farmer_user_id;

    CALL `sp_fm_order_dispatch_get`(p_farmer_user_id, p_order_id);
END$$

DROP PROCEDURE IF EXISTS `sp_fm_order_tracking_pause`$$
CREATE PROCEDURE `sp_fm_order_tracking_pause`(
    IN p_farmer_user_id BIGINT,
    IN p_order_id BIGINT
)
BEGIN
    UPDATE `farmer_middleman_order_dispatches`
    SET `tracking_status` = 'Paused',
        `tracking_paused_at` = NOW(6),
        `updated_at` = NOW(6)
    WHERE `order_id` = p_order_id
      AND `farmer_user_id` = p_farmer_user_id
      AND `tracking_status` = 'Live Tracking';

    CALL `sp_fm_order_dispatch_get`(p_farmer_user_id, p_order_id);
END$$

DROP PROCEDURE IF EXISTS `sp_fm_order_tracking_resume`$$
CREATE PROCEDURE `sp_fm_order_tracking_resume`(
    IN p_farmer_user_id BIGINT,
    IN p_order_id BIGINT
)
BEGIN
    UPDATE `farmer_middleman_order_dispatches`
    SET `tracking_status` = 'Live Tracking',
        `tracking_paused_at` = NULL,
        `updated_at` = NOW(6)
    WHERE `order_id` = p_order_id
      AND `farmer_user_id` = p_farmer_user_id
      AND `tracking_status` = 'Paused';

    CALL `sp_fm_order_dispatch_get`(p_farmer_user_id, p_order_id);
END$$

DROP PROCEDURE IF EXISTS `sp_fm_order_tracking_stop`$$
CREATE PROCEDURE `sp_fm_order_tracking_stop`(
    IN p_farmer_user_id BIGINT,
    IN p_order_id BIGINT
)
BEGIN
    UPDATE `farmer_middleman_order_dispatches`
    SET `tracking_status` = 'Tracking Stopped',
        `tracking_stopped_at` = NOW(6),
        `updated_at` = NOW(6)
    WHERE `order_id` = p_order_id
      AND `farmer_user_id` = p_farmer_user_id
      AND `tracking_status` IN ('Live Tracking', 'Paused');

    CALL `sp_fm_order_dispatch_get`(p_farmer_user_id, p_order_id);
END$$

DROP PROCEDURE IF EXISTS `sp_fm_order_tracking_push_location`$$
CREATE PROCEDURE `sp_fm_order_tracking_push_location`(
    IN p_farmer_user_id BIGINT,
    IN p_order_id BIGINT,
    IN p_session_id VARCHAR(64),
    IN p_lat DECIMAL(10,7),
    IN p_lng DECIMAL(10,7)
)
BEGIN
    DECLARE v_active INT DEFAULT 0;

    SELECT COUNT(*) INTO v_active
    FROM `farmer_middleman_order_dispatches`
    WHERE `order_id` = p_order_id
      AND `farmer_user_id` = p_farmer_user_id
      AND `tracking_status` = 'Live Tracking';

    IF v_active > 0 THEN
        UPDATE `farmer_middleman_order_dispatches`
        SET `last_latitude` = p_lat,
            `last_longitude` = p_lng,
            `last_location_at` = NOW(6),
            `updated_at` = NOW(6)
        WHERE `order_id` = p_order_id
          AND `farmer_user_id` = p_farmer_user_id;

        INSERT INTO `farmer_middleman_order_tracking_points` (
            `order_id`, `tracking_session_id`, `latitude`, `longitude`, `recorded_at`
        )
        VALUES (
            p_order_id, COALESCE(p_session_id, ''), p_lat, p_lng, NOW(6)
        );
    END IF;

    CALL `sp_fm_order_dispatch_get`(p_farmer_user_id, p_order_id);
END$$

DELIMITER ;
