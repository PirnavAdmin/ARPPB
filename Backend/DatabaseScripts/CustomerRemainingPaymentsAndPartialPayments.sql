-- ============================================================================
-- ARPPB: Customer Remaining Payment & Multiple Partial Payments Stored Procedures
-- Script: CustomerRemainingPaymentsAndPartialPayments.sql
--
-- Scope:
--   1. Unified Customer order resolution across Vendor (vp_sales),
--      Middleman ORD-MM (vp_sales), Legacy Middleman MM- (middleman_sales),
--      and Farmer FS- (customer_farmer_order_links + farmer_sell_products + farmer_my_sales).
--      Never extracts trailing numeric suffixes from formatted order codes.
--   2. Customer payment summary + history SP (sp_customer_order_payments_get).
--   3. Customer payment details + seller bank/UPI SP (sp_customer_order_payment_details_get).
--   4. Transactional Customer payment submission SP (sp_customer_order_payment_submit)
--      with consistent FOR UPDATE lock ordering, client_request_id idempotency,
--      cancelled/rejected guard, COD guard, duplicate active UTR guard, and
--      pending-amount-aware availableToPay validation.
--   5. Batch payment summary SP for Customer orders list/details
--      (sp_customer_order_payment_summaries_batch).
--   6. Updated Vendor payment SPs (sp_vp_order_payments_get, verify, reject)
--      with collation safety, cancelled guard, legacy 'Pending' support,
--      and pending_verification_amount / available_to_pay outputs.
--   7. Updated Middleman payment SPs (sp_mc_order_payments_get, verify, reject)
--      adding legacy MM- (middleman_sales) support alongside ORD-MM (vp_sales).
--   8. New Farmer payment SPs (sp_farmer_order_payments_get, verify, reject)
--      supporting both farmer_my_sales and pre-OTP farmer_sell_products (FS-).
--
-- IMPORTANT:
--   - Do NOT auto-run against production without review.
--   - Uses explicit COLLATE utf8mb4_unicode_ci on cross-table string comparisons
--     to prevent MariaDB uca1400_ai_ci vs unicode_ci collation errors.
--   - Run AFTER existing schema tables exist (customer_payments, customer_payment_attempts).
--   - Run CustomerPaymentMetadataAndUniqueUtrMigration.sql separately AFTER
--     reviewing its read-only diagnostic queries.
-- ============================================================================

DELIMITER $$

-- ----------------------------------------------------------------------------
-- 1. Helper: Resolve an order strictly owned by the authenticated Customer
--    Never parses trailing digits from formatted codes.
--    Rejects ambiguous numeric IDs across multiple seller types (409).
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_customer_resolve_order_core`$$
CREATE PROCEDURE `sp_customer_resolve_order_core`(
    IN  p_customer_user_id      BIGINT,
    IN  p_order_identifier      VARCHAR(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    OUT o_found                 TINYINT(1),
    OUT o_ambiguous             TINYINT(1),
    OUT o_seller_type           VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    OUT o_seller_id             BIGINT,
    OUT o_seller_user_id        BIGINT,
    OUT o_seller_name           VARCHAR(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    OUT o_order_id              BIGINT,
    OUT o_order_code            VARCHAR(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    OUT o_sale_code             VARCHAR(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    OUT o_link_id               BIGINT,
    OUT o_vp_sale_id            BIGINT,
    OUT o_farmer_my_sale_id     BIGINT,
    OUT o_is_legacy_mm          TINYINT(1),
    OUT o_order_total           DECIMAL(18,2),
    OUT o_order_amount_received DECIMAL(18,2),
    OUT o_order_status          VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    OUT o_otp_status            VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    OUT o_payment_terms         VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    OUT o_order_payment_status  VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    OUT o_is_cancelled          TINYINT(1)
)
BEGIN
    DECLARE v_clean VARCHAR(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT TRIM(COALESCE(p_order_identifier, ''));
    DECLARE v_lower VARCHAR(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT LOWER(TRIM(COALESCE(p_order_identifier, '')));
    DECLARE v_is_numeric TINYINT(1) DEFAULT 0;
    DECLARE v_num_id BIGINT DEFAULT 0;
    DECLARE v_customer_code VARCHAR(40) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_disp_seller_type VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_disp_source_id BIGINT DEFAULT NULL;
    DECLARE v_match_vp INT DEFAULT 0;
    DECLARE v_match_fm INT DEFAULT 0;
    DECLARE v_match_mm INT DEFAULT 0;
    DECLARE v_total_matches INT DEFAULT 0;

    SET o_found = 0;
    SET o_ambiguous = 0;
    SET o_seller_type = NULL;
    SET o_seller_id = 0;
    SET o_seller_user_id = 0;
    SET o_seller_name = '';
    SET o_order_id = 0;
    SET o_order_code = '';
    SET o_sale_code = '';
    SET o_link_id = NULL;
    SET o_vp_sale_id = NULL;
    SET o_farmer_my_sale_id = NULL;
    SET o_is_legacy_mm = 0;
    SET o_order_total = 0.00;
    SET o_order_amount_received = 0.00;
    SET o_order_status = '';
    SET o_otp_status = '';
    SET o_payment_terms = NULL;
    SET o_order_payment_status = 'Unpaid';
    SET o_is_cancelled = 0;

    IF p_customer_user_id IS NOT NULL AND p_customer_user_id > 0 AND v_clean <> '' THEN
        SELECT COALESCE(TRIM(`CustomerCode`), '') COLLATE utf8mb4_unicode_ci
          INTO v_customer_code
          FROM `Customers`
         WHERE `UserId` = p_customer_user_id
         LIMIT 1;

        SET v_is_numeric = IF(v_clean REGEXP '^[0-9]+$', 1, 0);
        IF v_is_numeric = 1 THEN
            SET v_num_id = CAST(v_clean AS UNSIGNED);
        END IF;

        -- Step 1: Check per-customer display order code mapping (ORD-XXXX -> exact seller_type + source_order_id)
        IF v_is_numeric = 0 THEN
            SELECT
                TRIM(d.`seller_type`) COLLATE utf8mb4_unicode_ci,
                d.`source_order_id`
              INTO v_disp_seller_type, v_disp_source_id
              FROM `customer_display_order_codes` d
             WHERE d.`customer_user_id` = p_customer_user_id
               AND LOWER(TRIM(d.`display_order_code`)) COLLATE utf8mb4_unicode_ci = v_lower
             LIMIT 1;

            IF v_disp_seller_type IS NOT NULL AND v_disp_source_id IS NOT NULL THEN
                IF LOWER(v_disp_seller_type) = 'vendor' THEN
                    SELECT
                        1, 'Vendor', v.`vendor_id`, COALESCE(vn.`UserId`, 0),
                        COALESCE(NULLIF(TRIM(vp.`business_name`), ''), NULLIF(TRIM(vp.`owner_name`), ''), NULLIF(TRIM(vn.`VendorCode`), ''), CONCAT('Vendor #', v.`vendor_id`)),
                        v.`id`, v.`order_code`, v.`sale_code`, v.`id`, 0,
                        v.`total_amount`, v.`amount_received`, v.`order_status`, v.`otp_status`, v.`payment_terms`, v.`payment_status`
                      INTO
                        o_found, o_seller_type, o_seller_id, o_seller_user_id,
                        o_seller_name,
                        o_order_id, o_order_code, o_sale_code, o_vp_sale_id, o_is_legacy_mm,
                        o_order_total, o_order_amount_received, o_order_status, o_otp_status, o_payment_terms, o_order_payment_status
                      FROM `vp_sales` v
                      LEFT JOIN `Vendors` vn ON vn.`Id` = v.`vendor_id`
                      LEFT JOIN `vendor_profiles` vp ON vp.`vendor_id` = v.`vendor_id`
                     WHERE v.`id` = v_disp_source_id
                       AND v.`customer_user_id` = p_customer_user_id
                       AND v.`vendor_id` > 0
                       AND LOWER(COALESCE(v.`order_status`, '')) <> 'draft'
                     ORDER BY vp.`id` ASC
                     LIMIT 1;
                ELSEIF LOWER(v_disp_seller_type) = 'middleman' THEN
                    SELECT
                        1, 'Middleman', v.`middleman_id`, v.`middleman_id`,
                        COALESCE(NULLIF(TRIM(mp.`RegisteredBusinessName`), ''), NULLIF(TRIM(mp.`OwnerName`), ''), NULLIF(TRIM(mu.`FullName`), ''), CONCAT('Middleman #', v.`middleman_id`)),
                        v.`id`, COALESCE(NULLIF(TRIM(v.`order_code`), ''), v.`sale_code`), v.`sale_code`, v.`id`, 0,
                        v.`total_amount`, v.`amount_received`, v.`order_status`, v.`otp_status`, v.`payment_terms`, v.`payment_status`
                      INTO
                        o_found, o_seller_type, o_seller_id, o_seller_user_id,
                        o_seller_name,
                        o_order_id, o_order_code, o_sale_code, o_vp_sale_id, o_is_legacy_mm,
                        o_order_total, o_order_amount_received, o_order_status, o_otp_status, o_payment_terms, o_order_payment_status
                      FROM `vp_sales` v
                      LEFT JOIN `MiddlemanProfiles` mp ON mp.`UserId` = v.`middleman_id`
                      LEFT JOIN `Users` mu ON mu.`Id` = v.`middleman_id`
                     WHERE v.`id` = v_disp_source_id
                       AND v.`customer_user_id` = p_customer_user_id
                       AND v.`vendor_id` = 0
                       AND COALESCE(v.`middleman_id`, 0) > 0
                       AND LOWER(COALESCE(v.`order_status`, '')) <> 'draft'
                     LIMIT 1;

                    IF o_found = 0 THEN
                        SELECT
                            1, 'Middleman', ms.`middleman_id`, ms.`middleman_id`,
                            COALESCE(NULLIF(TRIM(mp.`RegisteredBusinessName`), ''), NULLIF(TRIM(mp.`OwnerName`), ''), NULLIF(TRIM(mu.`FullName`), ''), CONCAT('Middleman #', ms.`middleman_id`)),
                            ms.`id`, ms.`sale_code`, ms.`sale_code`, NULL, 1,
                            ms.`total_amount`, 0.00, ms.`status`, COALESCE(ms.`otp_status`, ''), NULL, 'Unpaid'
                          INTO
                            o_found, o_seller_type, o_seller_id, o_seller_user_id,
                            o_seller_name,
                            o_order_id, o_order_code, o_sale_code, o_vp_sale_id, o_is_legacy_mm,
                            o_order_total, o_order_amount_received, o_order_status, o_otp_status, o_payment_terms, o_order_payment_status
                          FROM `middleman_sales` ms
                          LEFT JOIN `MiddlemanProfiles` mp ON mp.`UserId` = ms.`middleman_id`
                          LEFT JOIN `Users` mu ON mu.`Id` = ms.`middleman_id`
                         WHERE ms.`id` = v_disp_source_id
                           AND LOWER(COALESCE(ms.`buyer_type`, '')) = 'customer'
                           AND LOWER(COALESCE(ms.`status`, '')) <> 'draft'
                           AND (
                               TRIM(COALESCE(ms.`buyer_id`, '')) COLLATE utf8mb4_unicode_ci = CAST(p_customer_user_id AS CHAR) COLLATE utf8mb4_unicode_ci
                               OR (v_customer_code <> '' AND LOWER(TRIM(COALESCE(ms.`buyer_id`, ''))) COLLATE utf8mb4_unicode_ci = LOWER(v_customer_code))
                           )
                         LIMIT 1;
                    END IF;
                ELSEIF LOWER(v_disp_seller_type) = 'farmer' THEN
                    SELECT
                        1, 'Farmer', fsp.`farmer_id`, COALESCE(f.`UserId`, 0),
                        COALESCE(NULLIF(TRIM(f.`FarmName`), ''), NULLIF(TRIM(fu.`FullName`), ''), CONCAT('Farmer #', fsp.`farmer_id`)),
                        fsp.`id`, COALESCE(NULLIF(TRIM(lnk.`order_code`), ''), fsp.`sale_code`), fsp.`sale_code`, lnk.`id`, lnk.`farmer_my_sale_id`,
                        COALESCE(fms.`total_revenue`, fsp.`total_amount`), 0.00,
                        COALESCE(NULLIF(TRIM(fms.`status`), ''), fsp.`status`),
                        COALESCE(fsp.`otp_status`, ''), NULL,
                        COALESCE(NULLIF(TRIM(fms.`payment_status`), ''), 'Unpaid')
                      INTO
                        o_found, o_seller_type, o_seller_id, o_seller_user_id,
                        o_seller_name,
                        o_order_id, o_order_code, o_sale_code, o_link_id, o_farmer_my_sale_id,
                        o_order_total, o_order_amount_received, o_order_status, o_otp_status, o_payment_terms, o_order_payment_status
                      FROM `customer_farmer_order_links` lnk
                      INNER JOIN `farmer_sell_products` fsp ON fsp.`id` = lnk.`farmer_sell_product_id`
                      LEFT JOIN `farmer_my_sales` fms ON (fms.`id` = lnk.`farmer_my_sale_id` OR (lnk.`farmer_my_sale_id` IS NULL AND fms.`sell_product_id` = fsp.`id`))
                      LEFT JOIN `Farmers` f ON f.`Id` = fsp.`farmer_id`
                      LEFT JOIN `Users` fu ON fu.`Id` = f.`UserId`
                     WHERE lnk.`customer_user_id` = p_customer_user_id
                       AND lnk.`farmer_sell_product_id` = v_disp_source_id
                       AND fsp.`is_active` = 1
                     ORDER BY fms.`id` DESC
                     LIMIT 1;
                END IF;
            END IF;
        END IF;

        -- Step 2: Prefix-scoped resolution for formatted codes
        IF o_found = 0 AND v_is_numeric = 0 THEN
            IF v_lower LIKE 'fs-%' THEN
                SELECT
                    1, 'Farmer', fsp.`farmer_id`, COALESCE(f.`UserId`, 0),
                    COALESCE(NULLIF(TRIM(f.`FarmName`), ''), NULLIF(TRIM(fu.`FullName`), ''), CONCAT('Farmer #', fsp.`farmer_id`)),
                    fsp.`id`, COALESCE(NULLIF(TRIM(lnk.`order_code`), ''), fsp.`sale_code`), fsp.`sale_code`, lnk.`id`, fms.`id`,
                    COALESCE(fms.`total_revenue`, fsp.`total_amount`), 0.00,
                    COALESCE(NULLIF(TRIM(fms.`status`), ''), fsp.`status`),
                    COALESCE(fsp.`otp_status`, ''), NULL,
                    COALESCE(NULLIF(TRIM(fms.`payment_status`), ''), 'Unpaid')
                  INTO
                    o_found, o_seller_type, o_seller_id, o_seller_user_id,
                    o_seller_name,
                    o_order_id, o_order_code, o_sale_code, o_link_id, o_farmer_my_sale_id,
                    o_order_total, o_order_amount_received, o_order_status, o_otp_status, o_payment_terms, o_order_payment_status
                  FROM `customer_farmer_order_links` lnk
                  INNER JOIN `farmer_sell_products` fsp ON fsp.`id` = lnk.`farmer_sell_product_id`
                  LEFT JOIN `farmer_my_sales` fms ON (fms.`id` = lnk.`farmer_my_sale_id` OR (lnk.`farmer_my_sale_id` IS NULL AND fms.`sell_product_id` = fsp.`id`))
                  LEFT JOIN `Farmers` f ON f.`Id` = fsp.`farmer_id`
                  LEFT JOIN `Users` fu ON fu.`Id` = f.`UserId`
                 WHERE lnk.`customer_user_id` = p_customer_user_id
                   AND fsp.`is_active` = 1
                   AND (
                       LOWER(TRIM(lnk.`order_code`)) COLLATE utf8mb4_unicode_ci = v_lower
                       OR LOWER(TRIM(fsp.`sale_code`)) COLLATE utf8mb4_unicode_ci = v_lower
                   )
                 ORDER BY fms.`id` DESC
                 LIMIT 1;
            ELSEIF v_lower LIKE 'mm-%' OR v_lower LIKE 'ord-mm-%' OR v_lower LIKE 'sale-mm-%' OR v_lower LIKE 'cus-sal-%' THEN
                -- Prefer vp_sales Middleman orders (ORD-MM- / SALE-MM-), then legacy middleman_sales (MM- / CUS-SAL-)
                SELECT
                    1, 'Middleman', v.`middleman_id`, v.`middleman_id`,
                    COALESCE(NULLIF(TRIM(mp.`RegisteredBusinessName`), ''), NULLIF(TRIM(mp.`OwnerName`), ''), NULLIF(TRIM(mu.`FullName`), ''), CONCAT('Middleman #', v.`middleman_id`)),
                    v.`id`, COALESCE(NULLIF(TRIM(v.`order_code`), ''), v.`sale_code`), v.`sale_code`, v.`id`, 0,
                    v.`total_amount`, v.`amount_received`, v.`order_status`, v.`otp_status`, v.`payment_terms`, v.`payment_status`
                  INTO
                    o_found, o_seller_type, o_seller_id, o_seller_user_id,
                    o_seller_name,
                    o_order_id, o_order_code, o_sale_code, o_vp_sale_id, o_is_legacy_mm,
                    o_order_total, o_order_amount_received, o_order_status, o_otp_status, o_payment_terms, o_order_payment_status
                  FROM `vp_sales` v
                  LEFT JOIN `MiddlemanProfiles` mp ON mp.`UserId` = v.`middleman_id`
                  LEFT JOIN `Users` mu ON mu.`Id` = v.`middleman_id`
                 WHERE v.`customer_user_id` = p_customer_user_id
                   AND v.`vendor_id` = 0
                   AND COALESCE(v.`middleman_id`, 0) > 0
                   AND LOWER(COALESCE(v.`order_status`, '')) <> 'draft'
                   AND (
                       LOWER(TRIM(COALESCE(v.`order_code`, ''))) COLLATE utf8mb4_unicode_ci = v_lower
                       OR LOWER(TRIM(COALESCE(v.`sale_code`, ''))) COLLATE utf8mb4_unicode_ci = v_lower
                   )
                 LIMIT 1;

                IF o_found = 0 THEN
                    SELECT
                        1, 'Middleman', ms.`middleman_id`, ms.`middleman_id`,
                        COALESCE(NULLIF(TRIM(mp.`RegisteredBusinessName`), ''), NULLIF(TRIM(mp.`OwnerName`), ''), NULLIF(TRIM(mu.`FullName`), ''), CONCAT('Middleman #', ms.`middleman_id`)),
                        ms.`id`, ms.`sale_code`, ms.`sale_code`, NULL, 1,
                        ms.`total_amount`, 0.00, ms.`status`, COALESCE(ms.`otp_status`, ''), NULL, 'Unpaid'
                      INTO
                        o_found, o_seller_type, o_seller_id, o_seller_user_id,
                        o_seller_name,
                        o_order_id, o_order_code, o_sale_code, o_vp_sale_id, o_is_legacy_mm,
                        o_order_total, o_order_amount_received, o_order_status, o_otp_status, o_payment_terms, o_order_payment_status
                      FROM `middleman_sales` ms
                      LEFT JOIN `MiddlemanProfiles` mp ON mp.`UserId` = ms.`middleman_id`
                      LEFT JOIN `Users` mu ON mu.`Id` = ms.`middleman_id`
                     WHERE LOWER(COALESCE(ms.`buyer_type`, '')) = 'customer'
                       AND LOWER(COALESCE(ms.`status`, '')) <> 'draft'
                       AND LOWER(TRIM(ms.`sale_code`)) COLLATE utf8mb4_unicode_ci = v_lower
                       AND (
                           TRIM(COALESCE(ms.`buyer_id`, '')) COLLATE utf8mb4_unicode_ci = CAST(p_customer_user_id AS CHAR) COLLATE utf8mb4_unicode_ci
                           OR (v_customer_code <> '' AND LOWER(TRIM(COALESCE(ms.`buyer_id`, ''))) COLLATE utf8mb4_unicode_ci = LOWER(v_customer_code))
                       )
                     LIMIT 1;
                END IF;
            ELSE
                -- Exact code lookup across vp_sales (ORD- / SALE- / any custom code), then farmer links, then middleman_sales
                SELECT
                    1,
                    IF(v.`vendor_id` = 0 AND COALESCE(v.`middleman_id`, 0) > 0, 'Middleman', 'Vendor'),
                    IF(v.`vendor_id` = 0 AND COALESCE(v.`middleman_id`, 0) > 0, v.`middleman_id`, v.`vendor_id`),
                    IF(v.`vendor_id` = 0 AND COALESCE(v.`middleman_id`, 0) > 0, v.`middleman_id`, COALESCE(vn.`UserId`, 0)),
                    IF(v.`vendor_id` = 0 AND COALESCE(v.`middleman_id`, 0) > 0,
                        COALESCE(NULLIF(TRIM(mp.`RegisteredBusinessName`), ''), NULLIF(TRIM(mp.`OwnerName`), ''), NULLIF(TRIM(mu.`FullName`), ''), CONCAT('Middleman #', v.`middleman_id`)),
                        COALESCE(NULLIF(TRIM(vp.`business_name`), ''), NULLIF(TRIM(vp.`owner_name`), ''), NULLIF(TRIM(vn.`VendorCode`), ''), CONCAT('Vendor #', v.`vendor_id`))
                    ),
                    v.`id`, COALESCE(NULLIF(TRIM(v.`order_code`), ''), v.`sale_code`), v.`sale_code`, v.`id`, 0,
                    v.`total_amount`, v.`amount_received`, v.`order_status`, v.`otp_status`, v.`payment_terms`, v.`payment_status`
                  INTO
                    o_found, o_seller_type, o_seller_id, o_seller_user_id,
                    o_seller_name,
                    o_order_id, o_order_code, o_sale_code, o_vp_sale_id, o_is_legacy_mm,
                    o_order_total, o_order_amount_received, o_order_status, o_otp_status, o_payment_terms, o_order_payment_status
                  FROM `vp_sales` v
                  LEFT JOIN `Vendors` vn ON vn.`Id` = v.`vendor_id` AND v.`vendor_id` > 0
                  LEFT JOIN `vendor_profiles` vp ON vp.`vendor_id` = v.`vendor_id` AND v.`vendor_id` > 0
                  LEFT JOIN `MiddlemanProfiles` mp ON mp.`UserId` = v.`middleman_id` AND v.`vendor_id` = 0
                  LEFT JOIN `Users` mu ON mu.`Id` = v.`middleman_id` AND v.`vendor_id` = 0
                 WHERE v.`customer_user_id` = p_customer_user_id
                   AND LOWER(COALESCE(v.`order_status`, '')) <> 'draft'
                   AND (
                       LOWER(TRIM(COALESCE(v.`order_code`, ''))) COLLATE utf8mb4_unicode_ci = v_lower
                       OR LOWER(TRIM(COALESCE(v.`sale_code`, ''))) COLLATE utf8mb4_unicode_ci = v_lower
                   )
                 ORDER BY vp.`id` ASC
                 LIMIT 1;
            END IF;
        END IF;

        -- Step 3: Exact numeric ID with cross-seller collision protection
        IF o_found = 0 AND v_is_numeric = 1 AND v_num_id > 0 THEN
            SELECT COUNT(*) INTO v_match_vp
              FROM `vp_sales` v
             WHERE v.`id` = v_num_id
               AND v.`customer_user_id` = p_customer_user_id
               AND LOWER(COALESCE(v.`order_status`, '')) <> 'draft';

            SELECT COUNT(*) INTO v_match_fm
              FROM `customer_farmer_order_links` lnk
              INNER JOIN `farmer_sell_products` fsp ON fsp.`id` = lnk.`farmer_sell_product_id`
             WHERE lnk.`customer_user_id` = p_customer_user_id
               AND lnk.`farmer_sell_product_id` = v_num_id
               AND fsp.`is_active` = 1;

            SELECT COUNT(*) INTO v_match_mm
              FROM `middleman_sales` ms
             WHERE ms.`id` = v_num_id
               AND LOWER(COALESCE(ms.`buyer_type`, '')) = 'customer'
               AND LOWER(COALESCE(ms.`status`, '')) <> 'draft'
               AND (
                   TRIM(COALESCE(ms.`buyer_id`, '')) COLLATE utf8mb4_unicode_ci = CAST(p_customer_user_id AS CHAR) COLLATE utf8mb4_unicode_ci
                   OR (v_customer_code <> '' AND LOWER(TRIM(COALESCE(ms.`buyer_id`, ''))) COLLATE utf8mb4_unicode_ci = LOWER(v_customer_code))
               );

            SET v_total_matches = (IF(v_match_vp > 0, 1, 0)) + (IF(v_match_fm > 0, 1, 0)) + (IF(v_match_mm > 0, 1, 0));

            IF v_total_matches > 1 THEN
                SET o_ambiguous = 1;
            ELSEIF v_match_vp > 0 THEN
                SELECT
                    1,
                    IF(v.`vendor_id` = 0 AND COALESCE(v.`middleman_id`, 0) > 0, 'Middleman', 'Vendor'),
                    IF(v.`vendor_id` = 0 AND COALESCE(v.`middleman_id`, 0) > 0, v.`middleman_id`, v.`vendor_id`),
                    IF(v.`vendor_id` = 0 AND COALESCE(v.`middleman_id`, 0) > 0, v.`middleman_id`, COALESCE(vn.`UserId`, 0)),
                    IF(v.`vendor_id` = 0 AND COALESCE(v.`middleman_id`, 0) > 0,
                        COALESCE(NULLIF(TRIM(mp.`RegisteredBusinessName`), ''), NULLIF(TRIM(mp.`OwnerName`), ''), NULLIF(TRIM(mu.`FullName`), ''), CONCAT('Middleman #', v.`middleman_id`)),
                        COALESCE(NULLIF(TRIM(vp.`business_name`), ''), NULLIF(TRIM(vp.`owner_name`), ''), NULLIF(TRIM(vn.`VendorCode`), ''), CONCAT('Vendor #', v.`vendor_id`))
                    ),
                    v.`id`, COALESCE(NULLIF(TRIM(v.`order_code`), ''), v.`sale_code`), v.`sale_code`, v.`id`, 0,
                    v.`total_amount`, v.`amount_received`, v.`order_status`, v.`otp_status`, v.`payment_terms`, v.`payment_status`
                  INTO
                    o_found, o_seller_type, o_seller_id, o_seller_user_id,
                    o_seller_name,
                    o_order_id, o_order_code, o_sale_code, o_vp_sale_id, o_is_legacy_mm,
                    o_order_total, o_order_amount_received, o_order_status, o_otp_status, o_payment_terms, o_order_payment_status
                  FROM `vp_sales` v
                  LEFT JOIN `Vendors` vn ON vn.`Id` = v.`vendor_id` AND v.`vendor_id` > 0
                  LEFT JOIN `vendor_profiles` vp ON vp.`vendor_id` = v.`vendor_id` AND v.`vendor_id` > 0
                  LEFT JOIN `MiddlemanProfiles` mp ON mp.`UserId` = v.`middleman_id` AND v.`vendor_id` = 0
                  LEFT JOIN `Users` mu ON mu.`Id` = v.`middleman_id` AND v.`vendor_id` = 0
                 WHERE v.`id` = v_num_id
                   AND v.`customer_user_id` = p_customer_user_id
                   AND LOWER(COALESCE(v.`order_status`, '')) <> 'draft'
                 ORDER BY vp.`id` ASC
                 LIMIT 1;
            ELSEIF v_match_fm > 0 THEN
                SELECT
                    1, 'Farmer', fsp.`farmer_id`, COALESCE(f.`UserId`, 0),
                    COALESCE(NULLIF(TRIM(f.`FarmName`), ''), NULLIF(TRIM(fu.`FullName`), ''), CONCAT('Farmer #', fsp.`farmer_id`)),
                    fsp.`id`, COALESCE(NULLIF(TRIM(lnk.`order_code`), ''), fsp.`sale_code`), fsp.`sale_code`, lnk.`id`, fms.`id`,
                    COALESCE(fms.`total_revenue`, fsp.`total_amount`), 0.00,
                    COALESCE(NULLIF(TRIM(fms.`status`), ''), fsp.`status`),
                    COALESCE(fsp.`otp_status`, ''), NULL,
                    COALESCE(NULLIF(TRIM(fms.`payment_status`), ''), 'Unpaid')
                  INTO
                    o_found, o_seller_type, o_seller_id, o_seller_user_id,
                    o_seller_name,
                    o_order_id, o_order_code, o_sale_code, o_link_id, o_farmer_my_sale_id,
                    o_order_total, o_order_amount_received, o_order_status, o_otp_status, o_payment_terms, o_order_payment_status
                  FROM `customer_farmer_order_links` lnk
                  INNER JOIN `farmer_sell_products` fsp ON fsp.`id` = lnk.`farmer_sell_product_id`
                  LEFT JOIN `farmer_my_sales` fms ON (fms.`id` = lnk.`farmer_my_sale_id` OR (lnk.`farmer_my_sale_id` IS NULL AND fms.`sell_product_id` = fsp.`id`))
                  LEFT JOIN `Farmers` f ON f.`Id` = fsp.`farmer_id`
                  LEFT JOIN `Users` fu ON fu.`Id` = f.`UserId`
                 WHERE lnk.`customer_user_id` = p_customer_user_id
                   AND lnk.`farmer_sell_product_id` = v_num_id
                   AND fsp.`is_active` = 1
                 ORDER BY fms.`id` DESC
                 LIMIT 1;
            ELSEIF v_match_mm > 0 THEN
                SELECT
                    1, 'Middleman', ms.`middleman_id`, ms.`middleman_id`,
                    COALESCE(NULLIF(TRIM(mp.`RegisteredBusinessName`), ''), NULLIF(TRIM(mp.`OwnerName`), ''), NULLIF(TRIM(mu.`FullName`), ''), CONCAT('Middleman #', ms.`middleman_id`)),
                    ms.`id`, ms.`sale_code`, ms.`sale_code`, NULL, 1,
                    ms.`total_amount`, 0.00, ms.`status`, COALESCE(ms.`otp_status`, ''), NULL, 'Unpaid'
                  INTO
                    o_found, o_seller_type, o_seller_id, o_seller_user_id,
                    o_seller_name,
                    o_order_id, o_order_code, o_sale_code, o_vp_sale_id, o_is_legacy_mm,
                    o_order_total, o_order_amount_received, o_order_status, o_otp_status, o_payment_terms, o_order_payment_status
                  FROM `middleman_sales` ms
                  LEFT JOIN `MiddlemanProfiles` mp ON mp.`UserId` = ms.`middleman_id`
                  LEFT JOIN `Users` mu ON mu.`Id` = ms.`middleman_id`
                 WHERE ms.`id` = v_num_id
                   AND LOWER(COALESCE(ms.`buyer_type`, '')) = 'customer'
                   AND LOWER(COALESCE(ms.`status`, '')) <> 'draft'
                   AND (
                       TRIM(COALESCE(ms.`buyer_id`, '')) COLLATE utf8mb4_unicode_ci = CAST(p_customer_user_id AS CHAR) COLLATE utf8mb4_unicode_ci
                       OR (v_customer_code <> '' AND LOWER(TRIM(COALESCE(ms.`buyer_id`, ''))) COLLATE utf8mb4_unicode_ci = LOWER(v_customer_code))
                   )
                 LIMIT 1;
            END IF;
        END IF;

        IF o_found = 1 THEN
            SET o_is_cancelled = IF(
                LOWER(TRIM(COALESCE(o_order_status, ''))) IN ('cancelled', 'canceled', 'rejected')
                OR LOWER(TRIM(COALESCE(o_otp_status, ''))) IN ('cancelled', 'canceled', 'rejected'),
                1, 0
            );
        END IF;
    END IF;
END$$

-- ----------------------------------------------------------------------------
-- 2. Customer Payment Summary & Attempt History
--    GET /api/v1/customer/orders/{id}/payments
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_customer_order_payments_get`$$
CREATE PROCEDURE `sp_customer_order_payments_get`(
    IN p_customer_user_id BIGINT,
    IN p_order_identifier VARCHAR(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
)
BEGIN
    DECLARE v_found TINYINT(1) DEFAULT 0;
    DECLARE v_ambiguous TINYINT(1) DEFAULT 0;
    DECLARE v_seller_type VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_seller_id BIGINT DEFAULT 0;
    DECLARE v_seller_user_id BIGINT DEFAULT 0;
    DECLARE v_seller_name VARCHAR(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_order_id BIGINT DEFAULT 0;
    DECLARE v_order_code VARCHAR(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_sale_code VARCHAR(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_link_id BIGINT DEFAULT NULL;
    DECLARE v_vp_sale_id BIGINT DEFAULT NULL;
    DECLARE v_farmer_my_sale_id BIGINT DEFAULT NULL;
    DECLARE v_is_legacy_mm TINYINT(1) DEFAULT 0;
    DECLARE v_order_total DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_order_amt_received DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_order_status VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_otp_status VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_payment_terms VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_order_pay_status VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_is_cancelled TINYINT(1) DEFAULT 0;

    DECLARE v_payment_id BIGINT DEFAULT NULL;
    DECLARE v_payment_method VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_payment_mode VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT 'Full';
    DECLARE v_cp_status VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_cp_amount DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_legacy_baseline DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_cutoff_attempt_id INT DEFAULT NULL;

    DECLARE v_zero_amt_count INT DEFAULT 0;
    DECLARE v_nonzero_count INT DEFAULT 0;
    DECLARE v_verified_attempts DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_pending_amount DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_rejected_count INT DEFAULT 0;
    DECLARE v_verified_paid DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_remaining_balance DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_available_to_pay DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_resolved_method VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_resolved_status VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT 'Unpaid';
    DECLARE v_can_make_payment TINYINT(1) DEFAULT 0;
    DECLARE v_restriction_reason VARCHAR(255) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL;

    CALL `sp_customer_resolve_order_core`(
        p_customer_user_id, p_order_identifier,
        v_found, v_ambiguous, v_seller_type, v_seller_id, v_seller_user_id, v_seller_name,
        v_order_id, v_order_code, v_sale_code, v_link_id, v_vp_sale_id, v_farmer_my_sale_id,
        v_is_legacy_mm, v_order_total, v_order_amt_received, v_order_status, v_otp_status,
        v_payment_terms, v_order_pay_status, v_is_cancelled
    );

    IF v_ambiguous = 1 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '409|Ambiguous numeric order ID across multiple seller types. Please specify the full order code.';
    END IF;
    IF v_found = 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '404|Order not found.';
    END IF;

    SELECT
        cp.`id`,
        NULLIF(TRIM(cp.`payment_method`), '') COLLATE utf8mb4_unicode_ci,
        COALESCE(NULLIF(TRIM(cp.`payment_mode`), ''), 'Full') COLLATE utf8mb4_unicode_ci,
        NULLIF(TRIM(cp.`payment_status`), '') COLLATE utf8mb4_unicode_ci,
        COALESCE(cp.`amount`, 0.00),
        COALESCE(cp.`legacy_confirmed_baseline`, 0.00),
        cp.`baseline_cutoff_attempt_id`
      INTO
        v_payment_id, v_payment_method, v_payment_mode, v_cp_status,
        v_cp_amount, v_legacy_baseline, v_cutoff_attempt_id
      FROM `customer_payments` cp
     WHERE cp.`customer_user_id` = p_customer_user_id
       AND LOWER(TRIM(cp.`seller_type`)) COLLATE utf8mb4_unicode_ci = LOWER(v_seller_type)
       AND (
           LOWER(TRIM(cp.`order_code`)) COLLATE utf8mb4_unicode_ci = LOWER(v_order_code)
           OR (v_sale_code <> '' AND LOWER(TRIM(cp.`order_code`)) COLLATE utf8mb4_unicode_ci = LOWER(v_sale_code))
           OR (v_vp_sale_id IS NOT NULL AND cp.`sale_id` = v_vp_sale_id)
           OR (v_link_id IS NOT NULL AND cp.`customer_farmer_order_link_id` = v_link_id)
           OR (v_farmer_my_sale_id IS NOT NULL AND v_seller_type = 'Farmer' AND cp.`sale_id` = v_farmer_my_sale_id)
       )
     ORDER BY cp.`updated_at` DESC, cp.`id` DESC
     LIMIT 1;

    IF v_payment_id IS NOT NULL THEN
        SELECT
            SUM(CASE WHEN `amount` <= 0.00 THEN 1 ELSE 0 END),
            SUM(CASE WHEN `amount` > 0.00 THEN 1 ELSE 0 END)
          INTO v_zero_amt_count, v_nonzero_count
          FROM `customer_payment_attempts`
         WHERE `customer_payment_id` = v_payment_id;

        SET v_zero_amt_count = COALESCE(v_zero_amt_count, 0);
        SET v_nonzero_count = COALESCE(v_nonzero_count, 0);

        SELECT
            COALESCE(SUM(CASE
                WHEN LOWER(TRIM(`attempt_status`)) = 'verified'
                 AND (v_cutoff_attempt_id IS NULL OR `id` > v_cutoff_attempt_id)
                THEN CASE
                    WHEN `amount` > 0.00 THEN `amount`
                    WHEN v_zero_amt_count = 1 AND v_nonzero_count = 0 AND v_cp_amount > 0.00 THEN v_cp_amount
                    WHEN v_zero_amt_count = 1 AND v_nonzero_count = 0 THEN GREATEST(0.00, v_order_total)
                    ELSE 0.00
                END
                ELSE 0.00 END), 0.00),
            COALESCE(SUM(CASE
                WHEN v_is_cancelled = 0 AND LOWER(TRIM(`attempt_status`)) IN ('pending verification', 'pending')
                THEN CASE
                    WHEN `amount` > 0.00 THEN `amount`
                    WHEN v_zero_amt_count = 1 AND v_nonzero_count = 0 AND v_cp_amount > 0.00 THEN v_cp_amount
                    WHEN v_zero_amt_count = 1 AND v_nonzero_count = 0 THEN GREATEST(0.00, v_order_total)
                    ELSE 0.00
                END
                ELSE 0.00 END), 0.00),
            COALESCE(SUM(CASE WHEN LOWER(TRIM(`attempt_status`)) = 'rejected' THEN 1 ELSE 0 END), 0)
          INTO v_verified_attempts, v_pending_amount, v_rejected_count
          FROM `customer_payment_attempts`
         WHERE `customer_payment_id` = v_payment_id;

        SET v_verified_paid = COALESCE(v_legacy_baseline, 0.00) + COALESCE(v_verified_attempts, 0.00);
        IF v_verified_paid <= 0.00 AND v_order_amt_received > 0.00 THEN
            SET v_verified_paid = v_order_amt_received;
        END IF;
    ELSE
        SET v_verified_paid = COALESCE(v_order_amt_received, 0.00);
        SET v_pending_amount = 0.00;
        SET v_rejected_count = 0;
    END IF;

    SET v_verified_paid = LEAST(GREATEST(0.00, v_order_total), GREATEST(0.00, v_verified_paid));
    SET v_remaining_balance = IF(v_is_cancelled = 1, 0.00, GREATEST(0.00, v_order_total - v_verified_paid));
    SET v_available_to_pay = IF(v_is_cancelled = 1, 0.00, GREATEST(0.00, v_order_total - v_verified_paid - v_pending_amount));

    -- Resolve canonical payment method without guessing COD on Farmer/legacy MM orders
    IF v_payment_method IS NOT NULL THEN
        SET v_resolved_method = v_payment_method;
    ELSEIF v_payment_terms IS NOT NULL THEN
        IF LOWER(TRIM(v_payment_terms)) = 'cod' OR LOWER(v_payment_terms) LIKE '%cash on delivery%' THEN
            SET v_resolved_method = 'COD';
        ELSEIF LOWER(TRIM(v_payment_terms)) = 'banktransfer' OR LOWER(v_payment_terms) LIKE '%bank transfer%' THEN
            SET v_resolved_method = 'BankTransfer';
        ELSEIF LOWER(TRIM(v_payment_terms)) = 'upi' THEN
            SET v_resolved_method = 'UPI';
        END IF;
    END IF;

    IF v_is_cancelled = 1 THEN
        SET v_resolved_status = 'Cancelled';
        SET v_can_make_payment = 0;
        SET v_restriction_reason = 'Cannot submit payment for a cancelled or rejected order.';
    ELSEIF v_verified_paid >= v_order_total AND v_order_total > 0.00 THEN
        SET v_resolved_status = 'Paid';
        SET v_can_make_payment = 0;
        SET v_restriction_reason = 'This order is already paid in full.';
    ELSEIF v_verified_paid > 0.00 THEN
        SET v_resolved_status = 'Partially Paid';
        IF UPPER(COALESCE(v_resolved_method, '')) = 'COD' THEN
            SET v_can_make_payment = 0;
            SET v_restriction_reason = 'Cash on Delivery orders do not accept online or partial UTR payments.';
        ELSEIF v_available_to_pay <= 0.00 THEN
            SET v_can_make_payment = 0;
            SET v_restriction_reason = 'Full remaining balance is already pending seller verification.';
        ELSE
            SET v_can_make_payment = 1;
        END IF;
    ELSEIF UPPER(COALESCE(v_resolved_method, '')) = 'COD' THEN
        SET v_resolved_status = COALESCE(v_cp_status, v_order_pay_status, 'Unpaid');
        SET v_can_make_payment = 0;
        SET v_restriction_reason = 'Cash on Delivery orders do not accept online or partial UTR payments.';
    ELSEIF v_pending_amount > 0.00 THEN
        SET v_resolved_status = 'Pending Verification';
        IF v_available_to_pay <= 0.00 THEN
            SET v_can_make_payment = 0;
            SET v_restriction_reason = 'Full remaining balance is already pending seller verification.';
        ELSE
            SET v_can_make_payment = 1;
        END IF;
    ELSEIF v_rejected_count > 0 THEN
        SET v_resolved_status = 'Rejected';
        SET v_can_make_payment = 1;
    ELSE
        SET v_resolved_status = COALESCE(NULLIF(v_cp_status, ''), NULLIF(v_order_pay_status, ''), 'Unpaid');
        IF LOWER(v_resolved_status) = 'partial' THEN
            SET v_resolved_status = 'Partially Paid';
        END IF;
        SET v_can_make_payment = IF(v_available_to_pay > 0.00, 1, 0);
        IF v_can_make_payment = 0 THEN
            SET v_restriction_reason = 'No remaining balance is payable for this order.';
        END IF;
    END IF;

    -- Result Set 1: Summary
    SELECT
        v_order_id AS `order_id`,
        v_order_code AS `order_code`,
        v_seller_id AS `seller_id`,
        v_seller_type AS `seller_type`,
        v_seller_name AS `seller_name`,
        v_order_total AS `order_total`,
        v_verified_paid AS `verified_paid_amount`,
        v_pending_amount AS `pending_verification_amount`,
        v_remaining_balance AS `remaining_balance`,
        v_available_to_pay AS `available_to_pay`,
        v_resolved_method AS `payment_method`,
        IF(v_payment_mode = 'Partial' OR (v_verified_paid > 0.00 AND v_verified_paid < v_order_total) OR (v_pending_amount > 0.00 AND v_pending_amount < v_order_total), 'Partial', 'Full') AS `payment_mode`,
        v_resolved_status AS `payment_status`,
        v_can_make_payment AS `can_make_payment`,
        v_restriction_reason AS `payment_restriction_reason`;

    -- Result Set 2: Attempts
    SELECT
        a.`id` AS `attempt_id`,
        a.`attempt_number`,
        CASE
            WHEN a.`amount` > 0.00 THEN a.`amount`
            WHEN v_zero_amt_count = 1 AND v_nonzero_count = 0 AND v_cp_amount > 0.00 THEN v_cp_amount
            WHEN v_zero_amt_count = 1 AND v_nonzero_count = 0 THEN GREATEST(0.00, v_order_total)
            ELSE 0.00
        END AS `amount`,
        a.`payment_method`,
        a.`transaction_reference`,
        a.`transaction_date`,
        a.`submitted_at`,
        IF(LOWER(TRIM(a.`attempt_status`)) = 'pending', 'Pending Verification', a.`attempt_status`) AS `verification_status`,
        IF(LOWER(TRIM(a.`attempt_status`)) = 'verified', a.`reviewed_at`, NULL) AS `verified_at`,
        IF(LOWER(TRIM(a.`attempt_status`)) = 'rejected', a.`reviewed_at`, NULL) AS `rejected_at`,
        a.`rejection_reason`,
        a.`attempt_source`
      FROM `customer_payment_attempts` a
     WHERE v_payment_id IS NOT NULL
       AND a.`customer_payment_id` = v_payment_id
     ORDER BY a.`attempt_number` DESC, a.`id` DESC;
END$$

-- ----------------------------------------------------------------------------
-- 3. Customer Payment Details (Seller UPI / QR / Bank + Accurate Remaining Balance)
--    GET /api/v1/customer/orders/{id}/payment-details
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_customer_order_payment_details_get`$$
CREATE PROCEDURE `sp_customer_order_payment_details_get`(
    IN p_customer_user_id BIGINT,
    IN p_order_identifier VARCHAR(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
)
BEGIN
    DECLARE v_found TINYINT(1) DEFAULT 0;
    DECLARE v_ambiguous TINYINT(1) DEFAULT 0;
    DECLARE v_seller_type VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_seller_id BIGINT DEFAULT 0;
    DECLARE v_seller_user_id BIGINT DEFAULT 0;
    DECLARE v_seller_name VARCHAR(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_order_id BIGINT DEFAULT 0;
    DECLARE v_order_code VARCHAR(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_sale_code VARCHAR(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_link_id BIGINT DEFAULT NULL;
    DECLARE v_vp_sale_id BIGINT DEFAULT NULL;
    DECLARE v_farmer_my_sale_id BIGINT DEFAULT NULL;
    DECLARE v_is_legacy_mm TINYINT(1) DEFAULT 0;
    DECLARE v_order_total DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_order_amt_received DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_order_status VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_otp_status VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_payment_terms VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_order_pay_status VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_is_cancelled TINYINT(1) DEFAULT 0;

    DECLARE v_payment_id BIGINT DEFAULT NULL;
    DECLARE v_payment_method VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_payment_mode VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT 'Full';
    DECLARE v_cp_status VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_cp_amount DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_legacy_baseline DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_cutoff_attempt_id INT DEFAULT NULL;
    DECLARE v_zero_amt_count INT DEFAULT 0;
    DECLARE v_nonzero_count INT DEFAULT 0;
    DECLARE v_verified_attempts DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_pending_amount DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_verified_paid DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_remaining_balance DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_available_to_pay DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_resolved_method VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_resolved_status VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT 'Unpaid';
    DECLARE v_can_make_payment TINYINT(1) DEFAULT 0;
    DECLARE v_restriction_reason VARCHAR(255) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL;

    DECLARE v_upi_id VARCHAR(255) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_account_holder VARCHAR(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_bank_name VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_branch_name VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_account_number VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_ifsc_code VARCHAR(25) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_vendor_profile_id BIGINT DEFAULT NULL;

    CALL `sp_customer_resolve_order_core`(
        p_customer_user_id, p_order_identifier,
        v_found, v_ambiguous, v_seller_type, v_seller_id, v_seller_user_id, v_seller_name,
        v_order_id, v_order_code, v_sale_code, v_link_id, v_vp_sale_id, v_farmer_my_sale_id,
        v_is_legacy_mm, v_order_total, v_order_amt_received, v_order_status, v_otp_status,
        v_payment_terms, v_order_pay_status, v_is_cancelled
    );

    IF v_ambiguous = 1 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '409|Ambiguous numeric order ID across multiple seller types. Please specify the full order code.';
    END IF;
    IF v_found = 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '404|Order not found.';
    END IF;

    SELECT
        cp.`id`,
        NULLIF(TRIM(cp.`payment_method`), '') COLLATE utf8mb4_unicode_ci,
        COALESCE(NULLIF(TRIM(cp.`payment_mode`), ''), 'Full') COLLATE utf8mb4_unicode_ci,
        NULLIF(TRIM(cp.`payment_status`), '') COLLATE utf8mb4_unicode_ci,
        COALESCE(cp.`amount`, 0.00),
        COALESCE(cp.`legacy_confirmed_baseline`, 0.00),
        cp.`baseline_cutoff_attempt_id`
      INTO
        v_payment_id, v_payment_method, v_payment_mode, v_cp_status,
        v_cp_amount, v_legacy_baseline, v_cutoff_attempt_id
      FROM `customer_payments` cp
     WHERE cp.`customer_user_id` = p_customer_user_id
       AND LOWER(TRIM(cp.`seller_type`)) COLLATE utf8mb4_unicode_ci = LOWER(v_seller_type)
       AND (
           LOWER(TRIM(cp.`order_code`)) COLLATE utf8mb4_unicode_ci = LOWER(v_order_code)
           OR (v_sale_code <> '' AND LOWER(TRIM(cp.`order_code`)) COLLATE utf8mb4_unicode_ci = LOWER(v_sale_code))
           OR (v_vp_sale_id IS NOT NULL AND cp.`sale_id` = v_vp_sale_id)
           OR (v_link_id IS NOT NULL AND cp.`customer_farmer_order_link_id` = v_link_id)
           OR (v_farmer_my_sale_id IS NOT NULL AND v_seller_type = 'Farmer' AND cp.`sale_id` = v_farmer_my_sale_id)
       )
     ORDER BY cp.`updated_at` DESC, cp.`id` DESC
     LIMIT 1;

    IF v_payment_id IS NOT NULL THEN
        SELECT
            SUM(CASE WHEN `amount` <= 0.00 THEN 1 ELSE 0 END),
            SUM(CASE WHEN `amount` > 0.00 THEN 1 ELSE 0 END)
          INTO v_zero_amt_count, v_nonzero_count
          FROM `customer_payment_attempts`
         WHERE `customer_payment_id` = v_payment_id;

        SET v_zero_amt_count = COALESCE(v_zero_amt_count, 0);
        SET v_nonzero_count = COALESCE(v_nonzero_count, 0);

        SELECT
            COALESCE(SUM(CASE
                WHEN LOWER(TRIM(`attempt_status`)) = 'verified'
                 AND (v_cutoff_attempt_id IS NULL OR `id` > v_cutoff_attempt_id)
                THEN CASE
                    WHEN `amount` > 0.00 THEN `amount`
                    WHEN v_zero_amt_count = 1 AND v_nonzero_count = 0 AND v_cp_amount > 0.00 THEN v_cp_amount
                    WHEN v_zero_amt_count = 1 AND v_nonzero_count = 0 THEN GREATEST(0.00, v_order_total)
                    ELSE 0.00
                END
                ELSE 0.00 END), 0.00),
            COALESCE(SUM(CASE
                WHEN v_is_cancelled = 0 AND LOWER(TRIM(`attempt_status`)) IN ('pending verification', 'pending')
                THEN CASE
                    WHEN `amount` > 0.00 THEN `amount`
                    WHEN v_zero_amt_count = 1 AND v_nonzero_count = 0 AND v_cp_amount > 0.00 THEN v_cp_amount
                    WHEN v_zero_amt_count = 1 AND v_nonzero_count = 0 THEN GREATEST(0.00, v_order_total)
                    ELSE 0.00
                END
                ELSE 0.00 END), 0.00)
          INTO v_verified_attempts, v_pending_amount
          FROM `customer_payment_attempts`
         WHERE `customer_payment_id` = v_payment_id;

        SET v_verified_paid = COALESCE(v_legacy_baseline, 0.00) + COALESCE(v_verified_attempts, 0.00);
        IF v_verified_paid <= 0.00 AND v_order_amt_received > 0.00 THEN
            SET v_verified_paid = v_order_amt_received;
        END IF;
    ELSE
        SET v_verified_paid = COALESCE(v_order_amt_received, 0.00);
        SET v_pending_amount = 0.00;
    END IF;

    SET v_verified_paid = LEAST(GREATEST(0.00, v_order_total), GREATEST(0.00, v_verified_paid));
    SET v_remaining_balance = IF(v_is_cancelled = 1, 0.00, GREATEST(0.00, v_order_total - v_verified_paid));
    SET v_available_to_pay = IF(v_is_cancelled = 1, 0.00, GREATEST(0.00, v_order_total - v_verified_paid - v_pending_amount));

    IF v_payment_method IS NOT NULL THEN
        SET v_resolved_method = v_payment_method;
    ELSEIF v_payment_terms IS NOT NULL THEN
        IF LOWER(TRIM(v_payment_terms)) = 'cod' OR LOWER(v_payment_terms) LIKE '%cash on delivery%' THEN
            SET v_resolved_method = 'COD';
        ELSEIF LOWER(TRIM(v_payment_terms)) = 'banktransfer' OR LOWER(v_payment_terms) LIKE '%bank transfer%' THEN
            SET v_resolved_method = 'BankTransfer';
        ELSEIF LOWER(TRIM(v_payment_terms)) = 'upi' THEN
            SET v_resolved_method = 'UPI';
        END IF;
    END IF;

    IF v_is_cancelled = 1 THEN
        SET v_resolved_status = 'Cancelled';
        SET v_can_make_payment = 0;
        SET v_restriction_reason = 'Cannot submit payment for a cancelled or rejected order.';
    ELSEIF v_verified_paid >= v_order_total AND v_order_total > 0.00 THEN
        SET v_resolved_status = 'Paid';
        SET v_can_make_payment = 0;
        SET v_restriction_reason = 'This order is already paid in full.';
    ELSEIF v_verified_paid > 0.00 THEN
        SET v_resolved_status = 'Partially Paid';
        IF UPPER(COALESCE(v_resolved_method, '')) = 'COD' THEN
            SET v_can_make_payment = 0;
            SET v_restriction_reason = 'Cash on Delivery orders do not accept online or partial UTR payments.';
        ELSEIF v_available_to_pay <= 0.00 THEN
            SET v_can_make_payment = 0;
            SET v_restriction_reason = 'Full remaining balance is already pending seller verification.';
        ELSE
            SET v_can_make_payment = 1;
        END IF;
    ELSEIF UPPER(COALESCE(v_resolved_method, '')) = 'COD' THEN
        SET v_resolved_status = COALESCE(v_cp_status, v_order_pay_status, 'Unpaid');
        SET v_can_make_payment = 0;
        SET v_restriction_reason = 'Cash on Delivery orders do not accept online or partial UTR payments.';
    ELSEIF v_pending_amount > 0.00 THEN
        SET v_resolved_status = 'Pending Verification';
        IF v_available_to_pay <= 0.00 THEN
            SET v_can_make_payment = 0;
            SET v_restriction_reason = 'Full remaining balance is already pending seller verification.';
        ELSE
            SET v_can_make_payment = 1;
        END IF;
    ELSE
        SET v_resolved_status = COALESCE(NULLIF(v_cp_status, ''), NULLIF(v_order_pay_status, ''), 'Unpaid');
        SET v_can_make_payment = IF(v_available_to_pay > 0.00, 1, 0);
        IF v_can_make_payment = 0 THEN
            SET v_restriction_reason = 'No remaining balance is payable for this order.';
        END IF;
    END IF;

    -- Fetch Seller-specific UPI & bank details
    IF v_seller_type = 'Vendor' THEN
        SELECT vp.`id`
          INTO v_vendor_profile_id
          FROM `vendor_profiles` vp
         WHERE vp.`vendor_id` = v_seller_id
         ORDER BY vp.`id` ASC
         LIMIT 1;

        IF v_vendor_profile_id IS NOT NULL THEN
            SELECT
                NULLIF(TRIM(b.`upi_id`), '') COLLATE utf8mb4_unicode_ci,
                NULLIF(TRIM(b.`account_holder_name`), '') COLLATE utf8mb4_unicode_ci,
                NULLIF(TRIM(b.`bank_name`), '') COLLATE utf8mb4_unicode_ci,
                NULLIF(TRIM(b.`branch_name`), '') COLLATE utf8mb4_unicode_ci,
                NULLIF(TRIM(b.`account_number`), '') COLLATE utf8mb4_unicode_ci,
                NULLIF(TRIM(b.`ifsc_code`), '') COLLATE utf8mb4_unicode_ci
              INTO v_upi_id, v_account_holder, v_bank_name, v_branch_name, v_account_number, v_ifsc_code
              FROM `vendor_bank_accounts` b
             WHERE b.`vendor_profile_id` = v_vendor_profile_id
             ORDER BY b.`is_primary` DESC, b.`id` ASC
             LIMIT 1;
        END IF;
    ELSEIF v_seller_type = 'Farmer' THEN
        SELECT
            NULLIF(TRIM(fb.`UpiId`), '') COLLATE utf8mb4_unicode_ci,
            NULLIF(TRIM(fb.`AccountHolderName`), '') COLLATE utf8mb4_unicode_ci,
            NULLIF(TRIM(fb.`BankName`), '') COLLATE utf8mb4_unicode_ci,
            NULLIF(TRIM(fb.`BranchName`), '') COLLATE utf8mb4_unicode_ci,
            NULLIF(TRIM(fb.`AccountNumber`), '') COLLATE utf8mb4_unicode_ci,
            NULLIF(TRIM(fb.`IfscCode`), '') COLLATE utf8mb4_unicode_ci
          INTO v_upi_id, v_account_holder, v_bank_name, v_branch_name, v_account_number, v_ifsc_code
          FROM `FarmerBankAccounts` fb
         WHERE fb.`FarmerId` = v_seller_id
         LIMIT 1;
    ELSEIF v_seller_type = 'Middleman' THEN
        SELECT
            NULLIF(TRIM(mp.`UpiId`), '') COLLATE utf8mb4_unicode_ci,
            NULLIF(TRIM(mp.`AccountHolderName`), '') COLLATE utf8mb4_unicode_ci,
            NULLIF(TRIM(mp.`BankName`), '') COLLATE utf8mb4_unicode_ci,
            NULLIF(TRIM(mp.`BranchName`), '') COLLATE utf8mb4_unicode_ci,
            NULLIF(TRIM(mp.`AccountNumber`), '') COLLATE utf8mb4_unicode_ci,
            NULLIF(TRIM(mp.`IfscCode`), '') COLLATE utf8mb4_unicode_ci
          INTO v_upi_id, v_account_holder, v_bank_name, v_branch_name, v_account_number, v_ifsc_code
          FROM `MiddlemanProfiles` mp
         WHERE mp.`UserId` = v_seller_id
         LIMIT 1;
    END IF;

    SELECT
        v_order_code AS `order_code`,
        v_seller_id AS `seller_id`,
        v_seller_type AS `seller_type`,
        v_seller_name AS `seller_name`,
        v_upi_id AS `upi_id`,
        COALESCE(v_account_holder, v_seller_name) AS `account_holder_name`,
        v_bank_name AS `bank_name`,
        v_branch_name AS `branch_name`,
        v_account_number AS `account_number`,
        v_ifsc_code AS `ifsc_code`,
        v_order_total AS `order_total`,
        v_verified_paid AS `verified_paid_amount`,
        v_pending_amount AS `pending_verification_amount`,
        v_remaining_balance AS `remaining_balance`,
        v_available_to_pay AS `available_to_pay`,
        v_resolved_method AS `payment_method`,
        IF(v_payment_mode = 'Partial' OR (v_verified_paid > 0.00 AND v_verified_paid < v_order_total) OR (v_pending_amount > 0.00 AND v_pending_amount < v_order_total), 'Partial', 'Full') AS `payment_mode`,
        v_resolved_status AS `payment_status`,
        v_can_make_payment AS `can_make_payment`,
        v_restriction_reason AS `payment_restriction_reason`;
END$$

-- ----------------------------------------------------------------------------
-- 4. Customer Payment Submission (Atomic, Row-Locked, Idempotent, Multi-Seller)
--    POST /api/v1/customer/orders/{id}/payment-reference
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_customer_order_payment_submit`$$
CREATE PROCEDURE `sp_customer_order_payment_submit`(
    IN p_customer_user_id    BIGINT,
    IN p_order_identifier    VARCHAR(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_payment_method      VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_amount              DECIMAL(18,2),
    IN p_transaction_ref     VARCHAR(128) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_transaction_date    DATETIME(6),
    IN p_client_request_id   VARCHAR(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
)
BEGIN
    DECLARE v_now DATETIME(6) DEFAULT UTC_TIMESTAMP(6);
    DECLARE v_found TINYINT(1) DEFAULT 0;
    DECLARE v_ambiguous TINYINT(1) DEFAULT 0;
    DECLARE v_seller_type VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_seller_id BIGINT DEFAULT 0;
    DECLARE v_seller_user_id BIGINT DEFAULT 0;
    DECLARE v_seller_name VARCHAR(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_order_id BIGINT DEFAULT 0;
    DECLARE v_order_code VARCHAR(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_sale_code VARCHAR(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_link_id BIGINT DEFAULT NULL;
    DECLARE v_vp_sale_id BIGINT DEFAULT NULL;
    DECLARE v_farmer_my_sale_id BIGINT DEFAULT NULL;
    DECLARE v_is_legacy_mm TINYINT(1) DEFAULT 0;
    DECLARE v_order_total DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_order_amt_received DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_order_status VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_otp_status VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_payment_terms VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_order_pay_status VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_is_cancelled TINYINT(1) DEFAULT 0;

    DECLARE v_clean_ref VARCHAR(128) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT TRIM(COALESCE(p_transaction_ref, ''));
    DECLARE v_norm_utr VARCHAR(128) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT UPPER(TRIM(COALESCE(p_transaction_ref, '')));
    DECLARE v_clean_req_id VARCHAR(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULLIF(TRIM(COALESCE(p_client_request_id, '')), '');
    DECLARE v_tx_date DATETIME(6) DEFAULT COALESCE(p_transaction_date, UTC_TIMESTAMP(6));
    DECLARE v_req_method VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULLIF(TRIM(COALESCE(p_payment_method, '')), '');
    DECLARE v_order_method VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_resolved_method VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL;

    DECLARE v_payment_id BIGINT DEFAULT NULL;
    DECLARE v_payment_method VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_payment_mode VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT 'Full';
    DECLARE v_cp_amount DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_legacy_baseline DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_cutoff_attempt_id INT DEFAULT NULL;

    DECLARE v_existing_attempt_id BIGINT DEFAULT NULL;
    DECLARE v_existing_attempt_num INT DEFAULT 0;
    DECLARE v_existing_attempt_method VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_existing_attempt_ref VARCHAR(128) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_existing_attempt_date DATETIME(6) DEFAULT NULL;
    DECLARE v_existing_attempt_amt DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_dup_attempt_id BIGINT DEFAULT NULL;
    DECLARE v_lock_dummy BIGINT DEFAULT NULL;

    DECLARE v_zero_amt_count INT DEFAULT 0;
    DECLARE v_nonzero_count INT DEFAULT 0;
    DECLARE v_verified_attempts DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_pending_amount DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_verified_paid DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_remaining_before DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_available_before DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_submit_amount DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_pending_after DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_available_after DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_new_mode VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT 'Full';
    DECLARE v_new_db_status VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT 'Pending Verification';
    DECLARE v_last_attempt_num INT DEFAULT 0;
    DECLARE v_new_attempt_id BIGINT DEFAULT 0;
    DECLARE v_err_msg VARCHAR(255) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        RESIGNAL;
    END;

    IF v_clean_ref = '' OR CHAR_LENGTH(v_clean_ref) < 6 OR CHAR_LENGTH(v_clean_ref) > 40 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '400|Enter a valid 6 to 40 character UTR / transaction reference.';
    END IF;

    CALL `sp_customer_resolve_order_core`(
        p_customer_user_id, p_order_identifier,
        v_found, v_ambiguous, v_seller_type, v_seller_id, v_seller_user_id, v_seller_name,
        v_order_id, v_order_code, v_sale_code, v_link_id, v_vp_sale_id, v_farmer_my_sale_id,
        v_is_legacy_mm, v_order_total, v_order_amt_received, v_order_status, v_otp_status,
        v_payment_terms, v_order_pay_status, v_is_cancelled
    );

    IF v_ambiguous = 1 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '409|Ambiguous numeric order ID across multiple seller types. Please specify the full order code.';
    END IF;
    IF v_found = 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '404|Order not found.';
    END IF;

    START TRANSACTION;

    -- Consistent lock order #1: lock authoritative order row(s) FIRST
    IF v_seller_type IN ('Vendor', 'Middleman') AND v_is_legacy_mm = 0 THEN
        SELECT `total_amount`, `amount_received`, `order_status`, `otp_status`, `payment_terms`, `payment_status`
          INTO v_order_total, v_order_amt_received, v_order_status, v_otp_status, v_payment_terms, v_order_pay_status
          FROM `vp_sales`
         WHERE `id` = v_order_id
           AND `customer_user_id` = p_customer_user_id
         LIMIT 1
         FOR UPDATE;
    ELSEIF v_seller_type = 'Middleman' AND v_is_legacy_mm = 1 THEN
        SELECT `total_amount`, `status`, COALESCE(`otp_status`, '')
          INTO v_order_total, v_order_status, v_otp_status
          FROM `middleman_sales`
         WHERE `id` = v_order_id
         LIMIT 1
         FOR UPDATE;
        SET v_order_amt_received = 0.00;
    ELSEIF v_seller_type = 'Farmer' THEN
        SELECT `total_amount`, `status`, COALESCE(`otp_status`, '')
          INTO v_order_total, v_order_status, v_otp_status
          FROM `farmer_sell_products`
         WHERE `id` = v_order_id
         LIMIT 1
         FOR UPDATE;

        IF v_farmer_my_sale_id IS NOT NULL THEN
            SELECT `total_revenue`, `status`, `payment_status`
              INTO v_order_total, v_order_status, v_order_pay_status
              FROM `farmer_my_sales`
             WHERE `id` = v_farmer_my_sale_id
             LIMIT 1
             FOR UPDATE;
        END IF;
        SET v_order_amt_received = 0.00;
    END IF;

    SET v_is_cancelled = IF(
        LOWER(TRIM(COALESCE(v_order_status, ''))) IN ('cancelled', 'canceled', 'rejected', 'draft')
        OR LOWER(TRIM(COALESCE(v_otp_status, ''))) IN ('cancelled', 'canceled', 'rejected'),
        1, 0
    );
    IF v_is_cancelled = 1 THEN
        ROLLBACK;
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '400|Cannot submit payment for a cancelled or rejected order.';
    END IF;

    -- Derive order-level payment method (if stored)
    IF v_payment_terms IS NOT NULL THEN
        IF LOWER(TRIM(v_payment_terms)) = 'cod' OR LOWER(v_payment_terms) LIKE '%cash on delivery%' THEN
            SET v_order_method = 'COD';
        ELSEIF LOWER(TRIM(v_payment_terms)) = 'banktransfer' OR LOWER(v_payment_terms) LIKE '%bank transfer%' THEN
            SET v_order_method = 'BankTransfer';
        ELSEIF LOWER(TRIM(v_payment_terms)) = 'upi' THEN
            SET v_order_method = 'UPI';
        END IF;
    END IF;

    -- Consistent lock order #2: lock existing customer_payments row (or atomically create)
    SELECT
        cp.`id`,
        NULLIF(TRIM(cp.`payment_method`), '') COLLATE utf8mb4_unicode_ci,
        COALESCE(NULLIF(TRIM(cp.`payment_mode`), ''), 'Full') COLLATE utf8mb4_unicode_ci,
        COALESCE(cp.`amount`, 0.00),
        COALESCE(cp.`legacy_confirmed_baseline`, 0.00),
        cp.`baseline_cutoff_attempt_id`
      INTO
        v_payment_id, v_payment_method, v_payment_mode,
        v_cp_amount, v_legacy_baseline, v_cutoff_attempt_id
      FROM `customer_payments` cp
     WHERE cp.`customer_user_id` = p_customer_user_id
       AND LOWER(TRIM(cp.`seller_type`)) COLLATE utf8mb4_unicode_ci = LOWER(v_seller_type)
       AND (
           LOWER(TRIM(cp.`order_code`)) COLLATE utf8mb4_unicode_ci = LOWER(v_order_code)
           OR (v_sale_code <> '' AND LOWER(TRIM(cp.`order_code`)) COLLATE utf8mb4_unicode_ci = LOWER(v_sale_code))
           OR (v_vp_sale_id IS NOT NULL AND cp.`sale_id` = v_vp_sale_id)
           OR (v_link_id IS NOT NULL AND cp.`customer_farmer_order_link_id` = v_link_id)
           OR (v_farmer_my_sale_id IS NOT NULL AND v_seller_type = 'Farmer' AND cp.`sale_id` = v_farmer_my_sale_id)
       )
     ORDER BY cp.`updated_at` DESC, cp.`id` DESC
     LIMIT 1
     FOR UPDATE;

    -- Validate payment method
    IF UPPER(COALESCE(v_order_method, '')) = 'COD' OR UPPER(COALESCE(v_payment_method, '')) = 'COD' THEN
        ROLLBACK;
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '400|Cash on Delivery orders do not accept online or bank transfer UTR submission.';
    END IF;

    IF v_req_method IS NOT NULL THEN
        IF LOWER(v_req_method) = 'cod' OR LOWER(v_req_method) LIKE '%cash on delivery%' THEN
            ROLLBACK;
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '400|Cannot switch an online order to Cash on Delivery.';
        ELSEIF LOWER(v_req_method) IN ('banktransfer', 'bank transfer', 'bank_transfer', 'neft', 'rtgs', 'imps') THEN
            SET v_resolved_method = 'BankTransfer';
        ELSEIF LOWER(v_req_method) = 'upi' THEN
            SET v_resolved_method = 'UPI';
        ELSE
            ROLLBACK;
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '400|Unsupported payment method. Allowed values are UPI or BankTransfer.';
        END IF;
    ELSE
        SET v_resolved_method = COALESCE(v_order_method, v_payment_method, 'BankTransfer');
    END IF;

    IF v_payment_id IS NULL THEN
        INSERT IGNORE INTO `customer_payments` (
            `customer_farmer_order_link_id`, `seller_type`, `seller_id`, `order_code`, `sale_id`,
            `customer_user_id`, `payment_method`, `payment_mode`, `payment_status`,
            `amount`, `legacy_confirmed_baseline`, `latest_transaction_reference`, `latest_transaction_date`,
            `created_at`, `updated_at`
        ) VALUES (
            v_link_id, v_seller_type, v_seller_id, v_order_code,
            COALESCE(v_vp_sale_id, v_farmer_my_sale_id),
            p_customer_user_id, v_resolved_method, 'Full', 'Pending Verification',
            v_order_total, COALESCE(v_order_amt_received, 0.00), v_clean_ref, v_tx_date,
            v_now, v_now
        );

        SELECT
            cp.`id`,
            NULLIF(TRIM(cp.`payment_method`), '') COLLATE utf8mb4_unicode_ci,
            COALESCE(NULLIF(TRIM(cp.`payment_mode`), ''), 'Full') COLLATE utf8mb4_unicode_ci,
            COALESCE(cp.`amount`, 0.00),
            COALESCE(cp.`legacy_confirmed_baseline`, 0.00),
            cp.`baseline_cutoff_attempt_id`
          INTO
            v_payment_id, v_payment_method, v_payment_mode,
            v_cp_amount, v_legacy_baseline, v_cutoff_attempt_id
          FROM `customer_payments` cp
         WHERE LOWER(TRIM(cp.`seller_type`)) COLLATE utf8mb4_unicode_ci = LOWER(v_seller_type)
           AND LOWER(TRIM(cp.`order_code`)) COLLATE utf8mb4_unicode_ci = LOWER(v_order_code)
         LIMIT 1
         FOR UPDATE;
    END IF;

    -- Consistent lock order #3: lock all attempts for this payment
    SELECT MAX(`id`) INTO v_lock_dummy
      FROM `customer_payment_attempts`
     WHERE `customer_payment_id` = v_payment_id
     FOR UPDATE;

    -- Compute balances from locked state
    SELECT
        SUM(CASE WHEN `amount` <= 0.00 THEN 1 ELSE 0 END),
        SUM(CASE WHEN `amount` > 0.00 THEN 1 ELSE 0 END),
        COALESCE(MAX(`attempt_number`), 0)
      INTO v_zero_amt_count, v_nonzero_count, v_last_attempt_num
      FROM `customer_payment_attempts`
     WHERE `customer_payment_id` = v_payment_id;

    SET v_zero_amt_count = COALESCE(v_zero_amt_count, 0);
    SET v_nonzero_count = COALESCE(v_nonzero_count, 0);

    SELECT
        COALESCE(SUM(CASE
            WHEN LOWER(TRIM(`attempt_status`)) = 'verified'
             AND (v_cutoff_attempt_id IS NULL OR `id` > v_cutoff_attempt_id)
            THEN CASE
                WHEN `amount` > 0.00 THEN `amount`
                WHEN v_zero_amt_count = 1 AND v_nonzero_count = 0 AND v_cp_amount > 0.00 THEN v_cp_amount
                WHEN v_zero_amt_count = 1 AND v_nonzero_count = 0 THEN GREATEST(0.00, v_order_total)
                ELSE 0.00
            END
            ELSE 0.00 END), 0.00),
        COALESCE(SUM(CASE
            WHEN LOWER(TRIM(`attempt_status`)) IN ('pending verification', 'pending')
            THEN CASE
                WHEN `amount` > 0.00 THEN `amount`
                WHEN v_zero_amt_count = 1 AND v_nonzero_count = 0 AND v_cp_amount > 0.00 THEN v_cp_amount
                WHEN v_zero_amt_count = 1 AND v_nonzero_count = 0 THEN GREATEST(0.00, v_order_total)
                ELSE 0.00
            END
            ELSE 0.00 END), 0.00)
      INTO v_verified_attempts, v_pending_amount
      FROM `customer_payment_attempts`
     WHERE `customer_payment_id` = v_payment_id;

    SET v_verified_paid = COALESCE(v_legacy_baseline, 0.00) + COALESCE(v_verified_attempts, 0.00);
    IF v_verified_paid <= 0.00 AND v_order_amt_received > 0.00 THEN
        SET v_verified_paid = v_order_amt_received;
    END IF;
    SET v_verified_paid = LEAST(GREATEST(0.00, v_order_total), GREATEST(0.00, v_verified_paid));
    SET v_remaining_before = GREATEST(0.00, v_order_total - v_verified_paid);
    SET v_available_before = GREATEST(0.00, v_order_total - v_verified_paid - v_pending_amount);

    -- Idempotency check using client_request_id
    IF v_clean_req_id IS NOT NULL THEN
        SELECT
            a.`id`, a.`attempt_number`, a.`payment_method`, a.`transaction_reference`, a.`transaction_date`, a.`amount`
          INTO
            v_existing_attempt_id, v_existing_attempt_num, v_existing_attempt_method,
            v_existing_attempt_ref, v_existing_attempt_date, v_existing_attempt_amt
          FROM `customer_payment_attempts` a
         WHERE a.`customer_payment_id` = v_payment_id
           AND a.`client_request_id` COLLATE utf8mb4_unicode_ci = v_clean_req_id
         LIMIT 1;

        IF v_existing_attempt_id IS NOT NULL THEN
            COMMIT;
            SELECT
                v_order_id AS `order_id`,
                v_order_code AS `order_code`,
                v_seller_type AS `seller_type`,
                v_seller_id AS `seller_id`,
                v_seller_user_id AS `seller_user_id`,
                v_seller_name AS `seller_name`,
                v_existing_attempt_id AS `attempt_id`,
                v_existing_attempt_num AS `attempt_number`,
                v_existing_attempt_method AS `payment_method`,
                v_payment_mode AS `payment_mode`,
                IF(v_verified_paid >= v_order_total AND v_order_total > 0.00, 'Paid', IF(v_verified_paid > 0.00, 'Partial', 'Pending Verification')) AS `payment_status`,
                v_existing_attempt_ref AS `transaction_reference`,
                COALESCE(v_existing_attempt_date, v_tx_date) AS `transaction_date`,
                v_existing_attempt_amt AS `submitted_amount`,
                v_order_total AS `order_total`,
                v_verified_paid AS `verified_paid_amount`,
                v_pending_amount AS `pending_verification_amount`,
                v_remaining_before AS `remaining_balance`,
                v_available_before AS `available_to_pay`,
                IF(v_available_before > 0.00, 1, 0) AS `can_make_payment`,
                1 AS `is_idempotent_replay`;
            -- Exit procedure cleanly
        END IF;
    END IF;

    IF v_existing_attempt_id IS NULL THEN
        IF v_verified_paid >= v_order_total AND v_order_total > 0.00 THEN
            ROLLBACK;
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '409|Order payment is already paid in full.';
        END IF;

        IF v_available_before <= 0.00 THEN
            ROLLBACK;
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '400|Full remaining balance is already pending seller verification.';
        END IF;

        SET v_submit_amount = IF(p_amount IS NULL, v_available_before, ROUND(p_amount, 2));

        IF v_submit_amount <= 0.00 THEN
            ROLLBACK;
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '400|Payment amount must be greater than zero.';
        END IF;

        IF v_submit_amount > v_available_before THEN
            SET v_err_msg = CONCAT('400|Payment amount cannot exceed the available payable balance of Rs. ', FORMAT(v_available_before, 2), '.');
            ROLLBACK;
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = v_err_msg;
        END IF;

        -- Duplicate active UTR guard across same (seller_type, seller_id),
        -- falling back to parent customer_payments metadata for legacy blank-seller rows.
        -- Rejected attempts do NOT block resubmission; Pending / Verified / Hold DO block.
        SELECT a.`id`
          INTO v_dup_attempt_id
          FROM `customer_payment_attempts` a
          INNER JOIN `customer_payments` cp ON cp.`id` = a.`customer_payment_id`
         WHERE LOWER(TRIM(COALESCE(NULLIF(TRIM(a.`seller_type`), ''), cp.`seller_type`))) COLLATE utf8mb4_unicode_ci = LOWER(v_seller_type)
           AND IF(COALESCE(a.`seller_id`, 0) > 0, a.`seller_id`, cp.`seller_id`) = v_seller_id
           AND LOWER(TRIM(a.`attempt_status`)) IN ('pending verification', 'pending', 'verified', 'reconciliation hold')
           AND UPPER(TRIM(COALESCE(a.`transaction_reference`, ''))) COLLATE utf8mb4_unicode_ci = v_norm_utr
         LIMIT 1
         FOR UPDATE;

        IF v_dup_attempt_id IS NOT NULL THEN
            ROLLBACK;
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '409|This UTR / transaction reference has already been submitted for this seller.';
        END IF;

        -- Insert separate payment attempt row (never overwrites prior history)
        INSERT INTO `customer_payment_attempts` (
            `customer_payment_id`, `seller_type`, `seller_id`, `attempt_number`,
            `payment_method`, `amount`, `transaction_reference`, `transaction_date`,
            `attempt_status`, `attempt_source`, `client_request_id`, `submitted_at`
        ) VALUES (
            v_payment_id, v_seller_type, v_seller_id, v_last_attempt_num + 1,
            v_resolved_method, v_submit_amount, v_clean_ref, v_tx_date,
            'Pending Verification', 'OrderDetail', v_clean_req_id, v_now
        );
        SET v_new_attempt_id = LAST_INSERT_ID();

        SET v_pending_after = v_pending_amount + v_submit_amount;
        SET v_available_after = GREATEST(0.00, v_order_total - v_verified_paid - v_pending_after);
        SET v_new_mode = IF(v_payment_mode = 'Partial' OR v_submit_amount < v_order_total OR v_verified_paid > 0.00 OR v_pending_amount > 0.00, 'Partial', 'Full');
        -- Preserve 'Partial' when verified money already exists (Example 2: Verified 4000, Pending 2000 -> Partially Paid)
        SET v_new_db_status = IF(v_verified_paid > 0.00, 'Partial', 'Pending Verification');

        UPDATE `customer_payments`
           SET `payment_method` = v_resolved_method,
               `payment_mode` = v_new_mode,
               `payment_status` = v_new_db_status,
               `latest_transaction_reference` = v_clean_ref,
               `latest_transaction_date` = v_tx_date,
               `rejection_reason` = NULL,
               `sale_id` = COALESCE(`sale_id`, v_vp_sale_id, v_farmer_my_sale_id),
               `customer_farmer_order_link_id` = COALESCE(`customer_farmer_order_link_id`, v_link_id),
               `updated_at` = v_now
         WHERE `id` = v_payment_id;

        -- Update order-level payment status WITHOUT crediting unverified AmountReceived
        IF v_seller_type IN ('Vendor', 'Middleman') AND v_is_legacy_mm = 0 THEN
            UPDATE `vp_sales`
               SET `payment_status` = v_new_db_status,
                   `updated_at` = v_now
             WHERE `id` = v_order_id
               AND `customer_user_id` = p_customer_user_id;
        ELSEIF v_seller_type = 'Farmer' AND v_farmer_my_sale_id IS NOT NULL THEN
            UPDATE `farmer_my_sales`
               SET `payment_status` = v_new_db_status,
                   `updated_at` = v_now
             WHERE `id` = v_farmer_my_sale_id;
        END IF;

        COMMIT;

        SELECT
            v_order_id AS `order_id`,
            v_order_code AS `order_code`,
            v_seller_type AS `seller_type`,
            v_seller_id AS `seller_id`,
            v_seller_user_id AS `seller_user_id`,
            v_seller_name AS `seller_name`,
            v_new_attempt_id AS `attempt_id`,
            v_last_attempt_num + 1 AS `attempt_number`,
            v_resolved_method AS `payment_method`,
            v_new_mode AS `payment_mode`,
            v_new_db_status AS `payment_status`,
            v_clean_ref AS `transaction_reference`,
            v_tx_date AS `transaction_date`,
            v_submit_amount AS `submitted_amount`,
            v_order_total AS `order_total`,
            v_verified_paid AS `verified_paid_amount`,
            v_pending_after AS `pending_verification_amount`,
            v_remaining_before AS `remaining_balance`,
            v_available_after AS `available_to_pay`,
            IF(v_available_after > 0.00, 1, 0) AS `can_make_payment`,
            0 AS `is_idempotent_replay`;
    END IF;
END$$

-- ----------------------------------------------------------------------------
-- 5. Batch Payment Summary Enrichment for Customer Orders List & Details
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_customer_order_payment_summaries_batch`$$
CREATE PROCEDURE `sp_customer_order_payment_summaries_batch`(
    IN p_customer_user_id BIGINT,
    IN p_order_codes_csv  TEXT CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
)
BEGIN
    DECLARE v_codes TEXT CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT LOWER(TRIM(COALESCE(p_order_codes_csv, '')));

    SELECT
        cp.`id` AS `payment_id`,
        cp.`seller_type`,
        cp.`seller_id`,
        cp.`order_code`,
        cp.`sale_id`,
        cp.`customer_farmer_order_link_id`,
        NULLIF(TRIM(cp.`payment_method`), '') COLLATE utf8mb4_unicode_ci AS `payment_method`,
        COALESCE(NULLIF(TRIM(cp.`payment_mode`), ''), 'Full') COLLATE utf8mb4_unicode_ci AS `payment_mode`,
        COALESCE(NULLIF(TRIM(cp.`payment_status`), ''), 'Unpaid') COLLATE utf8mb4_unicode_ci AS `payment_status`,
        COALESCE(cp.`legacy_confirmed_baseline`, 0.00) + COALESCE((
            SELECT SUM(
                CASE
                    WHEN a.`amount` > 0.00 THEN a.`amount`
                    WHEN (SELECT COUNT(*) FROM `customer_payment_attempts` ax WHERE ax.`customer_payment_id` = cp.`id`) = 1
                         AND cp.`amount` > 0.00 THEN cp.`amount`
                    ELSE 0.00
                END
            )
              FROM `customer_payment_attempts` a
             WHERE a.`customer_payment_id` = cp.`id`
               AND LOWER(TRIM(a.`attempt_status`)) = 'verified'
               AND (cp.`baseline_cutoff_attempt_id` IS NULL OR a.`id` > cp.`baseline_cutoff_attempt_id`)
        ), 0.00) AS `verified_paid_amount`,
        COALESCE((
            SELECT SUM(
                CASE
                    WHEN a.`amount` > 0.00 THEN a.`amount`
                    WHEN (SELECT COUNT(*) FROM `customer_payment_attempts` ax WHERE ax.`customer_payment_id` = cp.`id`) = 1
                         AND cp.`amount` > 0.00 THEN cp.`amount`
                    ELSE 0.00
                END
            )
              FROM `customer_payment_attempts` a
             WHERE a.`customer_payment_id` = cp.`id`
               AND LOWER(TRIM(a.`attempt_status`)) IN ('pending verification', 'pending')
        ), 0.00) AS `pending_verification_amount`
      FROM `customer_payments` cp
     WHERE cp.`customer_user_id` = p_customer_user_id
       AND v_codes <> ''
       AND FIND_IN_SET(LOWER(TRIM(cp.`order_code`)) COLLATE utf8mb4_unicode_ci, v_codes) > 0;
END$$

-- ----------------------------------------------------------------------------
-- 6. Vendor Order Payment SPs (Collation-Safe, Cancelled Guard, Legacy Pending)
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_vp_order_payments_get`$$
CREATE PROCEDURE `sp_vp_order_payments_get`(
    IN p_vendor_id BIGINT,
    IN p_sale_id   BIGINT
)
BEGIN
    DECLARE v_order_code VARCHAR(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_total_amount DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_amount_received DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_sale_payment_status VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT 'Unpaid';
    DECLARE v_order_status VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_otp_status VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_is_cancelled TINYINT(1) DEFAULT 0;
    DECLARE v_payment_id BIGINT DEFAULT NULL;
    DECLARE v_payment_mode VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT 'Full';
    DECLARE v_payment_status VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_legacy_baseline DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_cutoff_attempt_id INT DEFAULT NULL;
    DECLARE v_verified_attempts DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_pending_amount DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_confirmed_paid DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_remaining DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_available_to_pay DECIMAL(18,2) DEFAULT 0.00;

    SELECT `order_code`, `total_amount`, `amount_received`, `payment_status`, `order_status`, `otp_status`
      INTO v_order_code, v_total_amount, v_amount_received, v_sale_payment_status, v_order_status, v_otp_status
      FROM `vp_sales`
     WHERE `id` = p_sale_id
       AND `vendor_id` = p_vendor_id
     LIMIT 1;

    IF v_order_code IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '404|Order not found.';
    END IF;

    SET v_is_cancelled = IF(
        LOWER(TRIM(COALESCE(v_order_status, ''))) IN ('cancelled', 'canceled', 'rejected')
        OR LOWER(TRIM(COALESCE(v_otp_status, ''))) IN ('cancelled', 'canceled', 'rejected'),
        1, 0
    );

    SELECT `id`, COALESCE(NULLIF(TRIM(`payment_mode`), ''), 'Full') COLLATE utf8mb4_unicode_ci,
           `payment_status` COLLATE utf8mb4_unicode_ci,
           COALESCE(`legacy_confirmed_baseline`, 0.00), `baseline_cutoff_attempt_id`
      INTO v_payment_id, v_payment_mode, v_payment_status, v_legacy_baseline, v_cutoff_attempt_id
      FROM `customer_payments`
     WHERE LOWER(TRIM(`seller_type`)) COLLATE utf8mb4_unicode_ci = 'vendor'
       AND `seller_id` = p_vendor_id
       AND (`sale_id` = p_sale_id OR LOWER(TRIM(`order_code`)) COLLATE utf8mb4_unicode_ci = LOWER(v_order_code))
     ORDER BY `updated_at` DESC, `id` DESC
     LIMIT 1;

    IF v_payment_id IS NOT NULL THEN
        SELECT
            COALESCE(SUM(CASE
                WHEN LOWER(TRIM(`attempt_status`)) = 'verified'
                 AND (v_cutoff_attempt_id IS NULL OR `id` > v_cutoff_attempt_id)
                THEN `amount` ELSE 0.00 END), 0.00),
            COALESCE(SUM(CASE
                WHEN v_is_cancelled = 0 AND LOWER(TRIM(`attempt_status`)) IN ('pending verification', 'pending')
                THEN `amount` ELSE 0.00 END), 0.00)
          INTO v_verified_attempts, v_pending_amount
          FROM `customer_payment_attempts`
         WHERE `customer_payment_id` = v_payment_id;

        SET v_confirmed_paid = v_legacy_baseline + v_verified_attempts;
        IF v_confirmed_paid <= 0.00 AND v_amount_received > 0.00 THEN
            SET v_confirmed_paid = v_amount_received;
        END IF;
    ELSE
        SET v_confirmed_paid = COALESCE(v_amount_received, 0.00);
        SET v_pending_amount = 0.00;
    END IF;

    SET v_confirmed_paid = LEAST(GREATEST(0.00, v_total_amount), GREATEST(0.00, v_confirmed_paid));
    SET v_remaining = IF(v_is_cancelled = 1, 0.00, GREATEST(0.00, v_total_amount - v_confirmed_paid));
    SET v_available_to_pay = IF(v_is_cancelled = 1, 0.00, GREATEST(0.00, v_total_amount - v_confirmed_paid - v_pending_amount));

    SELECT
        p_sale_id AS `order_id`,
        v_order_code AS `order_code`,
        COALESCE(v_total_amount, 0.00) AS `order_total`,
        v_confirmed_paid AS `verified_paid_amount`,
        v_pending_amount AS `pending_verification_amount`,
        v_remaining AS `remaining_balance`,
        v_available_to_pay AS `available_to_pay`,
        COALESCE(v_payment_mode, 'Full') AS `payment_mode`,
        IF(v_is_cancelled = 1, 'Cancelled', COALESCE(v_payment_status, v_sale_payment_status)) AS `payment_status`;

    SELECT
        `id`,
        `attempt_number`,
        `payment_method`,
        `amount`,
        `transaction_reference`,
        `transaction_date`,
        IF(LOWER(TRIM(`attempt_status`)) = 'pending', 'Pending Verification', `attempt_status`) AS `attempt_status`,
        `rejection_reason`,
        `submitted_at`,
        `reviewed_at`
      FROM `customer_payment_attempts`
     WHERE v_payment_id IS NOT NULL
       AND `customer_payment_id` = v_payment_id
     ORDER BY `attempt_number` DESC, `id` DESC;
END$$

DROP PROCEDURE IF EXISTS `sp_vp_order_payment_attempt_verify`$$
CREATE PROCEDURE `sp_vp_order_payment_attempt_verify`(
    IN p_vendor_id  BIGINT,
    IN p_sale_id    BIGINT,
    IN p_attempt_id BIGINT
)
BEGIN
    DECLARE v_now DATETIME(6) DEFAULT UTC_TIMESTAMP(6);
    DECLARE v_customer_user_id BIGINT DEFAULT NULL;
    DECLARE v_order_code VARCHAR(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_total_amount DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_order_status VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_otp_status VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_payment_id BIGINT DEFAULT NULL;
    DECLARE v_payment_status VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_legacy_baseline DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_cutoff_attempt_id INT DEFAULT NULL;
    DECLARE v_attempt_status VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_attempt_amount DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_tr_ref VARCHAR(128) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_verified_attempts DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_pending_amount DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_pending_count INT DEFAULT 0;
    DECLARE v_confirmed_paid DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_remaining_balance DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_available_to_pay DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_new_status VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT 'Unpaid';
    DECLARE v_err_msg VARCHAR(255) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        RESIGNAL;
    END;

    START TRANSACTION;

    SELECT `customer_user_id`, `order_code`, `total_amount`, `order_status`, `otp_status`
      INTO v_customer_user_id, v_order_code, v_total_amount, v_order_status, v_otp_status
      FROM `vp_sales`
     WHERE `id` = p_sale_id
       AND `vendor_id` = p_vendor_id
     LIMIT 1
     FOR UPDATE;

    IF v_order_code IS NULL THEN
        ROLLBACK;
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '404|Order not found.';
    END IF;

    IF LOWER(TRIM(COALESCE(v_order_status, ''))) IN ('cancelled', 'canceled', 'rejected')
       OR LOWER(TRIM(COALESCE(v_otp_status, ''))) IN ('cancelled', 'canceled', 'rejected') THEN
        ROLLBACK;
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '400|Cannot verify payment for a cancelled or rejected order.';
    END IF;

    SELECT `id`, `payment_status` COLLATE utf8mb4_unicode_ci,
           COALESCE(`legacy_confirmed_baseline`, 0.00), `baseline_cutoff_attempt_id`
      INTO v_payment_id, v_payment_status, v_legacy_baseline, v_cutoff_attempt_id
      FROM `customer_payments`
     WHERE LOWER(TRIM(`seller_type`)) COLLATE utf8mb4_unicode_ci = 'vendor'
       AND `seller_id` = p_vendor_id
       AND (`sale_id` = p_sale_id OR LOWER(TRIM(`order_code`)) COLLATE utf8mb4_unicode_ci = LOWER(v_order_code))
     ORDER BY `updated_at` DESC, `id` DESC
     LIMIT 1
     FOR UPDATE;

    IF v_payment_id IS NULL THEN
        ROLLBACK;
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '404|Payment record not found.';
    END IF;

    SELECT `attempt_status` COLLATE utf8mb4_unicode_ci, `amount`, `transaction_reference` COLLATE utf8mb4_unicode_ci
      INTO v_attempt_status, v_attempt_amount, v_tr_ref
      FROM `customer_payment_attempts`
     WHERE `id` = p_attempt_id
       AND `customer_payment_id` = v_payment_id
     LIMIT 1
     FOR UPDATE;

    IF v_attempt_status IS NULL THEN
        ROLLBACK;
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '404|Payment attempt not found.';
    END IF;

    IF LOWER(TRIM(v_attempt_status)) = 'verified' THEN
        SELECT
            COALESCE(SUM(CASE
                WHEN LOWER(TRIM(`attempt_status`)) = 'verified'
                 AND (v_cutoff_attempt_id IS NULL OR `id` > v_cutoff_attempt_id)
                THEN `amount` ELSE 0.00 END), 0.00),
            COALESCE(SUM(CASE
                WHEN LOWER(TRIM(`attempt_status`)) IN ('pending verification', 'pending')
                THEN `amount` ELSE 0.00 END), 0.00)
          INTO v_verified_attempts, v_pending_amount
          FROM `customer_payment_attempts`
         WHERE `customer_payment_id` = v_payment_id;

        SET v_confirmed_paid = LEAST(v_total_amount, GREATEST(0.00, v_legacy_baseline + v_verified_attempts));
        SET v_remaining_balance = GREATEST(0.00, v_total_amount - v_confirmed_paid);
        SET v_available_to_pay = GREATEST(0.00, v_total_amount - v_confirmed_paid - v_pending_amount);
        COMMIT;

        SELECT
            p_attempt_id AS `attempt_id`,
            'Verified' AS `attempt_status`,
            COALESCE(v_payment_status, 'Paid') AS `payment_status`,
            v_confirmed_paid AS `verified_paid_amount`,
            v_pending_amount AS `pending_verification_amount`,
            v_remaining_balance AS `remaining_balance`,
            v_available_to_pay AS `available_to_pay`,
            1 AS `already_verified`,
            v_customer_user_id AS `customer_user_id`,
            v_order_code AS `order_code`,
            v_tr_ref AS `transaction_reference`,
            0.00 AS `effective_amount`;
    ELSEIF LOWER(TRIM(v_attempt_status)) NOT IN ('pending verification', 'pending') THEN
        SET v_err_msg = CONCAT('400|Cannot verify attempt in status ''', v_attempt_status, '''.');
        ROLLBACK;
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = v_err_msg;
    ELSE
        UPDATE `customer_payment_attempts`
           SET `attempt_status` = 'Verified',
               `reviewed_at` = v_now
         WHERE `id` = p_attempt_id
           AND `customer_payment_id` = v_payment_id;

        SELECT
            COALESCE(SUM(CASE
                WHEN LOWER(TRIM(`attempt_status`)) = 'verified'
                 AND (v_cutoff_attempt_id IS NULL OR `id` > v_cutoff_attempt_id)
                THEN `amount` ELSE 0.00 END), 0.00),
            COALESCE(SUM(CASE
                WHEN LOWER(TRIM(`attempt_status`)) IN ('pending verification', 'pending')
                THEN `amount` ELSE 0.00 END), 0.00),
            SUM(CASE WHEN LOWER(TRIM(`attempt_status`)) IN ('pending verification', 'pending') THEN 1 ELSE 0 END)
          INTO v_verified_attempts, v_pending_amount, v_pending_count
          FROM `customer_payment_attempts`
         WHERE `customer_payment_id` = v_payment_id;

        SET v_confirmed_paid = LEAST(v_total_amount, GREATEST(0.00, v_legacy_baseline + v_verified_attempts));
        SET v_remaining_balance = GREATEST(0.00, v_total_amount - v_confirmed_paid);
        SET v_available_to_pay = GREATEST(0.00, v_total_amount - v_confirmed_paid - v_pending_amount);

        SET v_new_status = CASE
            WHEN v_confirmed_paid >= v_total_amount AND v_total_amount > 0.00 THEN 'Paid'
            WHEN v_confirmed_paid > 0.00 THEN 'Partial'
            WHEN COALESCE(v_pending_count, 0) > 0 THEN 'Pending Verification'
            ELSE 'Unpaid'
        END;

        UPDATE `customer_payments`
           SET `payment_status` = v_new_status,
               `verified_at` = v_now,
               `rejection_reason` = NULL,
               `updated_at` = v_now
         WHERE `id` = v_payment_id;

        UPDATE `vp_sales`
           SET `amount_received` = v_confirmed_paid,
               `payment_status` = v_new_status,
               `updated_at` = v_now
         WHERE `id` = p_sale_id
           AND `vendor_id` = p_vendor_id;

        UPDATE `vp_ledger_entries`
           SET `settled_amount` = LEAST(`debit`, v_confirmed_paid),
               `status` = CASE
                   WHEN v_confirmed_paid >= `debit` THEN 'Settled'
                   WHEN v_confirmed_paid > 0.00 THEN 'Partial'
                   ELSE 'Pending'
               END,
               `updated_at` = v_now
         WHERE `vendor_id` = p_vendor_id
           AND `sale_id` = p_sale_id
           AND `debit` > 0.00;

        COMMIT;

        SELECT
            p_attempt_id AS `attempt_id`,
            'Verified' AS `attempt_status`,
            v_new_status AS `payment_status`,
            v_confirmed_paid AS `verified_paid_amount`,
            v_pending_amount AS `pending_verification_amount`,
            v_remaining_balance AS `remaining_balance`,
            v_available_to_pay AS `available_to_pay`,
            0 AS `already_verified`,
            v_customer_user_id AS `customer_user_id`,
            v_order_code AS `order_code`,
            v_tr_ref AS `transaction_reference`,
            v_attempt_amount AS `effective_amount`;
    END IF;
END$$

DROP PROCEDURE IF EXISTS `sp_vp_order_payment_attempt_reject`$$
CREATE PROCEDURE `sp_vp_order_payment_attempt_reject`(
    IN p_vendor_id  BIGINT,
    IN p_sale_id    BIGINT,
    IN p_attempt_id BIGINT,
    IN p_reason     VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
)
BEGIN
    DECLARE v_now DATETIME(6) DEFAULT UTC_TIMESTAMP(6);
    DECLARE v_customer_user_id BIGINT DEFAULT NULL;
    DECLARE v_order_code VARCHAR(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_total_amount DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_payment_id BIGINT DEFAULT NULL;
    DECLARE v_legacy_baseline DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_cutoff_attempt_id INT DEFAULT NULL;
    DECLARE v_attempt_status VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_attempt_amount DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_tr_ref VARCHAR(128) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_verified_attempts DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_pending_amount DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_pending_count INT DEFAULT 0;
    DECLARE v_confirmed_paid DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_remaining_balance DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_available_to_pay DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_new_status VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT 'Rejected';
    DECLARE v_clean_reason VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT COALESCE(NULLIF(TRIM(p_reason), ''), 'Rejected by vendor');
    DECLARE v_err_msg VARCHAR(255) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        RESIGNAL;
    END;

    START TRANSACTION;

    SELECT `customer_user_id`, `order_code`, `total_amount`
      INTO v_customer_user_id, v_order_code, v_total_amount
      FROM `vp_sales`
     WHERE `id` = p_sale_id
       AND `vendor_id` = p_vendor_id
     LIMIT 1
     FOR UPDATE;

    IF v_order_code IS NULL THEN
        ROLLBACK;
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '404|Order not found.';
    END IF;

    SELECT `id`, COALESCE(`legacy_confirmed_baseline`, 0.00), `baseline_cutoff_attempt_id`
      INTO v_payment_id, v_legacy_baseline, v_cutoff_attempt_id
      FROM `customer_payments`
     WHERE LOWER(TRIM(`seller_type`)) COLLATE utf8mb4_unicode_ci = 'vendor'
       AND `seller_id` = p_vendor_id
       AND (`sale_id` = p_sale_id OR LOWER(TRIM(`order_code`)) COLLATE utf8mb4_unicode_ci = LOWER(v_order_code))
     ORDER BY `updated_at` DESC, `id` DESC
     LIMIT 1
     FOR UPDATE;

    IF v_payment_id IS NULL THEN
        ROLLBACK;
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '404|Payment record not found.';
    END IF;

    SELECT `attempt_status` COLLATE utf8mb4_unicode_ci, `amount`, `transaction_reference` COLLATE utf8mb4_unicode_ci
      INTO v_attempt_status, v_attempt_amount, v_tr_ref
      FROM `customer_payment_attempts`
     WHERE `id` = p_attempt_id
       AND `customer_payment_id` = v_payment_id
     LIMIT 1
     FOR UPDATE;

    IF v_attempt_status IS NULL THEN
        ROLLBACK;
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '404|Payment attempt not found.';
    END IF;

    IF LOWER(TRIM(v_attempt_status)) NOT IN ('pending verification', 'pending') THEN
        SET v_err_msg = CONCAT('400|Cannot reject attempt in status ''', v_attempt_status, '''.');
        ROLLBACK;
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = v_err_msg;
    END IF;

    UPDATE `customer_payment_attempts`
       SET `attempt_status` = 'Rejected',
           `rejection_reason` = v_clean_reason,
           `reviewed_at` = v_now
     WHERE `id` = p_attempt_id
       AND `customer_payment_id` = v_payment_id;

    SELECT
        COALESCE(SUM(CASE
            WHEN LOWER(TRIM(`attempt_status`)) = 'verified'
             AND (v_cutoff_attempt_id IS NULL OR `id` > v_cutoff_attempt_id)
            THEN `amount` ELSE 0.00 END), 0.00),
        COALESCE(SUM(CASE
            WHEN LOWER(TRIM(`attempt_status`)) IN ('pending verification', 'pending')
            THEN `amount` ELSE 0.00 END), 0.00),
        SUM(CASE WHEN LOWER(TRIM(`attempt_status`)) IN ('pending verification', 'pending') THEN 1 ELSE 0 END)
      INTO v_verified_attempts, v_pending_amount, v_pending_count
      FROM `customer_payment_attempts`
     WHERE `customer_payment_id` = v_payment_id;

    SET v_confirmed_paid = LEAST(v_total_amount, GREATEST(0.00, v_legacy_baseline + v_verified_attempts));
    SET v_remaining_balance = GREATEST(0.00, v_total_amount - v_confirmed_paid);
    SET v_available_to_pay = GREATEST(0.00, v_total_amount - v_confirmed_paid - v_pending_amount);

    SET v_new_status = CASE
        WHEN v_confirmed_paid >= v_total_amount AND v_total_amount > 0.00 THEN 'Paid'
        WHEN v_confirmed_paid > 0.00 THEN 'Partial'
        WHEN COALESCE(v_pending_count, 0) > 0 THEN 'Pending Verification'
        ELSE 'Rejected'
    END;

    UPDATE `customer_payments`
       SET `payment_status` = v_new_status,
           `rejection_reason` = v_clean_reason,
           `updated_at` = v_now
     WHERE `id` = v_payment_id;

    UPDATE `vp_sales`
       SET `amount_received` = v_confirmed_paid,
           `payment_status` = v_new_status,
           `updated_at` = v_now
     WHERE `id` = p_sale_id
       AND `vendor_id` = p_vendor_id;

    COMMIT;

    SELECT
        p_attempt_id AS `attempt_id`,
        'Rejected' AS `attempt_status`,
        v_new_status AS `payment_status`,
        v_confirmed_paid AS `verified_paid_amount`,
        v_pending_amount AS `pending_verification_amount`,
        v_remaining_balance AS `remaining_balance`,
        v_available_to_pay AS `available_to_pay`,
        0 AS `already_verified`,
        v_customer_user_id AS `customer_user_id`,
        v_order_code AS `order_code`,
        v_tr_ref AS `transaction_reference`,
        v_attempt_amount AS `effective_amount`;
END$$

-- ----------------------------------------------------------------------------
-- 7. Middleman Payment SPs (ORD-MM in vp_sales + Legacy MM- in middleman_sales)
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_mc_order_payments_get`$$
CREATE PROCEDURE `sp_mc_order_payments_get`(
    IN p_middleman_user_id BIGINT,
    IN p_order_identifier  VARCHAR(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
)
BEGIN
    DECLARE v_clean_id VARCHAR(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT TRIM(COALESCE(p_order_identifier, ''));
    DECLARE v_is_numeric TINYINT(1) DEFAULT 0;
    DECLARE v_is_legacy_mm TINYINT(1) DEFAULT 0;
    DECLARE v_sale_id BIGINT DEFAULT NULL;
    DECLARE v_order_code VARCHAR(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_sale_code VARCHAR(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_total_amount DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_amount_received DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_sale_payment_status VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT 'Unpaid';
    DECLARE v_order_status VARCHAR(40) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_otp_status VARCHAR(40) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_is_cancelled TINYINT(1) DEFAULT 0;

    DECLARE v_payment_id BIGINT DEFAULT NULL;
    DECLARE v_payment_amount DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_payment_mode VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT 'Full';
    DECLARE v_payment_status VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_legacy_baseline DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_cutoff_attempt_id INT DEFAULT NULL;
    DECLARE v_zero_amt_count INT DEFAULT 0;
    DECLARE v_nonzero_count INT DEFAULT 0;

    DECLARE v_verified_attempts DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_pending_amount DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_confirmed_paid DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_remaining DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_available_to_pay DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_resolved_order_code VARCHAR(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_resolved_pay_status VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT 'Unpaid';

    IF v_clean_id = '' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '404|Customer order not found or unauthorized.';
    END IF;

    SET v_is_numeric = IF(v_clean_id REGEXP '^[0-9]+$', 1, 0);

    -- First check vp_sales (ORD-MM- / SALE-MM-)
    SELECT `id`, `order_code`, `sale_code`, `total_amount`, `amount_received`,
           `payment_status`, `order_status`, `otp_status`
      INTO v_sale_id, v_order_code, v_sale_code, v_total_amount, v_amount_received,
           v_sale_payment_status, v_order_status, v_otp_status
      FROM `vp_sales`
     WHERE `middleman_id` = p_middleman_user_id
       AND `vendor_id` = 0
       AND (
           (v_is_numeric = 1 AND `id` = CAST(v_clean_id AS UNSIGNED))
           OR (v_is_numeric = 0 AND (
               LOWER(TRIM(COALESCE(`order_code`, ''))) COLLATE utf8mb4_unicode_ci = LOWER(v_clean_id)
               OR LOWER(TRIM(COALESCE(`sale_code`, ''))) COLLATE utf8mb4_unicode_ci = LOWER(v_clean_id)
           ))
       )
     LIMIT 1;

    -- Fallback: legacy middleman_sales (MM- / CUS-SAL-)
    IF v_sale_id IS NULL THEN
        SELECT `id`, `sale_code`, `sale_code`, `total_amount`, 0.00, 'Unpaid', `status`, COALESCE(`otp_status`, '')
          INTO v_sale_id, v_order_code, v_sale_code, v_total_amount, v_amount_received,
               v_sale_payment_status, v_order_status, v_otp_status
          FROM `middleman_sales`
         WHERE `middleman_id` = p_middleman_user_id
           AND LOWER(COALESCE(`buyer_type`, '')) = 'customer'
           AND LOWER(COALESCE(`status`, '')) <> 'draft'
           AND (
               (v_is_numeric = 1 AND `id` = CAST(v_clean_id AS UNSIGNED))
               OR (v_is_numeric = 0 AND LOWER(TRIM(`sale_code`)) COLLATE utf8mb4_unicode_ci = LOWER(v_clean_id))
           )
         LIMIT 1;

        IF v_sale_id IS NOT NULL THEN
            SET v_is_legacy_mm = 1;
        END IF;
    END IF;

    IF v_sale_id IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '404|Customer order not found or unauthorized.';
    END IF;

    SET v_is_cancelled = IF(
        LOWER(TRIM(COALESCE(v_order_status, ''))) IN ('rejected', 'cancelled', 'canceled')
        OR LOWER(TRIM(COALESCE(v_otp_status, ''))) IN ('rejected', 'cancelled', 'canceled'),
        1, 0
    );

    SELECT `id`, `amount`, COALESCE(NULLIF(TRIM(`payment_mode`), ''), 'Full') COLLATE utf8mb4_unicode_ci,
           `payment_status` COLLATE utf8mb4_unicode_ci,
           COALESCE(`legacy_confirmed_baseline`, 0.00), `baseline_cutoff_attempt_id`
      INTO v_payment_id, v_payment_amount, v_payment_mode, v_payment_status,
           v_legacy_baseline, v_cutoff_attempt_id
      FROM `customer_payments`
     WHERE LOWER(TRIM(COALESCE(`seller_type`, ''))) COLLATE utf8mb4_unicode_ci = 'middleman'
       AND `seller_id` = p_middleman_user_id
       AND (
           (v_is_legacy_mm = 0 AND `sale_id` = v_sale_id)
           OR (COALESCE(v_order_code, '') <> '' AND LOWER(TRIM(COALESCE(`order_code`, ''))) COLLATE utf8mb4_unicode_ci = LOWER(v_order_code))
           OR (COALESCE(v_sale_code, '') <> '' AND LOWER(TRIM(COALESCE(`order_code`, ''))) COLLATE utf8mb4_unicode_ci = LOWER(v_sale_code))
       )
     ORDER BY `updated_at` DESC, `id` DESC
     LIMIT 1;

    IF v_payment_id IS NOT NULL THEN
        SELECT
            SUM(CASE WHEN `amount` <= 0.00 THEN 1 ELSE 0 END),
            SUM(CASE WHEN `amount` > 0.00 THEN 1 ELSE 0 END)
          INTO v_zero_amt_count, v_nonzero_count
          FROM `customer_payment_attempts`
         WHERE `customer_payment_id` = v_payment_id;

        SET v_zero_amt_count = COALESCE(v_zero_amt_count, 0);
        SET v_nonzero_count = COALESCE(v_nonzero_count, 0);

        SELECT
            COALESCE(SUM(CASE
                WHEN LOWER(TRIM(`attempt_status`)) = 'verified'
                 AND (v_cutoff_attempt_id IS NULL OR `id` > v_cutoff_attempt_id)
                THEN CASE
                    WHEN `amount` > 0.00 THEN `amount`
                    WHEN v_zero_amt_count = 1 AND v_nonzero_count = 0 AND COALESCE(v_payment_amount, 0.00) > 0.00 THEN v_payment_amount
                    WHEN v_zero_amt_count = 1 AND v_nonzero_count = 0 THEN GREATEST(0.00, COALESCE(v_total_amount, 0.00))
                    ELSE 0.00
                END
                ELSE 0.00 END), 0.00),
            COALESCE(SUM(CASE
                WHEN v_is_cancelled = 0 AND LOWER(TRIM(`attempt_status`)) IN ('pending verification', 'pending')
                THEN CASE
                    WHEN `amount` > 0.00 THEN `amount`
                    WHEN v_zero_amt_count = 1 AND v_nonzero_count = 0 AND COALESCE(v_payment_amount, 0.00) > 0.00 THEN v_payment_amount
                    WHEN v_zero_amt_count = 1 AND v_nonzero_count = 0 THEN GREATEST(0.00, COALESCE(v_total_amount, 0.00))
                    ELSE 0.00
                END
                ELSE 0.00 END), 0.00)
          INTO v_verified_attempts, v_pending_amount
          FROM `customer_payment_attempts`
         WHERE `customer_payment_id` = v_payment_id;

        SET v_confirmed_paid = COALESCE(v_legacy_baseline, 0.00) + COALESCE(v_verified_attempts, 0.00);
    ELSE
        SET v_confirmed_paid = COALESCE(v_amount_received, 0.00);
        SET v_pending_amount = 0.00;
    END IF;

    IF v_confirmed_paid <= 0.00 AND COALESCE(v_amount_received, 0.00) > 0.00 THEN
        SET v_confirmed_paid = v_amount_received;
    END IF;
    SET v_confirmed_paid = LEAST(COALESCE(v_total_amount, 0.00), GREATEST(0.00, v_confirmed_paid));

    SET v_remaining = IF(v_is_cancelled = 1, 0.00, GREATEST(0.00, COALESCE(v_total_amount, 0.00) - v_confirmed_paid));
    SET v_available_to_pay = IF(v_is_cancelled = 1, 0.00, GREATEST(0.00, COALESCE(v_total_amount, 0.00) - v_confirmed_paid - v_pending_amount));
    SET v_resolved_order_code = COALESCE(NULLIF(TRIM(v_order_code), ''), v_sale_code);
    SET v_resolved_pay_status = IF(
        v_is_cancelled = 1,
        'Cancelled',
        COALESCE(NULLIF(TRIM(v_payment_status), ''), NULLIF(TRIM(v_sale_payment_status), ''), 'Unpaid')
    );

    SELECT
        v_sale_id AS `order_id`,
        v_resolved_order_code AS `order_code`,
        COALESCE(v_total_amount, 0.00) AS `order_total`,
        v_confirmed_paid AS `verified_paid_amount`,
        v_pending_amount AS `pending_verification_amount`,
        v_remaining AS `remaining_balance`,
        v_available_to_pay AS `available_to_pay`,
        COALESCE(v_payment_mode, 'Full') AS `payment_mode`,
        v_resolved_pay_status AS `payment_status`;

    SELECT
        `id`,
        `attempt_number`,
        `payment_method`,
        CASE
            WHEN `amount` > 0.00 THEN `amount`
            WHEN v_zero_amt_count = 1 AND v_nonzero_count = 0 AND COALESCE(v_payment_amount, 0.00) > 0.00 THEN v_payment_amount
            WHEN v_zero_amt_count = 1 AND v_nonzero_count = 0 THEN GREATEST(0.00, COALESCE(v_total_amount, 0.00))
            ELSE 0.00
        END AS `amount`,
        `transaction_reference`,
        `transaction_date`,
        IF(LOWER(TRIM(`attempt_status`)) = 'pending', 'Pending Verification', `attempt_status`) AS `attempt_status`,
        `rejection_reason`,
        `submitted_at`,
        `reviewed_at`
      FROM `customer_payment_attempts`
     WHERE v_payment_id IS NOT NULL
       AND `customer_payment_id` = v_payment_id
     ORDER BY `attempt_number` DESC, `id` DESC;
END$$

DROP PROCEDURE IF EXISTS `sp_mc_order_payment_attempt_verify`$$
CREATE PROCEDURE `sp_mc_order_payment_attempt_verify`(
    IN p_middleman_user_id BIGINT,
    IN p_order_identifier  VARCHAR(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_attempt_id        BIGINT
)
BEGIN
    DECLARE v_now DATETIME(6) DEFAULT UTC_TIMESTAMP(6);
    DECLARE v_clean_id VARCHAR(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT TRIM(COALESCE(p_order_identifier, ''));
    DECLARE v_is_numeric TINYINT(1) DEFAULT 0;
    DECLARE v_is_legacy_mm TINYINT(1) DEFAULT 0;
    DECLARE v_sale_id BIGINT DEFAULT NULL;
    DECLARE v_customer_user_id BIGINT DEFAULT NULL;
    DECLARE v_buyer_id_raw VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_order_code VARCHAR(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_sale_code VARCHAR(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_total_amount DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_order_status VARCHAR(40) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_otp_status VARCHAR(40) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_resolved_order_code VARCHAR(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT '';

    DECLARE v_payment_id BIGINT DEFAULT NULL;
    DECLARE v_payment_amount DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_payment_status VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_legacy_baseline DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_cutoff_attempt_id INT DEFAULT NULL;
    DECLARE v_zero_amt_count INT DEFAULT 0;
    DECLARE v_nonzero_count INT DEFAULT 0;

    DECLARE v_attempt_status VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_attempt_amount DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_tr_ref VARCHAR(128) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_effective_amount DECIMAL(18,2) DEFAULT 0.00;

    DECLARE v_verified_attempts DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_pending_amount DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_pending_count INT DEFAULT 0;
    DECLARE v_confirmed_paid DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_clamped_paid DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_remaining_balance DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_available_to_pay DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_new_status VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT 'Unpaid';
    DECLARE v_ledger_status VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT 'Pending';
    DECLARE v_err_msg VARCHAR(255) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        RESIGNAL;
    END;

    IF v_clean_id = '' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '404|Customer order not found or unauthorized.';
    END IF;

    SET v_is_numeric = IF(v_clean_id REGEXP '^[0-9]+$', 1, 0);

    START TRANSACTION;

    SELECT `id`, `customer_user_id`, `order_code`, `sale_code`, `total_amount`, `order_status`, `otp_status`
      INTO v_sale_id, v_customer_user_id, v_order_code, v_sale_code, v_total_amount, v_order_status, v_otp_status
      FROM `vp_sales`
     WHERE `middleman_id` = p_middleman_user_id
       AND `vendor_id` = 0
       AND (
           (v_is_numeric = 1 AND `id` = CAST(v_clean_id AS UNSIGNED))
           OR (v_is_numeric = 0 AND (
               LOWER(TRIM(COALESCE(`order_code`, ''))) COLLATE utf8mb4_unicode_ci = LOWER(v_clean_id)
               OR LOWER(TRIM(COALESCE(`sale_code`, ''))) COLLATE utf8mb4_unicode_ci = LOWER(v_clean_id)
           ))
       )
     LIMIT 1
     FOR UPDATE;

    IF v_sale_id IS NULL THEN
        SELECT `id`, `buyer_id`, `sale_code`, `sale_code`, `total_amount`, `status`, COALESCE(`otp_status`, '')
          INTO v_sale_id, v_buyer_id_raw, v_order_code, v_sale_code, v_total_amount, v_order_status, v_otp_status
          FROM `middleman_sales`
         WHERE `middleman_id` = p_middleman_user_id
           AND LOWER(COALESCE(`buyer_type`, '')) = 'customer'
           AND LOWER(COALESCE(`status`, '')) <> 'draft'
           AND (
               (v_is_numeric = 1 AND `id` = CAST(v_clean_id AS UNSIGNED))
               OR (v_is_numeric = 0 AND LOWER(TRIM(`sale_code`)) COLLATE utf8mb4_unicode_ci = LOWER(v_clean_id))
           )
         LIMIT 1
         FOR UPDATE;

        IF v_sale_id IS NOT NULL THEN
            SET v_is_legacy_mm = 1;
            IF TRIM(COALESCE(v_buyer_id_raw, '')) REGEXP '^[0-9]+$' THEN
                SET v_customer_user_id = CAST(TRIM(v_buyer_id_raw) AS UNSIGNED);
            ELSE
                SELECT `UserId` INTO v_customer_user_id
                  FROM `Customers`
                 WHERE LOWER(TRIM(`CustomerCode`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_buyer_id_raw))
                 LIMIT 1;
            END IF;
        END IF;
    END IF;

    IF v_sale_id IS NULL THEN
        ROLLBACK;
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '404|Customer order not found or unauthorized.';
    END IF;

    IF LOWER(TRIM(COALESCE(v_order_status, ''))) IN ('rejected', 'cancelled', 'canceled')
       OR LOWER(TRIM(COALESCE(v_otp_status, ''))) IN ('rejected', 'cancelled', 'canceled') THEN
        ROLLBACK;
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '400|Cannot verify payment for a rejected or cancelled order.';
    END IF;

    SET v_resolved_order_code = COALESCE(NULLIF(TRIM(v_order_code), ''), v_sale_code);

    SELECT `id`, `amount`, `payment_status` COLLATE utf8mb4_unicode_ci,
           COALESCE(`legacy_confirmed_baseline`, 0.00), `baseline_cutoff_attempt_id`
      INTO v_payment_id, v_payment_amount, v_payment_status, v_legacy_baseline, v_cutoff_attempt_id
      FROM `customer_payments`
     WHERE LOWER(TRIM(COALESCE(`seller_type`, ''))) COLLATE utf8mb4_unicode_ci = 'middleman'
       AND `seller_id` = p_middleman_user_id
       AND (
           (v_is_legacy_mm = 0 AND `sale_id` = v_sale_id)
           OR (COALESCE(v_order_code, '') <> '' AND LOWER(TRIM(COALESCE(`order_code`, ''))) COLLATE utf8mb4_unicode_ci = LOWER(v_order_code))
           OR (COALESCE(v_sale_code, '') <> '' AND LOWER(TRIM(COALESCE(`order_code`, ''))) COLLATE utf8mb4_unicode_ci = LOWER(v_sale_code))
       )
     ORDER BY `updated_at` DESC, `id` DESC
     LIMIT 1
     FOR UPDATE;

    IF v_payment_id IS NULL THEN
        ROLLBACK;
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '404|Payment record not found.';
    END IF;

    SELECT `attempt_status` COLLATE utf8mb4_unicode_ci, `amount`, `transaction_reference` COLLATE utf8mb4_unicode_ci
      INTO v_attempt_status, v_attempt_amount, v_tr_ref
      FROM `customer_payment_attempts`
     WHERE `id` = p_attempt_id
       AND `customer_payment_id` = v_payment_id
     LIMIT 1
     FOR UPDATE;

    IF v_attempt_status IS NULL THEN
        ROLLBACK;
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '404|Payment attempt not found.';
    END IF;

    SELECT
        SUM(CASE WHEN `amount` <= 0.00 THEN 1 ELSE 0 END),
        SUM(CASE WHEN `amount` > 0.00 THEN 1 ELSE 0 END)
      INTO v_zero_amt_count, v_nonzero_count
      FROM `customer_payment_attempts`
     WHERE `customer_payment_id` = v_payment_id;
    SET v_zero_amt_count = COALESCE(v_zero_amt_count, 0);
    SET v_nonzero_count = COALESCE(v_nonzero_count, 0);

    IF LOWER(TRIM(v_attempt_status)) = 'verified' THEN
        SELECT
            COALESCE(SUM(CASE
                WHEN LOWER(TRIM(`attempt_status`)) = 'verified'
                 AND (v_cutoff_attempt_id IS NULL OR `id` > v_cutoff_attempt_id)
                THEN CASE
                    WHEN `amount` > 0.00 THEN `amount`
                    WHEN v_zero_amt_count = 1 AND v_nonzero_count = 0 AND COALESCE(v_payment_amount, 0.00) > 0.00 THEN v_payment_amount
                    WHEN v_zero_amt_count = 1 AND v_nonzero_count = 0 THEN GREATEST(0.00, COALESCE(v_total_amount, 0.00))
                    ELSE 0.00
                END
                ELSE 0.00 END), 0.00),
            COALESCE(SUM(CASE
                WHEN LOWER(TRIM(`attempt_status`)) IN ('pending verification', 'pending')
                THEN CASE
                    WHEN `amount` > 0.00 THEN `amount`
                    WHEN v_zero_amt_count = 1 AND v_nonzero_count = 0 AND COALESCE(v_payment_amount, 0.00) > 0.00 THEN v_payment_amount
                    WHEN v_zero_amt_count = 1 AND v_nonzero_count = 0 THEN GREATEST(0.00, COALESCE(v_total_amount, 0.00))
                    ELSE 0.00
                END
                ELSE 0.00 END), 0.00)
          INTO v_verified_attempts, v_pending_amount
          FROM `customer_payment_attempts`
         WHERE `customer_payment_id` = v_payment_id;

        SET v_clamped_paid = LEAST(COALESCE(v_total_amount, 0.00), GREATEST(0.00, COALESCE(v_legacy_baseline, 0.00) + COALESCE(v_verified_attempts, 0.00)));
        SET v_remaining_balance = GREATEST(0.00, COALESCE(v_total_amount, 0.00) - v_clamped_paid);
        SET v_available_to_pay = GREATEST(0.00, COALESCE(v_total_amount, 0.00) - v_clamped_paid - v_pending_amount);

        COMMIT;

        SELECT
            p_attempt_id AS `attempt_id`,
            'Verified' AS `attempt_status`,
            COALESCE(v_payment_status, 'Paid') AS `payment_status`,
            v_clamped_paid AS `verified_paid_amount`,
            v_pending_amount AS `pending_verification_amount`,
            v_remaining_balance AS `remaining_balance`,
            v_available_to_pay AS `available_to_pay`,
            1 AS `already_verified`,
            v_customer_user_id AS `customer_user_id`,
            v_resolved_order_code AS `order_code`,
            v_tr_ref AS `transaction_reference`,
            0.00 AS `effective_amount`;
    ELSE
        IF LOWER(TRIM(v_attempt_status)) NOT IN ('pending verification', 'pending') THEN
            SET v_err_msg = CONCAT('400|Cannot verify attempt in status ''', v_attempt_status, '''.');
            ROLLBACK;
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = v_err_msg;
        END IF;

        SET v_effective_amount = CASE
            WHEN COALESCE(v_attempt_amount, 0.00) > 0.00 THEN v_attempt_amount
            WHEN v_zero_amt_count = 1 AND v_nonzero_count = 0 AND COALESCE(v_payment_amount, 0.00) > 0.00 THEN v_payment_amount
            WHEN v_zero_amt_count = 1 AND v_nonzero_count = 0 THEN GREATEST(0.00, COALESCE(v_total_amount, 0.00))
            ELSE 0.00
        END;

        UPDATE `customer_payment_attempts`
           SET `attempt_status` = 'Verified',
               `reviewed_by_user_id` = p_middleman_user_id,
               `reviewed_at` = v_now,
               `amount` = IF(`amount` <= 0.00 AND v_effective_amount > 0.00, v_effective_amount, `amount`),
               `seller_type` = IF(COALESCE(NULLIF(TRIM(`seller_type`), ''), '') = '', 'Middleman', `seller_type`),
               `seller_id` = IF(COALESCE(`seller_id`, 0) <= 0, p_middleman_user_id, `seller_id`)
         WHERE `id` = p_attempt_id
           AND `customer_payment_id` = v_payment_id;

        SELECT
            COALESCE(SUM(CASE
                WHEN LOWER(TRIM(`attempt_status`)) = 'verified'
                 AND (v_cutoff_attempt_id IS NULL OR `id` > v_cutoff_attempt_id)
                THEN `amount` ELSE 0.00 END), 0.00),
            COALESCE(SUM(CASE
                WHEN LOWER(TRIM(`attempt_status`)) IN ('pending verification', 'pending')
                THEN `amount` ELSE 0.00 END), 0.00),
            SUM(CASE WHEN LOWER(TRIM(`attempt_status`)) IN ('pending verification', 'pending') THEN 1 ELSE 0 END)
          INTO v_verified_attempts, v_pending_amount, v_pending_count
          FROM `customer_payment_attempts`
         WHERE `customer_payment_id` = v_payment_id;

        SET v_confirmed_paid = COALESCE(v_legacy_baseline, 0.00) + COALESCE(v_verified_attempts, 0.00);
        SET v_clamped_paid = LEAST(COALESCE(v_total_amount, 0.00), GREATEST(0.00, v_confirmed_paid));
        SET v_remaining_balance = GREATEST(0.00, COALESCE(v_total_amount, 0.00) - v_clamped_paid);
        SET v_available_to_pay = GREATEST(0.00, COALESCE(v_total_amount, 0.00) - v_clamped_paid - v_pending_amount);

        SET v_new_status = CASE
            WHEN v_clamped_paid >= COALESCE(v_total_amount, 0.00) AND COALESCE(v_total_amount, 0.00) > 0.00 THEN 'Paid'
            WHEN v_clamped_paid > 0.00 THEN 'Partial'
            WHEN COALESCE(v_pending_count, 0) > 0 THEN 'Pending Verification'
            ELSE 'Unpaid'
        END;

        UPDATE `customer_payments`
           SET `payment_status` = v_new_status,
               `verified_by_user_id` = p_middleman_user_id,
               `verified_at` = v_now,
               `rejection_reason` = NULL,
               `updated_at` = v_now
         WHERE `id` = v_payment_id;

        IF v_is_legacy_mm = 0 THEN
            UPDATE `vp_sales`
               SET `amount_received` = v_clamped_paid,
                   `payment_status` = v_new_status,
                   `updated_at` = v_now
             WHERE `id` = v_sale_id
               AND `middleman_id` = p_middleman_user_id;
        END IF;

        IF COALESCE(v_order_code, '') <> '' OR COALESCE(v_sale_code, '') <> '' THEN
            SET v_ledger_status = CASE
                WHEN v_new_status = 'Paid' THEN 'Settled'
                WHEN v_new_status = 'Partial' THEN 'Partial'
                ELSE 'Pending'
            END;

            UPDATE `middleman_ledger`
               SET `settled_amount` = LEAST(GREATEST(`debit`, `credit`), v_clamped_paid),
                   `outstanding_amount` = v_remaining_balance,
                   `status` = v_ledger_status,
                   `updated_at` = v_now
             WHERE `middleman_id` = p_middleman_user_id
               AND (
                   (COALESCE(v_order_code, '') <> '' AND LOWER(TRIM(COALESCE(`transaction_id`, ''))) COLLATE utf8mb4_unicode_ci = LOWER(v_order_code))
                   OR (COALESCE(v_sale_code, '') <> '' AND LOWER(TRIM(COALESCE(`transaction_id`, ''))) COLLATE utf8mb4_unicode_ci = LOWER(v_sale_code))
               );

            UPDATE `vm_centralized_transactions`
               SET `paid_amount` = v_clamped_paid,
                   `outstanding_amount` = v_remaining_balance,
                   `payment_status` = v_new_status,
                   `updated_at` = v_now
             WHERE (COALESCE(v_order_code, '') <> '' AND (
                       LOWER(TRIM(COALESCE(`transaction_id`, ''))) COLLATE utf8mb4_unicode_ci = LOWER(v_order_code)
                       OR LOWER(TRIM(COALESCE(`order_reference`, ''))) COLLATE utf8mb4_unicode_ci = LOWER(v_order_code)
                   ))
                OR (COALESCE(v_sale_code, '') <> '' AND (
                       LOWER(TRIM(COALESCE(`transaction_id`, ''))) COLLATE utf8mb4_unicode_ci = LOWER(v_sale_code)
                       OR LOWER(TRIM(COALESCE(`order_reference`, ''))) COLLATE utf8mb4_unicode_ci = LOWER(v_sale_code)
                   ));
        END IF;

        COMMIT;

        SELECT
            p_attempt_id AS `attempt_id`,
            'Verified' AS `attempt_status`,
            v_new_status AS `payment_status`,
            v_clamped_paid AS `verified_paid_amount`,
            v_pending_amount AS `pending_verification_amount`,
            v_remaining_balance AS `remaining_balance`,
            v_available_to_pay AS `available_to_pay`,
            0 AS `already_verified`,
            v_customer_user_id AS `customer_user_id`,
            v_resolved_order_code AS `order_code`,
            v_tr_ref AS `transaction_reference`,
            v_effective_amount AS `effective_amount`;
    END IF;
END$$

DROP PROCEDURE IF EXISTS `sp_mc_order_payment_attempt_reject`$$
CREATE PROCEDURE `sp_mc_order_payment_attempt_reject`(
    IN p_middleman_user_id BIGINT,
    IN p_order_identifier  VARCHAR(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_attempt_id        BIGINT,
    IN p_reason            VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
)
BEGIN
    DECLARE v_now DATETIME(6) DEFAULT UTC_TIMESTAMP(6);
    DECLARE v_clean_id VARCHAR(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT TRIM(COALESCE(p_order_identifier, ''));
    DECLARE v_clean_reason VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT COALESCE(NULLIF(TRIM(p_reason), ''), 'Rejected by middleman');
    DECLARE v_is_numeric TINYINT(1) DEFAULT 0;
    DECLARE v_is_legacy_mm TINYINT(1) DEFAULT 0;
    DECLARE v_sale_id BIGINT DEFAULT NULL;
    DECLARE v_customer_user_id BIGINT DEFAULT NULL;
    DECLARE v_buyer_id_raw VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_order_code VARCHAR(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_sale_code VARCHAR(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_total_amount DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_resolved_order_code VARCHAR(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT '';

    DECLARE v_payment_id BIGINT DEFAULT NULL;
    DECLARE v_payment_amount DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_legacy_baseline DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_cutoff_attempt_id INT DEFAULT NULL;
    DECLARE v_zero_amt_count INT DEFAULT 0;
    DECLARE v_nonzero_count INT DEFAULT 0;

    DECLARE v_attempt_status VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_attempt_amount DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_tr_ref VARCHAR(128) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_effective_amount DECIMAL(18,2) DEFAULT 0.00;

    DECLARE v_verified_attempts DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_pending_amount DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_pending_count INT DEFAULT 0;
    DECLARE v_confirmed_paid DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_clamped_paid DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_remaining_balance DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_available_to_pay DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_new_status VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT 'Rejected';
    DECLARE v_ledger_status VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT 'Pending';
    DECLARE v_err_msg VARCHAR(255) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        RESIGNAL;
    END;

    IF v_clean_id = '' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '404|Customer order not found or unauthorized.';
    END IF;

    SET v_is_numeric = IF(v_clean_id REGEXP '^[0-9]+$', 1, 0);

    START TRANSACTION;

    SELECT `id`, `customer_user_id`, `order_code`, `sale_code`, `total_amount`
      INTO v_sale_id, v_customer_user_id, v_order_code, v_sale_code, v_total_amount
      FROM `vp_sales`
     WHERE `middleman_id` = p_middleman_user_id
       AND `vendor_id` = 0
       AND (
           (v_is_numeric = 1 AND `id` = CAST(v_clean_id AS UNSIGNED))
           OR (v_is_numeric = 0 AND (
               LOWER(TRIM(COALESCE(`order_code`, ''))) COLLATE utf8mb4_unicode_ci = LOWER(v_clean_id)
               OR LOWER(TRIM(COALESCE(`sale_code`, ''))) COLLATE utf8mb4_unicode_ci = LOWER(v_clean_id)
           ))
       )
     LIMIT 1
     FOR UPDATE;

    IF v_sale_id IS NULL THEN
        SELECT `id`, `buyer_id`, `sale_code`, `sale_code`, `total_amount`
          INTO v_sale_id, v_buyer_id_raw, v_order_code, v_sale_code, v_total_amount
          FROM `middleman_sales`
         WHERE `middleman_id` = p_middleman_user_id
           AND LOWER(COALESCE(`buyer_type`, '')) = 'customer'
           AND LOWER(COALESCE(`status`, '')) <> 'draft'
           AND (
               (v_is_numeric = 1 AND `id` = CAST(v_clean_id AS UNSIGNED))
               OR (v_is_numeric = 0 AND LOWER(TRIM(`sale_code`)) COLLATE utf8mb4_unicode_ci = LOWER(v_clean_id))
           )
         LIMIT 1
         FOR UPDATE;

        IF v_sale_id IS NOT NULL THEN
            SET v_is_legacy_mm = 1;
            IF TRIM(COALESCE(v_buyer_id_raw, '')) REGEXP '^[0-9]+$' THEN
                SET v_customer_user_id = CAST(TRIM(v_buyer_id_raw) AS UNSIGNED);
            ELSE
                SELECT `UserId` INTO v_customer_user_id
                  FROM `Customers`
                 WHERE LOWER(TRIM(`CustomerCode`)) COLLATE utf8mb4_unicode_ci = LOWER(TRIM(v_buyer_id_raw))
                 LIMIT 1;
            END IF;
        END IF;
    END IF;

    IF v_sale_id IS NULL THEN
        ROLLBACK;
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '404|Customer order not found or unauthorized.';
    END IF;

    SET v_resolved_order_code = COALESCE(NULLIF(TRIM(v_order_code), ''), v_sale_code);

    SELECT `id`, `amount`, COALESCE(`legacy_confirmed_baseline`, 0.00), `baseline_cutoff_attempt_id`
      INTO v_payment_id, v_payment_amount, v_legacy_baseline, v_cutoff_attempt_id
      FROM `customer_payments`
     WHERE LOWER(TRIM(COALESCE(`seller_type`, ''))) COLLATE utf8mb4_unicode_ci = 'middleman'
       AND `seller_id` = p_middleman_user_id
       AND (
           (v_is_legacy_mm = 0 AND `sale_id` = v_sale_id)
           OR (COALESCE(v_order_code, '') <> '' AND LOWER(TRIM(COALESCE(`order_code`, ''))) COLLATE utf8mb4_unicode_ci = LOWER(v_order_code))
           OR (COALESCE(v_sale_code, '') <> '' AND LOWER(TRIM(COALESCE(`order_code`, ''))) COLLATE utf8mb4_unicode_ci = LOWER(v_sale_code))
       )
     ORDER BY `updated_at` DESC, `id` DESC
     LIMIT 1
     FOR UPDATE;

    IF v_payment_id IS NULL THEN
        ROLLBACK;
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '404|Payment record not found.';
    END IF;

    SELECT `attempt_status` COLLATE utf8mb4_unicode_ci, `amount`, `transaction_reference` COLLATE utf8mb4_unicode_ci
      INTO v_attempt_status, v_attempt_amount, v_tr_ref
      FROM `customer_payment_attempts`
     WHERE `id` = p_attempt_id
       AND `customer_payment_id` = v_payment_id
     LIMIT 1
     FOR UPDATE;

    IF v_attempt_status IS NULL THEN
        ROLLBACK;
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '404|Payment attempt not found.';
    END IF;

    IF LOWER(TRIM(v_attempt_status)) NOT IN ('pending verification', 'pending') THEN
        SET v_err_msg = CONCAT('400|Cannot reject attempt in status ''', v_attempt_status, '''.');
        ROLLBACK;
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = v_err_msg;
    END IF;

    SELECT
        SUM(CASE WHEN `amount` <= 0.00 THEN 1 ELSE 0 END),
        SUM(CASE WHEN `amount` > 0.00 THEN 1 ELSE 0 END)
      INTO v_zero_amt_count, v_nonzero_count
      FROM `customer_payment_attempts`
     WHERE `customer_payment_id` = v_payment_id;
    SET v_zero_amt_count = COALESCE(v_zero_amt_count, 0);
    SET v_nonzero_count = COALESCE(v_nonzero_count, 0);

    SET v_effective_amount = CASE
        WHEN COALESCE(v_attempt_amount, 0.00) > 0.00 THEN v_attempt_amount
        WHEN v_zero_amt_count = 1 AND v_nonzero_count = 0 AND COALESCE(v_payment_amount, 0.00) > 0.00 THEN v_payment_amount
        WHEN v_zero_amt_count = 1 AND v_nonzero_count = 0 THEN GREATEST(0.00, COALESCE(v_total_amount, 0.00))
        ELSE 0.00
    END;

    UPDATE `customer_payment_attempts`
       SET `attempt_status` = 'Rejected',
           `rejection_reason` = v_clean_reason,
           `reviewed_by_user_id` = p_middleman_user_id,
           `reviewed_at` = v_now,
           `amount` = IF(`amount` <= 0.00 AND v_effective_amount > 0.00, v_effective_amount, `amount`),
           `seller_type` = IF(COALESCE(NULLIF(TRIM(`seller_type`), ''), '') = '', 'Middleman', `seller_type`),
           `seller_id` = IF(COALESCE(`seller_id`, 0) <= 0, p_middleman_user_id, `seller_id`)
     WHERE `id` = p_attempt_id
       AND `customer_payment_id` = v_payment_id;

    SELECT
        COALESCE(SUM(CASE
            WHEN LOWER(TRIM(`attempt_status`)) = 'verified'
             AND (v_cutoff_attempt_id IS NULL OR `id` > v_cutoff_attempt_id)
            THEN `amount` ELSE 0.00 END), 0.00),
        COALESCE(SUM(CASE
            WHEN LOWER(TRIM(`attempt_status`)) IN ('pending verification', 'pending')
            THEN `amount` ELSE 0.00 END), 0.00),
        SUM(CASE WHEN LOWER(TRIM(`attempt_status`)) IN ('pending verification', 'pending') THEN 1 ELSE 0 END)
      INTO v_verified_attempts, v_pending_amount, v_pending_count
      FROM `customer_payment_attempts`
     WHERE `customer_payment_id` = v_payment_id;

    SET v_confirmed_paid = COALESCE(v_legacy_baseline, 0.00) + COALESCE(v_verified_attempts, 0.00);
    SET v_clamped_paid = LEAST(COALESCE(v_total_amount, 0.00), GREATEST(0.00, v_confirmed_paid));
    SET v_remaining_balance = GREATEST(0.00, COALESCE(v_total_amount, 0.00) - v_clamped_paid);
    SET v_available_to_pay = GREATEST(0.00, COALESCE(v_total_amount, 0.00) - v_clamped_paid - v_pending_amount);

    SET v_new_status = CASE
        WHEN v_clamped_paid >= COALESCE(v_total_amount, 0.00) AND COALESCE(v_total_amount, 0.00) > 0.00 THEN 'Paid'
        WHEN v_clamped_paid > 0.00 THEN 'Partial'
        WHEN COALESCE(v_pending_count, 0) > 0 THEN 'Pending Verification'
        ELSE 'Rejected'
    END;

    UPDATE `customer_payments`
       SET `payment_status` = v_new_status,
           `rejection_reason` = v_clean_reason,
           `updated_at` = v_now
     WHERE `id` = v_payment_id;

    IF v_is_legacy_mm = 0 THEN
        UPDATE `vp_sales`
           SET `amount_received` = v_clamped_paid,
               `payment_status` = v_new_status,
               `updated_at` = v_now
         WHERE `id` = v_sale_id
           AND `middleman_id` = p_middleman_user_id;
    END IF;

    IF COALESCE(v_order_code, '') <> '' OR COALESCE(v_sale_code, '') <> '' THEN
        SET v_ledger_status = CASE
            WHEN v_new_status = 'Paid' THEN 'Settled'
            WHEN v_new_status = 'Partial' THEN 'Partial'
            ELSE 'Pending'
        END;

        UPDATE `middleman_ledger`
           SET `settled_amount` = LEAST(GREATEST(`debit`, `credit`), v_clamped_paid),
               `outstanding_amount` = v_remaining_balance,
               `status` = v_ledger_status,
               `updated_at` = v_now
         WHERE `middleman_id` = p_middleman_user_id
           AND (
               (COALESCE(v_order_code, '') <> '' AND LOWER(TRIM(COALESCE(`transaction_id`, ''))) COLLATE utf8mb4_unicode_ci = LOWER(v_order_code))
               OR (COALESCE(v_sale_code, '') <> '' AND LOWER(TRIM(COALESCE(`transaction_id`, ''))) COLLATE utf8mb4_unicode_ci = LOWER(v_sale_code))
           );

        UPDATE `vm_centralized_transactions`
           SET `paid_amount` = v_clamped_paid,
               `outstanding_amount` = v_remaining_balance,
               `payment_status` = v_new_status,
               `updated_at` = v_now
         WHERE (COALESCE(v_order_code, '') <> '' AND (
                   LOWER(TRIM(COALESCE(`transaction_id`, ''))) COLLATE utf8mb4_unicode_ci = LOWER(v_order_code)
                   OR LOWER(TRIM(COALESCE(`order_reference`, ''))) COLLATE utf8mb4_unicode_ci = LOWER(v_order_code)
               ))
            OR (COALESCE(v_sale_code, '') <> '' AND (
                   LOWER(TRIM(COALESCE(`transaction_id`, ''))) COLLATE utf8mb4_unicode_ci = LOWER(v_sale_code)
                   OR LOWER(TRIM(COALESCE(`order_reference`, ''))) COLLATE utf8mb4_unicode_ci = LOWER(v_sale_code)
               ));
    END IF;

    COMMIT;

    SELECT
        p_attempt_id AS `attempt_id`,
        'Rejected' AS `attempt_status`,
        v_new_status AS `payment_status`,
        v_clamped_paid AS `verified_paid_amount`,
        v_pending_amount AS `pending_verification_amount`,
        v_remaining_balance AS `remaining_balance`,
        v_available_to_pay AS `available_to_pay`,
        0 AS `already_verified`,
        v_customer_user_id AS `customer_user_id`,
        v_resolved_order_code AS `order_code`,
        v_tr_ref AS `transaction_reference`,
        v_effective_amount AS `effective_amount`;
END$$

-- ----------------------------------------------------------------------------
-- 8. Farmer Payment SPs (supports farmer_my_sales AND pre-OTP farmer_sell_products)
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_farmer_order_payments_get`$$
CREATE PROCEDURE `sp_farmer_order_payments_get`(
    IN p_farmer_user_id   BIGINT,
    IN p_order_identifier VARCHAR(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
)
BEGIN
    DECLARE v_clean_id VARCHAR(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT TRIM(COALESCE(p_order_identifier, ''));
    DECLARE v_is_numeric TINYINT(1) DEFAULT 0;
    DECLARE v_farmer_id BIGINT DEFAULT NULL;
    DECLARE v_my_sale_id BIGINT DEFAULT NULL;
    DECLARE v_sell_product_id BIGINT DEFAULT NULL;
    DECLARE v_link_id BIGINT DEFAULT NULL;
    DECLARE v_order_code VARCHAR(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_order_total DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_order_status VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_otp_status VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_sale_pay_status VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT 'Unpaid';
    DECLARE v_is_cancelled TINYINT(1) DEFAULT 0;
    DECLARE v_payment_id BIGINT DEFAULT NULL;
    DECLARE v_payment_mode VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT 'Full';
    DECLARE v_payment_status VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_legacy_baseline DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_cutoff_attempt_id INT DEFAULT NULL;
    DECLARE v_verified_attempts DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_pending_amount DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_confirmed_paid DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_remaining DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_available_to_pay DECIMAL(18,2) DEFAULT 0.00;

    SELECT `Id` INTO v_farmer_id FROM `Farmers` WHERE `UserId` = p_farmer_user_id LIMIT 1;
    IF v_farmer_id IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '404|Farmer profile not found.';
    END IF;

    SET v_is_numeric = IF(v_clean_id REGEXP '^[0-9]+$', 1, 0);

    -- Check confirmed farmer_my_sales first
    SELECT fms.`id`, fms.`sell_product_id`, fms.`sale_code`, fms.`total_revenue`, fms.`status`, fms.`payment_status`
      INTO v_my_sale_id, v_sell_product_id, v_order_code, v_order_total, v_order_status, v_sale_pay_status
      FROM `farmer_my_sales` fms
     WHERE fms.`farmer_id` = v_farmer_id
       AND fms.`is_active` = 1
       AND (
           (v_is_numeric = 1 AND (fms.`id` = CAST(v_clean_id AS UNSIGNED) OR fms.`sell_product_id` = CAST(v_clean_id AS UNSIGNED)))
           OR (v_is_numeric = 0 AND LOWER(TRIM(fms.`sale_code`)) COLLATE utf8mb4_unicode_ci = LOWER(v_clean_id))
       )
     LIMIT 1;

    -- Fallback: pre-OTP farmer_sell_products (FS- orders)
    IF v_sell_product_id IS NULL THEN
        SELECT fsp.`id`, fsp.`sale_code`, fsp.`total_amount`, fsp.`status`, COALESCE(fsp.`otp_status`, '')
          INTO v_sell_product_id, v_order_code, v_order_total, v_order_status, v_otp_status
          FROM `farmer_sell_products` fsp
         WHERE fsp.`farmer_id` = v_farmer_id
           AND fsp.`is_active` = 1
           AND (
               (v_is_numeric = 1 AND fsp.`id` = CAST(v_clean_id AS UNSIGNED))
               OR (v_is_numeric = 0 AND LOWER(TRIM(fsp.`sale_code`)) COLLATE utf8mb4_unicode_ci = LOWER(v_clean_id))
           )
         LIMIT 1;
    END IF;

    IF v_my_sale_id IS NULL AND v_sell_product_id IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '404|Order not found.';
    END IF;

    IF v_sell_product_id IS NOT NULL THEN
        SELECT `id`, COALESCE(NULLIF(TRIM(`order_code`), ''), v_order_code)
          INTO v_link_id, v_order_code
          FROM `customer_farmer_order_links`
         WHERE `farmer_sell_product_id` = v_sell_product_id
         LIMIT 1;
    END IF;

    SET v_is_cancelled = IF(
        LOWER(TRIM(COALESCE(v_order_status, ''))) IN ('cancelled', 'canceled', 'rejected')
        OR LOWER(TRIM(COALESCE(v_otp_status, ''))) IN ('cancelled', 'canceled', 'rejected'),
        1, 0
    );

    SELECT `id`, COALESCE(NULLIF(TRIM(`payment_mode`), ''), 'Full') COLLATE utf8mb4_unicode_ci,
           `payment_status` COLLATE utf8mb4_unicode_ci,
           COALESCE(`legacy_confirmed_baseline`, 0.00), `baseline_cutoff_attempt_id`
      INTO v_payment_id, v_payment_mode, v_payment_status, v_legacy_baseline, v_cutoff_attempt_id
      FROM `customer_payments`
     WHERE LOWER(TRIM(`seller_type`)) COLLATE utf8mb4_unicode_ci = 'farmer'
       AND `seller_id` = v_farmer_id
       AND (
           LOWER(TRIM(`order_code`)) COLLATE utf8mb4_unicode_ci = LOWER(v_order_code)
           OR (v_link_id IS NOT NULL AND `customer_farmer_order_link_id` = v_link_id)
           OR (v_my_sale_id IS NOT NULL AND `sale_id` = v_my_sale_id)
       )
     ORDER BY `updated_at` DESC, `id` DESC
     LIMIT 1;

    IF v_payment_id IS NOT NULL THEN
        SELECT
            COALESCE(SUM(CASE
                WHEN LOWER(TRIM(`attempt_status`)) = 'verified'
                 AND (v_cutoff_attempt_id IS NULL OR `id` > v_cutoff_attempt_id)
                THEN `amount` ELSE 0.00 END), 0.00),
            COALESCE(SUM(CASE
                WHEN v_is_cancelled = 0 AND LOWER(TRIM(`attempt_status`)) IN ('pending verification', 'pending')
                THEN `amount` ELSE 0.00 END), 0.00)
          INTO v_verified_attempts, v_pending_amount
          FROM `customer_payment_attempts`
         WHERE `customer_payment_id` = v_payment_id;

        SET v_confirmed_paid = LEAST(v_order_total, GREATEST(0.00, v_legacy_baseline + v_verified_attempts));
    ELSE
        SET v_confirmed_paid = 0.00;
        SET v_pending_amount = 0.00;
    END IF;

    SET v_remaining = IF(v_is_cancelled = 1, 0.00, GREATEST(0.00, v_order_total - v_confirmed_paid));
    SET v_available_to_pay = IF(v_is_cancelled = 1, 0.00, GREATEST(0.00, v_order_total - v_confirmed_paid - v_pending_amount));

    SELECT
        COALESCE(v_my_sale_id, v_sell_product_id) AS `order_id`,
        v_order_code AS `order_code`,
        v_order_total AS `order_total`,
        v_confirmed_paid AS `verified_paid_amount`,
        v_pending_amount AS `pending_verification_amount`,
        v_remaining AS `remaining_balance`,
        v_available_to_pay AS `available_to_pay`,
        IF(v_is_cancelled = 0 AND v_available_to_pay > 0.00, 1, 0) AS `can_make_payment`,
        COALESCE(v_payment_mode, 'Full') AS `payment_mode`,
        IF(v_is_cancelled = 1, 'Cancelled', COALESCE(v_payment_status, v_sale_pay_status, 'Unpaid')) AS `payment_status`;

    SELECT
        `id` AS `attempt_id`,
        `attempt_number`,
        `payment_method`,
        `amount`,
        `transaction_reference` AS `utr_number`,
        `transaction_date`,
        IF(LOWER(TRIM(`attempt_status`)) = 'pending', 'Pending Verification', `attempt_status`) AS `verification_status`,
        `rejection_reason`,
        `submitted_at`,
        `reviewed_at` AS `verified_at`
      FROM `customer_payment_attempts`
     WHERE v_payment_id IS NOT NULL
       AND `customer_payment_id` = v_payment_id
     ORDER BY `attempt_number` DESC, `id` DESC;
END$$

DROP PROCEDURE IF EXISTS `sp_farmer_order_payment_attempt_verify`$$
CREATE PROCEDURE `sp_farmer_order_payment_attempt_verify`(
    IN p_farmer_user_id   BIGINT,
    IN p_order_identifier VARCHAR(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_attempt_id       BIGINT
)
BEGIN
    DECLARE v_now DATETIME(6) DEFAULT UTC_TIMESTAMP(6);
    DECLARE v_clean_id VARCHAR(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT TRIM(COALESCE(p_order_identifier, ''));
    DECLARE v_is_numeric TINYINT(1) DEFAULT 0;
    DECLARE v_farmer_id BIGINT DEFAULT NULL;
    DECLARE v_my_sale_id BIGINT DEFAULT NULL;
    DECLARE v_sell_product_id BIGINT DEFAULT NULL;
    DECLARE v_link_id BIGINT DEFAULT NULL;
    DECLARE v_customer_user_id BIGINT DEFAULT NULL;
    DECLARE v_order_code VARCHAR(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_order_total DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_order_status VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_otp_status VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT '';
    DECLARE v_payment_id BIGINT DEFAULT NULL;
    DECLARE v_payment_status VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_legacy_baseline DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_cutoff_attempt_id INT DEFAULT NULL;
    DECLARE v_attempt_status VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_attempt_amount DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_tr_ref VARCHAR(128) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_verified_attempts DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_pending_amount DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_pending_count INT DEFAULT 0;
    DECLARE v_confirmed_paid DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_remaining_balance DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_available_to_pay DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_new_status VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT 'Unpaid';
    DECLARE v_err_msg VARCHAR(255) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        RESIGNAL;
    END;

    SELECT `Id` INTO v_farmer_id FROM `Farmers` WHERE `UserId` = p_farmer_user_id LIMIT 1;
    IF v_farmer_id IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '404|Farmer profile not found.';
    END IF;

    SET v_is_numeric = IF(v_clean_id REGEXP '^[0-9]+$', 1, 0);

    START TRANSACTION;

    SELECT fms.`id`, fms.`sell_product_id`, fms.`sale_code`, fms.`total_revenue`, fms.`status`
      INTO v_my_sale_id, v_sell_product_id, v_order_code, v_order_total, v_order_status
      FROM `farmer_my_sales` fms
     WHERE fms.`farmer_id` = v_farmer_id
       AND fms.`is_active` = 1
       AND (
           (v_is_numeric = 1 AND (fms.`id` = CAST(v_clean_id AS UNSIGNED) OR fms.`sell_product_id` = CAST(v_clean_id AS UNSIGNED)))
           OR (v_is_numeric = 0 AND LOWER(TRIM(fms.`sale_code`)) COLLATE utf8mb4_unicode_ci = LOWER(v_clean_id))
       )
     LIMIT 1
     FOR UPDATE;

    IF v_sell_product_id IS NULL THEN
        SELECT fsp.`id`, fsp.`sale_code`, fsp.`total_amount`, fsp.`status`, COALESCE(fsp.`otp_status`, '')
          INTO v_sell_product_id, v_order_code, v_order_total, v_order_status, v_otp_status
          FROM `farmer_sell_products` fsp
         WHERE fsp.`farmer_id` = v_farmer_id
           AND fsp.`is_active` = 1
           AND (
               (v_is_numeric = 1 AND fsp.`id` = CAST(v_clean_id AS UNSIGNED))
               OR (v_is_numeric = 0 AND LOWER(TRIM(fsp.`sale_code`)) COLLATE utf8mb4_unicode_ci = LOWER(v_clean_id))
           )
         LIMIT 1
         FOR UPDATE;
    END IF;

    IF v_my_sale_id IS NULL AND v_sell_product_id IS NULL THEN
        ROLLBACK;
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '404|Order not found.';
    END IF;

    IF LOWER(TRIM(COALESCE(v_order_status, ''))) IN ('cancelled', 'canceled', 'rejected')
       OR LOWER(TRIM(COALESCE(v_otp_status, ''))) IN ('cancelled', 'canceled', 'rejected') THEN
        ROLLBACK;
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '400|Cannot verify payment for a cancelled or rejected order.';
    END IF;

    IF v_sell_product_id IS NOT NULL THEN
        SELECT `id`, `customer_user_id`, COALESCE(NULLIF(TRIM(`order_code`), ''), v_order_code)
          INTO v_link_id, v_customer_user_id, v_order_code
          FROM `customer_farmer_order_links`
         WHERE `farmer_sell_product_id` = v_sell_product_id
         LIMIT 1;
    END IF;

    SELECT `id`, `customer_user_id`, `payment_status` COLLATE utf8mb4_unicode_ci,
           COALESCE(`legacy_confirmed_baseline`, 0.00), `baseline_cutoff_attempt_id`
      INTO v_payment_id, v_customer_user_id, v_payment_status, v_legacy_baseline, v_cutoff_attempt_id
      FROM `customer_payments`
     WHERE LOWER(TRIM(`seller_type`)) COLLATE utf8mb4_unicode_ci = 'farmer'
       AND `seller_id` = v_farmer_id
       AND (
           LOWER(TRIM(`order_code`)) COLLATE utf8mb4_unicode_ci = LOWER(v_order_code)
           OR (v_link_id IS NOT NULL AND `customer_farmer_order_link_id` = v_link_id)
           OR (v_my_sale_id IS NOT NULL AND `sale_id` = v_my_sale_id)
       )
     ORDER BY `updated_at` DESC, `id` DESC
     LIMIT 1
     FOR UPDATE;

    IF v_payment_id IS NULL THEN
        ROLLBACK;
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '404|Payment record not found.';
    END IF;

    SELECT `attempt_status` COLLATE utf8mb4_unicode_ci, `amount`, `transaction_reference` COLLATE utf8mb4_unicode_ci
      INTO v_attempt_status, v_attempt_amount, v_tr_ref
      FROM `customer_payment_attempts`
     WHERE `id` = p_attempt_id
       AND `customer_payment_id` = v_payment_id
     LIMIT 1
     FOR UPDATE;

    IF v_attempt_status IS NULL THEN
        ROLLBACK;
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '404|Payment attempt not found.';
    END IF;

    IF LOWER(TRIM(v_attempt_status)) = 'verified' THEN
        SELECT
            COALESCE(SUM(CASE
                WHEN LOWER(TRIM(`attempt_status`)) = 'verified'
                 AND (v_cutoff_attempt_id IS NULL OR `id` > v_cutoff_attempt_id)
                THEN `amount` ELSE 0.00 END), 0.00),
            COALESCE(SUM(CASE
                WHEN LOWER(TRIM(`attempt_status`)) IN ('pending verification', 'pending')
                THEN `amount` ELSE 0.00 END), 0.00)
          INTO v_verified_attempts, v_pending_amount
          FROM `customer_payment_attempts`
         WHERE `customer_payment_id` = v_payment_id;

        SET v_confirmed_paid = LEAST(v_order_total, GREATEST(0.00, v_legacy_baseline + v_verified_attempts));
        SET v_remaining_balance = GREATEST(0.00, v_order_total - v_confirmed_paid);
        SET v_available_to_pay = GREATEST(0.00, v_order_total - v_confirmed_paid - v_pending_amount);
        COMMIT;

        SELECT
            p_attempt_id AS `attempt_id`,
            'Verified' AS `attempt_status`,
            COALESCE(v_payment_status, 'Paid') AS `payment_status`,
            v_confirmed_paid AS `verified_paid_amount`,
            v_pending_amount AS `pending_verification_amount`,
            v_remaining_balance AS `remaining_balance`,
            v_available_to_pay AS `available_to_pay`,
            1 AS `already_verified`,
            v_customer_user_id AS `customer_user_id`,
            v_order_code AS `order_code`,
            v_tr_ref AS `transaction_reference`,
            0.00 AS `effective_amount`;
    ELSEIF LOWER(TRIM(v_attempt_status)) NOT IN ('pending verification', 'pending') THEN
        SET v_err_msg = CONCAT('400|Cannot verify attempt in status ''', v_attempt_status, '''.');
        ROLLBACK;
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = v_err_msg;
    ELSE
        UPDATE `customer_payment_attempts`
           SET `attempt_status` = 'Verified',
               `reviewed_by_user_id` = p_farmer_user_id,
               `reviewed_at` = v_now
         WHERE `id` = p_attempt_id
           AND `customer_payment_id` = v_payment_id;

        SELECT
            COALESCE(SUM(CASE
                WHEN LOWER(TRIM(`attempt_status`)) = 'verified'
                 AND (v_cutoff_attempt_id IS NULL OR `id` > v_cutoff_attempt_id)
                THEN `amount` ELSE 0.00 END), 0.00),
            COALESCE(SUM(CASE
                WHEN LOWER(TRIM(`attempt_status`)) IN ('pending verification', 'pending')
                THEN `amount` ELSE 0.00 END), 0.00),
            SUM(CASE WHEN LOWER(TRIM(`attempt_status`)) IN ('pending verification', 'pending') THEN 1 ELSE 0 END)
          INTO v_verified_attempts, v_pending_amount, v_pending_count
          FROM `customer_payment_attempts`
         WHERE `customer_payment_id` = v_payment_id;

        SET v_confirmed_paid = LEAST(v_order_total, GREATEST(0.00, v_legacy_baseline + v_verified_attempts));
        SET v_remaining_balance = GREATEST(0.00, v_order_total - v_confirmed_paid);
        SET v_available_to_pay = GREATEST(0.00, v_order_total - v_confirmed_paid - v_pending_amount);

        SET v_new_status = CASE
            WHEN v_confirmed_paid >= v_order_total AND v_order_total > 0.00 THEN 'Paid'
            WHEN v_confirmed_paid > 0.00 THEN 'Partial'
            WHEN COALESCE(v_pending_count, 0) > 0 THEN 'Pending Verification'
            ELSE 'Unpaid'
        END;

        UPDATE `customer_payments`
           SET `payment_status` = v_new_status,
               `verified_by_user_id` = p_farmer_user_id,
               `verified_at` = v_now,
               `rejection_reason` = NULL,
               `updated_at` = v_now
         WHERE `id` = v_payment_id;

        IF v_my_sale_id IS NOT NULL THEN
            UPDATE `farmer_my_sales`
               SET `payment_status` = v_new_status,
                   `updated_at` = v_now
             WHERE `id` = v_my_sale_id;
        END IF;

        COMMIT;

        SELECT
            p_attempt_id AS `attempt_id`,
            'Verified' AS `attempt_status`,
            v_new_status AS `payment_status`,
            v_confirmed_paid AS `verified_paid_amount`,
            v_pending_amount AS `pending_verification_amount`,
            v_remaining_balance AS `remaining_balance`,
            v_available_to_pay AS `available_to_pay`,
            0 AS `already_verified`,
            v_customer_user_id AS `customer_user_id`,
            v_order_code AS `order_code`,
            v_tr_ref AS `transaction_reference`,
            v_attempt_amount AS `effective_amount`;
    END IF;
END$$

DROP PROCEDURE IF EXISTS `sp_farmer_order_payment_attempt_reject`$$
CREATE PROCEDURE `sp_farmer_order_payment_attempt_reject`(
    IN p_farmer_user_id   BIGINT,
    IN p_order_identifier VARCHAR(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_attempt_id       BIGINT,
    IN p_reason           VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
)
BEGIN
    DECLARE v_now DATETIME(6) DEFAULT UTC_TIMESTAMP(6);
    DECLARE v_clean_id VARCHAR(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT TRIM(COALESCE(p_order_identifier, ''));
    DECLARE v_clean_reason VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT COALESCE(NULLIF(TRIM(p_reason), ''), 'Payment could not be verified.');
    DECLARE v_is_numeric TINYINT(1) DEFAULT 0;
    DECLARE v_farmer_id BIGINT DEFAULT NULL;
    DECLARE v_my_sale_id BIGINT DEFAULT NULL;
    DECLARE v_sell_product_id BIGINT DEFAULT NULL;
    DECLARE v_link_id BIGINT DEFAULT NULL;
    DECLARE v_customer_user_id BIGINT DEFAULT NULL;
    DECLARE v_order_code VARCHAR(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_order_total DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_payment_id BIGINT DEFAULT NULL;
    DECLARE v_legacy_baseline DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_cutoff_attempt_id INT DEFAULT NULL;
    DECLARE v_attempt_status VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_attempt_amount DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_tr_ref VARCHAR(128) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_verified_attempts DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_pending_amount DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_pending_count INT DEFAULT 0;
    DECLARE v_confirmed_paid DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_remaining_balance DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_available_to_pay DECIMAL(18,2) DEFAULT 0.00;
    DECLARE v_new_status VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT 'Rejected';
    DECLARE v_err_msg VARCHAR(255) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        RESIGNAL;
    END;

    SELECT `Id` INTO v_farmer_id FROM `Farmers` WHERE `UserId` = p_farmer_user_id LIMIT 1;
    IF v_farmer_id IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '404|Farmer profile not found.';
    END IF;

    SET v_is_numeric = IF(v_clean_id REGEXP '^[0-9]+$', 1, 0);

    START TRANSACTION;

    SELECT fms.`id`, fms.`sell_product_id`, fms.`sale_code`, fms.`total_revenue`
      INTO v_my_sale_id, v_sell_product_id, v_order_code, v_order_total
      FROM `farmer_my_sales` fms
     WHERE fms.`farmer_id` = v_farmer_id
       AND fms.`is_active` = 1
       AND (
           (v_is_numeric = 1 AND (fms.`id` = CAST(v_clean_id AS UNSIGNED) OR fms.`sell_product_id` = CAST(v_clean_id AS UNSIGNED)))
           OR (v_is_numeric = 0 AND LOWER(TRIM(fms.`sale_code`)) COLLATE utf8mb4_unicode_ci = LOWER(v_clean_id))
       )
     LIMIT 1
     FOR UPDATE;

    IF v_sell_product_id IS NULL THEN
        SELECT fsp.`id`, fsp.`sale_code`, fsp.`total_amount`
          INTO v_sell_product_id, v_order_code, v_order_total
          FROM `farmer_sell_products` fsp
         WHERE fsp.`farmer_id` = v_farmer_id
           AND fsp.`is_active` = 1
           AND (
               (v_is_numeric = 1 AND fsp.`id` = CAST(v_clean_id AS UNSIGNED))
               OR (v_is_numeric = 0 AND LOWER(TRIM(fsp.`sale_code`)) COLLATE utf8mb4_unicode_ci = LOWER(v_clean_id))
           )
         LIMIT 1
         FOR UPDATE;
    END IF;

    IF v_my_sale_id IS NULL AND v_sell_product_id IS NULL THEN
        ROLLBACK;
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '404|Order not found.';
    END IF;

    IF v_sell_product_id IS NOT NULL THEN
        SELECT `id`, `customer_user_id`, COALESCE(NULLIF(TRIM(`order_code`), ''), v_order_code)
          INTO v_link_id, v_customer_user_id, v_order_code
          FROM `customer_farmer_order_links`
         WHERE `farmer_sell_product_id` = v_sell_product_id
         LIMIT 1;
    END IF;

    SELECT `id`, `customer_user_id`, COALESCE(`legacy_confirmed_baseline`, 0.00), `baseline_cutoff_attempt_id`
      INTO v_payment_id, v_customer_user_id, v_legacy_baseline, v_cutoff_attempt_id
      FROM `customer_payments`
     WHERE LOWER(TRIM(`seller_type`)) COLLATE utf8mb4_unicode_ci = 'farmer'
       AND `seller_id` = v_farmer_id
       AND (
           LOWER(TRIM(`order_code`)) COLLATE utf8mb4_unicode_ci = LOWER(v_order_code)
           OR (v_link_id IS NOT NULL AND `customer_farmer_order_link_id` = v_link_id)
           OR (v_my_sale_id IS NOT NULL AND `sale_id` = v_my_sale_id)
       )
     ORDER BY `updated_at` DESC, `id` DESC
     LIMIT 1
     FOR UPDATE;

    IF v_payment_id IS NULL THEN
        ROLLBACK;
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '404|Payment record not found.';
    END IF;

    SELECT `attempt_status` COLLATE utf8mb4_unicode_ci, `amount`, `transaction_reference` COLLATE utf8mb4_unicode_ci
      INTO v_attempt_status, v_attempt_amount, v_tr_ref
      FROM `customer_payment_attempts`
     WHERE `id` = p_attempt_id
       AND `customer_payment_id` = v_payment_id
     LIMIT 1
     FOR UPDATE;

    IF v_attempt_status IS NULL THEN
        ROLLBACK;
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '404|Payment attempt not found.';
    END IF;

    IF LOWER(TRIM(v_attempt_status)) NOT IN ('pending verification', 'pending') THEN
        SET v_err_msg = CONCAT('400|Cannot reject attempt in status ''', v_attempt_status, '''.');
        ROLLBACK;
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = v_err_msg;
    END IF;

    UPDATE `customer_payment_attempts`
       SET `attempt_status` = 'Rejected',
           `rejection_reason` = v_clean_reason,
           `reviewed_by_user_id` = p_farmer_user_id,
           `reviewed_at` = v_now
     WHERE `id` = p_attempt_id
       AND `customer_payment_id` = v_payment_id;

    SELECT
        COALESCE(SUM(CASE
            WHEN LOWER(TRIM(`attempt_status`)) = 'verified'
             AND (v_cutoff_attempt_id IS NULL OR `id` > v_cutoff_attempt_id)
            THEN `amount` ELSE 0.00 END), 0.00),
        COALESCE(SUM(CASE
            WHEN LOWER(TRIM(`attempt_status`)) IN ('pending verification', 'pending')
            THEN `amount` ELSE 0.00 END), 0.00),
        SUM(CASE WHEN LOWER(TRIM(`attempt_status`)) IN ('pending verification', 'pending') THEN 1 ELSE 0 END)
      INTO v_verified_attempts, v_pending_amount, v_pending_count
      FROM `customer_payment_attempts`
     WHERE `customer_payment_id` = v_payment_id;

    SET v_confirmed_paid = LEAST(v_order_total, GREATEST(0.00, v_legacy_baseline + v_verified_attempts));
    SET v_remaining_balance = GREATEST(0.00, v_order_total - v_confirmed_paid);
    SET v_available_to_pay = GREATEST(0.00, v_order_total - v_confirmed_paid - v_pending_amount);

    SET v_new_status = CASE
        WHEN v_confirmed_paid >= v_order_total AND v_order_total > 0.00 THEN 'Paid'
        WHEN v_confirmed_paid > 0.00 THEN 'Partial'
        WHEN COALESCE(v_pending_count, 0) > 0 THEN 'Pending Verification'
        ELSE 'Rejected'
    END;

    UPDATE `customer_payments`
       SET `payment_status` = v_new_status,
           `rejection_reason` = v_clean_reason,
           `updated_at` = v_now
     WHERE `id` = v_payment_id;

    IF v_my_sale_id IS NOT NULL THEN
        UPDATE `farmer_my_sales`
           SET `payment_status` = v_new_status,
               `updated_at` = v_now
         WHERE `id` = v_my_sale_id;
    END IF;

    COMMIT;

    SELECT
        p_attempt_id AS `attempt_id`,
        'Rejected' AS `attempt_status`,
        v_new_status AS `payment_status`,
        v_confirmed_paid AS `verified_paid_amount`,
        v_pending_amount AS `pending_verification_amount`,
        v_remaining_balance AS `remaining_balance`,
        v_available_to_pay AS `available_to_pay`,
        0 AS `already_verified`,
        v_customer_user_id AS `customer_user_id`,
        v_order_code AS `order_code`,
        v_tr_ref AS `transaction_reference`,
        v_attempt_amount AS `effective_amount`;
END$$

DELIMITER ;
