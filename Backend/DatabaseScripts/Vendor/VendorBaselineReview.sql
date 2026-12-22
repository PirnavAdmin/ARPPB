CREATE TABLE IF NOT EXISTS `__VendorMigrationsHistory` (
    `MigrationId` varchar(150) CHARACTER SET utf8mb4 NOT NULL,
    `ProductVersion` varchar(32) CHARACTER SET utf8mb4 NOT NULL,
    CONSTRAINT `PK___VendorMigrationsHistory` PRIMARY KEY (`MigrationId`)
) CHARACTER SET=utf8mb4;

START TRANSACTION;

INSERT INTO `__VendorMigrationsHistory` (`MigrationId`, `ProductVersion`)
VALUES ('20261222092959_VendorBaseline', '8.0.11');

COMMIT;

