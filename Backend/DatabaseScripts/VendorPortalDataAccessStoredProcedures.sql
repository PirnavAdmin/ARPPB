-- ============================================================================
-- Vendor Portal Data Access Stored Procedures
-- Replaces inline SQL / direct EF queries in:
--   - VendorOrdersController (customer payment UTR & paid amount enrichment)
--   - VendorPurchasesController (farmer/middleman transport & tracking points)
--   - VendorPartnersService (farmer crops, middleman inventory, links & locations)
-- ============================================================================

DELIMITER $$

-- ----------------------------------------------------------------------------
-- 1. Customer payments for Vendor Orders (UTR & verified paid amounts)
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_vp_order_customer_payments_by_orders`$$
CREATE PROCEDURE `sp_vp_order_customer_payments_by_orders`(
    IN p_sale_ids TEXT,
    IN p_order_codes TEXT
)
BEGIN
    SELECT
        cp.`sale_id` AS `SaleId`,
        cp.`order_code` AS `OrderCode`,
        cp.`latest_transaction_reference` AS `LatestTransactionReference`,
        cp.`amount` AS `Amount`,
        cp.`payment_status` AS `PaymentStatus`
    FROM `customer_payments` cp
    WHERE cp.`seller_type` = 'Vendor'
      AND (
            (p_sale_ids IS NOT NULL AND p_sale_ids <> '' AND cp.`sale_id` IS NOT NULL AND FIND_IN_SET(CAST(cp.`sale_id` AS CHAR), p_sale_ids) > 0)
         OR (p_order_codes IS NOT NULL AND p_order_codes <> '' AND cp.`order_code` IS NOT NULL AND FIND_IN_SET(cp.`order_code`, p_order_codes) > 0)
      )
    ORDER BY cp.`updated_at` DESC, cp.`id` DESC;
END$$

-- ----------------------------------------------------------------------------
-- 2. Farmer purchase transport dispatch details for Vendor Purchases
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_vp_purchase_farmer_transport_get`$$
CREATE PROCEDURE `sp_vp_purchase_farmer_transport_get`(
    IN p_purchase_code VARCHAR(64),
    IN p_purchase_id BIGINT
)
BEGIN
    SELECT
        d.`id`,
        d.`order_id`,
        d.`order_code`,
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
        d.`dispatched_at`,
        d.`delivered_at`,
        d.`tracking_status`,
        d.`tracking_session_id`,
        d.`tracking_started_at`,
        d.`tracking_paused_at`,
        d.`tracking_stopped_at`,
        d.`last_latitude`,
        d.`last_longitude`,
        d.`last_location_at`
    FROM `farmer_middleman_order_dispatches` d
    WHERE (d.`order_code` IS NOT NULL AND p_purchase_code IS NOT NULL AND p_purchase_code <> '' AND d.`order_code` = p_purchase_code)
       OR d.`order_id` = p_purchase_id
    ORDER BY d.`id` DESC
    LIMIT 1;
END$$

-- ----------------------------------------------------------------------------
-- 3. Farmer purchase live GPS tracking points
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_vp_purchase_farmer_tracking_points_get`$$
CREATE PROCEDURE `sp_vp_purchase_farmer_tracking_points_get`(
    IN p_order_id BIGINT,
    IN p_session_id VARCHAR(64)
)
BEGIN
    SELECT
        `latitude`,
        `longitude`,
        `recorded_at`
    FROM `farmer_middleman_order_tracking_points`
    WHERE `order_id` = p_order_id
      AND `tracking_session_id` = p_session_id
    ORDER BY `recorded_at` ASC
    LIMIT 200;
END$$

-- ----------------------------------------------------------------------------
-- 4. Middleman-to-Vendor purchase live GPS tracking points
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_mv_order_tracking_points_get`$$
CREATE PROCEDURE `sp_mv_order_tracking_points_get`(
    IN p_purchase_id BIGINT,
    IN p_session_id VARCHAR(64)
)
BEGIN
    SELECT
        `latitude`,
        `longitude`,
        `recorded_at`
    FROM `middleman_vendor_order_tracking_points`
    WHERE `purchase_id` = p_purchase_id
      AND `tracking_session_id` = p_session_id
    ORDER BY `recorded_at` ASC
    LIMIT 200;
END$$

-- ----------------------------------------------------------------------------
-- 5. Active registered farmer crops for Vendor Partners enrichment
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_VendorPartners_GetActiveFarmerCrops`$$
CREATE PROCEDURE `sp_VendorPartners_GetActiveFarmerCrops`()
BEGIN
    SELECT
        fc.`id`,
        fc.`crop_name`,
        fc.`crop_variety`,
        fc.`quality_grade`,
        fc.`unit`,
        fc.`expected_selling_price`,
        COALESCE(NULLIF(TRIM(f.`FarmerCode`), ''), CONCAT('FAR-', YEAR(u.`CreatedAt`), '-', LPAD(u.`Id`, 4, '0'))) AS `FarmerCode`,
        COALESCE(NULLIF(TRIM(u.`Mobile`), ''), COALESCE(f.`Mobile`, '')) AS `Mobile`
    FROM `farmer_crops` fc
    INNER JOIN `Farmers` f ON f.`Id` = fc.`farmer_id`
    INNER JOIN `Users` u ON u.`Id` = f.`UserId` AND u.`Role` = 'Farmer'
    WHERE fc.`is_active` = 1
      AND NULLIF(TRIM(fc.`crop_name`), '') IS NOT NULL
    ORDER BY fc.`crop_name` ASC, fc.`id` DESC;
END$$

-- ----------------------------------------------------------------------------
-- 6. Available middleman inventory by user IDs (comma-separated)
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
    ORDER BY `crop_name` ASC, `id` ASC;
END$$

-- ----------------------------------------------------------------------------
-- 7. Vendor-to-Middleman links by vendor ID
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_VendorPartners_GetMiddlemanLinksByVendor`$$
CREATE PROCEDURE `sp_VendorPartners_GetMiddlemanLinksByVendor`(
    IN p_vendor_id BIGINT
)
BEGIN
    SELECT
        vml.`VendorMiddlemanId`,
        vml.`MiddlemanId`
    FROM `vendor_middleman_links` vml
    INNER JOIN `vendor_middlemen` vm ON vm.`Id` = vml.`VendorMiddlemanId`
    WHERE vm.`VendorId` = p_vendor_id;
END$$

-- ----------------------------------------------------------------------------
-- 8. Active Middleman portal users for ID resolution
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_VendorPartners_GetActiveMiddlemanPortalUsers`$$
CREATE PROCEDURE `sp_VendorPartners_GetActiveMiddlemanPortalUsers`()
BEGIN
    SELECT
        u.`Id`,
        COALESCE(NULLIF(TRIM(mp.`MiddlemanPortalId`), ''), CONCAT('MID-', YEAR(u.`CreatedAt`), '-', LPAD(u.`Id`, 4, '0'))) AS `PortalCode`,
        COALESCE(NULLIF(TRIM(u.`Mobile`), ''), COALESCE(mp.`Mobile`, '')) AS `Mobile`
    FROM `Users` u
    LEFT JOIN `MiddlemanProfiles` mp ON mp.`UserId` = u.`Id`
    WHERE u.`Role` IN ('Middleman', '2')
      AND u.`IsActive` = 1;
END$$

-- ----------------------------------------------------------------------------
-- 9. Middleman profile locations by user IDs (comma-separated)
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_VendorPartners_GetMiddlemanLocationsByUserIds`$$
CREATE PROCEDURE `sp_VendorPartners_GetMiddlemanLocationsByUserIds`(
    IN p_user_ids TEXT
)
BEGIN
    SELECT
        `UserId`,
        `PremisesAddress`,
        `VillageArea`,
        `Mandal`,
        `District`,
        `State`,
        `PinCode`,
        `Country`,
        `Latitude`,
        `Longitude`
    FROM `MiddlemanProfiles`
    WHERE p_user_ids IS NOT NULL
      AND p_user_ids <> ''
      AND FIND_IN_SET(CAST(`UserId` AS CHAR), p_user_ids) > 0;
END$$

DELIMITER ;

