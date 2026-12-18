"""Run the actual Android history SELECT and DDL on host SQLite.

The Kotlin tests own the byte budget. These tests exercise SQLite ordering,
the exclusive boundary, isolation and indexed lookups without an emulator.
"""
import base64
import hashlib
from pathlib import Path
import re
import sqlite3
import unittest


DATA = (Path(__file__).resolve().parents[1] /
        "android/app/src/main/java/io/github/nahida4479/ripplo/data")


def token(number):
    data = hashlib.sha256(str(number).encode()).digest()
    return base64.urlsafe_b64encode(data).rstrip(b"=").decode()


class HistorySQL(unittest.TestCase):
    def setUp(self):
        src = (DATA / "NativeStore.kt").read_text()
        budget = (DATA / "HistoryPage.kt").read_text()
        self.limit = int(re.search(r"const val LIMIT = (\d+)", budget)[1])
        self.assertEqual(self.limit, 128)
        chunk = re.search(r"const val CHUNK = (\d+)", src)[1]
        cols = re.search(r'const val COLS = "([^"]+)"', src)[1].replace("$CHUNK", chunk)
        select = re.search(r'fun messagePage\(.*?"(SELECT [^"]+)"', src, re.S)[1]
        self.query = (select.replace("$COLS", cols)
                      .replace("${HistoryPage.LIMIT + 1}", str(self.limit + 1)))
        self.upsert = re.search(r'const val INSERT = "([^"]+)"', src)[1]
        self.db = sqlite3.connect(":memory:")
        self.addCleanup(self.db.close)
        for sql in re.findall(r'db.execSQL\("(CREATE [^"]+)"', src):
            self.db.execute(sql)

    def test_isolation_order_and_replacement_across_pages(self):
        keys = [token(i) for i in range(20000)]
        self.db.executemany(self.upsert, (("messages", k, "A", b"x", b"m") for k in keys))
        self.db.executemany(self.upsert, (("messages", token(-i), "B", b"x", b"m")
                                        for i in range(1, 2001)))
        self.db.execute(self.upsert, ("kv", token(-1), "A", b"x", b"m"))
        after = ""
        found = []
        calls = 0
        while True:
            rows = self.db.execute(self.query, ("messages", "A", after)).fetchall()
            calls += 1
            self.assertLessEqual(calls, 157)
            self.assertLessEqual(len(rows), self.limit + 1)
            found.extend(r[0] for r in rows[:self.limit])
            if len(rows) <= self.limit:
                break
            after = found[-1]
            # REPLACE changes rowid. The boundary key must not reappear.
            self.db.execute(self.upsert, ("messages", after, "A", b"new", b"m"))
        self.assertEqual(calls, 157)
        self.assertListEqual(found, sorted(keys))

    def test_blob_preview_and_empty_conversation(self):
        value = bytes(1024 * 1024 + 1)
        self.db.execute(self.upsert, ("messages", token(1), "A", value, b"m"))
        self.assertEqual(self.db.execute(self.query, ("messages", "B", "")).fetchall(), [])
        row = self.db.execute(self.query, ("messages", "A", "")).fetchone()
        self.assertEqual((row[1], len(row[2])), (len(value), 262144))


if __name__ == "__main__":
    unittest.main()
