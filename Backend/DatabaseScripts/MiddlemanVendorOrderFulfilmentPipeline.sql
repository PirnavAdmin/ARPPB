-- ============================================================================
-- ARPPB: Middleman -> Vendor 7-Stage Order Fulfilment Pipeline
-- Script: MiddlemanVendorOrderFulfilmentPipeline.sql
-- Scope:  Middleman Portal -> Sales History -> Sales to Vendors -> Order Details
-- Stages: New -> Confirmed -> Processing -> Packed -> Shipped -> Delivered -> Completed
-- ============================================================================

DELIMITER $$

-- ----------------------------------------------------------------------------
-- 1. Log a Middleman-to-Vendor fulfilment stage event in vp_notifications
--    (vendor_id = 0, category = 'Middleman Vendor Order Update')
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_mv_order_log_fulfilment_event`$$
CREATE PROCEDURE `sp_mv_order_log_fulfilment_event`(
    IN p_order_identifier VARCHAR(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_status VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_note VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
)
BEGIN
    DECLARE v_clean_id VARCHAR(64) COLLATE utf8mb4_unicode_ci DEFAULT TRIM(COALESCE(p_order_identifier, ''));
    DECLARE v_clean_status VARCHAR(30) COLLATE utf8mb4_unicode_ci DEFAULT TRIM(COALESCE(p_status, ''));
    DECLARE v_order_code VARCHAR(64) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_vp_id BIGINT DEFAULT NULL;
    DECLARE v_now DATETIME(6) DEFAULT UTC_TIMESTAMP(6);

    IF v_clean_id <> '' AND v_clean_status <> '' THEN
        SELECT p.`Id`, p.`PurchaseCode`
          INTO v_vp_id, v_order_code
          FROM `vendor_middleman_purchases` p
         WHERE (
             (v_clean_id REGEXP '^[0-9]+$' AND p.`Id` = CAST(v_clean_id AS UNSIGNED))
             OR LOWER(TRIM(p.`PurchaseCode`)) COLLATE utf8mb4_unicode_ci = LOWER(v_clean_id) COLLATE utf8mb4_unicode_ci
         )
         LIMIT 1;

        IF v_vp_id IS NULL THEN
            SELECT mvs.`id`, mvs.`sale_id`
              INTO v_vp_id, v_order_code
              FROM `middleman_vendor_sales` mvs
             WHERE (
                 (v_clean_id REGEXP '^[0-9]+$' AND mvs.`id` = CAST(v_clean_id AS UNSIGNED))
                 OR LOWER(TRIM(mvs.`sale_id`)) COLLATE utf8mb4_unicode_ci = LOWER(v_clean_id) COLLATE utf8mb4_unicode_ci
             )
             LIMIT 1;
        END IF;

        IF v_order_code IS NOT NULL AND v_order_code <> '' THEN
            IF NOT EXISTS (
                SELECT 1 FROM `vp_notifications`
                 WHERE `vendor_id` = 0
                   AND `category` = 'Middleman Vendor Order Update'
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
                    'Middleman Vendor Order Update',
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
DROP PROCEDURE IF EXISTS `sp_mv_order_fulfilment_timeline_get`$$
CREATE PROCEDURE `sp_mv_order_fulfilment_timeline_get`(
    IN p_middleman_user_id BIGINT,
    IN p_order_identifier VARCHAR(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
)
BEGIN
    DECLARE v_clean_id VARCHAR(64) COLLATE utf8mb4_unicode_ci DEFAULT TRIM(COALESCE(p_order_identifier, ''));
    DECLARE v_mm_mob_user VARCHAR(20) COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_mm_mob_prof VARCHAR(20) COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_mm_code_prof VARCHAR(50) COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_mm_code_tbl VARCHAR(50) COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_mm_row_id BIGINT DEFAULT 0;

    DECLARE v_order_id BIGINT DEFAULT NULL;
    DECLARE v_order_code VARCHAR(64) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_raw_status VARCHAR(40) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_created_at DATETIME(6) DEFAULT NULL;
    DECLARE v_decision_at DATETIME(6) DEFAULT NULL;
    DECLARE v_dispatched_at DATETIME(6) DEFAULT NULL;
    DECLARE v_delivered_at DATETIME(6) DEFAULT NULL;
    DECLARE v_ship_status VARCHAR(40) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_cancel_reason VARCHAR(500) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_logged_rank INT DEFAULT 0;
    DECLARE v_ship_rank INT DEFAULT 0;
    DECLARE v_effective_rank INT DEFAULT 0;
    DECLARE v_pipeline_status VARCHAR(30) COLLATE utf8mb4_unicode_ci DEFAULT 'New';

    SELECT RIGHT(REGEXP_REPLACE(COALESCE(`Mobile`, ''), '[^0-9]', ''), 10)
      INTO v_mm_mob_user FROM `Users` WHERE `Id` = p_middleman_user_id LIMIT 1;

    SELECT RIGHT(REGEXP_REPLACE(COALESCE(`Mobile`, ''), '[^0-9]', ''), 10),
           COALESCE(`MiddlemanPortalId`, '')
      INTO v_mm_mob_prof, v_mm_code_prof FROM `MiddlemanProfiles` WHERE `UserId` = p_middleman_user_id LIMIT 1;

    SELECT `Id`, COALESCE(`MiddlemanPortalId`, '')
      INTO v_mm_row_id, v_mm_code_tbl FROM `Middleman` WHERE `UserId` = p_middleman_user_id LIMIT 1;

    SELECT p.`Id`,
           p.`PurchaseCode`,
           COALESCE(NULLIF(TRIM(p.`OrderStatus`), ''), 'Pending'),
           p.`CreatedAt`,
           COALESCE(p.`DecisionAt`, IF(LOWER(COALESCE(p.`OrderStatus`, '')) IN ('accepted', 'confirmed', 'rejected', 'cancelled'), p.`CreatedAt`, NULL)),
           p.`RejectionReason`
      INTO v_order_id, v_order_code, v_raw_status, v_created_at, v_decision_at, v_cancel_reason
      FROM `vendor_middleman_purchases` p
      INNER JOIN `vendor_middlemen` vm ON vm.`Id` = p.`MiddlemanId`
     WHERE LOWER(COALESCE(p.`PaymentStatus`, '')) <> 'draft'
       AND (
           (v_clean_id REGEXP '^[0-9]+$' AND p.`Id` = CAST(v_clean_id AS UNSIGNED))
           OR LOWER(TRIM(p.`PurchaseCode`)) COLLATE utf8mb4_unicode_ci = LOWER(v_clean_id) COLLATE utf8mb4_unicode_ci
       )
       AND (
           (v_mm_mob_user <> '' AND RIGHT(REGEXP_REPLACE(COALESCE(vm.`MobileNumber`, ''), '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci = v_mm_mob_user)
           OR (v_mm_mob_prof <> '' AND RIGHT(REGEXP_REPLACE(COALESCE(vm.`MobileNumber`, ''), '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci = v_mm_mob_prof)
           OR (v_mm_code_prof <> '' AND LOWER(TRIM(COALESCE(vm.`MiddlemanCode`, ''))) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_mm_code_prof)) COLLATE utf8mb4_unicode_ci)
           OR (v_mm_code_tbl <> '' AND LOWER(TRIM(COALESCE(vm.`MiddlemanCode`, ''))) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_mm_code_tbl)) COLLATE utf8mb4_unicode_ci)
           OR EXISTS (
               SELECT 1 FROM `vendor_middleman_links` vml
                WHERE vml.`VendorMiddlemanId` = vm.`Id`
                  AND (vml.`MiddlemanId` = p_middleman_user_id OR (v_mm_row_id > 0 AND vml.`MiddlemanId` = v_mm_row_id))
           )
       )
     LIMIT 1;

    IF v_order_id IS NOT NULL THEN
        SELECT d.`shipment_status`, d.`dispatched_at`, d.`delivered_at`
          INTO v_ship_status, v_dispatched_at, v_delivered_at
          FROM `middleman_vendor_order_dispatches` d
         WHERE d.`middleman_user_id` = p_middleman_user_id
           AND (
               d.`purchase_id` = v_order_id
               OR (v_order_code IS NOT NULL AND LOWER(TRIM(d.`purchase_code`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_order_code)) COLLATE utf8mb4_unicode_ci)
           )
         ORDER BY d.`id` DESC
         LIMIT 1;

        SELECT COALESCE(MAX(
            CASE LOWER(SUBSTRING_INDEX(n.`title`, ' - ', 1))
                WHEN 'confirmed' THEN 2
                WHEN 'processing' THEN 3
                WHEN 'packed' THEN 4
                WHEN 'shipped' THEN 5
                WHEN 'delivered' THEN 6
                WHEN 'completed' THEN 7
                ELSE 0
            END
        ), 0)
          INTO v_logged_rank
          FROM `vp_notifications` n
         WHERE n.`vendor_id` = 0
           AND n.`category` = 'Middleman Vendor Order Update'
           AND n.`reference_code` COLLATE utf8mb4_unicode_ci = v_order_code COLLATE utf8mb4_unicode_ci;
    END IF;

    SET v_ship_rank = CASE
        WHEN LOWER(COALESCE(v_ship_status, '')) = 'delivered' THEN 6
        WHEN LOWER(COALESCE(v_ship_status, '')) = 'dispatched' THEN 5
        ELSE 0
    END;

    IF LOWER(COALESCE(v_raw_status, '')) = 'rejected' THEN
        SET v_pipeline_status = 'Rejected';
    ELSEIF LOWER(COALESCE(v_raw_status, '')) = 'cancelled' THEN
        SET v_pipeline_status = 'Cancelled';
    ELSEIF LOWER(COALESCE(v_raw_status, '')) IN ('accepted', 'confirmed', 'processing', 'packed', 'shipped', 'delivered', 'completed') THEN
        SET v_effective_rank = GREATEST(
            CASE LOWER(COALESCE(v_raw_status, ''))
                WHEN 'completed' THEN 7
                WHEN 'delivered' THEN 6
                WHEN 'shipped' THEN 5
                WHEN 'packed' THEN 4
                WHEN 'processing' THEN 3
                ELSE 2
            END,
            v_logged_rank,
            v_ship_rank
        );
        SET v_pipeline_status = CASE v_effective_rank
            WHEN 7 THEN 'Completed'
            WHEN 6 THEN 'Delivered'
            WHEN 5 THEN 'Shipped'
            WHEN 4 THEN 'Packed'
            WHEN 3 THEN 'Processing'
            ELSE 'Confirmed'
        END;
    ELSE
        SET v_pipeline_status = 'New';
    END IF;

    SELECT
        v_order_id AS `order_id`,
        v_order_code AS `order_code`,
        v_pipeline_status AS `fulfilment_status`,
        v_created_at AS `created_at`,
        v_decision_at AS `decision_at`,
        v_dispatched_at AS `dispatched_at`,
        v_delivered_at AS `delivered_at`,
        v_cancel_reason AS `rejection_reason`;

    SELECT `status`, `note`, `event_at`
    FROM (
        SELECT 'New' COLLATE utf8mb4_unicode_ci AS `status`,
               'Vendor order created.' COLLATE utf8mb4_unicode_ci AS `note`,
               v_created_at AS `event_at`,
               1 AS `sort_rank`
         WHERE v_order_id IS NOT NULL AND v_created_at IS NOT NULL

        UNION ALL

        SELECT SUBSTRING_INDEX(n.`title`, ' - ', 1) COLLATE utf8mb4_unicode_ci AS `status`,
               COALESCE(n.`description`, n.`title`) COLLATE utf8mb4_unicode_ci AS `note`,
               n.`created_at` AS `event_at`,
               CASE LOWER(SUBSTRING_INDEX(n.`title`, ' - ', 1))
                   WHEN 'confirmed' THEN 2
                   WHEN 'processing' THEN 3
                   WHEN 'packed' THEN 4
                   WHEN 'shipped' THEN 5
                   WHEN 'delivered' THEN 6
                   WHEN 'completed' THEN 7
                   ELSE 8
               END AS `sort_rank`
          FROM `vp_notifications` n
         WHERE v_order_code IS NOT NULL
           AND n.`vendor_id` = 0
           AND n.`category` = 'Middleman Vendor Order Update'
           AND n.`reference_code` COLLATE utf8mb4_unicode_ci = v_order_code COLLATE utf8mb4_unicode_ci

        UNION ALL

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
                  AND n.`category` = 'Middleman Vendor Order Update'
                  AND n.`reference_code` COLLATE utf8mb4_unicode_ci = v_order_code COLLATE utf8mb4_unicode_ci
                  AND LOWER(SUBSTRING_INDEX(n.`title`, ' - ', 1)) = 'confirmed'
           )

        UNION ALL

        SELECT 'Shipped' COLLATE utf8mb4_unicode_ci AS `status`,
               'Order marked as Dispatched.' COLLATE utf8mb4_unicode_ci AS `note`,
               v_dispatched_at AS `event_at`,
               5 AS `sort_rank`
         WHERE v_order_id IS NOT NULL
           AND v_dispatched_at IS NOT NULL
           AND NOT EXISTS (
               SELECT 1 FROM `vp_notifications` n
                WHERE n.`vendor_id` = 0
                  AND n.`category` = 'Middleman Vendor Order Update'
                  AND n.`reference_code` COLLATE utf8mb4_unicode_ci = v_order_code COLLATE utf8mb4_unicode_ci
                  AND LOWER(SUBSTRING_INDEX(n.`title`, ' - ', 1)) = 'shipped'
           )

        UNION ALL

        SELECT 'Delivered' COLLATE utf8mb4_unicode_ci AS `status`,
               'Order delivery confirmed.' COLLATE utf8mb4_unicode_ci AS `note`,
               v_delivered_at AS `event_at`,
               6 AS `sort_rank`
         WHERE v_order_id IS NOT NULL
           AND v_delivered_at IS NOT NULL
           AND NOT EXISTS (
               SELECT 1 FROM `vp_notifications` n
                WHERE n.`vendor_id` = 0
                  AND n.`category` = 'Middleman Vendor Order Update'
                  AND n.`reference_code` COLLATE utf8mb4_unicode_ci = v_order_code COLLATE utf8mb4_unicode_ci
                  AND LOWER(SUBSTRING_INDEX(n.`title`, ' - ', 1)) = 'delivered'
           )
    ) events
    ORDER BY `event_at` ASC, `sort_rank` ASC;
END$$

-- ----------------------------------------------------------------------------
-- 3. Validated sequential fulfilment stage progression for Vendor orders
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_mv_order_update_fulfilment_status`$$
CREATE PROCEDURE `sp_mv_order_update_fulfilment_status`(
    IN p_middleman_user_id BIGINT,
    IN p_order_identifier VARCHAR(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_next_status VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
)
BEGIN
    DECLARE v_clean_id VARCHAR(64) COLLATE utf8mb4_unicode_ci DEFAULT TRIM(COALESCE(p_order_identifier, ''));
    DECLARE v_next VARCHAR(30) COLLATE utf8mb4_unicode_ci DEFAULT TRIM(COALESCE(p_next_status, ''));
    DECLARE v_mm_mob_user VARCHAR(20) COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_mm_mob_prof VARCHAR(20) COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_mm_code_prof VARCHAR(50) COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_mm_code_tbl VARCHAR(50) COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_mm_row_id BIGINT DEFAULT 0;

    DECLARE v_vp_id BIGINT DEFAULT NULL;
    DECLARE v_order_code VARCHAR(64) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_curr_status VARCHAR(40) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_ship_status VARCHAR(40) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_logged_rank INT DEFAULT 0;
    DECLARE v_ship_rank INT DEFAULT 0;
    DECLARE v_effective_rank INT DEFAULT 0;
    DECLARE v_effective VARCHAR(30) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_now DATETIME(6) DEFAULT UTC_TIMESTAMP(6);
    DECLARE v_msg VARCHAR(255) COLLATE utf8mb4_unicode_ci;

    IF v_clean_id = '' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '400|Order identifier is required.';
    END IF;

    IF v_next NOT IN ('Processing', 'Packed', 'Shipped', 'Delivered', 'Completed') THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '400|Invalid fulfilment stage. Allowed: Processing, Packed, Shipped, Delivered, Completed.';
    END IF;

    SELECT RIGHT(REGEXP_REPLACE(COALESCE(`Mobile`, ''), '[^0-9]', ''), 10)
      INTO v_mm_mob_user FROM `Users` WHERE `Id` = p_middleman_user_id LIMIT 1;

    SELECT RIGHT(REGEXP_REPLACE(COALESCE(`Mobile`, ''), '[^0-9]', ''), 10),
           COALESCE(`MiddlemanPortalId`, '')
      INTO v_mm_mob_prof, v_mm_code_prof FROM `MiddlemanProfiles` WHERE `UserId` = p_middleman_user_id LIMIT 1;

    SELECT `Id`, COALESCE(`MiddlemanPortalId`, '')
      INTO v_mm_row_id, v_mm_code_tbl FROM `Middleman` WHERE `UserId` = p_middleman_user_id LIMIT 1;

    SELECT p.`Id`,
           p.`PurchaseCode`,
           COALESCE(NULLIF(TRIM(p.`OrderStatus`), ''), 'Pending')
      INTO v_vp_id, v_order_code, v_curr_status
      FROM `vendor_middleman_purchases` p
      INNER JOIN `vendor_middlemen` vm ON vm.`Id` = p.`MiddlemanId`
     WHERE LOWER(COALESCE(p.`PaymentStatus`, '')) <> 'draft'
       AND (
           (v_clean_id REGEXP '^[0-9]+$' AND p.`Id` = CAST(v_clean_id AS UNSIGNED))
           OR LOWER(TRIM(p.`PurchaseCode`)) COLLATE utf8mb4_unicode_ci = LOWER(v_clean_id) COLLATE utf8mb4_unicode_ci
       )
       AND (
           (v_mm_mob_user <> '' AND RIGHT(REGEXP_REPLACE(COALESCE(vm.`MobileNumber`, ''), '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci = v_mm_mob_user)
           OR (v_mm_mob_prof <> '' AND RIGHT(REGEXP_REPLACE(COALESCE(vm.`MobileNumber`, ''), '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci = v_mm_mob_prof)
           OR (v_mm_code_prof <> '' AND LOWER(TRIM(COALESCE(vm.`MiddlemanCode`, ''))) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_mm_code_prof)) COLLATE utf8mb4_unicode_ci)
           OR (v_mm_code_tbl <> '' AND LOWER(TRIM(COALESCE(vm.`MiddlemanCode`, ''))) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_mm_code_tbl)) COLLATE utf8mb4_unicode_ci)
           OR EXISTS (
               SELECT 1 FROM `vendor_middleman_links` vml
                WHERE vml.`VendorMiddlemanId` = vm.`Id`
                  AND (vml.`MiddlemanId` = p_middleman_user_id OR (v_mm_row_id > 0 AND vml.`MiddlemanId` = v_mm_row_id))
           )
       )
     LIMIT 1;

    IF v_vp_id IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '404|Vendor order not found or unauthorized.';
    END IF;

    SELECT d.`shipment_status`
      INTO v_ship_status
      FROM `middleman_vendor_order_dispatches` d
     WHERE d.`middleman_user_id` = p_middleman_user_id
       AND (
           d.`purchase_id` = v_vp_id
           OR (v_order_code IS NOT NULL AND LOWER(TRIM(d.`purchase_code`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_order_code)) COLLATE utf8mb4_unicode_ci)
       )
     ORDER BY d.`id` DESC
     LIMIT 1;

    SELECT COALESCE(MAX(
        CASE LOWER(SUBSTRING_INDEX(n.`title`, ' - ', 1))
            WHEN 'confirmed' THEN 2
            WHEN 'processing' THEN 3
            WHEN 'packed' THEN 4
            WHEN 'shipped' THEN 5
            WHEN 'delivered' THEN 6
            WHEN 'completed' THEN 7
            ELSE 0
        END
    ), 0)
      INTO v_logged_rank
      FROM `vp_notifications` n
     WHERE n.`vendor_id` = 0
       AND n.`category` = 'Middleman Vendor Order Update'
       AND n.`reference_code` COLLATE utf8mb4_unicode_ci = v_order_code COLLATE utf8mb4_unicode_ci;

    SET v_ship_rank = CASE
        WHEN LOWER(COALESCE(v_ship_status, '')) = 'delivered' THEN 6
        WHEN LOWER(COALESCE(v_ship_status, '')) = 'dispatched' THEN 5
        ELSE 0
    END;

    IF LOWER(COALESCE(v_curr_status, '')) IN ('rejected', 'cancelled') THEN
        SET v_effective = 'Rejected';
    ELSEIF LOWER(COALESCE(v_curr_status, '')) IN ('accepted', 'confirmed', 'processing', 'packed', 'shipped', 'delivered', 'completed') THEN
        SET v_effective_rank = GREATEST(
            CASE LOWER(COALESCE(v_curr_status, ''))
                WHEN 'completed' THEN 7
                WHEN 'delivered' THEN 6
                WHEN 'shipped' THEN 5
                WHEN 'packed' THEN 4
                WHEN 'processing' THEN 3
                ELSE 2
            END,
            v_logged_rank,
            v_ship_rank
        );
        SET v_effective = CASE v_effective_rank
            WHEN 7 THEN 'Completed'
            WHEN 6 THEN 'Delivered'
            WHEN 5 THEN 'Shipped'
            WHEN 4 THEN 'Packed'
            WHEN 3 THEN 'Processing'
            ELSE 'Confirmed'
        END;
    ELSE
        SET v_effective = 'New';
    END IF;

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

    IF v_next = 'Shipped' AND v_ship_status IS NOT NULL AND v_ship_status <> 'Delivered' THEN
        UPDATE `middleman_vendor_order_dispatches`
           SET `shipment_status` = 'Dispatched',
               `dispatched_at` = COALESCE(`dispatched_at`, v_now),
               `updated_at` = v_now
         WHERE `middleman_user_id` = p_middleman_user_id
           AND (`purchase_id` = v_vp_id
                OR LOWER(TRIM(`purchase_code`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_order_code)) COLLATE utf8mb4_unicode_ci);
    ELSEIF v_next = 'Delivered' AND v_ship_status IS NOT NULL THEN
        UPDATE `middleman_vendor_order_dispatches`
           SET `shipment_status` = 'Delivered',
               `delivered_at` = COALESCE(`delivered_at`, v_now),
               `tracking_status` = CASE
                   WHEN `tracking_status` IN ('Live Tracking', 'Paused', 'Tracking Stopped') THEN 'Delivered'
                   ELSE `tracking_status`
               END,
               `tracking_stopped_at` = COALESCE(`tracking_stopped_at`, v_now),
               `updated_at` = v_now
         WHERE `middleman_user_id` = p_middleman_user_id
           AND (`purchase_id` = v_vp_id
                OR LOWER(TRIM(`purchase_code`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_order_code)) COLLATE utf8mb4_unicode_ci);
    END IF;

    CALL `sp_mv_order_log_fulfilment_event`(
        v_order_code,
        v_next,
        CONCAT('Order advanced from ', v_effective, ' to ', v_next, '.')
    );

    CALL `sp_mv_order_fulfilment_timeline_get`(p_middleman_user_id, v_order_code);
END$$

DELIMITER ;
