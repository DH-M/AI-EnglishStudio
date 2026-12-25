"""Windows host checks: actual in-memory SQLite transactions and build-source wiring.
No GUI, audio, mounted store, sign-in, model endpoint, or Swift execution.
"""
from pathlib import Path
import contextlib
import hashlib
import json
import re
import sys
sys.path.insert(0, str(Path(__file__).resolve().parent))  # Embeddable Windows Python may omit the script directory.
import sqlite3
import unittest

LAB = Path(__file__).resolve().parents[1]
ROOT = LAB.parent.parent
SRC = ROOT / 'packages/LocalDataSpike/Sources/StudioData'
FROZEN = (ROOT / 'config/testing/listening-v4-state.sql').read_text(encoding='utf8')
LISTENING = next(s for s in (SRC/'ListeningSchema.swift').read_text(encoding='utf8').split('"""')
                 if 'CREATE TABLE listeningCheckpoints(' in s)
NAMES = ('studio-v1-core','studio-v2-learning','studio-v3-offline-courses',
         'studio-v4-course-evidence','studio-v5-room-listening')
DDL = (LAB / 'checks/profile-candidate.sql').read_text(encoding='utf8')
PRODUCT = json.loads((LAB/'project.yml').read_text(encoding='utf8'))
APP = (LAB/'App/CombinationLab.swift').read_text(encoding='utf8')
UI = (LAB/'UITests/CombinationTests.swift').read_text(encoding='utf8')


def synthetic():
    db=sqlite3.connect(':memory:',isolation_level=None)
    db.execute('PRAGMA foreign_keys=ON')
    db.executescript(FROZEN)
    db.executescript(LISTENING)
    db.execute('INSERT INTO grdb_migrations VALUES (?)',(NAMES[-1],))
    db.execute("INSERT INTO profiles VALUES('second-fixture','Second','study','en-US',1,1)")
    db.execute('INSERT INTO listeningCheckpoints VALUES (?,?,?,?,?)',('local-owner',1,'old-listening',3,b'unchanged'))
    db.execute('''INSERT INTO listeningFacts(eventID,profileID,revision,sessionID,courseVersion,
              attemptID,taskID,kind,detail,occurredMs,localDay,zoneID,creditRule)
              VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?)''',
              ('old-event','local-owner',1,'old-listening',3,'attempt','S04a','completed','independentFirst',1,'2026-12-25','UTC',1))
    # Hypothetical 07F recording link, not a registered app migration or fabricated product history.
    db.execute('CREATE TABLE synthetic07FCheckpoint(node TEXT,assetID TEXT REFERENCES audioAssets(id),payload BLOB)')
    db.execute("INSERT INTO synthetic07FCheckpoint SELECT 'S07d',id,X'CAFE' FROM audioAssets")
    return db


def schema(db):
    return tuple(db.execute("SELECT type,name,tbl_name,sql FROM sqlite_master WHERE name NOT LIKE 'sqlite_%' ORDER BY type,name"))


def inventory(db, tables):
    return {name:list(db.execute('SELECT * FROM "'+name+'" ORDER BY rowid')) for name in tables}


@contextlib.contextmanager
def tx(db):
    db.execute('BEGIN IMMEDIATE')
    try:
        yield
    except BaseException:
        db.rollback()
        raise
    else:
        db.commit()


def install(db):
    # This harness is deliberately unusable on a disk DB. Never infer an owner from provider output.
    if any(file for _, _, file in db.execute('PRAGMA database_list')): raise ValueError('memory fixture only')
    if db.execute('PRAGMA foreign_keys').fetchone()!=(1,): raise ValueError('foreign keys required')
    with tx(db), contextlib.closing(synthetic()) as expected:
        if (schema(db) != schema(expected)
            or db.execute('PRAGMA user_version').fetchone() != (5,)
            or db.execute('PRAGMA application_id').fetchone() != (1163088964,)
            or db.execute('PRAGMA integrity_check').fetchall()!=[('ok',)]
            or db.execute('PRAGMA foreign_key_check').fetchone()
            or tuple(r[0] for r in db.execute('SELECT identifier FROM grdb_migrations ORDER BY rowid')) != NAMES):
            raise ValueError('unexpected fixture, do not repair or write')
        sql=''
        for line in DDL.splitlines(True):
            sql+=line
            if sqlite3.complete_statement(sql):
                db.execute(sql);sql=''
        if sql.strip(): raise ValueError('unfinished DDL')


class TrustedSelection:
    """Host-owned fixture selection. Only the composition root calls select, never a model response."""
    def __init__(self, db):
        self.db=db; self.active=None; self.generation=0
    def select(self, profile_id):
        if not self.db.execute('SELECT 1 FROM profiles WHERE id=?',(profile_id,)).fetchone():raise ValueError('unowned')
        self.active=profile_id; self.generation+=1
        return OwnerScope(self)

class OwnerScope:
    """Capture an immutable local owner and presentation generation at the start of a card operation."""
    def __init__(self, authority):
        if not isinstance(authority,TrustedSelection) or authority.active is None: raise ValueError('host selection required')
        self.authority=authority; self.db=authority.db; self._owner=authority.active; self.generation=authority.generation
    def require_current(self):
        if self._owner!=self.authority.active or self.generation!=self.authority.generation:raise ValueError('stale profile')
    def insert(self,receipt,cards):
        self.require_current()
        if not (0 <= len(cards) <= 3): raise ValueError('entire extraction rejected')
        with tx(self.db):
            if not self.db.execute('INSERT INTO labKnowledgeReceipt VALUES(?,?) ON CONFLICT DO NOTHING',(self._owner,receipt)).rowcount:
                return False
            for card_id,explanation in cards:  # local synthetic IDs; not a provider message schema
                self.db.execute('INSERT INTO labKnowledgeCard(profileID,cardID,title,explanation,createdMs,modifiedMs,revision) VALUES(?,?,?,?,?,?,?)',
                                (self._owner,card_id,'desk',explanation,1,1,0))
        return True
    def list(self):
        self.require_current()
        return self.db.execute('SELECT cardID,explanation,revision FROM labKnowledgeCard WHERE profileID=? ORDER BY createdMs DESC,cardID',(self._owner,)).fetchall()
    def change(self,id,rev,description=None):
        self.require_current()
        if description is None:
            return self.db.execute('DELETE FROM labKnowledgeCard WHERE profileID=? AND cardID=? AND revision=?',(self._owner,id,rev)).rowcount
        return self.db.execute('UPDATE labKnowledgeCard SET explanation=?,revision=revision+1,modifiedMs=2 WHERE profileID=? AND cardID=? AND revision=?',
                               (description,self._owner,id,rev)).rowcount


class ProfileExperiment(unittest.TestCase):
    def setUp(self):
        self.db=synthetic();self.addCleanup(self.db.close)
    def owners(self):
        install(self.db);return TrustedSelection(self.db).select('local-owner'),TrustedSelection(self.db).select('second-fixture')
    def test_old_recording_and_all_preexisting_rows_survive_reopen(self):
        base=schema(self.db); oldnames=[n for t,n,_,_ in base if t=='table']
        before=inventory(self.db,oldnames)
        for name in ('captures','profiles','audioAssets','offlineCompletions','listeningCheckpoints','listeningFacts','synthetic07FCheckpoint'):
            self.assertTrue(before[name])
        a,b=self.owners();a.insert('same',[('one','A')]);b.insert('same',[('one','B')])
        with contextlib.closing(sqlite3.connect(':memory:')) as reopened:
            reopened.deserialize(self.db.serialize());reopened.execute('PRAGMA foreign_keys=ON')
            self.assertEqual(inventory(reopened,oldnames),before)
            self.assertEqual(tuple(x for x in schema(reopened) if not x[1].startswith('labKnowledge')),base)
            self.assertEqual(reopened.execute('PRAGMA foreign_key_check').fetchall(),[])
            self.assertEqual(reopened.execute('PRAGMA integrity_check').fetchall(),[('ok',)])
            self.assertEqual(reopened.execute('PRAGMA user_version').fetchone(),(5,))
            self.assertEqual(TrustedSelection(reopened).select('second-fixture').list(),[('one','B',0)])
    def test_same_ids_and_receipts_are_scoped_and_mutations_require_cas(self):
        a,b=self.owners(); self.assertTrue(a.insert('r',[('x','A')])); self.assertTrue(b.insert('r',[('x','B'),('y','C')]))
        self.assertEqual(a.change('y',0,'no'),0);self.assertEqual(a.change('x',0,'edited'),1)
        self.assertEqual(a.change('x',0),0);self.assertEqual(a.change('x',1),1)
        self.assertFalse(a.insert('r',[('x','do not resurrect')]));self.assertEqual(a.list(),[])
        self.assertEqual(b.list(),[('x','B',0),('y','C',0)])
    def test_switch_profile_rejects_late_extraction_and_previous_card_revision(self):
        install(self.db); host=TrustedSelection(self.db)
        first=host.select('local-owner');first.insert('first',[('id','keep')])
        second=host.select('second-fixture')
        with self.assertRaises(ValueError):first.insert('pending',[('other','stale')])
        with self.assertRaises(ValueError):first.change('id',0)
        self.assertEqual(second.list(),[])
        refreshed=host.select('local-owner')
        with self.assertRaises(ValueError):first.list()
        self.assertEqual(refreshed.list(),[('id','keep',0)])
        self.assertTrue(refreshed.insert('pending',[]))  # stale writer had not consumed the receipt

    def test_zero_and_partial_extraction_are_atomic(self):
        a,b=self.owners();self.assertTrue(a.insert('zero',[]));self.assertFalse(a.insert('zero',[('x','late')]))
        with self.assertRaises(sqlite3.IntegrityError): a.insert('dup',[('x','one'),('x','duplicate')])
        self.assertEqual(a.list(),[]);self.assertTrue(a.insert('dup',[('x','clean')]))
        with self.assertRaises(ValueError): b.insert('four',4*[('y','too many')])
        self.assertTrue(b.insert('four',[]));self.assertEqual(b.list(),[])
    def test_wrong_identity_schema_or_future_version_not_touched(self):
        for cmd in ("PRAGMA user_version=99","PRAGMA application_id=0","DELETE FROM grdb_migrations WHERE identifier='studio-v2-learning'",
                    "CREATE TABLE alien(x)","DROP INDEX listeningCredits"):
            with self.subTest(cmd=cmd), contextlib.closing(synthetic()) as db:
                db.execute(cmd); before=db.serialize()
                with self.assertRaises(ValueError):install(db)
                self.assertEqual(before,db.serialize())
    def test_repeat_install_and_missing_owner_are_clear_errors(self):
        a,_=self.owners();a.insert('existing',[('id','keep')]);before=self.db.serialize()
        with self.assertRaises(ValueError):install(self.db)
        self.assertEqual(self.db.serialize(),before)
        with self.assertRaises(ValueError):TrustedSelection(self.db).select('model-supplied')
        with self.assertRaises(sqlite3.IntegrityError):self.db.execute("INSERT INTO labKnowledgeReceipt VALUES('absent','r')")
    def test_fixture_refuses_even_ephemeral_file_backed_db(self):
        import tempfile
        with tempfile.TemporaryDirectory() as temp:
            with contextlib.closing(sqlite3.connect(str(Path(temp)/'only-new.sqlite'))) as disk:
                with self.assertRaises(ValueError):install(disk)
                self.assertEqual(schema(disk),())


class CompositionSourceChecks(unittest.TestCase):
    def test_one_public_control_and_local_ai_product_no_production_consumer(self):
        target=PRODUCT['targets']['StudioCombinationLab']
        sources=[s['path'] for s in target['sources']]
        canonical=(ROOT/'ios/SpikeApp/DesignSystem/StudioControlWriteGate.swift').resolve()
        self.assertIn(canonical,[(LAB/s).resolve() for s in sources]);self.assertEqual(len(sources),2)
        self.assertEqual(PRODUCT['packages'],{'LocalAI08':{'path':'../ai-assistant'}})
        self.assertEqual(target['dependencies'],[{'package':'LocalAI08','product':'AI08Core'}])
        self.assertNotIn('11ab-preintegration',(ROOT/'ios/project.yml').read_text(encoding='utf8'))
    def test_fixture_off_by_default_and_remote_side_effects_not_linked_at_entry(self):
        for symbol in ('AI08EphemeralTransport','AI08PrototypeLauncher','AI08ConfigurationView','URLSession','Security','AVAudioSession','UserDefaults','StudioDatabase','FileManager','AI08DeviceVault'):
            self.assertNotIn(symbol,APP)
        for required in ('DisabledAssistantHostV1()', 'AI08MemoryKnowledgeBacking()', 'AI08SessionEngine(', 'LabProvider()', 'ready = false'):
            self.assertIn(required,APP)
        self.assertEqual(PRODUCT['settings']['base']['CODE_SIGNING_ALLOWED'],'NO')
        self.assertEqual(PRODUCT['targets']['StudioCombinationLab']['settings']['base']['PRODUCT_BUNDLE_IDENTIFIER'],'com.dhm.aienglishstudio.synthetic.combination')
    def test_ui_tests_use_real_touch_and_rendered_controls_not_shadow_actions(self):
        self.assertIn('StudioGatedButton("Play fixture")',APP);self.assertIn('StudioGatedToggle("Slow"',APP)
        self.assertIn('coordinate(withNormalizedOffset:',UI)
        # A locked miss alone is not proof. Reuse absolute calibrated physical points,
        # require state and the native switch value, and isolate both recovered inputs.
        for literal in ('origin.withOffset(', 'sf.maxX - min(22, sf.width / 2)',
                        'facts.label == label && stateValue() == on', 'until: sameTargets',
                        'lockValue() == "busy-short"', 'lockValue() == "busy-long"',
                        'XCTAttachment(data: app.screenshot().pngRepresentation, uniformTypeIdentifier: "public.png")', 'XCTFail(msg,'):
            self.assertIn(literal,UI)
        phases=['p.tap(); prove("idle-play"', 's.tap(); prove("idle-switch-on"', 's.tap(); prove("idle-switch-off"',
                'p.tap(); prove("short-reject-play"', 't.tap(); prove("short-reject-translation"', 's.tap(); prove("short-reject-switch"',
                'require("long-presentation"', 'require("unlock-ready"', 't.tap(); prove("unlocked-translation", "play:1 translate:1 slow:0"',
                's.tap(); prove("unlocked-switch", "play:1 translate:1 slow:1"']
        positions=[UI.index(x) for x in phases];self.assertEqual(positions,sorted(positions))
        self.assertIn('accessibilityValue(Text(lab.busy ?',APP)
        for synthetic_entry in ('StudioWriteAdmission(','.perform(','.binding('):
            self.assertNotIn(synthetic_entry,UI)
        self.assertIn('requests:2 cards:1',UI)
        self.assertEqual(len(re.findall(r'func test\w+\(\)',UI)),3)
    def test_project_preserves_dependency_toolchain_bounds_and_test_inventory(self):
        self.assertEqual(PRODUCT['options']['minimumXcodeGenVersion'],'2.44.1')
        self.assertEqual(PRODUCT['settings']['configs']['Debug']['ONLY_ACTIVE_ARCH[sdk=iphonesimulator*]'],'YES')
        self.assertEqual(PRODUCT['schemes']['StudioCombinationLab']['test']['targets'],['StudioCombinationTests','StudioCombinationUITests'])
        for name in ['StudioCombinationLab','StudioCombinationUITests']:
            self.assertIn(name,PRODUCT['targets'])
    def test_combination_includes_the_same_frozen_course_contract_bytes(self):
        import subprocess
        for path,expected in [('Sources/AI08Core/CourseContractV1.swift','89f7aba56319040fecf9181be47c4c9cee2661b0'),
                              ('Tests/AI08CoreTests/CourseContractV1Tests.swift','09d56227319e5796df8ef9487faaaf96eaa4d5ac')]:
            # Git normalizes text checkout line endings through attributes; use the committed blob.
            full='prototypes/ai-assistant/'+path
            cmd=['git','-c','safe.directory='+ROOT.as_posix(),'-C',str(ROOT),'rev-parse','HEAD:'+full]
            self.assertEqual(subprocess.check_output(cmd,text=True).strip(),expected)



class EvidenceChecks(unittest.TestCase):
    def fixture(self):
        from named_gate import expected
        expected_names=expected()
        device={'modelName':'iPhone 12','osVersion':'18.5','platform':'iOS Simulator','architecture':'x86_64','deviceId':'fixture'}
        summary={'result':'Passed','testFailures':[],'passedTests':len(expected_names),'totalTestCount':len(expected_names),
                 'skippedTests':0,'failedTests':0,'expectedFailures':0,'devicesAndConfigurations':[{'device':device}]}
        def leaf(name):
            target,cls,method=name.split('/')
            return {'nodeType':'Test Case','nodeIdentifier':f'{cls}/{method}()',
                    'nodeIdentifierURL':'test://com.apple.xcode/StudioCombinationLab/'+name,'result':'Passed'}
        tree={'devices':[device],'testNodes':[leaf(s) for s in sorted(expected_names)]}
        return summary, tree, expected_names
    def test_source_frozen_list_and_synthetic_export_only(self):
        from named_gate import verify
        s,t,n=self.fixture();self.assertEqual(verify(s,t,n),len(n))
    def test_matching_total_cannot_hide_duplicate_case_or_missing_case(self):
        from named_gate import verify
        s,t,n=self.fixture();t['testNodes'][-1]=dict(t['testNodes'][0])
        with self.assertRaises(ValueError): verify(s,t,n)
    def test_skip_and_wrong_device_and_wrong_test_target_rejected(self):
        from named_gate import verify
        for change in ['summaryskip','leafskip','platform','foreign-target','wrong-url']:
            s,t,n=self.fixture(); z=t['testNodes'][0]
            if change=='summaryskip':s['skippedTests']=1
            elif change=='leafskip':z['result']='Skipped'
            elif change=='platform':s['devicesAndConfigurations'][0]['device']['platform']='iOS'
            elif change=='foreign-target':z['nodeIdentifierURL']=z['nodeIdentifierURL'].replace('/StudioCombinationTests/','/Other/')
            else:z['nodeIdentifierURL']=z['nodeIdentifierURL'].replace('StudioCombinationLab','OldScheme')
            with self.subTest(change=change),self.assertRaises(ValueError):verify(s,t,n)

if __name__=='__main__':unittest.main(verbosity=2)
