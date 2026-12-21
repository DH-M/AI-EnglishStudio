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
    private func heard(_ session: P42Session, slow: Bool = false, replay: Bool = false,
                       trigger: P42PlaybackTrigger = .primary,
                       source: String = "bundled", rate: Double? = nil) throws {
        let token = try XCTUnwrap(session.playbackBegan(slow: slow, replay: replay, trigger: trigger))
        XCTAssertTrue(session.playbackStarted(token, source: source, rate: rate ?? (slow ? 0.8 : 1)))
        session.playbackFinished(token, source: source)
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
        XCTAssertFalse(s.snapshot.promptHeard, "A request without a start cannot complete.")
        XCTAssertTrue(s.playbackStarted(actual, source: "bundled", rate: 1))
        s.playbackFinished(actual, source: "installedVoice")
        XCTAssertFalse(s.snapshot.promptHeard, "A different source cannot complete this prompt.")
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
        XCTAssertTrue(s.recordWordPresented(.cup))
        s.tap(.book)
        XCTAssertEqual(s.snapshot.hint, 0)
        XCTAssertEqual(s.snapshot.node, .findBook)
        s.inspect(.book)
        XCTAssertEqual(s.snapshot.hint, 0, "Requesting a word card does not expose its content.")
        XCTAssertTrue(s.recordWordPresented(.book))
        XCTAssertEqual(s.snapshot.hint, 4)
        s.setExploring(false)
        XCTAssertEqual(s.snapshot.mistakes, 2)
        s.tap(.book)
        XCTAssertEqual(s.snapshot.results.last?.assessment, .assisted)
        XCTAssertFalse(s.snapshot.bookOnDesk)

        try heard(s)
        s.drop(.book, on: .cup)
        XCTAssertEqual(s.snapshot.hint, 0)
        XCTAssertTrue(s.recordPositionFeedbackPresented())
        XCTAssertFalse(s.snapshot.bookOnDesk)
        let demo = try XCTUnwrap(s.requestDemonstration())
        XCTAssertTrue(s.demonstrationPresented(demo))
        s.demonstrationCompleted(demo)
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
        XCTAssertEqual(restored.snapshot.results.last?.evidence?.validMistakes, 0)
        XCTAssertEqual(restored.snapshot.results.last?.evidence?.correctedMistakes, 1)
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
        XCTAssertTrue(old.playbackStarted(obsolete, source: "bundled", rate: 1))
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
    func testS05FirstPrimaryLegacyReplayEntryAndSlowThenCancelledDrag() throws {
        let cases: [(P42PlaybackTrigger, Bool, P42Assessment)] = [
            (.primary, false, .independentFirst), (.userReplay, false, .independentFirst), (.slowControl, true, .assisted)
        ]
        for (trigger, slow, expected) in cases {
            let s = P42Session(store: try sandbox())
            s.skip()
            try heard(s, slow: slow, trigger: trigger)
            s.drop(.book, on: nil)
            s.drop(.book, on: .desk)
            let result = try XCTUnwrap(s.snapshot.results.last)
            XCTAssertEqual(result.assessment, expected)
            XCTAssertEqual(result.evidence?.fullPromptCount, 1)
            XCTAssertEqual(result.evidence?.userReplayCount, 0)
            XCTAssertEqual(result.evidence?.slowPromptCount, slow ? 1 : 0)
            XCTAssertEqual(result.evidence?.validMistakes, 0)
            XCTAssertEqual(result.evidence?.presentedHintLevels, [])
            XCTAssertEqual(s.snapshot.events.filter { $0.node == .placeBook }.map(\.outcome),
                           ["requested", "started", "heard", "cancelledDrop", "completed"])
        }
    }

    @MainActor
    func testS05SystemReplayInterruptedAfterPriorCompleteAndActualInstalledVoiceRate() throws {
        let db = try sandbox()
        let s = P42Session(store: db)
        s.skip()
        let failed = try XCTUnwrap(s.playbackBegan())
        s.playbackFailed(failed)
        XCTAssertEqual(s.snapshot.playbackState, .failed)
        let abandoned = try XCTUnwrap(s.playbackBegan())
        XCTAssertTrue(s.playbackStarted(abandoned, source: "bundled", rate: 1))
        s.interrupt()
        s.playbackFinished(abandoned)
        XCTAssertEqual(s.snapshot.currentEvidence.fullPromptCount, 0)
        s.drop(.book, on: .desk)
        XCTAssertEqual(s.snapshot.currentEvents.last?.outcome, "beforeAudio")
        XCTAssertEqual(s.snapshot.mistakes, 0)
        try heard(s, source: "installedVoice", rate: 0.45)
        XCTAssertEqual(s.snapshot.currentEvidence.normalPromptCount, 1, "TTS rate has different units.")
        s.tap(.cup)
        try heard(s, trigger: .systemFeedback)
        let incomplete = try XCTUnwrap(s.playbackBegan(slow: true, trigger: .slowControl))
        XCTAssertTrue(s.playbackStarted(incomplete, source: "installedVoice", rate: 0.36))
        let reopened = P42Session(store: db)
        XCTAssertEqual(reopened.snapshot.playbackState, .interrupted)
        reopened.playbackFinished(incomplete, source: "installedVoice")
        reopened.drop(.book, on: nil)
        reopened.drop(.book, on: .desk)
        let result = try XCTUnwrap(reopened.snapshot.results.last)
        XCTAssertEqual(result.assessment, .afterRetry)
        XCTAssertEqual(result.evidence?.fullPromptCount, 2)
        XCTAssertEqual(result.evidence?.userReplayCount, 0)
        XCTAssertEqual(result.evidence?.systemReplayCount, 1)
        XCTAssertEqual(result.evidence?.slowPromptCount, 0)
        XCTAssertEqual(result.evidence?.lastPlayback, .interrupted)
        XCTAssertTrue(reopened.snapshot.events.contains { $0.operation == .audioStarted(incomplete, source: "installedVoice", rate: 0.36) })
    }

    @MainActor
    func testHintAndWordExposureRemainSeparateAndScopeCannotCrossFailedAdvance() throws {
        for level in [4, 5, 6] {
            var reject = false
            let db = try sandbox { if reject { throw P42Sandbox.Failure.unavailable } }
            let s = P42Session(store: db)
            try heard(s)
            XCTAssertTrue(s.requestHint(3))
            XCTAssertTrue(s.recordHintPresented(3))
            XCTAssertTrue(s.requestHint(level))
            XCTAssertEqual(s.snapshot.visibleHintLevel, 3, "A request alone does not change visible content.")
            XCTAssertTrue(s.recordHintPresented(level))
            XCTAssertEqual(s.snapshot.visibleHintLevel, level)
            s.setExploring(true)
            s.inspect(.cup)
            XCTAssertTrue(s.recordWordPresented(.cup))
            s.inspect(.book)
            XCTAssertTrue(s.recordWordPresented(.book))
            s.setExploring(false)
            let expected = Set([3, 4, level])
            XCTAssertEqual(s.snapshot.currentEvidence.presentedHintLevels, expected)
            let before = try Data(contentsOf: db.file)
            reject = true
            s.tap(.book)
            XCTAssertNotNil(s.failure)
            XCTAssertEqual(try Data(contentsOf: db.file), before)
            XCTAssertEqual(s.snapshot.visibleHintLevel, level)
            reject = false
            s.retrySave()
            XCTAssertEqual(s.snapshot.node, .placeBook)
            XCTAssertEqual(s.snapshot.visibleHintLevel, 0)
            XCTAssertEqual(s.snapshot.hint, 0)
            XCTAssertFalse(s.recordHintPresented(level))
            XCTAssertEqual(s.snapshot.results.first?.evidence?.presentedHintLevels, expected)
            let revision = s.snapshot.revision
            s.retrySave()
            XCTAssertEqual(s.snapshot.revision, revision)
            XCTAssertEqual(s.snapshot.results.count, 1)
            XCTAssertEqual(P42Session(store: db).snapshot.visibleHintLevel, 0)
            try heard(s)
            s.drop(.book, on: .desk)
            XCTAssertEqual(s.snapshot.results.last?.assessment, .independentFirst)
            let oldRound = s.snapshot.session
            s.restartPractice()
            XCTAssertNotEqual(s.snapshot.session, oldRound)
            XCTAssertEqual(s.snapshot.visibleHintLevel, 0)
            XCTAssertEqual(s.snapshot.results.count, 2)
        }
    }

    @MainActor
    func testDemoRequestCancelledOrRestartedIsNotExposureAndCompleteDemoIsSeparate() throws {
        let db = try sandbox()
        let initial = P42Session(store: db)
        let abandoned = try XCTUnwrap(initial.requestDemonstration())
        initial.cancelDemonstration()
        initial.demonstrationCompleted(abandoned)
        XCTAssertFalse(initial.demonstrationPresented(abandoned))
        let orphan = try XCTUnwrap(initial.requestDemonstration())
        let s = P42Session(store: db)
        XCTAssertFalse(s.demonstrationPresented(orphan))
        s.tap(.book)
        XCTAssertEqual(s.snapshot.hint, 0)
        XCTAssertTrue(s.snapshot.results.isEmpty)
        try heard(s)
        s.tap(.book)
        XCTAssertEqual(s.snapshot.results.last?.assessment, .independentFirst)

        let demo = try XCTUnwrap(s.requestDemonstration())
        XCTAssertTrue(s.demonstrationPresented(demo))
        XCTAssertTrue(s.demonstrationPresented(demo), "Reappearing cannot append duplicate exposure.")
        XCTAssertTrue(s.snapshot.currentEvidence.demonstrationPresented)
        XCTAssertFalse(s.snapshot.currentEvidence.demonstrationCompleted)
        s.demonstrationCompleted(demo)
        s.demonstrationCompleted(demo)
        XCTAssertEqual(s.snapshot.currentEvents.filter { $0.outcome == "demonstrationShown" }.count, 1)
        XCTAssertEqual(s.snapshot.currentEvents.filter { $0.outcome == "demonstrationCompleted" }.count, 1)
        s.drop(.book, on: .desk)
        XCTAssertEqual(s.snapshot.results.last?.assessment, .afterDemo)
        XCTAssertEqual(s.snapshot.results.last?.evidence?.fullPromptCount, 0)
        XCTAssertEqual(s.snapshot.results.last?.evidence?.demonstrationCompleted, true)
    }

    @MainActor
    func testDeniedRenderIsNotRecordedByRetryAndFinishWriteRetriesOnlyOnce() throws {
        var reject = false
        let db = try sandbox { if reject { throw P42Sandbox.Failure.unavailable } }
        let s = P42Session(store: db)
        XCTAssertTrue(s.requestHint(5))
        reject = true
        XCTAssertFalse(s.recordHintPresented(5))
        XCTAssertNotNil(s.failure)
        reject = false
        s.retrySave()
        XCTAssertEqual(s.snapshot.visibleHintLevel, 0)
        XCTAssertFalse(s.snapshot.currentEvidence.presentedHintLevels.contains(5))
        XCTAssertTrue(s.recordHintPresented(5))
        let token = try XCTUnwrap(s.playbackBegan())
        XCTAssertTrue(s.playbackStarted(token, source: "bundled", rate: 1))
        reject = true
        s.playbackFinished(token)
        XCTAssertEqual(s.snapshot.currentEvidence.fullPromptCount, 0)
        reject = false
        s.retrySave()
        s.playbackFinished(token)
        XCTAssertEqual(s.snapshot.currentEvidence.fullPromptCount, 1)
        XCTAssertEqual(s.snapshot.currentEvents.filter { $0.outcome == "heard" }.count, 1)
    }

    @MainActor
    func testAnswerClosesInFlightReplayWithoutLosingFullPromptOrCountingCancellation() throws {
        let s = P42Session(store: try sandbox())
        s.skip()
        try heard(s)
        let replay = try XCTUnwrap(s.playbackBegan(trigger: .userReplay))
        XCTAssertTrue(s.playbackStarted(replay, source: "bundled", rate: 1))
        s.drop(.book, on: nil)
        XCTAssertEqual(s.snapshot.pendingAudio, replay, "An ambiguous drop cannot end playback.")
        s.tap(.book)
        s.tap(.desk)
        s.playbackFinished(replay)
        let e = try XCTUnwrap(s.snapshot.results.last?.evidence)
        XCTAssertEqual(e.fullPromptCount, 1)
        XCTAssertEqual(e.userReplayCount, 0)
        XCTAssertEqual(e.lastPlayback, .interrupted)
        XCTAssertEqual(s.snapshot.results.last?.assessment, .independentFirst)
        XCTAssertEqual(s.snapshot.events.suffix(2).map(\.operation),
                       [.audioInterrupted(replay, reason: .replacement), .tapped(.desk)])
    }

    @MainActor
    func testPauseReplacementAndFailedStartWriteCannotForgeCompletion() throws {
        var reject = false
        let db = try sandbox { if reject { throw P42Sandbox.Failure.unavailable } }
        let s = P42Session(store: db)
        let first = try XCTUnwrap(s.playbackBegan())
        XCTAssertTrue(s.playbackStarted(first, source: "bundled", rate: 1))
        s.interrupt(reason: .sceneInactive)
        XCTAssertEqual(s.snapshot.currentEvents.last?.operation, .audioInterrupted(first, reason: .sceneInactive))
        let second = try XCTUnwrap(s.playbackBegan())
        reject = true
        XCTAssertFalse(s.playbackStarted(second, source: "bundled", rate: 1))
        s.interrupt()
        s.playbackFinished(first)
        s.playbackFinished(second)
        reject = false
        s.retrySave()
        XCTAssertEqual(s.snapshot.currentEvents.last?.operation, .audioInterrupted(second, reason: .restoreOrphan))
        XCTAssertEqual(s.snapshot.currentEvidence.fullPromptCount, 0)
        XCTAssertNil(s.snapshot.pendingAudio)
        XCTAssertEqual(s.snapshot.playbackState, .interrupted)
        XCTAssertTrue(s.snapshot.results.isEmpty)
    }

    @MainActor
    func testInitialFullPromptFromSystemIsNotAReplayOrUserHelp() throws {
        let s = P42Session(store: try sandbox())
        s.skip()
        s.setHint(5)
        s.tap(.cup)
        try heard(s, trigger: .systemFeedback)
        s.drop(.book, on: .desk)
        let e = try XCTUnwrap(s.snapshot.results.last?.evidence)
        XCTAssertEqual(e.fullPromptCount, 1)
        XCTAssertEqual(e.systemPromptCount, 1)
        XCTAssertEqual(e.systemReplayCount, 0)
        XCTAssertEqual(e.userReplayCount, 0)
        XCTAssertEqual(e.presentedHintLevels, [5])
    }

    @MainActor
    func testLegacyV1LiteralKeepsAssessmentAndDoesNotAwardNewIndependentCredit() throws {
        let db = try sandbox()
        // Literal V1 enum JSON, intentionally lacks start/trigger and assessment evidence.
        let data = Data("""
        {
          "schema":1, "revision":3, "session":"00000000-0000-0000-0000-000000000001",
          "node":"placeBook", "bookOnDesk":false, "exploring":false, "hint":0, "mistakes":0, "promptHeard":true,
          "results":[
            {"id":"00000000-0000-0000-0000-000000000012","node":"findBook","assessment":"independentFirst","occurredAt":0,"learningDay":"2001-01-01","timeZoneIdentifier":"UTC"}
          ], "events":[
            {"id":"00000000-0000-0000-0000-000000000012","session":"00000000-0000-0000-0000-000000000001","node":"findBook","operation":{"tapped":{"_0":"book"}},"occurredAt":0,"timeZoneIdentifier":"UTC","beforeDesk":false,"afterDesk":false,"outcome":"completed"},
            {"id":"00000000-0000-0000-0000-000000000013","session":"00000000-0000-0000-0000-000000000001","node":"placeBook","operation":{"play":{"_0":"00000000-0000-0000-0000-000000000021","slow":false,"replay":false}},"occurredAt":0,"timeZoneIdentifier":"UTC","beforeDesk":false,"afterDesk":false,"outcome":"requested"},
            {"id":"00000000-0000-0000-0000-000000000014","session":"00000000-0000-0000-0000-000000000001","node":"placeBook","operation":{"finishedAudio":{"_0":"00000000-0000-0000-0000-000000000021","source":"bundled"}},"occurredAt":0,"timeZoneIdentifier":"UTC","beforeDesk":false,"afterDesk":false,"outcome":"heard"}
          ]
        }
        """.utf8)
        try data.write(to: db.file)
        let s = P42Session(store: db)
        XCTAssertNil(s.failure)
        XCTAssertEqual(try Data(contentsOf: db.file), data, "Read-only opening never rewrites V1.")
        XCTAssertEqual(s.snapshot.currentEvidence.fullPromptCount, 1)
        XCTAssertEqual(s.snapshot.currentEvidence.normalPromptCount, 0)
        XCTAssertTrue(s.snapshot.currentEvidence.legacyDetailsUnknown)
        let oldResult = try XCTUnwrap(s.snapshot.results.first)
        XCTAssertEqual(oldResult.assessment, .independentFirst)
        XCTAssertNil(oldResult.evidence)
        s.drop(.book, on: .desk)
        XCTAssertEqual(s.snapshot.schema, 2)
        XCTAssertEqual(s.snapshot.results.first, oldResult)
        XCTAssertEqual(s.snapshot.results.last?.assessment, .evidenceUnknown)
        XCTAssertEqual(s.snapshot.results.last?.evidence?.legacyDetailsUnknown, true)
        XCTAssertEqual(P42Session(store: db).snapshot, s.snapshot)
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
