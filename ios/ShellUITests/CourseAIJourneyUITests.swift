import XCTest

/// Native, product entry points only. Never supply a provider key or select a paid action.
final class CourseAIJourneyUITests: XCTestCase {
    @MainActor private func launch(large: Bool = false, configured:Bool = false) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        let suite = UUID().uuidString.lowercased()
        app.launchArguments = ["--p3-course-test", suite]
        app.launchEnvironment["P41_UI_SUITE"] = suite
        if configured { app.launchArguments.append("--configured-dock14") }
        if large { app.launchArguments += ["-UIPreferredContentSizeCategoryName","UICTContentSizeCategoryAccessibilityXXXL"] }
        app.launch()
        return app
    }
    @MainActor private func item(_ id: String, _ app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }
    @MainActor private func reveal(_ control:XCUIElement, in app:XCUIApplication) -> Bool {
        for up in [true,false] {
            for _ in 0..<6 {
                if (control.exists || control.waitForExistence(timeout:1)) && control.isHittable { return true }
                if up { app.swipeUp() } else { app.swipeDown() }
            }
        }
        return control.exists && control.isHittable
    }
    @MainActor private func tap(_ id: String, _ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let control=item(id,app)
        guard reveal(control,in:app) else { return XCTFail("Required course control not reachable: " + id,file:file,line:line) }
        XCTAssertTrue(control.isEnabled,id,file:file,line:line); control.tap()
    }
    @MainActor private func snap(_: XCUIApplication, _ name: String) {
        // Include the system keyboard without resolving the app element again.
        let shot = XCTAttachment(data:XCUIScreen.main.screenshot().pngRepresentation,uniformTypeIdentifier:"public.png")
        shot.name=name; shot.lifetime = .keepAlways; add(shot)
    }
    /// No microphone permissions, credentials or HTTP requests. The real course
    /// stays hit-testable beyond the nonmodal panel; a navigation change must not
    /// duplicate the global orb or silently attach a previous page's reference.
    @MainActor func testJadeDockThreeFormsKeepCourseNavigationReachable() {
        let a=launch()
        let ball=item("courseAI.open",a)
        XCTAssertTrue(ball.waitForExistence(timeout:12));XCTAssertTrue(ball.isHittable)
        XCTAssertEqual(a.descendants(matching:.any).matching(identifier:"courseAI.open").count,1)
        XCTAssertGreaterThanOrEqual(ball.frame.width,44)
        snap(a,"Course12-JadeOrb")
        tap("courseAI.open",a)
        XCTAssertTrue(item("courseAI.unavailable",a).waitForExistence(timeout:8))
        snap(a,"Course12-Compact")
        let resize=a.buttons["courseAI.resize"]
        for (id, label) in [("courseAI.collapse","收起"),("courseAI.resize","放大"),("courseAI.end","结束对话")] {
            let button=a.buttons[id]
            XCTAssertTrue(button.waitForExistence(timeout:5) && button.isHittable,id)
            XCTAssertEqual(button.label,label)
            XCTAssertGreaterThanOrEqual(button.frame.width,44,id)
            XCTAssertGreaterThanOrEqual(button.frame.height,44,id)
            XCTAssertEqual(a.buttons.matching(identifier:id).count,1,id)
        }
        XCTAssertEqual(resize.label,"放大")
        // Do not close, resize or dismiss the compact panel before these real taps.
        // The learner can use an OUTSIDE course control while the assistant is still visible.
        let outsideExplore=a.tabBars.buttons["探索"], outsideToday=a.tabBars.buttons["今天"]
        XCTAssertTrue(outsideExplore.exists && outsideExplore.isHittable)
        outsideExplore.tap()
        let explored=item("p41.explore.title",a)
        XCTAssertTrue(explored.waitForExistence(timeout:8))
        XCTAssertTrue(outsideExplore.isSelected)
        let currentPosition=item("courseAI.position",a)
        let changed=XCTNSPredicateExpectation(predicate:NSPredicate(format:"label == %@", "探索"),object:currentPosition)
        XCTAssertEqual(XCTWaiter.wait(for:[changed],timeout:8),.completed)
        XCTAssertTrue(item("courseAI.unavailable",a).waitForExistence(timeout:8))
        XCTAssertEqual(a.descendants(matching:.any).matching(identifier:"courseAI.resize").count,1)
        XCTAssertFalse(ball.exists)
        XCTAssertEqual(resize.label,"放大") // still compact, not automatically enlarged
        XCTAssertTrue(outsideToday.exists && outsideToday.isHittable)
        outsideToday.tap()
        XCTAssertTrue(item("p41.today.title",a).waitForExistence(timeout:8))
        XCTAssertTrue(outsideToday.isSelected)
        let restored=XCTNSPredicateExpectation(predicate:NSPredicate(format:"label == %@", "今天"),object:currentPosition)
        XCTAssertEqual(XCTWaiter.wait(for:[restored],timeout:8),.completed)
        XCTAssertTrue(item("courseAI.unavailable",a).waitForExistence(timeout:8))
        XCTAssertEqual(a.descendants(matching:.any).matching(identifier:"courseAI.resize").count,1)
        resize.tap()
        XCTAssertEqual(resize.label,"缩小")
        snap(a,"Course12-Expanded")
        tap("courseAI.collapse",a)
        XCTAssertTrue(ball.waitForExistence(timeout:5));XCTAssertTrue(ball.isHittable)
        // Tab selection is an ordinary real course gesture; not a test shortcut.
        a.tabBars.buttons["探索"].tap()
        XCTAssertTrue(item("p41.explore.title",a).waitForExistence(timeout:6))
        XCTAssertEqual(a.descendants(matching:.any).matching(identifier:"courseAI.open").count,1)
        tap("courseAI.open",a)
        XCTAssertTrue(item("courseAI.unavailable",a).waitForExistence(timeout:8))
        tap("courseAI.end",a)
        XCTAssertTrue(ball.waitForExistence(timeout:5));XCTAssertEqual(a.alerts.count,0)
    }
    /// Read from a different compiled bundle (the UI test bundle), not from the app's own label.
    @MainActor func testRealSettingsIdentifyTheExactCourseBuildAtAccessibilitySize() throws {
        let a=launch(large:true)
        let explore=a.tabBars.buttons["探索"]
        XCTAssertTrue(explore.waitForExistence(timeout:10)); explore.tap()
        tap("route.settings",a)
        let stamp=item("courseAI.buildIdentity",a)
        XCTAssertTrue(reveal(stamp,in:a))
        let revision=try XCTUnwrap(Bundle(for:Self.self).object(forInfoDictionaryKey:"StudioSourceRevision") as? String)
        XCTAssertNotNil(revision.range(of:"^[0-9a-f]{40}$",options:.regularExpression))
        XCTAssertEqual(stamp.value as? String,"com.dhm.aienglishstudio.spike|0.1|15|course-ai|" + String(revision.prefix(12)))
        snap(a,"CourseAI-BuildIdentityLarge")
        tap("courseAI.settings",a)
        // Confirm the real provider configuration rendered, without enabling or issuing a request.
        XCTAssertTrue(reveal(item("ai11.config.add",a),in:a))
        XCTAssertEqual(a.alerts.count,0)
    }
    @MainActor func testUnconfiguredAssistantReturnsToSameRealQuestionForExplicitContinue() {
        let a=launch()
        tap("p42f.entry",a); tap("p42h.mode.listening",a); tap("p42h.menu.core",a)
        let first=item("p42f.step.S04a",a)
        XCTAssertTrue(first.waitForExistence(timeout:14))
        let help=item("courseAI.open",a)
        XCTAssertTrue(help.waitForExistence(timeout:8))
        XCTAssertEqual(help.label,"向 AI 助手提问") // same label for floating and toolbar alternatives
        XCTAssertGreaterThanOrEqual(help.frame.width,44)
        XCTAssertGreaterThanOrEqual(help.frame.height,44)
        tap("courseAI.open",a)
        XCTAssertTrue(item("courseAI.unavailable",a).waitForExistence(timeout:8))
        XCTAssertFalse(item("ai11.chat.panel",a).exists)
        snap(a,"CourseAI-OfflineGuidance")
        tap("courseAI.close",a)
        let resume=item("courseAI.resume",a)
        XCTAssertTrue(resume.waitForExistence(timeout:7))
        XCTAssertFalse(item("p42f.step.S04b",a).exists)
        tap("courseAI.resume",a)
        XCTAssertTrue(first.waitForExistence(timeout:8))
        XCTAssertFalse(item("p42f.step.S04b",a).exists)
        XCTAssertFalse(resume.exists)
        XCTAssertEqual(a.alerts.count,0)
    }
    @MainActor private func consent14(_ app:XCUIApplication) {
        tap("courseAI.open",app)
        XCTAssertTrue(app.buttons["courseAI.end"].waitForExistence(timeout:5),"Single orb tap must present the dock")
        let toggle=item("courseAI.consent",app)
        XCTAssertTrue(toggle.waitForExistence(timeout:8))
        let scroll=item("courseAI.messages",app)
        for _ in 0..<6 {
            if toggle.isHittable && scroll.frame.contains(CGPoint(x:toggle.frame.midX,y:toggle.frame.midY)) {break}
            scroll.swipeUp()
        }
        XCTAssertTrue(toggle.isHittable)
        toggle.coordinate(withNormalizedOffset:CGVector(dx:0.92,dy:0.5)).tap()
        XCTAssertTrue(toggle.waitForNonExistence(timeout:4))
    }
    @MainActor private func type14(_ text:String, in a:XCUIApplication) {
        let field=item("courseAI.input",a), kb=a.keyboards.firstMatch
        XCTAssertTrue(field.isHittable)
        field.tap()
        XCTAssertTrue(kb.waitForExistence(timeout:5))
        a.typeText(text)
        // First-run QuickPath coaching can cover the simulator keys after typing.
        let coach=a.buttons["Continue"]
        if coach.exists && coach.isHittable && coach.frame.midY > kb.frame.minY { coach.tap() }
        let history=item("courseAI.messages",a).frame
        let header=item("courseAI.end",a).frame
        XCTAssertGreaterThanOrEqual(history.height,100)
        XCTAssertGreaterThanOrEqual(history.minY,header.maxY-1)
        XCTAssertTrue(a.frame.contains(header))
        XCTAssertLessThanOrEqual(history.maxY,field.frame.minY)
        // AX starts at the key plane. The notification includes the prediction
        // strip visible in the two 52114470506 failure recordings.
        guard let value=item("courseAI.voice.status",a).value as? String, let top=Double(value) else {
            return XCTFail("Missing system keyboard frame")
        }
        let visibleEdge=CGFloat(top)
        XCTAssertLessThanOrEqual(visibleEdge,kb.frame.minY+1)
        XCTAssertLessThanOrEqual(kb.frame.minY-visibleEdge,60)
        XCTAssertLessThanOrEqual(visibleEdge-field.frame.maxY,60)
        for id in ["courseAI.input","courseAI.send","courseAI.done"] {
            let control=item(id,a)
            XCTAssertTrue(control.isHittable && control.isEnabled,id)
            XCTAssertTrue(a.frame.contains(control.frame),id)
            XCTAssertGreaterThanOrEqual(control.frame.minY,history.maxY-1,id)
            XCTAssertLessThanOrEqual(control.frame.maxY,kb.frame.minY,id)
            XCTAssertLessThanOrEqual(control.frame.maxY,visibleEdge,id)
        }
    }
    @MainActor func testConfiguredKeyboardAndLongReply() {
        let a=launch(configured:true)
        consent14(a)
        XCTAssertEqual(a.buttons["courseAI.resize"].label,"放大")
        type14("hello",in:a)
        snap(a,"Dock14-Keyboard")
        tap("courseAI.send",a)
        let answer=a.staticTexts.matching(NSPredicate(format:"label ENDSWITH %@", "第一轮完成")).firstMatch
        XCTAssertTrue(answer.waitForExistence(timeout:6))
        XCTAssertFalse(answer.label.contains("**"))
        XCTAssertTrue(a.keyboards.firstMatch.waitForNonExistence(timeout:5))
        let messages=item("courseAI.messages",a)
        XCTAssertGreaterThan(answer.frame.height,messages.frame.height)
        snap(a,"Dock14-LongReply")
        let y=answer.frame.minY
        messages.swipeDown()
        XCTAssertGreaterThan(answer.frame.minY,y)
        tap("courseAI.options",a)
        XCTAssertTrue(a.switches["朗读文字回答"].waitForExistence(timeout:4))
        XCTAssertTrue(item("courseAI.input",a).isHittable)
        tap("courseAI.options",a)
        XCTAssertTrue(a.switches["朗读文字回答"].waitForNonExistence(timeout:4))
        type14("again",in:a)
        tap("courseAI.done",a)
        XCTAssertTrue(a.keyboards.firstMatch.waitForNonExistence(timeout:5))
        snap(a,"Dock14-Dismissed")
        tap("courseAI.send",a)
        XCTAssertTrue(a.staticTexts["第二轮完成"].waitForExistence(timeout:6))
        XCTAssertTrue(a.staticTexts["第二轮完成"].isHittable)
        reopen14(a)
        tap("courseAI.collapse",a)
        XCTAssertTrue(a.tabBars.buttons["探索"].isHittable)
    }
    @MainActor private func reopen14(_ a:XCUIApplication) {
        tap("courseAI.end",a)
        XCTAssertEqual(a.descendants(matching:.any).matching(identifier:"courseAI.open").count,1)
        tap("courseAI.open",a)
        XCTAssertTrue(item("courseAI.input",a).waitForExistence(timeout:6))
        XCTAssertEqual(item("courseAI.voice.status",a).label,"尚未收音，点开启语音或打字。")
        XCTAssertEqual(a.buttons.matching(identifier:"courseAI.end").count,1)
        XCTAssertFalse(item("courseAI.open",a).exists)
    }
    @MainActor func testConfiguredLargeVoiceSwitchAndReopen() {
        let a=launch(large:true,configured:true)
        consent14(a)
        tap("courseAI.voice.start",a)
        XCTAssertTrue(a.staticTexts["正在听，可慢慢说。"].waitForExistence(timeout:4))
        tap("courseAI.collapse",a)
        tap("courseAI.open",a)
        XCTAssertTrue(a.staticTexts["正在听，可慢慢说。"].exists)
        a.buttons["改用文字"].tap()
        type14("hello",in:a)
        snap(a,"Dock14-LargeKeyboard")
        tap("courseAI.done",a)
        reopen14(a)
        snap(a,"Dock14-Reopened")
    }
    @MainActor func testConfiguredRestrictedListeningHelp() {
        let a=launch(configured:true)
        tap("p42f.entry",a); tap("p42h.mode.listening",a); tap("p42h.menu.core",a)
        let first=item("p42f.step.S04a",a)
        XCTAssertTrue(first.waitForExistence(timeout:14))
        consent14(a)
        XCTAssertTrue(a.staticTexts["当前为未答题，只提供本题提示和通用方法。"].exists)
        XCTAssertFalse(item("courseAI.input",a).exists)
        tap("courseAI.resize",a)
        tap("courseAI.strategy",a)
        XCTAssertTrue(a.staticTexts["先听一遍，再跟读。"].waitForExistence(timeout:6))
        tap("courseAI.showHint",a)
        XCTAssertTrue(item("courseAI.hint",a).waitForExistence(timeout:4))
        XCTAssertTrue(item("courseAI.hint",a).isHittable)
        XCTAssertFalse(item("courseAI.showHint",a).exists)
        snap(a,"Dock14-Restricted")
        tap("courseAI.end",a)
        if item("courseAI.resume",a).exists {tap("courseAI.resume",a)}
        XCTAssertTrue(first.exists)
        XCTAssertFalse(item("p42f.step.S04b",a).exists)
    }
}
