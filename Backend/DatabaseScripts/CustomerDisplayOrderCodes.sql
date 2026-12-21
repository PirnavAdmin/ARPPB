-- Unified Customer Display Order ID Numbering (ORD-0001, ORD-0002, ...)
CREATE TABLE IF NOT EXISTS customer_order_sequences (
  customer_user_id bigint NOT NULL,
  next_seq int NOT NULL DEFAULT 1,
  PRIMARY KEY (customer_user_id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE IF NOT EXISTS customer_display_order_codes (
  id bigint NOT NULL AUTO_INCREMENT,
  customer_user_id bigint NOT NULL,
  seller_type varchar(20) NOT NULL,
  source_order_id bigint NOT NULL,
  display_order_code varchar(32) NOT NULL,
  created_at datetime(6) NOT NULL,
  PRIMARY KEY (id),
  UNIQUE KEY UX_cdoc_source (seller_type, source_order_id),
  UNIQUE KEY UX_cdoc_cust_code (customer_user_id, display_order_code)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

INSERT IGNORE INTO customer_display_order_codes (customer_user_id, seller_type, source_order_id, display_order_code, created_at)
SELECT
  t.customer_user_id,
  t.seller_type,
  t.source_order_id,
  CONCAT('ORD-', LPAD(ROW_NUMBER() OVER (PARTITION BY t.customer_user_id ORDER BY t.created_at ASC, t.source_order_id ASC), 4, '0')) AS display_order_code,
  t.created_at
FROM (
  SELECT
    customer_user_id,
    CASE WHEN vendor_id = 0 AND middleman_id IS NOT NULL AND middleman_id > 0 THEN 'Middleman' ELSE 'Vendor' END AS seller_type,
    id AS source_order_id,
    created_at
  FROM vp_sales
  WHERE customer_user_id IS NOT NULL AND LOWER(order_status) <> 'draft'
  UNION ALL
  SELECT
    customer_user_id,
    'Farmer' AS seller_type,
    id AS source_order_id,
    created_at
  FROM customer_farmer_order_links
  WHERE customer_user_id IS NOT NULL
) t;

INSERT INTO customer_order_sequences (customer_user_id, next_seq)
SELECT customer_user_id, COUNT(*) + 1
FROM customer_display_order_codes
GROUP BY customer_user_id
ON DUPLICATE KEY UPDATE next_seq = GREATEST(next_seq, VALUES(next_seq));

