"""Exercise the real Part III→IV handoff on isolated SQLite copies."""

import hashlib
import json
import unittest
from pathlib import Path
from tempfile import TemporaryDirectory

from sqlalchemy import func, select, text

from db import Base, open_database, transaction
from pipeline import (
    BASELINE_MODEL_SHA256,
    PlanPublication,
    TextRun,
    TextVersion,
    decide,
    ingest,
    publication,
    seed,
    status,
)

FIXTURE = Path(__file__).resolve().parents[1] / "examples" / "blood-pressure-resource-update.txt"
DEMO_SOURCE = "local:blood-pressure-resource-update"
DEMO_TITLE = "Blood Pressure Resource Update"


class PipelineTest(unittest.TestCase):
    def setUp(self):
        self.directory = TemporaryDirectory()
        self.addCleanup(self.directory.cleanup)
        self.path = Path(self.directory.name) / "test.sqlite"
        self.engine = open_database(self.path)
        self.addCleanup(self.engine.dispose)
        Base.metadata.create_all(self.engine)
        self.body = FIXTURE.read_text(encoding="utf-8")
        with transaction(self.engine, write=True) as session:
            seed(session)
            self.baseline = status(session)

    def assert_database_integrity(self):
        with transaction(self.engine) as session:
            self.assertEqual(session.scalar(text("PRAGMA integrity_check")), "ok")
            self.assertEqual(session.execute(text("PRAGMA foreign_key_check")).all(), [])
            self.assertEqual(session.scalar(text("SELECT count(*) FROM vCoreBusinessViolation")), 0)

    def test_seed_keeps_archive_digest_and_publication(self):
        self.assertEqual(self.baseline["current_run_id"], "text-nmf-v1")
        self.assertEqual(len(self.baseline["corpus"]), 15)
        initial = self.baseline["latest_publication"]
        self.assertEqual(initial["articles"][0]["title"], "Diabetes Type 2")
        self.assertIn("medlineplus.gov", initial["articles"][0]["source"])
        with transaction(self.engine, write=True) as session:
            seed(session)
            self.assertEqual(status(session), self.baseline)
            run = session.get(TextRun, "text-nmf-v1")
            self.assertEqual(hashlib.sha256(run.artifact).hexdigest(), BASELINE_MODEL_SHA256)
            self.assertEqual(run.artifact_sha256, BASELINE_MODEL_SHA256)
        self.assert_database_integrity()

    def test_publish_keeps_old_editions(self):
        with transaction(self.engine, write=True) as session:
            result = ingest(session, DEMO_TITLE, self.body, DEMO_SOURCE)
            self.assertEqual(result["status"], "trained")
            self.assertEqual(result["run_id"], "text-nmf-v2")
            review = result["review"]
            self.assertTrue(review["can_approve"])
            self.assertEqual(review["suggestions"][0]["role"], "updated_source")
            self.assertIsNone(review["suggestions"][0]["similarity"])
            best = review["suggestions"][1]
            self.assertEqual(best["title"], "High Blood Pressure")
            self.assertAlmostEqual(best["similarity"], 0.7 * best["text_similarity"] + 0.3 * best["topic_similarity"])
            self.assertGreater(best["similarity"], 0.4)
            self.assertEqual(len(best["topic_words"]), 8)
            self.assertAlmostEqual(sum(row["share"] for row in best["topic_scores"]), 1)
            self.assertIn("blood pressure", " ".join(best["topic_words"]))
            self.assertEqual(publication(session), self.baseline["latest_publication"])
            decision = decide(session, result["review_id"], "approve", "Verified sources and reviewed the new plan material.")
            updated = decision["publication"]
            self.assertEqual(updated["articles"][0]["body"], self.body.strip())
            self.assertEqual(updated["articles"][1]["source"], "https://medlineplus.gov/highbloodpressure.html")
            self.assertNotEqual(updated["publication_id"], self.baseline["latest_publication"]["publication_id"])
            self.assertEqual(decide(session, result["review_id"], "approve", "Retry")["publication"], updated)
            with self.assertRaisesRegex(ValueError, "already has a recorded decision"):
                decide(session, result["review_id"], "reject", "Later conflicting request")
            self.assertEqual(session.scalar(select(func.count()).select_from(PlanPublication)), 2)
        self.engine.dispose()
        with transaction(self.engine) as session:
            self.assertEqual(publication(session), updated)
            self.assertEqual(publication(session, "p4-pub-0001"), self.baseline["latest_publication"])
            state = json.loads(json.dumps(status(session), allow_nan=False))
            self.assertEqual(len(state["corpus"]), 16)
            train = session.get(TextRun, "text-nmf-v2")
            self.assertEqual(hashlib.sha256(train.artifact).hexdigest(), state["current_run"]["artifact_sha256"])
            self.assertEqual(state["reviews"][0]["status"], "approved")
        self.assert_database_integrity()

    def test_unapproved_edits_stay_out_of_other_lists(self):
        with transaction(self.engine, write=True) as db:
            article = next(a for a in self.baseline["corpus"] if a["title"] == "High Blood Pressure")
            original = db.get(TextVersion, article["document_version_id"])
            edit = ingest(db, "Draft", original.body + " Check the revised notes.", article["source"])
            for i in (1, 2):
                other = ingest(db, DEMO_TITLE, self.body + f" Revision {i}.", DEMO_SOURCE)
                matches = other["review"]["suggestions"][1:]
                self.assertTrue(matches)
                self.assertNotIn(edit["document_version_id"], [a["document_version_id"] for a in matches])
                if i == 1:
                    decide(db, edit["review_id"], "reject", "Needs a source.")
            published = decide(db, other["review_id"], "approve", "Checked the sources.")["publication"]
            self.assertNotIn("Draft", [a["title"] for a in published["articles"]])

    def test_unchanged_and_duplicate_text_do_not_retrain(self):
        with transaction(self.engine, write=True) as session:
            first = ingest(session, DEMO_TITLE, self.body, DEMO_SOURCE)
            formatted_body = self.body.replace(" ", "\n\t")
            same = ingest(session, DEMO_TITLE + "  ", formatted_body, "blood-pressure-resource-update")
            self.assertEqual(same["document_version_id"], first["document_version_id"])
            self.assertEqual(same["reason"], "same_source_and_content")
            duplicate = ingest(session, "Duplicate title", self.body, "local:other-source")
            self.assertEqual(duplicate["status"], "unchanged")
            self.assertEqual(duplicate["reason"], "duplicate_content")
            self.assertEqual(len(status(session)["runs"]), 2)
            self.assertEqual(len(status(session)["reviews"]), 1)
        self.assert_database_integrity()

    def test_draft_title_change_preserves_model_and_review(self):
        with transaction(self.engine, write=True) as session:
            first = ingest(session, DEMO_TITLE, self.body, DEMO_SOURCE)
            renamed = ingest(session, "Revised title", self.body, DEMO_SOURCE)
            self.assertEqual(renamed["run_id"], first["run_id"])
            self.assertEqual(renamed["review_id"], first["review_id"])
            decision = decide(session, first["review_id"], "approve", "Checked both articles.")
            self.assertEqual(decision["publication"]["articles"][0]["title"], "Revised title")
            self.assertEqual(ingest(session, DEMO_TITLE, self.body, DEMO_SOURCE)["reason"], "fixed_title")
            self.assertEqual(publication(session), decision["publication"])
            self.assertEqual(len(status(session)["runs"]), 2)

    def test_superseded_revision_cannot_publish(self):
        with transaction(self.engine, write=True) as session:
            first = ingest(session, DEMO_TITLE, self.body, DEMO_SOURCE)
            revised = self.body + "\n\nThe prevention section now groups resources about high blood pressure and heart health."
            second = ingest(session, DEMO_TITLE, revised, DEMO_SOURCE)
            self.assertEqual(second["run_id"], "text-nmf-v3")
            self.assertEqual(first["document_id"], second["document_id"])
            self.assertNotEqual(first["document_version_id"], second["document_version_id"])
            old = session.get(TextVersion, first["document_version_id"])
            new = session.get(TextVersion, second["document_version_id"])
            self.assertEqual(old.raw_body, self.body)
            self.assertEqual(new.raw_body, revised)
            self.assertEqual((old.version, new.version), (1, 2))
            self.assertEqual(len(status(session)["corpus"]), 16)
            with self.assertRaisesRegex(ValueError, "Only a current proposal"):
                decide(session, first["review_id"], "approve", "Out of order")
            rejected = decide(session, second["review_id"], "reject", "Editorial review required.")
            self.assertEqual(rejected["status"], "rejected")
            self.assertIsNone(rejected["publication"])
            self.assertEqual(publication(session), self.baseline["latest_publication"])
        self.assert_database_integrity()

    def test_failed_training_preserves_state(self):
        with transaction(self.engine, write=True) as session:
            with self.assertRaisesRegex(ValueError, "HTTPS URL"):
                ingest(session, DEMO_TITLE, self.body, "javascript:alert(1)")
            with self.assertRaisesRegex(ValueError, "at least 20 words"):
                ingest(session, DEMO_TITLE, "A title only.", DEMO_SOURCE)
            with self.assertRaisesRegex(ValueError, "insufficient vocabulary"):
                ingest(session, "Unsupported Vocabulary", " ".join(["xyzzyplugh"] * 30), "local:unsupported-vocab")
            self.assertEqual(status(session), self.baseline)
            with self.assertRaisesRegex(ValueError, "No such publication"):
                publication(session, "p4-pub-0999")
        self.assert_database_integrity()

    def test_rollback_restores_model_and_corpus(self):
        with self.assertRaisesRegex(RuntimeError, "abort caller request"):
            with transaction(self.engine, write=True) as session:
                ingest(session, DEMO_TITLE, self.body, DEMO_SOURCE)
                raise RuntimeError("abort caller request")
        with transaction(self.engine) as session:
            self.assertEqual(status(session), self.baseline)
        self.assert_database_integrity()


if __name__ == "__main__":
    unittest.main()
