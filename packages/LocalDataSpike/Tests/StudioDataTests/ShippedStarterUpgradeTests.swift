import CryptoKit
import Foundation
import GRDB
import StudioDomain
@testable import StudioData
import XCTest

final class ShippedStarterUpgradeTests: XCTestCase {
    // Both schemas use the 28 original classroom assets. Never read a learner's database or recordings.
    func testShippedV1ToV2KeepsEveryCompletedActivityWithoutInventingEvidence() throws {
        let fm = FileManager.default
        let repo = (0..<5).reduce(URL(fileURLWithPath: #filePath)) { url, _ in url.deletingLastPathComponent() }
        let current = repo.appendingPathComponent("ios/Resources/Courses/starter-en")
        let temp = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: temp, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: temp) }
        let old = temp.appendingPathComponent("actual-p3-pack")
        try fm.copyItem(at: current, to: old)
        let bytes = try Data(contentsOf: repo.appendingPathComponent("config/testing/starter-en-v1.json"))
        XCTAssertEqual(SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined(), "0a73f89021c38127d70ac309165af056e2193660ce4f030ef3af1a3f48b46b98")
        try bytes.write(to: old.appendingPathComponent("manifest.json"), options: .atomic)
        let dbFile = temp.appendingPathComponent("upgrade.sqlite")
        let db = try StudioDatabase(fileURL: dbFile)
        XCTAssertEqual(try db.importCoursePack(at: old), .installed)
        let original = try db.courseLessons()
        XCTAssertEqual(original.count, 5)
        XCTAssertEqual(original.flatMap(\.items).count, 35)
        for lesson in original {
            for item in lesson.items {
                try db.markCourseItemComplete(packID: lesson.packID, lessonID: lesson.id, itemID: item.id)
            }
        }
        XCTAssertEqual(try db.importCoursePack(at: current), .updated)
        XCTAssertEqual(try db.importCoursePack(at: current), .unchanged)
        let reopened = try StudioDatabase(readOnlyFileURL: dbFile)
        let upgraded = try reopened.courseCatalog()
        XCTAssertTrue(upgraded.issues.isEmpty)
        XCTAssertEqual(upgraded.lessons.count, original.count)
        for lesson in original {
            let next = try XCTUnwrap(upgraded.lessons.first(where: { $0.packID == lesson.packID && $0.id == lesson.id }))
            XCTAssertEqual(next.version, 2)
            XCTAssertTrue(next.items.allSatisfy { $0.mode != nil && $0.knowledgeIds?.isEmpty == false })
            XCTAssertEqual(try reopened.lessonProgress(packID: next.packID, lessonID: next.id), Set(lesson.items.map(\.id)))
        }
        XCTAssertEqual(try reopened.queue.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM events") }, 0)
    }
}
