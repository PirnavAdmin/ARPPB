-- ============================================================================
-- ARPPB: Middleman <-> Vendor Purchase Transport & Live Vehicle Tracking
-- Script: MiddlemanVendorOrderTransportStoredProcedures.sql
-- ============================================================================

CREATE TABLE IF NOT EXISTS `middleman_vendor_order_dispatches` (
    `id` BIGINT NOT NULL AUTO_INCREMENT,
    `purchase_id` BIGINT NOT NULL,
    `purchase_code` VARCHAR(64) NULL,
    `middleman_user_id` BIGINT NOT NULL,
    `vendor_id` BIGINT NOT NULL,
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
    `receiving_remarks` VARCHAR(500) NULL,
    `received_by_vendor_id` BIGINT NULL,
    `created_at` DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
    `updated_at` DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6) ON UPDATE CURRENT_TIMESTAMP(6),
    PRIMARY KEY (`id`),
    UNIQUE KEY `ux_mvod_purchase_id` (`purchase_id`),
    KEY `ix_mvod_middleman` (`middleman_user_id`),
    KEY `ix_mvod_vendor` (`vendor_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS `middleman_vendor_order_tracking_points` (
    `id` BIGINT NOT NULL AUTO_INCREMENT,
    `purchase_id` BIGINT NOT NULL,
    `tracking_session_id` VARCHAR(64) NOT NULL,
    `latitude` DECIMAL(10,7) NOT NULL,
    `longitude` DECIMAL(10,7) NOT NULL,
    `recorded_at` DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
    PRIMARY KEY (`id`),
    KEY `ix_mvotp_purchase_session` (`purchase_id`, `tracking_session_id`, `recorded_at`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

DELIMITER $$

DROP PROCEDURE IF EXISTS `sp_mv_order_dispatch_get`$$
CREATE PROCEDURE `sp_mv_order_dispatch_get`(
    IN p_middleman_user_id BIGINT,
    IN p_purchase_id BIGINT
)
BEGIN
    SELECT
        d.`id`,
        d.`purchase_id`,
        d.`purchase_code`,
        d.`middleman_user_id`,
        d.`vendor_id`,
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
        d.`received_by_vendor_id`,
        d.`created_at`,
        d.`updated_at`
    FROM `middleman_vendor_order_dispatches` d
    WHERE d.`purchase_id` = p_purchase_id
      AND d.`middleman_user_id` = p_middleman_user_id
    LIMIT 1;
END$$

DROP PROCEDURE IF EXISTS `sp_mv_order_dispatch_upsert`$$
CREATE PROCEDURE `sp_mv_order_dispatch_upsert`(
    IN p_middleman_user_id BIGINT,
    IN p_purchase_id BIGINT,
    IN p_purchase_code VARCHAR(64),
    IN p_vendor_id BIGINT,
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
    INSERT INTO `middleman_vendor_order_dispatches` (
        `purchase_id`, `purchase_code`, `middleman_user_id`, `vendor_id`,
        `transporter_name`, `vehicle_number`, `driver_name`, `driver_contact`,
        `lr_number`, `dispatch_date`, `expected_delivery_date`, `transport_charges`,
        `notes`, `shipment_status`, `details_saved_at`
    )
    VALUES (
        p_purchase_id, p_purchase_code, p_middleman_user_id, p_vendor_id,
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

    CALL `sp_mv_order_dispatch_get`(p_middleman_user_id, p_purchase_id);
END$$

DROP PROCEDURE IF EXISTS `sp_mv_order_dispatch_mark_dispatched`$$
CREATE PROCEDURE `sp_mv_order_dispatch_mark_dispatched`(
    IN p_middleman_user_id BIGINT,
    IN p_purchase_id BIGINT
)
BEGIN
    UPDATE `middleman_vendor_order_dispatches`
    SET `shipment_status` = 'Dispatched',
        `dispatched_at` = COALESCE(`dispatched_at`, NOW(6)),
        `updated_at` = NOW(6)
    WHERE `purchase_id` = p_purchase_id
      AND `middleman_user_id` = p_middleman_user_id
      AND `shipment_status` <> 'Delivered';

    CALL `sp_mv_order_dispatch_get`(p_middleman_user_id, p_purchase_id);
END$$

DROP PROCEDURE IF EXISTS `sp_mv_order_tracking_start`$$
CREATE PROCEDURE `sp_mv_order_tracking_start`(
    IN p_middleman_user_id BIGINT,
    IN p_purchase_id BIGINT,
    IN p_session_id VARCHAR(64)
)
BEGIN
    UPDATE `middleman_vendor_order_dispatches`
    SET `tracking_status` = 'Live Tracking',
        `tracking_session_id` = p_session_id,
        `tracking_started_at` = COALESCE(`tracking_started_at`, NOW(6)),
        `tracking_paused_at` = NULL,
        `tracking_stopped_at` = NULL,
        `updated_at` = NOW(6)
    WHERE `purchase_id` = p_purchase_id
      AND `middleman_user_id` = p_middleman_user_id
      AND `shipment_status` = 'Dispatched';

    CALL `sp_mv_order_dispatch_get`(p_middleman_user_id, p_purchase_id);
END$$

DROP PROCEDURE IF EXISTS `sp_mv_order_tracking_pause`$$
CREATE PROCEDURE `sp_mv_order_tracking_pause`(
    IN p_middleman_user_id BIGINT,
    IN p_purchase_id BIGINT
)
BEGIN
    UPDATE `middleman_vendor_order_dispatches`
    SET `tracking_status` = 'Paused',
        `tracking_paused_at` = NOW(6),
        `updated_at` = NOW(6)
    WHERE `purchase_id` = p_purchase_id
      AND `middleman_user_id` = p_middleman_user_id
      AND `tracking_status` = 'Live Tracking';

    CALL `sp_mv_order_dispatch_get`(p_middleman_user_id, p_purchase_id);
END$$

DROP PROCEDURE IF EXISTS `sp_mv_order_tracking_resume`$$
CREATE PROCEDURE `sp_mv_order_tracking_resume`(
    IN p_middleman_user_id BIGINT,
    IN p_purchase_id BIGINT
)
BEGIN
    UPDATE `middleman_vendor_order_dispatches`
    SET `tracking_status` = 'Live Tracking',
        `tracking_paused_at` = NULL,
        `updated_at` = NOW(6)
    WHERE `purchase_id` = p_purchase_id
      AND `middleman_user_id` = p_middleman_user_id
      AND `tracking_status` = 'Paused';

    CALL `sp_mv_order_dispatch_get`(p_middleman_user_id, p_purchase_id);
END$$

DROP PROCEDURE IF EXISTS `sp_mv_order_tracking_stop`$$
CREATE PROCEDURE `sp_mv_order_tracking_stop`(
    IN p_middleman_user_id BIGINT,
    IN p_purchase_id BIGINT
)
BEGIN
    UPDATE `middleman_vendor_order_dispatches`
    SET `tracking_status` = 'Tracking Stopped',
        `tracking_stopped_at` = NOW(6),
        `updated_at` = NOW(6)
    WHERE `purchase_id` = p_purchase_id
      AND `middleman_user_id` = p_middleman_user_id
      AND `tracking_status` IN ('Live Tracking', 'Paused');

    CALL `sp_mv_order_dispatch_get`(p_middleman_user_id, p_purchase_id);
END$$

DROP PROCEDURE IF EXISTS `sp_mv_order_tracking_push_location`$$
CREATE PROCEDURE `sp_mv_order_tracking_push_location`(
    IN p_middleman_user_id BIGINT,
    IN p_purchase_id BIGINT,
    IN p_session_id VARCHAR(64),
    IN p_lat DECIMAL(10,7),
    IN p_lng DECIMAL(10,7)
)
BEGIN
    DECLARE v_active INT DEFAULT 0;

    SELECT COUNT(*) INTO v_active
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
            p_purchase_id, COALESCE(p_session_id, ''), p_lat, p_lng, NOW(6)
        );
    END IF;

    CALL `sp_mv_order_dispatch_get`(p_middleman_user_id, p_purchase_id);
END$$

DROP PROCEDURE IF EXISTS `sp_mv_order_tracking_get_for_vendor`$$
CREATE PROCEDURE `sp_mv_order_tracking_get_for_vendor`(
    IN p_vendor_id BIGINT,
    IN p_purchase_id BIGINT
)
BEGIN
    SELECT
        d.`id`,
        d.`purchase_id`,
        d.`purchase_code`,
        d.`middleman_user_id`,
        d.`vendor_id`,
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
        d.`received_by_vendor_id`
    FROM `middleman_vendor_order_dispatches` d
    WHERE d.`purchase_id` = p_purchase_id
      AND d.`vendor_id` = p_vendor_id
    LIMIT 1;
END$$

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

    CALL `sp_mv_order_tracking_get_for_vendor`(p_vendor_id, p_purchase_id);
END$$

DELIMITER ;
