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

    func testBundledStarterImportsThroughWorkspaceAndDecodesEnglishAudio() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let workspace = StudioWorkspace(support: { root })
        let catalog = try await workspace.courseCatalog()
        XCTAssertNil(catalog.notice)
        XCTAssertEqual(Set(catalog.lessons.map(\.sceneTitle)), ["My Room", "Daily Life", "Actions", "Food & Drink", "Feelings"])
        for lesson in catalog.lessons {
            XCTAssertEqual(Set(lesson.items.map(\.kind)), ["visual", "listening", "speaking", "phonics", "ipa", "pattern", "scene"])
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
