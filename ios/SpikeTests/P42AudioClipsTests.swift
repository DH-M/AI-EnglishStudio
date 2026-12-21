import AVFoundation
import CryptoKit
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
        XCTAssertEqual(P42AudioClips.data(for: "A cup."), RoomLine.cup.bytes())
        XCTAssertEqual(P42AudioClips.data(for: "A desk."), RoomLine.desk.bytes())
        XCTAssertNotEqual(P42AudioClips.data(for: "book"), P42AudioClips.data(for: "A book."))
        // Standalone "On the desk." exists, but never masquerade a missing segment
        // or a learner file as the original sentence audio.
        XCTAssertNil(P42AudioClips.data(for: "Put the book"))
        XCTAssertNil(P42AudioClips.data(for: "../recordings/selected"))
    }

    @MainActor
    func testApprovedR2WordsAreExactKristinAudioAndPlayOffline() async throws {
        let expected = [
            "book": "2c73cc6776ad3819aeb7430e616ab6afecfd2d89bd21ba531fae6250c535b2ee",
            "cup": "448471dbbd23325d614d8d4c477f32b213c95b7859909773ebfa41334405f8a4",
            "desk": "b449a717b8d5949510eec14eae5f15573b95669612b89feb63aef1ba28d10ade"
        ]
        let voice = CourseVoice(availableVoices: { [] })
        defer { voice.stop() }
        for word in expected.keys.sorted() {
            let clip = try XCTUnwrap(P42AudioClips.data(for: word))
            XCTAssertEqual(SHA256.hash(data: clip).map { String(format: "%02x", $0) }.joined(), expected[word])
            XCTAssertEqual(P42AudioClips.data(for: "  " + word.uppercased() + ". "), clip)
            XCTAssertNotEqual(P42AudioClips.data(for: "A " + word + "."), clip)

            let ended = expectation(description: "Kristin whole-word playback " + word)
            let source = voice.playLine(word, accent: "en-US", clip: clip, onFinished: { ended.fulfill() },
                onFailure: { XCTFail("approved Kristin word failed to play") })
            XCTAssertEqual(source, .bundled)
            XCTAssertEqual(try XCTUnwrap(voice.currentBundledRate), 1.0, accuracy: 0.01)
            await fulfillment(of: [ended], timeout: 10)
        }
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
