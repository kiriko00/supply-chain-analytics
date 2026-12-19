-- Use stock position at the cutoff and history ending on the cutoff, even when the
-- history extends before the report's display period. Days are calendar days.
WITH settings AS (
    SELECT *,
           date(MAX(julianday(observed_from), julianday(report_end) - demand_lookback_days + 1)) AS demand_start,
           date(MAX(julianday(observed_from), julianday(report_end) - lead_time_lookback_days + 1)) AS lead_start
    FROM report_context
), purchases AS MATERIALIZED (
    SELECT l.*
    FROM v_purchase_line_status l CROSS JOIN settings c
    WHERE l.cancelled_on IS NULL OR l.cancelled_on > c.report_end
), inbound AS (
    SELECT warehouse_id, product_id, SUM(ordered_quantity - received_units) AS inbound_units
    FROM purchases GROUP BY warehouse_id, product_id
), local_lead AS (
    SELECT l.warehouse_id, l.product_id, COUNT(*) AS samples,
           AVG(julianday(l.completed_on) - julianday(l.ordered_on)) AS lead_days
    FROM purchases l CROSS JOIN settings c WHERE l.completed_on >= c.lead_start
    GROUP BY l.warehouse_id, l.product_id
), network_lead AS (
    SELECT l.product_id, COUNT(*) AS samples,
           AVG(julianday(l.completed_on) - julianday(l.ordered_on)) AS lead_days
    FROM purchases l CROSS JOIN settings c WHERE l.completed_on >= c.lead_start GROUP BY l.product_id
), demand AS (
    SELECT l.warehouse_id, l.product_id,
           SUM(CASE WHEN l.ordered_on >= c.demand_start THEN l.ordered_quantity ELSE 0 END) AS recent_units,
           SUM(l.ordered_quantity - l.shipped_units) AS unshipped_units
    FROM v_customer_line_status l CROSS JOIN settings c
    WHERE l.cancelled_on IS NULL OR l.cancelled_on > c.report_end
    GROUP BY l.warehouse_id, l.product_id
), position AS (
    SELECT b.warehouse_id, b.product_id, b.closing_units AS ending_units,
           COALESCE(d.recent_units, 0) AS recent_units,
           CAST(julianday(c.report_end) - julianday(MAX(b.first_active_on, c.demand_start)) AS INTEGER) + 1
               AS demand_observation_days,
           COALESCE(i.inbound_units, 0) AS inbound_units, COALESCE(d.unshipped_units, 0) AS unshipped_units,
           b.closing_units + COALESCE(i.inbound_units, 0) - COALESCE(d.unshipped_units, 0) AS inventory_position,
           COALESCE(l.lead_days, n.lead_days, c.default_lead_time_days) AS lead_days,
           COALESCE(l.samples, n.samples, 0) AS lead_time_samples,
           CASE WHEN l.samples IS NOT NULL THEN 'warehouse_sku'
                WHEN n.samples IS NOT NULL THEN 'network_sku' ELSE 'configured_default' END AS lead_time_source,
           c.safety_stock_days, c.replenishment_review_days
    FROM v_stock_segments b CROSS JOIN settings c
    LEFT JOIN demand d USING (warehouse_id, product_id)
    LEFT JOIN inbound i USING (warehouse_id, product_id)
    LEFT JOIN local_lead l USING (warehouse_id, product_id)
    LEFT JOIN network_lead n USING (product_id)
    WHERE b.event_day <= c.report_end AND (b.next_event_day > c.report_end OR b.next_event_day IS NULL)
), rates AS (
    SELECT *, 1.0 * recent_units / demand_observation_days AS daily_demand FROM position
), raw_targets AS (
    -- Remove floating-point noise at integer boundaries before rounding up.
    SELECT *, ROUND(daily_demand * safety_stock_days, 9) AS safety_units,
           ROUND(daily_demand * (lead_days + safety_stock_days), 9) AS reorder_units,
           ROUND(daily_demand * (lead_days + safety_stock_days + replenishment_review_days), 9) AS target_units
    FROM rates
), thresholds AS (
    -- Ceiling for nonnegative quantities using stock SQLite integer arithmetic.
    SELECT *, CAST(safety_units AS INTEGER) + (safety_units > CAST(safety_units AS INTEGER)) AS safety_stock_units,
           CAST(reorder_units AS INTEGER) + (reorder_units > CAST(reorder_units AS INTEGER)) AS reorder_point_units,
           CAST(target_units AS INTEGER) + (target_units > CAST(target_units AS INTEGER)) AS target_stock_units
    FROM raw_targets
)
SELECT t.warehouse_id, w.warehouse_name, t.product_id, p.sku, t.ending_units,
       t.recent_units, t.demand_observation_days, ROUND(t.daily_demand, 4) AS average_daily_demand,
       t.inbound_units, t.unshipped_units, t.inventory_position, ROUND(t.lead_days, 2) AS lead_time_days,
       t.lead_time_samples, t.lead_time_source, t.safety_stock_days, t.replenishment_review_days, t.safety_stock_units,
       t.reorder_point_units, t.target_stock_units,
       CASE WHEN t.inventory_position <= t.reorder_point_units
            THEN MAX(0, t.target_stock_units - t.inventory_position) ELSE 0 END AS recommended_order_units
FROM thresholds t JOIN warehouses w USING (warehouse_id) JOIN products p USING (product_id)
ORDER BY t.warehouse_id, t.product_id;
