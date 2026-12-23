import XCTest

final class P42R3ReviewSheetUITests:XCTestCase {
    @MainActor private func reach(_ app:XCUIApplication,_ id:String,file:StaticString=#filePath,line:UInt=#line)->XCUIElement {
        let item=app.descendants(matching:.any).matching(identifier:id).firstMatch
        _=item.waitForExistence(timeout:2)
        for _ in 0..<6 {if item.exists && item.isHittable {break};app.swipeUp()}
        for _ in 0..<6 {if item.exists && item.isHittable {break};app.swipeDown()}
        XCTAssertTrue(item.isHittable,id,file:file,line:line)
        return item
    }
    @MainActor func testReviewSheetClosePreservesAttemptAndHomeReturnsOnceWithoutSound() {
        continueAfterFailure=false
        let app=XCUIApplication(), fixture=UUID().uuidString.lowercased()
        app.launchArguments=["--p3-course-test",fixture]
        app.launchEnvironment["P41_UI_SUITE"]=fixture; app.launch()
        for id in ["p42f.entry","p42h.mode.listening","p42h.menu.core","p42f.play"] {reach(app,id).tap()}
        let ended=XCTNSPredicateExpectation(predicate:NSPredicate(format:"value == %@","已完整播放"),object:reach(app,"p42f.play"))
        XCTAssertEqual(XCTWaiter.wait(for:[ended],timeout:12),.completed)
        reach(app,"p42f.modes").tap();reach(app,"p42f.mode.review").tap()
        XCTAssertTrue(reach(app,"p42h.review.home").isHittable)
        reach(app,"p42h.review.close").tap()
        XCTAssertTrue(reach(app,"p42f.step.S04a").exists)
        XCTAssertFalse(app.descendants(matching:.any).matching(identifier:"p42f.caption").firstMatch.exists)
        // The in-lesson tools remain expanded after closing the sheet.
        reach(app,"p42f.mode.review").tap();reach(app,"p42h.review.home").tap()
        XCTAssertTrue(reach(app,"p42h.modes").exists)
        reach(app,"p42h.resume").tap()
        XCTAssertTrue(reach(app,"p42f.step.S04a").exists)
        let play=reach(app,"p42f.play")
        XCTAssertFalse(["正在准备","正在播放"].contains(play.value as? String ?? ""))
        reach(app,"p42h.home").tap()
        let back=app.navigationBars.buttons.element(boundBy:0)
        XCTAssertTrue(back.waitForExistence(timeout:6));back.tap()
        XCTAssertTrue(reach(app,"p41.today.title").exists)
        XCTAssertFalse(app.descendants(matching:.any).matching(identifier:"p42h.modes").firstMatch.exists)
    }
}
