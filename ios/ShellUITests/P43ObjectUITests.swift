import XCTest

/// Real room controls on an isolated installation. These cases never authorize
/// recognition, use credentials, or treat a preview as a learner utterance.
final class P43ObjectUITests:XCTestCase {
    @MainActor private func launch() -> XCUIApplication {
        continueAfterFailure=false
        let app=XCUIApplication(),session=UUID().uuidString.lowercased()
        app.launchArguments=["--p3-course-test",session]
        app.launchEnvironment["P41_UI_SUITE"]=session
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
    @MainActor func testFindThenLookupOnThanksWithoutLeaving() {
        let a=launch()
        tap(a,"p43.entry.today");tap(a,"p43.act.2");tap(a,"p43.zoom")
        tap(a,"p43.pick.book")
        XCTAssertTrue(visible(a,"p43.room.notice").label.contains("再听"))
        XCTAssertTrue(visible(a,"p43.pick.book").isSelected)
        tap(a,"p43.zoom.cup")
        visible(a,"p43.task.s07d")
        XCTAssertTrue(visible(a,"p43.found").label.contains("杯子"))
        XCTAssertTrue(element(a,"p43.primary").waitForExistence(timeout:10))
        tap(a,"p43.primary")
        XCTAssertTrue(element(a,"p43.task.s07f").waitForExistence(timeout:12))
        tap(a,"p43.zoom");tap(a,"p43.pick.desk")
        XCTAssertEqual(visible(a,"p43.line.W03").label,"Desk.")
        tap(a,"p43.preview.play")
        tap(a,"p43.zoom.cup")
        XCTAssertEqual(visible(a,"p43.line.W01").label,"Cup.")
        XCTAssertTrue(visible(a,"p43.pick.cup").isSelected)
        tap(a,"p43.pick.cup")
        visible(a,"p43.preview.cup");snap(a,"P43-ThanksWord")
        tap(a,"p43.preview.play");tap(a,"p43.sheet.close")
        visible(a,"p43.task.s07f")
        XCTAssertTrue(visible(a,"p43.mediaStatus").label.contains("麦克风关闭"))
        XCTAssertFalse(element(a,"p43.task.s08a").exists)
        XCTAssertEqual(a.alerts.count,0)
    }
    @MainActor func testFreePreviewAndPairConfirmation() {
        let a=launch()
        tap(a,"p43.entry.today");tap(a,"p43.exercises");tap(a,"p43.exercise.G07")
        tap(a,"p43.zoom");tap(a,"p43.pick.cup")
        XCTAssertFalse(visible(a,"p43.pair.confirm").isEnabled)
        tap(a,"p43.pick.book");tap(a,"p43.pick.cup")
        XCTAssertTrue(visible(a,"p43.pair.count").label.contains("1/2"))
        tap(a,"p43.pick.desk")
        XCTAssertTrue(visible(a,"p43.pair.count").label.contains("2/2"))
        snap(a,"P43-PairSelect");tap(a,"p43.pair.confirm")
        XCTAssertTrue(visible(a,"p43.chosenPair").label.contains("书、书桌"))
        tap(a,"p43.end");tap(a,"p43.toFree")
        tap(a,"p43.zoom");tap(a,"p43.pick.book")
        visible(a,"p43.preview.ask");tap(a,"p43.sheet.close")
        visible(a,"p43.free.local")
        XCTAssertFalse(element(a,"p43.free.object").exists)
        tap(a,"p43.zoom");tap(a,"p43.pick.cup")
        visible(a,"p43.preview.use");snap(a,"P43-FreePreview")
        tap(a,"p43.preview.use")
        XCTAssertTrue(visible(a,"p43.free.object").label.contains("杯子"))
        XCTAssertFalse(element(a,"p43.confirm").exists)
        XCTAssertEqual(a.alerts.count,0)
    }
}
