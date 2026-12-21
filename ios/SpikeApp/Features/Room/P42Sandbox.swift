import Foundation

enum P42Node: String, Codable { case findBook, placeBook, finished }
enum P42Assessment: String, Codable {
    case independentFirst, afterRetry, assisted, afterDemo, visualOnly, evidenceUnknown
}

struct P42Result: Codable, Equatable, Identifiable {
    let id: UUID
    let node: P42Node
    let assessment: P42Assessment
    let occurredAt: Date
    let learningDay: String
    let timeZoneIdentifier: String
    var evidence: P42Evidence? = nil
}

// The button is a request origin; it is not evidence of a second complete play.
enum P42PlaybackTrigger: String, Codable { case primary, userReplay, slowControl, systemFeedback }
enum P42PlaybackState: String, Codable { case idle, requested, started, finished, failed, interrupted }
enum P42InterruptionReason: String, Codable {
    case userAction, replacement, sceneInactive, systemInterruption, routeChange, restoreOrphan
}

struct P42Evidence: Codable, Equatable {
    var fullPromptCount = 0
    var normalPromptCount = 0
    var slowPromptCount = 0
    var userReplayCount = 0
    var systemPromptCount = 0
    var systemReplayCount = 0
    var lastPlayback: P42PlaybackState = .idle
    var presentedHintLevels: Set<Int> = []
    var positionFeedbackShown = false
    var demonstrationPresented = false
    var demonstrationCompleted = false
    var validMistakes = 0
    var correctedMistakes = 0
    var legacyDetailsUnknown = false

    /// Only events from the exact session and node up to the saved answer may be supplied.
    init(events: [P42Receipt]) {
        var requests: [UUID: (slow: Bool, trigger: P42PlaybackTrigger)] = [:]
        var started: Set<UUID> = []
        var wrong: Set<UUID> = []
        var corrected: Set<UUID> = []
        for e in events {
            switch e.operation {
            case .play(let token, _, _):
                lastPlayback = .requested
                // V1 did not persist a start or the true trigger. Do not infer them.
                requests[token] = nil
                legacyDetailsUnknown = true
            case let .playRequested(token, slow, trigger):
                lastPlayback = .requested
                requests[token] = (slow, trigger)
            case let .audioStarted(token, _, _):
                lastPlayback = .started
                started.insert(token)
            case let .finishedAudio(token, _):
                lastPlayback = .finished
                if let request = requests[token], started.contains(token) {
                    if request.trigger == .systemFeedback {
                        systemPromptCount += 1
                        if fullPromptCount > 0 { systemReplayCount += 1 }
                    } else if fullPromptCount > 0 { userReplayCount += 1 }
                    if request.slow { slowPromptCount += 1 } else { normalPromptCount += 1 }
                } else { legacyDetailsUnknown = true }
                fullPromptCount += 1
            case .failedAudio:
                lastPlayback = .failed
            case .interrupted, .audioInterrupted:
                lastPlayback = .interrupted
            case .hintPresented(let level):
                presentedHintLevels.insert(level)
            case .wordPresented where e.outcome == "relatedWord":
                presentedHintLevels.insert(4)
            case .positionFeedbackPresented:
                positionFeedbackShown = true
            case .demoPresented:
                demonstrationPresented = true
                presentedHintLevels.insert(7)
            case .demoCompleted:
                demonstrationCompleted = true
            case .hint, .inspect:
                legacyDetailsUnknown = true
            case .correction(let id):
                corrected.insert(id)
            default:
                break
            }
            if e.outcome == "wrongObject" || e.outcome == "wrongPosition" { wrong.insert(e.id) }
        }
        correctedMistakes = wrong.intersection(corrected).count
        validMistakes = wrong.count - correctedMistakes
    }

    var permitsAnswer: Bool { fullPromptCount > 0 || presentedHintLevels.contains(where: { $0 >= 5 }) }

    var assessmentForCorrectAction: P42Assessment {
        if demonstrationPresented { return .afterDemo }
        if fullPromptCount == 0 { return .visualOnly }
        if !presentedHintLevels.isEmpty || positionFeedbackShown || userReplayCount > 0 || slowPromptCount > 0 {
            return .assisted
        }
        if validMistakes + correctedMistakes > 0 { return .afterRetry }
        return legacyDetailsUnknown ? .evidenceUnknown : .independentFirst
    }
}

enum P42Operation: Codable, Equatable {
    case play(UUID, slow: Bool, replay: Bool) // decoded legacy event
    case playRequested(UUID, slow: Bool, trigger: P42PlaybackTrigger)
    case audioStarted(UUID, source: String, rate: Double)
    case finishedAudio(UUID, source: String)
    case failedAudio(UUID)
    case interrupted(UUID) // decoded legacy event
    case audioInterrupted(UUID, reason: P42InterruptionReason)
    case tapped(RoomObject)
    case dropped(RoomObject, RoomObject?)
    case blank
    case hint(Int) // decoded legacy event, displayed intent is unknown
    case hintRequested(Int)
    case hintPresented(Int)
    case demoRequested(UUID)
    case demoPresented(UUID)
    case demoCompleted(UUID)
    case positionFeedbackPresented
    case hideHint
    case explore(Bool)
    case inspect(RoomObject) // decoded legacy event
    case wordRequested(RoomObject)
    case wordPresented(RoomObject)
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
    var factsVersion: Int? = nil
}

struct P42Snapshot: Codable, Equatable {
    var schema = 2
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

    var currentEvents: [P42Receipt] {
        events.filter { $0.session == session && $0.node == node }
    }
    var currentEvidence: P42Evidence { P42Evidence(events: currentEvents) }
    var playbackState: P42PlaybackState { currentEvidence.lastPlayback }

    // Only the current session/node can own an inline caption. H7 and word cards are
    // not inline captions. Closing UI does not discard the underlying exposure fact.
    var visibleHintLevel: Int {
        for e in currentEvents.reversed() {
            switch e.operation {
            case .hideHint: return 0
            case .hintPresented(let level): return (3...6).contains(level) ? level : 0
            case .hint: return 0 // V1 does not distinguish request from actual presentation.
            case .demoPresented: return 0
            default: continue
            }
        }
        return 0
    }

    var supported: Bool {
        guard (schema == 1 || schema == 2), revision == events.count, mistakes >= 0, (0...7).contains(hint),
              !bookOnDesk || node == .finished,
              selection == nil || (node == .placeBook && selection == .book && !exploring),
              Set(events.map(\.id)).count == events.count,
              Set(results.map(\.id)).count == results.count else { return false }
        let resultByID = Dictionary(uniqueKeysWithValues: results.map { ($0.id, $0) })
        guard events.last?.afterDesk == bookOnDesk || events.isEmpty else { return false }
        struct Scope: Hashable { let session: UUID; let node: P42Node }
        var facts: [Scope: [P42Receipt]] = [:]
        var completions = 0
        for event in events {
            guard event.factsVersion == nil || (schema == 2 && event.factsVersion == 2) else { return false }
            let scope = Scope(session: event.session, node: event.node)
            if event.outcome == "completed" {
                completions += 1
                guard let result = resultByID[event.id], result.node != .finished, result.node == event.node,
                      result.occurredAt == event.occurredAt, result.timeZoneIdentifier == event.timeZoneIdentifier
                else { return false }
                if event.factsVersion == 2 {
                    let expected = P42Evidence(events: facts.removeValue(forKey: scope) ?? [])
                    guard expected.permitsAnswer, result.evidence == expected,
                          result.assessment == expected.assessmentForCorrectAction else { return false }
                } else {
                    guard result.evidence == nil else { return false }
                    facts.removeValue(forKey: scope)
                }
            } else if event.outcome == "skipped" {
                facts.removeValue(forKey: scope)
            } else {
                facts[scope, default: []].append(event)
            }
        }
        return completions == results.count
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
    #if DEBUG
    @MainActor private final class AdvanceFailureFixture {
        var consumed = false
    }
    private let advanceFailure: AdvanceFailureFixture?
    #endif

    init(file: URL? = nil, beforeWrite: (() throws -> Void)? = nil) {
        let manager = FileManager.default
        let base = manager.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("P42Prototype", isDirectory: true)
        #if DEBUG
        let env = ProcessInfo.processInfo.environment
        let testID = env["P42_FIXTURE_SESSION"].flatMap(UUID.init(uuidString:))
        advanceFailure = file == nil && testID != nil && env["P42_UI_FAIL_NEXT_S04_ADVANCE"] == "1"
            ? AdvanceFailureFixture() : nil
        #else
        let testID: UUID? = nil
        #endif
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
        #if DEBUG
        if let advanceFailure, !advanceFailure.consumed, old.node == .findBook, next.node == .placeBook,
           event.outcome == "completed" {
            advanceFailure.consumed = true
            throw Failure.unavailable
        }
        #endif
        try beforeWrite?()
        let data = try JSONEncoder().encode(next)
        guard data.count <= 24 * 1024 * 1024 else { throw Failure.unavailable }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        return next
    }
}
