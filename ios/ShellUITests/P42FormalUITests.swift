import XCTest
import UIKit

/// Production learner flow with an isolated StudioWorkspace; never use a learner DB.
final class P42FormalUITests: XCTestCase {
    @MainActor private func fixture(fault: Bool = false) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication(), id = UUID().uuidString.lowercased()
        app.launchArguments = ["--p3-course-test", id]
        app.launchEnvironment["P41_UI_SUITE"] = id
        if fault { app.launchEnvironment["P42F_FAULT_ONCE"] = "S04a" }
        return app
    }

    @MainActor private func e(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    @MainActor private func awaitView(_ app: XCUIApplication, _ id: String,
                                      file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(e(app, id).waitForExistence(timeout: 10), id, file: file, line: line)
    }

    @MainActor private func reachable(_ app: XCUIApplication, _ id: String,
                                      file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let matches=app.descendants(matching:.any).matching(identifier:id)
        let item = matches.allElementsBoundByIndex.first(where:{$0.isHittable}) ?? e(app,id)
        // A real hit on the chosen element already supplies both reachability facts.
        // Query again only after a scroll or if that initial check did not succeed.
        var exists = item.waitForExistence(timeout: 1)
        var hittable = exists && item.isHittable
        if !hittable {
            // Scroll on the margin. Swiping through the illustration may be a valid placement gesture.
            let top = app.coordinate(withNormalizedOffset: .init(dx: 0.035, dy: 0.34))
            let low = app.coordinate(withNormalizedOffset: .init(dx: 0.035, dy: 0.78))
            let above = item.exists && item.frame.midY < app.frame.midY
            search: for towardTop in [above, !above] {
                for _ in 0..<8 {
                    if item.isHittable { break search }
                    let (from, to) = towardTop ? (top, low) : (low, top)
                    from.press(forDuration: 0.12, thenDragTo: to)
                }
            }
            exists = item.waitForExistence(timeout: 7)
            hittable = item.isHittable
        }
        XCTAssertTrue(exists, id, file: file, line: line)
        XCTAssertTrue(hittable, id, file: file, line: line)
        return item
    }

    // Hearing the prompt can scroll the room partially above the viewport.
    // For a real drag (and pixel comparison) all three original scene frames
    // must be visible at once; reaching the book alone is not sufficient.
    @MainActor private func visibleDragRoom(_ app: XCUIApplication,
                                            file: StaticString = #filePath, line: UInt = #line)
        -> (book: XCUIElement, desk: XCUIElement, cup: XCUIElement) {
        let book = e(app,"p42f.object.book"), desk = e(app,"p42f.object.desk"), cup = e(app,"p42f.object.cup")
        for item in [book,desk,cup] {
            XCTAssertTrue(item.waitForExistence(timeout:7),file:file,line:line)
        }
        func viewport() -> CGRect {
            var v = app.frame
            let scroll = app.scrollViews.firstMatch
            if scroll.exists { v = v.intersection(scroll.frame) }
            let nav = app.navigationBars.firstMatch, tabs = app.tabBars.firstMatch
            let top = nav.exists && v.intersects(nav.frame) ? max(v.minY,nav.frame.maxY) : v.minY
            let bottom = tabs.exists && v.intersects(tabs.frame) ? min(v.maxY,tabs.frame.minY) : v.maxY
            return CGRect(x:v.minX,y:top,width:v.width,height:max(0,bottom-top)).insetBy(dx:1,dy:2)
        }
        for iteration in 0...10 {
            let v = viewport(), frames = [book.frame,desk.frame,cup.frame]
            let union = frames.reduce(CGRect.null) { $0.union($1) }
            let valid = frames.allSatisfy { !$0.isNull && !$0.isEmpty && !$0.isInfinite }
            if valid && !v.isNull && v.contains(union) && book.isHittable && desk.isHittable { return (book,desk,cup) }
            guard iteration < 10, !v.isNull, !v.isEmpty, !union.isInfinite,
                  v.height > 200, union.height < v.height, app.frame.height > 0 else { break }
            // Move the joint scene toward the center by measured overflow;
            // small real margin drags avoid overshooting a narrow visible band.
            let shift:CGFloat
            if union.minY < v.minY { shift = min(v.height*0.22, v.minY-union.minY+12) }
            else if union.maxY > v.maxY { shift = -min(v.height*0.22, union.maxY-v.maxY+12) }
            else {
                let centerDelta = v.midY-union.midY
                shift = abs(centerDelta) > 12
                    ? max(-v.height*0.12,min(v.height*0.12,centerDelta))
                    : (iteration.isMultiple(of:2) ? 18 : -18)
            }
            let a=app.coordinate(withNormalizedOffset:.init(dx:0.035,dy:0.50))
            let b=app.coordinate(withNormalizedOffset:.init(dx:0.035,dy:0.50+shift/app.frame.height))
            a.press(forDuration:0.12,thenDragTo:b)
        }
        XCTFail("Book and desk must be simultaneously hittable within complete visible scene frames",file:file,line:line)
        return (book,desk,cup)
    }

    // The full-height word card is a distinct vertical scroll surface.
    // Resolve and scroll inside it, not in the obscured parent practice view.
    @MainActor private func tapCard(_ app: XCUIApplication, _ id: String,
                                    file: StaticString = #filePath, line: UInt = #line) {
        let scroll = app.scrollViews.matching(identifier:"p42f.cards.scroll").firstMatch
        XCTAssertTrue(scroll.waitForExistence(timeout:10), "Card sheet missing",file:file,line:line)
        let target = scroll.buttons.matching(identifier:id).firstMatch
        for towardTop in [false,true] {
            for iteration in 0...7 {
                guard scroll.exists else { XCTFail("Card sheet dismissed during scroll",file:file,line:line); return }
                let visible = scroll.frame.intersection(app.frame)
                if target.exists {
                    let f = target.frame
                    if !f.isEmpty && !f.isNull && !f.isInfinite &&
                        visible.contains(f) && target.isHittable {
                        let enabled = XCTNSPredicateExpectation(predicate:NSPredicate(format:"enabled == true"),object:target)
                        XCTAssertEqual(XCTWaiter.wait(for:[enabled],timeout:8),.completed,id,file:file,line:line)
                        guard scroll.exists, scroll.frame.intersection(app.frame).contains(target.frame) else {
                            XCTFail("Card action moved outside its sheet: "+id,file:file,line:line); return
                        }
                        XCTAssertTrue(target.isHittable,id,file:file,line:line)
                        target.tap()
                        return
                    }
                }
                guard iteration < 7 else { break }
                let from = scroll.coordinate(withNormalizedOffset:.init(dx:0.10,dy:0.75))
                let to = scroll.coordinate(withNormalizedOffset:.init(dx:0.10,dy:0.35))
                let f = target.exists ? target.frame : .null
                let upToTarget = !f.isNull && !f.isEmpty ? f.minY < visible.minY : towardTop
                if upToTarget { to.press(forDuration:0.12,thenDragTo:from) }
                else { from.press(forDuration:0.12,thenDragTo:to) }
            }
        }
        XCTFail("Card action must be visibly reachable within its sheet: "+id,file:file,line:line)
    }

    @MainActor private func tap(_ app: XCUIApplication, _ id: String,
                                file: StaticString = #filePath, line: UInt = #line) {
        let item = reachable(app, id, file: file, line: line)
        let enabled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: item)
        XCTAssertEqual(XCTWaiter.wait(for: [enabled], timeout: 6), .completed, id, file: file, line: line)
        item.tap()
    }

    @MainActor private func open(_ app: XCUIApplication, summary:Bool=false) {
        app.launch()
        let explore = app.tabBars.buttons["探索"]
        XCTAssertTrue(explore.waitForExistence(timeout: 15))
        explore.tap()
        tap(app, "p42f.explore.entry")
        if summary {
            tap(app,"p42h.quick.records"); tap(app,"p42h.records.summary")
        } else if e(app,"p42h.resume").waitForExistence(timeout:2) {
            tap(app,"p42h.resume")
        } else {
            tap(app,"p42h.mode.listening"); tap(app,"p42h.menu.core")
        }
    }

    @MainActor private func state(_ app: XCUIApplication, _ step: String,
                                  file: StaticString = #filePath, line: UInt = #line) {
        awaitView(app, "p42f.step." + step, file: file, line: line)
    }

    @MainActor private func hear(_ app: XCUIApplication, slow: Bool = false) {
        let play = app.buttons.matching(identifier: "p42f.play").firstMatch
        if slow { tap(app,"p42f.slow") }
        else if !["正在准备","正在播放","已完整播放"].contains(play.value as? String ?? "") { tap(app,"p42f.play") }
        // Match ID and exact completion value in the same accessibility snapshot. An
        // existing button, an elapsed timer, or a feedback/preview clip is not a receipt.
        let confirmed = app.buttons.matching(NSPredicate(format: "identifier == %@ AND value == %@",
                                                         "p42f.play", "已完整播放")).firstMatch
        XCTAssertTrue(confirmed.waitForExistence(timeout: 12), "No confirmed production prompt playback")
    }

    @MainActor private func noAnswer(_ app: XCUIApplication, _ phrases: [String],
                                     file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertFalse(e(app, "p42f.caption").exists, file: file, line: line)
        noSpokenWords(app, phrases, file: file, line: line)
        for id in ["book", "cup", "desk"] {
            let obj = e(app, "p42f.object." + id)
            XCTAssertTrue(obj.waitForExistence(timeout: 4), id, file: file, line: line)
            XCTAssertFalse(obj.label.isEmpty, id, file: file, line: line)
            XCTAssertFalse(obj.isSelected, "No target-only highlight: \(id)", file: file, line: line)
        }
    }
    @MainActor private func noSpokenWords(_ app: XCUIApplication, _ phrases: [String],
                                          file: StaticString = #filePath, line: UInt = #line) {
        for phrase in phrases {
            let exposed = app.descendants(matching: .any).matching(
                NSPredicate(format: "label CONTAINS[cd] %@ OR value CONTAINS[cd] %@", phrase, phrase))
            XCTAssertEqual(exposed.count, 0, "Spoken/visible answer before reveal: \(phrase)", file: file, line: line)
        }
    }

    @MainActor private func skip(_ app: XCUIApplication) {
        tap(app, "p42f.skip")
        let prompt = app.alerts.firstMatch
        XCTAssertTrue(prompt.waitForExistence(timeout: 6))
        let confirm = prompt.buttons["跳过"]
        XCTAssertTrue(confirm.exists); confirm.tap()
    }

    @MainActor private func snap(_ app: XCUIApplication, _ name: String) {
        snap(app.screenshot(), name)
    }

    @MainActor private func snap(_ shot: XCUIScreenshot, _ name: String) {
        let a = XCTAttachment(data: shot.pngRepresentation, uniformTypeIdentifier: "public.png")
        a.name = name; a.lifetime = .keepAlways; add(a)
    }

    @MainActor private func reveal(_ app: XCUIApplication, _ language: String, _ substring: String) {
        tap(app, "p42f.help")
        tap(app, "p42f.help." + language)
        let caption = e(app, "p42f.caption")
        XCTAssertTrue(caption.waitForExistence(timeout: 8))
        XCTAssertTrue(caption.label.localizedCaseInsensitiveContains(substring), "Actual visible/AX text: \(caption.label)")
    }

    @MainActor func testEnglishHintFailedWriteRetryDoesNotLeakCup() {
        let app = fixture(fault: true)
        open(app); state(app, "S04a")
        noAnswer(app, ["Find the book", "找到那本书", "找到书", "S04a"])
        snap(app, "P42-FormalListen")
        hear(app)
        tap(app, "p42f.help")
        awaitView(app, "p42f.help.english"); snap(app, "P42-FormalHelp")
        tap(app, "p42f.help.english"); awaitView(app, "p42f.caption")
        XCTAssertTrue(e(app, "p42f.caption").label.localizedCaseInsensitiveContains("Find the book"))
        tap(app, "p42f.object.book")
        awaitView(app, "p42f.retrySave")
        XCTAssertFalse(e(app, "p42f.step.S04b").exists)
        tap(app, "p42f.retrySave")
        awaitView(app,"p42f.feedback")
        XCTAssertFalse(e(app,"p42f.step.S04b").exists)
        tap(app,"p42f.feedbackPlay")
        state(app, "S04b")
        noAnswer(app, ["Find the cup", "找到那个杯子", "找到杯子", "Find the book", "S04b"])
        hear(app) // Only a real S04b completion can reach this step after automatic first play.
        app.terminate()
        app.launchEnvironment.removeValue(forKey: "P42F_FAULT_ONCE")
        open(app); state(app, "S04b")
        noAnswer(app, ["Find the cup", "找到那个杯子", "找到杯子", "Find the book"])
    }

    @MainActor func testChineseHintFailedWriteReloadKeepsOnlyCommittedScope() {
        let app = fixture(fault: true)
        open(app); state(app, "S04a")
        hear(app); reveal(app, "chinese", "书")
        tap(app, "p42f.object.book")
        awaitView(app, "p42f.retrySave"); XCTAssertFalse(e(app, "p42f.step.S04b").exists)
        tap(app, "p42f.reload"); state(app, "S04a")
        XCTAssertFalse(e(app, "p42f.retrySave").exists)
        app.terminate()
        app.launchEnvironment.removeValue(forKey: "P42F_FAULT_ONCE")
        open(app); state(app, "S04a")
        tap(app, "p42f.object.book") // Prior completed hearing remains; no synthetic replay on cold start.
        state(app, "S04b"); noAnswer(app, ["Find the cup", "找到那个杯子", "找到杯子", "找到书"])
        for step in ["S04b", "S04c", "S05"] { state(app, step); skip(app) }
        awaitView(app, "p42f.summary")
        let result = e(app, "p42f.result.S04a")
        XCTAssertTrue(result.waitForExistence(timeout: 6))
        XCTAssertTrue(result.label.contains("中文"), "Persisted help must not turn into independent completion: \(result.label)")
    }

    @MainActor func testEarlyTapAndStalePlaybackCannotAdvanceNextTask() {
        let app = fixture()
        open(app); state(app, "S04a")
        tap(app, "p42f.object.book"); state(app, "S04a")
        tap(app, "p42f.play")
        skip(app)
        state(app, "S04b"); noAnswer(app, ["Find the cup", "找到那个杯子", "找到杯子"])
        tap(app, "p42f.object.cup"); state(app, "S04b")
        // The old short prompt has now had time to finish. Only the new prompt can qualify.
        XCTAssertNotEqual(e(app, "p42f.play").value as? String, "已完整播放")
        hear(app, slow: true)
        tap(app, "p42f.object.cup"); state(app, "S04c")
        noAnswer(app, ["Show me the desk", "指给我看那张书桌", "指给我看书桌"])
    }

    @MainActor private func firstThree(_ app: XCUIApplication, assisted: Bool) {
        for (id, object) in [("S04a", "book"), ("S04b", "cup"), ("S04c", "desk")] {
            state(app, id); hear(app)
            if assisted && id == "S04a" { reveal(app, "english", "Find the book") }
            tap(app, "p42f.object." + object)
        }
        state(app, "S05")
    }

    @MainActor private func xp(_ app: XCUIApplication, _ id: String, _ points: Int,
                               file: StaticString = #filePath, line: UInt = #line) {
        let item = e(app, "p42f.xp." + id)
        XCTAssertTrue(item.waitForExistence(timeout: 6), id, file: file, line: line)
        // Match an entire number: e.g. 0 must not pass when the displayed value is 20.
        let all = ([item.label] + [item.value as? String].compactMap { $0 }).joined(separator: " ")
        let digits = all.split(whereSeparator: { !$0.isNumber }).map(String.init)
        XCTAssertTrue(digits.contains(String(points)), "\(id) expected \(points); reported \(all)", file: file, line: line)
    }

    @MainActor func testAssistedCoreTapPlacementRelaunchAndSameDayRepractice() {
        let app = fixture()
        open(app); firstThree(app, assisted: true)
        snap(app, "P42-FormalPlace")
        hear(app); tap(app, "p42f.object.book"); tap(app, "p42f.object.desk")
        awaitView(app, "p42f.summary"); snap(app, "P42-FormalSummary"); snap(app,"P42H-SummaryHome")
        app.terminate(); open(app,summary:true); awaitView(app, "p42f.summary")
        awaitView(app, "p42f.growth")
        xp(app, "round", 20); xp(app, "day", 20); xp(app, "total", 20)
        tap(app, "p42f.repractice")
        state(app, "S04a"); noAnswer(app, ["Find the book", "找到书"])
        firstThree(app, assisted: false)
        hear(app); tap(app, "p42f.object.book"); tap(app, "p42f.object.desk")
        awaitView(app, "p42f.summary")
        awaitView(app, "p42f.growth")
        xp(app, "round", 0); xp(app, "day", 20); xp(app, "total", 20)
    }

    @MainActor func testSixWordEntryLinkedCardReturnAndRandomRemainSeparateFromCore() {
        let app = fixture()
        app.launch(); app.tabBars.buttons["探索"].tap()
        tap(app,"p42h.explore.direct"); tap(app,"p42f.object.book")
        awaitView(app,"p42f.explore.practice.W-book")
        let book = reachable(app, "p42f.word.word-book.play")
        XCTAssertEqual(book.label, "播放 book")
        book.tap()
        XCTAssertTrue(app.staticTexts["随包示范 · Kristin"].waitForExistence(timeout: 8))
        app.terminate(); open(app); state(app,"S04a")
        noAnswer(app,["Find the book","找到那本书"])
        tap(app,"p42h.home"); tap(app,"p42h.quick.words")
        let words = ["book","cup","desk","chair","window","picture"]
        @MainActor func currentWord(excluding seen:Set<String>) -> String? {
            let available = words.filter { !seen.contains($0) }
            let ids = available.map { "p42f.step.W-"+$0 }
            let step = app.descendants(matching:.any).matching(NSPredicate(format:"identifier IN %@",ids)).firstMatch
            guard step.waitForExistence(timeout:12) else { return nil }
            return available.first { "p42f.step.W-"+$0 == step.identifier }
        }
        guard let parent = currentWord(excluding:[]) else { return XCTFail("No actual word mode") }
        tap(app,"p42f.cards")
        tapCard(app,"p42f.card."+parent)
        let selectedCard = app.buttons.matching(identifier:"p42f.card."+parent).firstMatch
        let disclosed = XCTNSPredicateExpectation(predicate:NSPredicate(format:"selected == true"),object:selectedCard)
        XCTAssertEqual(XCTWaiter.wait(for:[disclosed],timeout:10),.completed,"Card must actually open")
        tapCard(app,"p42f.card.practice.W-"+parent)
        state(app,"W-"+parent)
        tap(app,"p42f.card.return")
        state(app,"W-"+parent)
        var seen = Set<String>()
        for _ in 0..<6 {
            guard let word = currentWord(excluding:seen) else { return XCTFail("Word missing or repeated: \(seen)") }
            XCTAssertFalse(e(app,"p42f.caption").exists)
            hear(app)
            tap(app,"p42f.object."+word)
            seen.insert(word)
        }
        awaitView(app,"p42f.summary"); XCTAssertEqual(seen,Set(words))
        let hidden = (reachable(app,"p42f.growthToggle").value as? String) != "1"
        if hidden { tap(app,"p42f.growthToggle") }; xp(app,"day",0)
        if hidden { tap(app,"p42f.growthToggle") }
        tap(app,"p42h.home");tap(app,"p42h.mode.listening");tap(app,"p42h.menu.random")
        guard let saved = currentWord(excluding:[]) else { return XCTFail("No eligible practiced-word challenge") }
        app.terminate();open(app);state(app,"W-"+saved)
        XCTAssertNotEqual(e(app,"p42f.play").value as? String,"正在播放")
        XCTAssertNotEqual(e(app,"p42f.play").value as? String,"已完整播放")
    }

    /// Scrolling to just the switch (or just its translated text) isn't proof
    /// that the screenshot shows the learning row. Fit the whole real row inside
    /// its scroll surface, clear of both bars, and require both distinct targets.
    @MainActor private func showTranslationRow(_ app: XCUIApplication, _ play: XCUIElement,
                                               _ toggle: XCUIElement, _ chinese: XCUIElement,
                                               file: StaticString = #filePath, line: UInt = #line) {
        let scroll = app.scrollViews.matching(identifier: "p42f.practice.scroll").firstMatch
        XCTAssertTrue(scroll.waitForExistence(timeout: 6), file: file, line: line)
        for item in [play, toggle, chinese] {
            XCTAssertTrue(item.waitForExistence(timeout: 6), file: file, line: line)
        }
        for i in 0...10 {
            let screen = app.frame, surface = scroll.frame.intersection(screen)
            let nav = app.navigationBars.firstMatch, tabs = app.tabBars.firstMatch
            let top = nav.exists && surface.intersects(nav.frame) ? max(surface.minY, nav.frame.maxY) : surface.minY
            let bottom = tabs.exists && surface.intersects(tabs.frame) ? min(surface.maxY, tabs.frame.minY) : surface.maxY
            let viewport = CGRect(x: surface.minX, y: top, width: surface.width,
                                  height: max(0, bottom - top))
            let frames = [play.frame, toggle.frame, chinese.frame]
            guard !viewport.isNull, viewport.height > 120,
                  frames.allSatisfy({ !$0.isNull && !$0.isEmpty && !$0.isInfinite }) else { break }
            let whole = frames.reduce(CGRect.null) { $0.union($1) }
            if viewport.contains(whole), play.isHittable, toggle.isHittable { return }
            guard i < 10, whole.height <= viewport.height else { break }
            let limit = viewport.height * 0.50
            let delta = max(-limit, min(limit, viewport.midY - whole.midY))
            guard abs(delta) > 2 else { break }
            let start = app.coordinate(withNormalizedOffset: .zero).withOffset(
                .init(dx: viewport.minX + 8 - screen.minX, dy: viewport.midY - delta/2 - screen.minY))
            start.press(forDuration: 0.12, thenDragTo: start.withOffset(.init(dx: 0, dy: delta)))
        }
        XCTFail("Entire translated row and its two controls must be visible together", file: file, line: line)
    }

    /// AX intentionally exposes English and the speaker as ONE button. Read
    /// real rendered glyphs instead of creating a test-only VoiceOver element.
    @MainActor private func leftmostInk(_ shot: XCUIScreenshot, in rect: CGRect, screen: CGRect) throws -> CGFloat {
        let cg = try XCTUnwrap(shot.image.cgImage)
        let sx = CGFloat(cg.width) / screen.width, sy = CGFloat(cg.height) / screen.height
        let pixels = CGRect(x: (rect.minX - screen.minX)*sx, y: (rect.minY - screen.minY)*sy,
                            width: rect.width*sx, height: rect.height*sy).integral
        let crop = try XCTUnwrap(cg.cropping(to: pixels))
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let w = crop.width, h = crop.height
        var bytes = [UInt8](repeating: 0, count: w*h*4)
        try bytes.withUnsafeMutableBytes { buffer in
            let ctx = try XCTUnwrap(CGContext(data: buffer.baseAddress, width: w, height: h, bitsPerComponent: 8,
                bytesPerRow: 4*w, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue))
            ctx.draw(crop, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
        let x = try XCTUnwrap((0..<w).first { col in
            (0..<h).contains { row in
                let i = (row*w + col)*4
                return bytes[i] < 150 && bytes[i+1] < 150 && bytes[i+2] < 150 && bytes[i+3] > 220
            }
        }, "No visible ink in the measured text")
        return screen.minX + (pixels.minX + CGFloat(x)) / sx
    }

    @MainActor func testDirectDeskCardKeepsPlaybackAndInlineTranslationsIndependent() {
        let app = fixture()
        app.launch()
        app.tabBars.buttons["探索"].tap()
        tap(app, "p42h.explore.direct")
        tap(app, "p42f.object.desk")
        let word = "p42f.word.word-desk", phrase = "p42f.word.a-desk"
        let play = reachable(app, word + ".play")
        let toggle = e(app, word + ".toggle")
        XCTAssertEqual(play.label, "播放 desk")
        XCTAssertEqual(toggle.label, "译，desk")
        XCTAssertFalse(e(app, word + ".chinese").exists)
        XCTAssertFalse(e(app, phrase + ".chinese").exists)
        for button in [play, toggle] {
            XCTAssertGreaterThanOrEqual(button.frame.width, 44)
            XCTAssertGreaterThanOrEqual(button.frame.height, 44)
        }
        let toggleLabel = toggle.label
        tap(app, word + ".toggle")
        let translation = e(app, word + ".chinese")
        XCTAssertEqual(translation.label, "书桌")
        XCTAssertEqual(toggle.label, toggleLabel)
        XCTAssertTrue(toggle.isSelected)
        XCTAssertFalse(e(app, phrase + ".chinese").exists)
        XCTAssertFalse(app.staticTexts["随包示范 · Kristin"].exists)
        XCTAssertFalse(app.staticTexts["随包示范 · Sam"].exists)
        XCTAssertGreaterThanOrEqual(toggle.frame.minX, play.frame.maxX - 1)
        XCTAssertGreaterThanOrEqual(translation.frame.minX, toggle.frame.maxX - 1)
        XCTAssertLessThan(abs(translation.frame.midY - play.frame.midY), play.frame.height / 2)
        tap(app, phrase + ".toggle")
        XCTAssertEqual(e(app, phrase + ".chinese").label, "一张书桌")
        XCTAssertTrue(translation.exists)
        snap(app, "P42H-DeskCard-Translations")
        tap(app, word + ".toggle")
        XCTAssertFalse(translation.exists)
        XCTAssertTrue(e(app, phrase + ".chinese").exists)
        tap(app, word + ".play")
        XCTAssertTrue(app.staticTexts["随包示范 · Kristin"].waitForExistence(timeout: 8))
        XCTAssertFalse(translation.exists)
        let sam = reachable(app, phrase + ".play")
        XCTAssertEqual(sam.label, "播放 A desk.")
        sam.tap()
        XCTAssertTrue(app.staticTexts["随包示范 · Sam"].waitForExistence(timeout: 8))
        XCTAssertTrue(e(app, phrase + ".chinese").exists)
        app.buttons["关闭"].tap()
        tap(app, "p42f.object.desk")
        XCTAssertFalse(e(app, phrase + ".chinese").exists)
    }

    @MainActor func testEmbeddedFreeExploreLargeTypeWrapsAndReturnsToSameQuestion() throws {
        let app = fixture()
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        open(app)
        state(app, "S04a")
        tap(app, "p42f.free")
        tap(app, "p42f.object.chair")
        let word = "p42f.word.word-chair", sentence = "p42f.word.sit-chair"
        XCTAssertEqual(reachable(app, word + ".play").label, "播放 chair")
        XCTAssertFalse(e(app, word + ".chinese").exists)
        XCTAssertFalse(e(app, sentence + ".chinese").exists)
        tap(app, sentence + ".toggle")
        let translation = e(app, sentence + ".chinese")
        let playback = e(app, sentence + ".play"), toggle = e(app, sentence + ".toggle")
        showTranslationRow(app, playback, toggle, translation)
        XCTAssertEqual(playback.label, "播放 I sit on the chair.")
        XCTAssertTrue(toggle.isSelected)
        XCTAssertFalse(e(app, word + ".chinese").exists)
        XCTAssertGreaterThanOrEqual(translation.frame.minY, max(playback.frame.maxY, toggle.frame.maxY) - 1)
        XCTAssertGreaterThan(translation.frame.minX, playback.frame.minX)
        XCTAssertLessThanOrEqual(translation.frame.maxX, app.frame.maxX)
        // The last line of the wrapped English sentence has no leading SF
        // Symbol. Compare its visible ink with the first Chinese body glyph;
        // allow side bearings rather than comparing whole AX button bounds.
        let textFont = UIFont.preferredFont(forTextStyle: .body, compatibleWith:
            UITraitCollection(preferredContentSizeCategory: .accessibilityExtraExtraExtraLarge))
        let pf = playback.frame
        XCTAssertGreaterThan(pf.height, 1.5 * textFont.lineHeight, "Require a genuinely wrapped English sentence")
        let lastBand = CGRect(x: pf.minX, y: pf.maxY - pf.height*0.34, width: pf.width, height: pf.height*0.34)
        let shot = app.screenshot()
        let englishX = try leftmostInk(shot, in: lastBand, screen: app.frame)
        let chineseX = try leftmostInk(shot, in: translation.frame, screen: app.frame)
        XCTAssertEqual(englishX, chineseX, accuracy: max(4, textFont.pointSize*0.15))
        snap(shot, "P42H-EmbeddedCard-Large")
        tap(app, sentence + ".play")
        XCTAssertTrue(translation.exists)
        tap(app, "p42f.return")
        state(app, "S04a")
        XCTAssertFalse(translation.exists)
        XCTAssertNotEqual(e(app, "p42f.play").value as? String, "已完整播放")
        tap(app, "p42f.free")
        tap(app, "p42f.object.chair")
        XCTAssertFalse(e(app, sentence + ".chinese").exists)
    }

    @MainActor func testRecapSpeedAndTranslationDoNotRewriteOriginalResultAfterRelaunch() {
        let app = fixture()
        open(app)
        state(app, "S04a")
        hear(app)
        tap(app, "p42f.object.book")
        for id in ["S04b", "S04c", "S05"] { state(app, id); skip(app) }
        awaitView(app, "p42f.summary")
        let slow = "p42f.recapSlow", line = "p42f.recap.S04a", other = "p42f.recap.S04b"
        let facts = e(app, "p42f.result.S04a"), skipped = e(app, "p42f.result.S04b")
        let original = facts.label
        XCTAssertEqual(original, "原速听完 · 首次独立完成")
        XCTAssertTrue(skipped.label.contains("已跳过"))
        XCTAssertEqual(reachable(app, slow).value as? String, "0")
        XCTAssertFalse(e(app, line + ".chinese").exists)
        tap(app, line + ".toggle")
        XCTAssertEqual(e(app, line + ".chinese").label, "找到那本书。")
        XCTAssertFalse(e(app, other + ".chinese").exists)
        tap(app, slow)
        XCTAssertEqual(e(app, slow).value as? String, "1")
        showTranslationRow(app, e(app, line), e(app, line + ".toggle"), e(app, line + ".chinese"))
        snap(app, "P42H-Recap-Translation")
        tap(app, line)
        XCTAssertEqual(facts.label, original)
        XCTAssertTrue(e(app, line + ".chinese").exists)
        tap(app, other)
        XCTAssertFalse(e(app, other + ".chinese").exists)
        app.terminate()
        open(app, summary: true)
        awaitView(app, "p42f.summary")
        XCTAssertEqual(reachable(app, slow).value as? String, "0")
        XCTAssertFalse(e(app, line + ".chinese").exists)
        XCTAssertEqual(facts.label, original)
        XCTAssertTrue(skipped.label.contains("已跳过"))

        // A finished current recap and a retained non-current recap are
        // different production routes. Park core by actually starting words.
        tap(app, "p42h.home"); tap(app, "p42h.quick.words")
        let active = app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "p42f.step.W-")).firstMatch
        XCTAssertTrue(active.waitForExistence(timeout: 10))
        let activeID = active.identifier, activeTitle = active.label
        tap(app, "p42h.home"); tap(app, "p42h.quick.records")
        tap(app, "p42h.records.parked.core")
        XCTAssertTrue(app.navigationBars["已保存的小结"].waitForExistence(timeout: 8))
        XCTAssertEqual(reachable(app, slow).value as? String, "0")
        XCTAssertFalse(e(app, line + ".chinese").exists)
        tap(app, line + ".toggle")
        XCTAssertEqual(e(app, line + ".chinese").label, "找到那本书。")
        XCTAssertFalse(e(app, other + ".chinese").exists)
        XCTAssertEqual(facts.label, original)
        tap(app, "p42h.home"); tap(app, "p42h.resume")
        awaitView(app, activeID)
        XCTAssertEqual(e(app, activeID).label, activeTitle)
        XCTAssertEqual(e(app, "p42f.play").value as? String, "待播放")
    }

    @MainActor func testHomeExploreResumeAndColdOpenKeepThirdWordQuiet() {
        let app=fixture()
        app.launch()
        tap(app,"p42f.entry");tap(app,"p42h.quick.words")
        let words=["book","cup","desk","chair","window","picture"]
        @MainActor func step(excluding used:Set<String>)->String? {
            let names=words.filter{ !used.contains($0) }
            let ids=names.map{"p42f.step.W-"+$0}
            let element=app.descendants(matching:.any).matching(NSPredicate(format:"identifier IN %@",ids)).firstMatch
            guard element.waitForExistence(timeout:12) else {return nil}
            return names.first{"p42f.step.W-"+$0==element.identifier}
        }
        var seen=Set<String>()
        guard let first=step(excluding:seen) else {return XCTFail("Shortcut didn't open a real isolated word")}
        XCTAssertTrue(e(app,"p42f.play").label.contains("听单词"))
        snap(app,"P42H-Word")
        for _ in 0..<2 {
            guard let w=step(excluding:seen) else {return XCTFail("A new word was not presented")}
            hear(app,slow:seen.isEmpty);tap(app,"p42f.object."+w);seen.insert(w)
        }
        XCTAssertTrue(seen.contains(first))
        guard let third=step(excluding:seen) else {return XCTFail("No third word")}
        tap(app,"p42h.home");awaitView(app,"p42h.resume")
        XCTAssertTrue(e(app,"p42h.resume").label.contains("3"))
        tap(app,"p42h.mode.explore");tap(app,"p42f.object.cup")
        awaitView(app,"p42f.explore.practice.W-cup")
        snap(app,"P42H-ExploreCard")
        tap(app,"p42h.home");tap(app,"p42h.resume")
        state(app,"W-"+third)
        XCTAssertEqual(e(app,"p42f.play").value as? String,"待播放")
        XCTAssertFalse(e(app,"p42f.feedback").exists)
        app.terminate();app.launch();tap(app,"p42f.entry");tap(app,"p42h.resume")
        state(app,"W-"+third);XCTAssertEqual(e(app,"p42f.play").value as? String,"待播放")
        XCTAssertFalse(e(app,"p42f.caption").exists)
    }

    @MainActor func testLookupAndGuideOfferHomeAndStillKeepOriginalQuestion() {
        let app=fixture()
        open(app);state(app,"S04a")
        reveal(app,"english","Find the book")
        tap(app,"p42r3.lookup.book")
        awaitView(app,"p42h.caption.home");tap(app,"p42r3.caption.close")
        state(app,"S04a");awaitView(app,"p42f.caption")
        tap(app,"p42r3.lookup.book");tap(app,"p42h.caption.home")
        awaitView(app,"p42h.modes");tap(app,"p42h.resume")
        state(app,"S04a");XCTAssertNotEqual(e(app,"p42f.play").value as? String,"正在播放")
        for item in ["S04a","S04b","S04c"] {state(app,item);skip(app)}
        state(app,"S05");tap(app,"p42f.guide.watch")
        XCTAssertTrue(app.buttons["返回原题"].waitForExistence(timeout:5))
        tap(app,"p42h.guide.home");awaitView(app,"p42h.modes");tap(app,"p42h.resume")
        state(app,"S05");XCTAssertFalse(e(app,"p42f.feedback").exists)
        XCTAssertEqual(e(app,"p42f.play").value as? String,"待播放")
    }

    @MainActor private func tapLargeSummaryRepeat(_ app: XCUIApplication) throws {
        let scroll = app.scrollViews.matching(identifier:"p42f.practice.scroll").firstMatch
        XCTAssertTrue(scroll.waitForExistence(timeout:10))
        let button = scroll.buttons.matching(identifier:"p42f.repractice").firstMatch
        for iteration in 0...24 {
            var viewport = scroll.frame.intersection(app.frame)
            let nav = app.navigationBars.firstMatch, tabs = app.tabBars.firstMatch
            let top = nav.exists && viewport.intersects(nav.frame) ? max(viewport.minY,nav.frame.maxY) : viewport.minY
            let bottom = tabs.exists && viewport.intersects(tabs.frame) ? min(viewport.maxY,tabs.frame.minY) : viewport.maxY
            viewport = CGRect(x:viewport.minX,y:top,width:viewport.width,height:max(0,bottom-top)).insetBy(dx:2,dy:2)
            guard !viewport.isNull, !viewport.isEmpty, !viewport.isInfinite else {
                return XCTFail("Missing visible practice scroll viewport")
            }
            let frame = button.exists ? button.frame : .null
            let valid = !frame.isNull && !frame.isEmpty && !frame.isInfinite
            if valid && viewport.contains(frame) && button.isHittable && button.isEnabled {
                button.tap()
                return
            }
            guard iteration < 24, viewport.height > 120 else { break }
            let shift:CGFloat
            if valid {
                shift = max(-viewport.height*0.68,min(viewport.height*0.68,viewport.midY-frame.midY))
            } else {
                shift = -viewport.height*0.60
            }
            let safeShift = abs(shift) < 12 ? (iteration.isMultiple(of:2) ? 18.0 : -18.0) : shift
            // Both endpoints remain inside the actual viewport.
            let startY = viewport.midY - safeShift/2
            let start = app.coordinate(withNormalizedOffset:.init(dx:(viewport.minX+8-app.frame.minX)/app.frame.width,
                dy:(startY-app.frame.minY)/app.frame.height))
            let end = start.withOffset(.init(dx:0,dy:safeShift))
            start.press(forDuration:0.12,thenDragTo:end)
        }
        XCTFail("Accessibility summary repeat action not fully visible, enabled and hittable")
    }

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

    @MainActor func testLargeTypeDragAndSkipVersusSceneState() throws {
        let app = fixture()
        app.launch()
        let regular = e(app, "p41.today.title")
        XCTAssertTrue(regular.waitForExistence(timeout: 10))
        let before = regular.frame.height
        XCTAssertGreaterThan(before, 0)
        app.terminate()
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launch()
        let large = e(app, "p41.today.title")
        XCTAssertTrue(large.waitForExistence(timeout: 10))
        XCTAssertGreaterThan(large.frame.height, before * 1.1, "Prove larger type took effect")
        app.tabBars.buttons["探索"].tap()
        tap(app, "p42f.explore.entry");tap(app,"p42h.mode.listening");tap(app,"p42h.menu.core")
        for step in ["S04a", "S04b", "S04c"] { state(app, step); skip(app) }
        state(app, "S05")
        noAnswer(app, ["Put the book on the desk", "把书放在书桌上", "把书放到书桌上"])
        hear(app)
        let visibleRoom = visibleDragRoom(app)
        let book = visibleRoom.book, desk = visibleRoom.desk
        XCTAssertTrue(book.isHittable && desk.isHittable)
        let start = book.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.5))
        let end = desk.coordinate(withNormalizedOffset: .init(dx: 0.68, dy: 0.5))
        let old = book.frame, cup = visibleRoom.cup.frame
        let blueBefore = try blueCoverFraction(app.screenshot(), in: old, screen: app.frame)
        XCTAssertGreaterThan(blueBefore, 0.035, "The chair hotspot must actually show a blue cover before dragging.")
        snap(app, "P42-FormalLarge")
        start.press(forDuration: 0.40, thenDragTo: end)
        awaitView(app, "p42f.summary")
        let placed = e(app, "p42f.object.book")
        XCTAssertTrue(placed.waitForExistence(timeout: 5))
        XCTAssertEqual(placed.value as? String, "在书桌上")
        let visible = e(app, "p42f.object.book")
        XCTAssertTrue(app.frame.intersects(visible.frame), "Summary should bring the updated room back to view.")
        let nowCup = e(app, "p42f.object.cup").frame
        XCTAssertGreaterThan(cup.width, 0); XCTAssertGreaterThan(cup.height, 0)
        let scaleX = nowCup.width / cup.width, scaleY = nowCup.height / cup.height
        let oldChair = CGRect(x: nowCup.midX + (old.minX - cup.midX) * scaleX,
                              y: nowCup.midY + (old.minY - cup.midY) * scaleY,
                              width: old.width * scaleX, height: old.height * scaleY)
        XCTAssertFalse(visible.frame.intersects(oldChair), "The old blue book cannot remain actionable.")
        let image = app.screenshot()
        XCTAssertGreaterThan(try blueCoverFraction(image, in: visible.frame, screen: app.frame), 0.035)
        XCTAssertLessThan(try blueCoverFraction(image, in: oldChair, screen: app.frame), blueBefore * 0.15)
        app.terminate(); open(app,summary:true); awaitView(app, "p42f.summary")
        XCTAssertEqual(e(app, "p42f.object.book").value as? String, "在书桌上")
        // Keep the full recap before the next actions even at accessibility sizes.
        // Scroll within the actual practice surface using the target geometry.
        try tapLargeSummaryRepeat(app)
        for step in ["S04a", "S04b", "S04c", "S05"] { state(app, step); skip(app) }
        awaitView(app, "p42f.summary")
        XCTAssertNotEqual(e(app, "p42f.object.book").value as? String, "在书桌上")
    }

    @MainActor func testHelpWriteFailureCannotExposeUncreditedAnswerAcrossReload() {
        let app = fixture()
        app.launchEnvironment["P42F_FAULT_ONCE"] = "help.S04a"
        open(app); state(app, "S04a")
        tap(app, "p42f.help"); tap(app, "p42f.help.english")
        awaitView(app, "p42f.retrySave")
        XCTAssertFalse(e(app, "p42f.caption").exists)
        noSpokenWords(app, ["Find the book", "找到书", "找到那本书"])
        tap(app, "p42f.reload"); state(app, "S04a")
        noAnswer(app, ["Find the book", "找到书"])
        app.terminate()
        app.launchEnvironment.removeValue(forKey: "P42F_FAULT_ONCE")
        open(app); state(app, "S04a")
        noAnswer(app, ["Find the book", "找到书"])
        // Neither a failed reveal nor an uncompleted recording creates any prompt receipt.
        tap(app, "p42f.object.book"); state(app, "S04a")
        reveal(app, "english", "Find the book")
        tap(app, "p42f.object.book"); state(app, "S04b")
        noAnswer(app, ["Find the cup", "找到那个杯子", "找到杯子"])
    }

    @MainActor func testExtensionFromSummaryResumesWithoutMixingGoalsOrIssuingCoreCredit() {
        let app = fixture()
        open(app)
        for step in ["S04a", "S04b", "S04c", "S05"] { state(app, step); skip(app) }
        awaitView(app, "p42f.summary")
        let originalGoal = (0...4).first { e(app, "p42f.goal." + String($0)).isSelected }
        XCTAssertNotNil(originalGoal)
        let toggle = reachable(app, "p42f.growthToggle")
        let wasVisible = (toggle.value as? String) == "1"
        if !wasVisible { toggle.tap() }
        xp(app, "day", 0); xp(app, "total", 0)
        tap(app, "p42f.goal.4"); XCTAssertTrue(e(app, "p42f.goal.4").isSelected)
        tap(app, "p42f.growthToggle")
        XCTAssertTrue(e(app, "p42f.goal.4").isSelected, "Hiding growth must not turn off the daily goal")
        let hidden = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"),
                                               object: e(app, "p42f.xp.total"))
        XCTAssertEqual(XCTWaiter.wait(for: [hidden], timeout: 5), .completed)
        app.terminate(); open(app,summary:true)
        awaitView(app, "p42f.summary"); XCTAssertTrue(e(app, "p42f.goal.4").isSelected)
        XCTAssertFalse(e(app, "p42f.xp.total").exists)
        // Restore original preferences before the next fixture so test order is irrelevant.
        tap(app, "p42f.goal." + String(originalGoal ?? 2))
        if wasVisible { tap(app, "p42f.growthToggle") }
        tap(app, "p42f.practice")
        state(app, "X-chair"); noAnswer(app, ["Find the chair", "找到椅子"])
        hear(app); tap(app, "p42f.object.chair")
        state(app, "X-window")
        app.terminate(); open(app); state(app, "X-window")
        noAnswer(app, ["Show me the window", "指给我看窗户"])
        // An independent oracle for the rest of the authored 16, not a loop over course.json.
        let rest:[(id:String,object:String,action:String,destination:String,zone:String)] = [
            ("X-window","window","find","",""), ("X-picture","picture","find","",""),
            ("X-lift-cup","cup","pickup","",""), ("X-lift-book","book","pickup","",""),
            ("X-cup-chair","cup","place","chair","on-chair"), ("X-book-under","book","place","desk","under-desk"),
            ("X-cup-desk","cup","place","desk","on-desk"), ("X-book-chair","book","place","chair","on-chair"),
            ("X-cup-under","cup","place","desk","under-desk"), ("X-drink","cup","find","",""),
            ("X-sit","chair","find","",""), ("X-read","book","find","",""), ("X-daylight","window","find","",""),
            ("X-work","desk","find","",""), ("X-wall","picture","find","","")
        ]
        for entry in rest {
            state(app,entry.id); hear(app)
            tap(app,"p42f.object."+entry.object)
            if entry.action == "pickup" {
                // The held preview is reversible and does not settle the task.
                if entry.id == "X-lift-cup" {
                    tap(app,"p42f.cancel"); state(app,entry.id); tap(app,"p42f.object.cup")
                }
                tap(app,"p42f.confirmPickup")
            } else if entry.action == "place" {
                tap(app,"p42f.object."+entry.destination)
                // Chair has one legal region; desk offers the same on/under options as dragging.
                if entry.destination == "desk" { tap(app,"p42f.zone."+entry.zone) }
            }
        }
        awaitView(app,"p42f.summary")
        for id in ["X-chair"] + rest.map(\.id) { XCTAssertTrue(e(app,"p42f.result."+id).exists,id) }
        let initiallyHidden = (reachable(app,"p42f.growthToggle").value as? String) != "1"
        if initiallyHidden { tap(app,"p42f.growthToggle") }
        xp(app,"round",0); xp(app,"day",0); xp(app,"total",0)
        XCTAssertTrue(app.staticTexts["本轮扩展练习 16 次，不重复计奖。"].exists)
        if initiallyHidden { tap(app,"p42f.growthToggle") }
    }

    @MainActor func testSummaryExploreLinkedPracticeBackTwiceThenRepeatOriginalGroup() {
        let app=fixture();open(app)
        for (step,object) in [("S04a","book"),("S04b","cup"),("S04c","desk")] {
            state(app,step);hear(app);tap(app,"p42f.object."+object)
        }
        state(app,"S05");hear(app);tap(app,"p42f.object.book");tap(app,"p42f.object.desk")
        awaitView(app,"p42f.summary");tap(app,"p42f.summary.explore")
        tap(app,"p42f.object.cup");tap(app,"p42f.explore.practice.W-cup")
        state(app,"W-cup");hear(app);tap(app,"p42f.object.cup")
        awaitView(app,"p42f.summary")
        app.navigationBars.buttons.element(boundBy:0).tap()
        awaitView(app,"p42f.object.cup")
        app.navigationBars.buttons.element(boundBy:0).tap()
        awaitView(app,"p42r3.originSummary");XCTAssertTrue(e(app,"p42r3.originSummary").label.contains("听句"))
        tap(app,"p42r3.repeatOrigin")
        state(app,"S04a");XCTAssertFalse(e(app,"p42f.retrySave").exists)
        XCTAssertTrue(["待播放","已停止"].contains(e(app,"p42f.play").value as? String ?? ""))
        XCTAssertFalse(e(app,"p42f.caption").exists)
    }
}
