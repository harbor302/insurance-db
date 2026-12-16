"""Local plan review and policy issuance demo."""
import argparse
import logging
from datetime import datetime
from pathlib import Path
import secrets
from threading import Event, Thread
from uuid import uuid4

from flask import Flask, abort, flash, redirect, render_template, request, session, url_for
from sqlalchemy import text

from db import Base, HERE, open_database, transaction
import inbox
import pipeline
import policies

SAMPLE = HERE / "examples" / "blood-pressure-resource-update.txt"


def money(cents):
    return f"${cents / 100:,.2f}".removesuffix(".00")


def display_date(value, with_time=False):
    if not value:
        return "—"
    day = datetime.fromisoformat(value)
    if day.tzinfo:
        day = day.astimezone(policies.PLAN_ZONE)
    return day.strftime("%b %d, %Y at %H:%M %Z" if with_time else "%b %d, %Y")


def create_app(directory=HERE / "var"):
    directory = Path(directory).resolve()
    incoming = directory / "inbox"
    incoming.mkdir(parents=True, exist_ok=True)
    engine = open_database(directory / "insurance.sqlite")
    Base.metadata.create_all(engine)
    with transaction(engine, write=True) as db:
        policies.seed(db)
        pipeline.seed(db)
        if db.execute(text("PRAGMA foreign_key_check")).first():
            raise RuntimeError("A foreign key failed during setup.")
    app = Flask(__name__)
    app.config.update(SECRET_KEY=secrets.token_bytes(32), MAX_CONTENT_LENGTH=150_000,
                      SESSION_COOKIE_SAMESITE="Strict", TRUSTED_HOSTS=["localhost", "127.0.0.1"])
    app.extensions.update(insurance=engine, inbox_path=incoming)
    app.jinja_env.filters.update(money=money, day=display_date)

    def home():
        return "/review" if session.get("role") == "reviewer" else "/"

    @app.before_request
    def check_request():
        if request.endpoint in (None, "static", "favicon"):
            return
        if "csrf" not in session:
            session["csrf"] = secrets.token_urlsafe(32)
        if request.method == "POST":
            token = request.form.get("csrf", "")
            if not secrets.compare_digest(session["csrf"].encode(), token.encode()):
                abort(400, "This form has expired. Refresh the page and try again.")

        reviewer_page = request.endpoint in ("review", "source", "decision", "model")
        is_reviewer = session.get("role") == "reviewer"
        if request.endpoint == "switch_role" or reviewer_page == is_reviewer:
            return
        if request.method == "POST":
            abort(403, "Switch to the appropriate workspace first.")
        return redirect(home())

    @app.after_request
    def protect_pages(response):
        response.headers["Content-Security-Policy"] = (
            "default-src 'self'; style-src 'self'; frame-ancestors 'none'; "
            "form-action 'self'; base-uri 'none'; object-src 'none'"
        )
        response.headers["X-Content-Type-Options"] = "nosniff"
        if request.endpoint != "static":
            response.headers["Cache-Control"] = "no-store"
        return response

    @app.errorhandler(ValueError)
    def rejected(error):
        flash(str(error), "error")
        if request.endpoint in ("source", "decision"):
            return review(), 422
        if request.endpoint == "create_quote":
            return redirect(url_for("member", change=request.form.get("replaces"),
                                    rider=request.form.getlist("rider") or [""]), 303)
        return redirect(home(), 303)

    @app.get("/favicon.ico")
    def favicon():
        return "", 204

    @app.post("/workspace")
    def switch_role():
        role = request.form["role"]
        if role not in ("member", "reviewer"):
            abort(400)
        session["role"] = role
        return redirect(home(), 303)

    @app.get("/")
    def member():
        change = request.args.get("change")
        selected = request.args.getlist("rider")
        with transaction(engine) as db:
            if change:
                offer = policies.get_quote(db, change)
                if offer["status"] != "OFFERED":
                    return redirect(url_for("quote", quote_id=change))
                if "rider" not in request.args:
                    selected = [r["rider_id"] for r in offer["riders"]]
            plan = policies.catalog(db)
            reading = pipeline.publication(db)
        total = plan["base_annual_cents"] + sum(
            r["annual_cents"] for r in plan["riders"] if r["rider_id"] in selected
        )
        return render_template("member.html", plan=plan, reading=reading, request_id=str(uuid4()),
                               selected=selected, total=total, change=change)

    @app.post("/quotes")
    def create_quote():
        with transaction(engine, write=True) as db:
            reading = pipeline.publication(db)
            if request.form["publication_id"] != reading["publication_id"]:
                raise ValueError("The plan materials changed. Review the latest edition before quoting.")
            offer = policies.create_quote(db, request.form.getlist("rider"), request.form["request_id"],
                                          reading["publication_id"], replaces=request.form.get("replaces"))
        return redirect(url_for("quote", quote_id=offer["quote_id"]), 303)

    @app.get("/quotes/<quote_id>")
    def quote(quote_id):
        with transaction(engine) as db:
            offer = policies.get_quote(db, quote_id)
            if offer["contract_id"]:
                return redirect(url_for("policy", contract_id=offer["contract_id"]))
            reading = pipeline.publication(db, offer["publication_id"])
        return render_template("quote.html", offer=offer, reading=reading)

    @app.post("/quotes/<quote_id>/accept")
    def accept(quote_id):
        if request.form.get("consent") != "yes":
            raise ValueError("Review and accept the terms first.")
        amount = request.form.get("annual_total_cents", type=int)
        if amount is None:
            raise ValueError("Invalid premium. Request a new quote.")
        with transaction(engine, write=True) as db:
            policy = policies.accept_quote(
                db, quote_id, terms_version=request.form["terms_version"], annual_total_cents=amount
            )
        return redirect(url_for("policy", contract_id=policy["contract_id"]), 303)

    @app.get("/policies")
    def history():
        with transaction(engine) as db:
            items = policies.list_policies(db)
            quotes = policies.list_open_quotes(db)
        return render_template("policies.html", items=items, quotes=quotes)

    @app.get("/policies/<contract_id>")
    def policy(contract_id):
        with transaction(engine) as db:
            item = policies.get_policy(db, contract_id)
            reading = pipeline.publication(db, item["publication_id"])
        return render_template("policy.html", item=item, reading=reading)

    @app.get("/review")
    def review():
        selected = request.view_args.get("review_id") or request.args.get("id")
        with transaction(engine) as db:
            reviews, current = pipeline.review_desk(db, selected)
            live = pipeline.publication(db)
            receipts = inbox.recent_receipts(db)
        return render_template(
            "review.html", reviews=reviews, current=current, live=live, receipts=receipts,
            sample=SAMPLE.read_text(encoding="utf-8")
        )

    @app.post("/review/sources")
    def source():
        with transaction(engine, write=True) as db:
            result = pipeline.ingest(db, request.form["title"], request.form["body"], request.form["source"])
        if result["changed"]:
            flash("Training complete. Review the proposed reading.")
        elif result["reason"] == "retitled":
            flash("Title updated. The pending review is still open.")
        elif result["reason"] == "fixed_title":
            flash("The text is unchanged. Only pending proposals can be renamed.")
        else:
            flash("Duplicate text. No training needed.")
        return redirect(url_for("review", id=result["review_id"]), 303)

    @app.post("/review/<review_id>/decision")
    def decision(review_id):
        with transaction(engine, write=True) as db:
            result = pipeline.decide(db, review_id, request.form["decision"], request.form["reason"])
        if result["status"] == "approved":
            flash("New reading published.")
        else:
            flash("Proposal rejected. The published edition is unchanged.")
        return redirect(url_for("review", id=review_id), 303)

    @app.get("/models")
    def model():
        with transaction(engine) as db:
            state = pipeline.model_history(db)
        return render_template("models.html", state=state)

    return app


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--data-dir", type=Path, default=HERE / "var")
    parser.add_argument("--port", type=int, default=5084)
    parser.add_argument("--no-watch", action="store_true")
    args = parser.parse_args()
    logging.basicConfig(level=logging.INFO)
    app = create_app(args.data_dir)
    stop = Event()
    if not args.no_watch:
        worker = Thread(target=inbox.watch, args=(app.extensions["insurance"],
                        app.extensions["inbox_path"], stop), daemon=True)
        worker.start()
    try:
        app.run(host="127.0.0.1", port=args.port, use_reloader=False)
    finally:
        stop.set()
        if not args.no_watch:
            worker.join()
        app.extensions["insurance"].dispose()
