-- Dependency is inferred from received units during the period. HHI uses unrounded
-- unit shares, scaled to 0–10,000. Tied suppliers share a dependency rank.
WITH sourcing AS (
    SELECT r.product_id, r.supplier_id, SUM(r.received_units) AS received_units,
           SUM(r.merchandise_cost_cents) AS merchandise_spend_cents
    FROM v_purchase_receipts r CROSS JOIN report_context c
    WHERE r.received_on BETWEEN c.report_start AND c.report_end
    GROUP BY r.product_id, r.supplier_id
), network_spend AS (
    SELECT supplier_id, 100.0 * SUM(merchandise_spend_cents)
           / NULLIF(SUM(SUM(merchandise_spend_cents)) OVER (), 0) AS supplier_network_spend_pct
    FROM sourcing GROUP BY supplier_id
), shares AS (
    SELECT *, COUNT(*) OVER by_product AS active_suppliers,
           DENSE_RANK() OVER (PARTITION BY product_id ORDER BY received_units DESC) AS dependency_rank,
           1.0 * received_units / SUM(received_units) OVER by_product AS unit_share,
           1.0 * merchandise_spend_cents / NULLIF(SUM(merchandise_spend_cents) OVER by_product, 0) AS spend_share
    FROM sourcing WINDOW by_product AS (PARTITION BY product_id)
), risk AS (
    SELECT *, MAX(unit_share) OVER by_product AS largest_unit_share,
           10000.0 * SUM(unit_share * unit_share) OVER by_product AS unit_hhi
    FROM shares WINDOW by_product AS (PARTITION BY product_id)
)
SELECT p.product_id, p.sku, p.category, s.supplier_id, s.supplier_name,
       COALESCE(r.active_suppliers, 0) AS active_suppliers, r.dependency_rank,
       COALESCE(r.received_units, 0) AS received_units, COALESCE(r.merchandise_spend_cents, 0) AS merchandise_spend_cents,
       ROUND(100.0 * r.unit_share, 2) AS product_unit_share_pct,
       ROUND(100.0 * r.spend_share, 2) AS product_spend_share_pct,
       ROUND(n.supplier_network_spend_pct, 2) AS supplier_network_spend_pct,
       ROUND(100.0 * r.largest_unit_share, 2) AS largest_unit_share_pct, ROUND(r.unit_hhi, 2) AS unit_hhi,
       CASE WHEN r.active_suppliers IS NULL THEN 'NO_RECEIPTS'
            WHEN r.active_suppliers = 1 THEN 'SINGLE_SOURCE'
            WHEN r.largest_unit_share >= c.concentration_share_threshold THEN 'CONCENTRATED'
            ELSE 'DIVERSIFIED' END AS dependency_status
FROM products p CROSS JOIN report_context c LEFT JOIN risk r USING (product_id)
LEFT JOIN suppliers s USING (supplier_id) LEFT JOIN network_spend n USING (supplier_id)
ORDER BY p.product_id, r.dependency_rank, s.supplier_id;
