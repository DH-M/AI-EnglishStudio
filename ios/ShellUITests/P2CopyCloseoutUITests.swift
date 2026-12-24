import XCTest
import UIKit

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
        // SwiftUI Form can expose a lazy AX row before it has a usable
        // activation point after relaunch. Never request hittability on an
        // unresolved, zero-sized, or clipped row: XCTest can fail the test
        // during the query itself instead of returning false.
        func usable(_ frame: CGRect) -> Bool {
            !frame.isNull && !frame.isInfinite && !frame.isEmpty
                && frame.minX.isFinite && frame.maxX.isFinite
                && frame.minY.isFinite && frame.maxY.isFinite
        }
        func visibleFrame(_ target: XCUIElement, _ identifier: String) -> Bool {
            guard target.exists else { return false }
            let frame = target.frame
            let screen = app.frame
            guard usable(frame), usable(screen) else { return false }

            // The real enclosing Form/List/ScrollView, not the app frame,
            // defines the clipping boundary. On iOS 18 a Form/List may be
            // exposed as a collectionView or scrollView. Both can be nested.
            let collections = app.collectionViews.containing(.any, identifier: identifier).allElementsBoundByIndex
            let scrolls = app.scrollViews.containing(.any, identifier: identifier).allElementsBoundByIndex
            let tables = app.tables.containing(.any, identifier: identifier).allElementsBoundByIndex
            let containers = (collections + scrolls + tables).filter { $0.exists && usable($0.frame) && $0.frame.intersects(screen) }
            guard !containers.isEmpty else { return false }
            var viewport = screen
            for container in containers { viewport = viewport.intersection(container.frame) }
            guard usable(viewport) else { return false }

            // A scroll container can extend beneath navigation/tab chrome.
            // Derive actual bar boundaries rather than assuming fixed insets.
            var top = viewport.minY
            var bottom = viewport.maxY
            for bar in app.navigationBars.allElementsBoundByIndex where bar.exists {
                let bounds = bar.frame
                if usable(bounds), bounds.intersects(screen), bounds.width >= screen.width / 2 {
                    top = max(top, bounds.maxY)
                }
            }
            for bar in app.tabBars.allElementsBoundByIndex where bar.exists {
                let bounds = bar.frame
                if usable(bounds), bounds.intersects(screen), bounds.width >= screen.width / 2 {
                    bottom = min(bottom, bounds.minY)
                }
            }
            guard top < bottom else { return false }
            viewport = CGRect(x: viewport.minX, y: top, width: viewport.width, height: bottom - top)
            return viewport.contains(frame)
        }
        func reach(_ target: XCUIElement, _ identifier: String, preferTop: Bool = false) -> Bool {
            // Give the destination Form a chance to materialize, then use
            // ordinary scrolling. Check geometry again after each gesture.
            _ = target.waitForExistence(timeout: 2)
            for towardTop in [preferTop, !preferTop] {
                for _ in 0..<5 {
                    if visibleFrame(target, identifier) { return true }
                    if towardTop { app.swipeDown() } else { app.swipeUp() }
                }
                if visibleFrame(target, identifier) { return true }
            }
            guard target.waitForExistence(timeout: 10), visibleFrame(target, identifier) else {
                XCTFail("No stable visible frame: \(identifier)")
                return false
            }
            return true
        }
        func tap(_ identifier: String) {
            let target = app.buttons.matching(identifier: identifier).firstMatch
            guard reach(target, identifier) else { return }
            let e = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: target)
            let result = XCTWaiter.wait(for: [e], timeout: 10)
            guard result == .completed, visibleFrame(target, identifier) else {
                XCTFail("Button not enabled and fully visible: \(identifier)")
                return
            }
            guard target.isHittable else {
                XCTFail("Visible button not hittable: \(identifier)")
                return
            }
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
        guard reach(element("audio-probe.status"), "audio-probe.status", preferTop: true) else { return }
        waitLabel("audio-probe.status", "P2 副本回放完成")
        app.terminate()

        launch("removeCopy")
        tap("p2.playRecordingCopy")
        waitLabel("p2.recordingCopyStatus", "P2 副本文件缺失。未播放原录音。")
        guard reach(element("audio-probe.status"), "audio-probe.status", preferTop: true) else { return }
        XCTAssertEqual(element("audio-probe.status").label, "准备录音时，请点击「开始录音」。")
        tap("p0.playOriginal")
        waitLabel("audio-probe.status", "回放完成。")
    }
}
