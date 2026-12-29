-- ============================================================================
-- ARPPB: Customer Marketplace 25 KM Radius Product Visibility Stored Procedures
-- File:   Backend/DatabaseScripts/CustomerMarketplaceRadiusVisibility.sql
-- Target: MariaDB 12.3.4-MariaDB-log (compatible with MySQL 8.0+ / MariaDB 10.6+)
-- Date:   2026-12-29
--
-- PURPOSE:
--   Restricts Customer marketplace product visibility to active, eligible
--   listings from Farmers, Vendors, and Middlemen located within a configurable
--   maximum radius (default: 25 KM) of the authenticated customer's selected
--   (or default) delivery address using full-precision Haversine distance
--   (Earth radius = 6371 KM).
--
-- LOCATION SOURCES (reuses existing tables/columns — zero schema changes):
--   - Customer : customer_delivery_addresses (latitude, longitude, is_default)
--   - Vendor   : vendor_profiles             (latitude, longitude)
--   - Farmer   : Farmers                     (Latitude, Longitude)
--   - Middleman: MiddlemanProfiles           (Latitude, Longitude)
--
-- SAFETY & PRIVACY:
--   - Read-only SELECT procedures (zero INSERT/UPDATE/DELETE/ALTER).
--   - Zero DEFINER clauses (inherits executing admin user cleanly).
--   - Valid (0, 0) coordinates are ACCEPTED (only NULL or out-of-range excluded).
--   - Seller coordinates and calculated distance are NEVER returned.
--   - Haversine filter executes BEFORE search/category filters, sorting,
--     total COUNT(*), and LIMIT/OFFSET pagination.
--   - Explicit CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci for MariaDB
--     mixed uca1400_ai_ci / unicode_ci collation compatibility.
--   - Does NOT touch shared portal procedures, orders, or purchase history.
--
-- ROLLBACK (manual operator execution only):
--   DROP PROCEDURE IF EXISTS `sp_customer_marketplace_resolve_location`;
--   DROP PROCEDURE IF EXISTS `sp_customer_marketplace_categories_get`;
--   DROP PROCEDURE IF EXISTS `sp_customer_marketplace_products_get`;
--   DROP PROCEDURE IF EXISTS `sp_customer_marketplace_product_by_id_get`;
-- ============================================================================

DELIMITER $$

-- ----------------------------------------------------------------------------
-- 1. Resolve authenticated Customer's selected or default delivery address
--    Returns: address_id, latitude, longitude, status
--    status in ('OK', 'ADDRESS_NOT_FOUND', 'MISSING_COORDINATES')
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_customer_marketplace_resolve_location`$$
CREATE PROCEDURE `sp_customer_marketplace_resolve_location`(
    IN p_customer_user_id    BIGINT,
    IN p_delivery_address_id BIGINT
)
BEGIN
    DECLARE v_addr_id BIGINT DEFAULT NULL;
    DECLARE v_lat DECIMAL(10,7) DEFAULT NULL;
    DECLARE v_lng DECIMAL(10,7) DEFAULT NULL;

    IF p_delivery_address_id IS NOT NULL AND p_delivery_address_id > 0 THEN
        SELECT a.`id`, a.`latitude`, a.`longitude`
          INTO v_addr_id, v_lat, v_lng
          FROM `customer_delivery_addresses` a
         WHERE a.`user_id` = p_customer_user_id
           AND a.`id` = p_delivery_address_id
         LIMIT 1;
    ELSE
        SELECT a.`id`, a.`latitude`, a.`longitude`
          INTO v_addr_id, v_lat, v_lng
          FROM `customer_delivery_addresses` a
         WHERE a.`user_id` = p_customer_user_id
         ORDER BY a.`is_default` DESC, a.`id` DESC
         LIMIT 1;
    END IF;

    IF v_addr_id IS NULL THEN
        SELECT
            CAST(NULL AS SIGNED) AS `address_id`,
            CAST(NULL AS DECIMAL(10,7)) AS `latitude`,
            CAST(NULL AS DECIMAL(10,7)) AS `longitude`,
            'ADDRESS_NOT_FOUND' AS `status`;
    ELSEIF v_lat IS NULL OR v_lng IS NULL OR v_lat < -90.0 OR v_lat > 90.0 OR v_lng < -180.0 OR v_lng > 180.0 THEN
        SELECT
            v_addr_id AS `address_id`,
            CAST(NULL AS DECIMAL(10,7)) AS `latitude`,
            CAST(NULL AS DECIMAL(10,7)) AS `longitude`,
            'MISSING_COORDINATES' AS `status`;
    ELSE
        SELECT
            v_addr_id AS `address_id`,
            v_lat AS `latitude`,
            v_lng AS `longitude`,
            'OK' AS `status`;
    END IF;
END$$

-- ----------------------------------------------------------------------------
-- 2. Marketplace categories restricted to sellers within p_max_radius_km
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_customer_marketplace_categories_get`$$
CREATE PROCEDURE `sp_customer_marketplace_categories_get`(
    IN p_cust_lat      DOUBLE,
    IN p_cust_lng      DOUBLE,
    IN p_max_radius_km DOUBLE,
    IN p_today_date    DATE
)
BEGIN
    SELECT
        t.`category` AS `Category`,
        COUNT(*) AS `ProductCount`
    FROM (
        -- Vendor finished products
        SELECT
            CONVERT(p.`Category` USING utf8mb4) COLLATE utf8mb4_unicode_ci AS `category`
          FROM `vendor_finished_products` p
          INNER JOIN `Vendors` v ON p.`VendorId` = v.`Id`
          INNER JOIN `Users` u ON v.`UserId` = u.`Id`
          INNER JOIN `vendor_profiles` vp ON v.`Id` = vp.`vendor_id`
         WHERE LOWER(TRIM(COALESCE(u.`Role`, ''))) COLLATE utf8mb4_unicode_ci = 'vendor'
           AND u.`IsActive` = 1
           AND vp.`is_active` = 1
           AND LOWER(TRIM(COALESCE(p.`Status`, ''))) COLLATE utf8mb4_unicode_ci = 'active'
           AND p.`ExpiryDate` >= p_today_date
           AND p.`AvailableQuantity` > 0
           AND vp.`latitude` IS NOT NULL AND vp.`longitude` IS NOT NULL
           AND vp.`latitude` BETWEEN -90.0 AND 90.0
           AND vp.`longitude` BETWEEN -180.0 AND 180.0
           AND (6371.0 * 2.0 * ASIN(SQRT(LEAST(1.0,
                POW(SIN(RADIANS((CAST(vp.`latitude` AS DOUBLE) - p_cust_lat) / 2.0)), 2)
                + COS(RADIANS(p_cust_lat)) * COS(RADIANS(CAST(vp.`latitude` AS DOUBLE)))
                * POW(SIN(RADIANS((CAST(vp.`longitude` AS DOUBLE) - p_cust_lng) / 2.0)), 2)
           )))) <= p_max_radius_km

        UNION ALL

        -- Farmer crops
        SELECT
            CONVERT(fc.`crop_category` USING utf8mb4) COLLATE utf8mb4_unicode_ci AS `category`
          FROM `farmer_crops` fc
          INNER JOIN `Farmers` f ON fc.`farmer_id` = f.`Id`
          INNER JOIN `Users` u ON f.`UserId` = u.`Id`
         WHERE LOWER(TRIM(COALESCE(u.`Role`, ''))) COLLATE utf8mb4_unicode_ci = 'farmer'
           AND u.`IsActive` = 1
           AND fc.`is_active` = 1
           AND LOWER(TRIM(COALESCE(fc.`status`, ''))) COLLATE utf8mb4_unicode_ci IN ('ready to sell', 'low stock')
           AND LOWER(TRIM(fc.`crop_name`)) COLLATE utf8mb4_unicode_ci <> 'paddy'
           AND fc.`expected_selling_price` > 0
           AND fc.`available_quantity` > 0
           AND f.`Latitude` IS NOT NULL AND f.`Longitude` IS NOT NULL
           AND f.`Latitude` BETWEEN -90.0 AND 90.0
           AND f.`Longitude` BETWEEN -180.0 AND 180.0
           AND (6371.0 * 2.0 * ASIN(SQRT(LEAST(1.0,
                POW(SIN(RADIANS((CAST(f.`Latitude` AS DOUBLE) - p_cust_lat) / 2.0)), 2)
                + COS(RADIANS(p_cust_lat)) * COS(RADIANS(CAST(f.`Latitude` AS DOUBLE)))
                * POW(SIN(RADIANS((CAST(f.`Longitude` AS DOUBLE) - p_cust_lng) / 2.0)), 2)
           )))) <= p_max_radius_km

        UNION ALL

        -- Middleman inventory
        SELECT
            CONVERT('Agricultural Produce' USING utf8mb4) COLLATE utf8mb4_unicode_ci AS `category`
          FROM `middleman_inventory` mi
          INNER JOIN `Users` u ON mi.`middleman_id` = u.`Id`
          INNER JOIN `MiddlemanProfiles` mp ON u.`Id` = mp.`UserId`
         WHERE LOWER(TRIM(COALESCE(u.`Role`, ''))) COLLATE utf8mb4_unicode_ci = 'middleman'
           AND u.`IsActive` = 1
           AND mi.`available_quantity` > 0
           AND mi.`crop_name` IS NOT NULL AND TRIM(mi.`crop_name`) <> ''
           AND (mi.`average_cost` > 0 OR mi.`purchase_rate` > 0)
           AND mp.`Latitude` IS NOT NULL AND mp.`Longitude` IS NOT NULL
           AND mp.`Latitude` BETWEEN -90.0 AND 90.0
           AND mp.`Longitude` BETWEEN -180.0 AND 180.0
           AND (6371.0 * 2.0 * ASIN(SQRT(LEAST(1.0,
                POW(SIN(RADIANS((CAST(mp.`Latitude` AS DOUBLE) - p_cust_lat) / 2.0)), 2)
                + COS(RADIANS(p_cust_lat)) * COS(RADIANS(CAST(mp.`Latitude` AS DOUBLE)))
                * POW(SIN(RADIANS((CAST(mp.`Longitude` AS DOUBLE) - p_cust_lng) / 2.0)), 2)
           )))) <= p_max_radius_km
    ) t
    WHERE TRIM(COALESCE(t.`category`, '')) <> ''
    GROUP BY t.`category`
    ORDER BY t.`category` ASC;
END$$

-- ----------------------------------------------------------------------------
-- 3. Paginated marketplace product listing within p_max_radius_km
--    Applies Haversine radius filter BEFORE filters, sorting, COUNT(*), LIMIT.
--    Result Set 1: total_count
--    Result Set 2: paginated rows (NO seller lat/lng or distance exposed)
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_customer_marketplace_products_get`$$
CREATE PROCEDURE `sp_customer_marketplace_products_get`(
    IN p_cust_lat      DOUBLE,
    IN p_cust_lng      DOUBLE,
    IN p_max_radius_km DOUBLE,
    IN p_today_date    DATE,
    IN p_category      VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_search        VARCHAR(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_location      VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_district      VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_state         VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_vendor_id     BIGINT,
    IN p_min_price     DECIMAL(14,2),
    IN p_max_price     DECIMAL(14,2),
    IN p_stock_status  VARCHAR(30)  CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_in_stock_only TINYINT(1),
    IN p_sort_by       VARCHAR(30)  CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_page          INT,
    IN p_page_size     INT
)
BEGIN
    DECLARE v_cat VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULLIF(LOWER(TRIM(COALESCE(p_category, ''))), '');
    DECLARE v_search VARCHAR(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULLIF(LOWER(TRIM(COALESCE(p_search, ''))), '');
    DECLARE v_loc VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULLIF(LOWER(TRIM(COALESCE(p_location, ''))), '');
    DECLARE v_dist VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULLIF(LOWER(TRIM(COALESCE(p_district, ''))), '');
    DECLARE v_state VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULLIF(LOWER(TRIM(COALESCE(p_state, ''))), '');
    DECLARE v_stock VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULLIF(LOWER(TRIM(COALESCE(p_stock_status, ''))), '');
    DECLARE v_sort VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT COALESCE(NULLIF(LOWER(TRIM(COALESCE(p_sort_by, ''))), ''), 'recent');
    DECLARE v_page INT DEFAULT GREATEST(1, COALESCE(p_page, 1));
    DECLARE v_size INT DEFAULT LEAST(200, GREATEST(1, COALESCE(p_page_size, 12)));
    DECLARE v_offset INT DEFAULT 0;

    SET v_offset = (v_page - 1) * v_size;

    -- Result Set 1: Accurate total filtered count within radius
    SELECT COUNT(*) AS `total_count`
    FROM (
        SELECT
            p.`Id` AS `product_id`,
            CONVERT(p.`ProductCode` USING utf8mb4) COLLATE utf8mb4_unicode_ci AS `product_code`,
            CONVERT(p.`ProductName` USING utf8mb4) COLLATE utf8mb4_unicode_ci AS `product_name`,
            CONVERT(p.`Category` USING utf8mb4) COLLATE utf8mb4_unicode_ci AS `category`,
            CONVERT(p.`BrandName` USING utf8mb4) COLLATE utf8mb4_unicode_ci AS `brand_name`,
            p.`AvailableQuantity` AS `available_quantity`,
            p.`SellingPrice` AS `selling_price`,
            v.`Id` AS `vendor_id`,
            CONVERT(vp.`district` USING utf8mb4) COLLATE utf8mb4_unicode_ci AS `district`,
            CONVERT(vp.`state` USING utf8mb4) COLLATE utf8mb4_unicode_ci AS `state`
          FROM `vendor_finished_products` p
          INNER JOIN `Vendors` v ON p.`VendorId` = v.`Id`
          INNER JOIN `Users` u ON v.`UserId` = u.`Id`
          INNER JOIN `vendor_profiles` vp ON v.`Id` = vp.`vendor_id`
         WHERE LOWER(TRIM(COALESCE(u.`Role`, ''))) COLLATE utf8mb4_unicode_ci = 'vendor'
           AND u.`IsActive` = 1
           AND vp.`is_active` = 1
           AND LOWER(TRIM(COALESCE(p.`Status`, ''))) COLLATE utf8mb4_unicode_ci = 'active'
           AND p.`ExpiryDate` >= p_today_date
           AND vp.`latitude` IS NOT NULL AND vp.`longitude` IS NOT NULL
           AND vp.`latitude` BETWEEN -90.0 AND 90.0
           AND vp.`longitude` BETWEEN -180.0 AND 180.0
           AND (6371.0 * 2.0 * ASIN(SQRT(LEAST(1.0,
                POW(SIN(RADIANS((CAST(vp.`latitude` AS DOUBLE) - p_cust_lat) / 2.0)), 2)
                + COS(RADIANS(p_cust_lat)) * COS(RADIANS(CAST(vp.`latitude` AS DOUBLE)))
                * POW(SIN(RADIANS((CAST(vp.`longitude` AS DOUBLE) - p_cust_lng) / 2.0)), 2)
           )))) <= p_max_radius_km

        UNION ALL

        SELECT
            fc.`id` AS `product_id`,
            CONVERT(fc.`crop_code` USING utf8mb4) COLLATE utf8mb4_unicode_ci AS `product_code`,
            CONVERT(fc.`crop_name` USING utf8mb4) COLLATE utf8mb4_unicode_ci AS `product_name`,
            CONVERT(fc.`crop_category` USING utf8mb4) COLLATE utf8mb4_unicode_ci AS `category`,
            CONVERT(COALESCE(NULLIF(TRIM(f.`FarmName`), ''), u.`FullName`) USING utf8mb4) COLLATE utf8mb4_unicode_ci AS `brand_name`,
            fc.`available_quantity` AS `available_quantity`,
            fc.`expected_selling_price` AS `selling_price`,
            0 AS `vendor_id`,
            CONVERT(f.`District` USING utf8mb4) COLLATE utf8mb4_unicode_ci AS `district`,
            CONVERT(f.`State` USING utf8mb4) COLLATE utf8mb4_unicode_ci AS `state`
          FROM `farmer_crops` fc
          INNER JOIN `Farmers` f ON fc.`farmer_id` = f.`Id`
          INNER JOIN `Users` u ON f.`UserId` = u.`Id`
         WHERE LOWER(TRIM(COALESCE(u.`Role`, ''))) COLLATE utf8mb4_unicode_ci = 'farmer'
           AND u.`IsActive` = 1
           AND fc.`is_active` = 1
           AND LOWER(TRIM(COALESCE(fc.`status`, ''))) COLLATE utf8mb4_unicode_ci IN ('ready to sell', 'low stock')
           AND LOWER(TRIM(fc.`crop_name`)) COLLATE utf8mb4_unicode_ci <> 'paddy'
           AND fc.`expected_selling_price` > 0
           AND f.`Latitude` IS NOT NULL AND f.`Longitude` IS NOT NULL
           AND f.`Latitude` BETWEEN -90.0 AND 90.0
           AND f.`Longitude` BETWEEN -180.0 AND 180.0
           AND (6371.0 * 2.0 * ASIN(SQRT(LEAST(1.0,
                POW(SIN(RADIANS((CAST(f.`Latitude` AS DOUBLE) - p_cust_lat) / 2.0)), 2)
                + COS(RADIANS(p_cust_lat)) * COS(RADIANS(CAST(f.`Latitude` AS DOUBLE)))
                * POW(SIN(RADIANS((CAST(f.`Longitude` AS DOUBLE) - p_cust_lng) / 2.0)), 2)
           )))) <= p_max_radius_km

        UNION ALL

        SELECT
            mi.`id` AS `product_id`,
            CONVERT(mi.`stock_code` USING utf8mb4) COLLATE utf8mb4_unicode_ci AS `product_code`,
            CONVERT(mi.`crop_name` USING utf8mb4) COLLATE utf8mb4_unicode_ci AS `product_name`,
            CONVERT('Agricultural Produce' USING utf8mb4) COLLATE utf8mb4_unicode_ci AS `category`,
            CONVERT(COALESCE(NULLIF(TRIM(mp.`RegisteredBusinessName`), ''), u.`FullName`) USING utf8mb4) COLLATE utf8mb4_unicode_ci AS `brand_name`,
            mi.`available_quantity` AS `available_quantity`,
            IF(mi.`average_cost` > 0, mi.`average_cost`, mi.`purchase_rate`) AS `selling_price`,
            0 AS `vendor_id`,
            CONVERT(COALESCE(mp.`District`, mp.`VillageArea`) USING utf8mb4) COLLATE utf8mb4_unicode_ci AS `district`,
            CONVERT(mp.`State` USING utf8mb4) COLLATE utf8mb4_unicode_ci AS `state`
          FROM `middleman_inventory` mi
          INNER JOIN `Users` u ON mi.`middleman_id` = u.`Id`
          INNER JOIN `MiddlemanProfiles` mp ON u.`Id` = mp.`UserId`
         WHERE LOWER(TRIM(COALESCE(u.`Role`, ''))) COLLATE utf8mb4_unicode_ci = 'middleman'
           AND u.`IsActive` = 1
           AND mi.`available_quantity` > 0
           AND mi.`crop_name` IS NOT NULL AND TRIM(mi.`crop_name`) <> ''
           AND (mi.`average_cost` > 0 OR mi.`purchase_rate` > 0)
           AND mp.`Latitude` IS NOT NULL AND mp.`Longitude` IS NOT NULL
           AND mp.`Latitude` BETWEEN -90.0 AND 90.0
           AND mp.`Longitude` BETWEEN -180.0 AND 180.0
           AND (6371.0 * 2.0 * ASIN(SQRT(LEAST(1.0,
                POW(SIN(RADIANS((CAST(mp.`Latitude` AS DOUBLE) - p_cust_lat) / 2.0)), 2)
                + COS(RADIANS(p_cust_lat)) * COS(RADIANS(CAST(mp.`Latitude` AS DOUBLE)))
                * POW(SIN(RADIANS((CAST(mp.`Longitude` AS DOUBLE) - p_cust_lng) / 2.0)), 2)
           )))) <= p_max_radius_km
    ) c
    WHERE (
            (v_stock = 'in_stock' AND c.`available_quantity` > 20)
            OR (v_stock = 'low_stock' AND c.`available_quantity` > 0 AND c.`available_quantity` <= 20)
            OR (v_stock = 'out_of_stock' AND c.`available_quantity` <= 0)
            OR (v_stock = 'all')
            OR (v_stock IS NULL AND (COALESCE(p_in_stock_only, 1) = 0 OR c.`available_quantity` > 0))
          )
      AND (v_cat IS NULL OR LOWER(c.`category`) = v_cat)
      AND (v_search IS NULL
           OR LOWER(c.`product_name`) LIKE CONCAT('%', v_search, '%')
           OR LOWER(c.`brand_name`) LIKE CONCAT('%', v_search, '%')
           OR LOWER(c.`product_code`) LIKE CONCAT('%', v_search, '%')
           OR LOWER(c.`category`) LIKE CONCAT('%', v_search, '%')
           OR LOWER(COALESCE(c.`district`, '')) LIKE CONCAT('%', v_search, '%')
           OR LOWER(COALESCE(c.`state`, '')) LIKE CONCAT('%', v_search, '%'))
      AND (v_loc IS NULL
           OR LOWER(COALESCE(c.`district`, '')) LIKE CONCAT('%', v_loc, '%')
           OR LOWER(COALESCE(c.`state`, '')) LIKE CONCAT('%', v_loc, '%'))
      AND (v_dist IS NULL OR LOWER(COALESCE(c.`district`, '')) = v_dist)
      AND (v_state IS NULL OR LOWER(COALESCE(c.`state`, '')) = v_state)
      AND (p_vendor_id IS NULL OR p_vendor_id <= 0 OR c.`vendor_id` = p_vendor_id)
      AND (p_min_price IS NULL OR c.`selling_price` >= p_min_price)
      AND (p_max_price IS NULL OR c.`selling_price` <= p_max_price);

    -- Result Set 2: Paginated eligible rows (NO seller latitude/longitude or distance)
    SELECT
        c.`product_id`,
        c.`product_code`,
        c.`product_name`,
        c.`category`,
        c.`available_quantity`,
        c.`sold_quantity`,
        c.`unit`,
        c.`selling_price`,
        c.`status`,
        c.`image_url`,
        c.`vendor_id`,
        c.`seller_type`,
        c.`farmer_crop_id`,
        c.`middleman_inventory_id`,
        c.`middleman_user_id`,
        c.`seller_name`,
        c.`premises_address`,
        c.`village_area`,
        c.`mandal`,
        c.`district`,
        c.`state`,
        c.`pin_code`,
        c.`country`,
        c.`created_at`,
        c.`updated_at`
    FROM (
        SELECT
            p.`Id` AS `product_id`,
            CONVERT(p.`ProductCode` USING utf8mb4) COLLATE utf8mb4_unicode_ci AS `product_code`,
            CONVERT(p.`ProductName` USING utf8mb4) COLLATE utf8mb4_unicode_ci AS `product_name`,
            CONVERT(p.`Category` USING utf8mb4) COLLATE utf8mb4_unicode_ci AS `category`,
            CONVERT(p.`BrandName` USING utf8mb4) COLLATE utf8mb4_unicode_ci AS `brand_name`,
            p.`AvailableQuantity` AS `available_quantity`,
            p.`SoldQuantity` AS `sold_quantity`,
            CONVERT(p.`Unit` USING utf8mb4) COLLATE utf8mb4_unicode_ci AS `unit`,
            p.`SellingPrice` AS `selling_price`,
            CONVERT(p.`Status` USING utf8mb4) COLLATE utf8mb4_unicode_ci AS `status`,
            CONVERT(p.`ImageUrl` USING utf8mb4) COLLATE utf8mb4_unicode_ci AS `image_url`,
            v.`Id` AS `vendor_id`,
            CONVERT('Vendor' USING utf8mb4) COLLATE utf8mb4_unicode_ci AS `seller_type`,
            CAST(NULL AS SIGNED) AS `farmer_crop_id`,
            CAST(NULL AS SIGNED) AS `middleman_inventory_id`,
            CAST(NULL AS SIGNED) AS `middleman_user_id`,
            CONVERT(COALESCE(NULLIF(TRIM(vp.`business_name`), ''), u.`FullName`) USING utf8mb4) COLLATE utf8mb4_unicode_ci AS `seller_name`,
            CAST(NULL AS CHAR(500)) COLLATE utf8mb4_unicode_ci AS `premises_address`,
            CAST(NULL AS CHAR(100)) COLLATE utf8mb4_unicode_ci AS `village_area`,
            CAST(NULL AS CHAR(100)) COLLATE utf8mb4_unicode_ci AS `mandal`,
            CONVERT(vp.`district` USING utf8mb4) COLLATE utf8mb4_unicode_ci AS `district`,
            CONVERT(vp.`state` USING utf8mb4) COLLATE utf8mb4_unicode_ci AS `state`,
            CAST(NULL AS CHAR(20)) COLLATE utf8mb4_unicode_ci AS `pin_code`,
            CAST(NULL AS CHAR(100)) COLLATE utf8mb4_unicode_ci AS `country`,
            p.`CreatedAt` AS `created_at`,
            p.`UpdatedAt` AS `updated_at`
          FROM `vendor_finished_products` p
          INNER JOIN `Vendors` v ON p.`VendorId` = v.`Id`
          INNER JOIN `Users` u ON v.`UserId` = u.`Id`
          INNER JOIN `vendor_profiles` vp ON v.`Id` = vp.`vendor_id`
         WHERE LOWER(TRIM(COALESCE(u.`Role`, ''))) COLLATE utf8mb4_unicode_ci = 'vendor'
           AND u.`IsActive` = 1
           AND vp.`is_active` = 1
           AND LOWER(TRIM(COALESCE(p.`Status`, ''))) COLLATE utf8mb4_unicode_ci = 'active'
           AND p.`ExpiryDate` >= p_today_date
           AND vp.`latitude` IS NOT NULL AND vp.`longitude` IS NOT NULL
           AND vp.`latitude` BETWEEN -90.0 AND 90.0
           AND vp.`longitude` BETWEEN -180.0 AND 180.0
           AND (6371.0 * 2.0 * ASIN(SQRT(LEAST(1.0,
                POW(SIN(RADIANS((CAST(vp.`latitude` AS DOUBLE) - p_cust_lat) / 2.0)), 2)
                + COS(RADIANS(p_cust_lat)) * COS(RADIANS(CAST(vp.`latitude` AS DOUBLE)))
                * POW(SIN(RADIANS((CAST(vp.`longitude` AS DOUBLE) - p_cust_lng) / 2.0)), 2)
           )))) <= p_max_radius_km

        UNION ALL

        SELECT
            fc.`id` AS `product_id`,
            CONVERT(fc.`crop_code` USING utf8mb4) COLLATE utf8mb4_unicode_ci AS `product_code`,
            CONVERT(fc.`crop_name` USING utf8mb4) COLLATE utf8mb4_unicode_ci AS `product_name`,
            CONVERT(fc.`crop_category` USING utf8mb4) COLLATE utf8mb4_unicode_ci AS `category`,
            CONVERT(COALESCE(NULLIF(TRIM(f.`FarmName`), ''), u.`FullName`) USING utf8mb4) COLLATE utf8mb4_unicode_ci AS `brand_name`,
            fc.`available_quantity` AS `available_quantity`,
            fc.`sold_quantity` AS `sold_quantity`,
            CONVERT(fc.`unit` USING utf8mb4) COLLATE utf8mb4_unicode_ci AS `unit`,
            fc.`expected_selling_price` AS `selling_price`,
            CONVERT(fc.`status` USING utf8mb4) COLLATE utf8mb4_unicode_ci AS `status`,
            CAST(NULL AS CHAR(500)) COLLATE utf8mb4_unicode_ci AS `image_url`,
            0 AS `vendor_id`,
            CONVERT('Farmer' USING utf8mb4) COLLATE utf8mb4_unicode_ci AS `seller_type`,
            fc.`id` AS `farmer_crop_id`,
            CAST(NULL AS SIGNED) AS `middleman_inventory_id`,
            CAST(NULL AS SIGNED) AS `middleman_user_id`,
            CONVERT(COALESCE(NULLIF(TRIM(f.`FarmName`), ''), u.`FullName`) USING utf8mb4) COLLATE utf8mb4_unicode_ci AS `seller_name`,
            CAST(NULL AS CHAR(500)) COLLATE utf8mb4_unicode_ci AS `premises_address`,
            CAST(NULL AS CHAR(100)) COLLATE utf8mb4_unicode_ci AS `village_area`,
            CAST(NULL AS CHAR(100)) COLLATE utf8mb4_unicode_ci AS `mandal`,
            CONVERT(f.`District` USING utf8mb4) COLLATE utf8mb4_unicode_ci AS `district`,
            CONVERT(f.`State` USING utf8mb4) COLLATE utf8mb4_unicode_ci AS `state`,
            CAST(NULL AS CHAR(20)) COLLATE utf8mb4_unicode_ci AS `pin_code`,
            CAST(NULL AS CHAR(100)) COLLATE utf8mb4_unicode_ci AS `country`,
            fc.`created_at` AS `created_at`,
            fc.`updated_at` AS `updated_at`
          FROM `farmer_crops` fc
          INNER JOIN `Farmers` f ON fc.`farmer_id` = f.`Id`
          INNER JOIN `Users` u ON f.`UserId` = u.`Id`
         WHERE LOWER(TRIM(COALESCE(u.`Role`, ''))) COLLATE utf8mb4_unicode_ci = 'farmer'
           AND u.`IsActive` = 1
           AND fc.`is_active` = 1
           AND LOWER(TRIM(COALESCE(fc.`status`, ''))) COLLATE utf8mb4_unicode_ci IN ('ready to sell', 'low stock')
           AND LOWER(TRIM(fc.`crop_name`)) COLLATE utf8mb4_unicode_ci <> 'paddy'
           AND fc.`expected_selling_price` > 0
           AND f.`Latitude` IS NOT NULL AND f.`Longitude` IS NOT NULL
           AND f.`Latitude` BETWEEN -90.0 AND 90.0
           AND f.`Longitude` BETWEEN -180.0 AND 180.0
           AND (6371.0 * 2.0 * ASIN(SQRT(LEAST(1.0,
                POW(SIN(RADIANS((CAST(f.`Latitude` AS DOUBLE) - p_cust_lat) / 2.0)), 2)
                + COS(RADIANS(p_cust_lat)) * COS(RADIANS(CAST(f.`Latitude` AS DOUBLE)))
                * POW(SIN(RADIANS((CAST(f.`Longitude` AS DOUBLE) - p_cust_lng) / 2.0)), 2)
           )))) <= p_max_radius_km

        UNION ALL

        SELECT
            mi.`id` AS `product_id`,
            CONVERT(mi.`stock_code` USING utf8mb4) COLLATE utf8mb4_unicode_ci AS `product_code`,
            CONVERT(mi.`crop_name` USING utf8mb4) COLLATE utf8mb4_unicode_ci AS `product_name`,
            CONVERT('Agricultural Produce' USING utf8mb4) COLLATE utf8mb4_unicode_ci AS `category`,
            CONVERT(COALESCE(NULLIF(TRIM(mp.`RegisteredBusinessName`), ''), u.`FullName`) USING utf8mb4) COLLATE utf8mb4_unicode_ci AS `brand_name`,
            mi.`available_quantity` AS `available_quantity`,
            mi.`sold_quantity` AS `sold_quantity`,
            CONVERT(mi.`unit` USING utf8mb4) COLLATE utf8mb4_unicode_ci AS `unit`,
            IF(mi.`average_cost` > 0, mi.`average_cost`, mi.`purchase_rate`) AS `selling_price`,
            CONVERT(mi.`status` USING utf8mb4) COLLATE utf8mb4_unicode_ci AS `status`,
            CAST(NULL AS CHAR(500)) COLLATE utf8mb4_unicode_ci AS `image_url`,
            0 AS `vendor_id`,
            CONVERT('Middleman' USING utf8mb4) COLLATE utf8mb4_unicode_ci AS `seller_type`,
            CAST(NULL AS SIGNED) AS `farmer_crop_id`,
            mi.`id` AS `middleman_inventory_id`,
            u.`Id` AS `middleman_user_id`,
            CONVERT(COALESCE(NULLIF(TRIM(mp.`RegisteredBusinessName`), ''), u.`FullName`) USING utf8mb4) COLLATE utf8mb4_unicode_ci AS `seller_name`,
            CONVERT(mp.`PremisesAddress` USING utf8mb4) COLLATE utf8mb4_unicode_ci AS `premises_address`,
            CONVERT(mp.`VillageArea` USING utf8mb4) COLLATE utf8mb4_unicode_ci AS `village_area`,
            CONVERT(mp.`Mandal` USING utf8mb4) COLLATE utf8mb4_unicode_ci AS `mandal`,
            CONVERT(COALESCE(mp.`District`, mp.`VillageArea`) USING utf8mb4) COLLATE utf8mb4_unicode_ci AS `district`,
            CONVERT(mp.`State` USING utf8mb4) COLLATE utf8mb4_unicode_ci AS `state`,
            CONVERT(mp.`PinCode` USING utf8mb4) COLLATE utf8mb4_unicode_ci AS `pin_code`,
            CONVERT(mp.`Country` USING utf8mb4) COLLATE utf8mb4_unicode_ci AS `country`,
            mi.`created_at` AS `created_at`,
            mi.`updated_at` AS `updated_at`
          FROM `middleman_inventory` mi
          INNER JOIN `Users` u ON mi.`middleman_id` = u.`Id`
          INNER JOIN `MiddlemanProfiles` mp ON u.`Id` = mp.`UserId`
         WHERE LOWER(TRIM(COALESCE(u.`Role`, ''))) COLLATE utf8mb4_unicode_ci = 'middleman'
           AND u.`IsActive` = 1
           AND mi.`available_quantity` > 0
           AND mi.`crop_name` IS NOT NULL AND TRIM(mi.`crop_name`) <> ''
           AND (mi.`average_cost` > 0 OR mi.`purchase_rate` > 0)
           AND mp.`Latitude` IS NOT NULL AND mp.`Longitude` IS NOT NULL
           AND mp.`Latitude` BETWEEN -90.0 AND 90.0
           AND mp.`Longitude` BETWEEN -180.0 AND 180.0
           AND (6371.0 * 2.0 * ASIN(SQRT(LEAST(1.0,
                POW(SIN(RADIANS((CAST(mp.`Latitude` AS DOUBLE) - p_cust_lat) / 2.0)), 2)
                + COS(RADIANS(p_cust_lat)) * COS(RADIANS(CAST(mp.`Latitude` AS DOUBLE)))
                * POW(SIN(RADIANS((CAST(mp.`Longitude` AS DOUBLE) - p_cust_lng) / 2.0)), 2)
           )))) <= p_max_radius_km
    ) c
    WHERE (
            (v_stock = 'in_stock' AND c.`available_quantity` > 20)
            OR (v_stock = 'low_stock' AND c.`available_quantity` > 0 AND c.`available_quantity` <= 20)
            OR (v_stock = 'out_of_stock' AND c.`available_quantity` <= 0)
            OR (v_stock = 'all')
            OR (v_stock IS NULL AND (COALESCE(p_in_stock_only, 1) = 0 OR c.`available_quantity` > 0))
          )
      AND (v_cat IS NULL OR LOWER(c.`category`) = v_cat)
      AND (v_search IS NULL
           OR LOWER(c.`product_name`) LIKE CONCAT('%', v_search, '%')
           OR LOWER(c.`brand_name`) LIKE CONCAT('%', v_search, '%')
           OR LOWER(c.`product_code`) LIKE CONCAT('%', v_search, '%')
           OR LOWER(c.`category`) LIKE CONCAT('%', v_search, '%')
           OR LOWER(COALESCE(c.`district`, '')) LIKE CONCAT('%', v_search, '%')
           OR LOWER(COALESCE(c.`state`, '')) LIKE CONCAT('%', v_search, '%'))
      AND (v_loc IS NULL
           OR LOWER(COALESCE(c.`district`, '')) LIKE CONCAT('%', v_loc, '%')
           OR LOWER(COALESCE(c.`state`, '')) LIKE CONCAT('%', v_loc, '%'))
      AND (v_dist IS NULL OR LOWER(COALESCE(c.`district`, '')) = v_dist)
      AND (v_state IS NULL OR LOWER(COALESCE(c.`state`, '')) = v_state)
      AND (p_vendor_id IS NULL OR p_vendor_id <= 0 OR c.`vendor_id` = p_vendor_id)
      AND (p_min_price IS NULL OR c.`selling_price` >= p_min_price)
      AND (p_max_price IS NULL OR c.`selling_price` <= p_max_price)
    ORDER BY
        CASE WHEN v_sort = 'popular' THEN c.`sold_quantity` END DESC,
        CASE WHEN v_sort = 'popular' THEN c.`available_quantity` END DESC,
        CASE WHEN v_sort = 'price_asc' THEN c.`selling_price` END ASC,
        CASE WHEN v_sort = 'price_desc' THEN c.`selling_price` END DESC,
        c.`created_at` DESC,
        c.`product_id` DESC
    LIMIT v_size OFFSET v_offset;
END$$

-- ----------------------------------------------------------------------------
-- 4. Single marketplace product details restricted to p_max_radius_km
--    Returns 0 rows if missing, ineligible, seller coords missing, or > radius.
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_customer_marketplace_product_by_id_get`$$
CREATE PROCEDURE `sp_customer_marketplace_product_by_id_get`(
    IN p_product_id    BIGINT,
    IN p_cust_lat      DOUBLE,
    IN p_cust_lng      DOUBLE,
    IN p_max_radius_km DOUBLE,
    IN p_today_date    DATE
)
BEGIN
    SELECT
        c.`product_id`,
        c.`product_code`,
        c.`product_name`,
        c.`category`,
        c.`available_quantity`,
        c.`sold_quantity`,
        c.`unit`,
        c.`selling_price`,
        c.`status`,
        c.`image_url`,
        c.`vendor_id`,
        c.`seller_type`,
        c.`farmer_crop_id`,
        c.`middleman_inventory_id`,
        c.`middleman_user_id`,
        c.`seller_name`,
        c.`premises_address`,
        c.`village_area`,
        c.`mandal`,
        c.`district`,
        c.`state`,
        c.`pin_code`,
        c.`country`,
        c.`created_at`,
        c.`updated_at`
    FROM (
        SELECT
            p.`Id` AS `product_id`,
            CONVERT(p.`ProductCode` USING utf8mb4) COLLATE utf8mb4_unicode_ci AS `product_code`,
            CONVERT(p.`ProductName` USING utf8mb4) COLLATE utf8mb4_unicode_ci AS `product_name`,
            CONVERT(p.`Category` USING utf8mb4) COLLATE utf8mb4_unicode_ci AS `category`,
            p.`AvailableQuantity` AS `available_quantity`,
            p.`SoldQuantity` AS `sold_quantity`,
            CONVERT(p.`Unit` USING utf8mb4) COLLATE utf8mb4_unicode_ci AS `unit`,
            p.`SellingPrice` AS `selling_price`,
            CONVERT(p.`Status` USING utf8mb4) COLLATE utf8mb4_unicode_ci AS `status`,
            CONVERT(p.`ImageUrl` USING utf8mb4) COLLATE utf8mb4_unicode_ci AS `image_url`,
            v.`Id` AS `vendor_id`,
            CONVERT('Vendor' USING utf8mb4) COLLATE utf8mb4_unicode_ci AS `seller_type`,
            CAST(NULL AS SIGNED) AS `farmer_crop_id`,
            CAST(NULL AS SIGNED) AS `middleman_inventory_id`,
            CAST(NULL AS SIGNED) AS `middleman_user_id`,
            CONVERT(COALESCE(NULLIF(TRIM(vp.`business_name`), ''), u.`FullName`) USING utf8mb4) COLLATE utf8mb4_unicode_ci AS `seller_name`,
            CAST(NULL AS CHAR(500)) COLLATE utf8mb4_unicode_ci AS `premises_address`,
            CAST(NULL AS CHAR(100)) COLLATE utf8mb4_unicode_ci AS `village_area`,
            CAST(NULL AS CHAR(100)) COLLATE utf8mb4_unicode_ci AS `mandal`,
            CONVERT(vp.`district` USING utf8mb4) COLLATE utf8mb4_unicode_ci AS `district`,
            CONVERT(vp.`state` USING utf8mb4) COLLATE utf8mb4_unicode_ci AS `state`,
            CAST(NULL AS CHAR(20)) COLLATE utf8mb4_unicode_ci AS `pin_code`,
            CAST(NULL AS CHAR(100)) COLLATE utf8mb4_unicode_ci AS `country`,
            p.`CreatedAt` AS `created_at`,
            p.`UpdatedAt` AS `updated_at`
          FROM `vendor_finished_products` p
          INNER JOIN `Vendors` v ON p.`VendorId` = v.`Id`
          INNER JOIN `Users` u ON v.`UserId` = u.`Id`
          INNER JOIN `vendor_profiles` vp ON v.`Id` = vp.`vendor_id`
         WHERE p.`Id` = p_product_id
           AND LOWER(TRIM(COALESCE(u.`Role`, ''))) COLLATE utf8mb4_unicode_ci = 'vendor'
           AND u.`IsActive` = 1
           AND vp.`is_active` = 1
           AND LOWER(TRIM(COALESCE(p.`Status`, ''))) COLLATE utf8mb4_unicode_ci = 'active'
           AND p.`ExpiryDate` >= p_today_date
           AND vp.`latitude` IS NOT NULL AND vp.`longitude` IS NOT NULL
           AND vp.`latitude` BETWEEN -90.0 AND 90.0
           AND vp.`longitude` BETWEEN -180.0 AND 180.0
           AND (6371.0 * 2.0 * ASIN(SQRT(LEAST(1.0,
                POW(SIN(RADIANS((CAST(vp.`latitude` AS DOUBLE) - p_cust_lat) / 2.0)), 2)
                + COS(RADIANS(p_cust_lat)) * COS(RADIANS(CAST(vp.`latitude` AS DOUBLE)))
                * POW(SIN(RADIANS((CAST(vp.`longitude` AS DOUBLE) - p_cust_lng) / 2.0)), 2)
           )))) <= p_max_radius_km

        UNION ALL

        SELECT
            fc.`id` AS `product_id`,
            CONVERT(fc.`crop_code` USING utf8mb4) COLLATE utf8mb4_unicode_ci AS `product_code`,
            CONVERT(fc.`crop_name` USING utf8mb4) COLLATE utf8mb4_unicode_ci AS `product_name`,
            CONVERT(fc.`crop_category` USING utf8mb4) COLLATE utf8mb4_unicode_ci AS `category`,
            fc.`available_quantity` AS `available_quantity`,
            fc.`sold_quantity` AS `sold_quantity`,
            CONVERT(fc.`unit` USING utf8mb4) COLLATE utf8mb4_unicode_ci AS `unit`,
            fc.`expected_selling_price` AS `selling_price`,
            CONVERT(fc.`status` USING utf8mb4) COLLATE utf8mb4_unicode_ci AS `status`,
            CAST(NULL AS CHAR(500)) COLLATE utf8mb4_unicode_ci AS `image_url`,
            0 AS `vendor_id`,
            CONVERT('Farmer' USING utf8mb4) COLLATE utf8mb4_unicode_ci AS `seller_type`,
            fc.`id` AS `farmer_crop_id`,
            CAST(NULL AS SIGNED) AS `middleman_inventory_id`,
            CAST(NULL AS SIGNED) AS `middleman_user_id`,
            CONVERT(COALESCE(NULLIF(TRIM(f.`FarmName`), ''), u.`FullName`) USING utf8mb4) COLLATE utf8mb4_unicode_ci AS `seller_name`,
            CAST(NULL AS CHAR(500)) COLLATE utf8mb4_unicode_ci AS `premises_address`,
            CAST(NULL AS CHAR(100)) COLLATE utf8mb4_unicode_ci AS `village_area`,
            CAST(NULL AS CHAR(100)) COLLATE utf8mb4_unicode_ci AS `mandal`,
            CONVERT(f.`District` USING utf8mb4) COLLATE utf8mb4_unicode_ci AS `district`,
            CONVERT(f.`State` USING utf8mb4) COLLATE utf8mb4_unicode_ci AS `state`,
            CAST(NULL AS CHAR(20)) COLLATE utf8mb4_unicode_ci AS `pin_code`,
            CAST(NULL AS CHAR(100)) COLLATE utf8mb4_unicode_ci AS `country`,
            fc.`created_at` AS `created_at`,
            fc.`updated_at` AS `updated_at`
          FROM `farmer_crops` fc
          INNER JOIN `Farmers` f ON fc.`farmer_id` = f.`Id`
          INNER JOIN `Users` u ON f.`UserId` = u.`Id`
         WHERE fc.`id` = p_product_id
           AND LOWER(TRIM(COALESCE(u.`Role`, ''))) COLLATE utf8mb4_unicode_ci = 'farmer'
           AND u.`IsActive` = 1
           AND fc.`is_active` = 1
           AND LOWER(TRIM(COALESCE(fc.`status`, ''))) COLLATE utf8mb4_unicode_ci IN ('ready to sell', 'low stock')
           AND LOWER(TRIM(fc.`crop_name`)) COLLATE utf8mb4_unicode_ci <> 'paddy'
           AND fc.`expected_selling_price` > 0
           AND f.`Latitude` IS NOT NULL AND f.`Longitude` IS NOT NULL
           AND f.`Latitude` BETWEEN -90.0 AND 90.0
           AND f.`Longitude` BETWEEN -180.0 AND 180.0
           AND (6371.0 * 2.0 * ASIN(SQRT(LEAST(1.0,
                POW(SIN(RADIANS((CAST(f.`Latitude` AS DOUBLE) - p_cust_lat) / 2.0)), 2)
                + COS(RADIANS(p_cust_lat)) * COS(RADIANS(CAST(f.`Latitude` AS DOUBLE)))
                * POW(SIN(RADIANS((CAST(f.`Longitude` AS DOUBLE) - p_cust_lng) / 2.0)), 2)
           )))) <= p_max_radius_km

        UNION ALL

        SELECT
            mi.`id` AS `product_id`,
            CONVERT(mi.`stock_code` USING utf8mb4) COLLATE utf8mb4_unicode_ci AS `product_code`,
            CONVERT(mi.`crop_name` USING utf8mb4) COLLATE utf8mb4_unicode_ci AS `product_name`,
            CONVERT('Agricultural Produce' USING utf8mb4) COLLATE utf8mb4_unicode_ci AS `category`,
            mi.`available_quantity` AS `available_quantity`,
            mi.`sold_quantity` AS `sold_quantity`,
            CONVERT(mi.`unit` USING utf8mb4) COLLATE utf8mb4_unicode_ci AS `unit`,
            IF(mi.`average_cost` > 0, mi.`average_cost`, mi.`purchase_rate`) AS `selling_price`,
            CONVERT(mi.`status` USING utf8mb4) COLLATE utf8mb4_unicode_ci AS `status`,
            CAST(NULL AS CHAR(500)) COLLATE utf8mb4_unicode_ci AS `image_url`,
            0 AS `vendor_id`,
            CONVERT('Middleman' USING utf8mb4) COLLATE utf8mb4_unicode_ci AS `seller_type`,
            CAST(NULL AS SIGNED) AS `farmer_crop_id`,
            mi.`id` AS `middleman_inventory_id`,
            u.`Id` AS `middleman_user_id`,
            CONVERT(COALESCE(NULLIF(TRIM(mp.`RegisteredBusinessName`), ''), u.`FullName`) USING utf8mb4) COLLATE utf8mb4_unicode_ci AS `seller_name`,
            CONVERT(mp.`PremisesAddress` USING utf8mb4) COLLATE utf8mb4_unicode_ci AS `premises_address`,
            CONVERT(mp.`VillageArea` USING utf8mb4) COLLATE utf8mb4_unicode_ci AS `village_area`,
            CONVERT(mp.`Mandal` USING utf8mb4) COLLATE utf8mb4_unicode_ci AS `mandal`,
            CONVERT(COALESCE(mp.`District`, mp.`VillageArea`) USING utf8mb4) COLLATE utf8mb4_unicode_ci AS `district`,
            CONVERT(mp.`State` USING utf8mb4) COLLATE utf8mb4_unicode_ci AS `state`,
            CONVERT(mp.`PinCode` USING utf8mb4) COLLATE utf8mb4_unicode_ci AS `pin_code`,
            CONVERT(mp.`Country` USING utf8mb4) COLLATE utf8mb4_unicode_ci AS `country`,
            mi.`created_at` AS `created_at`,
            mi.`updated_at` AS `updated_at`
          FROM `middleman_inventory` mi
          INNER JOIN `Users` u ON mi.`middleman_id` = u.`Id`
          INNER JOIN `MiddlemanProfiles` mp ON u.`Id` = mp.`UserId`
         WHERE mi.`id` = p_product_id
           AND LOWER(TRIM(COALESCE(u.`Role`, ''))) COLLATE utf8mb4_unicode_ci = 'middleman'
           AND u.`IsActive` = 1
           AND mi.`available_quantity` > 0
           AND mi.`crop_name` IS NOT NULL AND TRIM(mi.`crop_name`) <> ''
           AND (mi.`average_cost` > 0 OR mi.`purchase_rate` > 0)
           AND mp.`Latitude` IS NOT NULL AND mp.`Longitude` IS NOT NULL
           AND mp.`Latitude` BETWEEN -90.0 AND 90.0
           AND mp.`Longitude` BETWEEN -180.0 AND 180.0
           AND (6371.0 * 2.0 * ASIN(SQRT(LEAST(1.0,
                POW(SIN(RADIANS((CAST(mp.`Latitude` AS DOUBLE) - p_cust_lat) / 2.0)), 2)
                + COS(RADIANS(p_cust_lat)) * COS(RADIANS(CAST(mp.`Latitude` AS DOUBLE)))
                * POW(SIN(RADIANS((CAST(mp.`Longitude` AS DOUBLE) - p_cust_lng) / 2.0)), 2)
           )))) <= p_max_radius_km
    ) c
    LIMIT 1;
END$$

DELIMITER ;
