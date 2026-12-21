import Foundation
import XCTest
@testable import EnglishStudioSpike

final class P42SessionTests: XCTestCase {
    @MainActor
    private func sandbox(beforeWrite: (() throws -> Void)? = nil) throws -> P42Sandbox {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: root) }
        return P42Sandbox(file: root.appendingPathComponent("prototype.json"), beforeWrite: beforeWrite)
    }

    @MainActor
    private func heard(_ session: P42Session, slow: Bool = false, replay: Bool = false) throws {
        let token = try XCTUnwrap(session.playbackBegan(slow: slow, replay: replay))
        session.playbackFinished(token)
    }

    @MainActor
    func testOnlyCurrentFinishedPromptSupportsIndependentChoice() throws {
        let s = P42Session(store: try sandbox())
        let stale = try XCTUnwrap(s.playbackBegan())
        s.tap(.book)
        s.tap(.cup)
        XCTAssertEqual(s.snapshot.node, .findBook)
        XCTAssertEqual(s.snapshot.mistakes, 0)
        s.interrupt()
        s.playbackFinished(stale)
        XCTAssertFalse(s.snapshot.promptHeard)
        let failed = try XCTUnwrap(s.playbackBegan())
        s.playbackFailed(failed)
        s.playbackFinished(failed)
        s.backgroundTap()
        XCTAssertEqual(s.snapshot.mistakes, 0)
        XCTAssertFalse(s.snapshot.promptHeard)
        XCTAssertTrue(s.snapshot.results.isEmpty)

        let actual = try XCTUnwrap(s.playbackBegan())
        s.playbackFinished(stale)
        XCTAssertFalse(s.snapshot.promptHeard)
        s.playbackFinished(actual)
        let revision = s.snapshot.revision
        s.playbackFinished(actual)
        XCTAssertEqual(s.snapshot.revision, revision)
        s.tap(.book)
        XCTAssertEqual(s.snapshot.results.map(\.assessment), [.independentFirst])
        XCTAssertEqual(s.snapshot.node, .placeBook)
        XCTAssertFalse(s.snapshot.promptHeard)
        s.playbackFinished(actual)
        XCTAssertFalse(s.snapshot.promptHeard)
        XCTAssertNil(s.failure)
        try heard(s)
        try heard(s) // pressing the ordinary prompt twice is still a replay
        XCTAssertEqual(s.snapshot.hint, 1)
        s.drop(.book, on: .desk)
        XCTAssertEqual(s.snapshot.results.last?.assessment, .assisted)
    }

    @MainActor
    func testHintsExploreAndCorrectionPreserveAttemptHistory() throws {
        let db = try sandbox()
        let s = P42Session(store: db)
        try heard(s)
        s.tap(.cup)
        s.tap(.desk)
        s.correctMistap()
        s.correctMistap()
        XCTAssertEqual(s.snapshot.events.filter { $0.outcome == "correctedMistap" }.count, 1)
        XCTAssertEqual(s.snapshot.events.filter { $0.outcome == "wrongObject" }.count, 2)
        s.setExploring(true)
        s.inspect(.cup)
        s.tap(.book)
        XCTAssertEqual(s.snapshot.hint, 0)
        XCTAssertEqual(s.snapshot.node, .findBook)
        s.inspect(.book)
        XCTAssertEqual(s.snapshot.hint, 4)
        s.setExploring(false)
        XCTAssertEqual(s.snapshot.mistakes, 2)
        s.tap(.book)
        XCTAssertEqual(s.snapshot.results.last?.assessment, .assisted)
        XCTAssertFalse(s.snapshot.bookOnDesk)

        try heard(s)
        s.drop(.book, on: .cup)
        XCTAssertEqual(s.snapshot.hint, 3)
        XCTAssertFalse(s.snapshot.bookOnDesk)
        s.demonstrate()
        s.setExploring(true)
        let restored = P42Session(store: db)
        XCTAssertTrue(restored.snapshot.exploring)
        XCTAssertEqual(restored.snapshot.hint, 7)
        restored.setExploring(false)
        restored.drop(.book, on: .desk)
        XCTAssertEqual(restored.snapshot.results.last?.assessment, .afterDemo)
        XCTAssertTrue(restored.snapshot.bookOnDesk)

        restored.restartPractice()
        try heard(restored)
        restored.tap(.cup)
        restored.correctMistap()
        restored.tap(.book)
        XCTAssertEqual(restored.snapshot.results.last?.assessment, .afterRetry)
        XCTAssertEqual(restored.snapshot.results.count, 3)

        restored.setHint(5)
        restored.hideHint()
        let hidden = P42Session(store: db)
        XCTAssertEqual(hidden.snapshot.events.last?.operation, .hideHint)
        XCTAssertEqual(hidden.snapshot.hint, 5)
        try heard(hidden)
        hidden.drop(.book, on: .desk)
        XCTAssertEqual(hidden.snapshot.results.last?.assessment, .assisted)
    }

    @MainActor
    func testDragAndTapUseSameSettlementAndRestore() throws {
        for dragging in [false, true] {
            let db = try sandbox()
            let s = P42Session(store: db)
            s.skip()
            XCTAssertEqual(s.snapshot.node, .placeBook)
            XCTAssertTrue(s.snapshot.results.isEmpty)
            try heard(s)
            s.drop(.book, on: nil)
            s.backgroundTap()
            XCTAssertEqual(s.snapshot.mistakes, 0)
            XCTAssertFalse(s.snapshot.bookOnDesk)
            if dragging {
                s.drop(.book, on: .desk)
            } else {
                s.tap(.book)
                XCTAssertEqual(s.snapshot.selection, .book)
                s.tap(.desk)
            }
            XCTAssertEqual(s.snapshot.node, .finished)
            XCTAssertTrue(s.snapshot.bookOnDesk)
            XCTAssertEqual(s.snapshot.results.map(\.assessment), [.independentFirst])
            let stable = s.snapshot
            s.tap(.desk)
            s.drop(.book, on: .desk)
            XCTAssertEqual(s.snapshot, stable)
            let reopened = P42Session(store: db)
            XCTAssertEqual(reopened.snapshot, stable)
            XCTAssertNil(reopened.snapshot.pendingAudio)
            XCTAssertEqual(reopened.snapshot.events.last?.beforeDesk, false)
            XCTAssertEqual(reopened.snapshot.events.last?.afterDesk, true)
        }
    }

    @MainActor
    func testFailedSaveRetriesAtomicallyAndConflictsNeverOverwrite() throws {
        var reject = false
        let db = try sandbox { if reject { throw P42Sandbox.Failure.unavailable } }
        let s = P42Session(store: db)
        reject = true
        XCTAssertNil(s.playbackBegan())
        XCTAssertNotNil(s.failure)
        XCTAssertNil(try db.load())
        s.reloadSaved()
        XCTAssertNil(s.failure)
        reject = false
        s.skip()
        XCTAssertEqual(s.snapshot.node, .placeBook)
        try heard(s)
        let old = s.snapshot
        reject = true
        s.drop(.book, on: .desk)
        XCTAssertNotNil(s.failure)
        XCTAssertEqual(s.snapshot, old)
        XCTAssertEqual(try db.load(), old)
        reject = false
        s.retrySave()
        XCTAssertNil(s.failure)
        let saved = s.snapshot
        XCTAssertEqual(saved.node, .finished)
        XCTAssertTrue(saved.bookOnDesk)
        XCTAssertEqual(saved.results.count, 1)
        let event = try XCTUnwrap(saved.events.last)
        XCTAssertEqual(try db.commit(saved, from: old, event: event), saved)
        let collision = P42Receipt(id: event.id, session: event.session, node: event.node, operation: event.operation,
                                   occurredAt: event.occurredAt.addingTimeInterval(1), timeZoneIdentifier: event.timeZoneIdentifier,
                                   beforeDesk: event.beforeDesk, afterDesk: event.afterDesk, outcome: event.outcome)
        XCTAssertThrowsError(try db.commit(saved, from: old, event: collision))
        XCTAssertEqual(try db.load(), saved)
        let stale = P42Session(store: db)
        s.restartPractice()
        stale.restartPractice()
        XCTAssertNotNil(stale.failure)
        XCTAssertEqual(try db.load(), s.snapshot)
        stale.reloadSaved()
        XCTAssertNil(stale.failure)
        XCTAssertEqual(stale.snapshot, s.snapshot)
    }


    @MainActor
    func testColdInterruptedAudioAndExplicitVisualOrSkippedRoute() throws {
        let db = try sandbox()
        let old = P42Session(store: db)
        let obsolete = try XCTUnwrap(old.playbackBegan())
        let s = P42Session(store: db)
        XCTAssertEqual(s.snapshot.events.last?.outcome, "interrupted")
        XCTAssertNil(s.snapshot.pendingAudio)
        s.playbackFinished(obsolete)
        s.tap(.book)
        XCTAssertTrue(s.snapshot.results.isEmpty)
        s.setHint(5)
        s.tap(.book)
        XCTAssertEqual(s.snapshot.results.map(\.assessment), [.visualOnly])
        XCTAssertFalse(s.snapshot.promptHeard)
        s.skip()
        XCTAssertFalse(s.snapshot.bookOnDesk)
        s.restartPractice()
        try heard(s, slow: true, replay: true)
        XCTAssertEqual(s.snapshot.hint, 2)
        s.tap(.book)
        XCTAssertEqual(s.snapshot.results.last?.assessment, .assisted)
        s.skip()
        s.restartPractice()
        s.skip()
        s.skip()
        XCTAssertEqual(s.snapshot.results.count, 2)
        XCTAssertEqual(s.snapshot.events.suffix(2).map(\.outcome), ["skipped", "skipped"])
        XCTAssertFalse(s.snapshot.bookOnDesk)

        // An obsolete view finishing its old sound cannot replace the new checkpoint.
        old.playbackFinished(obsolete)
        XCTAssertNotNil(old.failure)
        old.reloadSaved()
        old.playbackFinished(obsolete)
        XCTAssertEqual(old.snapshot, s.snapshot)
    }

    @MainActor
    func testCorruptArchiveAndIndependentBaselineStayUntouched() throws {
        let db = try sandbox()
        let root = db.file.deletingLastPathComponent()
        let untouched = ["P41-room.json", "learner.sqlite", "recording.m4a", "linked-copy.m4a"]
        let marker = Data("unchanged P0–P4.1 sentinel".utf8)
        for name in untouched { try marker.write(to: root.appendingPathComponent(name)) }
        let bytes = Data(#"{"schema":99,"preserve":"future"}"#.utf8)
        try bytes.write(to: db.file)
        let broken = P42Session(store: db)
        XCTAssertNotNil(broken.failure)
        broken.tap(.book)
        broken.skip()
        broken.retrySave()
        XCTAssertNotNil(broken.failure)
        XCTAssertEqual(try Data(contentsOf: db.file), bytes)
        let other = P42Sandbox(file: root.appendingPathComponent("independent.json"))
        let fresh = P42Session(store: other)
        try heard(fresh)
        fresh.tap(.book)
        XCTAssertNil(fresh.failure)
        for name in untouched {
            XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent(name)), marker)
        }
        XCTAssertEqual(try Data(contentsOf: db.file), bytes)
    }
}
