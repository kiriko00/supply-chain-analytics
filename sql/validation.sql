-- Return one diagnostic per failed rule with the number of affected records or groups.
WITH balances AS (
    SELECT SUM(SUM(quantity_delta)) OVER (
               PARTITION BY warehouse_id, product_id ORDER BY transaction_date
           ) AS closing_units
    FROM inventory_transactions
    GROUP BY warehouse_id, product_id, transaction_date
), issues AS (
    SELECT 'expected one dataset_metadata row' AS rule,
           CASE WHEN COUNT(*) = 1 THEN 0 ELSE 1 END AS violations FROM dataset_metadata
    UNION ALL
    SELECT 'purchase order dates outside observation window', COUNT(*)
    FROM purchase_orders CROSS JOIN dataset_metadata
    WHERE ordered_on NOT BETWEEN observed_from AND observed_through OR cancelled_on > observed_through
    UNION ALL
    SELECT 'customer order dates outside observation window', COUNT(*)
    FROM customer_orders CROSS JOIN dataset_metadata
    WHERE ordered_on NOT BETWEEN observed_from AND observed_through OR cancelled_on > observed_through
    UNION ALL
    SELECT 'inventory dates outside observation window or opening balances after day one', COUNT(*)
    FROM inventory_transactions CROSS JOIN dataset_metadata
    WHERE transaction_date NOT BETWEEN observed_from AND observed_through
       OR (transaction_type = 'OPENING' AND transaction_date <> observed_from)
    UNION ALL
    SELECT 'shipment outside observation window, before its order, or on a cancelled order', COUNT(*)
    FROM shipments JOIN customer_orders USING (customer_order_id) CROSS JOIN dataset_metadata
    WHERE shipped_on NOT BETWEEN observed_from AND observed_through OR delivered_on > observed_through
       OR shipped_on < ordered_on OR cancelled_on IS NOT NULL
    UNION ALL
    SELECT 'purchase orders without lines', COUNT(*) FROM purchase_orders o
    WHERE NOT EXISTS (SELECT 1 FROM purchase_order_items i WHERE i.purchase_order_id = o.purchase_order_id)
    UNION ALL
    SELECT 'customer orders without lines', COUNT(*) FROM customer_orders o
    WHERE NOT EXISTS (SELECT 1 FROM customer_order_items i WHERE i.customer_order_id = o.customer_order_id)
    UNION ALL
    SELECT 'shipments without inventory issues', COUNT(*) FROM shipments s
    WHERE NOT EXISTS (SELECT 1 FROM inventory_transactions t WHERE t.shipment_id = s.shipment_id)
    UNION ALL
    SELECT 'receipt has mismatched SKU or warehouse, precedes its order, or has a cancelled order', COUNT(*)
    FROM inventory_transactions t
    JOIN purchase_order_items i USING (purchase_order_item_id)
    JOIN purchase_orders o USING (purchase_order_id)
    WHERE t.product_id <> i.product_id OR t.warehouse_id <> o.warehouse_id
       OR t.transaction_date < o.ordered_on OR o.cancelled_on IS NOT NULL
    UNION ALL
    SELECT 'shipment issue has mismatched date, SKU, warehouse, or customer order', COUNT(*)
    FROM inventory_transactions t
    JOIN shipments s USING (shipment_id)
    JOIN customer_order_items i USING (customer_order_item_id)
    JOIN customer_orders o ON o.customer_order_id = i.customer_order_id
    WHERE s.customer_order_id <> i.customer_order_id OR t.warehouse_id <> o.warehouse_id
       OR t.product_id <> i.product_id OR t.transaction_date <> s.shipped_on
    UNION ALL
    SELECT 'purchase lines with receipts above ordered quantity', COUNT(*)
    FROM (
        SELECT i.purchase_order_item_id
        FROM purchase_order_items i JOIN inventory_transactions t USING (purchase_order_item_id)
        GROUP BY i.purchase_order_item_id HAVING SUM(t.quantity_delta) > i.ordered_quantity
    )
    UNION ALL
    SELECT 'customer lines with shipments above ordered quantity', COUNT(*)
    FROM (
        SELECT i.customer_order_item_id
        FROM customer_order_items i JOIN inventory_transactions t USING (customer_order_item_id)
        GROUP BY i.customer_order_item_id HAVING SUM(-t.quantity_delta) > i.ordered_quantity
    )
    UNION ALL
    SELECT 'negative end-of-day inventory balances', COUNT(*) FROM balances WHERE closing_units < 0
)
SELECT rule, violations FROM issues WHERE violations > 0;
