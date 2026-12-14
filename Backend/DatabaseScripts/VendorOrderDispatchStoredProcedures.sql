-- ============================================================================
-- Vendor Portal: Customer Order Dispatch & Transport Management
-- ============================================================================

CREATE TABLE IF NOT EXISTS `vendor_order_dispatches` (
    `id` BIGINT NOT NULL AUTO_INCREMENT,
    `order_id` BIGINT NOT NULL,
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
    `created_at` DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
    `updated_at` DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6) ON UPDATE CURRENT_TIMESTAMP(6),
    PRIMARY KEY (`id`),
    UNIQUE KEY `ux_vendor_order_dispatches_order` (`order_id`),
    KEY `ix_vendor_order_dispatches_vendor` (`vendor_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

DELIMITER $$

DROP PROCEDURE IF EXISTS `sp_vp_order_dispatch_get`$$
CREATE PROCEDURE `sp_vp_order_dispatch_get`(
    IN p_vendor BIGINT,
    IN p_order_id BIGINT
)
BEGIN
    SELECT
        d.`id`,
        d.`order_id`,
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
        d.`created_at`,
        d.`updated_at`
    FROM `vendor_order_dispatches` d
    WHERE d.`order_id` = p_order_id
      AND d.`vendor_id` = p_vendor
    LIMIT 1;
END$$

DROP PROCEDURE IF EXISTS `sp_vp_order_dispatch_upsert`$$
CREATE PROCEDURE `sp_vp_order_dispatch_upsert`(
    IN p_vendor BIGINT,
    IN p_order_id BIGINT,
    IN p_transporter_name VARCHAR(150),
    IN p_vehicle_number VARCHAR(40),
    IN p_driver_name VARCHAR(120),
    IN p_driver_contact VARCHAR(20),
    IN p_lr_number VARCHAR(80),
    IN p_dispatch_date DATE,
    IN p_expected_delivery_date DATE,
    IN p_transport_charges DECIMAL(14,2),
    IN p_notes VARCHAR(500)
)
BEGIN
    DECLARE v_order_exists INT DEFAULT 0;
    DECLARE v_now DATETIME(6);
    SET v_now = UTC_TIMESTAMP(6);

    SELECT COUNT(*) INTO v_order_exists
      FROM `vp_sales`
     WHERE `id` = p_order_id
       AND `vendor_id` = p_vendor;

    IF v_order_exists = 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '404|Customer order not found for this vendor.';
    END IF;

    INSERT INTO `vendor_order_dispatches` (
        `order_id`, `vendor_id`, `transporter_name`, `vehicle_number`,
        `driver_name`, `driver_contact`, `lr_number`,
        `dispatch_date`, `expected_delivery_date`, `transport_charges`, `notes`,
        `shipment_status`, `details_saved_at`, `created_at`, `updated_at`
    ) VALUES (
        p_order_id, p_vendor, TRIM(p_transporter_name), UPPER(TRIM(p_vehicle_number)),
        TRIM(p_driver_name), TRIM(p_driver_contact), TRIM(p_lr_number),
        p_dispatch_date, p_expected_delivery_date, COALESCE(p_transport_charges, 0.00), NULLIF(TRIM(p_notes), ''),
        'Transport Details Added', v_now, v_now, v_now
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
        `shipment_status` = CASE
            WHEN `shipment_status` IN ('Dispatched', 'Delivered') THEN `shipment_status`
            ELSE 'Transport Details Added'
        END,
        `updated_at` = v_now;

    CALL `sp_vp_order_dispatch_get`(p_vendor, p_order_id);
END$$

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
    ELSE
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '400|Invalid shipment status.';
    END IF;

    CALL `sp_vp_order_dispatch_get`(p_vendor, p_order_id);
END$$

DELIMITER ;
