import Foundation
import XCTest
import SwiftUI
import UIKit
@testable import EnglishStudioSpike

final class LaunchProbeTests: XCTestCase {
    @MainActor
    func testAudioProbeLoadsWithoutRequestingPermissions() {
        for key in ["NSMicrophoneUsageDescription", "NSSpeechRecognitionUsageDescription"] {
            let purpose = Bundle.main.object(forInfoDictionaryKey: key) as? String
            XCTAssertFalse(purpose?.isEmpty ?? true, "Missing permission explanation for \(key)")
        }
        let speech = OfflineSpeechProbe()
        XCTAssertEqual(speech.state, .idle)
        XCTAssertFalse(speech.isBusy)
        speech.start(fileURL: URL(string: "https://example.invalid/audio.m4a")!)
        XCTAssertEqual(speech.state, .failed)
        XCTAssertFalse(speech.isBusy)
        let host = UIHostingController(rootView: AudioProbeView())
        host.loadViewIfNeeded()
        XCTAssertTrue(host.isViewLoaded)
    }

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

    #if DEBUG && targetEnvironment(simulator)
    func testProbeRequiresExactOptInArguments() {
        let nonce = "432578ba-c2cd-4000-a83b-a214c61fd465"
        XCTAssertNotNil(PersistenceProbe(arguments: ["--p0-persistence-probe", nonce, "write"]))
        XCTAssertNotNil(PersistenceProbe(arguments: ["--p0-persistence-probe", nonce, "read"]))
        XCTAssertNil(PersistenceProbe(arguments: []))
        XCTAssertNil(PersistenceProbe(arguments: ["--p0-persistence-probe", nonce.uppercased(), "read"]))
        XCTAssertNil(PersistenceProbe(arguments: ["--p0-persistence-probe", "../" + nonce, "read"]))
        XCTAssertNil(PersistenceProbe(arguments: ["--p0-persistence-probe", nonce, "READ"]))
        XCTAssertNil(PersistenceProbe(arguments: ["--p0-persistence-probe", nonce, "read", "extra"]))
    }

    func testProbeReceiptsDoNotOverwriteAndReadRequiresActualDatabase() throws {
        let files = FileManager.default
        let folder = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try files.createDirectory(at: folder, withIntermediateDirectories: false)
        addTeardownBlock { try FileManager.default.removeItem(at: folder) }
        let nonce = UUID().uuidString.lowercased()
        let write = try XCTUnwrap(PersistenceProbe(arguments: ["--p0-persistence-probe", nonce, "write"]))
        let read = try XCTUnwrap(PersistenceProbe(arguments: ["--p0-persistence-probe", nonce, "read"]))
        let fixture = folder.appendingPathComponent("P0PersistenceProbe").appendingPathComponent(nonce)
        try write.execute(in: folder)
        let writeResult = fixture.appendingPathComponent("write-result.json")
        let writtenBytes = try Data(contentsOf: writeResult)
        let written = try JSONDecoder().decode(PersistenceProbe.Receipt.self, from: writtenBytes)
        XCTAssertTrue(written.ok)
        XCTAssertEqual(written.nonce, nonce)
        XCTAssertEqual(written.phase, .write)
        XCTAssertGreaterThan(try XCTUnwrap(written.id), 0)
        XCTAssertEqual(written.label, "synthetic-cup")
        XCTAssertEqual(written.count, 1)
        XCTAssertThrowsError(try write.execute(in: folder))
        XCTAssertEqual(try Data(contentsOf: writeResult), writtenBytes)

        // A valid write receipt alone must not pass; do not recreate the removed SQLite file.
        let database = fixture.appendingPathComponent("probe.sqlite")
        try files.removeItem(at: database)
        try read.execute(in: folder)
        let readResult = fixture.appendingPathComponent("read-result.json")
        let reopened = try JSONDecoder().decode(PersistenceProbe.Receipt.self,
                                                from: Data(contentsOf: readResult))
        XCTAssertFalse(reopened.ok)
        XCTAssertEqual(reopened.phase, .read)
        XCTAssertEqual(reopened.code, PersistenceProbe.Failure.invalidDatabase.rawValue)
        XCTAssertFalse(files.fileExists(atPath: database.path))
    }
    #endif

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
