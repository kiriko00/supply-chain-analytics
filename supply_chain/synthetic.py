"""Generate a fictional operating year with deterministic daily stock movements."""

import random
from collections import defaultdict
from dataclasses import dataclass
from datetime import date, timedelta
from itertools import accumulate
from math import ceil, sin, tau

from .database import TABLES

DEFAULT_SEED = 42
YEAR_START = date(2025, 1, 1)
YEAR_END = date(2025, 12, 31)
DAYS = (YEAR_END - YEAR_START).days + 1
ORDER_COUNT = 10_000

# Name, region, order mix, probability of slower processing, base freight cents.
WAREHOUSES = (
    ("Fictional Harbor DC", "Northeast", 0.26, 0.18, 710),
    ("Fictional Prairie DC", "Central", 0.25, 0.13, 575),
    ("Fictional Summit DC", "Mountain", 0.16, 0.35, 790),
    ("Fictional Bay DC", "West", 0.19, 0.20, 715),
    ("Fictional Ridge DC", "Southeast", 0.14, 0.22, 635),
)

# Category, model family, standard cost range in cents, peak demand month.
CATEGORIES = (
    ("Fasteners", "Mounting kit", 90, 680, 5),
    ("Packaging", "Protective carton", 150, 1500, 11),
    ("Material Handling", "Lift accessory", 1200, 14000, 8),
    ("Safety", "Protection kit", 650, 7500, 2),
    ("Maintenance", "Service assembly", 900, 9700, 7),
    ("Electrical", "Control component", 380, 17400, 10),
)


@dataclass
class Stock:
    on_hand: int
    reorder_at: int
    order_up_to: int
    inbound: int = 0
    backlog: int = 0


@dataclass
class Line:
    item_id: int
    product_id: int
    ordered: int
    remaining: int


@dataclass
class Order:
    order_id: int
    warehouse_id: int
    ready_day: int
    lines: list


def iso_day(offset):
    return (YEAR_START + timedelta(days=offset)).isoformat()


def add_row(tables, table, *values):
    row_id = len(tables[table]) + 1
    tables[table].append((row_id, *values))
    return row_id


def make_catalog(tables, rng):
    suppliers = {}
    for index in range(50):
        region = WAREHOUSES[index % len(WAREHOUSES)][1]
        supplier_id = add_row(tables, "suppliers", f"Fictional Supply Co. {index + 1:02d}", region)
        suppliers[supplier_id] = (rng.randint(4, 15), rng.uniform(0.65, 0.97), rng.uniform(0.0, 0.14))

    ranks = list(range(1, 501))
    rng.shuffle(ranks)
    products = {}
    for index, rank in enumerate(ranks, 1):
        category, family, low, high, peak = CATEGORIES[(index - 1) % len(CATEGORIES)]
        cost = rng.randint(low, high)
        product_id = add_row(tables, "products", f"FIC-{index:04d}", f"{family} F{index:04d}", category, cost)
        primary = 1 + (index - 1) % 50
        others = [supplier for supplier in suppliers if supplier != primary]
        backups = rng.sample(others, rng.choices((0, 1, 2), weights=(27, 61, 12))[0])
        products[product_id] = (cost, rank ** -0.68, peak, [primary, *backups])
    for name, region, *_ in WAREHOUSES:
        add_row(tables, "warehouses", name, region)
    return suppliers, products


def make_orders(tables, rng, products):
    weights = [warehouse[2] for warehouse in WAREHOUSES]
    warehouse_ids = range(1, len(WAREHOUSES) + 1)
    product_ids = list(products)
    product_weights = {}
    for month in range(1, 13):
        product_weights[month] = list(accumulate(
            weight * (1 + 0.28 * sin(tau * (month - peak + 3) / 12))
            for _, weight, peak, _ in products.values()
        ))
    days = [YEAR_START + timedelta(days=offset) for offset in range(DAYS)]
    calendar_weights = [
        (0.53 if day.weekday() >= 5 else 1.0) * (1.21 if day.month in (10, 11, 12) else 0.93)
        for day in days
    ]
    order_days = sorted(rng.choices(range(DAYS), weights=calendar_weights, k=ORDER_COUNT))
    new_orders = defaultdict(list)

    for offset in order_days:
        warehouse = rng.choices(warehouse_ids, weights=weights)[0]
        _, _, _, slow_probability, _ = WAREHOUSES[warehouse - 1]
        dispatch_delay = rng.choices((0, 1, 2), weights=(7, 54, 39))[0]
        if rng.random() < slow_probability:
            dispatch_delay += rng.randint(2, 5)
        cancelled = rng.random() < 0.014
        cancelled_on = iso_day(min(offset + 1, DAYS - 1)) if cancelled else None
        promise_delay = rng.choices((4, 5, 6, 8), weights=(22, 38, 30, 10))[0]
        order_id = add_row(tables, "customer_orders", warehouse, iso_day(offset),
                           iso_day(offset + promise_delay), cancelled_on)
        line_count = rng.choices((1, 2, 3, 4), weights=(29, 37, 24, 10))[0]
        selected = {}
        while len(selected) < line_count:
            product = rng.choices(product_ids, cum_weights=product_weights[days[offset].month])[0]
            selected[product] = None
        lines = []
        for product in selected:
            units = rng.randint(9, 28) if rng.random() < 0.025 else rng.choices(
                (1, 2, 3, 4, 5, 6), weights=(32, 29, 20, 10, 6, 3))[0]
            item_id = add_row(tables, "customer_order_items", order_id, product, units)
            lines.append(Line(item_id, product, units, units))
        if not cancelled:
            new_orders[offset].append(Order(order_id, warehouse, offset + dispatch_delay, lines))
    return new_orders


def open_stocks(tables, rng, suppliers, products):
    stock = {}
    popularity_total = sum(price_weight[1] for price_weight in products.values())
    for warehouse, profile in enumerate(WAREHOUSES, 1):
        for product, (_, weight, _, sources) in products.items():
            daily_units = ORDER_COUNT * profile[2] * weight / popularity_total * 5.6 / DAYS
            lead_days = suppliers[sources[0]][0]
            reorder_at = ceil(daily_units * (lead_days + rng.randint(2, 6)))
            order_up_to = reorder_at + max(rng.randint(4, 12), ceil(daily_units * rng.randint(16, 30)))
            on_hand = max(0, order_up_to + rng.randint(-4, 3))
            if rng.random() < 0.02:
                on_hand = 0
            stock[warehouse, product] = Stock(on_hand, reorder_at, order_up_to)
            add_row(tables, "inventory_transactions", warehouse, product, iso_day(0),
                    "OPENING", on_hand, None, None, None)
    return stock


def ship_orders(tables, rng, stock, pending, offset):
    waiting = []
    for order in pending:
        warehouse = order.warehouse_id
        picks = []
        for line in order.lines:
            state = stock[warehouse, line.product_id]
            quantity = min(state.on_hand, line.remaining)
            if quantity:
                state.on_hand -= quantity
                state.backlog -= quantity
                line.remaining -= quantity
                picks.append((line, quantity))
        if picks:
            total_units = sum(quantity for _, quantity in picks)
            delivery_day = offset + rng.choices((1, 2, 3, 4, 6), weights=(18, 35, 30, 13, 4))[0]
            freight = WAREHOUSES[warehouse - 1][4] + 43 * total_units + rng.randint(-85, 170)
            carrier = rng.choice(("Fictional Parcel North", "Fictional Parcel South", "Fictional Ground"))
            shipment_id = add_row(tables, "shipments", order.order_id, iso_day(offset),
                                  iso_day(delivery_day) if delivery_day < DAYS else None, carrier, freight)
            for line, quantity in picks:
                add_row(tables, "inventory_transactions", warehouse, line.product_id, iso_day(offset),
                        "ISSUE", -quantity, None, line.item_id, shipment_id)
        if any(line.remaining for line in order.lines):
            waiting.append(order)
    return waiting


def place_purchases(tables, rng, stock, suppliers, products, receipts, offset):
    purchases = defaultdict(list)
    for (warehouse, product), state in stock.items():
        position = state.on_hand + state.inbound - state.backlog
        if position <= state.reorder_at:
            cost, _, _, sources = products[product]
            supplier = sources[0] if len(sources) == 1 or rng.random() < 0.76 else rng.choice(sources[1:])
            purchases[warehouse, supplier].append((product, state.order_up_to - position, cost))

    for (warehouse, supplier), lines in purchases.items():
        lead, reliability, shortage_probability = suppliers[supplier]
        promised = offset + lead + rng.randint(0, 2)
        po_id = add_row(tables, "purchase_orders", supplier, warehouse, iso_day(offset), iso_day(promised), None)
        delivered_as_promised = rng.random() < reliability
        arrival = max(offset + 1, promised - rng.randint(0, 2)) if delivered_as_promised else promised + rng.randint(1, 8)
        for product, units, standard_cost in lines:
            cost = max(1, round(standard_cost * rng.uniform(0.86, 1.13)))
            item_id = add_row(tables, "purchase_order_items", po_id, product, units, cost)
            stock[warehouse, product].inbound += units
            received = max(1, units - ceil(units * 0.2)) if rng.random() < shortage_probability else units
            if received >= 3 and rng.random() < 0.16:
                first_lot = ceil(received * 0.62)
                receipts[arrival].append((warehouse, product, item_id, first_lot))
                receipts[arrival + rng.randint(1, 5)].append((warehouse, product, item_id, received - first_lot))
            else:
                receipts[arrival].append((warehouse, product, item_id, received))


def load_synthetic(connection, seed=DEFAULT_SEED):
    rng = random.Random(seed)
    tables = {name: [] for name in TABLES}
    tables["dataset_metadata"].append(("synthetic", YEAR_START.isoformat(), YEAR_END.isoformat(), "USD"))
    suppliers, products = make_catalog(tables, rng)
    new_orders = make_orders(tables, rng, products)
    stock = open_stocks(tables, rng, suppliers, products)
    receipts = defaultdict(list)
    ready = defaultdict(list)
    pending = []
    positions = list(stock)

    for offset in range(DAYS):
        for warehouse, product, item_id, units in receipts.pop(offset, ()):
            state = stock[warehouse, product]
            state.on_hand += units
            state.inbound -= units
            add_row(tables, "inventory_transactions", warehouse, product, iso_day(offset),
                    "RECEIPT", units, item_id, None, None)

        for warehouse, product in rng.sample(positions, rng.randrange(4)):
            state = stock[warehouse, product]
            adjustment = rng.choice((-1, 1)) if state.on_hand else 1
            state.on_hand += adjustment
            add_row(tables, "inventory_transactions", warehouse, product, iso_day(offset),
                    "ADJUSTMENT", adjustment, None, None, None)

        for order in new_orders.pop(offset, ()):
            ready[order.ready_day].append(order)
            for line in order.lines:
                stock[order.warehouse_id, line.product_id].backlog += line.ordered
        pending.extend(ready.pop(offset, ()))
        pending = ship_orders(tables, rng, stock, pending, offset)
        place_purchases(tables, rng, stock, suppliers, products, receipts, offset)

    for table, rows in tables.items():
        if rows:
            placeholders = ", ".join("?" for _ in rows[0])
            connection.executemany(f"INSERT INTO {table} VALUES ({placeholders})", rows)
