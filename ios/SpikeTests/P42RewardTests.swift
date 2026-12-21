import Foundation
import XCTest
@testable import EnglishStudioSpike

// Synthetic inputs, deterministic dates; no SQLite, defaults, recording or file access.
final class P42RewardTests: XCTestCase {
    private typealias Fact = P42Rewards.Fact
    private let firstInstant = Date(timeIntervalSince1970: 1_797_872_400) // 2026-12-21 17:00 UTC
    private let shanghai = TimeZone(identifier: "Asia/Shanghai")!
    private let la = TimeZone(identifier: "America/Los_Angeles")!
    private let firstDay = "2026-12-22"
    private let profile = "fixture-a"

    private func fact(_ number: Int, _ task: P42Rewards.TaskID, _ action: P42Rewards.Action,
                      dayOffset: Int = 0, profile: String = "fixture-a") -> Fact {
        let date = firstInstant.addingTimeInterval(Double(dayOffset) * 86_400)
        return Fact(id: UUID(uuidString: String(format: "00000000-0000-4000-8000-%012d", number))!,
                    profile: profile, task: task, occurredAt: date,
                    learningDay: P42Rewards.localDay(at: date, timeZone: shanghai),
                    timeZoneIdentifier: shanghai.identifier, action: action)
    }

    func testWorkedExampleAndSameDayReplay() {
        let inputs = [fact(1, .findBook, .userCompleted(.independentFirst)),
                      fact(2, .findCup, .userCompleted(.independentFirst)),
                      fact(3, .findDesk, .userCompleted(.assisted)),
                      fact(4, .placeBook, .userCompleted(.afterDemo))]
        let view = P42Rewards.project(inputs, profile: profile, day: firstDay)
        XCTAssertEqual(view.dayXP, 20)
        XCTAssertEqual(view.totalXP, 20)
        XCTAssertEqual(view.dayNodeCount, 4)
        XCTAssertEqual(view.validCompletions, 4)
        XCTAssertEqual(view.badges, [.firstFind, .deskSetup])
        XCTAssertTrue(view.goalMet)
        let rerun = [P42Rewards.TaskID.findBook, .findCup, .findDesk, .placeBook]
            .enumerated().map { fact(10 + $0.offset, $0.element, .userCompleted(.independentFirst)) }
        let replay = P42Rewards.project(inputs + rerun, profile: profile, day: firstDay)
        XCTAssertEqual(replay.totalXP, 20)
        XCTAssertEqual(replay.dayNodeCount, 4)
        XCTAssertEqual(replay.validCompletions, 8)
        XCTAssertEqual(replay.badges, view.badges)
    }

    func testNonconsecutiveDaysAndFrozenLocalDay() {
        XCTAssertEqual(P42Rewards.localDay(at: firstInstant, timeZone: la), "2026-12-21")
        let start = fact(1, .findBook, .userCompleted(.independentFirst))
        XCTAssertEqual(start.learningDay, firstDay)
        XCTAssertEqual(start.timeZoneIdentifier, shanghai.identifier)
        let west = P42Rewards.project([start], profile: profile, day: "2026-12-21")
        XCTAssertEqual(west.dayXP, 0)
        XCTAssertEqual(west.totalXP, 5)
        let next = fact(2, .findBook, .userCompleted(.afterRetry), dayOffset: 1)
        let two = P42Rewards.project([start, next], profile: profile, day: next.learningDay)
        XCTAssertEqual(two.dayXP, 5)
        XCTAssertEqual(two.totalXP, 10)
        XCTAssertFalse(two.badges.contains(.threeDays))
        let third = fact(3, .findDesk, .userCompleted(.assisted), dayOffset: 6)
        let away = P42Rewards.project([start, next, third], profile: profile, day: third.learningDay)
        XCTAssertEqual(away.totalXP, 15)
        XCTAssertEqual(away.badges, [.firstFind, .threeDays])
    }

    func testRetryConflictAndProfiles() {
        let original = fact(1, .findDesk, .userCompleted(.assisted))
        let conflict = fact(1, .placeBook, .userCompleted(.independentFirst))
        let other = fact(1, .placeBook, .userCompleted(.afterDemo), profile: "fixture-b")
        let list = [original, original, conflict, other]
        let a = P42Rewards.project(list, profile: profile, day: firstDay)
        XCTAssertEqual(a.rejectedConflicts, 1)
        XCTAssertEqual(a.validCompletions, 1)
        XCTAssertEqual(a.dayXP, 5)
        XCTAssertTrue(a.badges.isEmpty)
        let b = P42Rewards.project(list, profile: "fixture-b", day: firstDay)
        XCTAssertEqual(b.rejectedConflicts, 0)
        XCTAssertEqual(b.totalXP, 5)
        XCTAssertEqual(b.badges, [.deskSetup])
    }

    func testExcludedEventsAndGoalOptions() {
        let unsupported: [P42Rewards.Action] = [.played, .automaticDemo, .skipped, .incorrect, .interrupted]
        let nonCompletions = unsupported.enumerated().map { fact($0.offset, .placeBook, $0.element) }
        let empty = P42Rewards.project(nonCompletions, profile: profile, day: firstDay)
        XCTAssertEqual(empty.totalXP, 0)
        XCTAssertEqual(empty.validCompletions, 0)
        XCTAssertTrue(empty.badges.isEmpty)
        let completed = nonCompletions + [fact(7, .findBook, .userCompleted(.visualOnly))]
        let one = P42Rewards.project(completed, profile: profile, day: firstDay, goal: .one)
        XCTAssertTrue(one.goalMet)
        XCTAssertFalse(one.badges.contains(.firstFind))
        XCTAssertEqual(one.dayXP, 5)
        let off = P42Rewards.project(completed, profile: profile, day: firstDay, goal: .off)
        XCTAssertFalse(off.goalMet)
        XCTAssertEqual(off.validCompletions, one.validCompletions)
        XCTAssertEqual(off.totalXP, one.totalXP)
        XCTAssertFalse(P42Rewards.project(completed, profile: profile, day: firstDay).goalMet)
        // A later genuine H0 performance may earn a badge, never a second daily XP award.
        let later = P42Rewards.project(completed + [fact(8, .findBook, .userCompleted(.independentFirst))],
                                       profile: profile, day: firstDay)
        XCTAssertEqual(later.dayXP, 5)
        XCTAssertEqual(later.validCompletions, 2)
        XCTAssertEqual(later.badges, [.firstFind])
    }

    func testNativeResultMappingAndPracticeLevel() {
        func result(_ f: Fact, _ node: P42Node, _ assessment: P42Assessment) -> P42Result {
            P42Result(id: f.id, node: node, assessment: assessment, occurredAt: f.occurredAt,
                      learningDay: f.learningDay, timeZoneIdentifier: f.timeZoneIdentifier)
        }
        let s04 = result(fact(1, .findBook, .userCompleted(.assisted)), .findBook, .assisted)
        let s05 = result(fact(2, .placeBook, .userCompleted(.afterDemo)), .placeBook, .afterDemo)
        let end = result(fact(3, .placeBook, .played), .finished, .independentFirst)
        let view = P42Rewards.summary(results: [s04, s05, end], day: firstDay)
        XCTAssertEqual(view.dayNodeCount, 2)
        XCTAssertEqual(view.dayXP, 10)
        XCTAssertFalse(view.goalMet)
        XCTAssertEqual(view.badges, [.deskSetup])
        var days = (0..<9).map { fact($0, .findBook, .userCompleted(.afterRetry), dayOffset: $0) }
        XCTAssertEqual(P42Rewards.project(days, profile: profile, day: firstDay).practiceLevel, 1)
        days.append(fact(9, .findBook, .userCompleted(.afterRetry), dayOffset: 9))
        let level = P42Rewards.project(days, profile: profile, day: firstDay)
        XCTAssertEqual(level.practiceLevel, 2)
        XCTAssertEqual(level.totalXP, 50)
        XCTAssertFalse(level.badges.contains(.firstFind))
    }
}
