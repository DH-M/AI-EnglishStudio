import XCTest

/// Tests the ordinary SwiftUI shell. Only the checkpoint key is isolated using a
/// per-test UUID on the simulator; routes, audio bytes, delegate and layout are real.
final class P41RoomUITests: XCTestCase {
    @MainActor private func makeApp() -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["P41_UI_SUITE"] = UUID().uuidString.lowercased()
        return app
    }

    @MainActor private func element(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    @MainActor private func tap(_ app: XCUIApplication, _ id: String,
                                file: StaticString = #filePath, line: UInt = #line) {
        let view = element(app, id)
        let onScreen = (view.exists || view.waitForExistence(timeout: 3)) && view.isHittable
        if !onScreen {
            // At accessibility sizes both the scene and its controls scroll. After an
            // S01 button low in the tray, the S03 book may be ABOVE it. A learner may
            // scroll in either direction; leave the actual hit and state assertions intact.
            // The tab's assistant strip and tab bar are outside the landing ScrollView.
            // Keep room gestures unchanged, especially the margin used to avoid a book drag.
            let landing = id == "p41.today.guided" || id == "p41.explore.free"
            let surface: XCUIElement = landing ? app.scrollViews.containing(.button, identifier: id).firstMatch : app
            if landing {
                XCTAssertTrue(surface.exists, "Missing landing scroll for " + id, file: file, line: line)
            }
            let high = surface.coordinate(withNormalizedOffset: CGVector(dx: 0.52, dy: landing ? 0.32 : 0.48))
            let low = surface.coordinate(withNormalizedOffset: CGVector(dx: 0.52, dy: landing ? 0.74 : 0.84))
            let frame = view.exists ? view.frame : .null
            let above = !frame.isNull && frame.midY < app.frame.midY
            search: for towardTop in [above, !above] {
                for _ in 0..<5 {
                    if view.exists && view.isHittable { break search }
                    let (start, end) = towardTop ? (high, low) : (low, high)
                    start.press(forDuration: 0.1, thenDragTo: end)
                }
            }
        }
        XCTAssertTrue(view.exists || view.waitForExistence(timeout: 8), id, file: file, line: line)
        XCTAssertTrue(view.isHittable, id, file: file, line: line)
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: view)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 10), .completed, id, file: file, line: line)
        view.tap()
    }

    @MainActor private func waitValue(_ app: XCUIApplication, _ id: String, _ value: String,
                                      file: StaticString = #filePath, line: UInt = #line) {
        let item = element(app, id)
        XCTAssertTrue(item.waitForExistence(timeout: 10), id, file: file, line: line)
        let expected = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", value), object: item)
        XCTAssertEqual(XCTWaiter.wait(for: [expected], timeout: 14), .completed,
                       "\(id): expected \(value), saw \(String(describing: item.value))", file: file, line: line)
    }

    @MainActor private func tab(_ app: XCUIApplication, _ label: String,
                                file: StaticString = #filePath, line: UInt = #line) {
        let item = app.tabBars.buttons[label]
        XCTAssertTrue(item.waitForExistence(timeout: 10), label, file: file, line: line)
        item.tap()
    }

    @MainActor private func capture(_ app: XCUIApplication, _ name: String) {
        let snapshot = XCTAttachment(data: app.screenshot().pngRepresentation, uniformTypeIdentifier: "public.png")
        snapshot.name = name
        snapshot.lifetime = .keepAlways
        add(snapshot)
    }

    @MainActor func testGuidedPositionSurvivesFreeExplorationAndProcessRelaunch() {
        let app = makeApp()
        app.launch()
        XCTAssertTrue(element(app, "p41.today.guided").waitForExistence(timeout: 12))
        capture(app, "P41-Today")
        tap(app, "p41.today.guided")
        waitValue(app, "p41.room.step", "welcome")
        capture(app, "P41-Guided")
        tap(app, "p41.room.continue")
        // S02 naturally reaches S03 only after playback of its bundled sequence,
        // without a timer, fake recording, selection or second button press.
        waitValue(app, "p41.room.step", "explore")
        tap(app, "p41.object.cup")
        waitValue(app, "p41.room.selection", "cup")
        waitValue(app, "p41.room.audio-state", "finished")
        tap(app, "p41.room.exit")

        tab(app, "探索")
        XCTAssertTrue(element(app, "p41.explore.free").waitForExistence(timeout: 10))
        capture(app, "P41-Explore")
        tap(app, "p41.explore.free")
        waitValue(app, "p41.room.step", "explore")
        tap(app, "p41.object.book")
        waitValue(app, "p41.room.selection", "book")
        waitValue(app, "p41.room.audio-state", "finished")
        app.terminate()

        app.launch() // same isolated checkpoint, new app process
        tap(app, "p41.today.guided")
        waitValue(app, "p41.room.step", "explore")
        waitValue(app, "p41.room.selection", "cup") // free did not replace guided cup with book
        waitValue(app, "p41.room.audio-state", "idle") // recognition / playback never restart here
        XCTAssertFalse(element(app, "p41.room.word-text").exists)
        tap(app, "p41.room.word")
        let restoredWord = element(app, "p41.room.word-text")
        XCTAssertTrue(restoredWord.waitForExistence(timeout: 5))
        XCTAssertTrue(restoredWord.label.localizedCaseInsensitiveContains("cup"))
        waitValue(app, "p41.room.audio-state", "idle") // asking for the word must not restart audio
    }

    @MainActor func testNativeRoomHotspotsPlayLocalEnglishAndRemainAccessible() {
        let app = makeApp()
        app.launch()
        tab(app, "探索")
        tap(app, "p41.explore.free")
        waitValue(app, "p41.room.step", "explore")
        let bounds = app.frame
        let scene = element(app, "p41.room.art")
        XCTAssertTrue(scene.waitForExistence(timeout: 8))
        let frame = scene.frame
        XCTAssertGreaterThan(frame.height, bounds.height * 0.45, "The room, not a word-card tray, should dominate.")
        XCTAssertGreaterThan(frame.width, bounds.width * 0.80)
        XCTAssertLessThan(frame.height, bounds.height * 0.84, "Reserve room for visible controls.")
        var centers = [String: CGPoint]()
        for object in ["cup", "book", "desk"] {
            let hotspot = element(app, "p41.object." + object)
            XCTAssertTrue(hotspot.waitForExistence(timeout: 8), object)
            XCTAssertTrue(hotspot.isHittable, object)
            let center = CGPoint(x: hotspot.frame.midX, y: hotspot.frame.midY)
            centers[object] = center
            XCTAssertTrue(frame.insetBy(dx: -1, dy: -1).contains(center), object)
            XCTAssertFalse(hotspot.label.isEmpty, object)
        }
        // Layout A: yellow cup at left on desk; book visibly to the right, on chair.
        if let cup = centers["cup"], let book = centers["book"] {
            XCTAssertLessThan(cup.x, book.x)
            XCTAssertLessThan(cup.y, book.y)
        }
        XCTAssertFalse(element(app, "p41.room.word-text").exists)
        for object in ["cup", "book", "desk"] {
            tap(app, "p41.object." + object)
            waitValue(app, "p41.room.selection", object)
            waitValue(app, "p41.room.audio-state", "finished")
        }
        tap(app, "p41.object.book")
        tap(app, "p41.object.cup")
        waitValue(app, "p41.room.selection", "cup")
        waitValue(app, "p41.room.audio-state", "finished")
        tap(app, "p41.room.word")
        let word = element(app, "p41.room.word-text")
        XCTAssertTrue(word.waitForExistence(timeout: 5))
        XCTAssertTrue(word.label.localizedCaseInsensitiveContains("cup"))
        tap(app, "p41.room.word")
        XCTAssertFalse(word.exists)
        capture(app, "P41-Room")
    }

    @MainActor func testLargerTextKeepsPrimaryActionsReachable() {
        let app = makeApp()
        app.launch()
        let standard = element(app, "p41.today.title")
        XCTAssertTrue(standard.waitForExistence(timeout: 10))
        let regularHeight = standard.frame.height
        XCTAssertGreaterThan(regularHeight, 0)
        app.terminate()
        app.launchArguments = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launch()
        let enlarged = element(app, "p41.today.title")
        XCTAssertTrue(enlarged.waitForExistence(timeout: 10))
        XCTAssertGreaterThan(enlarged.frame.height, regularHeight * 1.1, "Prove the larger category was actually applied.")
        let assistant = element(app, "courseAI.open")
        XCTAssertTrue(assistant.waitForExistence(timeout: 5) && assistant.isHittable)
        tap(app, "p41.today.guided")
        waitValue(app, "p41.room.step", "welcome")
        capture(app, "P41-Large")
        tap(app, "p41.room.explore-first")
        waitValue(app, "p41.room.step", "explore")
        tap(app, "p41.object.book")
        waitValue(app, "p41.room.selection", "book")
        tap(app, "p41.room.exit")
        XCTAssertTrue(element(app, "p41.today.guided").waitForExistence(timeout: 8))
    }
}
