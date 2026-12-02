-- =====================================================================================
-- Stored Procedures for Farmer Sell Products - Contact Search & Details
-- File: Backend/DatabaseScripts/FarmerContactsStoredProcedures.sql
-- =====================================================================================

DROP PROCEDURE IF EXISTS `sp_SearchFarmerContacts`;
DELIMITER $$
CREATE PROCEDURE `sp_SearchFarmerContacts`(
    IN p_category VARCHAR(50),
    IN p_prefix VARCHAR(50),
    IN p_limit INT
)
BEGIN
    DECLARE v_limit INT DEFAULT 10;
    DECLARE v_prefix_clean VARCHAR(50);
    DECLARE v_is_numeric INT DEFAULT 0;
    DECLARE v_search_id BIGINT DEFAULT 0;

    IF p_limit > 0 THEN
        SET v_limit = LEAST(p_limit, 50);
    END IF;

    SET v_prefix_clean = TRIM(COALESCE(p_prefix, ''));
    IF v_prefix_clean REGEXP '^[0-9]+$' THEN
        SET v_is_numeric = 1;
        SET v_search_id = CAST(v_prefix_clean AS UNSIGNED);
    END IF;

    -- 1. MIDDLEMAN
    IF LOWER(TRIM(COALESCE(p_category, ''))) = 'middleman' THEN
        SELECT 
            u.Id AS Id,
            COALESCE(NULLIF(mp.RegisteredBusinessName, ''), NULLIF(mp.OwnerName, ''), u.FullName) AS Name,
            'Middleman' AS Category,
            COALESCE(NULLIF(mp.Mobile, ''), u.Mobile) AS MobileNumber,
            COALESCE(NULLIF(mp.RegisteredBusinessName, ''), u.FullName) AS BusinessName
        FROM Users u
        LEFT JOIN MiddlemanProfiles mp ON mp.UserId = u.Id
        WHERE u.Role = 3 -- UserRole.Middleman
          AND u.IsActive = 1
          AND (
              v_prefix_clean = ''
              OR u.FullName LIKE CONCAT(v_prefix_clean, '%')
              OR (mp.OwnerName IS NOT NULL AND mp.OwnerName LIKE CONCAT(v_prefix_clean, '%'))
              OR (mp.RegisteredBusinessName IS NOT NULL AND mp.RegisteredBusinessName LIKE CONCAT(v_prefix_clean, '%'))
              OR (v_is_numeric = 1 AND (u.Id = v_search_id OR u.Mobile LIKE CONCAT(v_prefix_clean, '%') OR (mp.Mobile IS NOT NULL AND mp.Mobile LIKE CONCAT(v_prefix_clean, '%'))))
          )
        ORDER BY u.FullName ASC
        LIMIT v_limit;

    -- 2. VENDOR
    ELSEIF LOWER(TRIM(COALESCE(p_category, ''))) = 'vendor' THEN
        SELECT 
            u.Id AS Id,
            COALESCE(NULLIF(vp.BusinessName, ''), NULLIF(vp.OwnerName, ''), u.FullName) AS Name,
            'Vendor' AS Category,
            COALESCE(NULLIF(vp.Mobile, ''), u.Mobile) AS MobileNumber,
            COALESCE(NULLIF(vp.BusinessName, ''), u.FullName) AS BusinessName
        FROM Users u
        LEFT JOIN Vendors v ON v.UserId = u.Id
        LEFT JOIN VendorProfiles vp ON vp.VendorId = v.Id
        WHERE u.Role = 4 -- UserRole.Vendor
          AND u.IsActive = 1
          AND (
              v_prefix_clean = ''
              OR u.FullName LIKE CONCAT(v_prefix_clean, '%')
              OR (vp.OwnerName IS NOT NULL AND vp.OwnerName LIKE CONCAT(v_prefix_clean, '%'))
              OR (vp.BusinessName IS NOT NULL AND vp.BusinessName LIKE CONCAT(v_prefix_clean, '%'))
              OR (v_is_numeric = 1 AND (u.Id = v_search_id OR u.Mobile LIKE CONCAT(v_prefix_clean, '%') OR (vp.Mobile IS NOT NULL AND vp.Mobile LIKE CONCAT(v_prefix_clean, '%'))))
          )
        ORDER BY u.FullName ASC
        LIMIT v_limit;

    -- 3. CUSTOMER
    ELSEIF LOWER(TRIM(COALESCE(p_category, ''))) = 'customer' THEN
        SELECT 
            u.Id AS Id,
            u.FullName AS Name,
            'Customer' AS Category,
            u.Mobile AS MobileNumber,
            u.FullName AS BusinessName
        FROM Users u
        WHERE u.Role = 2 -- UserRole.Customer
          AND u.IsActive = 1
          AND (
              v_prefix_clean = ''
              OR u.FullName LIKE CONCAT(v_prefix_clean, '%')
              OR (v_is_numeric = 1 AND (u.Id = v_search_id OR u.Mobile LIKE CONCAT(v_prefix_clean, '%')))
          )
        ORDER BY u.FullName ASC
        LIMIT v_limit;

    ELSE
        SELECT 
            CAST(0 AS SIGNED) AS Id,
            '' AS Name,
            '' AS Category,
            '' AS MobileNumber,
            '' AS BusinessName
        WHERE 1 = 0;
    END IF;
END $$
DELIMITER ;


DROP PROCEDURE IF EXISTS `sp_GetFarmerContactDetails`;
DELIMITER $$
CREATE PROCEDURE `sp_GetFarmerContactDetails`(
    IN p_id BIGINT,
    IN p_category VARCHAR(50)
)
BEGIN
    DECLARE v_role INT DEFAULT NULL;
    DECLARE v_cat VARCHAR(50);

    SET v_cat = LOWER(TRIM(COALESCE(p_category, '')));

    -- Auto-detect category from Users table if not supplied
    IF v_cat = '' OR v_cat IS NULL THEN
        SELECT `Role` INTO v_role FROM Users WHERE Id = p_id LIMIT 1;
        IF v_role = 3 THEN
            SET v_cat = 'middleman';
        ELSEIF v_role = 4 THEN
            SET v_cat = 'vendor';
        ELSEIF v_role = 2 THEN
            SET v_cat = 'customer';
        END IF;
    END IF;

    -- 1. MIDDLEMAN DETAILS
    IF v_cat = 'middleman' THEN
        SELECT 
            u.Id AS Id,
            COALESCE(NULLIF(mp.RegisteredBusinessName, ''), NULLIF(mp.OwnerName, ''), u.FullName) AS Name,
            'Middleman' AS Category,
            COALESCE(NULLIF(mp.Mobile, ''), u.Mobile) AS MobileNumber,
            COALESCE(mp.Email, u.Email) AS Email,
            COALESCE(mp.RegisteredBusinessName, '') AS BusinessName,
            COALESCE(mp.VillageArea, mp.District, '') AS Village,
            COALESCE(mp.PremisesAddress, '') AS Address
        FROM Users u
        LEFT JOIN MiddlemanProfiles mp ON mp.UserId = u.Id
        WHERE (u.Id = p_id OR mp.Id = p_id)
          AND u.Role = 3
        LIMIT 1;

    -- 2. VENDOR DETAILS
    ELSEIF v_cat = 'vendor' THEN
        SELECT 
            u.Id AS Id,
            COALESCE(NULLIF(vp.BusinessName, ''), NULLIF(vp.OwnerName, ''), u.FullName) AS Name,
            'Vendor' AS Category,
            COALESCE(NULLIF(vp.Mobile, ''), u.Mobile) AS MobileNumber,
            COALESCE(vp.Email, u.Email) AS Email,
            COALESCE(NULLIF(vp.BusinessName, ''), u.FullName) AS BusinessName,
            COALESCE(vp.District, '') AS Village,
            COALESCE(vp.BusinessAddress, '') AS Address
        FROM Users u
        LEFT JOIN Vendors v ON v.UserId = u.Id
        LEFT JOIN VendorProfiles vp ON vp.VendorId = v.Id
        WHERE (u.Id = p_id OR v.Id = p_id OR vp.Id = p_id)
          AND u.Role = 4
        LIMIT 1;

    -- 3. CUSTOMER DETAILS
    ELSEIF v_cat = 'customer' THEN
        SELECT 
            u.Id AS Id,
            u.FullName AS Name,
            'Customer' AS Category,
            u.Mobile AS MobileNumber,
            u.Email AS Email,
            u.FullName AS BusinessName,
            '' AS Village,
            '' AS Address
        FROM Users u
        WHERE u.Id = p_id
          AND u.Role = 2
        LIMIT 1;

    ELSE
        SELECT 
            CAST(0 AS SIGNED) AS Id,
            '' AS Name,
            '' AS Category,
            '' AS MobileNumber,
            '' AS Email,
            '' AS BusinessName,
            '' AS Village,
            '' AS Address
        WHERE 1 = 0;
    END IF;
END $$
DELIMITER ;
