import XCTest

final class CombinationTests: XCTestCase {
    private func shows(_ element: XCUIElement, _ label: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == true AND label == %@", label), object: element).waitOK,
                      "Expected \(label)", file: file, line: line)
    }
    func testRenderedGatedButtonAndToggleKeepSiblingsStableAndRejectBusyTouches() {
        // Stop after the first failing checkpoint. Never retap a control on failure.
        continueAfterFailure = false
        let app = XCUIApplication(); app.launch()
        let play = app.buttons["lab.play"], translate = app.buttons["lab.translate"]
        let slow = app.switches["lab.slow"], lock = app.buttons["lab.lock"]
        let facts = app.staticTexts["lab.facts"]
        XCTAssertTrue(play.waitForExistence(timeout: 8))
        XCTAssertTrue(slow.exists)
        // SwiftUI may expose a row holding a native switch, or a single switch AX node.
        let switches = slow.descendants(matching: .switch)
        let handle = switches.count == 1 ? switches.element(boundBy: 0) : slow
        var points = "not-sampled"
        func shown(_ element: XCUIElement) -> String {
            guard element.exists else { return "absent" }
            return "enabled=\(element.isEnabled),hittable=\(element.isHittable),frame=\(element.frame)"
        }
        func boolValue(_ element: XCUIElement) -> Bool? {
            guard element.exists, let raw = element.value else { return nil }
            switch String(describing: raw).lowercased() {
            case "1", "true", "on": return true
            case "0", "false", "off": return false
            default: return nil
            }
        }
        func stateValue() -> Bool? { boolValue(handle) ?? boolValue(slow) }
        func lockValue() -> String { lock.exists ? String(describing: lock.value ?? "-") : "absent" }
        func snapshot(_ phase: String) -> String {
            let values = facts.exists ? facts.label : "absent"
            let raw = slow.exists ? String(describing: slow.value ?? "-") : "absent"
            let inner = handle.exists ? String(describing: handle.value ?? "-") : "absent"
            return "AB11R3 phase=\(phase) facts=[\(values)] lock=\(lockValue()) slowAX=\(raw) handleAX=\(inner) play=[\(shown(play))] translate=[\(shown(translate))] slow=[\(shown(slow))] handle=[\(shown(handle))] points=[\(points)]"
        }
        func require(_ phase: String, _ expected: String, file: StaticString = #filePath, line: UInt = #line,
                     until matches: @escaping () -> Bool) {
            let wait = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in matches() }, object: nil)
            guard XCTWaiter.wait(for: [wait], timeout: 5) == .completed else {
                let msg = snapshot(phase) + " expected=[\(expected)]"
                XCTContext.runActivity(named: "AB11R3 " + phase) { activity in
                    let shot = XCTAttachment(data: app.screenshot().pngRepresentation, uniformTypeIdentifier: "public.png")
                    shot.name = "AB11R3GateFailure"; shot.lifetime = .keepAlways
                    activity.add(shot)
                }
                XCTFail(msg, file: file, line: line)
                return
            }
        }
        func prove(_ phase: String, _ label: String, slow on: Bool, file: StaticString = #filePath, line: UInt = #line) {
            require(phase, label + " slowAX=" + String(on), file: file, line: line) {
                facts.exists && facts.label == label && stateValue() == on
            }
        }
        func ready() -> Bool {
            lockValue() == "idle" && [play, translate, slow, handle].allSatisfy { $0.exists && $0.isEnabled && $0.isHittable }
        }
        require("boot-ready", "idle and hittable", until: ready)
        // The point is in *absolute app coordinates* and calibrated by an actual state
        // change before the gate closes. No percentage of a full-width label row; no
        // resolving a now-disabled child during the negative control.
        let origin = app.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0))
        func physical(_ point: CGPoint) -> XCUICoordinate {
            let o = origin.screenPoint
            return origin.withOffset(CGVector(dx: point.x-o.x, dy: point.y-o.y))
        }
        let pf = play.frame, tf = translate.frame, sf = handle.frame
        XCTAssertFalse(pf.isEmpty || tf.isEmpty || sf.isEmpty)
        let p = physical(CGPoint(x: pf.midX, y: pf.midY)), t = physical(CGPoint(x: tf.midX, y: tf.midY))
        let s = physical(CGPoint(x: sf.maxX - min(22, sf.width / 2), y: sf.midY))
        points = "p=\(p.screenPoint),t=\(t.screenPoint),s=\(s.screenPoint)"
        func sameTargets() -> Bool {
            play.frame.contains(p.screenPoint) && translate.frame.contains(t.screenPoint) && handle.frame.contains(s.screenPoint)
        }
        require("calibrated-bounds", "inside each control", until: sameTargets)
        p.tap(); prove("idle-play", "play:1 translate:0 slow:0", slow: false)
        s.tap(); prove("idle-switch-on", "play:1 translate:0 slow:1", slow: true)
        s.tap(); prove("idle-switch-off", "play:1 translate:0 slow:0", slow: false)
        lock.tap()
        require("short-presentation", "busy-short and visually enabled") {
            lockValue() == "busy-short" && play.isEnabled && translate.isEnabled && slow.isEnabled
        }
        p.tap(); prove("short-reject-play", "play:1 translate:0 slow:0", slow: false)
        t.tap(); prove("short-reject-translation", "play:1 translate:0 slow:0", slow: false)
        s.tap(); prove("short-reject-switch", "play:1 translate:0 slow:0", slow: false)
        app.buttons["lab.long"].tap()
        require("long-presentation", "busy-long and visibly disabled") {
            lockValue() == "busy-long" && !play.isEnabled && !translate.isEnabled && !slow.isEnabled
        }
        lock.tap()
        require("unlock-ready", "idle and hittable", until: ready)
        require("unlock-same-bounds", "same calibrated points remain inside", until: sameTargets)
        prove("unlock-preserved", "play:1 translate:0 slow:0", slow: false)
        t.tap(); prove("unlocked-translation", "play:1 translate:1 slow:0", slow: false)
        s.tap(); prove("unlocked-switch", "play:1 translate:1 slow:1", slow: true)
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
