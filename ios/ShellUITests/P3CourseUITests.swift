import XCTest

final class P3CourseUITests: XCTestCase {
    @MainActor private func e(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }
    @MainActor private func tap(_ app: XCUIApplication, _ id: String, file: StaticString = #filePath, line: UInt = #line) {
        let button = e(app, id)
        XCTAssertTrue(button.exists || button.waitForExistence(timeout: 12), id, file: file, line: line)
        // A successful AX hit probe ends the search, not just this iteration.
        search: for upward in [true, false] {
            let limit = upward ? 4 : 6
            for _ in 0..<limit {
                if button.isHittable { break search }
                if upward { app.swipeUp() } else { app.swipeDown() }
            }
        }
        XCTAssertTrue(button.isHittable, id, file: file, line: line)
        let wait = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: button)
        XCTAssertEqual(XCTWaiter.wait(for: [wait], timeout: 8), .completed, id, file: file, line: line)
        button.tap()
    }
    @MainActor private func label(_ app: XCUIApplication, _ id: String, _ label: String,
                                  file: StaticString = #filePath, line: UInt = #line) {
        let view = e(app, id)
        XCTAssertTrue(view.waitForExistence(timeout: 12), id, file: file, line: line)
        let wait = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", label), object: view)
        XCTAssertEqual(XCTWaiter.wait(for: [wait], timeout: 10), .completed, label, file: file, line: line)
    }
    @MainActor private func open(_ app: XCUIApplication, _ lesson: String) {
        app.launch()
        let explore = app.tabBars.buttons["探索"]
        XCTAssertTrue(explore.waitForExistence(timeout: 10))
        explore.tap()
        tap(app, "route.learning")
        tap(app, "p3.lesson." + lesson)
    }
    @MainActor private func fresh() -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--p3-course-test", UUID().uuidString.lowercased()]
        return app
    }
    @MainActor private func hear(_ app: XCUIApplication) {
        tap(app, "p3.listen")
        label(app, "p3.audioStatus", "Course audio finished.")
    }
    @MainActor private func choose(_ app: XCUIApplication, position: Int, mode: String,
                                     file: StaticString = #filePath, line: UInt = #line) {
        tap(app, "p3.activity", file: file, line: line)
        let title = "\(position). \(mode)"
        let option = app.buttons.matching(NSPredicate(format: "label == %@", title)).firstMatch
        XCTAssertTrue(option.waitForExistence(timeout: 8), title, file: file, line: line)
        XCTAssertTrue(option.isHittable, title, file: file, line: line)
        option.tap()
        label(app, "p3.activity.position", "Activity \(position) of 7", file: file, line: line)
        label(app, "p31.mode", mode, file: file, line: line)
    }
    @MainActor private func hidden(_ app: XCUIApplication, _ answer: String,
                                   file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertFalse(e(app, "p3.english").exists, file: file, line: line)
        XCTAssertFalse(app.staticTexts[answer].exists, "Target leaked to accessibility: " + answer, file: file, line: line)
    }

    /// Same production view, isolated local root. Wrong answer, Chinese support,
    /// completed AVAudioPlayer delegate, course progress and process relaunch.
    @MainActor func testStudyOfflineStarterAndResumeAfterRelaunch() {
        let app = fresh()
        open(app, "room-cup")
        label(app, "p31.mode", "Discover")
        label(app, "p3.progress", "0 of 7 studied")
        XCTAssertFalse(e(app, "p3.hint").exists)
        XCTAssertFalse(e(app, "p3.english").exists)
        tap(app, "p3.hintButton")
        XCTAssertTrue(e(app, "p3.hint").waitForExistence(timeout: 5))
        tap(app, "p3.option.pillow")
        XCTAssertFalse(e(app, "p3.complete").isEnabled)
        tap(app, "p3.option.cup")
        tap(app, "p3.complete")
        label(app, "p3.progress", "1 of 7 studied")
        app.terminate()
        open(app, "room-cup")
        label(app, "p31.mode", "Understand")
        XCTAssertFalse(e(app, "p3.hint").exists)
        hidden(app, "The cup is on the desk.")
        XCTAssertFalse(e(app, "p3.option.On the desk.").exists)
        XCTAssertFalse(e(app, "p3.complete").isEnabled)
        tap(app, "p31.reveal")
        label(app, "p3.english", "The cup is on the desk.")
        XCTAssertFalse(e(app, "p3.option.On the desk.").exists) // transcript is help, not hearing
        XCTAssertFalse(e(app, "p3.complete").isEnabled)
        hear(app)
        tap(app, "p3.option.On the desk.")
        tap(app, "p3.complete")
        label(app, "p3.progress", "2 of 7 studied")
        tap(app, "p3.next")
        label(app, "p31.mode", "Imitate")
        label(app, "p3.english", "I see a cup.")
        XCTAssertFalse(e(app, "p31.imitated").isEnabled)
        hear(app)
        tap(app, "p31.imitated")
        tap(app, "p3.complete")
        tap(app, "p3.next")
        label(app, "p31.mode", "Recognize")
        XCTAssertFalse(e(app, "p3.option.u").exists)
        hear(app)
        tap(app, "p3.option.u")
        tap(app, "p3.complete")
        tap(app, "p3.next")
        hear(app)
        tap(app, "p3.option./ʌ/")
        tap(app, "p3.complete")
        tap(app, "p3.next")
        label(app, "p31.mode", "Recall")
        hidden(app, "I see a cup on the desk.")
        tap(app, "p31.begin")
        tap(app, "p31.expressed")
        tap(app, "p3.complete")
        tap(app, "p3.next")
        hear(app)
        tap(app, "p3.option.On the desk.")
        tap(app, "p3.complete")
        label(app, "p3.progress", "7 of 7 studied")
        app.terminate()
        open(app, "room-cup")
        label(app, "p3.progress", "7 of 7 studied")
    }

    @MainActor func testHiddenRecallSupportAndRepeatPractice() {
        let app = fresh()
        open(app, "daily-wash")
        choose(app, position: 6, mode: "Apply")
        hidden(app, "I wash my cup after breakfast.")
        XCTAssertFalse(e(app, "p3.listen").exists)
        tap(app, "p31.begin")
        tap(app, "p3.hintButton")
        XCTAssertTrue(e(app, "p31.support").waitForExistence(timeout: 5))
        tap(app, "p3.hintButton") // closing the hint does not erase its use
        XCTAssertFalse(e(app, "p3.hint").exists)
        XCTAssertTrue(e(app, "p31.support").exists)
        tap(app, "p31.expressed")
        tap(app, "p3.complete")
        label(app, "p3.progress", "1 of 7 studied")
        tap(app, "p31.repeat")
        hidden(app, "I wash my cup after breakfast.")
        XCTAssertFalse(e(app, "p31.support").exists)
        tap(app, "p31.begin")
        tap(app, "p31.expressed")
        tap(app, "p3.complete")
        label(app, "p3.progress", "1 of 7 studied")
    }

    @MainActor func testReviewAndTransferDoNotExposeTheModel() {
        let app = fresh()
        open(app, "food-milk")
        choose(app, position: 4, mode: "Review")
        hidden(app, "milk")
        tap(app, "p31.skip")
        label(app, "p3.progress", "0 of 7 studied")
        tap(app, "p31.repeat")
        hidden(app, "milk")
        label(app, "p3.activity.position", "Activity 4 of 7")
        choose(app, position: 7, mode: "Transfer")
        hidden(app, "Would you like some milk?")
        XCTAssertFalse(e(app, "p3.listen").exists)
        tap(app, "p31.reveal")
        label(app, "p3.english", "Would you like some milk?")
        XCTAssertFalse(e(app, "p3.complete").isEnabled)
        tap(app, "p31.begin")
        tap(app, "p31.expressed")
        tap(app, "p3.complete")
        label(app, "p3.progress", "1 of 7 studied")
    }
}
