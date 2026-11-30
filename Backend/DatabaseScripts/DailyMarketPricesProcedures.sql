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
    INDEX `idx_market_crop` (`market`, `crop`, `arrival_date`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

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
        curr.arrival_date AS arrivalDate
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
    ORDER BY curr.crop ASC, curr.market ASC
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
