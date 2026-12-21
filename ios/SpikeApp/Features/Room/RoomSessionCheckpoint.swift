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
        case .finished: return cue == 0 && selection == nil && !firstLook
        }
    }
}

/// This file is a navigation bookmark, NOT a learning event, completion score or audio record.
/// The existing P0–P3 database, recordings, and progress are never read or written here.
struct RoomCheckpointStore {
    enum Failure: Error { case unreadable, unsupported, changed }
    let url: URL
    init(url: URL? = nil) {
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

    func read() throws -> RoomCheckpoint? {
        let bytes: Data
        do {
            let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
            guard (attrs[.type] as? FileAttributeType) == .typeRegular,
                  let size = attrs[.size] as? NSNumber, size.intValue <= 16384 else { throw Failure.unreadable }
            bytes = try Data(contentsOf: url)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            return nil
        }
        let checkpoint = try JSONDecoder().decode(RoomCheckpoint.self, from: bytes)
        guard checkpoint.supported else { throw Failure.unsupported }
        return checkpoint
    }

    // App navigation and playback callbacks perform these small, synchronous commits on the
    // main actor. Compare the previous checkpoint so a stale, already open room won't erase
    // a newer session. Unknown/corrupt payloads are NEVER reset as a side effect of reading.
    func save(_ checkpoint: RoomCheckpoint, replacing previous: RoomCheckpoint?) throws {
        guard checkpoint.supported else { throw Failure.unsupported }
        guard try read() == previous else { throw Failure.changed }
        let bytes = try JSONEncoder().encode(checkpoint)
        let directory = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var folder = directory
        var policy = URLResourceValues()
        policy.isExcludedFromBackup = true
        try folder.setResourceValues(policy)
        try bytes.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    func startOver() throws {
        let previous = try read()
        guard previous?.step == .finished else { throw Failure.changed }
        try save(.fresh(), replacing: previous)
    }
}
