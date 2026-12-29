-- ============================================================================
-- ARPPB: Customer Cart Seller Payment Options SP (Zero Schema Changes)
-- File:   Backend/DatabaseScripts/CustomerCartSellerPaymentOptions_NoSchemaChange_20261229.sql
-- Target: MariaDB 12.3.4-MariaDB-log (u819242402_arppb)
-- Date:   2026-12-29
--
-- PURPOSE:
--   Unblocks GET /api/v1/customer/cart/payment-options WITHOUT altering
--   vendor_bank_accounts or MiddlemanProfiles tables.
--
-- ROOT CAUSE FIXED:
--   sp_customer_cart_seller_payment_options_get is missing on production,
--   causing Customer Checkout (including Farmer orders like Puri Farms Cucumber)
--   to fail and display:
--   "Farmer UPI and bank transfer details are currently unavailable."
--
-- COMPATIBILITY:
--   - Vendor & Middleman branches return CAST(NULL AS CHAR(255)) AS `upi_id`
--     because vendor_bank_accounts.upi_id and MiddlemanProfiles.UpiId do not
--     exist on production yet.
--   - Farmer branch PRESERVES FarmerBankAccounts.UpiId and all bank details.
--   - Exact 3 result sets and column names expected by CustomerCartController.cs.
--   - Pure read-only SELECT procedure, zero DEFINER, collation-safe for MariaDB.
--
-- ROLLBACK:
--   DROP PROCEDURE IF EXISTS `sp_customer_cart_seller_payment_options_get`;
-- ============================================================================

DELIMITER $$

DROP PROCEDURE IF EXISTS `sp_customer_cart_seller_payment_options_get`$$
CREATE PROCEDURE `sp_customer_cart_seller_payment_options_get`(
    IN p_vendor_ids VARCHAR(2000) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_farmer_ids VARCHAR(2000) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_middleman_ids VARCHAR(2000) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
)
BEGIN
    DECLARE v_vendors VARCHAR(2000) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT TRIM(COALESCE(p_vendor_ids, ''));
    DECLARE v_farmers VARCHAR(2000) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT TRIM(COALESCE(p_farmer_ids, ''));
    DECLARE v_middlemen VARCHAR(2000) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT TRIM(COALESCE(p_middleman_ids, ''));

    -- Result Set 1: Vendors (bank transfer preserved; upi_id NULL until schema migration)
    SELECT
        COALESCE(
            CASE WHEN vp.`vendor_id` IS NOT NULL AND FIND_IN_SET(CAST(vp.`vendor_id` AS CHAR) COLLATE utf8mb4_unicode_ci, v_vendors) > 0 THEN vp.`vendor_id` ELSE NULL END,
            vp.`id`
        ) AS `requested_id`,
        vp.`id` AS `profile_id`,
        vp.`vendor_id` AS `seller_id`,
        COALESCE(vp.`business_name`, '') COLLATE utf8mb4_unicode_ci AS `seller_name`,
        CAST(NULL AS CHAR(255)) COLLATE utf8mb4_unicode_ci AS `upi_id`,
        NULLIF(TRIM(b.`account_holder_name`), '') COLLATE utf8mb4_unicode_ci AS `account_holder_name`,
        NULLIF(TRIM(b.`bank_name`), '') COLLATE utf8mb4_unicode_ci AS `bank_name`,
        NULLIF(TRIM(b.`branch_name`), '') COLLATE utf8mb4_unicode_ci AS `branch_name`,
        NULLIF(TRIM(b.`account_number`), '') COLLATE utf8mb4_unicode_ci AS `account_number`,
        NULLIF(TRIM(b.`ifsc_code`), '') COLLATE utf8mb4_unicode_ci AS `ifsc_code`,
        COALESCE(b.`is_primary`, 0) AS `is_primary`
      FROM `vendor_profiles` vp
      LEFT JOIN `vendor_bank_accounts` b
        ON b.`id` = (
            SELECT vb2.`id`
              FROM `vendor_bank_accounts` vb2
             WHERE vb2.`vendor_profile_id` = vp.`id`
             ORDER BY vb2.`is_primary` DESC, vb2.`updated_at` DESC, vb2.`id` DESC
             LIMIT 1
        )
     WHERE v_vendors <> ''
       AND (
           (vp.`vendor_id` IS NOT NULL AND FIND_IN_SET(CAST(vp.`vendor_id` AS CHAR) COLLATE utf8mb4_unicode_ci, v_vendors) > 0)
           OR FIND_IN_SET(CAST(vp.`id` AS CHAR) COLLATE utf8mb4_unicode_ci, v_vendors) > 0
       )
     ORDER BY
        CASE WHEN vp.`vendor_id` IS NOT NULL AND FIND_IN_SET(CAST(vp.`vendor_id` AS CHAR) COLLATE utf8mb4_unicode_ci, v_vendors) > 0 THEN 0 ELSE 1 END,
        vp.`id` ASC;

    -- Result Set 2: Farmers (preserves FarmerBankAccounts.UpiId and bank details)
    SELECT
        f.`Id` AS `seller_id`,
        COALESCE(NULLIF(TRIM(f.`FarmName`), ''), NULLIF(TRIM(u.`FullName`), ''), '') COLLATE utf8mb4_unicode_ci AS `seller_name`,
        NULLIF(TRIM(fb.`UpiId`), '') COLLATE utf8mb4_unicode_ci AS `upi_id`,
        NULLIF(TRIM(fb.`AccountHolderName`), '') COLLATE utf8mb4_unicode_ci AS `account_holder_name`,
        NULLIF(TRIM(fb.`BankName`), '') COLLATE utf8mb4_unicode_ci AS `bank_name`,
        NULLIF(TRIM(fb.`BranchName`), '') COLLATE utf8mb4_unicode_ci AS `branch_name`,
        NULLIF(TRIM(fb.`AccountNumber`), '') COLLATE utf8mb4_unicode_ci AS `account_number`,
        NULLIF(TRIM(fb.`IfscCode`), '') COLLATE utf8mb4_unicode_ci AS `ifsc_code`
      FROM `Farmers` f
      LEFT JOIN `Users` u ON u.`Id` = f.`UserId`
      LEFT JOIN `FarmerBankAccounts` fb ON fb.`FarmerId` = f.`Id`
     WHERE v_farmers <> ''
       AND FIND_IN_SET(CAST(f.`Id` AS CHAR) COLLATE utf8mb4_unicode_ci, v_farmers) > 0
     ORDER BY f.`Id` ASC;

    -- Result Set 3: Middlemen (bank transfer preserved; upi_id NULL until schema migration)
    SELECT
        COALESCE(
            CASE WHEN FIND_IN_SET(CAST(mp.`UserId` AS CHAR) COLLATE utf8mb4_unicode_ci, v_middlemen) > 0 THEN mp.`UserId` ELSE NULL END,
            mp.`Id`
        ) AS `requested_id`,
        mp.`UserId` AS `seller_id`,
        COALESCE(NULLIF(TRIM(mp.`RegisteredBusinessName`), ''), NULLIF(TRIM(mp.`OwnerName`), ''), CONCAT('Middleman #', mp.`UserId`)) COLLATE utf8mb4_unicode_ci AS `seller_name`,
        CAST(NULL AS CHAR(255)) COLLATE utf8mb4_unicode_ci AS `upi_id`,
        NULLIF(TRIM(mp.`AccountHolderName`), '') COLLATE utf8mb4_unicode_ci AS `account_holder_name`,
        NULLIF(TRIM(mp.`BankName`), '') COLLATE utf8mb4_unicode_ci AS `bank_name`,
        NULLIF(TRIM(mp.`BranchName`), '') COLLATE utf8mb4_unicode_ci AS `branch_name`,
        NULLIF(TRIM(mp.`AccountNumber`), '') COLLATE utf8mb4_unicode_ci AS `account_number`,
        NULLIF(TRIM(mp.`IfscCode`), '') COLLATE utf8mb4_unicode_ci AS `ifsc_code`
      FROM `MiddlemanProfiles` mp
     WHERE v_middlemen <> ''
       AND (
           FIND_IN_SET(CAST(mp.`UserId` AS CHAR) COLLATE utf8mb4_unicode_ci, v_middlemen) > 0
           OR FIND_IN_SET(CAST(mp.`Id` AS CHAR) COLLATE utf8mb4_unicode_ci, v_middlemen) > 0
       )
     ORDER BY
        CASE WHEN FIND_IN_SET(CAST(mp.`UserId` AS CHAR) COLLATE utf8mb4_unicode_ci, v_middlemen) > 0 THEN 0 ELSE 1 END,
        mp.`Id` ASC;
END$$

DELIMITER ;
