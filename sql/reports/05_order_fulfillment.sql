-- Placement cohort. Promise metrics include all active orders due by the cutoff.
-- Processing averages use the orders that reached their respective milestones.
WITH metrics AS (
    SELECT warehouse_id, COUNT(*) AS orders_placed,
           SUM(is_cancelled) AS orders_cancelled,
           COUNT(*) FILTER (WHERE NOT is_cancelled AND is_due) AS due_orders,
           COUNT(*) FILTER (WHERE NOT is_cancelled AND is_due AND delivered_on_time_units = ordered_units)
               AS on_time_delivered_orders,
           COUNT(*) FILTER (WHERE NOT is_cancelled AND delivered_units = ordered_units) AS fully_delivered_orders,
           COUNT(*) FILTER (WHERE NOT is_cancelled AND shipped_units < ordered_units) AS unshipped_orders,
           SUM(CASE WHEN NOT is_cancelled THEN ordered_units - shipped_units ELSE 0 END) AS unshipped_units,
           COUNT(first_dispatch_days) AS orders_first_dispatched,
           COUNT(full_dispatch_days) AS orders_fully_dispatched,
           AVG(first_dispatch_days) AS average_first_dispatch_days,
           AVG(full_dispatch_days) AS average_full_dispatch_days,
           AVG(full_delivery_days) AS average_full_delivery_days
    FROM v_report_customer_orders GROUP BY warehouse_id
)
SELECT w.warehouse_id, w.warehouse_name,
       COALESCE(m.orders_placed, 0) AS orders_placed, COALESCE(m.orders_cancelled, 0) AS orders_cancelled,
       COALESCE(m.due_orders, 0) AS due_orders, COALESCE(m.on_time_delivered_orders, 0) AS on_time_delivered_orders,
       ROUND(100.0 * m.on_time_delivered_orders / NULLIF(m.due_orders, 0), 2) AS on_time_delivery_pct,
       COALESCE(m.fully_delivered_orders, 0) AS fully_delivered_orders,
       COALESCE(m.unshipped_orders, 0) AS unshipped_orders, COALESCE(m.unshipped_units, 0) AS unshipped_units,
       COALESCE(m.orders_first_dispatched, 0) AS orders_first_dispatched,
       COALESCE(m.orders_fully_dispatched, 0) AS orders_fully_dispatched,
       ROUND(m.average_first_dispatch_days, 2) AS average_first_dispatch_days,
       ROUND(m.average_full_dispatch_days, 2) AS average_full_dispatch_days,
       ROUND(m.average_full_delivery_days, 2) AS average_full_delivery_days
FROM warehouses w LEFT JOIN metrics m USING (warehouse_id)
ORDER BY w.warehouse_id;
