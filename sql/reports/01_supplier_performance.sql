-- Purchase-order cohort by placement date. The due-line denominator includes lines still
-- open at the cutoff. Completion lead time uses fully received lines, including early ones.
WITH metrics AS (
    SELECT l.supplier_id,
           COUNT(DISTINCT l.purchase_order_id) AS purchase_orders,
           COUNT(*) AS ordered_lines,
           COUNT(l.completed_on) AS completed_lines,
           COUNT(*) FILTER (WHERE l.promised_on <= c.report_end) AS due_lines,
           COUNT(*) FILTER (WHERE l.promised_on <= c.report_end AND l.on_time_units = l.ordered_quantity)
               AS on_time_complete_lines,
           SUM(CASE WHEN l.promised_on <= c.report_end THEN l.ordered_quantity ELSE 0 END) AS due_ordered_units,
           SUM(CASE WHEN l.promised_on <= c.report_end THEN l.received_units ELSE 0 END) AS due_received_units,
           AVG(julianday(l.completed_on) - julianday(l.ordered_on)) AS average_complete_lead_days
    FROM v_purchase_line_status l CROSS JOIN report_context c
    WHERE l.ordered_on >= c.report_start AND (l.cancelled_on IS NULL OR l.cancelled_on > c.report_end)
    GROUP BY l.supplier_id
)
SELECT s.supplier_id, s.supplier_name,
       COALESCE(m.purchase_orders, 0) AS purchase_orders,
       COALESCE(m.ordered_lines, 0) AS ordered_lines,
       COALESCE(m.completed_lines, 0) AS completed_lines,
       COALESCE(m.due_lines, 0) AS due_lines,
       COALESCE(m.on_time_complete_lines, 0) AS on_time_complete_lines,
       ROUND(100.0 * m.on_time_complete_lines / NULLIF(m.due_lines, 0), 2) AS on_time_pct,
       COALESCE(m.due_ordered_units, 0) AS due_ordered_units,
       COALESCE(m.due_received_units, 0) AS due_received_units,
       ROUND(100.0 * m.due_received_units / NULLIF(m.due_ordered_units, 0), 2) AS due_unit_fill_pct,
       ROUND(m.average_complete_lead_days, 2) AS average_complete_lead_days
FROM suppliers s LEFT JOIN metrics m USING (supplier_id)
ORDER BY s.supplier_id;
