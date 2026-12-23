#!/usr/bin/env python3
"""07H version-bound audio-history smoke. Synthetic in-memory SQLite, NOT GRDB or iOS."""
import hashlib
import json
import re
import sqlite3
from pathlib import Path

root=Path(__file__).resolve().parents[1]
assets=root / "ios/Resources/Courses"
data=root / "packages/LocalDataSpike/Sources/StudioData"
def block(file, match):
    result=[x for x in re.findall(r'"""(.*?)"""',(data / file).read_text(encoding="utf8"),re.S) if match in x]
    assert len(result)==1
    return result[0]

archived=(assets / "p42-formal/course-v2.json").read_bytes()
assert hashlib.sha256(archived).hexdigest()=="690a34a1e211d3f93e969f5027e494cf067ef572b7fc517d48ea5b6b40e52465"
old=json.loads(archived)
current=json.loads((assets / "p42-formal/course.json").read_bytes())
assert old["version"]==2 and current["version"]==3 and old["tasks"]==current["tasks"]
audio=lambda p:{x["id"]:x for x in p["audio"]}
a,b=audio(old),audio(current)
assert len(old["wordTasks"])==len(current["wordTasks"])==6
for first,second in zip(old["wordTasks"],current["wordTasks"]):
    obj=first["target"]
    assert first["id"]==second["id"]=="W-"+obj and first["audioID"]=="sam-word-"+obj and second["audioID"]=="word-"+obj
    assert a[first["audioID"]]["voice"]=="Sam" and b[second["audioID"]]["voice"]=="Kristin"
    assert a[first["correctFeedbackAudioID"]]["voice"]==b[second["correctFeedbackAudioID"]]["voice"]=="Sam"
for key,old_clip in a.items():
    for field in ("path","text","voice","sha256"):
        assert old_clip[field]==b[key][field]
    assert hashlib.sha256((assets / old_clip["path"]).read_bytes()).hexdigest()==old_clip["sha256"]
q=sqlite3.connect(":memory:")
q.execute("PRAGMA foreign_keys=ON")
q.executescript((root / "config/testing/listening-v4-state.sql").read_text("utf8"))
q.executescript(block("ListeningSchema.swift","CREATE TABLE listeningCheckpoints"))
ck=block("ListeningRepository.swift","INSERT INTO listeningCheckpoints")
ev=block("ListeningRepository.swift","INSERT INTO listeningFacts")
get=block("ListeningAudioHistory.swift","SELECT taskID,sessionID,attemptID")
totals=block("ListeningRepository.swift","WITH firsts AS")
profile="local-owner"; sid="synthetic-session"; aid="synthetic-attempt"; day="2026-12-23"
def row(event,v,task,kind,detail):
    return (event,profile,v-1,sid,v,aid,task,kind,json.dumps(detail) if isinstance(detail,dict) else detail,990,day,"UTC",int(kind=="completed"))
before=b"synthetic v2 checkpoint"; after=b"synthetic resumed v3"
v2=row("e2",2,"W-cup","audioFinished",{"clip":"sam-word-cup","source":"bundled","actualRate":0.8})
v3=row("e3",3,"W-cup","audioFinished",{"clip":"word-cup","source":"installedVoice","actualRate":1})
with q:
    q.execute(ck,(profile,1,sid,2,before))
    q.execute(ev,v2);q.execute(ev,row("r2",2,"S04a","completed","assisted"))
    q.execute(ev,row("start",2,"W-cup","audioStarted",{}));q.execute(ev,row("unknown",2,"W-cup","audioFinished",{}))
old_row=q.execute(get,(profile,"e2")).fetchone()
assert old_row[:4]==("W-cup",sid,aid,2) and json.loads(old_row[4])["clip"]=="sam-word-cup"
assert q.execute(get,(profile,"start")).fetchone() is None and q.execute(get,("other","e2")).fetchone() is None
assert json.loads(q.execute(get,(profile,"unknown")).fetchone()[4])=={}
try:
    with q:
        q.execute(ck,(profile,2,sid,3,after)); q.execute(ev,v3); q.execute(ev,v2)
except sqlite3.IntegrityError:
    pass
else:
    raise AssertionError("missing expected duplicate collision")
assert q.execute("SELECT revision,payload FROM listeningCheckpoints").fetchone()==(1,before)
assert q.execute(get,(profile,"e3")).fetchone() is None
with q:
    q.execute(ck,(profile,2,sid,3,after));q.execute(ev,v3);q.execute(ev,row("r3",3,"S04a","completed","assisted"))
assert q.execute(get,(profile,"e2")).fetchone()==old_row
latest=q.execute(get,(profile,"e3")).fetchone()
assert latest[3]==3 and json.loads(latest[4])["source"]=="installedVoice"
assert q.execute(totals,(profile,day,sid)).fetchone()==(1,1,1)
assert q.execute("PRAGMA integrity_check").fetchone()==("ok",) and not q.execute("PRAGMA foreign_key_check").fetchall()
print(f"PASS H11: frozen v2, all {len(a)} prior clip digests and six v2/v3 voice pairs; SQLite {sqlite3.sqlite_version} actual receipt query, source/profile filters, rollback, stable old rows, same-day credit. Synthetic only.")
