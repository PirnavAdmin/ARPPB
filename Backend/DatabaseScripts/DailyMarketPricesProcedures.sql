-- ====================================================================================
-- Daily Market Prices Stored Procedures
-- Operates on the 'daily_market_prices' table for real-time market rate tracking.
-- Zero assumptions or artificial math: uses 100% genuine daily records.
-- ====================================================================================

CREATE TABLE IF NOT EXISTS `daily_market_prices` (
    `id` BIGINT AUTO_INCREMENT PRIMARY KEY,
    `state` VARCHAR(100) NOT NULL,
    `district` VARCHAR(100) NOT NULL,
    `market` VARCHAR(150) NOT NULL,
    `crop` VARCHAR(150) NOT NULL,
    `variety` VARCHAR(100) DEFAULT 'Standard',
    `grade` VARCHAR(50) DEFAULT 'FAQ',
    `modal_price` DECIMAL(10,2) NOT NULL,
    `min_price` DECIMAL(10,2) NOT NULL,
    `max_price` DECIMAL(10,2) NOT NULL,
    `arrival_date` DATE NOT NULL,
    `created_at` TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    UNIQUE KEY `uq_market_crop_date` (`market`, `crop`, `variety`, `arrival_date`),
    INDEX `idx_market_crop` (`market`, `crop`, `arrival_date`),
    INDEX `idx_arrival_date` (`arrival_date`),
    INDEX `idx_state_arrival` (`state`, `arrival_date`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE INDEX IF NOT EXISTS `idx_arrival_date` ON `daily_market_prices` (`arrival_date`);
CREATE INDEX IF NOT EXISTS `idx_state_arrival` ON `daily_market_prices` (`state`, `arrival_date`);

-- ------------------------------------------------------------------------------------
-- Procedure 1: Upsert Daily Market Price
-- Inserts or updates live commodity rates per market, crop, variety, and date.
-- ------------------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_UpsertDailyMarketPrice`;
DELIMITER $$
CREATE PROCEDURE `sp_UpsertDailyMarketPrice`(
    IN p_state VARCHAR(100),
    IN p_district VARCHAR(100),
    IN p_market VARCHAR(150),
    IN p_crop VARCHAR(150),
    IN p_variety VARCHAR(100),
    IN p_grade VARCHAR(50),
    IN p_modal_price DECIMAL(10,2),
    IN p_min_price DECIMAL(10,2),
    IN p_max_price DECIMAL(10,2),
    IN p_arrival_date DATE
)
BEGIN
    INSERT INTO `daily_market_prices` (
        `state`, `district`, `market`, `crop`, `variety`, `grade`,
        `modal_price`, `min_price`, `max_price`, `arrival_date`
    )
    VALUES (
        TRIM(p_state), TRIM(p_district), TRIM(p_market), TRIM(p_crop),
        COALESCE(NULLIF(TRIM(p_variety), ''), 'Standard'),
        COALESCE(NULLIF(TRIM(p_grade), ''), 'FAQ'),
        p_modal_price, p_min_price, p_max_price, p_arrival_date
    )
    ON DUPLICATE KEY UPDATE
        `modal_price` = VALUES(`modal_price`),
        `min_price` = VALUES(`min_price`),
        `max_price` = VALUES(`max_price`),
        `state` = VALUES(`state`),
        `district` = VALUES(`district`),
        `grade` = VALUES(`grade`);
END$$
DELIMITER ;

-- ------------------------------------------------------------------------------------
-- Procedure 1B: Bulk Upsert Daily Market Prices (JSON Batch via JSON_TABLE)
-- Efficiently inserts or updates hundreds of daily records in a single stored procedure call.
-- ------------------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_BulkUpsertDailyMarketPrices`;
DELIMITER $$
CREATE PROCEDURE `sp_BulkUpsertDailyMarketPrices`(
    IN p_records_json LONGTEXT
)
BEGIN
    INSERT INTO `daily_market_prices` (
        `state`, `district`, `market`, `crop`, `variety`, `grade`,
        `modal_price`, `min_price`, `max_price`, `arrival_date`
    )
    SELECT
        TRIM(jt.`state`),
        TRIM(jt.`district`),
        TRIM(jt.`market`),
        TRIM(jt.`crop`),
        COALESCE(NULLIF(TRIM(jt.`variety`), ''), 'Standard'),
        COALESCE(NULLIF(TRIM(jt.`grade`), ''), 'FAQ'),
        jt.`modal_price`,
        jt.`min_price`,
        jt.`max_price`,
        jt.`arrival_date`
    FROM JSON_TABLE(
        p_records_json,
        '$[*]' COLUMNS (
            `state` VARCHAR(100) PATH '$.state',
            `district` VARCHAR(100) PATH '$.district',
            `market` VARCHAR(150) PATH '$.market',
            `crop` VARCHAR(150) PATH '$.crop',
            `variety` VARCHAR(100) PATH '$.variety',
            `grade` VARCHAR(50) PATH '$.grade',
            `modal_price` DECIMAL(10,2) PATH '$.modalPrice',
            `min_price` DECIMAL(10,2) PATH '$.minPrice',
            `max_price` DECIMAL(10,2) PATH '$.maxPrice',
            `arrival_date` DATE PATH '$.arrivalDate'
        )
    ) AS jt
    WHERE jt.`market` IS NOT NULL AND TRIM(jt.`market`) <> ''
      AND jt.`crop` IS NOT NULL AND TRIM(jt.`crop`) <> ''
      AND jt.`arrival_date` IS NOT NULL
    ON DUPLICATE KEY UPDATE
        `modal_price` = VALUES(`modal_price`),
        `min_price` = VALUES(`min_price`),
        `max_price` = VALUES(`max_price`),
        `state` = VALUES(`state`),
        `district` = VALUES(`district`),
        `grade` = VALUES(`grade`);
END$$
DELIMITER ;

-- ------------------------------------------------------------------------------------
-- Procedure 2: Get Daily Market Prices with Real Day-over-Day Price Change
-- Returns latest recorded prices per crop and market, joining the preceding trading
-- day's real price to compute true Change and Trend without any multipliers.
-- ------------------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_GetDailyMarketPrices`;
DELIMITER $$
CREATE PROCEDURE `sp_GetDailyMarketPrices`(
    IN p_state VARCHAR(100),
    IN p_category VARCHAR(150),
    IN p_search VARCHAR(150),
    IN p_page INT,
    IN p_limit INT
)
BEGIN
    DECLARE v_offset INT;
    DECLARE v_limit INT;
    DECLARE v_state VARCHAR(100);
    DECLARE v_category VARCHAR(150);
    DECLARE v_search VARCHAR(150);

    SET v_limit = IF(p_limit IS NULL OR p_limit <= 0, 50, LEAST(p_limit, 100));
    SET v_offset = (IF(p_page IS NULL OR p_page <= 0, 1, p_page) - 1) * v_limit;
    SET v_state = IF(p_state IS NULL OR p_state = '' OR p_state = 'All', NULL, TRIM(p_state));
    SET v_category = IF(p_category IS NULL OR p_category = '' OR p_category = 'All', NULL, TRIM(p_category));
    SET v_search = IF(p_search IS NULL OR p_search = '', NULL, CONCAT('%', TRIM(p_search), '%'));

    SELECT 
        curr.id,
        curr.crop,
        curr.variety,
        curr.grade,
        curr.market,
        curr.district,
        curr.state,
        CONCAT(curr.market, ', ', curr.district) AS location,
        curr.modal_price AS todayPrice,
        COALESCE(prev.modal_price, curr.modal_price) AS prevPrice,
        (curr.modal_price - COALESCE(prev.modal_price, curr.modal_price)) AS changeAmount,
        CASE 
            WHEN (curr.modal_price - COALESCE(prev.modal_price, curr.modal_price)) > 0 THEN 
                CONCAT('+₹', FORMAT(curr.modal_price - COALESCE(prev.modal_price, curr.modal_price), 0))
            WHEN (curr.modal_price - COALESCE(prev.modal_price, curr.modal_price)) < 0 THEN 
                CONCAT('-₹', FORMAT(ABS(curr.modal_price - COALESCE(prev.modal_price, curr.modal_price)), 0))
            ELSE '₹0'
        END AS `change`,
        CASE 
            WHEN (curr.modal_price - COALESCE(prev.modal_price, curr.modal_price)) > 0 THEN 'up'
            WHEN (curr.modal_price - COALESCE(prev.modal_price, curr.modal_price)) < 0 THEN 'down'
            ELSE 'stable'
        END AS trend,
        CASE 
            WHEN (curr.modal_price - COALESCE(prev.modal_price, curr.modal_price)) > 0 THEN 
                CONCAT('Up (+₹', FORMAT(curr.modal_price - COALESCE(prev.modal_price, curr.modal_price), 0), ')')
            WHEN (curr.modal_price - COALESCE(prev.modal_price, curr.modal_price)) < 0 THEN 
                CONCAT('Down (-₹', FORMAT(ABS(curr.modal_price - COALESCE(prev.modal_price, curr.modal_price)), 0), ')')
            ELSE 'Stable (₹0)'
        END AS trendLabel,
        CASE 
            WHEN (curr.modal_price - COALESCE(prev.modal_price, curr.modal_price)) > 0 THEN 
                CONCAT('Increased by ₹', FORMAT(curr.modal_price - COALESCE(prev.modal_price, curr.modal_price), 0))
            WHEN (curr.modal_price - COALESCE(prev.modal_price, curr.modal_price)) < 0 THEN 
                CONCAT('Decreased by ₹', FORMAT(ABS(curr.modal_price - COALESCE(prev.modal_price, curr.modal_price)), 0))
            ELSE 'No Change'
        END AS trendText,
        ((curr.modal_price - COALESCE(prev.modal_price, curr.modal_price)) > 0) AS isUp,
        CASE
            WHEN prev.modal_price IS NOT NULL AND prev.modal_price > 0 THEN
                ROUND(((curr.modal_price - prev.modal_price) / prev.modal_price) * 100, 2)
            ELSE 0
        END AS changePercentage,
        CASE
            WHEN prev.modal_price IS NOT NULL AND prev.modal_price > 0 AND (curr.modal_price - prev.modal_price) > 0 THEN
                CONCAT('+', FORMAT(((curr.modal_price - prev.modal_price) / prev.modal_price) * 100, 2), '%')
            WHEN prev.modal_price IS NOT NULL AND prev.modal_price > 0 AND (curr.modal_price - prev.modal_price) < 0 THEN
                CONCAT(FORMAT(((curr.modal_price - prev.modal_price) / prev.modal_price) * 100, 2), '%')
            ELSE '0%'
        END AS changePercentageFormatted,
        curr.min_price AS minPrice,
        curr.max_price AS maxPrice,
        ROUND((curr.min_price + curr.max_price) / 2, 2) AS avgPrice,
        'qtl' AS unit,
        DATE_FORMAT(curr.arrival_date, '%d/%m/%Y') AS lastUpdated,
        curr.arrival_date AS arrivalDate,
        COUNT(*) OVER() AS totalCount
    FROM (
        -- Select the latest recorded date per market, crop, variety
        SELECT p.*
        FROM `daily_market_prices` p
        INNER JOIN (
            SELECT market, crop, variety, MAX(arrival_date) AS max_date
            FROM `daily_market_prices`
            GROUP BY market, crop, variety
        ) latest ON p.market = latest.market 
                 AND p.crop = latest.crop 
                 AND p.variety = latest.variety 
                 AND p.arrival_date = latest.max_date
    ) curr
    LEFT JOIN `daily_market_prices` prev ON prev.market = curr.market 
                                        AND prev.crop = curr.crop 
                                        AND prev.variety = curr.variety 
                                        AND prev.arrival_date = (
                                            SELECT MAX(p2.arrival_date)
                                            FROM `daily_market_prices` p2
                                            WHERE p2.market = curr.market 
                                              AND p2.crop = curr.crop 
                                              AND p2.variety = curr.variety 
                                              AND p2.arrival_date < curr.arrival_date
                                        )
    WHERE (v_state IS NULL OR curr.state LIKE CONCAT('%', v_state, '%'))
      AND (v_category IS NULL OR curr.crop LIKE CONCAT('%', v_category, '%'))
      AND (v_search IS NULL OR (
          curr.crop LIKE v_search OR 
          curr.market LIKE v_search OR 
          curr.district LIKE v_search OR 
          curr.variety LIKE v_search
      ))
    ORDER BY curr.arrival_date DESC, curr.crop ASC, curr.market ASC
    LIMIT v_limit OFFSET v_offset;
END$$
DELIMITER ;

-- ------------------------------------------------------------------------------------
-- Procedure 3: Get Market Price History Chart (Up to 5 Actual Recorded Trading Days)
-- Returns genuine historical records ordered chronologically.
-- ------------------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_GetMarketPriceHistoryChart`;
DELIMITER $$
CREATE PROCEDURE `sp_GetMarketPriceHistoryChart`(
    IN p_market VARCHAR(150),
    IN p_crop VARCHAR(150),
    IN p_variety VARCHAR(100)
)
BEGIN
    SELECT 
        recent.id,
        recent.crop,
        recent.variety,
        recent.grade,
        recent.market,
        recent.district,
        recent.state,
        CONCAT(recent.market, ', ', recent.district) AS location,
        recent.modal_price AS rate,
        recent.min_price AS minPrice,
        recent.max_price AS maxPrice,
        recent.arrival_date AS arrivalDate,
        DATE_FORMAT(recent.arrival_date, '%d %b') AS formattedDate
    FROM (
        SELECT *
        FROM `daily_market_prices`
        WHERE (p_market IS NULL OR p_market = '' OR `market` = TRIM(p_market))
          AND (p_crop IS NULL OR p_crop = '' OR `crop` = TRIM(p_crop) OR `crop` LIKE CONCAT('%', TRIM(p_crop), '%'))
          AND (p_variety IS NULL OR p_variety = '' OR `variety` = TRIM(p_variety))
        ORDER BY `arrival_date` DESC
        LIMIT 5
    ) recent
    ORDER BY recent.arrival_date ASC;
END$$
DELIMITER ;

-- ------------------------------------------------------------------------------------
-- Procedure 4: Get Market Price States with Live Mandi Counts
-- ------------------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_GetMarketPriceStates`;
DELIMITER $$
CREATE PROCEDURE `sp_GetMarketPriceStates`()
BEGIN
    SELECT 
        `state` AS stateName,
        COUNT(DISTINCT `market`) AS mandiCount,
        COUNT(*) AS totalRecords
    FROM `daily_market_prices`
    GROUP BY `state`
    ORDER BY mandiCount DESC, stateName ASC;
END$$
DELIMITER ;

-- ------------------------------------------------------------------------------------
-- Procedure 5: Get Market Price Commodities for a State
-- ------------------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_GetMarketPriceCommodities`;
DELIMITER $$
CREATE PROCEDURE `sp_GetMarketPriceCommodities`(
    IN p_state VARCHAR(100)
)
BEGIN
    SELECT DISTINCT `crop` AS cropName
    FROM `daily_market_prices`
    WHERE (p_state IS NULL OR p_state = '' OR p_state = 'All' OR `state` LIKE CONCAT('%', TRIM(p_state), '%'))
    ORDER BY `crop` ASC;
END$$
DELIMITER ;

-- ------------------------------------------------------------------------------------
-- Procedure 6: Get Latest Synced Arrival Date & Total Records
-- Used to verify whether today's live market rates have already been stored.
-- ------------------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_GetMarketPriceLatestDate`;
DELIMITER $$
CREATE PROCEDURE `sp_GetMarketPriceLatestDate`()
BEGIN
    DECLARE v_latest_date DATE DEFAULT NULL;

    SELECT MAX(`arrival_date`) INTO v_latest_date
    FROM `daily_market_prices`;

    SELECT
        v_latest_date AS latestArrivalDate,
        COUNT(*) AS totalRecords,
        COALESCE(SUM(CASE WHEN `arrival_date` = v_latest_date THEN 1 ELSE 0 END), 0) AS latestDateRecords
    FROM `daily_market_prices`;
END$$
DELIMITER ;

-- ------------------------------------------------------------------------------------
-- Procedure 7: Auto-Delete Records Older Than Latest N Trading Days (Default: 5)
-- Retains the most recent p_keep_days distinct arrival_date values so holidays/festivals
-- never wipe out active market data.
-- ------------------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_CleanupOldDailyMarketPrices`;
DELIMITER $$
CREATE PROCEDURE `sp_CleanupOldDailyMarketPrices`(
    IN p_keep_days INT
)
BEGIN
    DECLARE v_keep INT DEFAULT 5;
    DECLARE v_distinct_count INT DEFAULT 0;
    DECLARE v_cutoff_date DATE DEFAULT NULL;

    SET v_keep = IF(p_keep_days IS NULL OR p_keep_days <= 0, 5, p_keep_days);

    SELECT COUNT(DISTINCT `arrival_date`) INTO v_distinct_count
    FROM `daily_market_prices`;

    IF v_distinct_count > v_keep THEN
        SELECT MIN(recent_dates.`arrival_date`) INTO v_cutoff_date
        FROM (
            SELECT DISTINCT `arrival_date`
            FROM `daily_market_prices`
            ORDER BY `arrival_date` DESC
            LIMIT v_keep
        ) AS recent_dates;

        IF v_cutoff_date IS NOT NULL THEN
            DELETE FROM `daily_market_prices`
            WHERE `arrival_date` < v_cutoff_date;

            SELECT ROW_COUNT() AS deletedCount;
        ELSE
            SELECT 0 AS deletedCount;
        END IF;
    ELSE
        SELECT 0 AS deletedCount;
    END IF;
END$$
DELIMITER ;

-- ------------------------------------------------------------------------------------
-- Procedure 8: Get Single Market Price Item by Numeric ID or Crop/Market Code
-- Joins the preceding trading day to include genuine day-over-day change and trend.
-- ------------------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_GetMarketPriceById`;
DELIMITER $$
CREATE PROCEDURE `sp_GetMarketPriceById`(
    IN p_id_or_code VARCHAR(150)
)
BEGIN
    DECLARE v_key VARCHAR(150);
    SET v_key = NULLIF(TRIM(p_id_or_code), '');

    SELECT 
        curr.id,
        curr.crop,
        curr.variety,
        curr.grade,
        curr.market,
        curr.district,
        curr.state,
        CONCAT(curr.market, ', ', curr.district) AS location,
        curr.modal_price AS todayPrice,
        COALESCE(prev.modal_price, curr.modal_price) AS prevPrice,
        (curr.modal_price - COALESCE(prev.modal_price, curr.modal_price)) AS changeAmount,
        CASE 
            WHEN (curr.modal_price - COALESCE(prev.modal_price, curr.modal_price)) > 0 THEN 
                CONCAT('+₹', FORMAT(curr.modal_price - COALESCE(prev.modal_price, curr.modal_price), 0))
            WHEN (curr.modal_price - COALESCE(prev.modal_price, curr.modal_price)) < 0 THEN 
                CONCAT('-₹', FORMAT(ABS(curr.modal_price - COALESCE(prev.modal_price, curr.modal_price)), 0))
            ELSE '₹0'
        END AS `change`,
        CASE 
            WHEN (curr.modal_price - COALESCE(prev.modal_price, curr.modal_price)) > 0 THEN 'up'
            WHEN (curr.modal_price - COALESCE(prev.modal_price, curr.modal_price)) < 0 THEN 'down'
            ELSE 'stable'
        END AS trend,
        CASE 
            WHEN (curr.modal_price - COALESCE(prev.modal_price, curr.modal_price)) > 0 THEN 
                CONCAT('Up (+₹', FORMAT(curr.modal_price - COALESCE(prev.modal_price, curr.modal_price), 0), ')')
            WHEN (curr.modal_price - COALESCE(prev.modal_price, curr.modal_price)) < 0 THEN 
                CONCAT('Down (-₹', FORMAT(ABS(curr.modal_price - COALESCE(prev.modal_price, curr.modal_price)), 0), ')')
            ELSE 'Stable (₹0)'
        END AS trendLabel,
        CASE 
            WHEN (curr.modal_price - COALESCE(prev.modal_price, curr.modal_price)) > 0 THEN 
                CONCAT('Increased by ₹', FORMAT(curr.modal_price - COALESCE(prev.modal_price, curr.modal_price), 0))
            WHEN (curr.modal_price - COALESCE(prev.modal_price, curr.modal_price)) < 0 THEN 
                CONCAT('Decreased by ₹', FORMAT(ABS(curr.modal_price - COALESCE(prev.modal_price, curr.modal_price)), 0))
            ELSE 'No Change'
        END AS trendText,
        ((curr.modal_price - COALESCE(prev.modal_price, curr.modal_price)) > 0) AS isUp,
        CASE
            WHEN prev.modal_price IS NOT NULL AND prev.modal_price > 0 THEN
                ROUND(((curr.modal_price - prev.modal_price) / prev.modal_price) * 100, 2)
            ELSE 0
        END AS changePercentage,
        CASE
            WHEN prev.modal_price IS NOT NULL AND prev.modal_price > 0 AND (curr.modal_price - prev.modal_price) > 0 THEN
                CONCAT('+', FORMAT(((curr.modal_price - prev.modal_price) / prev.modal_price) * 100, 2), '%')
            WHEN prev.modal_price IS NOT NULL AND prev.modal_price > 0 AND (curr.modal_price - prev.modal_price) < 0 THEN
                CONCAT(FORMAT(((curr.modal_price - prev.modal_price) / prev.modal_price) * 100, 2), '%')
            ELSE '0%'
        END AS changePercentageFormatted,
        curr.min_price AS minPrice,
        curr.max_price AS maxPrice,
        ROUND((curr.min_price + curr.max_price) / 2, 2) AS avgPrice,
        'qtl' AS unit,
        DATE_FORMAT(curr.arrival_date, '%d/%m/%Y') AS lastUpdated,
        curr.arrival_date AS arrivalDate,
        1 AS totalCount
    FROM `daily_market_prices` curr
    LEFT JOIN `daily_market_prices` prev ON prev.market = curr.market 
                                        AND prev.crop = curr.crop 
                                        AND prev.variety = curr.variety 
                                        AND prev.arrival_date = (
                                            SELECT MAX(p2.arrival_date)
                                            FROM `daily_market_prices` p2
                                            WHERE p2.market = curr.market 
                                              AND p2.crop = curr.crop 
                                              AND p2.variety = curr.variety 
                                              AND p2.arrival_date < curr.arrival_date
                                        )
    WHERE v_key IS NOT NULL
      AND (
          (v_key REGEXP '^[0-9]+$' AND curr.id = CAST(v_key AS UNSIGNED))
          OR (NOT (v_key REGEXP '^[0-9]+$') AND (curr.crop = v_key OR curr.market = v_key))
      )
    ORDER BY curr.arrival_date DESC
    LIMIT 1;
END$$
DELIMITER ;
