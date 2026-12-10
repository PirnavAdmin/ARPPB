-- ============================================================================
-- ARPPB - Add Latitude & Longitude Columns to Farmer, Vendor & Middleman Profiles
-- Additive, idempotent deployment script.
-- ============================================================================

DELIMITER $$
DROP PROCEDURE IF EXISTS `sp_EnsureProfileCoordinatesColumns`$$
CREATE PROCEDURE `sp_EnsureProfileCoordinatesColumns`()
BEGIN
    -- 1. Farmers
    IF EXISTS (SELECT 1 FROM information_schema.TABLES WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'Farmers') THEN
        IF NOT EXISTS (SELECT 1 FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'Farmers' AND COLUMN_NAME = 'Latitude') THEN
            ALTER TABLE `Farmers` ADD COLUMN `Latitude` DECIMAL(10,7) NULL;
        END IF;
        IF NOT EXISTS (SELECT 1 FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'Farmers' AND COLUMN_NAME = 'Longitude') THEN
            ALTER TABLE `Farmers` ADD COLUMN `Longitude` DECIMAL(10,7) NULL;
        END IF;
    END IF;

    -- 2. VendorProfiles / vendor_profiles
    IF EXISTS (SELECT 1 FROM information_schema.TABLES WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'VendorProfiles') THEN
        IF NOT EXISTS (SELECT 1 FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'VendorProfiles' AND COLUMN_NAME = 'Latitude') THEN
            ALTER TABLE `VendorProfiles` ADD COLUMN `Latitude` DECIMAL(10,7) NULL;
        END IF;
        IF NOT EXISTS (SELECT 1 FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'VendorProfiles' AND COLUMN_NAME = 'Longitude') THEN
            ALTER TABLE `VendorProfiles` ADD COLUMN `Longitude` DECIMAL(10,7) NULL;
        END IF;
    END IF;
    IF EXISTS (SELECT 1 FROM information_schema.TABLES WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'vendor_profiles') THEN
        IF NOT EXISTS (SELECT 1 FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'vendor_profiles' AND COLUMN_NAME = 'Latitude') THEN
            ALTER TABLE `vendor_profiles` ADD COLUMN `Latitude` DECIMAL(10,7) NULL;
        END IF;
        IF NOT EXISTS (SELECT 1 FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'vendor_profiles' AND COLUMN_NAME = 'Longitude') THEN
            ALTER TABLE `vendor_profiles` ADD COLUMN `Longitude` DECIMAL(10,7) NULL;
        END IF;
    END IF;

    -- 3. MiddlemanProfiles / middleman_profiles
    IF EXISTS (SELECT 1 FROM information_schema.TABLES WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'MiddlemanProfiles') THEN
        IF NOT EXISTS (SELECT 1 FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'MiddlemanProfiles' AND COLUMN_NAME = 'Latitude') THEN
            ALTER TABLE `MiddlemanProfiles` ADD COLUMN `Latitude` DECIMAL(10,7) NULL;
        END IF;
        IF NOT EXISTS (SELECT 1 FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'MiddlemanProfiles' AND COLUMN_NAME = 'Longitude') THEN
            ALTER TABLE `MiddlemanProfiles` ADD COLUMN `Longitude` DECIMAL(10,7) NULL;
        END IF;
    END IF;
    IF EXISTS (SELECT 1 FROM information_schema.TABLES WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'middleman_profiles') THEN
        IF NOT EXISTS (SELECT 1 FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'middleman_profiles' AND COLUMN_NAME = 'Latitude') THEN
            ALTER TABLE `middleman_profiles` ADD COLUMN `Latitude` DECIMAL(10,7) NULL;
        END IF;
        IF NOT EXISTS (SELECT 1 FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'middleman_profiles' AND COLUMN_NAME = 'Longitude') THEN
            ALTER TABLE `middleman_profiles` ADD COLUMN `Longitude` DECIMAL(10,7) NULL;
        END IF;
    END IF;
END$$
CALL `sp_EnsureProfileCoordinatesColumns`()$$
DROP PROCEDURE IF EXISTS `sp_EnsureProfileCoordinatesColumns`$$
DELIMITER ;
