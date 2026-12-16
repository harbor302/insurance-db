#!/usr/bin/env python3
# Name: Yuhan Ma | NetID: ym3447
# Team: Yuhan Ma and Harbor Liu
"""Refresh or verify a plan summary without rebuilding the database or ML tables."""
import argparse
import json
import sqlite3
from pathlib import Path
from deploy import digest, refresh, REFRESH_QUERY

SUMMARY_COLUMNS = ('plan_id,source_object_id,measure_id,county_count,'
                   'mean_county_prevalence_pct,minimum_county_prevalence_pct,'
                   'maximum_county_prevalence_pct')


def check_summary(db):
    """Check one consistent read snapshot, including empty and altered summaries."""
    rows = db.execute('SELECT * FROM v_plan_observations '
                      'ORDER BY plan_id, source_object_id, county_fips, measure_id').fetchall()
    actual_digest = digest(json.dumps(rows, separators=(',', ':')).encode())
    latest = db.execute('SELECT run_id, source_row_count, input_sha256, definition_version '
                        'FROM PhysicalRefreshRun ORDER BY rowid DESC LIMIT 1').fetchone()
    if latest is None:
        raise ValueError('No materialization refresh has been recorded')
    run_id, source_count, stored_digest, definition = latest
    if (source_count, stored_digest, definition) != (len(rows), actual_digest, 'county-unweighted-v1'):
        raise ValueError('Source rows or refresh definition changed; refresh is required')
    actual = db.execute('SELECT ' + SUMMARY_COLUMNS +
                        ' FROM PlanMeasureSummary ORDER BY 1,2,3').fetchall()
    expected = db.execute(REFRESH_QUERY + ' ORDER BY 1,2,3').fetchall()
    if actual != expected:
        raise ValueError('Materialized values differ from the current grouped source')
    runs = {r[0] for r in db.execute('SELECT DISTINCT refresh_run_id FROM PlanMeasureSummary')}
    if runs != ({run_id} if actual else set()):
        raise ValueError('Materialized rows do not belong to the latest refresh batch')
    return {'fresh': True, 'source_rows': len(rows), 'summary_rows': len(actual),
            'input_sha256': actual_digest, 'refresh_run': run_id,
            'grouped_values_match': True}


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument('database', type=Path)
    ap.add_argument('--check-only', action='store_true')
    args = ap.parse_args()
    path = args.database.resolve()
    if not path.is_file():
        raise SystemExit('Database does not exist; this utility never creates an empty database')
    # mode=ro retains visibility of committed WAL data; immutable=1 would ignore WAL.
    mode = 'ro' if args.check_only else 'rw'
    db = sqlite3.connect(path.as_uri() + '?mode=' + mode, uri=True)
    try:
        db.execute('PRAGMA foreign_keys=ON')
        if args.check_only:
            db.execute('BEGIN')
            try:
                result = check_summary(db)
            except ValueError as error:
                raise SystemExit('STALE OR INCONSISTENT: ' + str(error)) from error
            finally:
                db.rollback()
        else:
            db.execute('PRAGMA synchronous=FULL')
            run, checksum, count = refresh(db)
            result = {'refresh_run': run, 'input_sha256': checksum, 'source_rows': count}
            db.execute('PRAGMA wal_checkpoint(TRUNCATE)')
        print(json.dumps(result))
    finally:
        db.close()


if __name__ == '__main__':
    main()
