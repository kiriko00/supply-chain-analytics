-- Receipt throughput uses event dates. Backlog covers every active order known at cutoff,
-- including carry-in from prior periods. First-dispatch SLA uses the placement cohort.
WITH inbound AS (
    SELECT r.warehouse_id, SUM(r.received_units) AS received_units,
           SUM(CASE WHEN r.received_on > r.promised_on THEN r.received_units ELSE 0 END) AS late_receipt_units
    FROM v_purchase_receipts r CROSS JOIN report_context c
    WHERE r.received_on BETWEEN c.report_start AND c.report_end GROUP BY r.warehouse_id
), outbound AS (
    SELECT s.warehouse_id, COUNT(DISTINCT s.shipment_id) AS shipments, SUM(s.shipped_units) AS shipped_units
    FROM v_shipment_items s CROSS JOIN report_context c
    WHERE s.shipped_on BETWEEN c.report_start AND c.report_end GROUP BY s.warehouse_id
), sla AS (
    SELECT o.warehouse_id,
           COUNT(*) FILTER (WHERE o.first_ship_on IS NOT NULL
                            OR julianday(c.report_end) - julianday(o.ordered_on) >= c.processing_sla_days)
               AS first_dispatch_sla_eligible,
           COUNT(*) FILTER (WHERE o.first_dispatch_days > c.processing_sla_days
                            OR (o.first_ship_on IS NULL
                                AND julianday(c.report_end) - julianday(o.ordered_on) >= c.processing_sla_days))
               AS first_dispatch_sla_misses
    FROM v_report_customer_orders o CROSS JOIN report_context c
    WHERE NOT o.is_cancelled GROUP BY o.warehouse_id
), order_state AS (
    SELECT l.customer_order_id, l.warehouse_id, l.ordered_on, l.promised_on,
           SUM(l.ordered_quantity) AS ordered_units, SUM(l.shipped_units) AS shipped_units,
           SUM(l.delivered_units) AS delivered_units
    FROM v_customer_line_status l CROSS JOIN report_context c
    WHERE l.cancelled_on IS NULL OR l.cancelled_on > c.report_end
    GROUP BY l.customer_order_id
), backlog AS (
    SELECT o.warehouse_id,
           COUNT(*) FILTER (WHERE o.shipped_units < o.ordered_units) AS open_dispatch_orders,
           COUNT(*) FILTER (WHERE o.shipped_units < o.ordered_units AND o.promised_on <= c.report_end)
               AS overdue_dispatch_orders,
           COUNT(*) FILTER (WHERE o.shipped_units = o.ordered_units AND o.delivered_units < o.ordered_units)
               AS fully_dispatched_awaiting_delivery,
           MAX(CASE WHEN o.shipped_units < o.ordered_units
                    THEN CAST(julianday(c.report_end) - julianday(o.ordered_on) AS INTEGER) END)
               AS oldest_open_dispatch_days
    FROM order_state o CROSS JOIN report_context c GROUP BY o.warehouse_id
)
SELECT w.warehouse_id, w.warehouse_name,
       COALESCE(i.received_units, 0) AS received_units, COALESCE(i.late_receipt_units, 0) AS late_receipt_units,
       ROUND(100.0 * i.late_receipt_units / NULLIF(i.received_units, 0), 2) AS late_receipt_unit_pct,
       COALESCE(o.shipments, 0) AS shipments, COALESCE(o.shipped_units, 0) AS shipped_units,
       COALESCE(s.first_dispatch_sla_eligible, 0) AS first_dispatch_sla_eligible,
       COALESCE(s.first_dispatch_sla_misses, 0) AS first_dispatch_sla_misses,
       ROUND(100.0 * s.first_dispatch_sla_misses / NULLIF(s.first_dispatch_sla_eligible, 0), 2)
           AS first_dispatch_sla_miss_pct,
       COALESCE(b.open_dispatch_orders, 0) AS open_dispatch_orders,
       COALESCE(b.overdue_dispatch_orders, 0) AS overdue_dispatch_orders,
       COALESCE(b.fully_dispatched_awaiting_delivery, 0) AS fully_dispatched_awaiting_delivery,
       b.oldest_open_dispatch_days,
       DENSE_RANK() OVER (ORDER BY COALESCE(b.overdue_dispatch_orders, 0) DESC) AS overdue_dispatch_rank
FROM warehouses w LEFT JOIN inbound i USING (warehouse_id) LEFT JOIN outbound o USING (warehouse_id)
LEFT JOIN sla s USING (warehouse_id) LEFT JOIN backlog b USING (warehouse_id)
ORDER BY w.warehouse_id;
