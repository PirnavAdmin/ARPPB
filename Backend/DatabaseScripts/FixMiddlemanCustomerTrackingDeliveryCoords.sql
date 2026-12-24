-- ============================================================================
-- Fix Middleman-to-Customer Tracking Result Set Columns & Destination SP
-- Adds delivery_latitude, delivery_longitude, receiving_remarks to
-- sp_mc_order_tracking_get_for_customer and creates sp_mc_order_destination_get
-- using actual lowercase column names on customer_delivery_addresses.
-- ============================================================================

USE `u819242402_arppb`;

DELIMITER $$

DROP PROCEDURE IF EXISTS `sp_mc_order_tracking_get_for_customer`$$
CREATE PROCEDURE `sp_mc_order_tracking_get_for_customer`(
    IN p_customer_user_id BIGINT,
    IN p_sale_id BIGINT,
    IN p_order_code VARCHAR(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_txn_code VARCHAR(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
)
BEGIN
    DECLARE v_code VARCHAR(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT TRIM(COALESCE(p_order_code, ''));
    DECLARE v_txn VARCHAR(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT TRIM(COALESCE(p_txn_code, ''));
    DECLARE v_resolved_id BIGINT DEFAULT NULL;
    DECLARE v_resolved_code VARCHAR(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_delivery_address VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL;

    -- Resolve customer-owned Middleman order from vp_sales (vendor_id = 0, middleman_id > 0) first
    SELECT v.`id`, v.`order_code`, v.`delivery_address`
      INTO v_resolved_id, v_resolved_code, v_delivery_address
      FROM `vp_sales` v
     WHERE v.`customer_user_id` = p_customer_user_id
       AND v.`vendor_id` = 0
       AND COALESCE(v.`middleman_id`, 0) > 0
       AND (
           (v_code <> '' AND (LOWER(TRIM(v.`order_code`)) COLLATE utf8mb4_unicode_ci = LOWER(v_code) COLLATE utf8mb4_unicode_ci
                              OR LOWER(TRIM(v.`sale_code`)) COLLATE utf8mb4_unicode_ci = LOWER(v_code) COLLATE utf8mb4_unicode_ci))
           OR (v_txn <> '' AND LOWER(TRIM(v.`sale_code`)) COLLATE utf8mb4_unicode_ci = LOWER(v_txn) COLLATE utf8mb4_unicode_ci)
           OR (p_sale_id > 0 AND v.`id` = p_sale_id)
       )
     ORDER BY
       CASE
         WHEN v_code <> '' AND LOWER(TRIM(v.`order_code`)) COLLATE utf8mb4_unicode_ci = LOWER(v_code) COLLATE utf8mb4_unicode_ci THEN 0
         WHEN v_txn <> '' AND LOWER(TRIM(v.`sale_code`)) COLLATE utf8mb4_unicode_ci = LOWER(v_txn) COLLATE utf8mb4_unicode_ci THEN 1
         ELSE 2
       END,
       v.`id` DESC
     LIMIT 1;

    -- Fallback to direct middleman_sales customer order if not in vp_sales
    IF v_resolved_id IS NULL THEN
        SELECT ms.`id`, ms.`sale_code`, ms.`delivery_address`
          INTO v_resolved_id, v_resolved_code, v_delivery_address
          FROM `middleman_sales` ms
          LEFT JOIN `Customers` c
            ON LOWER(TRIM(c.`CustomerCode`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(ms.`buyer_id`)) COLLATE utf8mb4_unicode_ci
         WHERE LOWER(COALESCE(ms.`buyer_type`, '')) = 'customer'
           AND (c.`UserId` = p_customer_user_id OR ms.`buyer_id` COLLATE utf8mb4_unicode_ci = CAST(p_customer_user_id AS CHAR) COLLATE utf8mb4_unicode_ci)
           AND (
               (v_code <> '' AND LOWER(TRIM(ms.`sale_code`)) COLLATE utf8mb4_unicode_ci = LOWER(v_code) COLLATE utf8mb4_unicode_ci)
               OR (v_txn <> '' AND LOWER(TRIM(ms.`sale_code`)) COLLATE utf8mb4_unicode_ci = LOWER(v_txn) COLLATE utf8mb4_unicode_ci)
               OR (p_sale_id > 0 AND ms.`id` = p_sale_id)
           )
         ORDER BY
           CASE
             WHEN v_code <> '' AND LOWER(TRIM(ms.`sale_code`)) COLLATE utf8mb4_unicode_ci = LOWER(v_code) COLLATE utf8mb4_unicode_ci THEN 0
             ELSE 1
           END,
           ms.`id` DESC
         LIMIT 1;
    END IF;

    SELECT
        d.`sale_id` AS `order_id`,
        COALESCE(NULLIF(TRIM(d.`sale_code`), ''), v_resolved_code, CONCAT('MM-', d.`sale_id`)) AS `order_code`,
        COALESCE(
            NULLIF(TRIM(v_delivery_address), ''),
            (
                SELECT NULLIF(TRIM(CONCAT_WS(', ',
                    NULLIF(TRIM(cda.`full_address`), ''),
                    NULLIF(TRIM(cda.`district`), ''),
                    NULLIF(TRIM(cda.`state`), ''),
                    NULLIF(TRIM(cda.`pin_code`), '')
                )), '')
                FROM `customer_delivery_addresses` cda
                WHERE cda.`user_id` = p_customer_user_id
                ORDER BY cda.`is_default` DESC, cda.`id` DESC
                LIMIT 1
            )
        ) AS `delivery_address`,
        (
            SELECT cda.`latitude`
            FROM `customer_delivery_addresses` cda
            WHERE cda.`user_id` = p_customer_user_id
              AND cda.`latitude` IS NOT NULL
              AND cda.`longitude` IS NOT NULL
            ORDER BY cda.`is_default` DESC, cda.`id` DESC
            LIMIT 1
        ) AS `delivery_latitude`,
        (
            SELECT cda.`longitude`
            FROM `customer_delivery_addresses` cda
            WHERE cda.`user_id` = p_customer_user_id
              AND cda.`latitude` IS NOT NULL
              AND cda.`longitude` IS NOT NULL
            ORDER BY cda.`is_default` DESC, cda.`id` DESC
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
        d.`details_saved_at`,
        d.`dispatched_at`,
        d.`delivered_at`,
        d.`receiving_remarks`
    FROM `middleman_customer_order_dispatches` d
    WHERE (
            d.`customer_id` = p_customer_user_id
            OR (d.`customer_id` = 0 AND v_resolved_id IS NOT NULL)
          )
      AND (
            (v_resolved_code IS NOT NULL AND LOWER(TRIM(d.`sale_code`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_resolved_code)) COLLATE utf8mb4_unicode_ci)
            OR (v_code <> '' AND LOWER(TRIM(d.`sale_code`)) COLLATE utf8mb4_unicode_ci = LOWER(v_code) COLLATE utf8mb4_unicode_ci)
            OR (v_txn <> '' AND LOWER(TRIM(d.`sale_code`)) COLLATE utf8mb4_unicode_ci = LOWER(v_txn) COLLATE utf8mb4_unicode_ci)
            OR (COALESCE(v_resolved_id, p_sale_id) > 0 AND d.`sale_id` = COALESCE(v_resolved_id, p_sale_id))
          )
    ORDER BY
        CASE
            WHEN v_resolved_code IS NOT NULL AND LOWER(TRIM(d.`sale_code`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_resolved_code)) COLLATE utf8mb4_unicode_ci THEN 0
            WHEN v_code <> '' AND LOWER(TRIM(d.`sale_code`)) COLLATE utf8mb4_unicode_ci = LOWER(v_code) COLLATE utf8mb4_unicode_ci THEN 1
            ELSE 2
        END,
        d.`id` DESC
    LIMIT 1;
END$$

DROP PROCEDURE IF EXISTS `sp_mc_order_destination_get`$$
CREATE PROCEDURE `sp_mc_order_destination_get`(
    IN p_middleman_user_id BIGINT,
    IN p_sale_id BIGINT
)
BEGIN
    DECLARE v_customer_id BIGINT DEFAULT NULL;
    DECLARE v_address VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL;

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
      AND LOWER(COALESCE(ms.`buyer_type`, '')) = 'customer'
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
                    NULLIF(TRIM(cda.`full_address`), ''),
                    NULLIF(TRIM(cda.`district`), ''),
                    NULLIF(TRIM(cda.`state`), ''),
                    NULLIF(TRIM(cda.`pin_code`), '')
                )), '')
                FROM `customer_delivery_addresses` cda
                WHERE cda.`user_id` = v_customer_id
                ORDER BY cda.`is_default` DESC, cda.`id` DESC
                LIMIT 1
            )
        ) AS `delivery_address`,
        (
            SELECT cda.`latitude`
            FROM `customer_delivery_addresses` cda
            WHERE cda.`user_id` = v_customer_id
              AND cda.`latitude` IS NOT NULL
              AND cda.`longitude` IS NOT NULL
            ORDER BY cda.`is_default` DESC, cda.`id` DESC
            LIMIT 1
        ) AS `delivery_latitude`,
        (
            SELECT cda.`longitude`
            FROM `customer_delivery_addresses` cda
            WHERE cda.`user_id` = v_customer_id
              AND cda.`latitude` IS NOT NULL
              AND cda.`longitude` IS NOT NULL
            ORDER BY cda.`is_default` DESC, cda.`id` DESC
            LIMIT 1
        ) AS `delivery_longitude`;
END$$

DELIMITER ;
