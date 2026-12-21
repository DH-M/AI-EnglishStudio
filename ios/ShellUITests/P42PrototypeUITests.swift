import XCTest
import UIKit

/// Exercises the ordinary app and AVFoundation delegate. The only simulator override
/// is a fresh local fixture filename, with one authorized test-only save failure.
final class P42PrototypeUITests: XCTestCase {
    @MainActor private func makeApp() -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        let isolation = UUID().uuidString.lowercased()
        app.launchEnvironment["P42_FIXTURE_SESSION"] = isolation
        app.launchEnvironment["P41_UI_SUITE"] = isolation
        return app
    }

    @MainActor private func element(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    @MainActor private func tap(_ app: XCUIApplication, _ id: String,
                                file: StaticString = #filePath, line: UInt = #line) {
        let e = element(app, id)
        if !e.waitForExistence(timeout: 2) || !e.isHittable {
            // A ScrollView may keep an offscreen accessibility item alive.
            // Swipe away from the illustrated room so a scroll cannot become a book drag.
            let high = app.coordinate(withNormalizedOffset: .init(dx: 0.06, dy: 0.42))
            let low = app.coordinate(withNormalizedOffset: .init(dx: 0.06, dy: 0.82))
            let above = e.exists && e.frame.midY < app.frame.midY
            for towardTop in [above, !above] {
                for _ in 0..<4 where !e.isHittable {
                    let (start, end) = towardTop ? (high, low) : (low, high)
                    start.press(forDuration: 0.1, thenDragTo: end)
                }
                if e.isHittable { break }
            }
        }
        XCTAssertTrue(e.waitForExistence(timeout: 5), id, file: file, line: line)
        XCTAssertTrue(e.isHittable, id, file: file, line: line)
        XCTAssertTrue(e.isEnabled, id, file: file, line: line)
        e.tap()
    }

    @MainActor private func value(_ app: XCUIApplication, _ id: String, _ expected: String,
                                 file: StaticString = #filePath, line: UInt = #line) {
        let e = element(app, id)
        XCTAssertTrue(e.waitForExistence(timeout: 8), id, file: file, line: line)
        let check = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", expected), object: e)
        XCTAssertEqual(XCTWaiter.wait(for: [check], timeout: 10), .completed,
                       "\(id): expected \(expected), got \(String(describing: e.value))", file: file, line: line)
    }

    @MainActor private func enter(_ app: XCUIApplication) {
        let explore = app.tabBars.buttons["探索"]
        XCTAssertTrue(explore.waitForExistence(timeout: 15))
        explore.tap()
        tap(app, "p42.entry")
    }

    @MainActor private func playAndFinish(_ app: XCUIApplication, _ id: String = "p42.listen") {
        tap(app, id)
        // This is the real player result, not a fixed-duration sleep or a fake completion.
        value(app, "p42.audioState", "finished")
    }

    @MainActor private func attach(_ image: XCUIScreenshot, name: String) {
        let a = XCTAttachment(data: image.pngRepresentation, uniformTypeIdentifier: "public.png")
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    @MainActor private func quietQuestion(_ app: XCUIApplication) {
        XCTAssertFalse(element(app, "p42.caption").exists, "The initial challenge must not render a caption.")
        // All real objects remain accessible. None may single itself out as the answer.
        for id in ["book", "cup", "desk"] {
            let item = element(app, "p42.object." + id)
            XCTAssertTrue(item.waitForExistence(timeout: 4), id)
            XCTAssertFalse(item.isSelected, id)
            XCTAssertEqual(item.value as? String, "available", "No target-only initial accessibility clue: " + id)
            XCTAssertFalse(item.label.isEmpty, id)
        }
        let leaked = app.descendants(matching: .any).matching(
            NSPredicate(format: "label CONTAINS[cd] %@ OR value CONTAINS[cd] %@", "Find the book", "Find the book"))
        XCTAssertEqual(leaked.count, 0, "A hidden target cue must not survive in the accessibility tree.")
    }

    @MainActor func testListeningAssistanceAndTapPlacementPersistAcrossRelaunch() {
        let app = makeApp()
        app.launch()
        enter(app)
        value(app, "p42.lesson", "S04a")
        quietQuestion(app)
        value(app, "p42.audioState", "idle")
        attach(app.screenshot(), name: "P42-Listen")
        tap(app, "p42.object.book") // early correct touch is not evidence of hearing
        value(app, "p42.lesson", "S04a")
        value(app, "p42.attempts", "0")

        playAndFinish(app)
        tap(app, "p42.object.cup") // a real, wrong object
        value(app, "p42.attempts", "1")
        tap(app, "p42.correct")
        value(app, "p42.attempts", "0")
        value(app, "p42.lesson", "S04a")
        playAndFinish(app, "p42.slow")
        tap(app, "p42.help")
        tap(app, "p42.hint.5")
        XCTAssertTrue(element(app, "p42.caption").waitForExistence(timeout: 5))
        tap(app, "p42.hideHint")
        XCTAssertFalse(element(app, "p42.caption").exists)
        tap(app, "p42.panel")
        tap(app, "p42.panel.reveal")
        tap(app, "p42.panel.loop")
        tap(app, "p42.closeSheet") // loop must not advance the lesson
        value(app, "p42.lesson", "S04a")
        tap(app, "p42.explore")
        tap(app, "p42.object.book")
        let word = element(app, "p42.card.word")
        XCTAssertTrue(word.waitForExistence(timeout: 6))
        XCTAssertEqual(word.label, "book")
        tap(app, "p42.card.play")
        tap(app, "p42.closeSheet")
        tap(app, "p42.explore")
        value(app, "p42.lesson", "S04a")
        value(app, "p42.attempts", "0")
        playAndFinish(app, "p42.replay")
        tap(app, "p42.object.book")
        value(app, "p42.lesson", "S05")
        value(app, "p42.object.book", "on-chair")

        // The learner can leave between nodes and come back without auto-play.
        app.terminate()
        app.launch()
        enter(app)
        value(app, "p42.lesson", "S05")
        value(app, "p42.audioState", "idle")
        playAndFinish(app)
        tap(app, "p42.object.book")
        tap(app, "p42.object.desk")
        value(app, "p42.lesson", "finished")
        value(app, "p42.object.book", "on-desk")
        value(app, "p42.result.S04a", "assisted")
        value(app, "p42.result.S05", "independentFirst")
        value(app, "p42.summary", "XP 10 · 2")

        // Relaunch after the committing tap: never award/animate S05 a second time.
        app.terminate()
        app.launch()
        enter(app)
        value(app, "p42.lesson", "finished")
        value(app, "p42.object.book", "on-desk")
        value(app, "p42.result.S04a", "assisted")
        value(app, "p42.summary", "XP 10 · 2")
    }

    // The fault is specific to a valid per-test fixture and the first S04a completion
    // write in this app process. Navigation, captions, retry and reload are real UI.
    @MainActor private func launchWithSaveFailure() -> XCUIApplication {
        let app = makeApp()
        app.launchEnvironment["P42_UI_FAIL_NEXT_S04_ADVANCE"] = "1"
        app.launch()
        return app
    }

    @MainActor private func wordsInAccessibility(_ app: XCUIApplication, _ words: String) -> XCUIElementQuery {
        app.descendants(matching: .any).matching(
            NSPredicate(format: "label CONTAINS[cd] %@ OR value CONTAINS[cd] %@", words, words))
    }

    @MainActor private func exposeHint(_ app: XCUIApplication, _ level: Int, containing words: String) {
        tap(app, "p42.help")
        tap(app, "p42.hint.\(level)")
        let caption = element(app, "p42.caption")
        XCTAssertTrue(caption.waitForExistence(timeout: 5), "The old hint must actually be presented.")
        XCTAssertTrue(caption.label.localizedCaseInsensitiveContains(words), caption.label)
        XCTAssertGreaterThan(wordsInAccessibility(app, words).count, 0,
                             "Prove this test checks rendered/accessibility-visible caption content.")
    }

    @MainActor private func assertFailedAtFindBook(_ app: XCUIApplication) {
        tap(app, "p42.object.book")
        XCTAssertTrue(element(app, "p42.retrySave").waitForExistence(timeout: 5),
                      "The injected completion write must visibly fail, not silently navigate.")
        value(app, "p42.lesson", "S04a")
        XCTAssertFalse(element(app, "p42.result.S04a").exists)
    }

    @MainActor private func assertUnrevealedPlacement(_ app: XCUIApplication) {
        value(app, "p42.lesson", "S05")
        XCTAssertFalse(element(app, "p42.caption").exists)
        for phrase in ["Put the book", "On the desk", "放到书桌上", "把书", "关键词", "示范："] {
            XCTAssertEqual(wordsInAccessibility(app, phrase).count, 0,
                           "No answer may enter the SwiftUI accessibility tree: \(phrase).")
        }
        XCTAssertFalse(element(app, "p42.object.book").isSelected)
        XCTAssertFalse(element(app, "p42.object.desk").isSelected)
        value(app, "p42.object.book", "on-chair")
        XCTAssertFalse(element(app, "p42.retrySave").exists)
    }

    @MainActor private func dragBookToEmptyRoomEdge(_ app: XCUIApplication) {
        let book = element(app, "p42.object.book"), desk = element(app, "p42.object.desk")
        XCTAssertTrue(book.isHittable)
        XCTAssertTrue(desk.exists)
        // Same screen row as the book, halfway between the desk and chair hit regions.
        // Relative to actual AX frames, so safe when the exercise scroll position changes.
        XCTAssertLessThan(desk.frame.maxX, book.frame.minX)
        let origin = book.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.5))
        let gap = (desk.frame.maxX + book.frame.minX) / 2
        let empty = origin.withOffset(.init(dx: gap - book.frame.midX, dy: 0))
        for id in ["book", "cup", "desk"] {
            XCTAssertFalse(element(app, "p42.object." + id).frame.contains(empty.screenPoint))
        }
        origin.press(forDuration: 0.40, thenDragTo: empty)
        XCTAssertTrue(wordsInAccessibility(app, "已回到原位").firstMatch.waitForExistence(timeout: 5),
                      "Assert a real cancellation, not a missed end gesture.")
    }

    @MainActor func testEnglishHintSaveRetryDoesNotExposeNextAnswer() {
        let app = launchWithSaveFailure()
        enter(app)
        exposeHint(app, 5, containing: "Find the book")
        assertFailedAtFindBook(app)
        tap(app, "p42.retrySave")
        assertUnrevealedPlacement(app)
        attach(app.screenshot(), name: "P42-R2-English-Retry")

        // A real early two-tap attempt must not receive completion from the failed old hint.
        tap(app, "p42.object.book")
        tap(app, "p42.object.desk")
        assertUnrevealedPlacement(app)
        playAndFinish(app)
        dragBookToEmptyRoomEdge(app)
        assertUnrevealedPlacement(app)
        tap(app, "p42.object.book")
        tap(app, "p42.object.desk")
        value(app, "p42.lesson", "finished")
        value(app, "p42.result.S04a", "visualOnly")
        value(app, "p42.result.S05", "independentFirst")
        value(app, "p42.summary", "XP 10 · 2")
    }

    @MainActor func testChineseHintSaveRetryPreservesGuidedBookmark() {
        let app = launchWithSaveFailure()
        // Live P4.1 path using the same isolated test identity, not the learner's records.
        tap(app, "p41.today.guided")
        tap(app, "p41.room.explore-first")
        value(app, "p41.room.step", "explore")
        tap(app, "p41.object.cup")
        value(app, "p41.room.selection", "cup")
        value(app, "p41.room.audio-state", "finished")
        tap(app, "p41.room.exit")

        enter(app)
        exposeHint(app, 6, containing: "找到书")
        assertFailedAtFindBook(app)
        tap(app, "p42.retrySave")
        assertUnrevealedPlacement(app)
        attach(app.screenshot(), name: "P42-R2-Chinese-Retry")

        app.terminate()
        app.launchEnvironment["P42_UI_FAIL_NEXT_S04_ADVANCE"] = nil
        app.launch()
        tap(app, "p41.today.guided")
        value(app, "p41.room.step", "explore")
        value(app, "p41.room.selection", "cup")
        tap(app, "p41.room.exit")
        enter(app)
        assertUnrevealedPlacement(app)
        value(app, "p42.audioState", "idle")
    }

    @MainActor func testKeywordSaveFailureReloadAndRelaunchRestoreOnlyCurrentHint() {
        let app = launchWithSaveFailure()
        enter(app)
        playAndFinish(app)
        exposeHint(app, 4, containing: "关键词")
        assertFailedAtFindBook(app)
        tap(app, "p42.restoreSaved")
        value(app, "p42.lesson", "S04a")
        XCTAssertTrue(element(app, "p42.caption").waitForExistence(timeout: 5))
        XCTAssertGreaterThan(wordsInAccessibility(app, "关键词").count, 0)
        XCTAssertFalse(element(app, "p42.retrySave").exists)

        app.terminate()
        app.launchEnvironment["P42_UI_FAIL_NEXT_S04_ADVANCE"] = nil
        app.launch()
        enter(app)
        value(app, "p42.lesson", "S04a")
        XCTAssertTrue(element(app, "p42.caption").waitForExistence(timeout: 5))
        XCTAssertGreaterThan(wordsInAccessibility(app, "关键词").count, 0)
        tap(app, "p42.object.book") // recover the actual earlier full play, not a new one
        assertUnrevealedPlacement(app)
    }

    @MainActor func testDemoSaveRetryAndRepeatNeverCarryHelpIntoAnotherQuestion() {
        let app = launchWithSaveFailure()
        enter(app)
        tap(app, "p42.help")
        tap(app, "p42.hint.7")
        // Await the real demo view's exit rather than delaying or injecting a demo receipt.
        let activeDemo = wordsInAccessibility(app, "示范：Sam").firstMatch
        let ended = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: activeDemo)
        XCTAssertEqual(XCTWaiter.wait(for: [ended], timeout: 6), .completed)
        assertFailedAtFindBook(app)
        tap(app, "p42.retrySave")
        assertUnrevealedPlacement(app)
        playAndFinish(app)
        tap(app, "p42.object.book")
        tap(app, "p42.object.desk")
        value(app, "p42.lesson", "finished")
        value(app, "p42.result.S04a", "afterDemo")
        value(app, "p42.result.S05", "independentFirst")

        tap(app, "p42.restart")
        value(app, "p42.lesson", "S04a")
        quietQuestion(app)
        XCTAssertEqual(wordsInAccessibility(app, "示范：Sam").count, 0)
        value(app, "p42.audioState", "idle")
        tap(app, "p42.object.book")
        value(app, "p42.lesson", "S04a")
        XCTAssertFalse(element(app, "p42.result.S04a").exists)
    }

    /// In the reference art only the book cover is slate blue. Sample the actual
    /// rendered pixels rather than treating a relocated invisible AX button as proof.
    @MainActor private func blueCoverFraction(_ screenshot: XCUIScreenshot, in rect: CGRect,
                                   screen: CGRect) throws -> Double {
        let cg = try XCTUnwrap(screenshot.image.cgImage)
        let sx = CGFloat(cg.width) / screen.width, sy = CGFloat(cg.height) / screen.height
        let crop = CGRect(x: (rect.minX - screen.minX) * sx, y: (rect.minY - screen.minY) * sy,
                          width: rect.width * sx, height: rect.height * sy).integral
        let image = try XCTUnwrap(cg.cropping(to: crop))
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        var pixels = [UInt8](repeating: 0, count: 48 * 48 * 4)
        try pixels.withUnsafeMutableBytes { buffer in
            let context = try XCTUnwrap(CGContext(data: buffer.baseAddress, width: 48, height: 48,
                bitsPerComponent: 8, bytesPerRow: 48 * 4, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue))
            context.draw(image, in: CGRect(x: 0, y: 0, width: 48, height: 48))
        }
        var count = 0
        for i in stride(from: 0, to: pixels.count, by: 4) {
            let (r, g, b) = (Int(pixels[i]), Int(pixels[i + 1]), Int(pixels[i + 2]))
            if g - r > 18 && b - g > 7 && r < 150 { count += 1 }
        }
        return Double(count) / Double(48 * 48)
    }

    @MainActor func testRealDragMovesSingleBookAndKeepsHotspotsAligned() throws {
        let app = makeApp()
        app.launch()
        enter(app)
        playAndFinish(app)
        tap(app, "p42.object.book")
        value(app, "p42.lesson", "S05")
        playAndFinish(app)
        let book = element(app, "p42.object.book"), desk = element(app, "p42.object.desk")
        let cup = element(app, "p42.object.cup")
        let old = book.frame, oldCup = cup.frame
        XCTAssertTrue(book.isHittable)
        XCTAssertTrue(desk.isHittable)
        XCTAssertGreaterThan(old.midX, oldCup.midX)
        let a = app.screenshot()
        attach(a, name: "P42-PlaceA")
        let before = try blueCoverFraction(a, in: old, screen: app.frame)
        XCTAssertGreaterThan(before, 0.035, "Before dragging, the blue cover must actually be visible on the chair.")

        let origin = book.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.5))
        let target = desk.coordinate(withNormalizedOffset: .init(dx: 0.68, dy: 0.47))
        origin.press(forDuration: 0.40, thenDragTo: target)
        value(app, "p42.lesson", "finished")
        value(app, "p42.object.book", "on-desk")
        XCTAssertEqual(app.descendants(matching: .any).matching(identifier: "p42.object.book").count, 1)
        let moved = book.frame, currentCup = cup.frame
        // Anchor the old chair region to the still-visible cup, not to a screen row:
        // the final chapter may lay out differently from the exercise tray.
        let sx = currentCup.width / oldCup.width, sy = currentCup.height / oldCup.height
        let chair = CGRect(x: currentCup.midX + (old.minX - oldCup.midX) * sx,
                           y: currentCup.midY + (old.minY - oldCup.midY) * sy,
                           width: old.width * sx, height: old.height * sy)
        XCTAssertFalse(moved.intersects(chair), "The chair may no longer activate the book.")
        let a1 = app.screenshot()
        attach(a1, name: "P42-PlaceA1")
        let onDesk = try blueCoverFraction(a1, in: moved, screen: app.frame)
        let ghost = try blueCoverFraction(a1, in: chair, screen: app.frame)
        XCTAssertGreaterThan(onDesk, 0.035, "New book hotspot must align with the *drawn* cover.")
        XCTAssertLessThan(ghost, before * 0.15, "A second cover must not remain on the chair.")
        value(app, "p42.result.S04a", "independentFirst")
        value(app, "p42.summary", "XP 10 · 2")
    }
}
