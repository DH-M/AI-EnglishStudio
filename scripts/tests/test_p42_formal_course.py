"""Independent negative controls for authoring and packaging. No personal data or network."""
import base64, copy, hashlib, json, sys, unittest
from unittest.mock import patch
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
        self.assertEqual((counts['core'],counts['objects'],counts['cards']),(4,6,6))
        self.assertGreaterEqual(counts['extensions'],6)
        self.assertEqual(sum(not p.startswith(('p42-formal/','p43-speaking/')) for p in self.allow),50)
        prior=v.parse((ROOT/'config/p420-r2-kristin-provenance.json').read_bytes())
        for w in prior['clips']:
            row=next(x for x in self.doc['audio'] if x['path']==w['approvedPath'])
            self.assertEqual((row['sha256'],row['uses'],row['voice']),(w['approvedSha256'],['isolatedWord','singleWordPrompt','prompt'],'Kristin'))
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
        self.doc['translations']['alt-book']=alt['chineseHelp']='你能找到那本书吗？'
        self.assertEqual(v.validate(self.doc,bundled=self.allow)['extensions'],17)
    def test_s05_uses_separately_recorded_chunks_not_arbitrary_slices(self):
        t=self.doc['tasks'][3]
        self.assertEqual(t['chunkIDs'],['put-the-book','on-desk'])
        a={x['id']:x for x in self.doc['audio']}; c={x['id']:x for x in self.doc['chunks']}
        self.assertTrue(all(c[id]['kind']=='independentExample' for id in t['chunkIDs']))
        self.assertEqual(len({a[t['audioID']]['sha256'],*(a[c[k]['audioID']]['sha256'] for k in t['chunkIDs'])}),3)
    def test_07h_six_single_words_share_kristin_and_feedback_is_sam(self):
        by_id={x['id']:x for x in self.doc['audio']}
        cards={x['objectID']:x for x in self.doc['cards']}
        words=self.doc['wordTasks']
        self.assertEqual({x['target'] for x in words},set('cup book desk chair window picture'.split()))
        self.assertEqual(len(words),6)
        for w in words:
            target=w['target']
            self.assertEqual(by_id[w['audioID']]['text'],target.capitalize()+'.')
            self.assertEqual((w['audioID'],by_id[w['audioID']]['voice']),('word-'+target,'Kristin'))
            self.assertEqual(by_id[w['correctFeedbackAudioID']]['voice'],'Sam')
            self.assertEqual(by_id[cards[target]['wordAudioID']]['voice'],'Kristin')
            self.assertEqual(by_id[w['correctFeedbackAudioID']]['text'],"That’s a "+target+".")
    def test_07h_rejects_former_sam_prompt_wrong_word_or_phrase(self):
        for aid in ['sam-word-cup','find-cup','word-book']:
            with self.subTest(aid=aid):
                self.setUp()
                self.reject('singleWordPrompt',lambda d:d['wordTasks'][0].update(audioID=aid))
    def test_rejects_missing_translation_and_feedback_for_old_layout(self):
        self.reject('translation',lambda d:d['translations'].pop('sam-word-chair'))
        self.setUp();self.reject('differs from completedAction',lambda d:d['placementFeedback']['book'].update({'on-chair':'book-is-on-desk'}))
    def test_word_recovery_and_card_references_do_not_silently_drop_targets(self):
        self.reject('unreachable word',lambda d:d['wordTasks'][0].pop('next'))
        self.setUp();self.reject('six distinct cards',lambda d:d['cards'].pop())
    def test_known_scope_facts_and_noncore_statistical_boundaries(self):
        self.assertEqual(len(self.doc['tasks']),20)
        self.assertEqual(len(self.doc['chunks']),19)
        self.assertTrue(set(t['id'] for t in self.doc['tasks']).isdisjoint({t['id'] for t in self.doc['wordTasks']}))
        self.assertEqual(len(self.doc['placementFeedback']['book']),3)
        self.assertEqual(len(self.doc['placementFeedback']['cup']),3)
    def test_historical_v1_audio_bindings_and_task_identities_are_unchanged(self):
        # Frozen from integration 1a19d98; do not derive this oracle from current data.
        ids = (
            'a-book a-cup a-desk at-desk blue-book book-is-on-desk by-window cup-water find-art '
            'find-book find-chair find-cup find-daylight find-picture find-seat find-work i-see-cup '
            'lift-book lift-cup move-cup-chair move-the-cup on-chair on-desk on-wall pick-it-up '
            'put-book put-book-chair put-book-under put-cup-desk put-cup-under put-the-book put-the-cup '
            'see-book see-desk show-desk show-drink show-me show-read show-window thats-a-book '
            'thats-a-chair thats-a-cup thats-a-desk thats-a-picture thats-a-window thats-the-desk '
            'the-chair the-picture the-window there-it-is under-desk word-book word-cup word-desk '
            'yes-book yes-cup '
        ).split()
        by_id={a['id']:a for a in self.doc['audio']}
        def digest(rows):
            wire=json.dumps(sorted(rows),ensure_ascii=True,separators=(',',':')).encode('ascii')
            return hashlib.sha256(wire).hexdigest()
        self.assertEqual(len(ids),56)
        self.assertEqual(digest([[k,by_id[k]['path'],by_id[k]['sha256']] for k in ids]),
                         '3c1c7283bdb899aa327bb7566ee440984622996b1c85525efffe71a660acd4c3')
        keys=['id', 'group', 'instruction', 'action', 'target', 'relation', 'destination']
        self.assertEqual(digest([[x.get(k) for k in keys] for x in self.doc['tasks']]),
                         'e9ace8ba19a5dca471608de137ad890872b394136cedabbc107a25832fdbc049')
    def test_07h_derivation_is_exact_and_rejects_an_unreviewed_source(self):
        from p42_derive_07h import derive_v3
        root=ROOT/'ios/Resources/Courses';frozen=(root/v.FROZEN_V2).read_bytes()
        self.assertEqual(derive_v3(frozen),(root/v.COURSE).read_bytes())
        with self.assertRaisesRegex(ValueError,'exact reviewed v2'):derive_v3(frozen+b' ')
    def test_h11_v2_word_receipts_resolve_original_media_without_reinterpretation(self):
        legacy=v.parse((ROOT/'ios/Resources/Courses'/v.FROZEN_V2).read_bytes())
        self.assertEqual(legacy['version'],2)
        self.assertEqual(self.doc['version'],3)
        self.assertEqual(v.validate(legacy,bundled=self.allow)['wordTasks'],6)
        now={a['id']:a for a in self.doc['audio']}
        before={a['id']:a for a in legacy['audio']}
        index={w['id']:w for w in self.doc['wordTasks']}
        for w in legacy['wordTasks']:
            old=before[w['audioID']];hist=now[w['audioID']];active=now[index[w['id']]['audioID']]
            self.assertEqual((old['id'],old['voice'],old['path'],old['sha256']),
                             (hist['id'],'Sam',hist['path'],hist['sha256']))
            self.assertEqual(hist['uses'],['historicalReceipt'])
            self.assertEqual((active['voice'],active['text']),('Kristin',old['text']))
            self.assertNotEqual(active['sha256'],old['sha256'])
    def test_07h_all_active_short_phrases_instructions_feedback_stay_sam(self):
        audio={a['id']:a for a in self.doc['audio']}
        sentence={t['audioID'] for t in self.doc['tasks']}
        sentence.update(t['correctFeedbackAudioID'] for t in self.doc['tasks']+self.doc['wordTasks'])
        sentence.update(c['audioID'] for c in self.doc['chunks'])
        sentence.update(c['exampleAudioID'] for c in self.doc['cards'])
        self.assertTrue(all(audio[i]['voice']=='Sam' and 'historicalReceipt' not in audio[i]['uses'] for i in sentence))
    def test_07h_historical_sam_cannot_gain_active_use(self):
        self.reject('historical receipt-only',lambda d:next(a for a in d['audio'] if a['id']=='sam-word-cup')['uses'].append('prompt'))
    def test_07h_pack_rejects_another_json_file_in_formal_tree(self):
        reader=a.approvals
        def with_extra(path):
            approved=reader(path)
            return approved|{'p42-formal/course-test.json':'0'*64} if path.name=='p42-formal-assets.json' else approved
        with patch.object(a,'approvals',side_effect=with_extra):
            with self.assertRaisesRegex(ValueError,'invalid formal course approvals'):a.rules(ROOT)
    def test_reject_duplicate_json_keys(self):
        with self.assertRaisesRegex(ValueError,'duplicate JSON key'):v.parse(b'{"version":1,"version":2}')
if __name__=='__main__':unittest.main()
