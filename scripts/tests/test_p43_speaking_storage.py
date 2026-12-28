"""Windows-only synthetic guard; this is not native GRDB or iPhone evidence."""
import hashlib
from pathlib import Path
import re
import sqlite3
import tempfile
import unittest

ROOT=Path(__file__).resolve().parents[2]
SCHEMA=ROOT/"packages/LocalDataSpike/Sources/StudioData/SpeakingSchema.swift"
OLD=ROOT/"config/testing"
OWNER="local-owner"
SID="F0000000-0000-4000-A000-000000000001"
AID="F0000000-0000-4000-A000-000000000002"
CLIP="F0000000-0000-4000-A000-000000000003"
EID="F0000000-0000-4000-A000-000000000008"
DELETE="F0000000-0000-4000-A000-000000000017"


def statements():
    txt=SCHEMA.read_text("utf8")
    if "import StudioDomain" not in txt.split("enum SpeakingSchema",1)[0]:raise AssertionError("StoreError requires its defining module")
    decl=txt.split("static let definitions:",1)[1].split("static func install",1)[0]
    out=[]
    for typ,name,multi,single in re.findall(r'\("(table|index|trigger)","([^"]+)",(?:"""(.*?)"""|"([^"]+)")\)',decl,re.S):
        sql=(multi or single).strip()
        if not sql.startswith("CREATE "):raise AssertionError(name)
        out.append((typ,name,sql))
    if [n for _,n,_ in out]!="speakingSessions speakingEvents speakingStory speakingBookmark speakingClips speakingClipLinks speakingClipSession speakingEventNoUpdate speakingEventNoDelete speakingClipTransitions speakingClipPreserveHistory speakingSessionNoRevive".split():raise AssertionError([n for _,n,_ in out])
    return out


class P43SpeakingStorageGuard(unittest.TestCase):
    def setUp(self):
        self.temp=tempfile.TemporaryDirectory()
        self.path=Path(self.temp.name)/"fixture.sqlite"
        self.db=sqlite3.connect(self.path,isolation_level=None)
        for n in ("listening-v4-state.sql","personal-knowledge-v5-extension.sql","speaking-v6-frozen.sql"):
            self.db.executescript((OLD/n).read_text("utf8"))
        self.db.execute("pragma foreign_keys=on")

    def tearDown(self):
        self.db.close();self.temp.cleanup()

    def migrate(self):
        b=self.db
        self.assertEqual(b.execute("pragma user_version").fetchone(),(6,))
        b.execute("begin immediate")
        try:
            for _,_,sql in statements():b.execute(sql)
            b.execute("pragma user_version=7")
            b.execute("insert into grdb_migrations values ('studio-v7-offline-speaking')")
            b.execute("commit")
        except Exception:
            b.execute("rollback");raise

    def test_old_fixture_metadata_clips_knowledge_and_course_data_preserved(self):
        tables=[r[0] for r in self.db.execute("select name from sqlite_schema where type='table' and name not in ('grdb_migrations','sqlite_sequence')")]
        old={n:list(self.db.execute('select * from "'+n+'"')) for n in tables}
        self.migrate()
        self.assertEqual(self.db.execute("pragma user_version").fetchone(),(7,))
        self.assertEqual(self.db.execute("pragma foreign_key_check").fetchall(),[])
        for n,rows in old.items():self.assertEqual(rows,list(self.db.execute('select * from "'+n+'"')),n)
        self.assertEqual(self.db.execute("select count(*) from personalAICards").fetchone(),(1,))
        self.assertEqual(self.db.execute("select * from userSpeakingExtension").fetchone(),("preserve","independent user extension"))

    def test_collision_before_finish_is_atomic(self):
        self.db.execute("create table speakingClips(marker text primary key)")
        self.db.execute("insert into speakingClips values('unmanaged')")
        with self.assertRaises(sqlite3.OperationalError):self.migrate()
        self.assertEqual(self.db.execute("pragma user_version").fetchone(),(6,))
        self.assertIsNone(self.db.execute("select name from sqlite_schema where name='speakingEvents'").fetchone())
        self.assertEqual(self.db.execute("select marker from speakingClips").fetchone(),("unmanaged",))

    def test_ordered_delete_tombstone_and_immutable_fact(self):
        b=self.db;self.migrate()
        b.execute("insert into speakingSessions values(?,?,0,1)",(OWNER,SID))
        b.execute("insert into speakingClips(clip,owner,session,attempt,size,duration,checksum,createdMs,stagingOrigin,state) values(?,?,?,?,2,500,?,10,x'05','staging')",(CLIP,OWNER,SID,AID,hashlib.sha256(b'xx').hexdigest()))
        b.execute("update speakingClips set state='available',stagingOrigin=null where clip=?",(CLIP,))
        b.execute("insert into speakingEvents(owner,session,event,attempt,occurredMs,learningDay,payload) values(?,?,?,?,?,?,?)",(OWNER,SID,EID,AID,20,"2026-12-28",b'fixture'))
        b.execute("insert into speakingClipLinks values(?,?,?)",(OWNER,EID,CLIP))
        with self.assertRaises(sqlite3.IntegrityError):b.execute("delete from speakingClips where clip=?",(CLIP,))
        with self.assertRaises(sqlite3.IntegrityError):b.execute("update speakingClips set state='deleted',deletion=? where clip=?",(DELETE,CLIP))
        b.execute("update speakingClips set state='pending',deletion=? where clip=?",(DELETE,CLIP))
        b.close();self.db=b=sqlite3.connect(self.path,isolation_level=None);b.execute("pragma foreign_keys=on")
        self.assertEqual(b.execute("select state,deletion from speakingClips").fetchone(),("pending",DELETE))
        b.execute("begin");b.execute("delete from speakingClipLinks where owner=? and clip=?",(OWNER,CLIP));b.execute("update speakingClips set state='deleted' where deletion=?",(DELETE,));b.execute("commit")
        for sql in ("delete from speakingEvents","update speakingEvents set learningDay='2026-12-31'","update speakingClips set state='available',deletion=null"):
            with self.assertRaises(sqlite3.IntegrityError):b.execute(sql)
        self.assertEqual(b.execute("select event from speakingEvents").fetchone(),(EID,));self.assertEqual(b.execute("select count(*) from speakingClipLinks").fetchone(),(0,))

    def test_authorization_old_namespace_and_no_automatic_recognition(self):
        src=ROOT/"ios/SpikeApp/Features/Speaking"
        m=(src/"P43MediaController.swift").read_text("utf8")
        d=(src/"P43RecordingDevice.swift").read_text("utf8")
        for forbidden in ["SFSpeechRecognizer","recognitionTask(","URLSession","AVSpeechSynthesizer"]:
            self.assertNotIn(forbidden,m+d)
        self.assertIn("r.record(forDuration:60)",d)
        capture=m.split("    private func persist()",1)[1].split("    func discard(",1)[0]
        self.assertLess(capture.index("let b=try scratch.read()"),capture.index("try p.scratch?.removeOwned()"))
        self.assertLess(capture.index("try p.scratch?.removeOwned()"),capture.index("try await store.save("))
        self.assertNotIn("removeItem(at:p.url)",m)
        for token in ["fstatat(fd,name,&st,AT_SYMLINK_NOFOLLOW)","st.st_dev==device","st.st_ino==inode","st.st_nlink==1","unlinkat(fd,name,0)"]:
            self.assertIn(token,d)
        self.assertIn("if seconds>=60",m);self.assertIn("else if seconds>=50",m)
        self.assertIn("speakingClipLinks",SCHEMA.read_text("utf8"))
        s=(ROOT/"packages/LocalDataSpike/Sources/StudioData/SpeakingClips.swift").read_text("utf8")
        for token in ["O_NOFOLLOW","RENAME_EXCL","st_nlink==1","fstatat","recoverPending","'staging'","'pending'"]:self.assertIn(token,s)
        for forbidden in ["AudioProbe","P2Media","removeItem(at:root","contentsOfDirectory"]:self.assertNotIn(forbidden,s)


    def test_save_path_must_publish_before_writing_receipt_not_project_list_items(self):
        source=(SCHEMA.parent/"SpeakingClips.swift").read_text("utf8")
        save=source.split("    func save(id:",1)[1].split("    public func stagedOrigin",1)[0]
        for forbidden in ["i.info(", "guard let fd else", 'return i.info("unfinished")']:
            self.assertNotIn(forbidden,save)
        ordered=["try step(.reserved)","guard i.state==\"staging\" else","try publish(i,bytes:bytes)","UPDATE speakingClips SET state='available'",'try recordMediaFact(saveFact,"clipSaved"']
        positions=[save.index(token) for token in ordered]
        self.assertEqual(positions,sorted(positions))
        listing=source.split("    public func list(session:",1)[1].split("    private func entryIdentity",1)[0]
        self.assertIn('if i.state=="staging"',listing)
        self.assertIn('"recoverable"',listing)

    def test_ended_review_bookmark_tombstone_prevents_older_session_overwrite(self):
        b=self.db;self.migrate()
        one,two=SID,AID
        for generation,sid in enumerate([one,two],1):
            b.execute("insert into speakingSessions(owner,session,ended,generation) values(?,?,0,?)",(OWNER,sid,generation))
        b.execute("update speakingSessions set ended=1 where owner=? and session=?",(OWNER,one))
        def choice(sid,payload):
            head=b.execute("select s.generation from speakingBookmark b join speakingSessions s on s.owner=b.owner and s.session=b.session where b.owner=?",(OWNER,)).fetchone()
            mine=b.execute("select generation from speakingSessions where owner=? and session=?",(OWNER,sid)).fetchone()[0]
            if not head or mine>=head[0]:
                b.execute("insert into speakingBookmark(owner,session,payload) values(?,?,?) on conflict(owner) do update set session=excluded.session,payload=excluded.payload",(OWNER,sid,payload))
        choice(one,b"topic1");self.assertEqual(b.execute("select payload from speakingBookmark").fetchone(),(b"topic1",))
        choice(two,b"topic2");choice(one,None);self.assertEqual(b.execute("select payload from speakingBookmark").fetchone(),(b"topic2",))
        choice(two,None);choice(one,b"old");self.assertEqual(b.execute("select payload from speakingBookmark").fetchone(),(None,))
        self.assertEqual(b.execute("select ended from speakingSessions where session=?",(one,)).fetchone(),(1,))
        self.assertEqual(b.execute("select count(*) from speakingStory").fetchone(),(0,))

    def test_media_facts_do_not_resurrect_playable_reference_after_deletion(self):
        b=self.db;self.migrate();b.execute("insert into speakingSessions values(?,?,0,1)",(OWNER,SID))
        b.execute("insert into speakingClips(clip,owner,session,attempt,size,duration,checksum,createdMs,stagingOrigin,state) values(?,?,?,?,2,500,?,10,x'05','staging')",(CLIP,OWNER,SID,AID,hashlib.sha256(b"xx").hexdigest()))
        b.execute("begin")
        b.execute("update speakingClips set state='available',stagingOrigin=null where clip=?",(CLIP,))
        b.execute("insert into speakingEvents values(?,?,?,?,?,?,?,?)",(OWNER,SID,CLIP,AID,20,"2026-12-28","clipSaved",b"scope-without-path"))
        b.execute("insert into speakingClipLinks values(?,?,?)",(OWNER,CLIP,CLIP));b.execute("commit")
        b.close();self.db=b=sqlite3.connect(self.path,isolation_level=None)
        b.execute("update speakingSessions set ended=1 where owner=? and session=?",(OWNER,SID))
        b.execute("insert into speakingEvents values(?,?,?,?,?,?,?,?)",(OWNER,SID,EID,AID,30,"2026-12-28","clipHeard",b"scope-without-path"))
        b.execute("insert into speakingClipLinks values(?,?,?)",(OWNER,EID,CLIP))
        b.execute("update speakingClips set state='pending', deletion=? where clip=?",(DELETE,CLIP))
        b.execute("begin");b.execute("delete from speakingClipLinks where clip=?",(CLIP,));b.execute("update speakingClips set state='deleted' where clip=?",(CLIP,));b.execute("commit")
        self.assertEqual(b.execute("select mediaKind,clip from speakingEvents e left join speakingClipLinks l on l.owner=e.owner and l.event=e.event order by occurredMs").fetchall(),[("clipSaved",None),("clipHeard",None)])
        self.assertEqual(b.execute("select ended from speakingSessions").fetchone(),(1,))
