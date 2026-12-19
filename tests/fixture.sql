-- Hand-calculated fictional fixture. Intake, dispatch and delivery differ on purpose.
INSERT INTO dataset_metadata VALUES ('synthetic', '2025-01-01', '2025-04-15', 'USD');
INSERT INTO suppliers VALUES (1, 'Supplier one', 'North'), (2, 'Supplier two', 'South'), (3, 'Idle supplier', 'West');
INSERT INTO products VALUES
    (1, 'SKU1', 'Fastener', 'Fasteners', 100),
    (2, 'SKU2', 'Container', 'Packaging', 500),
    (3, 'SKU3', 'Spare', 'Fasteners', 200),
    (4, 'SKU4', 'Sample', 'Packaging', 0),
    (5, 'SKU5', 'New item', 'Fasteners', 150);
INSERT INTO warehouses VALUES (1, 'Main', 'North'), (2, 'Remote', 'West'), (3, 'Idle', 'South');
INSERT INTO purchase_orders VALUES
    (1, 1, 1, '2025-01-01', '2025-01-04', NULL),
    (2, 2, 1, '2025-01-02', '2025-01-05', NULL),
    (3, 1, 2, '2025-01-07', '2025-01-12', NULL),
    (4, 2, 1, '2025-04-11', '2025-04-20', NULL),
    (5, 2, 1, '2025-01-11', '2025-01-20', '2025-01-12'),
    (6, 1, 1, '2025-01-27', '2025-02-02', NULL);
INSERT INTO purchase_order_items VALUES
    (1, 1, 1, 10, 120), (2, 1, 2, 4, 400), (3, 2, 1, 10, 130), (4, 3, 2, 8, 450),
    (5, 4, 1, 8, 140), (6, 5, 3, 9, 200), (7, 6, 1, 2, 150);

INSERT INTO customer_orders VALUES
    (1, 1, '2025-01-01', '2025-01-05', NULL),
    (2, 1, '2025-01-03', '2025-01-05', NULL),
    (3, 1, '2025-01-05', '2025-01-08', NULL),
    (4, 1, '2025-01-06', '2025-01-09', '2025-01-07'),
    (5, 1, '2025-04-14', '2025-04-20', NULL),
    (6, 2, '2025-02-15', '2025-02-21', NULL),
    (7, 1, '2025-03-10', '2025-03-15', NULL),
    (8, 1, '2025-04-10', '2025-04-15', NULL),
    (9, 1, '2025-03-01', '2025-03-05', NULL),
    (10, 2, '2025-02-08', '2025-02-14', NULL),
    (11, 1, '2025-04-15', '2025-04-15', NULL);
INSERT INTO customer_order_items VALUES
    (1, 1, 1, 5), (2, 1, 2, 2), (3, 2, 1, 3), (4, 3, 1, 4), (5, 4, 1, 9), (6, 5, 1, 4),
    (7, 6, 2, 3), (8, 7, 1, 2), (9, 8, 3, 7), (10, 9, 4, 1), (11, 10, 1, 1), (12, 11, 5, 2);
INSERT INTO shipments VALUES
    (1, 1, '2025-01-02', '2025-01-04', 'Test carrier', 100),
    (2, 1, '2025-01-04', '2025-01-06', 'Test carrier', 120),
    (3, 2, '2025-01-03', '2025-01-05', 'Test carrier', 110),
    (4, 3, '2025-01-06', '2025-01-07', 'Test carrier', 90),
    (5, 6, '2025-02-17', '2025-02-20', 'Test carrier', 100),
    (6, 7, '2025-03-11', NULL, 'Test carrier', NULL),
    (7, 9, '2025-03-02', '2025-03-04', 'Test carrier', 100),
    (8, 10, '2025-02-10', '2025-02-14', 'Test carrier', 100);

INSERT INTO inventory_transactions VALUES
    (1, 1, 1, '2025-01-01', 'OPENING', 4, NULL, NULL, NULL),
    (2, 1, 2, '2025-01-01', 'OPENING', 0, NULL, NULL, NULL),
    (3, 2, 3, '2025-01-01', 'OPENING', 3, NULL, NULL, NULL),
    (4, 1, 4, '2025-01-01', 'OPENING', 1, NULL, NULL, NULL),
    (5, 2, 1, '2025-01-01', 'OPENING', 1, NULL, NULL, NULL),
    (6, 1, 1, '2025-01-03', 'RECEIPT', 6, 1, NULL, NULL),
    (7, 1, 1, '2025-01-06', 'RECEIPT', 4, 1, NULL, NULL),
    (8, 1, 2, '2025-01-04', 'RECEIPT', 4, 2, NULL, NULL),
    (9, 1, 1, '2025-01-05', 'RECEIPT', 5, 3, NULL, NULL),
    (10, 2, 2, '2025-01-10', 'RECEIPT', 8, 4, NULL, NULL),
    (11, 1, 1, '2025-02-01', 'RECEIPT', 2, 7, NULL, NULL),
    (12, 1, 1, '2025-01-02', 'ISSUE', -4, NULL, 1, 1),
    (13, 1, 1, '2025-01-04', 'ISSUE', -1, NULL, 1, 2),
    (14, 1, 2, '2025-01-04', 'ISSUE', -2, NULL, 2, 2),
    (15, 1, 1, '2025-01-03', 'ISSUE', -3, NULL, 3, 3),
    (16, 1, 1, '2025-01-06', 'ISSUE', -2, NULL, 4, 4),
    (17, 2, 2, '2025-02-17', 'ISSUE', -3, NULL, 7, 5),
    (18, 1, 1, '2025-03-11', 'ISSUE', -2, NULL, 8, 6),
    (19, 1, 4, '2025-03-02', 'ISSUE', -1, NULL, 10, 7),
    (20, 2, 1, '2025-02-10', 'ISSUE', -1, NULL, 11, 8),
    (21, 1, 1, '2025-01-08', 'ADJUSTMENT', -9, NULL, NULL, NULL),
    (22, 1, 1, '2025-01-09', 'ADJUSTMENT', 1, NULL, NULL, NULL),
    (23, 1, 1, '2025-01-09', 'ADJUSTMENT', -1, NULL, NULL, NULL);
