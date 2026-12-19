-- Ordered commitments exclude cancellations known at each month cutoff. Receipt spend
-- is recognized on receipt dates at the PO unit price, including receipts for earlier POs.
WITH activity AS (
    SELECT m.month_start, o.supplier_id, p.category, o.purchase_order_id,
           i.ordered_quantity AS ordered_units, i.ordered_quantity * i.unit_cost_cents AS ordered_commitment_cents,
           0 AS received_units, 0 AS receipt_spend_cents
    FROM report_months m
    JOIN purchase_orders o ON o.ordered_on BETWEEN m.covered_from AND m.covered_through
       AND (o.cancelled_on IS NULL OR o.cancelled_on > m.covered_through)
    JOIN purchase_order_items i USING (purchase_order_id)
    JOIN products p USING (product_id)
    UNION ALL
    SELECT m.month_start, r.supplier_id, p.category, r.purchase_order_id,
           0, 0, r.received_units, r.merchandise_cost_cents
    FROM report_months m JOIN v_purchase_receipts r ON r.received_on BETWEEN m.covered_from AND m.covered_through
    JOIN products p USING (product_id)
)
SELECT a.month_start, m.covered_days, m.is_complete_month, s.supplier_id, s.supplier_name, a.category,
       COUNT(DISTINCT CASE WHEN a.ordered_units > 0 THEN a.purchase_order_id END) AS purchase_orders_placed,
       COUNT(DISTINCT CASE WHEN a.received_units > 0 THEN a.purchase_order_id END) AS purchase_orders_received,
       SUM(a.ordered_units) AS ordered_units, SUM(a.ordered_commitment_cents) AS ordered_commitment_cents,
       SUM(a.received_units) AS received_units, SUM(a.receipt_spend_cents) AS receipt_spend_cents
FROM activity a JOIN report_months m USING (month_start) JOIN suppliers s USING (supplier_id)
GROUP BY a.month_start, s.supplier_id, a.category
ORDER BY a.month_start, s.supplier_id, a.category;
