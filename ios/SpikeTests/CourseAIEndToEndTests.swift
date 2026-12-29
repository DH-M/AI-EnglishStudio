import Foundation
import XCTest
import StudioData
@testable import CourseAssistantKit
@testable import EnglishStudioSpike

/// Hosted test target only: real course lease, request builder/SSE parser,
/// consent state and GRDB. No network, device vault or user database.
@MainActor private final class JourneyVault: AI08CredentialVault {
    private var entries: [UUID:String] = [:]
    func insert(_ key: String, at ref: UUID) throws { entries[ref] = key }
    func read(_ ref: UUID) throws -> String { try XCTUnwrap(entries[ref]) }
    func remove(_ ref: UUID) throws { entries.removeValue(forKey:ref) }
}
@MainActor private final class JourneyWire: AI08ProviderTransport {
    private(set) var turns = [[[String:String]]]()
    func clear() { turns.removeAll() }
    func perform(_ request: URLRequest, head: @escaping @MainActor (HTTPURLResponse) throws -> Void,
                 chunk: @escaping @MainActor (Data) throws -> Bool) async throws {
        // Intercept at the transport boundary; never create a URLSession or use a stored key.
        let url = try XCTUnwrap(request.url)
        XCTAssertEqual(url.scheme,"https"); XCTAssertEqual(url.host,"api.deepseek.com")
        let payload = try XCTUnwrap(try JSONSerialization.jsonObject(with:XCTUnwrap(request.httpBody)) as? [String:Any])
        let messages = try XCTUnwrap(payload["messages"] as? [[String:String]])
        XCTAssertEqual(payload["model"] as? String,"local-test-model")
        XCTAssertEqual(payload["stream"] as? Bool,true); turns.append(messages)
        try head(try XCTUnwrap(HTTPURLResponse(url:url,statusCode:200,httpVersion:nil,
            headerFields:["Content-Type":"text/event-stream"])))
        let content = messages.first?["role"] == "system" ?
            #"{"cards":[{"title":"Reading","explanation":"A local study note."}]}"# : "Local response"
        let packet:[String:Any] = ["choices":[["index":0,"delta":["content":content]]]]
        let body = String(decoding:try JSONSerialization.data(withJSONObject:packet),as:UTF8.self)
        _ = try chunk(Data(("data: " + body + "\n\n").utf8))
        _ = try chunk(Data("data: {\"choices\":[{\"index\":0,\"delta\":{},\"finish_reason\":\"stop\"}]}\n\ndata: [DONE]\n\n".utf8))
    }
}
#if DEBUG && targetEnvironment(simulator)
/// Hosted test target only. No AVAudioSession, PCM buffers, permissions, credentials or network.
@MainActor private final class DockFixtureIO12: CourseVoiceIO12 {
    var input:(@MainActor (VoiceInput12)->Void)?
    var spoke:(@MainActor (Bool)->Void)?
    var quiet:(@MainActor ()->Void)?
    var listens=0,grants=0
    var delay=false
    var grant:CheckedContinuation<Void,Never>?
    func authorize(locale:String,stillAllowed:@escaping @MainActor ()->Bool) async throws {
        guard stillAllowed() else {throw VoiceProblem12.cancelled};grants+=1
        if delay { await withCheckedContinuation { grant=$0 } }
    }
    func listen(locale:String,receive:@escaping @MainActor (VoiceInput12)->Void) throws {input=receive;listens+=1}
    func finishInput(){}
    func speak(_ text:String,locale:String,started:@escaping @MainActor ()->Void,finished:@escaping @MainActor (Bool)->Void) throws {spoke=finished;started()}
    var stuck=false
    var offlinePracticeQuiescent:Bool { !stuck && input==nil && spoke==nil }
    func stop(){input=nil;spoke=nil}
}
#endif
final class CourseAIEndToEndTests: XCTestCase {
    @MainActor private func settle(_ e: AI08SessionEngine) async {
        let end = Date().addingTimeInterval(5)
        while (e.isReceiving || e.isEnding) && Date() < end { await Task.yield() }
        XCTAssertFalse(e.isReceiving); XCTAssertFalse(e.isEnding)
    }
    #if DEBUG && targetEnvironment(simulator)
    @MainActor func testRoomRealHostRevokesLateInputAndIsolatesTeacherWire() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let workspace = StudioWorkspace(support:{root})
        let center = StudioCourseAssistant(workspace:workspace)
        try await center.prepareLibrary()
        let store = try AI08ConfigStore(persistence:AI08ConfigFile(supportDirectory:root),vault:JourneyVault())
        let wire = JourneyWire(), provider = AI08DeepSeekProvider(store:store,transport:wire)
        try store.setEnabled(true)
        let config = try store.save(alias:"room",modelID:"local-test-model",newKey:"synthetic-dock-fixture")
        let selection = try XCTUnwrap(store.configs.first?.binding)
        try await provider.testMinimalQuestion(binding:selection){_ in}
        try store.setDefault(config)
        wire.clear()
        let runtime = AI08CourseRuntime(store:store,provider:provider,repository:center.library)
        runtime.updateReachability(true)
        center.installTestRuntime12(runtime)
        let dock = center.dock, page = UUID()
        XCTAssertTrue(dock.admitOfflinePractice(page))
        XCTAssertTrue(P43AudioOwnership.enter(page))
        let host = P43UIModel(entry:.init(mode:.free,source:.hub),workspace:workspace)
        let io = DockFixtureIO12()
        let session = P43Conversation(device:RoomVoiceDevice(io:io,needsPrompt:{false}))
        defer {
            session.end()
            host.disappear()
            P43AudioOwnership.leave(page)
            dock.leaveOfflinePractice(page)
        }
        func until(_ ready: () -> Bool) async {
            let deadline = Date().addingTimeInterval(6)
            while !ready(), Date() < deadline { await Task.yield() }
            XCTAssertTrue(ready())
        }
        await host.appear()
        host.send(.startFree(topic:nil,start:0))
        session.open(host,dock:dock)
        session.configure()
        await until { session.candidate == selection }
        XCTAssertNil(session.binding)
        XCTAssertTrue(wire.turns.isEmpty)
        session.binding = selection
        session.once = true
        session.includeObject = true
        session.start()
        await until { io.input != nil }
        let first = try XCTUnwrap(io.input)
        first(.voiceActivity)
        first(.partial("My book"))
        session.finish()
        first(.final("My book has vanished.",confident:true))
        first(.final("stale",confident:true))
        await until { session.phase == .speaking }
        XCTAssertEqual(wire.turns.count,1)
        XCTAssertEqual(wire.turns.first?.count,2)
        XCTAssertEqual(wire.turns.first?.last?["content"],"My book has vanished.")
        XCTAssertNil(session.binding)
        XCTAssertFalse(session.includeObject)
        // Fixture returns card JSON. No raw or rejected text can be rendered.
        XCTAssertEqual(session.last?.response.text,"Could you tell me which thing you mean?")
        let staleOutput = try XCTUnwrap(io.spoke)
        session.pause()
        staleOutput(true)
        XCTAssertEqual(session.phase,.paused)
        session.binding = selection
        session.start()
        await until { io.input != nil }
        let stale = try XCTUnwrap(io.input)
        stale(.partial("unsubmitted fragment"))
        session.switchRole()
        stale(.final("late user",confident:true))
        XCTAssertTrue(session.teacher)
        XCTAssertTrue(session.draft.isEmpty)
        XCTAssertNil(session.binding)
        XCTAssertNil(session.last)
        session.edit("What else?")
        session.sendDraft()
        XCTAssertEqual(session.phase,.speaking)
        session.switchRole()
        XCTAssertFalse(session.teacher)
        XCTAssertEqual(wire.turns.count,1)
        XCTAssertFalse(P43AudioOwnership.hasMediaOwner)
        session.start()
        await until { io.input != nil }
        let late = try XCTUnwrap(io.input)
        session.scene(active:false,background:true)
        late(.final("background",confident:true))
        session.scene(active:true,background:false)
        XCTAssertEqual(session.phase,.paused)
        XCTAssertNil(io.input)
        XCTAssertEqual(session.turns.count,1)
        XCTAssertEqual(wire.turns.count,1)
    }

    @MainActor func testOfflineSpeakingGateBlocksBusyTeacherAndOtherAudioUntilManualResume() async throws {
        let tmp=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:tmp) }
        let center=StudioCourseAssistant(workspace:StudioWorkspace(support:{tmp}))
        try await center.prepareLibrary()
        let (rt,_)=try await AI08CourseRuntime.configuredDock14(directory:tmp,repository:center.library)
        center.installTestRuntime12(rt)
        let dock=center.dock,io=DockFixtureIO12(),host=StudioCourseHost()
        let voice=CourseVoice12(engine:rt.engine,selection:{rt.selection()},available:{rt.availability},io:io)
        dock.installTestVoice12(voice)
        let point=StudioCoursePoint(scene:"my-room",mode:.exploration,phase:.exploration,title:"Today")
        dock.mount(.init(host:host,point:{point},admit:{true},requiresResume:false,pause:{},hint:nil,shownHint:nil,card:nil))
        func until(_ p:()->Bool) async {
            let deadline=Date().addingTimeInterval(5)
            while !p() && Date()<deadline {await Task.yield()}
            XCTAssertTrue(p())
        }
        dock.open(host.pageID);await until {rt.engine.hasLivePresentation}
        rt.engine.setSendingConsent(true);voice.startVoice();await until {io.listens==1}
        let old=try XCTUnwrap(io.input),conversation=try XCTUnwrap(voice.conversationID)
        dock.collapse()
        let owner=UUID(),other=UUID(),clip=UUID()
        io.stuck=true
        XCTAssertFalse(dock.admitOfflinePractice(owner))
        io.stuck=false;XCTAssertTrue(dock.admitOfflinePractice(owner));XCTAssertTrue(P43AudioOwnership.enter(owner))
        XCTAssertFalse(dock.admitOfflinePractice(other));XCTAssertFalse(P43AudioOwnership.enter(other))
        XCTAssertTrue(P43AudioOwnership.acquire(clip,stop:{P43AudioOwnership.release(clip)}))
        // Delayed controls from the old dock cannot stop practice output, change
        // the form, open settings or destroy the original conversation.
        dock.pauseCourseForQuestion();dock.expand();dock.enterSettings();dock.end();voice.end()
        XCTAssertTrue(P43AudioOwnership.hasMediaOwner);XCTAssertEqual(dock.form,.ball)
        XCTAssertFalse(dock.settings);XCTAssertEqual(voice.conversationID,conversation)
        XCTAssertFalse(P43AudioOwnership.acquire(other,stop:{}));P43AudioOwnership.release(clip)
        old(.final("old",confident:true));dock.recordingChanged(true);dock.recordingChanged(false)
        dock.foreground(false);dock.foreground(true);voice.startVoice()
        for _ in 0..<8 {await Task.yield()}
        XCTAssertEqual(io.listens,1);XCTAssertEqual(voice.conversationID,conversation)
        P43AudioOwnership.leave(other);dock.leaveOfflinePractice(other)
        XCTAssertTrue(P43AudioOwnership.practiceIsAdmitted)
        // A page may leave while its voluntary recording is finishing a save.
        // The next page must not stop that owner or take the session from it.
        var stops=0
        XCTAssertTrue(P43AudioOwnership.acquire(clip,stop:{stops+=1}))
        P43AudioOwnership.leave(owner);dock.leaveOfflinePractice(owner)
        XCTAssertEqual(stops,1);XCTAssertTrue(P43AudioOwnership.hasMediaOwner)
        XCTAssertFalse(P43AudioOwnership.enter(other))
        XCTAssertFalse(dock.admitOfflinePractice(other));XCTAssertEqual(stops,1)
        P43AudioOwnership.release(clip)
        XCTAssertTrue(dock.admitOfflinePractice(other));XCTAssertTrue(P43AudioOwnership.enter(other))
        P43AudioOwnership.leave(other);dock.leaveOfflinePractice(other)
        await until {rt.engine.hasLivePresentation}
        XCTAssertEqual(io.listens,1);XCTAssertEqual(voice.conversationID,conversation)
        rt.engine.setSendingConsent(true);voice.resumeVoice();await until {io.listens==2}
        voice.pause();dock.leave(host.pageID)
    }

    @MainActor func testDockPermissionInactiveBackgroundAndFreshReopen() async throws {
        let tmp=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer {try? FileManager.default.removeItem(at:tmp)}
        let center=StudioCourseAssistant(workspace:StudioWorkspace(support:{tmp}))
        try await center.prepareLibrary()
        let (rt,_)=try await AI08CourseRuntime.configuredDock14(directory:tmp,repository:center.library)
        center.installTestRuntime12(rt)
        let dock=center.dock, host=StudioCourseHost(), io=DockFixtureIO12()
        let voice=CourseVoice12(engine:rt.engine,selection:{rt.selection()},available:{rt.availability},io:io)
        dock.installTestVoice12(voice)
        let point=StudioCoursePoint(scene:"my-room",mode:.exploration,phase:.exploration,title:"Today")
        dock.mount(.init(host:host,point:{point},admit:{true},requiresResume:false,pause:{},hint:nil,shownHint:nil,card:nil))
        func waitUntil(_ ready:()->Bool) async {
            let deadline=Date().addingTimeInterval(5)
            while !ready() && Date()<deadline {await Task.yield()}
            XCTAssertTrue(ready())
        }
        dock.open(host.pageID)
        await waitUntil { !dock.pending }
        rt.engine.setSendingConsent(true)
        io.delay=true; voice.startVoice()
        await waitUntil {io.grant != nil}
        center.sceneChanged(.inactive)
        io.grant?.resume();io.grant=nil
        await waitUntil {voice.phase == .paused}
        center.sceneChanged(.active)
        XCTAssertTrue(voice.statusText.contains("权限已允许"))
        XCTAssertEqual(io.listens,0)
        io.delay=false; voice.resumeVoice()
        await waitUntil {io.listens==1}
        let old=try XCTUnwrap(io.input)
        dock.end();dock.open(host.pageID)
        await waitUntil {!dock.pending}
        old(.voiceActivity); old(.final("old",confident:true))
        XCTAssertEqual(voice.phase,.idle);XCTAssertNil(voice.conversationID);XCTAssertEqual(io.listens,1)
        rt.engine.setSendingConsent(true);voice.startVoice()
        await waitUntil {io.listens==2}
        voice.pause();io.delay=true;voice.resumeVoice()
        await waitUntil {io.grant != nil}
        center.sceneChanged(.inactive);center.sceneChanged(.background)
        io.grant?.resume();io.grant=nil
        center.sceneChanged(.active)
        await waitUntil {!dock.pending}
        XCTAssertNil(io.input);XCTAssertEqual(io.listens,2);XCTAssertNil(io.spoke)
        dock.end()
    }
    @MainActor func testDockCollapseAndRetargetPreserveSessionWithoutSendingOldContext() async throws {
        let tmp=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:tmp,withIntermediateDirectories:false)
        defer {try? FileManager.default.removeItem(at:tmp)}
        let c=StudioCourseAssistant(workspace:StudioWorkspace(support:{tmp}))
        try await c.prepareLibrary()
        let cfg=try AI08ConfigStore(persistence:AI08ConfigFile(supportDirectory:tmp),vault:JourneyVault())
        let wire=JourneyWire(),adapter=AI08DeepSeekProvider(store:cfg,transport:wire)
        let rt=AI08CourseRuntime(store:cfg,provider:adapter,repository:c.library),e=rt.engine
        try cfg.setEnabled(true)
        let id=try cfg.save(alias:"scope-fixture",modelID:"local-test-model",newKey:"synthetic-dock-fixture")
        let binding=try XCTUnwrap(cfg.configs.first?.binding)
        try await adapter.testMinimalQuestion(binding:binding){_ in};try cfg.setDefault(id);wire.clear()
        c.installTestRuntime12(rt)
        let d=c.dock,h=StudioCourseHost()
        var pt=StudioCoursePoint(scene:"my-room",mode:.exploration,phase:.exploration,title:"desk")
        var pauses=0
        let ep=StudioDockEndpoint12(host:h,point:{pt},admit:{true},requiresResume:false,pause:{pauses+=1},hint:nil,shownHint:nil,card:nil)
        let io=DockFixtureIO12()
        let voice=CourseVoice12(engine:e,selection:{rt.selection()},available:{rt.availability},io:io,scheduleQuiet:{_,fire in io.quiet=fire;return nil})
        d.installTestVoice12(voice)
        d.mount(ep);d.open(h.pageID,line:"On the desk.")
        let deadline=Date().addingTimeInterval(5)
        while d.pending && Date()<deadline {await Task.yield()}
        XCTAssertNil(d.guidance);XCTAssertTrue(e.hasLivePresentation);XCTAssertEqual(pauses,1)
        e.setSendingConsent(true)
        voice.startVoice()
        let listenDeadline=Date().addingTimeInterval(5)
        while io.input==nil && Date()<listenDeadline {await Task.yield()}
        let first=try XCTUnwrap(io.input);XCTAssertEqual(voice.phase,.listening)
        d.collapse()
        XCTAssertEqual(voice.phase,.listening);XCTAssertTrue(e.hasLivePresentation);XCTAssertEqual(io.grants,1)
        first(.voiceActivity);first(.partial("Give me an example."));try XCTUnwrap(io.quiet)()
        first(.final("Give me an example.",confident:true));await settle(e)
        let speechDeadline=Date().addingTimeInterval(5)
        while io.spoke==nil && Date()<speechDeadline {await Task.yield()}
        try XCTUnwrap(io.spoke)(true)
        let nextListen=Date().addingTimeInterval(5)
        while io.listens<2 && Date()<nextListen {try await Task.sleep(for:.milliseconds(10))}
        XCTAssertEqual(voice.phase,.listening);XCTAssertEqual(d.form,.ball);XCTAssertEqual(io.grants,1)
        let capture=UUID()
        c.capture.set(capture,true);XCTAssertTrue(d.recording);XCTAssertNil(io.input)
        c.capture.set(capture,false)
        let unlocked=Date().addingTimeInterval(5)
        while io.input==nil && Date()<unlocked {await Task.yield()}
        XCTAssertEqual(voice.phase,.listening);XCTAssertEqual(io.grants,1)

        let session=try XCTUnwrap(e.sessionID)
        XCTAssertEqual(wire.turns.count,1);XCTAssertTrue(wire.turns.first?.last?["content"]?.contains("On the desk.") == true)
        d.collapse()
        XCTAssertEqual(d.form,.ball);XCTAssertTrue(e.hasLivePresentation);XCTAssertEqual(e.sessionID,session)
        // Real host remains operable, not hidden under a modal sheet or an awaiting-user blanket.
        XCTAssertFalse(h.awaitingUser);d.expand();d.collapse();XCTAssertEqual(wire.turns.count,1)
        pt = .init(scene:"my-room",mode:.listening,phase:.unanswered,attempt:UUID(),title:"unreleased target")
        d.changed(ep)
        let nextDeadline=Date().addingTimeInterval(5)
        while d.pending && Date()<nextDeadline {await Task.yield()}
        XCTAssertEqual(e.sessionID,session);XCTAssertNil(e.previewReference)
        XCTAssertFalse(e.allowsFreeText);XCTAssertFalse(e.sendingConsent);XCTAssertTrue(e.visibleExchanges.isEmpty)
        XCTAssertEqual(pauses,1);XCTAssertEqual(wire.turns.count,1)
        e.setSendingConsent(true);d.voice?.sendText("What is the answer?")
        XCTAssertEqual(wire.turns.count,1)
        d.end();XCTAssertNil(e.sessionID);XCTAssertEqual(d.voice?.phase,.ended)
    }
    #endif
    @MainActor func testRealCourseConsentMockTransportAndPersistentKnowledgeJourney() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:false)
        defer { try? FileManager.default.removeItem(at:directory) }
        let dbURL=directory.appendingPathComponent("studio.sqlite")
        let course=try P42FormalCourse.load()
        let book=try XCTUnwrap(course.cards.first { $0.objectID == "book" })
        let session:UUID, cardID:UUID
        do {
            let db=try StudioDatabase(fileURL:dbURL)
            let library=AI08KnowledgeRepository(backing:CourseAIKnowledgeBacking(database:db))
            let cfg=try AI08ConfigStore(persistence:AI08ConfigFile(supportDirectory:directory),vault:JourneyVault())
            let wire=JourneyWire(), adapter=AI08DeepSeekProvider(store:cfg,transport:wire)
            let r=AI08CourseRuntime(store:cfg,provider:adapter,repository:library), e=r.engine
            XCTAssertFalse(r.openStandalone()); XCTAssertTrue(wire.turns.isEmpty)
            try cfg.setEnabled(true)
            let id=try cfg.save(alias:"sim-only",modelID:"local-test-model",newKey:"synthetic-noncredential")
            let binding=try XCTUnwrap(cfg.configs.first).binding
            try await adapter.testMinimalQuestion(binding:binding){ _ in }; try cfg.setDefault(id)
            XCTAssertEqual(wire.turns.count,1); wire.clear()
            let host=StudioCourseHost(), p=StudioCoursePoint(scene:"my-room",mode:.exploration,phase:.exploration,session:UUID())
            var stops=0
            let token=try XCTUnwrap(host.begin(at:p,actual:{p},available:{r.availability},requiresResume:true,
                pause:{stops+=1},shownHint:nil))
            let ref=CourseReferenceV1(token:token,courseID:p.course,courseVersion:p.version,sceneID:p.scene,mode:p.mode,
                phase:p.phase,knowledgeID:nil,displayTitle:p.title,visibleText:book.word,helpPolicy:.visibleOnly)
            XCTAssertTrue(r.openCourse(host:host,entry:.selection,token:token,reference:ref,currentToken:{host.currentToken}))
            XCTAssertEqual(stops,1); XCTAssertTrue(host.awaitingUser); XCTAssertTrue(wire.turns.isEmpty)
            e.send(.freeText("Explain this word."),using:binding)
            XCTAssertEqual(e.notice,.confirmConsent); XCTAssertTrue(wire.turns.isEmpty)
            e.setSendingConsent(true); e.setExtractionConsent(true); e.send(.freeText("Explain this word."),using:binding)
            await settle(e)
            XCTAssertEqual(wire.turns.count,1)
            XCTAssertTrue(try XCTUnwrap(wire.turns.first?.last?["content"]).hasSuffix(book.word))
            XCTAssertEqual(e.visibleExchanges.map(\.answer),["Local response"])
            session=try XCTUnwrap(e.sessionID); e.end(); e.end(); await settle(e)
            XCTAssertEqual(e.notice,.saved(1)); XCTAssertEqual(wire.turns.count,2)
            let card=try XCTUnwrap(library.list(query:"Reading").first); cardID=card.id
            XCTAssertEqual(card.source?.courseID,p.course)
            XCTAssertEqual(card.courseExcerpt,book.word); XCTAssertNil(card.source?.knowledgeID)
            XCTAssertEqual(StudioCourseSourceResolver.resolve(card,course:course)?.knowledgeID,book.knowledgeID)
            r.updateReachability(false); try cfg.setEnabled(false)
            try library.edit(id:card.id,expectedRevision:card.revision,
                content:AI08CardContent(title:"My wording",explanation:"Offline edit"),date:Date())
            XCTAssertEqual(wire.turns.count,2)
        }
        let reopened=AI08KnowledgeRepository(backing:CourseAIKnowledgeBacking(database:try StudioDatabase(fileURL:dbURL)))
        let edited=try XCTUnwrap(reopened.list(query:"Offline edit").first)
        XCTAssertEqual(edited.id,cardID); XCTAssertEqual(edited.content.title,"My wording")
        XCTAssertEqual(edited.courseExcerpt,book.word); XCTAssertNil(edited.source?.knowledgeID)
        XCTAssertEqual(StudioCourseSourceResolver.resolve(edited,course:course)?.knowledgeID,book.knowledgeID)
        try reopened.delete(id:cardID,expectedRevision:edited.revision)
        let readOnly=AI08KnowledgeRepository(backing:CourseAIKnowledgeBacking(database:try StudioDatabase(readOnlyFileURL:dbURL)))
        XCTAssertTrue(try readOnly.list().isEmpty)
        XCTAssertEqual(try readOnly.acceptExtraction(sessionID:session,response:Data(#"{"cards":[]}"#.utf8),
            context:.none,createdAt:Date()),.alreadyHandled)
    }
}
