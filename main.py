"""Initialize a validated SQLite snapshot and export the supply chain reports."""

import argparse
import csv
import os
import sqlite3
import sys
import tempfile
from contextlib import closing
from datetime import date
from pathlib import Path

from supply_chain.database import APPLICATION_ID, connect, import_csv, initialize, validate
from supply_chain.reporting import Assumptions, configure_reports, export_reports
from supply_chain.synthetic import DEFAULT_SEED, load_synthetic


def iso_date(value):
    try:
        if date.fromisoformat(value).isoformat() == value:
            return value
    except ValueError:
        pass
    raise argparse.ArgumentTypeError("use a valid calendar date in YYYY-MM-DD format")


def parse_args(argv):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--input-dir", type=Path, help="load canonical CSV files from this directory")
    parser.add_argument("--database", type=Path, default=Path("data/supply_chain.sqlite3"),
                        help="SQLite destination (default: %(default)s)")
    parser.add_argument("--output-dir", type=Path, default=Path("reports"),
                        help="report CSV directory (default: %(default)s)")
    parser.add_argument("--start-date", type=iso_date, help="first reporting date, inclusive")
    parser.add_argument("--end-date", type=iso_date, help="last reporting date, inclusive")
    parser.add_argument("--config", type=Path, help="JSON overrides for reporting assumptions")
    parser.add_argument("--seed", type=int, help=f"synthetic seed (default: {DEFAULT_SEED})")
    args = parser.parse_args(argv)
    if args.input_dir is not None and args.seed is not None:
        parser.error("--seed applies only to synthetic generation")
    if args.start_date and args.end_date and args.start_date > args.end_date:
        parser.error("--start-date must be on or before --end-date")
    return args


def verify_destination(path):
    """Allow reruns to refresh database snapshots created by this tool."""
    if path.is_symlink():
        raise ValueError(f"Database destination is a symbolic link: {path}")
    if path.exists():
        try:
            with closing(sqlite3.connect(path.resolve().as_uri() + "?mode=ro", uri=True)) as connection:
                is_snapshot = connection.execute("PRAGMA application_id").fetchone()[0] == APPLICATION_ID
        except sqlite3.Error:
            is_snapshot = False
        if not is_snapshot:
            raise ValueError(f"Database destination belongs to another application: {path}")


def build(args):
    if sqlite3.sqlite_version_info < (3, 37, 0):
        raise ValueError("SQLite 3.37 or later is required")
    assumptions = Assumptions.from_json(args.config)
    verify_destination(args.database)
    args.database.parent.mkdir(parents=True, exist_ok=True)
    args.output_dir.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=args.database.parent) as database_stage, \
         tempfile.TemporaryDirectory(dir=args.output_dir) as report_stage:
        staged_database = Path(database_stage) / "snapshot.sqlite3"
        staged_reports = Path(report_stage)
        with closing(connect(staged_database)) as connection:
            initialize(connection)
            with connection:
                if args.input_dir is None:
                    load_synthetic(connection, DEFAULT_SEED if args.seed is None else args.seed)
                else:
                    import_csv(connection, args.input_dir)
                validate(connection)
            context = configure_reports(connection, assumptions, args.start_date, args.end_date)
            counts = export_reports(connection, staged_reports, context)

        # All loading, validation, and SQL execution complete before publishing any file.
        destinations = [args.output_dir / f"{name}.csv" for name in counts]
        if any(path.resolve() == args.database.resolve() for path in destinations):
            raise ValueError("Database and report destinations must be different files")
        for path in destinations:
            if path.is_dir():
                raise ValueError(f"Report destination is a directory: {path}")
        verify_destination(args.database)
        for path in destinations:
            os.replace(staged_reports / path.name, path)
        os.replace(staged_database, args.database)
    return context, counts


def main(argv=None):
    args = parse_args(argv)
    try:
        context, counts = build(args)
    except (OSError, ValueError, sqlite3.Error, csv.Error, OverflowError) as error:
        print(f"Error: {error}", file=sys.stderr)
        return 1
    label = "fictional synthetic data" if context["source"] == "synthetic" else "imported data"
    print(f"Validated {args.database} ({label})")
    print(f"Reporting window {context['report_start']} through {context['report_end']}")
    if not context["period_complete"]:
        print("Requested dates were clipped to the dataset observation window.")
    for name, count in counts.items():
        print(f"{args.output_dir / (name + '.csv')} ({count:,} rows)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
