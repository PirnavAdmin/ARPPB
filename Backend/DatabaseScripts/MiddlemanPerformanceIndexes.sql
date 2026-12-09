-- Additive performance indexes for Middleman cross-portal queries
-- Verified via EXPLAIN to eliminate full table scans (type=ALL) on MariaDB 11.8.9

CREATE INDEX IF NOT EXISTS `ix_farmer_my_sales_buyer_cat_active`
    ON `farmer_my_sales` (`buyer_category`, `is_active`);

CREATE INDEX IF NOT EXISTS `ix_farmer_sell_products_buyer_cat_active`
    ON `farmer_sell_products` (`buyer_category`, `is_active`);

CREATE INDEX IF NOT EXISTS `ix_vp_otpc_party_cat_txn`
    ON `vp_otp_confirmations` (`party_category`, `transaction_code`);

CREATE INDEX IF NOT EXISTS `ix_mm_ledger_mid_txn`
    ON `middleman_ledger` (`middleman_id`, `transaction_id`);
