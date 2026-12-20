import Foundation
import SwiftUI
import UIKit
import XCTest
import SQLite3
@testable import EnglishStudioSpike

final class AppShellTests: XCTestCase {
    @MainActor
    func testLiveShellListsAllModulesWithoutProviders() {
        let live = AppContainer.live()
        #if targetEnvironment(simulator)
        XCTAssertEqual(live.context, .simulator)
        #else
        XCTAssertEqual(live.context, .localDevice)
        #endif
        XCTAssertEqual(live.ai.configuredCount, 0)
        XCTAssertEqual(StudioFeature.allCases.map(\.rawValue),
                       ["today", "learning", "speechCapture", "aiTutor", "library", "progress", "settings"])
        let home = UIHostingController(rootView: StudioShell(container: live))
        home.loadViewIfNeeded()
        XCTAssertTrue(home.isViewLoaded)
    }

    @MainActor
    func testMocksDriveLocalCheckAndAIState() async {
        let repository = MemoryCheckRepository()
        let mock = AppContainer(context: .test, repository: repository, ai: FakeRegistry(),
                                audio: AudioDiagnosticsEntry { AnyView(Text("mock")) })
        XCTAssertEqual(mock.context, .test)
        XCTAssertEqual(mock.ai.configuredCount, 1)
        let model = DeviceCheckModel(check: mock.deviceCheck)
        XCTAssertEqual(model.state, .idle)
        await model.run(.read)
        XCTAssertEqual(model.state, .result(.absent))
        await model.run(.prepare)
        XCTAssertEqual(model.state, .result(.created))
        await model.run(.read)
        XCTAssertEqual(model.state, .result(.present))
        let requests = await repository.requests
        XCTAssertEqual(requests, ["read", "prepare", "read"])
    }

    func testLocalFixtureRequiresOptInAndSurvivesNewRepository() async throws {
        let root = try makeSupportDirectory()
        let support = root.appendingPathComponent("fresh-support", isDirectory: true)
        let first = LocalDeviceCheckRepository { support }
        let missing = try await first.containsMarker()
        XCTAssertFalse(missing)
        XCTAssertFalse(FileManager.default.fileExists(atPath: support.path))
        let created = try await first.createIfMissing()
        XCTAssertTrue(created)
        let reopened = LocalDeviceCheckRepository { support }
        let present = try await reopened.containsMarker()
        let rewritten = try await reopened.createIfMissing()
        XCTAssertTrue(present)
        XCTAssertFalse(rewritten)
    }

    func testUnexpectedFixtureIsNeverReplaced() async throws {
        let support = try makeSupportDirectory()
        let directory = support.appendingPathComponent("P1DeviceCheck", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        let file = directory.appendingPathComponent("synthetic.sqlite")
        // A valid SQLite file from an unrelated app is a stronger test than garbage bytes:
        // opening it through a migrating writer would silently add our tables.
        var handle: OpaquePointer?
        XCTAssertEqual(sqlite3_open(file.path, &handle), SQLITE_OK)
        guard let handle else { return XCTFail("Failed to open synthetic foreign fixture") }
        let created = sqlite3_exec(handle, "CREATE TABLE sentinel(id INTEGER PRIMARY KEY)", nil, nil, nil)
        XCTAssertEqual(sqlite3_close(handle), SQLITE_OK)
        XCTAssertEqual(created, SQLITE_OK)
        let foreign = try Data(contentsOf: file)
        let local = LocalDeviceCheckRepository { support }
        do { _ = try await local.createIfMissing(); XCTFail("Unexpected fixture accepted") }
        catch { /* Must not reset or replace unrecognized input. */ }
        XCTAssertEqual(try Data(contentsOf: file), foreign)
    }

    @MainActor
    func testShellAndEveryDestinationLoadInAppHost() {
        var audioPresentations = 0
        let mock = AppContainer(context: .test, repository: MemoryCheckRepository(), ai: FakeRegistry(),
                                audio: AudioDiagnosticsEntry {
                                    audioPresentations += 1
                                    return AnyView(Text("mock audio probe"))
                                })
        let shell = StudioShell(container: mock)
        let routes = StudioFeature.allCases.map(StudioRoute.feature) + [.interactionProbe, .resources]
        for route in routes {
            let host = UIHostingController(rootView: shell.destination(route))
            host.loadViewIfNeeded()
            XCTAssertTrue(host.isViewLoaded, "Route: \(route)")
        }
        XCTAssertEqual(audioPresentations, 0, "Unrelated destinations must not construct the audio probe")
        let audio = UIHostingController(rootView: shell.destination(.audioProbe))
        audio.loadViewIfNeeded()
        XCTAssertTrue(audio.isViewLoaded)
        XCTAssertEqual(audioPresentations, 1)
    }

    private func makeSupportDirectory() throws -> URL {
        let fileManager = FileManager.default
        let directory = fileManager.temporaryDirectory.appendingPathComponent(UUID().uuidString,
                                                                               isDirectory: true)
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: false)
        addTeardownBlock { try FileManager.default.removeItem(at: directory) }
        return directory
    }
}

private actor MemoryCheckRepository: DeviceCheckRepository {
    var requests: [String] = []
    private var present = false

    func containsMarker() -> Bool {
        requests.append("read")
        return present
    }

    func createIfMissing() -> Bool {
        requests.append("prepare")
        let new = !present
        present = true
        return new
    }
}

private struct FakeRegistry: AIProviderRegistry {
    let configuredCount = 1
}
