import csv
import sqlite3
import subprocess
import sys
import tempfile
import unittest
from collections import Counter
from pathlib import Path

from supply_chain.database import TABLES, connect, initialize, validate
from supply_chain.reporting import Assumptions, REPORT_DIR, configure_reports

FIXTURE = Path(__file__).with_name("fixture.sql").read_text(encoding="utf-8")
MAIN = Path(__file__).resolve().parents[1] / "main.py"


class AnalyticsTests(unittest.TestCase):
    def setUp(self):
        self.connection = connect(":memory:")
        self.addCleanup(self.connection.close)
        initialize(self.connection)
        self.connection.executescript(FIXTURE)
        validate(self.connection)

    def context(self, start=None, end=None, **assumptions):
        return configure_reports(self.connection, Assumptions(**assumptions), start, end)

    def report(self, number):
        path, = REPORT_DIR.glob(f"{number:02d}_*.sql")
        return [dict(row) for row in self.connection.execute(path.read_text(encoding="utf-8"))]

    def find(self, rows, **criteria):
        row, = [row for row in rows if all(row[key] == value for key, value in criteria.items())]
        return row

    def expect(self, row, **values):
        for key, value in values.items():
            with self.subTest(column=key):
                self.assertEqual(row[key], value)

    def test_supplier_maturity_partial_receipts_and_completion_lead_time(self):
        self.context()
        report = self.report(1)
        self.expect(self.find(report, supplier_id=1), due_lines=4, on_time_complete_lines=3,
                    on_time_pct=75.0, due_ordered_units=24, due_unit_fill_pct=100.0, average_complete_lead_days=4.0)
        self.expect(self.find(report, supplier_id=2), ordered_lines=2, due_lines=1,
                    due_received_units=5, due_unit_fill_pct=50.0, average_complete_lead_days=None)
        self.expect(self.find(report, supplier_id=3), purchase_orders=0, on_time_pct=None, due_unit_fill_pct=None)

    def test_inventory_weighted_balance_stockout_episodes_and_dio(self):
        self.context()
        report = self.report(2)
        self.expect(self.find(report, warehouse_id=1, product_id=1), tracked_days=105, ending_units=0,
                    consumed_units=12, average_on_hand_units=1.05, average_inventory_value_cents=104.76,
                    period_turnover=11.4545, days_inventory_outstanding=9.17, stockout_days=61, stockout_episodes=3)
        self.expect(self.find(report, warehouse_id=1, product_id=4), period_turnover=None,
                    days_inventory_outstanding=None)
        self.expect(self.find(report, warehouse_id=1, product_id=5), tracked_days=1, stockout_days=1)

    def test_carry_in_zero_run_and_inclusive_one_day_window(self):
        self.context(start="2025-01-09", end="2025-01-09")
        self.expect(self.find(self.report(2), warehouse_id=1, product_id=1), tracked_days=1, ending_units=0,
                    stockout_days=1, stockout_episodes=1)

    def test_abc_value_rank_threshold_and_annualization(self):
        # Make the first ranked product exactly 80% of value. The next moves into B.
        self.connection.execute("UPDATE products SET standard_cost_cents = 208 WHERE product_id = 2")
        self.connection.execute("UPDATE products SET standard_cost_cents = 20 WHERE product_id = 1")
        self.context()
        report = self.report(3)
        self.expect(report[0], product_id=2, value_rank=1, period_value_cents=1040, abc_class="A", cumulative_pct=80.0,
                    annualized_consumption_value_cents=3615.24)
        self.expect(report[1], product_id=1, value_rank=2, period_value_cents=260, abc_class="B", cumulative_pct=100.0)
        self.expect(self.find(report, product_id=4), consumed_units=1, period_value_cents=0, abc_class="N")

    def test_spend_dates_cost_basis_and_monthly_cutoffs(self):
        self.context()
        report = self.report(4)
        self.expect(self.find(report, month_start="2025-01-01", supplier_id=1, category="Fasteners"),
                    purchase_orders_placed=2, purchase_orders_received=1, ordered_units=12,
                    ordered_commitment_cents=1500, received_units=10, receipt_spend_cents=1200, is_complete_month=1)
        self.expect(self.find(report, month_start="2025-02-01", supplier_id=1, category="Fasteners"),
                    purchase_orders_placed=0, purchase_orders_received=1, receipt_spend_cents=300)
        self.expect(self.find(report, month_start="2025-04-01", supplier_id=2, category="Fasteners"),
                    covered_days=15, is_complete_month=0, receipt_spend_cents=0)
        self.assertEqual(sum(row["receipt_spend_cents"] for row in report), 7350)

    def test_fulfillment_counts_final_delivery_and_excludes_open_promises(self):
        self.context()
        report = self.report(5)
        self.expect(self.find(report, warehouse_id=1), orders_placed=9, orders_cancelled=1, due_orders=7,
                    on_time_delivered_orders=2, on_time_delivery_pct=28.57, fully_delivered_orders=3,
                    unshipped_orders=4, unshipped_units=15, average_first_dispatch_days=0.8,
                    average_full_dispatch_days=1.25, average_full_delivery_days=3.33)
        self.expect(self.find(report, warehouse_id=3), on_time_delivery_pct=None, average_first_dispatch_days=None)

    def test_historical_cutoff_does_not_read_future_receipts_or_deliveries(self):
        self.context(end="2025-01-05")
        self.expect(self.find(self.report(1), supplier_id=1), completed_lines=1, due_lines=2, due_received_units=10,
                    due_unit_fill_pct=71.43)
        self.expect(self.find(self.report(5), warehouse_id=1), due_orders=2, on_time_delivered_orders=1,
                    fully_delivered_orders=1, average_full_delivery_days=2.0)

    def test_historical_cutoff_does_not_read_future_cancellations(self):
        self.context(end="2025-01-06")
        self.expect(self.find(self.report(5), warehouse_id=1), orders_placed=4, orders_cancelled=0,
                    unshipped_orders=2, unshipped_units=11)

    def test_warehouse_bottlenecks_and_processing_sla(self):
        self.context()
        self.expect(self.find(self.report(6), warehouse_id=1), received_units=21, late_receipt_unit_pct=19.05,
                    first_dispatch_sla_eligible=6, first_dispatch_sla_misses=1, open_dispatch_orders=4,
                    overdue_dispatch_orders=3, fully_dispatched_awaiting_delivery=1,
                    oldest_open_dispatch_days=100, overdue_dispatch_rank=1)

    def test_warehouse_backlog_includes_carry_in_outside_placement_cohort(self):
        self.context(start="2025-04-01")
        self.expect(self.find(self.report(6), warehouse_id=1), open_dispatch_orders=4, overdue_dispatch_orders=3,
                    oldest_open_dispatch_days=100)
        self.expect(self.find(self.report(5), warehouse_id=1), unshipped_orders=3)

    def test_demand_zero_fill_rolling_average_and_partial_months(self):
        self.context(start="2024-12-15", end="2025-04-30")
        report = self.report(7)
        self.expect(self.find(report, product_id=1, month_start="2025-01-01"), requested_units=21)
        self.expect(self.find(report, product_id=1, month_start="2025-02-01"), requested_units=1,
                    month_over_month_pct=-95.24)
        self.expect(self.find(report, product_id=1, month_start="2025-03-01"), requested_units=2,
                    month_over_month_pct=100.0, trailing_3_month_average_units=8.0)
        self.expect(self.find(report, product_id=1, month_start="2025-04-01"), requested_units=4, covered_days=15,
                    is_complete_month=0, month_over_month_pct=None, trailing_3_month_average_units=None)
        self.expect(self.find(report, product_id=5, month_start="2025-03-01"), requested_units=0,
                    previous_month_units=0, month_over_month_pct=None, trailing_3_month_average_units=0.0)

    def test_replenishment_stock_position_lead_fallback_and_rounding(self):
        self.context(start="2025-04-11", demand_lookback_days=30, default_lead_time_days=3,
                     safety_stock_days=2, replenishment_review_days=4)
        report = self.report(8)
        self.expect(self.find(report, warehouse_id=1, product_id=1), recent_units=4, demand_observation_days=30,
                    inbound_units=13, unshipped_units=6, inventory_position=7, lead_time_days=5.0,
                    lead_time_samples=2, lead_time_source="warehouse_sku", recommended_order_units=0)
        self.expect(self.find(report, warehouse_id=1, product_id=3), recent_units=7, inventory_position=-7,
                    safety_stock_units=1, reorder_point_units=2, target_stock_units=3, recommended_order_units=10,
                    lead_time_source="configured_default")
        self.expect(self.find(report, warehouse_id=2, product_id=1), lead_time_source="network_sku", lead_time_samples=2)
        self.expect(self.find(report, warehouse_id=1, product_id=5), demand_observation_days=1,
                    average_daily_demand=2.0, reorder_point_units=10, target_stock_units=18, recommended_order_units=20)

    def test_replenishment_does_not_round_up_exact_integer_targets(self):
        self.context(demand_lookback_days=25, default_lead_time_days=0,
                     safety_stock_days=25, replenishment_review_days=0)
        self.expect(self.find(self.report(8), warehouse_id=1, product_id=3), recent_units=7,
                    demand_observation_days=25, safety_stock_units=7, reorder_point_units=7, target_stock_units=7)

    def test_concentration_unit_and_spend_share_hhi_and_no_receipts(self):
        self.context()
        report = self.report(9)
        self.expect(self.find(report, product_id=1, supplier_id=1), active_suppliers=2, dependency_rank=1,
                    product_unit_share_pct=70.59, product_spend_share_pct=69.77, supplier_network_spend_pct=91.16,
                    unit_hhi=5847.75, dependency_status="CONCENTRATED")
        self.expect(self.find(report, product_id=2, supplier_id=1), active_suppliers=1, unit_hhi=10000.0,
                    dependency_status="SINGLE_SOURCE")
        self.expect(self.find(report, product_id=3), supplier_id=None, unit_hhi=None, dependency_status="NO_RECEIPTS")

    def test_cost_model_counts_split_shipments_once_and_handles_idle_warehouse(self):
        self.context(end="2025-01-07", annual_carrying_rate=0.365,
                     handling_per_shipment_cents=100, handling_per_unit_cents=10)
        report = self.report(10)
        self.expect(self.find(report, warehouse_id=1), shipments=4, orders_shipped=3, shipped_units=12,
                    known_freight_cents=420, modeled_handling_cents=520, modeled_carrying_cents=7.4,
                    estimated_operating_cost_cents=947.4, cost_per_shipped_unit_cents=78.95,
                    cost_per_order_shipped_cents=315.8, unit_cost_rank=1)
        self.expect(self.find(report, warehouse_id=2), modeled_carrying_cents=4.9,
                    cost_per_shipped_unit_cents=None, unit_cost_rank=None)

    def test_missing_freight_prevents_incomplete_cost_comparison(self):
        self.context()
        self.expect(self.find(self.report(10), warehouse_id=1), shipments_missing_freight=1, known_freight_cents=520,
                    estimated_operating_cost_cents=None, cost_per_shipped_unit_cents=None, unit_cost_rank=None)

    def test_validation_rejects_mismatches_over_receipts_and_negative_inventory(self):
        self.connection.execute("UPDATE inventory_transactions SET product_id = 3, quantity_delta = 15 WHERE inventory_transaction_id = 7")
        with self.assertRaisesRegex(ValueError, "mismatched SKU.*receipts above.*negative end-of-day"):
            validate(self.connection)

    def test_schema_rejects_invalid_dates_and_foreign_keys(self):
        with self.assertRaises(sqlite3.IntegrityError):
            self.connection.execute("UPDATE shipments SET delivered_on = '2025-02-30' WHERE shipment_id = 1")
        with self.assertRaises(sqlite3.IntegrityError):
            self.connection.execute("UPDATE shipments SET customer_order_id = 999 WHERE shipment_id = 1")

    def test_csv_import_cli_and_validation_failure_preserve_last_snapshot(self):
        self.connection.execute("UPDATE dataset_metadata SET source = 'imported'")
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            incoming = root / "imports"
            incoming.mkdir()
            for table in TABLES:
                results = self.connection.execute(f"SELECT * FROM {table} ORDER BY 1")
                with (incoming / f"{table}.csv").open("w", encoding="utf-8", newline="") as stream:
                    writer = csv.writer(stream)
                    writer.writerow(column[0] for column in results.description)
                    writer.writerows(results)

            db_path = root / "test.sqlite3"
            report_path = root / "reports"
            command = [sys.executable, str(MAIN), "--input-dir", str(incoming), "--database", str(db_path),
                       "--output-dir", str(report_path), "--start-date", "2024-12-01", "--end-date", "2025-01-07"]
            run = subprocess.run(command, capture_output=True, text=True)
            self.assertEqual(run.returncode, 0, run.stderr)
            self.assertEqual({path.stem for path in report_path.glob("*.csv")}, {path.stem for path in REPORT_DIR.glob("*.sql")})
            sample = report_path / "07_demand_trends.csv"
            with sample.open(encoding="utf-8", newline="") as stream:
                rows = list(csv.DictReader(stream))
            self.assertEqual(len(rows), 5)
            self.assertEqual(Counter(row["dataset_source"] for row in rows), {"imported": 5})
            self.expect(rows[0], report_start="2025-01-01", report_end="2025-01-07", report_period_complete="0")

            previous = {path: path.read_bytes() for path in [db_path, *report_path.glob("*.csv")]}
            with (incoming / "inventory_transactions.csv").open("a", encoding="utf-8") as stream:
                stream.write("24,1,1,2025-01-20,ADJUSTMENT,-999,,,\n")
            run = subprocess.run(command, capture_output=True, text=True)
            self.assertEqual(run.returncode, 1)
            self.assertIn("negative end-of-day inventory balances", run.stderr)
            self.assertEqual({path: path.read_bytes() for path in previous}, previous)


if __name__ == "__main__":
    unittest.main()
