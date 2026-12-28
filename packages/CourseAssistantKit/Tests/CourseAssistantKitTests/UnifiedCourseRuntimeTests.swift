import Foundation
import XCTest
@testable import CourseAssistantKit

// Only this test target has a synthetic store, vault and HTTP transport. The device
// initializer has no mock provider, memory fallback, or fixture course selection.
@MainActor private final class CourseBackingFixture: AI08KnowledgeBacking {
    let storageScope = AI08KnowledgeStorageScope.personalDatabase
    var state = AI08KnowledgeState()
    var canPersistExtraction = true
    var failWrite = false
    var conflictingSession: UUID?
    func read() throws -> AI08KnowledgeState { state }
    func mutate(_ change: (inout AI08KnowledgeState) throws -> Void) throws {
        if let conflictingSession { state.handled.insert(conflictingSession); throw AI08KnowledgeError.staleEdit }
        var copy = state; try change(&copy)
        if failWrite { throw AI08KnowledgeError.unavailable }
        state = copy
    }
}
@MainActor private final class CourseRuntimeFixture {
    let vault = AI11VaultFixture(), disk = AI11DiskFixture(), wire = AI11WireFixture()
    let store: AI08ConfigStore, provider: AI08DeepSeekProvider, runtime: AI08CourseRuntime
    let backend = CourseBackingFixture()
    final class Capture { var busy = false }; let capture = Capture()
    init(unavailable: Bool = false) throws {
        let config = try AI08ConfigStore(persistence:disk, vault:vault)
        let adapter = AI08DeepSeekProvider(store:config, transport:wire)
        let repo = unavailable ? AI08KnowledgeRepository(backing:AI08UnavailableKnowledgeBacking()) : AI08KnowledgeRepository(backing:backend)
        store = config; provider = adapter
        runtime = AI08CourseRuntime(store:config,provider:adapter,repository:repo,captureBusy:{ [capture] in capture.busy })
    }
    func verified() async throws -> AI08ProviderBinding {
        try store.setEnabled(true)
        let id = try store.save(alias:"fixture",modelID:"test-model",newKey:"test-credential-unusable")
        let binding = try XCTUnwrap(store.configs.first).binding
        try await provider.testMinimalQuestion(binding:binding) { _ in }; try store.setDefault(id)
        wire.sent.removeAll(); return binding
    }
    func settle() async {
        for _ in 0..<2000 where runtime.engine.isEnding || runtime.engine.isReceiving { await Task.yield() }
        XCTAssertFalse(runtime.engine.isEnding); XCTAssertFalse(runtime.engine.isReceiving)
    }
}

@MainActor final class UnifiedCourseRuntimeTests: XCTestCase {
    func testRoomPlanFenceIsolationRevocationAndOffline() async throws {
        let f = try CourseRuntimeFixture(), b = try await f.verified(), runtime = f.runtime, owner = UUID()
        var consent = true
        func request() async throws -> String {
            try await runtime.roomPlan(binding: b, instruction: "Classify room intent.", utterance: "And my cup?",
                                       allowed: { consent })
        }
        do { _ = try await request(); XCTFail() } catch { XCTAssertEqual(error as? AI08ProviderError, .cancelled) }
        XCTAssertTrue(runtime.engine.enterOfflinePractice(owner))
        consent = false
        do { _ = try await request(); XCTFail() } catch { XCTAssertEqual(error as? AI08ProviderError, .cancelled) }
        XCTAssertTrue(f.wire.sent.isEmpty)
        consent = true
        _ = try await request()
        XCTAssertEqual(f.wire.sent.first?.messages, [
            ["role": "system", "content": "Classify room intent."],
            ["role": "user", "content": "And my cup?"]
        ])
        XCTAssertNil(runtime.engine.sessionID)
        f.wire.pauseNext = true
        let task = Task { @MainActor in try await request() }
        for _ in 0..<2000 where f.wire.resume == nil { await Task.yield() }
        let resume = try XCTUnwrap(f.wire.resume)
        consent = false
        resume()
        do { _ = try await task.value; XCTFail() } catch { XCTAssertEqual(error as? AI08ProviderError, .cancelled) }
        consent = true
        f.wire.timeoutNext = true
        do { _ = try await request(); XCTFail() } catch { XCTAssertEqual(error as? AI08ProviderError, .timeout) }
        runtime.updateReachability(false)
        do { _ = try await request(); XCTFail() } catch { XCTAssertEqual(error as? AI08ProviderError, .offline) }
        runtime.updateReachability(true)
        XCTAssertEqual(f.wire.sent.count, 3)
        XCTAssertTrue(f.backend.state.cards.isEmpty)
    }

    private func reference(_ h: AI08HostFixture, _ card: AI08KnowledgeCard) -> CourseReferenceV1 {
        .init(token:h.token,courseID:"fixture-personal",courseVersion:"1",sceneID:"one",mode:.knowledge,
              phase:.knowledgeCard,knowledgeID:card.id.uuidString,displayTitle:card.content.title,
              visibleText:card.content.explanation,helpPolicy:.visibleOnly)
    }
    func testKnownUnwritablePersonalSlotDisablesExtractionButOrdinaryChatWorks() async throws {
        let f=try CourseRuntimeFixture(), b=try await f.verified(), r=f.runtime, e=r.engine
        f.backend.canPersistExtraction=false
        XCTAssertEqual(r.repository.storageScope,.personalDatabase); XCTAssertTrue(r.openStandalone())
        e.setSendingConsent(true); e.setExtractionConsent(true)
        XCTAssertFalse(e.canRequestExtraction); XCTAssertFalse(e.extractionConsent)
        e.send(.freeText("ordinary question"),using:b); await f.settle()
        e.end(); await f.settle()
        XCTAssertEqual(f.wire.sent.count,1); XCTAssertEqual(e.notice,.notSaved)
        XCTAssertTrue(f.backend.state.handled.isEmpty); XCTAssertTrue(f.backend.state.cards.isEmpty)
    }
    func testReadinessLostAfterEndBeforeDispatchCostsNoAdditionalRequest() async throws {
        let f=try CourseRuntimeFixture(), b=try await f.verified(), r=f.runtime, e=r.engine
        XCTAssertTrue(r.openStandalone());e.setSendingConsent(true);e.setExtractionConsent(true)
        e.send(.freeText("ordinary"),using:b);await f.settle()
        e.end();XCTAssertTrue(e.isEnding)
        // Deliberately do NOT notify the engine. It must check before dispatch on its own.
        f.backend.canPersistExtraction=false;await f.settle()
        XCTAssertEqual(f.wire.sent.count,1);XCTAssertFalse(e.extractionConsent);XCTAssertEqual(e.notice,.notSaved)
    }
    func testTransportBoundaryChecksExtractionAuthorizationBeforeCredentialAndHTTP() async throws {
        let f=try CourseRuntimeFixture(), b=try await f.verified(), old=f.vault.reads
        do {
            try await f.provider.stream(binding:b,messages:[.init(role:.user,content:"extract")],
                                        whileAuthorized:{ false },onText:{ _ in XCTFail("unexpected text") })
            XCTFail("unexpected dispatch")
        } catch { XCTAssertEqual(error as? AI08ProviderError,.cancelled) }
        XCTAssertTrue(f.wire.sent.isEmpty);XCTAssertEqual(f.vault.reads,old)
    }
    func testRemovingOneVisibleSentenceDoesNotLockAnotherOrResendWithdrawnHistory() async throws {
        let f=try CourseRuntimeFixture(), b=try await f.verified(), r=f.runtime, e=r.engine, h=AI08HostFixture(.explore)
        h.enabled=true;h.hasConfiguration=true
        func ref(_ sentence:String) -> CourseReferenceV1 {
            .init(token:h.token,courseID:"course",courseVersion:"1",sceneID:"scene",mode:.exploration,
                  phase:.exploration,objectID:"same",knowledgeID:"same",displayTitle:"same",visibleText:sentence,helpPolicy:.visibleOnly)
        }
        let a="A withdrawn fixture.", other="B new selection."
        func open(_ sentence:String) -> Bool {
            r.openCourse(host:h,entry:.selection,token:h.token,reference:ref(sentence),currentToken:{h.token})
        }
        XCTAssertTrue(open(a));e.setSendingConsent(true);e.setExtractionConsent(true)
        e.send(.freeText("dependent A question"),using:b);await f.settle()
        e.removeReference();e.collapse();XCTAssertTrue(open(a));XCTAssertNil(e.previewReference)
        e.collapse();XCTAssertTrue(open(other));XCTAssertEqual(e.previewReference,other)
        e.send(.freeText("explain B"),using:b);await f.settle();e.end();await f.settle()
        XCTAssertEqual(f.wire.sent.count,3)
        for req in f.wire.sent.dropFirst() {
            let content=req.messages.compactMap { $0["content"] }.joined()
            XCTAssertTrue(content.contains(other));XCTAssertFalse(content.contains(a));XCTAssertFalse(content.contains("dependent A question"))
        }
    }
    func testInitialReachabilityWaitDistinguishesUnknownOfflineAndOnlineWithoutRequest() async throws {
        let f=try CourseRuntimeFixture(), r=f.runtime
        let injected=await r.waitForInitialReachability();XCTAssertEqual(injected,true)
        r.beginReachabilityObservation()
        let expired=await r.waitForInitialReachability(timeout:.zero)
        XCTAssertNil(r.confirmedReachability);XCTAssertNil(expired)
        let pending = Task { @MainActor in await r.waitForInitialReachability() }
        await Task.yield();r.updateReachability(false)
        let reported=await pending.value;XCTAssertEqual(reported,false)
        r.updateReachability(true);let next=await r.waitForInitialReachability();XCTAssertEqual(next,true)
        r.shutdown();let closed=await r.waitForInitialReachability();XCTAssertNil(closed)
        XCTAssertTrue(f.wire.sent.isEmpty);XCTAssertEqual(f.vault.reads,0)
    }
    func testSourceResolverRejectionCannotFallBackAndIndependentCardCannotAcquireRoute() throws {
        let scope=KnowledgeSourceV1(courseID:"course",courseVersion:"1",sceneID:"scene")
        let target=KnowledgeSourceV1(courseID:"course",courseVersion:"1",sceneID:"scene",knowledgeID:"one")
        func card(_ source:KnowledgeSourceV1?) throws -> AI08KnowledgeCard {
            .init(id:UUID(),content:try AI08CardContent(title:"title",explanation:"summary"),createdAt:Date(),
                  modifiedAt:Date(),revision:0,source:source,courseExcerpt:"original")
        }
        let owned=try card(scope)
        XCTAssertNil(AI08KnowledgeBrowser.courseSource(for:owned,resolve:{ _ in nil }))
        XCTAssertEqual(AI08KnowledgeBrowser.courseSource(for:owned,resolve:{ _ in target }),target)
        XCTAssertEqual(AI08KnowledgeBrowser.courseSource(for:owned,resolve:nil),scope)
        XCTAssertNil(AI08KnowledgeBrowser.courseSource(for:try card(nil),resolve:{ _ in XCTFail("unexpected resolver"); return target }))
        XCTAssertEqual(owned.source,scope)
    }
    func testColdLaunchDisabledOrOfflineDoesNotReadKeyOpenHostOrSend() throws {
        let f = try CourseRuntimeFixture(), r = f.runtime
        XCTAssertFalse(r.openStandalone()); XCTAssertEqual(r.availability,.disabled)
        XCTAssertEqual(f.vault.reads,0); XCTAssertFalse(r.store.cleanupPending)
        try r.store.setEnabled(true); XCTAssertEqual(r.availability,.unconfigured)
        let host = AI08HostFixture(.explore)
        r.updateReachability(false)
        XCTAssertFalse(r.openCourse(host:host,entry:.floating,token:host.token,reference:host.reference,currentToken:{host.token}))
        XCTAssertNil(host.receipt); XCTAssertTrue(f.wire.sent.isEmpty); XCTAssertEqual(f.vault.reads,0)
    }
    func testCommittedCardsRemainAvailableWithAIRepeatedlyDisabledOrOffline() async throws {
        let f = try CourseRuntimeFixture(), r = f.runtime, e = r.engine
        let b = try await f.verified(); let baseline = f.vault.reads
        XCTAssertTrue(r.openStandalone()); XCTAssertEqual(r.panelBinding,b)
        XCTAssertTrue(f.wire.sent.isEmpty); XCTAssertEqual(f.vault.reads,baseline)
        e.send(.freeText("test"),using:b); XCTAssertEqual(e.notice,.confirmConsent); XCTAssertTrue(f.wire.sent.isEmpty)
        e.setSendingConsent(true); e.setExtractionConsent(true); e.send(.freeText("test"),using:b); await f.settle()
        e.end(); e.end(); await f.settle()
        XCTAssertEqual(e.notice,.saved(1)); XCTAssertEqual(f.wire.sent.map(\.model),[b.modelID,b.modelID])
        try r.store.setEnabled(false); r.updateReachability(false); r.background(); r.foreground()
        let old = try XCTUnwrap(r.repository.list().first)
        let edited = try AI08CardContent(title:"edited",explanation:"offline")
        try r.repository.edit(id:old.id,expectedRevision:old.revision,content:edited,date:Date())
        XCTAssertEqual(try r.repository.list().first?.content,edited)
        XCTAssertFalse(r.openStandalone()); XCTAssertEqual(f.wire.sent.count,2)
    }
    func testCourseBridgeHonorsCurrentTokenRecordingAndRevocationWithoutAutoRequests() async throws {
        let f = try CourseRuntimeFixture(), r = f.runtime, h = AI08HostFixture(.s08)
        let b = try await f.verified(); h.hasConfiguration=true; h.enabled=true
        f.capture.busy=true; XCTAssertEqual(r.availability,.recordingBusy)
        XCTAssertFalse(r.openCourse(host:h,entry:.toolbar,token:h.token,reference:h.reference,currentToken:{h.token})); XCTAssertNil(h.receipt)
        f.capture.busy=false
        XCTAssertTrue(r.openCourse(host:h,entry:.toolbar,token:h.token,reference:h.reference,currentToken:{h.token}))
        XCTAssertFalse(r.openStandalone()); XCTAssertNil(r.engine.previewReference)
        r.engine.setSendingConsent(true); r.engine.send(.freeText("What is the answer?"),using:b)
        XCTAssertEqual(r.engine.notice,.needsHostHelp); XCTAssertTrue(f.wire.sent.isEmpty)
        r.pageChanged(); XCTAssertTrue(h.awaitingUser); XCTAssertTrue(h.helpEvents.isEmpty); XCTAssertFalse(h.playing)
        XCTAssertTrue(r.openStandalone()); r.engine.setSendingConsent(true); f.wire.pauseNext=true
        r.engine.send(.freeText("sample"),using:b)
        for _ in 0..<2000 where f.wire.resume == nil { await Task.yield() }
        let finish=try XCTUnwrap(f.wire.resume); try r.store.setEnabled(false); finish(); await f.settle()
        XCTAssertNil(r.engine.sessionID); XCTAssertNil(r.panelBinding); XCTAssertFalse(r.engine.isPresented)
        XCTAssertTrue(r.engine.visibleExchanges.isEmpty); XCTAssertEqual(f.wire.sent.count,1)
    }
    func testLibraryWarningNeverFallsBackToEphemeralSuccess() async throws {
        let f=try CourseRuntimeFixture(unavailable:true), b=try await f.verified(), r=f.runtime
        XCTAssertThrowsError(try r.repository.list()); XCTAssertTrue(r.openStandalone())
        let e=r.engine; e.setSendingConsent(true); e.setExtractionConsent(true)
        XCTAssertFalse(e.canRequestExtraction); XCTAssertFalse(e.extractionConsent)
        e.send(.freeText("study"),using:b); await f.settle(); e.end(); await f.settle()
        XCTAssertEqual(f.wire.sent.count,1); XCTAssertEqual(e.notice,.notSaved); XCTAssertThrowsError(try r.repository.list())
    }
    func testKnowledgeCardRemovedDuringExtractionCannotBeResavedByLateReply() async throws {
        let f=try CourseRuntimeFixture(), b=try await f.verified(), r=f.runtime, e=r.engine
        let response=Data(#"{"cards":[{"title":"one","explanation":"a local note"}]}"#.utf8)
        _ = try r.repository.acceptExtraction(sessionID:UUID(),response:response,context:.none,createdAt:Date())
        let card=try XCTUnwrap(r.repository.list().first); let host=AI08HostFixture(.knowledge)
        host.enabled=true;host.hasConfiguration=true
        XCTAssertTrue(r.openCard(card,host:host,token:host.token,displayedReference:reference(host,card),currentToken:{host.token}))
        XCTAssertEqual(e.previewReference,card.content.explanation)
        e.setSendingConsent(true);e.setExtractionConsent(true);e.send(.freeText("example?"),using:b);await f.settle()
        f.wire.pauseNext=true; e.end()
        for _ in 0..<2000 where f.wire.resume == nil { await Task.yield() }
        let release=try XCTUnwrap(f.wire.resume)
        try r.repository.delete(id:card.id,expectedRevision:card.revision)
        release(); await f.settle(); XCTAssertEqual(e.notice,.notSaved); XCTAssertTrue(try r.repository.list().isEmpty)
        XCTAssertFalse(r.openCard(card,host:host,token:host.token,displayedReference:reference(host,card),currentToken:{host.token})); XCTAssertEqual(f.wire.sent.count,2)
    }
    func testSeparateWriterRevokesCardDuringStreamWithoutReplayingOrKeepingReply() async throws {
        let f=try CourseRuntimeFixture(), b=try await f.verified(), r=f.runtime, e=r.engine
        let data=Data(#"{"cards":[{"title":"one","explanation":"a local note"}]}"#.utf8)
        _ = try r.repository.acceptExtraction(sessionID:UUID(),response:data,context:.none,createdAt:Date())
        let card=try XCTUnwrap(r.repository.list().first); let h=AI08HostFixture(.knowledge)
        h.enabled=true;h.hasConfiguration=true
        XCTAssertTrue(r.openCard(card,host:h,token:h.token,displayedReference:reference(h,card),currentToken:{h.token}))
        f.wire.pauseNext=true;e.setSendingConsent(true);e.send(.freeText("example?"),using:b)
        for _ in 0..<2000 where f.wire.resume == nil { await Task.yield() }
        let release=try XCTUnwrap(f.wire.resume); let publication=r.repository.publicationRevision
        f.backend.state.cards.removeValue(forKey:card.id);release();await f.settle()
        XCTAssertEqual(r.repository.publicationRevision,publication);XCTAssertEqual(e.notice,.stalePage)
        XCTAssertTrue(e.visibleExchanges.isEmpty);XCTAssertFalse(e.offersRetry(for:b));e.retryLast(using:b)
        XCTAssertEqual(f.wire.sent.count,1);XCTAssertTrue(try r.repository.list().isEmpty)
    }
    func testEditedCardStaysEditedAndNoOutboundRequestAcceptsStalePreview() async throws {
        let f=try CourseRuntimeFixture(), b=try await f.verified(), r=f.runtime, e=r.engine
        let response=Data(#"{"cards":[{"title":"one","explanation":"a local note"}]}"#.utf8)
        _ = try r.repository.acceptExtraction(sessionID:UUID(),response:response,context:.none,createdAt:Date())
        let card=try XCTUnwrap(r.repository.list().first); let h=AI08HostFixture(.knowledge)
        h.enabled=true;h.hasConfiguration=true
        let protectedHost = AI08HostFixture(.listen); protectedHost.enabled=true; protectedHost.hasConfiguration=true
        XCTAssertFalse(r.openCard(card,host:protectedHost,token:protectedHost.token,displayedReference:protectedHost.reference,currentToken:{protectedHost.token}))
        XCTAssertNil(protectedHost.receipt)
        XCTAssertTrue(r.openCard(card,host:h,token:h.token,displayedReference:reference(h,card),currentToken:{h.token}));e.setSendingConsent(true)
        try r.repository.edit(id:card.id,expectedRevision:card.revision,content:AI08CardContent(title:"mine",explanation:"new note"),date:Date())
        e.send(.freeText("example?"),using:b);XCTAssertTrue(f.wire.sent.isEmpty);XCTAssertNil(e.previewReference)
        XCTAssertEqual(try r.repository.list().first?.content.title,"mine")
    }
    func testFailedStoreCommitDoesNotPublishOrClaimSaved() async throws {
        let f=try CourseRuntimeFixture(), b=try await f.verified(), r=f.runtime, e=r.engine
        let revision=r.repository.publicationRevision
        XCTAssertTrue(r.openStandalone());e.setSendingConsent(true);e.setExtractionConsent(true)
        e.send(.freeText("one"),using:b);await f.settle();f.backend.failWrite=true;e.end();await f.settle()
        XCTAssertEqual(e.notice,.notSaved);XCTAssertEqual(r.repository.publicationRevision,revision)
        XCTAssertTrue(try r.repository.list().isEmpty);XCTAssertTrue(f.backend.state.handled.isEmpty);XCTAssertEqual(f.wire.sent.count,2)
    }
    func testConcurrentCommitIsHandledOnlyByTheMatchingPersistentReceipt() throws {
        let f = try CourseRuntimeFixture(), id = UUID(), response = Data(#"{"cards":[]}"#.utf8)
        f.backend.conflictingSession = id
        XCTAssertEqual(try f.runtime.repository.acceptExtraction(sessionID:id,response:response,context:.none,createdAt:Date()),.alreadyHandled)
        XCTAssertThrowsError(try f.runtime.repository.acceptExtraction(sessionID:UUID(),response:response,context:.none,createdAt:Date())) {
            XCTAssertEqual($0 as? AI08KnowledgeError,.staleEdit)
        }
        XCTAssertEqual(f.backend.state.handled,Set([id]));XCTAssertTrue(f.wire.sent.isEmpty)
    }
    func testExhaustedCredentialRevisionReturnsErrorBeforeStorageOrVaultMutation() async throws {
        let f=try CourseRuntimeFixture(), b=try await f.verified()
        let bytes=try XCTUnwrap(f.disk.bytes)
        var obj=try XCTUnwrap(try JSONSerialization.jsonObject(with:bytes) as? [String:Any])
        var items=try XCTUnwrap(obj["configs"] as? [[String:Any]])
        items[0]["revision"]=NSNumber(value:Int.max);obj["configs"]=items
        f.disk.bytes=try JSONSerialization.data(withJSONObject:obj)
        let old=f.disk.bytes, slots=f.vault.data.count
        let reopened=try AI08ConfigStore(persistence:f.disk,vault:f.vault)
        XCTAssertThrowsError(try reopened.save(id:b.configID,alias:"fixture",modelID:"different",newKey:"synthetic-other"))
        XCTAssertThrowsError(try reopened.setActive(b.configID,false));XCTAssertEqual(f.disk.bytes,old)
        XCTAssertEqual(f.vault.data.count,slots)
    }
}
