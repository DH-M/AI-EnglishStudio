import XCTest

/// Real room controls on an isolated installation. These cases never authorize
/// recognition, use credentials, or treat a preview as a learner utterance.
final class P43VoiceUITests:XCTestCase {
    @MainActor private func launch(_ finals:[String], large:Bool=false) -> XCUIApplication {
        continueAfterFailure=false
        let app=XCUIApplication(),session=UUID().uuidString.lowercased()
        app.launchArguments=["--p3-course-test",session]
        app.launchEnvironment["P41_UI_SUITE"]=session
        app.launchEnvironment["P43_TEST_FINALS"]=String(decoding:try! JSONEncoder().encode(finals),as:UTF8.self)
        if large {app.launchArguments += ["-UIPreferredContentSizeCategoryName","UICTContentSizeCategoryAccessibilityXXXL"]}
        app.launch()
        return app
    }
    @MainActor private func element(_ a:XCUIApplication,_ id:String)->XCUIElement {
        a.descendants(matching:.any).matching(identifier:id).firstMatch
    }
    @MainActor @discardableResult private func visible(_ a:XCUIApplication,_ id:String,
            file:StaticString=#filePath,line:UInt=#line)->XCUIElement {
        let e=element(a,id)
        if e.waitForExistence(timeout:4) && e.isHittable {return e}
        for up in [true,false] {
            for _ in 0..<5 {
                if e.exists && e.isHittable {return e}
                let scroll=a.scrollViews.allElementsBoundByIndex.last(where:{$0.exists && $0.isHittable}) ?? a
                if up {scroll.swipeUp()} else {scroll.swipeDown()}
            }
        }
        XCTAssertTrue(e.exists && e.isHittable,id,file:file,line:line)
        return e
    }
    @MainActor private func tap(_ a:XCUIApplication,_ id:String,file:StaticString=#filePath,line:UInt=#line) {
        let e=visible(a,id,file:file,line:line)
        XCTAssertTrue(e.isEnabled && a.frame.intersects(e.frame),id,file:file,line:line)
        e.tap()
    }
    @MainActor private func snap(_ a:XCUIApplication,_ name:String) {
        let image=XCTAttachment(data:a.screenshot().pngRepresentation,uniformTypeIdentifier:"public.png")
        image.name=name;image.lifetime = .keepAlways;add(image)
    }
    @MainActor private func check(_ a:XCUIApplication,_ id:String,_ text:String) {
        let e=element(a,id)
        let predicate=NSPredicate(format:"exists == true AND label CONTAINS %@",text)
        let wait=XCTNSPredicateExpectation(predicate:predicate,object:e)
        XCTAssertEqual(XCTWaiter.wait(for:[wait],timeout:12),.completed,id+" expected "+text)
        XCTAssertTrue(e.isHittable)
    }
    @MainActor func testContinuousDeviceEventsAndLayout() {
        let a=launch(["#permission","Where is my book?","And my cup?","Where is my book?"])
        let tab=a.tabBars.buttons["探索"]
        XCTAssertTrue(tab.waitForExistence(timeout:12));tab.tap()
        tap(a,"p42f.explore.entry");tap(a,"p42h.mode.freeSpeech")
        visible(a,"p43.voice.start");snap(a,"P43-FreeVoice")
        tap(a,"p43.voice.start");check(a,"p43.voice.status","关闭")
        tap(a,"p43.voice.mic");check(a,"p43.voice.status","已允许");snap(a,"P43-Granted")
        tap(a,"p43.voice.mic");check(a,"p43.voice.status","正在听");snap(a,"P43-Listening")
        tap(a,"p43.voice.finish");check(a,"p43.voice.latest","on the chair");snap(a,"P43-Book")
        check(a,"p43.voice.status","正在听")
        tap(a,"p43.voice.finish");check(a,"p43.voice.latest","on the desk");snap(a,"P43-Cup")
        check(a,"p43.voice.status","正在听")
        tap(a,"p43.voice.layout");tap(a,"p43.layout.afternoon")
        visible(a,"p43.voice.mic");XCTAssertFalse(element(a,"p43.voice.latest").exists)
        tap(a,"p43.voice.mic");tap(a,"p43.voice.finish")
        check(a,"p43.voice.latest","under the desk");snap(a,"P43-Afternoon")
        tap(a,"p43.voice.pause");tap(a,"p43.voice.solo")
        visible(a,"p43.task.free");XCTAssertFalse(element(a,"p43.voice.finish").exists)
        snap(a,"P43-Closed")
    }
    @MainActor func testTeacherReturnsToPositionAndKeyboard() {
        let a=launch(["#partial:It is on the","书桌怎么说","~cup"])
        tap(a,"p43.entry.today");visible(a,"p43.voice.start");snap(a,"P43-GuidedVoice")
        tap(a,"p43.startPosition");tap(a,"p43.voice.open")
        check(a,"p43.voice.prompt","位置")
        tap(a,"p43.voice.mic");tap(a,"p43.voice.teacher")
        check(a,"p43.voice.status","半句")
        tap(a,"p43.voice.mic");tap(a,"p43.voice.finish")
        check(a,"p43.voice.latest","Desk.")
        XCTAssertFalse(element(a,"p43.voice.latest").label.contains("on the desk"));snap(a,"P43-OnlyDesk")
        tap(a,"p43.voice.teacher");check(a,"p43.voice.prompt","位置")
        visible(a,"p43.voice.mic");snap(a,"P43-Returned")
        tap(a,"p43.voice.mic");tap(a,"p43.voice.finish")
        check(a,"p43.voice.status","可能听错");snap(a,"P43-Review")
        let field=visible(a,"p43.voice.input");field.tap()
        XCTAssertTrue(a.keyboards.firstMatch.waitForExistence(timeout:6))
        field.typeText(" please");visible(a,"p43.voice.send");snap(a,"P43-Input")
        tap(a,"p43.voice.cancel");check(a,"p43.voice.status","暂停")
    }
    @MainActor func testLargeVoiceStopAndReturn() {
        let a=launch(["#partial:A"],large:true)
        tap(a,"p43.entry.today");tap(a,"p43.voice.start")
        tap(a,"p43.voice.mic");visible(a,"p43.voice.finish");snap(a,"P43-LargeMic")
        tap(a,"p43.voice.pause");check(a,"p43.voice.status","暂停")
        tap(a,"p43.end");visible(a,"p43.recap")
    }
}
