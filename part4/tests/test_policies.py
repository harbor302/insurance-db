from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, timedelta, timezone
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest import TestCase
from unittest.mock import patch
from uuid import uuid4

from sqlalchemy import text
from sqlalchemy.exc import IntegrityError

import pipeline
from db import Base, open_database, transaction
from policies import accept_quote, catalog, create_quote, get_policy, get_quote, list_open_quotes, list_policies


FIXED_TIME = datetime(2026, 12, 12, 18, tzinfo=timezone.utc)


class PolicyWorkflowTest(TestCase):
    def setUp(self):
        temp = TemporaryDirectory(prefix="p4-policy-tests-")
        self.addCleanup(temp.cleanup)
        self.engine = open_database(Path(temp.name) / "test.sqlite")
        self.addCleanup(self.engine.dispose)
        Base.metadata.create_all(self.engine)
        with transaction(self.engine, write=True) as session:
            pipeline.seed(session)
        clock = patch("policies._utcnow", return_value=FIXED_TIME)
        self.clock = clock.start()
        self.addCleanup(clock.stop)

    def offer(self, riders=None, publication_id="p4-pub-0001", request_id=None):
        with transaction(self.engine, write=True) as session:
            return create_quote(
                session,
                riders if riders is not None else ["R_SPEC", "R_DEP"],
                request_id or str(uuid4()),
                publication_id,
            )

    def accept(self, quote, **reviewed_values):
        with transaction(self.engine, write=True) as session:
            return accept_quote(session, quote["quote_id"], **reviewed_values)

    def test_issue_keeps_quoted_edition(self):
        with transaction(self.engine) as session:
            self.assertEqual(catalog(session)["base_annual_cents"], 76800)
        quote = self.offer()
        self.assertEqual(quote["annual_total_cents"], 91200)
        self.clock.return_value += timedelta(hours=1)
        self.assertEqual(self.offer(["R_DEP", "R_SPEC"], "PUB-REPLACEMENT", quote["request_id"]), quote)
        policy = self.accept(
            quote, terms_version=quote["terms_version"], annual_total_cents=quote["annual_total_cents"]
        )
        self.assertEqual(policy["publication_id"], "p4-pub-0001")
        self.assertEqual(policy["status"], "ACTIVE")
        self.assertEqual(policy["policy_kind"], "AH")
        self.assertEqual(policy["annual_total_cents"], quote["annual_total_cents"])
        self.assertEqual(self.accept(quote), policy)

        with transaction(self.engine) as session:
            stored = get_quote(session, quote["quote_id"])
            self.assertEqual(stored["status"], "ISSUED")
            self.assertEqual(stored["contract_id"], policy["contract_id"])
            self.assertEqual(get_policy(session, policy["contract_id"]), policy)
            fields = ("contract_id", "contract_number", "plan_name", "issue_date", "status", "annual_total_cents")
            self.assertEqual(list_policies(session), [{key: policy[key] for key in fields}])

            params = {"id": policy["contract_id"]}
            parties = session.execute(text(
                "SELECT role_id,customer_id FROM ContractParty WHERE contract_id=:id ORDER BY role_id"
            ), params).all()
            self.assertEqual(parties, [("ROLE_OWNER", "CUS_OWNER"), ("ROLE_PAYER", "CUS_TRUST")])
            benefits = session.execute(text(
                "SELECT b.rider_id,d.kind,p.annualized_amount,q.kind,c.customer_id "
                "FROM ContractBenefit b JOIN BenefitDetail d USING(benefit_id) "
                "JOIN ContractPremium p USING(benefit_id) JOIN PremiumDetail q USING(premium_id) "
                "JOIN BenefitParty c USING(benefit_id) WHERE b.contract_id=:id ORDER BY b.rider_id"
            ), params).all()
            self.assertEqual(benefits, [
                (None, "AH", "768.00", "AH", "CUS_SON"),
                ("R_DEP", "AH", "48.00", "AH", "CUS_SON"),
                ("R_SPEC", "AH", "96.00", "AH", "CUS_SON"),
            ])
            self.assertEqual(session.execute(text(
                "SELECT d.kind,e.event_kind FROM PolicyDetail d JOIN PolicyEvent e USING(contract_id) "
                "WHERE contract_id=:id"
            ), params).all(), [("AH", "ISSUED")])
            self.assertEqual(session.execute(text("PRAGMA integrity_check")).scalar_one(), "ok")
            self.assertEqual(session.execute(text("PRAGMA foreign_key_check")).all(), [])
            self.assertEqual(session.scalar(text("SELECT count(*) FROM vCoreBusinessViolation")), 0)

    def test_open_quotes_for_member(self):
        self.offer([])
        self.clock.return_value += timedelta(hours=1)
        first = self.offer(["R_DEP"])
        self.accept(self.offer())
        other = self.offer([])
        with transaction(self.engine, write=True) as session:
            session.execute(text("UPDATE P4Quote SET owner_id='CUS_TRUST' WHERE quote_id=:id"),
                            {"id": other["quote_id"]})
        self.clock.return_value += timedelta(hours=23)
        latest = self.offer()
        with transaction(self.engine) as session:
            ids = [row["quote_id"] for row in list_open_quotes(session)]
            self.assertEqual(ids, [latest["quote_id"], first["quote_id"]])

    def test_revisions_require_an_open_quote(self):
        first = self.offer([])
        issued = self.offer([])
        self.accept(issued)
        with transaction(self.engine, write=True) as session:
            new = create_quote(session, ["R_DEP"], "revision", first["publication_id"],
                               replaces=first["quote_id"])
        self.clock.return_value += timedelta(days=1)
        for old in (first, issued, new):
            with self.assertRaisesRegex(ValueError, "open quote"), transaction(self.engine, write=True) as db:
                create_quote(db, [], "stale", old["publication_id"], replaces=old["quote_id"])

    def test_california_issue_date(self):
        self.clock.return_value = datetime(2026, 12, 13, 0, 30, tzinfo=timezone.utc)
        offer = self.offer([])
        policy = self.accept(offer)
        self.assertEqual(policy["issue_date"], "2026-12-12")
        self.assertEqual(datetime.fromisoformat(offer["expires_at"]), self.clock.return_value + timedelta(days=1))

    def test_invalid_selections_and_review_data_do_not_issue(self):
        for riders in (["R_DEP", "R_DEP"], ["R_FAKE"], ["PLAN_LIFE"]):
            with self.subTest(riders=riders), self.assertRaises(ValueError):
                self.offer(riders)
        with self.assertRaisesRegex(ValueError, "edition is unavailable"):
            self.offer([], publication_id="unknown")
        offer = self.offer([])
        with self.assertRaisesRegex(ValueError, "different rider selection"):
            self.offer(["R_DEP"], request_id=offer["request_id"])
        with self.assertRaisesRegex(ValueError, "terms have changed"):
            self.accept(offer, terms_version="OLD")
        with self.assertRaisesRegex(ValueError, "does not match"):
            self.accept(offer, annual_total_cents=1)
        with transaction(self.engine) as session:
            self.assertEqual(get_quote(session, offer["quote_id"])["status"], "OFFERED")
            self.assertEqual(list_policies(session), [])

    def test_issuer_revalidates_license(self):
        quote = self.offer()
        with transaction(self.engine, write=True) as session:
            session.execute(text(
                "UPDATE LicenseWritingNumber SET valid_to='2025-01-01' WHERE authorization_id='AUTH_A'"
            ))
        with self.assertRaisesRegex(ValueError, "writing authority"):
            self.accept(quote)
        with transaction(self.engine) as session:
            self.assertEqual(list_policies(session), [])

    def test_expired_quote_keeps_its_terms(self):
        quote = self.offer()
        self.clock.return_value += timedelta(days=1)
        with self.assertRaisesRegex(ValueError, "expired"):
            self.accept(quote)
        retried = self.offer(["R_DEP", "R_SPEC"], "PUB-NEW", quote["request_id"])
        self.assertEqual(retried["status"], "EXPIRED")
        self.assertEqual(retried["publication_id"], "p4-pub-0001")
        with transaction(self.engine) as session:
            self.assertEqual(list_policies(session), [])

    def test_retry_after_rollback(self):
        quote = self.offer()
        with transaction(self.engine, write=True) as session:
            session.execute(text(
                "CREATE TRIGGER reject_issue BEFORE INSERT ON PolicyEvent "
                "BEGIN SELECT RAISE(ABORT, 'injected issue failure'); END"
            ))
        with self.assertRaisesRegex(IntegrityError, "injected issue failure"):
            self.accept(quote)

        with transaction(self.engine, write=True) as session:
            self.assertEqual(list_policies(session), [])
            self.assertEqual(get_quote(session, quote["quote_id"])["status"], "OFFERED")
            self.assertEqual(session.scalar(text("SELECT count(*) FROM Contract")), 4)
            self.assertEqual(session.scalar(text("SELECT count(*) FROM ContractBenefit")), 7)
            self.assertEqual(session.scalar(text("SELECT count(*) FROM ContractPremium")), 6)
            session.execute(text("DROP TRIGGER reject_issue"))
        self.assertEqual(self.accept(quote)["status"], "ACTIVE")

    def test_concurrent_acceptance_returns_one_policy(self):
        quote = self.offer()
        with ThreadPoolExecutor(max_workers=2) as executor:
            issues = [executor.submit(self.accept, quote) for _ in range(2)]
            first, second = [issue.result(timeout=10) for issue in issues]
        self.assertEqual(first, second)
        with transaction(self.engine) as session:
            item, = list_policies(session)
            self.assertEqual(item["contract_id"], first["contract_id"])
            self.assertEqual(session.scalar(text("SELECT count(*) FROM PolicyEvent")), 1)
