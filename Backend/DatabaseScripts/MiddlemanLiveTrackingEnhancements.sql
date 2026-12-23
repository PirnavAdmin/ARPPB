-- ============================================================================
-- ARPPB: Middleman Live Vehicle Tracking, Destination & Ownership Procedures
-- Script: MiddlemanLiveTrackingEnhancements.sql
-- ============================================================================

DELIMITER $$

DROP PROCEDURE IF EXISTS `sp_mc_order_destination_get`$$
CREATE PROCEDURE `sp_mc_order_destination_get`(
    IN p_middleman_user_id BIGINT,
    IN p_sale_id BIGINT
)
BEGIN
    DECLARE v_customer_id BIGINT DEFAULT NULL;
    DECLARE v_address VARCHAR(500) DEFAULT NULL;

    SELECT
        COALESCE(
            d.`customer_id`,
            CASE
                WHEN ms.`buyer_id` REGEXP '^[0-9]+$' THEN CAST(ms.`buyer_id` AS UNSIGNED)
                ELSE NULL
            END
        ),
        NULLIF(TRIM(COALESCE(ms.`delivery_address`, '')), '')
    INTO v_customer_id, v_address
    FROM `middleman_sales` ms
    LEFT JOIN `middleman_customer_order_dispatches` d
        ON d.`sale_id` = ms.`id`
       AND d.`middleman_user_id` = p_middleman_user_id
    WHERE ms.`id` = p_sale_id
      AND ms.`middleman_id` = p_middleman_user_id
      AND ms.`buyer_type` = 'Customer'
    LIMIT 1;

    IF v_customer_id IS NULL THEN
        SELECT d.`customer_id`
        INTO v_customer_id
        FROM `middleman_customer_order_dispatches` d
        WHERE d.`sale_id` = p_sale_id
          AND d.`middleman_user_id` = p_middleman_user_id
        LIMIT 1;
    END IF;

    SELECT
        p_sale_id AS `order_id`,
        v_customer_id AS `customer_id`,
        COALESCE(
            v_address,
            (
                SELECT NULLIF(TRIM(CONCAT_WS(', ',
                    NULLIF(TRIM(cda.`FullAddress`), ''),
                    NULLIF(TRIM(cda.`District`), ''),
                    NULLIF(TRIM(cda.`State`), ''),
                    NULLIF(TRIM(cda.`PinCode`), '')
                )), '')
                FROM `customer_delivery_addresses` cda
                WHERE cda.`UserId` = v_customer_id
                ORDER BY cda.`IsDefault` DESC, cda.`Id` DESC
                LIMIT 1
            )
        ) AS `delivery_address`,
        (
            SELECT cda.`latitude`
            FROM `customer_delivery_addresses` cda
            WHERE cda.`UserId` = v_customer_id
              AND cda.`latitude` IS NOT NULL
              AND cda.`longitude` IS NOT NULL
            ORDER BY cda.`IsDefault` DESC, cda.`Id` DESC
            LIMIT 1
        ) AS `delivery_latitude`,
        (
            SELECT cda.`longitude`
            FROM `customer_delivery_addresses` cda
            WHERE cda.`UserId` = v_customer_id
              AND cda.`latitude` IS NOT NULL
              AND cda.`longitude` IS NOT NULL
            ORDER BY cda.`IsDefault` DESC, cda.`Id` DESC
            LIMIT 1
        ) AS `delivery_longitude`;
END$$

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
        SELECT p.`vendor_id`
        INTO v_vendor_id
        FROM `vp_purchases` p
        WHERE p.`id` = p_purchase_id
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
              SELECT 1 FROM `vp_purchases` p
              WHERE p.`id` = p_purchase_id AND p.`vendor_id` = p_vendor_id
          )
      )
    LIMIT 1;
END$$

DROP PROCEDURE IF EXISTS `sp_mc_order_tracking_get_for_customer`$$
CREATE PROCEDURE `sp_mc_order_tracking_get_for_customer`(
    IN p_customer_id BIGINT,
    IN p_order_id BIGINT,
    IN p_raw_id VARCHAR(64),
    IN p_txn VARCHAR(64)
)
BEGIN
    SELECT
        d.`sale_id` AS `order_id`,
        COALESCE(d.`sale_code`, CONCAT('MM-', d.`sale_id`)) AS `order_code`,
        COALESCE(
            NULLIF(TRIM(ms.`delivery_address`), ''),
            (
                SELECT NULLIF(TRIM(CONCAT_WS(', ',
                    NULLIF(TRIM(cda.`FullAddress`), ''),
                    NULLIF(TRIM(cda.`District`), ''),
                    NULLIF(TRIM(cda.`State`), ''),
                    NULLIF(TRIM(cda.`PinCode`), '')
                )), '')
                FROM `customer_delivery_addresses` cda
                WHERE cda.`UserId` = p_customer_id
                ORDER BY cda.`IsDefault` DESC, cda.`Id` DESC
                LIMIT 1
            )
        ) AS `delivery_address`,
        (
            SELECT cda.`latitude`
            FROM `customer_delivery_addresses` cda
            WHERE cda.`UserId` = p_customer_id
              AND cda.`latitude` IS NOT NULL
              AND cda.`longitude` IS NOT NULL
            ORDER BY cda.`IsDefault` DESC, cda.`Id` DESC
            LIMIT 1
        ) AS `delivery_latitude`,
        (
            SELECT cda.`longitude`
            FROM `customer_delivery_addresses` cda
            WHERE cda.`UserId` = p_customer_id
              AND cda.`latitude` IS NOT NULL
              AND cda.`longitude` IS NOT NULL
            ORDER BY cda.`IsDefault` DESC, cda.`Id` DESC
            LIMIT 1
        ) AS `delivery_longitude`,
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
    FROM `middleman_customer_order_dispatches` d
    LEFT JOIN `middleman_sales` ms ON ms.`id` = d.`sale_id`
    WHERE (
            d.`customer_id` = p_customer_id
            OR (ms.`id` IS NOT NULL AND ms.`buyer_type` = 'Customer' AND ms.`buyer_id` = CAST(p_customer_id AS CHAR))
          )
      AND (
            d.`sale_id` = p_order_id
            OR (d.`sale_code` IS NOT NULL AND (d.`sale_code` = p_raw_id OR (p_txn <> '' AND d.`sale_code` = p_txn)))
          )
    ORDER BY d.`id` DESC
    LIMIT 1;
END$$

DROP PROCEDURE IF EXISTS `sp_mc_order_tracking_points_get`$$
CREATE PROCEDURE `sp_mc_order_tracking_points_get`(
    IN p_sale_id BIGINT,
    IN p_session_id VARCHAR(64)
)
BEGIN
    SELECT `latitude`, `longitude`, `recorded_at`
    FROM `middleman_customer_order_tracking_points`
    WHERE `sale_id` = p_sale_id
      AND `tracking_session_id` = p_session_id
    ORDER BY `recorded_at` ASC
    LIMIT 500;
END$$

DROP PROCEDURE IF EXISTS `sp_hub_verify_order_tracking_owner`$$
CREATE PROCEDURE `sp_hub_verify_order_tracking_owner`(
    IN p_source VARCHAR(20),
    IN p_order_id BIGINT,
    IN p_user_id BIGINT
)
BEGIN
    DECLARE v_authorized TINYINT(1) DEFAULT 0;

    IF p_source = 'mc' THEN
        SELECT CASE
            WHEN EXISTS (
                SELECT 1
                FROM `middleman_customer_order_dispatches` d
                WHERE d.`sale_id` = p_order_id
                  AND (d.`customer_id` = p_user_id OR d.`middleman_user_id` = p_user_id)
            ) THEN 1
            WHEN EXISTS (
                SELECT 1
                FROM `middleman_sales` ms
                WHERE ms.`id` = p_order_id
                  AND ms.`buyer_type` = 'Customer'
                  AND (ms.`middleman_id` = p_user_id OR ms.`buyer_id` = CAST(p_user_id AS CHAR))
            ) THEN 1
            ELSE 0
        END INTO v_authorized;
    ELSEIF p_source = 'mv' THEN
        SELECT CASE
            WHEN EXISTS (
                SELECT 1
                FROM `middleman_vendor_order_dispatches` d
                LEFT JOIN `Vendors` v ON v.`Id` = d.`vendor_id`
                WHERE d.`purchase_id` = p_order_id
                  AND (d.`middleman_user_id` = p_user_id OR v.`UserId` = p_user_id)
            ) THEN 1
            WHEN EXISTS (
                SELECT 1
                FROM `vp_purchases` p
                JOIN `Vendors` v ON v.`Id` = p.`vendor_id`
                WHERE p.`id` = p_order_id
                  AND v.`UserId` = p_user_id
            ) THEN 1
            ELSE 0
        END INTO v_authorized;
    END IF;

    SELECT v_authorized AS `is_authorized`;
END$$

DELIMITER ;
