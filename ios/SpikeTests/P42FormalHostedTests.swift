import AVFoundation
import CryptoKit
import XCTest
@testable import EnglishStudioSpike

/// Independent expectations fixed from 07C and the approved R2 samples, not copied from the manifest.
final class P42FormalHostedTests: XCTestCase {
    func testProductionCourseTargetsAndEveryOfflineClipDecodeInInstalledBundle() throws {
        let course = try P42FormalCourse.load()
        XCTAssertEqual(course.core.map(\.id), ["S04a", "S04b", "S04c", "S05"])
        XCTAssertEqual(course.core.map(\.instruction), ["Find the book.", "Find the cup.", "Show me the desk.", "Put the book on the desk."])
        XCTAssertEqual(course.core.map(\.target), ["book", "cup", "desk", "book"])
        let place = try XCTUnwrap(course.core.last)
        XCTAssertEqual(place.destination, "desk"); XCTAssertEqual(place.relation, "on")
        XCTAssertFalse(course.practice.isEmpty)
        XCTAssertTrue(Set(course.core.map(\.id)).isDisjoint(with: course.practice.map(\.id)))
        let words: [String: (String, String)] = [
            "book": ("/bʊk/", "2c73cc6776ad3819aeb7430e616ab6afecfd2d89bd21ba531fae6250c535b2ee"),
            "cup": ("/kʌp/", "448471dbbd23325d614d8d4c477f32b213c95b7859909773ebfa41334405f8a4"),
            "desk": ("/dɛsk/", "b449a717b8d5949510eec14eae5f15573b95669612b89feb63aef1ba28d10ade")
        ]
        for (word, reference) in words {
            let card = try XCTUnwrap(course.cards.first { $0.objectID == word })
            XCTAssertEqual(card.word.lowercased(), word); XCTAssertEqual(card.ipa.trimmingCharacters(in: CharacterSet(charactersIn: "/")), reference.0.trimmingCharacters(in: CharacterSet(charactersIn: "/")))
            let clip = try XCTUnwrap(course.clip(card.wordAudioID))
            // A single authored word with exactly one sentence terminator; extra
            // words or punctuation may not pass. The approved IPA and bytes remain pinned.
            XCTAssertEqual(clip.text,word.prefix(1).uppercased()+String(word.dropFirst())+".")
            XCTAssertEqual(clip.voice,"Kristin")
            XCTAssertEqual(course.wordTasks.first(where:{$0.target == word})?.audioID,clip.id)
            let approved = try XCTUnwrap(course.bytes(for: clip))
            XCTAssertEqual(SHA256.hash(data: approved).map { String(format: "%02x", $0) }.joined(), reference.1)
        }
        // This is availability & decodability, not a human pronunciation or route check.
        for clip in course.audio {
            let bytes = try XCTUnwrap(course.bytes(for: clip), clip.id)
            let player = try AVAudioPlayer(data: bytes)
            XCTAssertGreaterThan(player.duration, 0.1, clip.id)
        }
        let partLines = Set(place.chunkIDs.compactMap { course.chunk($0)?.text.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ".! ")) })
        XCTAssertTrue(partLines.contains("put the book"))
        XCTAssertTrue(partLines.contains("on the desk"))
    }

    func testCheckpointRejectsImpossibleHistoryRatherThanAutorepairingIt() throws {
        let course = try P42FormalCourse.load()
        let first = try XCTUnwrap(course.core.first)
        let empty = P42FormalState(version: course.version)
        XCTAssertTrue(empty.valid(for: course)); XCTAssertFalse(empty.eligible)
        var s = empty
        s.attempt.receiptCount = -1
        XCTAssertFalse(s.valid(for: course), "Negative heard count cannot be accepted as prior evidence.")
        s = empty; s.attempt.errors = -1
        XCTAssertFalse(s.valid(for: course))
        s = empty
        s.index = 1
        s.results = [.init(taskID: first.id, outcome: "independentFirst", attempt: empty.attempt)]
        XCTAssertFalse(s.valid(for: course), "Independence without a real full-play fact cannot recover.")
        s.results = [.init(taskID: first.id, outcome: "future-outcome", attempt: empty.attempt)]
        XCTAssertFalse(s.valid(for: course), "Unknown result must not be rewritten by current code.")
        s = empty; s.positions = ["cup": "missing-zone"]
        XCTAssertFalse(s.valid(for: course)); XCTAssertTrue(empty.valid(for: course))
    }

    func testFixedCoreNodesRequireNewEvidenceAndRespectSkipAndAssistance() throws {
        let course = try P42FormalCourse.load()
        var state = P42FormalState(version: course.version)
        var attempts = Set<UUID>()
        for (index, id) in ["S04a", "S04b", "S04c", "S05"].enumerated() {
            let node = try XCTUnwrap(state.node(course))
            XCTAssertEqual(node.id, id)
            XCTAssertTrue(attempts.insert(state.attempt.id).inserted)
            XCTAssertFalse(state.eligible)
            if index == 0 {
                state.attempt.help = ["english", "chinese"]
                XCTAssertTrue(state.eligible)
                XCTAssertEqual(state.resolve(node, skip: false), "visualOnly")
            } else if index == 1 {
                state.attempt.receiptCount = 1
                state.attempt.normalHeard = true
                state.attempt.corrected = true
                XCTAssertEqual(state.resolve(node, skip: false), "corrected")
            } else if index == 2 {
                state.attempt.receiptCount = 1; state.attempt.normalHeard = true
                XCTAssertEqual(state.resolve(node, skip: false), "independentFirst")
            } else {
                XCTAssertEqual(state.resolve(node, skip: true), "skipped")
            }
            let checkpoint = try JSONEncoder().encode(state)
            let reopened = try JSONDecoder().decode(P42FormalState.self, from: checkpoint)
            XCTAssertEqual(state, reopened)
            XCTAssertTrue(reopened.valid(for: course))
            XCTAssertNil(state.attempt.active)
            XCTAssertTrue(state.attempt.help.isEmpty)
            XCTAssertEqual(state.attempt.receiptCount, 0)
        }
        XCTAssertNil(state.node(course)); XCTAssertNil(state.positions["book"])
        XCTAssertEqual(state.results.count, 4)
        XCTAssertEqual(state.results.first?.attempt.help, ["english", "chinese"])
    }

    func testOnlyCurrentStartedPromptEarnsReceiptAcrossFinishedInterruptedAndPreviewCallbacks() throws {
        let course = try P42FormalCourse.load()
        var s = P42FormalState(version: course.version)
        let node = try XCTUnwrap(s.node(course)), session = s.session, attempt = s.attempt.id
        let token = UUID(), clipID = node.audioID
        func hearing(_ entry: String = "prompt", _ trigger: String = "user", _ started: Bool = true,
                     clip: String? = nil, rate: Double = 1) -> P42FormalState.Hearing {
            .init(token: token, taskID: node.id, attempt: attempt, clipID: clip ?? clipID,
                  entry: entry, trigger: trigger, requestedRate: rate,
                  source: started ? "bundled" : nil, actualRate: started ? rate : nil)
        }
        func finish(_ current: inout P42FormalState, session sid: UUID, aid: UUID,
                    task: String, token: UUID) -> Bool {
            current.finishAudio(session: sid, attempt: aid, taskID: task, token: token, course: course)
        }
        s.attempt.active = hearing("prompt", "user", false) // Requested; no AV didStart.
        XCTAssertFalse(finish(&s, session: session, aid: attempt, task: node.id, token: token))
        s.attempt.active = hearing(clip: "word-cup")
        XCTAssertFalse(finish(&s, session: session, aid: attempt, task: node.id, token: token))
        s.attempt.active = hearing()
        XCTAssertFalse(finish(&s, session: UUID(), aid: attempt, task: node.id, token: token))
        XCTAssertFalse(finish(&s, session: session, aid: UUID(), task: node.id, token: token))
        XCTAssertFalse(finish(&s, session: session, aid: attempt, task: "S04b", token: token))
        XCTAssertFalse(finish(&s, session: session, aid: attempt, task: node.id, token: UUID()))
        XCTAssertEqual(s.attempt.receiptCount, 0); XCTAssertFalse(s.eligible)
        for entry in ["card", "intensive", "feedback", "summary", "explore"] {
            s.attempt.active = hearing(entry)
            XCTAssertTrue(finish(&s, session: session, aid: attempt, task: node.id, token: token))
            XCTAssertEqual(s.attempt.receiptCount, 0, entry)
        }
        s.attempt.active = hearing(rate: 0.8)
        XCTAssertTrue(finish(&s, session: session, aid: attempt, task: node.id, token: token))
        XCTAssertFalse(s.attempt.voluntaryReplay)
        XCTAssertTrue(s.attempt.slowHeard); XCTAssertFalse(s.attempt.normalHeard)
        XCTAssertEqual(s.attempt.receiptCount, 1)
        XCTAssertFalse(finish(&s, session: session, aid: attempt, task: node.id, token: token))
        s.attempt.active = hearing("prompt", "systemCorrection")
        XCTAssertTrue(finish(&s, session: session, aid: attempt, task: node.id, token: token))
        XCTAssertEqual(s.attempt.receiptCount, 2)
        XCTAssertTrue(s.attempt.correctionReplay); XCTAssertFalse(s.attempt.voluntaryReplay)
        s.attempt.active = hearing(); s.attempt.active = nil // Interrupted; stale natural completion follows.
        XCTAssertFalse(finish(&s, session: session, aid: attempt, task: node.id, token: token))
        XCTAssertEqual(s.attempt.receiptCount, 2)
        _ = s.resolve(node, skip: false)
        XCTAssertFalse(finish(&s, session: session, aid: attempt, task: node.id, token: token))
        XCTAssertFalse(s.eligible); XCTAssertEqual(s.attempt.receiptCount, 0)
    }
}
