-- Gross requested units use placement dates and include cancelled orders. Zero-fill
-- the full product/month grid. MoM and the trailing average require complete months.
WITH demand AS (
    SELECT date(d.ordered_on, 'start of month') AS month_start, d.product_id,
           SUM(d.ordered_quantity) AS requested_units, COUNT(*) AS order_lines
    FROM v_order_demand d CROSS JOIN report_context c
    WHERE d.ordered_on BETWEEN c.report_start AND c.report_end
    GROUP BY month_start, d.product_id
), monthly AS (
    SELECT p.product_id, p.sku, p.category, m.month_start, m.covered_days, m.is_complete_month,
           COALESCE(d.requested_units, 0) AS requested_units, COALESCE(d.order_lines, 0) AS order_lines
    FROM products p CROSS JOIN report_months m LEFT JOIN demand d USING (product_id, month_start)
), trends AS (
    SELECT *, LAG(requested_units) OVER product_months AS previous_units,
           LAG(is_complete_month) OVER product_months AS previous_complete,
           COUNT(*) OVER trailing AS months_in_window,
           SUM(is_complete_month) OVER trailing AS complete_months_in_window,
           AVG(requested_units) OVER trailing AS average_units
    FROM monthly
    WINDOW product_months AS (PARTITION BY product_id ORDER BY month_start),
           trailing AS (product_months ROWS BETWEEN 2 PRECEDING AND CURRENT ROW)
)
SELECT product_id, sku, category, month_start, covered_days, is_complete_month, requested_units, order_lines,
       CASE WHEN is_complete_month AND previous_complete THEN previous_units END AS previous_month_units,
       CASE WHEN is_complete_month AND previous_complete THEN requested_units - previous_units END
           AS month_over_month_unit_change,
       CASE WHEN is_complete_month AND previous_complete
            THEN ROUND(100.0 * (requested_units - previous_units) / NULLIF(previous_units, 0), 2) END
           AS month_over_month_pct,
       CASE WHEN months_in_window = 3 AND complete_months_in_window = 3 THEN ROUND(average_units, 2) END
           AS trailing_3_month_average_units
FROM trends ORDER BY product_id, month_start;
