import Foundation
import XCTest
@testable import CourseAssistantKit

@MainActor private extension AI08SessionEngine {
    /// Simulates two explicit learner choices; production has no auto-consent helper.
    func sendForFixture(_ question: CourseQuestionV1, using binding: AI08ProviderBinding, consent: Bool) {
        setSendingConsent(consent); setExtractionConsent(consent)
        send(question, using: binding)
    }
}

@MainActor private final class ManualProvider: AI08TextProvider {
    final class Call {
        let binding: AI08ProviderBinding
        let messages: [AI08ProviderMessage]
        let text: @MainActor (String) -> Void
        private var resume: CheckedContinuation<Void, Error>?
        init(_ b: AI08ProviderBinding, _ m: [AI08ProviderMessage],
             _ text: @escaping @MainActor (String) -> Void, _ resume: CheckedContinuation<Void, Error>) {
            self.binding = b; self.messages = m; self.text = text; self.resume = resume
        }
        func finish() { resume?.resume(); resume = nil }
        func fail(_ error: Error) { resume?.resume(throwing: error); resume = nil }
    }
    private(set) var calls: [Call] = []
    func stream(binding: AI08ProviderBinding, messages: [AI08ProviderMessage],
                onText: @escaping @MainActor (String) -> Void) async throws {
        // This fixture intentionally fails to cooperate with cancellation; exercise generation checks.
        try await withCheckedThrowingContinuation { continuation in
            calls.append(Call(binding, messages, onText, continuation))
        }
    }
    func waitFor(_ index: Int, file: StaticString = #filePath, line: UInt = #line) async throws -> Call {
        for _ in 0..<300 where calls.count <= index { await Task.yield() }
        return try XCTUnwrap(calls.indices.contains(index) ? calls[index] : nil, file: file, line: line)
    }
}
@MainActor private final class TraceSink: AI08ExtractionSink {
    var canPersistExtraction = true
    var responses: [UUID: Data] = [:]
    func acceptExtraction(sessionID: UUID, response: Data, context: AI08KnowledgeContext,
                          createdAt: Date) throws -> AI08SaveOutcome {
        guard responses[sessionID] == nil else { return .alreadyHandled }
        let cards = try AI08ExtractionValidator.cards(from: response)
        responses[sessionID] = response
        return cards.isEmpty ? .noNewCards : .saved(cards.count)
    }
}
@MainActor private final class SessionFixture {
    final class Now { var seconds: TimeInterval = 100 }
    let host: AI08HostFixture
    let provider = ManualProvider()
    let sink = TraceSink()
    let selected: AI08ProviderBinding
    let now = Now()
    let engine: AI08SessionEngine
    init(_ mode: AI08HostFixture.Exercise = .explore) {
        let host = AI08HostFixture(mode)
        let binding = AI08ProviderBinding(configID: UUID(), providerID: "fixture", modelID: "fixture",
                                          credentialRef: UUID(), revision: 1)
        self.host = host; selected = binding
        host.enabled = true; host.hasConfiguration = true
        engine = AI08SessionEngine(provider: provider, availability: { host.availability },
                                   valid: { $0 == binding && host.enabled }, sink: sink,
                                   clock: { [now] in now.seconds })
    }
    func open() -> Bool {
        engine.openCourse(host, from: .floating, token: host.token, reference: host.reference,
                          currentToken: { [host] in host.token })
    }
    func finish(_ call: ManualProvider.Call, text: String) async {
        call.text(text); call.finish()
        for _ in 0..<300 where engine.isReceiving || engine.isEnding { await Task.yield() }
    }
}

@MainActor final class AI08SessionTests: XCTestCase {
    func testRoomRebindingPreservesIdleDeadlineAndOpenHistoryOnly() async throws {
        for followUp in [false, true] {
            let f = SessionFixture(), e = f.engine, host = f.host
            func bind() -> Bool {
                let ref = CourseReferenceV1(token: host.token, courseID: "my-room-listening", courseVersion: "3",
                    sceneID: "my-room", mode: .exploration, phase: .exploration, displayTitle: "My Room",
                    visibleText: nil, helpPolicy: .visibleOnly)
                return e.openCourse(host, from: .floating, token: host.token, reference: ref, currentToken: { host.token })
            }
            XCTAssertTrue(bind())
            e.setSendingConsent(true)
            e.send(.freeText("Why on?"), using: f.selected)
            let first = try await f.provider.waitFor(0)
            await f.finish(first, text: "A surface.")
            f.now.seconds += 1799
            e.pageChanged()
            host.move(to: .explore)
            XCTAssertTrue(bind())
            XCTAssertEqual(e.visibleExchanges.map { $0.answer }, ["A surface."])
            if followUp {
                e.send(.freeText("Another example?"), using: f.selected)
                let second = try await f.provider.waitFor(1)
                XCTAssertEqual(second.messages.map { $0.content }, ["Why on?", "A surface.", "Another example?"])
                await f.finish(second, text: "On the table.")
                e.pageChanged()
                host.move(to: .listen)
                XCTAssertTrue(f.open())
                XCTAssertTrue(e.visibleExchanges.isEmpty)
                e.send(.studyStrategy, using: f.selected)
                let closed = try await f.provider.waitFor(2)
                XCTAssertEqual(closed.messages.map { $0.content }, [CourseOutboundPolicyV1.strategyQuestion])
                await f.finish(closed, text: "Take a break.")
            }
            f.now.seconds += 1
            XCTAssertEqual(e.checkExpiry(), !followUp)
        }
    }

    func testIdleExpiryDropsAuthorizedExtractionWhenPersistingBecomesUnavailable() async throws {
        let f=SessionFixture(), e=f.engine
        XCTAssertTrue(f.open());e.sendForFixture(.freeText("ordinary"),using:f.selected,consent:true)
        let ask=try await f.provider.waitFor(0);await f.finish(ask,text:"ordinary")
        f.sink.canPersistExtraction=false;f.now.seconds += 1800
        XCTAssertTrue(e.checkExpiry());await Task.yield()
        XCTAssertFalse(e.isEnding);XCTAssertNil(e.sessionID);XCTAssertEqual(e.notice,.notSaved)
        XCTAssertEqual(f.provider.calls.count,1);XCTAssertTrue(f.sink.responses.isEmpty)
    }
    func testNoWorkOnOpenCollapseAndRecordingWinsRace() async throws {
        for phase in [AI08HostFixture.Capture.preparing, .recording, .finishing] {
            let f = SessionFixture(.s07)
            f.host.setCapture(phase)
            XCTAssertFalse(f.open()); XCTAssertEqual(f.host.capture, phase)
            XCTAssertEqual(f.engine.notice, .recordingBusy); XCTAssertNil(f.host.receipt)
            f.host.setCapture(.idle); XCTAssertNil(f.host.receipt)
            XCTAssertEqual(f.provider.calls.count, 0)
        }
        let f = SessionFixture(.s08), before = f.host.token
        let generation = try XCTUnwrap(f.host.startExample())
        XCTAssertTrue(f.open()); let first = f.host.receipt
        XCTAssertTrue(f.open()); XCTAssertEqual(first, f.host.receipt)
        f.engine.collapse(); f.engine.collapse()
        f.host.completePlayback(generation: generation)
        XCTAssertTrue(f.host.awaitingUser); XCTAssertFalse(f.host.playing)
        XCTAssertEqual(f.host.token, before); XCTAssertEqual(f.host.capture, .idle)
        XCTAssertTrue(f.host.helpEvents.isEmpty); XCTAssertTrue(f.provider.calls.isEmpty)
    }

    func testRemoveCitationReopenAndRestrictedHistoryIsNotSent() async throws {
        let f = SessionFixture(.explore)
        XCTAssertTrue(f.open()); XCTAssertEqual(f.engine.previewReference, "On the desk.")
        f.engine.sendForFixture(.freeText("why on?"), using: f.selected, consent: true)
        let a = try await f.provider.waitFor(0)
        XCTAssertEqual(a.messages.first?.content, "why on?\n\n已选择的可见引用：\nOn the desk.")
        await f.finish(a, text:"private-to-this-turn")
        XCTAssertEqual(f.engine.visibleExchanges.count, 1)
        f.engine.removeReference(); f.engine.collapse(); XCTAssertTrue(f.open())
        XCTAssertNil(f.engine.previewReference)
        f.engine.sendForFixture(.freeText("another example?"), using:f.selected, consent:true)
        let b = try await f.provider.waitFor(1)
        XCTAssertEqual(b.messages.last?.content, "another example?")
        XCTAssertEqual(b.messages,[.init(role:.user,content:"another example?")],
                       "visibility in this local conversation is not permission to retransmit a removed citation or a derived answer")
        XCTAssertEqual(f.engine.visibleExchanges.map(\.answer),["private-to-this-turn"])
        await f.finish(b,text:"example")
        f.engine.pageChanged(); f.host.move(to:.s08); XCTAssertTrue(f.open())
        XCTAssertNil(f.engine.previewReference); XCTAssertTrue(f.engine.visibleExchanges.isEmpty)
        f.engine.removeReference()
        f.engine.sendForFixture(.freeText("tell me the answer"), using:f.selected, consent:true)
        XCTAssertEqual(f.engine.notice,.needsHostHelp); XCTAssertEqual(f.provider.calls.count,2)
        f.engine.sendForFixture(.studyStrategy, using:f.selected, consent:true)
        let c = try await f.provider.waitFor(2)
        XCTAssertEqual(c.messages,[.init(role:.user,content:CourseOutboundPolicyV1.strategyQuestion)])
        await f.finish(c,text:"Try a short phrase.")
        XCTAssertEqual(f.engine.visibleExchanges.map(\.answer), ["Try a short phrase."])
    }

    func testStopLateChunksTimeoutQuotaAndNoAutomaticRetry() async throws {
        let f = SessionFixture(); XCTAssertTrue(f.open())
        f.engine.sendForFixture(.freeText("test"),using:f.selected,consent:false); XCTAssertTrue(f.provider.calls.isEmpty)
        f.engine.sendForFixture(.freeText("test"),using:f.selected,consent:true)
        let stopped = try await f.provider.waitFor(0); stopped.text("first ")
        XCTAssertEqual(f.engine.partial,"first ")
        f.engine.stop(); f.engine.sendForFixture(.freeText("second"),using:f.selected,consent:true)
        let next = try await f.provider.waitFor(1); stopped.text("LATE"); stopped.finish()
        XCTAssertTrue(f.engine.partial.isEmpty)
        next.fail(AI08ProviderError.timeout)
        for _ in 0..<300 where f.engine.isReceiving { await Task.yield() }
        XCTAssertEqual(f.engine.notice,.providerFailure(.timeout))
        XCTAssertTrue(f.engine.visibleExchanges.isEmpty); XCTAssertEqual(f.provider.calls.count,2)
        f.engine.sendForFixture(.freeText("again"),using:f.selected,consent:true)
        let last = try await f.provider.waitFor(2); last.fail(AI08ProviderError.rateLimit)
        for _ in 0..<300 where f.engine.isReceiving { await Task.yield() }
        XCTAssertEqual(f.engine.notice,.providerFailure(.rateLimit)); XCTAssertEqual(f.provider.calls.count,3)
        f.engine.end(); XCTAssertTrue(f.sink.responses.isEmpty)
    }

    func testOfflinePracticeHoldsOnlyItsOwnIdleTimerAndNeverExtractsOnEntry() async throws {
        let f=SessionFixture(),owner=UUID()
        XCTAssertTrue(f.open());f.engine.sendForFixture(.freeText("ok"),using:f.selected,consent:true)
        let reply=try await f.provider.waitFor(0);await f.finish(reply,text:"done")
        let sid=try XCTUnwrap(f.engine.sessionID);f.now.seconds+=60
        XCTAssertTrue(f.engine.enterOfflinePractice(owner));XCTAssertFalse(f.engine.enterOfflinePractice(UUID()))
        f.now.seconds+=3600;f.engine.background();f.engine.foreground()
        XCTAssertFalse(f.engine.checkExpiry());f.engine.end();XCTAssertFalse(f.open())
        f.engine.leaveOfflinePractice(UUID());XCTAssertFalse(f.open())
        XCTAssertEqual(f.engine.sessionID,sid);XCTAssertEqual(f.provider.calls.count,1);XCTAssertTrue(f.sink.responses.isEmpty)
        f.engine.leaveOfflinePractice(owner)
        XCTAssertFalse(f.engine.checkExpiry());XCTAssertEqual(f.engine.sessionID,sid)
        XCTAssertTrue(f.open());XCTAssertEqual(f.provider.calls.count,1)
    }

    func testTimeoutAtThirtyMinutesExtractsOnceSameBindingCompletedTurnsOnly() async throws {
        let f = SessionFixture(); XCTAssertTrue(f.open())
        f.engine.sendForFixture(.freeText("done"),using:f.selected,consent:true)
        let answered = try await f.provider.waitFor(0); await f.finish(answered,text:"complete")
        f.engine.sendForFixture(.freeText("not-finished"),using:f.selected,consent:true)
        let partial = try await f.provider.waitFor(1); partial.text("interim"); f.engine.background()
        f.now.seconds += 1799; f.engine.foreground(); XCTAssertFalse(f.engine.checkExpiry()); XCTAssertNotNil(f.engine.sessionID)
        f.engine.collapse(); f.now.seconds += 1; XCTAssertTrue(f.engine.checkExpiry())
        f.engine.end(); f.engine.end(); let extract = try await f.provider.waitFor(2)
        XCTAssertEqual(extract.binding,f.selected); XCTAssertEqual(extract.messages.first?.role,.system)
        XCTAssertFalse(extract.messages.contains { $0.content.contains("not-finished") || $0.content.contains("interim") })
        partial.text("late"); partial.finish()
        await f.finish(extract,text:"{\"cards\":[]}")
        XCTAssertEqual(f.engine.notice,.noNewCards); XCTAssertEqual(f.sink.responses.count,1)
        XCTAssertEqual(f.provider.calls.count,3); XCTAssertFalse(f.engine.hasUnsavedContent)
    }

    func testDisableOrOfflineDuringExtractionNeverWritesAndDoesNotResume() async throws {
        for disable in [false,true] {
            let f = SessionFixture(); XCTAssertTrue(f.open())
            f.engine.sendForFixture(.freeText("a"),using:f.selected,consent:true)
            let done = try await f.provider.waitFor(0); await f.finish(done,text:"b")
            f.engine.end(); let extraction = try await f.provider.waitFor(1)
            if disable { f.host.enabled = false; f.engine.configurationInvalidated() }
            else { f.host.online = false; f.engine.connectionLost() }
            extraction.text("{\"cards\":[]}"); extraction.finish()
            f.engine.foreground()
            XCTAssertTrue(f.sink.responses.isEmpty); XCTAssertTrue(f.engine.visibleExchanges.isEmpty)
            XCTAssertEqual(f.provider.calls.count,2); XCTAssertFalse(f.engine.hasUnsavedContent)
        }
    }
    func testOldPageCannotIssueHelpOrResumeAfterInterruption() throws {
        let f = SessionFixture(.s07); XCTAssertTrue(f.open())
        let lease = try XCTUnwrap(f.host.receipt), id = UUID()
        XCTAssertEqual(f.engine.authorizeHostHelp(eventID:id),.authorized)
        XCTAssertEqual(f.engine.requestHostHelp(eventID:id),.cancelled); XCTAssertTrue(f.host.helpEvents.isEmpty)
        var shown = 0
        f.host.presentExistingHelp = { _ in shown += 1; return true }
        XCTAssertEqual(f.engine.authorizeHostHelp(eventID:id),.authorized)
        XCTAssertEqual(f.engine.requestHostHelp(eventID:id),.shown)
        XCTAssertEqual(f.engine.requestHostHelp(eventID:id),.shown)
        XCTAssertEqual(shown,1); XCTAssertEqual(f.host.helpEvents,[id])
        f.host.setInterruption(true); f.engine.pageChanged()
        XCTAssertTrue(f.host.interrupted); XCTAssertFalse(f.host.playing)
        f.host.move(to:.s06); XCTAssertEqual(f.host.dismissAssistant(lease),.ignored)
        XCTAssertEqual(f.host.requestCourseHelp(.showHint,receipt:lease,eventID:UUID()),.stale)
        XCTAssertFalse(f.host.playing); XCTAssertEqual(f.host.routeCount,0)
        XCTAssertEqual(f.host.capture,.idle)
    }

    func testSwitchAndStaleRevisionCannotLeakOrAppend() async throws {
        let f = SessionFixture()
        XCTAssertTrue(f.open())
        f.engine.sendForFixture(.freeText("first"),using:f.selected,consent:true)
        let first = try await f.provider.waitFor(0)
        f.host.move(to:.s08) // deliberately omit notification to exercise the token barrier
        first.text("stale"); first.finish()
        for _ in 0..<300 where f.engine.isReceiving { await Task.yield() }
        XCTAssertEqual(f.engine.partial,""); XCTAssertTrue(f.engine.visibleExchanges.isEmpty)
        f.engine.pageChanged(); f.host.move(to:.explore); XCTAssertTrue(f.open())
        let other = AI08ProviderBinding(configID: UUID(),providerID:"elsewhere",modelID:"other",
                                        credentialRef:UUID(),revision:2)
        f.engine.sendForFixture(.freeText("no"),using:other,consent:true)
        XCTAssertEqual(f.provider.calls.count,1); XCTAssertEqual(f.engine.binding,f.selected)
        f.engine.configurationInvalidated()
        XCTAssertFalse(f.engine.hasUnsavedContent); XCTAssertTrue(f.sink.responses.isEmpty)
    }

    func testOverlayCollisionAndFallbackOnIPhone12AndCompactWidths() throws {
        for width in [CGFloat(320), 390, 430] {
            let b = CGRect(x:0,y:0,width:width,height:740)
            let forbidden = [CGRect(x:0,y:0,width:width,height:60),
                             CGRect(x:0,y:620,width:width,height:120),
                             CGRect(x:width-90,y:450,width:90,height:170)]
            let p = try XCTUnwrap(AI08OverlayGeometry.origin(in:b,avoiding:forbidden))
            let hit = CGRect(origin:p,size:CGSize(width:52,height:52))
            XCTAssertTrue(b.contains(hit)); XCTAssertFalse(forbidden.contains { hit.intersects($0) })
            XCTAssertNil(AI08OverlayGeometry.origin(in:b,avoiding:[b]))
        }
    }

    func testRevokedExtractionConsentSurvivesReopenManualAndExpiryWithoutCall() async throws {
        for expires in [true,false] {
            let f = SessionFixture(); XCTAssertTrue(f.open())
            f.engine.sendForFixture(.freeText("a"),using:f.selected,consent:true)
            let call = try await f.provider.waitFor(0); await f.finish(call,text:"b")
            f.engine.collapse(); XCTAssertTrue(f.open())
            XCTAssertTrue(f.engine.sendingConsent); XCTAssertTrue(f.engine.extractionConsent)
            f.engine.setExtractionConsent(false); f.engine.collapse(); XCTAssertTrue(f.open())
            XCTAssertFalse(f.engine.extractionConsent); XCTAssertTrue(f.engine.sendingConsent)
            if expires { f.now.seconds += 1800; XCTAssertTrue(f.engine.checkExpiry()) } else { f.engine.end() }
            XCTAssertEqual(f.engine.notice,.notSaved); XCTAssertEqual(f.provider.calls.count,1)
            XCTAssertTrue(f.sink.responses.isEmpty)
        }
    }

    func testRevokingAnActiveExtractionIgnoresUncooperativeProvider() async throws {
        let f = SessionFixture(); XCTAssertTrue(f.open())
        f.engine.sendForFixture(.freeText("a"),using:f.selected,consent:true)
        let reply = try await f.provider.waitFor(0); await f.finish(reply,text:"b"); f.engine.end()
        let extraction = try await f.provider.waitFor(1)
        XCTAssertTrue(f.engine.isEnding); XCTAssertTrue(f.engine.extractionConsent)
        f.engine.setExtractionConsent(false)
        extraction.text("{\"cards\":[{\"title\":\"one\",\"explanation\":\"two\"}]}"); extraction.finish()
        for _ in 0..<10 { await Task.yield() }
        f.engine.end(); XCTAssertEqual(f.engine.notice,.notSaved)
        XCTAssertTrue(f.sink.responses.isEmpty); XCTAssertEqual(f.provider.calls.count,2)
    }

    func testRevokedLeaseRequiresExplicitReopenEvenWithoutPageChangeCallback() async throws {
        for reason in 0..<3 {
            let f = SessionFixture()
            XCTAssertTrue(f.open()); let initial = f.host.token, lease = try XCTUnwrap(f.host.receipt)
            f.engine.sendForFixture(.freeText("completed"),using:f.selected,consent:true)
            let first = try await f.provider.waitFor(0); await f.finish(first,text:"prior answer")
            f.engine.send(.freeText("active"),using:f.selected)
            let second = try await f.provider.waitFor(1); second.text("old partial")
            XCTAssertEqual(f.engine.partial,"old partial")
            switch reason {
            case 0: f.host.setCapture(.recording); f.host.setCapture(.idle)
            case 1: f.host.setBackground(true); f.host.setBackground(false)
            default: f.host.setInterruption(true); f.host.setInterruption(false)
            }
            XCTAssertEqual(initial.attemptID,f.host.token.attemptID)
            XCTAssertNotEqual(initial.presentation,f.host.token.presentation)
            XCTAssertFalse(f.host.ownsAssistantPause(lease)); XCTAssertFalse(f.engine.hasLivePresentation)
            XCTAssertNil(f.engine.pendingQuestion); XCTAssertTrue(f.engine.partial.isEmpty)
            XCTAssertNil(f.engine.previewReference); XCTAssertTrue(f.engine.visibleExchanges.isEmpty)
            second.text("late"); second.finish()
            for _ in 0..<10 { await Task.yield() }
            f.engine.send(.freeText("must not send"),using:f.selected)
            XCTAssertEqual(f.provider.calls.count,2); XCTAssertNil(f.host.receipt)
            XCTAssertTrue(f.open()); XCTAssertNotEqual(f.host.receipt,lease)
            XCTAssertTrue(f.engine.visibleExchanges.isEmpty); XCTAssertFalse(f.host.playing)
            f.engine.send(.freeText("new explicit send"),using:f.selected)
            let fresh = try await f.provider.waitFor(2)
            XCTAssertFalse(fresh.messages.contains { $0.content.contains("prior answer") || $0.content.contains("old partial") })
            await f.finish(fresh,text:"fresh")
        }
    }

    func testDeniedCancelledAndStaleHelpNeverBecomeRenderableOrRecorded() throws {
        let f = SessionFixture(.s07); XCTAssertTrue(f.open())
        let id = UUID()
        f.host.presentExistingHelp = { _ in XCTFail("no unauthorized view should confirm"); return false }
        for refusal in [CourseHelpAuthorizationV1.denied,.cancelled,.stale] {
            f.host.decideHelp = { _ in refusal }
            XCTAssertEqual(f.engine.authorizeHostHelp(eventID:id),refusal)
            XCTAssertFalse(f.engine.mayRenderHostHelp(eventID:id))
            XCTAssertNotEqual(f.engine.requestHostHelp(eventID:id),.shown)
            XCTAssertTrue(f.host.helpEvents.isEmpty)
        }
        f.host.decideHelp = { _ in .authorized }
        XCTAssertEqual(f.engine.authorizeHostHelp(eventID:id),.authorized)
        XCTAssertTrue(f.engine.mayRenderHostHelp(eventID:id)); XCTAssertTrue(f.host.helpEvents.isEmpty)
        let sameQuestion = f.host.token.attemptID
        f.host.cancelAuthorizedHelp(eventID:id)
        XCTAssertEqual(f.host.token.attemptID,sameQuestion); XCTAssertFalse(f.engine.mayRenderHostHelp(eventID:id))
        XCTAssertEqual(f.engine.requestHostHelp(eventID:id),.stale); XCTAssertTrue(f.host.helpByAttempt.isEmpty)
        XCTAssertTrue(f.open()); XCTAssertEqual(f.engine.authorizeHostHelp(eventID:id),.authorized)
        f.host.move(to:.s08)
        XCTAssertFalse(f.engine.mayRenderHostHelp(eventID:id)); XCTAssertEqual(f.engine.requestHostHelp(eventID:id),.stale)
        XCTAssertTrue(f.host.helpByAttempt.isEmpty)
    }

    func testEditedCardPreviewRequiresExplicitSendAndDoesNotMoveOriginalCourse() async throws {
        let f = SessionFixture(.explore), before = f.host.token
        let repository = AI08KnowledgeRepository(backing: AI08MemoryKnowledgeBacking())
        let bridge = AI08HostLibraryBridge(room:f.host,repository:repository)
        let source = KnowledgeSourceV1(courseID:"fixture-room",courseVersion:"1",sceneID:"explore")
        let json = Data("{\"cards\":[{\"title\":\"old\",\"explanation\":\"old visible\"}]}".utf8)
        _ = try repository.acceptExtraction(sessionID: UUID(), response: json,
            context: AI08KnowledgeContext(source:source,visibleExcerpt:"old source excerpt"),createdAt:Date())
        let old = try XCTUnwrap(repository.list().first)
        try repository.edit(id:old.id,expectedRevision:old.revision,
            content:AI08CardContent(title:"new",explanation:"my visible edit"),date:Date())
        let current = try XCTUnwrap(repository.list().first)
        XCTAssertFalse(bridge.preview(old,in:f.engine))
        f.host.enabled = false; XCTAssertFalse(bridge.preview(current,in:f.engine))
        XCTAssertEqual(try repository.list().count,1); XCTAssertTrue(bridge.canOpen(source))
        let ticket = try XCTUnwrap(bridge.resolve(source))
        XCTAssertEqual(bridge.sourcePresentation(ticket)?.1,"On the desk.")
        XCTAssertEqual(ticket.destination,source)
        XCTAssertFalse(bridge.canOpen(KnowledgeSourceV1(courseID:source.courseID,courseVersion:"99",sceneID:"explore")))
        f.host.enabled = true; XCTAssertTrue(bridge.preview(current,in:f.engine))
        XCTAssertEqual(f.engine.previewReference,"my visible edit"); XCTAssertTrue(f.provider.calls.isEmpty)
        XCTAssertEqual(f.host.token,before); f.engine.setSendingConsent(true)
        f.engine.send(.freeText("please explain"),using:f.selected)
        let call = try await f.provider.waitFor(0)
        XCTAssertEqual(call.messages.map(\.content),["please explain\n\n已选择的可见引用：\nmy visible edit"])
        await f.finish(call,text:"synthetic answer"); f.engine.collapse()
        XCTAssertEqual(f.host.token,before); XCTAssertFalse(f.host.playing); XCTAssertEqual(f.host.capture,.idle)
        f.host.move(to:.s08); XCTAssertFalse(bridge.preview(current,in:f.engine))
        XCTAssertEqual(f.provider.calls.count,1)
    }

    func testDuplicateEndRetainsSavedCountAfterSuccessfulExtraction() async throws {
        let f = SessionFixture(); XCTAssertTrue(f.open())
        f.engine.sendForFixture(.freeText("a"),using:f.selected,consent:true)
        let reply = try await f.provider.waitFor(0); await f.finish(reply,text:"b")
        f.engine.end(); let extract = try await f.provider.waitFor(1)
        await f.finish(extract,text:"{\"cards\":[{\"title\":\"one\",\"explanation\":\"two\"}]}")
        XCTAssertEqual(f.engine.notice,.saved(1)); XCTAssertEqual(f.sink.responses.count,1)
        f.engine.end(); f.engine.end(); XCTAssertFalse(f.engine.checkExpiry())
        XCTAssertEqual(f.engine.notice,.saved(1)); XCTAssertEqual(f.sink.responses.count,1)
        XCTAssertEqual(f.provider.calls.count,2)
    }


    func testSourcePreviewCannotSurviveTurnChangeOrInterruptedPresentation() throws {
        let f = SessionFixture(.explore), repo = AI08KnowledgeRepository(backing: AI08MemoryKnowledgeBacking())
        let bridge = AI08HostLibraryBridge(room:f.host,repository:repo)
        let source = KnowledgeSourceV1(courseID:"fixture-room",courseVersion:"1",sceneID:"explore")
        let ticket = try XCTUnwrap(bridge.resolve(source))
        XCTAssertEqual(bridge.sourcePresentation(ticket)?.1,"On the desk.")
        f.host.move(to:.s07) // intentionally leave old preview "open"; no UI clear callback in this test
        XCTAssertNil(bridge.sourcePresentation(ticket)); XCTAssertFalse(bridge.canOpen(source))
        XCTAssertNil(bridge.resolve(source)); XCTAssertTrue(f.host.helpEvents.isEmpty)
        XCTAssertFalse(f.host.playing); XCTAssertEqual(f.host.capture,.idle)
        f.host.move(to:.explore)
        XCTAssertNil(bridge.sourcePresentation(ticket))
        for reason in 0..<3 {
            let new = try XCTUnwrap(bridge.resolve(source))
            switch reason {
            case 0: f.host.setCapture(.recording); f.host.setCapture(.idle)
            case 1: f.host.setBackground(true); f.host.setBackground(false)
            default: f.host.setInterruption(true); f.host.setInterruption(false)
            }
            XCTAssertNil(bridge.sourcePresentation(new)); XCTAssertTrue(f.host.helpEvents.isEmpty)
            XCTAssertFalse(f.host.playing)
        }
    }

    func testRemovedReferenceSurvivesNewPresentationButNewQuestionHasOwnSelection() async throws {
        let f = SessionFixture(.explore)
        XCTAssertTrue(f.open()); let before = f.host.token
        XCTAssertEqual(f.engine.previewReference,"On the desk.")
        f.engine.removeReference(); f.engine.collapse()
        f.host.setInterruption(true); f.host.setInterruption(false)
        XCTAssertNotEqual(before.presentation,f.host.token.presentation)
        XCTAssertEqual(before.pageID,f.host.token.pageID); XCTAssertEqual(before.attemptID,f.host.token.attemptID)
        XCTAssertTrue(f.open()); XCTAssertNil(f.engine.previewReference)
        f.engine.setSendingConsent(true); f.engine.send(.freeText("why?"),using:f.selected)
        let first = try await f.provider.waitFor(0)
        XCTAssertEqual(first.messages,[.init(role:.user,content:"why?")])
        await f.finish(first,text:"ok")
        f.engine.collapse(); f.host.setBackground(true); f.host.setBackground(false)
        XCTAssertTrue(f.open()); XCTAssertNil(f.engine.previewReference)
        f.engine.send(.freeText("again?"),using:f.selected)
        let second = try await f.provider.waitFor(1)
        XCTAssertEqual(second.messages,[.init(role:.user,content:"again?")])
        await f.finish(second,text:"ok")
        f.engine.pageChanged(); f.host.move(to:.s06); XCTAssertTrue(f.open())
        XCTAssertNotEqual(before.attemptID,f.host.token.attemptID); XCTAssertEqual(f.engine.previewReference,"A cup.")
        XCTAssertEqual(f.provider.calls.count,2) // previewing this new item alone never sends it
    }

    func testWithdrawAtExactExpiryRunsNoExtractionOfWithdrawnText() async throws {
        let f = SessionFixture(); XCTAssertTrue(f.open())
        f.engine.sendForFixture(.freeText("ask about this reference"), using:f.selected, consent:true)
        let first = try await f.provider.waitFor(0); await f.finish(first, text:"answer with citation")
        f.now.seconds += 1800; f.engine.removeReference()
        for _ in 0..<40 { await Task.yield() }
        XCTAssertEqual(f.provider.calls.count,1); XCTAssertFalse(f.engine.isEnding)
        XCTAssertNil(f.engine.sessionID); XCTAssertEqual(f.engine.notice,.noNewCards); XCTAssertTrue(f.sink.responses.isEmpty)
    }
}
