import XCTest

final class CombinationTests: XCTestCase {
    private func shows(_ element: XCUIElement, _ label: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == true AND label == %@", label), object: element).waitOK,
                      "Expected \(label)", file: file, line: line)
    }
    func testRenderedGatedButtonAndToggleKeepSiblingsStableAndRejectBusyTouches() {
        let app = XCUIApplication(); app.launch()
        let play = app.buttons["lab.play"], translate = app.buttons["lab.translate"], slow = app.switches["lab.slow"]
        XCTAssertTrue(play.waitForExistence(timeout: 5))
        play.tap(); shows(app.staticTexts["lab.facts"], "play:1 translate:0 slow:0")
        let p = play.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let t = translate.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let s = slow.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.5))
        app.buttons["lab.lock"].tap()
        // Real coordinate activation (not the command helper). Deterministic short-write presentation
        // remains held until the external signal, independent of simulator scheduling speed.
        XCTAssertTrue(play.isEnabled); XCTAssertTrue(translate.isEnabled); XCTAssertTrue(slow.isEnabled)
        p.tap(); t.tap(); s.tap(); shows(app.staticTexts["lab.facts"], "play:1 translate:0 slow:0")
        app.buttons["lab.long"].tap()
        XCTAssertTrue(XCTNSPredicateExpectation(predicate: NSPredicate(format:"enabled == false"), object:play).waitOK)
        app.buttons["lab.lock"].tap()
        translate.tap(); s.tap(); shows(app.staticTexts["lab.facts"], "play:1 translate:1 slow:1")
    }
    func testDisabledOfflineAndAllThreeCapturePhasesRefuseEntryThenRequireFreshTap() {
        let app = XCUIApplication(); app.launch()
        app.buttons["lab.open"].tap(); shows(app.staticTexts["lab.status"], "Not opened")
        shows(app.staticTexts["lab.count"], "requests:0 cards:0")
        app.buttons["lab.mock"].tap()
        for phase in ["prepare","record","finish"] {
            app.buttons["lab."+phase].tap(); app.buttons["lab.open"].tap()
            shows(app.staticTexts["lab.status"], "Capture owns audio"); XCTAssertFalse(app.buttons["lab.send"].exists)
        }
        app.buttons["lab.idle"].tap(); XCTAssertFalse(app.buttons["lab.send"].exists)
        app.buttons["lab.open"].tap(); shows(app.staticTexts["lab.status"], "Presented")
        app.buttons["lab.close"].tap(); shows(app.staticTexts["lab.status"], "Await user")
        shows(app.staticTexts["lab.count"], "requests:0 cards:0")
    }
    func testVisibleSyntheticTurnAndSingleExtractionOutsideCourseWriteLock() {
        let app = XCUIApplication(); app.launch()
        app.buttons["lab.mock"].tap(); app.buttons["lab.open"].tap()
        app.buttons["lab.lock"].tap(); app.buttons["lab.send"].tap()
        shows(app.staticTexts["lab.count"], "requests:1 cards:0")
        app.buttons["lab.end"].tap(); shows(app.staticTexts["lab.count"], "requests:2 cards:1")
        app.buttons["lab.mock"].tap(); shows(app.staticTexts["lab.count"], "requests:2 cards:1")
    }
}
private extension XCTNSPredicateExpectation {
    var waitOK: Bool { XCTWaiter.wait(for: [self], timeout: 5) == .completed }
}
