"""Test the delivered core schema and synthetic fixture using a fresh SQLite database."""

import csv
import sqlite3
from pathlib import Path

HERE = Path(__file__).resolve().parent


def read_csv(name):
    with (HERE / name).open(encoding="utf-8", newline="") as file:
        return list(csv.DictReader(file))


def verify_mapping(db):
    source_fields = read_csv("core_crosswalk.csv")
    relations = read_csv("core_relations.csv")
    source_tables = {row["part1_entity"] for row in source_fields}
    actual_tables = {row[0] for row in db.execute(
        "SELECT name FROM sqlite_schema WHERE type='table'"
    )}
    assert len(source_tables) == 89
    assert len(source_fields) == 713
    assert len({(r["part1_entity"], r["part1_attribute"]) for r in source_fields}) == 713
    actual_indexes = {}
    actual_fields = {}
    for table in relations:
        name = table["relation"]
        columns = list(db.execute("SELECT * FROM pragma_table_info(?)", (name,)))
        references = list(db.execute("SELECT * FROM pragma_foreign_key_list(?)", (name,)))
        assert len(columns) == int(table["columns"]), name
        columns_by_name = {col[1]: col for col in columns}
        actual_fields[name] = columns_by_name
        fk_by_name = {foreign_key[3]: foreign_key for foreign_key in references}
        actual_indexes[name] = fk_by_name
        pk = sorted((col[5], col[1]) for col in columns if col[5])
        assert [col for _, col in pk] == table["primary_key"].split(", "), name
        unique = set()
        for index in db.execute("SELECT * FROM pragma_index_list(?)", (name,)):
            if index[3] == "u":
                members = db.execute("SELECT name FROM pragma_index_info(?) ORDER BY seqno",
                                     (index[1],))
                unique.add(", ".join(row[0] for row in members))
        assert unique == set(filter(None, table["alternate_keys"].split("; "))), name
    assert actual_tables == set(actual_fields)
    assert actual_tables - source_tables == {"AccountReportingSnapshot", "ContractBillingSnapshot"}
    assert sum(len(keys) for keys in actual_indexes.values()) == 144
    assert sum(bool(row["part1_reference"]) for row in source_fields) == 142
    assert sum(bool(row["alternate_keys"]) and len(row["alternate_keys"].split("; "))
               for row in relations) == 39

    for row in source_fields:
        table, field = row["part2_relation"], row["part2_attribute"]
        col = actual_fields[table][field]
        assert col[2] == row["sqlite_type"], (table, field, col)
        assert bool(col[3]) == (row["nullable"] == "false"), (table, field, col)
        if "PK" in row["part1_key"].split():
            assert col[5], (table, field, col)
        if row["part1_reference"]:
            fk = actual_indexes[table][field]
            assert ".".join((fk[2], fk[4])) == row["part1_reference"], (table, field, fk)
            assert fk[6] == "RESTRICT", (table, field, fk)

    assert sum(row["part1_entity"] != row["part2_relation"] for row in source_fields) == 6
    print("PASS 89 source entities and 713 field mappings. All 142 source FKs and 39 "
          "alternate keys preserved. Two dated reporting snapshot relations added.")


def reject(db, statement, error_fragment):
    db.execute("SAVEPOINT expect_rejection")
    try:
        db.execute(statement)
    except sqlite3.IntegrityError as error:
        assert error_fragment in str(error), (statement, str(error))
    else:
        raise AssertionError(f"Invalid SQL unexpectedly accepted: {statement}")
    finally:
        db.execute("ROLLBACK TO expect_rejection")
        db.execute("RELEASE expect_rejection")


def diagnose(db, statement, rule):
    db.execute("SAVEPOINT expect_diagnostic")
    try:
        cursor = db.execute(statement)
        assert cursor.rowcount > 0, statement
        observed = {row[0] for row in db.execute("SELECT rule_id FROM vCoreBusinessViolation")}
        assert rule in observed, (rule, observed)
    finally:
        db.execute("ROLLBACK TO expect_diagnostic")
        db.execute("RELEASE expect_diagnostic")


def verify_fixture(db):
    assert db.execute("PRAGMA foreign_keys").fetchone() == (1,)
    assert not db.execute("PRAGMA foreign_key_check").fetchall()
    assert db.execute("PRAGMA integrity_check").fetchone() == ("ok",)
    violations = db.execute("SELECT * FROM vCoreBusinessViolation ORDER BY 1, 2").fetchall()
    assert not violations, violations

    results = db.execute((HERE / "case_checks.sql").read_text(encoding="utf-8")).fetchall()
    assert len(results) >= 10
    assert len({case for case, _ in results}) == len(results)
    assert all(ok == 1 for _, ok in results), [case for case, ok in results if ok != 1]
    print(f"PASS {len(results)} positive fixture checks: {', '.join(case for case, _ in results)}.")
    reject(
        db,
        "UPDATE Account SET company_code = 'NO_SUCH_COMPANY' "
        "WHERE account_id = (SELECT MIN(account_id) FROM Account)",
        "FOREIGN KEY",
    )
    reject(db, "DELETE FROM Company", "FOREIGN KEY")
    reject(db, "UPDATE Account SET established_on = '2024-02-30'", "CHECK")
    reject(db, "UPDATE ContractPremium SET annualized_amount = 'invalid'", "CHECK")
    reject(db, "UPDATE ContractPremium SET annualized_amount = '-1.00'", "CHECK")
    reject(db, "UPDATE CommissionBeneficiary SET share = '1.0000000000000000000001'", "CHECK")
    reject(db, "UPDATE CommissionBeneficiary SET share = '0.000'", "CHECK")
    reject(db, "UPDATE Customer SET customer_type = 'UNKNOWN'", "CHECK")
    reject(db, "UPDATE AccountMember SET valid_to = valid_from", "CHECK")
    reject(
        db,
        """
        INSERT INTO Account(account_id, company_code, account_name, account_name2,
                            address1, address2, city, state, postal_code, status, established_on)
        SELECT 'DUPLICATE_ACCOUNT', company_code, account_name, account_name2,
               address1, address2, city, state, postal_code, status, established_on
        FROM Account ORDER BY account_id LIMIT 1
        """,
        "UNIQUE",
    )
    diagnose(
        db,
        """
        UPDATE ClaimParticipant SET contract_id = (
            SELECT c.contract_id FROM Contract c
            WHERE c.contract_id <> ClaimParticipant.contract_id
            ORDER BY c.contract_id LIMIT 1
        )
        WHERE coverage_claim_id IS NOT NULL
        """,
        "CLAIM_PARTICIPANT_SCOPE",
    )
    diagnose(
        db,
        """
        UPDATE Contract SET account_id = NULL
        WHERE origin_membership_id IS NOT NULL
        """,
        "CONTRACT_ORIGIN_MEMBERSHIP",
    )
    diagnose(db, "UPDATE ContractPremium SET sale_state_code = 'NY'", "PREMIUM_SALE_SCOPE")

    assert not db.execute("SELECT * FROM vCoreBusinessViolation").fetchall()
    print("PASS ten negative DDL checks and three business-rule diagnostic checks. "
          "Each mutation was rolled back. Final FK, integrity and business audits pass.")


def main():
    with sqlite3.connect(":memory:") as db:
        for file in ("create_core.sql", "core_quality.sql", "seed_core.sql"):
            db.executescript((HERE / file).read_text(encoding="utf-8"))
        verify_mapping(db)
        verify_fixture(db)


if __name__ == "__main__":
    main()
