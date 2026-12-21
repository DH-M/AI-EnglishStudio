import Foundation

enum RoomMode: String { case guided, free }
enum RoomStep: String, Codable { case welcome, observe, explore, finished }
enum RoomObject: String, CaseIterable, Codable, Identifiable {
    case cup, book, desk
    var id: String { rawValue }
}

struct RoomCheckpoint: Codable, Equatable {
    let schema: Int
    let lesson: String
    let layout: String
    let session: UUID
    var began: Bool
    var step: RoomStep
    var cue: Int
    var selection: RoomObject?
    var firstLook: Bool

    static func fresh() -> Self {
        Self(schema: 1, lesson: "my-room.lesson-1", layout: "A.v1", session: UUID(), began: false,
             step: .welcome, cue: 0, selection: nil, firstLook: false)
    }

    var supported: Bool {
        guard schema == 1, lesson == "my-room.lesson-1", layout == "A.v1" else { return false }
        guard began || (step == .welcome && cue == 0 && selection == nil && !firstLook) else { return false }
        switch step {
        case .welcome: return (0...3).contains(cue) && selection == nil && !firstLook
        case .observe: return (0..<4).contains(cue) && selection == nil && !firstLook
        case .explore: return cue == 0
        case .finished: return cue == 0 && !firstLook
        }
    }
}

/// A navigation bookmark and previously completed runs, not learning evidence, a score,
/// or recordings. The existing P0-P3 database, recordings, and progress are untouched.
struct RoomCheckpointStore {
    enum Failure: Error { case unreadable, unsupported, changed }
    private struct Archive: Codable {
        var storeVersion = 1
        var current: RoomCheckpoint
        var completed: [RoomCheckpoint] = []

        var supported: Bool {
            guard storeVersion == 1, current.supported else { return false }
            var sessions: Set<UUID> = [current.session]
            return completed.allSatisfy {
                $0.supported && $0.step == .finished && sessions.insert($0.session).inserted
            }
        }
    }
    private struct Header: Decodable {
        let isArchive: Bool

        private enum Key: String, CodingKey { case storeVersion, current, completed }
        init(from decoder: Decoder) throws {
            let fields = try decoder.container(keyedBy: Key.self)
            isArchive = fields.contains(.storeVersion) || fields.contains(.current) || fields.contains(.completed)
        }
    }

    // A generous hard ceiling against corrupt payloads; reaching it refuses a write
    // without removing any historical session. A normal session occupies under 256 bytes.
    private static let maximumBytes = 8 * 1024 * 1024
    let url: URL
    private let writeBytes: (Data, URL) throws -> Void

    init(url: URL? = nil, writeBytes: ((Data, URL) throws -> Void)? = nil) {
        self.writeBytes = writeBytes ?? { bytes, url in
            try bytes.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        }
        if let url { self.url = url; return }
        let fm = FileManager.default
        let support = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support", isDirectory: true)
        #if DEBUG && targetEnvironment(simulator)
        if let raw = ProcessInfo.processInfo.environment["P41_UI_SUITE"], let testID = UUID(uuidString: raw) {
            self.url = support.appendingPathComponent("RoomP41UITests", isDirectory: true)
                .appendingPathComponent(testID.uuidString, isDirectory: true).appendingPathComponent("guided.json")
            return
        }
        #endif
        self.url = support.appendingPathComponent("EnglishStudioRoom", isDirectory: true)
            .appendingPathComponent("guided.json")
    }

    var guidedStep: RoomStep? { (try? read())?.step }

    func read() throws -> RoomCheckpoint? { try readArchive()?.current }

    func completedSessions() throws -> [RoomCheckpoint] { try readArchive()?.completed ?? [] }

    private func readArchive() throws -> Archive? {
        let bytes: Data
        do {
            let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
            guard (attrs[.type] as? FileAttributeType) == .typeRegular,
                  let size = attrs[.size] as? NSNumber, size.intValue <= Self.maximumBytes else { throw Failure.unreadable }
            bytes = try Data(contentsOf: url)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            return nil
        }
        guard bytes.count <= Self.maximumBytes else { throw Failure.unreadable }
        let decoder = JSONDecoder()
        let archive: Archive
        if try decoder.decode(Header.self, from: bytes).isArchive {
            archive = try decoder.decode(Archive.self, from: bytes)
        } else {
            // Accept the original standalone bookmark; the first successful edit wraps it.
            archive = Archive(current: try decoder.decode(RoomCheckpoint.self, from: bytes))
        }
        guard archive.supported else { throw Failure.unsupported }
        return archive
    }

    // The UI serializes these synchronous operations on the main actor. Comparing the
    // prior bookmark prevents an already open room from erasing a newer session.
    func save(_ checkpoint: RoomCheckpoint, replacing previous: RoomCheckpoint?) throws {
        guard checkpoint.supported else { throw Failure.unsupported }
        let existing = try readArchive()
        guard existing?.current == previous,
              previous == nil || previous?.session == checkpoint.session,
              previous?.step != .finished || previous == checkpoint else { throw Failure.changed }
        try write(Archive(current: checkpoint, completed: existing?.completed ?? []))
    }

    @discardableResult
    func startOver(replacing expected: RoomCheckpoint? = nil) throws -> RoomCheckpoint {
        guard let existing = try readArchive(), existing.current.step == .finished,
              expected == nil || existing.current == expected else { throw Failure.changed }
        let next = RoomCheckpoint.fresh()
        try write(Archive(current: next, completed: existing.completed + [existing.current]))
        return next
    }

    private func write(_ archive: Archive) throws {
        guard archive.supported else { throw Failure.unsupported }
        let bytes = try JSONEncoder().encode(archive)
        guard bytes.count <= Self.maximumBytes else { throw Failure.unreadable }
        let directory = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var folder = directory
        var policy = URLResourceValues()
        policy.isExcludedFromBackup = true
        try folder.setResourceValues(policy)
        try writeBytes(bytes, url)
    }
}
