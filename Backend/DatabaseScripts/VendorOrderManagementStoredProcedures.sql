-- ============================================================================
-- Vendor Order Management: Accept, Reject and Order History
-- Uses the existing vp_sales / vp_sale_items tables. No table or column changes.
--   Pending  = order_status 'New' (customer OTP not yet verified) or 'Confirmed'
--   Accepted = 'Confirmed' -> 'Processing'
--   Rejected = 'New' / 'Confirmed' -> 'Cancelled' (reason in cancel_reason)
-- Accept / reject time: vp_sales.updated_at and the 'Order Update' notification
-- read by sp_vp_order_timeline.
-- Requires: sp_vp_sale_get (VendorSalesOrdersStoredProcedures.sql).
-- ============================================================================

-- ----------------------------------------------------------------------------
-- 1. sp_vp_order_accept
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_vp_order_accept`;
DELIMITER $$
CREATE PROCEDURE `sp_vp_order_accept`(IN p_vendor BIGINT, IN p_id BIGINT)
BEGIN
  DECLARE v_cur VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL;
  DECLARE v_order_code VARCHAR(40) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
  DECLARE v_cust VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
  DECLARE v_msg VARCHAR(255) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
  DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; RESIGNAL; END;

  START TRANSACTION;
  -- Row lock: a concurrent accept / reject waits here and then sees the new status.
  SELECT order_status, order_code, customer_name INTO v_cur, v_order_code, v_cust
    FROM vp_sales WHERE id = p_id AND vendor_id = p_vendor AND order_status <> 'Draft' FOR UPDATE;

  IF v_cur IS NULL THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '404|Order not found.';
  END IF;
  IF v_cur = 'New' THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '409|Customer OTP confirmation is pending; the order can be accepted after the OTP is verified.';
  END IF;
  IF v_cur <> 'Confirmed' THEN
    SET v_msg = CONCAT('409|Only pending orders can be accepted. This order is ', v_cur, '.');
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = v_msg;
  END IF;

  UPDATE vp_sales SET order_status = 'Processing', updated_at = UTC_TIMESTAMP(6) WHERE id = p_id;

  UPDATE vendor_customer_orders o
  INNER JOIN vendor_customers c ON c.Id = o.CustomerId
     SET o.OrderStatus = 'Processing'
   WHERE c.VendorId = p_vendor AND o.OrderCode = v_order_code;

  INSERT INTO vp_notifications (vendor_id, title, description, category, priority, reference_code, module_link)
  VALUES (p_vendor, CONCAT('Order Processing - ', v_order_code),
          CONCAT('Order ', v_order_code, ' for ', v_cust, ' was accepted by the vendor.'),
          'Order Update', 'Low', v_order_code, '/vendor/orders');
  COMMIT;
  CALL sp_vp_sale_get(p_vendor, p_id, 'orders');
END$$
DELIMITER ;

-- ----------------------------------------------------------------------------
-- 2. sp_vp_order_reject
--    Customer checkout lines (processing_batch_ref = 'CUSTOMER-ORDER') hold a
--    vendor_finished_products.Id in finished_batch_id, so their stock is returned
--    to that product only. Vendor-created sale lines are restored the same way as
--    sp_vp_order_cancel (batch + finished product).
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_vp_order_reject`;
DELIMITER $$
CREATE PROCEDURE `sp_vp_order_reject`(
  IN p_vendor BIGINT,
  IN p_id BIGINT,
  IN p_reason VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci)
BEGIN
  DECLARE v_cur VARCHAR(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci DEFAULT NULL;
  DECLARE v_received DECIMAL(18,2);
  DECLARE v_order_code VARCHAR(40) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
  DECLARE v_sale_code VARCHAR(40) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
  DECLARE v_cust VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
  DECLARE v_reason VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
  DECLARE v_msg VARCHAR(255) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
  DECLARE v_is_customer INT DEFAULT 0;
  DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; RESIGNAL; END;

  SET v_reason = NULLIF(TRIM(p_reason), '');
  IF v_reason IS NULL THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '400|A rejection reason is required.';
  END IF;

  START TRANSACTION;
  SELECT order_status, amount_received, order_code, sale_code, customer_name
    INTO v_cur, v_received, v_order_code, v_sale_code, v_cust
    FROM vp_sales WHERE id = p_id AND vendor_id = p_vendor AND order_status <> 'Draft' FOR UPDATE;

  IF v_cur IS NULL THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '404|Order not found.';
  END IF;
  IF v_cur NOT IN ('New', 'Confirmed') THEN
    SET v_msg = CONCAT('409|Only pending orders can be rejected. This order is ', v_cur, '.');
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = v_msg;
  END IF;
  IF v_received > 0 THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '409|Payments are already recorded against this order and it cannot be rejected.';
  END IF;

  SELECT COUNT(*) INTO v_is_customer FROM vp_sale_items
   WHERE sale_id = p_id AND processing_batch_ref = 'CUSTOMER-ORDER';

  -- Vendor-created sale lines: return stock to the finished batch.
  UPDATE vp_finished_product_batches b
    JOIN (SELECT finished_batch_id, SUM(quantity) AS qty FROM vp_sale_items
           WHERE sale_id = p_id AND COALESCE(processing_batch_ref, '') <> 'CUSTOMER-ORDER'
           GROUP BY finished_batch_id) i ON i.finished_batch_id = b.id
     SET b.quantity_available = b.quantity_available + i.qty, b.updated_at = UTC_TIMESTAMP(6)
   WHERE b.vendor_id = p_vendor;

  -- Finished product stock + movement log for every line.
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
          FROM vendor_finished_products
         WHERE VendorId = p_vendor AND Id = v_item_ref
         LIMIT 1 FOR UPDATE;
      ELSE
        SELECT Id, AvailableQuantity INTO v_fp_id, v_fp_avail
          FROM vendor_finished_products
         WHERE VendorId = p_vendor AND LOWER(TRIM(ProductName)) = LOWER(TRIM(v_pname))
         LIMIT 1 FOR UPDATE;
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
           v_fp_avail, UTC_TIMESTAMP(6), CONCAT('Stock restored on rejection of ', v_order_code), UTC_TIMESTAMP(6));
        SET v_fmov_id = LAST_INSERT_ID();
        UPDATE vendor_finished_product_movements SET MovementCode = CONCAT('FMOV-', LPAD(v_fmov_id, 4, '0')) WHERE Id = v_fmov_id;
      END IF;
    END LOOP;
    CLOSE cur;
  END;

  UPDATE vp_ledger_entries SET status = 'Cancelled', updated_at = UTC_TIMESTAMP(6)
   WHERE vendor_id = p_vendor AND sale_id = p_id;

  -- Close open OTPs. For customer orders 'Rejected' also stops the customer from
  -- resending / verifying / rejecting, which would overwrite the vendor's reason.
  UPDATE vp_otp_confirmations
     SET otp_status = IF(v_is_customer > 0, 'Rejected', 'Failed'), updated_at = UTC_TIMESTAMP(6)
   WHERE vendor_id = p_vendor AND sale_id = p_id
     AND (otp_status = 'Sent' OR (v_is_customer > 0 AND otp_status <> 'Verified'));

  UPDATE vp_sales
     SET otp_status = CASE
                        WHEN otp_status = 'Verified' THEN otp_status
                        WHEN v_is_customer > 0 THEN 'Rejected'
                        WHEN otp_status = 'Sent' THEN 'Failed'
                        ELSE otp_status
                      END,
         order_status = 'Cancelled',
         cancel_reason = v_reason,
         updated_at = UTC_TIMESTAMP(6)
   WHERE id = p_id;

  UPDATE vendor_customer_orders o
  INNER JOIN vendor_customers c ON c.Id = o.CustomerId
     SET o.OrderStatus = 'Cancelled', o.DueAmount = 0
   WHERE c.VendorId = p_vendor AND (o.OrderCode = v_order_code OR o.OrderCode = v_sale_code);

  INSERT INTO vp_notifications (vendor_id, title, description, category, priority, reference_code, module_link)
  VALUES (p_vendor, CONCAT('Order Cancelled - ', v_order_code),
          LEFT(CONCAT('Order ', v_order_code, ' for ', v_cust, ' was rejected: ', v_reason), 500),
          'Order Update', 'Medium', v_order_code, '/vendor/orders');
  COMMIT;
  CALL sp_vp_sale_get(p_vendor, p_id, 'orders');
END$$
DELIMITER ;

-- ----------------------------------------------------------------------------
-- 3. sp_vp_order_history
--    p_statuses: comma separated order_status values. Result sets: total, orders, items.
-- ----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS `sp_vp_order_history`;
DELIMITER $$
CREATE PROCEDURE `sp_vp_order_history`(
  IN p_vendor BIGINT,
  IN p_statuses VARCHAR(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
  IN p_search VARCHAR(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci,
  IN p_from DATE, IN p_to DATE, IN p_page INT, IN p_size INT)
BEGIN
  DECLARE v_off INT;
  SET v_off = (GREATEST(p_page, 1) - 1) * p_size;

  DROP TEMPORARY TABLE IF EXISTS tmp_order_history;
  CREATE TEMPORARY TABLE tmp_order_history (id BIGINT NOT NULL PRIMARY KEY, updated_at DATETIME(6) NOT NULL);

  INSERT INTO tmp_order_history
  SELECT s.id, s.updated_at FROM vp_sales s
   WHERE s.vendor_id = p_vendor
     AND s.order_status <> 'Draft'
     AND FIND_IN_SET(s.order_status, p_statuses) > 0
     AND (p_search IS NULL
          OR s.sale_code LIKE CONCAT('%', p_search, '%') OR s.order_code LIKE CONCAT('%', p_search, '%')
          OR s.customer_name LIKE CONCAT('%', p_search, '%') OR s.business_name LIKE CONCAT('%', p_search, '%')
          OR EXISTS (SELECT 1 FROM vp_sale_items i WHERE i.sale_id = s.id AND i.product_name LIKE CONCAT('%', p_search, '%')))
     AND (p_from IS NULL OR s.sale_date >= p_from)
     AND (p_to IS NULL OR s.sale_date <= p_to);

  SELECT COUNT(*) AS total FROM tmp_order_history;

  DROP TEMPORARY TABLE IF EXISTS tmp_order_page;
  CREATE TEMPORARY TABLE tmp_order_page (id BIGINT NOT NULL PRIMARY KEY);
  INSERT INTO tmp_order_page
  SELECT h.id FROM tmp_order_history h ORDER BY h.updated_at DESC, h.id DESC LIMIT p_size OFFSET v_off;

  SELECT s.*,
         c.id AS otp_confirmation_id,
         c.confirmation_code AS otp_confirmation_code,
         c.expires_at AS otp_expires_at,
         c.attempts AS otp_attempts
    FROM vp_sales s
    JOIN tmp_order_page p ON p.id = s.id
    LEFT JOIN vp_otp_confirmations c
           ON c.id = (SELECT MAX(x.id) FROM vp_otp_confirmations x WHERE x.sale_id = s.id)
   ORDER BY s.updated_at DESC, s.id DESC;

  SELECT i.* FROM vp_sale_items i JOIN tmp_order_page p ON p.id = i.sale_id ORDER BY i.id;

  DROP TEMPORARY TABLE IF EXISTS tmp_order_page;
  DROP TEMPORARY TABLE IF EXISTS tmp_order_history;
END$$
DELIMITER ;
