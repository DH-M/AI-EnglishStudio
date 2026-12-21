import Foundation

// P4.2.0: a read-only projection of *prototype* facts, never a learning database
// or mastery evaluator. No extra persistence; restore/replay recomputes the same view.
enum P42Goal: Int, CaseIterable {
    case off = 0, one = 1, three = 3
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
    }
    struct Summary: Equatable {
        fileprivate(set) var totalXP = 0
        fileprivate(set) var dayXP = 0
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
    static func summary(results: [P42Result], day: String, goal: P42Goal = .three) -> Summary {
        let committed: [Fact] = results.compactMap { result in
            let task: TaskID
            switch result.node {
            case .findBook: task = .findBook
            case .placeBook: task = .placeBook
            case .finished: return nil
            }
            return Fact(id: result.id, profile: prototypeProfile, task: task,
                        occurredAt: result.occurredAt, learningDay: result.learningDay,
                        timeZoneIdentifier: result.timeZoneIdentifier, action: .userCompleted(result.assessment))
        }
        return project(committed, profile: prototypeProfile, day: day, goal: goal)
    }

    // Inputs are in commit order. Freeze the original day (not today's time zone).
    // Within one profile and this XP rule there is one award per (day, task).
    static func project(_ facts: [Fact], profile: String, day: String, goal: P42Goal = .three) -> Summary {
        var view = Summary(goal: goal)
        var seen: [UUID: Fact] = [:]
        var awarded: [String: Set<TaskID>] = [:]
        for fact in facts where fact.profile == profile {
            if let prior = seen[fact.id] {
                if prior != fact { view.rejectedConflicts += 1 }
                continue
            }
            seen[fact.id] = fact
            guard case .userCompleted(let assessment) = fact.action else { continue }
            view.validCompletions += 1 // repeated practice remains a fact, even for 0 new XP
            if awarded[fact.learningDay, default: []].insert(fact.task).inserted {
                view.totalXP += 5
            }
            if fact.task == .placeBook {
                view.badges.insert(.deskSetup)
            } else if assessment == .independentFirst {
                view.badges.insert(.firstFind)
            }
        }
        if awarded.count >= 3 { view.badges.insert(.threeDays) }
        view.dayNodeCount = awarded[day]?.count ?? 0
        view.dayXP = view.dayNodeCount * 5
        return view
    }
}
