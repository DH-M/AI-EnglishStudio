"""Check the SQL literals on a host without Swift. This is not a GRDB or iOS test."""
from pathlib import Path
import json
import re
import sqlite3
import tempfile

ROOT = Path(__file__).resolve().parents[1]
source = (ROOT / "Sources/LocalDataSpike/ProbeRepository.swift").read_text(encoding="utf-8")
sql = [m.group(1) or m.group(2) for m in re.finditer(r'sql:\s*(?:"""(.*?)"""|"([^"]+)")', source, re.S)]


def statement(prefix):
    hits = [s.strip() for s in sql if s.strip().startswith(prefix)]
    if len(hits) != 1:
        raise AssertionError(f"expected one source SQL literal for {prefix}, found {len(hits)}")
    return hits[0]


def verify():
    fixture = Path(tempdir) / "synthetic.sqlite"
    from contextlib import closing
    with closing(sqlite3.connect(fixture)) as db:
        db.execute(statement("CREATE TABLE"))
        row_id = db.execute(statement("INSERT INTO"), ("Cup 'on' desk",)).lastrowid
        db.commit()
        with db:
            db.execute(statement("ALTER TABLE"))
        assert db.execute(statement("SELECT"), (row_id,)).fetchone() == (row_id, "Cup 'on' desk", 0)
        with db:
            assert db.execute(statement("UPDATE probe SET count"), (row_id,)).rowcount == 1
            assert db.execute(statement("UPDATE probe SET label"), ("keys", row_id)).rowcount == 1
        try:
            with db:
                db.execute(statement("UPDATE probe SET label"), ("not committed", row_id))
                db.execute("CREATE TABLE should_roll_back(value)")
                db.execute("SELECT * FROM deliberately_missing_table")
        except sqlite3.OperationalError:
            pass
        else:
            raise AssertionError("fault injection did not run")
        assert db.execute("SELECT name FROM sqlite_schema WHERE name='should_roll_back'").fetchone() is None
    with closing(sqlite3.connect(fixture)) as db:
        assert db.execute(statement("SELECT"), (row_id,)).fetchone() == (row_id, "keys", 1)
        db.execute(statement("DELETE FROM"), (row_id,))
        db.commit()
        assert db.execute(statement("SELECT"), (row_id,)).fetchone() is None


if __name__ == "__main__":
    # Fail if Python optimizations disable our assertions.
    if not __debug__:
        raise SystemExit("run without -O")
    with tempfile.TemporaryDirectory(prefix="EnglishStudioSQL-") as tempdir:
        verify()
    print(json.dumps({"engine": sqlite3.sqlite_version, "single_file_sql_smoke": "pass",
                      "native_swift_grdb_executed": False}))
