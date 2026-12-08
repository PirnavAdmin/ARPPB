-- Apply after the existing Middleman and Farmer table setup scripts.
-- Confirmed purchases are copied into middleman_inventory once. Confirmed
-- vendor/customer sales consume stock from that same inventory table.

CREATE TABLE IF NOT EXISTS `middleman_inventory_transactions` (
    `id` BIGINT NOT NULL AUTO_INCREMENT,
    `middleman_id` BIGINT NOT NULL,
    `transaction_id` VARCHAR(50) NOT NULL,
    `transaction_type` VARCHAR(30) NOT NULL,
    `crop_name` VARCHAR(100) NOT NULL,
    `quantity` DECIMAL(18,2) NOT NULL,
    `unit` VARCHAR(30) NOT NULL,
    `created_at` DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
    PRIMARY KEY (`id`),
    UNIQUE KEY `ux_mm_inventory_transaction` (`middleman_id`, `transaction_id`, `transaction_type`),
    KEY `ix_mm_inventory_transaction_id` (`transaction_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS `middleman_inventory_movements` (
    `id` BIGINT NOT NULL AUTO_INCREMENT,
    `inventory_transaction_id` BIGINT NOT NULL,
    `middleman_id` BIGINT NOT NULL,
    `inventory_id` BIGINT NOT NULL,
    `direction` VARCHAR(3) NOT NULL,
    `quantity` DECIMAL(18,2) NOT NULL,
    `created_at` DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
    PRIMARY KEY (`id`),
    UNIQUE KEY `ux_mm_inventory_movement_batch` (`inventory_transaction_id`, `inventory_id`),
    KEY `ix_mm_inventory_movement_owner` (`middleman_id`, `inventory_id`),
    CONSTRAINT `fk_mm_inventory_movement_transaction`
        FOREIGN KEY (`inventory_transaction_id`)
        REFERENCES `middleman_inventory_transactions` (`id`),
    CONSTRAINT `fk_mm_inventory_movement_inventory`
        FOREIGN KEY (`inventory_id`)
        REFERENCES `middleman_inventory` (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

DELIMITER $$

DROP PROCEDURE IF EXISTS `sp_MiddlemanRecordPurchaseStock`$$
CREATE PROCEDURE `sp_MiddlemanRecordPurchaseStock`(
    IN p_middleman_id BIGINT,
    IN p_transaction_id VARCHAR(50),
    IN p_farmer_id VARCHAR(50),
    IN p_farmer_name VARCHAR(150),
    IN p_crop_name VARCHAR(100),
    IN p_variety VARCHAR(100),
    IN p_quality VARCHAR(100),
    IN p_quantity DECIMAL(18,2),
    IN p_unit VARCHAR(30),
    IN p_purchase_rate DECIMAL(18,2),
    IN p_purchase_date DATETIME,
    IN p_storage_location VARCHAR(255)
)
proc: BEGIN
    DECLARE v_transaction_row_id BIGINT DEFAULT NULL;
    DECLARE v_inventory_id BIGINT DEFAULT NULL;
    DECLARE v_temp_stock_code VARCHAR(80);

    IF p_middleman_id IS NULL OR p_middleman_id <= 0
       OR p_transaction_id IS NULL OR TRIM(p_transaction_id) = ''
       OR p_crop_name IS NULL OR TRIM(p_crop_name) = ''
       OR p_quantity IS NULL OR p_quantity <= 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Invalid confirmed purchase stock details.';
    END IF;

    IF EXISTS (
        SELECT 1
        FROM `middleman_inventory_transactions`
        WHERE `middleman_id` = p_middleman_id
          AND `transaction_id` COLLATE utf8mb4_unicode_ci = TRIM(p_transaction_id) COLLATE utf8mb4_unicode_ci
          AND `transaction_type` COLLATE utf8mb4_unicode_ci = 'PURCHASE' COLLATE utf8mb4_unicode_ci
    ) THEN
        LEAVE proc;
    END IF;

    INSERT IGNORE INTO `middleman_inventory_transactions` (
        `middleman_id`, `transaction_id`, `transaction_type`, `crop_name`, `quantity`, `unit`
    ) VALUES (
        p_middleman_id, TRIM(p_transaction_id), 'PURCHASE', TRIM(p_crop_name),
        p_quantity, COALESCE(NULLIF(TRIM(p_unit), ''), 'Quintal')
    );

    SELECT `id` INTO v_transaction_row_id
    FROM `middleman_inventory_transactions`
    WHERE `middleman_id` = p_middleman_id
      AND `transaction_id` COLLATE utf8mb4_unicode_ci = TRIM(p_transaction_id) COLLATE utf8mb4_unicode_ci
      AND `transaction_type` COLLATE utf8mb4_unicode_ci = 'PURCHASE' COLLATE utf8mb4_unicode_ci
    LIMIT 1;

    IF v_transaction_row_id IS NULL OR v_transaction_row_id <= 0 THEN
        LEAVE proc;
    END IF;

    SELECT MIN(`id`) INTO v_inventory_id
    FROM `middleman_inventory`
    WHERE `middleman_id` = p_middleman_id
      AND `purchase_id` COLLATE utf8mb4_unicode_ci = TRIM(p_transaction_id) COLLATE utf8mb4_unicode_ci;

    IF v_inventory_id IS NOT NULL THEN
        INSERT IGNORE INTO `middleman_inventory_movements` (
            `inventory_transaction_id`, `middleman_id`, `inventory_id`, `direction`, `quantity`
        ) VALUES (
            v_transaction_row_id, p_middleman_id, v_inventory_id, 'IN', p_quantity
        );
        LEAVE proc;
    END IF;

    SET v_temp_stock_code = CONCAT('STK-AUTO-', UUID());

    INSERT INTO `middleman_inventory` (
        `middleman_id`, `stock_code`, `crop_name`, `crop_variety`,
        `supplier_id`, `supplier_name`, `supplier_category`, `purchase_id`,
        `batch_number`, `purchase_date`, `purchased_quantity`, `processed_quantity`,
        `sold_quantity`, `available_quantity`, `minimum_threshold`, `unit`,
        `purchase_rate`, `allocated_charges`, `average_cost`, `total_purchase_cost`,
        `quality_grade`, `storage_location`, `status`, `created_at`, `updated_at`
    ) VALUES (
        p_middleman_id, v_temp_stock_code, TRIM(p_crop_name),
        COALESCE(NULLIF(TRIM(p_variety), ''), 'Standard'),
        COALESCE(NULLIF(TRIM(p_farmer_id), ''), 'Farmer'),
        COALESCE(NULLIF(TRIM(p_farmer_name), ''), 'Farmer'),
        'Farmer', TRIM(p_transaction_id),
        CONCAT('BATCH-', TRIM(p_transaction_id)), COALESCE(p_purchase_date, NOW()),
        p_quantity, 0, 0, p_quantity, 10,
        COALESCE(NULLIF(TRIM(p_unit), ''), 'Quintal'),
        COALESCE(p_purchase_rate, 0), 0,
        COALESCE(p_purchase_rate, 0), p_quantity * COALESCE(p_purchase_rate, 0),
        COALESCE(NULLIF(TRIM(p_quality), ''), 'Grade A'),
        COALESCE(NULLIF(TRIM(p_storage_location), ''), 'Main Middleman Warehouse'),
        IF(p_quantity <= 10, 'Low Stock', 'In Stock'), NOW(), NOW()
    );

    SELECT `id` INTO v_inventory_id
    FROM `middleman_inventory`
    WHERE `middleman_id` = p_middleman_id
      AND `stock_code` COLLATE utf8mb4_unicode_ci = v_temp_stock_code COLLATE utf8mb4_unicode_ci
    ORDER BY `id` DESC
    LIMIT 1;

    UPDATE `middleman_inventory`
    SET `stock_code` = CONCAT('STK-AUTO-', v_inventory_id),
        `updated_at` = NOW()
    WHERE `id` = v_inventory_id;

    INSERT IGNORE INTO `middleman_inventory_movements` (
        `inventory_transaction_id`, `middleman_id`, `inventory_id`, `direction`, `quantity`
    ) VALUES (
        v_transaction_row_id, p_middleman_id, v_inventory_id, 'IN', p_quantity
    );
END$$

DROP PROCEDURE IF EXISTS `sp_MiddlemanGetAvailableStockForSale`$$
CREATE PROCEDURE `sp_MiddlemanGetAvailableStockForSale`(
    IN p_middleman_id BIGINT,
    IN p_crop_name VARCHAR(100),
    IN p_variety VARCHAR(100),
    IN p_unit VARCHAR(30)
)
BEGIN
    SELECT COALESCE(SUM(`available_quantity`), 0) AS `available_quantity`
    FROM `middleman_inventory`
    WHERE `middleman_id` = p_middleman_id
      AND LOWER(TRIM(`crop_name`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(p_crop_name)) COLLATE utf8mb4_unicode_ci
      AND LOWER(TRIM(COALESCE(NULLIF(`crop_variety`, ''), 'Standard'))) COLLATE utf8mb4_unicode_ci =
          LOWER(TRIM(COALESCE(NULLIF(p_variety, ''), 'Standard'))) COLLATE utf8mb4_unicode_ci
      AND LOWER(TRIM(REPLACE(`unit`, 's', ''))) COLLATE utf8mb4_unicode_ci =
          LOWER(TRIM(REPLACE(COALESCE(NULLIF(p_unit, ''), 'Quintal'), 's', ''))) COLLATE utf8mb4_unicode_ci;
END$$

DROP PROCEDURE IF EXISTS `sp_MiddlemanConsumeInventoryForSale`$$
CREATE PROCEDURE `sp_MiddlemanConsumeInventoryForSale`(
    IN p_middleman_id BIGINT,
    IN p_transaction_id VARCHAR(50),
    IN p_transaction_type VARCHAR(30),
    IN p_crop_name VARCHAR(100),
    IN p_variety VARCHAR(100),
    IN p_quantity DECIMAL(18,2),
    IN p_unit VARCHAR(30)
)
proc: BEGIN
    DECLARE v_inventory_id BIGINT;
    DECLARE v_available DECIMAL(18,2);
    DECLARE v_take DECIMAL(18,2);
    DECLARE v_remaining DECIMAL(18,2);
    DECLARE v_transaction_row_id BIGINT;
    DECLARE v_no_stock TINYINT DEFAULT 0;
    DECLARE CONTINUE HANDLER FOR NOT FOUND SET v_no_stock = 1;

    IF p_middleman_id IS NULL OR p_middleman_id <= 0
       OR p_transaction_id IS NULL OR TRIM(p_transaction_id) = ''
       OR p_quantity IS NULL OR p_quantity <= 0
       OR p_transaction_type NOT IN ('VENDOR_SALE', 'CUSTOMER_SALE') THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Invalid sale stock details.';
    END IF;

    IF EXISTS (
        SELECT 1
        FROM `middleman_inventory_transactions`
        WHERE `middleman_id` = p_middleman_id
          AND `transaction_id` COLLATE utf8mb4_unicode_ci = TRIM(p_transaction_id) COLLATE utf8mb4_unicode_ci
          AND `transaction_type` COLLATE utf8mb4_unicode_ci = p_transaction_type COLLATE utf8mb4_unicode_ci
    ) THEN
        LEAVE proc;
    END IF;

    INSERT IGNORE INTO `middleman_inventory_transactions` (
        `middleman_id`, `transaction_id`, `transaction_type`, `crop_name`, `quantity`, `unit`
    ) VALUES (
        p_middleman_id, TRIM(p_transaction_id), p_transaction_type, TRIM(p_crop_name),
        p_quantity, COALESCE(NULLIF(TRIM(p_unit), ''), 'Quintal')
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

    consume_loop: WHILE v_remaining > 0 DO
        SET v_no_stock = 0;
        SET v_inventory_id = NULL;
        SELECT `id`, `available_quantity`
        INTO v_inventory_id, v_available
        FROM `middleman_inventory`
        WHERE `middleman_id` = p_middleman_id
          AND LOWER(TRIM(`crop_name`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(p_crop_name)) COLLATE utf8mb4_unicode_ci
          AND LOWER(TRIM(COALESCE(NULLIF(`crop_variety`, ''), 'Standard'))) COLLATE utf8mb4_unicode_ci =
              LOWER(TRIM(COALESCE(NULLIF(p_variety, ''), 'Standard'))) COLLATE utf8mb4_unicode_ci
          AND LOWER(TRIM(REPLACE(`unit`, 's', ''))) COLLATE utf8mb4_unicode_ci =
              LOWER(TRIM(REPLACE(COALESCE(NULLIF(p_unit, ''), 'Quintal'), 's', ''))) COLLATE utf8mb4_unicode_ci
          AND `available_quantity` > 0
        ORDER BY `purchase_date`, `id`
        LIMIT 1
        FOR UPDATE;

        IF v_no_stock = 1 OR v_inventory_id IS NULL THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Insufficient available stock to confirm this sale.';
        END IF;

        SET v_take = LEAST(v_remaining, v_available);
        UPDATE `middleman_inventory`
        SET `available_quantity` = `available_quantity` - v_take,
            `sold_quantity` = `sold_quantity` + v_take,
            `status` = CASE
                WHEN `available_quantity` - v_take <= 0 THEN 'Exhausted'
                WHEN `available_quantity` - v_take <= `minimum_threshold` THEN 'Low Stock'
                ELSE 'In Stock'
            END,
            `updated_at` = NOW()
        WHERE `id` = v_inventory_id
          AND `middleman_id` = p_middleman_id
          AND `available_quantity` >= v_take;

        IF ROW_COUNT() = 0 THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Stock changed while confirming the sale. Please retry.';
        END IF;

        INSERT IGNORE INTO `middleman_inventory_movements` (
            `inventory_transaction_id`, `middleman_id`, `inventory_id`, `direction`, `quantity`
        ) VALUES (
            v_transaction_row_id, p_middleman_id, v_inventory_id, 'OUT', v_take
        );

        SET v_remaining = v_remaining - v_take;
    END WHILE consume_loop;
END$$

DROP PROCEDURE IF EXISTS `sp_MiddlemanSyncConfirmedPurchasesToInventory`$$
CREATE PROCEDURE `sp_MiddlemanSyncConfirmedPurchasesToInventory`(
    IN p_middleman_id BIGINT
)
BEGIN
    DECLARE v_done TINYINT DEFAULT 0;
    DECLARE v_target_middleman_id BIGINT;
    DECLARE v_transaction_id VARCHAR(50);
    DECLARE v_farmer_id VARCHAR(50);
    DECLARE v_farmer_name VARCHAR(150);
    DECLARE v_crop_name VARCHAR(100);
    DECLARE v_variety VARCHAR(100);
    DECLARE v_quality VARCHAR(100);
    DECLARE v_quantity DECIMAL(18,2);
    DECLARE v_unit VARCHAR(30);
    DECLARE v_rate DECIMAL(18,2);
    DECLARE v_purchase_date DATETIME;
    DECLARE v_storage_location VARCHAR(255);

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
          AND (LOWER(COALESCE(p.`status`, '')) IN ('confirmed', 'completed')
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
          AND LOWER(COALESCE(s.`status`, '')) IN ('confirmed', 'completed')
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
          AND (LOWER(COALESCE(fsp.`status`, '')) IN ('confirmed', 'completed')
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
       AND LOWER(COALESCE(NEW.`status`, '')) IN ('confirmed', 'completed')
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
       AND (LOWER(COALESCE(NEW.`status`, '')) IN ('confirmed', 'completed')
            OR LOWER(COALESCE(NEW.`otp_status`, '')) IN ('confirmed', 'verified'))
       AND NOT (
           LOWER(COALESCE(OLD.`status`, '')) IN ('confirmed', 'completed')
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
    IF (LOWER(COALESCE(NEW.`status`, '')) IN ('confirmed', 'completed')
        OR LOWER(COALESCE(NEW.`otp_status`, '')) IN ('confirmed', 'verified'))
       AND NOT (
           LOWER(COALESCE(OLD.`status`, '')) IN ('confirmed', 'completed')
           OR LOWER(COALESCE(OLD.`otp_status`, '')) IN ('confirmed', 'verified')
       ) THEN
        CALL `sp_MiddlemanRecordPurchaseStock`(
            NEW.`middleman_id`, NEW.`purchase_code`, NEW.`farmer_id`, NEW.`farmer_name`,
            NEW.`crop_name`, NEW.`variety`, NEW.`quality_grade`, NEW.`quantity`,
            NEW.`unit`, NEW.`rate`, NEW.`purchase_date`, NEW.`pickup_location`
        );
    END IF;
END$$

DROP TRIGGER IF EXISTS `trg_middleman_vendor_sales_inventory_bi`$$
CREATE TRIGGER `trg_middleman_vendor_sales_inventory_bi`
BEFORE INSERT ON `middleman_vendor_sales`
FOR EACH ROW
BEGIN
    IF LOWER(COALESCE(NEW.`status`, '')) <> 'draft' THEN
        IF NEW.`quantity` > (
            SELECT COALESCE(SUM(i.`available_quantity`), 0)
            FROM `middleman_inventory` i
            WHERE i.`middleman_id` = NEW.`middleman_id`
              AND LOWER(TRIM(i.`crop_name`)) = LOWER(TRIM(NEW.`crop_name`))
              AND LOWER(TRIM(COALESCE(NULLIF(i.`crop_variety`, ''), 'Standard'))) =
                  LOWER(TRIM(COALESCE(NULLIF(NEW.`variety`, ''), 'Standard')))
              AND LOWER(TRIM(REPLACE(i.`unit`, 's', ''))) =
                  LOWER(TRIM(REPLACE(COALESCE(NULLIF(NEW.`unit`, ''), 'Quintal'), 's', '')))
        ) THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Insufficient available stock for this vendor sale.';
        END IF;
    END IF;
END$$

DROP TRIGGER IF EXISTS `trg_middleman_sales_inventory_bi`$$
CREATE TRIGGER `trg_middleman_sales_inventory_bi`
BEFORE INSERT ON `middleman_sales`
FOR EACH ROW
BEGIN
    IF LOWER(COALESCE(NEW.`status`, '')) <> 'draft'
       AND LOWER(COALESCE(NEW.`buyer_type`, '')) = 'customer' THEN
        IF NEW.`quantity` > (
            SELECT COALESCE(SUM(i.`available_quantity`), 0)
            FROM `middleman_inventory` i
            WHERE i.`middleman_id` = NEW.`middleman_id`
              AND LOWER(TRIM(i.`crop_name`)) = LOWER(TRIM(NEW.`crop_name`))
              AND LOWER(TRIM(COALESCE(NULLIF(i.`crop_variety`, ''), 'Standard'))) =
                  LOWER(TRIM(COALESCE(NULLIF(NEW.`variety`, ''), 'Standard')))
              AND LOWER(TRIM(REPLACE(i.`unit`, 's', ''))) =
                  LOWER(TRIM(REPLACE(COALESCE(NULLIF(NEW.`unit`, ''), 'Quintal'), 's', '')))
        ) THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Insufficient available stock for this customer sale.';
        END IF;
    END IF;
END$$

DROP TRIGGER IF EXISTS `trg_middleman_vendor_sales_inventory_au`$$
CREATE TRIGGER `trg_middleman_vendor_sales_inventory_au`
AFTER UPDATE ON `middleman_vendor_sales`
FOR EACH ROW
BEGIN
    IF (LOWER(COALESCE(NEW.`status`, '')) IN ('confirmed', 'completed')
        OR LOWER(COALESCE(NEW.`otp_status`, '')) IN ('confirmed', 'verified'))
       AND NOT (
           LOWER(COALESCE(OLD.`status`, '')) IN ('confirmed', 'completed')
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
       AND (LOWER(COALESCE(NEW.`status`, '')) IN ('confirmed', 'completed')
            OR LOWER(COALESCE(NEW.`otp_status`, '')) IN ('confirmed', 'verified'))
       AND NOT (
           LOWER(COALESCE(OLD.`status`, '')) IN ('confirmed', 'completed')
           OR LOWER(COALESCE(OLD.`otp_status`, '')) IN ('confirmed', 'verified')
       ) THEN
        CALL `sp_MiddlemanConsumeInventoryForSale`(
            NEW.`middleman_id`, NEW.`sale_code`, 'CUSTOMER_SALE',
            NEW.`crop_name`, NEW.`variety`, NEW.`quantity`, NEW.`unit`
        );
    END IF;
END$$

DROP TRIGGER IF EXISTS `trg_vp_otp_middleman_inventory_au`$$
CREATE TRIGGER `trg_vp_otp_middleman_inventory_au`
AFTER UPDATE ON `vp_otp_confirmations`
FOR EACH ROW
BEGIN
    DECLARE v_middleman_id BIGINT;
    DECLARE v_transaction_id VARCHAR(50);
    DECLARE v_crop_name VARCHAR(100);
    DECLARE v_variety VARCHAR(100);
    DECLARE v_quantity DECIMAL(18,2);
    DECLARE v_unit VARCHAR(30);

    IF LOWER(COALESCE(NEW.`otp_status`, '')) IN ('confirmed', 'verified')
       AND LOWER(COALESCE(OLD.`otp_status`, '')) NOT IN ('confirmed', 'verified') THEN
        IF EXISTS (
            SELECT 1 FROM `middleman_vendor_sales`
            WHERE LOWER(`sale_id`) = LOWER(NEW.`transaction_code`)
        ) THEN
            SELECT `middleman_id`, `sale_id`, `crop_name`, `variety`, `quantity`, `unit`
            INTO v_middleman_id, v_transaction_id, v_crop_name, v_variety, v_quantity, v_unit
            FROM `middleman_vendor_sales`
            WHERE LOWER(`sale_id`) = LOWER(NEW.`transaction_code`)
            LIMIT 1;

            CALL `sp_MiddlemanConsumeInventoryForSale`(
                v_middleman_id, v_transaction_id, 'VENDOR_SALE',
                v_crop_name, v_variety, v_quantity, v_unit
            );
        ELSEIF EXISTS (
            SELECT 1 FROM `middleman_sales`
            WHERE LOWER(`sale_code`) = LOWER(NEW.`transaction_code`)
              AND LOWER(COALESCE(`buyer_type`, '')) = 'customer'
        ) THEN
            SELECT `middleman_id`, `sale_code`, `crop_name`, `variety`, `quantity`, `unit`
            INTO v_middleman_id, v_transaction_id, v_crop_name, v_variety, v_quantity, v_unit
            FROM `middleman_sales`
            WHERE LOWER(`sale_code`) = LOWER(NEW.`transaction_code`)
              AND LOWER(COALESCE(`buyer_type`, '')) = 'customer'
            LIMIT 1;

            CALL `sp_MiddlemanConsumeInventoryForSale`(
                v_middleman_id, v_transaction_id, 'CUSTOMER_SALE',
                v_crop_name, v_variety, v_quantity, v_unit
            );
        END IF;
    END IF;
END$$

DELIMITER ;
