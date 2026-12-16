"""Exercise the actual MMS schema and list query on a local SQLite database."""
from pathlib import Path
import re
import sqlite3

SOURCE = Path(__file__).resolve().parents[1] / (
    "android/app/src/main/java/io/github/nahida4479/ripplo/sms/MmsStore.kt"
)


def check():
    source = SOURCE.read_text()
    assert "db.setForeignKeyConstraintsEnabled(true)" in source
    statements = re.findall(r'"""(.+?)"""', source, re.DOTALL)
    tables = [s for s in statements if s.startswith("CREATE TABLE")]
    query, = [s for s in statements if s.startswith("SELECT id,address")]
    db = sqlite3.connect(":memory:")
    db.execute("PRAGMA foreign_keys=ON")

    def insert(key):
        db.execute(
            "INSERT INTO messages(id,address,sim,date,size,state,photo)"
            " VALUES (?, '123', 1, 100, 4, 'received', ?)",
            (key, b"old"),
        )

    def counts():
        return {r[0]: r[7] + r[11] for r in db.execute(query, (30,))}

    with db:
        # Legacy rows have just the photo column, before extra_photos exists.
        db.execute(tables[0])
        insert("legacy")
    with db:
        for statement in tables:
            db.execute(statement)
        assert counts() == {"legacy": 1}
        insert("album")
        for index in range(1, 5):
            db.execute("INSERT INTO extra_photos VALUES ('album', ?, ?)",
                       (index, bytes([index])))
    assert counts() == {"album": 5, "legacy": 1}
    try:
        with db:
            insert("interrupted")
            db.execute("INSERT INTO extra_photos VALUES ('interrupted',1,X'FF')")
            db.execute("INSERT INTO extra_photos VALUES ('interrupted',1,X'00')")
        raise AssertionError("duplicate photo index allowed")
    except sqlite3.IntegrityError:
        pass
    assert counts() == {"album": 5, "legacy": 1}
    with db:
        db.execute("DELETE FROM messages WHERE id='album' AND token IS NULL")
    assert counts() == {"legacy": 1}
    assert db.execute("SELECT photo FROM messages").fetchone() == (b"old",)
    assert db.execute("SELECT COUNT(*) FROM extra_photos").fetchone() == (0,)
    assert db.execute("PRAGMA foreign_key_check").fetchall() == []
    db.close()
    print("MMS SQLite legacy rows, gallery, rollback and cascade OK")


if __name__ == "__main__":
    check()
