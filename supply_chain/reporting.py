"""Report settings, connection-local SQL context, and CSV export."""

import csv
import json
from dataclasses import asdict, dataclass, fields
from math import isfinite

from .database import SQL_DIR

REPORT_DIR = SQL_DIR / "reports"
CSV_CONTEXT = ("source", "currency_code", "report_start", "report_end", "period_complete")
CSV_PREFIX = ("dataset_source", "currency_code", "report_start", "report_end", "report_period_complete")


@dataclass(frozen=True)
class Assumptions:
    processing_sla_days: int = 2
    demand_lookback_days: int = 56
    lead_time_lookback_days: int = 180
    default_lead_time_days: float = 10.0
    safety_stock_days: float = 5.0
    replenishment_review_days: float = 14.0
    concentration_share_threshold: float = 0.60
    annual_carrying_rate: float = 0.22
    handling_per_shipment_cents: int = 180
    handling_per_unit_cents: int = 25

    def __post_init__(self):
        for field in fields(self):
            value = getattr(self, field.name)
            allowed_types = (int,) if field.type is int else (int, float)
            if type(value) not in allowed_types or (type(value) is float and not isfinite(value)):
                raise ValueError(f"{field.name} must be a finite {field.type.__name__}")
            if value < 0:
                raise ValueError(f"{field.name} must be nonnegative")
        for name in ("demand_lookback_days", "lead_time_lookback_days"):
            if not 1 <= getattr(self, name) <= 36500:
                raise ValueError(f"{name} must be between 1 and 36500")
        for name in ("concentration_share_threshold", "annual_carrying_rate"):
            if getattr(self, name) > 1:
                raise ValueError(f"{name} must be a fraction between 0 and 1")

    @classmethod
    def from_json(cls, path):
        if path is None:
            return cls()
        with path.open(encoding="utf-8") as stream:
            overrides = json.load(stream)
        if not isinstance(overrides, dict):
            raise ValueError("Configuration must be a JSON object")
        unknown = sorted(overrides.keys() - {field.name for field in fields(cls)})
        if unknown:
            raise ValueError(f"Unknown configuration settings: {', '.join(unknown)}")
        return cls(**overrides)


def configure_reports(connection, assumptions, start=None, end=None):
    connection.executescript((SQL_DIR / "reporting.sql").read_text(encoding="utf-8"))
    settings = dict(id=1, requested_start=start, requested_end=end, **asdict(assumptions))
    names = ", ".join(settings)
    parameters = ", ".join(":" + name for name in settings)
    connection.execute(f"INSERT INTO report_parameters ({names}) VALUES ({parameters})", settings)
    context = connection.execute("SELECT * FROM report_context").fetchone()
    if context is None or context["report_days"] <= 0:
        raise ValueError("Requested report dates do not overlap the dataset observation window")
    return context


def query_reports(connection):
    """Yield report stems and executed cursors in report order."""
    for path in sorted(REPORT_DIR.glob("[0-9][0-9]_*.sql")):
        try:
            yield path.stem, connection.execute(path.read_text(encoding="utf-8"))
        except sqlite3.Error as error:
            raise ValueError(f"{path.name}: {error}") from error


def export_reports(connection, output_dir, context):
    provenance = tuple(context[name] for name in CSV_CONTEXT)
    counts = {}
    for name, cursor in query_reports(connection):
        with (output_dir / f"{name}.csv").open("w", encoding="utf-8", newline="") as stream:
            writer = csv.writer(stream, lineterminator="\n")
            writer.writerow(CSV_PREFIX + tuple(column[0] for column in cursor.description))
            count = 0
            try:
                for row in cursor:
                    writer.writerow(provenance + tuple(row))
                    count += 1
            except sqlite3.Error as error:
                raise ValueError(f"{name}.sql: {error}") from error
            counts[name] = count
    return counts
