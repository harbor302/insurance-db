"""Versioned text training and plan publication in the caller's SQLite transaction."""

from collections import Counter
import csv
import hashlib
import io
import json
import re
import unicodedata
import warnings
from datetime import datetime, timezone
from importlib.metadata import version as package_version
from pathlib import Path
from urllib.parse import urlsplit, urlunsplit

import joblib
import numpy as np
from sklearn.decomposition import NMF
from sklearn.exceptions import ConvergenceWarning
from sklearn.feature_extraction.text import TfidfVectorizer
from sklearn.metrics.pairwise import cosine_similarity
from sqlalchemy import (
    CheckConstraint, ForeignKey, JSON, LargeBinary, String, Text, UniqueConstraint,
    func, select, text,
)
from sqlalchemy.orm import Mapped, Session, mapped_column

from db import Base

PART3 = Path(__file__).resolve().parents[1] / "part3"
PART3_MANIFEST_SHA256 = "e4d2b48b7ed19f90cee34fff1beb404583fd99077758c2c1608248d5639fd75c"
BASELINE_MODEL_SHA256 = "d14e3d15e5d6f88bf36f91d344f0c0c856e5f08ad9191a01c8ec6e76dcf078ac"
PLAN_ID = "PLAN_AH"
BASELINE_DOCUMENT_ID = "nlm-diabetestype2"
TOPIC_COUNT = 5
RANDOM_SEED = 3447
RANKING_METHOD = (
    "Each score compares an article with the new text, using 70% word similarity and 30% topic "
    "similarity. We show up to two articles with word similarity of at least 0.02 and a total score of at least 0.10."
)


class TextDocument(Base):
    __tablename__ = "P4TextDocument"

    document_id: Mapped[str] = mapped_column(String, primary_key=True)
    source: Mapped[str] = mapped_column(String, unique=True)
    source_kind: Mapped[str] = mapped_column(String)


class TextVersion(Base):
    __tablename__ = "P4TextVersion"
    __table_args__ = (
        UniqueConstraint("document_id", "version"),
        CheckConstraint("version > 0"),
    )

    document_version_id: Mapped[str] = mapped_column(String, primary_key=True)
    document_id: Mapped[str] = mapped_column(ForeignKey("P4TextDocument.document_id"))
    version: Mapped[int]
    title: Mapped[str] = mapped_column(String)
    body: Mapped[str] = mapped_column(Text)
    body_sha256: Mapped[str] = mapped_column(String(64), index=True)
    source_sha256: Mapped[str] = mapped_column(String(64))
    raw_source_path: Mapped[str] = mapped_column(String)
    raw_body: Mapped[str | None] = mapped_column(Text)
    created_at: Mapped[str] = mapped_column(String)


class TextRun(Base):
    __tablename__ = "P4TextRun"
    __table_args__ = (CheckConstraint("kind IN ('baseline', 'retrain')"),)

    run_id: Mapped[str] = mapped_column(String, primary_key=True)
    sequence: Mapped[int] = mapped_column(unique=True)
    kind: Mapped[str] = mapped_column(String)
    created_at: Mapped[str] = mapped_column(String)
    document_count: Mapped[int]
    corpus_sha256: Mapped[str] = mapped_column(String(64))
    artifact_sha256: Mapped[str] = mapped_column(String(64))
    artifact: Mapped[bytes] = mapped_column(LargeBinary, deferred=True)
    metrics: Mapped[dict] = mapped_column(JSON)
    topics: Mapped[list] = mapped_column(JSON)


class TextScore(Base):
    __tablename__ = "P4TextScore"

    run_id: Mapped[str] = mapped_column(ForeignKey("P4TextRun.run_id"), primary_key=True)
    document_version_id: Mapped[str] = mapped_column(
        ForeignKey("P4TextVersion.document_version_id"), primary_key=True, index=True,
    )
    loadings: Mapped[list] = mapped_column(JSON)
    shares: Mapped[list] = mapped_column(JSON)


class PlanReview(Base):
    __tablename__ = "P4PlanReview"
    __table_args__ = (CheckConstraint("status IN ('pending', 'approved', 'rejected')"),)

    review_id: Mapped[str] = mapped_column(String, primary_key=True)
    run_id: Mapped[str] = mapped_column(ForeignKey("P4TextRun.run_id"), unique=True)
    document_version_id: Mapped[str] = mapped_column(ForeignKey("P4TextVersion.document_version_id"))
    status: Mapped[str] = mapped_column(String)
    created_at: Mapped[str] = mapped_column(String)
    decided_at: Mapped[str | None] = mapped_column(String)
    reason: Mapped[str | None] = mapped_column(Text)
    input_document: Mapped[dict] = mapped_column(JSON)
    suggestions: Mapped[list] = mapped_column(JSON)


class PlanPublication(Base):
    __tablename__ = "P4PlanPublication"
    __table_args__ = (UniqueConstraint("plan_id", "sequence"),)

    publication_id: Mapped[str] = mapped_column(String, primary_key=True)
    sequence: Mapped[int]
    plan_id: Mapped[str] = mapped_column(String)
    run_id: Mapped[str] = mapped_column(ForeignKey("P4TextRun.run_id"))
    published_at: Mapped[str] = mapped_column(String)
    review_id: Mapped[str | None] = mapped_column(ForeignKey("P4PlanReview.review_id"), unique=True)
    reason: Mapped[str] = mapped_column(Text)
    articles: Mapped[list] = mapped_column(JSON)


def _sha(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def _now() -> str:
    return datetime.now(timezone.utc).isoformat()


def _canonical_text(value: str) -> str:
    return " ".join(unicodedata.normalize("NFC", value).split())


def _source_key(source: str) -> tuple[str, str]:
    if not isinstance(source, str) or not source.strip() or len(source) > 500:
        raise ValueError("A source HTTPS URL or local slug is required (500 characters maximum).")
    source = unicodedata.normalize("NFC", source.strip())
    if source.startswith("local:"):
        name = source[6:].lower()
        if not name or len(name) > 160 or not name.isprintable() or "/" in name or "\\" in name:
            raise ValueError("Use a local filename of up to 160 characters without a folder path.")
        return "local:" + name, "local"
    if re.search(r"[\s\x00-\x1f\x7f\\]", source):
        raise ValueError("A source URL or slug cannot contain spaces or control characters.")
    slug = source.lower()
    if re.fullmatch(r"[a-z0-9][a-z0-9._-]{0,99}", slug):
        return "local:" + slug, "local"
    try:
        parts = urlsplit(source)
        port = parts.port
    except ValueError as exc:
        raise ValueError("The HTTPS source URL is malformed.") from exc
    if parts.scheme != "https" or not parts.hostname or parts.username is not None or port not in (None, 443):
        raise ValueError("Provide an HTTPS URL without user credentials or a local source slug.")
    if not re.fullmatch(r"[A-Za-z0-9.-]+\.[A-Za-z]{2,63}", parts.hostname):
        raise ValueError("The HTTPS source must identify a named publisher.")
    return urlunsplit(("https", parts.hostname.lower(), parts.path or "/", parts.query, "")), "https"


def _validate(title: str, body: str, source: str) -> tuple[str, str, str, str]:
    if not isinstance(title, str) or not isinstance(body, str):
        raise ValueError("Provide a text title and document body.")
    if len(title) > 300 or len(body) > 60_000 or re.search(r"[\x00-\x08\x0b\x0c\x0e-\x1f\x7f\ud800-\udfff]", title + body):
        raise ValueError("Provide plain UTF-8 text within the title and document size limits.")
    title = _canonical_text(title)
    if not title or len(title) > 160:
        raise ValueError("Enter a title of 1–160 characters.")
    canonical_body = _canonical_text(body)
    if len(re.findall(r"\b[^\W\d_]{2,}\b", canonical_body)) < 20:
        raise ValueError("Provide at least 20 words of unstructured source prose.")
    if unicodedata.normalize("NFC", body).strip().startswith("<"):
        raise ValueError("Provide the article's plain text instead of HTML markup.")
    source, source_kind = _source_key(source)
    return title, canonical_body, source, source_kind


def _verified_part3_inputs() -> tuple[bytes, list[tuple[dict, str]], dict, list[dict]]:
    manifest_bytes = (PART3 / "MANIFEST.sha256").read_bytes()
    if _sha(manifest_bytes) != PART3_MANIFEST_SHA256:
        raise ValueError("The Part III manifest does not match the trusted submitted snapshot.")
    manifest = {}
    for line in manifest_bytes.decode().splitlines():
        digest, file_name = line.split("  ", 1)
        manifest[file_name] = digest

    def verified(relative: str) -> bytes:
        payload = (PART3 / relative).read_bytes()
        if _sha(payload) != manifest[relative]:
            raise ValueError(f"Part III checksum mismatch for {relative}.")
        return payload

    artifact = verified("ml/text_topics.joblib")
    if _sha(artifact) != BASELINE_MODEL_SHA256:
        raise ValueError("The Part III estimator is not the trusted submitted model.")
    run_manifest = json.loads(verified("ml/run_manifest.json"))
    environment = run_manifest["packages"]
    if any(package_version(name) != expected for name, expected in environment.items()):
        raise ValueError("Install the pinned Part III model dependencies before seeding.")
    catalog = list(csv.DictReader(io.StringIO(verified("ml/document_catalog.csv").decode())))
    documents = []
    for row in catalog:
        saved = verified("ml/" + row["text_relative_path"])
        source = verified("input/part2/lake/" + row["raw_relative_path"])
        if _sha(saved) != row["text_sha256"] or _sha(source) != row["raw_sha256"]:
            raise ValueError(f"Part III document lineage differs for {row['document_id']}.")
        _, body = saved.decode().split("\n\n", 1)
        documents.append((row, body))
    metrics = json.loads(verified("ml/metrics.json"))["text"]
    scores = list(csv.DictReader(io.StringIO(verified("ml/document_scores.csv").decode())))
    archived_metrics = {
        "relative_training_reconstruction_error": metrics["relative_training_reconstruction_error"],
        "part3_training_completed_utc": run_manifest["completed_utc"],
        "part3_training_script_sha256": run_manifest["source_script_sha256"],
    }
    return artifact, documents, archived_metrics, scores


def _latest_corpus(session: Session) -> list[TextVersion]:
    latest = (
        select(TextVersion.document_id, func.max(TextVersion.version).label("version"))
        .group_by(TextVersion.document_id)
        .subquery()
    )
    return list(session.scalars(
        select(TextVersion)
        .join(latest, (TextVersion.document_id == latest.c.document_id) & (TextVersion.version == latest.c.version))
        .order_by(TextVersion.document_id)
    ))


def _current_run(session: Session) -> TextRun | None:
    return session.scalar(select(TextRun).order_by(TextRun.sequence.desc()).limit(1))


def _model_metrics(matrix, weights, components) -> tuple[dict, np.ndarray]:
    if components.shape != (TOPIC_COUNT, matrix.shape[1]) or weights.shape != (matrix.shape[0], TOPIC_COUNT):
        raise ValueError("Text model dimensions do not match the corpus.")
    totals = weights.sum(axis=1)
    if (
        not np.isfinite(weights).all() or not np.isfinite(components).all()
        or (weights < 0).any() or (components < 0).any() or (components.sum(axis=1) <= 1e-12).any()
    ):
        raise ValueError("Text model returned empty topics or invalid loadings.")
    if (np.diff(matrix.indptr) == 0).any() or (totals <= 1e-12).any():
        raise ValueError("A source has insufficient vocabulary coverage for the text model.")
    shares = weights / totals[:, None]
    # Compute the Frobenius residual without constructing a dense document-term matrix.
    observed = float(matrix.multiply(matrix).sum())
    predicted = float(np.sum((weights @ (components @ components.T)) * weights))
    overlap = float(np.sum((matrix @ components.T) * weights))
    error = float(np.sqrt(max(observed + predicted - 2 * overlap, 0.0) / observed))
    if not np.isfinite(error) or error > 1.000001 or not np.allclose(shares.sum(axis=1), 1):
        raise ValueError("Text model failed reconstruction or score validation.")
    return {
        "relative_training_reconstruction_error": error,
        "vocabulary_features": matrix.shape[1],
        "topics": TOPIC_COUNT,
        "scored_documents": matrix.shape[0],
        "quality_status": "passed",
        "evaluation_scope": "In-corpus reconstruction and coverage check, not a relevance or accuracy measure.",
    }, shares


def _record_run(
    session: Session, sequence: int, kind: str, corpus: list[TextVersion], artifact: bytes,
    vectorizer, model, matrix, weights, expected_error: float | None = None,
) -> tuple[TextRun, np.ndarray]:
    metrics, shares = _model_metrics(matrix, weights, model.components_)
    if expected_error is not None and abs(metrics["relative_training_reconstruction_error"] - expected_error) > 1e-10:
        raise ValueError("The trusted Part III model does not reconstruct its archived metric.")
    words = vectorizer.get_feature_names_out()
    topics = [
        {"topic_id": f"T{i}", "words": words[np.argsort(component)[::-1][:8]].tolist()}
        for i, component in enumerate(model.components_, start=1)
    ]
    inputs = [[doc.document_version_id, doc.body_sha256, doc.source_sha256] for doc in corpus]
    run = TextRun(
        run_id=f"text-nmf-v{sequence}", sequence=sequence, kind=kind, created_at=_now(),
        document_count=len(corpus), corpus_sha256=_sha(json.dumps(inputs, separators=(",", ":")).encode()),
        artifact_sha256=_sha(artifact), artifact=artifact,
        metrics={**metrics, "iterations": int(model.n_iter_), "random_seed": RANDOM_SEED}, topics=topics,
    )
    session.add(run)
    session.flush()
    session.add_all([
        TextScore(
            run_id=run.run_id, document_version_id=doc.document_version_id,
            loadings=weights[index].tolist(), shares=shares[index].tolist(),
        )
        for index, doc in enumerate(corpus)
    ])
    session.flush()
    return run, shares


def _fit_run(session: Session, sequence: int, corpus: list[TextVersion]):
    vectorizer = TfidfVectorizer(
        stop_words="english", ngram_range=(1, 2), min_df=2, max_df=0.9, sublinear_tf=True, norm="l2",
    )
    training_bodies = []
    index_by_hash = {}
    rows = []
    for document in corpus:
        digest = document.body_sha256
        if digest not in index_by_hash:
            index_by_hash[digest] = len(training_bodies)
            training_bodies.append(_canonical_text(document.body))
        rows.append(index_by_hash[digest])
    training_matrix = vectorizer.fit_transform(training_bodies)
    model = NMF(
        n_components=TOPIC_COUNT, init="nndsvda", solver="cd", max_iter=3000, tol=1e-5, random_state=RANDOM_SEED,
    )
    with warnings.catch_warnings():
        warnings.filterwarnings("error", category=ConvergenceWarning)
        try:
            training_weights = model.fit_transform(training_matrix)
        except ConvergenceWarning as exc:
            raise ValueError("Retraining did not converge. The previous model and publication remain active.") from exc
    payload = io.BytesIO()
    joblib.dump({
        "vectorizer": vectorizer,
        "model": model,
        "document_ids": [doc.document_id for doc in corpus],
        "document_version_ids": [doc.document_version_id for doc in corpus],
        "scikit_learn_version": package_version("scikit-learn"),
    }, payload, compress=3)
    matrix = training_matrix[rows]
    run, shares = _record_run(
        session, sequence, "retrain", corpus, payload.getvalue(), vectorizer, model, matrix, training_weights[rows],
    )
    run.metrics = {**run.metrics, "unique_training_documents": len(training_bodies)}
    return run, matrix, shares


def _document_payload(document: TextDocument, version: TextVersion, run: TextRun, shares: list[float]) -> dict:
    strongest = int(np.argmax(shares))
    topic = run.topics[strongest]
    excerpt = _canonical_text(version.body)
    if len(excerpt) > 320:
        excerpt = excerpt[:319].rsplit(" ", 1)[0] + "…"
    source_kind = document.source_kind if version.raw_body is None else (
        "https" if document.source.startswith("https://") else "local"
    )
    return {
        "document_id": document.document_id, "document_version_id": version.document_version_id,
        "version": version.version, "title": version.title, "source": document.source, "source_kind": source_kind,
        "body_sha256": version.body_sha256, "source_sha256": version.source_sha256,
        "raw_source_path": version.raw_source_path, "excerpt": excerpt, "created_at": version.created_at,
        "topic_id": topic["topic_id"], "topic_words": topic["words"], "topic_share": float(shares[strongest]),
        "topic_scores": [{"topic_id": t["topic_id"], "share": float(score)} for t, score in zip(run.topics, shares)],
    }


def _article(document, body, role, matched_title=None, text_similarity=None, topic_similarity=None):
    score = None
    if matched_title:
        score = 0.70 * text_similarity + 0.30 * topic_similarity
    return {
        **document, "body": body, "role": role, "matched_title": matched_title,
        "similarity": score, "text_similarity": text_similarity, "topic_similarity": topic_similarity,
    }


def _unapproved_versions(session):
    return set(session.scalars(select(PlanReview.document_version_id).where(PlanReview.status != "approved")))


def _suggestions(session: Session, run: TextRun, corpus: list[TextVersion], matrix, shares, focus: TextVersion):
    documents = {row.document_id: row for row in session.scalars(select(TextDocument))}
    focus_index = next(i for i, row in enumerate(corpus) if row.document_version_id == focus.document_version_id)
    focus_payload = _document_payload(documents[focus.document_id], focus, run, shares[focus_index].tolist())
    plan_documents = set(session.scalars(text(
        "SELECT DISTINCT document_id FROM v_plan_topic_evidence WHERE plan_id = :plan AND run_id = 'text-nmf-v1'"
    ), {"plan": PLAN_ID}))
    lexical = cosine_similarity(matrix[focus_index], matrix)[0]
    thematic = cosine_similarity(shares[focus_index].reshape(1, -1), shares)[0]
    # Keep pending and rejected edits in the training set, but out of other reading lists.
    withheld = _unapproved_versions(session)
    related = []
    for index, version in enumerate(corpus):
        if version.document_version_id in withheld or version.document_id not in plan_documents:
            continue
        if version.body_sha256 == focus.body_sha256:
            continue
        text_similarity = float(np.clip(lexical[index], 0, 1))
        topic_similarity = float(np.clip(thematic[index], 0, 1))
        if text_similarity < 0.02:
            continue
        document = _document_payload(documents[version.document_id], version, run, shares[index].tolist())
        article = _article(document, version.body, "related_resource", focus.title, text_similarity, topic_similarity)
        if article["similarity"] >= 0.10:
            related.append(article)
    related.sort(key=lambda article: (-article["similarity"], article["document_id"]))
    if not related:
        return focus_payload, []
    updated = _article(focus_payload, focus.body, "updated_source")
    return focus_payload, [updated, *related[:2]]


def seed(session: Session) -> None:
    """Verify and archive the existing Part III model and initial customer evidence once."""
    if session.scalar(select(TextRun.run_id).limit(1)):
        return
    artifact, catalog, archived_metrics, rows = _verified_part3_inputs()
    # Load only the archived estimator that passed the checksum checks.
    fitted = joblib.load(io.BytesIO(artifact))
    expected_error = archived_metrics.pop("relative_training_reconstruction_error")
    ids = [row["document_id"] for row, _ in catalog]
    if ids != fitted["document_ids"] or len(ids) != 15:
        raise ValueError("The original model and corpus document order do not match.")
    vectorizer, model = fitted["vectorizer"], fitted["model"]
    score_lookup = {(row["document_id"], row["topic_id"]): float(row["loading"]) for row in rows}
    if len(rows) != len(score_lookup) or len(score_lookup) != len(ids) * TOPIC_COUNT:
        raise ValueError("The Part III catalog does not contain the original topic scores.")
    weights = np.array([[score_lookup[doc_id, f"T{i}"] for i in range(1, TOPIC_COUNT + 1)] for doc_id in ids])
    matrix = vectorizer.transform([body for _, body in catalog])
    corpus = []
    document_objects = {}
    created_at = _now()
    for row, body in catalog:
        document_id = row["document_id"]
        document = TextDocument(document_id=document_id, source=row["source_url"], source_kind="medlineplus")
        version = TextVersion(
            document_version_id=document_id + "-v1", document_id=document_id, version=1,
            title=row["title"], body=body, body_sha256=_sha(_canonical_text(body).encode()),
            source_sha256=row["raw_sha256"], raw_source_path="part3/input/part2/lake/" + row["raw_relative_path"],
            created_at=created_at,
        )
        document_objects[document_id] = document
        corpus.append(version)
    with session.begin_nested():
        session.add_all(document_objects.values())
        session.flush()
        session.add_all(corpus)
        session.flush()
        run, shares = _record_run(
            session, 1, "baseline", corpus, artifact, vectorizer, model, matrix, weights,
            expected_error=expected_error,
        )
        run.metrics = {**run.metrics, **archived_metrics}
        inherits_plan_evidence = session.scalar(text(
            "SELECT count(*) FROM v_plan_topic_evidence WHERE plan_id=:plan AND document_id=:document AND run_id=:run"
        ), {"plan": PLAN_ID, "document": BASELINE_DOCUMENT_ID, "run": run.run_id})
        if not inherits_plan_evidence:
            raise ValueError("The Part III plan is missing its baseline evidence association.")
        idx = ids.index(BASELINE_DOCUMENT_ID)
        payload = _document_payload(document_objects[BASELINE_DOCUMENT_ID], corpus[idx], run, shares[idx].tolist())
        _publish(session, run.run_id, None, "Inherited from the Part III PLAN_AH evidence link.", [
            _article(payload, corpus[idx].body, "baseline_resource"),
        ])


def _ingest_result(version: TextVersion, run_id: str, review: dict | None = None, reason: str | None = None) -> dict:
    changed = review is not None
    return {
        "status": "trained" if changed else "unchanged", "changed": changed, "document_id": version.document_id,
        "document_version_id": version.document_version_id, "run_id": run_id, "reason": reason,
        "review_id": review["review_id"] if review else None, "review": review,
    }


def ingest(session: Session, title: str, body: str, source: str) -> dict:
    title, canonical_body, source, source_kind = _validate(title, body, source)
    body_sha = _sha(canonical_body.encode())
    current_run = _current_run(session)
    if current_run is None:
        seed(session)
        current_run = _current_run(session)
    document = session.scalar(select(TextDocument).where(TextDocument.source == source))
    current_versions = {row.document_id: row for row in _latest_corpus(session)}
    prior = current_versions.get(document.document_id) if document else None
    if prior is not None and prior.body_sha256 == body_sha:
        result = _ingest_result(prior, current_run.run_id, reason="same_source_and_content")
        draft = session.scalar(select(PlanReview).where(
            PlanReview.document_version_id == prior.document_version_id, PlanReview.status == "pending",
        ))
        if draft:
            result.update(review_id=draft.review_id, run_id=draft.run_id)
        if prior.title != title:
            if not draft:
                return _ingest_result(prior, current_run.run_id, reason="fixed_title")
            prior.title = title
            draft.input_document = {**draft.input_document, "title": title}
            draft.suggestions = [
                {**a, "title": title} if i == 0 else {**a, "matched_title": title}
                for i, a in enumerate(draft.suggestions)
            ]
            result["reason"] = "retitled"
        return result
    if document is None:
        duplicate = next((row for row in current_versions.values() if row.body_sha256 == body_sha), None)
        if duplicate is not None:
            return _ingest_result(duplicate, current_run.run_id, reason="duplicate_content")
    with session.begin_nested():
        if document is None:
            document = TextDocument(
                document_id="p4-" + _sha(source.encode())[:20], source=source, source_kind=source_kind,
            )
            session.add(document)
            session.flush()
        version_number = prior.version + 1 if prior else 1
        version = TextVersion(
            document_version_id=f"{document.document_id}-v{version_number}", document_id=document.document_id,
            version=version_number, title=title, body=body.strip(), body_sha256=body_sha,
            source_sha256=_sha(body.encode()), raw_source_path=source, raw_body=body, created_at=_now(),
        )
        session.add(version)
        session.flush()
        current_versions[version.document_id] = version
        corpus = [current_versions[document_id] for document_id in sorted(current_versions)]
        run, matrix, shares = _fit_run(session, current_run.sequence + 1, corpus)
        focus, suggestions = _suggestions(session, run, corpus, matrix, shares, version)
        review = PlanReview(
            review_id=f"review-{run.run_id}", run_id=run.run_id, document_version_id=version.document_version_id,
            status="pending", created_at=_now(), input_document=focus, suggestions=suggestions,
        )
        session.add(review)
        session.flush()
    return _ingest_result(version, run.run_id, _review_payload(session, review))


def _run_payload(run: TextRun, current: str) -> dict:
    return {
        "run_id": run.run_id, "sequence": run.sequence, "kind": run.kind, "created_at": run.created_at,
        "document_count": run.document_count, "corpus_sha256": run.corpus_sha256,
        "artifact_sha256": run.artifact_sha256, "metrics": run.metrics, "topics": run.topics,
        "is_current": current == run.run_id,
    }


def _review_payload(session, review):
    state, articles = review.status, review.suggestions
    if state == "pending":
        focus = review.input_document
        newer = select(TextVersion.document_version_id).where(
            TextVersion.document_id == focus["document_id"], TextVersion.version > focus["version"]
        )
        if session.scalar(newer):
            state = "superseded"
        elif articles:
            # Older databases can contain suggestions made before review checks were added.
            withheld = _unapproved_versions(session)
            matches = [a for a in articles[1:] if a["document_version_id"] not in withheld]
            articles = [articles[0], *matches] if matches else []
    return {
        "review_id": review.review_id, "status": state, "run_id": review.run_id,
        "created_at": review.created_at, "input_document": review.input_document, "suggestions": articles,
        "reason": review.reason, "decided_at": review.decided_at,
        "can_approve": state == "pending" and bool(articles), "ranking_method": RANKING_METHOD,
    }


def _publication_payload(row: PlanPublication) -> dict:
    return {
        "publication_id": row.publication_id, "sequence": row.sequence, "plan_id": row.plan_id,
        "run_id": row.run_id, "published_at": row.published_at, "review_id": row.review_id,
        "reason": row.reason, "articles": row.articles,
    }


def publication(session: Session, publication_id: str | None = None) -> dict | None:
    if publication_id is not None:
        row = session.get(PlanPublication, publication_id)
        if row is None:
            raise ValueError("No such publication.")
    else:
        row = session.scalar(
            select(PlanPublication).where(PlanPublication.plan_id == PLAN_ID).order_by(PlanPublication.sequence.desc()).limit(1)
        )
    return _publication_payload(row) if row else None


def _publish(session: Session, run_id: str, review_id: str | None, reason: str, articles: list[dict]) -> dict:
    latest = session.scalar(select(func.max(PlanPublication.sequence)).where(PlanPublication.plan_id == PLAN_ID)) or 0
    row = PlanPublication(
        publication_id=f"p4-pub-{latest + 1:04d}", sequence=latest + 1, plan_id=PLAN_ID, run_id=run_id,
        published_at=_now(), review_id=review_id, reason=reason, articles=articles,
    )
    session.add(row)
    session.flush()
    return _publication_payload(row)


def decide(session: Session, review_id: str, decision: str, reason: str) -> dict:
    if decision not in ("approve", "reject"):
        raise ValueError("The decision must be approve or reject.")
    if not isinstance(reason, str) or not reason.strip() or len(reason.strip()) > 1000:
        raise ValueError("Enter a review reason of 1–1,000 characters.")
    reason = reason.strip()
    review = session.get(PlanReview, review_id)
    if review is None:
        raise ValueError("No such review.")
    requested_status = "approved" if decision == "approve" else "rejected"
    proposal = _review_payload(session, review)
    if review.status == requested_status:
        existing = session.scalar(select(PlanPublication).where(PlanPublication.review_id == review_id))
        return {
            "status": review.status,
            "review": proposal,
            "publication": _publication_payload(existing) if existing else None,
        }
    if review.status != "pending":
        raise ValueError("This review already has a recorded decision.")
    if proposal["status"] == "superseded" or (decision == "approve" and not proposal["can_approve"]):
        raise ValueError("Only a current proposal with supported source matches can be approved.")
    review.suggestions = proposal["suggestions"]
    review.status, review.reason, review.decided_at = requested_status, reason, _now()
    session.flush()
    published = None
    if decision == "approve":
        published = _publish(session, review.run_id, review.review_id, reason, review.suggestions)
    return {"status": review.status, "review": _review_payload(session, review), "publication": published}


def review_desk(session, selected):
    # Only the selected proposal needs article bodies.
    query = (
        select(PlanReview.review_id, PlanReview.run_id, PlanReview.status,
               TextVersion.document_id, TextVersion.title, TextVersion.version)
        .join(TextVersion).join(TextRun, PlanReview.run_id == TextRun.run_id)
        .order_by(TextRun.sequence.desc())
    )
    history = []
    seen = set()
    for row in session.execute(query).mappings():
        item = dict(row)
        if item["status"] == "pending" and item["document_id"] in seen:
            item["status"] = "superseded"
        seen.add(item["document_id"])
        history.append(item)
    if not history:
        return history, None
    default = next((r for r in history if r["status"] == "pending"), history[0])
    chosen = next((r for r in history if r["review_id"] == selected), default)
    return history, _review_payload(session, session.get(PlanReview, chosen["review_id"]))


def model_history(session):
    runs = session.scalars(select(TextRun).order_by(TextRun.sequence.desc())).all()
    current = runs[0] if runs else None
    counts = Counter()
    if current:
        scores = select(TextScore.shares).where(TextScore.run_id == current.run_id)
        for shares in session.scalars(scores):
            topic = current.topics[int(np.argmax(shares))]
            counts[topic["topic_id"]] += 1
    return {
        "runs": runs, "current_run": current, "counts": counts,
        "latest_publication": publication(session),
    }


def status(session):
    """Full snapshot for checking the database after a run."""
    runs = session.scalars(select(TextRun).order_by(TextRun.sequence.desc())).all()
    current = runs[0] if runs else None
    run_id = current.run_id if current else None
    rows = session.execute(
        select(TextDocument, TextVersion, TextScore)
        .join(TextVersion, TextVersion.document_id == TextDocument.document_id)
        .join(TextScore, TextScore.document_version_id == TextVersion.document_version_id)
        .where(TextScore.run_id == run_id)
        .order_by(TextVersion.title, TextDocument.document_id)
    )
    return {
        "plan_id": PLAN_ID, "current_run_id": run_id,
        "current_run": _run_payload(current, run_id) if current else None,
        "corpus": [_document_payload(doc, rev, current, score.shares) for doc, rev, score in rows],
        "runs": [_run_payload(run, run_id) for run in runs],
        "reviews": [_review_payload(session, r) for r in session.scalars(
            select(PlanReview).join(TextRun).order_by(TextRun.sequence.desc())
        )],
        "latest_publication": publication(session),
    }
