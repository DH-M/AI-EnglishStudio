import AVFoundation
import StudioDomain
import UIKit
import XCTest
@testable import EnglishStudioSpike

final class P3CourseTests: XCTestCase {
    @MainActor
    func testMissingOrUndecodableAudioWithoutMatchingLocalVoiceStaysReadable() {
        let player = CourseVoice(availableVoices: { [] })
        for bytes in [nil, Data("not an audio file".utf8)] as [Data?] {
            player.speak("a cup", accent: "en-GB", clip: bytes)
            XCTAssertEqual(player.message, "No local voice for en-GB is available. You can still read this card.")
        }
        player.stop()
        XCTAssertNil(player.message)
    }

    @MainActor
    func testPlaybackFinishAndCancellationAreDistinct() async throws {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "tone", withExtension: "m4a", subdirectory: "Courses/p1-probe"))
        let data = try Data(contentsOf: url)
        let voice = CourseVoice(availableVoices: { [] })
        let cancelled = expectation(description: "A stopped clip cannot emit a finished receipt")
        cancelled.isInverted = true
        let finished = expectation(description: "Only the second, completed clip emits a receipt")
        voice.speak("test", accent: "en-US", clip: data) { cancelled.fulfill() }
        voice.stop()
        voice.speak("test", accent: "en-US", clip: data) { finished.fulfill() }
        await fulfillment(of: [finished, cancelled], timeout: 3)
        let bad = expectation(description: "Missing media and unavailable TTS are not playback")
        bad.isInverted = true
        voice.speak("test", accent: "en-US", clip: nil) { bad.fulfill() }
        await fulfillment(of: [bad], timeout: 0.25)
    }

    @MainActor
    func testAttemptRetryKeepsIdentityAndSupportWithoutMastery() async throws {
        func legacy(_ kind: String, choice: Bool) throws -> OfflineCourseItem {
            var payload: [String: Any] = ["id": "old", "kind": kind, "english": "old", "helpZH": "help"]
            if choice { payload["options"] = ["one", "two"]; payload["answer"] = "two" }
            return try JSONDecoder().decode(OfflineCourseItem.self, from: JSONSerialization.data(withJSONObject: payload))
        }
        let oldListening = try legacy("listening", choice: false)
        XCTAssertEqual(LessonStudyView.legacyPresentation(oldListening), .understand)
        XCTAssertEqual(LessonStudyView.listeningOnlyLegacyProgress(oldListening, heard: false), false)
        XCTAssertEqual(LessonStudyView.listeningOnlyLegacyProgress(oldListening, heard: true), true)
        let oldChoice = try legacy("scene", choice: true)
        XCTAssertEqual(LessonStudyView.legacyPresentation(oldChoice), .recognize)
        XCTAssertNil(LessonStudyView.listeningOnlyLegacyProgress(oldChoice, heard: true))
        struct SimulatedFailure: Error {}
        var seen: [CourseFact] = []
        let attempt = CourseAttempt(pack: "local", version: 3, lesson: "room", item: "try") {
            seen.append($0)
            if seen.count == 1 { throw SimulatedFailure() }
        }
        func settle() async throws {
            for _ in 0..<150 where attempt.writing {
                try await Task.sleep(nanoseconds: 2_000_000)
            }
            XCTAssertFalse(attempt.writing)
        }
        attempt.select("yes", at: 1, answer: "yes", requireAudio: true)
        XCTAssertTrue(seen.isEmpty)
        attempt.hint {}
        try await settle()
        XCTAssertTrue(attempt.failed)
        XCTAssertFalse(attempt.usedHelp) // hint was not shown until the write succeeded
        attempt.retry()
        try await settle()
        XCTAssertEqual(seen.count, 2)
        XCTAssertEqual(seen.first, seen.last)
        XCTAssertTrue(attempt.usedHelp)
        attempt.begin()
        try await settle()
        attempt.confirm(.apply)
        try await settle()
        XCTAssertEqual(seen.last?.action, .respondedWithSupport)
        attempt.didPublishRecording()
        try await settle()
        XCTAssertEqual(seen.last?.action, .recorded)
        XCTAssertFalse(seen.contains { $0.action == .independentlyExpressed })
        XCTAssertEqual(Set(seen.map(\.attemptID)).count, 1)
    }

    func testBundledStarterImportsThroughWorkspaceAndDecodesEnglishAudio() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let workspace = StudioWorkspace(support: { root })
        let catalog = try await workspace.courseCatalog()
        XCTAssertNil(catalog.notice)
        XCTAssertEqual(Set(catalog.lessons.map(\.sceneTitle)), ["My Room", "Daily Life", "Actions", "Food & Drink", "Feelings"])
        let activities = catalog.lessons.flatMap(\.items)
        XCTAssertEqual(Set(activities.compactMap(\.mode)), Set(CourseActivityMode.allCases))
        XCTAssertTrue(activities.allSatisfy { $0.knowledgeIds?.isEmpty == false && $0.dimensions?.isEmpty == false })
        for lesson in catalog.lessons {
            for item in lesson.items {
                if let id = item.imageID {
                    let bytes = try await workspace.courseMedia(pack: lesson.packID, id: id)
                    XCTAssertNotNil(UIImage(data: bytes)?.cgImage, item.id)
                }
                if let id = item.audioID {
                    let bytes = try await workspace.courseMedia(pack: lesson.packID, id: id)
                    XCTAssertGreaterThan(try AVAudioPlayer(data: bytes).duration, 0.1, item.id)
                }
            }
        }
        let room = try XCTUnwrap(catalog.lessons.first { $0.id == "room-cup" })
        let cup = try XCTUnwrap(room.items.first { $0.id == "room-cup-visual" })
        XCTAssertNotNil(cup.audioID)
        XCTAssertNotNil(cup.imageID)
        XCTAssertEqual(cup.english.lowercased(), "cup")
        try await workspace.completeCourseItem(pack: room.packID, lesson: room.id, item: cup.id)
        let reopened = StudioWorkspace(support: { root })
        let persisted = try await reopened.completedCourseItems(pack: room.packID, lesson: room.id)
        XCTAssertEqual(persisted, [cup.id])
    }
}
