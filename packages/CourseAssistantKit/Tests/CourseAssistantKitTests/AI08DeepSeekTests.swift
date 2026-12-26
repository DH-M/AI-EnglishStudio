import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import XCTest
@testable import CourseAssistantKit

@MainActor private final class MemoryPersistence: AI08ConfigPersistence {
    var data: Data?
    var failWrite = false
    func load() throws -> Data? { data }
    func save(_ value: Data) throws { if failWrite { throw AI08ProviderError.localStorage }; data = value }
}
@MainActor private final class SyntheticVault: AI08CredentialVault {
    var keys: [UUID:String] = [:]
    var locked = false, removeBlocked = false
    func insert(_ key: String, at ref: UUID) throws {
        guard !locked, keys[ref] == nil else { throw AI08ProviderError.unavailableCredential }; keys[ref] = key
    }
    func read(_ ref: UUID) throws -> String {
        guard !locked, let k = keys[ref] else { throw AI08ProviderError.unavailableCredential }; return k
    }
    func remove(_ ref: UUID) throws {
        guard !locked, !removeBlocked else { throw AI08ProviderError.unavailableCredential }; keys.removeValue(forKey: ref)
    }
}
@MainActor private final class FixtureTransport: AI08ProviderTransport {
    var requests = 0, code = 200, mime = "text/event-stream", parts: [Data] = []
    var checkRequest: ((URLRequest) throws -> Void)?
    var failure: Error?
    var endFailure: Error?
    var afterFirst: (@MainActor () async -> Void)?
    func perform(_ req: URLRequest, head: @escaping @MainActor (HTTPURLResponse) throws -> Void,
                 chunk: @escaping @MainActor (Data) throws -> Bool) async throws {
        requests += 1
        try checkRequest?(req)
        if let failure { throw failure }
        try head(try XCTUnwrap(HTTPURLResponse(url: try XCTUnwrap(req.url), statusCode: code, httpVersion: "HTTP/1.1",
                                               headerFields: ["Content-Type": mime])))
        for (index,part) in parts.enumerated() {
            if try !chunk(part) { break }
            if index == 0 { await afterFirst?() }
        }
        if let endFailure { throw endFailure }
    }
}
/// Deliberately ignores cancellation, releases callbacks in the opposite order to arrival.
@MainActor private final class DelayedDenial: AI08ProviderTransport {
    let denied: Int
    private var count = 0
    private var held: [Int: CheckedContinuation<Void, Never>] = [:]
    private var started: [Int: CheckedContinuation<Void, Never>] = [:]
    init(_ status: Int) { denied = status }
    func waitForRequest(_ n: Int) async {
        if held[n] != nil { return }
        await withCheckedContinuation { started[n] = $0 }
    }
    func release(_ n: Int) { held.removeValue(forKey:n)?.resume() }
    func perform(_ req: URLRequest, head: @escaping @MainActor (HTTPURLResponse) throws -> Void,
                 chunk: @escaping @MainActor (Data) throws -> Bool) async throws {
        count += 1; let n = count
        await withCheckedContinuation { cont in
            held[n] = cont; started.removeValue(forKey:n)?.resume()
        }
        try head(try XCTUnwrap(HTTPURLResponse(url:try XCTUnwrap(req.url),statusCode:n == 1 ? denied : 200,
                                               httpVersion:"HTTP/1.1",headerFields:["Content-Type":"text/event-stream"])))
        _ = try chunk(streamFixture())
    }
}
private let exampleKey = "synthetic-example-not-an-api-credential"
private func streamFixture(_ finish: String = "stop", terminal: Bool = true) -> Data {
    let events = [#"{"choices":[{"index":0,"delta":{"role":"assistant","reasoning_content":"discard this"}}]}"#,
                  #"{"choices":[{"index":0,"delta":{"content":"你"}}]}"#,
                  #"{"choices":[{"index":0,"delta":{"content":"好"}}]}"#,
                  "{\"choices\":[{\"index\":0,\"delta\":{},\"finish_reason\":\"\(finish)\"}]}"]
    return Data((": keep-alive\r\n\r\n" + events.map { "data: \($0)\r\n\r\n" }.joined() + (terminal ? "data: [DONE]\r\n\r\n" : "")).utf8)
}

final class AI08DeepSeekTests: XCTestCase {
    @MainActor private func setupParts() throws -> (AI08ConfigStore, MemoryPersistence, SyntheticVault, FixtureTransport, AI08DeepSeekProvider, AI08ProviderBinding) {
        let disk = MemoryPersistence(), vault = SyntheticVault(), net = FixtureTransport()
        let store = try AI08ConfigStore(persistence: disk, vault: vault)
        _ = try store.save(alias: "本地测试", modelID: "deepseek-flash", newKey: exampleKey)
        let binding = try XCTUnwrap(store.configs.first).binding
        return (store, disk, vault, net, AI08DeepSeekProvider(store: store, transport: net), binding)
    }
    @MainActor func testManualCatalogThenExplicitMinimalQuestionAndRestart() async throws {
        let (store,disk,vault,net,api,b) = try setupParts()
        XCTAssertFalse(store.enabled); XCTAssertEqual(net.requests, 0)
        do { _ = try await api.listModels(binding: b); XCTFail("disabled") } catch {}
        XCTAssertEqual(net.requests, 0)
        try store.setEnabled(true)
        net.mime = "application/json"
        net.parts = [Data(#"{"object":"list","data":[{"id":"deepseek-flash"}]}"#.utf8)]
        net.checkRequest = { req in
            XCTAssertEqual(req.httpMethod, "GET"); XCTAssertEqual(req.url?.absoluteString, "https://api.deepseek.com/models")
            XCTAssertNil(req.httpBody)
        }
        let listed = try await api.listModels(binding: b)
        XCTAssertEqual(listed, ["deepseek-flash"]); XCTAssertThrowsError(try store.setDefault(b.configID))
        net.mime = "text/event-stream"; net.parts = streamFixture().map { Data([$0]) }
        net.checkRequest = { req in
            XCTAssertEqual(req.httpMethod, "POST"); XCTAssertEqual(req.url?.absoluteString, "https://api.deepseek.com/chat/completions")
            let body = try XCTUnwrap(try JSONSerialization.jsonObject(with: try XCTUnwrap(req.httpBody)) as? [String:Any])
            XCTAssertEqual(Set(body.keys), Set(["model","messages","max_tokens","stream","thinking"]))
            XCTAssertEqual(body["max_tokens"] as? Int, 64)
            XCTAssertEqual(body["messages"] as? [[String:String]], [["role":"user","content": AI08DeepSeekProvider.testQuestion]])
            XCTAssertNil(req.url?.query)
            XCTAssertTrue(req.value(forHTTPHeaderField: "Authorization") == "Bearer " + exampleKey)
        }
        var response = ""
        try await api.testMinimalQuestion(binding: b) { response += $0 }
        XCTAssertEqual(response, "你好"); XCTAssertEqual(net.requests, 2); try store.setDefault(b.configID)
        let reopened = try AI08ConfigStore(persistence: disk, vault: vault)
        XCTAssertEqual(try reopened.snapshotForDefault(), b)
        let metadata = String(decoding: try XCTUnwrap(disk.data), as: UTF8.self)
        for forbidden in [exampleKey, AI08DeepSeekProvider.testQuestion, response] { XCTAssertFalse(metadata.contains(forbidden)) }
    }
    @MainActor func testPrematureEndNonstopOrContentlessDoNotVerify() async throws {
        for data in [streamFixture(terminal: false), streamFixture("length"), Data("data: [DONE]\n\n".utf8),
                     Data("data: {broken}\n\n".utf8), Data("event: error\ndata: {}\n\n".utf8)] {
            let (store,_,_,net,api,b) = try setupParts(); try store.setEnabled(true); net.parts = [data]
            do { try await api.testMinimalQuestion(binding: b) { _ in }; XCTFail("should not verify") } catch {}
            XCTAssertEqual(store.configs.first?.verification, .unverified); XCTAssertEqual(net.requests, 1)
        }
    }
    @MainActor func testErrorClassificationNoRetryNoBalanceInferenceFrom429() async throws {
        let checks: [(Int, AI08ProviderError)] = [(401,.authentication),(403,.access),(402,.balance),(429,.rateLimit),(503,.service),(504,.timeout)]
        for (code, expected) in checks {
            let (store,_,_,net,api,b) = try setupParts(); try store.setEnabled(true); net.code = code
            do { try await api.testMinimalQuestion(binding: b) { _ in }; XCTFail() }
            catch { XCTAssertEqual(error as? AI08ProviderError, expected) }
            XCTAssertEqual(net.requests, 1); XCTAssertNil(store.defaultID)
        }
        for (cause, expected) in [(URLError.Code.timedOut, AI08ProviderError.timeout),(.notConnectedToInternet,.offline)] {
            let (store,_,_,net,api,b) = try setupParts(); try store.setEnabled(true); net.failure = URLError(cause)
            do { try await api.testMinimalQuestion(binding: b) { _ in }; XCTFail() }
            catch { XCTAssertEqual(error as? AI08ProviderError, expected) }
        }
    }
    @MainActor func testRevocationHaltsLateBytesAndNeverChoosesOtherAlias() async throws {
        let (store,_,_,net,api,b) = try setupParts(); try store.setEnabled(true)
        _ = try store.save(alias: "备用", modelID: "deepseek-v4-pro", newKey: exampleKey + "2")
        net.parts = streamFixture().map { Data([$0]) }; var deltas: [String] = []
        do {
            try await api.testMinimalQuestion(binding: b) { text in
                deltas.append(text)
                do { try store.setActive(b.configID, false) } catch { XCTFail("test setup") }
            }; XCTFail("late completion")
        } catch { XCTAssertEqual(error as? AI08ProviderError, .stale) }
        XCTAssertEqual(deltas, ["你"]); XCTAssertNil(store.defaultID); XCTAssertThrowsError(try store.snapshotForDefault())
        XCTAssertEqual(net.requests, 1); XCTAssertEqual(store.configs.first?.verification, .unverified)
    }
    @MainActor func testKeyReplacementFailurePreservesOldKeyAndDeleteCleansOnlySelected() throws {
        let (store,disk,vault,net,_,b) = try setupParts(); vault.locked = true
        XCTAssertThrowsError(try store.save(id:b.configID,alias:"本地测试",modelID:b.modelID,newKey:exampleKey+"2"))
        XCTAssertTrue(store.cleanupPending); XCTAssertEqual(store.configs.first?.binding,b)
        vault.locked=false; try store.finishCleanup(); XCTAssertTrue(try vault.read(b.credentialRef) == exampleKey)
        let old = b.credentialRef
        _ = try store.save(id:b.configID,alias:"已替换",modelID:b.modelID,newKey:exampleKey+"2")
        XCTAssertThrowsError(try vault.read(old))
        let retained = try store.save(alias:"保留",modelID:b.modelID,newKey:exampleKey+"3")
        vault.locked = true; try store.delete(b.configID); XCTAssertTrue(store.cleanupPending)
        XCTAssertFalse(store.configs.contains(where: { $0.id == b.configID }))
        vault.locked = false
        let restarted = try AI08ConfigStore(persistence: disk,vault:vault); try restarted.finishCleanup()
        XCTAssertEqual(restarted.configs.map(\.id), [retained]); XCTAssertEqual(vault.keys.count,1); XCTAssertEqual(net.requests,0)
    }
    @MainActor func testUserStopsAfterFirstDeltaDespiteBufferedLateCompletion() async throws {
        let (store,_,_,net,api,b) = try setupParts(); try store.setEnabled(true)
        net.parts = [streamFixture()]
        var visible: [String] = []
        var active: Task<Void, Error>?
        active = Task { @MainActor in
            try await api.testMinimalQuestion(binding: b) { text in
                visible.append(text); active?.cancel()
            }
        }
        let task = try XCTUnwrap(active)
        do { try await task.value; XCTFail("should stop without verification") }
        catch { XCTAssertEqual(error as? AI08ProviderError, .cancelled) }
        active = nil
        XCTAssertEqual(visible, ["你"]); XCTAssertEqual(net.requests, 1)
        XCTAssertEqual(store.configs.first?.verification, .unverified)
    }
    @MainActor func testOversizeContextAndCorruptMetadataFailClosed() async throws {
        let (store,disk,vault,net,api,b) = try setupParts()
        try store.setEnabled(true); try store.record(b,verified:true,at:Date())
        do {
            try await api.stream(binding: b,messages: [.init(role:.user,content:String(repeating:"a",count:4097))]) { _ in }
            XCTFail()
        } catch { XCTAssertEqual(error as? AI08ProviderError,.limit) }
        XCTAssertEqual(net.requests,0)
        let corrupt = Data([0xff]); disk.data = corrupt
        XCTAssertThrowsError(try AI08ConfigStore(persistence:disk,vault:vault))
        XCTAssertEqual(disk.data,corrupt)
    }
    @MainActor func testLateDeniedRequestCannotInvalidateCurrentDefaultOrCancelNewRequest() async throws {
        for status in [401,403] {
            for explicitStop in [true,false] {
                let (store,_,_,_,_,b) = try setupParts(); try store.setEnabled(true)
                try store.record(b,verified:true,at:Date()); try store.setDefault(b.configID)
                let net = DelayedDenial(status), api = AI08DeepSeekProvider(store:store,transport:net)
                let question: [AI08ProviderMessage] = [.init(role:.user,content:"test")]
                let old = Task { @MainActor in try await api.stream(binding:b,messages:question) { _ in XCTFail("old text") } }
                await net.waitForRequest(1)
                if explicitStop { old.cancel() }
                var freshText = ""
                let fresh = Task { @MainActor in try await api.stream(binding:b,messages:question) { freshText += $0 } }
                await net.waitForRequest(2); net.release(1)
                do { try await old.value; XCTFail("old denial must not succeed") }
                catch { XCTAssertEqual(error as? AI08ProviderError, explicitStop ? .cancelled : .stale) }
                XCTAssertEqual(try store.snapshotForDefault(),b)
                net.release(2); try await fresh.value; XCTAssertEqual(freshText,"你好")
                XCTAssertEqual(try store.snapshotForDefault(),b)
            }
        }
    }

    @MainActor func testCommittedReplacementPendingCleanupIsDistinctFromFailedSave() throws {
        let (store,disk,vault,_,_,b) = try setupParts()
        let keep = try store.save(alias:"第二项",modelID:b.modelID,newKey:exampleKey+"2")
        let keepBinding = try XCTUnwrap(store.configs.first { $0.id == keep }).binding
        disk.failWrite = true
        XCTAssertThrowsError(try store.save(id:b.configID,alias:"不应生效",modelID:b.modelID,newKey:exampleKey+"3"))
        XCTAssertEqual(store.configs.first { $0.id == b.configID }?.binding,b); disk.failWrite = false
        vault.removeBlocked = true
        let saved = try store.save(id:b.configID,alias:"已生效",modelID:b.modelID,newKey:exampleKey+"3")
        let new = try XCTUnwrap(store.configs.first { $0.id == saved })
        XCTAssertEqual(saved,b.configID); XCTAssertEqual(new.alias,"已生效")
        XCTAssertNotEqual(new.credentialRef,b.credentialRef); XCTAssertTrue(store.cleanupPending)
        vault.removeBlocked = false
        let reopened = try AI08ConfigStore(persistence:disk,vault:vault)
        XCTAssertTrue(reopened.cleanupPending); try reopened.finishCleanup()
        XCTAssertFalse(reopened.cleanupPending); XCTAssertThrowsError(try vault.read(b.credentialRef))
        XCTAssertTrue(try vault.read(new.credentialRef) == exampleKey+"3")
        XCTAssertEqual(reopened.configs.first { $0.id == keep }?.binding,keepBinding)
        XCTAssertTrue(try vault.read(keepBinding.credentialRef) == exampleKey+"2")
    }

    @MainActor func testInvisibleOnlyDoesNotVerifyButPrintedCJKLatinAndEmojiDo() async throws {
        for (body,valid) in [("\u{200B}\u{200D}\u{FE0F}\u{0001}\n \u{0301}", false),("A",true),("桌",true),("🙂",true)] {
            let (store,_,_,net,api,b) = try setupParts(); try store.setEnabled(true)
            let frame = try JSONSerialization.data(withJSONObject:["choices":[["index":0,"delta":["content":body],"finish_reason":"stop"]]])
            net.parts = [Data("data: ".utf8)+frame+Data("\n\ndata: [DONE]\n\n".utf8)]
            do { try await api.testMinimalQuestion(binding:b) { _ in }; XCTAssertTrue(valid) }
            catch { XCTAssertFalse(valid); XCTAssertEqual(error as? AI08ProviderError,.interrupted) }
            XCTAssertEqual(store.configs.first?.verification,valid ? .verified : .unverified)
        }
    }

    @MainActor func testNetworkDropBeforeTextIsOfflineAfterTextIsInterrupted() async throws {
        for started in [false,true] {
            let (store,_,_,net,api,b) = try setupParts(); try store.setEnabled(true)
            let data = Data("data: {\"choices\":[{\"index\":0,\"delta\":{\"content\":\"Hi\"}}]}\n\n".utf8)
            net.parts = started ? [data] : []; net.endFailure = URLError(.networkConnectionLost)
            var text = ""
            do { try await api.testMinimalQuestion(binding:b) { text += $0 }; XCTFail() }
            catch { XCTAssertEqual(error as? AI08ProviderError,started ? .interrupted : .offline) }
            XCTAssertEqual(text,started ? "Hi" : ""); XCTAssertEqual(net.requests,1)
            XCTAssertEqual(store.configs.first?.verification,.unverified); XCTAssertNil(store.defaultID)
        }
    }

    @MainActor func testDiagnosticsDuringLearningDoNotTakeLeaseOrSendAnything() async throws {
        let (store,_,_,learningNet,learning,b) = try setupParts()
        try store.setEnabled(true); try store.record(b,verified:true,at:Date()); try store.setDefault(b.configID)
        let diagnosticNet = FixtureTransport(), settings = AI08DeepSeekProvider(store:store,transport:diagnosticNet)
        let (started,first) = AsyncStream<Void>.makeStream()
        let (resume,last) = AsyncStream<Void>.makeStream()
        learningNet.afterFirst = { first.yield(()); first.finish(); for await _ in resume { break } }
        let prefix = Data("data: {\"choices\":[{\"index\":0,\"delta\":{\"content\":\"Hi \"}}]}\n\n".utf8)
        learningNet.parts = [prefix,streamFixture()]
        var text = ""
        let active = Task { @MainActor in
            try await learning.stream(binding:b,messages:[.init(role:.user,content:"Test")]) { text += $0 }
        }
        for await _ in started { break }
        XCTAssertEqual(text,"Hi ")
        do { _ = try await settings.listModels(binding:b); XCTFail("must refuse catalog") }
        catch { XCTAssertEqual(error as? AI08ProviderError,.busy) }
        do { try await settings.testMinimalQuestion(binding:b) { _ in XCTFail() }; XCTFail("must refuse chargeable probe") }
        catch { XCTAssertEqual(error as? AI08ProviderError,.busy) }
        XCTAssertEqual(diagnosticNet.requests,0); XCTAssertEqual(try store.snapshotForDefault(),b)
        last.yield(()); last.finish(); try await active.value
        XCTAssertEqual(text,"Hi 你好"); XCTAssertEqual(learningNet.requests,1)
        XCTAssertEqual(try store.snapshotForDefault(),b)
        diagnosticNet.mime = "application/json"
        diagnosticNet.parts = [Data(#"{"object":"list","data":[{"id":"deepseek-flash"}]}"#.utf8)]
        let models = try await settings.listModels(binding:b)
        XCTAssertEqual(models,["deepseek-flash"]); XCTAssertEqual(diagnosticNet.requests,1)
    }
    func testSSELimitsMalformedUTF8AndStopMustNotLosePriorUnicode() throws {
        var parser = AI08DeepSeekSSE(), deltas = ""
        let bytes = streamFixture()
        for b in bytes { try parser.feed(Data([b])) { deltas += $0 } }
        try parser.requireComplete(); XCTAssertEqual(deltas, "你好")
        var bad = AI08DeepSeekSSE(); XCTAssertThrowsError(try bad.feed(Data([0xFF,10])) { _ in })
        var huge = AI08DeepSeekSSE(); XCTAssertThrowsError(try huge.feed(Data(repeating: 97,count:32770)) { _ in })
    }
}
