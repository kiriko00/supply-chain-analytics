-- Bind a single parameter row for this connection before querying the reports.
CREATE TEMP TABLE report_parameters (
    id INTEGER PRIMARY KEY CHECK (id = 1),
    requested_start TEXT,
    requested_end TEXT,
    processing_sla_days INTEGER NOT NULL,
    demand_lookback_days INTEGER NOT NULL,
    lead_time_lookback_days INTEGER NOT NULL,
    default_lead_time_days REAL NOT NULL,
    safety_stock_days REAL NOT NULL,
    replenishment_review_days REAL NOT NULL,
    concentration_share_threshold REAL NOT NULL,
    annual_carrying_rate REAL NOT NULL,
    handling_per_shipment_cents INTEGER NOT NULL,
    handling_per_unit_cents INTEGER NOT NULL
) STRICT;

CREATE TEMP VIEW report_context AS
WITH requested AS (
    SELECT p.*, d.source, d.currency_code, d.observed_from, d.observed_through,
           COALESCE(p.requested_start, d.observed_from) AS requested_from,
           COALESCE(p.requested_end, d.observed_through) AS requested_through
    FROM report_parameters p CROSS JOIN dataset_metadata d
)
SELECT *,
       MAX(requested_from, observed_from) AS report_start,
       MIN(requested_through, observed_through) AS report_end,
       requested_from >= observed_from AND requested_through <= observed_through AS period_complete,
       CAST(julianday(MIN(requested_through, observed_through))
          - julianday(MAX(requested_from, observed_from)) AS INTEGER) + 1 AS report_days
FROM requested;

-- Include every calendar month touched by the effective observation window.
CREATE TEMP VIEW report_months AS
WITH RECURSIVE months(month_start) AS (
    SELECT date(report_start, 'start of month') FROM report_context
    UNION ALL
    SELECT date(month_start, '+1 month')
    FROM months CROSS JOIN report_context
    WHERE date(month_start, '+1 month') <= report_end
), clipped AS (
    SELECT month_start, month_end,
           MAX(month_start, report_start) AS covered_from,
           MIN(month_end, report_end) AS covered_through
    FROM (
        SELECT month_start, COALESCE(date(month_start, '+1 month', '-1 day'), '9999-12-31') AS month_end
        FROM months
    ) calendar CROSS JOIN report_context
)
SELECT *, CAST(julianday(covered_through) - julianday(covered_from) AS INTEGER) + 1 AS covered_days,
       covered_from = month_start AND covered_through = month_end AS is_complete_month
FROM clipped;

CREATE TEMP VIEW v_report_stock AS
WITH clipped AS (
    SELECT s.warehouse_id, s.product_id, s.closing_units,
           MAX(s.event_day, c.report_start) AS span_start,
           MIN(COALESCE(date(s.next_event_day, '-1 day'), c.report_end), c.report_end) AS span_end,
           c.report_end
    FROM v_stock_segments s CROSS JOIN report_context c
    WHERE s.event_day <= c.report_end
      AND (s.next_event_day > c.report_start OR s.next_event_day IS NULL)
), spans AS (
    SELECT *, CAST(julianday(span_end) - julianday(span_start) AS INTEGER) + 1 AS days,
           LAG(closing_units) OVER (PARTITION BY warehouse_id, product_id ORDER BY span_start) AS previous_units
    FROM clipped
)
SELECT warehouse_id, product_id, SUM(days) AS tracked_days,
       SUM(1.0 * closing_units * days) AS unit_days,
       SUM(CASE WHEN closing_units = 0 THEN days ELSE 0 END) AS stockout_days,
       SUM(CASE WHEN closing_units = 0 AND COALESCE(previous_units, 1) > 0 THEN 1 ELSE 0 END) AS stockout_episodes,
       MAX(CASE WHEN span_end = report_end THEN closing_units END) AS ending_units
FROM spans GROUP BY warehouse_id, product_id;

-- As-of line state retains history for replenishment. Cohort filters belong in each report.
CREATE TEMP VIEW v_purchase_line_status AS
WITH totals AS (
    SELECT i.purchase_order_item_id, o.purchase_order_id, o.supplier_id, o.warehouse_id,
           i.product_id, o.ordered_on, o.promised_on, o.cancelled_on, i.ordered_quantity,
           COALESCE(SUM(t.quantity_delta), 0) AS received_units,
           SUM(CASE WHEN t.transaction_date <= o.promised_on THEN t.quantity_delta ELSE 0 END) AS on_time_units,
           MAX(t.transaction_date) AS last_receipt_on
    FROM purchase_orders o JOIN purchase_order_items i USING (purchase_order_id)
    CROSS JOIN report_context c
    LEFT JOIN inventory_transactions t
        ON t.purchase_order_item_id = i.purchase_order_item_id AND t.transaction_date <= c.report_end
    WHERE o.ordered_on <= c.report_end
    GROUP BY i.purchase_order_item_id
)
SELECT *, CASE WHEN received_units = ordered_quantity THEN last_receipt_on END AS completed_on
FROM totals;

CREATE TEMP VIEW v_customer_line_status AS
SELECT d.customer_order_item_id, d.customer_order_id, d.warehouse_id, d.product_id,
       d.ordered_on, d.promised_on, d.cancelled_on, d.ordered_quantity,
       COALESCE(SUM(s.shipped_units), 0) AS shipped_units,
       SUM(CASE WHEN s.delivered_on <= c.report_end THEN s.shipped_units ELSE 0 END) AS delivered_units,
       SUM(CASE WHEN s.delivered_on <= MIN(d.promised_on, c.report_end) THEN s.shipped_units ELSE 0 END)
           AS delivered_on_time_units,
       MIN(s.shipped_on) AS first_ship_on, MAX(s.shipped_on) AS last_ship_on,
       MAX(CASE WHEN s.delivered_on <= c.report_end THEN s.delivered_on END) AS last_delivery_on
FROM v_order_demand d CROSS JOIN report_context c
LEFT JOIN v_shipment_items s
    ON s.customer_order_item_id = d.customer_order_item_id AND s.shipped_on <= c.report_end
WHERE d.ordered_on <= c.report_end
GROUP BY d.customer_order_item_id;

CREATE TEMP VIEW v_report_customer_orders AS
WITH totals AS (
    SELECT l.customer_order_id, l.warehouse_id, l.ordered_on, l.promised_on,
           COALESCE(l.cancelled_on <= c.report_end, 0) AS is_cancelled,
           l.promised_on <= c.report_end AS is_due,
           SUM(l.ordered_quantity) AS ordered_units, SUM(l.shipped_units) AS shipped_units,
           SUM(l.delivered_units) AS delivered_units, SUM(l.delivered_on_time_units) AS delivered_on_time_units,
           MIN(l.first_ship_on) AS first_ship_on, MAX(l.last_ship_on) AS last_ship_on,
           MAX(l.last_delivery_on) AS last_delivery_on
    FROM v_customer_line_status l CROSS JOIN report_context c
    WHERE l.ordered_on >= c.report_start
    GROUP BY l.customer_order_id
)
SELECT *,
       CAST(julianday(first_ship_on) - julianday(ordered_on) AS INTEGER) AS first_dispatch_days,
       CASE WHEN shipped_units = ordered_units
            THEN CAST(julianday(last_ship_on) - julianday(ordered_on) AS INTEGER) END AS full_dispatch_days,
       CASE WHEN delivered_units = ordered_units
            THEN CAST(julianday(last_delivery_on) - julianday(ordered_on) AS INTEGER) END AS full_delivery_days
FROM totals;
