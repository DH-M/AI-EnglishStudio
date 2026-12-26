import Foundation
import CourseAssistantKit
import StudioData
import StudioDomain
import XCTest
@testable import EnglishStudioSpike

/// Real GRDB + production port + extraction validation. All model bytes are
/// static synthetic responses; no provider, Keychain or personal file is opened.
final class CourseAIKnowledgeDurabilityTests: XCTestCase {
    private func fixtureURL() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:false)
        addTeardownBlock { try FileManager.default.removeItem(at:dir) }
        return dir.appendingPathComponent("studio.sqlite")
    }

    @MainActor func testExtractEditDeleteAndReplayInRealCourseStore() throws {
        let url=try fixtureURL(), session=UUID(), zero=UUID(), now=Date(timeIntervalSince1970:42)
        let data=try JSONSerialization.data(withJSONObject:["cards":[["title":"Cup","explanation":"A small vessel."]]])
        let empty=Data(#"{"cards":[]}"#.utf8)
        let meaning=try AI08CardContent(title:"Cup",explanation:"A small vessel.")
        let source=KnowledgeSourceV1(courseID:"room",courseVersion:"3",sceneID:"desk",knowledgeID:"cup")
        let context=AI08KnowledgeContext(source:source,visibleExcerpt:"A cup.",trustedMatches:[meaning:"cup"])
        let savedID:UUID
        do {
            let store=try StudioDatabase(fileURL:url)
            let library=AI08KnowledgeRepository(backing:CourseAIKnowledgeBacking(database:store))
            XCTAssertEqual(library.storageScope,.personalDatabase)
            XCTAssertEqual(try library.acceptExtraction(sessionID:session,response:data,context:context,createdAt:now),.saved(1))
            XCTAssertEqual(try library.acceptExtraction(sessionID:UUID(),response:data,context:context,createdAt:now),.noNewCards)
            XCTAssertEqual(try library.acceptExtraction(sessionID:zero,response:empty,context:context,createdAt:now),.noNewCards)
            XCTAssertEqual(try library.acceptExtraction(sessionID:zero,response:data,context:context,createdAt:now),.alreadyHandled)
            let card=try XCTUnwrap(library.list(query:"Cup",scope:.scene(course:"room",version:"3",scene:"desk")).first)
            savedID=card.id
            XCTAssertEqual(card.source,source);XCTAssertEqual(card.courseExcerpt,"A cup.")
            try library.edit(id:savedID,expectedRevision:0,content:AI08CardContent(title:"My wording",explanation:"my notes"),date:now)
        }
        let db=try StudioDatabase(fileURL:url,courseOnly:true)
        let library=AI08KnowledgeRepository(backing:CourseAIKnowledgeBacking(database:db))
        XCTAssertEqual(try library.acceptExtraction(sessionID:session,response:data,context:context,createdAt:now),.alreadyHandled)
        let edited=try XCTUnwrap(library.list(query:"my notes").first)
        XCTAssertEqual(edited.id,savedID);XCTAssertEqual(edited.revision,1)
        XCTAssertEqual(edited.courseExcerpt,"A cup.");XCTAssertEqual(edited.source,source)
        XCTAssertThrowsError(try library.delete(id:savedID,expectedRevision:0))
        try library.delete(id:savedID,expectedRevision:1)
        let offline=AI08KnowledgeRepository(backing:CourseAIKnowledgeBacking(database:try StudioDatabase(readOnlyFileURL:url)))
        XCTAssertTrue(try offline.list().isEmpty)
        XCTAssertEqual(try offline.acceptExtraction(sessionID:session,response:data,context:context,createdAt:now),.alreadyHandled)
    }

    @MainActor func testKnowledgeUnavailableDoesNotClaimSavingOrBlockCourse() throws {
        let url=try fixtureURL(), db=try StudioDatabase(fileURL:url,courseOnly:true), session=UUID()
        let unavailable=AI08KnowledgeRepository(backing:CourseAIKnowledgeBacking(database:db))
        XCTAssertThrowsError(try unavailable.acceptExtraction(sessionID:session,response:Data(#"{"cards":[]}"#.utf8),context:.none,createdAt:Date()))
        XCTAssertEqual(try db.listeningSave(expected:0,sessionID:UUID(),courseVersion:3,payload:Data([42]),facts:[]),1)
        try db.enablePersonalKnowledge()
        XCTAssertTrue(try db.personalKnowledgeSnapshot().receipts.isEmpty)
        XCTAssertEqual(try unavailable.acceptExtraction(sessionID:session,response:Data(#"{"cards":[]}"#.utf8),context:.none,createdAt:Date()),.noNewCards)
        XCTAssertEqual(try db.listeningLoad()?.payload,Data([42]))
    }
}
