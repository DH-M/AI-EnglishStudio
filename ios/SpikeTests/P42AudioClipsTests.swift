import AVFoundation
import XCTest
@testable import EnglishStudioSpike

final class P42AudioClipsTests: XCTestCase {
    func testApprovedP42LinesDecodeInHostBundleWithoutPrivateFallback() throws {
        let lines = [
            "Find the book.",
            "Yes! That’s the book.",
            "That’s a book.",
            "That’s a cup.",
            "That’s a desk.",
            "Put the book on the desk.",
            "The book is on the desk.",
            "On the desk.",
            "cup",
            "book",
            "desk",
        ]
        for text in lines {
            let clip = try XCTUnwrap(P42AudioClips.data(for: text), text)
            let player = try AVAudioPlayer(data: clip)
            XCTAssertGreaterThan(player.duration, 0.1, text)
        }
        XCTAssertEqual(P42AudioClips.data(for: "  That's a cup.  "), P42AudioClips.data(for: "That’s a cup."))
        XCTAssertEqual(P42AudioClips.data(for: "A book."), RoomLine.book.bytes())
        XCTAssertNotEqual(P42AudioClips.data(for: "book"), P42AudioClips.data(for: "A book."))
        // Standalone "On the desk." exists, but never masquerade a missing segment
        // or a learner file as the original sentence audio.
        XCTAssertNil(P42AudioClips.data(for: "Put the book"))
        XCTAssertNil(P42AudioClips.data(for: "../recordings/selected"))
    }

    @MainActor
    func testBundledPromptFinishesNormallyAndSlowlyWithoutTTS() async throws {
        let voice = CourseVoice(availableVoices: { [] })
        defer { voice.stop() }
        let text = "Put the book on the desk."
        let clip = try XCTUnwrap(P42AudioClips.data(for: text))
        XCTAssertEqual(CourseVoice.prototypeSlowRate, 0.8)
        for rate in [Float(1), CourseVoice.prototypeSlowRate] {
            let receipt = expectation(description: "bundled completion at rate "+String(rate))
            let source = voice.playLine(text, accent: "en-US", clip: clip, rate: rate,
                onFinished: { receipt.fulfill() }, onFailure: { XCTFail("playback failed") })
            XCTAssertEqual(source, .bundled)
            XCTAssertEqual(try XCTUnwrap(voice.currentBundledRate), rate, accuracy: 0.01)
            await fulfillment(of: [receipt], timeout: 10)
        }
    }
}
