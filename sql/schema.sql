CREATE TABLE dataset_metadata (
    -- Exactly one row, with inclusive dates for the known observation window.
    source TEXT NOT NULL PRIMARY KEY CHECK (source IN ('synthetic', 'imported')),
    observed_from TEXT NOT NULL CHECK (date(observed_from, '+0 days') IS observed_from AND length(observed_from) = 10),
    observed_through TEXT NOT NULL CHECK (date(observed_through, '+0 days') IS observed_through AND length(observed_through) = 10),
    currency_code TEXT NOT NULL CHECK (currency_code GLOB '[A-Z][A-Z][A-Z]'),
    CHECK (observed_through >= observed_from)
) STRICT;

CREATE UNIQUE INDEX one_dataset ON dataset_metadata ((1));

CREATE TABLE suppliers (
    supplier_id INTEGER PRIMARY KEY CHECK (supplier_id > 0),
    supplier_name TEXT NOT NULL UNIQUE CHECK (trim(supplier_name) <> ''),
    region TEXT NOT NULL CHECK (trim(region) <> '')
) STRICT;

CREATE TABLE products (
    product_id INTEGER PRIMARY KEY CHECK (product_id > 0),
    sku TEXT NOT NULL UNIQUE CHECK (trim(sku) <> ''),
    product_name TEXT NOT NULL CHECK (trim(product_name) <> ''),
    category TEXT NOT NULL CHECK (trim(category) <> ''),
    standard_cost_cents INTEGER NOT NULL CHECK (standard_cost_cents >= 0)
) STRICT;

CREATE TABLE warehouses (
    warehouse_id INTEGER PRIMARY KEY CHECK (warehouse_id > 0),
    warehouse_name TEXT NOT NULL UNIQUE CHECK (trim(warehouse_name) <> ''),
    region TEXT NOT NULL CHECK (trim(region) <> '')
) STRICT;

CREATE TABLE purchase_orders (
    purchase_order_id INTEGER PRIMARY KEY CHECK (purchase_order_id > 0),
    supplier_id INTEGER NOT NULL REFERENCES suppliers,
    warehouse_id INTEGER NOT NULL REFERENCES warehouses,
    ordered_on TEXT NOT NULL CHECK (date(ordered_on, '+0 days') IS ordered_on AND length(ordered_on) = 10),
    promised_on TEXT NOT NULL CHECK (date(promised_on, '+0 days') IS promised_on AND length(promised_on) = 10),
    cancelled_on TEXT CHECK (date(cancelled_on, '+0 days') IS cancelled_on AND length(cancelled_on) = 10),
    CHECK (promised_on >= ordered_on),
    CHECK (cancelled_on IS NULL OR cancelled_on >= ordered_on)
) STRICT;

CREATE TABLE purchase_order_items (
    purchase_order_item_id INTEGER PRIMARY KEY CHECK (purchase_order_item_id > 0),
    purchase_order_id INTEGER NOT NULL REFERENCES purchase_orders,
    product_id INTEGER NOT NULL REFERENCES products,
    ordered_quantity INTEGER NOT NULL CHECK (ordered_quantity > 0),
    unit_cost_cents INTEGER NOT NULL CHECK (unit_cost_cents >= 0),
    UNIQUE (purchase_order_id, product_id)
) STRICT;

CREATE TABLE customer_orders (
    customer_order_id INTEGER PRIMARY KEY CHECK (customer_order_id > 0),
    warehouse_id INTEGER NOT NULL REFERENCES warehouses,
    ordered_on TEXT NOT NULL CHECK (date(ordered_on, '+0 days') IS ordered_on AND length(ordered_on) = 10),
    promised_on TEXT NOT NULL CHECK (date(promised_on, '+0 days') IS promised_on AND length(promised_on) = 10),
    cancelled_on TEXT CHECK (date(cancelled_on, '+0 days') IS cancelled_on AND length(cancelled_on) = 10),
    CHECK (promised_on >= ordered_on),
    CHECK (cancelled_on IS NULL OR cancelled_on >= ordered_on)
) STRICT;

CREATE TABLE customer_order_items (
    customer_order_item_id INTEGER PRIMARY KEY CHECK (customer_order_item_id > 0),
    customer_order_id INTEGER NOT NULL REFERENCES customer_orders,
    product_id INTEGER NOT NULL REFERENCES products,
    ordered_quantity INTEGER NOT NULL CHECK (ordered_quantity > 0),
    UNIQUE (customer_order_id, product_id)
) STRICT;

CREATE TABLE shipments (
    shipment_id INTEGER PRIMARY KEY CHECK (shipment_id > 0),
    customer_order_id INTEGER NOT NULL REFERENCES customer_orders,
    shipped_on TEXT NOT NULL CHECK (date(shipped_on, '+0 days') IS shipped_on AND length(shipped_on) = 10),
    delivered_on TEXT CHECK (date(delivered_on, '+0 days') IS delivered_on AND length(delivered_on) = 10),
    carrier TEXT NOT NULL CHECK (trim(carrier) <> ''),
    freight_cost_cents INTEGER CHECK (freight_cost_cents >= 0),
    CHECK (delivered_on IS NULL OR delivered_on >= shipped_on)
) STRICT;

CREATE TABLE inventory_transactions (
    inventory_transaction_id INTEGER PRIMARY KEY CHECK (inventory_transaction_id > 0),
    warehouse_id INTEGER NOT NULL REFERENCES warehouses,
    product_id INTEGER NOT NULL REFERENCES products,
    transaction_date TEXT NOT NULL CHECK (date(transaction_date, '+0 days') IS transaction_date AND length(transaction_date) = 10),
    transaction_type TEXT NOT NULL CHECK (transaction_type IN ('OPENING', 'ADJUSTMENT', 'RECEIPT', 'ISSUE')),
    quantity_delta INTEGER NOT NULL,
    purchase_order_item_id INTEGER REFERENCES purchase_order_items,
    customer_order_item_id INTEGER REFERENCES customer_order_items,
    shipment_id INTEGER REFERENCES shipments,
    CHECK (
        (transaction_type IN ('OPENING', 'ADJUSTMENT')
            AND purchase_order_item_id IS NULL AND customer_order_item_id IS NULL AND shipment_id IS NULL
            AND ((transaction_type = 'OPENING' AND quantity_delta >= 0)
                 OR (transaction_type = 'ADJUSTMENT' AND quantity_delta <> 0)))
        OR (transaction_type = 'RECEIPT' AND quantity_delta > 0 AND purchase_order_item_id IS NOT NULL
            AND customer_order_item_id IS NULL AND shipment_id IS NULL)
        OR (transaction_type = 'ISSUE' AND quantity_delta < 0 AND purchase_order_item_id IS NULL
            AND customer_order_item_id IS NOT NULL AND shipment_id IS NOT NULL)
    ),
    UNIQUE (shipment_id, customer_order_item_id)
) STRICT;

CREATE UNIQUE INDEX one_opening_per_stock_pair
    ON inventory_transactions (warehouse_id, product_id) WHERE transaction_type = 'OPENING';
CREATE INDEX purchase_orders_by_date ON purchase_orders (ordered_on);
CREATE INDEX purchase_orders_by_supplier ON purchase_orders (supplier_id);
CREATE INDEX purchase_orders_by_warehouse ON purchase_orders (warehouse_id);
CREATE INDEX purchase_items_by_product ON purchase_order_items (product_id);
CREATE INDEX customer_orders_by_warehouse_date ON customer_orders (warehouse_id, ordered_on);
CREATE INDEX customer_orders_by_date ON customer_orders (ordered_on);
CREATE INDEX customer_items_by_product ON customer_order_items (product_id);
CREATE INDEX shipments_by_order ON shipments (customer_order_id);
CREATE INDEX shipments_by_date ON shipments (shipped_on);
CREATE INDEX inventory_by_stock_pair_date ON inventory_transactions (warehouse_id, product_id, transaction_date);
CREATE INDEX inventory_by_type_date ON inventory_transactions (transaction_type, transaction_date);
CREATE INDEX inventory_by_purchase_item ON inventory_transactions (purchase_order_item_id, transaction_date)
    WHERE purchase_order_item_id IS NOT NULL;
CREATE INDEX inventory_by_customer_item ON inventory_transactions (customer_order_item_id, transaction_date)
    WHERE customer_order_item_id IS NOT NULL;
