"""Run the actual Android history SELECT and DDL on host SQLite.

The Kotlin tests own the byte budget. These tests exercise SQLite ordering,
the exclusive boundary, isolation and indexed lookups without an emulator.
"""
import base64
import hashlib
from pathlib import Path
import re
import sqlite3
import tempfile
import unittest
import check_restore_journal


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
        filters = re.search(r'val filter = if \(idx == null\) "([^"]+)" else "([^"]+)"', src)
        template = (select.replace("$COLS", cols)
                    .replace("${HistoryPage.LIMIT + 1}", str(self.limit + 1)))
        self.recovery = template.replace("$filter", filters[1])
        self.query = template.replace("$filter", filters[2])
        self.upsert = re.search(r'const val INSERT = "([^"]+)"', src)[1]
        self.db = sqlite3.connect(":memory:")
        self.addCleanup(self.db.close)
        check_restore_journal.create(self.db)

    def test_interrupted_restore_decisions(self):
        with tempfile.TemporaryDirectory() as directory:
            check_restore_journal.check(Path(directory) / "restore.db")

    def test_active_backup_snapshot_and_restore_rollback(self):
        # Use the exact Android SELECTs and DDL with two WAL connections.
        # Refill the cursor while a message arrives and an attachment changes.
        src = (DATA / "NativeStore.kt").read_text()
        cols = re.search(r'const val COLS = "([^"]+)"', src)[1]
        chunk = int(re.search(r'const val CHUNK = (\d+)', src)[1])
        scan = re.search(r'fun forEachRow.*?"(SELECT [^"]+)"', src, re.S)[1]
        scan = scan.replace("$COLS", cols.replace("$CHUNK", str(chunk)))
        # forEachRow uses an unfiltered cursor for restore and three
        # successive queries in one transaction for backup.
        ranges = re.search(r'val ranges = if \(backup\) listOf\((.*?)\) else listOf\(""\)', src, re.S)[1]
        backup = [scan.replace("$range", r) for r in re.findall(r'"([^"]+)"', ranges)]
        self.assertEqual(len(backup), 3)
        scan = scan.replace("$range", "")
        page = re.search(r'"(SELECT substr[^"]+)"', src)[1]
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        file = Path(folder.name) / "wal.db"
        reader = sqlite3.connect(file, isolation_level=None)
        writer = sqlite3.connect(file, timeout=0, isolation_level=None)
        self.addCleanup(reader.close)
        self.addCleanup(writer.close)
        self.db.backup(reader)
        self.assertEqual(reader.execute("PRAGMA journal_mode=WAL").fetchone()[0], "wal")
        original = b"abcdef" * 250000
        writer.execute(self.upsert, ("blobs", "file", None, original, b"meta"))
        writer.execute(self.upsert, ("messages", "first", "c", b"one", b"meta"))
        reader.execute("BEGIN")
        cursor = reader.execute(scan)
        key, size, part, _, _, store = cursor.fetchone()
        writer.execute(self.upsert, ("blobs", "file", None, bytes(size), b"meta"))
        writer.execute(self.upsert, ("messages", "late", "c", b"two", b"meta"))
        for offset in range(chunk, size, chunk):
            part += reader.execute(page, (offset + 1, chunk, store, key)).fetchone()[0]
        self.assertEqual(part, original)
        self.assertEqual([r[0] for r in cursor], ["first"])
        reader.commit()
        self.assertEqual([r[0] for r in reader.execute(scan)], ["file", "first", "late"])
        writer.execute(self.upsert, ("chats", "thread", None, b"chat", b"meta"))
        reader.execute("BEGIN")
        rows = list(reader.execute(backup[0]))
        writer.execute(self.upsert, ("messages", "during", "c", b"new", b"meta"))
        writer.execute(self.upsert, ("blobs", "file", None, original, b"meta"))
        for query in backup[1:]:
            rows.extend(reader.execute(query))
        self.assertEqual([(r[5], r[0]) for r in rows], [
            ("chats", "thread"), ("messages", "first"),
            ("messages", "late"), ("blobs", "file")])
        self.assertEqual(rows[-1][2], bytes(chunk))
        reader.commit()
        self.assertIn("during", [r[0] for r in reader.execute(scan)])
        # API 31–34 uses a non-exclusive writer transaction. Another writer
        # can proceed after the local snapshot, before the provider upload.
        reader.execute("BEGIN IMMEDIATE")
        with self.assertRaises(sqlite3.OperationalError):
            writer.execute(self.upsert, ("messages", "next", "c", b"x", b"meta"))
        reader.commit()
        writer.execute(self.upsert, ("messages", "next", "c", b"x", b"meta"))
        before = reader.execute(scan).fetchall()
        with self.assertRaises(OSError), reader:
            reader.execute("BEGIN IMMEDIATE")
            reader.execute("DELETE FROM rows")
            reader.execute(self.upsert, ("messages", "partial", "c", b"x", b"meta"))
            raise OSError("interrupted restore")
        self.assertEqual(reader.execute(scan).fetchall(), before)
        self.assertEqual(reader.execute("PRAGMA integrity_check").fetchone()[0], "ok")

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

    def test_recovery_scan_includes_every_chat_and_orphan_across_pages(self):
        keys = [token(i) for i in range(3 * self.limit + 1)]
        for i, key in enumerate(keys):
            idx = ("visible", "hidden", None)[i % 3]
            self.db.execute(self.upsert, ("messages", key, idx, b"value", b"meta"))
            self.db.execute(self.upsert, ("blobs", key, None, b"private", b"meta"))
        found = []
        for _ in range(4):
            after = found[-1] if found else ""
            rows = self.db.execute(self.recovery, ("messages", after)).fetchall()
            self.assertLessEqual(len(rows), self.limit + 1)
            self.assertTrue(all(r[2] == b"value" for r in rows))
            found.extend(r[0] for r in rows[:self.limit])
        self.assertListEqual(found, sorted(keys))
        self.assertEqual(self.db.execute(self.recovery, ("messages", found[-1])).fetchall(), [])

    def test_blob_preview_and_empty_conversation(self):
        value = bytes(1024 * 1024 + 1)
        self.db.execute(self.upsert, ("messages", token(1), "A", value, b"m"))
        self.assertEqual(self.db.execute(self.query, ("messages", "B", "")).fetchall(), [])
        row = self.db.execute(self.query, ("messages", "A", "")).fetchone()
        self.assertEqual((row[1], len(row[2])), (len(value), 262144))


if __name__ == "__main__":
    unittest.main()
