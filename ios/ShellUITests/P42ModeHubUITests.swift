import XCTest

/// Real navigation entry points; every run gets its own temporary profile and preferences.
final class P42ModeHubUITests:XCTestCase {
    @MainActor private func app(large:Bool = false)->XCUIApplication {
        let a=XCUIApplication(), id=UUID().uuidString.lowercased()
        a.launchArguments=["--p3-course-test",id]
        a.launchEnvironment["P41_UI_SUITE"]=id
        if large {a.launchArguments += ["-UIPreferredContentSizeCategoryName","UICTContentSizeCategoryAccessibilityXXXL"]}
        continueAfterFailure=false;a.launch();return a
    }
    @MainActor private func el(_ a:XCUIApplication,_ id:String)->XCUIElement {
        a.descendants(matching:.any).matching(identifier:id).firstMatch
    }
    @MainActor private func tap(_ a:XCUIApplication,_ id:String,file:StaticString=#filePath,line:UInt=#line) {
        let e=el(a,id)
        let onScreen = (e.exists || e.waitForExistence(timeout:2)) && e.isHittable
        if !onScreen {
            search: for upward in [true,false] {
                for _ in 0..<7 {
                    if e.exists && e.isHittable { break search }
                    if upward { a.swipeUp() } else { a.swipeDown() }
                }
            }
        }
        XCTAssertTrue(e.exists || e.waitForExistence(timeout:6),id,file:file,line:line)
        XCTAssertTrue(e.isHittable,id,file:file,line:line);e.tap()
    }
    @MainActor private func snap(_ a:XCUIApplication,_ name:String){
        let img=XCTAttachment(data:a.screenshot().pngRepresentation,uniformTypeIdentifier:"public.png")
        img.name=name;img.lifetime = .keepAlways;add(img)
    }
    @MainActor func testFreshHomeOnlyShowsOpenModesAndReadOnlyRecords(){
        let a=app();tap(a,"p42f.entry")
        XCTAssertTrue(el(a,"p42h.modes").waitForExistence(timeout:8))
        XCTAssertTrue(el(a,"p42h.mode.listening").exists);XCTAssertTrue(el(a,"p42h.mode.explore").exists)
        // Phase 15 actually implements both native modes; retain all historical
        // listening/records assertions while checking the two authorized entrances.
        XCTAssertTrue(el(a,"p42h.mode.guidedSpeech").exists)
        XCTAssertTrue(el(a,"p42h.mode.freeSpeech").exists)
        XCTAssertFalse(el(a,"p42h.resume").exists)
        snap(a,"P42H-Home-Fresh")
        tap(a,"p42h.quick.records");XCTAssertTrue(el(a,"p42h.records.empty").waitForExistence(timeout:8))
        tap(a,"p42h.home");tap(a,"p42h.mode.listening");tap(a,"p42h.menu.queue")
        tap(a,"p42h.home");tap(a,"p42h.quick.records")
        XCTAssertTrue(el(a,"p42h.records.empty").waitForExistence(timeout:8))
        XCTAssertEqual(a.alerts.count,0)
    }
    @MainActor func testExploreSystemBackAndExplicitHomeDoNotStack(){
        let a=app();a.tabBars.buttons["探索"].tap()
        tap(a,"p42h.explore.direct");XCTAssertTrue(el(a,"p42f.object.cup").waitForExistence(timeout:8))
        a.navigationBars.buttons.element(boundBy:0).tap()
        XCTAssertTrue(el(a,"p41.explore.title").waitForExistence(timeout:8))
        tap(a,"p42h.explore.direct");tap(a,"p42h.home")
        XCTAssertTrue(el(a,"p42h.modes").waitForExistence(timeout:8))
        tap(a,"p42h.mode.explore");tap(a,"p42h.home")
        a.navigationBars.buttons.element(boundBy:0).tap()
        XCTAssertTrue(el(a,"p41.explore.title").waitForExistence(timeout:8))
        XCTAssertFalse(el(a,"p42h.modes").exists)
    }
    @MainActor func testHomeAndIndependentMenuAtAccessibilitySize(){
        let a=app(large:true);tap(a,"p42f.entry")
        XCTAssertTrue(el(a,"p42h.modes").waitForExistence(timeout:8))
        snap(a,"P42H-Home-Large")
        tap(a,"p42h.mode.listening")
        XCTAssertTrue(el(a,"p42h.menu.words").waitForExistence(timeout:8))
        snap(a,"P42H-Listening-Menu")
        tap(a,"p42h.menu.preferences");tap(a,"p42h.home")
        XCTAssertTrue(el(a,"p42h.modes").waitForExistence(timeout:8))
    }
    @MainActor func testThirdCoreTaskSurvivesExploreAndColdLaunchWithoutAutoPlayback(){
        let a=app();tap(a,"p42f.entry");tap(a,"p42h.mode.listening");tap(a,"p42h.menu.core")
        for (i,obj) in ["book","cup"].enumerated() {
            let id=["S04a","S04b"][i]
            XCTAssertTrue(el(a,"p42f.step."+id).waitForExistence(timeout:14))
            let play=el(a,"p42f.play")
            if !["正在准备","正在播放","已完整播放"].contains(play.value as? String ?? "") {tap(a,"p42f.play")}
            let complete=XCTNSPredicateExpectation(predicate:NSPredicate(format:"value == %@", "已完整播放"),object:play)
            XCTAssertEqual(XCTWaiter.wait(for:[complete],timeout:12),.completed)
            tap(a,"p42f.object."+obj)
        }
        XCTAssertTrue(el(a,"p42f.step.S04c").waitForExistence(timeout:14))
        tap(a,"p42h.home");XCTAssertTrue(el(a,"p42h.resume").waitForExistence(timeout:8))
        XCTAssertTrue(el(a,"p42h.resume").label.contains("3 / 4"))
        snap(a,"P42H-Home-Resume")
        tap(a,"p42h.mode.explore");tap(a,"p42f.object.cup")
        let close=a.buttons["关闭"];XCTAssertTrue(close.waitForExistence(timeout:8));close.tap()
        tap(a,"p42h.home");a.terminate();a.launch();tap(a,"p42f.entry");tap(a,"p42h.resume")
        XCTAssertTrue(el(a,"p42f.step.S04c").waitForExistence(timeout:10))
        let status=el(a,"p42f.play").value as? String
        XCTAssertTrue(["待播放","已停止"].contains(status ?? ""),"Restored practice must remain silent.")
        XCTAssertFalse(el(a,"p42f.caption").exists)
    }
}
