"""Measure the policy reader on a disposable copy of the Part III database."""

import json
import platform
from collections import Counter
from datetime import datetime, timezone
from functools import partial
from pathlib import Path
from sqlite3 import sqlite_version
from statistics import median
from tempfile import TemporaryDirectory
from timeit import repeat
from unittest.mock import patch

from sqlalchemy import __version__ as sqlalchemy_version
from sqlalchemy import event, text
from sqlalchemy.orm import lazyload

import pipeline
import policies
from db import Base, open_database, transaction
from policies import Contract, Quote

POLICY_COUNTS = (1, 16, 64, 256)
FIXTURE_TIME = datetime(2026, 12, 12, 18, tzinfo=timezone.utc)
LIST_TRIALS = 9
LOOKUP_TRIALS = 101


def issue_policies(engine, start, stop):
    with transaction(engine, write=True) as session:
        for index in range(start, stop):
            offer = policies.create_quote(
                session, ["R_DEP", "R_SPEC"], f"benchmark-{index}", publication_id="p4-pub-0001"
            )
            policy = policies.accept_quote(
                session, offer["quote_id"], terms_version=offer["terms_version"],
                annual_total_cents=offer["annual_total_cents"],
            )
    return policy["contract_id"]


def list_with_riders(session, lazy=False):
    query = policies._policy_query().where(Quote.owner_id == policies.OWNER_ID)
    if lazy:
        query = query.options(lazyload(Quote.riders))
    rows = session.execute(query.order_by(Quote.accepted_at.desc(), Contract.contract_id)).all()
    return [policies._policy_record(contract, quote) for contract, quote in rows]


def read(engine, reader):
    with transaction(engine) as session:
        return reader(session)


def capture_sql(engine, reader):
    selects = []

    def record(_connection, _cursor, statement, parameters, _context, _executemany):
        if statement.lstrip().upper().startswith("SELECT"):
            selects.append((statement, parameters))

    event.listen(engine, "before_cursor_execute", record)
    try:
        rows = read(engine, reader)
    finally:
        event.remove(engine, "before_cursor_execute", record)
    return rows, selects


def median_ms(operation, trials):
    samples = repeat(operation, number=1, repeat=trials)
    return round(median(samples) * 1000, 6)


def compare_readers(engine, count):
    result = {"issued_policies": count}
    readers = [
        ("lazy", partial(list_with_riders, lazy=True), count + 1),
        ("select_in", list_with_riders, 2),
        ("projection", policies.list_policies, 1),
    ]
    fields = ("contract_id", "contract_number", "plan_name", "issue_date", "status", "annual_total_cents")
    for name, reader, expected in readers:
        rows, queries = capture_sql(engine, reader)
        assert len(rows) == count and len(queries) == expected
        visible = [tuple(row[key] for key in fields) for row in rows]
        if name == "lazy":
            reference = visible
        else:
            assert visible == reference
        result[name] = {
            "selects": len(queries),
            "median_ms": median_ms(partial(read, engine, reader), LIST_TRIALS),
        }
    result["list_fields_and_order_match"] = True
    return result


def compare_index(engine, query, table_clause):
    sql, parameters = query
    if sql.count(table_clause) != 1:
        raise RuntimeError("The captured SQL changed. Check the table used for the scan.")
    variants = {
        "index_available": sql,
        "explicit_index_disabled": sql.replace(table_clause, table_clause + " NOT INDEXED"),
    }
    with engine.connect() as connection:
        connection.exec_driver_sql("PRAGMA automatic_index=OFF")

        def fetch(statement):
            return connection.exec_driver_sql(statement, parameters).all()

        try:
            indexed = Counter(fetch(variants["index_available"]))
            scanned = Counter(fetch(variants["explicit_index_disabled"]))
            assert indexed == scanned, "The index and scan returned different rows."
            result = {"matching_result_rows": indexed.total()}
            for name, statement in variants.items():
                result[name] = {
                    "sql": " ".join(statement.split()),
                    "plan": [row[3] for row in fetch(f"EXPLAIN QUERY PLAN {statement}")],
                    "median_ms": median_ms(partial(fetch, statement), LOOKUP_TRIALS),
                }
        finally:
            connection.exec_driver_sql("PRAGMA automatic_index=ON")
    return result


def run():
    with TemporaryDirectory(prefix="p4-policy-benchmark-") as folder:
        engine = open_database(Path(folder) / "benchmark.sqlite")
        try:
            Base.metadata.create_all(engine)
            with transaction(engine, write=True) as session:
                pipeline.seed(session)

            list_results = []
            issued = 0
            with patch.object(policies, "_utcnow", return_value=FIXTURE_TIME):
                for count in POLICY_COUNTS:
                    contract_id = issue_policies(engine, issued, count)
                    list_results.append(compare_readers(engine, count))
                    issued = count

            _, point_sql = capture_sql(engine, partial(policies.get_policy, contract_id=contract_id))
            _, list_sql = capture_sql(engine, list_with_riders)
            point = compare_index(engine, point_sql[0], 'JOIN "P4Quote"')
            riders = compare_index(engine, list_sql[1], 'FROM "P4QuoteRider"')

            with transaction(engine) as session:
                integrity = {
                    "sqlite": session.scalar(text("PRAGMA integrity_check")),
                    "foreign_key_violations": len(session.execute(text("PRAGMA foreign_key_check")).all()),
                    "business_violations": session.scalar(text("SELECT count(*) FROM vCoreBusinessViolation")),
                }
            assert integrity == {"sqlite": "ok", "foreign_key_violations": 0, "business_violations": 0}
        finally:
            engine.dispose()

    return {
        "environment": {
            "python": platform.python_version(),
            "sqlite": sqlite_version,
            "sqlalchemy": sqlalchemy_version,
            "os": platform.system(),
            "machine": platform.machine(),
        },
        "methods": {
            "list_warm_timing_trials_per_variant": LIST_TRIALS,
            "index_warm_timing_trials_per_variant": LOOKUP_TRIALS,
        },
        "policy_list": list_results,
        "index_comparison": {
            "issued_policies": POLICY_COUNTS[-1],
            "point_lookup_quote_by_contract_id": point,
            "list_select_in_riders_by_quote_id": riders,
        },
        "integrity": integrity,
        "workload": "Issued policies only. Each policy has two riders. Each read uses a fresh session and a warm cache.",
    }


if __name__ == "__main__":
    print(json.dumps(run(), indent=2))
