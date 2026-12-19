"""Database creation, canonical CSV import, and integrity checks."""

import csv
import sqlite3
from pathlib import Path

SQL_DIR = Path(__file__).resolve().parents[1] / "sql"
APPLICATION_ID = 0x53434131  # SCA1
TABLES = (
    "dataset_metadata",
    "suppliers",
    "products",
    "warehouses",
    "purchase_orders",
    "purchase_order_items",
    "customer_orders",
    "customer_order_items",
    "shipments",
    "inventory_transactions",
)


def connect(path):
    connection = sqlite3.connect(path)
    connection.row_factory = sqlite3.Row
    connection.execute("PRAGMA foreign_keys = ON")
    return connection


def initialize(connection):
    connection.executescript((SQL_DIR / "schema.sql").read_text(encoding="utf-8"))
    connection.executescript((SQL_DIR / "views.sql").read_text(encoding="utf-8"))
    connection.execute(f"PRAGMA application_id = {APPLICATION_ID}")


def import_csv(connection, source_dir):
    """Import one UTF-8 CSV per table in dependency order with empty fields as NULL."""
    for table in TABLES:
        path = source_dir / f"{table}.csv"
        columns = connection.execute(f"PRAGMA table_info({table})").fetchall()
        expected = {column["name"] for column in columns}
        required = {column["name"] for column in columns if column["notnull"] or column["pk"]}
        with path.open(encoding="utf-8-sig", newline="") as stream:
            reader = csv.DictReader(stream, strict=True)
            header = reader.fieldnames
            if not header or set(header) != expected or len(header) != len(expected):
                raise ValueError(f"{path}: expected these columns: {', '.join(sorted(expected))}")
            # Header names are schema columns, verified above. Values are always bound.
            fields = ", ".join(f'"{name}"' for name in header)
            placeholders = ", ".join("?" for _ in header)
            insert = f"INSERT INTO {table} ({fields}) VALUES ({placeholders})"
            try:
                for row in reader:
                    if None in row or any(value is None for value in row.values()):
                        raise ValueError("row has a different field count from the header")
                    missing = sorted(name for name in required if row[name] == "")
                    if missing:
                        raise ValueError(f"blank required fields: {', '.join(missing)}")
                    connection.execute(insert, [row[name] if row[name] != "" else None for name in header])
            except (sqlite3.IntegrityError, csv.Error, ValueError) as error:
                raise ValueError(f"{path}:{reader.line_num}: {error}") from error


def validate(connection):
    integrity = [row[0] for row in connection.execute("PRAGMA integrity_check")]
    if integrity != ["ok"]:
        raise ValueError("SQLite integrity check failed: " + "; ".join(integrity))
    foreign_key = connection.execute("PRAGMA foreign_key_check").fetchone()
    if foreign_key:
        raise ValueError(f"Foreign key check failed: {tuple(foreign_key)}")
    violations = connection.execute((SQL_DIR / "validation.sql").read_text(encoding="utf-8")).fetchall()
    if violations:
        details = "; ".join(f"{rule} ({count})" for rule, count in violations)
        raise ValueError(f"Data validation failed: {details}")
