-- ABC uses network-wide standard-cost issues. A product that crosses a boundary remains
-- in the preceding class. Product ID breaks value ties deterministically. N means no value.
WITH consumption AS (
    SELECT s.product_id, SUM(s.shipped_units) AS consumed_units
    FROM v_shipment_items s CROSS JOIN report_context c
    WHERE s.shipped_on BETWEEN c.report_start AND c.report_end
    GROUP BY s.product_id
), valued AS (
    SELECT p.product_id, p.sku, p.category, COALESCE(u.consumed_units, 0) AS consumed_units,
           COALESCE(u.consumed_units, 0) * p.standard_cost_cents AS period_value_cents
    FROM products p LEFT JOIN consumption u USING (product_id)
), ranked AS (
    SELECT *, ROW_NUMBER() OVER by_value AS value_rank,
           SUM(period_value_cents) OVER () AS total_value,
           SUM(period_value_cents) OVER (
               by_value ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
           ) AS cumulative_value
    FROM valued WINDOW by_value AS (ORDER BY period_value_cents DESC, product_id)
)
SELECT r.product_id, r.sku, r.category, r.value_rank, r.consumed_units, r.period_value_cents,
       ROUND(365.0 * r.period_value_cents / c.report_days, 2) AS annualized_consumption_value_cents,
       ROUND(100.0 * r.period_value_cents / NULLIF(r.total_value, 0), 4) AS contribution_pct,
       ROUND(100.0 * r.cumulative_value / NULLIF(r.total_value, 0), 4) AS cumulative_pct,
       CASE WHEN r.period_value_cents = 0 THEN 'N'
            WHEN 1.0 * (r.cumulative_value - r.period_value_cents) / r.total_value < 0.80 THEN 'A'
            WHEN 1.0 * (r.cumulative_value - r.period_value_cents) / r.total_value < 0.95 THEN 'B'
            ELSE 'C' END AS abc_class
FROM ranked r CROSS JOIN report_context c
ORDER BY r.value_rank;
