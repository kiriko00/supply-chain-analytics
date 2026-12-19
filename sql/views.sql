-- Source views share business joins across reports and remain usable in the saved database.
CREATE VIEW v_purchase_receipts AS
SELECT t.inventory_transaction_id, o.purchase_order_id, i.purchase_order_item_id,
       o.supplier_id, o.warehouse_id, i.product_id, o.promised_on,
       t.transaction_date AS received_on, t.quantity_delta AS received_units,
       t.quantity_delta * i.unit_cost_cents AS merchandise_cost_cents
FROM inventory_transactions t
JOIN purchase_order_items i USING (purchase_order_item_id)
JOIN purchase_orders o USING (purchase_order_id)
WHERE t.transaction_type = 'RECEIPT';

CREATE VIEW v_order_demand AS
SELECT o.customer_order_id, o.warehouse_id, o.ordered_on, o.promised_on, o.cancelled_on,
       i.customer_order_item_id, i.product_id, i.ordered_quantity
FROM customer_orders o
JOIN customer_order_items i USING (customer_order_id);

CREATE VIEW v_shipment_items AS
SELECT s.shipment_id, s.customer_order_id, s.shipped_on, s.delivered_on,
       t.customer_order_item_id, t.warehouse_id, t.product_id, -t.quantity_delta AS shipped_units
FROM shipments s
JOIN inventory_transactions t USING (shipment_id)
WHERE t.transaction_type = 'ISSUE';

-- Anchor an inventory pair at its first ledger event, purchase order or customer order.
-- Every balance applies from the event day through the day before the next event.
CREATE VIEW v_stock_segments AS
WITH events AS (
    SELECT warehouse_id, product_id, transaction_date AS event_day, SUM(quantity_delta) AS delta
    FROM inventory_transactions GROUP BY warehouse_id, product_id, transaction_date
    UNION ALL
    SELECT warehouse_id, product_id, MIN(ordered_on), 0
    FROM v_order_demand GROUP BY warehouse_id, product_id
    UNION ALL
    SELECT o.warehouse_id, i.product_id, MIN(o.ordered_on), 0
    FROM purchase_orders o JOIN purchase_order_items i USING (purchase_order_id)
    GROUP BY o.warehouse_id, i.product_id
), daily AS (
    SELECT warehouse_id, product_id, event_day, SUM(delta) AS delta
    FROM events GROUP BY warehouse_id, product_id, event_day
)
SELECT warehouse_id, product_id, event_day,
       FIRST_VALUE(event_day) OVER stock_days AS first_active_on,
       LEAD(event_day) OVER stock_days AS next_event_day,
       SUM(delta) OVER stock_days AS closing_units
FROM daily
WINDOW stock_days AS (PARTITION BY warehouse_id, product_id ORDER BY event_day);
