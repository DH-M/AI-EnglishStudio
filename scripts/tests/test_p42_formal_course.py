"""Independent negative controls for authoring and packaging. No personal data or network."""
import base64, copy, hashlib, json, sys, unittest
from pathlib import Path
sys.path.insert(0,str(Path(__file__).resolve().parents[1]))
import p42_course as v
import p1_assets as a
ROOT = Path(__file__).resolve().parents[2]

class FormalCourseTests(unittest.TestCase):
    def setUp(self):
        self.doc=v.parse((ROOT/'ios/Resources/Courses'/v.COURSE).read_bytes())
        self.allow=a.rules(ROOT)
    def reject(self,match, mutate):
        mutate(self.doc)
        with self.assertRaisesRegex(ValueError,match):v.validate(self.doc,bundled=self.allow)
    def test_authorized_pack_reuses_historical_50_and_kristin_digests(self):
        counts=v.audit(ROOT)
        self.assertEqual((counts['core'],counts['objects'],counts['cards']),(4,6,3))
        self.assertGreaterEqual(counts['extensions'],6)
        self.assertEqual(sum(not p.startswith('p42-formal/') for p in self.allow),50)
        prior=v.parse((ROOT/'config/p420-r2-kristin-provenance.json').read_bytes())
        for w in prior['clips']:
            row=next(x for x in self.doc['audio'] if x['path']==w['approvedPath'])
            self.assertEqual((row['sha256'],row['uses'],row['voice']),(w['approvedSha256'],['isolatedWord'],'Kristin'))
    def test_rejects_duplicate_task_and_casefold_variant(self):
        self.reject('duplicate task',lambda d:d['tasks'].append(dict(d['tasks'][0],id='s04A')))
    def test_rejects_broken_object_reference(self):
        self.reject('target',lambda d:d['tasks'][0].update(target='ghost'))
    def test_rejects_missing_bundled_sound(self):
        self.allow.pop(self.doc['audio'][0]['path'])
        self.reject('audio missing',lambda d:None)
    def test_rejects_digest_change_without_writing_assets(self):
        self.reject('digest mismatch',lambda d:d['audio'][0].update(sha256='f'*64))
    def test_rejects_remote_or_traversal_fallback(self):
        for path in ('https://example.invalid/audio.m4a','p42-formal/audio/../foo.m4a','device:tts'):
            with self.subTest(path=path):self.reject('offline audio path',lambda d:d['audio'][0].update(path=path))
    def test_rejects_terminal_that_orphans_tasks(self):
        self.reject('unreachable',lambda d:d['tasks'][0].pop('next'))
    def test_rejects_cycle(self):
        self.reject('cycle',lambda d:d['tasks'][1].update(next='S04a'))
    def test_rejects_implicit_cross_track_advance(self):
        self.reject('cross-track',lambda d:d['tasks'][3].update(next=d['entry']['extension']))
    def test_rejects_nonexistent_drop_relation(self):
        self.reject('legal drop zone',lambda d:d['tasks'][3].update(relation='behind'))
    def test_rejects_anchor_outside_destination(self):
        self.reject('anchor outside',lambda d:d['zones'][0].update(anchorX=-1))
    def test_rejects_answer_encoded_as_initial_label_or_ring(self):
        for k in ('visibleTitle','highlightTarget','accessibilityAnswer'):
            self.doc['tasks'][0][k]='book'
            with self.subTest(k=k):self.reject('answer-bearing',lambda d:None)
            del self.doc['tasks'][0][k]
    def test_rejects_single_movable_choice(self):
        self.reject('single movable',lambda d:[o.update(movable=False) for o in d['objects'] if o['id']=='cup'])
    def test_rejects_wrong_request_audio_and_wrong_word_card_voice(self):
        self.reject('differs from prompt',lambda d:d['tasks'][0].update(audioID='find-cup'))
        self.setUp();self.reject('inconsistent voice',lambda d:next(t for t in d['audio'] if t['id']=='word-cup').update(voice='Sam'))
    def test_rejects_nonreviewed_subclip(self):
        self.reject('unverified',lambda d:d['chunks'][0].update(kind='unverifiedClip'))
    def test_additional_instruction_reuses_engine_and_licensed_local_asset(self):
        # A real approved Sam prototype recording not shipped by default; add
        # one data-only command in memory without touching production or Swift.
        proto=ROOT/'prototypes/p4-0'
        record=next(c for c in json.loads((proto/'voice/audio-index.json').read_bytes())['clips'] if c['id']=='can-find-book')
        key=record['text']
        embedded=json.loads((proto/'audio.js').read_text(encoding='utf-8').split("window.P4AUDIO = ",1)[1].strip().removesuffix(';'))
        data=base64.b64decode(embedded[key].split(',',1)[1],validate=True)
        self.assertEqual(hashlib.sha256(data).hexdigest(),record['sha256'])
        alt=copy.deepcopy(self.doc['tasks'][0]);alt.update(id='X-sample',group='extension',instruction=key,englishHelp=key,audioID='alt-book')
        alt.pop('next')
        new=copy.deepcopy(next(x for x in self.doc['audio'] if x['id']=='find-book'))
        new.update(id='alt-book',source='sam-p40-index',text=key,path='p42-formal/audio/alt-book.m4a',bytes=len(data),sha256=record['sha256'])
        self.doc['tasks'][-1]['next']=alt['id'];self.doc['tasks'].append(alt);self.doc['audio'].append(new)
        self.allow[new['path']]=new['sha256']
        self.assertEqual(v.validate(self.doc,bundled=self.allow)['extensions'],17)
    def test_s05_uses_separately_recorded_chunks_not_arbitrary_slices(self):
        t=self.doc['tasks'][3]
        self.assertEqual(t['chunkIDs'],['put-the-book','on-desk'])
        a={x['id']:x for x in self.doc['audio']}; c={x['id']:x for x in self.doc['chunks']}
        self.assertTrue(all(c[id]['kind']=='independentExample' for id in t['chunkIDs']))
        self.assertEqual(len({a[t['audioID']]['sha256'],*(a[c[k]['audioID']]['sha256'] for k in t['chunkIDs'])}),3)
    def test_reject_duplicate_json_keys(self):
        with self.assertRaisesRegex(ValueError,'duplicate JSON key'):v.parse(b'{"version":1,"version":2}')
if __name__=='__main__':unittest.main()
