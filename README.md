# Supply Chain & Operations Analytics

Analyze supplier delivery and sourcing exposure, inventory availability and turnover, procurement spending, and warehouse fulfillment from a single SQLite snapshot. The tool produces ten CSV reports for operations, procurement, and inventory planning teams.

## Run the system

Use Python 3.9 or later with SQLite 3.37 or later. Run commands from the repository root. The system uses the Python standard library and runs offline.

```sh
python3 main.py
python3 -m unittest discover -s tests -v
```

The default run builds `data/supply_chain.sqlite3` and writes the ten CSVs to `reports/`. It uses seed 42 to simulate January through December 2025 with 50 suppliers, 500 products, five warehouses, and 10,000 customer orders. All default-run entities and transactions are fictional. Repeating the same seed and settings on the same runtime produces the same results.

The runner initializes the schema, loads one snapshot, checks SQLite integrity and foreign keys, then applies cross-table business validation in SQL. It executes every report before publishing any output. A successful rerun replaces the named reports and the SQLite snapshot created by this tool. Use distinct destinations for runs that need separate outputs.

```sh
python3 main.py --help
python3 main.py --start-date 2025-10-01 --end-date 2025-12-31
python3 main.py --seed 73 --database data/seed-73.sqlite3 --output-dir reports/seed-73
```

The default reporting dates come from the dataset. Date options are inclusive. If a request extends beyond the observation window, the runner uses the overlap and sets `report_period_complete` to `0`. A period with no overlap produces an error. Every CSV includes its data source, currency, and effective reporting dates. Empty metric cells represent SQL `NULL`, such as an inapplicable rate or an unavailable milestone. Zero represents a measured zero or a count of eligible records with no activity.

## Database architecture

Suppliers, products, and warehouses hold reference data. Purchase and customer orders use separate header and line tables. A purchase line can have multiple receipt transactions. A customer order can have multiple shipments, with one inventory issue per customer line on each shipment. Each inventory transaction tracks one SKU at one warehouse. A separate metadata row declares the source, currency, and observation dates.

The [schema](sql/schema.sql) uses strict types, primary and foreign keys, uniqueness constraints, and indexes on dates, stock positions, and order links. [Source views](sql/views.sql) expose demand, shipment lines, receipts, and inventory balance intervals. [Reporting views](sql/reporting.sql) add the cutoff and assumptions per connection. [Business validation](sql/validation.sql) rejects orphaned or empty orders, mismatched ledger links, quantity overruns, negative closing stock, and inconsistent dates. The Python modules in `supply_chain/` handle dataset loading, validation orchestration, and CSV writing. Business metrics live in SQL.

```mermaid
erDiagram
    SUPPLIERS ||--o{ PURCHASE_ORDERS : supplies
    WAREHOUSES ||--o{ PURCHASE_ORDERS : receives
    WAREHOUSES ||--o{ CUSTOMER_ORDERS : fulfills
    PURCHASE_ORDERS ||--|{ PURCHASE_ORDER_ITEMS : contains
    CUSTOMER_ORDERS ||--|{ CUSTOMER_ORDER_ITEMS : contains
    CUSTOMER_ORDERS ||--o{ SHIPMENTS : dispatches_in
    PRODUCTS ||--o{ PURCHASE_ORDER_ITEMS : purchased_as
    PRODUCTS ||--o{ CUSTOMER_ORDER_ITEMS : requested_as
    WAREHOUSES ||--o{ INVENTORY_TRANSACTIONS : records
    PRODUCTS ||--o{ INVENTORY_TRANSACTIONS : moves
    PURCHASE_ORDER_ITEMS o|--o{ INVENTORY_TRANSACTIONS : links_receipts
    CUSTOMER_ORDER_ITEMS o|--o{ INVENTORY_TRANSACTIONS : links_issues
    SHIPMENTS o|--|{ INVENTORY_TRANSACTIONS : links_issues

    SUPPLIERS {
        int supplier_id PK
        text supplier_name UK
    }
    PRODUCTS {
        int product_id PK
        text sku UK
        text category
        int standard_cost_cents
    }
    WAREHOUSES {
        int warehouse_id PK
        text warehouse_name UK
    }
    PURCHASE_ORDERS {
        int purchase_order_id PK
        int supplier_id FK
        int warehouse_id FK
        text ordered_on
        text promised_on
    }
    PURCHASE_ORDER_ITEMS {
        int purchase_order_item_id PK
        int purchase_order_id FK
        int product_id FK
        int ordered_quantity
        int unit_cost_cents
    }
    CUSTOMER_ORDERS {
        int customer_order_id PK
        int warehouse_id FK
        text ordered_on
        text promised_on
    }
    CUSTOMER_ORDER_ITEMS {
        int customer_order_item_id PK
        int customer_order_id FK
        int product_id FK
        int ordered_quantity
    }
    SHIPMENTS {
        int shipment_id PK
        int customer_order_id FK
        text shipped_on
        text delivered_on
        int freight_cost_cents
    }
    INVENTORY_TRANSACTIONS {
        int inventory_transaction_id PK
        int warehouse_id FK
        int product_id FK
        int purchase_order_item_id FK
        int customer_order_item_id FK
        int shipment_id FK
        text transaction_date
        text transaction_type
        int quantity_delta
    }
    DATASET_METADATA {
        text source PK
        text observed_from
        text observed_through
        text currency_code
    }
```

## Analytical methodology

Placement cohorts group orders by their order dates. Activity reports group receipts and dispatches by the dates they occurred, including activity from earlier orders. Cutoff metrics use the facts known by the effective report end. Promise metrics exclude orders cancelled by that cutoff and orders whose promised date has yet to arrive. A promised date on the cutoff day counts as due.

| Report | Grain and calculation |
| --- | --- |
| [01 Supplier performance](sql/reports/01_supplier_performance.sql) | One row per supplier. On-time reliability is due purchase lines fully received by their promised date divided by due lines. Unit fill is units received by cutoff on due lines divided by units ordered on those lines. Lead time averages the calendar days from placement to the final receipt for completed lines in the placement cohort. |
| [02 Inventory efficiency](sql/reports/02_inventory_efficiency.sql) | One row per tracked warehouse and SKU. The SQL weights each end-of-day balance by the calendar days it applied. Turnover divides outbound standard-cost consumption by average inventory value. Days inventory outstanding divides inventory value-days by outbound standard-cost consumption. A stockout day has a zero closing balance. Consecutive zero days count as one episode, including an episode carried into the period. |
| [03 ABC classification](sql/reports/03_abc_classification.sql) | One row per SKU across the network. Consumption value is shipped units times standard cost. The 365-day run rate scales observed value by `365 / observed report days`. SKUs rank by value, with product ID breaking ties. Class A starts below 80% of prior cumulative value and B below 95%. The SKU that crosses a cutoff stays in the class it started in. C covers the remaining positive value, and N marks zero value. |
| [04 Procurement spending](sql/reports/04_procurement_spend.sql) | One row per active calendar month, supplier, and category. Ordered commitments use placement dates and exclude cancellations known by the month cutoff. Receipt spending uses receipt dates and PO unit prices, including partial receipts and legacy commitments within the snapshot. Distinct PO counts can include the same PO in multiple category or receipt-month groups. |
| [05 Order fulfillment](sql/reports/05_order_fulfillment.sql) | One row per warehouse for the placement cohort. An order is on time when all units reach the customer by its promise date. The denominator is all due, uncancelled orders. First dispatch, full dispatch, and full delivery times average calendar days among orders that reached each milestone. |
| [06 Warehouse bottlenecks](sql/reports/06_warehouse_bottlenecks.sql) | One row per warehouse. Compares inbound and outbound volume, late receipt units, first-dispatch SLA misses, and cutoff dispatch backlog. An order qualifies for the first-dispatch SLA once it ships or reaches the allowed number of days. A dispatch on the SLA day qualifies as on time. Backlog includes earlier placement dates within the snapshot, and rank uses the count of due orders still awaiting units. |
| [07 Demand trends](sql/reports/07_demand_trends.sql) | One row per month and SKU. Gross requested units include later cancellations. Missing product-month activity is zero-filled. Month-over-month change requires two complete months, and percentage change requires nonzero prior demand. The trailing average requires three consecutive complete months. |
| [08 Replenishment](sql/reports/08_replenishment.sql) | One row per tracked warehouse and SKU at cutoff. Trailing uncancelled demand is divided by observed days since the later of the lookback start and pair activation. Lead time averages recently completed local PO lines, then falls back to network history for the SKU and finally the configured default. Inventory position is on-hand plus outstanding PO units minus unshipped customer units. The reorder point multiplies daily demand by the sum of lead days and safety days, then rounds up. The target also includes review days. At or below the reorder point, the recommendation brings position to target in whole units. |
| [09 Supplier concentration](sql/reports/09_supplier_concentration.sql) | One row per received SKU and supplier, with a row for each SKU without receipts. Unit share determines supplier rank and dependency status. The Herfindahl–Hirschman Index (HHI) is 10,000 times the sum of squared unit shares. Spending shares use merchandise value. Single-source products have one observed supplier. Multi-source products are concentrated when the largest unit share meets the configured threshold. |
| [10 Warehouse cost and efficiency](sql/reports/10_warehouse_cost_efficiency.sql) | One row per warehouse. Estimated operating cost adds recorded outbound freight, modeled handling per shipment and unit, and carrying cost on observed standard-cost inventory value-days. Carrying cost uses the annual rate divided by 365. Comparisons include estimated cost per shipped unit, cost per distinct order shipped, daily unit throughput, and rank by rounded cost per unit. Missing freight leaves the estimated total and cost rank blank. |

Inventory exposure starts at each pair’s first inventory event, purchase line, or customer line. The opening movement establishes stock at the beginning of the observation window. Each subsequent closing balance includes all movements dated that day. Monthly reports include covered days and a complete-month flag. Product and warehouse rates with undefined denominators return blank cells.

### Reporting assumptions

Pass `--config` a JSON object containing any overrides. For example, save this object as `imports/assumptions.json`.

```json
{
  "demand_lookback_days": 90,
  "safety_stock_days": 7,
  "annual_carrying_rate": 0.25,
  "handling_per_shipment_cents": 200
}
```

```sh
python3 main.py --start-date 2025-07-01 --end-date 2025-12-31 --config imports/assumptions.json
```

| Setting | Default | Meaning |
| --- | ---: | --- |
| `processing_sla_days` | 2 | Whole calendar days allowed before first dispatch |
| `demand_lookback_days` | 56 | Whole calendar days of requested demand ending at the cutoff |
| `lead_time_lookback_days` | 180 | Whole calendar days in which PO lines must have completed |
| `default_lead_time_days` | 10 | Fallback lead time |
| `safety_stock_days` | 5 | Days of demand added to lead-time coverage |
| `replenishment_review_days` | 14 | Days of demand added to the order-up-to target |
| `concentration_share_threshold` | 0.60 | Largest unit share that flags a multi-source SKU |
| `annual_carrying_rate` | 0.22 | Annual carrying cost as a share of inventory value |
| `handling_per_shipment_cents` | 180 | Modeled handling charge per dispatch |
| `handling_per_unit_cents` | 25 | Modeled handling charge per shipped unit |

All values are nonnegative and finite. Share and rate settings are fractions from 0 to 1. Lookbacks accept whole days from 1 to 36,500. Handling charges use whole cents. Replenishment lookbacks can reach before the requested report start, up to the history covered by the snapshot.

### Example SQL

Query a saved snapshot for monthly received merchandise spend by category. The receipt view exposes PO-price value and event dates.

```sql
SELECT date(r.received_on, 'start of month') AS month_start,
       p.category,
       SUM(r.received_units) AS units_received,
       SUM(r.merchandise_cost_cents) AS received_spend_cents
FROM v_purchase_receipts r
JOIN products p USING (product_id)
GROUP BY month_start, p.category
ORDER BY month_start, p.category;
```

To execute any report directly, configure the reporting context on the same SQLite connection. This example retrieves July–December fulfillment figures using the standard library.

```python
from contextlib import closing

from supply_chain.database import connect
from supply_chain.reporting import Assumptions, REPORT_DIR, configure_reports

with closing(connect("data/supply_chain.sqlite3")) as db:
    configure_reports(db, Assumptions(), "2025-07-01", "2025-12-31")
    sql = (REPORT_DIR / "05_order_fulfillment.sql").read_text(encoding="utf-8")
    for row in db.execute(sql):
        print(row["warehouse_name"], row["on_time_delivery_pct"])
```

## Findings from the fictional dataset

These figures use seed 42, default assumptions, and the full 2025 reporting period.

- **Supplier performance.** Receipts totaled $2,098,265.67 at PO unit prices. Of 4,842 due purchase lines, 3,121 arrived in full by the promise date (64.46%). By year end, 49,595 of 50,692 due units had arrived (97.84% fill).
- **Inventory and sourcing.** Out of 2,500 warehouse–SKU pairs, 1,525 experienced at least one zero closing balance, totaling 2,877 stockout episodes. The 153 class-A SKUs represented 80.1% of outbound standard-cost value. Of 500 SKUs, 206 had one observed supplier and 249 had multiple suppliers with at least 60% of units from one source.
- **Fulfillment and bottlenecks.** The network delivered 5,635 of 9,695 due customer orders in full and on time (58.12%). Fictional Summit DC had the highest first-dispatch SLA miss rate at 36.33%. Fictional Bay DC had the largest overdue dispatch backlog with 21 orders at cutoff.
- **Demand and replenishment.** October gross demand peaked at 6,736 units, compared with 4,494 in September. At year end the model recommended a combined 813 units across 124 warehouse–SKU pairs.
- **Warehouse costs.** Fictional Prairie DC had the lowest modeled cost per shipped unit at $4.52 and shipped 40.02 units per calendar day. Fictional Ridge DC had the highest modeled cost per shipped unit at $6.38.

## Import real-world data

Map extracts from purchasing, order management, and inventory systems into the canonical CSVs below. Place the files in an ignored directory such as `imports/live/`. Run the same SQL reports with separate output destinations.

```sh
python3 main.py --input-dir imports/live --database data/live.sqlite3 --output-dir reports/live
```

All ten files are required. Use UTF-8, a header with the exact column names in any order, and one row per record. A file can be header-only when it has no rows. IDs are stable positive integers. Use `YYYY-MM-DD` calendar dates and integer quantities. Leave optional fields empty. Store monetary amounts as integer hundredths of the currency named in `dataset_metadata.csv`. For example, `1250` means USD 12.50 in a USD snapshot.

| CSV file | Header |
| --- | --- |
| `dataset_metadata.csv` | `source,observed_from,observed_through,currency_code` |
| `suppliers.csv` | `supplier_id,supplier_name,region` |
| `products.csv` | `product_id,sku,product_name,category,standard_cost_cents` |
| `warehouses.csv` | `warehouse_id,warehouse_name,region` |
| `purchase_orders.csv` | `purchase_order_id,supplier_id,warehouse_id,ordered_on,promised_on,cancelled_on` |
| `purchase_order_items.csv` | `purchase_order_item_id,purchase_order_id,product_id,ordered_quantity,unit_cost_cents` |
| `customer_orders.csv` | `customer_order_id,warehouse_id,ordered_on,promised_on,cancelled_on` |
| `customer_order_items.csv` | `customer_order_item_id,customer_order_id,product_id,ordered_quantity` |
| `shipments.csv` | `shipment_id,customer_order_id,shipped_on,delivered_on,carrier,freight_cost_cents` |
| `inventory_transactions.csv` | `inventory_transaction_id,warehouse_id,product_id,transaction_date,transaction_type,quantity_delta,purchase_order_item_id,customer_order_item_id,shipment_id` |

1. Write one metadata row with `source=imported`, inclusive observation dates, and one three-letter uppercase currency code. Set the window to cover the source orders and movements needed for the analysis. Promised dates may extend beyond observation.
2. Map each order to one warehouse and one line per SKU. Preserve actual order, promise, and cancellation dates. Use blank `cancelled_on` for uncancelled orders, blank `delivered_on` when delivery is unconfirmed by cutoff, and blank `freight_cost_cents` for unavailable freight. Each shipment requires at least one issue. Multiple packages with different delivery dates can use separate shipment IDs.
3. Create one `OPENING` transaction for each carried-in stock position on `observed_from`, including explicit zero balances where observation starts with zero stock. Use signed nonzero `ADJUSTMENT` units for stock corrections. Leave all order and shipment references blank on opening and adjustment rows.
4. Load positive `RECEIPT` units with a purchase-order-item ID and leave the customer-item and shipment IDs blank. Load negative `ISSUE` units with a customer-order-item ID and shipment ID and leave the purchase-item ID blank. Match the product and warehouse on each linked movement. Issue dates must equal the dispatch date. Total receipts or issues must stay within each line’s ordered quantity.
5. Run the import and resolve any reported validation failures at the source. Use the same date flags and JSON assumptions as for the fictional snapshot.

## Limitations and assumptions

- The snapshot uses day-level dates, calendar-day SLAs, and closing inventory. Intra-day stockouts and holiday or work-shift effects fall outside these metrics. Stockout days show zero availability rather than lost sales.
- Purchase and customer orders belong to one warehouse each. Cancellation is at the whole-order level before any receipt or shipment. Partial closures, returns, transfers, and cross-warehouse orders need source-system mapping. An order placed before the observation window must be included by extending the window to its placement date and supplying the corresponding history.
- The model uses a single currency and a fixed standard cost per SKU. Receipt spending excludes taxes, duties, and inbound freight. The operating cost estimate includes modeled handling and carrying plus recorded outbound freight. It excludes procurement spend and other expenses such as rent and depreciation.
- Missing delivery dates represent unconfirmed deliveries and reduce reported on-time performance if the orders are due. Reported time averages describe orders and lines with observed milestones. Figures for incomplete months reflect only covered days.
- Replenishment is a planning estimate. It assumes trailing demand and historical lead time are representative, outstanding PO quantities remain available, and safety stock can be modeled as days of demand. Past-due PO balances count as incoming. Pack sizes, minimum buys, supplier capacity, and service-level targets require separate decisions. Observed sourcing shares describe historical dependency and may differ from contracted supplier options.
