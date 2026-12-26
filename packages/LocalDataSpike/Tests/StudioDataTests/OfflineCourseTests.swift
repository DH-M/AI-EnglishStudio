import Foundation
import CryptoKit
import GRDB
import StudioDomain
@testable import StudioData
import XCTest

final class OfflineCourseTests: XCTestCase {
    private typealias JSON = [String: Any]
    private let fm = FileManager.default
    private func paths() throws -> (URL, URL) {
        let dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let pack = dir.appendingPathComponent("pack", isDirectory: true)
        try fm.createDirectory(at: pack, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: dir) }
        return (pack, dir.appendingPathComponent("studio.sqlite"))
    }
    // Synthetic, repository-owned 1x1 PNG. No microphone or personal media in this suite.
    private var png: Data { Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+Xz5kAAAAASUVORK5CYII=")! }
    private func item(_ id: String) -> JSON {
        ["id": id, "kind": "visual", "english": "a lamp", "helpZH": "灯", "imageID": "sketch"]
    }
    private func make(version: Int = 1, items: [JSON]? = nil, aliases: [[String: String]] = []) -> JSON {
        let digest = SHA256.hash(data: png).map { String(format: "%02x", $0) }.joined()
        return ["schemaVersion": 1, "version": version, "id": "starter", "title":"Starter", "language":"en", "accent":"en-US", "level":"L1", "sourceID":"owned",
                "sources": [["id":"owned","creator":"Fixture","license":"original","origin":"Native test artwork"]],
                "assets": [["id":"sketch","path":"art.png","kind":"image","sha256":digest,"sourceID":"owned"]],
                "lessons": [["id":"first","sceneID":"room","sceneTitle":"My Room","title":"Look","items":items ?? [item("look")]]],
                "itemAliases": aliases]
    }
    private func put(_ m: JSON, at pack: URL, media: Bool = true) throws {
        try JSONSerialization.data(withJSONObject: m, options: [.sortedKeys]).write(to: pack.appendingPathComponent("manifest.json"), options: .atomic)
        if media { try png.write(to: pack.appendingPathComponent("art.png"), options: .atomic) }
    }
    private func progress(_ db: StudioDatabase) throws -> Set<String> { try db.lessonProgress(packID: "starter",lessonID: "first") }
    private func complete(_ db: StudioDatabase, _ id: String) throws { try db.markCourseItemComplete(packID: "starter",lessonID: "first",itemID: id) }
    private func alias(_ from: String, _ to: String) -> [String: String] {
        ["fromLesson":"first","fromItem":from,"toLesson":"first","toItem":to]
    }

    func testImportDuplicateAndOfflineRead() throws {
        let (root, file) = try paths()
        let db: any OfflineCourseRepository = try StudioDatabase(fileURL: file)
        var manifest = make(); manifest["futureOptionalMetadata"] = ["v":5]
        try put(manifest, at: root)
        XCTAssertEqual(try db.importCoursePack(at: root), .installed)
        XCTAssertEqual(try db.importCoursePack(at: root), .unchanged)
        // Source folder can disappear; actual learner reopens the persistent library, not the authored folder.
        try fm.removeItem(at: root)
        let offline = try StudioDatabase(readOnlyFileURL: file)
        let lessons = try offline.courseLessons()
        XCTAssertEqual(lessons.map(\.title), ["Look"]); XCTAssertEqual(lessons.first?.accent, "en-US")
        XCTAssertEqual(lessons.first?.items.first?.english, "a lamp")
        XCTAssertEqual(try offline.courseAsset(packID:"starter",id:"sketch").data, png)
        XCTAssertThrowsError(try offline.courseAsset(packID:"missing",id:"sketch"))
    }

    func testInvalidMediaAndQuizAreAtomic() throws {
        let (root, file) = try paths(), db = try StudioDatabase(fileURL: file)
        try put(make(), at: root); try db.importCoursePack(at: root); try complete(db,"look")
        var q = item("quiz"); q["options"] = ["bed","BED"]; q["prompt"] = "Choose."; q["answer"] = "bed"
        try put(make(version:2,items:[q]), at:root)
        XCTAssertThrowsError(try db.importCoursePack(at:root)) { error in
            XCTAssertEqual((error as? CoursePackIssue)?.location, "starter/room/first/quiz")
        }
        var future = make(version:2); future["schemaVersion"] = 9; try put(future, at:root)
        XCTAssertThrowsError(try db.importCoursePack(at:root))
        var rights = make(version:2)
        rights["sources"] = [["id":"owned","creator":"Fixture","license":"unknown","origin":"unspecified"]]
        try put(rights,at:root)
        XCTAssertThrowsError(try db.importCoursePack(at:root)) { XCTAssertEqual(($0 as? CoursePackIssue)?.location,"starter.sources[0]") }
        var broken = item("bad"); broken["audioID"]="sketch"
        try put(make(version:2,items:[broken]), at:root)
        XCTAssertThrowsError(try db.importCoursePack(at:root))
        let original = make(version:2)
        for path in ["../outside.png","/absolute.png","https://remote/x.png","folder\\x.png","missing.png","alias.png"] {
            var m = original
            var index = try XCTUnwrap(m["assets"] as? [[String:String]])
            index[0]["path"] = path; m["assets"] = index
            try put(m,at:root)
            if path == "alias.png" {
                try fm.createSymbolicLink(at:root.appendingPathComponent(path), withDestinationURL:root.appendingPathComponent("art.png"))
            }
            XCTAssertThrowsError(try db.importCoursePack(at:root), "Rejected fixture expected")
        }
        try put(original,at:root); try Data("not PNG".utf8).write(to:root.appendingPathComponent("art.png"))
        XCTAssertThrowsError(try db.importCoursePack(at:root))
        XCTAssertEqual(try db.courseAsset(packID:"starter",id:"sketch").data, png)
        XCTAssertEqual(try progress(db), ["look"])
    }

    func testUpdateRetiresAndMapsProgress() throws {
        let (root,file) = try paths(), db = try StudioDatabase(fileURL:file)
        try put(make(items:[item("look"),item("gone"),item("same")]),at:root); try db.importCoursePack(at:root)
        for id in ["look","look","gone","same"] { try complete(db,id) }
        try put(make(version:2,items:[item("see"),item("same"),item("new")],aliases:[alias("look","see")]),at:root)
        XCTAssertEqual(try db.importCoursePack(at:root), .updated)
        XCTAssertEqual(try progress(db), ["see","same"])
        XCTAssertThrowsError(try complete(db,"gone")); XCTAssertThrowsError(try complete(db,"look"))
        try put(make(version:3,items:[item("see"),item("gone"),item("same")]),at:root)
        try db.importCoursePack(at:root)
        XCTAssertEqual(try progress(StudioDatabase(readOnlyFileURL:file)), ["see","gone","same"])
        XCTAssertEqual(try db.queue.read { try Int.fetchOne($0,sql:"SELECT COUNT(*) FROM offlineCompletions") }, 3)
    }

    func testVersionConflictAndRollback() throws {
        let (root,file) = try paths(), db = try StudioDatabase(fileURL:file)
        try put(make(version:2,items:[item("a"),item("b")]),at:root); try db.importCoursePack(at:root); try complete(db,"a")
        try put(make(version:1),at:root)
        XCTAssertThrowsError(try db.importCoursePack(at:root)) { XCTAssertEqual(($0 as? CoursePackIssue)?.code,"downgrade") }
        try put(make(version:2,items:[item("new")]),at:root)
        XCTAssertThrowsError(try db.importCoursePack(at:root))
        try put(make(version:4,items:[item("new")]),at:root)
        XCTAssertThrowsError(try db.importCoursePack(at:root)) { XCTAssertEqual(($0 as? CoursePackIssue)?.code,"missing intermediate release") }
        try put(make(version:3,items:[item("new")],aliases:[alias("typo","new")]),at:root)
        XCTAssertThrowsError(try db.importCoursePack(at:root)) { XCTAssertEqual(($0 as? CoursePackIssue)?.code,"rename source does not exist") }
        // Both identities already exist: merging A into B is not a rename. The conflict occurs
        // AFTER new manifest/media have been written and old keys deactivated in the transaction.
        try put(make(version:3,items:[item("fresh"),item("b")],aliases:[alias("a","b")]),at:root)
        XCTAssertThrowsError(try db.importCoursePack(at:root)) { XCTAssertEqual(($0 as? CoursePackIssue)?.code,"rename collides with an existing item") }
        let again = try StudioDatabase(fileURL:file)
        XCTAssertEqual(try again.courseLessons().first?.items.map(\.id), ["a","b"])
        XCTAssertEqual(try progress(again), ["a"])
        XCTAssertEqual(try again.courseAsset(packID:"starter",id:"sketch").data,png)
        XCTAssertThrowsError(try complete(again,"fresh"))
        try put(make(version:2,items:[item("a"),item("b")]),at:root); XCTAssertEqual(try again.importCoursePack(at:root), .unchanged)
    }

    func testP2MigrationPreservesExistingData() throws {
        let (root,file) = try paths()
        do {
            var cfg = Configuration(); cfg.foreignKeysEnabled = true
            let old = try DatabaseQueue(path:file.path,configuration:cfg)
            try StudioSchema.migrator().migrate(old,upTo:"studio-v2-learning")
            try old.write { db in
                try db.execute(sql:"""
                    INSERT INTO profiles VALUES('p2-owner','Fixture','','en-US',1,1);
                    INSERT INTO captures VALUES('p2-original','p2-owner','text','keep original',1,1);
                    """)
            }
            XCTAssertEqual(try old.read { try Int.fetchOne($0,sql:"PRAGMA user_version") },2)
        }
        let ro = try StudioDatabase(readOnlyFileURL:file)
        XCTAssertEqual(try ro.captureRecord(id:"p2-original")?.rawText,"keep original")
        let upgraded = try StudioDatabase(fileURL:file,courseOnly:true)
        try put(make(),at:root); try upgraded.importCoursePack(at:root); try complete(upgraded,"look")
        XCTAssertEqual(try upgraded.captureRecord(id:"p2-original")?.profileID,"p2-owner")
        XCTAssertEqual(try upgraded.captureRecord(id:"p2-original")?.rawText,"keep original")
        XCTAssertEqual(try upgraded.queue.read { try Int.fetchOne($0,sql:"PRAGMA user_version") },5)
        XCTAssertTrue(try upgraded.queue.read { try Row.fetchAll($0,sql:"PRAGMA foreign_key_check").isEmpty })
    }
}
