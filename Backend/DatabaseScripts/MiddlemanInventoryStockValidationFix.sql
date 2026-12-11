-- ============================================================================
-- ARPPB - Authoritative Middleman Inventory Stock Calculation & Validation Fix
--
-- Root Causes Fixed:
--   1. Over-strict exact `crop_variety` equality excluded valid Middleman
--      inventory batches when Vendor/Customer portals used different variety
--      labels (e.g. Inventory 'Turmeric / BPT' 80.00 Quintals vs Vendor order
--      'Turmeric / Duggirala Finger' 10.00 Quintal -> returned 0.00 Quintal).
--   2. Missing unit conversion & naive `REPLACE(unit, 's', '')` comparison
--      failed across Kg/Kilogram, Quintal/Quintals (qtl), Ton/Metric Ton/MT,
--      Gram, and Bag units.
--   3. `sp_MiddlemanSyncConfirmedPurchasesToInventory` & purchase triggers
--      ignored `status = 'Accepted'` (set by `sp_FarmerOrderAccept`, e.g.
--      PUR-7264), and order acceptance SPs did not sync confirmed/accepted
--      Farmer purchases before checking stock.
--   4. `sp_MiddlemanAcceptIncomingCustomerOrder` now validates & deducts
--      Middleman inventory using the exact same authoritative calculation and
--      idempotent single-deduction FIFO workflow.
--
-- Zero new tables created. Operates exclusively on existing tables.
-- ============================================================================

DELIMITER $$

-- ----------------------------------------------------------------------------
-- 1. Deterministic Unit Conversion & Crop Normalization Helper Functions
-- ----------------------------------------------------------------------------
DROP FUNCTION IF EXISTS `fn_mm_unit_to_kg`$$
CREATE FUNCTION `fn_mm_unit_to_kg`(
    p_unit VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
) RETURNS DECIMAL(18,6)
DETERMINISTIC
NO SQL
BEGIN
    DECLARE v_u VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    SET v_u = LOWER(TRIM(COALESCE(NULLIF(TRIM(p_unit), ''), 'quintal')));

    IF v_u LIKE '%quintal%' OR v_u LIKE '%qtl%' THEN
        RETURN 100.000000;
    END IF;
    IF v_u = 'mt' OR v_u LIKE '%metric ton%' OR v_u LIKE '%tonne%' OR v_u LIKE '%ton%' THEN
        RETURN 1000.000000;
    END IF;
    IF v_u IN ('kg', 'kgs', 'kilo', 'kilos') OR v_u LIKE '%kilogram%' OR v_u LIKE '%kg%' THEN
        RETURN 1.000000;
    END IF;
    IF v_u IN ('g', 'gm', 'gms') OR v_u LIKE '%gram%' THEN
        RETURN 0.001000;
    END IF;
    IF v_u LIKE '%bag%' THEN
        RETURN 50.000000;
    END IF;

    RETURN 0.000000;
END$$

DROP FUNCTION IF EXISTS `fn_mm_norm_crop`$$
CREATE FUNCTION `fn_mm_norm_crop`(
    p_name VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
) RETURNS VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
DETERMINISTIC
NO SQL
BEGIN
    RETURN LOWER(REGEXP_REPLACE(TRIM(COALESCE(p_name, '')), '[^a-zA-Z0-9]', ''));
END$$

DROP FUNCTION IF EXISTS `fn_mm_convert_qty`$$
CREATE FUNCTION `fn_mm_convert_qty`(
    p_qty DECIMAL(18,4),
    p_from_unit VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    p_to_unit VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
) RETURNS DECIMAL(18,4)
DETERMINISTIC
NO SQL
BEGIN
    DECLARE v_from_kg DECIMAL(18,6);
    DECLARE v_to_kg DECIMAL(18,6);

    IF p_qty IS NULL OR p_qty <= 0 THEN
        RETURN 0.0000;
    END IF;

    SET v_from_kg = `fn_mm_unit_to_kg`(p_from_unit);
    SET v_to_kg = `fn_mm_unit_to_kg`(p_to_unit);

    IF v_from_kg > 0 AND v_to_kg > 0 THEN
        IF v_from_kg = v_to_kg THEN
            RETURN p_qty;
        END IF;
        RETURN ROUND((p_qty * v_from_kg) / v_to_kg, 4);
    END IF;

    IF LOWER(TRIM(REPLACE(COALESCE(NULLIF(TRIM(p_from_unit), ''), 'quintal'), 's', ''))) COLLATE utf8mb4_unicode_ci =
       LOWER(TRIM(REPLACE(COALESCE(NULLIF(TRIM(p_to_unit), ''), 'quintal'), 's', ''))) COLLATE utf8mb4_unicode_ci THEN
        RETURN p_qty;
    END IF;

    RETURN 0.0000;
END$$

-- ----------------------------------------------------------------------------
-- 2. Authoritative Available Stock Lookup (Matches My Inventory Screen)
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_MiddlemanGetAvailableStockForSale`$$
CREATE PROCEDURE `sp_MiddlemanGetAvailableStockForSale`(
    IN p_middleman_id BIGINT,
    IN p_crop_name VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_variety VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_unit VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
)
BEGIN
    DECLARE v_target_unit VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
        DEFAULT COALESCE(NULLIF(TRIM(p_unit), ''), 'Quintal');
    DECLARE v_norm_crop VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
        DEFAULT `fn_mm_norm_crop`(p_crop_name);

    SELECT COALESCE(ROUND(SUM(`fn_mm_convert_qty`(i.`available_quantity`, i.`unit`, v_target_unit)), 2), 0.00) AS `available_quantity`
    FROM `middleman_inventory` i
    WHERE i.`middleman_id` = p_middleman_id
      AND i.`available_quantity` > 0
      AND `fn_mm_norm_crop`(i.`crop_name`) = v_norm_crop
      AND `fn_mm_convert_qty`(i.`available_quantity`, i.`unit`, v_target_unit) > 0;
END$$

-- ----------------------------------------------------------------------------
-- 3. Variety-Preferred FIFO Inventory Consumption with Unit Conversion & Idempotency
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_MiddlemanConsumeInventoryForSale`$$
CREATE PROCEDURE `sp_MiddlemanConsumeInventoryForSale`(
    IN p_middleman_id BIGINT,
    IN p_transaction_id VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_transaction_type VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_crop_name VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_variety VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_quantity DECIMAL(18,2),
    IN p_unit VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
)
proc: BEGIN
    DECLARE v_req_unit VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
        DEFAULT COALESCE(NULLIF(TRIM(p_unit), ''), 'Quintal');
    DECLARE v_norm_crop VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
        DEFAULT `fn_mm_norm_crop`(p_crop_name);
    DECLARE v_norm_var VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
        DEFAULT LOWER(TRIM(COALESCE(NULLIF(TRIM(p_variety), ''), 'Standard')));
    DECLARE v_total_avail DECIMAL(18,4) DEFAULT 0.0000;
    DECLARE v_inventory_id BIGINT;
    DECLARE v_batch_avail DECIMAL(18,2);
    DECLARE v_batch_unit VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_avail_in_req DECIMAL(18,4);
    DECLARE v_take_req DECIMAL(18,4);
    DECLARE v_take_batch DECIMAL(18,2);
    DECLARE v_remaining DECIMAL(18,4);
    DECLARE v_transaction_row_id BIGINT;
    DECLARE v_no_stock TINYINT DEFAULT 0;
    DECLARE v_msg VARCHAR(255) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE CONTINUE HANDLER FOR NOT FOUND SET v_no_stock = 1;

    IF p_middleman_id IS NULL OR p_middleman_id <= 0
       OR p_transaction_id IS NULL OR TRIM(p_transaction_id) = ''
       OR p_quantity IS NULL OR p_quantity <= 0
       OR p_transaction_type NOT IN ('VENDOR_SALE', 'CUSTOMER_SALE') THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '400|Invalid sale stock details.';
    END IF;

    -- Idempotency guard: prevent duplicate stock deduction (e.g., Accept + OTP or repeated calls)
    IF EXISTS (
        SELECT 1
        FROM `middleman_inventory_transactions`
        WHERE `middleman_id` = p_middleman_id
          AND `transaction_id` COLLATE utf8mb4_unicode_ci = TRIM(p_transaction_id) COLLATE utf8mb4_unicode_ci
          AND `transaction_type` COLLATE utf8mb4_unicode_ci = p_transaction_type COLLATE utf8mb4_unicode_ci
    ) THEN
        LEAVE proc;
    END IF;

    -- Lock eligible batches and verify authoritative total available stock BEFORE deducting
    SELECT COALESCE(SUM(`fn_mm_convert_qty`(i.`available_quantity`, i.`unit`, v_req_unit)), 0.0000)
      INTO v_total_avail
      FROM `middleman_inventory` i
     WHERE i.`middleman_id` = p_middleman_id
       AND i.`available_quantity` > 0
       AND `fn_mm_norm_crop`(i.`crop_name`) = v_norm_crop
       AND `fn_mm_convert_qty`(i.`available_quantity`, i.`unit`, v_req_unit) > 0
     FOR UPDATE;

    IF ROUND(v_total_avail, 2) + 0.0001 < p_quantity THEN
        SET v_msg = CONCAT(
            '409|Insufficient available stock in middleman inventory for ',
            TRIM(p_crop_name),
            ' (Available: ', ROUND(v_total_avail, 2), ' ', v_req_unit,
            ', Requested: ', ROUND(p_quantity, 2), ' ', v_req_unit, ').'
        );
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = v_msg;
    END IF;

    INSERT IGNORE INTO `middleman_inventory_transactions` (
        `middleman_id`, `transaction_id`, `transaction_type`, `crop_name`, `quantity`, `unit`
    ) VALUES (
        p_middleman_id, TRIM(p_transaction_id), p_transaction_type, TRIM(p_crop_name),
        p_quantity, v_req_unit
    );

    SET v_no_stock = 0;
    SET v_transaction_row_id = NULL;
    SELECT `id` INTO v_transaction_row_id
      FROM `middleman_inventory_transactions`
     WHERE `middleman_id` = p_middleman_id
       AND `transaction_id` COLLATE utf8mb4_unicode_ci = TRIM(p_transaction_id) COLLATE utf8mb4_unicode_ci
       AND `transaction_type` COLLATE utf8mb4_unicode_ci = p_transaction_type COLLATE utf8mb4_unicode_ci
     LIMIT 1;

    IF v_transaction_row_id IS NULL OR v_transaction_row_id <= 0 THEN
        LEAVE proc;
    END IF;

    SET v_remaining = p_quantity;

    -- Variety-preferred FIFO consumption with unit conversion
    consume_loop: WHILE v_remaining > 0.005 DO
        SET v_no_stock = 0;
        SET v_inventory_id = NULL;
        SET v_batch_avail = 0.00;
        SET v_batch_unit = v_req_unit;

        SELECT i.`id`, i.`available_quantity`, i.`unit`
          INTO v_inventory_id, v_batch_avail, v_batch_unit
          FROM `middleman_inventory` i
         WHERE i.`middleman_id` = p_middleman_id
           AND i.`available_quantity` > 0
           AND `fn_mm_norm_crop`(i.`crop_name`) = v_norm_crop
           AND `fn_mm_convert_qty`(i.`available_quantity`, i.`unit`, v_req_unit) > 0
         ORDER BY
           CASE
               WHEN LOWER(TRIM(COALESCE(NULLIF(TRIM(i.`crop_variety`), ''), 'Standard'))) COLLATE utf8mb4_unicode_ci = v_norm_var THEN 0
               ELSE 1
           END,
           i.`purchase_date` ASC,
           i.`id` ASC
         LIMIT 1
         FOR UPDATE;

        IF v_no_stock = 1 OR v_inventory_id IS NULL THEN
            SET v_msg = CONCAT(
                '409|Insufficient available stock in middleman inventory for ',
                TRIM(p_crop_name),
                ' (Available: ', ROUND(p_quantity - v_remaining, 2), ' ', v_req_unit,
                ', Requested: ', ROUND(p_quantity, 2), ' ', v_req_unit, ').'
            );
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = v_msg;
        END IF;

        SET v_avail_in_req = `fn_mm_convert_qty`(v_batch_avail, v_batch_unit, v_req_unit);
        SET v_take_req = LEAST(v_remaining, v_avail_in_req);
        SET v_take_batch = LEAST(v_batch_avail, ROUND(`fn_mm_convert_qty`(v_take_req, v_req_unit, v_batch_unit), 2));

        IF v_take_batch <= 0 AND v_batch_avail > 0 THEN
            SET v_take_batch = LEAST(v_batch_avail, 0.01);
        END IF;

        UPDATE `middleman_inventory`
           SET `available_quantity` = GREATEST(0.00, ROUND(`available_quantity` - v_take_batch, 2)),
               `sold_quantity` = ROUND(`sold_quantity` + v_take_batch, 2),
               `status` = CASE
                   WHEN ROUND(`available_quantity` - v_take_batch, 2) <= 0 THEN 'Exhausted'
                   WHEN ROUND(`available_quantity` - v_take_batch, 2) <= `minimum_threshold` THEN 'Low Stock'
                   ELSE 'In Stock'
               END,
               `updated_at` = NOW()
         WHERE `id` = v_inventory_id
           AND `middleman_id` = p_middleman_id
           AND `available_quantity` >= v_take_batch;

        IF ROW_COUNT() = 0 THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '409|Stock changed while confirming the order. Please retry.';
        END IF;

        INSERT IGNORE INTO `middleman_inventory_movements` (
            `inventory_transaction_id`, `middleman_id`, `inventory_id`, `direction`, `quantity`
        ) VALUES (
            v_transaction_row_id, p_middleman_id, v_inventory_id, 'OUT', v_take_batch
        );

        SET v_remaining = GREATEST(0.0000, ROUND(v_remaining - v_take_req, 4));
    END WHILE consume_loop;
END$$

-- ----------------------------------------------------------------------------
-- 4. Include `Accepted` Status in Purchase-to-Inventory Sync SP & Triggers
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_MiddlemanSyncConfirmedPurchasesToInventory`$$
CREATE PROCEDURE `sp_MiddlemanSyncConfirmedPurchasesToInventory`(
    IN p_middleman_id BIGINT
)
BEGIN
    DECLARE v_done TINYINT DEFAULT 0;
    DECLARE v_target_middleman_id BIGINT;
    DECLARE v_transaction_id VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_farmer_id VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_farmer_name VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_crop_name VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_variety VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_quality VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_quantity DECIMAL(18,2);
    DECLARE v_unit VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_rate DECIMAL(18,2);
    DECLARE v_purchase_date DATETIME;
    DECLARE v_storage_location VARCHAR(255) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;

    DECLARE purchase_cursor CURSOR FOR
        SELECT p.`middleman_id`,
               p.`purchase_code` COLLATE utf8mb4_unicode_ci,
               p.`farmer_id` COLLATE utf8mb4_unicode_ci,
               p.`farmer_name` COLLATE utf8mb4_unicode_ci,
               p.`crop_name` COLLATE utf8mb4_unicode_ci,
               p.`variety` COLLATE utf8mb4_unicode_ci,
               p.`quality_grade` COLLATE utf8mb4_unicode_ci,
               p.`quantity`,
               p.`unit` COLLATE utf8mb4_unicode_ci,
               p.`rate`,
               p.`purchase_date`,
               p.`pickup_location` COLLATE utf8mb4_unicode_ci
        FROM `middleman_purchases` p
        WHERE p.`middleman_id` = p_middleman_id
          AND p.`quantity` > 0
          AND TRIM(COALESCE(p.`purchase_code`, '')) <> ''
          AND TRIM(COALESCE(p.`crop_name`, '')) <> ''
          AND (LOWER(COALESCE(p.`status`, '')) IN ('accepted', 'confirmed', 'completed')
               OR LOWER(COALESCE(p.`otp_status`, '')) IN ('confirmed', 'verified'))
        UNION ALL
        SELECT mm_user.`Id`,
               s.`sale_code` COLLATE utf8mb4_unicode_ci,
               COALESCE(f.`FarmerCode` COLLATE utf8mb4_unicode_ci, CAST(s.`farmer_id` AS CHAR) COLLATE utf8mb4_unicode_ci),
               COALESCE(NULLIF(u.`FullName` COLLATE utf8mb4_unicode_ci, ''), NULLIF(f.`FarmName` COLLATE utf8mb4_unicode_ci, ''), 'Farmer' COLLATE utf8mb4_unicode_ci),
               s.`crop_name` COLLATE utf8mb4_unicode_ci,
               s.`crop_variety` COLLATE utf8mb4_unicode_ci,
               s.`quality_grade` COLLATE utf8mb4_unicode_ci,
               s.`quantity_dispatched`,
               s.`unit` COLLATE utf8mb4_unicode_ci,
               s.`selling_rate`,
               s.`confirmed_at`,
               s.`pickup_location` COLLATE utf8mb4_unicode_ci
        FROM `farmer_my_sales` s
        INNER JOIN `Users` mm_user ON mm_user.`Id` = p_middleman_id
        LEFT JOIN `MiddlemanProfiles` mp ON mp.`UserId` = mm_user.`Id`
        LEFT JOIN `Farmers` f ON f.`Id` = s.`farmer_id`
        LEFT JOIN `Users` u ON u.`Id` = f.`UserId`
        WHERE LOWER(COALESCE(s.`buyer_category`, '')) = 'middleman'
          AND LOWER(COALESCE(s.`status`, '')) IN ('accepted', 'confirmed', 'completed')
          AND s.`is_active` = 1
          AND s.`quantity_dispatched` > 0
          AND TRIM(COALESCE(s.`sale_code`, '')) <> ''
          AND TRIM(COALESCE(s.`crop_name`, '')) <> ''
          AND LENGTH(RIGHT(REGEXP_REPLACE(COALESCE(s.`buyer_mobile`, ''), '[^0-9]', ''), 10)) = 10
          AND (
              RIGHT(REGEXP_REPLACE(COALESCE(mp.`Mobile`, ''), '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci =
                  RIGHT(REGEXP_REPLACE(COALESCE(s.`buyer_mobile`, ''), '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci
              OR RIGHT(REGEXP_REPLACE(COALESCE(mm_user.`Mobile`, ''), '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci =
                  RIGHT(REGEXP_REPLACE(COALESCE(s.`buyer_mobile`, ''), '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci
          )
        UNION ALL
        SELECT mm_user.`Id`,
               fsp.`sale_code` COLLATE utf8mb4_unicode_ci,
               COALESCE(f.`FarmerCode` COLLATE utf8mb4_unicode_ci, CAST(fsp.`farmer_id` AS CHAR) COLLATE utf8mb4_unicode_ci),
               COALESCE(NULLIF(u.`FullName` COLLATE utf8mb4_unicode_ci, ''), NULLIF(f.`FarmName` COLLATE utf8mb4_unicode_ci, ''), 'Farmer' COLLATE utf8mb4_unicode_ci),
               fsp.`crop_name` COLLATE utf8mb4_unicode_ci,
               fsp.`crop_variety` COLLATE utf8mb4_unicode_ci,
               fsp.`quality_grade` COLLATE utf8mb4_unicode_ci,
               fsp.`selling_quantity`,
               fsp.`unit` COLLATE utf8mb4_unicode_ci,
               fsp.`price_per_unit`,
               fsp.`confirmed_at`,
               fsp.`pickup_location` COLLATE utf8mb4_unicode_ci
        FROM `farmer_sell_products` fsp
        INNER JOIN `Users` mm_user ON mm_user.`Id` = p_middleman_id
        LEFT JOIN `MiddlemanProfiles` mp ON mp.`UserId` = mm_user.`Id`
        LEFT JOIN `Farmers` f ON f.`Id` = fsp.`farmer_id`
        LEFT JOIN `Users` u ON u.`Id` = f.`UserId`
        WHERE LOWER(COALESCE(fsp.`buyer_category`, '')) = 'middleman'
          AND (LOWER(COALESCE(fsp.`status`, '')) IN ('accepted', 'confirmed', 'completed')
               OR LOWER(COALESCE(fsp.`otp_status`, '')) IN ('confirmed', 'verified'))
          AND fsp.`is_active` = 1
          AND fsp.`selling_quantity` > 0
          AND TRIM(COALESCE(fsp.`sale_code`, '')) <> ''
          AND TRIM(COALESCE(fsp.`crop_name`, '')) <> ''
          AND LENGTH(RIGHT(REGEXP_REPLACE(COALESCE(fsp.`buyer_mobile`, ''), '[^0-9]', ''), 10)) = 10
          AND (
              RIGHT(REGEXP_REPLACE(COALESCE(mp.`Mobile`, ''), '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci =
                  RIGHT(REGEXP_REPLACE(COALESCE(fsp.`buyer_mobile`, ''), '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci
              OR RIGHT(REGEXP_REPLACE(COALESCE(mm_user.`Mobile`, ''), '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci =
                  RIGHT(REGEXP_REPLACE(COALESCE(fsp.`buyer_mobile`, ''), '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci
          );

    DECLARE CONTINUE HANDLER FOR NOT FOUND SET v_done = 1;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        RESIGNAL;
    END;

    START TRANSACTION;
    OPEN purchase_cursor;
    purchase_loop: LOOP
        FETCH purchase_cursor INTO
            v_target_middleman_id, v_transaction_id, v_farmer_id, v_farmer_name,
            v_crop_name, v_variety, v_quality, v_quantity, v_unit, v_rate,
            v_purchase_date, v_storage_location;

        IF v_done = 1 THEN
            LEAVE purchase_loop;
        END IF;

        CALL `sp_MiddlemanRecordPurchaseStock`(
            v_target_middleman_id, v_transaction_id, v_farmer_id, v_farmer_name,
            v_crop_name, v_variety, v_quality, v_quantity, v_unit, v_rate,
            v_purchase_date, v_storage_location
        );
    END LOOP;
    CLOSE purchase_cursor;
    COMMIT;
END$$

DROP TRIGGER IF EXISTS `trg_farmer_my_sales_inventory_ai`$$
CREATE TRIGGER `trg_farmer_my_sales_inventory_ai`
AFTER INSERT ON `farmer_my_sales`
FOR EACH ROW
BEGIN
    DECLARE v_middleman_id BIGINT DEFAULT NULL;
    DECLARE v_farmer_id VARCHAR(50);
    DECLARE v_farmer_name VARCHAR(150);
    IF LOWER(COALESCE(NEW.`buyer_category`, '')) = 'middleman'
       AND LOWER(COALESCE(NEW.`status`, '')) IN ('accepted', 'confirmed', 'completed')
       AND NEW.`is_active` = 1
       AND LENGTH(RIGHT(REGEXP_REPLACE(COALESCE(NEW.`buyer_mobile`, ''), '[^0-9]', ''), 10)) = 10 THEN
        SET v_middleman_id = (
            SELECT mm_user.`Id`
            FROM `Users` mm_user
            LEFT JOIN `MiddlemanProfiles` mp ON mp.`UserId` = mm_user.`Id`
            WHERE (mm_user.`Role` = 2 OR LOWER(CAST(mm_user.`Role` AS CHAR) COLLATE utf8mb4_unicode_ci) = 'middleman')
              AND (
                  RIGHT(REGEXP_REPLACE(COALESCE(mp.`Mobile`, ''), '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci =
                      RIGHT(REGEXP_REPLACE(COALESCE(NEW.`buyer_mobile`, ''), '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci
                  OR RIGHT(REGEXP_REPLACE(COALESCE(mm_user.`Mobile`, ''), '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci =
                      RIGHT(REGEXP_REPLACE(COALESCE(NEW.`buyer_mobile`, ''), '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci
              )
            ORDER BY mm_user.`Id`
            LIMIT 1
        );

        IF v_middleman_id IS NOT NULL THEN
            SET v_farmer_id = COALESCE(
                (SELECT f.`FarmerCode` COLLATE utf8mb4_unicode_ci FROM `Farmers` f WHERE f.`Id` = NEW.`farmer_id` LIMIT 1),
                CAST(NEW.`farmer_id` AS CHAR) COLLATE utf8mb4_unicode_ci
            );
            SET v_farmer_name = COALESCE(
                (SELECT COALESCE(NULLIF(u.`FullName` COLLATE utf8mb4_unicode_ci, ''), NULLIF(f.`FarmName` COLLATE utf8mb4_unicode_ci, ''))
                 FROM `Farmers` f
                 LEFT JOIN `Users` u ON u.`Id` = f.`UserId`
                 WHERE f.`Id` = NEW.`farmer_id`
                 LIMIT 1),
                'Farmer'
            );

            CALL `sp_MiddlemanRecordPurchaseStock`(
                v_middleman_id, NEW.`sale_code`, v_farmer_id, v_farmer_name,
                NEW.`crop_name`, NEW.`crop_variety`, NEW.`quality_grade`,
                NEW.`quantity_dispatched`, NEW.`unit`, NEW.`selling_rate`,
                NEW.`confirmed_at`, NEW.`pickup_location`
            );
        END IF;
    END IF;
END$$

DROP TRIGGER IF EXISTS `trg_farmer_sell_products_inventory_au`$$
CREATE TRIGGER `trg_farmer_sell_products_inventory_au`
AFTER UPDATE ON `farmer_sell_products`
FOR EACH ROW
BEGIN
    DECLARE v_middleman_id BIGINT DEFAULT NULL;
    DECLARE v_farmer_id VARCHAR(50);
    DECLARE v_farmer_name VARCHAR(150);

    IF LOWER(COALESCE(NEW.`buyer_category`, '')) = 'middleman'
       AND NEW.`is_active` = 1
       AND LENGTH(RIGHT(REGEXP_REPLACE(COALESCE(NEW.`buyer_mobile`, ''), '[^0-9]', ''), 10)) = 10
       AND (LOWER(COALESCE(NEW.`status`, '')) IN ('accepted', 'confirmed', 'completed')
            OR LOWER(COALESCE(NEW.`otp_status`, '')) IN ('confirmed', 'verified'))
       AND NOT (
           LOWER(COALESCE(OLD.`status`, '')) IN ('accepted', 'confirmed', 'completed')
           OR LOWER(COALESCE(OLD.`otp_status`, '')) IN ('confirmed', 'verified')
       ) THEN
        SET v_middleman_id = (
            SELECT mm_user.`Id`
            FROM `Users` mm_user
            LEFT JOIN `MiddlemanProfiles` mp ON mp.`UserId` = mm_user.`Id`
            WHERE (mm_user.`Role` = 2 OR LOWER(CAST(mm_user.`Role` AS CHAR) COLLATE utf8mb4_unicode_ci) = 'middleman')
              AND (
                  RIGHT(REGEXP_REPLACE(COALESCE(mp.`Mobile`, ''), '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci =
                      RIGHT(REGEXP_REPLACE(COALESCE(NEW.`buyer_mobile`, ''), '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci
                  OR RIGHT(REGEXP_REPLACE(COALESCE(mm_user.`Mobile`, ''), '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci =
                      RIGHT(REGEXP_REPLACE(COALESCE(NEW.`buyer_mobile`, ''), '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci
              )
            ORDER BY mm_user.`Id`
            LIMIT 1
        );

        IF v_middleman_id IS NOT NULL THEN
            SET v_farmer_id = COALESCE(
                (SELECT f.`FarmerCode` COLLATE utf8mb4_unicode_ci FROM `Farmers` f WHERE f.`Id` = NEW.`farmer_id` LIMIT 1),
                CAST(NEW.`farmer_id` AS CHAR) COLLATE utf8mb4_unicode_ci
            );
            SET v_farmer_name = COALESCE(
                (SELECT COALESCE(NULLIF(u.`FullName` COLLATE utf8mb4_unicode_ci, ''), NULLIF(f.`FarmName` COLLATE utf8mb4_unicode_ci, ''))
                 FROM `Farmers` f
                 LEFT JOIN `Users` u ON u.`Id` = f.`UserId`
                 WHERE f.`Id` = NEW.`farmer_id`
                 LIMIT 1),
                'Farmer'
            );

            CALL `sp_MiddlemanRecordPurchaseStock`(
                v_middleman_id, NEW.`sale_code`, v_farmer_id, v_farmer_name,
                NEW.`crop_name`, NEW.`crop_variety`, NEW.`quality_grade`,
                NEW.`selling_quantity`, NEW.`unit`, NEW.`price_per_unit`,
                NEW.`confirmed_at`, NEW.`pickup_location`
            );
        END IF;
    END IF;
END$$

DROP TRIGGER IF EXISTS `trg_middleman_purchases_inventory_au`$$
CREATE TRIGGER `trg_middleman_purchases_inventory_au`
AFTER UPDATE ON `middleman_purchases`
FOR EACH ROW
BEGIN
    IF (LOWER(COALESCE(NEW.`status`, '')) IN ('accepted', 'confirmed', 'completed')
        OR LOWER(COALESCE(NEW.`otp_status`, '')) IN ('confirmed', 'verified'))
       AND NOT (
           LOWER(COALESCE(OLD.`status`, '')) IN ('accepted', 'confirmed', 'completed')
           OR LOWER(COALESCE(OLD.`otp_status`, '')) IN ('confirmed', 'verified')
       ) THEN
        CALL `sp_MiddlemanRecordPurchaseStock`(
            NEW.`middleman_id`, NEW.`purchase_code`, NEW.`farmer_id`, NEW.`farmer_name`,
            NEW.`crop_name`, NEW.`variety`, NEW.`quality_grade`, NEW.`quantity`,
            NEW.`unit`, NEW.`rate`, NEW.`purchase_date`, NEW.`pickup_location`
        );
    END IF;
END$$

-- ----------------------------------------------------------------------------
-- 5. Align Sales Validation & Consumption Triggers with Authoritative Stock Logic
-- ----------------------------------------------------------------------------
DROP TRIGGER IF EXISTS `trg_middleman_vendor_sales_inventory_bi`$$
CREATE TRIGGER `trg_middleman_vendor_sales_inventory_bi`
BEFORE INSERT ON `middleman_vendor_sales`
FOR EACH ROW
BEGIN
    DECLARE v_avail DECIMAL(18,4) DEFAULT 0.0000;
    DECLARE v_msg VARCHAR(255) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    IF LOWER(COALESCE(NEW.`status`, '')) <> 'draft' THEN
        SELECT COALESCE(SUM(`fn_mm_convert_qty`(i.`available_quantity`, i.`unit`, COALESCE(NULLIF(TRIM(NEW.`unit`), ''), 'Quintal'))), 0.0000)
          INTO v_avail
          FROM `middleman_inventory` i
         WHERE i.`middleman_id` = NEW.`middleman_id`
           AND i.`available_quantity` > 0
           AND `fn_mm_norm_crop`(i.`crop_name`) = `fn_mm_norm_crop`(NEW.`crop_name`);

        IF ROUND(v_avail, 2) + 0.0001 < NEW.`quantity` THEN
            SET v_msg = CONCAT(
                'Insufficient available stock in middleman inventory for ',
                TRIM(NEW.`crop_name`),
                ' (Available: ', ROUND(v_avail, 2), ' ', COALESCE(NULLIF(TRIM(NEW.`unit`), ''), 'Quintal'),
                ', Requested: ', ROUND(NEW.`quantity`, 2), ' ', COALESCE(NULLIF(TRIM(NEW.`unit`), ''), 'Quintal'), ').'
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
    DECLARE v_avail DECIMAL(18,4) DEFAULT 0.0000;
    DECLARE v_msg VARCHAR(255) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    IF LOWER(COALESCE(NEW.`status`, '')) <> 'draft'
       AND LOWER(COALESCE(NEW.`buyer_type`, '')) = 'customer' THEN
        SELECT COALESCE(SUM(`fn_mm_convert_qty`(i.`available_quantity`, i.`unit`, COALESCE(NULLIF(TRIM(NEW.`unit`), ''), 'Quintal'))), 0.0000)
          INTO v_avail
          FROM `middleman_inventory` i
         WHERE i.`middleman_id` = NEW.`middleman_id`
           AND i.`available_quantity` > 0
           AND `fn_mm_norm_crop`(i.`crop_name`) = `fn_mm_norm_crop`(NEW.`crop_name`);

        IF ROUND(v_avail, 2) + 0.0001 < NEW.`quantity` THEN
            SET v_msg = CONCAT(
                'Insufficient available stock in middleman inventory for ',
                TRIM(NEW.`crop_name`),
                ' (Available: ', ROUND(v_avail, 2), ' ', COALESCE(NULLIF(TRIM(NEW.`unit`), ''), 'Quintal'),
                ', Requested: ', ROUND(NEW.`quantity`, 2), ' ', COALESCE(NULLIF(TRIM(NEW.`unit`), ''), 'Quintal'), ').'
            );
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = v_msg;
        END IF;
    END IF;
END$$

DROP TRIGGER IF EXISTS `trg_middleman_vendor_sales_inventory_au`$$
CREATE TRIGGER `trg_middleman_vendor_sales_inventory_au`
AFTER UPDATE ON `middleman_vendor_sales`
FOR EACH ROW
BEGIN
    IF (LOWER(COALESCE(NEW.`status`, '')) IN ('accepted', 'confirmed', 'completed')
        OR LOWER(COALESCE(NEW.`otp_status`, '')) IN ('confirmed', 'verified'))
       AND NOT (
           LOWER(COALESCE(OLD.`status`, '')) IN ('accepted', 'confirmed', 'completed')
           OR LOWER(COALESCE(OLD.`otp_status`, '')) IN ('confirmed', 'verified')
       ) THEN
        CALL `sp_MiddlemanConsumeInventoryForSale`(
            NEW.`middleman_id`, NEW.`sale_id`, 'VENDOR_SALE',
            NEW.`crop_name`, NEW.`variety`, NEW.`quantity`, NEW.`unit`
        );
    END IF;
END$$

DROP TRIGGER IF EXISTS `trg_middleman_sales_inventory_au`$$
CREATE TRIGGER `trg_middleman_sales_inventory_au`
AFTER UPDATE ON `middleman_sales`
FOR EACH ROW
BEGIN
    IF LOWER(COALESCE(NEW.`buyer_type`, '')) = 'customer'
       AND (LOWER(COALESCE(NEW.`status`, '')) IN ('accepted', 'confirmed', 'completed')
            OR LOWER(COALESCE(NEW.`otp_status`, '')) IN ('confirmed', 'verified'))
       AND NOT (
           LOWER(COALESCE(OLD.`status`, '')) IN ('accepted', 'confirmed', 'completed')
           OR LOWER(COALESCE(OLD.`otp_status`, '')) IN ('confirmed', 'verified')
       ) THEN
        CALL `sp_MiddlemanConsumeInventoryForSale`(
            NEW.`middleman_id`, NEW.`sale_code`, 'CUSTOMER_SALE',
            NEW.`crop_name`, NEW.`variety`, NEW.`quantity`, NEW.`unit`
        );
    END IF;
END$$

-- ----------------------------------------------------------------------------
-- 6. Fix sp_MiddlemanAcceptIncomingVendorOrder (Authoritative Stock + Unit Conversion)
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_MiddlemanAcceptIncomingVendorOrder`$$
CREATE PROCEDURE `sp_MiddlemanAcceptIncomingVendorOrder`(
    IN p_middleman_user_id BIGINT,
    IN p_order_identifier VARCHAR(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
)
BEGIN
    DECLARE v_mm_mob_user VARCHAR(20) COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_mm_mob_prof VARCHAR(20) COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_mm_code_prof VARCHAR(50) COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_mm_code_tbl VARCHAR(50) COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_mm_row_id BIGINT DEFAULT 0;
    DECLARE v_clean_id VARCHAR(64) COLLATE utf8mb4_unicode_ci DEFAULT TRIM(COALESCE(p_order_identifier, ''));
    DECLARE v_order_id BIGINT DEFAULT NULL;
    DECLARE v_order_code VARCHAR(50) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_existing_status VARCHAR(20) COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_vendor_id BIGINT DEFAULT 0;
    DECLARE v_vendor_user_id BIGINT DEFAULT 0;
    DECLARE v_vendor_code VARCHAR(50) COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_vendor_name VARCHAR(200) COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_vendor_mob VARCHAR(20) COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_mid_id BIGINT DEFAULT 0;
    DECLARE v_mid_name VARCHAR(200) COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_mid_code VARCHAR(50) COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_mid_mob VARCHAR(20) COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_crop_name VARCHAR(150) COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_crop_variety VARCHAR(100) COLLATE utf8mb4_unicode_ci DEFAULT 'Standard';
    DECLARE v_qty DECIMAL(12,2) DEFAULT 0.00;
    DECLARE v_unit VARCHAR(30) COLLATE utf8mb4_unicode_ci DEFAULT 'Quintal';
    DECLARE v_rate DECIMAL(12,2) DEFAULT 0.00;
    DECLARE v_total DECIMAL(14,2) DEFAULT 0.00;
    DECLARE v_due DECIMAL(14,2) DEFAULT 0.00;
    DECLARE v_paid DECIMAL(14,2) DEFAULT 0.00;
    DECLARE v_pay_status VARCHAR(30) COLLATE utf8mb4_unicode_ci DEFAULT 'Pending';
    DECLARE v_pdate DATETIME(6);
    DECLARE v_stock_cnt INT DEFAULT 0;
    DECLARE v_stock_id BIGINT DEFAULT 0;
    DECLARE v_stock_code VARCHAR(50) COLLATE utf8mb4_unicode_ci;
    DECLARE v_batch_num VARCHAR(50) COLLATE utf8mb4_unicode_ci;
    DECLARE v_mov_cnt INT DEFAULT 0;
    DECLARE v_mov_code VARCHAR(50) COLLATE utf8mb4_unicode_ci;
    DECLARE v_vch_cnt INT DEFAULT 0;
    DECLARE v_vch_code VARCHAR(30) COLLATE utf8mb4_unicode_ci;
    DECLARE v_mm_ldg_cnt INT DEFAULT 0;
    DECLARE v_mm_ldg_code VARCHAR(50) COLLATE utf8mb4_unicode_ci;
    DECLARE v_mm_avail DECIMAL(18,4) DEFAULT 0.0000;
    DECLARE v_now DATETIME(6);
    DECLARE v_msg VARCHAR(255) COLLATE utf8mb4_unicode_ci;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        RESIGNAL;
    END;

    IF v_clean_id = '' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '400|Order identifier is required.';
    END IF;

    -- Ensure all confirmed/accepted Farmer purchases are synced into middleman_inventory first
    CALL `sp_MiddlemanSyncConfirmedPurchasesToInventory`(p_middleman_user_id);

    SELECT RIGHT(REGEXP_REPLACE(COALESCE(`Mobile`, ''), '[^0-9]', ''), 10)
      INTO v_mm_mob_user FROM `Users` WHERE `Id` = p_middleman_user_id LIMIT 1;

    SELECT RIGHT(REGEXP_REPLACE(COALESCE(`Mobile`, ''), '[^0-9]', ''), 10), COALESCE(`MiddlemanPortalId`, '')
      INTO v_mm_mob_prof, v_mm_code_prof FROM `MiddlemanProfiles` WHERE `UserId` = p_middleman_user_id LIMIT 1;

    SELECT `Id`, COALESCE(`MiddlemanPortalId`, '')
      INTO v_mm_row_id, v_mm_code_tbl FROM `Middleman` WHERE `UserId` = p_middleman_user_id LIMIT 1;

    START TRANSACTION;

    SELECT p.`Id`, p.`PurchaseCode`, COALESCE(NULLIF(TRIM(p.`OrderStatus`), ''), 'Pending'),
           p.`MiddlemanId`, vm.`VendorId`,
           COALESCE(NULLIF(TRIM(vm.`BusinessName`), ''), vm.`FullName`), vm.`MiddlemanCode`, vm.`MobileNumber`,
           p.`CropName`, COALESCE(NULLIF(TRIM(p.`CropVariety`), ''), 'Standard'),
           p.`Quantity`, COALESCE(NULLIF(TRIM(p.`Unit`), ''), 'Quintal'),
           p.`RatePerUnit`, p.`TotalAmount`, p.`DueAmount`, p.`PaymentStatus`, p.`PurchaseDate`
      INTO v_order_id, v_order_code, v_existing_status,
           v_mid_id, v_vendor_id,
           v_mid_name, v_mid_code, v_mid_mob,
           v_crop_name, v_crop_variety, v_qty, v_unit,
           v_rate, v_total, v_due, v_pay_status, v_pdate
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
           OR (v_mm_row_id > 0 AND EXISTS (
               SELECT 1 FROM `vendor_middleman_links` vml
               WHERE vml.`VendorMiddlemanId` = vm.`Id` AND vml.`MiddlemanId` = v_mm_row_id
           ))
       )
       AND NOT EXISTS (
           SELECT 1 FROM `middleman_vendor_sales` mvs
           WHERE mvs.`middleman_id` = p_middleman_user_id
             AND LOWER(TRIM(mvs.`sale_id`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(p.`PurchaseCode`)) COLLATE utf8mb4_unicode_ci
       )
     LIMIT 1
     FOR UPDATE;

    IF v_order_id IS NULL THEN
        ROLLBACK;
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '404|Incoming vendor order not found.';
    END IF;

    IF LOWER(COALESCE(v_existing_status, 'Pending')) <> 'pending' THEN
        ROLLBACK;
        SET v_msg = CONCAT('409|Only pending orders can be accepted. This order is already ', v_existing_status, '.');
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = v_msg;
    END IF;

    -- Authoritative stock check (crop-level across all batches with full unit conversion)
    SELECT COALESCE(SUM(`fn_mm_convert_qty`(i.`available_quantity`, i.`unit`, v_unit)), 0.0000)
      INTO v_mm_avail
      FROM `middleman_inventory` i
     WHERE i.`middleman_id` = p_middleman_user_id
       AND i.`available_quantity` > 0
       AND `fn_mm_norm_crop`(i.`crop_name`) = `fn_mm_norm_crop`(v_crop_name)
       AND `fn_mm_convert_qty`(i.`available_quantity`, i.`unit`, v_unit) > 0
     FOR UPDATE;

    IF ROUND(v_mm_avail, 2) + 0.0001 < v_qty THEN
        ROLLBACK;
        SET v_msg = CONCAT(
            '409|Insufficient available stock in middleman inventory for ',
            v_crop_name,
            ' (Available: ', ROUND(v_mm_avail, 2), ' ', v_unit,
            ', Requested: ', ROUND(v_qty, 2), ' ', v_unit, ').'
        );
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = v_msg;
    END IF;

    SET v_paid = GREATEST(0.00, v_total - v_due);
    SET v_now = UTC_TIMESTAMP(6);

    UPDATE `vendor_middleman_purchases`
       SET `OrderStatus` = 'Accepted',
           `RejectionReason` = NULL,
           `DecisionAt` = v_now,
           `DecisionByUserId` = p_middleman_user_id
     WHERE `Id` = v_order_id
       AND LOWER(COALESCE(NULLIF(TRIM(`OrderStatus`), ''), 'Pending')) = 'pending';

    IF ROW_COUNT() = 0 THEN
        ROLLBACK;
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '409|Order is no longer pending.';
    END IF;

    -- Deduct Middleman Inventory FIFO once (variety-preferred, unit-converted, idempotent)
    CALL `sp_MiddlemanConsumeInventoryForSale`(
        p_middleman_user_id, v_order_code, 'VENDOR_SALE',
        v_crop_name, v_crop_variety, v_qty, v_unit
    );

    -- Add Vendor Raw Material Stock idempotently
    IF NOT EXISTS (
        SELECT 1 FROM `vendor_raw_material_stocks`
         WHERE `VendorId` = v_vendor_id
           AND LOWER(TRIM(`PurchaseId`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_order_code)) COLLATE utf8mb4_unicode_ci
    ) THEN
        SELECT COALESCE(MAX(`Id`), 0) INTO v_stock_cnt FROM `vendor_raw_material_stocks`;
        SET v_stock_code = CONCAT('STK-', LPAD(v_stock_cnt + 1, 4, '0'));
        SET v_batch_num = CONCAT('BCH-', UPPER(LEFT(REPLACE(v_crop_name, ' ', ''), 3)), '-', LPAD(v_stock_cnt + 1, 3, '0'));

        INSERT INTO `vendor_raw_material_stocks` (
            `VendorId`, `StockCode`, `CropName`, `CropVariety`, `SupplierName`,
            `SupplierCategory`, `PurchaseId`, `BatchNumber`, `PurchaseDate`,
            `PurchasedQuantity`, `ProcessedQuantity`, `AvailableQuantity`, `Unit`,
            `AverageCost`, `QualityGrade`, `Status`, `MinThresholdQuantity`,
            `CreatedAt`, `UpdatedAt`
        ) VALUES (
            v_vendor_id, v_stock_code, v_crop_name, v_crop_variety, COALESCE(v_mid_name, 'Middleman'),
            'Middleman', v_order_code, v_batch_num, COALESCE(v_pdate, v_now),
            v_qty, 0.00, v_qty, v_unit,
            v_rate, 'Grade A (Standard FAQ)', 'In Stock', 15.00,
            v_now, v_now
        );
        SET v_stock_id = LAST_INSERT_ID();

        SELECT COALESCE(MAX(`Id`), 0) INTO v_mov_cnt FROM `vendor_stock_movements`;
        SET v_mov_code = CONCAT('MOV-', LPAD(v_mov_cnt + 1, 4, '0'));
        INSERT INTO `vendor_stock_movements` (
            `StockId`, `MovementCode`, `MovementDate`, `BatchNumber`, `CropName`,
            `MovementType`, `ReferenceId`, `QuantityChange`, `Unit`, `BalanceAfter`,
            `Remarks`, `CreatedAt`
        ) VALUES (
            v_stock_id, v_mov_code, v_now, v_batch_num, v_crop_name,
            'Purchase Inward', v_order_code, v_qty, v_unit, v_qty,
            CONCAT('Confirmed stock inward for ', v_crop_name, ' (', v_order_code, ')'),
            v_now
        );
    END IF;

    SELECT v.`UserId`, COALESCE(v.`VendorCode`, vp.`vendor_code`, CONCAT('VEN-', v.`Id`)),
           COALESCE(NULLIF(TRIM(vp.`business_name`), ''), u.`FullName`, 'Vendor'),
           COALESCE(vp.`mobile`, u.`Mobile`, '')
      INTO v_vendor_user_id, v_vendor_code, v_vendor_name, v_vendor_mob
      FROM `Vendors` v
      LEFT JOIN `Users` u ON u.`Id` = v.`UserId`
      LEFT JOIN `vendor_profiles` vp ON vp.`vendor_id` = v.`Id`
     WHERE v.`Id` = v_vendor_id
     LIMIT 1;

    IF NOT EXISTS (
        SELECT 1 FROM `middleman_ledger`
         WHERE `middleman_id` = p_middleman_user_id
           AND LOWER(TRIM(COALESCE(`transaction_id`, ''))) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_order_code)) COLLATE utf8mb4_unicode_ci
           AND `party_category` = 'Vendor'
    ) THEN
        SELECT COALESCE(MAX(`id`), 0) INTO v_mm_ldg_cnt FROM `middleman_ledger`;
        SET v_mm_ldg_code = CONCAT('MLDG-', LPAD(v_mm_ldg_cnt + 1, 4, '0'));
        INSERT INTO `middleman_ledger` (
            `middleman_id`, `ledger_code`, `date`, `transaction_id`, `category`, `description`,
            `party_id`, `party_name`, `party_category`, `debit`, `credit`, `processing_expenses`,
            `status`, `settled_amount`, `outstanding_amount`, `created_at`, `updated_at`
        ) VALUES (
            p_middleman_user_id, v_mm_ldg_code, COALESCE(v_pdate, v_now), v_order_code,
            'Vendor Sale', CONCAT('Sale to ', v_vendor_name, ' - ', v_crop_name, ' (', v_qty, ' ', v_unit, ')'),
            v_vendor_code, v_vendor_name, 'Vendor', v_total, 0.00, 0.00,
            IF(v_due <= 0.001, 'Paid', IF(v_paid > 0, 'Partially Paid', 'Pending')),
            v_paid, v_due, v_now, v_now
        );
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM `vp_ledger_entries`
         WHERE `vendor_id` = v_vendor_id
           AND LOWER(TRIM(`transaction_code`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_order_code)) COLLATE utf8mb4_unicode_ci
           AND `ledger_category` = 'Purchase'
    ) THEN
        SELECT COALESCE(MAX(`id`), 0) INTO v_vch_cnt FROM `vp_ledger_entries`;
        SET v_vch_code = CONCAT('VCH-', LPAD(v_vch_cnt + 1, 4, '0'));
        INSERT INTO `vp_ledger_entries` (
            `vendor_id`, `voucher_code`, `transaction_code`, `entry_date`,
            `description`, `party_name`, `party_code`, `party_category`,
            `ledger_category`, `debit`, `credit`, `expected_payment_date`,
            `status`, `settled_amount`, `created_at`, `updated_at`
        ) VALUES (
            v_vendor_id, v_vch_code, v_order_code, COALESCE(v_pdate, v_now),
            CONCAT('Middleman Procurement - ', v_crop_name, ' (', v_qty, ' ', v_unit, ')'),
            COALESCE(v_mid_name, 'Middleman'), v_mid_code, 'Middleman',
            'Purchase', 0.00, v_total, DATE(COALESCE(v_pdate, v_now)),
            IF(v_due <= 0.001, 'Paid', IF(v_paid > 0, 'Partial', 'Unpaid')),
            v_paid, v_now, v_now
        );
    END IF;

    UPDATE `vp_otp_confirmations`
       SET `otp_status` = IF(LOWER(COALESCE(`otp_status`, '')) IN ('verified', 'confirmed'), `otp_status`, 'Not Required'),
           `confirmed_at` = COALESCE(`confirmed_at`, v_now),
           `updated_at` = v_now
     WHERE `vendor_id` = v_vendor_id
       AND LOWER(TRIM(`transaction_code`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_order_code)) COLLATE utf8mb4_unicode_ci;

    UPDATE `vendor_middleman_otp_logs`
       SET `Status` = IF(LOWER(COALESCE(`Status`, '')) IN ('verified', 'confirmed'), `Status`, 'Not Required'),
           `VerifiedAt` = COALESCE(`VerifiedAt`, v_now)
     WHERE `MiddlemanId` = v_mid_id AND `ActionDetails` LIKE CONCAT('%', v_order_code, '%');

    UPDATE `middleman_confirmations`
       SET `otp_status` = IF(LOWER(COALESCE(`otp_status`, '')) IN ('confirmed', 'verified'), `otp_status`, 'Not Required'),
           `confirmation_date` = COALESCE(`confirmation_date`, v_now),
           `updated_at` = v_now
     WHERE `middleman_id` = p_middleman_user_id
       AND LOWER(TRIM(`transaction_id`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_order_code)) COLLATE utf8mb4_unicode_ci
       AND LOWER(COALESCE(`otp_status`, '')) NOT IN ('confirmed', 'verified', 'rejected');

    CALL `sp_VM_UpsertCentralizedTransaction`(
        v_order_code, 'VendorPurchase', NULL,
        'Vendor', v_vendor_user_id, v_vendor_id, v_vendor_name, v_vendor_code, v_vendor_mob,
        'Middleman', p_middleman_user_id, v_mid_id, v_mid_name, v_mid_code, v_mid_mob,
        v_crop_name, v_crop_variety, v_qty, v_unit, v_rate,
        v_total, v_paid, v_due,
        'Accepted', IF(v_due <= 0.001, 'Paid', IF(v_paid > 0, 'Partially Paid', 'Pending')),
        'Not Required', NULL, v_pdate, v_now
    );

    COMMIT;

    CALL `sp_MiddlemanGetIncomingVendorOrderById`(p_middleman_user_id, CAST(v_order_id AS CHAR));
END$$

-- ----------------------------------------------------------------------------
-- 7. Fix sp_MiddlemanAcceptIncomingCustomerOrder (Authoritative Stock + FIFO Deduction)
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

    -- Ensure all confirmed/accepted Farmer purchases are synced into middleman_inventory first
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

        -- Validate & deduct Middleman inventory FIFO for each order item atomically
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

DELIMITER ;
