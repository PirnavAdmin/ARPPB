-- ============================================================================
-- ARPPB: Separate Farmer Payment & UTR Management Tables + Idempotent Backfill
-- Database: u819242402_arppb (MySQL / MariaDB)
-- ============================================================================

CREATE TABLE IF NOT EXISTS `farmer_payments` (
    `id` BIGINT NOT NULL AUTO_INCREMENT,
    `farmer_id` BIGINT NOT NULL,
    `customer_id` BIGINT NULL,
    `customer_order_id` BIGINT NULL,
    `farmer_order_id` BIGINT NULL,
    `customer_payment_id` BIGINT NULL,
    `order_number` VARCHAR(64) NOT NULL,
    `order_total` DECIMAL(18,2) NOT NULL DEFAULT 0.00,
    `payment_mode` VARCHAR(20) NOT NULL DEFAULT 'Full',
    `payment_type` VARCHAR(30) NOT NULL DEFAULT 'UPI',
    `latest_utr` VARCHAR(120) NULL,
    `verified_paid_amount` DECIMAL(18,2) NOT NULL DEFAULT 0.00,
    `pending_verification_amount` DECIMAL(18,2) NOT NULL DEFAULT 0.00,
    `remaining_balance` DECIMAL(18,2) NOT NULL DEFAULT 0.00,
    `payment_status` VARCHAR(30) NOT NULL DEFAULT 'Pending',
    `verification_status` VARCHAR(30) NOT NULL DEFAULT 'Pending',
    `created_at` DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    `updated_at` DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
    PRIMARY KEY (`id`),
    UNIQUE KEY `ux_fp_customer_payment_id` (`customer_payment_id`),
    KEY `ix_fp_farmer_order` (`farmer_id`, `order_number`),
    KEY `ix_fp_payment_status` (`payment_status`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS `farmer_payment_attempts` (
    `id` BIGINT NOT NULL AUTO_INCREMENT,
    `farmer_payment_id` BIGINT NOT NULL,
    `customer_payment_attempt_id` BIGINT NULL,
    `farmer_id` BIGINT NOT NULL,
    `customer_id` BIGINT NULL,
    `customer_order_id` BIGINT NULL,
    `transaction_reference_number` VARCHAR(120) NULL,
    `utr_number` VARCHAR(120) NULL,
    `payment_amount` DECIMAL(18,2) NOT NULL DEFAULT 0.00,
    `payment_mode` VARCHAR(30) NOT NULL DEFAULT 'UPI',
    `verification_status` VARCHAR(30) NOT NULL DEFAULT 'Pending Verification',
    `submitted_at` DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    `verified_at` DATETIME NULL,
    `verified_by` BIGINT NULL,
    `rejected_at` DATETIME NULL,
    `rejection_reason` VARCHAR(500) NULL,
    `created_at` DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    `updated_at` DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
    PRIMARY KEY (`id`),
    UNIQUE KEY `ux_fpa_customer_attempt_id` (`customer_payment_attempt_id`),
    KEY `ix_fpa_farmer_payment` (`farmer_payment_id`),
    KEY `ix_fpa_utr_number` (`utr_number`),
    CONSTRAINT `fk_fpa_farmer_payment` FOREIGN KEY (`farmer_payment_id`) REFERENCES `farmer_payments` (`id`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- Idempotent Backfill from customer_payments (seller_type = 'Farmer')
INSERT IGNORE INTO `farmer_payments` (
    `farmer_id`, `customer_id`, `customer_order_id`, `farmer_order_id`, `customer_payment_id`,
    `order_number`, `order_total`, `payment_mode`, `payment_type`, `latest_utr`,
    `verified_paid_amount`, `pending_verification_amount`, `remaining_balance`,
    `payment_status`, `verification_status`, `created_at`, `updated_at`
)
SELECT
    cp.`seller_id`,
    cp.`customer_user_id`,
    cp.`sale_id`,
    cp.`sale_id`,
    cp.`id`,
    COALESCE(cp.`order_code`, CONCAT('ORD-', cp.`id`)),
    cp.`amount`,
    COALESCE(cp.`payment_mode`, 'Full'),
    COALESCE(cp.`payment_method`, 'UPI'),
    cp.`latest_transaction_reference`,
    COALESCE((SELECT SUM(a.`amount`) FROM `customer_payment_attempts` a WHERE a.`customer_payment_id` = cp.`id` AND a.`attempt_status` = 'Verified'), 0.00),
    COALESCE((SELECT SUM(a.`amount`) FROM `customer_payment_attempts` a WHERE a.`customer_payment_id` = cp.`id` AND a.`attempt_status` = 'Pending Verification'), 0.00),
    GREATEST(0.00, cp.`amount` - COALESCE((SELECT SUM(a.`amount`) FROM `customer_payment_attempts` a WHERE a.`customer_payment_id` = cp.`id` AND a.`attempt_status` = 'Verified'), 0.00)),
    COALESCE(cp.`payment_status`, 'Pending'),
    COALESCE(cp.`payment_status`, 'Pending'),
    cp.`created_at`,
    cp.`updated_at`
FROM `customer_payments` cp
WHERE cp.`seller_type` = 'Farmer';

-- Idempotent Backfill from customer_payment_attempts
INSERT IGNORE INTO `farmer_payment_attempts` (
    `farmer_payment_id`, `customer_payment_attempt_id`, `farmer_id`, `customer_id`, `customer_order_id`,
    `transaction_reference_number`, `utr_number`, `payment_amount`, `payment_mode`,
    `verification_status`, `submitted_at`, `verified_at`, `rejected_at`, `rejection_reason`,
    `created_at`, `updated_at`
)
SELECT
    fp.`id`,
    cpa.`id`,
    fp.`farmer_id`,
    fp.`customer_id`,
    fp.`customer_order_id`,
    cpa.`transaction_reference`,
    cpa.`transaction_reference`,
    cpa.`amount`,
    COALESCE(cpa.`payment_method`, 'UPI'),
    COALESCE(cpa.`attempt_status`, 'Pending Verification'),
    cpa.`submitted_at`,
    CASE WHEN cpa.`attempt_status` = 'Verified' THEN cpa.`reviewed_at` ELSE NULL END,
    CASE WHEN cpa.`attempt_status` = 'Rejected' THEN cpa.`reviewed_at` ELSE NULL END,
    cpa.`rejection_reason`,
    cpa.`submitted_at`,
    COALESCE(cpa.`reviewed_at`, cpa.`submitted_at`)
FROM `customer_payment_attempts` cpa
INNER JOIN `farmer_payments` fp ON fp.`customer_payment_id` = cpa.`customer_payment_id`;
