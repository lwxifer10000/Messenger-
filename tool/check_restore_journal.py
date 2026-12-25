"""Exercise NativeStore's actual DDL under WAL with interrupted transactions."""
from pathlib import Path
import os
import re
import sqlite3
import tempfile

root = Path(__file__).resolve().parents[1]
source = (root / "android/app/src/main/java/io/github/nahida4479/ripplo/data/NativeStore.kt").read_text()


def statements(method):
    body = source.split(f"fun {method}(", 1)[1].split("\n    }", 1)[0]
    sql = re.findall(r'\.execSQL\("([^"]+)"', body)
    assert sql, method
    return sql


def create(db):
    used = db.execute("SELECT 1 FROM sqlite_master WHERE name='rows_idx'").fetchone()
    for sql in statements("createRows"):
        db.execute(sql.replace("$index", "rows_alt_idx" if used else "rows_idx"))


def put(db, data):
    db.execute("INSERT INTO rows VALUES ('messages','id','chat',?,?)", (data, os.urandom(40)))


def reopen(db, path):
    db.close()  # No commit. SQLite must discard any partial transaction.
    db = sqlite3.connect(path)
    db.execute("PRAGMA secure_delete=ON")
    assert db.execute("PRAGMA integrity_check").fetchone() == ("ok",)
    return db


def check(path):
    db = sqlite3.connect(path)
    assert db.execute("PRAGMA journal_mode=WAL").fetchone() == ("wal",)
    db.execute("PRAGMA secure_delete=ON")
    create(db)
    original = os.urandom(270000)
    put(db, original)
    db.commit()
    for action in ("rollbackRestore", "acceptRestore", "rollbackRestore", "acceptRestore"):
        candidate = os.urandom(310000)
        for interrupted in (True, False):
            db.execute("BEGIN")
            for sql in statements("trialRestore"):
                db.execute(sql, ("token", "wrapped", "backup") if "?" in sql else ())
            create(db)
            put(db, candidate)
            if not interrupted:
                db.commit()
            db = reopen(db, path)
            expected = original if interrupted else candidate
            assert db.execute("SELECT value FROM rows").fetchone() == (expected,)
        for interrupted in (True, False):
            db.execute("BEGIN")
            for sql in statements(action):
                db.execute(sql)
            if not interrupted:
                db.commit()
            db = reopen(db, path)
            if interrupted:
                assert db.execute("SELECT value FROM previous_rows").fetchone() == (original,)
                assert db.execute("SELECT accepted FROM restore_state").fetchone() == (0,)
        if action == "acceptRestore":
            assert db.execute("SELECT accepted FROM restore_state").fetchone() == (1,)
            db.execute(statements("finishRestore")[0])
            original = candidate
        assert db.execute("SELECT value FROM rows").fetchone() == (original,)
        assert not db.execute("SELECT 1 FROM sqlite_master WHERE name IN ('restore_state','previous_rows')").fetchone()
    db.close()


if __name__ == "__main__":
    with tempfile.TemporaryDirectory() as directory:
        path = Path(directory) / "restore.db"
        check(path)
    print("SQLite restore journal checks passed")
