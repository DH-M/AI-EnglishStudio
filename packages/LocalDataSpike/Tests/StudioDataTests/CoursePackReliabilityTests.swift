import Foundation
import GRDB
import StudioDomain
@testable import StudioData
import XCTest

final class CoursePackReliabilityTests: XCTestCase {
    private let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+Xz5kAAAAASUVORK5CYII=")!

    private func store() throws -> (StudioDatabase, URL) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: dir) }
        return (try StudioDatabase(fileURL: dir.appendingPathComponent("fixture.sqlite")), dir)
    }

    private func author(_ path: URL, pack: String, version: Int, item: String, renaming old: String? = nil) throws -> URL {
        let root = path.appendingPathComponent(pack, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        var assets: [[String:String]] = []
        for id in ["picture", "spare"] {
            let leaf = id + ".png"
            assets.append(["id":id,"path":leaf,"kind":"image","sha256":CheckedPack.hash(png),"sourceID":"owned"])
            try png.write(to: root.appendingPathComponent(leaf), options: .atomic)
        }
        let aliases: [[String:String]] = old.map { [["fromLesson":"scene","fromItem":$0,"toLesson":"scene","toItem":item]] } ?? []
        let manifest: [String:Any] = [
            "schemaVersion":1,"version":version,"id":pack,"title":"Reliability","language":"en","accent":"en-US","level":"L1","sourceID":"owned",
            "sources":[["id":"owned","creator":"Fixture","license":"original","origin":"Synthetic test"]],
            "assets":assets,"itemAliases":aliases,
            "lessons":[["id":"scene","sceneID":"room","sceneTitle":"Room","title":"Look",
                        "items":[["id":item,"kind":"visual","english":"a lamp","helpZH":"Lamp","imageID":"picture"]]]]
        ]
        try JSONSerialization.data(withJSONObject: manifest, options: .sortedKeys).write(to: root.appendingPathComponent("manifest.json"), options: .atomic)
        return root
    }

    func testCorruptPackIsolationAndExactVersionRepairKeepProgress() throws {
        let (db, dir) = try store()
        let bad = try author(dir, pack: "affected", version: 1, item: "look")
        try db.importCoursePack(at: bad)
        try db.importCoursePack(at: author(dir, pack: "healthy", version: 1, item: "look"))
        try db.markCourseItemComplete(packID: "affected", lessonID: "scene", itemID: "look")
        let token = try db.queue.read { try String.fetchOne($0, sql: "SELECT token FROM offlineCompletions WHERE packID='affected'") }
        XCTAssertNotNil(token)
        try db.queue.write { conn in
            try conn.execute(sql: """
                UPDATE offlinePacks SET manifest=X'7B7D' WHERE id='affected';
                DELETE FROM offlineMedia WHERE packID='affected' AND id='picture';
                UPDATE offlineMedia SET payload=X'FF' WHERE packID='affected' AND id='spare';
                CREATE TRIGGER leave_healthy_course BEFORE UPDATE ON offlineMedia WHEN OLD.packID='healthy'
                BEGIN SELECT RAISE(ABORT,'healthy course must not be rewritten'); END;
                """)
        }
        let isolated = try db.courseCatalog()
        XCTAssertEqual(isolated.lessons.map(\.packID), ["healthy"])
        XCTAssertEqual(isolated.issues, [CoursePackIssue("installed course unavailable", "affected")])
        XCTAssertEqual(try db.courseAsset(packID: "healthy", id: "picture").data, png)
        XCTAssertThrowsError(try db.courseAsset(packID: "affected", id: "spare"))
        // Same version but different manifest must not authorize a write to the installed pack.
        XCTAssertThrowsError(try db.importCoursePack(at: author(dir, pack: "affected", version: 1, item: "fake"))) {
            XCTAssertEqual(($0 as? CoursePackIssue)?.code, "same version has different contents")
        }
        _ = try author(dir, pack: "affected", version: 1, item: "look")
        // A damaged source file cannot authorize even a matching manifest to repair only part of a pack.
        try Data([0xff]).write(to: bad.appendingPathComponent("picture.png"))
        XCTAssertThrowsError(try db.importCoursePack(at: bad))
        XCTAssertEqual(try db.courseCatalog().issues.map(\.location), ["affected"])
        _ = try author(dir, pack: "affected", version: 1, item: "look")
        XCTAssertEqual(try db.importCoursePack(at: bad), .repaired)
        XCTAssertEqual(try db.courseCatalog().lessons.map(\.packID), ["affected", "healthy"])
        XCTAssertTrue(try db.courseCatalog().issues.isEmpty)
        XCTAssertEqual(try db.courseAsset(packID: "affected", id: "picture").data, png)
        XCTAssertEqual(try db.courseAsset(packID: "affected", id: "spare").data, png)
        XCTAssertEqual(try db.lessonProgress(packID: "affected", lessonID: "scene"), ["look"])
        XCTAssertEqual(try db.queue.read { try String.fetchOne($0, sql: "SELECT token FROM offlineCompletions WHERE packID='affected'") }, token)
        XCTAssertEqual(try db.importCoursePack(at: bad), .unchanged)
    }

    func testMediaCorruptionFailsLocallyAndRepairLeavesHealthyBlobUntouched() throws {
        let (db, dir) = try store()
        let root = try author(dir, pack: "local", version: 1, item: "look")
        try db.importCoursePack(at: root)
        try db.queue.write { conn in
            try conn.execute(sql: """
                UPDATE offlineMedia SET payload=X'FF' WHERE packID='local' AND id='picture';
                CREATE TRIGGER leave_healthy_blob BEFORE UPDATE ON offlineMedia WHEN OLD.id='spare'
                BEGIN SELECT RAISE(ABORT,'healthy media must not be rewritten'); END;
                """)
        }
        XCTAssertEqual(try db.courseLessons().map(\.packID), ["local"])
        XCTAssertThrowsError(try db.courseAsset(packID: "local", id: "picture"))
        XCTAssertEqual(try db.courseAsset(packID: "local", id: "spare").data, png)
        XCTAssertEqual(try db.importCoursePack(at: root), .repaired)
        try db.queue.write { conn in
            try conn.execute(sql: "DELETE FROM offlineMedia WHERE packID='local' AND id='picture'")
        }
        XCTAssertEqual(try db.courseCatalog().issues, [CoursePackIssue("installed course media unavailable","local")])
        XCTAssertEqual(try db.courseLessons().map(\.packID), ["local"])
        XCTAssertEqual(try db.importCoursePack(at: root), .repaired)
        XCTAssertEqual(try db.courseAsset(packID: "local", id: "picture").data, png)
        XCTAssertTrue(try db.courseCatalog().issues.isEmpty)
    }

    func testStopOnMissingIntermediateThenAdvanceThroughVersionChain() throws {
        let (db, dir) = try store()
        try db.importCoursePack(at: author(dir, pack: "local", version: 1, item: "start"))
        try db.markCourseItemComplete(packID: "local", lessonID: "scene", itemID: "start")
        XCTAssertThrowsError(try db.importCoursePack(at: author(dir, pack: "local", version: 3, item: "finish", renaming: "next"))) {
            XCTAssertEqual(($0 as? CoursePackIssue)?.code, "missing intermediate release")
        }
        XCTAssertEqual(try db.lessonProgress(packID: "local", lessonID: "scene"), ["start"])
        XCTAssertThrowsError(try db.importCoursePack(at: author(dir, pack: "local", version: 2, item: "next", renaming: "unknown"))) {
            XCTAssertEqual(($0 as? CoursePackIssue)?.code, "rename source does not exist")
        }
        // Another pack ID obtains its own keys and cannot attach its renamed item to local history.
        try db.importCoursePack(at: author(dir, pack: "foreign", version: 2, item: "next", renaming: "start"))
        XCTAssertTrue(try db.lessonProgress(packID: "foreign", lessonID: "scene").isEmpty)
        XCTAssertEqual(try db.importCoursePack(at: author(dir, pack: "local", version: 2, item: "next", renaming: "start")), .updated)
        XCTAssertEqual(try db.lessonProgress(packID: "local", lessonID: "scene"), ["next"])
        XCTAssertEqual(try db.importCoursePack(at: author(dir, pack: "local", version: 3, item: "finish", renaming: "next")), .updated)
        XCTAssertThrowsError(try db.importCoursePack(at: author(dir, pack: "local", version: 2, item: "next", renaming: "start"))) {
            XCTAssertEqual(($0 as? CoursePackIssue)?.code, "downgrade")
        }
        XCTAssertEqual(try db.lessonProgress(packID: "local", lessonID: "scene"), ["finish"])
        XCTAssertEqual(try db.queue.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM offlineCompletions") }, 1)
        XCTAssertTrue(try db.queue.read { try Row.fetchAll($0, sql: "PRAGMA foreign_key_check").isEmpty })
    }
}
