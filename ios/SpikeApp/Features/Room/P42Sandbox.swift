import Foundation

enum P42Node: String, Codable { case findBook, placeBook, finished }
enum P42Assessment: String, Codable {
    case independentFirst, afterRetry, assisted, afterDemo, visualOnly
}

struct P42Result: Codable, Equatable, Identifiable {
    let id: UUID
    let node: P42Node
    let assessment: P42Assessment
    let occurredAt: Date
    let learningDay: String
    let timeZoneIdentifier: String
}

enum P42Operation: Codable, Equatable {
    case play(UUID, slow: Bool, replay: Bool)
    case finishedAudio(UUID, source: String)
    case failedAudio(UUID)
    case interrupted(UUID)
    case tapped(RoomObject)
    case dropped(RoomObject, RoomObject?)
    case blank
    case hint(Int)
    case hideHint
    case explore(Bool)
    case inspect(RoomObject)
    case skip
    case correction(UUID)
    case restart
}

struct P42Receipt: Codable, Equatable, Identifiable {
    let id: UUID
    let session: UUID
    let node: P42Node
    let operation: P42Operation
    let occurredAt: Date
    let timeZoneIdentifier: String
    let beforeDesk: Bool
    let afterDesk: Bool
    let outcome: String
}

struct P42Snapshot: Codable, Equatable {
    var schema = 1
    var revision = 0
    var session = UUID()
    var node: P42Node = .findBook
    var bookOnDesk = false
    var exploring = false
    var selection: RoomObject?
    var hint = 0
    var mistakes = 0
    var promptHeard = false
    var pendingAudio: UUID?
    var results: [P42Result] = []
    var events: [P42Receipt] = []

    var supported: Bool {
        guard schema == 1, revision == events.count, mistakes >= 0, (0...7).contains(hint),
              !bookOnDesk || node == .finished,
              selection == nil || (node == .placeBook && selection == .book && !exploring),
              Set(events.map(\.id)).count == events.count,
              Set(results.map(\.id)).count == results.count else { return false }
        let completions = Dictionary(uniqueKeysWithValues: events.lazy.filter { $0.outcome == "completed" }.map { ($0.id, $0) })
        guard completions.count == results.count, events.last?.afterDesk == bookOnDesk || events.isEmpty else { return false }
        return results.allSatisfy { result in
            guard let event = completions[result.id] else { return false }
            return result.node != .finished && result.node == event.node
                && result.occurredAt == event.occurredAt && result.timeZoneIdentifier == event.timeZoneIdentifier
        }
    }

    func learningDay(at date: Date, zone: TimeZone) -> String {
        P42Rewards.localDay(at: date, timeZone: zone)
    }
}

/// Prototype only. No access to learner SQLite, original recordings, or P4.1 navigation.
@MainActor
struct P42Sandbox {
    enum Failure: Error { case invalid, stale, conflict, unavailable }
    let file: URL
    private let beforeWrite: (() throws -> Void)?

    init(file: URL? = nil, beforeWrite: (() throws -> Void)? = nil) {
        let manager = FileManager.default
        let base = manager.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("P42Prototype", isDirectory: true)
        let testID = ProcessInfo.processInfo.environment["P42_FIXTURE_SESSION"].flatMap(UUID.init(uuidString:))
        self.file = file ?? base.appendingPathComponent(testID.map { "ui-\($0.uuidString).json" } ?? "fixture-v1.json")
        self.beforeWrite = beforeWrite
    }

    func load() throws -> P42Snapshot? {
        do {
            let info = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
            guard info.isRegularFile == true, info.isSymbolicLink != true,
                  let size = info.fileSize, size <= 24 * 1024 * 1024 else { throw Failure.invalid }
            let data = try Data(contentsOf: file)
            let state = try JSONDecoder().decode(P42Snapshot.self, from: data)
            guard state.supported else { throw Failure.invalid }
            return state
        } catch let error as NSError where error.domain == NSCocoaErrorDomain && [NSFileReadNoSuchFileError, NSFileNoSuchFileError].contains(error.code) {
            return nil
        }
    }

    /// All prototype writers run on MainActor. Compare-and-swap the revision plus session;
    /// never let a stale view roll back a newer A1. Atomic replacement includes all facts.
    func commit(_ next: P42Snapshot, from old: P42Snapshot, event: P42Receipt) throws -> P42Snapshot {
        let disk = try load()
        if let known = disk?.events.first(where: { $0.id == event.id }) {
            guard known == event, let disk else { throw Failure.conflict }
            return disk
        }
        if let disk {
            guard disk.revision == old.revision, disk.session == old.session else { throw Failure.stale }
        } else if old.revision != 0 { throw Failure.stale }
        guard next.supported, next.revision == old.revision + 1,
              next.events.last == event else { throw Failure.invalid }
        try beforeWrite?()
        let data = try JSONEncoder().encode(next)
        guard data.count <= 24 * 1024 * 1024 else { throw Failure.unavailable }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        return next
    }
}
