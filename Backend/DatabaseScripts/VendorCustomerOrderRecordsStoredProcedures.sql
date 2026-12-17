-- ============================================================================
-- Vendor-side records of customer checkout orders, and stock-safe cancellation.
-- Uses existing tables only. Customer checkout lines are the vp_sale_items rows
-- with processing_batch_ref = 'CUSTOMER-ORDER' (finished_batch_id holds a
-- vendor_finished_products.Id).
-- Run after VendorOrderManagementStoredProcedures.sql, VendorPortalCoreStoredProcedures.sql
-- and VendorPortalAuditFixesStoredProcedures.sql: the last two also define
-- sp_vp_order_cancel and would bring back the old version.
-- ============================================================================

-- ----------------------------------------------------------------------------
-- 1. sp_vp_customer_order_sync
--    Stores the vendor records a customer order is missing, from its own data:
--    'New' and 'Confirmed' timeline notifications and the receivable ledger entry
--    once the OTP is confirmed. Safe to run repeatedly.
--    p_sale NULL = every customer order. p_mark_read = 1 for historical rows.
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_vp_customer_order_sync`;
DELIMITER $$
CREATE PROCEDURE `sp_vp_customer_order_sync`(IN p_sale BIGINT, IN p_mark_read TINYINT)
BEGIN
  INSERT INTO vp_notifications (vendor_id, title, description, category, priority, reference_code, module_link, is_read, created_at)
  SELECT s.vendor_id, CONCAT('New Customer Order Received - ', s.order_code),
         CONCAT(s.customer_name, ' placed order ', s.order_code, ' of Rs. ', FORMAT(s.total_amount, 2), '.'),
         'Customer Order Received', 'High', s.order_code, '/vendor/orders', p_mark_read, s.created_at
    FROM vp_sales s
   WHERE (p_sale IS NULL OR s.id = p_sale) AND s.order_status <> 'Draft'
     AND EXISTS (SELECT 1 FROM vp_sale_items i WHERE i.sale_id = s.id AND i.processing_batch_ref = 'CUSTOMER-ORDER')
     AND NOT EXISTS (SELECT 1 FROM vp_notifications n WHERE n.vendor_id = s.vendor_id
                       AND n.reference_code = s.order_code AND n.category = 'Customer Order Received');

  INSERT INTO vp_notifications (vendor_id, title, description, category, priority, reference_code, module_link, is_read, created_at)
  SELECT s.vendor_id, CONCAT('Order Confirmed - ', s.order_code),
         CONCAT(s.customer_name, ' verified OTP for ', s.order_code, '.'),
         'Sale Confirmed', 'High', s.order_code, '/vendor/orders', p_mark_read, c.confirmed_at
    FROM vp_sales s
    JOIN (SELECT sale_id, MIN(confirmed_at) AS confirmed_at FROM vp_otp_confirmations
           WHERE confirmed_at IS NOT NULL GROUP BY sale_id) c ON c.sale_id = s.id
   WHERE (p_sale IS NULL OR s.id = p_sale) AND s.order_status <> 'Draft'
     AND EXISTS (SELECT 1 FROM vp_sale_items i WHERE i.sale_id = s.id AND i.processing_batch_ref = 'CUSTOMER-ORDER')
     AND NOT EXISTS (SELECT 1 FROM vp_notifications n WHERE n.vendor_id = s.vendor_id
                       AND n.reference_code = s.order_code AND n.category = 'Sale Confirmed');

  INSERT INTO vp_ledger_entries
    (vendor_id, transaction_code, entry_date, description, party_name, party_code, party_category, ledger_category,
     debit, credit, expected_payment_date, status, settled_amount, sale_id)
  SELECT s.vendor_id, s.sale_code, c.confirmed_at,
         LEFT(CONCAT('Customer order ', s.order_code, ' confirmed by ', s.customer_name), 500),
         s.customer_name, s.customer_code, 'Customer', 'Sale',
         s.total_amount, 0, s.expected_payment_date,
         CASE WHEN s.amount_received <= 0 THEN 'Unpaid'
              WHEN s.amount_received >= s.total_amount THEN 'Paid'
              ELSE 'Partial' END,
         LEAST(s.amount_received, s.total_amount), s.id
    FROM vp_sales s
    JOIN (SELECT sale_id, MIN(confirmed_at) AS confirmed_at FROM vp_otp_confirmations
           WHERE confirmed_at IS NOT NULL GROUP BY sale_id) c ON c.sale_id = s.id
   WHERE (p_sale IS NULL OR s.id = p_sale) AND s.order_status NOT IN ('Draft', 'Cancelled')
     AND EXISTS (SELECT 1 FROM vp_sale_items i WHERE i.sale_id = s.id AND i.processing_batch_ref = 'CUSTOMER-ORDER')
     AND NOT EXISTS (SELECT 1 FROM vp_ledger_entries l WHERE l.sale_id = s.id AND l.ledger_category = 'Sale');

  UPDATE vp_ledger_entries SET voucher_code = CONCAT('VCH-', LPAD(id, 4, '0'))
   WHERE voucher_code IS NULL AND ledger_category = 'Sale' AND (p_sale IS NULL OR sale_id = p_sale)
     AND sale_id IN (SELECT i.sale_id FROM vp_sale_items i WHERE i.processing_batch_ref = 'CUSTOMER-ORDER');
END$$
DELIMITER ;

-- ----------------------------------------------------------------------------
-- 2. sp_vp_customer_order_placed  (called inside the checkout transaction, after
--    the product stock has been reduced): stock movement log + vendor records.
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_vp_customer_order_placed`;
DELIMITER $$
CREATE PROCEDURE `sp_vp_customer_order_placed`(IN p_sale BIGINT)
BEGIN
  INSERT INTO vendor_finished_product_movements
    (FinishedProductId, MovementCode, MovementType, ReferenceId, QuantityChange, Unit, BalanceAfter, MovementDate, Remarks, CreatedAt)
  SELECT p.Id, CONCAT('TMP-FMOV-', i.id), 'Sales Dispatch', s.order_code, -i.quantity, i.unit,
         p.AvailableQuantity, UTC_TIMESTAMP(6),
         LEFT(CONCAT('Sold via ', s.order_code, ' to ', s.customer_name), 500), UTC_TIMESTAMP(6)
    FROM vp_sales s
    JOIN vp_sale_items i ON i.sale_id = s.id AND i.processing_batch_ref = 'CUSTOMER-ORDER'
    JOIN vendor_finished_products p ON p.Id = i.finished_batch_id AND p.VendorId = s.vendor_id
   WHERE s.id = p_sale
     AND NOT EXISTS (SELECT 1 FROM vendor_finished_product_movements m
                      WHERE m.FinishedProductId = p.Id AND m.ReferenceId = s.order_code AND m.QuantityChange < 0);

  UPDATE vendor_finished_product_movements m
    JOIN vp_sales s ON s.order_code = m.ReferenceId
     SET m.MovementCode = CONCAT('FMOV-', LPAD(m.Id, 4, '0'))
   WHERE s.id = p_sale AND m.MovementCode LIKE 'TMP-FMOV-%';

  CALL sp_vp_customer_order_sync(p_sale, 0);
END$$
DELIMITER ;

-- ----------------------------------------------------------------------------
-- 3. sp_vp_customer_order_reject  (customer declines the OTP): cancels the order
--    through sp_vp_order_reject, so stock is returned and records are stored.
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_vp_customer_order_reject`;
DELIMITER $$
CREATE PROCEDURE `sp_vp_customer_order_reject`(
  IN p_customer BIGINT,
  IN p_sale BIGINT,
  IN p_reason VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci)
BEGIN
  DECLARE v_vendor BIGINT DEFAULT NULL;
  DECLARE v_status VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL;
  DECLARE v_order_code VARCHAR(40) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
  DECLARE v_cust VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;

  SELECT vendor_id, order_status, order_code, customer_name INTO v_vendor, v_status, v_order_code, v_cust
    FROM vp_sales
   WHERE id = p_sale AND (customer_user_id = p_customer OR customer_code = CONCAT('CUST-2026-', LPAD(p_customer, 4, '0')));

  IF v_vendor IS NULL THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '404|Order not found.';
  END IF;

  -- An order that is already cancelled keeps its reason and gets no second stock return.
  IF v_status <> 'Cancelled' THEN
    CALL sp_vp_order_reject(v_vendor, p_sale, p_reason);
    UPDATE vp_notifications
       SET description = LEFT(CONCAT(v_cust, ' declined order ', v_order_code, ': ', TRIM(p_reason)), 500)
     WHERE vendor_id = v_vendor AND reference_code = v_order_code AND title = CONCAT('Order Cancelled - ', v_order_code);
  END IF;

  UPDATE vp_otp_confirmations SET otp_status = 'Rejected', updated_at = UTC_TIMESTAMP(6)
   WHERE sale_id = p_sale AND otp_status <> 'Verified';
  UPDATE vp_sales SET otp_status = 'Rejected' WHERE id = p_sale AND otp_status <> 'Verified';
END$$
DELIMITER ;

-- ----------------------------------------------------------------------------
-- 4. sp_vp_order_cancel  (replaces the earlier version)
--    Change: customer checkout lines return stock to their own finished product
--    only, never to a finished batch that happens to share the same id.
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_vp_order_cancel`;
DELIMITER $$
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

  -- Restore vp_finished_product_batches (vendor-created sale lines only)
  UPDATE vp_finished_product_batches b
    JOIN (SELECT finished_batch_id, SUM(quantity) AS qty FROM vp_sale_items
           WHERE sale_id = p_id AND COALESCE(processing_batch_ref, '') <> 'CUSTOMER-ORDER'
           GROUP BY finished_batch_id) i ON i.finished_batch_id = b.id
     SET b.quantity_available = b.quantity_available + i.qty, b.updated_at = UTC_TIMESTAMP(6)
   WHERE b.vendor_id = p_vendor;

  -- Restore vendor_finished_products & log restoration movement
  BEGIN
    DECLARE v_done INT DEFAULT 0;
    DECLARE v_item_ref BIGINT;
    DECLARE v_source VARCHAR(40) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_pname VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_pqty DECIMAL(18,3);
    DECLARE v_punit VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    DECLARE v_fp_id BIGINT DEFAULT NULL;
    DECLARE v_fp_avail DECIMAL(18,3) DEFAULT 0;
    DECLARE v_fmov_id BIGINT;
    DECLARE cur CURSOR FOR
      SELECT finished_batch_id, COALESCE(processing_batch_ref, ''), product_name, quantity, unit
        FROM vp_sale_items WHERE sale_id = p_id ORDER BY id;
    DECLARE CONTINUE HANDLER FOR NOT FOUND SET v_done = 1;
    OPEN cur;
    restore_loop: LOOP
      FETCH cur INTO v_item_ref, v_source, v_pname, v_pqty, v_punit;
      IF v_done = 1 THEN LEAVE restore_loop; END IF;
      SET v_fp_id = NULL;
      IF v_source = 'CUSTOMER-ORDER' THEN
        SELECT Id, AvailableQuantity INTO v_fp_id, v_fp_avail
          FROM vendor_finished_products WHERE VendorId = p_vendor AND Id = v_item_ref LIMIT 1 FOR UPDATE;
      ELSE
        SELECT Id, AvailableQuantity INTO v_fp_id, v_fp_avail
          FROM vendor_finished_products
         WHERE VendorId = p_vendor AND LOWER(TRIM(ProductName)) = LOWER(TRIM(v_pname)) LIMIT 1 FOR UPDATE;
      END IF;
      -- A lookup with no match also raises NOT FOUND; it must not end the loop.
      SET v_done = 0;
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
   WHERE vendor_id = p_vendor AND sale_id = p_id AND otp_status IN ('Sent', 'Pending');
  UPDATE vp_sales SET otp_status = IF(otp_status IN ('Sent', 'Pending'), 'Failed', otp_status), order_status = 'Cancelled',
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
DELIMITER ;
