-- ======================================================================================
-- ARPPB - Farmer Notifications & Operational Alerts Module (Schema Only)
-- Script: FarmerNotificationsSetup.sql
-- Table: farmer_notifications
-- Note: Zero hardcoded seed data; backend operates strictly on real database rows.
-- ======================================================================================

CREATE TABLE IF NOT EXISTS `farmer_notifications` (
    `id` BIGINT NOT NULL AUTO_INCREMENT,
    `notification_code` VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL,
    `farmer_id` BIGINT NOT NULL,
    `title` VARCHAR(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL,
    `detail` TEXT CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL,
    `category` VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL DEFAULT 'general',
    `type` VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL DEFAULT 'info',
    `target_page` VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NULL,
    `target_id` VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NULL,
    `is_read` TINYINT(1) NOT NULL DEFAULT 0,
    `read_at` DATETIME NULL,
    `is_active` TINYINT(1) NOT NULL DEFAULT 1,
    `created_at` DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    `updated_at` DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
    PRIMARY KEY (`id`),
    UNIQUE KEY `ux_farmer_notifications_code` (`notification_code`),
    KEY `ix_farmer_notifications_farmer` (`farmer_id`),
    KEY `ix_farmer_notifications_farmer_read` (`farmer_id`, `is_read`, `is_active`),
    KEY `ix_farmer_notifications_category` (`category`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;
