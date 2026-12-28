"""Windows source/packaging guards, not substitutes for executing Swift or the iOS UI."""
from pathlib import Path
import hashlib
import json
import re
import unittest

ROOT = Path(__file__).resolve().parents[1]
SRC = ROOT / "Sources" / "CourseAssistantKit"
TEST = ROOT / "Tests" / "CourseAssistantKitTests"
NAMES = set('AI08ConfigPanel AI08ConfigPresentation AI08ConfigStore AI08Credentials AI08DeepSeekProvider AI08DeepSeekSSE AI08DeepSeekTransport AI08Extraction AI08KnowledgeRepository AI08KnowledgeView AI08OverlayGeometry AI08OverlayPanel AI08Provider AI08SessionEngine CourseContractV1 AI08CourseRuntime CourseVoice12 CourseVoice12Contract DeviceCourseVoiceIO12 ConfiguredDock14 RoomVoiceDevice RoomPlan'.split())

def read(name): return (SRC / (name + '.swift')).read_text(encoding='utf-8-sig')
def git_sha(text):
    b=text.encode('utf-8'); return hashlib.sha1(b'blob '+str(len(b)).encode()+b'\x00'+b).hexdigest()
def symbols():
    items=[]
    for f in sorted(TEST.glob('*Tests.swift')):
        source=f.read_text(encoding='utf-8-sig'); cls,=re.findall(r'\bclass\s+(\w+)\s*:\s*XCTestCase\b',source)
        items.extend(cls+'.'+m for m in re.findall(r'\bfunc\s+(test\w+)\s*\(',source))
    return sorted(items)

class CourseKitBoundary(unittest.TestCase):
    def test_exact_product_and_no_demo_entry_or_mock(self):
        self.assertEqual({f.stem for f in SRC.glob('*.swift')},NAMES)
        text='\n'.join(read(n) for n in NAMES)
        for token in ('AI08HostFixture','AI08SessionRuntime','AI08PrototypeLauncher','AI08MemoryKnowledgeBacking','AI08OverlayPrototype','AI08SessionLocalUITestHost','@main','@testable import','import XCTest','shared-fixture','fixture-room'):
            self.assertNotIn(token,text)
        self.assertTrue((TEST/'Support'/'AI08HostFixture.swift').is_file());self.assertTrue((TEST/'Support'/'AI08MemoryKnowledgeBacking.swift').is_file())
    def test_configured_simulator_only(self):
        fixture=read('ConfiguredDock14').strip()
        self.assertTrue(fixture.startswith('#if DEBUG && targetEnvironment(simulator)\n'))
        self.assertTrue(fixture.endswith('#endif'))
        self.assertEqual(fixture.count('#'),2)
        for token in ('URLSession','AI08DeviceVault','DeviceCourseVoiceIO12','setSendingConsent','setExtractionConsent'):
            self.assertNotIn(token,fixture)
        self.assertIn('transport:wire',fixture)
    def test_no_external_package_or_remote_build_dependency(self):
        p=(ROOT/'Package.swift').read_text(encoding='utf-8-sig');self.assertNotIn('.package(',p)
        self.assertIn('.target(name: "CourseAssistantKit")',p);self.assertIn('.testTarget(',p)
    def test_contract_exact_frozen_blob(self):
        self.assertEqual(git_sha(read('CourseContractV1')),'89f7aba56319040fecf9181be47c4c9cee2661b0')
    def test_current_knowledge_page_has_no_comma_state_declarations(self):
        text=read('AI08KnowledgeView'); fields=re.findall(r'@State\s+private var\s+(\w+)\s*=\s*(?:false|"")\s*$',text,re.M)
        for name in ['query','notice','editing','confirmDelete','title','explanation','word','phrase','example','caveat']:
            self.assertEqual(fields.count(name),1,name)
        self.assertNotIn('@State private var query = "",',text)
    def test_separate_metadata_vault_and_default_off(self):
        s=read('AI08ConfigStore');v=read('AI08Credentials')
        self.assertIn('var enabled = false',s);self.assertIn('course-ai-settings-v1.json',s)
        for t in ('com.dhm.aienglishstudio.course-ai.credentials.v1','kSecAttrAccessibleWhenUnlockedThisDeviceOnly','kSecAttrSynchronizable as String: false'): self.assertIn(t,v)
        self.assertNotIn('prototype.credentials',v); self.assertNotIn('ai08-prototype-config',s)
        self.assertNotIn('kSecAttrAccessGroup',v);self.assertNotIn('kSecMatchLimitAll',v)
    def test_real_request_boundary_no_content_cache_or_fallback(self):
        p=read('AI08DeepSeekProvider');t=read('AI08DeepSeekTransport'); self.assertEqual(set(re.findall('https://[^\" ]+',p)),{'https://api.deepseek.com/models','https://api.deepseek.com/chat/completions'})
        for x in ('URLSessionConfiguration.ephemeral','policy.urlCache = nil','completionHandler(nil)','session.invalidateAndCancel()'): self.assertIn(x,t)
        for x in ('maxTokens: 512','maxTokens: 64','sse.requireComplete()','store.credential(for: b)'): self.assertIn(x,p)
    def test_real_runtime_never_creates_memory_or_mock(self):
        s=read('AI08CourseRuntime');self.assertIn('AI08DeepSeekProvider(store:store)',s)
        self.assertIn('AI08DeviceVault()',s);self.assertIn('sink:repository.storageScope == .personalDatabase ? repository : nil',s)
        self.assertNotIn('AI08Memory',s);self.assertNotIn('testMinimalQuestion',s)
        self.assertNotIn('provider.stream(',s);self.assertNotIn('listModels(',s)
    def test_consumers_observe_held_models_and_interaction_scope(self):
        s=read('AI08OverlayPanel');k=read('AI08KnowledgeView');c=read('AI08ConfigPanel');r=read('AI08CourseRuntime')
        self.assertIn('@ObservedObject private var store',c);self.assertIn('@ObservedObject private var engine',s)
        self.assertIn('@ObservedObject private var repository',k);self.assertEqual(s.count('accessibilityIdentifier("courseAI.open")'),2)
        self.assertIn('Button(hostHelpTitle)',s);self.assertIn('guard value != last else { return }',r)
        self.assertIn('已发送的请求无法撤回',s)
    def test_remove_before_expiry_and_claim_before_reentrant_callback(self):
        s=read('AI08SessionEngine');m=s.split('public func removeReference()',1)[1].split('public var canOfferHostHelp',1)[0]
        self.assertLess(m.index('locallyRetainedOnly.formUnion'),m.index('if !checkExpiry()'))
        m=s.split('private func releasePanel()',1)[1].split('public func collapse()',1)[0]
        self.assertLess(m.index('isPresented = false'),m.index('dismissAssistant(')); self.assertIn('host.ownsAssistantPause(receipt)',s)
    def test_persistent_receipts_and_stale_cards(self):
        s=read('AI08KnowledgeRepository');e=read('AI08SessionEngine');r=read('AI08CourseRuntime')
        self.assertIn('catch AI08KnowledgeError.staleEdit',s);self.assertIn('guard try backing.read().handled.contains(sessionID)',s)
        self.assertIn('displayedReference.mode == .knowledge',r);self.assertIn('displayedReference.knowledgeID == card.id.uuidString',r)
        self.assertIn('let revision',r.replace('let repo = repository, revision','let revision'))
        self.assertEqual(e.count('guard self.extractionSourcesAreCurrent?() != false'),2)
        self.assertIn('guard referenceCheck?() != false',e);self.assertIn('try sink.acceptExtraction',e)
    def test_storage_readiness_guards_grant_end_and_actual_wire(self):
        r=read('AI08KnowledgeRepository'); e=read('AI08SessionEngine'); a=read('AI08DeepSeekProvider')
        for v in ('backing.canPersistExtraction','guard canPersistExtraction else'): self.assertIn(v,r)
        for v in ('extractionGrant && canRequestExtraction','sink?.canPersistExtraction == true','availability() == .ready && canRequestExtraction','whileAuthorized:','self.canFinish(id, locked)'): self.assertIn(v,e)
        self.assertIn('guard whileAuthorized()',a.split('var sse = AI08DeepSeekSSE()',1)[1].split('try await transport.perform',1)[0])
    def test_initial_path_no_probe_and_explicit_selection_resolution(self):
        r=read('AI08CourseRuntime');e=read('AI08SessionEngine');k=read('AI08KnowledgeView')
        self.assertIn('waitForInitialReachability(timeout: .seconds(1))',r);self.assertIn('beginReachabilityObservation()',r)
        self.assertIn('visibleSelection = ref.panelVisibleText',e);self.assertIn('target == latest, canOpen(latest), open(latest)',k)
        self.assertIn('if let resolve { return resolve(card) }',read('AI08KnowledgeRepository'))
    def test_inventory_binds_each_qualified_test(self):
        actual=symbols(); expected=json.loads((ROOT/'Checks'/'native-cases.json').read_text(encoding='utf-8'))
        self.assertEqual(actual,expected);self.assertEqual(len(actual),len(set(actual)))
        baseline=[n for n in actual if n not in {'AI08SessionTests.testRoomRebindingPreservesIdleDeadlineAndOpenHistoryOnly','UnifiedCourseRuntimeTests.testRoomPlanFenceIsolationRevocationAndOffline'} and not n.startswith('CourseVoice12Tests.') and n != 'AI08SessionTests.testOfflinePracticeHoldsOnlyItsOwnIdleTimerAndNeverExtractsOnEntry']
        self.assertEqual(len(baseline),77)
        self.assertEqual(hashlib.sha256(('\n'.join(baseline)+'\n').encode()).hexdigest(),'729027207a840c126c9e045d19f53ea445497082c097b25ed0b28edadc3bdcba')
        self.assertEqual(len(actual),101)
    def test_room_isolated_device_and_wire(self):
        d=read('RoomVoiceDevice'); t=read('RoomPlan')
        for token in ['io.listen(', 'io.stop()', 'io.authorize(', 'io.finishInput()', 'io.speak(', 'io.offlinePracticeQuiescent']:
            self.assertIn(token,d)
        for token in ['FileManager', 'URLSession', 'AI08', 'Recorder', 'write(to:']:
            self.assertNotIn(token,d)
        for token in ['engine.roomLease == lease','networkEpoch == epoch','selection() == binding','whileAuthorized: current','return allowed()']:
            self.assertIn(token,t)
        for token in ['exchanges','visibleText','credentialRef','engine.send(','URLSession']:
            self.assertNotIn(token,t)
    def test_voice12_audio_stays_on_device_and_model_uses_original_guarded_send(self):
        io=read('DeviceCourseVoiceIO12'); app=read('CourseVoice12')
        for t in ('supportsOnDeviceRecognition','r.isAvailable','request.requiresOnDeviceRecognition=true',
                  'SFSpeechAudioBufferRecognitionRequest()', 'AVAudioApplication.requestRecordPermission()',
                  'SFSpeechRecognizer.requestAuthorization','request.append(buffer)','AVSpeechSynthesizerDelegate','!$0.voiceTraits.contains(.isPersonalVoice)',
                  '!$0.voiceTraits.contains(.isNoveltyVoice)'):
            self.assertIn(t,io)
        for t in ('URLSession','credential(for:', 'FileManager','AVAudioRecorder','write(to:','SpeechAnalyzer'):
            self.assertNotIn(t,io)
        self.assertEqual(app.count('engine.send('),2)
        fixed=app.split('public func sendStudyStrategy()',1)[1].split('private func trackRequest',1)[0]
        for t in ('!engine.allowsFreeText','guard pin()', 'engine.send(.studyStrategy,using:b)', 'trackRequest(voice:false)'):
            self.assertIn(t,fixed)
        self.assertNotIn('.freeText',fixed)
        submit=app.split('private func submit(',1)[1].split('private func engineChanged',1)[0]
        for t in ('stillAllowed','engine.previewReference == nil','engine.allowsFreeText','engine.send(.freeText(q),using:b)'):
            self.assertIn(t,submit)
        self.assertNotIn('provider.stream(',app);self.assertNotIn('engine.collapse()',app)
    def test_voice12_late_callbacks_and_course_blockers_remain_fail_closed(self):
        app=read('CourseVoice12')
        for t in ('self.lease==id','self.segment==part','self.quietGeneration==tick',
                  'completed.id==q','self.awaitingSpeech','requesting','case .voiceActivity:',
                  'recording || courseAudio','!blocked','suspend(VoiceProblem12.lost.caption)',
                  'engine.leaseToken12 == scope','engine.includesReference == included'):
            self.assertIn(t,app)
        self.assertIn('case .end: end()',app)
        self.assertEqual(app.count('engine.end()'),1)
        self.assertNotIn('CourseVoice12',read('AI08DeepSeekTransport'))
    def test_voice12_opens_no_permission_at_initialization_or_in_background(self):
        a=read('CourseVoice12'); io=read('DeviceCourseVoiceIO12')
        setup=a.split('init(engine: AI08SessionEngine',1)[1].split('private func mark(',1)[0]
        for t in ('io.listen(', 'io.authorize(', 'engine.send(', 'io.speak('):
            self.assertNotIn(t,setup)
        self.assertNotIn('requestRecordPermission',io.split('override init()',1)[1].split('deinit',1)[0])
        self.assertIn('guard stillAllowed() else { throw VoiceProblem12.cancelled }',io)
        self.assertIn('guard self.lease==id, self.segment==part',a.replace('let self, ',''))
    def test_voice12_known_contract_has_no_audio_persistence_or_network_dependency(self):
        p=read('CourseVoice12Contract')
        self.assertIn('confirmEnd',p);self.assertIn('confident: Bool',p)
        for t in ('URLSession','import AVFAudio','import Speech','FileManager','Codable'):
            self.assertNotIn(t,p)
    def test_secret_diagnostics_never_log_raw_requests(self):
        s='\n'.join(read(n) for n in NAMES); self.assertIsNone(re.search(r'\b(?:print|debugPrint|NSLog|os_log)\s*\(',s))
        self.assertNotIn('UIPasteboard',s); self.assertNotIn('AVAudioRecorder',s)
        self.assertNotIn('kSecMatchLimitAll',s)

if __name__=='__main__': unittest.main(verbosity=2)
