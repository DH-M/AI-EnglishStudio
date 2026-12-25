import XCTest

/// Run only in a fresh synthetic simulator; never inspect a user's device or real replies.
final class AI08ColdStartUITests: XCTestCase {
    func testSettingsReachableOnCleanInstallWithoutCredentials() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        let settings = app.buttons["AI 助手"]
        XCTAssertTrue(settings.waitForExistence(timeout: 10))
        settings.tap()
        let control = app.switches["允许 AI 问答"]
        XCTAssertTrue(control.waitForExistence(timeout: 10))
        XCTAssertEqual(control.value as? String, "0")
        XCTAssertTrue(app.buttons["添加新配置"].exists)
        XCTAssertFalse(app.buttons["发送一条最小测试问题"].exists)
    }
}
