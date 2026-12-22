#!/usr/bin/env python3
"""Platform-neutral SQL smoke/performance check; NOT a Swift compilation or native test."""
import argparse
from datetime import date, timedelta
from pathlib import Path
import re
import sqlite3
import time

ROOT = Path(__file__).resolve().parents[1]
SWIFT = ROOT / "packages/LocalDataSpike/Sources/StudioData"
def sql_blocks(name):
    return re.findall(r'"""(.*?)"""', (SWIFT / name).read_text(encoding="utf8"), re.S)
def containing(blocks, marker):
    xs = [s for s in blocks if marker in s]
    assert len(xs) == 1, marker
    return xs[0]
def require_db_failure(fn):
    try: fn()
    except sqlite3.DatabaseError: pass
    else: raise AssertionError("expected SQL rejection")
def legacy():
    q = sqlite3.connect(":memory:")
    q.execute("PRAGMA foreign_keys=ON")
    q.executescript((ROOT / "config/testing/listening-v4-state.sql").read_text(encoding="utf8"))
    assert q.execute("PRAGMA user_version").fetchone()==(4,)
    return q
def main(n):
    ddl = containing(sql_blocks("ListeningSchema.swift"),"CREATE TABLE listeningCheckpoints")
    sql = sql_blocks("ListeningRepository.swift")
    event = containing(sql,"INSERT INTO listeningFacts")
    checkpoint = containing(sql,"INSERT INTO listeningCheckpoints")
    totals = containing(sql,"WITH firsts AS")
    three = containing(sql,"WITH practice AS")
    first = containing(sql,"taskID IN ('S04a','S04b','S04c') AND detail=")
    q = legacy()
    q.executescript("BEGIN;"+ddl+"COMMIT;")
    assert q.execute("PRAGMA user_version").fetchone()==(5,)
    assert q.execute("SELECT completedAt FROM offlineCompletions").fetchone()==(125,)
    assert q.execute("SELECT kind,byteCount,state FROM audioAssets").fetchone()==("practice",124,"ready")
    assert q.execute("SELECT * FROM userMetadata").fetchone()==("old fixture","preserve")
    assert q.execute("SELECT COUNT(*) FROM listeningFacts").fetchone()==(0,)
    old = legacy(); old.execute("CREATE TABLE listeningFacts(note)")
    require_db_failure(lambda: old.executescript("BEGIN;"+ddl+"COMMIT;")); old.rollback()
    assert old.execute("PRAGMA user_version").fetchone()==(4,)
    assert not old.execute("SELECT 1 FROM sqlite_schema WHERE name='listeningCheckpoints'").fetchall()
    assert old.execute("SELECT * FROM pragma_table_info('listeningFacts')").fetchone()[1]=="note"
    old.close()

    owner="local-owner"
    def row(i,task="S04a",kind="receipt",detail="main-finished",day="2026-12-01",rev=1):
        return (f"event-{i}",owner,rev,"session",1,f"attempt-{i//4}",task,kind,detail,1700000000000,day,"UTC",int(kind=="completed"))
    with q:
        q.execute(checkpoint,(owner,1,"session",1,b"state:1"))
        q.execute(event,row(0))
    def collision():
        with q:
            q.execute(checkpoint,(owner,2,"session",1,b"state:2"))
            q.execute(event,row(-1,rev=2)); q.execute(event,row(0,rev=2))
    require_db_failure(collision)
    assert q.execute("SELECT revision,payload FROM listeningCheckpoints").fetchone()==(1,b"state:1")
    assert q.execute("SELECT COUNT(*) FROM listeningFacts").fetchone()==(1,)
    require_db_failure(lambda:q.execute("UPDATE listeningFacts SET detail='altered'"))
    q.rollback()
    require_db_failure(lambda:q.execute("DELETE FROM listeningFacts")); q.rollback()
    require_db_failure(lambda:q.execute(event,row(1,"S04b","completed","skipped"))); q.rollback()
    assert q.execute("SELECT COUNT(*) FROM pragma_index_list('listeningFacts') i WHERE i.[unique]=1 AND (SELECT group_concat(name) FROM pragma_index_info(i.name))='eventID'").fetchone()==(1,)
    require_db_failure(lambda:q.execute(event,row(1,"wrong-task","completed","assisted")))
    q.rollback()
    t=time.perf_counter()
    core=["S04a","S04b","S04c","S05"]
    with q:
        q.executemany(event,(row(i) for i in range(1,n+1)))
        for d in range(365):
            day=(date(2025,1,1)+timedelta(days=d)).isoformat()
            for k,task in enumerate(core):
                for rep in range(2):
                    q.execute(event,row(n+1+d*8+k*2+rep,task,"completed","assisted" if rep==0 else "independentFirst",day))
        q.execute(event,row(-5,"x1","extensionCompleted","assisted"))
    write=time.perf_counter()-t
    t=time.perf_counter()
    assert q.execute(totals,(owner,"2025-04-14","session")).fetchone()==(365*4,4,365*4)
    assert q.execute(totals,("other-profile","2025-04-14","session")).fetchone()==(0,0,0)
    assert q.execute(first,(owner,)).fetchone()==("session",)
    assert q.execute(three,(owner,)).fetchone()==("session",)
    read=time.perf_counter()-t
    assert q.execute("PRAGMA foreign_key_check").fetchall()==[]
    assert q.execute("PRAGMA integrity_check").fetchone()==("ok",)
    pages=q.execute("PRAGMA page_count").fetchone()[0]; size=q.execute("PRAGMA page_size").fetchone()[0]
    count=q.execute("SELECT COUNT(*) FROM listeningFacts").fetchone()[0]
    print(f"SQLite {sqlite3.sqlite_version}; synthetic facts={count}; page bytes={pages*size}; write={write:.3f}s; four aggregate reads={read:.3f}s")
    print("PASS: frozen v4 upgrade, collision rollback, duplicate rollback, immutable event, legacy sentinels, scope, core cap and indexed projection. SQLite SQL only, not GRDB/XCTest.")
    q.close()
if __name__=="__main__":
    p=argparse.ArgumentParser(); p.add_argument("--observations",type=int,default=30000)
    n=p.parse_args().observations
    if not 1<=n<=100000: p.error("use 1..100000 synthetic observations")
    main(n)
