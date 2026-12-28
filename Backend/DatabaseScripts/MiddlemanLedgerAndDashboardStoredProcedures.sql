-- ============================================================================
-- ARPPB: Middleman Ledger & Middleman Dashboard Stored Procedures (MariaDB 11+)
-- Run against database: u819242402_arppb
-- ============================================================================
USE `u819242402_arppb`;

-- ----------------------------------------------------------------------------
-- 1. MIDDLEMAN LEDGER STORED PROCEDURES
-- ----------------------------------------------------------------------------

DROP PROCEDURE IF EXISTS `sp_MiddlemanGetLedgerSummary`;
DELIMITER $$
CREATE PROCEDURE `sp_MiddlemanGetLedgerSummary`(
    IN p_middleman_id BIGINT
)
BEGIN
    SELECT 
        p_middleman_id AS MiddlemanId,
        COALESCE(SUM(CASE WHEN LOWER(`category`) LIKE '%purchase%' THEN `credit` ELSE 0 END), 0) AS TotalPurchases,
        COALESCE(SUM(CASE WHEN LOWER(`category`) LIKE '%sale%' THEN `debit` ELSE 0 END), 0) AS TotalSales,
        COALESCE(SUM(CASE WHEN LOWER(`category`) LIKE '%sale%' AND LOWER(`status`) NOT IN ('settled', 'paid') THEN `outstanding_amount` ELSE 0 END), 0) AS ExpectedReceivables,
        COALESCE(SUM(CASE WHEN LOWER(`category`) LIKE '%purchase%' AND LOWER(`status`) NOT IN ('settled', 'paid') THEN `outstanding_amount` ELSE 0 END), 0) AS ExpectedPayables,
        COALESCE(SUM(CASE WHEN LOWER(`category`) LIKE '%sale%' THEN `settled_amount` ELSE 0 END), 0) AS AmountReceived,
        COALESCE(SUM(CASE WHEN LOWER(`category`) LIKE '%purchase%' THEN `settled_amount` ELSE 0 END), 0) AS AmountPaid,
        (COALESCE(SUM(CASE WHEN LOWER(`category`) LIKE '%sale%' THEN `debit` ELSE 0 END), 0) -
         COALESCE(SUM(CASE WHEN LOWER(`category`) LIKE '%purchase%' THEN `credit` ELSE 0 END), 0)) AS NetBalance,
        COUNT(*) AS TotalTransactionsCount
    FROM `middleman_ledger`
    WHERE `middleman_id` = p_middleman_id;
END$$
DELIMITER ;

DROP PROCEDURE IF EXISTS `sp_MiddlemanGetLedgerEntries`;
DELIMITER $$
CREATE PROCEDURE `sp_MiddlemanGetLedgerEntries`(
    IN p_middleman_id BIGINT,
    IN p_party_type VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_status VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_search VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_offset INT,
    IN p_limit INT
)
BEGIN
    SELECT 
        `id` AS Id,
        `middleman_id` AS MiddlemanId,
        `ledger_code` AS LedgerCode,
        `date` AS Date,
        `transaction_id` AS TransactionId,
        `category` AS Category,
        `description` AS Description,
        `party_id` AS PartyId,
        `party_name` AS PartyName,
        `party_category` AS PartyCategory,
        `debit` AS Debit,
        `credit` AS Credit,
        `processing_expenses` AS ProcessingExpenses,
        `expected_payment_date` AS ExpectedPaymentDate,
        `status` AS Status,
        `settled_amount` AS SettledAmount,
        `outstanding_amount` AS OutstandingAmount,
        `created_at` AS CreatedAt,
        `updated_at` AS UpdatedAt
    FROM `middleman_ledger`
    WHERE `middleman_id` = p_middleman_id
      AND (p_party_type IS NULL OR p_party_type = '' OR LOWER(p_party_type) = 'all' OR LOWER(`party_category`) = LOWER(p_party_type) COLLATE utf8mb4_unicode_ci)
      AND (p_status IS NULL OR p_status = '' OR LOWER(p_status) = 'all' OR LOWER(`status`) = LOWER(p_status) COLLATE utf8mb4_unicode_ci)
      AND (p_search IS NULL OR p_search = '' OR 
           `party_name` LIKE CONCAT('%', p_search, '%') COLLATE utf8mb4_unicode_ci OR 
           `transaction_id` LIKE CONCAT('%', p_search, '%') COLLATE utf8mb4_unicode_ci OR 
           `description` LIKE CONCAT('%', p_search, '%') COLLATE utf8mb4_unicode_ci)
    ORDER BY `date` DESC
    LIMIT p_limit OFFSET p_offset;
END$$
DELIMITER ;

DROP PROCEDURE IF EXISTS `sp_MiddlemanSettleLedgerEntry`;
DELIMITER $$
CREATE PROCEDURE `sp_MiddlemanSettleLedgerEntry`(
    IN p_entry_id BIGINT,
    IN p_middleman_id BIGINT,
    IN p_settle_amount DECIMAL(18,2),
    IN p_payment_mode VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_notes VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_reference_no VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
)
BEGIN
    DECLARE v_current_settled DECIMAL(18,2);
    DECLARE v_total DECIMAL(18,2);
    DECLARE v_new_settled DECIMAL(18,2);
    DECLARE v_new_outstanding DECIMAL(18,2);
    DECLARE v_new_status VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_effective_payment DECIMAL(18,2);
    DECLARE v_txn_id VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_party_id VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_party_name VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_party_cat VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_payment_code VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_payment_dir VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_effective_mm_id BIGINT;

    SELECT
        `middleman_id`, `transaction_id`, `party_id`, `party_name`, `party_category`,
        `settled_amount`, GREATEST(`debit`, `credit`)
    INTO
        v_effective_mm_id, v_txn_id, v_party_id, v_party_name, v_party_cat,
        v_current_settled, v_total
    FROM `middleman_ledger`
    WHERE `id` = p_entry_id AND (`middleman_id` = p_middleman_id OR p_middleman_id = 0)
    LIMIT 1;

    IF v_total IS NOT NULL THEN
        IF p_middleman_id > 0 THEN
            SET v_effective_mm_id = p_middleman_id;
        END IF;

        IF v_current_settled IS NULL THEN
            SET v_current_settled = 0;
        END IF;

        IF p_settle_amount IS NULL OR p_settle_amount <= 0 THEN
            SET v_effective_payment = GREATEST(0, v_total - v_current_settled);
        ELSE
            SET v_effective_payment = LEAST(p_settle_amount, GREATEST(0, v_total - v_current_settled));
        END IF;

        IF v_effective_payment > 0 THEN
            SET v_new_settled = v_current_settled + v_effective_payment;
            SET v_new_outstanding = GREATEST(0, v_total - v_new_settled);
            SET v_new_status = IF(v_new_outstanding = 0, 'Paid', 'Partially Paid');

            UPDATE `middleman_ledger`
            SET `settled_amount` = v_new_settled,
                `outstanding_amount` = v_new_outstanding,
                `status` = v_new_status,
                `description` = IF(p_notes IS NOT NULL AND p_notes != '',
                                   CONCAT(COALESCE(`description`, ''), ' | ', COALESCE(p_payment_mode, 'Payment'), ': ', p_notes),
                                   `description`),
                `updated_at` = NOW()
            WHERE `id` = p_entry_id;

            SET v_payment_dir = IF(LOWER(v_party_cat) = 'farmer', 'Paid', 'Received');
            SET v_payment_code = CONCAT('PAY-', DATE_FORMAT(NOW(), '%Y%m%d'), '-', LPAD(FLOOR(RAND() * 9000 + 1000), 4, '0'));

            INSERT INTO `middleman_payments` (
                `middleman_id`, `payment_code`, `ledger_id`, `transaction_id`,
                `party_category`, `party_id`, `party_name`, `payment_direction`,
                `original_amount`, `payment_amount`, `total_paid_after`, `balance_after`,
                `payment_mode`, `reference_no`, `status`, `notes`,
                `payment_date`, `created_at`, `updated_at`
            ) VALUES (
                v_effective_mm_id,
                v_payment_code,
                p_entry_id,
                COALESCE(v_txn_id, CONCAT('TXN-', p_entry_id)),
                COALESCE(v_party_cat, 'Other'),
                v_party_id,
                COALESCE(v_party_name, 'Unknown Party'),
                v_payment_dir,
                v_total,
                v_effective_payment,
                v_new_settled,
                v_new_outstanding,
                COALESCE(p_payment_mode, 'NEFT / RTGS'),
                COALESCE(p_reference_no, CONCAT('REF-', v_payment_code)),
                'Successful',
                COALESCE(p_notes, 'Settlement installment'),
                NOW(),
                NOW(),
                NOW()
            );

            IF LOWER(v_party_cat) = 'farmer' AND v_party_id IS NOT NULL AND v_party_id != '' THEN
                UPDATE `middleman_farmers` f
                SET f.`outstanding_payables` = (
                    SELECT COALESCE(SUM(l.`outstanding_amount`), 0)
                    FROM `middleman_ledger` l
                    WHERE (l.`party_id` COLLATE utf8mb4_unicode_ci = v_party_id OR l.`party_name` COLLATE utf8mb4_unicode_ci = v_party_name)
                      AND l.`party_category` COLLATE utf8mb4_unicode_ci = 'Farmer'
                      AND (l.`middleman_id` = v_effective_mm_id OR l.`middleman_id` = 0)
                ),
                f.`updated_at` = NOW()
                WHERE (f.`farmer_code` COLLATE utf8mb4_unicode_ci = v_party_id OR CAST(f.`id` AS CHAR) COLLATE utf8mb4_unicode_ci = v_party_id)
                  AND (f.`middleman_id` = v_effective_mm_id OR f.`middleman_id` = 0);
            ELSEIF LOWER(v_party_cat) = 'vendor' AND v_party_id IS NOT NULL AND v_party_id != '' THEN
                UPDATE `middleman_vendors` v
                SET v.`outstanding_receivables` = (
                    SELECT COALESCE(SUM(l.`outstanding_amount`), 0)
                    FROM `middleman_ledger` l
                    WHERE (l.`party_id` COLLATE utf8mb4_unicode_ci = v_party_id OR l.`party_name` COLLATE utf8mb4_unicode_ci = v_party_name)
                      AND l.`party_category` COLLATE utf8mb4_unicode_ci = 'Vendor'
                      AND (l.`middleman_id` = v_effective_mm_id OR l.`middleman_id` = 0)
                ),
                v.`updated_at` = NOW()
                WHERE (v.`vendor_id` COLLATE utf8mb4_unicode_ci = v_party_id OR CAST(v.`id` AS CHAR) COLLATE utf8mb4_unicode_ci = v_party_id)
                  AND (v.`middleman_id` = v_effective_mm_id OR v.`middleman_id` = 0);
            ELSEIF LOWER(v_party_cat) = 'customer' AND v_party_id IS NOT NULL AND v_party_id != '' THEN
                UPDATE `middleman_customers` c
                SET c.`outstanding_receivables` = (
                    SELECT COALESCE(SUM(l.`outstanding_amount`), 0)
                    FROM `middleman_ledger` l
                    WHERE (l.`party_id` COLLATE utf8mb4_unicode_ci = v_party_id OR l.`party_name` COLLATE utf8mb4_unicode_ci = v_party_name)
                      AND l.`party_category` COLLATE utf8mb4_unicode_ci = 'Customer'
                      AND (l.`middleman_id` = v_effective_mm_id OR l.`middleman_id` = 0)
                ),
                c.`updated_at` = NOW()
                WHERE (c.`customer_id` COLLATE utf8mb4_unicode_ci = v_party_id OR CAST(c.`id` AS CHAR) COLLATE utf8mb4_unicode_ci = v_party_id)
                  AND (c.`middleman_id` = v_effective_mm_id OR c.`middleman_id` = 0);
            END IF;
        END IF;
    END IF;

    SELECT 
        `id` AS Id,
        `middleman_id` AS MiddlemanId,
        `ledger_code` AS LedgerCode,
        `date` AS Date,
        `transaction_id` AS TransactionId,
        `category` AS Category,
        `description` AS Description,
        `party_id` AS PartyId,
        `party_name` AS PartyName,
        `party_category` AS PartyCategory,
        `debit` AS Debit,
        `credit` AS Credit,
        `settled_amount` AS SettledAmount,
        `outstanding_amount` AS OutstandingAmount,
        `status` AS Status,
        `updated_at` AS UpdatedAt
    FROM `middleman_ledger`
    WHERE `id` = p_entry_id;
END$$
DELIMITER ;

-- Dashboard procedures are defined in
-- MiddlemanTransactionDrivenDashboardProcedures.sql.

-- ----------------------------------------------------------------------------
-- 2. LEDGER CRUD & CHRONOLOGICAL READ STORED PROCEDURES
-- ----------------------------------------------------------------------------

DROP PROCEDURE IF EXISTS `sp_MiddlemanGetLedgerEntriesChronological`;
DELIMITER $$
CREATE PROCEDURE `sp_MiddlemanGetLedgerEntriesChronological`(
    IN p_middleman_id BIGINT
)
BEGIN
    SELECT
        `id` AS Id,
        `middleman_id` AS MiddlemanId,
        `ledger_code` AS LedgerCode,
        `date` AS Date,
        `transaction_id` AS TransactionId,
        `category` AS Category,
        `description` AS Description,
        `party_id` AS PartyId,
        `party_name` AS PartyName,
        `party_category` AS PartyCategory,
        `debit` AS Debit,
        `credit` AS Credit,
        `processing_expenses` AS ProcessingExpenses,
        `settled_amount` AS SettledAmount,
        `outstanding_amount` AS OutstandingAmount,
        `expected_payment_date` AS ExpectedPaymentDate,
        `status` AS Status,
        `created_at` AS CreatedAt,
        `updated_at` AS UpdatedAt
    FROM `middleman_ledger`
    WHERE `middleman_id` = p_middleman_id
    ORDER BY `date` ASC, `id` ASC;
END$$
DELIMITER ;

DROP PROCEDURE IF EXISTS `sp_MiddlemanGetLedgerEntryById`;
DELIMITER $$
CREATE PROCEDURE `sp_MiddlemanGetLedgerEntryById`(
    IN p_id BIGINT,
    IN p_middleman_id BIGINT
)
BEGIN
    SELECT
        `id` AS Id,
        `middleman_id` AS MiddlemanId,
        `ledger_code` AS LedgerCode,
        `date` AS Date,
        `transaction_id` AS TransactionId,
        `category` AS Category,
        `description` AS Description,
        `party_id` AS PartyId,
        `party_name` AS PartyName,
        `party_category` AS PartyCategory,
        `debit` AS Debit,
        `credit` AS Credit,
        `processing_expenses` AS ProcessingExpenses,
        `settled_amount` AS SettledAmount,
        `outstanding_amount` AS OutstandingAmount,
        `expected_payment_date` AS ExpectedPaymentDate,
        `status` AS Status,
        `created_at` AS CreatedAt,
        `updated_at` AS UpdatedAt
    FROM `middleman_ledger`
    WHERE `id` = p_id AND `middleman_id` = p_middleman_id
    LIMIT 1;
END$$
DELIMITER ;

DROP PROCEDURE IF EXISTS `sp_MiddlemanCreateLedgerEntry`;
DELIMITER $$
CREATE PROCEDURE `sp_MiddlemanCreateLedgerEntry`(
    IN p_middleman_id BIGINT,
    IN p_ledger_code VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_date DATE,
    IN p_transaction_id VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_category VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_description VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_party_id VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_party_name VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_party_category VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_debit DECIMAL(14,2),
    IN p_credit DECIMAL(14,2),
    IN p_processing_expenses DECIMAL(14,2),
    IN p_settled_amount DECIMAL(14,2),
    IN p_outstanding_amount DECIMAL(14,2),
    IN p_expected_payment_date DATE,
    IN p_status VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
)
BEGIN
    DECLARE v_new_id BIGINT;

    INSERT INTO `middleman_ledger` (
        `middleman_id`, `ledger_code`, `date`, `transaction_id`, `category`,
        `description`, `party_id`, `party_name`, `party_category`,
        `debit`, `credit`, `processing_expenses`, `settled_amount`,
        `outstanding_amount`, `expected_payment_date`, `status`,
        `created_at`, `updated_at`
    ) VALUES (
        p_middleman_id, p_ledger_code, p_date, p_transaction_id, p_category,
        p_description, p_party_id, p_party_name, p_party_category,
        COALESCE(p_debit, 0.00), COALESCE(p_credit, 0.00),
        COALESCE(p_processing_expenses, 0.00), COALESCE(p_settled_amount, 0.00),
        COALESCE(p_outstanding_amount, 0.00), p_expected_payment_date,
        COALESCE(NULLIF(TRIM(p_status), ''), 'Pending'),
        UTC_TIMESTAMP(6), UTC_TIMESTAMP(6)
    );

    SET v_new_id = LAST_INSERT_ID();
    CALL `sp_MiddlemanGetLedgerEntryById`(v_new_id, p_middleman_id);
END$$
DELIMITER ;

DROP PROCEDURE IF EXISTS `sp_MiddlemanUpdateLedgerEntry`;
DELIMITER $$
CREATE PROCEDURE `sp_MiddlemanUpdateLedgerEntry`(
    IN p_id BIGINT,
    IN p_middleman_id BIGINT,
    IN p_date DATE,
    IN p_description VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_category VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_debit DECIMAL(14,2),
    IN p_credit DECIMAL(14,2),
    IN p_processing_expenses DECIMAL(14,2),
    IN p_settled_amount DECIMAL(14,2),
    IN p_outstanding_amount DECIMAL(14,2),
    IN p_expected_payment_date DATE,
    IN p_status VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
)
BEGIN
    UPDATE `middleman_ledger`
    SET `date` = COALESCE(p_date, `date`),
        `description` = COALESCE(NULLIF(TRIM(p_description), ''), `description`),
        `category` = COALESCE(NULLIF(TRIM(p_category), ''), `category`),
        `debit` = COALESCE(p_debit, `debit`),
        `credit` = COALESCE(p_credit, `credit`),
        `processing_expenses` = COALESCE(p_processing_expenses, `processing_expenses`),
        `settled_amount` = COALESCE(p_settled_amount, `settled_amount`),
        `outstanding_amount` = COALESCE(p_outstanding_amount, `outstanding_amount`),
        `expected_payment_date` = COALESCE(p_expected_payment_date, `expected_payment_date`),
        `status` = COALESCE(NULLIF(TRIM(p_status), ''), `status`),
        `updated_at` = UTC_TIMESTAMP(6)
    WHERE `id` = p_id AND `middleman_id` = p_middleman_id;

    SELECT EXISTS(
        SELECT 1 FROM `middleman_ledger`
        WHERE `id` = p_id AND `middleman_id` = p_middleman_id
    ) AS FoundRow;
END$$
DELIMITER ;
