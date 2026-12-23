import XCTest
@testable import EnglishStudioSpike

final class P42ModeHubRecoveryTests:XCTestCase {
    func testCompletedCardOffersActualParkedParentNotCurrentSummary() throws {
        let c=try P42FormalCourse.load()
        var s=P42FormalState(version:c.version)
        XCTAssertTrue(s.switchMode("words",course:c))
        let word=try XCTUnwrap(s.node(c))
        _=s.resolve(word,skip:true)
        let prior=s
        XCTAssertTrue(s.switchMode("card",course:c,ids:[word.id],restart:true))
        let card=try XCTUnwrap(s.node(c))
        _=s.resolve(card,skip:true)
        XCTAssertNil(s.node(c))
        let a=try XCTUnwrap(P42RoomRead.recovery(s,c))
        XCTAssertEqual(a.route,.roomPractice(.words))
        XCTAssertEqual(a.title,"继续听词 · 第 2 / 6 题")
        XCTAssertNil(P42RoomRead.parkedRecovery("core",in:s,course:c),"Untouched placeholder is not learner progress.")
        XCTAssertEqual(try XCTUnwrap(P42RoomRead.parked("words",in:s,course:c)).session,prior.session)
    }
    func testExplicitHomeTruncatesOnlyToOneModePage() {
        XCTAssertEqual(StudioRoute.pathToRoomHome([.roomExploreSix]),[.roomModes])
        XCTAssertEqual(StudioRoute.pathToRoomHome([.roomModes,.listeningMenu,.roomPractice(.core)]),[.roomModes])
        XCTAssertEqual(StudioRoute.pathToRoomHome([.roomGuided,.roomModes,.listeningQueue]),[.roomGuided,.roomModes])
        XCTAssertEqual(StudioRoute.pathToRoomHome([.roomModes]),[.roomModes])
    }
}
