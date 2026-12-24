-- ============================================================================
-- ARPPB - Strict Middleman Net Stock Reservation & Inventory Ledger Sync
--
-- Fixes & Guarantees:
--   1. Prevents overselling across ALL portals (Customer Marketplace & Checkout,
--      Vendor Partner Procurement, Middleman Direct Vendor/Customer Sales):
--      Net Available Stock = Physical `middleman_inventory.available_quantity`
--      MINUS all currently PENDING (not yet consumed) outgoing orders across:
--        * `vendor_middleman_purchases`
--        * `vp_sales` + `vp_sale_items` (vendor_id = 0, middleman_id > 0)
--        * `middleman_vendor_sales`
--        * `middleman_sales` (buyer_type = 'Customer')
--   2. Adds row-level locking (`FOR UPDATE`) in `sp_Vendor_CreateMiddlemanPurchase`
--      and new `sp_CustomerValidateMiddlemanOrderStock` so concurrent checkouts
--      cannot double-book the same stock.
--   3. Restores `sp_MiddlemanConsumeInventoryForSale` inside
--      `sp_MiddlemanAcceptIncomingCustomerOrder` (previously overwritten without
--      stock deduction) and Middleman path in `sp_vp_otp_verify`.
--   4. Adds `sp_MiddlemanGetPendingReservedByUserIds` for Vendor & Customer
--      catalog/marketplace net-stock display, plus
--      `sp_MiddlemanReconcileInventoryFromConfirmedTransactions` to sync
--      historical confirmed sales with `middleman_inventory` FIFO balances.
--
-- Zero new tables created. Operates strictly on existing tables & functions.
-- ============================================================================

DELIMITER $$

-- ----------------------------------------------------------------------------
-- 0. Ensure Vendor/Catalog Middleman Inventory Lookup Uses FIFO Date Order
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_VendorPartners_GetMiddlemanInventoryByUserIds`$$
CREATE PROCEDURE `sp_VendorPartners_GetMiddlemanInventoryByUserIds`(
    IN p_user_ids TEXT
)
BEGIN
    SELECT
        `id`,
        `middleman_id`,
        `crop_name`,
        `crop_variety`,
        `available_quantity`,
        `unit`,
        CASE WHEN `average_cost` > 0 THEN `average_cost` ELSE `purchase_rate` END AS `rate`,
        COALESCE(NULLIF(TRIM(`quality_grade`), ''), 'Grade A') AS `quality_grade`
    FROM `middleman_inventory`
    WHERE p_user_ids IS NOT NULL
      AND p_user_ids <> ''
      AND FIND_IN_SET(CAST(`middleman_id` AS CHAR), p_user_ids) > 0
      AND `available_quantity` > 0
      AND NULLIF(TRIM(`crop_name`), '') IS NOT NULL
    ORDER BY `purchase_date` ASC, `id` ASC;
END$$

-- ----------------------------------------------------------------------------
-- 1. Pending Reserved Quantity Lookup by Middleman User IDs (Multi-Portal)
--    Returns (middleman_id, norm_crop, pending_kg)
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_MiddlemanGetPendingReservedByUserIds`$$
CREATE PROCEDURE `sp_MiddlemanGetPendingReservedByUserIds`(
    IN p_user_ids TEXT
)
BEGIN
    SELECT
        r.`middleman_id`,
        r.`norm_crop`,
        ROUND(SUM(r.`qty_kg`), 4) AS `pending_kg`
    FROM (
        -- A. Pending Vendor -> Middleman orders (`vendor_middleman_purchases`)
        SELECT
            vmp_resolved.`middleman_id`,
            `fn_mm_norm_crop`(vmp_resolved.`CropName`) AS `norm_crop`,
            vmp_resolved.`Quantity` * IF(`fn_mm_unit_to_kg`(vmp_resolved.`Unit`) > 0, `fn_mm_unit_to_kg`(vmp_resolved.`Unit`), 100.000000) AS `qty_kg`
        FROM (
            SELECT DISTINCT
                p.`Id`,
                u.`Id` AS `middleman_id`,
                p.`CropName`,
                p.`Quantity`,
                COALESCE(NULLIF(TRIM(p.`Unit`), ''), 'Quintal') AS `Unit`
            FROM `vendor_middleman_purchases` p
            INNER JOIN `vendor_middlemen` vm ON vm.`Id` = p.`MiddlemanId`
            INNER JOIN `Users` u ON u.`Role` IN ('Middleman', '2')
            LEFT JOIN `MiddlemanProfiles` mp ON mp.`UserId` = u.`Id`
            LEFT JOIN `Middleman` m_tbl ON m_tbl.`UserId` = u.`Id`
            WHERE p_user_ids IS NOT NULL AND p_user_ids <> ''
              AND FIND_IN_SET(CAST(u.`Id` AS CHAR), p_user_ids) > 0
              AND COALESCE(p.`PaymentStatus`, '') <> 'Draft'
              AND LOWER(COALESCE(NULLIF(TRIM(p.`OrderStatus`), ''), 'Pending')) = 'pending'
              AND (
                  EXISTS (
                      SELECT 1 FROM `vendor_middleman_links` vml
                      WHERE vml.`VendorMiddlemanId` = vm.`Id`
                        AND (vml.`MiddlemanId` = u.`Id` OR (m_tbl.`Id` IS NOT NULL AND vml.`MiddlemanId` = m_tbl.`Id`))
                  )
                  OR (
                      RIGHT(REGEXP_REPLACE(COALESCE(vm.`MobileNumber`, ''), '[^0-9]', ''), 10) <> ''
                      AND (
                          RIGHT(REGEXP_REPLACE(COALESCE(vm.`MobileNumber`, ''), '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci =
                              RIGHT(REGEXP_REPLACE(COALESCE(u.`Mobile`, ''), '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci
                          OR RIGHT(REGEXP_REPLACE(COALESCE(vm.`MobileNumber`, ''), '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci =
                              RIGHT(REGEXP_REPLACE(COALESCE(mp.`Mobile`, ''), '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci
                      )
                  )
                  OR (
                      NULLIF(TRIM(COALESCE(vm.`MiddlemanCode`, '')), '') IS NOT NULL
                      AND (
                          LOWER(TRIM(vm.`MiddlemanCode`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(COALESCE(mp.`MiddlemanPortalId`, ''))) COLLATE utf8mb4_unicode_ci
                          OR LOWER(TRIM(vm.`MiddlemanCode`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(COALESCE(m_tbl.`MiddlemanPortalId`, ''))) COLLATE utf8mb4_unicode_ci
                      )
                  )
              )
              AND NOT EXISTS (
                  SELECT 1 FROM `middleman_inventory_transactions` mit
                  WHERE mit.`middleman_id` = u.`Id`
                    AND mit.`transaction_type` = 'VENDOR_SALE'
                    AND LOWER(TRIM(mit.`transaction_id`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(p.`PurchaseCode`)) COLLATE utf8mb4_unicode_ci
              )
        ) vmp_resolved

        UNION ALL

        -- B. Pending Customer -> Middleman portal orders (`vp_sales` + `vp_sale_items`)
        SELECT
            v.`middleman_id`,
            `fn_mm_norm_crop`(i.`product_name`) AS `norm_crop`,
            i.`quantity` * IF(`fn_mm_unit_to_kg`(i.`unit`) > 0, `fn_mm_unit_to_kg`(i.`unit`), 100.000000) AS `qty_kg`
        FROM `vp_sales` v
        INNER JOIN `vp_sale_items` i ON i.`sale_id` = v.`id`
        WHERE p_user_ids IS NOT NULL AND p_user_ids <> ''
          AND v.`vendor_id` = 0
          AND v.`middleman_id` IS NOT NULL
          AND FIND_IN_SET(CAST(v.`middleman_id` AS CHAR), p_user_ids) > 0
          AND i.`quantity` > 0
          AND LOWER(COALESCE(v.`order_status`, 'Pending')) IN ('new', 'pending', 'pending confirmation')
          AND LOWER(COALESCE(v.`otp_status`, '')) NOT IN ('rejected', 'cancelled')
          AND NOT EXISTS (
              SELECT 1 FROM `middleman_inventory_transactions` mit
              WHERE mit.`middleman_id` = v.`middleman_id`
                AND mit.`transaction_type` = 'CUSTOMER_SALE'
                AND (
                    LOWER(TRIM(mit.`transaction_id`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(COALESCE(NULLIF(TRIM(v.`order_code`), ''), v.`sale_code`))) COLLATE utf8mb4_unicode_ci
                    OR LOWER(TRIM(mit.`transaction_id`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v.`sale_code`)) COLLATE utf8mb4_unicode_ci
                    OR LOWER(TRIM(mit.`transaction_id`)) COLLATE utf8mb4_unicode_ci LIKE CONCAT(LOWER(TRIM(COALESCE(NULLIF(TRIM(v.`order_code`), ''), v.`sale_code`))), '#%') COLLATE utf8mb4_unicode_ci
                )
          )

        UNION ALL

        -- C. Pending Middleman -> Vendor direct sales (`middleman_vendor_sales`)
        SELECT
            mvs.`middleman_id`,
            `fn_mm_norm_crop`(mvs.`crop_name`) AS `norm_crop`,
            mvs.`quantity` * IF(`fn_mm_unit_to_kg`(mvs.`unit`) > 0, `fn_mm_unit_to_kg`(mvs.`unit`), 100.000000) AS `qty_kg`
        FROM `middleman_vendor_sales` mvs
        WHERE p_user_ids IS NOT NULL AND p_user_ids <> ''
          AND FIND_IN_SET(CAST(mvs.`middleman_id` AS CHAR), p_user_ids) > 0
          AND mvs.`quantity` > 0
          AND LOWER(COALESCE(mvs.`status`, '')) IN ('pending', 'pending confirmation')
          AND LOWER(COALESCE(mvs.`otp_status`, '')) NOT IN ('rejected', 'cancelled', 'confirmed', 'verified')
          AND NOT EXISTS (
              SELECT 1 FROM `middleman_inventory_transactions` mit
              WHERE mit.`middleman_id` = mvs.`middleman_id`
                AND mit.`transaction_type` = 'VENDOR_SALE'
                AND LOWER(TRIM(mit.`transaction_id`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(mvs.`sale_id`)) COLLATE utf8mb4_unicode_ci
          )

        UNION ALL

        -- D. Pending Middleman -> Customer direct sales (`middleman_sales`)
        SELECT
            ms.`middleman_id`,
            `fn_mm_norm_crop`(ms.`crop_name`) AS `norm_crop`,
            ms.`quantity` * IF(`fn_mm_unit_to_kg`(ms.`unit`) > 0, `fn_mm_unit_to_kg`(ms.`unit`), 100.000000) AS `qty_kg`
        FROM `middleman_sales` ms
        WHERE p_user_ids IS NOT NULL AND p_user_ids <> ''
          AND FIND_IN_SET(CAST(ms.`middleman_id` AS CHAR), p_user_ids) > 0
          AND LOWER(COALESCE(ms.`buyer_type`, '')) = 'customer'
          AND ms.`quantity` > 0
          AND LOWER(COALESCE(ms.`status`, '')) IN ('pending', 'pending confirmation')
          AND LOWER(COALESCE(ms.`otp_status`, '')) NOT IN ('rejected', 'cancelled', 'confirmed', 'verified')
          AND NOT EXISTS (
              SELECT 1 FROM `middleman_inventory_transactions` mit
              WHERE mit.`middleman_id` = ms.`middleman_id`
                AND mit.`transaction_type` = 'CUSTOMER_SALE'
                AND LOWER(TRIM(mit.`transaction_id`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(ms.`sale_code`)) COLLATE utf8mb4_unicode_ci
          )
    ) r
    WHERE r.`norm_crop` <> '' AND r.`qty_kg` > 0
    GROUP BY r.`middleman_id`, r.`norm_crop`;
END$$

-- ----------------------------------------------------------------------------
-- 2. Single Authoritative Net Available Stock Helper (Locks Rows FOR UPDATE)
--    Computes physical available MINUS all pending outgoing reservations
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_MiddlemanGetNetAvailableCropStock`$$
CREATE PROCEDURE `sp_MiddlemanGetNetAvailableCropStock`(
    IN p_middleman_id BIGINT,
    IN p_crop_name VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_target_unit VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    OUT p_net_available DECIMAL(18,4)
)
BEGIN
    DECLARE v_target_unit VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
        DEFAULT COALESCE(NULLIF(TRIM(p_target_unit), ''), 'Quintal');
    DECLARE v_norm_crop VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
        DEFAULT `fn_mm_norm_crop`(p_crop_name);
    DECLARE v_mm_mob_user VARCHAR(20) COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_mm_mob_prof VARCHAR(20) COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_mm_code_prof VARCHAR(50) COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_mm_code_tbl VARCHAR(50) COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_mm_row_id BIGINT DEFAULT 0;
    DECLARE v_gross_avail DECIMAL(18,4) DEFAULT 0.0000;
    DECLARE v_pending_vmp DECIMAL(18,4) DEFAULT 0.0000;
    DECLARE v_pending_vp DECIMAL(18,4) DEFAULT 0.0000;
    DECLARE v_pending_mvs DECIMAL(18,4) DEFAULT 0.0000;
    DECLARE v_pending_ms DECIMAL(18,4) DEFAULT 0.0000;

    SELECT RIGHT(REGEXP_REPLACE(COALESCE(`Mobile`, ''), '[^0-9]', ''), 10)
      INTO v_mm_mob_user FROM `Users` WHERE `Id` = p_middleman_id LIMIT 1;

    SELECT RIGHT(REGEXP_REPLACE(COALESCE(`Mobile`, ''), '[^0-9]', ''), 10), COALESCE(`MiddlemanPortalId`, '')
      INTO v_mm_mob_prof, v_mm_code_prof FROM `MiddlemanProfiles` WHERE `UserId` = p_middleman_id LIMIT 1;

    SELECT `Id`, COALESCE(`MiddlemanPortalId`, '')
      INTO v_mm_row_id, v_mm_code_tbl FROM `Middleman` WHERE `UserId` = p_middleman_id LIMIT 1;

    -- Lock inventory rows for this middleman + crop so concurrent checkouts serialize
    SELECT COALESCE(SUM(`fn_mm_convert_qty`(i.`available_quantity`, i.`unit`, v_target_unit)), 0.0000)
      INTO v_gross_avail
      FROM `middleman_inventory` i
     WHERE i.`middleman_id` = p_middleman_id
       AND i.`available_quantity` > 0
       AND `fn_mm_norm_crop`(i.`crop_name`) COLLATE utf8mb4_unicode_ci = v_norm_crop
       AND `fn_mm_convert_qty`(i.`available_quantity`, i.`unit`, v_target_unit) > 0
     FOR UPDATE;

    -- Sum pending Vendor -> Middleman purchase orders
    SELECT COALESCE(SUM(`fn_mm_convert_qty`(p.`Quantity`, p.`Unit`, v_target_unit)), 0.0000)
      INTO v_pending_vmp
      FROM `vendor_middleman_purchases` p
      INNER JOIN `vendor_middlemen` vm ON vm.`Id` = p.`MiddlemanId`
     WHERE COALESCE(p.`PaymentStatus`, '') <> 'Draft'
       AND LOWER(COALESCE(NULLIF(TRIM(p.`OrderStatus`), ''), 'Pending')) = 'pending'
       AND `fn_mm_norm_crop`(p.`CropName`) COLLATE utf8mb4_unicode_ci = v_norm_crop
       AND (
           EXISTS (
               SELECT 1 FROM `vendor_middleman_links` vml
               WHERE vml.`VendorMiddlemanId` = vm.`Id`
                 AND (vml.`MiddlemanId` = p_middleman_id OR (v_mm_row_id > 0 AND vml.`MiddlemanId` = v_mm_row_id))
           )
           OR (v_mm_mob_user <> '' AND RIGHT(REGEXP_REPLACE(COALESCE(vm.`MobileNumber`, ''), '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci = v_mm_mob_user)
           OR (v_mm_mob_prof <> '' AND RIGHT(REGEXP_REPLACE(COALESCE(vm.`MobileNumber`, ''), '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci = v_mm_mob_prof)
           OR (v_mm_code_prof <> '' AND LOWER(TRIM(COALESCE(vm.`MiddlemanCode`, ''))) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_mm_code_prof)) COLLATE utf8mb4_unicode_ci)
           OR (v_mm_code_tbl <> '' AND LOWER(TRIM(COALESCE(vm.`MiddlemanCode`, ''))) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_mm_code_tbl)) COLLATE utf8mb4_unicode_ci)
       )
       AND NOT EXISTS (
           SELECT 1 FROM `middleman_inventory_transactions` mit
           WHERE mit.`middleman_id` = p_middleman_id
             AND mit.`transaction_type` = 'VENDOR_SALE'
             AND LOWER(TRIM(mit.`transaction_id`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(p.`PurchaseCode`)) COLLATE utf8mb4_unicode_ci
       );

    -- Sum pending Customer -> Middleman portal orders
    SELECT COALESCE(SUM(`fn_mm_convert_qty`(i.`quantity`, i.`unit`, v_target_unit)), 0.0000)
      INTO v_pending_vp
      FROM `vp_sales` v
      INNER JOIN `vp_sale_items` i ON i.`sale_id` = v.`id`
     WHERE v.`vendor_id` = 0
       AND v.`middleman_id` = p_middleman_id
       AND i.`quantity` > 0
       AND `fn_mm_norm_crop`(i.`product_name`) COLLATE utf8mb4_unicode_ci = v_norm_crop
       AND LOWER(COALESCE(v.`order_status`, 'Pending')) IN ('new', 'pending', 'pending confirmation')
       AND LOWER(COALESCE(v.`otp_status`, '')) NOT IN ('rejected', 'cancelled')
       AND NOT EXISTS (
           SELECT 1 FROM `middleman_inventory_transactions` mit
           WHERE mit.`middleman_id` = p_middleman_id
             AND mit.`transaction_type` = 'CUSTOMER_SALE'
             AND (
                 LOWER(TRIM(mit.`transaction_id`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(COALESCE(NULLIF(TRIM(v.`order_code`), ''), v.`sale_code`))) COLLATE utf8mb4_unicode_ci
                 OR LOWER(TRIM(mit.`transaction_id`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v.`sale_code`)) COLLATE utf8mb4_unicode_ci
                 OR LOWER(TRIM(mit.`transaction_id`)) COLLATE utf8mb4_unicode_ci LIKE CONCAT(LOWER(TRIM(COALESCE(NULLIF(TRIM(v.`order_code`), ''), v.`sale_code`))), '#%') COLLATE utf8mb4_unicode_ci
             )
       );

    -- Sum pending Middleman -> Vendor direct sales
    SELECT COALESCE(SUM(`fn_mm_convert_qty`(mvs.`quantity`, mvs.`unit`, v_target_unit)), 0.0000)
      INTO v_pending_mvs
      FROM `middleman_vendor_sales` mvs
     WHERE mvs.`middleman_id` = p_middleman_id
       AND mvs.`quantity` > 0
       AND `fn_mm_norm_crop`(mvs.`crop_name`) COLLATE utf8mb4_unicode_ci = v_norm_crop
       AND LOWER(COALESCE(mvs.`status`, '')) IN ('pending', 'pending confirmation')
       AND LOWER(COALESCE(mvs.`otp_status`, '')) NOT IN ('rejected', 'cancelled', 'confirmed', 'verified')
       AND NOT EXISTS (
           SELECT 1 FROM `middleman_inventory_transactions` mit
           WHERE mit.`middleman_id` = p_middleman_id
             AND mit.`transaction_type` = 'VENDOR_SALE'
             AND LOWER(TRIM(mit.`transaction_id`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(mvs.`sale_id`)) COLLATE utf8mb4_unicode_ci
       );

    -- Sum pending Middleman -> Customer direct sales
    SELECT COALESCE(SUM(`fn_mm_convert_qty`(ms.`quantity`, ms.`unit`, v_target_unit)), 0.0000)
      INTO v_pending_ms
      FROM `middleman_sales` ms
     WHERE ms.`middleman_id` = p_middleman_id
       AND LOWER(COALESCE(ms.`buyer_type`, '')) = 'customer'
       AND ms.`quantity` > 0
       AND `fn_mm_norm_crop`(ms.`crop_name`) COLLATE utf8mb4_unicode_ci = v_norm_crop
       AND LOWER(COALESCE(ms.`status`, '')) IN ('pending', 'pending confirmation')
       AND LOWER(COALESCE(ms.`otp_status`, '')) NOT IN ('rejected', 'cancelled', 'confirmed', 'verified')
       AND NOT EXISTS (
           SELECT 1 FROM `middleman_inventory_transactions` mit
           WHERE mit.`middleman_id` = p_middleman_id
             AND mit.`transaction_type` = 'CUSTOMER_SALE'
             AND LOWER(TRIM(mit.`transaction_id`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(ms.`sale_code`)) COLLATE utf8mb4_unicode_ci
       );

    SET p_net_available = GREATEST(0.0000, v_gross_avail - (v_pending_vmp + v_pending_vp + v_pending_mvs + v_pending_ms));
END$$

-- ----------------------------------------------------------------------------
-- 3. Authoritative Available Stock Lookup (Subtracted Pending Reservations)
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_MiddlemanGetAvailableStockForSale`$$
CREATE PROCEDURE `sp_MiddlemanGetAvailableStockForSale`(
    IN p_middleman_id BIGINT,
    IN p_crop_name VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_variety VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_unit VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
)
BEGIN
    DECLARE v_net DECIMAL(18,4) DEFAULT 0.0000;
    CALL `sp_MiddlemanGetNetAvailableCropStock`(p_middleman_id, p_crop_name, p_unit, v_net);
    SELECT COALESCE(ROUND(v_net, 2), 0.00) AS `available_quantity`;
END$$

-- ----------------------------------------------------------------------------
-- 4. Atomic Customer Checkout Stock Validation SP (Locks Inventory Rows)
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_CustomerValidateMiddlemanOrderStock`$$
CREATE PROCEDURE `sp_CustomerValidateMiddlemanOrderStock`(
    IN p_middleman_inventory_id BIGINT,
    IN p_quantity DECIMAL(18,4)
)
BEGIN
    DECLARE v_mm_id BIGINT DEFAULT NULL;
    DECLARE v_crop_name VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_unit VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_net_avail DECIMAL(18,4) DEFAULT 0.0000;
    DECLARE v_msg VARCHAR(255) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;

    SELECT `middleman_id`, `crop_name`, COALESCE(NULLIF(TRIM(`unit`), ''), 'Quintal')
      INTO v_mm_id, v_crop_name, v_unit
      FROM `middleman_inventory`
     WHERE `id` = p_middleman_inventory_id
     LIMIT 1
     FOR UPDATE;

    IF v_mm_id IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '404|Selected Middleman product is no longer available.';
    END IF;

    IF p_quantity IS NULL OR p_quantity <= 0 THEN
        SET v_msg = CONCAT('400|Order quantity for ''', v_crop_name, ''' must be greater than zero.');
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = v_msg;
    END IF;

    CALL `sp_MiddlemanGetNetAvailableCropStock`(v_mm_id, v_crop_name, v_unit, v_net_avail);

    IF ROUND(v_net_avail, 2) <= 0 OR ROUND(v_net_avail, 2) + 0.0001 < p_quantity THEN
        SET v_msg = CONCAT(
            '409|Insufficient available stock. Only ',
            FORMAT(ROUND(v_net_avail, 2), 2), ' ', v_unit, ' are available.'
        );
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = v_msg;
    END IF;
END$$

-- ----------------------------------------------------------------------------
-- 5. Vendor -> Middleman Order Creation (`sp_Vendor_CreateMiddlemanPurchase`)
--    Uses Net Available Stock (with FOR UPDATE lock & pending deduction)
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_Vendor_CreateMiddlemanPurchase`$$
CREATE PROCEDURE `sp_Vendor_CreateMiddlemanPurchase`(
    IN p_vendor_id BIGINT,
    IN p_middleman_id BIGINT,
    IN p_purchase_code VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_bill_number VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_crop_name VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_crop_variety VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_quantity DECIMAL(12,2),
    IN p_unit VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_rate_per_unit DECIMAL(12,2),
    IN p_total_amount DECIMAL(14,2),
    IN p_due_amount DECIMAL(14,2),
    IN p_payment_status VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_purchase_date DATETIME(6)
)
BEGIN
    DECLARE v_new_id BIGINT;
    DECLARE v_resolved_mid_id BIGINT DEFAULT NULL;
    DECLARE v_agency_name VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_mid_code VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_mid_mobile VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_mm_norm_mob VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_mm_portal_user_id BIGINT DEFAULT NULL;
    DECLARE v_plat_uid BIGINT DEFAULT NULL;
    DECLARE v_plat_code VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_plat_name VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_plat_biz VARCHAR(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_plat_email VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_plat_mob VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_plat_city VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_plat_state VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_mm_avail_qty DECIMAL(18,4) DEFAULT 0.0000;
    DECLARE v_clean_unit VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_vendor_user_id BIGINT DEFAULT NULL;
    DECLARE v_vendor_name VARCHAR(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_vendor_code VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_vendor_mob VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_order_status VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT 'Accepted';
    DECLARE v_stock_id BIGINT;
    DECLARE v_stock_code VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_batch_num VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_mov_code VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_stock_cnt INT DEFAULT 0;
    DECLARE v_mov_cnt INT DEFAULT 0;
    DECLARE v_vch_cnt INT DEFAULT 0;
    DECLARE v_vch_code VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_msg VARCHAR(255) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        RESIGNAL;
    END;

    IF p_crop_name IS NULL OR TRIM(p_crop_name) = '' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '400|Product/crop name is required.';
    END IF;
    IF p_quantity IS NULL OR p_quantity <= 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '400|Order quantity must be greater than zero.';
    END IF;
    IF p_rate_per_unit IS NULL OR p_rate_per_unit < 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '400|Rate per unit cannot be negative.';
    END IF;
    IF p_total_amount IS NULL OR p_total_amount < 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '400|Total amount cannot be negative.';
    END IF;

    SET v_clean_unit = COALESCE(NULLIF(TRIM(p_unit), ''), 'Quintal');

    SELECT `Id` INTO v_resolved_mid_id
      FROM `vendor_middlemen`
     WHERE `Id` = p_middleman_id AND `VendorId` = p_vendor_id
     LIMIT 1;

    IF v_resolved_mid_id IS NULL THEN
        SELECT u.`Id`,
               COALESCE(NULLIF(TRIM(mp.`MiddlemanPortalId`), ''), CONCAT('MID-', YEAR(u.`CreatedAt`), '-', LPAD(u.`Id`, 4, '0'))),
               COALESCE(NULLIF(TRIM(u.`FullName`), ''), 'Middleman'),
               COALESCE(NULLIF(TRIM(mp.`RegisteredBusinessName`), ''), NULLIF(TRIM(u.`FullName`), ''), 'Middleman'),
               u.`Email`,
               COALESCE(NULLIF(TRIM(u.`Mobile`), ''), COALESCE(mp.`Mobile`, '')),
               COALESCE(NULLIF(TRIM(mp.`District`), ''), COALESCE(mp.`VillageArea`, '')),
               COALESCE(NULLIF(TRIM(mp.`State`), ''), 'Andhra Pradesh')
          INTO v_plat_uid, v_plat_code, v_plat_name, v_plat_biz, v_plat_email, v_plat_mob, v_plat_city, v_plat_state
          FROM `Users` u
          LEFT JOIN `MiddlemanProfiles` mp ON mp.`UserId` = u.`Id`
         WHERE u.`Role` IN ('Middleman', '2')
           AND u.`IsActive` = 1
           AND (u.`Id` = p_middleman_id OR mp.`Id` = p_middleman_id)
         LIMIT 1;

        IF v_plat_uid IS NULL THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '404|Middleman not found for this vendor.';
        END IF;

        SET v_mm_portal_user_id = v_plat_uid;

        SELECT `Id` INTO v_resolved_mid_id
          FROM `vendor_middlemen`
         WHERE `VendorId` = p_vendor_id
           AND (
               (`MiddlemanCode` COLLATE utf8mb4_unicode_ci = v_plat_code COLLATE utf8mb4_unicode_ci)
               OR (v_plat_mob IS NOT NULL AND v_plat_mob <> ''
                   AND RIGHT(REGEXP_REPLACE(COALESCE(`MobileNumber`, ''), '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci = RIGHT(REGEXP_REPLACE(v_plat_mob, '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci)
           )
         LIMIT 1;

        IF v_resolved_mid_id IS NULL THEN
            INSERT INTO `vendor_middlemen` (
                `VendorId`, `MiddlemanCode`, `FullName`, `BusinessName`, `Email`, `MobileNumber`,
                `District`, `State`, `Status`, `RegisteredAt`, `CreatedAt`, `UpdatedAt`
            ) VALUES (
                p_vendor_id, v_plat_code, v_plat_name, v_plat_biz, v_plat_email, COALESCE(v_plat_mob, ''),
                COALESCE(v_plat_city, ''), COALESCE(v_plat_state, 'Andhra Pradesh'),
                'Active', UTC_TIMESTAMP(6), UTC_TIMESTAMP(6), UTC_TIMESTAMP(6)
            );
            SET v_resolved_mid_id = LAST_INSERT_ID();
        END IF;

        INSERT IGNORE INTO `vendor_middleman_links` (`VendorMiddlemanId`, `MiddlemanId`, `LinkedBy`, `CreatedAt`)
        VALUES (v_resolved_mid_id, v_plat_uid, 'Auto', UTC_TIMESTAMP(6));
    END IF;

    SET p_middleman_id = v_resolved_mid_id;

    IF p_purchase_date IS NULL THEN
        SET p_purchase_date = CURRENT_TIMESTAMP(6);
    END IF;

    SELECT COALESCE(NULLIF(TRIM(`BusinessName`), ''), `FullName`), `MiddlemanCode`, `MobileNumber`
      INTO v_agency_name, v_mid_code, v_mid_mobile
      FROM `vendor_middlemen`
     WHERE `Id` = p_middleman_id;

    SET v_mm_norm_mob = RIGHT(REGEXP_REPLACE(COALESCE(v_mid_mobile, ''), '[^0-9]', ''), 10);

    IF v_mm_portal_user_id IS NULL THEN
        SELECT COALESCE(
            (SELECT vml.`MiddlemanId` FROM `vendor_middleman_links` vml WHERE vml.`VendorMiddlemanId` = p_middleman_id LIMIT 1),
            (SELECT mp.`UserId` FROM `MiddlemanProfiles` mp WHERE (v_mm_norm_mob <> '' AND RIGHT(REGEXP_REPLACE(COALESCE(mp.`Mobile`, ''), '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci = v_mm_norm_mob) OR (v_mid_code <> '' AND LOWER(TRIM(mp.`MiddlemanPortalId`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_mid_code)) COLLATE utf8mb4_unicode_ci) LIMIT 1),
            (SELECT u.`Id` FROM `Users` u WHERE u.`Role` IN ('Middleman', '2') AND v_mm_norm_mob <> '' AND RIGHT(REGEXP_REPLACE(COALESCE(u.`Mobile`, ''), '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci = v_mm_norm_mob LIMIT 1)
        ) INTO v_mm_portal_user_id;
    END IF;

    -- Sync confirmed Farmer purchases BEFORE opening main purchase transaction
    IF v_mm_portal_user_id IS NOT NULL AND v_mm_portal_user_id > 0 AND LOWER(COALESCE(p_payment_status, '')) <> 'draft' THEN
        CALL `sp_MiddlemanSyncConfirmedPurchasesToInventory`(v_mm_portal_user_id);
    END IF;

    START TRANSACTION;

    IF v_mm_portal_user_id IS NOT NULL AND v_mm_portal_user_id > 0 THEN
        SET v_order_status = 'Pending';

        IF LOWER(COALESCE(p_payment_status, '')) <> 'draft' THEN
            CALL `sp_MiddlemanGetNetAvailableCropStock`(v_mm_portal_user_id, p_crop_name, v_clean_unit, v_mm_avail_qty);

            IF ROUND(v_mm_avail_qty, 2) <= 0 OR ROUND(v_mm_avail_qty, 2) + 0.0001 < p_quantity THEN
                ROLLBACK;
                SET v_msg = CONCAT('409|Insufficient available stock. Only ', FORMAT(ROUND(v_mm_avail_qty, 2), 2), ' ', v_clean_unit, ' are available.');
                SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = v_msg;
            END IF;
        END IF;
    END IF;

    INSERT INTO `vendor_middleman_purchases` (
        `MiddlemanId`, `PurchaseCode`, `BillNumber`, `CropName`, `CropVariety`,
        `Quantity`, `Unit`, `RatePerUnit`, `TotalAmount`, `DueAmount`,
        `PaymentStatus`, `OrderStatus`, `PurchaseDate`, `CreatedAt`
    ) VALUES (
        p_middleman_id, p_purchase_code, p_bill_number, TRIM(p_crop_name), COALESCE(NULLIF(TRIM(p_crop_variety), ''), 'Standard'),
        p_quantity, v_clean_unit, p_rate_per_unit, p_total_amount, p_due_amount,
        p_payment_status, v_order_status, p_purchase_date, CURRENT_TIMESTAMP(6)
    );

    SET v_new_id = LAST_INSERT_ID();

    IF v_order_status = 'Accepted' THEN
        SELECT COALESCE(MAX(`Id`), 0) INTO v_stock_cnt FROM `vendor_raw_material_stocks`;
        SET v_stock_code = CONCAT('STK-', LPAD(v_stock_cnt + 1, 4, '0'));
        SET v_batch_num = CONCAT('BCH-', UPPER(LEFT(REPLACE(TRIM(p_crop_name), ' ', ''), 3)), '-', LPAD(v_stock_cnt + 1, 3, '0'));

        INSERT INTO `vendor_raw_material_stocks` (
            `VendorId`, `StockCode`, `CropName`, `CropVariety`, `SupplierName`,
            `SupplierCategory`, `PurchaseId`, `BatchNumber`, `PurchaseDate`,
            `PurchasedQuantity`, `ProcessedQuantity`, `AvailableQuantity`, `Unit`,
            `AverageCost`, `QualityGrade`, `Status`, `MinThresholdQuantity`,
            `CreatedAt`, `UpdatedAt`
        ) VALUES (
            p_vendor_id, v_stock_code, TRIM(p_crop_name), COALESCE(NULLIF(TRIM(p_crop_variety), ''), 'Standard'), COALESCE(v_agency_name, 'Middleman'),
            'Middleman', p_purchase_code, v_batch_num, p_purchase_date,
            p_quantity, 0.00, p_quantity, v_clean_unit,
            p_rate_per_unit, 'Grade A (Standard FAQ)', 'In Stock', 15.00,
            CURRENT_TIMESTAMP(6), CURRENT_TIMESTAMP(6)
        );
        SET v_stock_id = LAST_INSERT_ID();

        SELECT COALESCE(MAX(`Id`), 0) INTO v_mov_cnt FROM `vendor_stock_movements`;
        SET v_mov_code = CONCAT('MOV-', LPAD(v_mov_cnt + 1, 4, '0'));
        INSERT INTO `vendor_stock_movements` (
            `StockId`, `MovementCode`, `MovementDate`, `BatchNumber`, `CropName`,
            `MovementType`, `ReferenceId`, `QuantityChange`, `Unit`, `BalanceAfter`,
            `Remarks`, `CreatedAt`
        ) VALUES (
            v_stock_id, v_mov_code, CURRENT_TIMESTAMP(6), v_batch_num, TRIM(p_crop_name),
            'Purchase Inward', p_purchase_code, p_quantity, v_clean_unit, p_quantity,
            CONCAT('Stock inward for ', TRIM(p_crop_name), ' (Middleman purchase from ', COALESCE(v_agency_name, 'Middleman'), ')'),
            CURRENT_TIMESTAMP(6)
        );

        SELECT COALESCE(MAX(`id`), 0) INTO v_vch_cnt FROM `vp_ledger_entries`;
        SET v_vch_code = CONCAT('VCH-', LPAD(v_vch_cnt + 1, 4, '0'));
        INSERT INTO `vp_ledger_entries` (
            `vendor_id`, `voucher_code`, `transaction_code`, `entry_date`,
            `description`, `party_name`, `party_code`, `party_category`,
            `ledger_category`, `debit`, `credit`, `expected_payment_date`,
            `status`, `settled_amount`, `created_at`, `updated_at`
        ) VALUES (
            p_vendor_id, v_vch_code, p_purchase_code, p_purchase_date,
            CONCAT('Middleman Procurement - ', TRIM(p_crop_name), ' (', p_quantity, ' ', v_clean_unit, ')'),
            COALESCE(v_agency_name, 'Middleman'), v_mid_code, 'Middleman',
            'Purchase', 0.00, p_total_amount, DATE(p_purchase_date),
            CASE WHEN p_due_amount <= 0 THEN 'Paid' WHEN p_due_amount < p_total_amount THEN 'Partial' ELSE 'Unpaid' END,
            p_total_amount - p_due_amount, CURRENT_TIMESTAMP(6), CURRENT_TIMESTAMP(6)
        );
    END IF;

    SELECT v.`UserId`, COALESCE(v.`VendorCode`, vp.`vendor_code`, CONCAT('VEN-', v.`Id`)),
           COALESCE(NULLIF(TRIM(vp.`business_name`), ''), u.`FullName`, 'Vendor'),
           COALESCE(vp.`mobile`, u.`Mobile`, '')
      INTO v_vendor_user_id, v_vendor_code, v_vendor_name, v_vendor_mob
      FROM `Vendors` v
      LEFT JOIN `Users` u ON u.`Id` = v.`UserId`
      LEFT JOIN `vendor_profiles` vp ON vp.`vendor_id` = v.`Id`
     WHERE v.`Id` = p_vendor_id
     LIMIT 1;

    CALL `sp_VM_UpsertCentralizedTransaction`(
        p_purchase_code, 'VendorPurchase', p_bill_number,
        'Vendor', v_vendor_user_id, p_vendor_id, v_vendor_name, v_vendor_code, v_vendor_mob,
        'Middleman', v_mm_portal_user_id, p_middleman_id, v_agency_name, v_mid_code, v_mid_mobile,
        TRIM(p_crop_name), COALESCE(NULLIF(TRIM(p_crop_variety), ''), 'Standard'), p_quantity, v_clean_unit, p_rate_per_unit,
        p_total_amount, GREATEST(0, p_total_amount - p_due_amount), p_due_amount,
        v_order_status, p_payment_status, IF(v_order_status = 'Pending', 'Pending', 'Verified'), NULL,
        p_purchase_date, IF(v_order_status = 'Accepted', UTC_TIMESTAMP(6), NULL)
    );

    IF v_mm_portal_user_id IS NOT NULL AND v_mm_portal_user_id > 0 THEN
        INSERT INTO `MiddlemanNotifications` (
            `UserId`, `Title`, `Description`, `Category`, `Priority`,
            `ActorName`, `ReferenceNumber`, `ModuleUrl`, `IsRead`, `CreatedAt`
        ) VALUES (
            v_mm_portal_user_id,
            CONCAT('New Vendor Purchase Order - ', p_purchase_code),
            CONCAT(COALESCE(v_vendor_name, 'Vendor'), ' placed order ', p_purchase_code, ' for ', p_quantity, ' ', v_clean_unit, ' of ', TRIM(p_crop_name), '.'),
            'Sales', 'High', COALESCE(v_vendor_name, 'Vendor'), p_purchase_code, '/middleman/vendor-sales', 0, NOW(6)
        );
    END IF;

    COMMIT;

    SELECT
        p.`Id`, p.`PurchaseCode`, 'Middleman' AS SupplierCategory, m.`Id` AS SupplierId,
        m.`MiddlemanCode` AS SupplierCode, m.`FullName` AS SupplierName, m.`MobileNumber` AS MobileNumber,
        p.`BillNumber`, p.`CropName`, p.`CropVariety`, p.`Quantity`, p.`Unit`, p.`RatePerUnit`,
        p.`TotalAmount`, p.`DueAmount`, (p.`TotalAmount` - p.`DueAmount`) AS PaidAmount,
        p.`PaymentStatus`, p.`OrderStatus`, p.`RejectionReason`, p.`DecisionAt`, p.`PurchaseDate`, p.`CreatedAt`
    FROM `vendor_middleman_purchases` p
    INNER JOIN `vendor_middlemen` m ON p.`MiddlemanId` = m.`Id`
    WHERE p.`Id` = v_new_id;
END$$

-- ----------------------------------------------------------------------------
-- 6. Restore Stock Check & FIFO Deduction in `sp_MiddlemanAcceptIncomingCustomerOrder`
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_MiddlemanAcceptIncomingCustomerOrder`$$
CREATE PROCEDURE `sp_MiddlemanAcceptIncomingCustomerOrder`(
    IN p_middleman_user_id BIGINT,
    IN p_order_identifier VARCHAR(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
)
BEGIN
    DECLARE v_clean_id VARCHAR(64) COLLATE utf8mb4_unicode_ci DEFAULT TRIM(COALESCE(p_order_identifier, ''));
    DECLARE v_vp_id BIGINT DEFAULT NULL;
    DECLARE v_vp_code VARCHAR(50) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_vp_status VARCHAR(30) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_ms_id BIGINT DEFAULT NULL;
    DECLARE v_ms_code VARCHAR(50) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_ms_status VARCHAR(50) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_ms_otp VARCHAR(50) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_ms_crop VARCHAR(150) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_ms_var VARCHAR(100) COLLATE utf8mb4_unicode_ci DEFAULT 'Standard';
    DECLARE v_ms_qty DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_ms_unit VARCHAR(30) COLLATE utf8mb4_unicode_ci DEFAULT 'Quintal';
    DECLARE v_item_id BIGINT;
    DECLARE v_item_cnt INT DEFAULT 0;
    DECLARE v_item_prod VARCHAR(150) COLLATE utf8mb4_unicode_ci;
    DECLARE v_item_var VARCHAR(100) COLLATE utf8mb4_unicode_ci;
    DECLARE v_item_qty DECIMAL(18,2);
    DECLARE v_item_unit VARCHAR(30) COLLATE utf8mb4_unicode_ci;
    DECLARE v_item_txn VARCHAR(50) COLLATE utf8mb4_unicode_ci;
    DECLARE v_done TINYINT DEFAULT 0;
    DECLARE v_now DATETIME(6);
    DECLARE v_msg VARCHAR(255) COLLATE utf8mb4_unicode_ci;

    DECLARE item_cursor CURSOR FOR
        SELECT `id`, `product_name`, COALESCE(NULLIF(TRIM(`batch_code`), ''), 'Standard'),
               `quantity`, COALESCE(NULLIF(TRIM(`unit`), ''), 'Quintal')
          FROM `vp_sale_items`
         WHERE `sale_id` = v_vp_id
           AND `quantity` > 0
         ORDER BY `id` ASC;

    DECLARE CONTINUE HANDLER FOR NOT FOUND SET v_done = 1;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        RESIGNAL;
    END;

    IF v_clean_id = '' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '400|Order identifier is required.';
    END IF;

    CALL `sp_MiddlemanSyncConfirmedPurchasesToInventory`(p_middleman_user_id);

    START TRANSACTION;

    SELECT v.`id`, COALESCE(NULLIF(TRIM(v.`order_code`), ''), v.`sale_code`), v.`order_status`
      INTO v_vp_id, v_vp_code, v_vp_status
      FROM `vp_sales` v
     WHERE v.`middleman_id` = p_middleman_user_id
       AND v.`vendor_id` = 0
       AND LOWER(COALESCE(v.`order_status`, '')) <> 'draft'
       AND (
           (v_clean_id REGEXP '^[0-9]+$' AND v.`id` = CAST(v_clean_id AS UNSIGNED))
           OR LOWER(TRIM(v.`order_code`)) COLLATE utf8mb4_unicode_ci = LOWER(v_clean_id) COLLATE utf8mb4_unicode_ci
           OR LOWER(TRIM(v.`sale_code`)) COLLATE utf8mb4_unicode_ci = LOWER(v_clean_id) COLLATE utf8mb4_unicode_ci
       )
       AND NOT EXISTS (
           SELECT 1 FROM `middleman_sales` ms
           WHERE ms.`middleman_id` = p_middleman_user_id
             AND LOWER(TRIM(ms.`sale_code`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v.`sale_code`)) COLLATE utf8mb4_unicode_ci
       )
     LIMIT 1
     FOR UPDATE;

    IF v_vp_id IS NOT NULL THEN
        IF LOWER(COALESCE(v_vp_status, '')) NOT IN ('new', 'pending', 'pending confirmation', 'confirmed') THEN
            ROLLBACK;
            SET v_msg = CONCAT('409|Only pending orders can be accepted. This order is already ', v_vp_status, '.');
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = v_msg;
        END IF;

        SELECT COUNT(*) INTO v_item_cnt FROM `vp_sale_items` WHERE `sale_id` = v_vp_id AND `quantity` > 0;

        SET v_done = 0;
        OPEN item_cursor;
        item_loop: LOOP
            FETCH item_cursor INTO v_item_id, v_item_prod, v_item_var, v_item_qty, v_item_unit;
            IF v_done = 1 THEN
                LEAVE item_loop;
            END IF;

            SET v_item_txn = IF(v_item_cnt <= 1, LEFT(v_vp_code, 50), LEFT(CONCAT(v_vp_code, '#', v_item_id), 50));
            CALL `sp_MiddlemanConsumeInventoryForSale`(
                p_middleman_user_id, v_item_txn, 'CUSTOMER_SALE',
                v_item_prod, v_item_var, v_item_qty, v_item_unit
            );
        END LOOP;
        CLOSE item_cursor;

        SET v_now = UTC_TIMESTAMP(6);
        UPDATE `vp_sales`
           SET `order_status` = 'Accepted',
               `otp_status` = IF(LOWER(COALESCE(`otp_status`, '')) IN ('verified', 'confirmed'), `otp_status`, 'Not Required'),
               `cancel_reason` = NULL,
               `updated_at` = v_now
         WHERE `id` = v_vp_id
           AND `middleman_id` = p_middleman_user_id
           AND LOWER(COALESCE(`order_status`, '')) IN ('new', 'pending', 'pending confirmation', 'confirmed');

        IF ROW_COUNT() = 0 THEN
            ROLLBACK;
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '409|Order is no longer pending.';
        END IF;

        UPDATE `vp_otp_confirmations`
           SET `otp_status` = IF(LOWER(COALESCE(`otp_status`, '')) IN ('verified', 'confirmed'), `otp_status`, 'Not Required'),
               `confirmed_at` = COALESCE(`confirmed_at`, v_now),
               `updated_at` = v_now
         WHERE `sale_id` = v_vp_id
            OR LOWER(TRIM(`transaction_code`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_vp_code)) COLLATE utf8mb4_unicode_ci;

        UPDATE `middleman_confirmations`
           SET `otp_status` = IF(LOWER(COALESCE(`otp_status`, '')) IN ('confirmed', 'verified'), `otp_status`, 'Not Required'),
               `confirmation_date` = COALESCE(`confirmation_date`, v_now),
               `updated_at` = v_now
         WHERE `middleman_id` = p_middleman_user_id
           AND LOWER(TRIM(`transaction_id`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_vp_code)) COLLATE utf8mb4_unicode_ci
           AND LOWER(COALESCE(`otp_status`, '')) NOT IN ('confirmed', 'verified', 'rejected');

        COMMIT;
        CALL `sp_MiddlemanGetIncomingCustomerOrderById`(p_middleman_user_id, v_vp_code);
    ELSE
        SELECT ms.`id`, ms.`sale_code`, ms.`status`, ms.`otp_status`,
               ms.`crop_name`, COALESCE(NULLIF(TRIM(ms.`variety`), ''), 'Standard'),
               ms.`quantity`, COALESCE(NULLIF(TRIM(ms.`unit`), ''), 'Quintal')
          INTO v_ms_id, v_ms_code, v_ms_status, v_ms_otp,
               v_ms_crop, v_ms_var, v_ms_qty, v_ms_unit
          FROM `middleman_sales` ms
         WHERE ms.`middleman_id` = p_middleman_user_id
           AND LOWER(COALESCE(ms.`buyer_type`, '')) = 'customer'
           AND LOWER(COALESCE(ms.`order_source`, '')) = 'customer portal'
           AND LOWER(COALESCE(ms.`status`, '')) <> 'draft'
           AND (
               (v_clean_id REGEXP '^[0-9]+$' AND ms.`id` = CAST(v_clean_id AS UNSIGNED))
               OR LOWER(TRIM(ms.`sale_code`)) COLLATE utf8mb4_unicode_ci = LOWER(v_clean_id) COLLATE utf8mb4_unicode_ci
           )
         LIMIT 1
         FOR UPDATE;

        IF v_ms_id IS NULL THEN
            ROLLBACK;
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '404|Incoming customer order not found.';
        END IF;

        IF LOWER(COALESCE(v_ms_status, '')) IN ('accepted', 'confirmed', 'completed', 'rejected', 'cancelled')
           OR LOWER(COALESCE(v_ms_otp, '')) IN ('confirmed', 'verified', 'rejected') THEN
            ROLLBACK;
            SET v_msg = CONCAT('409|Only pending orders can be accepted. This order is already ', v_ms_status, '.');
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = v_msg;
        END IF;

        IF v_ms_qty > 0 THEN
            CALL `sp_MiddlemanConsumeInventoryForSale`(
                p_middleman_user_id, v_ms_code, 'CUSTOMER_SALE',
                v_ms_crop, v_ms_var, v_ms_qty, v_ms_unit
            );
        END IF;

        SET v_now = UTC_TIMESTAMP(6);
        UPDATE `middleman_sales`
           SET `status` = 'Accepted',
               `otp_status` = IF(LOWER(COALESCE(`otp_status`, '')) IN ('verified', 'confirmed'), `otp_status`, 'Not Required'),
               `confirmation_date` = v_now,
               `rejection_reason` = NULL,
               `decision_at` = v_now,
               `decision_by_user_id` = p_middleman_user_id,
               `updated_at` = v_now
         WHERE `id` = v_ms_id
           AND `middleman_id` = p_middleman_user_id
           AND LOWER(COALESCE(`status`, '')) NOT IN ('accepted', 'confirmed', 'completed', 'rejected', 'cancelled');

        IF ROW_COUNT() = 0 THEN
            ROLLBACK;
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '409|Order is no longer pending.';
        END IF;

        UPDATE `middleman_confirmations`
           SET `otp_status` = IF(LOWER(COALESCE(`otp_status`, '')) IN ('confirmed', 'verified'), `otp_status`, 'Not Required'),
               `confirmation_date` = COALESCE(`confirmation_date`, v_now),
               `updated_at` = v_now
         WHERE `middleman_id` = p_middleman_user_id
           AND LOWER(TRIM(`transaction_id`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_ms_code)) COLLATE utf8mb4_unicode_ci
           AND LOWER(COALESCE(`otp_status`, '')) NOT IN ('confirmed', 'verified', 'rejected');

        COMMIT;
        CALL `sp_MiddlemanGetIncomingCustomerOrderById`(p_middleman_user_id, v_ms_code);
    END IF;
END$$

-- ----------------------------------------------------------------------------
-- 7. Update `sp_vp_otp_verify` Middleman Branch so OTP verification also
--    validates & deducts Middleman inventory atomically
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_vp_otp_verify`$$
CREATE PROCEDURE `sp_vp_otp_verify`(
    IN p_vendor BIGINT,
    IN p_id BIGINT,
    IN p_otp VARCHAR(10) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
)
BEGIN
    DECLARE v_status VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_hash VARCHAR(255) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_attempts INT;
    DECLARE v_expires DATETIME(6);
    DECLARE v_sale BIGINT;
    DECLARE v_txn VARCHAR(40) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_party VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_party_code VARCHAR(40) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_party_cat VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_type VARCHAR(40) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_sale_status VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_left INT;
    DECLARE v_ok TINYINT DEFAULT 0;
    DECLARE v_msg VARCHAR(255) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_voucher_id BIGINT;
    DECLARE v_total DECIMAL(18,2);
    DECLARE v_exp_pay DATE;
    DECLARE v_cust VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_cust_code VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_order_code VARCHAR(40) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_desc VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_qty DECIMAL(18,3);
    DECLARE v_unit VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_product VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_vmp_id BIGINT DEFAULT NULL;
    DECLARE v_vmp_mid_row BIGINT DEFAULT NULL;
    DECLARE v_vmp_status VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_vmp_crop VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_vmp_var VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_vmp_qty DECIMAL(12,2);
    DECLARE v_vmp_unit VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_mm_portal_uid BIGINT DEFAULT NULL;
    DECLARE v_mm_mob VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_mm_code VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        RESIGNAL;
    END;

    START TRANSACTION;

    SELECT otp_status, otp_hash, attempts, expires_at, sale_id, transaction_code, party_name, party_code, party_category, transaction_type
      INTO v_status, v_hash, v_attempts, v_expires, v_sale, v_txn, v_party, v_party_code, v_party_cat, v_type
      FROM vp_otp_confirmations WHERE id = p_id AND vendor_id = p_vendor FOR UPDATE;

    IF v_status IS NULL THEN
        ROLLBACK;
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '404|OTP confirmation not found.';
    END IF;
    IF LOWER(v_status) IN ('verified', 'confirmed') THEN
        ROLLBACK;
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '409|This transaction is already verified.';
    END IF;
    IF LOWER(v_status) IN ('not required', 'bypassed') THEN
        ROLLBACK;
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '409|Order has already been accepted without OTP.';
    END IF;
    IF LOWER(v_status) IN ('rejected', 'cancelled') THEN
        ROLLBACK;
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '409|Rejected or cancelled order cannot be verified.';
    END IF;

    IF v_sale IS NOT NULL THEN
        SET v_sale_status = NULL;
        SELECT order_status INTO v_sale_status FROM vp_sales WHERE id = v_sale AND vendor_id = p_vendor FOR UPDATE;
        IF LOWER(COALESCE(v_sale_status, '')) IN ('cancelled', 'rejected') THEN
            ROLLBACK;
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '409|The related order is rejected or cancelled.';
        END IF;
        IF LOWER(COALESCE(v_sale_status, '')) IN ('processing', 'accepted', 'packed', 'shipped', 'delivered', 'completed') THEN
            ROLLBACK;
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '409|The related order has already been accepted.';
        END IF;
    END IF;

    IF v_status = 'Failed' THEN
        ROLLBACK;
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '409|Too many failed attempts. Resend a new OTP.';
    END IF;

    IF v_status = 'Expired' OR (v_expires IS NOT NULL AND v_expires <= UTC_TIMESTAMP(6)) THEN
        UPDATE vp_otp_confirmations SET otp_status = 'Expired', updated_at = UTC_TIMESTAMP(6) WHERE id = p_id;
        IF v_sale IS NOT NULL THEN
            UPDATE vp_sales SET otp_status = 'Expired', updated_at = UTC_TIMESTAMP(6) WHERE id = v_sale AND vendor_id = p_vendor;
        END IF;
        COMMIT;
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '400|OTP has expired. Please resend a new OTP.';
    END IF;

    IF (v_hash IS NOT NULL AND LOCATE(':', v_hash) > 0
       AND LOWER(SUBSTRING_INDEX(v_hash, ':', -1)) = CONVERT(SHA2(CONCAT(SUBSTRING_INDEX(v_hash, ':', 1), TRIM(p_otp)), 256) USING utf8mb4) COLLATE utf8mb4_unicode_ci)
       OR (v_hash IS NOT NULL AND LOCATE(':', v_hash) = 0 AND LOWER(v_hash) = LOWER(CONVERT(SHA2(TRIM(p_otp), 256) USING utf8mb4)))
    THEN
        SET v_ok = 1;
    END IF;

    IF v_ok = 0 THEN
        SET v_attempts = v_attempts + 1;
        SET v_left = 5 - v_attempts;
        UPDATE vp_otp_confirmations
           SET attempts = v_attempts, otp_status = IF(v_left <= 0, 'Failed', otp_status), updated_at = UTC_TIMESTAMP(6)
         WHERE id = p_id;
        IF v_left <= 0 AND v_sale IS NOT NULL THEN
            UPDATE vp_sales SET otp_status = 'Failed', updated_at = UTC_TIMESTAMP(6) WHERE id = v_sale AND vendor_id = p_vendor;
        END IF;
        COMMIT;
        IF v_left <= 0 THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '400|Too many failed attempts. Resend a new OTP.';
        END IF;
        SET v_msg = CONCAT('400|Invalid OTP. ', v_left, ' attempt(s) remaining.');
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = v_msg;
    END IF;

    UPDATE vp_otp_confirmations
       SET otp_status = 'Verified', confirmed_at = UTC_TIMESTAMP(6), updated_at = UTC_TIMESTAMP(6)
     WHERE id = p_id;

    IF v_party_cat = 'Farmer' AND v_txn IS NOT NULL THEN
        UPDATE `vendor_farmer_otp_logs` l
        INNER JOIN `vendor_farmers` f ON f.`Id` = l.`FarmerId`
           SET l.`Status` = 'Verified', l.`VerifiedAt` = UTC_TIMESTAMP(6)
         WHERE f.`VendorId` = p_vendor
           AND (f.`FarmerCode` = v_party_code OR f.`FullName` = v_party)
           AND l.`ActionDetails` LIKE CONCAT('%', v_txn, '%');
    ELSEIF v_party_cat = 'Middleman' AND v_txn IS NOT NULL THEN
        UPDATE `vendor_middleman_otp_logs` l
        INNER JOIN `vendor_middlemen` m ON m.`Id` = l.`MiddlemanId`
           SET l.`Status` = 'Verified', l.`VerifiedAt` = UTC_TIMESTAMP(6)
         WHERE m.`VendorId` = p_vendor
           AND (m.`MiddlemanCode` = v_party_code OR m.`BusinessName` = v_party OR m.`FullName` = v_party)
           AND l.`ActionDetails` LIKE CONCAT('%', v_txn, '%');

        SELECT p.`Id`, p.`MiddlemanId`, COALESCE(NULLIF(TRIM(p.`OrderStatus`), ''), 'Pending'),
               p.`CropName`, COALESCE(NULLIF(TRIM(p.`CropVariety`), ''), 'Standard'),
               p.`Quantity`, COALESCE(NULLIF(TRIM(p.`Unit`), ''), 'Quintal'),
               m.`MobileNumber`, m.`MiddlemanCode`
          INTO v_vmp_id, v_vmp_mid_row, v_vmp_status, v_vmp_crop, v_vmp_var, v_vmp_qty, v_vmp_unit, v_mm_mob, v_mm_code
          FROM `vendor_middleman_purchases` p
          INNER JOIN `vendor_middlemen` m ON m.`Id` = p.`MiddlemanId`
         WHERE m.`VendorId` = p_vendor
           AND LOWER(TRIM(p.`PurchaseCode`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_txn)) COLLATE utf8mb4_unicode_ci
         LIMIT 1
         FOR UPDATE;

        IF v_vmp_id IS NOT NULL AND LOWER(COALESCE(v_vmp_status, 'Pending')) = 'pending' THEN
            SELECT COALESCE(
                (SELECT vml.`MiddlemanId` FROM `vendor_middleman_links` vml WHERE vml.`VendorMiddlemanId` = v_vmp_mid_row LIMIT 1),
                (SELECT mp.`UserId` FROM `MiddlemanProfiles` mp
                  WHERE (RIGHT(REGEXP_REPLACE(COALESCE(v_mm_mob, ''), '[^0-9]', ''), 10) <> ''
                         AND RIGHT(REGEXP_REPLACE(COALESCE(mp.`Mobile`, ''), '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci = RIGHT(REGEXP_REPLACE(COALESCE(v_mm_mob, ''), '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci)
                     OR (v_mm_code <> '' AND LOWER(TRIM(COALESCE(mp.`MiddlemanPortalId`, ''))) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_mm_code)) COLLATE utf8mb4_unicode_ci)
                  LIMIT 1),
                (SELECT u.`Id` FROM `Users` u
                  WHERE u.`Role` IN ('Middleman', '2')
                    AND RIGHT(REGEXP_REPLACE(COALESCE(v_mm_mob, ''), '[^0-9]', ''), 10) <> ''
                    AND RIGHT(REGEXP_REPLACE(COALESCE(u.`Mobile`, ''), '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci = RIGHT(REGEXP_REPLACE(COALESCE(v_mm_mob, ''), '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci
                  LIMIT 1)
            ) INTO v_mm_portal_uid;

            IF v_mm_portal_uid IS NOT NULL AND v_mm_portal_uid > 0 THEN
                CALL `sp_MiddlemanConsumeInventoryForSale`(
                    v_mm_portal_uid, v_txn, 'VENDOR_SALE',
                    v_vmp_crop, v_vmp_var, v_vmp_qty, v_vmp_unit
                );
            END IF;
        END IF;

        UPDATE `vm_centralized_transactions`
           SET `otp_status` = 'Verified', `transaction_status` = 'Accepted', `updated_at` = UTC_TIMESTAMP(6)
         WHERE LOWER(TRIM(`transaction_id`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_txn)) COLLATE utf8mb4_unicode_ci;

        UPDATE `vendor_middleman_purchases` p
        INNER JOIN `vendor_middlemen` m ON m.`Id` = p.`MiddlemanId`
           SET p.`OrderStatus` = 'Accepted', p.`DecisionAt` = COALESCE(p.`DecisionAt`, UTC_TIMESTAMP(6))
         WHERE m.`VendorId` = p_vendor
           AND LOWER(TRIM(p.`PurchaseCode`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_txn)) COLLATE utf8mb4_unicode_ci
           AND LOWER(COALESCE(NULLIF(TRIM(p.`OrderStatus`), ''), 'Pending')) = 'pending';

        UPDATE `middleman_confirmations`
           SET `otp_status` = 'Confirmed', `updated_at` = UTC_TIMESTAMP(6)
         WHERE LOWER(TRIM(`transaction_id`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_txn)) COLLATE utf8mb4_unicode_ci
           AND LOWER(COALESCE(`otp_status`, '')) IN ('pending', 'sent');

        IF NOT EXISTS (
            SELECT 1 FROM `vp_ledger_entries`
             WHERE `vendor_id` = p_vendor
               AND LOWER(TRIM(`transaction_code`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_txn)) COLLATE utf8mb4_unicode_ci
               AND `ledger_category` = 'Purchase'
        ) THEN
            INSERT INTO `vp_ledger_entries`
              (`vendor_id`, `transaction_code`, `entry_date`, `description`, `party_name`, `party_code`, `party_category`, `ledger_category`,
               `debit`, `credit`, `expected_payment_date`, `status`, `settled_amount`, `created_at`, `updated_at`)
            SELECT p_vendor, p.`PurchaseCode`, COALESCE(p.`PurchaseDate`, UTC_TIMESTAMP(6)),
                   CONCAT('Middleman Purchase - ', p.`CropName`, ' (', p.`Quantity`, ' ', p.`Unit`, ')'),
                   COALESCE(NULLIF(TRIM(m.`BusinessName`), ''), m.`FullName`), m.`MiddlemanCode`, 'Middleman', 'Purchase',
                   0.00, p.`TotalAmount`, DATE(COALESCE(p.`PurchaseDate`, UTC_TIMESTAMP(6))),
                   IF(p.`DueAmount` <= 0.001, 'Paid', IF(p.`DueAmount` < p.`TotalAmount`, 'Partial', 'Unpaid')),
                   GREATEST(0.00, p.`TotalAmount` - p.`DueAmount`), UTC_TIMESTAMP(6), UTC_TIMESTAMP(6)
              FROM `vendor_middleman_purchases` p
              INNER JOIN `vendor_middlemen` m ON m.`Id` = p.`MiddlemanId`
             WHERE m.`VendorId` = p_vendor
               AND LOWER(TRIM(p.`PurchaseCode`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_txn)) COLLATE utf8mb4_unicode_ci
             LIMIT 1;
            UPDATE `vp_ledger_entries` SET `voucher_code` = CONCAT('VCH-', LPAD(`id`, 4, '0'))
             WHERE `voucher_code` IS NULL AND `vendor_id` = p_vendor AND `transaction_code` = v_txn;
        END IF;

        IF NOT EXISTS (
            SELECT 1 FROM `vendor_raw_material_stocks`
             WHERE `VendorId` = p_vendor
               AND LOWER(TRIM(`PurchaseId`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_txn)) COLLATE utf8mb4_unicode_ci
        ) THEN
            INSERT INTO `vendor_raw_material_stocks`
              (`VendorId`, `StockCode`, `CropName`, `CropVariety`, `SupplierName`, `SupplierCategory`, `PurchaseId`, `BatchNumber`,
               `PurchaseDate`, `PurchasedQuantity`, `ProcessedQuantity`, `AvailableQuantity`, `Unit`, `AverageCost`, `QualityGrade`, `Status`, `MinThresholdQuantity`, `CreatedAt`, `UpdatedAt`)
            SELECT p_vendor, CONCAT('STK-', DATE_FORMAT(UTC_TIMESTAMP(6), '%Y%m%d%H%i%s')), p.`CropName`,
                   COALESCE(NULLIF(TRIM(p.`CropVariety`), ''), 'Standard'), COALESCE(NULLIF(TRIM(m.`BusinessName`), ''), m.`FullName`),
                   'Middleman', p.`PurchaseCode`, CONCAT('BCH-', UPPER(LEFT(REPLACE(p.`CropName`, ' ', ''), 3)), '-', LPAD(p.`Id`, 3, '0')),
                   COALESCE(p.`PurchaseDate`, UTC_TIMESTAMP(6)), p.`Quantity`, 0.00, p.`Quantity`, p.`Unit`, p.`RatePerUnit`,
                   'Grade A (Standard FAQ)', 'In Stock', 15.00, UTC_TIMESTAMP(6), UTC_TIMESTAMP(6)
              FROM `vendor_middleman_purchases` p
              INNER JOIN `vendor_middlemen` m ON m.`Id` = p.`MiddlemanId`
             WHERE m.`VendorId` = p_vendor
               AND LOWER(TRIM(p.`PurchaseCode`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_txn)) COLLATE utf8mb4_unicode_ci
             LIMIT 1;
        END IF;
    END IF;

    IF v_sale IS NOT NULL THEN
        SELECT total_amount, expected_payment_date, customer_name, customer_code, order_code
          INTO v_total, v_exp_pay, v_cust, v_cust_code, v_order_code
          FROM vp_sales WHERE id = v_sale AND vendor_id = p_vendor;

        UPDATE vp_sales
           SET otp_status = 'Verified',
               order_status = IF(order_status IN ('New', 'Confirmed'), 'Processing', order_status),
               updated_at = UTC_TIMESTAMP(6)
         WHERE id = v_sale;

        SELECT COALESCE(SUM(quantity), 0), MIN(unit), MIN(product_name) INTO v_qty, v_unit, v_product
          FROM vp_sale_items WHERE sale_id = v_sale;
        SET v_desc = CONCAT('Confirmed sale of ', fn_vp_num(v_qty), ' ', COALESCE(v_unit, ''), ' ', COALESCE(v_product, ''), ' to ', v_cust);

        UPDATE vendor_customer_orders o
        INNER JOIN vendor_customers c ON c.Id = o.CustomerId
           SET o.OrderStatus = IF(o.OrderStatus IN ('New', 'Draft', 'Confirmed'), 'Processing', o.OrderStatus)
         WHERE c.VendorId = p_vendor AND o.OrderCode = v_order_code;

        SET v_voucher_id = NULL;
        SELECT id INTO v_voucher_id FROM vp_ledger_entries
         WHERE vendor_id = p_vendor AND sale_id = v_sale AND ledger_category = 'Sale' AND status <> 'Cancelled'
         LIMIT 1;

        IF v_voucher_id IS NULL THEN
            INSERT INTO vp_ledger_entries
              (vendor_id, transaction_code, entry_date, description, party_name, party_code, party_category, ledger_category,
               debit, credit, expected_payment_date, status, settled_amount, sale_id)
            VALUES (p_vendor, v_txn, UTC_TIMESTAMP(6), v_desc, v_cust, v_cust_code, 'Customer', 'Sale',
                    v_total, 0, v_exp_pay, 'Unpaid', 0, v_sale);
            SET v_voucher_id = LAST_INSERT_ID();
            UPDATE vp_ledger_entries SET voucher_code = CONCAT('VCH-', LPAD(v_voucher_id, 4, '0')) WHERE id = v_voucher_id;
        ELSE
            UPDATE vp_ledger_entries
               SET description = v_desc, expected_payment_date = v_exp_pay, updated_at = UTC_TIMESTAMP(6)
             WHERE id = v_voucher_id;
        END IF;

        INSERT INTO vp_notifications (vendor_id, title, description, category, priority, reference_code, module_link)
        VALUES (p_vendor, CONCAT('Order Confirmed - ', v_order_code),
                CONCAT(v_cust, ' verified OTP for ', v_order_code, ' (', fn_vp_money(v_total), ').'),
                'Sale Confirmed', 'High', v_order_code, '/vendor/orders');
    ELSE
        INSERT INTO vp_notifications (vendor_id, title, description, category, priority, reference_code, module_link)
        VALUES (p_vendor, CONCAT('OTP Verified - ', v_txn), CONCAT(v_party, ' verified ', v_type, '.'),
                'OTP Confirmation', 'Medium', v_txn, '/vendor/confirmations');
    END IF;

    COMMIT;
    SELECT * FROM vp_otp_confirmations WHERE id = p_id;
END$$

-- ----------------------------------------------------------------------------
-- 8. Tighten BEFORE INSERT Triggers on `middleman_vendor_sales` & `middleman_sales`
--    (Also subtracts pending orders from the other tables without mutating self)
-- ----------------------------------------------------------------------------
DROP TRIGGER IF EXISTS `trg_middleman_vendor_sales_inventory_bi`$$
CREATE TRIGGER `trg_middleman_vendor_sales_inventory_bi`
BEFORE INSERT ON `middleman_vendor_sales`
FOR EACH ROW
BEGIN
    DECLARE v_target_unit VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
        DEFAULT COALESCE(NULLIF(TRIM(NEW.`unit`), ''), 'Quintal');
    DECLARE v_norm_crop VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
        DEFAULT `fn_mm_norm_crop`(NEW.`crop_name`);
    DECLARE v_avail DECIMAL(18,4) DEFAULT 0.0000;
    DECLARE v_pending_other DECIMAL(18,4) DEFAULT 0.0000;
    DECLARE v_net DECIMAL(18,4) DEFAULT 0.0000;
    DECLARE v_msg VARCHAR(255) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;

    IF LOWER(COALESCE(NEW.`status`, '')) <> 'draft' THEN
        SELECT COALESCE(SUM(`fn_mm_convert_qty`(i.`available_quantity`, i.`unit`, v_target_unit)), 0.0000)
          INTO v_avail
          FROM `middleman_inventory` i
         WHERE i.`middleman_id` = NEW.`middleman_id`
           AND i.`available_quantity` > 0
           AND `fn_mm_norm_crop`(i.`crop_name`) = v_norm_crop;

        SELECT
            COALESCE((
                SELECT SUM(`fn_mm_convert_qty`(i.`quantity`, i.`unit`, v_target_unit))
                  FROM `vp_sales` v
                  INNER JOIN `vp_sale_items` i ON i.`sale_id` = v.`id`
                 WHERE v.`vendor_id` = 0 AND v.`middleman_id` = NEW.`middleman_id` AND i.`quantity` > 0
                   AND `fn_mm_norm_crop`(i.`product_name`) = v_norm_crop
                   AND LOWER(COALESCE(v.`order_status`, 'Pending')) IN ('new', 'pending', 'pending confirmation')
                   AND LOWER(COALESCE(v.`otp_status`, '')) NOT IN ('rejected', 'cancelled')
            ), 0.0000)
            + COALESCE((
                SELECT SUM(`fn_mm_convert_qty`(ms.`quantity`, ms.`unit`, v_target_unit))
                  FROM `middleman_sales` ms
                 WHERE ms.`middleman_id` = NEW.`middleman_id` AND LOWER(COALESCE(ms.`buyer_type`, '')) = 'customer'
                   AND ms.`quantity` > 0 AND `fn_mm_norm_crop`(ms.`crop_name`) = v_norm_crop
                   AND LOWER(COALESCE(ms.`status`, '')) IN ('pending', 'pending confirmation')
                   AND LOWER(COALESCE(ms.`otp_status`, '')) NOT IN ('rejected', 'cancelled', 'confirmed', 'verified')
            ), 0.0000)
          INTO v_pending_other;

        SET v_net = GREATEST(0.0000, v_avail - v_pending_other);

        IF ROUND(v_net, 2) + 0.0001 < NEW.`quantity` THEN
            SET v_msg = CONCAT(
                'Insufficient available stock in middleman inventory for ',
                TRIM(NEW.`crop_name`),
                ' (Available: ', ROUND(v_net, 2), ' ', v_target_unit,
                ', Requested: ', ROUND(NEW.`quantity`, 2), ' ', v_target_unit, ').'
            );
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = v_msg;
        END IF;
    END IF;
END$$

DROP TRIGGER IF EXISTS `trg_middleman_sales_inventory_bi`$$
CREATE TRIGGER `trg_middleman_sales_inventory_bi`
BEFORE INSERT ON `middleman_sales`
FOR EACH ROW
BEGIN
    DECLARE v_target_unit VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
        DEFAULT COALESCE(NULLIF(TRIM(NEW.`unit`), ''), 'Quintal');
    DECLARE v_norm_crop VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
        DEFAULT `fn_mm_norm_crop`(NEW.`crop_name`);
    DECLARE v_avail DECIMAL(18,4) DEFAULT 0.0000;
    DECLARE v_pending_other DECIMAL(18,4) DEFAULT 0.0000;
    DECLARE v_net DECIMAL(18,4) DEFAULT 0.0000;
    DECLARE v_msg VARCHAR(255) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;

    IF LOWER(COALESCE(NEW.`status`, '')) <> 'draft'
       AND LOWER(COALESCE(NEW.`buyer_type`, '')) = 'customer' THEN
        SELECT COALESCE(SUM(`fn_mm_convert_qty`(i.`available_quantity`, i.`unit`, v_target_unit)), 0.0000)
          INTO v_avail
          FROM `middleman_inventory` i
         WHERE i.`middleman_id` = NEW.`middleman_id`
           AND i.`available_quantity` > 0
           AND `fn_mm_norm_crop`(i.`crop_name`) = v_norm_crop;

        SELECT
            COALESCE((
                SELECT SUM(`fn_mm_convert_qty`(i.`quantity`, i.`unit`, v_target_unit))
                  FROM `vp_sales` v
                  INNER JOIN `vp_sale_items` i ON i.`sale_id` = v.`id`
                 WHERE v.`vendor_id` = 0 AND v.`middleman_id` = NEW.`middleman_id` AND i.`quantity` > 0
                   AND `fn_mm_norm_crop`(i.`product_name`) = v_norm_crop
                   AND LOWER(COALESCE(v.`order_status`, 'Pending')) IN ('new', 'pending', 'pending confirmation')
                   AND LOWER(COALESCE(v.`otp_status`, '')) NOT IN ('rejected', 'cancelled')
            ), 0.0000)
            + COALESCE((
                SELECT SUM(`fn_mm_convert_qty`(mvs.`quantity`, mvs.`unit`, v_target_unit))
                  FROM `middleman_vendor_sales` mvs
                 WHERE mvs.`middleman_id` = NEW.`middleman_id`
                   AND mvs.`quantity` > 0 AND `fn_mm_norm_crop`(mvs.`crop_name`) = v_norm_crop
                   AND LOWER(COALESCE(mvs.`status`, '')) IN ('pending', 'pending confirmation')
                   AND LOWER(COALESCE(mvs.`otp_status`, '')) NOT IN ('rejected', 'cancelled', 'confirmed', 'verified')
            ), 0.0000)
          INTO v_pending_other;

        SET v_net = GREATEST(0.0000, v_avail - v_pending_other);

        IF ROUND(v_net, 2) + 0.0001 < NEW.`quantity` THEN
            SET v_msg = CONCAT(
                'Insufficient available stock in middleman inventory for ',
                TRIM(NEW.`crop_name`),
                ' (Available: ', ROUND(v_net, 2), ' ', v_target_unit,
                ', Requested: ', ROUND(NEW.`quantity`, 2), ' ', v_target_unit, ').'
            );
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = v_msg;
        END IF;
    END IF;
END$$

-- ----------------------------------------------------------------------------
-- 9. Reconcile `middleman_inventory` Sold/Available Quantities FIFO
--    From ALL Confirmed Sales Across All 4 Sources
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_MiddlemanReconcileInventoryFromConfirmedTransactions`$$
CREATE PROCEDURE `sp_MiddlemanReconcileInventoryFromConfirmedTransactions`(
    IN p_middleman_id BIGINT
)
BEGIN
    DECLARE v_mm_mob_user VARCHAR(20) COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_mm_mob_prof VARCHAR(20) COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_mm_code_prof VARCHAR(50) COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_mm_code_tbl VARCHAR(50) COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_mm_row_id BIGINT DEFAULT 0;
    DECLARE v_txn_id VARCHAR(50) COLLATE utf8mb4_unicode_ci;
    DECLARE v_txn_type VARCHAR(30) COLLATE utf8mb4_unicode_ci;
    DECLARE v_crop VARCHAR(100) COLLATE utf8mb4_unicode_ci;
    DECLARE v_var VARCHAR(100) COLLATE utf8mb4_unicode_ci;
    DECLARE v_qty DECIMAL(18,2);
    DECLARE v_unit VARCHAR(30) COLLATE utf8mb4_unicode_ci;
    DECLARE v_done TINYINT DEFAULT 0;

    DECLARE sale_cursor CURSOR FOR
        SELECT `txn_id`, `txn_type`, `crop_name`, `variety`, `qty`, `unit`
        FROM (
            -- 1. Confirmed Middleman -> Vendor sales
            SELECT
                mvs.`sale_id` COLLATE utf8mb4_unicode_ci AS `txn_id`,
                'VENDOR_SALE' COLLATE utf8mb4_unicode_ci AS `txn_type`,
                mvs.`crop_name` COLLATE utf8mb4_unicode_ci AS `crop_name`,
                COALESCE(NULLIF(TRIM(mvs.`variety`), ''), 'Standard') COLLATE utf8mb4_unicode_ci AS `variety`,
                mvs.`quantity` AS `qty`,
                COALESCE(NULLIF(TRIM(mvs.`unit`), ''), 'Quintal') COLLATE utf8mb4_unicode_ci AS `unit`,
                DATE(mvs.`sales_date`) AS `sort_date`,
                mvs.`id` AS `sort_id`
            FROM `middleman_vendor_sales` mvs
            WHERE mvs.`middleman_id` = p_middleman_id
              AND mvs.`quantity` > 0
              AND (LOWER(COALESCE(mvs.`status`, '')) IN ('accepted', 'confirmed', 'processing', 'packed', 'shipped', 'dispatched', 'in transit', 'delivered', 'completed')
                   OR LOWER(COALESCE(mvs.`otp_status`, '')) IN ('confirmed', 'verified'))

            UNION ALL

            -- 2. Accepted Vendor -> Middleman purchases (deduped against middleman_vendor_sales)
            SELECT DISTINCT
                p.`PurchaseCode` COLLATE utf8mb4_unicode_ci AS `txn_id`,
                'VENDOR_SALE' COLLATE utf8mb4_unicode_ci AS `txn_type`,
                p.`CropName` COLLATE utf8mb4_unicode_ci AS `crop_name`,
                COALESCE(NULLIF(TRIM(p.`CropVariety`), ''), 'Standard') COLLATE utf8mb4_unicode_ci AS `variety`,
                p.`Quantity` AS `qty`,
                COALESCE(NULLIF(TRIM(p.`Unit`), ''), 'Quintal') COLLATE utf8mb4_unicode_ci AS `unit`,
                DATE(p.`PurchaseDate`) AS `sort_date`,
                p.`Id` AS `sort_id`
            FROM `vendor_middleman_purchases` p
            INNER JOIN `vendor_middlemen` vm ON vm.`Id` = p.`MiddlemanId`
            WHERE COALESCE(p.`PaymentStatus`, '') <> 'Draft'
              AND LOWER(COALESCE(p.`OrderStatus`, '')) IN ('accepted', 'confirmed', 'processing', 'packed', 'shipped', 'dispatched', 'in transit', 'delivered', 'completed')
              AND p.`Quantity` > 0
              AND (
                  EXISTS (
                      SELECT 1 FROM `vendor_middleman_links` vml
                      WHERE vml.`VendorMiddlemanId` = vm.`Id`
                        AND (vml.`MiddlemanId` = p_middleman_id OR (v_mm_row_id > 0 AND vml.`MiddlemanId` = v_mm_row_id))
                  )
                  OR (v_mm_mob_user <> '' AND RIGHT(REGEXP_REPLACE(COALESCE(vm.`MobileNumber`, ''), '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci = v_mm_mob_user)
                  OR (v_mm_mob_prof <> '' AND RIGHT(REGEXP_REPLACE(COALESCE(vm.`MobileNumber`, ''), '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci = v_mm_mob_prof)
                  OR (v_mm_code_prof <> '' AND LOWER(TRIM(COALESCE(vm.`MiddlemanCode`, ''))) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_mm_code_prof)) COLLATE utf8mb4_unicode_ci)
                  OR (v_mm_code_tbl <> '' AND LOWER(TRIM(COALESCE(vm.`MiddlemanCode`, ''))) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_mm_code_tbl)) COLLATE utf8mb4_unicode_ci)
              )
              AND NOT EXISTS (
                  SELECT 1 FROM `middleman_vendor_sales` mvs2
                  WHERE mvs2.`middleman_id` = p_middleman_id
                    AND LOWER(TRIM(mvs2.`sale_id`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(p.`PurchaseCode`)) COLLATE utf8mb4_unicode_ci
              )

            UNION ALL

            -- 3. Confirmed Middleman -> Customer direct sales
            SELECT
                ms.`sale_code` COLLATE utf8mb4_unicode_ci AS `txn_id`,
                'CUSTOMER_SALE' COLLATE utf8mb4_unicode_ci AS `txn_type`,
                ms.`crop_name` COLLATE utf8mb4_unicode_ci AS `crop_name`,
                COALESCE(NULLIF(TRIM(ms.`variety`), ''), 'Standard') COLLATE utf8mb4_unicode_ci AS `variety`,
                ms.`quantity` AS `qty`,
                COALESCE(NULLIF(TRIM(ms.`unit`), ''), 'Quintal') COLLATE utf8mb4_unicode_ci AS `unit`,
                DATE(ms.`sale_date`) AS `sort_date`,
                ms.`id` AS `sort_id`
            FROM `middleman_sales` ms
            WHERE ms.`middleman_id` = p_middleman_id
              AND LOWER(COALESCE(ms.`buyer_type`, '')) = 'customer'
              AND ms.`quantity` > 0
              AND (LOWER(COALESCE(ms.`status`, '')) IN ('accepted', 'confirmed', 'processing', 'packed', 'shipped', 'dispatched', 'in transit', 'delivered', 'completed')
                   OR LOWER(COALESCE(ms.`otp_status`, '')) IN ('confirmed', 'verified'))

            UNION ALL

            -- 4. Confirmed Customer -> Middleman portal orders (`vp_sales` + `vp_sale_items`)
            SELECT
                LEFT(
                    IF((SELECT COUNT(*) FROM `vp_sale_items` i2 WHERE i2.`sale_id` = v.`id` AND i2.`quantity` > 0) <= 1,
                       COALESCE(NULLIF(TRIM(v.`order_code`), ''), v.`sale_code`),
                       CONCAT(COALESCE(NULLIF(TRIM(v.`order_code`), ''), v.`sale_code`), '#', i.`id`)),
                    50
                ) COLLATE utf8mb4_unicode_ci AS `txn_id`,
                'CUSTOMER_SALE' COLLATE utf8mb4_unicode_ci AS `txn_type`,
                i.`product_name` COLLATE utf8mb4_unicode_ci AS `crop_name`,
                COALESCE(NULLIF(TRIM(i.`batch_code`), ''), 'Standard') COLLATE utf8mb4_unicode_ci AS `variety`,
                i.`quantity` AS `qty`,
                COALESCE(NULLIF(TRIM(i.`unit`), ''), 'Quintal') COLLATE utf8mb4_unicode_ci AS `unit`,
                DATE(v.`sale_date`) AS `sort_date`,
                v.`id` AS `sort_id`
            FROM `vp_sales` v
            INNER JOIN `vp_sale_items` i ON i.`sale_id` = v.`id`
            WHERE v.`middleman_id` = p_middleman_id
              AND v.`vendor_id` = 0
              AND i.`quantity` > 0
              AND LOWER(COALESCE(v.`order_status`, '')) <> 'draft'
              AND (LOWER(COALESCE(v.`order_status`, '')) IN ('accepted', 'confirmed', 'processing', 'packed', 'shipped', 'dispatched', 'in transit', 'delivered', 'completed')
                   OR LOWER(COALESCE(v.`otp_status`, '')) IN ('confirmed', 'verified'))
              AND NOT EXISTS (
                  SELECT 1 FROM `middleman_sales` ms2
                  WHERE ms2.`middleman_id` = p_middleman_id
                    AND LOWER(TRIM(ms2.`sale_code`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v.`sale_code`)) COLLATE utf8mb4_unicode_ci
              )
        ) all_confirmed_sales
        ORDER BY `sort_date` ASC, `txn_id` ASC, `sort_id` ASC;

    DECLARE CONTINUE HANDLER FOR NOT FOUND SET v_done = 1;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        RESIGNAL;
    END;

    CALL `sp_MiddlemanSyncConfirmedPurchasesToInventory`(p_middleman_id);

    SELECT RIGHT(REGEXP_REPLACE(COALESCE(`Mobile`, ''), '[^0-9]', ''), 10)
      INTO v_mm_mob_user FROM `Users` WHERE `Id` = p_middleman_id LIMIT 1;

    SELECT RIGHT(REGEXP_REPLACE(COALESCE(`Mobile`, ''), '[^0-9]', ''), 10), COALESCE(`MiddlemanPortalId`, '')
      INTO v_mm_mob_prof, v_mm_code_prof FROM `MiddlemanProfiles` WHERE `UserId` = p_middleman_id LIMIT 1;

    SELECT `Id`, COALESCE(`MiddlemanPortalId`, '')
      INTO v_mm_row_id, v_mm_code_tbl FROM `Middleman` WHERE `UserId` = p_middleman_id LIMIT 1;

    START TRANSACTION;

    UPDATE `middleman_inventory`
       SET `sold_quantity` = 0.00,
           `available_quantity` = GREATEST(0.00, `purchased_quantity` - `processed_quantity`),
           `status` = CASE
               WHEN GREATEST(0.00, `purchased_quantity` - `processed_quantity`) <= 0 THEN 'Exhausted'
               WHEN GREATEST(0.00, `purchased_quantity` - `processed_quantity`) <= `minimum_threshold` THEN 'Low Stock'
               ELSE 'In Stock'
           END,
           `updated_at` = UTC_TIMESTAMP(6)
     WHERE `middleman_id` = p_middleman_id;

    DELETE mim
      FROM `middleman_inventory_movements` mim
      INNER JOIN `middleman_inventory_transactions` mit ON mit.`id` = mim.`inventory_transaction_id`
     WHERE mit.`middleman_id` = p_middleman_id
       AND mit.`transaction_type` IN ('VENDOR_SALE', 'CUSTOMER_SALE');

    DELETE FROM `middleman_inventory_transactions`
     WHERE `middleman_id` = p_middleman_id
       AND `transaction_type` IN ('VENDOR_SALE', 'CUSTOMER_SALE');

    SET v_done = 0;
    OPEN sale_cursor;
    sale_loop: LOOP
        FETCH sale_cursor INTO v_txn_id, v_txn_type, v_crop, v_var, v_qty, v_unit;
        IF v_done = 1 THEN
            LEAVE sale_loop;
        END IF;

        CALL `sp_MiddlemanConsumeInventoryForSale`(
            p_middleman_id, v_txn_id, v_txn_type, v_crop, v_var, v_qty, v_unit
        );
    END LOOP;
    CLOSE sale_cursor;

    COMMIT;
END$$

DELIMITER ;
