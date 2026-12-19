-- Freight is charged once per shipment. Handling and carrying are modeled separately.
-- Use inventory value-days so carrying cost includes only the days actually observed.
WITH shipment_units AS (
    SELECT s.shipment_id, SUM(s.shipped_units) AS units
    FROM v_shipment_items s CROSS JOIN report_context c
    WHERE s.shipped_on BETWEEN c.report_start AND c.report_end
    GROUP BY s.shipment_id
), activity AS (
    SELECT o.warehouse_id, COUNT(*) AS shipments, COUNT(DISTINCT s.customer_order_id) AS orders_shipped,
           SUM(u.units) AS shipped_units, COUNT(*) - COUNT(s.freight_cost_cents) AS shipments_missing_freight,
           SUM(s.freight_cost_cents) AS known_freight_cents
    FROM shipment_units u JOIN shipments s USING (shipment_id) JOIN customer_orders o USING (customer_order_id)
    GROUP BY o.warehouse_id
), holding AS (
    SELECT b.warehouse_id, SUM(b.unit_days * p.standard_cost_cents) AS inventory_value_days
    FROM v_report_stock b JOIN products p USING (product_id) GROUP BY b.warehouse_id
), costs AS (
    SELECT w.warehouse_id, w.warehouse_name, COALESCE(a.shipments, 0) AS shipments,
           COALESCE(a.orders_shipped, 0) AS orders_shipped, COALESCE(a.shipped_units, 0) AS shipped_units,
           COALESCE(a.shipments_missing_freight, 0) AS shipments_missing_freight,
           COALESCE(a.known_freight_cents, 0) AS known_freight_cents,
           COALESCE(a.shipments, 0) * c.handling_per_shipment_cents
               + COALESCE(a.shipped_units, 0) * c.handling_per_unit_cents AS modeled_handling_cents,
           COALESCE(h.inventory_value_days, 0) * c.annual_carrying_rate / 365.0 AS modeled_carrying_cents,
           c.report_days
    FROM warehouses w CROSS JOIN report_context c LEFT JOIN activity a USING (warehouse_id)
    LEFT JOIN holding h USING (warehouse_id)
), totals AS (
    SELECT *, CASE WHEN shipments_missing_freight = 0
                   THEN known_freight_cents + modeled_handling_cents + modeled_carrying_cents END
                   AS estimated_operating_cost_cents
    FROM costs
), comparison AS (
    SELECT *, estimated_operating_cost_cents / NULLIF(shipped_units, 0) AS cost_per_unit
    FROM totals
)
SELECT warehouse_id, warehouse_name, shipments, orders_shipped, shipped_units, shipments_missing_freight,
       known_freight_cents, modeled_handling_cents, ROUND(modeled_carrying_cents, 2) AS modeled_carrying_cents,
       ROUND(estimated_operating_cost_cents, 2) AS estimated_operating_cost_cents,
       ROUND(cost_per_unit, 2) AS cost_per_shipped_unit_cents,
       ROUND(estimated_operating_cost_cents / NULLIF(orders_shipped, 0), 2) AS cost_per_order_shipped_cents,
       ROUND(1.0 * shipped_units / report_days, 2) AS shipped_units_per_calendar_day,
       CASE WHEN cost_per_unit IS NOT NULL
            THEN DENSE_RANK() OVER (ORDER BY cost_per_unit IS NULL, ROUND(cost_per_unit, 2)) END AS unit_cost_rank
FROM comparison ORDER BY warehouse_id;
