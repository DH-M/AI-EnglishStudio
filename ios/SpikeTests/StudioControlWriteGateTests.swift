import XCTest
import SwiftUI
import UIKit
@testable import EnglishStudioSpike

/// Exercise the actual SwiftUI environment and live action guard, not a screenshot
/// or guessed run-loop timing. The host is synthetic, dates/recordings are not read.
final class StudioControlWriteGateTests: XCTestCase {
    private enum Issue: Error { case timeout }

    @MainActor private final class Stage: ObservableObject {
        @Published var busy = false
        var allowLongWrite = false
        var samples: [String] = []
        var selected = false
        var plays = 0
        var translate: (() -> Void)?
        var play: (() -> Void)?
    }

    @MainActor private struct PassiveSibling: View {
        @ObservedObject var stage: Stage
        @Environment(\.isEnabled) private var enabled
        @Environment(\.studioWriteAdmission) private var admission
        var sample: String { "\(stage.busy)/\(enabled)" }
        var body: some View {
            VStack {
                StudioGatedButton("Play") { stage.plays += 1 }
                StudioGatedToggle("Translation", isOn: Binding(
                    get: { stage.selected }, set: { stage.selected = $0 }))
            }
            .onAppear { record() }
            .onChange(of: sample) { _, _ in record() }
        }
        private func record() {
            let lock = admission
            let selection = lock.binding(Binding(get: { stage.selected }, set: { stage.selected = $0 }))
            stage.play = { lock.perform { stage.plays += 1 } }
            stage.translate = { selection.wrappedValue.toggle() }
            stage.samples.append(sample)
        }
    }

    @MainActor private struct Harness: View {
        @ObservedObject var stage: Stage
        var body: some View {
            PassiveSibling(stage: stage)
                .modifier(StudioControlWriteGate(busy: stage.busy, admission: .init { stage.busy },
                    waitForLongWrite: {
                        while !stage.allowLongWrite { try await Task.sleep(nanoseconds: 10_000_000) }
                    }))
        }
    }

    @MainActor private func until(_ condition: () -> Bool) async throws {
        let limit = ProcessInfo.processInfo.systemUptime + 10
        while !condition() {
            if ProcessInfo.processInfo.systemUptime > limit { XCTFail("Render or store transition missing"); throw Issue.timeout }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
    }

    @MainActor func testBriefWriteKeepsSiblingEnabledButRejectsActivationAndLongWriteDisables() async throws {
        let stage = Stage()
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let host = UIHostingController(rootView: Harness(stage: stage))
        window.rootViewController = host
        window.isHidden = false
        defer { window.isHidden = true; window.rootViewController = nil; stage.play = nil; stage.translate = nil }
        try await until { stage.samples.last == "false/true" }
        let oldPlay = try XCTUnwrap(stage.play), oldTranslation = try XCTUnwrap(stage.translate)
        oldPlay()
        XCTAssertEqual(stage.plays, 1); XCTAssertFalse(stage.selected)
        stage.busy = true
        oldPlay(); oldTranslation() // even an action captured before the redraw is rejected
        XCTAssertEqual(stage.plays, 1); XCTAssertFalse(stage.selected)
        try await until { stage.samples.last == "true/true" }
        stage.busy = false
        try await until { stage.samples.last == "false/true" }
        XCTAssertFalse(stage.samples.contains("true/false"), "short write reached the passive sibling's disabled environment")
        oldTranslation()
        XCTAssertTrue(stage.selected); XCTAssertEqual(stage.plays, 1)
        stage.busy = true
        try await until { stage.samples.last == "true/true" }
        stage.allowLongWrite = true
        try await until { stage.samples.last == "true/false" }
        oldPlay()
        XCTAssertEqual(stage.plays, 1)
        stage.busy = false
        try await until { stage.samples.last == "false/true" }
        oldPlay()
        XCTAssertEqual(stage.plays, 2)
    }

    @MainActor func testRealTranslationSaveGatesInputWithoutChangingPracticeAvailability() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        addTeardownBlock { try FileManager.default.removeItem(at: directory) }
        var acknowledgement: CheckedContinuation<Void, Never>?
        let model = P42ListeningModel(workspace: .init(support: { directory }),
            awaitSaveAcknowledgement: { await withCheckedContinuation { acknowledgement = $0 } })
        model.load()
        try await until { model.ready }
        let initial = try XCTUnwrap(model.state), node = try XCTUnwrap(model.node)
        let lock = StudioWriteAdmission { model.busy }
        var unrelatedCommands = 0
        model.translationShown(node.audioID)
        try await until { acknowledgement != nil }
        let release = try XCTUnwrap(acknowledgement)
        XCTAssertTrue(model.busy); XCTAssertTrue(model.practiceContentAvailable); XCTAssertFalse(model.ready)
        lock.perform { unrelatedCommands += 1 }
        XCTAssertEqual(unrelatedCommands, 0)
        release.resume()
        try await until { model.ready }
        XCTAssertEqual(model.state?.attempt.id, initial.attempt.id)
        XCTAssertEqual(model.state?.results.count, initial.results.count)
        XCTAssertEqual(model.state?.attempt.help.contains("chinese"), true)
        XCTAssertEqual(model.playing, "idle")
        lock.perform { unrelatedCommands += 1 }
        XCTAssertEqual(unrelatedCommands, 1)
    }
}
