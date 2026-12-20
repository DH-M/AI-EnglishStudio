import Foundation
import LocalDataSpike

/// Only our isolated synthetic fixture is addressed. Never open the audio, CI,
/// or learner stores. Instantiation and a read on a fresh install make no DB.
actor LocalDeviceCheckRepository: DeviceCheckRepository {
    private let supportDirectory: @Sendable () throws -> URL
    private static let label = "p1-synthetic-device-check-v1"

    init(supportDirectory: @escaping @Sendable () throws -> URL = {
        guard let support = FileManager.default.urls(for: .applicationSupportDirectory,
                                                    in: .userDomainMask).first
        else { throw CheckError.unknownFixture }
        return support
    }) {
        self.supportDirectory = supportDirectory
    }

    func containsMarker() throws -> Bool {
        let directory = try supportDirectory().appendingPathComponent("P1DeviceCheck", isDirectory: true)
        guard try Self.kind(at: directory) != nil else { return false }
        try Self.requireDirectory(directory)
        let file = directory.appendingPathComponent("synthetic.sqlite")
        guard let kind = try Self.kind(at: file) else { return false }
        guard kind == .typeRegular else { throw CheckError.unknownFixture }
        guard let row = try ProbeRepository.readOnlyRow(1, at: file),
              row.label == Self.label, row.count == 0 else {
            throw CheckError.unknownFixture
        }
        return true
    }

    func createIfMissing() throws -> Bool {
        if try containsMarker() { return false }
        let directory = try supportDirectory().appendingPathComponent("P1DeviceCheck", isDirectory: true)
        let files = FileManager.default
        try files.createDirectory(at: directory, withIntermediateDirectories: true)
        try Self.requireDirectory(directory)
        let file = directory.appendingPathComponent("synthetic.sqlite")
        guard try Self.kind(at: file) == nil else { throw CheckError.unknownFixture }
        // A terminated writer before publication must not leave an immutable,
        // half-written marker at the canonical path. The candidate is isolated.
        let staging = directory.appendingPathComponent("staging-" + UUID().uuidString, isDirectory: true)
        try files.createDirectory(at: staging, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: staging) }
        let candidate = staging.appendingPathComponent("marker.sqlite")
        try Self.writeMarker(at: candidate)
        // Link only after the GRDB writer has closed; never replace a destination.
        try files.linkItem(at: candidate, to: file)
        return true
    }

    private static func writeMarker(at url: URL) throws {
        let repository = try ProbeRepository(fileURL: url)
        guard try repository.create(label: label) == 1 else { throw CheckError.unknownFixture }
    }

    enum CheckError: Error { case unknownFixture }

    private static func kind(at url: URL) throws -> FileAttributeType? {
        do {
            guard let type = try FileManager.default.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType
            else { throw CheckError.unknownFixture }
            return type
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            return nil
        }
    }

    private static func requireDirectory(_ url: URL) throws {
        guard try kind(at: url) == .typeDirectory else { throw CheckError.unknownFixture }
    }
}
