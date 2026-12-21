import XCTest

final class P2CopyCloseoutUITests: XCTestCase {
    /// Drives the same real recording screen and AVAudioPlayer/delegate as the
    /// user, using packaged synthetic AAC and an isolated simulator directory.
    @MainActor
    func testP2CopyPlaysAfterProcessRelaunchAndNeverFallsBack() {
        continueAfterFailure = false
        let app = XCUIApplication()
        let id = UUID().uuidString.lowercased()
        func element(_ identifier: String) -> XCUIElement {
            app.descendants(matching: .any).matching(identifier: identifier).firstMatch
        }
        func tap(_ identifier: String) {
            let target = element(identifier)
            for _ in 0..<2 where !target.isHittable { app.swipeUp() }
            for _ in 0..<3 where !target.isHittable { app.swipeDown() }
            XCTAssertTrue(target.waitForExistence(timeout: 10), identifier)
            XCTAssertTrue(target.isHittable, identifier)
            let e = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: target)
            XCTAssertEqual(XCTWaiter.wait(for: [e], timeout: 10), .completed, identifier)
            target.tap()
        }
        func launch(_ mode: String) {
            app.launchArguments = ["--p2-copy-ui", id, mode]
            app.launch()
            let explore = app.tabBars.buttons["探索"]
            XCTAssertTrue(explore.waitForExistence(timeout: 12))
            explore.tap()
            tap("route.settings")
            tap("route.recordingDiagnostics")
        }
        func waitLabel(_ identifier: String, _ contains: String) {
            let target = element(identifier)
            XCTAssertTrue(target.waitForExistence(timeout: 10), identifier)
            let e = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS %@", contains),
                                              object: target)
            XCTAssertEqual(XCTWaiter.wait(for: [e], timeout: 10), .completed, identifier)
        }

        launch("prepare")
        tap("p2.verifyRecording")
        waitLabel("p2.recordingCopyStatus", "未找到")
        tap("p2.linkRecording")
        waitLabel("p2.recordingCopyStatus", "关联操作已完成")
        app.terminate()

        launch("inspect")
        tap("p2.verifyRecording")
        waitLabel("p2.recordingCopyStatus", "P2 副本完整")
        tap("p2.playRecordingCopy")
        // Wait for delegate-confirmed playback; a start receipt alone is not enough.
        waitLabel("p2.recordingCopyStatus", "已从副本开始播放")
        for _ in 0..<3 where !element("audio-probe.status").isHittable { app.swipeDown() }
        waitLabel("audio-probe.status", "P2 副本回放完成")
        app.terminate()

        launch("removeCopy")
        tap("p2.playRecordingCopy")
        waitLabel("p2.recordingCopyStatus", "P2 副本文件缺失。未播放原录音。")
        for _ in 0..<3 where !element("audio-probe.status").isHittable { app.swipeDown() }
        XCTAssertEqual(element("audio-probe.status").label, "准备录音时，请点击「开始录音」。")
        tap("p0.playOriginal")
        waitLabel("audio-probe.status", "回放完成。")
    }
}
