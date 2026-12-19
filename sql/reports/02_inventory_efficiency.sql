-- End-of-day units are weighted by the calendar days they applied. A stockout episode
-- is a continuous zero balance intersecting the report period, including a carry-in episode.
WITH consumption AS (
    SELECT s.warehouse_id, s.product_id, SUM(s.shipped_units) AS consumed_units
    FROM v_shipment_items s CROSS JOIN report_context c
    WHERE s.shipped_on BETWEEN c.report_start AND c.report_end
    GROUP BY s.warehouse_id, s.product_id
)
SELECT w.warehouse_id, w.warehouse_name, p.product_id, p.sku, p.category,
       b.tracked_days, b.ending_units,
       ROUND(b.unit_days / b.tracked_days, 2) AS average_on_hand_units,
       COALESCE(u.consumed_units, 0) AS consumed_units,
       COALESCE(u.consumed_units, 0) * p.standard_cost_cents AS consumption_value_cents,
       ROUND(b.unit_days * p.standard_cost_cents / b.tracked_days, 2) AS average_inventory_value_cents,
       ROUND(1.0 * COALESCE(u.consumed_units, 0) * p.standard_cost_cents
             / NULLIF(b.unit_days * p.standard_cost_cents / b.tracked_days, 0), 4) AS period_turnover,
       ROUND(b.unit_days * p.standard_cost_cents
             / NULLIF(COALESCE(u.consumed_units, 0) * p.standard_cost_cents, 0), 2) AS days_inventory_outstanding,
       b.stockout_days, b.stockout_episodes,
       ROUND(100.0 * b.stockout_days / b.tracked_days, 2) AS stockout_day_pct
FROM v_report_stock b JOIN warehouses w USING (warehouse_id) JOIN products p USING (product_id)
LEFT JOIN consumption u USING (warehouse_id, product_id)
ORDER BY w.warehouse_id, p.product_id;
