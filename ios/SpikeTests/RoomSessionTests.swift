import AVFoundation
import Foundation
import XCTest
@testable import EnglishStudioSpike

final class RoomSessionTests: XCTestCase {
    @MainActor
    final class Speaker: RoomSpeaking {
        var history: [RoomLine] = []
        var ends: [() -> Void] = []
        var failures: [() -> Void] = []
        var source: CourseVoiceSource? = .bundled
        func stop() {}
        func play(_ line: RoomLine, ended: @escaping () -> Void, failed: @escaping () -> Void) -> CourseVoiceSource? {
            history.append(line); ends.append(ended); failures.append(failed)
            return source
        }
    }

    private func fixture() throws -> RoomCheckpointStore {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return RoomCheckpointStore(url: root.appendingPathComponent("bookmark.json"))
    }

    @MainActor
    func testGuidedResumeAndFreeExplorationAreIndependent() throws {
        let store = try fixture()
        let guided = RoomSession(mode: .guided, store: store, speaker: Speaker())
        guided.enter(); guided.enterDiscovery(); guided.select(.cup); guided.pause()
        let original = try Data(contentsOf: store.url)
        let free = RoomSession(mode: .free, store: store, speaker: Speaker())
        free.enter(); free.select(.book); free.continueGuide(); free.restartGuide(); free.pause()
        XCTAssertEqual(try Data(contentsOf: store.url), original)
        let speaker = Speaker()
        let restored = RoomSession(mode: .guided, store: store, speaker: speaker)
        restored.enter()
        XCTAssertEqual(restored.step, .explore)
        XCTAssertEqual(restored.selection, .cup)
        XCTAssertNil(restored.highlighted)
        XCTAssertEqual(restored.spokenText, "A cup.")
        XCTAssertEqual(restored.audioState, .idle)
        XCTAssertTrue(speaker.history.isEmpty)
        XCTAssertTrue(restored.firstLook)
        restored.continueGuide()
        XCTAssertEqual(restored.step, .observe)
        XCTAssertEqual(speaker.history, [.look])
    }

    @MainActor
    func testInterruptedOrReplacedPlaybackCannotAdvance() throws {
        let store = try fixture(), speaker = Speaker()
        let session = RoomSession(mode: .guided, store: store, speaker: speaker)
        session.enter()
        let oldWelcome = try XCTUnwrap(speaker.ends.last)
        session.continueGuide()
        let oldLook = try XCTUnwrap(speaker.ends.last)
        session.pause()
        oldWelcome(); oldLook()
        XCTAssertEqual(session.step, .observe)
        XCTAssertEqual(session.audioState, .paused)
        XCTAssertEqual(speaker.history, [.welcome, .look])
        session.replay()
        let lookFinished = try XCTUnwrap(speaker.ends.last)
        lookFinished()
        XCTAssertEqual(session.highlighted, .desk)
        lookFinished()
        XCTAssertEqual(speaker.history, [.welcome,.look,.look,.desk])
        session.continueGuide()
        session.select(.book)
        let oldBook = try XCTUnwrap(speaker.ends.last)
        let oldFailure = try XCTUnwrap(speaker.failures.last)
        session.select(.cup); oldBook(); oldFailure()
        XCTAssertEqual(session.audioState, .playing)
        XCTAssertEqual(session.highlighted, .cup)
        try XCTUnwrap(speaker.ends.last)()
        XCTAssertEqual(session.audioState, .finished)
        XCTAssertNil(session.highlighted)
        speaker.source = nil
        session.select(.desk)
        XCTAssertEqual(session.audioState, .unavailable)
        XCTAssertNil(session.highlighted)
        XCTAssertEqual(session.spokenText, "A desk.")
        speaker.source = .installedVoice
        session.replay()
        XCTAssertTrue(session.usingDeviceVoice)
    }

    @MainActor
    func testFutureOrCorruptCheckpointIsPreserved() throws {
        let store = try fixture()
        var future = try XCTUnwrap(try JSONSerialization.jsonObject(with: JSONEncoder().encode(RoomCheckpoint.fresh())) as? [String: Any])
        future["schema"] = 9
        for data in [try JSONSerialization.data(withJSONObject: future), Data("broken".utf8)] {
            try data.write(to: store.url)
            XCTAssertThrowsError(try store.startOver())
            let session = RoomSession(mode: .guided, store: store, speaker: Speaker())
            session.enter(); session.continueGuide(); session.restartGuide()
            XCTAssertNotNil(session.checkpointMessage)
            XCTAssertEqual(try Data(contentsOf: store.url), data)
        }
    }

    @MainActor
    func testNaturalObservationProgressionAndDeliberateRestart() throws {
        let store = try fixture(), speaker = Speaker()
        let session = RoomSession(mode: .guided, store: store, speaker: speaker)
        session.enter()
        let original = try XCTUnwrap(try store.read()).session
        for _ in 0..<3 { try XCTUnwrap(speaker.ends.last)() }
        XCTAssertEqual(speaker.history, [.welcome,.room,.help])
        XCTAssertEqual(session.step, .welcome) // Never answer Sam's invitation for the learner.
        session.continueGuide()
        try XCTUnwrap(speaker.ends.last)()
        let resumedSpeaker = Speaker()
        let resumed = RoomSession(mode: .guided, store: store, speaker: resumedSpeaker)
        resumed.enter()
        XCTAssertTrue(resumedSpeaker.history.isEmpty)
        XCTAssertEqual(resumed.audioState, .paused)
        XCTAssertEqual(resumed.spokenText, "A desk.") // optional transcript; no automatic replay
        let before = try Data(contentsOf: store.url)
        resumed.select(.book)
        XCTAssertEqual(resumedSpeaker.history, [.book])
        try XCTUnwrap(resumedSpeaker.ends.last)()
        XCTAssertEqual(resumed.step, .observe)
        XCTAssertEqual(try Data(contentsOf: store.url), before)
        resumed.replay()
        XCTAssertEqual(resumedSpeaker.history, [.book,.desk]) // Resume the next not-finished cue.
        for _ in 0..<3 { try XCTUnwrap(resumedSpeaker.ends.last)() }
        XCTAssertEqual(resumed.step, .explore)
        XCTAssertEqual(resumedSpeaker.history, [.book,.desk,.book,.cup])
        resumed.select(.book); resumed.continueGuide()
        XCTAssertEqual(store.guidedStep, .finished)
        try store.startOver()
        let restartSpeaker = Speaker()
        let restart = RoomSession(mode: .guided, store: store, speaker: restartSpeaker)
        restart.enter()
        XCTAssertEqual(restartSpeaker.history, [.welcome])
        XCTAssertNotEqual(try XCTUnwrap(try store.read()).session, original)
        XCTAssertThrowsError(try store.startOver()) // a stale sheet cannot reset an active guide
        resumed.restartGuide()
        XCTAssertNotNil(resumed.checkpointMessage)
        XCTAssertEqual(store.guidedStep, .welcome)
    }

    func testSevenApprovedBundleClipsDecode() throws {
        XCTAssertEqual(RoomLine.allCases.count, 7)
        for line in RoomLine.allCases {
            let data = try XCTUnwrap(line.bytes())
            let decoder = try AVAudioPlayer(data: data)
            XCTAssertGreaterThan(decoder.duration, 0.2, line.text)
            XCTAssertLessThan(decoder.duration, 5, line.text)
            XCTAssertGreaterThan(data.count, 512)
        }
    }
}
