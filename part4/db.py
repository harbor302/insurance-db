import hashlib
import os
from contextlib import contextmanager
from pathlib import Path
from tempfile import NamedTemporaryFile

from sqlalchemy import URL, create_engine, event
from sqlalchemy.orm import DeclarativeBase, Session

HERE = Path(__file__).resolve().parent
PART3 = HERE.parent / "part3"
WORKING_DB = HERE / "var" / "insurance.sqlite"


class Base(DeclarativeBase):
    pass


def initialize_database(path):
    if path.exists():
        return

    name = "database/insurance_part3.sqlite"
    manifest = (PART3 / "MANIFEST.sha256").read_text().splitlines()
    expected = next(line.split()[0] for line in manifest if line.endswith("  " + name))
    snapshot = (PART3 / name).read_bytes()
    if hashlib.sha256(snapshot).hexdigest() != expected:
        raise ValueError("The Part III database does not match its manifest.")

    # A second startup must never replace an existing working database.
    path.parent.mkdir(parents=True, exist_ok=True)
    with NamedTemporaryFile(dir=path.parent) as temp:
        temp.write(snapshot)
        temp.flush()
        os.fsync(temp.fileno())
        try:
            os.link(temp.name, path)
        except FileExistsError:
            pass


def open_database(path=WORKING_DB):
    initialize_database(path)
    engine = create_engine(URL.create("sqlite", database=str(path)), connect_args={"timeout": 30})

    @event.listens_for(engine, "connect")
    def enable_foreign_keys(connection, _):
        connection.execute("PRAGMA foreign_keys=ON")

    return engine


@contextmanager
def transaction(engine, *, write=False):
    with Session(engine, expire_on_commit=False) as session, session.begin():
        # Reserve the write lock before checking whether a quote has already been issued.
        session.connection().exec_driver_sql("BEGIN IMMEDIATE" if write else "BEGIN")
        yield session
