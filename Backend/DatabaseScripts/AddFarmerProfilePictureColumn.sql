-- Add ProfilePicture column to Farmers table (stores base64 data URL)
SET @col_exists = (
    SELECT COUNT(*)
    FROM INFORMATION_SCHEMA.COLUMNS
    WHERE TABLE_SCHEMA = DATABASE()
      AND TABLE_NAME = 'Farmers'
      AND COLUMN_NAME = 'ProfilePicture'
);

SET @sql = IF(
    @col_exists = 0,
    'ALTER TABLE `Farmers` ADD COLUMN `ProfilePicture` LONGTEXT NULL AFTER `AlternateMobile`;',
    'SELECT ''ProfilePicture column already exists'' AS Info;'
);

PREPARE stmt FROM @sql;
EXECUTE stmt;
DEALLOCATE PREPARE stmt;
