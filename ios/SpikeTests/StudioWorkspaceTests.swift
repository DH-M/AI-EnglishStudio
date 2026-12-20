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
    func testP2LookupNeverCreatesOrReturnsAnUnverifiedCopy() async throws {
        let root = try fresh()
        let id = UUID().uuidString.lowercased()
        let ws = StudioWorkspace(support: { root })
        guard case .unassociated = try await ws.originalCopy(for: id) else { return XCTFail("Expected no association") }
        let production = root.appendingPathComponent("EnglishStudio")
        XCTAssertFalse(FileManager.default.fileExists(atPath: production.path))

        let dir = root.appendingPathComponent("AudioProbe/clips")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let original = dir.appendingPathComponent(id + ".m4a")
        let data = try Self.fixture(self)
        try data.write(to: original)
        _ = try await ws.indexRecording(id)
        let reopen = StudioWorkspace(support: { root })
        guard case let .verified(asset, bytes) = try await reopen.originalCopy(for: id) else {
            return XCTFail("Expected verified replica")
        }
        XCTAssertEqual(bytes, data)
        let copy = production.appendingPathComponent("P2Media").appendingPathComponent(asset.relativePath)
        let originalHidden = dir.appendingPathComponent("hidden.m4a")
        try FileManager.default.moveItem(at: original, to: originalHidden)
        guard case .verified = try await reopen.originalCopy(for: id) else {
            return XCTFail("Lookup must not need the original")
        }
        try FileManager.default.moveItem(at: originalHidden, to: original)

        let store = production.appendingPathComponent("studio.sqlite")
        let catalog = try Data(contentsOf: store)
        var invalid = bytes
        invalid[invalid.startIndex] ^= 1     // same size, wrong SHA-256
        try invalid.write(to: copy)
        guard case .damaged = try await reopen.originalCopy(for: id) else { return XCTFail("Expected digest failure") }
        XCTAssertEqual(try Data(contentsOf: copy), invalid)
        try FileManager.default.removeItem(at: copy)
        guard case .missing = try await reopen.originalCopy(for: id) else { return XCTFail("Expected missing file") }
        XCTAssertFalse(FileManager.default.fileExists(atPath: copy.path))
        XCTAssertEqual(try Data(contentsOf: store), catalog)
        XCTAssertEqual(try Data(contentsOf: original), data)
        XCTAssertGreaterThan(try AVAudioFile(forReading: original).length, 0)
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
