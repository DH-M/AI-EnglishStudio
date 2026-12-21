import XCTest

/// Operates the actual running app. Uses synthetic UI input only: never tap
/// “开始录音”, call Speech, write a recording, or require an Apple account.
final class ShellNavigationUITests: XCTestCase {
    @MainActor
    func testNavigateToRecordingAndConfirmLocalInteraction() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        func element(_ id: String) -> XCUIElement {
            app.descendants(matching: .any).matching(identifier: id).firstMatch
        }
        func tap(_ id: String) {
            let item = element(id)
            XCTAssertTrue(item.waitForExistence(timeout: 8), id)
            if !item.isHittable { app.swipeUp() }
            XCTAssertTrue(item.isHittable, id)
            item.tap()
        }
        func back() {
            let button = app.navigationBars.buttons.firstMatch
            XCTAssertTrue(button.waitForExistence(timeout: 8))
            button.tap()
        }

        let explore = app.tabBars.buttons["探索"]
        XCTAssertTrue(explore.waitForExistence(timeout: 10))
        explore.tap()
        tap("route.speechCapture")
        tap("route.audioProbe")
        XCTAssertTrue(element("audio-probe.status").waitForExistence(timeout: 8))
        XCTAssertFalse(element("p2.verifyRecording").exists, "Verification controls belong in the developer area.")
        back()
        back()
        tap("route.settings")
        tap("route.interactionProbe")
        tap("spike.confirm")
        let result = element("spike.status")
        XCTAssertTrue(result.exists)
        XCTAssertEqual(result.label, "本地交互已响应")
    }
}
