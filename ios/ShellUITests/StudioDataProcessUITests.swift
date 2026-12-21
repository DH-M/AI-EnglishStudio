import XCTest

final class StudioDataProcessUITests: XCTestCase {
    /// Exercise real Settings buttons, terminate the app, relaunch, and use only
    /// the read path. Unlike the P0 restart lane this checks the formal P2 schema.
    @MainActor
    func testP2FixtureSurvivesApplicationRelaunch() {
        continueAfterFailure = false
        let app = XCUIApplication()
        func element(_ id: String) -> XCUIElement {
            app.descendants(matching: .any).matching(identifier: id).firstMatch
        }
        func tap(_ id: String) {
            let item = element(id)
            XCTAssertTrue(item.waitForExistence(timeout: 10), id)
            if !item.isHittable { app.swipeUp() }
            XCTAssertTrue(item.isHittable, id)
            item.tap()
        }
        func open() {
            app.launch()
            let explore = app.tabBars.buttons["探索"]
            XCTAssertTrue(explore.waitForExistence(timeout: 10))
            explore.tap()
            tap("route.settings")
            tap("route.p2Data")
        }
        func status(_ value: String) {
            let e = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", value),
                                              object: element("p2.status"))
            XCTAssertEqual(XCTWaiter.wait(for: [e], timeout: 12), .completed)
        }
        open()
        tap("p2.write")
        status("合成样例已写入并核验")
        app.terminate()
        open()
        tap("p2.read")
        status("已读回已有样例及音频")
    }
}
