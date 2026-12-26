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
final class CourseAIEndToEndTests: XCTestCase {
    @MainActor private func settle(_ e: AI08SessionEngine) async {
        let end = Date().addingTimeInterval(5)
        while (e.isReceiving || e.isEnding) && Date() < end { await Task.yield() }
        XCTAssertFalse(e.isReceiving); XCTAssertFalse(e.isEnding)
    }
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
