#!/usr/bin/env python3
"""Rebuild the SQLite prototype from the included SQL and versioned lake files."""

import argparse
import csv
from hashlib import sha256
import json
from pathlib import Path
import sqlite3
import tempfile

ROOT = Path(__file__).resolve().parent
LAKE = ROOT / "lake"
CLOUD_RECEIPT = ROOT / "cloud" / "storage_verification.json"


def csv_rows(name):
    with (LAKE / "curated" / f"{name}.csv").open(encoding="utf-8", newline="") as stream:
        return list(csv.DictReader(stream))


def same_value(mapping, key, value):
    if mapping.setdefault(key, value) != value:
        raise ValueError(f"Source violates the documented functional dependency for {key}")


def load_lake(db):
    files = {}
    for obj in csv_rows("objects"):
        path = (LAKE / obj["relative_path"]).resolve()
        if not path.is_relative_to(LAKE):
            raise ValueError(f"Path outside the lake: {path}")
        data = path.read_bytes()
        if len(data) != int(obj["byte_count"]) or sha256(data).hexdigest() != obj["sha256"]:
            raise ValueError(f"Source object integrity failure: {obj['object_id']}")
        files[obj["relative_path"]] = obj
        db.execute(
            "INSERT INTO LakeObject VALUES (?, ?, ?, ?, ?, ?, ?, ?)",
            (obj["object_id"], obj["relative_path"], obj["media_type"], obj["source_url"],
             obj["source_version"], obj["retrieved_utc"], int(obj["byte_count"]), obj["sha256"]),
        )

    geographies = csv_rows("geographies")
    counties = {r["county_fips"]: r for r in geographies}
    if len(geographies) != len(counties):
        raise ValueError("Duplicate county FIPS in geography data")
    db.executemany(
        'INSERT INTO "County" (county_id, state_code, county_code, county_name) '
        'VALUES (?, ?, ?, ?) ON CONFLICT (state_code, county_code) DO NOTHING',
        (("COUNTY_US_" + fips, r["state_abbr"], fips[2:], r["county_name"])
         for fips, r in counties.items()),
    )
    for fips, row in counties.items():
        county_id, name = db.execute(
            'SELECT county_id, county_name FROM "County" '
            'WHERE state_code = ? AND county_code = ?',
            (row["state_abbr"], fips[2:]),
        ).fetchone()
        if name != row["county_name"]:
            raise ValueError(f"County name conflicts with Part I geography for FIPS {fips}")
        db.execute("INSERT INTO LakeCounty VALUES (?, ?)", (fips, county_id))
    db.executemany(
        "INSERT INTO LakeMeasure VALUES (?, ?, ?, ?)",
        ((r["measure_id"], r["measure_name"], r["category"], r["unit"])
         for r in csv_rows("indicators")),
    )

    extracts, measure_years, populations, observations = {}, {}, {}, []
    for row in csv_rows("observations"):
        obj = row["source_object_id"]
        county = row["county_fips"]
        measure = row["measure_id"]
        release, year = int(row["release_year"]), int(row["estimate_year"])
        if year > release:
            raise ValueError(f"Estimate year exceeds release year for {obj}/{measure}")
        same_value(extracts, obj, (counties[county]["state_abbr"], release, row["value_type"]))
        same_value(measure_years, (obj, measure), (year,))
        same_value(populations, (obj, county),
                   (int(row["population_total"]), int(row["population_adults"])))
        observations.append((obj, county, measure, float(row["prevalence_pct"]),
                             float(row["lower_ci_pct"]), float(row["upper_ci_pct"])))

    db.executemany("INSERT INTO LakeExtract VALUES (?, ?, ?, ?)",
                   ((k, *v) for k, v in extracts.items()))
    db.executemany("INSERT INTO LakeExtractMeasure VALUES (?, ?, ?)",
                   ((*k, *v) for k, v in measure_years.items()))
    db.executemany("INSERT INTO LakePopulation VALUES (?, ?, ?, ?)",
                   ((*k, *v) for k, v in populations.items()))
    db.executemany("INSERT INTO LakeObservation VALUES (?, ?, ?, ?, ?, ?)", observations)

    docs = csv_rows("documents")
    db.executemany("INSERT INTO LakeDocument VALUES (?, ?, ?)",
                   ((r["document_id"], r["title"], r["source_url"]) for r in docs))
    db.executemany("INSERT INTO LakeDocumentVersion VALUES (?, ?, ?, ?)",
                   ((r["document_id"], r["source_version"], r["raw_object_id"],
                     r["text_object_id"]) for r in docs))
    db.executemany("INSERT INTO LakeDocumentMeasure VALUES (?, ?)",
                   ((r["document_id"], r["measure_id"]) for r in docs))

    # Synthetic product planning configuration. County codes refer to public geography.
    db.executemany("INSERT INTO PlanEvidenceScope VALUES ('PLAN_AH', ?)",
                   [("36047",), ("36061",)])
    db.executemany("INSERT INTO PlanEvidenceMeasure VALUES ('PLAN_AH', ?, ?)",
                   [(m, "outcome" if m == "DIABETES" else "context")
                    for m in ("DIABETES", "OBESITY", "LPA", "CSMOKING", "BPHIGH")])

    if not CLOUD_RECEIPT.is_file():
        raise FileNotFoundError(f"Missing cloud storage receipt: {CLOUD_RECEIPT}")
    receipt = json.loads(CLOUD_RECEIPT.read_text())
    replica_paths = {replica["relative_path"] for replica in receipt["files"]}
    expected_paths = set(files) | {"MANIFEST.sha256"} | {
        path.relative_to(LAKE).as_posix() for path in (LAKE / "curated").glob("*.csv")
    }
    if replica_paths != expected_paths or len(replica_paths) != len(receipt["files"]):
        raise ValueError("Cloud verification does not cover the exact lake snapshot")
    remote_ids = set()
    for replica in receipt["files"]:
        relative_path = replica["relative_path"]
        remote_id = (replica.get("remote_id") or "").strip()
        if not remote_id:
            raise ValueError(f"Missing cloud file ID: {relative_path}")
        if remote_id in remote_ids:
            raise ValueError(f"Duplicate cloud file ID: {relative_path}")
        remote_ids.add(remote_id)
        blob = (LAKE / relative_path).read_bytes()
        if sha256(blob).hexdigest() != replica["sha256"] or len(blob) != replica["byte_count"]:
            raise ValueError(f"Cloud receipt does not match local bytes: {relative_path}")
        if relative_path in files:
            db.execute("INSERT INTO LakeCloudReplica VALUES (?, ?, ?, ?)",
                       (files[relative_path]["object_id"], receipt["provider"],
                        remote_id, receipt["verified_utc"]))


def verify(db):
    if db.execute("PRAGMA integrity_check").fetchall() != [("ok",)]:
        raise RuntimeError("SQLite integrity check failed")
    if db.execute("PRAGMA foreign_key_check").fetchall():
        raise RuntimeError("The database contains invalid foreign keys")
    if db.execute("""
        SELECT 1 FROM LakeObject LEFT JOIN LakeCloudReplica USING (object_id)
        WHERE remote_id IS NULL OR trim(remote_id) = ''
    """).fetchone():
        raise RuntimeError("Missing a cloud replica for a lake object")
    violations = db.execute("SELECT * FROM vCoreBusinessViolation").fetchall()
    if violations:
        raise RuntimeError(f"Core business diagnostics found {len(violations)} violations")

    observed = db.execute("""
        SELECT o.county_fips, o.measure_id, x.release_year, e.estimate_year,
               x.value_type, o.prevalence_pct, o.lower_ci_pct, o.upper_ci_pct,
               p.population_total, p.population_adults, o.source_object_id
        FROM LakeObservation o
        JOIN LakeExtract x USING (source_object_id)
        JOIN LakeExtractMeasure e USING (source_object_id, measure_id)
        JOIN LakePopulation p USING (source_object_id, county_fips)
    """).fetchall()
    source = csv_rows("observations")
    expected = [(r["county_fips"], r["measure_id"], int(r["release_year"]),
                 int(r["estimate_year"]), r["value_type"], float(r["prevalence_pct"]),
                 float(r["lower_ci_pct"]), float(r["upper_ci_pct"]),
                 int(r["population_total"]), int(r["population_adults"]),
                 r["source_object_id"]) for r in source]
    if sorted(observed) != sorted(expected):
        raise RuntimeError("The normalized joins do not reconstruct the lake observations")

    planning = db.execute("""
        SELECT plan_id, county_fips, release_year, measure_id, source_object_id
        FROM v_plan_observations
    """).fetchall()
    expected_planning = [
        ("PLAN_AH", r[0], r[2], r[1], r[10])
        for r in expected if r[0] in ("36047", "36061")
    ]
    if sorted(planning) != sorted(expected_planning):
        raise RuntimeError("The planning view is missing rows or changed their grain")
    document_rows = db.execute("""
        SELECT measure_id, document_id, text_path, text_sha256
        FROM v_plan_documents WHERE plan_id = 'PLAN_AH' ORDER BY measure_id
    """).fetchall()
    if len(document_rows) != len(csv_rows("documents")):
        raise RuntimeError("The planning bibliography does not resolve all source documents")
    for measure, document, path, checksum in document_rows:
        if sha256((LAKE / path).read_bytes()).hexdigest() != checksum:
            raise RuntimeError(f"Document integrity failure for {measure}/{document}")

    checks = [
        ("unregistered county rejected",
         "INSERT INTO PlanEvidenceScope VALUES ('PLAN_AH', '99999')"),
        ("invalid confidence interval rejected",
         "UPDATE LakeObservation SET lower_ci_pct = 101 WHERE county_fips = '36061'"),
    ]
    for label, statement in checks:
        try:
            db.execute("SAVEPOINT check_bad_row")
            db.execute(statement)
        except sqlite3.IntegrityError:
            print(f"PASS {label}")
        else:
            raise RuntimeError(f"Expected invalid statement to fail: {label}")
        finally:
            db.execute("ROLLBACK TO check_bad_row")
            db.execute("RELEASE check_bad_row")

    print("PASS SQLite integrity, foreign key, and core business diagnostic checks")
    print(f"PASS normalized join reconstructs all {len(observed)} published observations")
    print(f"PASS product planning joins return {len(planning)} observation rows "
          f"and resolve {len(document_rows)} document versions")
    print("Lake catalog entries / verified remote object copies:",
          *db.execute("SELECT (SELECT count(*) FROM LakeObject), "
                      "(SELECT count(*) FROM LakeCloudReplica)").fetchone())


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, default=ROOT / "insurance.sqlite")
    args = parser.parse_args()
    out = args.output.resolve()
    out.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="insurance-build-", dir=out.parent) as tmp:
        artifact = Path(tmp) / "insurance.sqlite"
        db = sqlite3.connect(artifact)
        try:
            db.execute("PRAGMA foreign_keys = ON")
            for script in ("model/create_core.sql", "model/core_quality.sql",
                           "model/seed_core.sql",
                           "hybrid/create_hybrid.sql"):
                db.executescript((ROOT / script).read_text())
            with db:
                load_lake(db)
            verify(db)
        finally:
            db.close()
        artifact.replace(out)
    print(f"Built {out.name}")


if __name__ == "__main__":
    main()
