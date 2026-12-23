-- ============================================================================
-- Fix Middleman-to-Vendor Transport, Collation Mismatch & Destination SPs
-- Target DB: u819242402_arppb (MariaDB / MySQL)
-- ============================================================================

USE `u819242402_arppb`;

DELIMITER $$

-- 1. Fix collation mismatch on p_session_id in sp_mv_order_tracking_points_get
DROP PROCEDURE IF EXISTS `sp_mv_order_tracking_points_get`$$
CREATE PROCEDURE `sp_mv_order_tracking_points_get`(
    IN p_purchase_id BIGINT,
    IN p_session_id VARCHAR(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
)
BEGIN
    SELECT
        `latitude`,
        `longitude`,
        `recorded_at`
    FROM `middleman_vendor_order_tracking_points`
    WHERE `purchase_id` = p_purchase_id
      AND `tracking_session_id` = p_session_id COLLATE utf8mb4_unicode_ci
    ORDER BY `recorded_at` ASC
    LIMIT 200;
END$$

-- 2. Fix collation on p_session_id in sp_mv_order_tracking_start
DROP PROCEDURE IF EXISTS `sp_mv_order_tracking_start`$$
CREATE PROCEDURE `sp_mv_order_tracking_start`(
    IN p_middleman_user_id BIGINT,
    IN p_purchase_id BIGINT,
    IN p_session_id VARCHAR(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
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
      AND `middleman_user_id` = p_middleman_user_id;

    IF ROW_COUNT() = 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '400|Please save transport details before starting live tracking.';
    END IF;

    CALL `sp_mv_order_dispatch_get`(p_middleman_user_id, p_purchase_id);
END$$

-- 3. Fix collation on p_session_id in sp_mv_order_tracking_push_location
DROP PROCEDURE IF EXISTS `sp_mv_order_tracking_push_location`$$
CREATE PROCEDURE `sp_mv_order_tracking_push_location`(
    IN p_middleman_user_id BIGINT,
    IN p_purchase_id BIGINT,
    IN p_session_id VARCHAR(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_lat DECIMAL(10,7),
    IN p_lng DECIMAL(10,7)
)
BEGIN
    DECLARE v_session_id VARCHAR(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL;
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
          AND `middleman_user_id` = p_middleman_user_id
          AND `tracking_status` = 'Live Tracking';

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

-- 4. Fix collation on string parameters in sp_mv_order_dispatch_upsert
DROP PROCEDURE IF EXISTS `sp_mv_order_dispatch_upsert`$$
CREATE PROCEDURE `sp_mv_order_dispatch_upsert`(
    IN p_middleman_user_id BIGINT,
    IN p_purchase_id BIGINT,
    IN p_purchase_code VARCHAR(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_vendor_id BIGINT,
    IN p_transporter VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_vehicle VARCHAR(40) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_driver VARCHAR(120) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_contact VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_lr VARCHAR(80) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_dispatch_date DATE,
    IN p_expected_date DATE,
    IN p_charges DECIMAL(14,2),
    IN p_notes VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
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

-- 5. Fix sp_mv_order_vendor_confirm_receipt (collation + MiddlemanNotifications table)
DROP PROCEDURE IF EXISTS `sp_mv_order_vendor_confirm_receipt`$$
CREATE PROCEDURE `sp_mv_order_vendor_confirm_receipt`(
    IN p_vendor_id BIGINT,
    IN p_purchase_id BIGINT,
    IN p_remarks VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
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

    INSERT INTO `MiddlemanNotifications` (
        `UserId`, `Title`, `Description`, `Category`, `Priority`,
        `ActorName`, `ReferenceNumber`, `ModuleUrl`, `IsRead`, `CreatedAt`
    )
    SELECT d.`middleman_user_id`,
           CONCAT('Goods Received - ', COALESCE(d.`purchase_code`, CAST(p_purchase_id AS CHAR))),
           CONCAT('Vendor confirmed goods receipt for order ', COALESCE(d.`purchase_code`, CAST(p_purchase_id AS CHAR)), '.'),
           'Sales', 'Medium', NULL, COALESCE(d.`purchase_code`, CAST(p_purchase_id AS CHAR)),
           '/middleman/vendor-sales', 0, NOW(6)
      FROM `middleman_vendor_order_dispatches` d
     WHERE d.`purchase_id` = p_purchase_id
       AND d.`vendor_id` = p_vendor_id
     LIMIT 1;

    CALL `sp_mv_order_tracking_get_for_vendor`(p_vendor_id, p_purchase_id);
END$$

-- 6. Create/fix sp_mv_order_destination_get (using vendor_middleman_purchases + vendor_middlemen)
DROP PROCEDURE IF EXISTS `sp_mv_order_destination_get`$$
CREATE PROCEDURE `sp_mv_order_destination_get`(
    IN p_middleman_user_id BIGINT,
    IN p_purchase_id BIGINT
)
BEGIN
    DECLARE v_vendor_id BIGINT DEFAULT NULL;

    SELECT d.`vendor_id`
      INTO v_vendor_id
      FROM `middleman_vendor_order_dispatches` d
     WHERE d.`purchase_id` = p_purchase_id
       AND d.`middleman_user_id` = p_middleman_user_id
     LIMIT 1;

    IF v_vendor_id IS NULL THEN
        SELECT m.`VendorId`
          INTO v_vendor_id
          FROM `vendor_middleman_purchases` p
          INNER JOIN `vendor_middlemen` m ON m.`Id` = p.`MiddlemanId`
         WHERE p.`Id` = p_purchase_id
         LIMIT 1;
    END IF;

    SELECT
        p_purchase_id AS `purchase_id`,
        v_vendor_id AS `vendor_id`,
        (
            SELECT NULLIF(TRIM(CONCAT_WS(', ',
                NULLIF(TRIM(vp.`business_address`), ''),
                NULLIF(TRIM(vp.`district`), ''),
                NULLIF(TRIM(vp.`state`), ''),
                NULLIF(TRIM(vp.`pin_code`), '')
            )), '')
            FROM `vendor_profiles` vp
            WHERE vp.`vendor_id` = v_vendor_id
            LIMIT 1
        ) AS `delivery_address`,
        (
            SELECT vp.`Latitude`
            FROM `vendor_profiles` vp
            WHERE vp.`vendor_id` = v_vendor_id
            LIMIT 1
        ) AS `delivery_latitude`,
        (
            SELECT vp.`Longitude`
            FROM `vendor_profiles` vp
            WHERE vp.`vendor_id` = v_vendor_id
            LIMIT 1
        ) AS `delivery_longitude`;
END$$

-- 7. Create/fix sp_mv_order_destination_get_for_vendor (using vendor_middleman_purchases + vendor_middlemen)
DROP PROCEDURE IF EXISTS `sp_mv_order_destination_get_for_vendor`$$
CREATE PROCEDURE `sp_mv_order_destination_get_for_vendor`(
    IN p_vendor_id BIGINT,
    IN p_purchase_id BIGINT
)
BEGIN
    SELECT
        p_purchase_id AS `purchase_id`,
        p_vendor_id AS `vendor_id`,
        NULLIF(TRIM(CONCAT_WS(', ',
            NULLIF(TRIM(vp.`business_address`), ''),
            NULLIF(TRIM(vp.`district`), ''),
            NULLIF(TRIM(vp.`state`), ''),
            NULLIF(TRIM(vp.`pin_code`), '')
        )), '') AS `delivery_address`,
        vp.`Latitude` AS `delivery_latitude`,
        vp.`Longitude` AS `delivery_longitude`
    FROM `vendor_profiles` vp
    WHERE vp.`vendor_id` = p_vendor_id
      AND (
          EXISTS (
              SELECT 1 FROM `middleman_vendor_order_dispatches` d
              WHERE d.`purchase_id` = p_purchase_id AND d.`vendor_id` = p_vendor_id
          )
          OR EXISTS (
              SELECT 1 FROM `vendor_middleman_purchases` p
              INNER JOIN `vendor_middlemen` m ON m.`Id` = p.`MiddlemanId`
              WHERE p.`Id` = p_purchase_id AND m.`VendorId` = p_vendor_id
          )
      )
    LIMIT 1;
END$$

DELIMITER ;
