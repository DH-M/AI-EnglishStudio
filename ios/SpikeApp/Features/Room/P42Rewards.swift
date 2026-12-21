import Foundation

enum P42Goal: Int, CaseIterable, Codable {
    case off = 0, one = 1, two = 2
}

struct P42RewardPreferences: Codable, Equatable {
    var goal: P42Goal = .two
    var showsRewards = true
}

/// A local presentation preference only. Practice facts and the production settings
/// system do not depend on it. Merely loading an invalid preference never writes.
struct P42RewardPreferencesStore {
    static let storageKey = "aiEnglishStudio.p42Prototype.rewardPreferences.v1"
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func load() -> P42RewardPreferences {
        guard let data = defaults.data(forKey: Self.storageKey),
              let saved = try? JSONDecoder().decode(P42RewardPreferences.self, from: data) else {
            return P42RewardPreferences()
        }
        return saved
    }

    func save(_ preferences: P42RewardPreferences) {
        guard let data = try? JSONEncoder().encode(preferences) else { return }
        defaults.set(data, forKey: Self.storageKey)
    }
}

enum P42Badge: String, Hashable {
    case firstFind, deskSetup, threeDays
    var title: String {
        switch self {
        case .firstFind: return "初次找对"
        case .deskSetup: return "整理书桌"
        case .threeDays: return "坚持练习"
        }
    }
}

// Read-only projection of prototype facts; never a learning database or mastery evaluator.
enum P42Rewards {
    // Audit label only: neither fact identity nor reward uniqueness includes it.
    static let ruleVersion = 1
    static let prototypeProfile = "p42.synthetic"
    enum TaskID: String, Hashable {
        case findBook = "S04a", findCup = "S04b", findDesk = "S04c", placeBook = "S05"
    }
    enum Action: Equatable {
        case userCompleted(P42Assessment)
        case played, automaticDemo, skipped, incorrect, interrupted
    }
    struct Fact: Equatable {
        let id: UUID
        let profile: String
        let task: TaskID
        let occurredAt: Date
        let learningDay: String
        let timeZoneIdentifier: String
        let action: Action
        // Old results retain their original rewards. They cannot newly unlock a badge
        // on re-open just because R2 can now show more detailed evidence.
        var canReportNewBadge = true
    }
    struct Summary: Equatable {
        fileprivate(set) var totalXP = 0
        fileprivate(set) var dayXP = 0
        fileprivate(set) var sessionXP = 0
        fileprivate(set) var sessionNewBadges: Set<P42Badge> = []
        fileprivate(set) var dayNodeCount = 0
        fileprivate(set) var validCompletions = 0
        fileprivate(set) var rejectedConflicts = 0
        fileprivate(set) var badges: Set<P42Badge> = []
        let goal: P42Goal
        var practiceLevel: Int { 1 + totalXP / 50 }
        var goalMet: Bool { goal != .off && dayNodeCount >= goal.rawValue }
    }

    static func localDay(at date: Date, timeZone: TimeZone) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)
    }

    // Each result comes from a learner's completed interaction, never playback,
    // a skipped node or an animation. The two-task prototype cannot fake a third task.
    static func summary(results: [P42Result], day: String, goal: P42Goal = .two,
                        sessionResultIDs: Set<UUID> = []) -> Summary {
        let committed: [Fact] = results.compactMap { result in
            let task: TaskID
            switch result.node {
            case .findBook: task = .findBook
            case .placeBook: task = .placeBook
            case .finished: return nil
            }
            return Fact(id: result.id, profile: prototypeProfile, task: task,
                        occurredAt: result.occurredAt, learningDay: result.learningDay,
                        timeZoneIdentifier: result.timeZoneIdentifier, action: .userCompleted(result.assessment),
                        canReportNewBadge: result.evidence != nil)
        }
        return project(committed, profile: prototypeProfile, day: day, goal: goal,
                       sessionResultIDs: sessionResultIDs)
    }

    // Inputs are in commit order. Freeze the original day (not today's time zone).
    // Within one profile and this XP rule there is one award per (day, task).
    // Attribute an award on its first qualifying commit, not on the result currently
    // selected by the UI. A round that spans midnight can include XP from both days.
    static func project(_ facts: [Fact], profile: String, day: String, goal: P42Goal = .two,
                        sessionResultIDs: Set<UUID> = []) -> Summary {
        var view = Summary(goal: goal)
        var seen: [UUID: Fact] = [:]
        var awarded: [String: Set<TaskID>] = [:]
        func unlock(_ badge: P42Badge, inSession: Bool) {
            if view.badges.insert(badge).inserted, inSession {
                view.sessionNewBadges.insert(badge)
            }
        }
        for fact in facts where fact.profile == profile {
            if let prior = seen[fact.id] {
                if prior != fact { view.rejectedConflicts += 1 }
                continue
            }
            seen[fact.id] = fact
            guard case .userCompleted(let assessment) = fact.action else { continue }
            let inSession = sessionResultIDs.contains(fact.id)
            let canReportNewBadge = inSession && fact.canReportNewBadge
            view.validCompletions += 1 // repeated practice remains a fact, even for 0 new XP
            if awarded[fact.learningDay, default: []].insert(fact.task).inserted {
                view.totalXP += 5
                if inSession { view.sessionXP += 5 }
            }
            // A new personal completion of an old, ambiguous attempt still earns practice
            // XP. Do not unlock badges from that transition; keep existing historical badges.
            guard assessment != .evidenceUnknown else { continue }
            if fact.task == .placeBook {
                unlock(.deskSetup, inSession: canReportNewBadge)
            } else if assessment == .independentFirst {
                unlock(.firstFind, inSession: canReportNewBadge)
            }
            if awarded.count >= 3 { unlock(.threeDays, inSession: canReportNewBadge) }
        }
        view.dayNodeCount = awarded[day]?.count ?? 0
        view.dayXP = view.dayNodeCount * 5
        return view
    }
}
