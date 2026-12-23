#!/usr/bin/env python3
"""Exercise the shipped listening SQL against synthetic in-memory SQLite only.

Usage: python -B scripts/p42-review-queue-sql.py
No learner database, microphone, or network access; this is not SwiftPM/GRDB proof.
"""
import random
import re
import sqlite3
from pathlib import Path
root=Path(__file__).resolve().parents[1]
p=root / 'packages/LocalDataSpike/Sources/StudioData'
def blocks(f): return re.findall(r'"""(.*?)"""',(p/f).read_text(encoding='utf8'),re.S)
q=sqlite3.connect(':memory:')
q.execute('PRAGMA foreign_keys=ON')
q.executescript((root / 'config/testing/listening-v4-state.sql').read_text(encoding='utf8'))
q.executescript(blocks('ListeningSchema.swift')[0])
sql=[s for s in blocks('ListeningPracticeQueue.swift') if 'WITH scoped' in s][0]
pract=[s for s in blocks('ListeningPracticeQueue.swift') if 'SELECT DISTINCT' in s][0]
ins=[s for s in blocks('ListeningRepository.swift') if 'INSERT INTO listeningFacts' in s][0]
three=[s for s in blocks('ListeningRepository.swift') if 'WITH practice AS' in s][0]
total=[s for s in blocks('ListeningRepository.swift') if 'WITH firsts' in s][0]
owner='local-owner'
# Execute the actual profile upsert + P2 INSERT used for a room-object observation.
# Idempotent host-side retry/conflict semantics have a separate SwiftPM repository test.
profile_upsert=blocks('RoomExploration.swift')[0]
event_sql=re.search(r'db.execute\(sql: "(INSERT INTO events \(id, profileID,[^"]+)"',
                    (p/'RecordCoding.swift').read_text(encoding='utf8')).group(1)
name=q.execute('SELECT displayName FROM profiles WHERE id=?',(owner,)).fetchone()
before_counts=tuple(q.execute('SELECT COUNT(*) FROM '+table).fetchone()[0] for table in
                    ['listeningFacts','listeningCheckpoints','assessments','offlineCompletions'])
q.execute(profile_upsert,('unused-profile-display',1000,1000))
q.execute(event_sql,('p42-explore:synthetic',owner,None,None,'roomObjectExplored','my-room/v2/book',1000,1000))
assert q.execute('SELECT displayName FROM profiles WHERE id=?',(owner,)).fetchone()==name
assert q.execute("SELECT result FROM events WHERE id='p42-explore:synthetic'").fetchone()==('my-room/v2/book',)
assert before_counts==tuple(q.execute('SELECT COUNT(*) FROM '+table).fetchone()[0] for table in
                           ['listeningFacts','listeningCheckpoints','assessments','offlineCompletions'])
q.execute("INSERT INTO profiles VALUES ('other','fixture','','en',0,0)")
i=0
def event(task,events,profile=owner,version=2,day=1,session='s'):
 global i
 aid=str(i+1)
 for kind,detail in events:
  i+=1
  q.execute(ins,(str(i),profile,i,session,version,aid,task,kind,detail,i,f'2026-12-{day:02d}','UTC',int(kind=='completed')))
event('S05',[('demoCompleted',''),('wrongConfirmed','cup'),('completed','afterDemo')])
event('S04a',[('wrongConfirmed','cup'),('helpPresented','english'),('completed','assisted')])
event('word',[('helpPresented','chinese'),('practiceCompleted','assisted')])
event('one',[('userReplay',''),('practiceCompleted','afterReplay')])
event('two',[('userReplay',''),('userReplay',''),('practiceCompleted','afterReplay')])
event('S04b',[('mistapCorrected','cup'),('helpRequested','english'),('completed','corrected')])
event('skipped',[('demoCompleted',''),('helpPresented','demo'),('skipped','skipped')])
event('viewOnly',[('helpPresented','card'),('audioStarted','')])
event('S04c',[('completed','independentFirst'),('helpPresented','english')])
event('chair',[('reviewMarked','')])
assert q.execute(sql,(owner,)).fetchall()==[('chair',1),('S05',2),('S04a',3),('word',4),('two',5)]
assert len(q.execute(pract,(owner,)).fetchall())==7
assert q.execute(total,(owner,'2026-12-01','s')).fetchone()==(4,4,4)
event('chair',[('reviewMarked','')],profile='other')
event('chair',[('reviewRemoved','')],day=2)
assert ('chair',1) not in q.execute(sql,(owner,)).fetchall()
assert q.execute(sql,('other',)).fetchall()==[('chair',1)]
event('chair',[('practiceCompleted','independentFirst')],day=3)
assert not any(a=='chair' for a,_ in q.execute(sql,(owner,)))
event('chair',[('helpPresented','english'),('practiceCompleted','assisted')],day=4)
assert ('chair',4) in q.execute(sql,(owner,)).fetchall()
# An opaque event in an older course is not silently reinterpreted as a v2 control.
event('opaque-v1',[('reviewMarked',''),('practiceCompleted','assisted')],version=1)
assert not any(t=='opaque-v1' for t,_ in q.execute(sql,(owner,)))
assert ('opaque-v1',) not in q.execute(pract,(owner,)).fetchall()
event('early-only',[('helpPresented','english'),('beforePromptFinished',''),('practiceCompleted','earlyAction')])
assert ('early-only',) not in q.execute(pract,(owner,)).fetchall()
assert not any(t=='early-only' for t,_ in q.execute(sql,(owner,)))
assert q.execute("SELECT count(*) FROM listeningFacts WHERE taskID='early-only'").fetchone()==(3,)
before=dict(q.execute(sql,(owner,)))
# Randomized independent oracle: append fresh attempts, keep best priority until dismissal.
rng=random.Random(4202)
known=dict(before)
for k in range(10000):
 t='task-'+str(rng.randrange(25))
 ev=rng.randrange(7)
 choices=[([('reviewMarked','')],1),([('demoCompleted',''),('practiceCompleted','afterDemo')],2),([('wrongConfirmed','x'),('practiceCompleted','afterRetry')],3),([('helpPresented','english'),('practiceCompleted','assisted')],4),([('userReplay',''),('userReplay',''),('practiceCompleted','afterReplay')],5),([('reviewRemoved','')],0),([('demoCompleted',''),('skipped','skipped')],None)]
 data,priority=choices[ev]
 event(t,data)
 if priority == 0: known.pop(t,None)
 elif priority is not None: known[t]=min(known.get(t,99),priority)
assert dict(q.execute(sql,(owner,)))==known
# Legacy v1 extensions do not rewrite prior badge; valid personal v2 practice days qualify.
for d in [1,2]: event('extra',[('extensionCompleted','assisted')],profile='other',version=1,day=d)
for d in [5,7]: event('S04a',[('practiceCompleted','assisted')],profile='other',day=d)
event('S05',[('skipped','skipped')],profile='other',day=8)
event('S04c',[('beforePromptFinished',''),('practiceCompleted','earlyAction')],profile='other',day=9)
assert q.execute(three,('other',)).fetchone() is None
event('W-book',[('practiceCompleted','independentFirst')],profile='other',day=12,session='third')
assert q.execute(three,('other',)).fetchone()==('third',)
assert q.execute(total,('other','2026-12-12','third')).fetchone()==(0,0,0)
# The same session/attempt can span v1 -> v2 while retaining its earlier observed help.
i+=1
q.execute(ins,(str(i),owner,i,'cross-version',1,'shared-attempt','S04c','helpPresented','english',i,'2026-12-09','UTC',0))
i+=1
q.execute(ins,(str(i),owner,i,'cross-version',2,'shared-attempt','S04c','completed','assisted',i,'2026-12-10','UTC',1))
assert ('S04c',4) in q.execute(sql,(owner,)).fetchall()
assert q.execute('PRAGMA integrity_check').fetchone()==('ok',) and not q.execute('PRAGMA foreign_key_check').fetchall()
print('Synthetic SQL only, not SwiftPM, GRDB or device evidence.')
print('PASS SQLite',sqlite3.sqlite_version,': v4 synthetic upgrade; actual production round-trip queries; all five priorities, dismissal/re-add, no false skip/preview, scope, old badge, 4-core cap, zero noncore XP. Seed=4202 10000 independent randomized attempts; total events=',i)
