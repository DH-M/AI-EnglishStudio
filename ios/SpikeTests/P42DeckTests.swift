import XCTest
@testable import EnglishStudioSpike

final class P42DeckTests: XCTestCase {
    private struct SequenceRNG:RandomNumberGenerator {
        var value:UInt64
        mutating func next()->UInt64 {
            value = value &* 6364136223846793005 &+ 1442695040888963407
            return value
        }
    }

    func testWordDeckContainsSixDistinctSamPromptsAndRestoresParentAttempt() throws {
        // Historical v2 regression, never used as the current playable pack.
        let c=try P42FormalCourse.archivedV2()
        var s=P42FormalState(version:c.version)
        let starter = s
        XCTAssertTrue(s.switchMode("words",course:c))
        XCTAssertEqual(s.plan(c).count,6)
        XCTAssertEqual(Set(s.plan(c).map(\.target)),Set(["cup","book","desk","chair","window","picture"]))
        XCTAssertTrue(s.plan(c).allSatisfy { c.clip($0.audioID)?.voice == "Sam" })
        s.attempt.help=["card"]; let parent=s
        let t=try XCTUnwrap(s.node(c))
        XCTAssertTrue(s.switchMode("card",course:c,ids:[t.id],restart:true))
        XCTAssertFalse(s.switchMode("card",course:c,ids:[t.id],restart:true))
        XCTAssertTrue(s.valid(for:c))
        let raw=try JSONEncoder().encode(s)
        s=try JSONDecoder().decode(P42FormalState.self,from:raw)
        XCTAssertTrue(s.switchMode("words",course:c))
        XCTAssertEqual(s.session,parent.session); XCTAssertEqual(s.order,parent.order)
        XCTAssertEqual(s.attempt,parent.attempt); XCTAssertEqual(s.positions,parent.positions)
        XCTAssertTrue(s.switchMode("core",course:c)); XCTAssertEqual(s.session,starter.session)
    }

    func testChallengeUsesOnlyPracticedLegalAudioAndReproducesOrder() throws {
        let c=try P42FormalCourse.load()
        var s=P42FormalState(version:c.version)
        let known: Set<String> = ["S05","S04a","W-cup","W-book","W-desk","W-chair","W-window","W-picture","X-cup-desk","removed-id"]
        var a=SequenceRNG(value:2), b=SequenceRNG(value:2), other=SequenceRNG(value:5551)
        let deck=s.challenge(known:known,course:c,using:&a)
        XCTAssertEqual(deck,s.challenge(known:known,course:c,using:&b))
        XCTAssertNotEqual(deck,s.challenge(known:known,course:c,using:&other))
        XCTAssertFalse(deck.contains("X-cup-desk")); XCTAssertFalse(deck.contains("removed-id"))
        XCTAssertEqual(Set(deck).count,deck.count); XCTAssertTrue(Set(deck).isSubset(of:known))
        XCTAssertTrue(s.challenge(known:[],course:c,using:&b).isEmpty)
        XCTAssertTrue(s.switchMode("random",course:c,ids:deck))
        XCTAssertEqual(s.plan(c).map(\.id),deck); XCTAssertTrue(s.valid(for:c))
        s.attempt.help=["chinese"]
        let restored=try JSONDecoder().decode(P42FormalState.self,from:JSONEncoder().encode(s))
        XCTAssertEqual(restored, s); XCTAssertNil(restored.attempt.active)
    }

    func testPresetPreventsCreditingStationaryCupAndLocationFollowsSavedBook() throws {
        let c=try P42FormalCourse.load()
        var s=P42FormalState(version:c.version)
        let cup=try XCTUnwrap(c.allNodes.first{$0.id=="X-cup-desk"})
        XCTAssertFalse(s.taskIsPossible(cup,in:c))
        XCTAssertTrue(s.switchMode("card",course:c,ids:[cup.id],restart:true))
        XCTAssertTrue(s.taskIsPossible(cup,in:c)); XCTAssertTrue(s.results.isEmpty)
        s.positions["book"]="on-desk"
        let instruction = try XCTUnwrap(c.core.first(where:{$0.id == "S05"}))
        XCTAssertTrue(c.cardApplies("book",to:instruction)); XCTAssertTrue(c.cardApplies("desk",to:instruction))
        XCTAssertFalse(c.cardApplies("picture",to:instruction))
        XCTAssertTrue(c.textApplies("On the desk.",to:instruction))
        let clips=try XCTUnwrap(c.placementFeedback["book"])
        XCTAssertEqual(s.projectedLocationAudio(for:"book",candidates:clips,in:c),"book-is-on-desk")
        XCTAssertNil(s.projectedLocationAudio(for:"book",candidates:["on-desk":"book-is-on-chair"],in:c))
        XCTAssertNotNil(s.layoutPresetNotice)
        s.positions["book"]="held"
        XCTAssertNil(s.projectedLocationAudio(for:"book",candidates:clips,in:c))
    }

    func testLegacyCheckpointUpgradeIsExplicitAndKeepsIdentity() throws {
        let c=try P42FormalCourse.load(), sid=UUID(), aid=UUID()
        // Independent v1 wire shape; new optional fields were not present in this file.
        let obj:[String:Any]=["schema":1,"courseVersion":1,"session":sid.uuidString,"group":"core","index":0,
            "positions":[String:String](),"results":[Any](),"attempt":["id":aid.uuidString,"receiptCount":0,"errors":0,
            "slowHeard":false,"normalHeard":false,"voluntaryReplay":false,"correctionReplay":false,"demoFinished":false,
            "permits":["chinese"],"help":["chinese"],"corrected":false] as [String:Any]]
        let data=try JSONSerialization.data(withJSONObject:obj)
        let old=try JSONDecoder().decode(P42FormalState.self,from:data)
        let new=try old.upgraded(to:c)
        XCTAssertEqual(old.courseVersion,1); XCTAssertEqual(new.courseVersion,3)
        XCTAssertEqual(new.session,sid); XCTAssertEqual(new.attempt.id,aid)
        XCTAssertEqual(new.attempt.help,["chinese"]); XCTAssertNil(new.engagedSeconds)
        XCTAssertTrue(new.valid(for:c))
        var future=old; future.courseVersion=90
        XCTAssertThrowsError(try future.upgraded(to:c))
    }
    func testCardAndReviewEntryNeverClaimsUncuedFirstResponse() throws {
        let c = try P42FormalCourse.load()
        for group in ["card","review"] {
            var s = P42FormalState(version:c.version)
            XCTAssertTrue(s.switchMode(group,course:c,ids:group == "card" ? ["W-cup"] : ["S04a","S04b"],restart:true))
            XCTAssertFalse(s.eligible, "Preview is not a completed prompt or permission to pretend one was heard")
            s.attempt.receiptCount=1; s.attempt.normalHeard=true
            XCTAssertEqual(P42FormalState.classify(s.attempt),"assisted")
            let current = try XCTUnwrap(s.node(c))
            _ = s.resolve(current,skip:false)
            XCTAssertEqual(s.results.first?.attempt.previewContext,group)
            if group == "review" { XCTAssertEqual(s.attempt.previewContext,group) }
            XCTAssertTrue(s.valid(for:c))
        }
    }
    func testShadowLayoutMakesDependentMoveReachableAndReportsPresetAfterSkip() throws {
        let c = try P42FormalCourse.load()
        var s = P42FormalState(version:c.version), rng = SequenceRNG(value:41)
        let known: Set<String> = ["X-cup-chair","X-cup-desk"]
        let ids = s.challenge(known:known,course:c,using:&rng)
        XCTAssertEqual(ids,["X-cup-chair","X-cup-desk"])
        XCTAssertTrue(s.switchMode("random",course:c,ids:ids))
        XCTAssertNil(s.layoutPresetNotice)
        let first = try XCTUnwrap(s.node(c))
        _ = s.resolve(first,skip:true)
        XCTAssertTrue(s.prepareNext(in:c))
        XCTAssertNotNil(s.layoutPresetNotice)
        XCTAssertEqual(s.results.count,1)
        XCTAssertEqual(s.results[0].outcome,"skipped")
        XCTAssertTrue(s.taskIsPossible(try XCTUnwrap(s.node(c)),in:c))
    }
    func testFreshFreeExplorationDoesNotCreateCoreAttemptAndOnlyExplicitLinkStartsCard() async throws {
        let base=FileManager.default.temporaryDirectory.appendingPathComponent("p42-free-"+UUID().uuidString,isDirectory:true)
        defer {try? FileManager.default.removeItem(at:base)}
        let workspace=StudioWorkspace(support:{base})
        let c=try P42FormalCourse.load()
        let initial=try await workspace.listeningLoad()
        XCTAssertNil(initial)
        try await workspace.recordRoomExploration(objectID:"book",courseVersion:c.version,at:Date(),eventID:UUID())
        let afterExploration=try await workspace.listeningLoad()
        XCTAssertNil(afterExploration,"Independent exposure must not create a formal bookmark, S04a help, or completion.")
        try await workspace.beginLinkedRoomPractice(object:"cup",task:"W-cup")
        let fetched=try await workspace.listeningLoad()
        let checkpoint=try XCTUnwrap(fetched)
        var state=try JSONDecoder().decode(P42FormalState.self,from:checkpoint.payload)
        XCTAssertEqual(state.group,"card");XCTAssertEqual(state.node(c)?.id,"W-cup")
        XCTAssertTrue(state.results.isEmpty)
        XCTAssertTrue(state.switchMode("core",course:c))
        XCTAssertEqual(state.node(c)?.id,"S04a");XCTAssertTrue(state.attempt.help.isEmpty)
        XCTAssertTrue(state.attempt.permits.isEmpty);XCTAssertEqual(state.attempt.receiptCount,0)
    }
}
