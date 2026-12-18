import Foundation
import GRDB
import XCTest
@testable import LocalDataSpike

final class ProbeRepositoryTests: XCTestCase {
    // Every test operates on a distinct, on-disk, synthetic database.
    private func temporaryFile() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        addTeardownBlock { try FileManager.default.removeItem(at: dir) }
        return dir.appendingPathComponent("probe.sqlite")
    }

    func testCRUDRoundTripsTextAndDoesNotReuseDeletedID() throws {
        let repo = try ProbeRepository(fileURL: temporaryFile())
        let label = "Test 'cup'; on the desk."
        let id = try repo.create(label: label)
        XCTAssertEqual(try repo.row(id), ProbeRow(id: id, label: label, count: 0))
        try repo.rename(id, to: "desk")
        XCTAssertEqual(try repo.row(id)?.label, "desk")
        try repo.delete(id)
        XCTAssertNil(try repo.row(id))
        XCTAssertNotEqual(try repo.create(label: "next"), id)
    }

    func testUnknownRecordIsNotReportedAsUpdatedOrDeleted() throws {
        let repo = try ProbeRepository(fileURL: temporaryFile())
        XCTAssertNil(try repo.row(404))
        XCTAssertThrowsError(try repo.rename(404, to: "test")) { XCTAssertEqual($0 as? ProbeError, .notFound) }
        XCTAssertThrowsError(try repo.delete(404)) { XCTAssertEqual($0 as? ProbeError, .notFound) }
        XCTAssertThrowsError(try repo.increment(404)) { XCTAssertEqual($0 as? ProbeError, .notFound) }
    }

    func testReopenOnDiskPreservesUpdatesAndDeletion() throws {
        let file = try temporaryFile()
        let survivor: Int64
        let removed: Int64
        do {
            let first = try ProbeRepository(fileURL: file)
            survivor = try first.create(label: "cup")
            try first.increment(survivor)
            removed = try first.create(label: "remove")
            try first.delete(removed)
        }
        let reopened = try ProbeRepository(fileURL: file)
        XCTAssertEqual(try reopened.row(survivor), ProbeRow(id: survivor, label: "cup", count: 1))
        XCTAssertNil(try reopened.row(removed))
    }

    func testOpensHistoricalV1WithoutLosingTextAndMigratesOnlyOnce() throws {
        let file = try temporaryFile()
        do {
            // A frozen old schema independent of the current migrator (not a self-fulfilling fixture).
            let old = try DatabaseQueue(path: file.path)
            var v1 = DatabaseMigrator()
            v1.registerMigration("probe-v1") { db in
                try db.execute(sql: "CREATE TABLE probe (id INTEGER PRIMARY KEY AUTOINCREMENT, label TEXT NOT NULL)")
            }
            try v1.migrate(old)
            try old.write { db in
                try db.execute(sql: "INSERT INTO probe (id,label) VALUES (17, 'old text')")
            }
        }
        do {
            let first = try ProbeRepository(fileURL: file)
            XCTAssertEqual(try first.row(17), ProbeRow(id: 17, label: "old text", count: 0))
            try first.increment(17)
        }
        let later = try ProbeRepository(fileURL: file)
        XCTAssertEqual(try later.row(17), ProbeRow(id: 17, label: "old text", count: 1))
    }

    func testFailedMigrationRollsBackItsWritesAndSchemaChange() throws {
        enum Injected: Error { case abort }
        let file = try temporaryFile()
        do {
            let dbq = try DatabaseQueue(path: file.path)
            var migrator = ProbeRepository.makeMigrator()
            try migrator.migrate(dbq)
            try dbq.write { try $0.execute(sql: "INSERT INTO probe (id,label) VALUES (1, 'original')") }
            migrator.registerMigration("probe-broken") { db in
                try db.execute(sql: "UPDATE probe SET label = 'uncommitted'")
                try db.execute(sql: "CREATE TABLE abandoned (value INTEGER)")
                throw Injected.abort
            }
            XCTAssertThrowsError(try migrator.migrate(dbq)) { XCTAssertTrue($0 is Injected) }
            try dbq.read { db in
                XCTAssertFalse(try db.tableExists("abandoned"))
                XCTAssertEqual(try String.fetchAll(db, sql: "SELECT identifier FROM grdb_migrations ORDER BY identifier"),
                               ["probe-v1", "probe-v2"])
            }
        }
        let reopened = try ProbeRepository(fileURL: file)
        XCTAssertEqual(try reopened.row(1)?.label, "original")
    }

    func testNewerSchemaIsRejectedWithoutResettingRows() throws {
        let file = try temporaryFile()
        do {
            let dbq = try DatabaseQueue(path: file.path)
            var future = ProbeRepository.makeMigrator()
            future.registerMigration("probe-future") { db in
                try db.execute(sql: "INSERT INTO probe (id,label) VALUES (1, 'future')")
            }
            try future.migrate(dbq)
        }
        XCTAssertThrowsError(try ProbeRepository(fileURL: file)) { XCTAssertEqual($0 as? ProbeError, .unknownSchema) }
        let check = try DatabaseQueue(path: file.path)
        XCTAssertEqual(try check.read { try String.fetchOne($0, sql: "SELECT label FROM probe WHERE id=1") }, "future")
    }

    @MainActor
    func testConcurrentWritersDoNotLoseUpdates() async throws {
        let repo = try ProbeRepository(fileURL: temporaryFile())
        let id = try repo.create(label: "serial")
        try await withThrowingTaskGroup(of: Void.self) { group in
            for _ in 0..<32 {
                group.addTask {
                    for _ in 0..<4 { try repo.increment(id) }
                }
            }
            try await group.waitForAll()
        }
        XCTAssertEqual(try repo.row(id)?.count, 128)
    }
}
