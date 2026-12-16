"""Exercise the Flask and file-inbox entry points on fresh copies of Part III."""

import hashlib
import unittest
from datetime import datetime, timedelta, timezone
from html.parser import HTMLParser
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest.mock import patch

from sqlalchemy import func, select, text

from app import SAMPLE, create_app
from db import transaction
from inbox import InputReceipt, scan
from pipeline import TextVersion, status
from policies import Quote, get_policy, list_policies

UPDATE_TITLE = "Blood Pressure Resource Update"
FIXED_TIME = datetime(2026, 12, 12, 18, tzinfo=timezone.utc)


class HiddenFields(HTMLParser):
    """Read the values a browser would submit with a specific form."""

    def __init__(self, action):
        super().__init__()
        self.action = action
        self.found = False
        self.in_form = False
        self.values = {}

    def handle_starttag(self, tag, attributes):
        attrs = dict(attributes)
        if tag == "form":
            self.in_form = attrs.get("action") == self.action
            self.found |= self.in_form
        elif self.in_form and tag == "input" and attrs.get("type") == "hidden":
            self.values[attrs["name"]] = attrs.get("value", "")

    def handle_endtag(self, tag):
        if tag == "form":
            self.in_form = False


class PrototypeIntegrationTest(unittest.TestCase):
    def setUp(self):
        workspace = TemporaryDirectory(prefix="p4-integration-")
        self.addCleanup(workspace.cleanup)
        self.app = create_app(Path(workspace.name))
        self.app.config["TESTING"] = True
        self.engine = self.app.extensions["insurance"]
        self.addCleanup(self.engine.dispose)
        self.incoming = self.app.extensions["inbox_path"]
        self.member = self.app.test_client()
        self.reviewer = self.app.test_client()
        self.body = SAMPLE.read_text(encoding="utf-8")
        clock = patch("policies._utcnow", return_value=FIXED_TIME)
        self.clock = clock.start()
        self.addCleanup(clock.stop)
        self.baseline = self.state()["latest_publication"]

    def state(self):
        with transaction(self.engine) as db:
            return status(db)

    def receipt(self, filename):
        with transaction(self.engine) as db:
            return db.get(InputReceipt, filename)

    def form_fields(self, page, action):
        self.assertEqual(page.status_code, 200)
        parser = HiddenFields(action)
        parser.feed(page.get_data(as_text=True))
        self.assertTrue(parser.found, f"Missing form for {action}")
        self.assertIn("csrf", parser.values)
        return parser.values

    def switch(self, client, page, role):
        fields = self.form_fields(page, "/workspace")
        response = client.post("/workspace", data={**fields, "role": role})
        expected = "/review" if role == "reviewer" else "/"
        self.assertEqual(response.status_code, 303)
        self.assertEqual(response.location, expected)
        return client.get(response.location)

    def decide(self, review_id, decision, reason, reviewer_page):
        action = f"/review/{review_id}/decision"
        fields = self.form_fields(reviewer_page, action)
        response = self.reviewer.post(action, data={**fields, "decision": decision, "reason": reason})
        self.assertEqual(response.status_code, 303)
        self.assertIn(review_id, response.location)
        return response

    def assert_integrity(self):
        with transaction(self.engine) as db:
            self.assertEqual(db.scalar(text("PRAGMA integrity_check")), "ok")
            self.assertEqual(db.execute(text("PRAGMA foreign_key_check")).all(), [])
            self.assertEqual(db.scalar(text("SELECT count(*) FROM vCoreBusinessViolation")), 0)

    def assert_receipt(self, path, state):
        receipt = self.receipt(path.name)
        self.assertIsNotNone(receipt)
        self.assertEqual(receipt.state, state)
        self.assertEqual(receipt.digest, hashlib.sha256(path.read_bytes()).hexdigest())
        return receipt

    def test_inbox_retries_and_revisions(self):
        item = self.incoming / SAMPLE.name
        item.write_text(self.body, encoding="utf-8")
        self.assertEqual(scan(self.engine, self.incoming), [(item.name, "trained")])
        initial_receipt = self.assert_receipt(item, "trained")
        first = self.state()["reviews"][0]
        self.assertEqual(initial_receipt.detail, first["run_id"])
        self.assertEqual(scan(self.engine, self.incoming), [])
        self.assertEqual(self.receipt(item.name).checked_at, initial_receipt.checked_at)

        duplicate = self.incoming / "duplicate-update.txt"
        duplicate.write_bytes(item.read_bytes())
        self.assertEqual(scan(self.engine, self.incoming), [(duplicate.name, "unchanged")])
        self.assert_receipt(duplicate, "unchanged")
        self.assertEqual(self.state()["current_run_id"], first["run_id"])

        item.write_text("Missing substantive source content.", encoding="utf-8")
        self.assertEqual(scan(self.engine, self.incoming), [(item.name, "rejected")])
        rejected = self.assert_receipt(item, "rejected")
        self.assertIn("20 words", rejected.detail)
        self.assertEqual(scan(self.engine, self.incoming), [])
        self.assertEqual(self.receipt(item.name).checked_at, rejected.checked_at)
        self.assertEqual(self.state()["current_run_id"], first["run_id"])

        revision = self.body + (
            "\n\nThe prevention section now groups resources about high blood pressure and heart health."
        )
        item.write_text(revision, encoding="utf-8")
        self.assertEqual(scan(self.engine, self.incoming), [(item.name, "trained")])
        second = self.state()["reviews"][0]
        self.assertEqual(self.assert_receipt(item, "trained").detail, second["run_id"])
        self.assertNotEqual(first["run_id"], second["run_id"])
        with transaction(self.engine) as db:
            old_version = db.get(TextVersion, first["input_document"]["document_version_id"])
            new_version = db.get(TextVersion, second["input_document"]["document_version_id"])
            self.assertEqual(old_version.document_id, new_version.document_id)
            self.assertEqual((old_version.version, new_version.version), (1, 2))
            self.assertEqual((old_version.raw_body, new_version.raw_body), (self.body, revision))
        self.assertEqual(self.state()["latest_publication"], self.baseline)
        self.assert_integrity()

    def test_two_files_can_be_reviewed_separately(self):
        (self.incoming / "plan notes.txt").write_text(self.body, encoding="utf-8")
        (self.incoming / "\u8840\u538b.txt").write_text(self.body + " Additional guidance on exercise.", encoding="utf-8")
        self.assertEqual([state for _, state in scan(self.engine, self.incoming)], ["trained", "trained"])
        newest, first = self.state()["reviews"]
        desk = self.switch(self.reviewer, self.reviewer.get("/"), "reviewer")
        self.decide(newest["review_id"], "reject", "Please revise.", desk)
        pending = self.reviewer.get("/review")
        self.decide(first["review_id"], "approve", "Sources checked.", pending)
        self.assertIn("Plan Notes", self.member.get("/").get_data(as_text=True))

    def test_failed_training_saves_only_the_inbox_receipt(self):
        item = self.incoming / "unmatched.txt"
        item.write_text("xyzzyplugh " * 30, encoding="utf-8")
        self.assertEqual(scan(self.engine, self.incoming), [(item.name, "rejected")])
        self.assertIn("insufficient vocabulary", self.receipt(item.name).detail)
        with transaction(self.engine) as db:
            self.assertEqual(db.scalar(select(func.count()).select_from(TextVersion)), 15)
        state = self.state()
        self.assertEqual(state["current_run_id"], "text-nmf-v1")
        self.assertEqual(state["reviews"], [])
        self.assertEqual(state["latest_publication"], self.baseline)

    def test_change_coverage_replaces_only_on_submit(self):
        form = self.form_fields(self.member.get("/"), "/quotes")
        form["rider"] = ["R_DEP", "R_SPEC"]
        quote = self.member.post("/quotes", data=form).location
        page = self.member.get(quote)
        consent = self.form_fields(page, quote + "/accept")
        edit = "/?change=" + quote.split("/")[-1]
        self.assertIn(edit, page.get_data(as_text=True))
        plan = self.member.get(edit)
        self.assertEqual(plan.get_data(as_text=True).count(" checked"), 2)
        self.assertIn("$912", plan.get_data(as_text=True))
        self.assertIn(quote, self.member.get("/policies").get_data(as_text=True))

        change = self.form_fields(plan, "/quotes")
        change["rider"] = "R_DEP"
        revised = self.member.post("/quotes", data=change).location
        self.assertEqual(self.member.post("/quotes", data=change).location, revised)
        self.assertIn("$816", self.member.get(revised).get_data(as_text=True))
        self.assertIn(revised, self.member.get(quote).get_data(as_text=True))
        self.assertNotIn(quote, self.member.get("/policies").get_data(as_text=True))
        stale = self.member.post(quote + "/accept", data={**consent, "consent": "yes"}, follow_redirects=True)
        self.assertIn("replaced", stale.get_data(as_text=True))
        action = revised + "/accept"
        current = self.form_fields(self.member.get(revised), action)
        issued = self.member.post(action, data={**current, "consent": "yes"})
        self.assertTrue(issued.location.startswith("/policies/"))
        with transaction(self.engine) as db:
            self.assertEqual(len(list_policies(db)), 1)

    def test_bad_premium_leaves_the_quote_open(self):
        fields = self.form_fields(self.member.get("/"), "/quotes")
        quote = self.member.post("/quotes", data=fields).location
        action = quote + "/accept"
        form = self.form_fields(self.member.get(quote), action)
        form.update(consent="yes", annual_total_cents="invalid")
        result = self.member.post(action, data=form, follow_redirects=True)
        self.assertIn("Invalid premium", result.get_data(as_text=True))
        with transaction(self.engine) as db:
            self.assertEqual(db.scalar(select(Quote.status)), "OFFERED")
            self.assertEqual(list_policies(db), [])

    def test_invalid_source_keeps_form_input(self):
        desk = self.switch(self.reviewer, self.reviewer.get("/"), "reviewer")
        fields = self.form_fields(desk, "/review/sources")
        fields.update(title="Blood pressure", source="local:guide", body="Too short for training.")
        response = self.reviewer.post("/review/sources", data=fields)
        self.assertEqual(response.status_code, 422)
        html = response.get_data(as_text=True)
        for key in ("title", "source", "body"):
            self.assertIn(fields[key], html)
        self.assertIn('id="new-source" open', html)

    def test_reviewer_form_rejection_leaves_member_edition_live(self):
        desk = self.switch(self.reviewer, self.reviewer.get("/"), "reviewer")
        fields = self.form_fields(desk, "/review/sources")
        form = {**fields, "source": f"local:{SAMPLE.stem}", "title": UPDATE_TITLE, "body": self.body}
        submitted = self.reviewer.post("/review/sources", data=form)
        self.assertEqual(submitted.status_code, 303)
        pending = self.state()["reviews"][0]
        self.assertTrue(pending["can_approve"])
        self.assertIn(pending["review_id"], submitted.location)
        duplicate = self.reviewer.post("/review/sources", data=form)
        self.assertEqual(duplicate.status_code, 303)
        self.assertEqual(len(self.state()["reviews"]), 1)

        desk = self.reviewer.get(submitted.location)
        self.assertIn(UPDATE_TITLE, desk.get_data(as_text=True))
        decision = self.decide(pending["review_id"], "reject", "Editorial changes needed.", desk)
        self.assertEqual(self.reviewer.get(decision.location).status_code, 200)
        self.assertEqual(self.state()["reviews"][0]["status"], "rejected")
        self.assertEqual(self.state()["latest_publication"], self.baseline)
        member_page = self.member.get("/")
        self.assertNotIn(UPDATE_TITLE, member_page.get_data(as_text=True))
        self.assertEqual(self.form_fields(member_page, "/quotes")["publication_id"], self.baseline["publication_id"])

    def test_publish_quote_and_retry_issue(self):
        original_fields = self.form_fields(self.member.get("/"), "/quotes")
        item = self.incoming / SAMPLE.name
        item.write_text(self.body, encoding="utf-8")
        self.assertEqual(scan(self.engine, self.incoming), [(item.name, "trained")])
        self.assert_receipt(item, "trained")
        self.assertNotIn(UPDATE_TITLE, self.member.get("/").get_data(as_text=True))

        desk = self.switch(self.reviewer, self.reviewer.get("/"), "reviewer")
        review = self.state()["reviews"][0]
        reason = "Verified the source and the suggested plan reading."
        self.decide(review["review_id"], "approve", reason, desk)
        edition = self.state()["latest_publication"]
        retry = self.decide(review["review_id"], "approve", "Retry of recorded decision.", desk)
        self.assertEqual(self.reviewer.get(retry.location).status_code, 200)
        self.assertEqual(self.state()["latest_publication"], edition)
        self.assertEqual(edition["sequence"], self.baseline["sequence"] + 1)
        self.assertEqual(edition["articles"][0]["title"], UPDATE_TITLE)
        models = self.reviewer.get("/models")
        self.assertEqual(models.status_code, 200)
        self.assertIn(review["run_id"], models.get_data(as_text=True))

        stale = self.member.post("/quotes", data=original_fields, follow_redirects=True)
        self.assertIn("The plan materials changed", stale.get_data(as_text=True))
        self.assertIn(UPDATE_TITLE, stale.get_data(as_text=True))
        form = {**self.form_fields(stale, "/quotes"), "rider": ["R_DEP", "R_SPEC"]}
        self.assertEqual(form["publication_id"], edition["publication_id"])
        offered = self.member.post("/quotes", data=form)
        self.assertEqual(offered.status_code, 303)
        self.assertEqual(self.member.post("/quotes", data=form).location, offered.location)

        issue_path = f"{offered.location}/accept"
        consent = self.form_fields(self.member.get(offered.location), issue_path)
        self.assertEqual(consent["annual_total_cents"], "91200")
        consent["consent"] = "yes"
        issued = self.member.post(issue_path, data=consent)
        self.assertEqual(issued.status_code, 303)
        self.assertTrue(issued.location.startswith("/policies/"))
        self.assertEqual(self.member.post(issue_path, data=consent).location, issued.location)
        confirmation = self.member.get(issued.location).get_data(as_text=True)
        self.assertIn("Policy issued", confirmation)
        self.assertIn(UPDATE_TITLE, confirmation)
        self.assertIn("Reading at issue", confirmation)

        with transaction(self.engine) as db:
            self.assertEqual(db.scalar(select(func.count()).select_from(Quote)), 1)
            policy, = list_policies(db)
            details = get_policy(db, policy["contract_id"])
            self.assertEqual(details["publication_id"], edition["publication_id"])
            self.assertEqual(policy["annual_total_cents"], 91200)
        self.assert_integrity()

    def test_workspaces_and_csrf_gate_mutations(self):
        plan = self.member.get("/")
        member_form = self.form_fields(plan, "/workspace")
        self.assertEqual(self.member.get("/review").location, "/")
        self.assertEqual(self.member.post("/workspace", data={"role": "reviewer"}).status_code, 400)
        self.assertEqual(self.member.post("/review/sources", data=member_form).status_code, 403)

        reviewer_page = self.switch(self.reviewer, self.reviewer.get("/"), "reviewer")
        self.assertEqual(reviewer_page.status_code, 200)
        reviewer_form = self.form_fields(reviewer_page, "/workspace")
        self.assertEqual(self.reviewer.get("/").location, "/review")
        self.assertEqual(self.reviewer.post("/review/sources", data=member_form).status_code, 400)
        self.assertEqual(self.reviewer.post("/quotes", data=reviewer_form).status_code, 403)
        self.assertEqual(self.state()["reviews"], [])
        self.assertEqual(self.state()["latest_publication"], self.baseline)
        with transaction(self.engine) as db:
            self.assertEqual(db.scalar(select(func.count()).select_from(Quote)), 0)

    def test_expired_offer_cannot_issue_from_browser(self):
        plan = self.member.get("/")
        offered = self.member.post("/quotes", data=self.form_fields(plan, "/quotes"))
        self.assertEqual(offered.status_code, 303)
        issue_path = f"{offered.location}/accept"
        quote = self.member.get(offered.location)
        consent = {**self.form_fields(quote, issue_path), "consent": "yes"}
        self.assertIn(offered.location, self.member.get("/policies").get_data(as_text=True))
        self.clock.return_value += timedelta(days=1)
        self.assertNotIn(offered.location, self.member.get("/policies").get_data(as_text=True))

        expired = self.member.get(offered.location).get_data(as_text=True)
        self.assertIn("This quote has expired", expired)
        self.assertNotIn('action="' + issue_path + '"', expired)
        rejected = self.member.post(issue_path, data=consent, follow_redirects=True)
        self.assertIn("The quote expired", rejected.get_data(as_text=True))
        with transaction(self.engine) as db:
            self.assertEqual(list_policies(db), [])


if __name__ == "__main__":
    unittest.main()
