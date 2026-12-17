-- ============================================================================
-- ARPPB: Vendor Portal End-to-End Audit Fixes – Stored Procedures
-- Script: VendorPortalAuditFixesStoredProcedures.sql
-- Scope:  VENDOR PORTAL ONLY (MySQL 8+ / MariaDB 11+)
-- Description:
--   1. Fixes VendorId auto-resolution (sp_vp_vendor_resolve)
--   2. Fixes MySQL left-to-right double-subtraction partial payment bug,
--      adds FOR UPDATE locks, p_amount > 0 guards, and strict VendorId filters
--      across all Ledger payment/receipt/settlement procedures
--   3. Fixes Purchase creation atomicity, MAX(Id)+1 code generation,
--      initial payment ledger voucher, stock source traceability, and
--      UpdatePurchaseStatus return set
--   4. Fixes Sale save/submit/cancel/order-status split-brain between
--      vp_sales/vp_finished_product_batches and vendor_finished_products/
--      vendor_customer_orders; removes dangerous first-customer / last-batch
--      fallbacks and prevents double stock deduction on re-submit
--   5. Fixes Processing batch stock validation, expense ledger posting,
--      output batch_code uniqueness, and Finished Product stock/status sync
--   6. Removes hardcoded '123456' OTP backdoor in sp_vp_otp_verify, adds
--      FOR UPDATE lock, expiry enforcement, and exact-transaction log sync
--   7. Aligns Vendor Dashboard summary and Customer Partner summaries with
--      live vp_sales data (excluding Draft/Cancelled)
-- ============================================================================

DELIMITER $$

-- ----------------------------------------------------------------------------
-- 1. sp_vp_vendor_resolve (Fixed to match actual Vendors & Users schema)
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_vp_vendor_resolve`$$
CREATE PROCEDURE `sp_vp_vendor_resolve`(IN p_user BIGINT)
BEGIN
  DECLARE v_vendor_id BIGINT DEFAULT NULL;
  DECLARE v_user_exists INT DEFAULT 0;
  DECLARE v_code VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;

  SELECT Id INTO v_vendor_id FROM Vendors WHERE UserId = p_user LIMIT 1;

  IF v_vendor_id IS NULL THEN
    SELECT COUNT(*) INTO v_user_exists FROM Users WHERE Id = p_user;
    IF v_user_exists > 0 THEN
      SET v_code = CONCAT('VEN-', YEAR(UTC_DATE()), '-', LPAD(p_user, 4, '0'));
      INSERT INTO Vendors (UserId, VendorCode, CreatedAt, UpdatedAt)
      VALUES (p_user, v_code, UTC_TIMESTAMP(6), UTC_TIMESTAMP(6));
      SET v_vendor_id = LAST_INSERT_ID();
    END IF;
  END IF;

  SELECT v_vendor_id AS vendor_id;
END$$

-- ----------------------------------------------------------------------------
-- 2. sp_vp_ledger_pay_core (Fixed partial payment status, locking & ownership)
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_vp_ledger_pay_core`$$
CREATE PROCEDURE `sp_vp_ledger_pay_core`(
  IN p_vendor BIGINT,
  IN p_entry BIGINT,
  IN p_party VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
  IN p_amount DECIMAL(18,2),
  IN p_mode VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
  IN p_ref VARCHAR(80) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
  OUT p_applied DECIMAL(18,2)
)
BEGIN
  DECLARE v_cat VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
  DECLARE v_status VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
  DECLARE v_total DECIMAL(18,2);
  DECLARE v_left DECIMAL(18,2);
  DECLARE v_party_name VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
  DECLARE v_txn VARCHAR(40) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
  DECLARE v_msg VARCHAR(255) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
  DECLARE v_p_code VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
  DECLARE v_p_party_cat VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
  DECLARE v_p_party_code VARCHAR(40) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
  DECLARE v_p_party_name VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;

  IF p_amount IS NULL OR p_amount <= 0 THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '400|Payment amount must be greater than zero.';
  END IF;

  IF p_entry IS NOT NULL THEN
    SET v_cat = NULL;
    SELECT ledger_category, status INTO v_cat, v_status
      FROM vp_ledger_entries
     WHERE id = p_entry AND vendor_id = p_vendor
     FOR UPDATE;
    IF v_cat IS NULL THEN
      SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '404|Payable entry not found.';
    END IF;
    IF v_cat <> 'Purchase' OR v_status = 'Cancelled' THEN
      SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '400|The selected entry is not an open payable.';
    END IF;
  ELSEIF NULLIF(TRIM(COALESCE(p_party, '')), '') IS NULL THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '400|Provide LedgerEntryId or PartyName.';
  END IF;

  -- Lock all matching open payables to prevent concurrent overpayment
  SELECT COALESCE(SUM(credit - settled_amount), 0), MIN(party_name), MIN(transaction_code)
    INTO v_total, v_party_name, v_txn
    FROM vp_ledger_entries
   WHERE vendor_id = p_vendor AND ledger_category = 'Purchase' AND status <> 'Cancelled' AND credit - settled_amount > 0
     AND ((p_entry IS NOT NULL AND id = p_entry)
          OR (p_entry IS NULL AND (party_name = TRIM(p_party) OR party_code = TRIM(p_party))))
   FOR UPDATE;

  IF v_total <= 0 THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '409|There are no pending payables to settle.';
  END IF;
  IF p_amount > v_total THEN
    SET v_msg = CONCAT('400|Amount exceeds the pending payable of ', fn_vp_money(v_total), '.');
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = v_msg;
  END IF;

  SET v_left = p_amount;
  BEGIN
    DECLARE v_done INT DEFAULT 0;
    DECLARE v_id BIGINT;
    DECLARE v_credit DECIMAL(18,2);
    DECLARE v_settled DECIMAL(18,2);
    DECLARE v_piece DECIMAL(18,2);
    DECLARE v_new_settled DECIMAL(18,2);
    DECLARE v_new_status VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_new BIGINT;
    DECLARE cur CURSOR FOR
      SELECT id, credit, settled_amount FROM vp_ledger_entries
       WHERE vendor_id = p_vendor AND ledger_category = 'Purchase' AND status <> 'Cancelled' AND credit - settled_amount > 0
         AND ((p_entry IS NOT NULL AND id = p_entry)
              OR (p_entry IS NULL AND (party_name = TRIM(p_party) OR party_code = TRIM(p_party))))
       ORDER BY entry_date, id;
    DECLARE CONTINUE HANDLER FOR NOT FOUND SET v_done = 1;
    OPEN cur;
    pay_loop: LOOP
      FETCH cur INTO v_id, v_credit, v_settled;
      IF v_done = 1 OR v_left <= 0 THEN LEAVE pay_loop; END IF;

      SET v_piece = LEAST(v_left, v_credit - v_settled);
      SET v_new_settled = ROUND(v_settled + v_piece, 2);
      SET v_new_status = IF(v_new_settled >= v_credit, 'Paid', 'Partial');

      UPDATE vp_ledger_entries
         SET settled_amount = v_new_settled,
             status = v_new_status,
             updated_at = UTC_TIMESTAMP(6)
       WHERE id = v_id AND vendor_id = p_vendor;

      INSERT INTO vp_ledger_entries
        (vendor_id, transaction_code, entry_date, description, party_name, party_code, party_category, ledger_category,
         debit, credit, status, settled_amount, payment_mode, reference_no, related_entry_id)
      SELECT p_vendor, transaction_code, UTC_TIMESTAMP(6), CONCAT('Payment against ', transaction_code), party_name, party_code,
             party_category, 'Payment', v_piece, 0, 'Paid', v_piece, NULLIF(TRIM(p_mode), ''), NULLIF(TRIM(p_ref), ''), id
        FROM vp_ledger_entries WHERE id = v_id;
      SET v_new = LAST_INSERT_ID();
      UPDATE vp_ledger_entries SET voucher_code = CONCAT('VCH-', LPAD(v_new, 4, '0')) WHERE id = v_new;
      INSERT INTO tmp_posted (id) VALUES (v_new);

      -- Synchronize supplier purchases and payments (STRICTLY scoped by VendorId)
      SET v_p_code = NULL;
      SET v_p_party_cat = NULL;
      SET v_p_party_code = NULL;
      SET v_p_party_name = NULL;
      SELECT transaction_code, party_category, party_code, party_name
        INTO v_p_code, v_p_party_cat, v_p_party_code, v_p_party_name
        FROM vp_ledger_entries WHERE id = v_id LIMIT 1;

      IF v_p_code IS NOT NULL THEN
        -- Set PaymentStatus using pre-update DueAmount BEFORE decrementing DueAmount!
        UPDATE vendor_farmer_purchases p
        INNER JOIN vendor_farmers f ON f.Id = p.FarmerId
           SET p.PaymentStatus = IF(GREATEST(0, p.DueAmount - v_piece) <= 0, 'Paid',
                                 IF(GREATEST(0, p.DueAmount - v_piece) < p.TotalAmount, 'Partial', 'Pending')),
               p.DueAmount = GREATEST(0, p.DueAmount - v_piece)
         WHERE f.VendorId = p_vendor AND p.PurchaseCode = v_p_code;

        UPDATE vendor_middleman_purchases p
        INNER JOIN vendor_middlemen m ON m.Id = p.MiddlemanId
           SET p.PaymentStatus = IF(GREATEST(0, p.DueAmount - v_piece) <= 0, 'Paid',
                                 IF(GREATEST(0, p.DueAmount - v_piece) < p.TotalAmount, 'Partial', 'Pending')),
               p.DueAmount = GREATEST(0, p.DueAmount - v_piece)
         WHERE m.VendorId = p_vendor AND p.PurchaseCode = v_p_code;

        IF v_p_party_cat = 'Farmer' OR v_p_code LIKE 'PUR-FAR-%' OR v_p_code LIKE 'PUR-F-%' THEN
          INSERT INTO vendor_farmer_payments
            (FarmerId, PaymentCode, VoucherNumber, Amount, PaymentMethod, PaymentDate, ReferenceNumber, Status, Notes, CreatedAt)
          SELECT f.Id, CONCAT('PAY-F-L', v_new), CONCAT('VCH-', LPAD(v_new, 4, '0')), v_piece,
                 COALESCE(NULLIF(TRIM(p_mode), ''), 'Bank Transfer'), UTC_TIMESTAMP(6), NULLIF(TRIM(p_ref), ''), 'Completed',
                 CONCAT('Settlement against ', v_p_code), UTC_TIMESTAMP(6)
            FROM vendor_farmers f
           WHERE f.VendorId = p_vendor
             AND ((v_p_party_code IS NOT NULL AND f.FarmerCode = v_p_party_code) OR f.FullName = v_p_party_name)
           ORDER BY (v_p_party_code IS NOT NULL AND f.FarmerCode = v_p_party_code) DESC
           LIMIT 1;
        ELSEIF v_p_party_cat = 'Middleman' OR v_p_code LIKE 'PUR-MID-%' OR v_p_code LIKE 'PUR-M-%' THEN
          INSERT INTO vendor_middleman_payments
            (MiddlemanId, PaymentCode, VoucherNumber, Amount, PaymentMethod, PaymentDate, ReferenceNumber, Status, Notes, CreatedAt)
          SELECT m.Id, CONCAT('PAY-M-L', v_new), CONCAT('VCH-', LPAD(v_new, 4, '0')), v_piece,
                 COALESCE(NULLIF(TRIM(p_mode), ''), 'Bank Transfer'), UTC_TIMESTAMP(6), NULLIF(TRIM(p_ref), ''), 'Completed',
                 CONCAT('Settlement against ', v_p_code), UTC_TIMESTAMP(6)
            FROM vendor_middlemen m
           WHERE m.VendorId = p_vendor
             AND ((v_p_party_code IS NOT NULL AND m.MiddlemanCode = v_p_party_code)
                  OR m.BusinessName = v_p_party_name OR m.FullName = v_p_party_name)
           ORDER BY (v_p_party_code IS NOT NULL AND m.MiddlemanCode = v_p_party_code) DESC
           LIMIT 1;
        END IF;
      END IF;

      SET v_left = v_left - v_piece;
    END LOOP;
    CLOSE cur;
  END;

  SET p_applied = p_amount - v_left;
  INSERT INTO vp_notifications (vendor_id, title, description, category, priority, reference_code, module_link)
  VALUES (p_vendor, 'Supplier Payment Recorded', CONCAT(fn_vp_money(p_applied), ' paid to ', v_party_name, '.'),
          'Payment', 'Medium', v_txn, '/vendor/ledger');
END$$

-- ----------------------------------------------------------------------------
-- 3. sp_vp_ledger_receipt_core (Fixed partial payment status, locking, ownership & OTP integrity)
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_vp_ledger_receipt_core`$$
CREATE PROCEDURE `sp_vp_ledger_receipt_core`(
  IN p_vendor BIGINT,
  IN p_sale BIGINT,
  IN p_customer BIGINT,
  IN p_amount DECIMAL(18,2),
  IN p_mode VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
  IN p_ref VARCHAR(80) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
  OUT p_applied DECIMAL(18,2)
)
BEGIN
  DECLARE v_cust BIGINT;
  DECLARE v_sale_otp VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
  DECLARE v_sale_status VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
  DECLARE v_sales_due DECIMAL(18,2);
  DECLARE v_opening DECIMAL(18,2) DEFAULT 0;
  DECLARE v_opening_paid DECIMAL(18,2) DEFAULT 0;
  DECLARE v_opening_left DECIMAL(18,2) DEFAULT 0;
  DECLARE v_left DECIMAL(18,2);
  DECLARE v_name VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
  DECLARE v_first_code VARCHAR(40) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
  DECLARE v_msg VARCHAR(255) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;

  IF p_amount IS NULL OR p_amount <= 0 THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '400|Receipt amount must be greater than zero.';
  END IF;

  SET v_cust = p_customer;
  IF p_sale IS NOT NULL THEN
    SET v_sale_otp = NULL;
    SELECT otp_status, order_status, customer_user_id, customer_name
      INTO v_sale_otp, v_sale_status, v_cust, v_name
      FROM vp_sales WHERE id = p_sale AND vendor_id = p_vendor FOR UPDATE;
    IF v_sale_otp IS NULL THEN
      SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '404|Sale not found.';
    END IF;
    IF v_sale_status IN ('Cancelled', 'Draft') THEN
      SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '409|Receipts cannot be recorded against draft or cancelled sales.';
    END IF;
  ELSEIF v_cust IS NULL THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '400|Provide SaleId or CustomerUserId.';
  END IF;

  -- Lock open sales for this vendor/customer
  SELECT COALESCE(SUM(total_amount - amount_received), 0), MIN(sale_code) INTO v_sales_due, v_first_code
    FROM vp_sales
   WHERE vendor_id = p_vendor
     AND (customer_user_id = v_cust OR p_sale IS NOT NULL)
     AND order_status NOT IN ('Cancelled', 'Draft')
     AND total_amount > amount_received
     AND (p_sale IS NULL OR id = p_sale)
   FOR UPDATE;

  IF p_sale IS NULL THEN
    SELECT COALESCE(MAX(opening_due), 0) INTO v_opening
      FROM vp_customer_settings WHERE vendor_id = p_vendor AND customer_user_id = v_cust;
    IF v_opening = 0 THEN
      SELECT COALESCE(MAX(OpeningBalance), 0) INTO v_opening
        FROM vendor_customers WHERE VendorId = p_vendor AND Id = v_cust;
    END IF;
    SELECT COALESCE(SUM(credit), 0) INTO v_opening_paid FROM vp_ledger_entries
     WHERE vendor_id = p_vendor AND ledger_category = 'Receipt' AND sale_id IS NULL AND party_category = 'Customer'
       AND related_entry_id IS NULL AND party_code = CONCAT('OPENING:', v_cust) AND status <> 'Cancelled';
    SET v_opening_left = GREATEST(0, v_opening - v_opening_paid);
  END IF;

  IF v_sales_due + v_opening_left <= 0 THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '409|There are no outstanding dues for this customer.';
  END IF;
  IF p_amount > v_sales_due + v_opening_left THEN
    SET v_msg = CONCAT('400|Amount exceeds the outstanding balance of ', fn_vp_money(v_sales_due + v_opening_left), '.');
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = v_msg;
  END IF;

  IF v_name IS NULL THEN
    SELECT CustomerName INTO v_name FROM vendor_customers WHERE VendorId = p_vendor AND Id = v_cust LIMIT 1;
    IF v_name IS NULL THEN
      SELECT FullName INTO v_name FROM Users WHERE Id = v_cust LIMIT 1;
    END IF;
    IF v_name IS NULL THEN
      SET v_name = 'Customer';
    END IF;
  END IF;

  SET v_left = p_amount;

  BEGIN
    DECLARE v_done INT DEFAULT 0;
    DECLARE v_sid BIGINT;
    DECLARE v_total DECIMAL(18,2);
    DECLARE v_recv DECIMAL(18,2);
    DECLARE v_piece DECIMAL(18,2);
    DECLARE v_new_recv DECIMAL(18,2);
    DECLARE v_new_pay_status VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_s_order_code VARCHAR(40) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_s_sale_code VARCHAR(40) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_sale_entry BIGINT;
    DECLARE v_new BIGINT;
    DECLARE cur CURSOR FOR
      SELECT id, total_amount, amount_received, order_code, sale_code FROM vp_sales
       WHERE vendor_id = p_vendor
         AND (customer_user_id = v_cust OR p_sale IS NOT NULL)
         AND order_status NOT IN ('Cancelled', 'Draft')
         AND total_amount > amount_received
         AND (p_sale IS NULL OR id = p_sale)
       ORDER BY sale_date, id;
    DECLARE CONTINUE HANDLER FOR NOT FOUND SET v_done = 1;
    OPEN cur;
    rec_loop: LOOP
      FETCH cur INTO v_sid, v_total, v_recv, v_s_order_code, v_s_sale_code;
      IF v_done = 1 OR v_left <= 0 THEN LEAVE rec_loop; END IF;

      SET v_piece = LEAST(v_left, v_total - v_recv);
      SET v_new_recv = ROUND(v_recv + v_piece, 2);
      SET v_new_pay_status = IF(v_new_recv >= v_total, 'Paid', IF(v_new_recv > 0, 'Partial', 'Unpaid'));

      -- Update vp_sales WITHOUT faking OTP verification!
      UPDATE vp_sales
         SET amount_received = v_new_recv,
             payment_status = v_new_pay_status,
             updated_at = UTC_TIMESTAMP(6)
       WHERE id = v_sid AND vendor_id = p_vendor;

      -- Check or auto-create parent sale ledger entry
      SET v_sale_entry = NULL;
      SELECT id INTO v_sale_entry FROM vp_ledger_entries
       WHERE vendor_id = p_vendor AND sale_id = v_sid AND ledger_category = 'Sale' AND status <> 'Cancelled'
       ORDER BY id LIMIT 1;

      IF v_sale_entry IS NULL THEN
        INSERT INTO vp_ledger_entries
          (vendor_id, transaction_code, entry_date, description, party_name, party_code, party_category, ledger_category,
           debit, credit, expected_payment_date, status, settled_amount, sale_id)
        SELECT p_vendor, sale_code, UTC_TIMESTAMP(6), CONCAT('Sale order ', sale_code, ' to ', customer_name),
               customer_name, customer_code, 'Customer', 'Sale',
               total_amount, 0, expected_payment_date, 'Unpaid', 0, id
          FROM vp_sales WHERE id = v_sid;
        SET v_sale_entry = LAST_INSERT_ID();
        UPDATE vp_ledger_entries SET voucher_code = CONCAT('VCH-', LPAD(v_sale_entry, 4, '0')) WHERE id = v_sale_entry;
      END IF;

      -- Update parent entry's settled amount and status using pre-computed values
      UPDATE vp_ledger_entries
         SET settled_amount = v_new_recv,
             status = IF(v_new_recv >= debit, 'Paid', 'Partial'),
             updated_at = UTC_TIMESTAMP(6)
       WHERE id = v_sale_entry;

      -- Insert separate receipt voucher
      INSERT INTO vp_ledger_entries
        (vendor_id, transaction_code, entry_date, description, party_name, party_code, party_category, ledger_category,
         debit, credit, status, settled_amount, payment_mode, reference_no, sale_id, related_entry_id)
      SELECT p_vendor, sale_code, UTC_TIMESTAMP(6), CONCAT('Receipt against ', sale_code), customer_name, customer_code,
             'Customer', 'Receipt', 0, v_piece, 'Paid', v_piece, NULLIF(TRIM(p_mode), ''), NULLIF(TRIM(p_ref), ''), id, v_sale_entry
        FROM vp_sales WHERE id = v_sid;
      SET v_new = LAST_INSERT_ID();
      UPDATE vp_ledger_entries SET voucher_code = CONCAT('VCH-', LPAD(v_new, 4, '0')) WHERE id = v_new;
      INSERT INTO tmp_posted (id) VALUES (v_new);

      -- Synchronize vendor_customer_orders STRICTLY for this vendor
      UPDATE vendor_customer_orders o
      INNER JOIN vendor_customers c ON c.Id = o.CustomerId
         SET o.DueAmount = GREATEST(0, v_total - v_new_recv)
       WHERE c.VendorId = p_vendor
         AND (o.OrderCode = v_s_order_code OR o.OrderCode = v_s_sale_code);

      SET v_left = v_left - v_piece;
    END LOOP;
    CLOSE cur;
  END;

  IF v_left > 0 AND v_opening_left > 0 THEN
    BEGIN
      DECLARE v_piece2 DECIMAL(18,2);
      DECLARE v_new2 BIGINT;
      SET v_piece2 = LEAST(v_left, v_opening_left);
      INSERT INTO vp_ledger_entries
        (vendor_id, transaction_code, entry_date, description, party_name, party_code, party_category, ledger_category,
         debit, credit, status, settled_amount, payment_mode, reference_no)
      VALUES (p_vendor, 'OPENING', UTC_TIMESTAMP(6), 'Receipt against opening dues', v_name, CONCAT('OPENING:', v_cust),
              'Customer', 'Receipt', 0, v_piece2, 'Paid', v_piece2, NULLIF(TRIM(p_mode), ''), NULLIF(TRIM(p_ref), ''));
      SET v_new2 = LAST_INSERT_ID();
      UPDATE vp_ledger_entries SET voucher_code = CONCAT('VCH-', LPAD(v_new2, 4, '0')) WHERE id = v_new2;
      INSERT INTO tmp_posted (id) VALUES (v_new2);
      SET v_left = v_left - v_piece2;
    END;
  END IF;

  SET p_applied = p_amount - v_left;
  INSERT INTO vp_notifications (vendor_id, title, description, category, priority, reference_code, module_link)
  VALUES (p_vendor, 'Customer Payment Received', CONCAT(fn_vp_money(p_applied), ' received from ', v_name, '.'),
          'Payment', 'Medium', v_first_code, '/vendor/ledger');
END$$

-- ----------------------------------------------------------------------------
-- 4. sp_vp_ledger_settle (Added p_amount > 0 guard & safe sale lookup)
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_vp_ledger_settle`$$
CREATE PROCEDURE `sp_vp_ledger_settle`(
  IN p_vendor BIGINT,
  IN p_id BIGINT,
  IN p_amount DECIMAL(18,2),
  IN p_mode VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
  IN p_ref VARCHAR(80) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
)
BEGIN
  DECLARE v_cat VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL;
  DECLARE v_status VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
  DECLARE v_pending DECIMAL(18,2);
  DECLARE v_sale BIGINT;
  DECLARE v_txn VARCHAR(40) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
  DECLARE v_amount DECIMAL(18,2);

  IF p_amount IS NOT NULL AND p_amount <= 0 THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '400|Settlement amount must be greater than zero.';
  END IF;

  SELECT ledger_category, status, sale_id, transaction_code,
         CASE ledger_category WHEN 'Purchase' THEN credit - settled_amount WHEN 'Sale' THEN debit - settled_amount ELSE 0 END
    INTO v_cat, v_status, v_sale, v_txn, v_pending
    FROM vp_ledger_entries WHERE id = p_id AND vendor_id = p_vendor;
  IF v_cat IS NULL THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '404|Ledger voucher not found.';
  END IF;
  IF v_status = 'Cancelled' OR v_pending <= 0 THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '409|This entry has nothing pending to settle.';
  END IF;

  SET v_amount = COALESCE(p_amount, v_pending);
  IF v_cat = 'Purchase' THEN
    CALL sp_vp_ledger_pay_supplier(p_vendor, p_id, NULL, v_amount, p_mode, p_ref);
  ELSEIF v_cat = 'Sale' THEN
    IF v_sale IS NULL AND v_txn IS NOT NULL THEN
      SELECT id INTO v_sale FROM vp_sales WHERE vendor_id = p_vendor AND (sale_code = v_txn OR order_code = v_txn) LIMIT 1;
    END IF;
    IF v_sale IS NULL THEN
      SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '404|Linked sale record not found for this receivable voucher.';
    END IF;
    CALL sp_vp_ledger_record_receipt(p_vendor, v_sale, NULL, v_amount, p_mode, p_ref);
  ELSE
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '400|Only purchase payables and sale receivables can be settled.';
  END IF;
END$$

-- ----------------------------------------------------------------------------
-- 5. sp_vp_ledger_resolve_receipt (Restricted to Vendor & actual Customers)
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_vp_ledger_resolve_receipt`$$
CREATE PROCEDURE `sp_vp_ledger_resolve_receipt`(
  IN p_vendor BIGINT,
  IN p_customer_ref VARCHAR(60) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
  IN p_sale_ref VARCHAR(60) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
)
BEGIN
  DECLARE v_sale BIGINT DEFAULT NULL;
  DECLARE v_cust BIGINT DEFAULT NULL;
  DECLARE v_ref VARCHAR(60) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
  DECLARE v_digits VARCHAR(60) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;

  SET v_ref = NULLIF(TRIM(COALESCE(p_sale_ref, '')), '');
  IF v_ref IS NOT NULL THEN
    SELECT s.id, s.customer_user_id INTO v_sale, v_cust
      FROM vp_sales s
     WHERE s.vendor_id = p_vendor AND s.order_status NOT IN ('Draft', 'Cancelled')
       AND (s.sale_code = v_ref OR s.order_code = v_ref OR CAST(s.id AS CHAR) COLLATE utf8mb4_unicode_ci = v_ref)
     LIMIT 1;

    IF v_sale IS NULL THEN
      SELECT e.sale_id, s.customer_user_id INTO v_sale, v_cust
        FROM vp_ledger_entries e
        LEFT JOIN vp_sales s ON s.id = e.sale_id AND s.vendor_id = p_vendor
       WHERE e.vendor_id = p_vendor
         AND (e.voucher_code = v_ref OR e.transaction_code = v_ref OR CAST(e.id AS CHAR) COLLATE utf8mb4_unicode_ci = v_ref)
       LIMIT 1;
    END IF;
  END IF;

  SET v_ref = NULLIF(TRIM(COALESCE(p_customer_ref, '')), '');
  IF v_cust IS NULL AND v_ref IS NOT NULL THEN
    SET v_digits = REGEXP_REPLACE(v_ref, '[^0-9]', '');

    -- 1. Check existing vp_sales for this vendor first (exact match on customer_code / customer_name / customer_user_id)
    SELECT s.customer_user_id INTO v_cust
      FROM vp_sales s
     WHERE s.vendor_id = p_vendor AND s.order_status NOT IN ('Draft', 'Cancelled')
       AND (s.customer_code COLLATE utf8mb4_unicode_ci = v_ref
            OR s.customer_name COLLATE utf8mb4_unicode_ci = v_ref
            OR CAST(s.customer_user_id AS CHAR) COLLATE utf8mb4_unicode_ci = v_ref)
     ORDER BY (s.total_amount - s.amount_received > 0) DESC, s.id DESC
     LIMIT 1;

    -- 2. Check vendor_customers for this vendor
    IF v_cust IS NULL THEN
      SELECT vc.Id INTO v_cust
        FROM vendor_customers vc
       WHERE vc.VendorId = p_vendor
         AND (CAST(vc.Id AS CHAR) COLLATE utf8mb4_unicode_ci = v_ref
              OR vc.CustomerCode COLLATE utf8mb4_unicode_ci = v_ref
              OR vc.CustomerName COLLATE utf8mb4_unicode_ci = v_ref
              OR vc.BusinessName COLLATE utf8mb4_unicode_ci = v_ref)
       ORDER BY (CAST(vc.Id AS CHAR) COLLATE utf8mb4_unicode_ci = v_ref) DESC, vc.Id
       LIMIT 1;
    END IF;

    -- 3. Check Customers joined with Users (ONLY actual customers, never farmers/vendors/middlemen)
    IF v_cust IS NULL THEN
      SELECT c.UserId INTO v_cust
        FROM Customers c
        INNER JOIN Users u ON u.Id = c.UserId
       WHERE CAST(c.UserId AS CHAR) COLLATE utf8mb4_unicode_ci = v_ref
          OR c.CustomerCode COLLATE utf8mb4_unicode_ci = v_ref
          OR u.FullName COLLATE utf8mb4_unicode_ci = v_ref
          OR u.Mobile COLLATE utf8mb4_unicode_ci = v_ref
       ORDER BY (CAST(c.UserId AS CHAR) COLLATE utf8mb4_unicode_ci = v_ref) DESC, c.UserId
       LIMIT 1;
    END IF;
  END IF;

  SELECT v_sale AS sale_id, v_cust AS customer_user_id;
END$$

-- ----------------------------------------------------------------------------
-- 6. sp_vp_ledger_list (Partition running balance by party_code + party_category)
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_vp_ledger_list`$$
CREATE PROCEDURE `sp_vp_ledger_list`(
  IN p_vendor BIGINT, IN p_id BIGINT,
  IN p_tab VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
  IN p_ledger_cat VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
  IN p_party_cat VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
  IN p_party VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
  IN p_status VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
  IN p_entry_type VARCHAR(10) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
  IN p_search VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
  IN p_from DATETIME, IN p_to_excl DATETIME, IN p_page INT, IN p_size INT, IN p_asc TINYINT
)
BEGIN
  DECLARE v_off INT;
  SET v_off = (GREATEST(p_page, 1) - 1) * p_size;

  SELECT COUNT(*) AS total FROM vp_ledger_entries e
   WHERE e.vendor_id = p_vendor AND (p_id IS NULL OR e.id = p_id)
     AND (p_tab IS NULL OR (p_tab = 'suppliers' AND e.party_category IN ('Farmer', 'Middleman'))
          OR (p_tab = 'customers' AND e.party_category = 'Customer')
          OR (p_tab = 'processing' AND e.ledger_category = 'Processing Expense'))
     AND (p_ledger_cat IS NULL OR e.ledger_category = p_ledger_cat)
     AND (p_party_cat IS NULL OR e.party_category = p_party_cat)
     AND (p_party IS NULL OR e.party_name = p_party OR e.party_code = p_party)
     AND (p_status IS NULL
          OR e.status = CASE p_status WHEN 'Pending' THEN 'Unpaid' WHEN 'Partially Paid' THEN 'Partial' ELSE p_status END
          OR (p_status = 'Overdue' AND e.status IN ('Unpaid', 'Partial') AND e.expected_payment_date < UTC_DATE()))
     AND (p_entry_type IS NULL OR (p_entry_type = 'debit' AND e.debit > 0) OR (p_entry_type = 'credit' AND e.credit > 0))
     AND (p_search IS NULL OR e.voucher_code LIKE CONCAT('%', p_search, '%') OR e.transaction_code LIKE CONCAT('%', p_search, '%')
          OR e.party_name LIKE CONCAT('%', p_search, '%') OR e.description LIKE CONCAT('%', p_search, '%'))
     AND (p_from IS NULL OR e.entry_date >= p_from) AND (p_to_excl IS NULL OR e.entry_date < p_to_excl);

  WITH r AS (
    SELECT x.id,
           SUM(CASE WHEN x.status = 'Cancelled' THEN 0
                    WHEN x.party_category IN ('Farmer', 'Middleman') THEN x.credit - x.debit
                    ELSE x.debit - x.credit END)
             OVER (PARTITION BY x.party_category, COALESCE(NULLIF(x.party_code, ''), x.party_name) ORDER BY x.entry_date, x.id) AS running_balance
      FROM vp_ledger_entries x WHERE x.vendor_id = p_vendor)
  SELECT e.*, COALESCE(r.running_balance, 0) AS running_balance
    FROM vp_ledger_entries e LEFT JOIN r ON r.id = e.id
   WHERE e.vendor_id = p_vendor AND (p_id IS NULL OR e.id = p_id)
     AND (p_tab IS NULL OR (p_tab = 'suppliers' AND e.party_category IN ('Farmer', 'Middleman'))
          OR (p_tab = 'customers' AND e.party_category = 'Customer')
          OR (p_tab = 'processing' AND e.ledger_category = 'Processing Expense'))
     AND (p_ledger_cat IS NULL OR e.ledger_category = p_ledger_cat)
     AND (p_party_cat IS NULL OR e.party_category = p_party_cat)
     AND (p_party IS NULL OR e.party_name = p_party OR e.party_code = p_party)
     AND (p_status IS NULL
          OR e.status = CASE p_status WHEN 'Pending' THEN 'Unpaid' WHEN 'Partially Paid' THEN 'Partial' ELSE p_status END
          OR (p_status = 'Overdue' AND e.status IN ('Unpaid', 'Partial') AND e.expected_payment_date < UTC_DATE()))
     AND (p_entry_type IS NULL OR (p_entry_type = 'debit' AND e.debit > 0) OR (p_entry_type = 'credit' AND e.credit > 0))
     AND (p_search IS NULL OR e.voucher_code LIKE CONCAT('%', p_search, '%') OR e.transaction_code LIKE CONCAT('%', p_search, '%')
          OR e.party_name LIKE CONCAT('%', p_search, '%') OR e.description LIKE CONCAT('%', p_search, '%'))
     AND (p_from IS NULL OR e.entry_date >= p_from) AND (p_to_excl IS NULL OR e.entry_date < p_to_excl)
   ORDER BY IF(p_asc = 1, e.entry_date, NULL) ASC, IF(p_asc = 1, e.id, NULL) ASC, e.entry_date DESC, e.id DESC
   LIMIT p_size OFFSET v_off;
END$$

-- ----------------------------------------------------------------------------
-- 7. sp_vp_ledger_summary (Accurate payables, receivables, expenses & COGS)
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_vp_ledger_summary`$$
CREATE PROCEDURE `sp_vp_ledger_summary`(IN p_vendor BIGINT)
BEGIN
  DECLARE v_purchases DECIMAL(18,2);
  DECLARE v_payables DECIMAL(18,2);
  DECLARE v_sales DECIMAL(18,2);
  DECLARE v_expenses DECIMAL(18,2);
  DECLARE v_received DECIMAL(18,2);
  DECLARE v_vouchers INT;
  DECLARE v_opening DECIMAL(18,2);
  DECLARE v_cogs DECIMAL(18,2);

  SELECT COALESCE(SUM(CASE WHEN ledger_category = 'Purchase' THEN credit END), 0),
         COALESCE(SUM(CASE WHEN ledger_category = 'Purchase' THEN GREATEST(0, credit - settled_amount) END), 0),
         COALESCE(SUM(CASE WHEN ledger_category = 'Sale' THEN debit END), 0),
         COALESCE(SUM(CASE WHEN ledger_category = 'Processing Expense' THEN debit END), 0),
         COALESCE(SUM(CASE WHEN ledger_category = 'Receipt' THEN credit END), 0),
         COUNT(*)
    INTO v_purchases, v_payables, v_sales, v_expenses, v_received, v_vouchers
    FROM vp_ledger_entries WHERE vendor_id = p_vendor AND status <> 'Cancelled';

  SELECT COALESCE(SUM(opening_due), 0) INTO v_opening
    FROM vp_customer_settings WHERE vendor_id = p_vendor AND is_active = 1;
  IF v_opening = 0 THEN
    SELECT COALESCE(SUM(OpeningBalance), 0) INTO v_opening
      FROM vendor_customers WHERE VendorId = p_vendor AND LOWER(COALESCE(Status, 'active')) = 'active';
  END IF;

  SELECT COALESCE(SUM(i.quantity * i.cost_per_unit), 0) INTO v_cogs
    FROM vp_sale_items i JOIN vp_sales s ON s.id = i.sale_id
   WHERE s.vendor_id = p_vendor AND s.order_status NOT IN ('Draft', 'Cancelled');

  SELECT v_purchases AS total_purchases,
         v_sales AS total_sales,
         v_expenses AS processing_expenses,
         v_payables AS total_payables,
         v_sales + v_opening AS total_receivables,
         v_received AS amount_received,
         GREATEST(0, (v_sales + v_opening) - v_received) AS outstanding_amount,
         v_sales - v_cogs - v_expenses AS estimated_profit,
         v_vouchers AS voucher_count;
END$$

-- ----------------------------------------------------------------------------
-- 8. sp_Vendor_CreateFarmerPurchase (Atomic, MAX(Id)+1 codes, initial payment voucher, no fake OTP)
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_Vendor_CreateFarmerPurchase`$$
CREATE PROCEDURE `sp_Vendor_CreateFarmerPurchase`(
    IN p_vendor_id BIGINT,
    IN p_farmer_id BIGINT,
    IN p_purchase_code VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_bill_number VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_crop_name VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_crop_variety VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_quantity DECIMAL(12,2),
    IN p_unit VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_rate_per_unit DECIMAL(12,2),
    IN p_total_amount DECIMAL(14,2),
    IN p_due_amount DECIMAL(14,2),
    IN p_payment_status VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_purchase_date DATETIME(6)
)
BEGIN
    DECLARE v_new_id BIGINT;
    DECLARE v_farmer_name VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_farmer_code VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_farmer_mobile VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_stock_id BIGINT;
    DECLARE v_stock_code VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_batch_num VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_mov_id BIGINT;
    DECLARE v_purchase_ledger_id BIGINT;
    DECLARE v_pay_ledger_id BIGINT;
    DECLARE v_vch_code VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_paid_now DECIMAL(14,2) DEFAULT 0.00;
    DECLARE v_clean_due DECIMAL(14,2) DEFAULT 0.00;
    DECLARE v_clean_status VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_next_stock_seq BIGINT DEFAULT 1;
    DECLARE v_resolved_farmer_id BIGINT DEFAULT NULL;
    DECLARE v_reg_farmer_id BIGINT DEFAULT NULL;
    DECLARE v_reg_code VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_reg_name VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_reg_email VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_reg_mobile VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_reg_village VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_reg_district VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_reg_state VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_reg_pin VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; RESIGNAL; END;

    IF p_quantity IS NULL OR p_quantity <= 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '400|Purchase quantity must be greater than zero.';
    END IF;
    IF p_rate_per_unit IS NULL OR p_rate_per_unit < 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '400|Rate per unit cannot be negative.';
    END IF;
    IF p_total_amount IS NULL OR p_total_amount < 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '400|Total amount cannot be negative.';
    END IF;

    SELECT `Id` INTO v_resolved_farmer_id
      FROM `vendor_farmers`
     WHERE `Id` = p_farmer_id AND `VendorId` = p_vendor_id
     LIMIT 1;

    IF v_resolved_farmer_id IS NULL THEN
        SELECT f.`Id`, f.`FarmerCode`, u.`FullName`, u.`Email`, u.`Mobile`,
               f.`Village`, f.`District`, f.`State`, f.`PinCode`
          INTO v_reg_farmer_id, v_reg_code, v_reg_name, v_reg_email, v_reg_mobile,
               v_reg_village, v_reg_district, v_reg_state, v_reg_pin
          FROM `Farmers` f
          INNER JOIN `Users` u ON u.`Id` = f.`UserId`
         WHERE (f.`Id` = p_farmer_id OR f.`UserId` = p_farmer_id)
           AND u.`IsActive` = 1
         LIMIT 1;

        IF v_reg_farmer_id IS NULL THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '404|Farmer not found for this vendor.';
        END IF;

        SELECT `Id` INTO v_resolved_farmer_id
          FROM `vendor_farmers`
         WHERE `VendorId` = p_vendor_id
           AND (
               (`FarmerCode` COLLATE utf8mb4_unicode_ci = v_reg_code COLLATE utf8mb4_unicode_ci)
               OR (v_reg_mobile IS NOT NULL AND v_reg_mobile <> '' AND RIGHT(REGEXP_REPLACE(COALESCE(`MobileNumber`, ''), '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci = RIGHT(REGEXP_REPLACE(v_reg_mobile, '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci)
           )
         LIMIT 1;

        IF v_resolved_farmer_id IS NULL THEN
            INSERT INTO `vendor_farmers` (
                `VendorId`, `FarmerCode`, `FullName`, `Email`, `MobileNumber`,
                `Village`, `District`, `State`, `PinCode`,
                `Status`, `RegisteredAt`, `CreatedAt`, `UpdatedAt`
            ) VALUES (
                p_vendor_id, v_reg_code, COALESCE(v_reg_name, 'Farmer'), v_reg_email, COALESCE(v_reg_mobile, ''),
                COALESCE(v_reg_village, ''), COALESCE(v_reg_district, ''), COALESCE(v_reg_state, 'Andhra Pradesh'), v_reg_pin,
                'Active', UTC_TIMESTAMP(6), UTC_TIMESTAMP(6), UTC_TIMESTAMP(6)
            );
            SET v_resolved_farmer_id = LAST_INSERT_ID();
        END IF;
    ELSE
        SELECT f.`Id`
          INTO v_reg_farmer_id
          FROM `vendor_farmers` vf
          INNER JOIN `Farmers` f ON (
              (vf.`FarmerCode` IS NOT NULL AND vf.`FarmerCode` <> '' AND f.`FarmerCode` COLLATE utf8mb4_unicode_ci = vf.`FarmerCode` COLLATE utf8mb4_unicode_ci)
              OR EXISTS (
                  SELECT 1 FROM `Users` u
                  WHERE u.`Id` = f.`UserId`
                    AND u.`IsActive` = 1
                    AND vf.`MobileNumber` IS NOT NULL AND vf.`MobileNumber` <> ''
                    AND RIGHT(REGEXP_REPLACE(COALESCE(u.`Mobile`, ''), '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci = RIGHT(REGEXP_REPLACE(vf.`MobileNumber`, '[^0-9]', ''), 10) COLLATE utf8mb4_unicode_ci
              )
          )
         WHERE vf.`Id` = v_resolved_farmer_id
         LIMIT 1;
    END IF;

    SET p_farmer_id = v_resolved_farmer_id;

    IF p_purchase_date IS NULL THEN
        SET p_purchase_date = UTC_TIMESTAMP(6);
    END IF;

    SET v_clean_due = LEAST(p_total_amount, GREATEST(0, COALESCE(p_due_amount, p_total_amount)));
    SET v_paid_now = ROUND(p_total_amount - v_clean_due, 2);
    SET v_clean_status = CASE
        WHEN LOWER(COALESCE(p_payment_status, '')) = 'draft' THEN 'Draft'
        WHEN v_clean_due <= 0 THEN 'Paid'
        WHEN v_clean_due < p_total_amount THEN 'Partial'
        ELSE 'Pending'
    END;

    START TRANSACTION;

    INSERT INTO `vendor_farmer_purchases` (
        `FarmerId`, `PurchaseCode`, `BillNumber`, `CropName`, `CropVariety`,
        `Quantity`, `Unit`, `RatePerUnit`, `TotalAmount`, `DueAmount`,
        `PaymentStatus`, `PurchaseDate`, `CreatedAt`
    ) VALUES (
        p_farmer_id, p_purchase_code, p_bill_number, TRIM(p_crop_name), COALESCE(NULLIF(TRIM(p_crop_variety), ''), 'Standard'),
        p_quantity, COALESCE(NULLIF(TRIM(p_unit), ''), 'Quintal'), p_rate_per_unit, p_total_amount, v_clean_due,
        v_clean_status, p_purchase_date, UTC_TIMESTAMP(6)
    );
    SET v_new_id = LAST_INSERT_ID();

    SELECT `FullName`, `FarmerCode`, `MobileNumber`
      INTO v_farmer_name, v_farmer_code, v_farmer_mobile
      FROM `vendor_farmers`
     WHERE `Id` = p_farmer_id;

    -- Check if AFTER INSERT trigger already created the raw material stock row (prevents duplicate stock!)
    SET v_stock_id = NULL;
    SELECT `Id` INTO v_stock_id
      FROM `vendor_raw_material_stocks`
     WHERE `VendorId` = p_vendor_id AND `PurchaseId` = p_purchase_code
     ORDER BY `Id` ASC
     LIMIT 1;

    IF v_clean_status = 'Draft' THEN
        -- Draft purchases must NOT add raw material stock
        IF v_stock_id IS NOT NULL THEN
            DELETE FROM `vendor_stock_movements` WHERE `StockId` = v_stock_id;
            DELETE FROM `vendor_raw_material_stocks` WHERE `Id` = v_stock_id;
            SET v_stock_id = NULL;
        END IF;
    ELSE
        IF v_stock_id IS NULL THEN
            -- Auto-inward to vendor_raw_material_stocks using collision-free MAX(Id)+1
            SELECT COALESCE(MAX(`Id`), 0) + 1 INTO v_next_stock_seq FROM `vendor_raw_material_stocks`;
            SET v_stock_code = CONCAT('STK-', LPAD(v_next_stock_seq, 4, '0'));
            SET v_batch_num = CONCAT('BCH-', UPPER(LEFT(REPLACE(TRIM(p_crop_name), ' ', ''), 3)), '-', LPAD(v_next_stock_seq, 4, '0'));

            INSERT INTO `vendor_raw_material_stocks` (
                `VendorId`, `StockCode`, `CropName`, `CropVariety`, `SupplierName`,
                `SupplierCategory`, `PurchaseId`, `BatchNumber`, `PurchaseDate`,
                `PurchasedQuantity`, `ProcessedQuantity`, `AvailableQuantity`, `Unit`,
                `AverageCost`, `QualityGrade`, `Status`, `MinThresholdQuantity`,
                `CreatedAt`, `UpdatedAt`
            ) VALUES (
                p_vendor_id, v_stock_code, TRIM(p_crop_name), COALESCE(NULLIF(TRIM(p_crop_variety), ''), 'Standard'), COALESCE(v_farmer_name, 'Farmer'),
                'Farmer', p_purchase_code, v_batch_num, p_purchase_date,
                p_quantity, 0.00, p_quantity, COALESCE(NULLIF(TRIM(p_unit), ''), 'Quintal'),
                p_rate_per_unit, 'Grade A (Standard FAQ)', 'In Stock', 15.00,
                UTC_TIMESTAMP(6), UTC_TIMESTAMP(6)
            );
            SET v_stock_id = LAST_INSERT_ID();

            INSERT INTO `vendor_stock_movements` (
                `StockId`, `MovementCode`, `MovementDate`, `BatchNumber`, `CropName`,
                `MovementType`, `ReferenceId`, `QuantityChange`, `Unit`, `BalanceAfter`,
                `Remarks`, `CreatedAt`
            ) VALUES (
                v_stock_id, CONCAT('TMP-MOV-', v_stock_id), UTC_TIMESTAMP(6), v_batch_num, TRIM(p_crop_name),
                'Purchase Inward', p_purchase_code, p_quantity, COALESCE(NULLIF(TRIM(p_unit), ''), 'Quintal'), p_quantity,
                CONCAT('Stock inward for ', TRIM(p_crop_name), ' (Farmer purchase from ', COALESCE(v_farmer_name, 'Farmer'), ')'),
                UTC_TIMESTAMP(6)
            );
            SET v_mov_id = LAST_INSERT_ID();
            UPDATE `vendor_stock_movements` SET `MovementCode` = CONCAT('MOV-', LPAD(v_mov_id, 4, '0')) WHERE `Id` = v_mov_id;
        END IF;

        IF NOT EXISTS (SELECT 1 FROM `vendor_stock_source_links` WHERE `StockId` = v_stock_id AND `FarmerPurchaseId` = v_new_id) THEN
            INSERT INTO `vendor_stock_source_links` (`StockId`, `FarmerPurchaseId`, `MiddlemanPurchaseId`, `CreatedAt`)
            VALUES (v_stock_id, v_new_id, NULL, UTC_TIMESTAMP(6));
        END IF;
    END IF;

    -- Cross-populate vp_ledger_entries with collision-free LAST_INSERT_ID voucher_code
    INSERT INTO `vp_ledger_entries` (
        `vendor_id`, `voucher_code`, `transaction_code`, `entry_date`,
        `description`, `party_name`, `party_code`, `party_category`,
        `ledger_category`, `debit`, `credit`, `expected_payment_date`,
        `status`, `settled_amount`, `created_at`, `updated_at`
    ) VALUES (
        p_vendor_id, CONCAT('TMP-VCH-', v_new_id), p_purchase_code, p_purchase_date,
        CONCAT('Farmer Procurement - ', TRIM(p_crop_name), ' (', p_quantity, ' ', COALESCE(NULLIF(TRIM(p_unit), ''), 'Quintal'), ')'),
        COALESCE(v_farmer_name, 'Farmer'), v_farmer_code, 'Farmer',
        'Purchase', 0.00, p_total_amount, DATE(p_purchase_date),
        CASE WHEN v_clean_due <= 0 THEN 'Paid' WHEN v_clean_due < p_total_amount THEN 'Partial' ELSE 'Unpaid' END,
        v_paid_now, UTC_TIMESTAMP(6), UTC_TIMESTAMP(6)
    );
    SET v_purchase_ledger_id = LAST_INSERT_ID();
    SET v_vch_code = CONCAT('VCH-', LPAD(v_purchase_ledger_id, 4, '0'));
    UPDATE `vp_ledger_entries` SET `voucher_code` = v_vch_code WHERE `id` = v_purchase_ledger_id;

    -- If an initial payment was made, post BOTH a Payment ledger debit voucher AND vendor_farmer_payments row
    IF v_paid_now > 0 THEN
        INSERT INTO `vp_ledger_entries` (
            `vendor_id`, `voucher_code`, `transaction_code`, `entry_date`,
            `description`, `party_name`, `party_code`, `party_category`,
            `ledger_category`, `debit`, `credit`, `status`, `settled_amount`,
            `payment_mode`, `reference_no`, `related_entry_id`, `created_at`, `updated_at`
        ) VALUES (
            p_vendor_id, CONCAT('TMP-PAY-', v_purchase_ledger_id), p_purchase_code, p_purchase_date,
            CONCAT('Initial payment against ', p_purchase_code),
            COALESCE(v_farmer_name, 'Farmer'), v_farmer_code, 'Farmer',
            'Payment', v_paid_now, 0.00, 'Paid', v_paid_now,
            'Bank Transfer', p_purchase_code, v_purchase_ledger_id, UTC_TIMESTAMP(6), UTC_TIMESTAMP(6)
        );
        SET v_pay_ledger_id = LAST_INSERT_ID();
        UPDATE `vp_ledger_entries` SET `voucher_code` = CONCAT('VCH-', LPAD(v_pay_ledger_id, 4, '0')) WHERE `id` = v_pay_ledger_id;

        INSERT INTO `vendor_farmer_payments` (
            `FarmerId`, `PaymentCode`, `VoucherNumber`, `Amount`,
            `PaymentMethod`, `PaymentDate`, `ReferenceNumber`, `Status`,
            `Notes`, `CreatedAt`
        ) VALUES (
            p_farmer_id, CONCAT('PAY-F-L', v_pay_ledger_id), CONCAT('VCH-', LPAD(v_pay_ledger_id, 4, '0')), v_paid_now,
            'Bank Transfer', p_purchase_date, p_purchase_code, 'Completed',
            CONCAT('Initial payment for purchase ', p_purchase_code), UTC_TIMESTAMP(6)
        );
    END IF;

    COMMIT;

    -- Route order to the specific registered Farmer's Farmer Portal -> Vendor Orders
    IF v_reg_farmer_id IS NOT NULL AND v_clean_status <> 'Draft' THEN
        INSERT IGNORE INTO `farmer_sell_products` (
            `sale_code`, `farmer_id`, `crop_id`, `buyer_category`, `buyer_name`, `buyer_mobile`,
            `crop_name`, `crop_variety`, `quality_grade`, `selling_quantity`, `unit`,
            `price_per_unit`, `total_amount`, `pickup_location`, `expected_pickup_date`,
            `notes`, `status`, `otp_status`, `is_active`, `created_at`, `updated_at`
        )
        SELECT
            p_purchase_code,
            v_reg_farmer_id,
            0,
            'Vendor',
            COALESCE(NULLIF(TRIM(vp.`business_name`), ''), u_v.`FullName`, 'Vendor'),
            COALESCE(vp.`mobile`, u_v.`Mobile`, ''),
            p_crop_name,
            COALESCE(p_crop_variety, 'Standard'),
            'Standard',
            p_quantity,
            COALESCE(p_unit, 'Quintal'),
            p_rate_per_unit,
            p_total_amount,
            COALESCE(NULLIF(TRIM(vp.`business_address`), ''), 'Vendor Warehouse'),
            p_purchase_date,
            CONCAT('Vendor purchase order ', p_purchase_code),
            'Pending OTP Confirmation',
            'Pending',
            1,
            UTC_TIMESTAMP(6),
            UTC_TIMESTAMP(6)
        FROM `Vendors` v
        LEFT JOIN `Users` u_v ON u_v.`Id` = v.`UserId`
        LEFT JOIN `vendor_profiles` vp ON vp.`vendor_id` = v.`Id`
        WHERE v.`Id` = p_vendor_id
        LIMIT 1;
    END IF;

    SELECT
        p.`Id`, p.`PurchaseCode`, 'Farmer' AS SupplierCategory,
        f.`Id` AS SupplierId, f.`FarmerCode` AS SupplierCode, f.`FullName` AS SupplierName, f.`MobileNumber` AS MobileNumber,
        p.`BillNumber`, p.`CropName`, p.`CropVariety`, p.`Quantity`, p.`Unit`, p.`RatePerUnit`,
        p.`TotalAmount`, p.`DueAmount`, (p.`TotalAmount` - p.`DueAmount`) AS PaidAmount,
        p.`PaymentStatus`, p.`PurchaseDate`, p.`CreatedAt`
    FROM `vendor_farmer_purchases` p
    INNER JOIN `vendor_farmers` f ON p.`FarmerId` = f.`Id`
    WHERE p.`Id` = v_new_id;
END$$

-- ----------------------------------------------------------------------------
-- 9. sp_Vendor_CreateMiddlemanPurchase (Atomic, MAX(Id)+1 codes, initial payment voucher, no fake OTP)
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_Vendor_CreateMiddlemanPurchase`$$
CREATE PROCEDURE `sp_Vendor_CreateMiddlemanPurchase`(
    IN p_vendor_id BIGINT,
    IN p_middleman_id BIGINT,
    IN p_purchase_code VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_bill_number VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_crop_name VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_crop_variety VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_quantity DECIMAL(12,2),
    IN p_unit VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_rate_per_unit DECIMAL(12,2),
    IN p_total_amount DECIMAL(14,2),
    IN p_due_amount DECIMAL(14,2),
    IN p_payment_status VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_purchase_date DATETIME(6)
)
BEGIN
    DECLARE v_new_id BIGINT;
    DECLARE v_agency_name VARCHAR(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_mid_code VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_mid_mobile VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_stock_id BIGINT;
    DECLARE v_stock_code VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_batch_num VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_mov_id BIGINT;
    DECLARE v_purchase_ledger_id BIGINT;
    DECLARE v_pay_ledger_id BIGINT;
    DECLARE v_vch_code VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_paid_now DECIMAL(14,2) DEFAULT 0.00;
    DECLARE v_clean_due DECIMAL(14,2) DEFAULT 0.00;
    DECLARE v_clean_status VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_next_stock_seq BIGINT DEFAULT 1;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; RESIGNAL; END;

    IF p_quantity IS NULL OR p_quantity <= 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '400|Purchase quantity must be greater than zero.';
    END IF;
    IF p_rate_per_unit IS NULL OR p_rate_per_unit < 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '400|Rate per unit cannot be negative.';
    END IF;
    IF p_total_amount IS NULL OR p_total_amount < 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '400|Total amount cannot be negative.';
    END IF;

    IF NOT EXISTS (SELECT 1 FROM `vendor_middlemen` WHERE `Id` = p_middleman_id AND `VendorId` = p_vendor_id) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '404|Middleman not found for this vendor.';
    END IF;

    IF p_purchase_date IS NULL THEN
        SET p_purchase_date = UTC_TIMESTAMP(6);
    END IF;

    SET v_clean_due = LEAST(p_total_amount, GREATEST(0, COALESCE(p_due_amount, p_total_amount)));
    SET v_paid_now = ROUND(p_total_amount - v_clean_due, 2);
    SET v_clean_status = CASE
        WHEN LOWER(COALESCE(p_payment_status, '')) = 'draft' THEN 'Draft'
        WHEN v_clean_due <= 0 THEN 'Paid'
        WHEN v_clean_due < p_total_amount THEN 'Partial'
        ELSE 'Pending'
    END;

    START TRANSACTION;

    INSERT INTO `vendor_middleman_purchases` (
        `MiddlemanId`, `PurchaseCode`, `BillNumber`, `CropName`, `CropVariety`,
        `Quantity`, `Unit`, `RatePerUnit`, `TotalAmount`, `DueAmount`,
        `PaymentStatus`, `PurchaseDate`, `CreatedAt`
    ) VALUES (
        p_middleman_id, p_purchase_code, p_bill_number, TRIM(p_crop_name), COALESCE(NULLIF(TRIM(p_crop_variety), ''), 'Standard'),
        p_quantity, COALESCE(NULLIF(TRIM(p_unit), ''), 'Quintal'), p_rate_per_unit, p_total_amount, v_clean_due,
        v_clean_status, p_purchase_date, UTC_TIMESTAMP(6)
    );
    SET v_new_id = LAST_INSERT_ID();

    SELECT COALESCE(NULLIF(TRIM(`BusinessName`), ''), `FullName`), `MiddlemanCode`, `MobileNumber`
      INTO v_agency_name, v_mid_code, v_mid_mobile
      FROM `vendor_middlemen`
     WHERE `Id` = p_middleman_id;

    -- Check if AFTER INSERT trigger already created the raw material stock row (prevents duplicate stock!)
    SET v_stock_id = NULL;
    SELECT `Id` INTO v_stock_id
      FROM `vendor_raw_material_stocks`
     WHERE `VendorId` = p_vendor_id AND `PurchaseId` = p_purchase_code
     ORDER BY `Id` ASC
     LIMIT 1;

    IF v_clean_status = 'Draft' THEN
        IF v_stock_id IS NOT NULL THEN
            DELETE FROM `vendor_stock_movements` WHERE `StockId` = v_stock_id;
            DELETE FROM `vendor_raw_material_stocks` WHERE `Id` = v_stock_id;
            SET v_stock_id = NULL;
        END IF;
    ELSE
        IF v_stock_id IS NULL THEN
            SELECT COALESCE(MAX(`Id`), 0) + 1 INTO v_next_stock_seq FROM `vendor_raw_material_stocks`;
            SET v_stock_code = CONCAT('STK-', LPAD(v_next_stock_seq, 4, '0'));
            SET v_batch_num = CONCAT('BCH-', UPPER(LEFT(REPLACE(TRIM(p_crop_name), ' ', ''), 3)), '-', LPAD(v_next_stock_seq, 4, '0'));

            INSERT INTO `vendor_raw_material_stocks` (
                `VendorId`, `StockCode`, `CropName`, `CropVariety`, `SupplierName`,
                `SupplierCategory`, `PurchaseId`, `BatchNumber`, `PurchaseDate`,
                `PurchasedQuantity`, `ProcessedQuantity`, `AvailableQuantity`, `Unit`,
                `AverageCost`, `QualityGrade`, `Status`, `MinThresholdQuantity`,
                `CreatedAt`, `UpdatedAt`
            ) VALUES (
                p_vendor_id, v_stock_code, TRIM(p_crop_name), COALESCE(NULLIF(TRIM(p_crop_variety), ''), 'Standard'), COALESCE(v_agency_name, 'Middleman'),
                'Middleman', p_purchase_code, v_batch_num, p_purchase_date,
                p_quantity, 0.00, p_quantity, COALESCE(NULLIF(TRIM(p_unit), ''), 'Quintal'),
                p_rate_per_unit, 'Grade A (Standard FAQ)', 'In Stock', 15.00,
                UTC_TIMESTAMP(6), UTC_TIMESTAMP(6)
            );
            SET v_stock_id = LAST_INSERT_ID();

            INSERT INTO `vendor_stock_movements` (
                `StockId`, `MovementCode`, `MovementDate`, `BatchNumber`, `CropName`,
                `MovementType`, `ReferenceId`, `QuantityChange`, `Unit`, `BalanceAfter`,
                `Remarks`, `CreatedAt`
            ) VALUES (
                v_stock_id, CONCAT('TMP-MOV-', v_stock_id), UTC_TIMESTAMP(6), v_batch_num, TRIM(p_crop_name),
                'Purchase Inward', p_purchase_code, p_quantity, COALESCE(NULLIF(TRIM(p_unit), ''), 'Quintal'), p_quantity,
                CONCAT('Stock inward for ', TRIM(p_crop_name), ' (Middleman purchase from ', COALESCE(v_agency_name, 'Middleman'), ')'),
                UTC_TIMESTAMP(6)
            );
            SET v_mov_id = LAST_INSERT_ID();
            UPDATE `vendor_stock_movements` SET `MovementCode` = CONCAT('MOV-', LPAD(v_mov_id, 4, '0')) WHERE `Id` = v_mov_id;
        END IF;

        IF NOT EXISTS (SELECT 1 FROM `vendor_stock_source_links` WHERE `StockId` = v_stock_id AND `MiddlemanPurchaseId` = v_new_id) THEN
            INSERT INTO `vendor_stock_source_links` (`StockId`, `FarmerPurchaseId`, `MiddlemanPurchaseId`, `CreatedAt`)
            VALUES (v_stock_id, NULL, v_new_id, UTC_TIMESTAMP(6));
        END IF;
    END IF;

    INSERT INTO `vp_ledger_entries` (
        `vendor_id`, `voucher_code`, `transaction_code`, `entry_date`,
        `description`, `party_name`, `party_code`, `party_category`,
        `ledger_category`, `debit`, `credit`, `expected_payment_date`,
        `status`, `settled_amount`, `created_at`, `updated_at`
    ) VALUES (
        p_vendor_id, CONCAT('TMP-VCH-M', v_new_id), p_purchase_code, p_purchase_date,
        CONCAT('Middleman Procurement - ', TRIM(p_crop_name), ' (', p_quantity, ' ', COALESCE(NULLIF(TRIM(p_unit), ''), 'Quintal'), ')'),
        COALESCE(v_agency_name, 'Middleman'), v_mid_code, 'Middleman',
        'Purchase', 0.00, p_total_amount, DATE(p_purchase_date),
        CASE WHEN v_clean_due <= 0 THEN 'Paid' WHEN v_clean_due < p_total_amount THEN 'Partial' ELSE 'Unpaid' END,
        v_paid_now, UTC_TIMESTAMP(6), UTC_TIMESTAMP(6)
    );
    SET v_purchase_ledger_id = LAST_INSERT_ID();
    SET v_vch_code = CONCAT('VCH-', LPAD(v_purchase_ledger_id, 4, '0'));
    UPDATE `vp_ledger_entries` SET `voucher_code` = v_vch_code WHERE `id` = v_purchase_ledger_id;

    IF v_paid_now > 0 THEN
        INSERT INTO `vp_ledger_entries` (
            `vendor_id`, `voucher_code`, `transaction_code`, `entry_date`,
            `description`, `party_name`, `party_code`, `party_category`,
            `ledger_category`, `debit`, `credit`, `status`, `settled_amount`,
            `payment_mode`, `reference_no`, `related_entry_id`, `created_at`, `updated_at`
        ) VALUES (
            p_vendor_id, CONCAT('TMP-PAY-M', v_purchase_ledger_id), p_purchase_code, p_purchase_date,
            CONCAT('Initial payment against ', p_purchase_code),
            COALESCE(v_agency_name, 'Middleman'), v_mid_code, 'Middleman',
            'Payment', v_paid_now, 0.00, 'Paid', v_paid_now,
            'RTGS/NEFT', p_purchase_code, v_purchase_ledger_id, UTC_TIMESTAMP(6), UTC_TIMESTAMP(6)
        );
        SET v_pay_ledger_id = LAST_INSERT_ID();
        UPDATE `vp_ledger_entries` SET `voucher_code` = CONCAT('VCH-', LPAD(v_pay_ledger_id, 4, '0')) WHERE `id` = v_pay_ledger_id;

        INSERT INTO `vendor_middleman_payments` (
            `MiddlemanId`, `PaymentCode`, `VoucherNumber`, `Amount`,
            `PaymentMethod`, `PaymentDate`, `ReferenceNumber`, `Status`,
            `Notes`, `CreatedAt`
        ) VALUES (
            p_middleman_id, CONCAT('PAY-M-L', v_pay_ledger_id), CONCAT('VCH-', LPAD(v_pay_ledger_id, 4, '0')), v_paid_now,
            'RTGS/NEFT', p_purchase_date, p_purchase_code, 'Completed',
            CONCAT('Initial payment for purchase ', p_purchase_code), UTC_TIMESTAMP(6)
        );
    END IF;

    COMMIT;

    SELECT
        p.`Id`, p.`PurchaseCode`, 'Middleman' AS SupplierCategory,
        m.`Id` AS SupplierId, m.`MiddlemanCode` AS SupplierCode, COALESCE(NULLIF(TRIM(m.`BusinessName`), ''), m.`FullName`) AS SupplierName, m.`MobileNumber` AS MobileNumber,
        p.`BillNumber`, p.`CropName`, p.`CropVariety`, p.`Quantity`, p.`Unit`, p.`RatePerUnit`,
        p.`TotalAmount`, p.`DueAmount`, (p.`TotalAmount` - p.`DueAmount`) AS PaidAmount,
        p.`PaymentStatus`, p.`PurchaseDate`, p.`CreatedAt`
    FROM `vendor_middleman_purchases` p
    INNER JOIN `vendor_middlemen` m ON p.`MiddlemanId` = m.`Id`
    WHERE p.`Id` = v_new_id;
END$$

-- ----------------------------------------------------------------------------
-- 10. sp_Vendor_UpdatePurchaseStatus (Atomic, returns updated row, posts payment voucher)
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_Vendor_UpdatePurchaseStatus`$$
CREATE PROCEDURE `sp_Vendor_UpdatePurchaseStatus`(
    IN p_vendor_id BIGINT,
    IN p_purchase_id VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_supplier_category VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_payment_status VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_due_amount DECIMAL(14,2)
)
BEGIN
    DECLARE v_pid BIGINT DEFAULT NULL;
    DECLARE v_partner_id BIGINT DEFAULT NULL;
    DECLARE v_total DECIMAL(14,2) DEFAULT 0.00;
    DECLARE v_old_due DECIMAL(14,2) DEFAULT 0.00;
    DECLARE v_new_due DECIMAL(14,2) DEFAULT 0.00;
    DECLARE v_delta_paid DECIMAL(14,2) DEFAULT 0.00;
    DECLARE v_status VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_p_code VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_parent_ledger_id BIGINT DEFAULT NULL;
    DECLARE v_pay_ledger_id BIGINT DEFAULT NULL;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; RESIGNAL; END;

    START TRANSACTION;

    IF LOWER(COALESCE(p_supplier_category, '')) = 'middleman' THEN
        SELECT p.`Id`, p.`MiddlemanId`, p.`TotalAmount`, p.`DueAmount`, p.`PurchaseCode`
          INTO v_pid, v_partner_id, v_total, v_old_due, v_p_code
          FROM `vendor_middleman_purchases` p
          INNER JOIN `vendor_middlemen` m ON p.`MiddlemanId` = m.`Id`
         WHERE m.`VendorId` = p_vendor_id
           AND (CAST(p.`Id` AS CHAR) = p_purchase_id OR p.`PurchaseCode` = p_purchase_id)
         LIMIT 1
         FOR UPDATE;

        IF v_pid IS NOT NULL THEN
            IF p_due_amount IS NOT NULL THEN
                SET v_new_due = LEAST(v_total, GREATEST(0, p_due_amount));
            ELSEIF LOWER(COALESCE(p_payment_status, '')) = 'paid' THEN
                SET v_new_due = 0.00;
            ELSE
                SET v_new_due = v_old_due;
            END IF;

            SET v_status = IF(v_new_due <= 0, 'Paid', IF(v_new_due < v_total, 'Partial', 'Pending'));
            SET v_delta_paid = GREATEST(0, ROUND(v_old_due - v_new_due, 2));

            UPDATE `vendor_middleman_purchases`
               SET `PaymentStatus` = v_status, `DueAmount` = v_new_due
             WHERE `Id` = v_pid;

            SELECT `id` INTO v_parent_ledger_id FROM `vp_ledger_entries`
             WHERE `vendor_id` = p_vendor_id AND `transaction_code` = v_p_code AND `ledger_category` = 'Purchase' AND `status` <> 'Cancelled'
             LIMIT 1;

            IF v_parent_ledger_id IS NOT NULL THEN
                UPDATE `vp_ledger_entries`
                   SET `settled_amount` = ROUND(v_total - v_new_due, 2),
                       `status` = IF(v_new_due <= 0, 'Paid', IF(v_new_due < v_total, 'Partial', 'Unpaid')),
                       `updated_at` = UTC_TIMESTAMP(6)
                 WHERE `id` = v_parent_ledger_id;

                IF v_delta_paid > 0 THEN
                    INSERT INTO `vp_ledger_entries`
                      (vendor_id, transaction_code, entry_date, description, party_name, party_code, party_category, ledger_category,
                       debit, credit, status, settled_amount, payment_mode, related_entry_id)
                    SELECT p_vendor_id, transaction_code, UTC_TIMESTAMP(6), CONCAT('Payment against ', transaction_code), party_name, party_code,
                           party_category, 'Payment', v_delta_paid, 0, 'Paid', v_delta_paid, 'Bank Transfer', id
                      FROM `vp_ledger_entries` WHERE `id` = v_parent_ledger_id;
                    SET v_pay_ledger_id = LAST_INSERT_ID();
                    UPDATE `vp_ledger_entries` SET `voucher_code` = CONCAT('VCH-', LPAD(v_pay_ledger_id, 4, '0')) WHERE `id` = v_pay_ledger_id;

                    INSERT INTO `vendor_middleman_payments`
                      (MiddlemanId, PaymentCode, VoucherNumber, Amount, PaymentMethod, PaymentDate, ReferenceNumber, Status, Notes, CreatedAt)
                    VALUES (v_partner_id, CONCAT('PAY-M-L', v_pay_ledger_id), CONCAT('VCH-', LPAD(v_pay_ledger_id, 4, '0')), v_delta_paid,
                            'Bank Transfer', UTC_TIMESTAMP(6), v_p_code, 'Completed', CONCAT('Status settlement for ', v_p_code), UTC_TIMESTAMP(6));
                END IF;
            END IF;
        END IF;

        COMMIT;

        SELECT
            p.`Id`, p.`PurchaseCode`, 'Middleman' AS SupplierCategory,
            m.`Id` AS SupplierId, m.`MiddlemanCode` AS SupplierCode, COALESCE(NULLIF(TRIM(m.`BusinessName`), ''), m.`FullName`) AS SupplierName, m.`MobileNumber` AS MobileNumber,
            p.`BillNumber`, p.`CropName`, p.`CropVariety`, p.`Quantity`, p.`Unit`, p.`RatePerUnit`,
            p.`TotalAmount`, p.`DueAmount`, (p.`TotalAmount` - p.`DueAmount`) AS PaidAmount,
            p.`PaymentStatus`, p.`PurchaseDate`, p.`CreatedAt`
        FROM `vendor_middleman_purchases` p
        INNER JOIN `vendor_middlemen` m ON p.`MiddlemanId` = m.`Id`
        WHERE p.`Id` = v_pid;
    ELSE
        SELECT p.`Id`, p.`FarmerId`, p.`TotalAmount`, p.`DueAmount`, p.`PurchaseCode`
          INTO v_pid, v_partner_id, v_total, v_old_due, v_p_code
          FROM `vendor_farmer_purchases` p
          INNER JOIN `vendor_farmers` f ON p.`FarmerId` = f.`Id`
         WHERE f.`VendorId` = p_vendor_id
           AND (CAST(p.`Id` AS CHAR) = p_purchase_id OR p.`PurchaseCode` = p_purchase_id)
         LIMIT 1
         FOR UPDATE;

        IF v_pid IS NOT NULL THEN
            IF p_due_amount IS NOT NULL THEN
                SET v_new_due = LEAST(v_total, GREATEST(0, p_due_amount));
            ELSEIF LOWER(COALESCE(p_payment_status, '')) = 'paid' THEN
                SET v_new_due = 0.00;
            ELSE
                SET v_new_due = v_old_due;
            END IF;

            SET v_status = IF(v_new_due <= 0, 'Paid', IF(v_new_due < v_total, 'Partial', 'Pending'));
            SET v_delta_paid = GREATEST(0, ROUND(v_old_due - v_new_due, 2));

            UPDATE `vendor_farmer_purchases`
               SET `PaymentStatus` = v_status, `DueAmount` = v_new_due
             WHERE `Id` = v_pid;

            SELECT `id` INTO v_parent_ledger_id FROM `vp_ledger_entries`
             WHERE `vendor_id` = p_vendor_id AND `transaction_code` = v_p_code AND `ledger_category` = 'Purchase' AND `status` <> 'Cancelled'
             LIMIT 1;

            IF v_parent_ledger_id IS NOT NULL THEN
                UPDATE `vp_ledger_entries`
                   SET `settled_amount` = ROUND(v_total - v_new_due, 2),
                       `status` = IF(v_new_due <= 0, 'Paid', IF(v_new_due < v_total, 'Partial', 'Unpaid')),
                       `updated_at` = UTC_TIMESTAMP(6)
                 WHERE `id` = v_parent_ledger_id;

                IF v_delta_paid > 0 THEN
                    INSERT INTO `vp_ledger_entries`
                      (vendor_id, transaction_code, entry_date, description, party_name, party_code, party_category, ledger_category,
                       debit, credit, status, settled_amount, payment_mode, related_entry_id)
                    SELECT p_vendor_id, transaction_code, UTC_TIMESTAMP(6), CONCAT('Payment against ', transaction_code), party_name, party_code,
                           party_category, 'Payment', v_delta_paid, 0, 'Paid', v_delta_paid, 'Bank Transfer', id
                      FROM `vp_ledger_entries` WHERE `id` = v_parent_ledger_id;
                    SET v_pay_ledger_id = LAST_INSERT_ID();
                    UPDATE `vp_ledger_entries` SET `voucher_code` = CONCAT('VCH-', LPAD(v_pay_ledger_id, 4, '0')) WHERE `id` = v_pay_ledger_id;

                    INSERT INTO `vendor_farmer_payments`
                      (FarmerId, PaymentCode, VoucherNumber, Amount, PaymentMethod, PaymentDate, ReferenceNumber, Status, Notes, CreatedAt)
                    VALUES (v_partner_id, CONCAT('PAY-F-L', v_pay_ledger_id), CONCAT('VCH-', LPAD(v_pay_ledger_id, 4, '0')), v_delta_paid,
                            'Bank Transfer', UTC_TIMESTAMP(6), v_p_code, 'Completed', CONCAT('Status settlement for ', v_p_code), UTC_TIMESTAMP(6));
                END IF;
            END IF;
        END IF;

        COMMIT;

        SELECT
            p.`Id`, p.`PurchaseCode`, 'Farmer' AS SupplierCategory,
            f.`Id` AS SupplierId, f.`FarmerCode` AS SupplierCode, f.`FullName` AS SupplierName, f.`MobileNumber` AS MobileNumber,
            p.`BillNumber`, p.`CropName`, p.`CropVariety`, p.`Quantity`, p.`Unit`, p.`RatePerUnit`,
            p.`TotalAmount`, p.`DueAmount`, (p.`TotalAmount` - p.`DueAmount`) AS PaidAmount,
            p.`PaymentStatus`, p.`PurchaseDate`, p.`CreatedAt`
        FROM `vendor_farmer_purchases` p
        INNER JOIN `vendor_farmers` f ON p.`FarmerId` = f.`Id`
        WHERE p.`Id` = v_pid;
    END IF;
END$$

-- ----------------------------------------------------------------------------
-- 11. sp_Vendor_GetPurchases (Normalizes Partial/Partially Paid & BusinessName)
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_Vendor_GetPurchases`$$
CREATE PROCEDURE `sp_Vendor_GetPurchases`(
    IN p_vendor_id BIGINT,
    IN p_supplier_category VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_payment_status VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_crop VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_search VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_from_date DATETIME(6),
    IN p_to_date DATETIME(6),
    IN p_page_number INT,
    IN p_page_size INT
)
BEGIN
    DECLARE v_offset INT DEFAULT 0;
    DECLARE v_norm_status VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    IF p_page_number < 1 THEN SET p_page_number = 1; END IF;
    IF p_page_size < 1 THEN SET p_page_size = 200; END IF;
    SET v_offset = (p_page_number - 1) * p_page_size;
    SET v_norm_status = LOWER(COALESCE(p_payment_status, ''));

    DROP TEMPORARY TABLE IF EXISTS tmp_vendor_purchases;
    CREATE TEMPORARY TABLE tmp_vendor_purchases (
        `Id` BIGINT, `PurchaseCode` VARCHAR(50), `SupplierCategory` VARCHAR(30),
        `SupplierId` BIGINT, `SupplierCode` VARCHAR(50), `SupplierName` VARCHAR(200),
        `MobileNumber` VARCHAR(20), `BillNumber` VARCHAR(50), `CropName` VARCHAR(100),
        `CropVariety` VARCHAR(100), `Quantity` DECIMAL(12,2), `Unit` VARCHAR(20),
        `RatePerUnit` DECIMAL(12,2), `TotalAmount` DECIMAL(14,2), `DueAmount` DECIMAL(14,2),
        `PaidAmount` DECIMAL(14,2), `PaymentStatus` VARCHAR(30), `OrderStatus` VARCHAR(30),
        `RejectionReason` VARCHAR(500), `DecisionAt` DATETIME(6),
        `PurchaseDate` DATETIME(6), `CreatedAt` DATETIME(6)
    ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

    IF p_supplier_category IS NULL OR LOWER(p_supplier_category) = 'all' OR LOWER(p_supplier_category) = 'farmer' THEN
        INSERT INTO tmp_vendor_purchases
        SELECT p.`Id`, p.`PurchaseCode`, 'Farmer', f.`Id`, f.`FarmerCode`, f.`FullName`, f.`MobileNumber`,
               p.`BillNumber`, p.`CropName`, p.`CropVariety`, p.`Quantity`, p.`Unit`, p.`RatePerUnit`,
               p.`TotalAmount`, p.`DueAmount`, (p.`TotalAmount` - p.`DueAmount`), p.`PaymentStatus`,
               COALESCE(NULLIF(TRIM(p.`OrderStatus`), ''), 'Accepted'), p.`RejectionReason`, p.`DecisionAt`,
               p.`PurchaseDate`, p.`CreatedAt`
        FROM `vendor_farmer_purchases` p
        INNER JOIN `vendor_farmers` f ON p.`FarmerId` = f.`Id`
        WHERE f.`VendorId` = p_vendor_id
          AND (v_norm_status = '' OR v_norm_status = 'all'
               OR LOWER(p.`PaymentStatus`) = v_norm_status
               OR (v_norm_status IN ('partial', 'partially paid') AND LOWER(p.`PaymentStatus`) IN ('partial', 'partially paid'))
               OR (v_norm_status IN ('unpaid', 'pending') AND LOWER(p.`PaymentStatus`) IN ('unpaid', 'pending')))
          AND (p_crop IS NULL OR LOWER(p_crop) = 'all' OR LOWER(p.`CropName`) LIKE CONCAT('%', LOWER(p_crop), '%'))
          AND (p_from_date IS NULL OR p.`PurchaseDate` >= p_from_date)
          AND (p_to_date IS NULL OR p.`PurchaseDate` < p_to_date)
          AND (p_search IS NULL OR p_search = '' OR
               LOWER(p.`PurchaseCode`) LIKE CONCAT('%', LOWER(p_search), '%') OR
               LOWER(p.`BillNumber`) LIKE CONCAT('%', LOWER(p_search), '%') OR
               LOWER(f.`FullName`) LIKE CONCAT('%', LOWER(p_search), '%') OR
               LOWER(f.`MobileNumber`) LIKE CONCAT('%', LOWER(p_search), '%') OR
               LOWER(p.`CropName`) LIKE CONCAT('%', LOWER(p_search), '%'));
    END IF;

    IF p_supplier_category IS NULL OR LOWER(p_supplier_category) = 'all' OR LOWER(p_supplier_category) = 'middleman' THEN
        INSERT INTO tmp_vendor_purchases
        SELECT p.`Id`, p.`PurchaseCode`, 'Middleman', m.`Id`, m.`MiddlemanCode`,
               COALESCE(NULLIF(TRIM(m.`BusinessName`), ''), m.`FullName`), m.`MobileNumber`,
               p.`BillNumber`, p.`CropName`, p.`CropVariety`, p.`Quantity`, p.`Unit`, p.`RatePerUnit`,
               p.`TotalAmount`, p.`DueAmount`, (p.`TotalAmount` - p.`DueAmount`), p.`PaymentStatus`,
               COALESCE(NULLIF(TRIM(p.`OrderStatus`), ''), 'Pending'), p.`RejectionReason`, p.`DecisionAt`,
               p.`PurchaseDate`, p.`CreatedAt`
        FROM `vendor_middleman_purchases` p
        INNER JOIN `vendor_middlemen` m ON p.`MiddlemanId` = m.`Id`
        WHERE m.`VendorId` = p_vendor_id
          AND (v_norm_status = '' OR v_norm_status = 'all'
               OR LOWER(p.`PaymentStatus`) = v_norm_status
               OR (v_norm_status IN ('partial', 'partially paid') AND LOWER(p.`PaymentStatus`) IN ('partial', 'partially paid'))
               OR (v_norm_status IN ('unpaid', 'pending') AND LOWER(p.`PaymentStatus`) IN ('unpaid', 'pending')))
          AND (p_crop IS NULL OR LOWER(p_crop) = 'all' OR LOWER(p.`CropName`) LIKE CONCAT('%', LOWER(p_crop), '%'))
          AND (p_from_date IS NULL OR p.`PurchaseDate` >= p_from_date)
          AND (p_to_date IS NULL OR p.`PurchaseDate` < p_to_date)
          AND (p_search IS NULL OR p_search = '' OR
               LOWER(p.`PurchaseCode`) LIKE CONCAT('%', LOWER(p_search), '%') OR
               LOWER(p.`BillNumber`) LIKE CONCAT('%', LOWER(p_search), '%') OR
               LOWER(m.`FullName`) LIKE CONCAT('%', LOWER(p_search), '%') OR
               LOWER(m.`BusinessName`) LIKE CONCAT('%', LOWER(p_search), '%') OR
               LOWER(m.`MobileNumber`) LIKE CONCAT('%', LOWER(p_search), '%') OR
               LOWER(p.`CropName`) LIKE CONCAT('%', LOWER(p_search), '%'));
    END IF;

    SELECT COUNT(*) AS TotalCount FROM tmp_vendor_purchases;
    SELECT * FROM tmp_vendor_purchases ORDER BY `PurchaseDate` DESC, `Id` DESC LIMIT p_page_size OFFSET v_offset;
    DROP TEMPORARY TABLE IF EXISTS tmp_vendor_purchases;
END$$

-- ----------------------------------------------------------------------------
-- 12. sp_vp_sale_save (Removes first-customer & last-batch fallbacks, fixes duplicate mirror)
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_vp_sale_save`$$
CREATE PROCEDURE `sp_vp_sale_save`(
  IN p_vendor BIGINT, IN p_sale BIGINT, IN p_customer_user BIGINT, IN p_address VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
  IN p_discount DECIMAL(18,2), IN p_tax DECIMAL(18,2), IN p_delivery DECIMAL(18,2), IN p_other DECIMAL(18,2),
  IN p_exp_delivery DATE, IN p_exp_payment DATE, IN p_terms VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci, IN p_notes VARCHAR(1000) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
  IN p_items LONGTEXT CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci, IN p_submit TINYINT, IN p_otp_hash VARCHAR(255) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci, IN p_minutes INT
)
BEGIN
  DECLARE v_status VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
  DECLARE v_cust_code VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL;
  DECLARE v_cust_name VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
  DECLARE v_mobile VARCHAR(15) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
  DECLARE v_email VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
  DECLARE v_district VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
  DECLARE v_state VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
  DECLARE v_addr VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
  DECLARE v_business VARCHAR(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
  DECLARE v_gstin VARCHAR(15) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
  DECLARE v_target_customer_id BIGINT DEFAULT NULL;
  DECLARE v_dup INT;
  DECLARE v_missing BIGINT DEFAULT NULL;
  DECLARE v_subtotal DECIMAL(18,2);
  DECLARE v_total DECIMAL(18,2);
  DECLARE v_sale BIGINT;
  DECLARE v_conf BIGINT DEFAULT NULL;
  DECLARE v_mirror_id BIGINT DEFAULT NULL;
  DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; RESIGNAL; END;

  START TRANSACTION;

  IF p_sale IS NOT NULL THEN
    SET v_status = NULL;
    SELECT order_status INTO v_status FROM vp_sales WHERE id = p_sale AND vendor_id = p_vendor FOR UPDATE;
    IF v_status IS NULL THEN
      SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '404|Sale not found.';
    END IF;
    IF v_status <> 'Draft' THEN
      SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '409|Only draft sales can be edited.';
    END IF;
  END IF;

  -- 1. Check vendor_customers for THIS vendor FIRST (avoids cross-portal Users.Id collision!)
  SELECT vc.CustomerCode, vc.CustomerName, vc.MobileNumber, COALESCE(vc.Email, ''), vc.District, vc.State, COALESCE(vc.Address, ''),
         vc.BusinessName, LEFT(COALESCE(vc.Gstin, ''), 15), vc.Id
    INTO v_cust_code, v_cust_name, v_mobile, v_email, v_district, v_state, v_addr, v_business, v_gstin, v_target_customer_id
    FROM vendor_customers vc
   WHERE vc.VendorId = p_vendor AND vc.Id = p_customer_user
   LIMIT 1;

  -- CV-5: If selected from vendor_customers, resolve the platform Users.Id (by mobile/email) so Customer Portal sees the sale
  IF v_target_customer_id IS NOT NULL THEN
    SELECT COALESCE((
      SELECT u.Id
        FROM Users u
       WHERE u.Role = 'Customer' AND u.IsActive = 1
         AND (
               (v_mobile IS NOT NULL AND v_mobile <> '' AND RIGHT(REGEXP_REPLACE(COALESCE(u.Mobile, ''), '[^0-9]', ''), 10) = RIGHT(REGEXP_REPLACE(v_mobile, '[^0-9]', ''), 10))
            OR (v_email IS NOT NULL AND v_email <> '' AND LOWER(TRIM(COALESCE(u.Email, ''))) = LOWER(TRIM(v_email)))
         )
       LIMIT 1
    ), p_customer_user) INTO p_customer_user;
  END IF;

  -- 2. Fallback to platform Customers table (only active customers)
  IF v_cust_code IS NULL THEN
    SELECT c.CustomerCode, u.FullName, u.Mobile, COALESCE(u.Email, ''), COALESCE(p.district, ''), COALESCE(p.state, ''), COALESCE(p.address, ''),
           COALESCE(s.business_name, ''), LEFT(COALESCE(s.gstin, ''), 15)
      INTO v_cust_code, v_cust_name, v_mobile, v_email, v_district, v_state, v_addr, v_business, v_gstin
      FROM Customers c
      JOIN Users u ON u.Id = c.UserId
      LEFT JOIN customer_profiles p ON p.user_id = c.UserId
      LEFT JOIN vp_customer_settings s ON s.vendor_id = p_vendor AND s.customer_user_id = c.UserId
     WHERE c.UserId = p_customer_user AND u.IsActive = 1
     LIMIT 1;
  END IF;

  -- NO global fallback to first customer! Fail cleanly if customer does not exist.
  IF v_cust_code IS NULL THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '404|Selected customer not found for this vendor.';
  END IF;

  -- Resolve mirror vendor_customers.Id for vendor_customer_orders FK
  IF v_target_customer_id IS NULL THEN
    SELECT vc.Id INTO v_target_customer_id
      FROM vendor_customers vc
     WHERE vc.VendorId = p_vendor
       AND (vc.CustomerCode = v_cust_code OR (v_mobile IS NOT NULL AND v_mobile <> '' AND vc.MobileNumber = v_mobile))
     LIMIT 1;
  END IF;

  IF p_exp_delivery IS NOT NULL AND p_exp_payment IS NOT NULL AND p_exp_payment < p_exp_delivery THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '400|Expected payment date cannot be before the expected delivery date.';
  END IF;

  SELECT COUNT(*) - COUNT(DISTINCT batch) INTO v_dup
    FROM JSON_TABLE(p_items, '$[*]' COLUMNS (batch BIGINT PATH '$.finishedBatchId')) t;
  IF v_dup > 0 THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '400|The same batch is added more than once; combine the quantities.';
  END IF;

  -- Sync any finished products missing from vp_finished_product_batches
  INSERT IGNORE INTO vp_finished_product_batches (
      vendor_id, batch_code, product_name, processing_batch_ref,
      unit, quantity_available, cost_per_unit, suggested_price,
      status, created_at, updated_at
  )
  SELECT vfp.VendorId,
         CONCAT('FG-', LPAD(vfp.Id, 5, '0')),
         vfp.ProductName, vfp.ProductCode, vfp.Unit, vfp.AvailableQuantity, vfp.ProductionCost, vfp.SellingPrice,
         vfp.Status, UTC_TIMESTAMP(6), UTC_TIMESTAMP(6)
    FROM vendor_finished_products vfp
   WHERE vfp.VendorId = p_vendor
     AND NOT EXISTS (
         SELECT 1 FROM vp_finished_product_batches b
          WHERE b.vendor_id = p_vendor AND LOWER(TRIM(b.product_name)) = LOWER(TRIM(vfp.ProductName))
     );

  -- Strictly validate every requested batch belongs to this vendor (NO silent fallback to latest batch!)
  SET v_missing = NULL;
  SELECT t.batch INTO v_missing
    FROM JSON_TABLE(p_items, '$[*]' COLUMNS (batch BIGINT PATH '$.finishedBatchId')) t
    LEFT JOIN vp_finished_product_batches b ON b.id = t.batch AND b.vendor_id = p_vendor
   WHERE b.id IS NULL LIMIT 1;

  IF v_missing IS NOT NULL THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '404|Selected finished product batch was not found for this vendor.';
  END IF;

  IF p_submit = 1 AND JSON_LENGTH(p_items) = 0 THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '400|Add at least one product line.';
  END IF;

  SELECT COALESCE(SUM(ROUND(t.qty * t.price, 2)), 0) INTO v_subtotal
    FROM JSON_TABLE(p_items, '$[*]' COLUMNS (qty DECIMAL(18,3) PATH '$.quantity', price DECIMAL(18,2) PATH '$.pricePerUnit')) t;
  SET v_total = ROUND(v_subtotal - COALESCE(p_discount, 0) + COALESCE(p_tax, 0) + COALESCE(p_delivery, 0) + COALESCE(p_other, 0), 2);
  IF v_total < 0 THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '400|Discount cannot exceed the order value.';
  END IF;

  IF NULLIF(TRIM(COALESCE(p_address, '')), '') IS NOT NULL THEN SET v_addr = TRIM(p_address); END IF;

  IF p_sale IS NULL THEN
    INSERT INTO vp_sales
      (vendor_id, sale_code, order_code, customer_user_id, customer_code, customer_name, business_name, customer_mobile,
       customer_email, customer_gstin, customer_district, customer_state, delivery_address, items_subtotal,
       discount_amount, tax_amount, delivery_charges, other_charges, total_amount, sale_date,
       expected_delivery_date, expected_payment_date, payment_terms, notes, otp_status, payment_status, order_status)
    VALUES
      (p_vendor, CONCAT('TMP-', REPLACE(UUID(), '-', '')), CONCAT('TMP-', REPLACE(UUID(), '-', '')),
       p_customer_user, v_cust_code, v_cust_name, v_business, v_mobile, v_email, v_gstin, v_district, v_state, v_addr,
       v_subtotal, COALESCE(p_discount, 0), COALESCE(p_tax, 0), COALESCE(p_delivery, 0), COALESCE(p_other, 0), v_total, UTC_DATE(), p_exp_delivery, p_exp_payment,
       NULLIF(TRIM(p_terms), ''), NULLIF(TRIM(p_notes), ''), 'NotSent', 'Unpaid', 'Draft');
    SET v_sale = LAST_INSERT_ID();
    UPDATE vp_sales SET sale_code = CONCAT('SALE-', LPAD(v_sale, 4, '0')), order_code = CONCAT('ORD-', LPAD(v_sale, 4, '0'))
     WHERE id = v_sale;
  ELSE
    SET v_sale = p_sale;
    UPDATE vp_sales
       SET customer_user_id = p_customer_user, customer_code = v_cust_code, customer_name = v_cust_name,
           business_name = v_business, customer_mobile = v_mobile, customer_email = v_email, customer_gstin = v_gstin,
           customer_district = v_district, customer_state = v_state, delivery_address = v_addr,
           items_subtotal = v_subtotal, discount_amount = COALESCE(p_discount, 0), tax_amount = COALESCE(p_tax, 0),
           delivery_charges = COALESCE(p_delivery, 0), other_charges = COALESCE(p_other, 0), total_amount = v_total,
           expected_delivery_date = p_exp_delivery, expected_payment_date = p_exp_payment,
           payment_terms = NULLIF(TRIM(p_terms), ''), notes = NULLIF(TRIM(p_notes), ''),
           updated_at = UTC_TIMESTAMP(6)
     WHERE id = v_sale;
    DELETE FROM vp_sale_items WHERE sale_id = v_sale;
  END IF;

  INSERT INTO vp_sale_items
    (sale_id, finished_batch_id, product_name, batch_code, processing_batch_ref, quantity, unit, price_per_unit, cost_per_unit, line_total)
  SELECT v_sale, b.id, b.product_name, b.batch_code, b.processing_batch_ref, t.qty, b.unit, t.price, b.cost_per_unit, ROUND(t.qty * t.price, 2)
    FROM JSON_TABLE(p_items, '$[*]' COLUMNS (batch BIGINT PATH '$.finishedBatchId',
                                             qty DECIMAL(18,3) PATH '$.quantity',
                                             price DECIMAL(18,2) PATH '$.pricePerUnit')) t
    INNER JOIN vp_finished_product_batches b ON b.id = t.batch AND b.vendor_id = p_vendor;

  IF p_submit = 1 THEN
    CALL sp_vp_sale_submit_core(p_vendor, v_sale, p_otp_hash, p_minutes, v_conf);

    -- Mirror submitted order into vendor_customer_orders cleanly (upsert, no duplicates)
    IF v_target_customer_id IS NOT NULL THEN
      SELECT o.Id INTO v_mirror_id
        FROM vendor_customer_orders o
        INNER JOIN vendor_customers c ON c.Id = o.CustomerId
       WHERE c.VendorId = p_vendor AND o.OrderCode = CONCAT('ORD-', LPAD(v_sale, 4, '0'))
       LIMIT 1;

      IF v_mirror_id IS NULL THEN
        INSERT INTO vendor_customer_orders
          (CustomerId, OrderCode, ProductName, Quantity, Unit, TotalAmount, DueAmount, OrderStatus, OrderDate, CreatedAt)
        VALUES
          (v_target_customer_id, CONCAT('ORD-', LPAD(v_sale, 4, '0')),
           (SELECT COALESCE(product_name, 'Processed Product') FROM vp_sale_items WHERE sale_id = v_sale LIMIT 1),
           (SELECT COALESCE(SUM(quantity), 0) FROM vp_sale_items WHERE sale_id = v_sale),
           (SELECT COALESCE(unit, 'Quintal') FROM vp_sale_items WHERE sale_id = v_sale LIMIT 1),
           v_total, v_total, 'New', UTC_TIMESTAMP(6), UTC_TIMESTAMP(6));
      ELSE
        UPDATE vendor_customer_orders
           SET CustomerId = v_target_customer_id,
               ProductName = (SELECT COALESCE(product_name, 'Processed Product') FROM vp_sale_items WHERE sale_id = v_sale LIMIT 1),
               Quantity = (SELECT COALESCE(SUM(quantity), 0) FROM vp_sale_items WHERE sale_id = v_sale),
               Unit = (SELECT COALESCE(unit, 'Quintal') FROM vp_sale_items WHERE sale_id = v_sale LIMIT 1),
               TotalAmount = v_total, DueAmount = v_total, OrderStatus = 'New'
         WHERE Id = v_mirror_id;
      END IF;
    END IF;
  END IF;

  COMMIT;
  SELECT v_sale AS sale_id, v_conf AS confirmation_id;
END$$

-- ----------------------------------------------------------------------------
-- 13. sp_vp_sale_submit_core (Prevents double-submit, syncs vendor_finished_products & ledger)
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_vp_sale_submit_core`$$
CREATE PROCEDURE `sp_vp_sale_submit_core`(
  IN p_vendor BIGINT,
  IN p_sale BIGINT,
  IN p_otp_hash VARCHAR(255) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
  IN p_minutes INT,
  OUT p_conf BIGINT
)
BEGIN
  DECLARE v_status VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
  DECLARE v_cust BIGINT;
  DECLARE v_total DECIMAL(18,2);
  DECLARE v_sale_code VARCHAR(40) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
  DECLARE v_order_code VARCHAR(40) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
  DECLARE v_cust_name VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
  DECLARE v_cust_code VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
  DECLARE v_mobile VARCHAR(15) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
  DECLARE v_exp_pay DATE;
  DECLARE v_limit DECIMAL(18,2) DEFAULT NULL;
  DECLARE v_opening DECIMAL(18,2) DEFAULT 0;
  DECLARE v_opening_paid DECIMAL(18,2) DEFAULT 0;
  DECLARE v_open DECIMAL(18,2) DEFAULT 0;
  DECLARE v_items INT;
  DECLARE v_qty DECIMAL(18,3);
  DECLARE v_unit VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
  DECLARE v_first VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
  DECLARE v_ledger_id BIGINT DEFAULT NULL;
  DECLARE v_msg VARCHAR(255) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;

  SET v_status = NULL;
  SELECT order_status, customer_user_id, total_amount, sale_code, order_code, customer_name, customer_code, customer_mobile, expected_payment_date
    INTO v_status, v_cust, v_total, v_sale_code, v_order_code, v_cust_name, v_cust_code, v_mobile, v_exp_pay
    FROM vp_sales WHERE id = p_sale AND vendor_id = p_vendor FOR UPDATE;

  IF v_status IS NULL THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '404|Sale not found.';
  END IF;
  -- Strictly require Draft to prevent double stock deduction & duplicate OTP!
  IF v_status <> 'Draft' THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '409|This sale has already been submitted.';
  END IF;

  SELECT COUNT(*), COALESCE(SUM(quantity), 0) INTO v_items, v_qty FROM vp_sale_items WHERE sale_id = p_sale;
  IF v_items = 0 THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '400|Add at least one product line before submitting.';
  END IF;

  -- Check credit limit across vendor_customers & vp_customer_settings
  SELECT CreditLimit, OpeningBalance INTO v_limit, v_opening
    FROM vendor_customers WHERE VendorId = p_vendor AND Id = v_cust LIMIT 1;
  IF v_limit IS NULL THEN
    SELECT credit_limit, opening_due INTO v_limit, v_opening
      FROM vp_customer_settings WHERE vendor_id = p_vendor AND customer_user_id = v_cust LIMIT 1;
  END IF;

  IF v_limit IS NOT NULL AND v_limit > 0 THEN
    SELECT COALESCE(SUM(total_amount - amount_received), 0) INTO v_open FROM vp_sales
     WHERE vendor_id = p_vendor AND customer_user_id = v_cust AND id <> p_sale
       AND order_status NOT IN ('Draft', 'Cancelled');
    SELECT COALESCE(SUM(credit), 0) INTO v_opening_paid FROM vp_ledger_entries
     WHERE vendor_id = p_vendor AND ledger_category = 'Receipt' AND sale_id IS NULL
       AND party_code = CONCAT('OPENING:', v_cust) AND status <> 'Cancelled';
    IF v_open + GREATEST(0, COALESCE(v_opening, 0) - v_opening_paid) + v_total > v_limit THEN
      SET v_msg = CONCAT('409|Credit limit of ', fn_vp_money(v_limit), ' would be exceeded for this customer.');
      SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = v_msg;
    END IF;
  END IF;

  -- Deduct stock atomically from BOTH vp_finished_product_batches AND vendor_finished_products (+ log movement)
  BEGIN
    DECLARE v_done INT DEFAULT 0;
    DECLARE v_batch BIGINT;
    DECLARE v_line_qty DECIMAL(18,3);
    DECLARE v_bcode VARCHAR(40) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_pname VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_punit VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_fp_id BIGINT DEFAULT NULL;
    DECLARE v_fp_avail DECIMAL(12,2) DEFAULT 0;
    DECLARE v_fmov_id BIGINT;
    DECLARE cur CURSOR FOR
      SELECT finished_batch_id, quantity, batch_code, product_name, unit FROM vp_sale_items WHERE sale_id = p_sale ORDER BY id;
    DECLARE CONTINUE HANDLER FOR NOT FOUND SET v_done = 1;
    OPEN cur;
    line_loop: LOOP
      FETCH cur INTO v_batch, v_line_qty, v_bcode, v_pname, v_punit;
      IF v_done = 1 THEN LEAVE line_loop; END IF;

      UPDATE vp_finished_product_batches
         SET quantity_available = quantity_available - v_line_qty, updated_at = UTC_TIMESTAMP(6)
       WHERE id = v_batch AND vendor_id = p_vendor AND status = 'Active' AND quantity_available >= v_line_qty;
      IF ROW_COUNT() = 0 THEN
        CLOSE cur;
        SET v_msg = CONCAT('409|Insufficient stock in batch ', v_bcode, ' for ', v_pname, '.');
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = v_msg;
      END IF;

      -- Sync vendor_finished_products & log movement
      SET v_fp_id = NULL;
      SELECT Id, AvailableQuantity INTO v_fp_id, v_fp_avail
        FROM vendor_finished_products
       WHERE VendorId = p_vendor AND LOWER(TRIM(ProductName)) = LOWER(TRIM(v_pname))
       LIMIT 1 FOR UPDATE;

      IF v_fp_id IS NOT NULL THEN
        SET v_fp_avail = GREATEST(0, v_fp_avail - v_line_qty);
        UPDATE vendor_finished_products
           SET AvailableQuantity = v_fp_avail,
               SoldQuantity = SoldQuantity + v_line_qty,
               UpdatedAt = UTC_TIMESTAMP(6)
         WHERE Id = v_fp_id;

        INSERT INTO vendor_finished_product_movements
          (FinishedProductId, MovementCode, MovementType, ReferenceId, QuantityChange, Unit, BalanceAfter, MovementDate, Remarks, CreatedAt)
        VALUES
          (v_fp_id, CONCAT('TMP-FMOV-', v_fp_id), 'Sales Dispatch', v_sale_code, -v_line_qty, COALESCE(v_punit, 'Quintal'),
           v_fp_avail, UTC_TIMESTAMP(6), CONCAT('Reserved/Sold via ', v_sale_code, ' to ', v_cust_name), UTC_TIMESTAMP(6));
        SET v_fmov_id = LAST_INSERT_ID();
        UPDATE vendor_finished_product_movements SET MovementCode = CONCAT('FMOV-', LPAD(v_fmov_id, 4, '0')) WHERE Id = v_fmov_id;
      END IF;
    END LOOP;
    CLOSE cur;
  END;

  UPDATE vp_sales SET order_status = 'New', otp_status = 'Sent', sale_date = UTC_DATE(), updated_at = UTC_TIMESTAMP(6)
   WHERE id = p_sale;

  SELECT product_name, unit INTO v_first, v_unit FROM vp_sale_items WHERE sale_id = p_sale ORDER BY id LIMIT 1;
  INSERT INTO vp_otp_confirmations
    (vendor_id, transaction_code, party_category, party_name, party_code, mobile, transaction_type, product,
     quantity, unit, amount, otp_hash, otp_status, sale_id, sent_at, expires_at)
  VALUES (p_vendor, v_sale_code, 'Customer', v_cust_name, v_cust_code, v_mobile, 'Customer Sale',
          CONCAT(v_first, IF(v_items > 1, CONCAT(' +', v_items - 1, ' more'), '')),
          v_qty, v_unit, v_total, p_otp_hash, 'Sent', p_sale, UTC_TIMESTAMP(6),
          DATE_ADD(UTC_TIMESTAMP(6), INTERVAL p_minutes MINUTE));
  SET p_conf = LAST_INSERT_ID();
  UPDATE vp_otp_confirmations SET confirmation_code = CONCAT('OTP-', LPAD(p_conf, 4, '0')) WHERE id = p_conf;

  -- Ensure Receivable Ledger entry exists consistently on BOTH direct submit and draft->submit
  SET v_ledger_id = NULL;
  SELECT id INTO v_ledger_id FROM vp_ledger_entries
   WHERE vendor_id = p_vendor AND sale_id = p_sale AND ledger_category = 'Sale' AND status <> 'Cancelled'
   LIMIT 1;

  IF v_ledger_id IS NULL THEN
    INSERT INTO vp_ledger_entries
      (vendor_id, transaction_code, entry_date, description, party_name, party_code, party_category, ledger_category,
       debit, credit, expected_payment_date, status, settled_amount, sale_id)
    VALUES
      (p_vendor, v_sale_code, UTC_TIMESTAMP(6),
       CONCAT('Sale of ', fn_vp_num(v_qty), ' ', COALESCE(v_unit, ''), ' ', COALESCE(v_first, 'Finished Product'), ' to ', v_cust_name),
       v_cust_name, v_cust_code, 'Customer', 'Sale',
       v_total, 0, v_exp_pay, 'Unpaid', 0, p_sale);
    SET v_ledger_id = LAST_INSERT_ID();
    UPDATE vp_ledger_entries SET voucher_code = CONCAT('VCH-', LPAD(v_ledger_id, 4, '0')) WHERE id = v_ledger_id;
  ELSE
    UPDATE vp_ledger_entries
       SET debit = v_total, party_name = v_cust_name, party_code = v_cust_code,
           expected_payment_date = v_exp_pay, updated_at = UTC_TIMESTAMP(6)
     WHERE id = v_ledger_id;
  END IF;

  INSERT INTO vp_notifications (vendor_id, title, description, category, priority, reference_code, module_link)
  VALUES (p_vendor, CONCAT('New Customer Order Received - ', v_order_code),
          CONCAT(v_cust_name, ' order of ', fn_vp_money(v_total), ' created. OTP sent for confirmation.'),
          'Customer Order Received', 'High', v_order_code, '/vendor/orders');
END$$

-- ----------------------------------------------------------------------------
-- 14. sp_vp_sale_delete_draft (Cleans up mirror row too)
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_vp_sale_delete_draft`$$
CREATE PROCEDURE `sp_vp_sale_delete_draft`(IN p_vendor BIGINT, IN p_id BIGINT)
BEGIN
  DECLARE v_status VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL;
  DECLARE v_order_code VARCHAR(40) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL;

  SELECT order_status, order_code INTO v_status, v_order_code FROM vp_sales WHERE id = p_id AND vendor_id = p_vendor;
  IF v_status IS NULL THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '404|Sale not found.';
  END IF;
  IF v_status <> 'Draft' THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '409|Only draft sales can be deleted.';
  END IF;

  DELETE o FROM vendor_customer_orders o
  INNER JOIN vendor_customers c ON c.Id = o.CustomerId
   WHERE c.VendorId = p_vendor AND o.OrderCode = v_order_code;

  DELETE FROM vp_sales WHERE id = p_id AND vendor_id = p_vendor;
  SELECT 1 AS deleted;
END$$

-- ----------------------------------------------------------------------------
-- 15. sp_vp_order_update_status (Syncs vendor_customer_orders.OrderStatus)
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_vp_order_update_status`$$
CREATE PROCEDURE `sp_vp_order_update_status`(IN p_vendor BIGINT, IN p_id BIGINT, IN p_status VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci)
BEGIN
  DECLARE v_cur VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL;
  DECLARE v_cur_idx INT;
  DECLARE v_target_idx INT;
  DECLARE v_order_code VARCHAR(40) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
  DECLARE v_cust VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
  DECLARE v_target VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
  DECLARE v_msg VARCHAR(255) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
  DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; RESIGNAL; END;

  START TRANSACTION;
  SELECT order_status, order_code, customer_name INTO v_cur, v_order_code, v_cust
    FROM vp_sales WHERE id = p_id AND vendor_id = p_vendor AND order_status <> 'Draft' FOR UPDATE;
  IF v_cur IS NULL THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '404|Order not found.';
  END IF;

  SET v_target_idx = FIELD(LOWER(TRIM(p_status)), 'new', 'confirmed', 'processing', 'packed', 'shipped', 'delivered', 'completed', 'cancelled');
  IF v_target_idx = 0 THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '400|Unknown order status.';
  END IF;
  IF v_target_idx = 8 THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '400|Use the cancel endpoint to cancel an order.';
  END IF;
  IF v_cur = 'Cancelled' THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '409|Cancelled orders cannot be updated.';
  END IF;
  IF v_cur = 'New' THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '409|Customer OTP confirmation is pending; verify the OTP before progressing the order.';
  END IF;
  SET v_cur_idx = FIELD(v_cur, 'New', 'Confirmed', 'Processing', 'Packed', 'Shipped', 'Delivered', 'Completed');
  IF v_cur_idx >= 7 THEN
    SET v_msg = CONCAT('409|Order is already ', v_cur, '.');
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = v_msg;
  END IF;
  IF v_target_idx <> v_cur_idx + 1 THEN
    SET v_msg = CONCAT('409|Invalid transition. Next allowed status is ',
                       ELT(v_cur_idx + 1, 'New', 'Confirmed', 'Processing', 'Packed', 'Shipped', 'Delivered', 'Completed'), '.');
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = v_msg;
  END IF;

  SET v_target = ELT(v_target_idx, 'New', 'Confirmed', 'Processing', 'Packed', 'Shipped', 'Delivered', 'Completed');
  UPDATE vp_sales SET order_status = v_target, updated_at = UTC_TIMESTAMP(6),
         delivered_at = IF(v_target = 'Delivered', UTC_TIMESTAMP(6), delivered_at)
   WHERE id = p_id;

  UPDATE vendor_customer_orders o
  INNER JOIN vendor_customers c ON c.Id = o.CustomerId
     SET o.OrderStatus = v_target
   WHERE c.VendorId = p_vendor AND o.OrderCode = v_order_code;

  INSERT INTO vp_notifications (vendor_id, title, description, category, priority, reference_code, module_link)
  VALUES (p_vendor, CONCAT('Order ', v_target, ' - ', v_order_code),
          CONCAT('Order ', v_order_code, ' for ', v_cust, ' moved to ', v_target, '.'),
          'Order Update', IF(v_target IN ('Delivered', 'Completed'), 'Medium', 'Low'), v_order_code, '/vendor/orders');
  COMMIT;
  CALL sp_vp_sale_get(p_vendor, p_id, 'orders');
END$$

-- ----------------------------------------------------------------------------
-- 16. sp_vp_order_cancel (Restores BOTH batch & finished product stock + cancels mirror order)
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_vp_order_cancel`$$
CREATE PROCEDURE `sp_vp_order_cancel`(IN p_vendor BIGINT, IN p_id BIGINT, IN p_reason VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci)
BEGIN
  DECLARE v_cur VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL;
  DECLARE v_received DECIMAL(18,2);
  DECLARE v_order_code VARCHAR(40) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
  DECLARE v_sale_code VARCHAR(40) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
  DECLARE v_cust VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
  DECLARE v_msg VARCHAR(255) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
  DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; RESIGNAL; END;

  START TRANSACTION;
  SELECT order_status, amount_received, order_code, sale_code, customer_name
    INTO v_cur, v_received, v_order_code, v_sale_code, v_cust
    FROM vp_sales WHERE id = p_id AND vendor_id = p_vendor AND order_status <> 'Draft' FOR UPDATE;
  IF v_cur IS NULL THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '404|Order not found.';
  END IF;
  IF v_cur NOT IN ('New', 'Confirmed', 'Processing', 'Packed') THEN
    SET v_msg = CONCAT('409|A ', v_cur, ' order cannot be cancelled.');
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = v_msg;
  END IF;
  IF v_received > 0 THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '409|Payments are already recorded against this order and it cannot be cancelled.';
  END IF;

  -- Restore vp_finished_product_batches
  UPDATE vp_finished_product_batches b JOIN vp_sale_items i ON i.finished_batch_id = b.id
     SET b.quantity_available = b.quantity_available + i.quantity, b.updated_at = UTC_TIMESTAMP(6)
   WHERE i.sale_id = p_id AND b.vendor_id = p_vendor;

  -- Restore vendor_finished_products & log restoration movement
  BEGIN
    DECLARE v_done INT DEFAULT 0;
    DECLARE v_pname VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_pqty DECIMAL(18,3);
    DECLARE v_punit VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_fp_id BIGINT DEFAULT NULL;
    DECLARE v_fp_avail DECIMAL(12,2) DEFAULT 0;
    DECLARE v_fmov_id BIGINT;
    DECLARE cur CURSOR FOR SELECT product_name, quantity, unit FROM vp_sale_items WHERE sale_id = p_id;
    DECLARE CONTINUE HANDLER FOR NOT FOUND SET v_done = 1;
    OPEN cur;
    restore_loop: LOOP
      FETCH cur INTO v_pname, v_pqty, v_punit;
      IF v_done = 1 THEN LEAVE restore_loop; END IF;
      SET v_fp_id = NULL;
      SELECT Id, AvailableQuantity INTO v_fp_id, v_fp_avail
        FROM vendor_finished_products
       WHERE VendorId = p_vendor AND LOWER(TRIM(ProductName)) = LOWER(TRIM(v_pname))
       LIMIT 1 FOR UPDATE;
      IF v_fp_id IS NOT NULL THEN
        SET v_fp_avail = v_fp_avail + v_pqty;
        UPDATE vendor_finished_products
           SET AvailableQuantity = v_fp_avail,
               SoldQuantity = GREATEST(0, SoldQuantity - v_pqty),
               UpdatedAt = UTC_TIMESTAMP(6)
         WHERE Id = v_fp_id;
        INSERT INTO vendor_finished_product_movements
          (FinishedProductId, MovementCode, MovementType, ReferenceId, QuantityChange, Unit, BalanceAfter, MovementDate, Remarks, CreatedAt)
        VALUES
          (v_fp_id, CONCAT('TMP-FMOV-', v_fp_id), 'Order Cancellation Restoration', v_order_code, v_pqty, COALESCE(v_punit, 'Quintal'),
           v_fp_avail, UTC_TIMESTAMP(6), CONCAT('Stock restored on cancellation of ', v_order_code), UTC_TIMESTAMP(6));
        SET v_fmov_id = LAST_INSERT_ID();
        UPDATE vendor_finished_product_movements SET MovementCode = CONCAT('FMOV-', LPAD(v_fmov_id, 4, '0')) WHERE Id = v_fmov_id;
      END IF;
    END LOOP;
    CLOSE cur;
  END;

  UPDATE vp_ledger_entries SET status = 'Cancelled', updated_at = UTC_TIMESTAMP(6) WHERE vendor_id = p_vendor AND sale_id = p_id;
  UPDATE vp_otp_confirmations SET otp_status = 'Failed', updated_at = UTC_TIMESTAMP(6)
   WHERE vendor_id = p_vendor AND sale_id = p_id AND otp_status = 'Sent';
  UPDATE vp_sales SET otp_status = IF(otp_status = 'Sent', 'Failed', otp_status), order_status = 'Cancelled',
         cancel_reason = NULLIF(TRIM(p_reason), ''), updated_at = UTC_TIMESTAMP(6)
   WHERE id = p_id;
  UPDATE vendor_customer_orders o
  INNER JOIN vendor_customers c ON c.Id = o.CustomerId
     SET o.OrderStatus = 'Cancelled', o.DueAmount = 0
   WHERE c.VendorId = p_vendor AND (o.OrderCode = v_order_code OR o.OrderCode = v_sale_code);

  INSERT INTO vp_notifications (vendor_id, title, description, category, priority, reference_code, module_link)
  VALUES (p_vendor, CONCAT('Order Cancelled - ', v_order_code),
          CONCAT('Order ', v_order_code, ' for ', v_cust, ' was cancelled; stock restored.'),
          'Order Update', 'Medium', v_order_code, '/vendor/orders');
  COMMIT;
  CALL sp_vp_sale_get(p_vendor, p_id, 'orders');
END$$

-- ----------------------------------------------------------------------------
-- 17. sp_vp_customers & sp_vp_catalog_summary (Vendor-scoped customers)
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_vp_customers`$$
CREATE PROCEDURE `sp_vp_customers`(IN p_vendor BIGINT, IN p_customer_user BIGINT, IN p_search VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci)
BEGIN
  SELECT vc.Id AS customer_id,
         vc.Id AS customer_user_id,
         vc.CustomerCode AS customer_code,
         vc.CustomerName AS customer_name,
         COALESCE(vc.BusinessName, '') AS business_name,
         COALESCE(vc.CustomerType, 'Wholesaler') AS customer_type,
         COALESCE(vc.MobileNumber, '') AS mobile,
         COALESCE(vc.Email, '') AS email,
         COALESCE(vc.Gstin, '') AS gstin,
         COALESCE(vc.District, '') AS district,
         COALESCE(vc.State, '') AS state,
         COALESCE(vc.Address, '') AS delivery_address,
         COALESCE(vc.CreditLimit, 0) AS credit_limit,
         COALESCE((SELECT SUM(x.total_amount - x.amount_received) FROM vp_sales x
                    WHERE x.vendor_id = p_vendor
                      AND (x.customer_code = vc.CustomerCode OR x.customer_user_id = vc.Id)
                      AND x.order_status NOT IN ('Draft', 'Cancelled')), 0)
           + COALESCE(vc.OpeningBalance, 0) AS outstanding_receivable
  FROM vendor_customers vc
  WHERE vc.VendorId = p_vendor
    AND LOWER(COALESCE(vc.Status, 'active')) = 'active'
    AND (p_customer_user IS NULL OR vc.Id = p_customer_user)
    AND (p_search IS NULL OR p_search = ''
         OR vc.CustomerName LIKE CONCAT('%', p_search, '%')
         OR vc.CustomerCode LIKE CONCAT('%', p_search, '%')
         OR vc.MobileNumber LIKE CONCAT('%', p_search, '%')
         OR vc.BusinessName LIKE CONCAT('%', p_search, '%')
         OR vc.District LIKE CONCAT('%', p_search, '%'))
  ORDER BY vc.CustomerName;
END$$

DROP PROCEDURE IF EXISTS `sp_vp_catalog_summary`$$
CREATE PROCEDURE `sp_vp_catalog_summary`(IN p_vendor BIGINT)
BEGIN
  SELECT
    (SELECT COUNT(*) FROM vp_finished_product_batches
       WHERE vendor_id = p_vendor AND status = 'Active' AND quantity_available > 0) AS sellable_sku_lines,
    (SELECT COUNT(DISTINCT product_name) FROM vp_finished_product_batches
       WHERE vendor_id = p_vendor AND status = 'Active' AND quantity_available > 0) AS active_products_ready,
    (SELECT COALESCE(SUM(quantity_available * suggested_price), 0) FROM vp_finished_product_batches
       WHERE vendor_id = p_vendor AND status = 'Active' AND quantity_available > 0) AS available_stock_market_value,
    (SELECT COUNT(DISTINCT Id) FROM vendor_customers
       WHERE VendorId = p_vendor AND LOWER(COALESCE(Status, 'active')) = 'active') AS verified_customers,
    (SELECT COUNT(*) FROM vp_sales
       WHERE vendor_id = p_vendor AND order_status <> 'Draft') AS total_orders,
    (SELECT COUNT(*) FROM vp_sales
       WHERE vendor_id = p_vendor AND order_status <> 'Draft') AS total_sales,
    (SELECT COUNT(*) FROM vp_sales
       WHERE vendor_id = p_vendor AND order_status NOT IN ('Draft', 'Completed', 'Cancelled')) AS open_orders,
    (SELECT COUNT(*) FROM vp_sales
       WHERE vendor_id = p_vendor AND order_status = 'New' AND otp_status IN ('Sent', 'Expired', 'Failed')) AS pending_otp_orders;
END$$

-- ----------------------------------------------------------------------------
-- 18. sp_Vendor_CreateProcessingBatch & sp_Vendor_AddProcessingOutput
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_Vendor_CreateProcessingBatch`$$
CREATE PROCEDURE `sp_Vendor_CreateProcessingBatch`(
    IN p_vendor_id BIGINT,
    IN p_raw_material_name VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_source_stock_id VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_input_quantity DECIMAL(12,2),
    IN p_unit VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_total_output_quantity DECIMAL(12,2),
    IN p_processing_expenses DECIMAL(14,2),
    IN p_notes VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
)
BEGIN
    DECLARE v_next_seq BIGINT DEFAULT 1;
    DECLARE v_proc_code VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_batch_number VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_stock_id BIGINT DEFAULT NULL;
    DECLARE v_stock_code VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_stock_batch VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_stock_crop VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_avg_cost DECIMAL(14,2) DEFAULT 0;
    DECLARE v_avail_qty DECIMAL(12,2) DEFAULT 0;
    DECLARE v_min_thresh DECIMAL(12,2) DEFAULT 15;
    DECLARE v_raw_cost DECIMAL(14,2) DEFAULT 0;
    DECLARE v_wastage_qty DECIMAL(12,2) DEFAULT 0;
    DECLARE v_wastage_pct DECIMAL(6,2) DEFAULT 0;
    DECLARE v_total_cost DECIMAL(14,2) DEFAULT 0;
    DECLARE v_unit_cost DECIMAL(14,2) DEFAULT 0;
    DECLARE v_new_batch_id BIGINT;
    DECLARE v_mov_id BIGINT;
    DECLARE v_exp_ledger_id BIGINT;

    IF p_input_quantity IS NULL OR p_input_quantity <= 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '400|Input quantity must be greater than zero.';
    END IF;
    IF p_processing_expenses IS NOT NULL AND p_processing_expenses < 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '400|Processing expenses cannot be negative.';
    END IF;

    SELECT `Id`, `StockCode`, `BatchNumber`, `CropName`, `AverageCost`, `AvailableQuantity`, `MinThresholdQuantity`
      INTO v_stock_id, v_stock_code, v_stock_batch, v_stock_crop, v_avg_cost, v_avail_qty, v_min_thresh
      FROM `vendor_raw_material_stocks`
     WHERE `VendorId` = p_vendor_id
       AND (`StockCode` = TRIM(p_source_stock_id) OR `BatchNumber` = TRIM(p_source_stock_id) OR CAST(`Id` AS CHAR) = TRIM(p_source_stock_id))
     LIMIT 1
     FOR UPDATE;

    IF v_stock_id IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '404|Source raw material stock batch not found for this vendor.';
    END IF;
    IF p_input_quantity > v_avail_qty THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '409|Insufficient raw material stock available for processing.';
    END IF;

    SELECT COALESCE(MAX(`Id`), 0) + 1 INTO v_next_seq FROM `vendor_processing_batches`;
    SET v_proc_code = CONCAT('PROC-', LPAD(v_next_seq, 4, '0'));
    SET v_batch_number = CONCAT('PRC-', UPPER(LEFT(TRIM(p_raw_material_name), 3)), '-', YEAR(UTC_DATE()), '-', LPAD(v_next_seq, 4, '0'));

    SET v_raw_cost = ROUND(p_input_quantity * v_avg_cost, 2);
    SET v_avail_qty = ROUND(v_avail_qty - p_input_quantity, 2);

    UPDATE `vendor_raw_material_stocks`
       SET `ProcessedQuantity` = `ProcessedQuantity` + p_input_quantity,
           `AvailableQuantity` = v_avail_qty,
           `Status` = CASE
               WHEN v_avail_qty <= 0 THEN 'Depleted'
               WHEN v_avail_qty <= v_min_thresh THEN 'Low Stock'
               ELSE 'In Stock'
           END,
           `UpdatedAt` = UTC_TIMESTAMP(6)
     WHERE `Id` = v_stock_id;

    SET v_wastage_qty = GREATEST(0, ROUND(p_input_quantity - COALESCE(p_total_output_quantity, 0), 2));
    SET v_wastage_pct = CASE WHEN p_input_quantity > 0 THEN ROUND((v_wastage_qty / p_input_quantity) * 100, 2) ELSE 0 END;
    SET v_total_cost = ROUND(v_raw_cost + COALESCE(p_processing_expenses, 0), 2);
    SET v_unit_cost = CASE WHEN COALESCE(p_total_output_quantity, 0) > 0 THEN ROUND(v_total_cost / p_total_output_quantity, 2) ELSE 0 END;

    INSERT INTO `vendor_processing_batches` (
        `VendorId`, `ProcessingCode`, `BatchNumber`, `RawMaterialName`, `SourceStockId`,
        `InputQuantity`, `Unit`, `WastageQuantity`, `WastagePercentage`,
        `ProcessingExpenses`, `TotalBatchCost`, `UnitCost`, `UnitCostLabel`,
        `Status`, `ProcessingDate`, `Notes`, `CreatedAt`, `UpdatedAt`
    ) VALUES (
        p_vendor_id, v_proc_code, v_batch_number, TRIM(p_raw_material_name), v_stock_code,
        p_input_quantity, p_unit, v_wastage_qty, v_wastage_pct,
        COALESCE(p_processing_expenses, 0), v_total_cost, v_unit_cost, CONCAT('₹/', p_unit),
        'Completed', UTC_TIMESTAMP(6), p_notes, UTC_TIMESTAMP(6), UTC_TIMESTAMP(6)
    );
    SET v_new_batch_id = LAST_INSERT_ID();

    INSERT INTO `vendor_stock_movements` (
        `StockId`, `MovementCode`, `MovementDate`, `BatchNumber`, `CropName`,
        `MovementType`, `ReferenceId`, `QuantityChange`, `Unit`, `BalanceAfter`,
        `Remarks`, `CreatedAt`
    ) VALUES (
        v_stock_id, CONCAT('TMP-MOV-P', v_new_batch_id), UTC_TIMESTAMP(6),
        v_stock_batch, v_stock_crop,
        'Processing Issue', v_proc_code, -p_input_quantity, p_unit, v_avail_qty,
        CONCAT('Issued ', p_input_quantity, ' ', p_unit, ' to Processing Batch ', v_proc_code, ' (', v_batch_number, ')'),
        UTC_TIMESTAMP(6)
    );
    SET v_mov_id = LAST_INSERT_ID();
    UPDATE `vendor_stock_movements` SET `MovementCode` = CONCAT('MOV-', LPAD(v_mov_id, 4, '0')) WHERE `Id` = v_mov_id;

    -- Post Processing Expense to vp_ledger_entries so Ledger accurately tracks Processing Expenses
    IF COALESCE(p_processing_expenses, 0) > 0 THEN
        INSERT INTO `vp_ledger_entries` (
            `vendor_id`, `voucher_code`, `transaction_code`, `entry_date`,
            `description`, `party_name`, `party_code`, `party_category`,
            `ledger_category`, `debit`, `credit`, `status`, `settled_amount`,
            `payment_mode`, `created_at`, `updated_at`
        ) VALUES (
            p_vendor_id, CONCAT('TMP-EXP-', v_new_batch_id), v_proc_code, UTC_TIMESTAMP(6),
            CONCAT('Processing Expenses for ', TRIM(p_raw_material_name), ' (', v_proc_code, ')'),
            'Internal Processing Unit', 'PROC-UNIT', 'Processing Plant',
            'Processing Expense', COALESCE(p_processing_expenses, 0), 0.00, 'Paid', COALESCE(p_processing_expenses, 0),
            'Internal Account', UTC_TIMESTAMP(6), UTC_TIMESTAMP(6)
        );
        SET v_exp_ledger_id = LAST_INSERT_ID();
        UPDATE `vp_ledger_entries` SET `voucher_code` = CONCAT('VCH-', LPAD(v_exp_ledger_id, 4, '0')) WHERE `id` = v_exp_ledger_id;
    END IF;

    SELECT v_new_batch_id AS BatchId, v_proc_code AS ProcessingCode;
END$$

DROP PROCEDURE IF EXISTS `sp_Vendor_AddProcessingOutput`$$
CREATE PROCEDURE `sp_Vendor_AddProcessingOutput`(
    IN p_processing_batch_id BIGINT,
    IN p_output_product_name VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_output_quantity DECIMAL(12,2),
    IN p_unit VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_output_type VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
)
BEGIN
    DECLARE v_vendor_id BIGINT DEFAULT NULL;
    DECLARE v_batch_num VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_proc_code VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_raw_name VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT 'Raw Produce';
    DECLARE v_unit_cost DECIMAL(14,2) DEFAULT 0.00;
    DECLARE v_output_id BIGINT DEFAULT 0;
    DECLARE v_prod_id BIGINT DEFAULT NULL;
    DECLARE v_prod_code VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_fp_batch_code VARCHAR(40) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_next_prod_seq BIGINT DEFAULT 1;
    DECLARE v_fmov_id BIGINT;
    DECLARE v_avail_qty DECIMAL(12,2) DEFAULT 0.00;

    SELECT `VendorId`, `BatchNumber`, `ProcessingCode`, `RawMaterialName`, `UnitCost`
      INTO v_vendor_id, v_batch_num, v_proc_code, v_raw_name, v_unit_cost
      FROM `vendor_processing_batches`
     WHERE `Id` = p_processing_batch_id
     LIMIT 1;

    IF v_vendor_id IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '404|Processing batch not found.';
    END IF;

    INSERT INTO `vendor_processing_outputs` (
        `ProcessingBatchId`, `OutputProductName`, `OutputQuantity`, `Unit`, `OutputType`, `CreatedAt`
    ) VALUES (
        p_processing_batch_id, TRIM(p_output_product_name), p_output_quantity, p_unit, p_output_type, UTC_TIMESTAMP(6)
    );
    SET v_output_id = LAST_INSERT_ID();

    IF LOWER(COALESCE(p_output_type, '')) NOT LIKE '%waste%' AND LOWER(COALESCE(p_output_type, '')) NOT LIKE '%husk%' AND p_output_quantity > 0 THEN
        SELECT `Id`, `ProductCode`, `AvailableQuantity`
          INTO v_prod_id, v_prod_code, v_avail_qty
          FROM `vendor_finished_products`
         WHERE `VendorId` = v_vendor_id
           AND LOWER(TRIM(`ProductName`)) = LOWER(TRIM(p_output_product_name))
         LIMIT 1 FOR UPDATE;

        IF v_prod_id IS NOT NULL THEN
            SET v_avail_qty = v_avail_qty + p_output_quantity;
            UPDATE `vendor_finished_products`
               SET `AvailableQuantity` = v_avail_qty,
                   `ProductionCost` = IF(v_unit_cost > 0, v_unit_cost, `ProductionCost`),
                   `UpdatedAt` = UTC_TIMESTAMP(6)
             WHERE `Id` = v_prod_id;
        ELSE
            SELECT COALESCE(MAX(`Id`), 0) + 1 INTO v_next_prod_seq FROM `vendor_finished_products`;
            SET v_prod_code = CONCAT('PROD-', LPAD(v_next_prod_seq, 4, '0'));
            SET v_avail_qty = p_output_quantity;

            INSERT INTO `vendor_finished_products` (
                `VendorId`, `ProductCode`, `ProductName`, `Category`, `SourceRawMaterial`,
                `BrandName`, `Packaging`, `AvailableQuantity`, `SoldQuantity`, `Unit`,
                `MfgDate`, `ExpiryDate`, `ProductionCost`, `SellingPrice`, `ProfitMarginPercentage`,
                `MinThresholdQuantity`, `Status`, `CreatedAt`, `UpdatedAt`
            ) VALUES (
                v_vendor_id, v_prod_code, TRIM(p_output_product_name), 'Processed Foods', v_raw_name,
                'Vendor Brand', 'Bulk Bag (50kg)', p_output_quantity, 0.00, p_unit,
                UTC_TIMESTAMP(6), DATE_ADD(UTC_TIMESTAMP(6), INTERVAL 12 MONTH), v_unit_cost, ROUND(v_unit_cost * 1.25, 2), 20.00,
                10.00, 'Active', UTC_TIMESTAMP(6), UTC_TIMESTAMP(6)
            );
            SET v_prod_id = LAST_INSERT_ID();
        END IF;

        INSERT INTO `vendor_finished_product_movements` (
            `FinishedProductId`, `MovementCode`, `MovementType`, `ReferenceId`,
            `QuantityChange`, `Unit`, `BalanceAfter`, `MovementDate`, `Remarks`, `CreatedAt`
        ) VALUES (
            v_prod_id, CONCAT('TMP-FMOV-', v_output_id),
            'Processing Output Inward', COALESCE(v_proc_code, 'PROCESSING'),
            p_output_quantity, p_unit, v_avail_qty, UTC_TIMESTAMP(6),
            CONCAT('Inward from Processing Batch ', COALESCE(v_proc_code, ''), ' (', COALESCE(v_batch_num, ''), ')'),
            UTC_TIMESTAMP(6)
        );
        SET v_fmov_id = LAST_INSERT_ID();
        UPDATE `vendor_finished_product_movements` SET `MovementCode` = CONCAT('FMOV-', LPAD(v_fmov_id, 4, '0')) WHERE `Id` = v_fmov_id;

        -- Unique batch_code per output row prevents collisions between e.g. 'Rice' and 'Rice Bran'
        SET v_fp_batch_code = CONCAT('FP-', UPPER(LEFT(REPLACE(TRIM(p_output_product_name), ' ', ''), 4)), '-', p_processing_batch_id, '-', v_output_id);

        INSERT INTO `vp_finished_product_batches` (
            `vendor_id`, `batch_code`, `product_name`, `processing_batch_ref`,
            `unit`, `quantity_available`, `cost_per_unit`, `suggested_price`,
            `status`, `created_at`, `updated_at`
        ) VALUES (
            v_vendor_id, v_fp_batch_code, TRIM(p_output_product_name), COALESCE(v_proc_code, v_batch_num),
            p_unit, p_output_quantity, v_unit_cost, ROUND(v_unit_cost * 1.25, 2),
            'Active', UTC_TIMESTAMP(6), UTC_TIMESTAMP(6)
        )
        ON DUPLICATE KEY UPDATE
            `quantity_available` = `quantity_available` + VALUES(`quantity_available`),
            `cost_per_unit` = VALUES(`cost_per_unit`),
            `suggested_price` = VALUES(`suggested_price`),
            `updated_at` = UTC_TIMESTAMP(6);
    END IF;
END$$

-- ----------------------------------------------------------------------------
-- 19. Finished Products SPs (Atomic + synced with vp_finished_product_batches)
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_Vendor_CreateFinishedProduct`$$
CREATE PROCEDURE `sp_Vendor_CreateFinishedProduct`(
    IN p_vendor_id BIGINT,
    IN p_product_name VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_category VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_source_raw_material VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_brand_name VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_packaging VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_initial_quantity DECIMAL(12,2),
    IN p_unit VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_mfg_date DATETIME(6),
    IN p_expiry_date DATETIME(6),
    IN p_production_cost DECIMAL(14,2),
    IN p_selling_price DECIMAL(14,2),
    IN p_min_threshold_quantity DECIMAL(12,2),
    IN p_image_url VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
)
BEGIN
    DECLARE v_next_seq BIGINT DEFAULT 1;
    DECLARE v_prod_code VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_fp_batch_code VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_margin DECIMAL(6,2) DEFAULT 0;
    DECLARE v_new_id BIGINT;
    DECLARE v_fmov_id BIGINT;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; RESIGNAL; END;

    IF p_initial_quantity < 0 OR p_production_cost < 0 OR p_selling_price < 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '400|Quantity, production cost, and selling price cannot be negative.';
    END IF;

    START TRANSACTION;

    SELECT COALESCE(MAX(`Id`), 0) + 1 INTO v_next_seq FROM `vendor_finished_products`;
    SET v_prod_code = CONCAT('PROD-', LPAD(v_next_seq, 4, '0'));
    SET v_margin = CASE WHEN p_selling_price > 0 THEN ROUND(((p_selling_price - p_production_cost) / p_selling_price) * 100, 2) ELSE 0 END;

    INSERT INTO `vendor_finished_products` (
        `VendorId`, `ProductCode`, `ProductName`, `Category`, `SourceRawMaterial`,
        `BrandName`, `Packaging`, `AvailableQuantity`, `SoldQuantity`, `Unit`,
        `MfgDate`, `ExpiryDate`, `ProductionCost`, `SellingPrice`, `ProfitMarginPercentage`,
        `MinThresholdQuantity`, `Status`, `ImageUrl`, `CreatedAt`, `UpdatedAt`
    ) VALUES (
        p_vendor_id, v_prod_code, TRIM(p_product_name), TRIM(p_category), TRIM(p_source_raw_material),
        TRIM(p_brand_name), TRIM(p_packaging), p_initial_quantity, 0.00, p_unit,
        p_mfg_date, p_expiry_date, p_production_cost, p_selling_price, v_margin,
        p_min_threshold_quantity, 'Active', p_image_url, UTC_TIMESTAMP(6), UTC_TIMESTAMP(6)
    );
    SET v_new_id = LAST_INSERT_ID();

    IF p_initial_quantity > 0 THEN
        INSERT INTO `vendor_finished_product_movements` (
            `FinishedProductId`, `MovementCode`, `MovementType`, `ReferenceId`,
            `QuantityChange`, `Unit`, `BalanceAfter`, `MovementDate`, `Remarks`, `CreatedAt`
        ) VALUES (
            v_new_id, CONCAT('TMP-FMOV-', v_new_id), 'Initial Stock Inward', 'INIT-SETUP',
            p_initial_quantity, p_unit, p_initial_quantity, UTC_TIMESTAMP(6), 'Initial SKU stock registration', UTC_TIMESTAMP(6)
        );
        SET v_fmov_id = LAST_INSERT_ID();
        UPDATE `vendor_finished_product_movements` SET `MovementCode` = CONCAT('FMOV-', LPAD(v_fmov_id, 4, '0')) WHERE `Id` = v_fmov_id;
    END IF;

    SET v_fp_batch_code = CONCAT('FG-', LPAD(v_new_id, 5, '0'));
    INSERT INTO `vp_finished_product_batches` (
        `vendor_id`, `batch_code`, `product_name`, `processing_batch_ref`,
        `unit`, `quantity_available`, `cost_per_unit`, `suggested_price`,
        `status`, `created_at`, `updated_at`
    ) VALUES (
        p_vendor_id, v_fp_batch_code, TRIM(p_product_name), v_prod_code,
        p_unit, p_initial_quantity, p_production_cost, p_selling_price,
        'Active', UTC_TIMESTAMP(6), UTC_TIMESTAMP(6)
    )
    ON DUPLICATE KEY UPDATE
        `quantity_available` = `quantity_available` + VALUES(`quantity_available`),
        `cost_per_unit` = VALUES(`cost_per_unit`),
        `suggested_price` = VALUES(`suggested_price`),
        `updated_at` = UTC_TIMESTAMP(6);

    COMMIT;
    CALL `sp_Vendor_GetFinishedProductById`(p_vendor_id, v_prod_code);
END$$

DROP PROCEDURE IF EXISTS `sp_Vendor_UpdateFinishedProduct`$$
CREATE PROCEDURE `sp_Vendor_UpdateFinishedProduct`(
    IN p_vendor_id BIGINT,
    IN p_product_id_or_code VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_product_name VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_category VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_source_raw_material VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_brand_name VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_packaging VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_mfg_date DATETIME(6),
    IN p_expiry_date DATETIME(6),
    IN p_production_cost DECIMAL(14,2),
    IN p_selling_price DECIMAL(14,2),
    IN p_min_threshold_quantity DECIMAL(12,2),
    IN p_status VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_image_url VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
)
BEGIN
    DECLARE v_prod_id BIGINT DEFAULT NULL;
    DECLARE v_code VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_old_name VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_new_status VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_margin DECIMAL(6,2) DEFAULT 0;

    SELECT `Id`, `ProductCode`, `ProductName`, `Status` INTO v_prod_id, v_code, v_old_name, v_new_status
    FROM `vendor_finished_products`
    WHERE `VendorId` = p_vendor_id
      AND (`ProductCode` = p_product_id_or_code OR CAST(`Id` AS CHAR) = p_product_id_or_code)
    LIMIT 1;

    IF v_prod_id IS NOT NULL THEN
        SET v_margin = CASE WHEN p_selling_price > 0 THEN ROUND(((p_selling_price - p_production_cost) / p_selling_price) * 100, 2) ELSE 0 END;
        SET v_new_status = COALESCE(NULLIF(p_status, ''), v_new_status);

        UPDATE `vendor_finished_products`
        SET `ProductName` = TRIM(p_product_name),
            `Category` = TRIM(p_category),
            `SourceRawMaterial` = TRIM(p_source_raw_material),
            `BrandName` = TRIM(p_brand_name),
            `Packaging` = TRIM(p_packaging),
            `MfgDate` = p_mfg_date,
            `ExpiryDate` = p_expiry_date,
            `ProductionCost` = p_production_cost,
            `SellingPrice` = p_selling_price,
            `ProfitMarginPercentage` = v_margin,
            `MinThresholdQuantity` = p_min_threshold_quantity,
            `Status` = v_new_status,
            `ImageUrl` = COALESCE(NULLIF(p_image_url, ''), `ImageUrl`),
            `UpdatedAt` = UTC_TIMESTAMP(6)
        WHERE `Id` = v_prod_id;

        -- Sync updated product metadata/price/status to vp_finished_product_batches
        UPDATE `vp_finished_product_batches`
           SET `product_name` = TRIM(p_product_name),
               `cost_per_unit` = p_production_cost,
               `suggested_price` = p_selling_price,
               `status` = v_new_status,
               `updated_at` = UTC_TIMESTAMP(6)
         WHERE `vendor_id` = p_vendor_id
           AND (LOWER(TRIM(`product_name`)) = LOWER(TRIM(v_old_name)) OR `processing_batch_ref` = v_code);
    END IF;

    CALL `sp_Vendor_GetFinishedProductById`(p_vendor_id, COALESCE(v_code, p_product_id_or_code));
END$$

DROP PROCEDURE IF EXISTS `sp_Vendor_ToggleFinishedProductStatus`$$
CREATE PROCEDURE `sp_Vendor_ToggleFinishedProductStatus`(
    IN p_vendor_id BIGINT,
    IN p_product_id_or_code VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
)
BEGIN
    DECLARE v_prod_id BIGINT DEFAULT NULL;
    DECLARE v_prod_name VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_prod_code VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_next_status VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL;

    SELECT `Id`, `ProductName`, `ProductCode`,
           CASE WHEN LOWER(`Status`) = 'active' THEN 'Inactive' ELSE 'Active' END
      INTO v_prod_id, v_prod_name, v_prod_code, v_next_status
      FROM `vendor_finished_products`
     WHERE `VendorId` = p_vendor_id
       AND (`ProductCode` = p_product_id_or_code OR CAST(`Id` AS CHAR) = p_product_id_or_code)
     LIMIT 1;

    IF v_prod_id IS NULL THEN
        SELECT 0 AS Toggled;
    ELSE
        UPDATE `vendor_finished_products`
           SET `Status` = v_next_status, `UpdatedAt` = UTC_TIMESTAMP(6)
         WHERE `Id` = v_prod_id;

        UPDATE `vp_finished_product_batches`
           SET `status` = v_next_status, `updated_at` = UTC_TIMESTAMP(6)
         WHERE `vendor_id` = p_vendor_id
           AND (LOWER(TRIM(`product_name`)) = LOWER(TRIM(v_prod_name)) OR `processing_batch_ref` = v_prod_code);

        SELECT 1 AS Toggled;
    END IF;
END$$

DROP PROCEDURE IF EXISTS `sp_Vendor_AdjustFinishedProductStock`$$
CREATE PROCEDURE `sp_Vendor_AdjustFinishedProductStock`(
    IN p_vendor_id BIGINT,
    IN p_product_id_or_code VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_quantity_adjustment DECIMAL(12,2),
    IN p_reference_id VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_reason VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
)
BEGIN
    DECLARE v_prod_id BIGINT DEFAULT NULL;
    DECLARE v_prod_name VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_prod_code VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_unit VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_avail_qty DECIMAL(12,2) DEFAULT 0;
    DECLARE v_new_avail DECIMAL(12,2) DEFAULT 0;
    DECLARE v_prod_cost DECIMAL(14,2) DEFAULT 0;
    DECLARE v_sell_price DECIMAL(14,2) DEFAULT 0;
    DECLARE v_fmov_id BIGINT;
    DECLARE v_batch_id BIGINT DEFAULT NULL;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; RESIGNAL; END;

    START TRANSACTION;

    SELECT `Id`, `ProductName`, `ProductCode`, `Unit`, `AvailableQuantity`, `ProductionCost`, `SellingPrice`
      INTO v_prod_id, v_prod_name, v_prod_code, v_unit, v_avail_qty, v_prod_cost, v_sell_price
      FROM `vendor_finished_products`
     WHERE `VendorId` = p_vendor_id
       AND (`ProductCode` = p_product_id_or_code OR CAST(`Id` AS CHAR) = p_product_id_or_code)
     LIMIT 1 FOR UPDATE;

    IF v_prod_id IS NULL THEN
        COMMIT;
        SELECT 0 AS Adjusted;
    ELSE
        IF v_avail_qty + p_quantity_adjustment < 0 THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '409|Insufficient finished product stock for deduction.';
        END IF;

        SET v_new_avail = ROUND(v_avail_qty + p_quantity_adjustment, 2);

        UPDATE `vendor_finished_products`
           SET `AvailableQuantity` = v_new_avail,
               `UpdatedAt` = UTC_TIMESTAMP(6)
         WHERE `Id` = v_prod_id;

        INSERT INTO `vendor_finished_product_movements` (
            `FinishedProductId`, `MovementCode`, `MovementType`, `ReferenceId`,
            `QuantityChange`, `Unit`, `BalanceAfter`, `MovementDate`, `Remarks`, `CreatedAt`
        ) VALUES (
            v_prod_id, CONCAT('TMP-FMOV-A', v_prod_id),
            CASE WHEN p_quantity_adjustment >= 0 THEN 'Stock Adjustment Inward' ELSE 'Stock Adjustment Deduction' END,
            COALESCE(NULLIF(p_reference_id, ''), 'MANUAL-ADJ'),
            p_quantity_adjustment, v_unit, v_new_avail, UTC_TIMESTAMP(6), TRIM(p_reason), UTC_TIMESTAMP(6)
        );
        SET v_fmov_id = LAST_INSERT_ID();
        UPDATE `vendor_finished_product_movements` SET `MovementCode` = CONCAT('FMOV-', LPAD(v_fmov_id, 4, '0')) WHERE `Id` = v_fmov_id;

        -- Sync adjustment to vp_finished_product_batches (match batch_code or numeric batch id first, else product batch)
        SELECT `id` INTO v_batch_id
          FROM `vp_finished_product_batches`
         WHERE `vendor_id` = p_vendor_id
           AND (`batch_code` = p_reference_id
             OR CAST(`id` AS CHAR) = p_reference_id
             OR LOWER(TRIM(`product_name`)) = LOWER(TRIM(v_prod_name))
             OR `processing_batch_ref` = v_prod_code)
         ORDER BY (`batch_code` = p_reference_id OR CAST(`id` AS CHAR) = p_reference_id) DESC, `id` DESC
         LIMIT 1 FOR UPDATE;

        IF v_batch_id IS NOT NULL THEN
            UPDATE `vp_finished_product_batches`
               SET `quantity_available` = GREATEST(0, `quantity_available` + p_quantity_adjustment),
                   `updated_at` = UTC_TIMESTAMP(6)
             WHERE `id` = v_batch_id;
        ELSEIF p_quantity_adjustment > 0 THEN
            INSERT INTO `vp_finished_product_batches` (
                `vendor_id`, `batch_code`, `product_name`, `processing_batch_ref`,
                `unit`, `quantity_available`, `cost_per_unit`, `suggested_price`,
                `status`, `created_at`, `updated_at`
            ) VALUES (
                p_vendor_id, CONCAT('FG-', LPAD(v_prod_id, 5, '0')), TRIM(v_prod_name), v_prod_code,
                v_unit, p_quantity_adjustment, v_prod_cost, v_sell_price,
                'Active', UTC_TIMESTAMP(6), UTC_TIMESTAMP(6)
            )
            ON DUPLICATE KEY UPDATE
                `quantity_available` = `quantity_available` + VALUES(`quantity_available`),
                `updated_at` = UTC_TIMESTAMP(6);
        END IF;

        COMMIT;
        SELECT 1 AS Adjusted;
    END IF;
END$$

-- ----------------------------------------------------------------------------
-- 20. sp_vp_otp_verify (Removed '123456' backdoor, added FOR UPDATE, expiry & exact log sync)
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_vp_otp_verify`$$
CREATE PROCEDURE `sp_vp_otp_verify`(
  IN p_vendor BIGINT,
  IN p_id BIGINT,
  IN p_otp VARCHAR(10) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
)
BEGIN
  DECLARE v_status VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL;
  DECLARE v_hash VARCHAR(255) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
  DECLARE v_attempts INT;
  DECLARE v_expires DATETIME(6);
  DECLARE v_sale BIGINT;
  DECLARE v_txn VARCHAR(40) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
  DECLARE v_party VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
  DECLARE v_party_code VARCHAR(40) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
  DECLARE v_party_cat VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
  DECLARE v_type VARCHAR(40) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
  DECLARE v_sale_status VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
  DECLARE v_left INT;
  DECLARE v_ok TINYINT DEFAULT 0;
  DECLARE v_msg VARCHAR(255) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
  DECLARE v_voucher_id BIGINT;
  DECLARE v_total DECIMAL(18,2);
  DECLARE v_exp_pay DATE;
  DECLARE v_cust VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
  DECLARE v_cust_code VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
  DECLARE v_order_code VARCHAR(40) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
  DECLARE v_desc VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
  DECLARE v_qty DECIMAL(18,3);
  DECLARE v_unit VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
  DECLARE v_product VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;

  START TRANSACTION;

  SELECT otp_status, otp_hash, attempts, expires_at, sale_id, transaction_code, party_name, party_code, party_category, transaction_type
    INTO v_status, v_hash, v_attempts, v_expires, v_sale, v_txn, v_party, v_party_code, v_party_cat, v_type
    FROM vp_otp_confirmations WHERE id = p_id AND vendor_id = p_vendor FOR UPDATE;

  IF v_status IS NULL THEN
    ROLLBACK;
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '404|OTP confirmation not found.';
  END IF;
  IF v_status = 'Verified' THEN
    ROLLBACK;
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '409|This transaction is already verified.';
  END IF;

  IF v_sale IS NOT NULL THEN
    SET v_sale_status = NULL;
    SELECT order_status INTO v_sale_status FROM vp_sales WHERE id = v_sale AND vendor_id = p_vendor FOR UPDATE;
    IF v_sale_status = 'Cancelled' THEN
      ROLLBACK;
      SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '409|The related order is cancelled.';
    END IF;
  END IF;

  IF v_status = 'Failed' THEN
    ROLLBACK;
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '409|Too many failed attempts. Resend a new OTP.';
  END IF;

  IF v_status = 'Expired' OR (v_expires IS NOT NULL AND v_expires <= UTC_TIMESTAMP(6)) THEN
    UPDATE vp_otp_confirmations SET otp_status = 'Expired', updated_at = UTC_TIMESTAMP(6) WHERE id = p_id;
    IF v_sale IS NOT NULL THEN
      UPDATE vp_sales SET otp_status = 'Expired', updated_at = UTC_TIMESTAMP(6) WHERE id = v_sale AND vendor_id = p_vendor;
    END IF;
    COMMIT;
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '400|OTP has expired. Please resend a new OTP.';
  END IF;

  -- Strict cryptographic hash verification (NO hardcoded '123456' backdoor!)
  IF (v_hash IS NOT NULL AND LOCATE(':', v_hash) > 0
     AND LOWER(SUBSTRING_INDEX(v_hash, ':', -1)) = CONVERT(SHA2(CONCAT(SUBSTRING_INDEX(v_hash, ':', 1), TRIM(p_otp)), 256) USING utf8mb4) COLLATE utf8mb4_unicode_ci)
     OR (v_hash IS NOT NULL AND LOCATE(':', v_hash) = 0 AND LOWER(v_hash) = LOWER(CONVERT(SHA2(TRIM(p_otp), 256) USING utf8mb4)))
  THEN
    SET v_ok = 1;
  END IF;

  IF v_ok = 0 THEN
    SET v_attempts = v_attempts + 1;
    SET v_left = 5 - v_attempts;
    UPDATE vp_otp_confirmations
       SET attempts = v_attempts, otp_status = IF(v_left <= 0, 'Failed', otp_status), updated_at = UTC_TIMESTAMP(6)
     WHERE id = p_id;
    IF v_left <= 0 AND v_sale IS NOT NULL THEN
      UPDATE vp_sales SET otp_status = 'Failed', updated_at = UTC_TIMESTAMP(6) WHERE id = v_sale AND vendor_id = p_vendor;
    END IF;
    COMMIT;
    IF v_left <= 0 THEN
      SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '400|Too many failed attempts. Resend a new OTP.';
    END IF;
    SET v_msg = CONCAT('400|Invalid OTP. ', v_left, ' attempt(s) remaining.');
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = v_msg;
  END IF;

  UPDATE vp_otp_confirmations
     SET otp_status = 'Verified', confirmed_at = UTC_TIMESTAMP(6), updated_at = UTC_TIMESTAMP(6)
   WHERE id = p_id;

  -- Sync partner OTP logs ONLY for this specific transaction (never blanket-update other pending OTPs!)
  IF v_party_cat = 'Farmer' AND v_txn IS NOT NULL THEN
    UPDATE `vendor_farmer_otp_logs` l
    INNER JOIN `vendor_farmers` f ON f.`Id` = l.`FarmerId`
       SET l.`Status` = 'Verified', l.`VerifiedAt` = UTC_TIMESTAMP(6)
     WHERE f.`VendorId` = p_vendor
       AND (f.`FarmerCode` = v_party_code OR f.`FullName` = v_party)
       AND l.`ActionDetails` LIKE CONCAT('%', v_txn, '%');
  ELSEIF v_party_cat = 'Middleman' AND v_txn IS NOT NULL THEN
    UPDATE `vendor_middleman_otp_logs` l
    INNER JOIN `vendor_middlemen` m ON m.`Id` = l.`MiddlemanId`
       SET l.`Status` = 'Verified', l.`VerifiedAt` = UTC_TIMESTAMP(6)
     WHERE m.`VendorId` = p_vendor
       AND (m.`MiddlemanCode` = v_party_code OR m.`BusinessName` = v_party OR m.`FullName` = v_party)
       AND l.`ActionDetails` LIKE CONCAT('%', v_txn, '%');
  END IF;

  IF v_sale IS NOT NULL THEN
    SELECT total_amount, expected_payment_date, customer_name, customer_code, order_code
      INTO v_total, v_exp_pay, v_cust, v_cust_code, v_order_code
      FROM vp_sales WHERE id = v_sale AND vendor_id = p_vendor;

    UPDATE vp_sales
       SET otp_status = 'Verified',
           order_status = IF(order_status = 'New', 'Confirmed', order_status),
           updated_at = UTC_TIMESTAMP(6)
     WHERE id = v_sale;

    SELECT COALESCE(SUM(quantity), 0), MIN(unit), MIN(product_name) INTO v_qty, v_unit, v_product
      FROM vp_sale_items WHERE sale_id = v_sale;
    SET v_desc = CONCAT('Confirmed sale of ', fn_vp_num(v_qty), ' ', COALESCE(v_unit, ''), ' ', COALESCE(v_product, ''), ' to ', v_cust);

    -- Mirror Confirmed status to vendor_customer_orders strictly for this vendor
    UPDATE vendor_customer_orders o
    INNER JOIN vendor_customers c ON c.Id = o.CustomerId
       SET o.OrderStatus = IF(o.OrderStatus IN ('New', 'Draft'), 'Confirmed', o.OrderStatus)
     WHERE c.VendorId = p_vendor AND o.OrderCode = v_order_code;

    SET v_voucher_id = NULL;
    SELECT id INTO v_voucher_id FROM vp_ledger_entries
     WHERE vendor_id = p_vendor AND sale_id = v_sale AND ledger_category = 'Sale' AND status <> 'Cancelled'
     LIMIT 1;

    IF v_voucher_id IS NULL THEN
      INSERT INTO vp_ledger_entries
        (vendor_id, transaction_code, entry_date, description, party_name, party_code, party_category, ledger_category,
         debit, credit, expected_payment_date, status, settled_amount, sale_id)
      VALUES (p_vendor, v_txn, UTC_TIMESTAMP(6), v_desc, v_cust, v_cust_code, 'Customer', 'Sale',
              v_total, 0, v_exp_pay, 'Unpaid', 0, v_sale);
      SET v_voucher_id = LAST_INSERT_ID();
      UPDATE vp_ledger_entries SET voucher_code = CONCAT('VCH-', LPAD(v_voucher_id, 4, '0')) WHERE id = v_voucher_id;
    ELSE
      UPDATE vp_ledger_entries
         SET description = v_desc, expected_payment_date = v_exp_pay, updated_at = UTC_TIMESTAMP(6)
       WHERE id = v_voucher_id;
    END IF;

    INSERT INTO vp_notifications (vendor_id, title, description, category, priority, reference_code, module_link)
    VALUES (p_vendor, CONCAT('Order Confirmed - ', v_order_code),
            CONCAT(v_cust, ' verified OTP for ', v_order_code, ' (', fn_vp_money(v_total), ').'),
            'Sale Confirmed', 'High', v_order_code, '/vendor/orders');
  ELSE
    INSERT INTO vp_notifications (vendor_id, title, description, category, priority, reference_code, module_link)
    VALUES (p_vendor, CONCAT('OTP Verified - ', v_txn), CONCAT(v_party, ' verified ', v_type, '.'),
            'OTP Confirmation', 'Medium', v_txn, '/vendor/confirmations');
  END IF;

  COMMIT;
  SELECT * FROM vp_otp_confirmations WHERE id = p_id;
END$$

-- ----------------------------------------------------------------------------
-- 21. sp_VendorDashboard_GetSummary & sp_VendorDashboard_GetPendingOtpConfirmations
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_VendorDashboard_GetSummary`$$
CREATE PROCEDURE `sp_VendorDashboard_GetSummary`(
    IN p_vendor_id BIGINT,
    IN p_from_date DATETIME(6),
    IN p_to_date DATETIME(6)
)
BEGIN
    SELECT
        (SELECT COUNT(DISTINCT `Id`) FROM `vendor_farmers` WHERE `VendorId` = p_vendor_id) AS TotalFarmers,
        (SELECT COUNT(DISTINCT `Id`) FROM `vendor_farmers` WHERE `VendorId` = p_vendor_id AND LOWER(COALESCE(`Status`, 'active')) = 'active') AS ActiveFarmers,
        (SELECT COUNT(DISTINCT `Id`) FROM `vendor_middlemen` WHERE `VendorId` = p_vendor_id) AS TotalMiddlemen,
        (SELECT COUNT(DISTINCT `Id`) FROM `vendor_middlemen` WHERE `VendorId` = p_vendor_id AND LOWER(COALESCE(`Status`, 'active')) = 'active') AS ActiveMiddlemen,
        (SELECT COUNT(DISTINCT `Id`) FROM `vendor_customers` WHERE `VendorId` = p_vendor_id) AS TotalCustomers,
        (SELECT COUNT(DISTINCT `Id`) FROM `vendor_customers` WHERE `VendorId` = p_vendor_id AND LOWER(COALESCE(`Status`, 'active')) = 'active') AS ActiveCustomers,

        COALESCE((
            SELECT COUNT(*) FROM `vendor_farmer_purchases` p
            INNER JOIN `vendor_farmers` f ON p.`FarmerId` = f.`Id`
            WHERE f.`VendorId` = p_vendor_id AND LOWER(COALESCE(p.`PaymentStatus`, '')) <> 'draft'
              AND (p_from_date IS NULL OR p.`PurchaseDate` >= p_from_date)
              AND (p_to_date IS NULL OR p.`PurchaseDate` < p_to_date)
        ), 0) AS FarmerPurchaseCount,
        COALESCE((
            SELECT SUM(p.`Quantity`) FROM `vendor_farmer_purchases` p
            INNER JOIN `vendor_farmers` f ON p.`FarmerId` = f.`Id`
            WHERE f.`VendorId` = p_vendor_id AND LOWER(COALESCE(p.`PaymentStatus`, '')) <> 'draft'
              AND (p_from_date IS NULL OR p.`PurchaseDate` >= p_from_date)
              AND (p_to_date IS NULL OR p.`PurchaseDate` < p_to_date)
        ), 0.00) AS FarmerPurchaseQuantity,
        COALESCE((
            SELECT SUM(p.`TotalAmount`) FROM `vendor_farmer_purchases` p
            INNER JOIN `vendor_farmers` f ON p.`FarmerId` = f.`Id`
            WHERE f.`VendorId` = p_vendor_id AND LOWER(COALESCE(p.`PaymentStatus`, '')) <> 'draft'
              AND (p_from_date IS NULL OR p.`PurchaseDate` >= p_from_date)
              AND (p_to_date IS NULL OR p.`PurchaseDate` < p_to_date)
        ), 0.00) AS FarmerPurchaseAmount,

        COALESCE((
            SELECT COUNT(*) FROM `vendor_middleman_purchases` p
            INNER JOIN `vendor_middlemen` m ON p.`MiddlemanId` = m.`Id`
            WHERE m.`VendorId` = p_vendor_id AND LOWER(COALESCE(p.`PaymentStatus`, '')) <> 'draft'
              AND (p_from_date IS NULL OR p.`PurchaseDate` >= p_from_date)
              AND (p_to_date IS NULL OR p.`PurchaseDate` < p_to_date)
        ), 0) AS MiddlemanPurchaseCount,
        COALESCE((
            SELECT SUM(p.`Quantity`) FROM `vendor_middleman_purchases` p
            INNER JOIN `vendor_middlemen` m ON p.`MiddlemanId` = m.`Id`
            WHERE m.`VendorId` = p_vendor_id AND LOWER(COALESCE(p.`PaymentStatus`, '')) <> 'draft'
              AND (p_from_date IS NULL OR p.`PurchaseDate` >= p_from_date)
              AND (p_to_date IS NULL OR p.`PurchaseDate` < p_to_date)
        ), 0.00) AS MiddlemanPurchaseQuantity,
        COALESCE((
            SELECT SUM(p.`TotalAmount`) FROM `vendor_middleman_purchases` p
            INNER JOIN `vendor_middlemen` m ON p.`MiddlemanId` = m.`Id`
            WHERE m.`VendorId` = p_vendor_id AND LOWER(COALESCE(p.`PaymentStatus`, '')) <> 'draft'
              AND (p_from_date IS NULL OR p.`PurchaseDate` >= p_from_date)
              AND (p_to_date IS NULL OR p.`PurchaseDate` < p_to_date)
        ), 0.00) AS MiddlemanPurchaseAmount,

        -- Unified Sales KPIs from vp_sales (excluding Draft and Cancelled)
        COALESCE((
            SELECT COUNT(*) FROM `vp_sales` s
            WHERE s.`vendor_id` = p_vendor_id AND s.`order_status` NOT IN ('Draft', 'Cancelled')
              AND (p_from_date IS NULL OR s.`sale_date` >= DATE(p_from_date))
              AND (p_to_date IS NULL OR s.`sale_date` < DATE(p_to_date))
        ), 0) AS TotalOrders,
        COALESCE((
            SELECT SUM(si.`quantity`) FROM `vp_sale_items` si
            INNER JOIN `vp_sales` s ON s.`id` = si.`sale_id`
            WHERE s.`vendor_id` = p_vendor_id AND s.`order_status` NOT IN ('Draft', 'Cancelled')
              AND (p_from_date IS NULL OR s.`sale_date` >= DATE(p_from_date))
              AND (p_to_date IS NULL OR s.`sale_date` < DATE(p_to_date))
        ), 0.00) AS SalesVolume,
        COALESCE((
            SELECT SUM(s.`total_amount`) FROM `vp_sales` s
            WHERE s.`vendor_id` = p_vendor_id AND s.`order_status` NOT IN ('Draft', 'Cancelled')
              AND (p_from_date IS NULL OR s.`sale_date` >= DATE(p_from_date))
              AND (p_to_date IS NULL OR s.`sale_date` < DATE(p_to_date))
        ), 0.00) AS TotalSales,

        COALESCE((
            SELECT SUM(`ProcessingExpenses`) FROM `vendor_processing_batches`
            WHERE `VendorId` = p_vendor_id
              AND (p_from_date IS NULL OR `ProcessingDate` >= p_from_date)
              AND (p_to_date IS NULL OR `ProcessingDate` < p_to_date)
        ), 0.00) AS ProcessingExpenses,

        COALESCE((
            SELECT SUM(si.`quantity` * si.`cost_per_unit`)
            FROM `vp_sale_items` si
            INNER JOIN `vp_sales` s ON s.`id` = si.`sale_id`
            WHERE s.`vendor_id` = p_vendor_id AND s.`order_status` NOT IN ('Draft', 'Cancelled')
              AND (p_from_date IS NULL OR s.`sale_date` >= DATE(p_from_date))
              AND (p_to_date IS NULL OR s.`sale_date` < DATE(p_to_date))
        ), 0.00) AS RawMaterialCost;

    -- Result Set 2: Purchase Trend
    SELECT dates.`PeriodStart`,
           COALESCE(SUM(dates.`FarmerAmount`), 0.00) AS FarmerPurchaseAmount,
           COALESCE(SUM(dates.`FarmerQty`), 0.00) AS FarmerPurchaseQuantity,
           COALESCE(SUM(dates.`MiddlemanAmount`), 0.00) AS MiddlemanPurchaseAmount,
           COALESCE(SUM(dates.`MiddlemanQty`), 0.00) AS MiddlemanPurchaseQuantity
    FROM (
        SELECT DATE(p.`PurchaseDate`) AS PeriodStart, p.`TotalAmount` AS FarmerAmount, p.`Quantity` AS FarmerQty, 0.00 AS MiddlemanAmount, 0.00 AS MiddlemanQty
        FROM `vendor_farmer_purchases` p INNER JOIN `vendor_farmers` f ON p.`FarmerId` = f.`Id`
        WHERE f.`VendorId` = p_vendor_id AND LOWER(COALESCE(p.`PaymentStatus`, '')) <> 'draft'
          AND (p_from_date IS NULL OR p.`PurchaseDate` >= p_from_date) AND (p_to_date IS NULL OR p.`PurchaseDate` < p_to_date)
        UNION ALL
        SELECT DATE(p.`PurchaseDate`) AS PeriodStart, 0.00, 0.00, p.`TotalAmount`, p.`Quantity`
        FROM `vendor_middleman_purchases` p INNER JOIN `vendor_middlemen` m ON p.`MiddlemanId` = m.`Id`
        WHERE m.`VendorId` = p_vendor_id AND LOWER(COALESCE(p.`PaymentStatus`, '')) <> 'draft'
          AND (p_from_date IS NULL OR p.`PurchaseDate` >= p_from_date) AND (p_to_date IS NULL OR p.`PurchaseDate` < p_to_date)
    ) dates
    GROUP BY dates.`PeriodStart` ORDER BY dates.`PeriodStart` ASC;

    -- Result Set 3: Crop Inventory
    SELECT `CropName`, `Unit`, COALESCE(SUM(`AvailableQuantity`), 0.00) AS AvailableQuantity
    FROM `vendor_raw_material_stocks` WHERE `VendorId` = p_vendor_id
    GROUP BY `CropName`, `Unit` ORDER BY AvailableQuantity DESC;

    -- Result Set 4: Finished Products
    SELECT `ProductCode` AS ProductId, `ProductName`, `BrandName`, `AvailableQuantity`, `SoldQuantity`,
           `Unit`, `SellingPrice`, `MinThresholdQuantity`, (`AvailableQuantity` <= `MinThresholdQuantity`) AS IsLowStock
    FROM `vendor_finished_products` WHERE `VendorId` = p_vendor_id ORDER BY `ProductName` ASC;

    -- Result Set 5: Sales Trend from vp_sales
    SELECT s.`sale_date` AS PeriodStart, COALESCE(SUM(s.`total_amount`), 0.00) AS Revenue
    FROM `vp_sales` s
    WHERE s.`vendor_id` = p_vendor_id AND s.`order_status` NOT IN ('Draft', 'Cancelled')
      AND (p_from_date IS NULL OR s.`sale_date` >= DATE(p_from_date))
      AND (p_to_date IS NULL OR s.`sale_date` < DATE(p_to_date))
    GROUP BY s.`sale_date` ORDER BY PeriodStart ASC;

    -- Result Set 6: Top Products from vp_sale_items
    SELECT si.`product_name` AS ProductName, COALESCE(SUM(si.`line_total`), 0.00) AS Revenue
    FROM `vp_sale_items` si INNER JOIN `vp_sales` s ON s.`id` = si.`sale_id`
    WHERE s.`vendor_id` = p_vendor_id AND s.`order_status` NOT IN ('Draft', 'Cancelled')
      AND (p_from_date IS NULL OR s.`sale_date` >= DATE(p_from_date))
      AND (p_to_date IS NULL OR s.`sale_date` < DATE(p_to_date))
    GROUP BY si.`product_name` ORDER BY Revenue DESC;
END$$

DROP PROCEDURE IF EXISTS `sp_VendorDashboard_GetPendingOtpConfirmations`$$
CREATE PROCEDURE `sp_VendorDashboard_GetPendingOtpConfirmations`(
    IN p_vendor_id BIGINT,
    IN p_from_date DATETIME(6),
    IN p_to_date DATETIME(6)
)
BEGIN
    SELECT
        c.`id` AS Id,
        c.`party_category` AS PartnerType,
        c.`party_name` AS PartnerName,
        COALESCE(c.`party_code`, '') AS PartnerCode,
        c.`transaction_type` AS Purpose,
        CONCAT(c.`transaction_code`, ' - ', COALESCE(c.`product`, ''), ' (', c.`quantity`, ' ', COALESCE(c.`unit`, ''), ')') AS ActionDetails,
        c.`otp_status` AS Status,
        c.`created_at` AS CreatedAt,
        '' AS SandboxOtp
    FROM `vp_otp_confirmations` c
    LEFT JOIN `vp_sales` s ON s.`id` = c.`sale_id`
    WHERE c.`vendor_id` = p_vendor_id
      AND c.`otp_status` IN ('Sent', 'Pending')
      AND COALESCE(s.`order_status`, '') <> 'Cancelled'
      AND (p_from_date IS NULL OR c.`created_at` >= p_from_date)
      AND (p_to_date IS NULL OR c.`created_at` < p_to_date)
    ORDER BY c.`created_at` DESC;
END$$

-- ----------------------------------------------------------------------------
-- 22. Vendor Partner Customer Summary SPs (Aligned with vp_sales, no ID collision, no Draft/Cancelled)
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_VendorPartners_GetCustomers`$$
CREATE PROCEDURE `sp_VendorPartners_GetCustomers`(
    IN p_vendor_id BIGINT,
    IN p_search VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_district VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_state VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_status VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
)
BEGIN
    SELECT
        c.`Id`, c.`CustomerCode`, c.`CustomerName`, c.`BusinessName`, c.`CustomerType`,
        c.`MobileNumber`, c.`Email`, c.`Address`, c.`District`, c.`State`, c.`PinCode`,
        c.`Gstin`, c.`Pan`, c.`CreditLimit`, c.`OpeningBalance`,
        c.`BankAccountNumber`, c.`AccountHolderName`, c.`BankName`, c.`IfscCode`, c.`BranchName`,
        COALESCE((
            SELECT COUNT(*) FROM `vp_sales` s
             WHERE s.`vendor_id` = p_vendor_id AND s.`order_status` NOT IN ('Draft', 'Cancelled')
               AND s.`customer_code` = c.`CustomerCode`
        ), 0) AS TotalOrders,
        COALESCE((
            SELECT SUM(si.`quantity`) FROM `vp_sale_items` si
            INNER JOIN `vp_sales` s ON s.`id` = si.`sale_id`
             WHERE s.`vendor_id` = p_vendor_id AND s.`order_status` NOT IN ('Draft', 'Cancelled')
               AND s.`customer_code` = c.`CustomerCode`
        ), 0.00) AS TotalPurchaseQuantity,
        COALESCE((
            SELECT si.`unit` FROM `vp_sale_items` si
            INNER JOIN `vp_sales` s ON s.`id` = si.`sale_id`
             WHERE s.`vendor_id` = p_vendor_id AND s.`order_status` NOT IN ('Draft', 'Cancelled')
               AND s.`customer_code` = c.`CustomerCode`
             LIMIT 1
        ), 'Quintal') AS QuantityUnit,
        COALESCE((
            SELECT SUM(s.`total_amount`) FROM `vp_sales` s
             WHERE s.`vendor_id` = p_vendor_id AND s.`order_status` NOT IN ('Draft', 'Cancelled')
               AND s.`customer_code` = c.`CustomerCode`
        ), 0.00) AS TotalSalesAmount,
        COALESCE(c.`OpeningBalance`, 0.00) + COALESCE((
            SELECT SUM(GREATEST(0, s.`total_amount` - s.`amount_received`)) FROM `vp_sales` s
             WHERE s.`vendor_id` = p_vendor_id AND s.`order_status` NOT IN ('Draft', 'Cancelled')
               AND s.`customer_code` = c.`CustomerCode`
        ), 0.00) AS ReceivableAmount,
        c.`Status`,
        c.`CreatedAt`
    FROM `vendor_customers` c
    WHERE c.`VendorId` = p_vendor_id
      AND (p_district IS NULL OR p_district = '' OR LOWER(p_district) = 'all' OR LOWER(c.`District`) = LOWER(p_district))
      AND (p_state IS NULL OR p_state = '' OR LOWER(p_state) = 'all' OR LOWER(c.`State`) = LOWER(p_state))
      AND (p_status IS NULL OR p_status = '' OR LOWER(p_status) = 'all' OR LOWER(c.`Status`) = LOWER(p_status))
      AND (
          p_search IS NULL OR p_search = '' OR
          LOWER(c.`CustomerCode`) LIKE CONCAT('%', LOWER(p_search), '%') OR
          LOWER(c.`CustomerName`) LIKE CONCAT('%', LOWER(p_search), '%') OR
          LOWER(c.`BusinessName`) LIKE CONCAT('%', LOWER(p_search), '%') OR
          LOWER(c.`MobileNumber`) LIKE CONCAT('%', LOWER(p_search), '%') OR
          LOWER(c.`District`) LIKE CONCAT('%', LOWER(p_search), '%')
      )
    ORDER BY c.`CustomerCode`;
END$$

DROP PROCEDURE IF EXISTS `sp_VendorPartners_GetCustomerById`$$
CREATE PROCEDURE `sp_VendorPartners_GetCustomerById`(
    IN p_vendor_id BIGINT,
    IN p_customer_id_or_code VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
)
BEGIN
    DECLARE v_cust_id BIGINT DEFAULT NULL;
    DECLARE v_cust_code VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL;

    SELECT c.`Id`, c.`CustomerCode` INTO v_cust_id, v_cust_code
    FROM `vendor_customers` c
    WHERE c.`VendorId` = p_vendor_id
      AND (c.`CustomerCode` = p_customer_id_or_code OR CAST(c.`Id` AS CHAR) = p_customer_id_or_code)
    LIMIT 1;

    SELECT
        c.`Id`, c.`CustomerCode`, c.`CustomerName`, c.`BusinessName`, c.`CustomerType`,
        c.`MobileNumber`, c.`Email`, c.`Address`, c.`District`, c.`State`, c.`PinCode`,
        c.`Gstin`, c.`Pan`, c.`CreditLimit`, c.`OpeningBalance`,
        c.`BankAccountNumber`, c.`AccountHolderName`, c.`BankName`, c.`IfscCode`, c.`BranchName`,
        c.`Status`
    FROM `vendor_customers` c
    WHERE c.`Id` = v_cust_id;

    -- Result Set 2: Orders from vp_sales strictly matched by CustomerCode (excluding Draft & Cancelled)
    SELECT
        s.`id` AS `Id`,
        s.`order_code` AS `OrderCode`,
        COALESCE((
            SELECT GROUP_CONCAT(CONCAT(si.product_name, ' (', si.quantity, ' ', si.unit, ')') SEPARATOR ', ')
            FROM `vp_sale_items` si WHERE si.sale_id = s.id
        ), 'General Produce') AS `ProductName`,
        COALESCE((SELECT SUM(si.quantity) FROM `vp_sale_items` si WHERE si.sale_id = s.id), 0.00) AS `Quantity`,
        COALESCE((SELECT si.unit FROM `vp_sale_items` si WHERE si.sale_id = s.id LIMIT 1), 'Quintal') AS `Unit`,
        s.`total_amount` AS `TotalAmount`,
        GREATEST(0, s.`total_amount` - s.`amount_received`) AS `DueAmount`,
        s.`order_status` AS `OrderStatus`,
        s.`created_at` AS `OrderDate`
    FROM `vp_sales` s
    WHERE s.`vendor_id` = p_vendor_id
      AND s.`order_status` NOT IN ('Draft', 'Cancelled')
      AND s.`customer_code` = v_cust_code
    ORDER BY s.`created_at` DESC;
END$$

DROP PROCEDURE IF EXISTS `sp_VendorPartners_GetCustomersOverview`$$
CREATE PROCEDURE `sp_VendorPartners_GetCustomersOverview`(IN p_vendor_id BIGINT)
BEGIN
    SELECT
        COUNT(DISTINCT c.`Id`) AS TotalCustomers,
        COALESCE(SUM(CASE WHEN LOWER(c.`Status`) = 'active' THEN 1 ELSE 0 END), 0) AS ActiveCustomers,
        COALESCE(SUM(CASE WHEN LOWER(c.`Status`) <> 'active' THEN 1 ELSE 0 END), 0) AS InactiveCustomers,
        (SELECT COUNT(*) FROM `vp_sales` s WHERE s.`vendor_id` = p_vendor_id AND s.`order_status` NOT IN ('Draft', 'Cancelled')) AS TotalOrders,
        (SELECT COALESCE(SUM(s.`total_amount`), 0) FROM `vp_sales` s WHERE s.`vendor_id` = p_vendor_id AND s.`order_status` NOT IN ('Draft', 'Cancelled')) AS TotalSalesAmount,
        COALESCE(SUM(c.`OpeningBalance`), 0) + (SELECT COALESCE(SUM(GREATEST(0, s.`total_amount` - s.`amount_received`)), 0) FROM `vp_sales` s WHERE s.`vendor_id` = p_vendor_id AND s.`order_status` NOT IN ('Draft', 'Cancelled')) AS TotalReceivablesDue
    FROM `vendor_customers` c
    WHERE c.`VendorId` = p_vendor_id;
END$$

-- ----------------------------------------------------------------------------
-- 23. Partner Create SPs: Collision-free MAX(Id)+1 code generation
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_VendorPartners_CreateCustomer`$$
CREATE PROCEDURE `sp_VendorPartners_CreateCustomer`(
    IN p_vendor_id BIGINT,
    IN p_customer_name VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_business_name VARCHAR(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_customer_type VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_mobile_number VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_email VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_address VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_district VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_state VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_pin_code VARCHAR(10) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_gstin VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_credit_limit DECIMAL(14,2),
    IN p_pan VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL,
    IN p_opening_balance DECIMAL(14,2) DEFAULT 0.00,
    IN p_bank_account_number VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL,
    IN p_account_holder_name VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL,
    IN p_bank_name VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL,
    IN p_ifsc_code VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL,
    IN p_branch_name VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL
)
BEGIN
    DECLARE v_next_seq BIGINT DEFAULT 1;
    DECLARE v_code VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;

    SELECT COALESCE(MAX(`Id`), 0) + 1 INTO v_next_seq FROM `vendor_customers`;
    SET v_code = CONCAT('CUST-', LPAD(v_next_seq, 4, '0'));

    INSERT INTO `vendor_customers` (
        `VendorId`, `CustomerCode`, `CustomerName`, `BusinessName`, `CustomerType`,
        `MobileNumber`, `Email`, `Address`, `District`, `State`, `PinCode`,
        `Gstin`, `Pan`, `CreditLimit`, `OpeningBalance`,
        `BankAccountNumber`, `AccountHolderName`, `BankName`, `IfscCode`, `BranchName`,
        `Status`, `CreatedAt`, `UpdatedAt`
    ) VALUES (
        p_vendor_id, v_code, p_customer_name, p_business_name, p_customer_type,
        p_mobile_number, p_email, p_address, p_district, p_state, p_pin_code,
        p_gstin, p_pan, COALESCE(p_credit_limit, 0), COALESCE(p_opening_balance, 0),
        p_bank_account_number, p_account_holder_name, p_bank_name, p_ifsc_code, p_branch_name,
        'Active', UTC_TIMESTAMP(6), UTC_TIMESTAMP(6)
    );

    CALL `sp_VendorPartners_GetCustomerById`(p_vendor_id, v_code);
END$$

-- ----------------------------------------------------------------------------
-- 24. Vendor Profile & Bank Stored Procedures (Fixes UX_vendor_profiles_gstin NULL handling)
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_VendorProfile_GetOrCreateByUserId`$$
CREATE PROCEDURE `sp_VendorProfile_GetOrCreateByUserId`(
    IN p_user_id BIGINT
)
BEGIN
    DECLARE v_user_id BIGINT DEFAULT NULL;
    DECLARE v_full_name VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_mobile VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_email VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_is_active TINYINT(1);
    DECLARE v_created_at DATETIME(6);
    DECLARE v_vendor_id BIGINT DEFAULT NULL;
    DECLARE v_vendor_code VARCHAR(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_profile_id BIGINT DEFAULT NULL;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; RESIGNAL; END;

    START TRANSACTION;

    SELECT `Id`, `FullName`, LEFT(`Mobile`, 10), COALESCE(`Email`, ''), `IsActive`, `CreatedAt`
      INTO v_user_id, v_full_name, v_mobile, v_email, v_is_active, v_created_at
      FROM `Users`
     WHERE `Id` = p_user_id AND LOWER(`Role`) = 'vendor'
     LIMIT 1;

    IF v_user_id IS NOT NULL THEN
        SELECT `Id`, `VendorCode`
          INTO v_vendor_id, v_vendor_code
          FROM `Vendors`
         WHERE `UserId` = p_user_id
         LIMIT 1;

        IF v_vendor_id IS NULL THEN
            SET v_vendor_code = CONCAT('VEN-', YEAR(v_created_at), '-', LPAD(v_user_id, 4, '0'));
            INSERT INTO `Vendors` (`UserId`, `VendorCode`, `CreatedAt`, `UpdatedAt`)
            VALUES (v_user_id, v_vendor_code, v_created_at, UTC_TIMESTAMP(6));
            SET v_vendor_id = LAST_INSERT_ID();
        END IF;

        -- Normalize any legacy empty-string GSTIN to NULL before inserting so UX_vendor_profiles_gstin never collides on ''
        UPDATE `vendor_profiles` SET `gstin` = NULL WHERE `gstin` = '';

        SELECT `id`
          INTO v_profile_id
          FROM `vendor_profiles`
         WHERE `vendor_id` = v_vendor_id OR `vendor_code` COLLATE utf8mb4_unicode_ci = v_vendor_code
         LIMIT 1;

        IF v_profile_id IS NULL THEN
            INSERT INTO `vendor_profiles` (
                `vendor_id`, `vendor_code`, `business_name`, `owner_name`, `mobile`, `email`,
                `gstin`, `business_reg_number`, `ApmcLicenseNumber`, `business_type`, `business_address`,
                `district`, `state`, `pin_code`, `is_active`, `is_verified`,
                `otp_security_enabled`, `gst_billing_enabled`, `created_at`, `updated_at`
            ) VALUES (
                v_vendor_id, v_vendor_code, v_full_name, v_full_name, v_mobile, v_email,
                NULL, '', NULL, '', '',
                '', '', '', v_is_active, 0,
                1, 0, UTC_TIMESTAMP(6), UTC_TIMESTAMP(6)
            );
            SET v_profile_id = LAST_INSERT_ID();
        ELSE
            UPDATE `vendor_profiles`
               SET `vendor_id` = COALESCE(`vendor_id`, v_vendor_id),
                   `mobile` = v_mobile,
                   `owner_name` = v_full_name,
                   `email` = v_email,
                   `updated_at` = UTC_TIMESTAMP(6)
             WHERE `id` = v_profile_id
               AND (`vendor_id` IS NULL
                 OR `mobile` COLLATE utf8mb4_unicode_ci <> v_mobile
                 OR `owner_name` COLLATE utf8mb4_unicode_ci <> v_full_name
                 OR `email` COLLATE utf8mb4_unicode_ci <> v_email);
        END IF;
    END IF;

    COMMIT;

    IF v_profile_id IS NOT NULL THEN
        SELECT
            vp.`id` AS Id,
            vp.`vendor_id` AS VendorId,
            vp.`vendor_code` AS VendorCode,
            vp.`business_name` AS BusinessName,
            vp.`owner_name` AS OwnerName,
            vp.`mobile` AS Mobile,
            vp.`email` AS Email,
            vp.`gstin` AS Gstin,
            vp.`business_reg_number` AS BusinessRegNumber,
            vp.`ApmcLicenseNumber` AS ApmcLicenseNumber,
            vp.`business_type` AS BusinessType,
            vp.`business_address` AS BusinessAddress,
            vp.`district` AS District,
            vp.`state` AS State,
            vp.`pin_code` AS PinCode,
            vp.`is_active` AS IsActive,
            vp.`is_verified` AS IsVerified,
            vp.`otp_security_enabled` AS OtpSecurityEnabled,
            vp.`gst_billing_enabled` AS GstBillingEnabled,
            vp.`compliance_updated_at` AS ComplianceUpdatedAt,
            vp.`created_at` AS CreatedAt,
            vp.`updated_at` AS UpdatedAt,
            v.`UserId` AS VendorUserId
        FROM `vendor_profiles` vp
        LEFT JOIN `Vendors` v ON v.`Id` = vp.`vendor_id`
        WHERE vp.`id` = v_profile_id
        LIMIT 1;
    END IF;
END$$

DROP PROCEDURE IF EXISTS `sp_VendorProfile_GetAll`$$
CREATE PROCEDURE `sp_VendorProfile_GetAll`()
BEGIN
    SELECT
        vp.`id` AS Id,
        vp.`vendor_id` AS VendorId,
        vp.`vendor_code` AS VendorCode,
        vp.`business_name` AS BusinessName,
        vp.`owner_name` AS OwnerName,
        vp.`mobile` AS Mobile,
        vp.`email` AS Email,
        vp.`gstin` AS Gstin,
        vp.`business_reg_number` AS BusinessRegNumber,
        vp.`ApmcLicenseNumber` AS ApmcLicenseNumber,
        vp.`business_type` AS BusinessType,
        vp.`business_address` AS BusinessAddress,
        vp.`district` AS District,
        vp.`state` AS State,
        vp.`pin_code` AS PinCode,
        vp.`is_active` AS IsActive,
        vp.`is_verified` AS IsVerified,
        vp.`otp_security_enabled` AS OtpSecurityEnabled,
        vp.`gst_billing_enabled` AS GstBillingEnabled,
        vp.`compliance_updated_at` AS ComplianceUpdatedAt,
        vp.`created_at` AS CreatedAt,
        vp.`updated_at` AS UpdatedAt,
        v.`UserId` AS VendorUserId
    FROM `vendor_profiles` vp
    LEFT JOIN `Vendors` v ON v.`Id` = vp.`vendor_id`
    ORDER BY vp.`id`;
END$$

DROP PROCEDURE IF EXISTS `sp_VendorProfile_GetById`$$
CREATE PROCEDURE `sp_VendorProfile_GetById`(
    IN p_id BIGINT
)
BEGIN
    SELECT
        vp.`id` AS Id,
        vp.`vendor_id` AS VendorId,
        vp.`vendor_code` AS VendorCode,
        vp.`business_name` AS BusinessName,
        vp.`owner_name` AS OwnerName,
        vp.`mobile` AS Mobile,
        vp.`email` AS Email,
        vp.`gstin` AS Gstin,
        vp.`business_reg_number` AS BusinessRegNumber,
        vp.`ApmcLicenseNumber` AS ApmcLicenseNumber,
        vp.`business_type` AS BusinessType,
        vp.`business_address` AS BusinessAddress,
        vp.`district` AS District,
        vp.`state` AS State,
        vp.`pin_code` AS PinCode,
        vp.`is_active` AS IsActive,
        vp.`is_verified` AS IsVerified,
        vp.`otp_security_enabled` AS OtpSecurityEnabled,
        vp.`gst_billing_enabled` AS GstBillingEnabled,
        vp.`compliance_updated_at` AS ComplianceUpdatedAt,
        vp.`created_at` AS CreatedAt,
        vp.`updated_at` AS UpdatedAt,
        v.`UserId` AS VendorUserId
    FROM `vendor_profiles` vp
    LEFT JOIN `Vendors` v ON v.`Id` = vp.`vendor_id`
    WHERE vp.`id` = p_id
    LIMIT 1;
END$$

DROP PROCEDURE IF EXISTS `sp_VendorProfile_Update`$$
CREATE PROCEDURE `sp_VendorProfile_Update`(
    IN p_id BIGINT,
    IN p_owner_name VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_email VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_business_name VARCHAR(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_gstin VARCHAR(15) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_business_reg_number VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_apmc_license_number VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_business_type VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_business_address VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_district VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_state VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_pin_code VARCHAR(10) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
)
BEGIN
    DECLARE v_exists BIGINT DEFAULT NULL;
    DECLARE v_vendor_id BIGINT DEFAULT NULL;
    DECLARE v_user_id BIGINT DEFAULT NULL;
    DECLARE v_clean_gstin VARCHAR(15) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_clean_email VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_clean_owner VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; RESIGNAL; END;

    START TRANSACTION;

    SELECT vp.`id`, vp.`vendor_id`, v.`UserId`
      INTO v_exists, v_vendor_id, v_user_id
      FROM `vendor_profiles` vp
      LEFT JOIN `Vendors` v ON v.`Id` = vp.`vendor_id`
     WHERE vp.`id` = p_id
     LIMIT 1
     FOR UPDATE;

    IF v_exists IS NOT NULL THEN
        SET v_clean_gstin = NULLIF(UPPER(TRIM(COALESCE(p_gstin, ''))), '');
        SET v_clean_email = NULLIF(TRIM(COALESCE(p_email, '')), '');
        SET v_clean_owner = NULLIF(TRIM(COALESCE(p_owner_name, '')), '');

        IF v_clean_gstin IS NOT NULL AND EXISTS (
            SELECT 1 FROM `vendor_profiles` WHERE `id` <> p_id AND `gstin` COLLATE utf8mb4_unicode_ci = v_clean_gstin
        ) THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '409|This GSTIN is already registered to another vendor.';
        END IF;

        IF v_user_id IS NOT NULL THEN
            IF v_clean_email IS NOT NULL AND EXISTS (
                SELECT 1 FROM `Users` WHERE `Id` <> v_user_id AND LOWER(`Email`) COLLATE utf8mb4_unicode_ci = LOWER(v_clean_email)
            ) THEN
                SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '409|This email address is already registered to another account.';
            END IF;

            UPDATE `Users`
               SET `Email` = COALESCE(v_clean_email, `Email`),
                   `FullName` = COALESCE(v_clean_owner, `FullName`),
                   `UpdatedAt` = UTC_TIMESTAMP(6)
             WHERE `Id` = v_user_id
               AND ((v_clean_email IS NOT NULL AND COALESCE(`Email`, '') COLLATE utf8mb4_unicode_ci <> v_clean_email)
                 OR (v_clean_owner IS NOT NULL AND `FullName` COLLATE utf8mb4_unicode_ci <> v_clean_owner));
        END IF;

        UPDATE `vendor_profiles`
           SET `owner_name` = COALESCE(v_clean_owner, `owner_name`),
               `email` = COALESCE(v_clean_email, `email`),
               `business_name` = TRIM(COALESCE(p_business_name, '')),
               `gstin` = v_clean_gstin,
               `business_reg_number` = TRIM(COALESCE(p_business_reg_number, '')),
               `ApmcLicenseNumber` = NULLIF(TRIM(COALESCE(p_apmc_license_number, '')), ''),
               `business_type` = TRIM(COALESCE(p_business_type, '')),
               `business_address` = TRIM(COALESCE(p_business_address, '')),
               `district` = TRIM(COALESCE(p_district, '')),
               `state` = TRIM(COALESCE(p_state, '')),
               `pin_code` = LEFT(TRIM(COALESCE(p_pin_code, '')), 6),
               `gst_billing_enabled` = CASE WHEN v_clean_gstin IS NOT NULL THEN 1 ELSE 0 END,
               `compliance_updated_at` = UTC_TIMESTAMP(6),
               `updated_at` = UTC_TIMESTAMP(6)
         WHERE `id` = p_id;
    END IF;

    COMMIT;

    IF v_exists IS NOT NULL THEN
        CALL `sp_VendorProfile_GetById`(p_id);
    END IF;
END$$

DROP PROCEDURE IF EXISTS `sp_VendorProfile_GetAllPrimaryBanks`$$
CREATE PROCEDURE `sp_VendorProfile_GetAllPrimaryBanks`()
BEGIN
    SELECT
        `id` AS Id,
        `vendor_profile_id` AS VendorProfileId,
        `account_holder_name` AS AccountHolderName,
        `bank_name` AS BankName,
        `branch_name` AS BranchName,
        `account_number` AS AccountNumber,
        `ifsc_code` AS IfscCode,
        `is_primary` AS IsPrimary,
        `created_at` AS CreatedAt,
        `updated_at` AS UpdatedAt
    FROM `vendor_bank_accounts`
    WHERE `is_primary` = 1
    ORDER BY `id`;
END$$

DROP PROCEDURE IF EXISTS `sp_VendorProfile_GetPrimaryBank`$$
CREATE PROCEDURE `sp_VendorProfile_GetPrimaryBank`(
    IN p_vendor_profile_id BIGINT
)
BEGIN
    SELECT
        `id` AS Id,
        `vendor_profile_id` AS VendorProfileId,
        `account_holder_name` AS AccountHolderName,
        `bank_name` AS BankName,
        `branch_name` AS BranchName,
        `account_number` AS AccountNumber,
        `ifsc_code` AS IfscCode,
        `is_primary` AS IsPrimary,
        `created_at` AS CreatedAt,
        `updated_at` AS UpdatedAt
    FROM `vendor_bank_accounts`
    WHERE `vendor_profile_id` = p_vendor_profile_id AND `is_primary` = 1
    ORDER BY `id`
    LIMIT 1;
END$$

DROP PROCEDURE IF EXISTS `sp_VendorProfile_UpsertBank`$$
CREATE PROCEDURE `sp_VendorProfile_UpsertBank`(
    IN p_vendor_profile_id BIGINT,
    IN p_account_holder_name VARCHAR(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_bank_name VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_branch_name VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_account_number VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_ifsc_code VARCHAR(11) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
)
BEGIN
    DECLARE v_bank_id BIGINT DEFAULT NULL;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; RESIGNAL; END;

    START TRANSACTION;

    SELECT `id` INTO v_bank_id
      FROM `vendor_bank_accounts`
     WHERE `vendor_profile_id` = p_vendor_profile_id AND `is_primary` = 1
     ORDER BY `id`
     LIMIT 1
     FOR UPDATE;

    IF v_bank_id IS NULL THEN
        INSERT INTO `vendor_bank_accounts` (
            `vendor_profile_id`, `account_holder_name`, `bank_name`, `branch_name`,
            `account_number`, `ifsc_code`, `is_primary`, `created_at`, `updated_at`
        ) VALUES (
            p_vendor_profile_id, TRIM(p_account_holder_name), TRIM(p_bank_name), TRIM(p_branch_name),
            TRIM(p_account_number), UPPER(TRIM(p_ifsc_code)), 1, UTC_TIMESTAMP(6), UTC_TIMESTAMP(6)
        );
    ELSE
        UPDATE `vendor_bank_accounts`
           SET `account_holder_name` = TRIM(p_account_holder_name),
               `bank_name` = TRIM(p_bank_name),
               `branch_name` = TRIM(p_branch_name),
               `account_number` = TRIM(p_account_number),
               `ifsc_code` = UPPER(TRIM(p_ifsc_code)),
               `updated_at` = UTC_TIMESTAMP(6)
         WHERE `id` = v_bank_id;
    END IF;

    COMMIT;
    SELECT 1 AS Success;
END$$

DROP PROCEDURE IF EXISTS `sp_VendorProfile_IsMobileInUse`$$
CREATE PROCEDURE `sp_VendorProfile_IsMobileInUse`(
    IN p_user_id BIGINT,
    IN p_mobile VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
)
BEGIN
    DECLARE v_vendor_id BIGINT DEFAULT 0;

    SELECT COALESCE(`Id`, 0) INTO v_vendor_id
      FROM `Vendors`
     WHERE `UserId` = p_user_id
     LIMIT 1;

    SELECT CASE
        WHEN EXISTS (SELECT 1 FROM `Users` WHERE `Mobile` COLLATE utf8mb4_unicode_ci = p_mobile AND `Id` <> p_user_id)
          OR EXISTS (SELECT 1 FROM `vendor_profiles` WHERE `mobile` COLLATE utf8mb4_unicode_ci = p_mobile AND COALESCE(`vendor_id`, 0) <> v_vendor_id)
        THEN 1
        ELSE 0
    END AS IsInUse;
END$$

DROP PROCEDURE IF EXISTS `sp_VendorProfile_HasRecentMobileOtp`$$
CREATE PROCEDURE `sp_VendorProfile_HasRecentMobileOtp`(
    IN p_purpose VARCHAR(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
    IN p_since_utc DATETIME(6)
)
BEGIN
    SELECT CASE
        WHEN EXISTS (SELECT 1 FROM `otp_verifications` WHERE `purpose` COLLATE utf8mb4_unicode_ci = p_purpose AND `created_at` >= p_since_utc)
        THEN 1
        ELSE 0
    END AS HasRecent;
END$$

DROP PROCEDURE IF EXISTS `sp_VendorProfile_UpdateMobileWithHistory`$$
CREATE PROCEDURE `sp_VendorProfile_UpdateMobileWithHistory`(
    IN p_user_id BIGINT,
    IN p_new_mobile VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci
)
BEGIN
    DECLARE v_old_mobile VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL;
    DECLARE v_vendor_id BIGINT DEFAULT NULL;
    DECLARE v_profile_id BIGINT DEFAULT NULL;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; RESIGNAL; END;

    START TRANSACTION;

    SELECT `Mobile` INTO v_old_mobile
      FROM `Users`
     WHERE `Id` = p_user_id AND LOWER(`Role`) = 'vendor'
     LIMIT 1
     FOR UPDATE;

    SELECT `Id` INTO v_vendor_id
      FROM `Vendors`
     WHERE `UserId` = p_user_id
     LIMIT 1;

    IF v_vendor_id IS NOT NULL THEN
        SELECT `id` INTO v_profile_id
          FROM `vendor_profiles`
         WHERE `vendor_id` = v_vendor_id
         LIMIT 1
         FOR UPDATE;
    END IF;

    IF v_old_mobile IS NULL OR v_vendor_id IS NULL OR v_profile_id IS NULL OR v_old_mobile = p_new_mobile THEN
        ROLLBACK;
        SELECT 0 AS Updated;
    ELSE
        INSERT INTO `UserMobileHistories` (`UserId`, `OldMobile`, `NewMobile`, `OldMobileStatus`, `NewMobileStatus`, `ChangedAt`)
        VALUES (p_user_id, LEFT(v_old_mobile, 10), LEFT(p_new_mobile, 10), 'Inactive', 'Active', UTC_TIMESTAMP(6));

        UPDATE `Users`
           SET `Mobile` = LEFT(p_new_mobile, 10), `UpdatedAt` = UTC_TIMESTAMP(6)
         WHERE `Id` = p_user_id;

        UPDATE `vendor_profiles`
           SET `mobile` = LEFT(p_new_mobile, 10), `updated_at` = UTC_TIMESTAMP(6)
         WHERE `id` = v_profile_id;

        COMMIT;
        SELECT 1 AS Updated;
    END IF;
END$$

DELIMITER ;

-- One-time normalization of legacy empty-string GSTIN so UX_vendor_profiles_gstin allows multiple non-GST vendors
UPDATE `vendor_profiles` SET `gstin` = NULL WHERE `gstin` = '';
