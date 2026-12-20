import AVFoundation
import Foundation
import XCTest
@testable import EnglishStudioSpike

final class StudioWorkspaceTests: XCTestCase {
    private func fresh() throws -> URL {
        let r = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: r, withIntermediateDirectories: false)
        addTeardownBlock { try FileManager.default.removeItem(at: r) }
        return r
    }
    private static func fixture(_ test: XCTestCase) throws -> Data {
        let u = try XCTUnwrap(Bundle.main.url(forResource: "tone", withExtension: "m4a", subdirectory: "Courses/p1-probe"))
        return try Data(contentsOf: u)
    }
    func testReadOnFreshPathDoesNotCreateDatabase() async throws {
        let r = try fresh().appendingPathComponent("new-support")
        let workspace = StudioWorkspace(support: { r })
        let missing = try await workspace.readFixture()
        XCTAssertNil(missing)
        XCTAssertFalse(FileManager.default.fileExists(atPath: r.path))
    }
    func testSyntheticWorkspaceDoesNotCreateProductionStoreAndReopens() async throws {
        let r = try fresh()
        let ws = StudioWorkspace(support: { r })
        let sample = try await ws.seedFixture()
        let repeated = try await ws.seedFixture()
        XCTAssertTrue(sample.complete)
        XCTAssertEqual(repeated, sample)
        let reopen = StudioWorkspace(support: { r })
        let actual = try await reopen.readFixture()
        XCTAssertEqual(actual, sample)
        XCTAssertFalse(FileManager.default.fileExists(atPath: r.appendingPathComponent("EnglishStudio").path))
    }
    func testExplicitCopyOfSelectedClipIsIdempotentAndPreservesOriginal() async throws {
        let r = try fresh()
        let dir = r.appendingPathComponent("AudioProbe/clips")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let id = UUID().uuidString.lowercased()
        let file = dir.appendingPathComponent(id + ".m4a")
        let original = try Self.fixture(self)
        try original.write(to: file)
        let ws = StudioWorkspace(support: { r })
        let imported = try await ws.indexRecording(id)
        XCTAssertTrue(imported)
        let duplicate = try await StudioWorkspace(support: { r }).indexRecording(id)
        XCTAssertFalse(duplicate)
        XCTAssertEqual(try Data(contentsOf: file), original)
        XCTAssertGreaterThan(try AVAudioFile(forReading: file).length, 0, "Original must still decode")
        XCTAssertFalse(FileManager.default.fileExists(atPath: r.appendingPathComponent("EnglishStudioP2Validation").path))
    }
    func testRejectsNonUUIDBeforeCreatingProductionStore() async throws {
        let r = try fresh()
        do { _ = try await StudioWorkspace(support: { r }).indexRecording("../not-a-clip"); XCTFail("Unexpected import") }
        catch { XCTAssertFalse(FileManager.default.fileExists(atPath: r.appendingPathComponent("EnglishStudio").path)) }
        let external = r.appendingPathComponent("outside.m4a")
        let original = try Self.fixture(self)
        try original.write(to: external)
        let dir = r.appendingPathComponent("AudioProbe/clips")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let id = UUID().uuidString.lowercased()
        try FileManager.default.linkItem(at: external, to: dir.appendingPathComponent(id + ".m4a"))
        do { _ = try await StudioWorkspace(support: { r }).indexRecording(id); XCTFail("Hard link accepted") }
        catch { XCTAssertFalse(FileManager.default.fileExists(atPath: r.appendingPathComponent("EnglishStudio").path)) }
        XCTAssertEqual(try Data(contentsOf: external), original)
    }
}
