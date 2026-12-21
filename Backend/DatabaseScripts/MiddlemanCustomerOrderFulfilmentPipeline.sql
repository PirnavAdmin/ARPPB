-- ============================================================================
-- ARPPB: Middleman -> Customer 7-Stage Order Fulfilment Pipeline
-- Script: MiddlemanCustomerOrderFulfilmentPipeline.sql
-- Scope:  Middleman Portal -> Sales History -> Sales to Customers -> Order Details
-- Stages: New -> Confirmed -> Processing -> Packed -> Shipped -> Delivered -> Completed
-- ============================================================================

DELIMITER $$

-- ----------------------------------------------------------------------------
-- 1. Log a Middleman-to-Customer fulfilment stage event in vp_notifications
--    (vendor_id = 0, category = 'Middleman Order Update') and sync status
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_mc_order_log_fulfilment_event`$$
CREATE PROCEDURE `sp_mc_order_log_fulfilment_event`(
    IN p_order_identifier VARCHAR(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_status VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_note VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
)
BEGIN
    DECLARE v_clean_id VARCHAR(64) COLLATE utf8mb4_unicode_ci DEFAULT TRIM(COALESCE(p_order_identifier, ''));
    DECLARE v_clean_status VARCHAR(30) COLLATE utf8mb4_unicode_ci DEFAULT TRIM(COALESCE(p_status, ''));
    DECLARE v_order_code VARCHAR(64) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_vp_id BIGINT DEFAULT NULL;
    DECLARE v_ms_id BIGINT DEFAULT NULL;
    DECLARE v_now DATETIME(6) DEFAULT UTC_TIMESTAMP(6);

    IF v_clean_id <> '' AND v_clean_status <> '' THEN
        SELECT v.`id`, COALESCE(NULLIF(TRIM(v.`order_code`), ''), v.`sale_code`)
          INTO v_vp_id, v_order_code
          FROM `vp_sales` v
         WHERE v.`vendor_id` = 0
           AND COALESCE(v.`middleman_id`, 0) > 0
           AND (
               (v_clean_id REGEXP '^[0-9]+$' AND v.`id` = CAST(v_clean_id AS UNSIGNED))
               OR LOWER(TRIM(v.`order_code`)) COLLATE utf8mb4_unicode_ci = LOWER(v_clean_id) COLLATE utf8mb4_unicode_ci
               OR LOWER(TRIM(v.`sale_code`)) COLLATE utf8mb4_unicode_ci = LOWER(v_clean_id) COLLATE utf8mb4_unicode_ci
           )
         LIMIT 1;

        IF v_vp_id IS NOT NULL THEN
            IF v_clean_status IN ('Processing', 'Packed', 'Shipped', 'Delivered', 'Completed') THEN
                UPDATE `vp_sales`
                   SET `order_status` = v_clean_status,
                       `delivered_at` = IF(v_clean_status = 'Delivered', COALESCE(`delivered_at`, v_now), `delivered_at`),
                       `updated_at` = v_now
                 WHERE `id` = v_vp_id;
            END IF;
        ELSE
            SELECT ms.`id`, ms.`sale_code`
              INTO v_ms_id, v_order_code
              FROM `middleman_sales` ms
             WHERE LOWER(COALESCE(ms.`buyer_type`, '')) = 'customer'
               AND (
                   (v_clean_id REGEXP '^[0-9]+$' AND ms.`id` = CAST(v_clean_id AS UNSIGNED))
                   OR LOWER(TRIM(ms.`sale_code`)) COLLATE utf8mb4_unicode_ci = LOWER(v_clean_id) COLLATE utf8mb4_unicode_ci
               )
             LIMIT 1;

            IF v_ms_id IS NOT NULL AND v_clean_status IN ('Processing', 'Packed', 'Shipped', 'Delivered', 'Completed') THEN
                UPDATE `middleman_sales`
                   SET `status` = v_clean_status,
                       `updated_at` = v_now
                 WHERE `id` = v_ms_id;
            END IF;
        END IF;

        IF v_order_code IS NOT NULL AND v_order_code <> '' THEN
            IF NOT EXISTS (
                SELECT 1 FROM `vp_notifications`
                 WHERE `vendor_id` = 0
                   AND `category` = 'Middleman Order Update'
                   AND `reference_code` COLLATE utf8mb4_unicode_ci = v_order_code COLLATE utf8mb4_unicode_ci
                   AND LOWER(SUBSTRING_INDEX(`title`, ' - ', 1)) COLLATE utf8mb4_unicode_ci = LOWER(v_clean_status) COLLATE utf8mb4_unicode_ci
            ) THEN
                INSERT INTO `vp_notifications` (
                    `vendor_id`, `title`, `description`, `category`, `priority`,
                    `reference_code`, `module_link`, `is_read`, `created_at`
                ) VALUES (
                    0,
                    CONCAT(v_clean_status, ' - ', v_order_code),
                    COALESCE(NULLIF(TRIM(p_note), ''), CONCAT('Order moved to ', v_clean_status, '.')),
                    'Middleman Order Update',
                    'Medium',
                    v_order_code,
                    '/middleman/sales-history',
                    1,
                    v_now
                );
            END IF;
        END IF;
    END IF;
END$$

-- ----------------------------------------------------------------------------
-- 2. Retrieve actual fulfilment status & chronological stage timestamps
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_mc_order_fulfilment_timeline_get`$$
CREATE PROCEDURE `sp_mc_order_fulfilment_timeline_get`(
    IN p_middleman_user_id BIGINT,
    IN p_order_identifier VARCHAR(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
)
BEGIN
    DECLARE v_clean_id VARCHAR(64) COLLATE utf8mb4_unicode_ci DEFAULT TRIM(COALESCE(p_order_identifier, ''));
    DECLARE v_order_id BIGINT DEFAULT NULL;
    DECLARE v_order_code VARCHAR(64) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_sale_code VARCHAR(64) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_raw_status VARCHAR(40) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_otp_status VARCHAR(40) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_created_at DATETIME(6) DEFAULT NULL;
    DECLARE v_decision_at DATETIME(6) DEFAULT NULL;
    DECLARE v_delivered_at DATETIME(6) DEFAULT NULL;
    DECLARE v_dispatched_at DATETIME(6) DEFAULT NULL;
    DECLARE v_ship_status VARCHAR(40) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_cancel_reason VARCHAR(500) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_pipeline_status VARCHAR(30) COLLATE utf8mb4_unicode_ci DEFAULT 'New';

    -- Resolve from vp_sales (Middleman incoming Customer Portal orders)
    SELECT v.`id`,
           COALESCE(NULLIF(TRIM(v.`order_code`), ''), v.`sale_code`),
           v.`sale_code`,
           v.`order_status`,
           v.`otp_status`,
           v.`created_at`,
           IF(LOWER(COALESCE(v.`order_status`, '')) IN ('accepted', 'confirmed', 'processing', 'packed', 'shipped', 'delivered', 'completed', 'rejected', 'cancelled'), v.`updated_at`, NULL),
           v.`delivered_at`,
           v.`cancel_reason`
      INTO v_order_id, v_order_code, v_sale_code, v_raw_status, v_otp_status, v_created_at, v_decision_at, v_delivered_at, v_cancel_reason
      FROM `vp_sales` v
     WHERE v.`middleman_id` = p_middleman_user_id
       AND v.`vendor_id` = 0
       AND LOWER(COALESCE(v.`order_status`, '')) <> 'draft'
       AND (
           (v_clean_id REGEXP '^[0-9]+$' AND v.`id` = CAST(v_clean_id AS UNSIGNED))
           OR LOWER(TRIM(v.`order_code`)) COLLATE utf8mb4_unicode_ci = LOWER(v_clean_id) COLLATE utf8mb4_unicode_ci
           OR LOWER(TRIM(v.`sale_code`)) COLLATE utf8mb4_unicode_ci = LOWER(v_clean_id) COLLATE utf8mb4_unicode_ci
       )
     LIMIT 1;

    -- Fallback: middleman_sales customer order
    IF v_order_id IS NULL THEN
        SELECT ms.`id`,
               ms.`sale_code`,
               ms.`sale_code`,
               ms.`status`,
               ms.`otp_status`,
               ms.`created_at`,
               COALESCE(ms.`decision_at`, ms.`confirmation_date`),
               NULL,
               ms.`rejection_reason`
          INTO v_order_id, v_order_code, v_sale_code, v_raw_status, v_otp_status, v_created_at, v_decision_at, v_delivered_at, v_cancel_reason
          FROM `middleman_sales` ms
         WHERE ms.`middleman_id` = p_middleman_user_id
           AND LOWER(COALESCE(ms.`buyer_type`, '')) = 'customer'
           AND LOWER(COALESCE(ms.`status`, '')) <> 'draft'
           AND (
               (v_clean_id REGEXP '^[0-9]+$' AND ms.`id` = CAST(v_clean_id AS UNSIGNED))
               OR LOWER(TRIM(ms.`sale_code`)) COLLATE utf8mb4_unicode_ci = LOWER(v_clean_id) COLLATE utf8mb4_unicode_ci
           )
         LIMIT 1;
    END IF;

    -- Merge dispatch milestones if present
    IF v_order_id IS NOT NULL THEN
        SELECT d.`shipment_status`, d.`dispatched_at`, COALESCE(v_delivered_at, d.`delivered_at`)
          INTO v_ship_status, v_dispatched_at, v_delivered_at
          FROM `middleman_customer_order_dispatches` d
         WHERE d.`middleman_user_id` = p_middleman_user_id
           AND (
               d.`sale_id` = v_order_id
               OR (v_order_code IS NOT NULL AND LOWER(TRIM(d.`sale_code`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_order_code)) COLLATE utf8mb4_unicode_ci)
           )
         ORDER BY d.`id` DESC
         LIMIT 1;
    END IF;

    -- Map actual DB status + dispatch status into the 7-stage pipeline
    SET v_pipeline_status = CASE
        WHEN LOWER(COALESCE(v_raw_status, '')) IN ('rejected') OR LOWER(COALESCE(v_otp_status, '')) = 'rejected' THEN 'Rejected'
        WHEN LOWER(COALESCE(v_raw_status, '')) IN ('cancelled') THEN 'Cancelled'
        WHEN LOWER(COALESCE(v_raw_status, '')) = 'completed' THEN 'Completed'
        WHEN LOWER(COALESCE(v_raw_status, '')) = 'delivered' OR LOWER(COALESCE(v_ship_status, '')) = 'delivered' THEN 'Delivered'
        WHEN LOWER(COALESCE(v_raw_status, '')) = 'shipped' OR LOWER(COALESCE(v_ship_status, '')) = 'dispatched' THEN 'Shipped'
        WHEN LOWER(COALESCE(v_raw_status, '')) = 'packed' THEN 'Packed'
        WHEN LOWER(COALESCE(v_raw_status, '')) = 'processing' THEN 'Processing'
        WHEN LOWER(COALESCE(v_raw_status, '')) IN ('accepted', 'confirmed') THEN 'Confirmed'
        ELSE 'New'
    END;

    -- ResultSet 1: Summary
    SELECT
        v_order_id AS `order_id`,
        v_order_code AS `order_code`,
        v_pipeline_status AS `fulfilment_status`,
        v_created_at AS `created_at`,
        v_decision_at AS `decision_at`,
        v_dispatched_at AS `dispatched_at`,
        v_delivered_at AS `delivered_at`,
        v_cancel_reason AS `rejection_reason`;

    -- ResultSet 2: Chronological Stage Timeline (only real persisted events)
    SELECT `status`, `note`, `event_at`
    FROM (
        SELECT 'New' COLLATE utf8mb4_unicode_ci AS `status`,
               'Customer order created.' COLLATE utf8mb4_unicode_ci AS `note`,
               v_created_at AS `event_at`,
               1 AS `sort_rank`
         WHERE v_order_id IS NOT NULL AND v_created_at IS NOT NULL

        UNION ALL

        SELECT SUBSTRING_INDEX(n.`title`, ' - ', 1) COLLATE utf8mb4_unicode_ci AS `status`,
               COALESCE(n.`description`, n.`title`) COLLATE utf8mb4_unicode_ci AS `note`,
               n.`created_at` AS `event_at`,
               CASE SUBSTRING_INDEX(n.`title`, ' - ', 1)
                   WHEN 'Confirmed' THEN 2
                   WHEN 'Processing' THEN 3
                   WHEN 'Packed' THEN 4
                   WHEN 'Shipped' THEN 5
                   WHEN 'Delivered' THEN 6
                   WHEN 'Completed' THEN 7
                   ELSE 8
               END AS `sort_rank`
          FROM `vp_notifications` n
         WHERE v_order_code IS NOT NULL
           AND n.`vendor_id` = 0
           AND n.`category` = 'Middleman Order Update'
           AND n.`reference_code` COLLATE utf8mb4_unicode_ci = v_order_code COLLATE utf8mb4_unicode_ci

        UNION ALL

        -- Backfill Confirmed from decision_at if no notification row exists yet
        SELECT 'Confirmed' COLLATE utf8mb4_unicode_ci AS `status`,
               'Order accepted and confirmed by Middleman.' COLLATE utf8mb4_unicode_ci AS `note`,
               v_decision_at AS `event_at`,
               2 AS `sort_rank`
         WHERE v_order_id IS NOT NULL
           AND v_pipeline_status IN ('Confirmed', 'Processing', 'Packed', 'Shipped', 'Delivered', 'Completed')
           AND v_decision_at IS NOT NULL
           AND NOT EXISTS (
               SELECT 1 FROM `vp_notifications` n
                WHERE n.`vendor_id` = 0
                  AND n.`category` = 'Middleman Order Update'
                  AND n.`reference_code` COLLATE utf8mb4_unicode_ci = v_order_code COLLATE utf8mb4_unicode_ci
                  AND LOWER(SUBSTRING_INDEX(n.`title`, ' - ', 1)) = 'confirmed'
           )

        UNION ALL

        -- Backfill Shipped from dispatched_at if no notification row exists yet
        SELECT 'Shipped' COLLATE utf8mb4_unicode_ci AS `status`,
               'Order marked as Dispatched.' COLLATE utf8mb4_unicode_ci AS `note`,
               v_dispatched_at AS `event_at`,
               5 AS `sort_rank`
         WHERE v_order_id IS NOT NULL
           AND v_dispatched_at IS NOT NULL
           AND NOT EXISTS (
               SELECT 1 FROM `vp_notifications` n
                WHERE n.`vendor_id` = 0
                  AND n.`category` = 'Middleman Order Update'
                  AND n.`reference_code` COLLATE utf8mb4_unicode_ci = v_order_code COLLATE utf8mb4_unicode_ci
                  AND LOWER(SUBSTRING_INDEX(n.`title`, ' - ', 1)) = 'shipped'
           )

        UNION ALL

        -- Backfill Delivered from delivered_at if no notification row exists yet
        SELECT 'Delivered' COLLATE utf8mb4_unicode_ci AS `status`,
               'Order delivery confirmed.' COLLATE utf8mb4_unicode_ci AS `note`,
               v_delivered_at AS `event_at`,
               6 AS `sort_rank`
         WHERE v_order_id IS NOT NULL
           AND v_delivered_at IS NOT NULL
           AND NOT EXISTS (
               SELECT 1 FROM `vp_notifications` n
                WHERE n.`vendor_id` = 0
                  AND n.`category` = 'Middleman Order Update'
                  AND n.`reference_code` COLLATE utf8mb4_unicode_ci = v_order_code COLLATE utf8mb4_unicode_ci
                  AND LOWER(SUBSTRING_INDEX(n.`title`, ' - ', 1)) = 'delivered'
           )
    ) events
    ORDER BY `event_at` ASC, `sort_rank` ASC;
END$$

-- ----------------------------------------------------------------------------
-- 3. Advance Middleman-to-Customer order fulfilment stage
--    Valid transitions:
--      Accepted/Confirmed -> Processing
--      Processing -> Packed
--      Packed -> Shipped
--      Shipped -> Delivered
--      Delivered -> Completed
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_mc_order_update_fulfilment_status`$$
CREATE PROCEDURE `sp_mc_order_update_fulfilment_status`(
    IN p_middleman_user_id BIGINT,
    IN p_order_identifier VARCHAR(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_next_status VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
)
BEGIN
    DECLARE v_clean_id VARCHAR(64) COLLATE utf8mb4_unicode_ci DEFAULT TRIM(COALESCE(p_order_identifier, ''));
    DECLARE v_next VARCHAR(30) COLLATE utf8mb4_unicode_ci DEFAULT TRIM(COALESCE(p_next_status, ''));
    DECLARE v_vp_id BIGINT DEFAULT NULL;
    DECLARE v_ms_id BIGINT DEFAULT NULL;
    DECLARE v_order_code VARCHAR(64) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_curr_status VARCHAR(40) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_ship_status VARCHAR(40) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_effective VARCHAR(30) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_now DATETIME(6) DEFAULT UTC_TIMESTAMP(6);
    DECLARE v_msg VARCHAR(255) COLLATE utf8mb4_unicode_ci;

    IF v_clean_id = '' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '400|Order identifier is required.';
    END IF;

    IF v_next NOT IN ('Processing', 'Packed', 'Shipped', 'Delivered', 'Completed') THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '400|Invalid fulfilment stage. Allowed: Processing, Packed, Shipped, Delivered, Completed.';
    END IF;

    SELECT v.`id`, COALESCE(NULLIF(TRIM(v.`order_code`), ''), v.`sale_code`), v.`order_status`
      INTO v_vp_id, v_order_code, v_curr_status
      FROM `vp_sales` v
     WHERE v.`middleman_id` = p_middleman_user_id
       AND v.`vendor_id` = 0
       AND LOWER(COALESCE(v.`order_status`, '')) <> 'draft'
       AND (
           (v_clean_id REGEXP '^[0-9]+$' AND v.`id` = CAST(v_clean_id AS UNSIGNED))
           OR LOWER(TRIM(v.`order_code`)) COLLATE utf8mb4_unicode_ci = LOWER(v_clean_id) COLLATE utf8mb4_unicode_ci
           OR LOWER(TRIM(v.`sale_code`)) COLLATE utf8mb4_unicode_ci = LOWER(v_clean_id) COLLATE utf8mb4_unicode_ci
       )
     LIMIT 1;

    IF v_vp_id IS NULL THEN
        SELECT ms.`id`, ms.`sale_code`, ms.`status`
          INTO v_ms_id, v_order_code, v_curr_status
          FROM `middleman_sales` ms
         WHERE ms.`middleman_id` = p_middleman_user_id
           AND LOWER(COALESCE(ms.`buyer_type`, '')) = 'customer'
           AND LOWER(COALESCE(ms.`status`, '')) <> 'draft'
           AND (
               (v_clean_id REGEXP '^[0-9]+$' AND ms.`id` = CAST(v_clean_id AS UNSIGNED))
               OR LOWER(TRIM(ms.`sale_code`)) COLLATE utf8mb4_unicode_ci = LOWER(v_clean_id) COLLATE utf8mb4_unicode_ci
           )
         LIMIT 1;
    END IF;

    IF v_vp_id IS NULL AND v_ms_id IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '404|Customer order not found or unauthorized.';
    END IF;

    SELECT d.`shipment_status`
      INTO v_ship_status
      FROM `middleman_customer_order_dispatches` d
     WHERE d.`middleman_user_id` = p_middleman_user_id
       AND (
           d.`sale_id` = COALESCE(v_vp_id, v_ms_id)
           OR (v_order_code IS NOT NULL AND LOWER(TRIM(d.`sale_code`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_order_code)) COLLATE utf8mb4_unicode_ci)
       )
     ORDER BY d.`id` DESC
     LIMIT 1;

    SET v_effective = CASE
        WHEN LOWER(COALESCE(v_curr_status, '')) IN ('rejected', 'cancelled') THEN 'Rejected'
        WHEN LOWER(COALESCE(v_curr_status, '')) = 'completed' THEN 'Completed'
        WHEN LOWER(COALESCE(v_curr_status, '')) = 'delivered' OR LOWER(COALESCE(v_ship_status, '')) = 'delivered' THEN 'Delivered'
        WHEN LOWER(COALESCE(v_curr_status, '')) = 'shipped' OR LOWER(COALESCE(v_ship_status, '')) = 'dispatched' THEN 'Shipped'
        WHEN LOWER(COALESCE(v_curr_status, '')) = 'packed' THEN 'Packed'
        WHEN LOWER(COALESCE(v_curr_status, '')) = 'processing' THEN 'Processing'
        WHEN LOWER(COALESCE(v_curr_status, '')) IN ('accepted', 'confirmed') THEN 'Confirmed'
        ELSE 'New'
    END;

    IF v_effective = 'New' OR v_effective = 'Rejected' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '409|Order must be accepted before advancing fulfilment stages.';
    END IF;

    IF NOT (
        (v_effective = 'Confirmed' AND v_next = 'Processing') OR
        (v_effective = 'Processing' AND v_next = 'Packed') OR
        (v_effective = 'Packed' AND v_next = 'Shipped') OR
        (v_effective = 'Shipped' AND v_next = 'Delivered') OR
        (v_effective = 'Delivered' AND v_next = 'Completed')
    ) THEN
        SET v_msg = CONCAT('409|Cannot transition order from ', v_effective, ' to ', v_next, '.');
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = v_msg;
    END IF;

    -- Keep dispatch table synchronized if advancing to Shipped or Delivered from footer button
    IF v_next = 'Shipped' AND v_ship_status IS NOT NULL AND v_ship_status <> 'Delivered' THEN
        UPDATE `middleman_customer_order_dispatches`
           SET `shipment_status` = 'Dispatched',
               `dispatched_at` = COALESCE(`dispatched_at`, v_now),
               `updated_at` = v_now
         WHERE `middleman_user_id` = p_middleman_user_id
           AND (`sale_id` = COALESCE(v_vp_id, v_ms_id)
                OR LOWER(TRIM(`sale_code`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_order_code)) COLLATE utf8mb4_unicode_ci);
    ELSEIF v_next = 'Delivered' AND v_ship_status IS NOT NULL THEN
        UPDATE `middleman_customer_order_dispatches`
           SET `shipment_status` = 'Delivered',
               `delivered_at` = COALESCE(`delivered_at`, v_now),
               `tracking_status` = CASE
                   WHEN `tracking_status` IN ('Live Tracking', 'Paused', 'Tracking Stopped') THEN 'Delivered'
                   ELSE `tracking_status`
               END,
               `tracking_stopped_at` = COALESCE(`tracking_stopped_at`, v_now),
               `updated_at` = v_now
         WHERE `middleman_user_id` = p_middleman_user_id
           AND (`sale_id` = COALESCE(v_vp_id, v_ms_id)
                OR LOWER(TRIM(`sale_code`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_order_code)) COLLATE utf8mb4_unicode_ci);
    END IF;

    CALL `sp_mc_order_log_fulfilment_event`(
        v_order_code,
        v_next,
        CONCAT('Order advanced from ', v_effective, ' to ', v_next, '.')
    );

    CALL `sp_mc_order_fulfilment_timeline_get`(p_middleman_user_id, v_order_code);
END$$

DELIMITER ;
