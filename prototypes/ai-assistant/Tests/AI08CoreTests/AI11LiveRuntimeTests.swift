import XCTest
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import AI08Core

/// Only transport, credentials, clock and local storage are synthetic. Exercises the actual
/// settings store, DeepSeek request builder/parser, conversation entry points and card transaction.
@MainActor private final class AI11DiskFixture: AI08ConfigPersistence {
    var bytes: Data?
    func load() throws -> Data? { bytes }
    func save(_ data:Data)throws { bytes = data }
}
@MainActor private final class AI11VaultFixture: AI08CredentialVault {
    var data:[UUID:String]=[:]; var reads=0
    func insert(_ key:String,at ref:UUID)throws { data[ref]=key }
    func read(_ ref:UUID)throws ->String { reads += 1; return try XCTUnwrap(data[ref]) }
    func remove(_ ref:UUID)throws { data[ref]=nil }
}
@MainActor private final class AI11WireFixture: AI08ProviderTransport {
    struct Sent { let model:String; let messages:[[String:String]] }
    var sent:[Sent]=[]; var timeoutNext=false, pauseNext=false
    var resume:(()->Void)?
    func perform(_ request:URLRequest,head:@escaping @MainActor (HTTPURLResponse)throws->Void,
                 chunk:@escaping @MainActor (Data)throws->Bool) async throws {
        let object = try XCTUnwrap(try JSONSerialization.jsonObject(with:XCTUnwrap(request.httpBody)) as? [String:Any])
        let messages = try XCTUnwrap(object["messages"] as? [[String:String]])
        sent.append(.init(model:try XCTUnwrap(object["model"] as? String),messages:messages))
        if timeoutNext { timeoutNext=false;throw URLError(.timedOut) }
        try head(try XCTUnwrap(HTTPURLResponse(url:XCTUnwrap(request.url),statusCode:200,httpVersion:nil,
                                               headerFields:["Content-Type":"text/event-stream"])))
        let first = messages.first?["role"] == "system" ? #"{"cards":[{"title":"example","explanation":"synthetic"}]}"# : "first"
        let packet:[String:Any] = ["choices":[["index":0,"delta":["content":first]]]]
        let payload = String(decoding:try JSONSerialization.data(withJSONObject:packet),as:UTF8.self)
        _ = try chunk(Data(("data: " + payload + "\n\n").utf8))
        if pauseNext {
            pauseNext=false
            await withCheckedContinuation { (c:CheckedContinuation<Void,Never>) in resume = { c.resume() } }
        }
        _ = try chunk(Data("data: {\"choices\":[{\"index\":0,\"delta\":{},\"finish_reason\":\"stop\"}]}\n\ndata: [DONE]\n\n".utf8))
    }
}
@MainActor private final class AI11RuntimeFixture {
    let disk=AI11DiskFixture(), vault=AI11VaultFixture(), wire=AI11WireFixture()
    let store:AI08ConfigStore, adapter:AI08DeepSeekProvider, runtime:AI08SessionRuntime
    init() throws {
        let local=try AI08ConfigStore(persistence:disk,vault:vault)
        let provider=AI08DeepSeekProvider(store:local,transport:wire)
        store=local; adapter=provider
        runtime=AI08SessionRuntime(store:local,provider:provider,
            repository:AI08KnowledgeRepository(backing:AI08MemoryKnowledgeBacking()))
    }
    func verified(_ alias:String,_ model:String) async throws -> AI08ProviderBinding {
        try store.setEnabled(true)
        let id=try store.save(alias:alias,modelID:model,newKey:"synthetic-fixture-"+alias)
        let b=try XCTUnwrap(store.configs.first(where:{$0.id==id})).binding
        try await adapter.testMinimalQuestion(binding:b) { _ in }
        try store.setDefault(id);runtime.refresh();return b
    }
    func settle() async {
        for _ in 0..<1500 where runtime.engine.isReceiving || runtime.engine.isEnding { await Task.yield() }
        XCTAssertFalse(runtime.engine.isReceiving);XCTAssertFalse(runtime.engine.isEnding)
    }
}
@MainActor final class AI11LiveRuntimeTests: XCTestCase {
    func testExistingVerifiedDefaultFreeQAAndFollowupUseOnlyLockedVerifiedTransport() async throws {
        let f=try AI11RuntimeFixture()
        XCTAssertFalse(f.runtime.openIndependent());XCTAssertTrue(f.wire.sent.isEmpty);XCTAssertEqual(f.vault.reads,0)
        let first=try await f.verified("one","fixture-one")
        f.wire.sent.removeAll()
        XCTAssertTrue(f.runtime.openIndependent());XCTAssertTrue(f.wire.sent.isEmpty)
        f.runtime.engine.setSendingConsent(true);f.runtime.engine.send(.freeText("hello"),using:first)
        await f.settle();XCTAssertEqual(f.wire.sent.first?.messages,[["role":"user","content":"hello"]])
        f.runtime.engine.collapse();XCTAssertTrue(f.runtime.openIndependent())
        let second=try await f.verified("two","fixture-two")
        XCTAssertTrue(f.runtime.defaultChangedDuringSession);XCTAssertEqual(f.runtime.selection(),first)
        f.runtime.engine.send(.freeText("follow up"),using:first);await f.settle()
        XCTAssertEqual(f.wire.sent.last?.model,first.modelID)
        XCTAssertEqual(f.wire.sent.last?.messages.map{$0["role"]},["user","assistant","user"])
        f.runtime.engine.end()
        XCTAssertTrue(f.runtime.openIndependent());XCTAssertEqual(f.runtime.panelBinding,second)
        f.runtime.engine.setSendingConsent(true);f.runtime.engine.send(.freeText("fresh"),using:second);await f.settle()
        XCTAssertEqual(f.wire.sent.last?.messages,[["role":"user","content":"fresh"]])
    }
    func testTimeoutExplicitRetryStopLateTransportAndOfflineNeverResend() async throws {
        let f=try AI11RuntimeFixture(), e=f.runtime.engine
        let b=try await f.verified("one","fixture-one"); f.wire.sent.removeAll()
        XCTAssertTrue(f.runtime.openIndependent());e.setSendingConsent(true)
        f.wire.timeoutNext=true;e.send(.freeText("repeat only by tap"),using:b);await f.settle()
        XCTAssertEqual(e.notice,.providerFailure(.timeout));XCTAssertTrue(e.offersRetry(for:b))
        XCTAssertEqual(f.wire.sent.count,1)
        f.wire.pauseNext=true;e.retryLast(using:b)
        for _ in 0..<1500 where f.wire.resume == nil { await Task.yield() }
        let release=try XCTUnwrap(f.wire.resume);XCTAssertEqual(e.partial,"first");e.stop()
        XCTAssertTrue(e.partial.isEmpty);release();await f.settle()
        f.runtime.updateReachability(false);XCTAssertFalse(e.offersRetry(for:b));XCTAssertEqual(f.wire.sent.count,2)
        f.runtime.updateReachability(true);XCTAssertEqual(f.wire.sent.count,2)
        e.retryLast(using:b);await f.settle()
        XCTAssertEqual(f.wire.sent.count,3);XCTAssertEqual(e.visibleExchanges.map(\.answer),["first"])
        try f.store.setActive(b.configID,false);XCTAssertFalse(e.hasUnsavedContent)
        XCTAssertFalse(f.runtime.openIndependent())
    }
    func testRealAdapterSerializesVisibleTurnAndValidExtractionLastUserOnce() async throws {
        let f=try AI11RuntimeFixture(), e=f.runtime.engine
        let b=try await f.verified("one","fixture-one");f.wire.sent.removeAll()
        XCTAssertTrue(f.runtime.openCourse(.floating));XCTAssertEqual(e.previewReference,"On the desk.")
        e.setSendingConsent(true);e.setExtractionConsent(true);e.send(.freeText("why?"),using:b);await f.settle()
        XCTAssertEqual(f.wire.sent.first?.messages.last?["content"],"why?\n\n已选择的可见引用：\nOn the desk.")
        e.end();e.end();await f.settle();XCTAssertEqual(e.notice,.saved(1));XCTAssertEqual(f.wire.sent.count,2)
        let capture=try XCTUnwrap(f.wire.sent.last)
        XCTAssertEqual(capture.model,b.modelID);XCTAssertEqual(capture.messages.last?["role"],"user")
        XCTAssertTrue(capture.messages.contains { $0["role"]=="assistant" && $0["content"]=="first" })
        f.runtime.updateReachability(false)
        XCTAssertEqual(try f.runtime.repository.list().map(\.content.title),["example"]);e.end()
        XCTAssertEqual(f.wire.sent.count,2);XCTAssertEqual(e.notice,.saved(1))
    }
    func testRestrictedAndRecordingBlockBeforeCredentialRead() async throws {
        let f=try AI11RuntimeFixture()
        let b=try await f.verified("one","fixture-one");let baseline=f.vault.reads;f.wire.sent.removeAll()
        f.runtime.room.move(to:.s08);XCTAssertTrue(f.runtime.openCourse(.toolbar))
        f.runtime.engine.setSendingConsent(true);f.runtime.engine.send(.freeText("tell me the answer"),using:b)
        XCTAssertTrue(f.wire.sent.isEmpty);XCTAssertEqual(f.vault.reads,baseline)
        f.runtime.room.setCapture(.preparing);XCTAssertFalse(f.runtime.openIndependent())
        XCTAssertFalse(f.runtime.openCourse(.floating));XCTAssertTrue(f.wire.sent.isEmpty)
    }

    func testWithdrawnCitationAndOldAnswersNotReattachedOnNextRealSendOrExtraction() async throws {
        let f=try AI11RuntimeFixture(), e=f.runtime.engine, b=try await f.verified("one","fixture-one")
        f.wire.sent.removeAll()
        XCTAssertTrue(f.runtime.openCourse(.selection)); e.setSendingConsent(true); e.setExtractionConsent(true)
        e.send(.freeText("OLD-QUESTION"),using:b); await f.settle()
        XCTAssertEqual(e.visibleExchanges.count,1)
        XCTAssertTrue(try XCTUnwrap(f.wire.sent.first).messages.contains { $0["content"]?.contains("On the desk.") == true })
        e.removeReference(); e.collapse(); XCTAssertTrue(f.runtime.openCourse(.floating))
        XCTAssertNil(e.previewReference); XCTAssertEqual(e.visibleExchanges.count,1,"history stays local")
        e.send(.freeText("NEW independent question"),using:b); await f.settle()
        XCTAssertEqual(f.wire.sent.count,2); XCTAssertEqual(f.wire.sent.last?.messages,[["role":"user","content":"NEW independent question"]])
        e.end(); await f.settle(); XCTAssertEqual(f.wire.sent.count,3)
        let extraction=try XCTUnwrap(f.wire.sent.last).messages
        XCTAssertFalse(extraction.contains {
            ($0["content"]?.contains("On the desk.") == true) || ($0["content"]?.contains("OLD-QUESTION") == true) })
        XCTAssertTrue(extraction.contains { $0["content"] == "NEW independent question" })
        XCTAssertEqual(extraction.filter { $0["role"] == "assistant" }.count,1)
        XCTAssertNil(try f.runtime.repository.list().first?.courseExcerpt)
    }
    func testWithdrawWhileReceivingCancelsLateCompletionAndDoesNotExtractIt() async throws {
        let f=try AI11RuntimeFixture(), e=f.runtime.engine, b=try await f.verified("one","fixture-one")
        f.wire.sent.removeAll(); XCTAssertTrue(f.runtime.openCourse(.floating))
        e.setSendingConsent(true);e.setExtractionConsent(true);f.wire.pauseNext=true
        e.send(.freeText("old"),using:b)
        for _ in 0..<1500 where f.wire.resume == nil { await Task.yield() }
        let release=try XCTUnwrap(f.wire.resume); e.removeReference(); release()
        for _ in 0..<20 { await Task.yield() }
        XCTAssertFalse(e.isReceiving);XCTAssertTrue(e.visibleExchanges.isEmpty); XCTAssertNil(e.previewReference)
        e.end();await f.settle();XCTAssertEqual(f.wire.sent.count,1);XCTAssertTrue(try f.runtime.repository.list().isEmpty)
    }
    func testManualResumeIsSameQuestionSingleUseAndNeverAutoPlaysOrPreemptsRecording() throws {
        let r=AI08HostFixture(.listen);r.enabled=true;r.online=true;r.hasConfiguration=true
        let t=r.token
        let gen=try XCTUnwrap(r.startExample()); guard case let .prepared(lease)=r.prepareAssistant(source:.floating,token:t) else { return XCTFail("missing pause") }
        XCTAssertFalse(r.resumeQuestion(t)); r.completePlayback(generation:gen)
        XCTAssertEqual(r.dismissAssistant(lease),.awaitUser); XCTAssertTrue(r.awaitingUser)
        XCTAssertTrue(r.resumeQuestion(t));XCTAssertFalse(r.resumeQuestion(t));XCTAssertFalse(r.awaitingUser)
        XCTAssertEqual(r.token,t);XCTAssertFalse(r.playing);XCTAssertFalse(r.pendingAdvance);XCTAssertEqual(r.capture,.idle)
        r.setCapture(.preparing);XCTAssertFalse(r.resumeQuestion(t));XCTAssertFalse(r.resumeQuestion(r.token))
        r.setCapture(.recording);XCTAssertFalse(r.resumeQuestion(r.token))
        r.setCapture(.finishing);XCTAssertFalse(r.resumeQuestion(r.token))
        r.setCapture(.idle);r.setBackground(true);XCTAssertFalse(r.resumeQuestion(r.token))
        r.setBackground(false);r.setInterruption(true);XCTAssertFalse(r.resumeQuestion(r.token)); r.setInterruption(false)
        r.move(to:.s08);XCTAssertFalse(r.resumeQuestion(t));XCTAssertTrue(r.resumeQuestion(r.token))
        XCTAssertTrue(r.helpEvents.isEmpty);XCTAssertFalse(r.playing);XCTAssertFalse(r.pendingAdvance)
    }
}
