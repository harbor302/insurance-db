import hashlib
import logging
from datetime import datetime, timezone
from pathlib import Path

from sqlalchemy import select
from sqlalchemy.orm import Mapped, mapped_column

import pipeline
from db import Base, transaction

MAX_BYTES = 100_000


class InputReceipt(Base):
    __tablename__ = "P4InputReceipt"
    filename: Mapped[str] = mapped_column(primary_key=True)
    digest: Mapped[str]
    state: Mapped[str]
    detail: Mapped[str]
    checked_at: Mapped[str]


def read_text_file(path):
    before = path.stat()
    with path.open("rb") as file:
        data = file.read(MAX_BYTES + 1)
    after = path.stat()
    # A file still being copied can wait for the next scan.
    if before.st_size == after.st_size and before.st_mtime_ns == after.st_mtime_ns:
        return data


def scan(engine, directory: Path):
    completed = []
    files = sorted(directory.glob("*.txt"))
    if not files:
        return completed
    with transaction(engine) as db:
        known = dict(db.execute(select(InputReceipt.filename, InputReceipt.digest)).all())
    for path in files:
        if path.is_symlink() or not path.is_file():
            continue
        try:
            data = read_text_file(path)
        except OSError as error:
            logging.warning("Cannot read %s (%s)", path.name, error)
            continue
        if data is None:
            continue

        digest = hashlib.sha256(data).hexdigest()
        if known.get(path.name) == digest:
            continue
        with transaction(engine, write=True) as db:
            receipt = db.get(InputReceipt, path.name)
            if receipt and receipt.digest == digest:
                continue
            if not receipt:
                receipt = InputReceipt(filename=path.name)
            try:
                if len(data) > MAX_BYTES:
                    raise ValueError("The source exceeds 100 KB.")
                title = path.stem.replace("-", " ").replace("_", " ").title()
                source = "local:" + path.stem.lower()
                result = pipeline.ingest(db, title, data.decode("utf-8-sig"), source)
                receipt.state = result["status"]
                receipt.detail = result["run_id"] or "Content already registered"
            except ValueError as error:
                receipt.state = "rejected"
                receipt.detail = str(error)
            receipt.digest = digest
            receipt.checked_at = datetime.now(timezone.utc).isoformat()
            db.add(receipt)
            completed.append((path.name, receipt.state))
    return completed


def recent_receipts(db):
    return db.scalars(select(InputReceipt).order_by(InputReceipt.checked_at.desc()).limit(5)).all()


def watch(engine, directory, stop):
    while not stop.wait(3):
        try:
            for name, state in scan(engine, directory):
                logging.info("Inbox %s: %s", name, state)
        except Exception:
            logging.exception("Inbox scan failed. Retrying on the next scan.")
