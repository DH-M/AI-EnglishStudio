#if DEBUG && targetEnvironment(simulator)
import Darwin
import Foundation
import LocalDataSpike

/// Disposable CI fixture: unreachable in Release and on physical devices.
struct PersistenceProbe: Sendable {
    enum Phase: String, Codable, Equatable, Sendable {
        case write, read
    }

    struct Receipt: Codable {
        let nonce: String
        let phase: Phase
        let ok: Bool
        let id: Int64?
        let label: String?
        let count: Int?
        let pid: Int32
        let code: String?
    }

    enum Failure: String, Error {
        case invalidDirectory = "INVALID_DIRECTORY"
        case fixtureNotNew = "FIXTURE_NOT_NEW"
        case receiptExists = "RECEIPT_EXISTS"
        case invalidWriteReceipt = "INVALID_WRITE_RECEIPT"
        case invalidDatabase = "INVALID_DATABASE"
        case unexpectedRow = "UNEXPECTED_ROW"
        case storage = "STORAGE"
    }

    private static let expectedLabel = "synthetic-cup"
    private static let expectedCount = 1
    let nonce: String
    let phase: Phase

    /// Arguments never include paths, and invocation must explicitly select one phase.
    init?(arguments: [String]) {
        guard arguments.count == 3, arguments[0] == "--p0-persistence-probe",
              let id = UUID(uuidString: arguments[1]),
              arguments[1] == id.uuidString.lowercased(),
              let phase = Phase(rawValue: arguments[2]) else { return nil }
        nonce = arguments[1]
        self.phase = phase
    }

    func execute(in applicationSupport: URL) throws {
        let files = FileManager.default
        let root = applicationSupport.appendingPathComponent("P0PersistenceProbe", isDirectory: true)
        if phase == .write {
            try files.createDirectory(at: root, withIntermediateDirectories: true,
                                      attributes: [.posixPermissions: 0o700])
        }
        try Self.requireDirectory(root)

        let fixture = root.appendingPathComponent(nonce, isDirectory: true)
        if phase == .write {
            // mkdir is exclusive: never open an already-existing fixture or overwrite its receipt.
            guard fixture.path.withCString({ Darwin.mkdir($0, mode_t(0o700)) }) == 0 else {
                throw Failure.fixtureNotNew
            }
        }
        try Self.requireDirectory(fixture)

        let result = fixture.appendingPathComponent("\(phase.rawValue)-result.json")
        guard !files.fileExists(atPath: result.path) else { throw Failure.receiptExists }
        let db = fixture.appendingPathComponent("probe.sqlite")
        let pid = ProcessInfo.processInfo.processIdentifier

        let receipt: Receipt
        do {
            let row: ProbeRow
            switch phase {
            case .write:
                row = try writeFixture(to: db)
            case .read:
                let writeResult = fixture.appendingPathComponent("write-result.json")
                row = try reopenFixture(at: db, with: writeResult)
            }
            guard row.id > 0, row.label == Self.expectedLabel, row.count == Self.expectedCount else {
                throw Failure.unexpectedRow
            }
            receipt = Receipt(nonce: nonce, phase: phase, ok: true, id: row.id, label: row.label,
                              count: row.count, pid: pid, code: nil)
        } catch {
            // Store only an allowlisted failure code, never a path or raw database error.
            let code = (error as? Failure ?? .storage).rawValue
            receipt = Receipt(nonce: nonce, phase: phase, ok: false, id: nil, label: nil,
                              count: nil, pid: pid, code: code)
        }
        // Publish atomically so the polling parent never sees partial JSON.
        try JSONEncoder().encode(receipt).write(to: result, options: .atomic)
    }

    private func writeFixture(to db: URL) throws -> ProbeRow {
        let repository = try ProbeRepository(fileURL: db)
        let id = try repository.create(label: Self.expectedLabel)
        try repository.increment(id)
        guard let row = try repository.row(id) else { throw Failure.unexpectedRow }
        // Returning only values releases the database queue before success is published.
        return row
    }

    private func reopenFixture(at db: URL, with writeResult: URL) throws -> ProbeRow {
        try Self.requireRegularFile(db, error: .invalidDatabase)
        try Self.requireRegularFile(writeResult, error: .invalidWriteReceipt)
        let write = try JSONDecoder().decode(Receipt.self, from: Data(contentsOf: writeResult))
        guard write.ok, write.nonce == nonce, write.phase == .write,
              let id = write.id, id > 0 else { throw Failure.invalidWriteReceipt }
        // The earlier receipt supplies only the search key. This process reads the actual SQLite row.
        let repository = try ProbeRepository(fileURL: db)
        guard let row = try repository.row(id) else { throw Failure.unexpectedRow }
        return row
    }

    private static func requireDirectory(_ url: URL) throws {
        let facts = try url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard facts.isDirectory == true, facts.isSymbolicLink == false else {
            throw Failure.invalidDirectory
        }
    }

    private static func requireRegularFile(_ url: URL, error: Failure) throws {
        let facts = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard facts?.isRegularFile == true, facts?.isSymbolicLink == false else { throw error }
    }
}

actor PersistenceProbeRunner {
    static let shared = PersistenceProbeRunner()
    private var started = false

    // SwiftUI can reattach .task. Never rerun or overwrite anything within a single process.
    func run(_ invocation: PersistenceProbe) {
        guard !started else { return }
        started = true
        // This actor is independent of the main/UI actor. The standard sandbox supplies the path.
        guard let support = try? FileManager.default.url(for: .applicationSupportDirectory,
                                                        in: .userDomainMask,
                                                        appropriateFor: nil,
                                                        create: invocation.phase == .write) else { return }
        // A failure before a fixture exists cannot publish a receipt; the CI poll is time-bounded.
        try? invocation.execute(in: support)
    }
}
#endif
