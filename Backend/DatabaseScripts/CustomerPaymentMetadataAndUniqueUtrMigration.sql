-- ============================================================================
-- ARPPB: Customer Payment Metadata Backfill & Unique Active UTR Constraint
-- Script: CustomerPaymentMetadataAndUniqueUtrMigration.sql
--
-- WARNING: MANUAL OPERATOR EXECUTION ONLY.
-- Do NOT execute automatically against production databases.
-- Live pre-audit counts observed on 2026-12-28:
--   - duplicate active (seller_type, seller_id, active_utr_key) groups: 3
--   - blank seller_type / seller_id <= 0 attempt rows: 3
--   - zero-amount attempt rows: 8
--   - legacy attempt_status = 'Pending' rows: 1
--
-- Execution Order:
--   1. Run Section A (read-only diagnostics) and manually review all flagged rows.
--   2. Run CustomerRemainingPaymentsAndPartialPayments.sql on an isolated test DB first.
--   3. Run Section B (safe metadata backfill) ONLY after verifying flagged rows.
--   4. Resolve any duplicate active UTR groups reported by Section A before running Section C.
--   5. Run Section C (seller_id BIGINT alignment + UNIQUE KEY UX_cpa_seller_active_utr).
-- ============================================================================

-- ----------------------------------------------------------------------------
-- SECTION A: READ-ONLY DIAGNOSTICS (safe to run anywhere)
-- ----------------------------------------------------------------------------
-- A1. Duplicate active UTRs per (seller_type, seller_id)
SELECT `seller_type`, `seller_id`, `active_utr_key`, COUNT(*) AS `dup_count`
  FROM `customer_payment_attempts`
 WHERE `active_utr_key` IS NOT NULL
 GROUP BY `seller_type`, `seller_id`, `active_utr_key`
HAVING COUNT(*) > 1;

-- A2. Attempts missing seller metadata (seller_type blank or seller_id <= 0)
SELECT a.`id`, a.`customer_payment_id`, a.`seller_type`, a.`seller_id`,
       cp.`seller_type` AS `cp_seller_type`, cp.`seller_id` AS `cp_seller_id`
  FROM `customer_payment_attempts` a
  INNER JOIN `customer_payments` cp ON cp.`id` = a.`customer_payment_id`
 WHERE TRIM(COALESCE(a.`seller_type`, '')) = ''
    OR COALESCE(a.`seller_id`, 0) <= 0;

-- A3. Zero-amount attempts (review carefully before backfilling)
SELECT a.`id`, a.`customer_payment_id`, a.`attempt_status`, a.`amount`,
       cp.`order_code`, cp.`payment_mode`, cp.`amount` AS `cp_amount`
  FROM `customer_payment_attempts` a
  INNER JOIN `customer_payments` cp ON cp.`id` = a.`customer_payment_id`
 WHERE COALESCE(a.`amount`, 0.00) <= 0.00;

-- A4. Legacy 'Pending' attempt status rows
SELECT `id`, `customer_payment_id`, `seller_type`, `seller_id`, `attempt_status`
  FROM `customer_payment_attempts`
 WHERE `attempt_status` = 'Pending';

-- ----------------------------------------------------------------------------
-- SECTION B: SAFE BACKFILL (run ONLY inside a transaction after reviewing Section A)
-- ----------------------------------------------------------------------------
-- START TRANSACTION;
--
-- -- B1. Backfill missing seller_type / seller_id strictly from parent customer_payments
-- UPDATE `customer_payment_attempts` a
--   INNER JOIN `customer_payments` cp ON cp.`id` = a.`customer_payment_id`
--    SET a.`seller_type` = cp.`seller_type`,
--        a.`seller_id`   = cp.`seller_id`
--  WHERE (TRIM(COALESCE(a.`seller_type`, '')) = '' OR COALESCE(a.`seller_id`, 0) <= 0)
--    AND TRIM(COALESCE(cp.`seller_type`, '')) <> ''
--    AND cp.`seller_id` > 0;
--
-- -- B2. Normalize legacy 'Pending' status to 'Pending Verification'
-- UPDATE `customer_payment_attempts`
--    SET `attempt_status` = 'Pending Verification'
--  WHERE `attempt_status` = 'Pending';
--
-- -- B3. Backfill zero-amount attempts ONLY when the parent payment has payment_mode='Full'
-- --     AND exactly one attempt exists (never guess multi-attempt partial amounts).
-- UPDATE `customer_payment_attempts` a
--   INNER JOIN `customer_payments` cp ON cp.`id` = a.`customer_payment_id`
--   INNER JOIN (
--       SELECT `customer_payment_id`, COUNT(*) AS `cnt`
--         FROM `customer_payment_attempts`
--        GROUP BY `customer_payment_id`
--       HAVING COUNT(*) = 1
--   ) single_a ON single_a.`customer_payment_id` = cp.`id`
--    SET a.`amount` = cp.`amount`
--  WHERE COALESCE(a.`amount`, 0.00) <= 0.00
--    AND COALESCE(cp.`payment_mode`, 'Full') = 'Full'
--    AND COALESCE(cp.`amount`, 0.00) > 0.00;
--
-- -- Review ROW_COUNT() before COMMIT; use ROLLBACK if anything is unexpected.
-- COMMIT;

-- ----------------------------------------------------------------------------
-- SECTION C: SCHEMA HARDENING (run ONLY after A1 returns 0 rows!)
-- ----------------------------------------------------------------------------
-- -- C1. Align customer_payment_attempts.seller_id with customer_payments.seller_id (BIGINT)
-- ALTER TABLE `customer_payment_attempts`
--     MODIFY COLUMN `seller_id` BIGINT NOT NULL;
--
-- -- C2. Replace non-unique IX_cpa_seller_utr with UNIQUE active UTR constraint
-- --     Rejected attempts generate active_utr_key = NULL and remain allowed for resubmission.
-- ALTER TABLE `customer_payment_attempts`
--     DROP INDEX `IX_cpa_seller_utr`,
--     ADD UNIQUE KEY `UX_cpa_seller_active_utr` (`seller_type`, `seller_id`, `active_utr_key`);

-- ----------------------------------------------------------------------------
-- SECTION D: ROLLBACK SQL
-- ----------------------------------------------------------------------------
-- -- Rollback C2:
-- ALTER TABLE `customer_payment_attempts`
--     DROP INDEX `UX_cpa_seller_active_utr`,
--     ADD KEY `IX_cpa_seller_utr` (`seller_type`, `seller_id`, `active_utr_key`);
--
-- -- Rollback C1 (only if all seller_id values fit INT):
-- ALTER TABLE `customer_payment_attempts`
--     MODIFY COLUMN `seller_id` INT NOT NULL;
