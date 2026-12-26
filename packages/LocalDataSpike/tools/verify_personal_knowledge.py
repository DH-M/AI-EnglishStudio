"""Windows SQLite checks of the ACTUAL V6 DDL/DML, independent v5 fixture and process reopen.
No CLI database path, device library, network or raw conversations. Not a native GRDB run.
"""
from contextlib import closing
from pathlib import Path
import hashlib
import json
import re
import sqlite3
import subprocess
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[3]
DATA = ROOT/'packages/LocalDataSpike/Sources/StudioData'
DEFS = re.findall(r'\("(table|index|trigger)","(\w+)","""\s*\n(.*?)\n\s*"""\)', (DATA/'PersonalKnowledgeSchema.swift').read_text('utf-8'), re.S)
assert len(DEFS) == 7
STORAGE = (DATA/'PersonalKnowledgeStorage.swift').read_text('utf-8')
# Keep production DML (not a second hand-maintained schema), including all owner/revision predicates.
DMLS = [m[0] or m[1] for m in re.findall(r'db.execute\(sql:\s*(?:"""(.*?)"""|"(.*?)")\s*,', STORAGE, re.S)]
def sql(prefix):
    xs=[x.strip() for x in DMLS if x.strip().startswith(prefix)]
    assert len(xs)==1,(prefix,len(xs))
    return xs[0]
HEAD=sql('INSERT INTO personalAIHeads'); CAS=sql('UPDATE personalAIHeads')
RECEIPT=sql('INSERT INTO personalAIReceipts'); CARD=sql('INSERT INTO personalAICards')
EDIT=sql('UPDATE personalAICards'); DELETE=sql('DELETE FROM personalAICards')
A='local-owner'; B='second-fixture'; CID='10000000-0000-4000-A000-000000000004'; RID='10000000-0000-4000-A000-000000000005'

def open_db(path):
    c=sqlite3.connect(path)
    c.execute('PRAGMA foreign_keys=ON')
    return c
def seed(c):
    for n in ('listening-v4-state.sql','personal-knowledge-v5-extension.sql'):
        c.executescript((ROOT/'config/testing'/n).read_text('utf-8'))
def install(c):
    assert c.execute('PRAGMA application_id').fetchone()==(1163088964,)
    assert c.execute('PRAGMA user_version').fetchone()==(5,)
    c.execute('BEGIN IMMEDIATE')
    try:
        for _,_,stmt in DEFS:c.execute(stmt)
        c.execute('PRAGMA user_version=6')
        c.execute("INSERT INTO grdb_migrations VALUES('studio-v6-personal-knowledge')")
    except BaseException:
        c.rollback()
        raise
    c.commit()
def row(c,owner,id_=CID,word='cup',gloss='a vessel',meaning='k-cup'):
    return c.execute(CARD,(owner,id_,word,gloss,word,None,None,None,'room','3','desk',meaning,'A cup.',5.0,5.0,0))
def claim(c,owner,gen):
    c.execute(HEAD,(owner,))
    if c.execute(CAS,(owner,gen)).rowcount!=1:raise ValueError('stale generation')
def extract(c,owner,gen,session=RID,card=CID):
    with c:
        claim(c,owner,gen)
        c.execute(RECEIPT,(owner,session))
        if card:row(c,owner,card)
def inventory(c):
    names=[r[0] for r in c.execute("SELECT name FROM sqlite_schema WHERE type='table' AND name!='grdb_migrations' AND name NOT GLOB 'personalAI*' ORDER BY name")]
    return {n:list(c.execute(f'SELECT * FROM "{n}"')) for n in names}

class PersonalKnowledgeV6(unittest.TestCase):
    def setUp(self):
        self.temp=tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.path=Path(self.temp.name)/'studio.sqlite'
        self.c=open_db(self.path); self.addCleanup(self.c.close); seed(self.c)
    def test_independent_v5_every_old_row_and_schema_preserved(self):
        c=self.c; before=inventory(c); old=c.execute('SELECT type,name,sql FROM sqlite_schema ORDER BY name').fetchall()
        install(c)
        self.assertEqual(inventory(c),before)
        self.assertTrue(set(old)<=set(c.execute('SELECT type,name,sql FROM sqlite_schema')))
        self.assertTrue(all(before[k] for k in ['profiles','captures','audioAssets','offlineCompletions','listeningCheckpoints','listeningFacts','userSyntheticRecordingLink','userMetadata']))
        self.assertEqual(c.execute("SELECT identifier FROM grdb_migrations ORDER BY rowid").fetchall()[-1],('studio-v6-personal-knowledge',))
        for kind,name,stmt in DEFS:
            actual=c.execute("SELECT sql FROM sqlite_schema WHERE type=? AND name=?",(kind,name)).fetchone()[0]
            self.assertEqual(actual.split(),stmt.split())
        self.assertEqual(c.execute('PRAGMA foreign_key_check').fetchall(),[])
        self.assertEqual(c.execute('PRAGMA quick_check(1)').fetchone(),('ok',))
    def test_collision_rolls_back_even_after_first_ddl(self):
        c=self.c;c.execute("CREATE TABLE personalAIReceipts(custom TEXT)");c.execute("INSERT INTO personalAIReceipts VALUES('keep')");c.commit()
        before=c.serialize()
        with self.assertRaises(sqlite3.OperationalError):install(c)
        self.assertEqual(c.serialize(),before)
        self.assertEqual(c.execute('SELECT * FROM personalAIReceipts').fetchall(),[('keep',)])
        self.assertEqual(c.execute('PRAGMA user_version').fetchone(),(5,))
    def test_scoped_ids_receipts_and_compare_and_swap(self):
        c=self.c;install(c);extract(c,A,0);extract(c,B,0)
        with closing(open_db(self.path)) as parallel:
            with parallel: claim(parallel,A,1);self.assertEqual(parallel.execute(EDIT,('edited','still mine','cup',None,None,None,9.0,1,A,CID,0)).rowcount,1)
            with self.assertRaises(ValueError),c:claim(c,A,1)
            self.assertEqual(parallel.execute('SELECT profileID,title FROM personalAICards ORDER BY profileID').fetchall(),[(A,'edited'),(B,'cup')])
            self.assertEqual(c.execute(DELETE,(B,CID,1)).rowcount,0)
    def test_atomic_failed_batch_is_not_marked_saved(self):
        c=self.c;install(c)
        with self.assertRaises(sqlite3.IntegrityError),c:
            claim(c,A,0);c.execute(RECEIPT,(A,RID));row(c,A);row(c,A)
        self.assertEqual(c.execute("SELECT count(*) FROM personalAIHeads").fetchone(),(0,))
        self.assertEqual(c.execute("SELECT count(*) FROM personalAIReceipts").fetchone(),(0,))
        extract(c,A,0)
    def test_zero_result_idempotent_and_no_resurrection(self):
        c=self.c;install(c);extract(c,A,0);extract(c,A,1,'10000000-0000-4000-A000-000000000006',card=None)
        with c:
            claim(c,A,2);self.assertEqual(c.execute(DELETE,(A,CID,0)).rowcount,1)
        with self.assertRaises(sqlite3.IntegrityError):extract(c,A,3)
        self.assertEqual(c.execute('SELECT count(*) FROM personalAICards').fetchone(),(0,))
        for op in ('DELETE FROM personalAIReceipts','UPDATE personalAIReceipts SET sessionID=sessionID'):
            with self.assertRaises(sqlite3.IntegrityError),c:c.execute(op)
    def test_new_reader_process_offline_and_synthetic_audio_sentinel(self):
        c=self.c
        audio=Path(self.temp.name)/'synthetic-recording.bin'
        audio.write_bytes(bytes(range(32)))
        baseline=hashlib.sha256(audio.read_bytes()).hexdigest()
        install(c);extract(c,A,0)
        code="""import sqlite3,sys,json,os
from pathlib import Path
c=sqlite3.connect(Path(sys.argv[1]).as_uri()+'?mode=ro',uri=True)
print(json.dumps([os.getpid(),c.execute('PRAGMA user_version').fetchone(),list(c.execute('SELECT title,explanation FROM personalAICards')),list(c.execute('SELECT sessionID FROM personalAIReceipts')),list(c.execute('SELECT marker,captureID FROM userSyntheticRecordingLink')),c.execute('PRAGMA integrity_check').fetchone()]))
"""
        pid,version,cards,receipts,links,integrity=json.loads(subprocess.check_output([sys.executable,'-I','-B','-c',code,str(self.path)],text=True))
        self.assertNotEqual(pid,__import__('os').getpid())
        self.assertEqual((version,cards,receipts,links,integrity),([6],[['cup','a vessel']],[[RID]],[['07F-fixture-only','copied-source']],['ok']))
        self.assertEqual(hashlib.sha256(audio.read_bytes()).hexdigest(),baseline)
    def test_public_store_fixes_owner_and_bridge_never_reopens_or_logs(self):
        bridge=(ROOT/'ios/SpikeApp/Data/CourseAIKnowledgeBacking.swift').read_text('utf-8')
        for forbidden in ('DatabaseQueue','DatabasePool','FileManager','UserDefaults','URLSession','print(','AI08MemoryKnowledgeBacking'):
            self.assertNotIn(forbidden,bridge)
        self.assertIn('storageScope = AI08KnowledgeStorageScope.personalDatabase',bridge)
        self.assertIn('personalKnowledgeSnapshot(owner: "local-owner")',STORAGE)
        self.assertIn('commitPersonalKnowledge(owner: "local-owner"',STORAGE)
        self.assertIn('issuingHandle: { [weak self] in self }',STORAGE)
        self.assertIn('guard before.issuingHandle() === self, owner == before.owner',STORAGE)
        self.assertNotIn('ObjectIdentifier(self)',STORAGE)
        self.assertIn('UPDATE personalAIHeads SET revision=revision+1 WHERE profileID=? AND revision=?',STORAGE)
    def test_invalid_source_fk_or_future_version_not_writable_by_migration(self):
        c=self.c;c.execute('PRAGMA user_version=7')
        before=c.serialize()
        with self.assertRaises(AssertionError):install(c)
        self.assertEqual(c.serialize(),before)
        c.execute('PRAGMA user_version=5');install(c)
        with self.assertRaises(sqlite3.IntegrityError),c:
            c.execute(HEAD,('model-supplied-absent',))
        with self.assertRaises(sqlite3.IntegrityError),c:
            c.execute(HEAD,(A,))
            c.execute(CARD,(A,CID,'test','body',None,None,None,None,None,'3',None,None,None,1.0,1.0,0))

if __name__=='__main__':unittest.main(verbosity=2)
