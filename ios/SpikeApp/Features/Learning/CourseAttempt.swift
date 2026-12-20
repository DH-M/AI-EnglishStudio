import Foundation
import StudioDomain
import SwiftUI

/// One deliberate practice, not one lesson and not one button request.
/// A failed local write retains the *same* fact (including UUID + timestamp).
/// A second intentional practice gets a new attempt and new facts.
@MainActor
final class CourseAttempt: ObservableObject {
    private let id = UUID()
    private let store: (CourseFact) async throws -> Void
    private let pack: String
    private let version: Int
    private let lesson: String
    private let item: String
    private var queue: [(CourseFact, () -> Void)] = []
    @Published private(set) var writing = false
    @Published private(set) var failed = false
    @Published private(set) var heard = false
    @Published private(set) var usedHelp = false
    @Published private(set) var revealed = false
    @Published private(set) var startedResponse = false
    @Published private(set) var choice: String?
    @Published private(set) var correct = false
    @Published private(set) var responded = false
    @Published private(set) var skipped = false
    @Published private(set) var recordedCount = 0
    var locked: Bool { writing || failed }

    init(pack: String, version: Int, lesson: String, item: String,
         store: @escaping (CourseFact) async throws -> Void) {
        self.pack = pack
        self.version = version
        self.lesson = lesson
        self.item = item
        self.store = store
    }
    private func append(_ action: CourseAction, choiceIndex: Int? = nil, applied: @escaping () -> Void = {}) {
        queue.append((CourseFact(attemptID: id, packID: pack, version: version,
                                 lessonID: lesson, itemID: item, action: action, choiceIndex: choiceIndex), applied))
        drain()
    }
    private func drain() {
        guard !writing, !failed, !queue.isEmpty else { return }
        writing = true
        Task {
            while let entry = queue.first {
                do {
                    try await store(entry.0)
                    queue.removeFirst()
                    entry.1()
                } catch {
                    failed = true
                    break
                }
            }
            writing = false
        }
    }
    func retry() {
        guard failed, !writing else { return }
        failed = false
        drain()
    }
    // Only CourseVoice's identity-checked, successful finish delegate calls this.
    func didFinishModel() { append(.playedModel) { self.heard = true } }
    func hint(_ show: @escaping () -> Void) {
        guard !locked, !skipped else { return }
        append(.usedHint) { self.usedHelp = true; show() }
    }
    func reveal() {
        guard !locked, !skipped, !revealed else { return }
        append(.revealedAnswer) { self.revealed = true }
    }
    func select(_ option: String, at index: Int, answer: String?, requireAudio: Bool) {
        guard !locked, !skipped, !correct, let answer, !requireAudio || heard else { return }
        let matched = option == answer
        append(matched ? .selectedCorrect : .selectedIncorrect, choiceIndex: index) {
            self.choice = option
            self.correct = matched
        }
    }
    func begin() {
        guard !locked, !skipped, !startedResponse else { return }
        append(.beganRecall) { self.startedResponse = true }
    }
    func confirm(_ mode: CourseActivityMode) {
        guard !locked, !skipped, !responded else { return }
        let action: CourseAction
        switch mode {
        case .imitate:
            guard heard else { return }
            action = .followedAlong
        case .recall, .apply, .transfer, .review:
            guard startedResponse else { return }
            if revealed { action = .answeredAfterReveal }
            else if usedHelp || heard { action = .respondedWithSupport }
            else { action = mode == .transfer ? .transferred : .independentlyExpressed }
        default: return
        }
        append(action) { self.responded = true }
    }
    func skip() {
        guard !locked, !skipped else { return }
        append(.skipped) { self.skipped = true }
    }
    // Physical publication can finish after a sheet dismisses; the original
    // attempt identity is captured and its fact queued, never moved to a new card.
    func didPublishRecording() { append(.recorded) { self.recordedCount += 1 } }
}
