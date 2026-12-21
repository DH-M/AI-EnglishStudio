import Foundation
import XCTest
@testable import EnglishStudioSpike

// Synthetic inputs, deterministic dates, and a unique test-only preferences suite.
// Never accesses the production defaults domain, SQLite, or personal recordings.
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
        XCTAssertTrue(view.goalMet)
        XCTAssertEqual(view.goal, .two)
        XCTAssertEqual(view.badges, [.deskSetup])
        let restored = P42Rewards.summary(results: [s04, s05, end], day: firstDay,
                                          sessionResultIDs: [s04.id, s05.id, end.id])
        XCTAssertEqual(restored.sessionXP, 10)
        XCTAssertEqual(restored.totalXP, 10)
        XCTAssertEqual(restored.badges, [.deskSetup])
        XCTAssertTrue(restored.sessionNewBadges.isEmpty) // legacy results have no R2 evidence
        var days = (0..<9).map { fact($0, .findBook, .userCompleted(.afterRetry), dayOffset: $0) }
        XCTAssertEqual(P42Rewards.project(days, profile: profile, day: firstDay).practiceLevel, 1)
        days.append(fact(9, .findBook, .userCompleted(.afterRetry), dayOffset: 9))
        let level = P42Rewards.project(days, profile: profile, day: firstDay)
        XCTAssertEqual(level.practiceLevel, 2)
        XCTAssertEqual(level.totalXP, 50)
        XCTAssertFalse(level.badges.contains(.firstFind))
    }

    func testSameDayRoundsDoNotRepeatXPOrNewBadges() {
        let one = fact(1, .findBook, .userCompleted(.independentFirst))
        let two = fact(2, .placeBook, .userCompleted(.afterDemo))
        let skipped = fact(3, .findBook, .skipped)
        let three = fact(4, .findBook, .userCompleted(.assisted))
        let demo = fact(5, .placeBook, .automaticDemo)
        let four = fact(6, .placeBook, .userCompleted(.visualOnly))
        let first = P42Rewards.project([one, two], profile: profile, day: firstDay,
                                       sessionResultIDs: [one.id, two.id])
        XCTAssertEqual(first.sessionXP, 10)
        XCTAssertEqual(first.dayXP, 10)
        XCTAssertEqual(first.totalXP, 10)
        XCTAssertEqual(first.sessionNewBadges, [.firstFind, .deskSetup])
        XCTAssertTrue(first.goalMet)

        let second = P42Rewards.project([one, two, skipped, three, demo, four, four],
                                        profile: profile, day: firstDay,
                                        sessionResultIDs: [skipped.id, three.id, demo.id, four.id])
        XCTAssertEqual(second.sessionXP, 0)
        XCTAssertEqual(second.dayXP, 10)
        XCTAssertEqual(second.totalXP, 10)
        XCTAssertTrue(second.sessionNewBadges.isEmpty)
        XCTAssertEqual(second.badges, first.badges)
        XCTAssertEqual(second.validCompletions, 4)
    }

    func testRoundSpanningDaysDoesNotRewriteFrozenHistory() {
        let prior = fact(1, .findBook, .userCompleted(.assisted))
        let start = fact(2, .findBook, .userCompleted(.independentFirst), dayOffset: 1)
        let finish = fact(3, .placeBook, .userCompleted(.afterDemo), dayOffset: 6)
        let inputs = [prior, start, finish, finish] // retry after the last commit
        let summary = P42Rewards.project(inputs, profile: profile, day: finish.learningDay,
                                         sessionResultIDs: [start.id, finish.id])
        XCTAssertEqual(summary.sessionXP, 10)
        XCTAssertEqual(summary.dayXP, 5)
        XCTAssertEqual(summary.totalXP, 15)
        XCTAssertEqual(summary.sessionNewBadges, [.firstFind, .deskSetup, .threeDays])
        XCTAssertEqual(summary.validCompletions, 3)
        XCTAssertFalse(summary.goalMet)

        let westDay = P42Rewards.localDay(at: finish.occurredAt, timeZone: la)
        XCTAssertNotEqual(westDay, finish.learningDay)
        let restored = P42Rewards.project(inputs, profile: profile, day: westDay,
                                          sessionResultIDs: [start.id, finish.id])
        XCTAssertEqual(restored.sessionXP, summary.sessionXP)
        XCTAssertEqual(restored.totalXP, summary.totalXP)
        XCTAssertEqual(restored.sessionNewBadges, summary.sessionNewBadges)
        XCTAssertEqual(restored.dayXP, 0)
    }

    func testLaterIndependentRoundCanUnlockBadgeWithoutRepeatXP() {
        let assisted = fact(1, .findBook, .userCompleted(.assisted))
        let independent = fact(2, .findBook, .userCompleted(.independentFirst))
        let later = P42Rewards.project([assisted, independent], profile: profile, day: firstDay,
                                       sessionResultIDs: [independent.id])
        XCTAssertEqual(later.sessionXP, 0)
        XCTAssertEqual(later.dayXP, 5)
        XCTAssertEqual(later.totalXP, 5)
        XCTAssertEqual(later.sessionNewBadges, [.firstFind])

        var historic = independent
        historic.canReportNewBadge = false
        let historical = P42Rewards.project([assisted, historic], profile: profile, day: firstDay,
                                             sessionResultIDs: [historic.id])
        XCTAssertEqual(historical.badges, [.firstFind])
        XCTAssertTrue(historical.sessionNewBadges.isEmpty)
    }

    func testUnknownLegacyRoundCountsPersonalCompletionWithoutUnlockingBadges() {
        let first = fact(1, .findBook, .userCompleted(.assisted))
        let second = fact(2, .findBook, .userCompleted(.afterRetry), dayOffset: 1)
        let unknown = fact(3, .placeBook, .userCompleted(.evidenceUnknown), dayOffset: 3)
        let prior = [first, second, unknown]
        let restored = P42Rewards.project(prior, profile: profile, day: unknown.learningDay,
                                          sessionResultIDs: [unknown.id])
        XCTAssertEqual(restored.sessionXP, 5)
        XCTAssertEqual(restored.totalXP, 15)
        XCTAssertTrue(restored.badges.isEmpty)
        XCTAssertTrue(restored.sessionNewBadges.isEmpty)

        let known = fact(4, .placeBook, .userCompleted(.assisted), dayOffset: 3)
        let later = P42Rewards.project(prior + [known], profile: profile, day: unknown.learningDay,
                                       sessionResultIDs: [known.id])
        XCTAssertEqual(later.sessionXP, 0)
        XCTAssertEqual(later.totalXP, 15)
        XCTAssertEqual(later.sessionNewBadges, [.deskSetup, .threeDays])
    }

    @MainActor
    func testCommittedRewardsSurviveFailedSaveRetryAndReopenWithoutRepeating() throws {
        enum InjectedWriteFailure: Error { case once }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("p42-rewards-fixture.json")
        let date = firstInstant
        let zone = shanghai
        var failNext = false
        let fixture = P42Sandbox(file: file, beforeWrite: {
            if failNext {
                failNext = false
                throw InjectedWriteFailure.once
            }
        })
        let session = P42Session(store: fixture, now: { date }, zone: { zone })

        @MainActor func hear(_ target: P42Session) throws {
            let token = try XCTUnwrap(target.playbackBegan())
            XCTAssertTrue(target.playbackStarted(token, source: "bundled", rate: 1))
            target.playbackFinished(token)
        }
        @MainActor func rewards(_ target: P42Session) -> P42Rewards.Summary {
            let snapshot = target.snapshot
            let ids = Set(snapshot.events.lazy.filter { $0.session == snapshot.session }.map(\.id))
            return P42Rewards.summary(results: snapshot.results, day: firstDay, sessionResultIDs: ids)
        }

        try hear(session)
        session.tap(.book)
        try hear(session)
        failNext = true
        session.drop(.book, on: .desk)
        XCTAssertNotNil(session.failure)
        XCTAssertEqual(rewards(session).totalXP, 5)
        XCTAssertEqual(rewards(session).sessionNewBadges, [.firstFind])

        session.retrySave()
        XCTAssertNil(session.failure)
        let committed = rewards(session)
        XCTAssertEqual(committed.sessionXP, 10)
        XCTAssertEqual(committed.dayXP, 10)
        XCTAssertEqual(committed.totalXP, 10)
        XCTAssertEqual(committed.sessionNewBadges, [.firstFind, .deskSetup])
        XCTAssertTrue(committed.goalMet)
        session.retrySave()
        XCTAssertEqual(rewards(session), committed)

        let reopened = P42Session(store: P42Sandbox(file: file), now: { date }, zone: { zone })
        XCTAssertEqual(rewards(reopened), committed)
        reopened.restartPractice()
        try hear(reopened)
        reopened.tap(.book)
        try hear(reopened)
        reopened.drop(.book, on: .desk)
        XCTAssertNil(reopened.failure)
        let repeated = rewards(reopened)
        XCTAssertEqual(repeated.validCompletions, 4)
        XCTAssertEqual(repeated.sessionXP, 0)
        XCTAssertEqual(repeated.dayXP, 10)
        XCTAssertEqual(repeated.totalXP, 10)
        XCTAssertTrue(repeated.sessionNewBadges.isEmpty)
    }

    func testPrototypePreferencesPersistIndependentlyWithReachableDefaults() throws {
        let name = "P42RewardTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let store = P42RewardPreferencesStore(defaults: defaults)
        XCTAssertEqual(P42Goal.allCases, [.off, .one, .two])
        XCTAssertEqual(store.load(), P42RewardPreferences(goal: .two, showsRewards: true))

        store.save(P42RewardPreferences(goal: .off, showsRewards: true))
        let reopened = P42RewardPreferencesStore(defaults: try XCTUnwrap(UserDefaults(suiteName: name)))
        XCTAssertEqual(reopened.load(), P42RewardPreferences(goal: .off, showsRewards: true))

        var prefs = reopened.load()
        prefs.showsRewards = false
        reopened.save(prefs)
        XCTAssertEqual(store.load(), P42RewardPreferences(goal: .off, showsRewards: false))

        prefs.goal = .one
        reopened.save(prefs)
        XCTAssertEqual(store.load(), P42RewardPreferences(goal: .one, showsRewards: false))
    }

    func testUnrecognizedPrototypePreferenceFallsBackWithoutRewritingOnLoad() throws {
        let name = "P42RewardTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let old = Data(#"{"goal":3,"showsRewards":false}"#.utf8)
        defaults.set(old, forKey: P42RewardPreferencesStore.storageKey)
        XCTAssertEqual(P42RewardPreferencesStore(defaults: defaults).load(), P42RewardPreferences())
        XCTAssertEqual(defaults.data(forKey: P42RewardPreferencesStore.storageKey), old)
    }
}
