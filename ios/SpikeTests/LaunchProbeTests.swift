import XCTest
import SwiftUI
import UIKit
@testable import EnglishStudioSpike

final class LaunchProbeTests: XCTestCase {
    func testConfirmationIsExplicitAndIdempotent() {
        var probe = LaunchProbe.waiting
        XCTAssertEqual(probe, .waiting)
        probe.confirm()
        XCTAssertEqual(probe, .confirmed)
        probe.confirm()
        XCTAssertEqual(probe, .confirmed)
    }

    func testDatabaseReopensInAppSandbox() throws {
        let files = FileManager.default
        let folder = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try files.createDirectory(at: folder, withIntermediateDirectories: false)
        addTeardownBlock { try FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("hosted-spike.sqlite")

        // insert() releases its repository before read() opens another one.
        // This does not claim a process restart or a physical iPhone test.
        let id = try SpikeStorage.insert("synthetic-cup", at: url)
        XCTAssertTrue(files.fileExists(atPath: url.path))
        XCTAssertEqual(try SpikeStorage.read(id, at: url), "synthetic-cup")
    }

    @MainActor
    func testSpikeEntryLoadsInNativeAppHost() {
        // A hostless package test cannot satisfy this assertion.
        XCTAssertEqual(Bundle.main.bundleURL.pathExtension, "app")
        XCTAssertEqual(Bundle.main.object(forInfoDictionaryKey: "CFBundleExecutable") as? String,
                       "EnglishStudioSpike")
        let host = UIHostingController(rootView: SpikeHome())
        host.loadViewIfNeeded()
        XCTAssertTrue(host.isViewLoaded)
    }
}
