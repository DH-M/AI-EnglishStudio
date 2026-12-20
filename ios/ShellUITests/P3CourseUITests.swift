import XCTest

final class P3CourseUITests: XCTestCase {
    /// No network calls, voice download, microphone authorization, user recordings or
    /// replacement UI. Only the root directory is isolated on the debug simulator.
    @MainActor
    func testStudyOfflineStarterAndResumeAfterRelaunch() {
        continueAfterFailure = false
        let app = XCUIApplication()
        let id = UUID().uuidString.lowercased()
        app.launchArguments = ["--p3-course-test", id]
        func element(_ id: String) -> XCUIElement {
            app.descendants(matching: .any).matching(identifier: id).firstMatch
        }
        func tap(_ id: String) {
            let e = element(id)
            XCTAssertTrue(e.waitForExistence(timeout: 12), id)
            for _ in 0..<3 where !e.isHittable { app.swipeUp() }
            for _ in 0..<5 where !e.isHittable { app.swipeDown() }
            XCTAssertTrue(e.isHittable, id)
            let wait = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: e)
            XCTAssertEqual(XCTWaiter.wait(for: [wait], timeout: 8), .completed, id)
            e.tap()
        }
        func label(_ id: String, _ label: String) {
            let e = element(id)
            XCTAssertTrue(e.waitForExistence(timeout: 12), id)
            let wait = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", label), object: e)
            XCTAssertEqual(XCTWaiter.wait(for: [wait], timeout: 10), .completed, label)
        }
        func openRoom() {
            app.launch()
            tap("route.learning")
            tap("p3.lesson.room-cup")
        }
        openRoom()
        label("p3.progress", "0 of 7 studied")
        XCTAssertFalse(element("p3.hint").exists)
        XCTAssertFalse(element("p3.english").exists)
        tap("p3.listen")
        // An AVAudioPlayer delegate finish, not a fake tap/start receipt.
        label("p3.audioStatus", "Course audio finished.")
        tap("p3.hintButton")
        XCTAssertTrue(element("p3.hint").exists)
        tap("p3.option.pillow")
        XCTAssertFalse(element("p3.complete").isEnabled)
        tap("p3.option.cup")
        tap("p3.complete")
        label("p3.progress", "1 of 7 studied")
        app.terminate()

        openRoom()
        label("p3.progress", "1 of 7 studied")
        // Returns to the next unfinished activity; no leaked hint or transcript.
        XCTAssertTrue(element("p3.option.On the desk.").waitForExistence(timeout: 8))
        XCTAssertFalse(element("p3.hint").exists)
        XCTAssertFalse(element("p3.english").exists)
        tap("p3.option.On the desk.")
        tap("p3.complete")
        label("p3.progress", "2 of 7 studied")
        for count in 3...7 {
            tap("p3.next")
            tap("p3.complete")
            label("p3.progress", "\(count) of 7 studied")
        }
        app.terminate()
        openRoom()
        label("p3.progress", "7 of 7 studied")
    }
}
