import Foundation
import GRDB
import StudioDomain
@testable import StudioData
import XCTest

/// Uses only an empty unique temporary directory and frozen synthetic old files.
final class PersonalKnowledgeStoreTests: XCTestCase {
    private func file() throws -> URL {
        let dir=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:false)
        addTeardownBlock { try FileManager.default.removeItem(at:dir) }
        return dir.appendingPathComponent("studio.sqlite")
    }
    private func seed(_ url: URL) throws {
        let root=(0..<5).reduce(URL(fileURLWithPath:#filePath)) { p,_ in p.deletingLastPathComponent() }
        let q=try DatabaseQueue(path:url.path)
        for n in ["listening-v4-state.sql","personal-knowledge-v5-extension.sql"] {
            let sql=try String(contentsOf:root.appendingPathComponent("config/testing").appendingPathComponent(n),encoding:.utf8)
            try q.write { try $0.execute(sql:sql) }
        }
        try q.close()
    }
    private func card(_ id: UUID=UUID(), text:String="cup", rev:Int=0) -> PersonalKnowledgeRecord {
        PersonalKnowledgeRecord(id:id,title:text,explanation:"fixture",word:"cup",courseID:"room",
                                courseVersion:"3",sceneID:"desk",createdSeconds:5,
                                modifiedSeconds:5+Double(rev),revision:rev)
    }
    private func version(_ store: StudioDatabase) throws -> Int? {
        try store.queue.read { try Int.fetchOne($0,sql:"PRAGMA user_version") }
    }

    func testV5UpgradePreservesLegacyInventory() throws {
        let url=try file();try seed(url)
        let sentinel=url.deletingLastPathComponent().appendingPathComponent("synthetic-p0-original.bin")
        let bytes=Data([0x10,0x20,0x30]);try bytes.write(to:sentinel)
        let db=try StudioDatabase(fileURL:url,courseOnly:true)
        XCTAssertEqual(try version(db),5)
        XCTAssertThrowsError(try db.personalKnowledgeSnapshot())
        let old=try XCTUnwrap(db.listeningLoad())
        try db.enablePersonalKnowledge()
        XCTAssertEqual(try version(db),6)
        XCTAssertTrue(try db.personalKnowledgeSnapshot().cards.isEmpty)
        XCTAssertEqual(try StudioDatabase(readOnlyFileURL:url).listeningLoad(),old)
        try db.queue.read { c in
            XCTAssertEqual(try String.fetchOne(c,sql:"SELECT note FROM userMetadata"),"preserve")
            XCTAssertEqual(try String.fetchOne(c,sql:"SELECT displayName FROM profiles WHERE id='local-owner'"),"Existing")
            XCTAssertEqual(try String.fetchOne(c,sql:"SELECT relativePath FROM audioAssets WHERE captureID='copied-source'"),
                           "Audio/practice/f0000000-0000-4000-b000-000000000001.wav")
            XCTAssertEqual(try String.fetchOne(c,sql:"SELECT captureID FROM userSyntheticRecordingLink"),"copied-source")
            XCTAssertEqual(try Int.fetchOne(c,sql:"SELECT completedAt FROM offlineCompletions"),125)
            XCTAssertEqual(try Int.fetchOne(c,sql:"SELECT SUM(creditRule) FROM listeningFacts"),1)
            XCTAssertEqual(try Int.fetchOne(c,sql:"SELECT COUNT(*) FROM grdb_migrations"),6)
            XCTAssertNil(try Row.fetchOne(c,sql:"PRAGMA foreign_key_check"))
        }
        XCTAssertEqual(try Data(contentsOf:sentinel),bytes)
    }

    func testReceiptAndEditsSurviveReopen() throws {
        let url=try file(), s=UUID(), zero=UUID()
        let a=try StudioDatabase(fileURL:url), c=card(), edited=card(c.id,text:"my edit",rev:1)
        let initial=try a.personalKnowledgeSnapshot()
        try a.commitPersonalKnowledge(from:initial,cards:[c.id:c],receipts:[s])
        var prior=try a.personalKnowledgeSnapshot()
        try a.commitPersonalKnowledge(from:prior,cards:[c.id:edited],receipts:prior.receipts)
        let b=try StudioDatabase(fileURL:url)
        prior=try b.personalKnowledgeSnapshot()
        XCTAssertEqual(prior.cards[c.id],edited);XCTAssertEqual(prior.receipts,[s])
        try b.commitPersonalKnowledge(from:prior,cards:[:],receipts:prior.receipts)
        let deleted=try b.personalKnowledgeSnapshot()
        XCTAssertTrue(deleted.cards.isEmpty);XCTAssertEqual(deleted.receipts,[s])
        try b.commitPersonalKnowledge(from:deleted,cards:[:],receipts:[s,zero])
        let fresh=try StudioDatabase(readOnlyFileURL:url).personalKnowledgeSnapshot()
        XCTAssertEqual(fresh.receipts,[s,zero]);XCTAssertTrue(fresh.cards.isEmpty)
        // A previous handle's late write is refused, never resurrecting a deleted card.
        XCTAssertThrowsError(try a.commitPersonalKnowledge(from:initial,cards:[c.id:c],receipts:[s]))
        XCTAssertTrue(try a.personalKnowledgeSnapshot().cards.isEmpty)
    }

    func testReleasedIssuerSnapshotCannotMutateReopenedOrUnrelatedStore() throws {
        let original=try file(), other=try file()
        let old: PersonalKnowledgeSnapshot
        weak var released: StudioDatabase?
        do {
            let issuer=try StudioDatabase(fileURL:original)
            released=issuer
            old=try issuer.personalKnowledgeSnapshot()
        }
        // Keeping a pending UI operation alive must not retain its original writer.
        XCTAssertNil(released)
        let c=card(), r=UUID()
        for destination in [original,other] {
            let writer=try StudioDatabase(fileURL:destination)
            let own=try writer.personalKnowledgeSnapshot()
            XCTAssertEqual(own.generation,old.generation)
            XCTAssertEqual(own.cards,old.cards)
            XCTAssertEqual(own.receipts,old.receipts)
            // Both match profile, generation and content; only the issuing instance differs.
            XCTAssertThrowsError(try writer.commitPersonalKnowledge(from:old,cards:[c.id:c],receipts:[r])) {
                XCTAssertEqual($0 as? StoreError,.invalidInput)
            }
            let after=try writer.personalKnowledgeSnapshot()
            XCTAssertEqual(after.generation,own.generation)
            XCTAssertEqual(after.cards,own.cards)
            XCTAssertEqual(after.receipts,own.receipts)
            // Positive control: same data and mutation, but an authentic local snapshot.
            try writer.commitPersonalKnowledge(from:own,cards:[c.id:c],receipts:[r])
            let fresh=try writer.personalKnowledgeSnapshot()
            XCTAssertEqual(fresh.cards[c.id],c)
            XCTAssertEqual(fresh.receipts,[r])
        }
    }

    func testProfileIsolationAndConflictingWriters() throws {
        let url=try file();try seed(url)
        let a=try StudioDatabase(fileURL:url), b=try StudioDatabase(fileURL:url), c=card(), receipt=UUID()
        let stale=try b.personalKnowledgeSnapshot(), base=try a.personalKnowledgeSnapshot()
        try a.commitPersonalKnowledge(from:base,cards:[c.id:c],receipts:[receipt])
        XCTAssertThrowsError(try b.commitPersonalKnowledge(from:stale,cards:[c.id:c],receipts:[UUID()])) {
            XCTAssertEqual($0 as? StoreError,.conflict)
        }
        let second=try a.personalKnowledgeSnapshot(owner:"second-fixture")
        XCTAssertTrue(second.cards.isEmpty);XCTAssertTrue(second.receipts.isEmpty)
        let other=card(c.id,text:"another meaning")
        try a.commitPersonalKnowledge(owner:"second-fixture",from:second,cards:[c.id:other],receipts:[receipt])
        XCTAssertEqual(try a.personalKnowledgeSnapshot(owner:"second-fixture").cards[c.id],other)
        XCTAssertEqual(try a.personalKnowledgeSnapshot().cards[c.id],c)
        XCTAssertThrowsError(try a.commitPersonalKnowledge(from:second,cards:[:],receipts:[receipt]))
    }

    func testRollbackOnInvalidBatchAndCorruptRefusal() throws {
        let url=try file(), db=try StudioDatabase(fileURL:url), receipt=UUID(), keep=card()
        let before=try db.personalKnowledgeSnapshot()
        let special=card(text:"reject this fixture")
        // Force the *second-layer storage write* to fail after claiming the generation and receipt.
        try db.queue.write { try $0.execute(sql:"""
            CREATE TRIGGER fixtureWriteFailure BEFORE INSERT ON personalAICards
            WHEN NEW.title='reject this fixture' BEGIN SELECT RAISE(ABORT,'fixture'); END
            """) }
        XCTAssertThrowsError(try db.commitPersonalKnowledge(from:before,cards:[special.id:special,keep.id:keep],receipts:[receipt]))
        let after=try db.personalKnowledgeSnapshot()
        XCTAssertEqual(after.generation,before.generation);XCTAssertTrue(after.receipts.isEmpty);XCTAssertTrue(after.cards.isEmpty)
        XCTAssertThrowsError(try StudioDatabase(fileURL:url))  // unexpected trigger rejected on open
        try db.queue.write { try $0.execute(sql:"DROP TRIGGER fixtureWriteFailure") }
        try db.commitPersonalKnowledge(from:after,cards:[keep.id:keep],receipts:[receipt])
        try db.queue.write { try $0.execute(sql:"PRAGMA user_version=99") }
        let readBefore=try Data(contentsOf:url)
        XCTAssertThrowsError(try StudioDatabase(fileURL:url,courseOnly:true))
        XCTAssertEqual(try Data(contentsOf:url),readBefore)
    }

    func testCourseOnlyStillWorksAfterFailedUpgrade() throws {
        let url=try file();try seed(url)
        let db=try StudioDatabase(fileURL:url,courseOnly:true)
        try db.queue.write { try $0.execute(sql:"CREATE TABLE personalAIReceipts(userValue TEXT); INSERT INTO personalAIReceipts VALUES('keep')") }
        XCTAssertThrowsError(try db.enablePersonalKnowledge())
        XCTAssertEqual(try version(db),5)
        try db.queue.read { c in
            XCTAssertEqual(try String.fetchOne(c,sql:"SELECT userValue FROM personalAIReceipts"),"keep")
            XCTAssertFalse(try c.tableExists("personalAIHeads"));XCTAssertFalse(try c.tableExists("personalAICards"))
            XCTAssertEqual(try Int.fetchOne(c,sql:"SELECT count(*) FROM grdb_migrations"),5)
        }
        XCTAssertThrowsError(try db.personalKnowledgeSnapshot())
        let old=try XCTUnwrap(db.listeningLoad())
        XCTAssertEqual(try db.listeningSave(expected:old.revision,sessionID:old.sessionID,courseVersion:old.courseVersion,
                                          payload:Data([0x5a]),facts:[]),2)
        let reopened=try StudioDatabase(fileURL:url,courseOnly:true)
        XCTAssertEqual(try reopened.listeningLoad()?.payload,Data([0x5a]))
        XCTAssertEqual(try version(reopened),5)
    }

    #if os(macOS)
    func testFreshProcessReadsCommittedKnowledgeOffline() throws {
        let url=try file(), receipt=UUID(), value=card()
        do {
            let writer=try StudioDatabase(fileURL:url)
            try writer.commitPersonalKnowledge(from:writer.personalKnowledgeSnapshot(),cards:[value.id:value],receipts:[receipt])
        }
        // This process neither links StudioData nor migrates anything. Fresh
        // sqlite reads committed bytes, not an in-memory repository or queue cache.
        let proc=Process(), pipe=Pipe()
        proc.executableURL=URL(fileURLWithPath:"/usr/bin/sqlite3")
        proc.arguments=["-readonly","-batch","-noheader",url.path,
            "SELECT title FROM personalAICards WHERE profileID='local-owner'; SELECT sessionID FROM personalAIReceipts WHERE profileID='local-owner'; PRAGMA user_version;"]
        proc.standardOutput=pipe
        try proc.run()
        let output=pipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        XCTAssertEqual(proc.terminationStatus,0)
        XCTAssertEqual(String(decoding:output,as:UTF8.self),"cup\n"+receipt.uuidString+"\n6\n")
        let reader=try StudioDatabase(readOnlyFileURL:url)
        XCTAssertEqual(try reader.personalKnowledgeSnapshot().cards[value.id],value)
    }
    #endif
}
