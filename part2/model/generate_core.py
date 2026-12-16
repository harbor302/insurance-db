"""Generate the SQLite core schema and its crosswalk from the team's Part I archive."""

import argparse
import csv
import hashlib
import json
from collections import Counter
from pathlib import Path
from zipfile import ZipFile

SQL_TYPES = {
    "id": "TEXT",
    "text": "TEXT",
    "date": "TEXT",
    "timestamp": "TEXT",
    "decimal": "TEXT",
    "boolean": "INTEGER",
    "integer": "INTEGER",
}

ACCOUNT_METRICS = (
    "annualized_premuim",
    "total_policy_count",
    "pending_annualized_premium",
    "penetration_percentage",
    "no_fsa_participants",
)
SNAPSHOT_FIELDS = (
    ("Account", "account_id", "AccountReportingSnapshot", ACCOUNT_METRICS),
    ("Contract", "contract_id", "ContractBillingSnapshot", ("modal_premium",)),
)

def bounded_positive_fraction(column):
    """Compare exact decimal text to zero and one without binary floating point."""
    significant = f"ltrim({column}, '0')"
    return (f"{column} NOT GLOB '-*' AND {column} GLOB '*[1-9]*' AND "
            f"({significant} GLOB '.[0-9]*' OR {significant} = '1' OR "
            f"({significant} GLOB '1.*' AND rtrim({significant}, '0') = '1.'))")


LOCAL_RULES = {
    "AccountBilling": [
        ("employee_class IN ('SALARIED', 'HOURLY', 'ALL')", "routing_class")
    ],
    "AccountRelation": [("member_account_id <> master_account_id", "distinct_accounts")],
    "Customer": [
        ("customer_type IN ('PERSON', 'TRUST', 'ORGANIZATION')", "party_kind"),
        ("customer_type = 'PERSON' OR date_of_birth IS NULL", "person_birth_date"),
    ],
    "CustomerRelation": [("customer_id <> related_customer_id", "distinct_customers")],
    "License": [("expires_on > issued_on", "license_dates")],
    "ManagerContract": [
        ("parent_contract_id IS NULL OR parent_contract_id <> manager_contract_id",
         "distinct_parent_contract")
    ],
    "AssociateRelation": [("associate_id <> related_associate_id", "distinct_associates")],
    "CommissionBeneficiary": [
        (bounded_positive_fraction("share"), "beneficiary_share")
    ],
    "ProductGuideline": [("(series_id IS NULL) <> (rider_id IS NULL)", "one_guideline_parent")],
    "SeriesRateRule": [("rule_kind IN ('RATE_TIER', 'RENEWAL_QUALIFIER')", "known_rate_rule")],
    "Contract": [("policy_kind IN ('AH', 'LIFE', 'FLEX')", "policy_kind")],
    "ContractPremium": [("NOT (annualized_amount GLOB '-*' AND annualized_amount GLOB '*[1-9]*')",
         "nonnegative_premium")],
    "ProductionCredit": [
        (bounded_positive_fraction("split_share"), "production_share")
    ],
    "PolicyDetail": [
        ("kind IN ('AH', 'LIFE', 'FLEX')", "policy_detail_kind"),
        ("kind = 'LIFE' OR (principal IS NULL AND interest_rate IS NULL AND cash_value IS NULL)",
         "life_detail_only"),
        ("kind = 'FLEX' OR transit_one_flag IS NULL", "flex_detail_only"),
    ],
    "BenefitDetail": [("kind IN ('AH', 'LIFE', 'FLEX')", "benefit_detail_kind")],
    "PremiumDetail": [("kind IN ('AH', 'LIFE', 'FLEX')", "premium_detail_kind")],
    "OrgUnit": [
        ("unit_type IN ('TERRITORY', 'STATE_OPERATION', 'STATE_DIVISION', 'REGION', 'DISTRICT')",
         "unit_types"),
        ("(parent_unit_id IS NULL) = (unit_type = 'TERRITORY')", "territory_root"),
        ("parent_unit_id IS NULL OR parent_unit_id <> org_unit_id", "distinct_parent_unit"),
        ("unit_type <> 'STATE_DIVISION' OR state_code IS NOT NULL", "division_has_state"),
    ],
    "OrgPosition": [
        ("(associate_id IS NULL) <> (employee_id IS NULL)", "one_position_occupant")
    ],
}


def ident(name):
    return '"' + name.replace('"', '""') + '"'


def field(name, kind, *, key="", ref="", nullable=False, description=""):
    return dict(name=name, type=kind, key=key, ref=ref, nullable=nullable,
                description=description)


def key_fields(entity, role):
    return [column for column in entity["fields"] if role in column["key"].split()]


def load_part1(archive_path):
    with ZipFile(archive_path) as archive:
        payload = archive.read("model/model.json")
    return json.loads(payload), hashlib.sha256(payload).hexdigest()


def validate_part1(entities):
    indexed = {}
    for entity in entities:
        name = entity["name"]
        assert name.casefold() not in indexed, f"Duplicate entity: {name}"
        names = {column["name"].casefold() for column in entity["fields"]}
        assert len(names) == len(entity["fields"]), f"Duplicate columns: {name}"
        assert len(key_fields(entity, "PK")) == 1, f"Check key mapping: {name}"
        assert not key_fields(entity, "PK")[0]["nullable"], f"Nullable PK: {name}"
        for unique in entity["unique"]:
            assert all(column.casefold() in names for column in unique), (name, unique)
        indexed[name.casefold()] = entity

    for entity in entities:
        for col in entity["fields"]:
            assert col["type"] in SQL_TYPES, col
            assert bool(col["ref"]) == ("FK" in col["key"].split()), col
            if col["ref"]:
                parent, key = col["ref"].split(".")
                pk = key_fields(indexed[parent.casefold()], "PK")[0]
                assert pk["name"] == key and pk["type"] == col["type"], col

    counts = (
        len(entities),
        sum(len(e["fields"]) for e in entities),
        sum(len(key_fields(e, "FK")) for e in entities),
        sum(len(e["unique"]) for e in entities),
    )
    assert counts == (89, 713, 142, 39), counts
    return counts


def move_reporting_snapshots(entities):
    by_name = {entity["name"]: entity for entity in entities}
    relocated = {}
    for parent, pk, target, metrics in SNAPSHOT_FIELDS:
        source = by_name[parent]
        original = {col["name"]: col for col in source["fields"]}
        source["fields"] = [col for col in source["fields"] if col["name"] not in metrics]
        cols = [
            field(pk, original[pk]["type"], key="PK FK", ref=f"{parent}.{pk}",
                  description=f"Parent {parent} identity."),
            field("source_system", "text", key="PK", description="System that provided the snapshot."),
            field("observed_at", "timestamp", key="PK",
                  description="UTC timestamp at which the source values were observed."),
        ]
        if parent == "Contract":
            cols.append(field("snapshot_billing_method", "text",
                              description="Billing method observed with the legacy modal premium."))
        cols.extend(original[name] for name in metrics)
        entities.append({
            "name": target,
            "domain": source["domain"],
            "description": "Observed source reporting values at their own temporal grain.",
            "fields": cols,
            "unique": [],
            "checks": ["Store legacy observations with their source and timestamp."],
        })
        relocated.update({(parent, name): target for name in metrics})
    return relocated


def domain_check(column):
    name, domain = ident(column["name"]), column["type"]
    if domain == "id":
        return f"length({name}) > 0 AND instr({name}, char(0)) = 0"
    if domain == "boolean":
        return f"{name} IN (0, 1)"
    if domain == "date":
        return f"date({name}, '+0 days') IS {name}"
    if domain == "timestamp":
        canonical = f"strftime('%Y-%m-%dT%H:%M:%SZ', {name}, '+0 seconds')"
        return f"{canonical} IS {name}"
    if domain == "decimal":
        # Validate the original decimal text without rounding through SQLite REAL.
        unsigned = f"(CASE WHEN substr({name}, 1, 1) = '-' THEN substr({name}, 2) ELSE {name} END)"
        return " AND ".join([
            f"instr({name}, char(0)) = 0",
            f"{unsigned} GLOB '[0-9]*'",
            f"{unsigned} NOT GLOB '*[^0-9.]*'",
            f"substr({unsigned}, -1, 1) GLOB '[0-9]'",
            f"length({unsigned}) - length(replace({unsigned}, '.', '')) <= 1",
        ])


def schema_sql(entities, sha):
    sql = [
        "-- Database Systems Project Part II | Insurance relational core",
        f"-- Original Part I ZIP, model/model.json SHA-256: {sha}",
        "-- The decimal CHECK clauses expand the five tests in generate_core.py (domain_check).",
        "-- Run first in a new SQLite 3.37+ database. Apply lake extension next.",
        "-- Foreign-key enforcement is enabled per SQLite connection.",
        "PRAGMA foreign_keys = ON;",
        "BEGIN;",
    ]
    for entity in entities:
        table, columns = entity["name"], entity["fields"]
        pk = [a["name"] for a in key_fields(entity, "PK")]
        fks = key_fields(entity, "FK")
        identifiers = {a["name"] for a in columns}
        lines = [
            ident(col["name"]) + " " + SQL_TYPES[col["type"]]
            + ("" if col["nullable"] else " NOT NULL")
            for col in columns
        ]
        lines.append(f"PRIMARY KEY ({', '.join(map(ident, pk))})")
        lines.extend(f"UNIQUE ({', '.join(map(ident, key))})"
                     for key in entity["unique"])

        for fk in fks:
            parent, key = fk["ref"].split(".")
            lines.append(f"FOREIGN KEY ({ident(fk['name'])}) REFERENCES {ident(parent)} "
                         f"({ident(key)}) ON DELETE RESTRICT")

        for col in columns:
            check = domain_check(col)
            if check:
                label = ident("ck_" + col["name"] + "_" + col["type"])
                guard = f"{ident(col['name'])} IS NULL OR " if col["nullable"] else ""
                lines.append(f"CONSTRAINT {label} CHECK ({guard}({check}))")

        if {"valid_from", "valid_to"} <= identifiers:
            lines.append("CONSTRAINT ck_validity CHECK (valid_to IS NULL OR valid_to > valid_from)")
        lines.extend(f"CONSTRAINT ck_{label} CHECK ({expression})"
                     for expression, label in LOCAL_RULES.get(table, []))

        sql.append(f"\n-- {entity['domain']} | {entity['description']}")
        sql.append(f"CREATE TABLE {ident(table)} (\n    " + ",\n    ".join(lines) + "\n) STRICT;")

        # SQLite supplies PK and UNIQUE indexes. Add a child-side index only
        # if none of those indexes already starts with this FK.
        covered_starts = {pk[0]} | {key[0] for key in entity["unique"]}
        for fk in fks:
            column = fk["name"]
            if column not in covered_starts:
                sql.append(f"CREATE INDEX {ident(f'ix_{table}_{column}')} "
                           f"ON {ident(table)} ({ident(column)});")

    sql.extend(["", "COMMIT;", ""])
    return "\n".join(sql)


def write_crosswalk(directory, original, entities, relocated):
    index = {e["name"]: {a["name"]: a for a in e["fields"]} for e in entities}
    with (directory / "core_crosswalk.csv").open("w", newline="", encoding="utf-8") as stream:
        writer = csv.writer(stream)
        writer.writerow(["part1_entity", "part1_attribute", "domain", "part1_type",
                         "part1_key", "nullable", "part1_reference",
                         "part2_relation", "part2_attribute", "sqlite_type", "change"])
        for entity in original:
            source = entity["name"]
            for column in entity["fields"]:
                name = column["name"]
                target = relocated.get((source, name), source)
                target_col = index[target][name]
                writer.writerow([source, name, entity["domain"], column["type"], column["key"],
                                 str(column["nullable"]).lower(), column["ref"], target, name,
                                 SQL_TYPES[target_col["type"]],
                                 "moved to dated source snapshot" if target != source else "retained"])

    with (directory / "core_relations.csv").open("w", newline="", encoding="utf-8") as stream:
        writer = csv.writer(stream)
        writer.writerow(["relation", "domain", "purpose", "primary_key", "alternate_keys",
                         "foreign_keys", "columns"])
        for entity in entities:
            writer.writerow([
                entity["name"], entity["domain"], entity["description"],
                ", ".join(a["name"] for a in key_fields(entity, "PK")),
                "; ".join(", ".join(key) for key in entity["unique"]),
                "; ".join(f"{a['name']} -> {a['ref']}" for a in key_fields(entity, "FK")),
                len(entity["fields"]),
            ])

    with (directory / "part1_rule_crosswalk.csv").open("w", newline="", encoding="utf-8") as stream:
        writer = csv.writer(stream)
        writer.writerow(["part1_entity", "business_rule", "part2_coverage"])
        for entity in original:
            coverage = RULE_COVERAGE.get(entity["name"], ())
            assert len(coverage) == len(entity["checks"]), entity["name"]
            for rule, detail in zip(entity["checks"], coverage):
                writer.writerow([entity["name"], rule, detail])


RULE_COVERAGE = {
    "Account": (
        "Qualified alternate key enforced. Canonical text is established before load.",
        "Five source measures moved to AccountReportingSnapshot. Reporting formulas are separate.",
    ),
    "AccountBilling": (
        "Employee class enforced. ALL precedence is a query rule.",
        "Same-scope date overlap diagnosed by ACCOUNT_BILLING_OVERLAP.",
    ),
    "AccountRelation": ("Distinct endpoints enforced. Different relation scopes are allowed.",),
    "AccountAlias": ("Source record and version key enforced. Raw source record retained.",),
    "AccountAdmin": ("Role domain diagnosed by SCOPED_ROLE_DOMAIN.",),
    "Customer": ("Type and birth-date applicability enforced. Name is not a key.",),
    "AccountMember": (
        "Same-employer overlap diagnosed by ACCOUNT_MEMBER_OVERLAP.",
        "Restrictive FKs protect referenced episodes. Retention horizon is a transaction policy.",
    ),
    "CustomerRelation": ("Distinct endpoints enforced. Direction remains relation metadata.",),
    "WritingNumber": ("DBA associate diagnosed by DBA_WRITING_ASSOCIATE.",),
    "License": ("Issue and expiration order enforced by the row check.",),
    "LicenseWritingNumber": ("Associate and explicit dates diagnosed by LICENSE_WRITING_SCOPE.",),
    "ManagerContract": (
        "Self-parent rejected. Period and cycle diagnosed by MANAGER_CONTRACT_PARENT_PERIOD "
        "and MANAGER_CONTRACT_CYCLE. Root designation remains a business rule.",
        "Independent chains modelled. Actual sale scope diagnosed by PREMIUM_SALE_SCOPE.",
        "Role domain diagnosed by SCOPED_ROLE_DOMAIN. Associate is derived through WritingNumber.",
    ),
    "AccountAssociate": ("Role domain diagnosed by SCOPED_ROLE_DOMAIN. Concurrent roles allowed.",),
    "AssociateRelation": ("Distinct endpoints enforced. Direction remains relation metadata.",),
    "CommissionBeneficiary": (
        "Positive share bounded at one by row check. Full assignment and transfer are business rules.",
    ),
    "ProductGuideline": ("Exactly-one owner enforced by row check.",),
    "SeriesRateRule": ("Enum enforced. Unknown rule definitions remain unspecified.",),
    "Contract": (
        "Policy kind enforced. Origin membership diagnosed by CONTRACT_ORIGIN_MEMBERSHIP.",
        "Owner and benefit minima diagnosed by CONTRACT_ACTIVE_MINIMUMS. FKs preserve old links.",
    ),
    "ContractBenefit": (
        "Rider-plan scope diagnosed by BENEFIT_RIDER_PLAN. Base plan permits a null rider.",
        "Open-ended benefit minima diagnosed by BENEFIT_ACTIVE_MINIMUMS. Many parties supported.",
    ),
    "ContractPremium": (
        "Nonnegative amount enforced. Date and license diagnosed by PREMIUM_SALE_SCOPE.",
        "Assignment and sale date diagnosed by PREMIUM_SALE_SCOPE. Independent chains retained.",
    ),
    "ContractParty": (
        "Role domain diagnosed by SCOPED_ROLE_DOMAIN. Trust/organization type represented.",
    ),
    "BenefitParty": ("Separate covered and beneficiary roles are representable through party_role.",),
    "PremiumCommission": (
        "Applicable chain diagnosed by COMMISSION_CHAIN. No forced sum of commission rates.",
    ),
    "ProductionCredit": (
        "Positive share bounded at one by row check. Per-level total is a transaction rule.",
        "Applicable path and position diagnosed by PRODUCTION_UNIT_OR_POSITION.",
    ),
    "PolicyDetail": (
        "Kind domain and field applicability enforced. Parent agreement and missing detail "
        "diagnosed by CONTRACT_DETAIL_KIND. Opaque text retained.",
    ),
    "BenefitDetail": (
        "Kind domain enforced. Parent agreement diagnosed by BENEFIT_DETAIL_KIND.",
    ),
    "PremiumDetail": (
        "Kind domain enforced. Parent agreement diagnosed by PREMIUM_DETAIL_KIND.",
    ),
    "OrgUnit": (
        "Root, type and state applicability checked. Parent type and periods diagnosed "
        "by ORG_UNIT_PARENT_SCOPE. A valid strict type hierarchy precludes cycles.",
        "Child and parent validity checked. Stable IDs allow reorganization versions.",
    ),
    "RegionPostalArea": ("Region type diagnosed by REGION_POSTAL_AREA_TYPE.",),
    "OrgPosition": (
        "Exactly one occupant enforced. Applicable occupant type diagnosed by POSITION_SCOPE.",
        "Domain and position period diagnosed by POSITION_SCOPE.",
    ),
    "ContractAdvance": ("Legacy content retained. PayAdvance remains independent.",),
    "InvoiceDetail": (
        "Both links preserved. Agreement diagnosed by INVOICE_PREMIUM_CONTRACT.",
    ),
    "InvoiceGrouping": (
        "Same billing account diagnosed by INVOICE_ALLOCATION_ACCOUNT. Totals are transaction rules.",
    ),
    "Remittance": ("Remittance primary key distinguishes separate payment events.",),
    "BillingRemittance": ("Allocation totals are transaction rules evaluated in exact decimal.",),
    "ClaimParticipant": (
        "Coverage scope and effective party diagnosed by CLAIM_PARTICIPANT_SCOPE.",
    ),
    "ClaimNote": ("Claim and contract scope diagnosed by CLAIM_NOTE_SCOPE.",),
    "AssociateGeography": (
        "Period and overlap diagnosed by GEOGRAPHY_ASSIGNMENT_PERIOD and "
        "GEOGRAPHY_ASSIGNMENT_OVERLAP. Premium retains its assignment.",
    ),
}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("part1_zip", type=Path)
    parser.add_argument("--out", type=Path, default=Path(__file__).parent)
    args = parser.parse_args()
    project, sha = load_part1(args.part1_zip)
    original = project["entities"]
    counts = validate_part1(original)
    entities = json.loads(json.dumps(original))
    relocated = move_reporting_snapshots(entities)
    args.out.mkdir(parents=True, exist_ok=True)
    (args.out / "create_core.sql").write_text(schema_sql(entities, sha), encoding="utf-8")
    write_crosswalk(args.out, original, entities, relocated)
    print(f"Mapped {counts[0]} source relations, {counts[1]} attributes, "
          f"{counts[2]} foreign keys, {counts[3]} alternate keys. "
          f"Added {len(SNAPSHOT_FIELDS)} snapshot relations and moved {len(relocated)} attributes.")
    print("Core domains:", dict(Counter(entity["domain"] for entity in original)))


if __name__ == "__main__":
    main()
