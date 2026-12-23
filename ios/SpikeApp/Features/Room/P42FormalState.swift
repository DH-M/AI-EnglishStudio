import Foundation

/// This is a small replaceable *current round* checkpoint, not an unbounded event journal.
struct P42FormalState: Codable, Equatable {
    struct Hearing: Codable, Equatable {
        let token: UUID, taskID: String, attempt: UUID
        let clipID, entry, trigger: String
        let requestedRate: Double
        var originCourseVersion: Int? = nil // stale, interrupted playback retains its original resource version
        var source: String? = nil
        var actualRate: Double? = nil
        var originAttempt: UUID? = nil // feedback/review belongs to the completed item, not the new prompt.
    }
    struct Attempt: Codable, Equatable {
        var id = UUID()
        var v2WordReceiptCount: Int? = nil // subset of receiptCount observed under the v2 word prompt
        var earlyAction: Bool? = nil
        var previewContext: String? = nil
        var receiptCount = 0, errors = 0
        var slowHeard = false, normalHeard = false, voluntaryReplay = false, correctionReplay = false
        var demoFinished = false
        var permits = Set<String>()  // durable before display; not a claim that it was seen
        var help = Set<String>(), corrected = false, pendingWrong: String?
        var active: Hearing?
    }
    struct Result: Codable, Equatable {
        let taskID, outcome: String
        let attempt: Attempt
    }
    let schema: Int
    var courseVersion: Int
    var feedback: P42FeedbackCheckpoint?
    var engagedSeconds: Double?
    var order: [String]?
    var learned: Set<String>?
    var bookmarks: [String:Data]?
    var layoutPresetNotice: String?
    var parentMode: String?
    var session = UUID(), group = "core", index = 0, attempt = Attempt()
    var positions: [String:String] = [:]       // movable id -> zone id or held
    var results: [Result] = []
    init(version: Int) { schema = 1; courseVersion = version }
    func plan(_ c: P42FormalCourse) -> [P42FormalCourse.Node] { switch group {
        case "core": return c.core
        case "extension": return c.practice
        default: return (order ?? []).compactMap { id in c.allNodes.first { $0.id == id } }
        } }
    func node(_ c: P42FormalCourse) -> P42FormalCourse.Node? {
        let n = plan(c); return n.indices.contains(index) ? n[index] : nil
    }
    func valid(for c: P42FormalCourse) -> Bool {
        let list = plan(c)
        guard schema == 1, courseVersion == c.version, Self.modes.contains(group),
              orderIsLegal(c),
              layoutPresetNotice == nil || c.layoutPresets.contains(where:{$0.id==layoutPresetNotice}),
              (engagedSeconds ?? 0).isFinite, (engagedSeconds ?? 0) >= 0,
              feedback?.matches(self, course:c) != false,
              bookmarks?.keys.allSatisfy({ Self.modes.contains($0) }) != false,
              bookmarks?.values.allSatisfy({ $0.count <= 64 * 1024 }) != false,
              (0...list.count).contains(index), results.map(\.taskID) == Array(list.prefix(index)).map(\.id),
              positions.allSatisfy({ key, pos in c.item(key)?.movable == true && (pos == "held" || c.zones.contains { $0.id == pos }) })
        else { return false }
        // A parked mode is one bounded, nonrecursive snapshot. Validate even the
        // unopened decks before allowing their containing checkpoint to be saved.
        if let parked=bookmarks {
            for (key,bytes) in parked {
                guard let snapshot=try? JSONDecoder().decode(Self.self,from:bytes),
                      snapshot.group==key, snapshot.bookmarks==nil, snapshot.attempt.active==nil,
                      snapshot.valid(for:c) else { return false }
            }
        }
        let allowed = Set(["english","chinese","keyword","range","demo","card","reading","chunk","explore"])
        func sane(_ a:Attempt) -> Bool {
            (0...10_000_000).contains(a.receiptCount) && (0...10_000_000).contains(a.errors) && a.help.isSubset(of:allowed) && a.permits.isSubset(of:allowed)
                && (a.receiptCount > 0) == (a.normalHeard || a.slowHeard)
                && (a.previewContext == nil || ["card","review"].contains(a.previewContext ?? ""))
                && (a.v2WordReceiptCount.map { courseVersion >= 3 && $0 > 0 && $0 <= a.receiptCount } ?? true)
                && (!a.demoFinished || a.help.contains("demo"))
                && (a.pendingWrong == nil || c.item(a.pendingWrong ?? "") != nil)
        }
        guard sane(attempt), results.allSatisfy({ r in
            sane(r.attempt) && r.attempt.active == nil && r.attempt.pendingWrong == nil &&
                (r.outcome == "skipped" || (group != "core" && r.outcome == "alreadyThere") || r.outcome == Self.classify(r.attempt) &&
                    (r.attempt.earlyAction == true || r.attempt.receiptCount > 0 || !r.attempt.help.isDisjoint(with:["english","chinese","keyword","demo","card","reading","chunk"])))
        }) else { return false }
        if group == "core" {
            let placement = results.first { $0.taskID == "S05" && $0.outcome != "skipped" }
            if placement == nil && !positions.isEmpty { return false }
            if placement != nil && positions != ["book":"on-desk"] { return false }
        }
        if let h = attempt.active {
            return h.attempt == attempt.id && c.clip(h.clipID) != nil &&
                (h.entry == "prompt" ? (h.taskID == node(c)?.id && (h.clipID == node(c)?.audioID ||
                    (c.version == 3 && h.originCourseVersion == 2 && node(c)?.group == "word" &&
                     h.clipID == "sam-word-"+(node(c)?.target ?? "")))) : c.allNodes.contains { $0.id == h.taskID }) &&
                [0.8,1.0].contains(h.requestedRate)
        }
        return true
    }
    var eligible: Bool { attempt.receiptCount > 0 || !attempt.help.isDisjoint(with:["english","chinese","keyword","demo","card","reading","chunk"]) }
    /// Single receipt gate shared by the real AV delegate and deterministic stale-callback tests.
    @discardableResult
    mutating func finishAudio(session expectedSession: UUID, attempt expectedAttempt: UUID, taskID: String,
                              token: UUID, course: P42FormalCourse) -> Bool {
        guard session == expectedSession, attempt.id == expectedAttempt,
              let h = attempt.active, h.attempt == expectedAttempt, h.taskID == taskID,
              h.token == token, h.source != nil, h.actualRate != nil,
              h.originCourseVersion == nil || h.originCourseVersion == course.version else { return false }
        if h.entry == "prompt" {
            guard let n = node(course), n.id == taskID, n.audioID == h.clipID else { return false }
            if attempt.receiptCount > 0 && h.trigger == "user" { attempt.voluntaryReplay = true }
            if h.trigger == "systemCorrection" { attempt.correctionReplay = true }
            attempt.receiptCount += 1
            if h.requestedRate == 0.8 { attempt.slowHeard = true } else { attempt.normalHeard = true }
        }
        attempt.active = nil
        return true
    }
    mutating func confirmWrong() {
        if attempt.pendingWrong != nil { attempt.errors += 1; attempt.pendingWrong = nil }
    }
    static func classify(_ a: Attempt) -> String {
        if a.earlyAction == true { return "earlyAction" }
        if a.receiptCount == 0 { return "visualOnly" }
        if a.demoFinished { return "afterDemo" }
        if a.previewContext != nil || !a.help.isEmpty || !a.permits.isEmpty { return "assisted" }
        if a.errors > 0 || a.correctionReplay { return "afterRetry" }
        if a.corrected { return "corrected" }
        if a.voluntaryReplay { return "afterReplay" }
        if a.slowHeard { return "slow" }
        return "independentFirst"
    }
    mutating func resolve(_ node: P42FormalCourse.Node, skip: Bool, zone: String? = nil, unchanged: Bool = false) -> String {
        confirmWrong()
        let disposition = skip ? "skipped" : (unchanged ? "alreadyThere" : Self.classify(attempt))
        if !skip && !unchanged && disposition != "earlyAction" { var ids = learned ?? []; ids.insert(node.id); learned = ids }
        if !skip, let zone { positions[node.target] = zone }
        attempt.active = nil
        results.append(.init(taskID:node.id, outcome:disposition, attempt:attempt))
        index += 1; attempt = Attempt()
        if ["card","review"].contains(group) { attempt.previewContext = group }
        return disposition
    }
}
