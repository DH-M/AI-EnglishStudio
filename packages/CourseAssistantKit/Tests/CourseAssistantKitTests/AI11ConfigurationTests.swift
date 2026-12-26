import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import XCTest
@testable import CourseAssistantKit

@MainActor private final class CFG11Disk: AI08ConfigPersistence {
    var bytes: Data?
    func load() throws -> Data? { bytes }
    func save(_ data: Data) throws { bytes = data }
}
@MainActor private final class CFG11Vault: AI08CredentialVault {
    var values: [UUID:String] = [:]
    var reads = 0
    func insert(_ key: String, at ref: UUID) throws { values[ref] = key }
    func read(_ ref: UUID) throws -> String {
        reads += 1; guard let value = values[ref] else { throw AI08ProviderError.unavailableCredential }; return value
    }
    func remove(_ ref: UUID) throws { values.removeValue(forKey: ref) }
}
@MainActor private final class CFG11Wire: AI08ProviderTransport {
    var requests: [URLRequest] = []
    var response = Data("""
    data: {"choices":[{"index":0,"delta":{"content":"Hello"},"finish_reason":"stop"}]}

    data: [DONE]


    """.utf8)
    func perform(_ request: URLRequest, head: @escaping @MainActor (HTTPURLResponse) throws -> Void,
                 chunk: @escaping @MainActor (Data) throws -> Bool) async throws {
        requests.append(request)
        let url = try XCTUnwrap(request.url)
        try head(try XCTUnwrap(HTTPURLResponse(url: url,statusCode: 200,httpVersion:"HTTP/1.1",
                                               headerFields:["Content-Type":"text/event-stream"])))
        _ = try chunk(response)
    }
}
final class AI11ConfigurationTests: XCTestCase {
    private func binding(_ n: Int) -> AI08ProviderBinding {
        .init(configID: UUID(), providerID: "deepseek", modelID: "fixture-\(n)", credentialRef: UUID(), revision: 1)
    }
    func testListFirstExplicitAddAndIndependentEdit() {
        let a = binding(1), b = binding(2)
        var screen = AI08ConfigPresentation(defaultID: a.configID)
        XCTAssertEqual(screen.selectedID, a.configID); XCTAssertNil(screen.editor)
        screen.select(b.configID)
        XCTAssertNil(screen.editor); XCTAssertEqual(screen.selectedID, b.configID)
        screen.edit(a); XCTAssertNil(screen.editor, "A stale or nonselected row cannot open the editor")
        screen.edit(b); XCTAssertEqual(screen.editor, .edit(b))
        screen.editor = nil; XCTAssertEqual(screen.selectedID, b.configID)
        screen.editor = .add; XCTAssertEqual(screen.editor,.add)
        screen.select(nil); XCTAssertNil(screen.editor); XCTAssertNil(screen.selectedID)
        let empty = AI08ConfigPresentation(defaultID:nil)
        XCTAssertNil(empty.editor, "Even without saved entries no credential form is opened implicitly")
    }
    func testBusyBelongsOnlyToThisBindingAndActionStaleTicketDoesNotClearNewRequest() throws {
        let a = binding(1), b = binding(2)
        var screen = AI08ConfigPresentation(defaultID:a.configID)
        let old = try XCTUnwrap(screen.begin(.catalog,for:a))
        XCTAssertTrue(screen.busy(.catalog,for:a)); XCTAssertFalse(screen.busy(.question,for:a))
        XCTAssertFalse(screen.busy(.catalog,for:b)); XCTAssertNil(screen.begin(.question,for:a))
        screen.select(b.configID)
        let fresh = try XCTUnwrap(screen.begin(.question,for:b))
        screen.finish(old)
        XCTAssertEqual(screen.active,fresh); XCTAssertFalse(screen.busy(.catalog,for:b))
        screen.stop(); XCTAssertNil(screen.active)
        screen.edit(b); XCTAssertNil(screen.begin(.question,for:b))
    }
    func testVerificationTimestampUsesViewLocaleCalendarAndTimeZone() {
        let date = Date(timeIntervalSince1970: 1_767_195_845), calendar = Calendar(identifier:.gregorian)
        let utc = TimeZone(secondsFromGMT:0)!, shanghai = TimeZone(secondsFromGMT:28_800)!
        func rendered(_ tag:String,_ zone:TimeZone) -> String {
            let locale = Locale(identifier:tag)
            let f = DateFormatter(); f.locale = locale; f.calendar = calendar; f.timeZone = zone
            f.dateStyle = .short; f.timeStyle = .short
            let s = AI08ConfigPresentation.verificationTime(date,locale:locale,calendar:calendar,timeZone:zone)
            XCTAssertEqual(s,f.string(from:date)); return s
        }
        XCTAssertNotEqual(rendered("en_US",utc),rendered("zh_CN",shanghai))
        XCTAssertNotEqual(rendered("zh_CN",utc),rendered("zh_CN",shanghai))
    }
    @MainActor func testAliasOnlyEditPreservesVerifiedReceiptRevisionDefaultAndStorageOnRestart() throws {
        let disk = CFG11Disk(), vault = CFG11Vault()
        let store = try AI08ConfigStore(persistence:disk,vault:vault); try store.setEnabled(true)
        let id = try store.save(alias:"第一项",modelID:"deepseek-flash",newKey:"only-synthetic-1")
        let old = try XCTUnwrap(store.configs.first).binding, date = Date(timeIntervalSince1970: 1_767_195_840)
        try store.record(old,verified:true,at:date); try store.setDefault(id)
        var invalidations = 0; let sub = store.observeInvalidations { _ in invalidations += 1 }
        defer { store.unobserve(sub) }
        XCTAssertEqual(try store.save(id:id,alias:"新别名",modelID:old.modelID,newKey:nil),id)
        XCTAssertEqual(try store.snapshotForDefault(),old); XCTAssertTrue(store.isVerifiedLearningBinding(old))
        XCTAssertEqual(invalidations,0); XCTAssertEqual(vault.reads,0)
        let reopened = try AI08ConfigStore(persistence:disk,vault:vault)
        XCTAssertEqual(reopened.configs.first?.alias,"新别名"); XCTAssertEqual(reopened.configs.first?.lastVerified,date)
        XCTAssertEqual(try reopened.snapshotForDefault(),old)
        _ = try store.save(id:id,alias:"新别名",modelID:"different-model",newKey:nil)
        XCTAssertFalse(store.isVerifiedLearningBinding(old)); XCTAssertNil(store.defaultID)
        XCTAssertEqual(store.configs.first?.verification,.unverified); XCTAssertNil(store.configs.first?.lastVerified)
        XCTAssertEqual(invalidations,1)
    }
    @MainActor func testLearningProviderKeepsPinnedBindingAfterDefaultChangeThenRejectsRevocationWithoutSending() async throws {
        let disk = CFG11Disk(), vault = CFG11Vault(), wire = CFG11Wire()
        let store = try AI08ConfigStore(persistence:disk,vault:vault); try store.setEnabled(true)
        let a = try store.save(alias:"甲",modelID:"fixture-one",newKey:"synthetic-one")
        let b = try store.save(alias:"乙",modelID:"fixture-two",newKey:"synthetic-two")
        let first = try XCTUnwrap(store.configs.first { $0.id == a }).binding
        let second = try XCTUnwrap(store.configs.first { $0.id == b }).binding
        try store.record(first,verified:true,at:Date()); try store.record(second,verified:true,at:Date())
        try store.setDefault(a); let pinned = try store.snapshotForDefault()
        try store.setDefault(b); XCTAssertEqual(try store.snapshotForDefault(),second); XCTAssertTrue(store.isVerifiedLearningBinding(pinned))
        XCTAssertEqual(wire.requests.count,0); XCTAssertEqual(vault.reads,0)
        let provider = AI08DeepSeekProvider(store:store,transport:wire)
        var text = ""; try await provider.stream(binding:pinned,messages:[.init(role:.user,content:"synthetic question")]) { text += $0 }
        XCTAssertEqual(text,"Hello"); XCTAssertEqual(wire.requests.count,1)
        let req = try XCTUnwrap(wire.requests.first)
        let body = try XCTUnwrap(try JSONSerialization.jsonObject(with:try XCTUnwrap(req.httpBody)) as? [String:Any])
        XCTAssertEqual(body["model"] as? String,"fixture-one")
        XCTAssertTrue(req.value(forHTTPHeaderField:"Authorization") == "Bearer synthetic-one")
        try store.record(first,verified:false,at:Date())
        XCTAssertFalse(store.isVerifiedLearningBinding(first)); XCTAssertTrue(store.isVerifiedLearningBinding(second))
        do { try await provider.stream(binding:first,messages:[.init(role:.user,content:"must not send")]) { _ in XCTFail() }; XCTFail() }
        catch { XCTAssertEqual(error as? AI08ProviderError,.configuration) }
        XCTAssertEqual(wire.requests.count,1); XCTAssertEqual(try store.snapshotForDefault(),second)
    }
}
