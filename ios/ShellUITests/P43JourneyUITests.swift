import XCTest

/// These tests start at released navigation controls. The per-test UUID selects the
/// existing isolated simulator workspace, not a mocked lesson, canned checkpoints or a
/// real learner. Actual microphone capture and provider requests are never initiated.
final class P43JourneyUITests:XCTestCase {
    @MainActor private func launch(large:Bool=false)->XCUIApplication {
        continueAfterFailure=false
        let a=XCUIApplication(),id=UUID().uuidString.lowercased()
        a.launchArguments=["--p3-course-test",id]
        a.launchEnvironment["P41_UI_SUITE"]=id
        if large {a.launchArguments += ["-UIPreferredContentSizeCategoryName","UICTContentSizeCategoryAccessibilityXXXL"]}
        a.launch();return a
    }
    @MainActor private func el(_ a:XCUIApplication,_ id:String)->XCUIElement {
        a.descendants(matching:.any).matching(identifier:id).firstMatch
    }
    @MainActor @discardableResult private func see(_ a:XCUIApplication,_ id:String,_ timeout:TimeInterval=10,file:StaticString=#filePath,line:UInt=#line)->XCUIElement {
        let e=el(a,id);XCTAssertTrue(e.waitForExistence(timeout:timeout),id,file:file,line:line);return e
    }
    @MainActor private func scroll(_ a:XCUIApplication,up:Bool) {
        let scroll=a.scrollViews.allElementsBoundByIndex.last(where:{$0.exists && $0.isHittable}) ?? a
        if up {scroll.swipeUp()}else{scroll.swipeDown()}
    }
    @MainActor @discardableResult private func reveal(_ a:XCUIApplication,_ id:String,file:StaticString=#filePath,line:UInt=#line)->XCUIElement {
        let e=el(a,id)
        if e.waitForExistence(timeout:2) && e.isHittable {return e}
        for up in [true,false] {
            for _ in 0..<6 {
                if e.exists && e.isHittable {return e}
                scroll(a,up:up)
            }
        }
        XCTAssertTrue(e.exists && e.isHittable,"Not reachable: "+id,file:file,line:line);return e
    }
    @MainActor private func tap(_ a:XCUIApplication,_ id:String,file:StaticString=#filePath,line:UInt=#line) {
        let e=reveal(a,id,file:file,line:line)
        XCTAssertTrue(e.isEnabled && e.isHittable,id,file:file,line:line)
        XCTAssertTrue(a.frame.intersects(e.frame),id,file:file,line:line);e.tap()
    }
    @MainActor private func snap(_ a:XCUIApplication,_ name:String) {
        let r=XCTAttachment(data:a.screenshot().pngRepresentation,uniformTypeIdentifier:"public.png")
        r.name=name;r.lifetime = .keepAlways;add(r)
    }
    @MainActor private func hub(_ a:XCUIApplication,free:Bool=false) {
        let tab=a.tabBars.buttons["探索"];XCTAssertTrue(tab.waitForExistence(timeout:12) && tab.isHittable);tab.tap()
        tap(a,"p42f.explore.entry");tap(a,free ? "p42h.mode.freeSpeech":"p42h.mode.guidedSpeech");see(a,"p43.landing")
    }
    @MainActor private func primary(_ a:XCUIApplication) {
        // If the sample is playing, the real fixed control says Pause. Allow the
        // sample's real completion before clicking the separate Continue control.
        _=see(a,"p43.primary",12);tap(a,"p43.primary")
    }
    @MainActor private func noKey(_ a:XCUIApplication) {
        XCTAssertEqual(a.alerts.count,0)
        XCTAssertEqual(a.descendants(matching:.any).matching(identifier:"courseAI.open").count,0)
        XCTAssertFalse(el(a,"p43.record.stop").exists)
    }
    @MainActor private func noAnswer(_ a:XCUIApplication,_ answers:[String]) {
        for answer in answers {
            let matches=a.descendants(matching:.any).matching(
                NSPredicate(format:"label CONTAINS[cd] %@ OR value CONTAINS[cd] %@",answer,answer))
            XCTAssertEqual(matches.count,0,"Hidden answer leaked to accessibility: "+answer)
        }
    }
    @MainActor func testTodayStoryAndNoMicRecap() {
        let a=launch()
        tap(a,"p43.entry.today");see(a,"p43.landing");noKey(a);snap(a,"P43-TodayEntry")
        tap(a,"p43.startStory");see(a,"p43.task.s06a")
        primary(a);see(a,"p43.task.s06b");primary(a);see(a,"p43.task.s06Transfer")
        XCTAssertEqual(reveal(a,"p43.scene.book").value as? String,"Sam 正指向这里")
        snap(a,"P43-S06-FirstTry")
        primary(a);see(a,"p43.task.s07a");primary(a);tap(a,"p43.pick.book")
        XCTAssertTrue(see(a,"p43.room.notice").label.contains("再听"))
        tap(a,"p43.sheet.close");see(a,"p43.task.s07a")
        primary(a);tap(a,"p43.pick.cup");see(a,"p43.task.s07d")
        primary(a);see(a,"p43.task.s07f",15);primary(a);see(a,"p43.task.s08a")
        tap(a,"p43.intent.book");see(a,"p43.task.s08b");primary(a);see(a,"p43.task.s08Thanks")
        tap(a,"p43.end");see(a,"p43.recap")
        XCTAssertTrue(a.staticTexts.containing(NSPredicate(format:"label CONTAINS %@","找到了杯子")).firstMatch.exists)
        noKey(a);snap(a,"P43-NoMicRecap")
    }
    @MainActor func testHubWordHelpReturnsToSamePositionAndExplicitRole() {
        let a=launch();hub(a);snap(a,"P43-HubEntry")
        tap(a,"p43.startPosition");let node=see(a,"p43.task.s07d")
        noAnswer(a,["It’s on the desk.","On the desk."])
        let departed=XCTNSPredicateExpectation(predicate:NSPredicate(format:"exists == false"),object:node)
        XCTAssertEqual(XCTWaiter.wait(for:[departed],timeout:20),.timedOut,"Never advance a waiting speaker on silence")
        XCTAssertTrue(node.exists);snap(a,"P43-S07d-Before")
        tap(a,"p43.help");tap(a,"p43.help.words");tap(a,"p43.word.desk")
        let word=reveal(a,"p43.line.W03");XCTAssertEqual(word.label,"Desk.")
        noAnswer(a,["On the desk.","It’s on the desk."]);snap(a,"P43-DeskOnly")
        tap(a,"p43.sheet.close");see(a,"p43.task.s07d")
        _=reveal(a,"p43.wordWasUsed");snap(a,"P43-S07d-Return");noKey(a)
        primary(a);see(a,"p43.task.s08a")
        noAnswer(a,["It’s on the chair.","The book is on the chair."])
        _=reveal(a,"p43.intent.book");snap(a,"P43-S08-Before");tap(a,"p43.intent.book")
        see(a,"p43.task.s08b");let ans=reveal(a,"p43.line.Q10")
        XCTAssertTrue(ans.label.contains("chair"));snap(a,"P43-S08-Answer")
        tap(a,"p43.end");see(a,"p43.recap")
        XCTAssertFalse(a.staticTexts.containing(NSPredicate(format:"label CONTAINS %@","找到了杯子")).firstMatch.exists)
        tap(a,"p43.newLanding");tap(a,"p43.exercises");tap(a,"p43.exercise.G10");see(a,"p43.task.exercise")
        tap(a,"p43.more");tap(a,"p43.more.object");tap(a,"p43.replaceObject.book")
        XCTAssertTrue(reveal(a,"p43.taskPrompt").label.contains("书"));noAnswer(a,["It’s on the chair."])
    }
    @MainActor func testFreeDirectAndRehearsalRetargetAcrossLayouts() {
        let a=launch();hub(a,free:true);tap(a,"p43.direct");see(a,"p43.task.free")
        _=reveal(a,"p43.free.local");snap(a,"P43-DirectTalk");primary(a);XCTAssertTrue(reveal(a,"p43.direction").label.contains("东西"));tap(a,"p43.end");see(a,"p43.recap")
        tap(a,"p43.newLanding");tap(a,"p43.topic.F04");tap(a,"p43.start.F04.1")
        tap(a,"p43.ways");tap(a,"p43.style.rehearsal");see(a,"p43.rehearsal")
        tap(a,"p43.propose.book");noAnswer(a,["It’s on the chair."]);tap(a,"p43.confirm")
        _=reveal(a,"p43.line.Q10");snap(a,"P43-F04-Book")
        tap(a,"p43.propose.cup");tap(a,"p43.confirm")
        _=reveal(a,"p43.line.Q11");snap(a,"P43-F04-Cup")
        tap(a,"p43.changeLayout");tap(a,"p43.layout.afternoon")
        XCTAssertFalse(el(a,"p43.line.Q11").exists);XCTAssertFalse(el(a,"p43.confirm").exists)
        tap(a,"p43.propose.book");tap(a,"p43.confirm")
        XCTAssertTrue(reveal(a,"p43.line.Q12").label.contains("under"))
        tap(a,"p43.end");see(a,"p43.recap");noKey(a)
    }
    @MainActor func testCardEntryAndFreeStoryReturn() {
        let a=launch(),tab=a.tabBars.buttons["探索"]
        XCTAssertTrue(tab.waitForExistence(timeout:12));tab.tap();tap(a,"p42h.explore.direct")
        tap(a,"p42f.object.book");see(a,"p42f.word.word-book.play");tap(a,"p42f.word.see-book.play")
        let actuallyStarted=a.staticTexts.containing(NSPredicate(format:"label BEGINSWITH %@","随包示范 · ")).firstMatch
        XCTAssertTrue(actuallyStarted.waitForExistence(timeout:8),"The bundled example must actually start before using the card.")
        tap(a,"p43.entry.card")
        if el(a,"p43.acceptLayout").waitForExistence(timeout:1){tap(a,"p43.acceptLayout")}
        see(a,"p43.task.free");let object=reveal(a,"p43.free.object");XCTAssertTrue(object.label.contains("书"))
        XCTAssertTrue(reveal(a,"p43.entry.exampleOffered").label.contains("词卡已提供本题"))
        snap(a,"P43-CardEntry");tap(a,"p43.changeTopic");tap(a,"p43.topic.F06");tap(a,"p43.start.F06.2")
        XCTAssertFalse(el(a,"p43.entry.exampleOffered").exists,"An old card must not disclose a new topic's example.")
        tap(a,"p43.ways");tap(a,"p43.length.sequence")
        _=reveal(a,"p43.sequence");snap(a,"P43-F06-Sequence")
        tap(a,"p43.end");see(a,"p43.recap");tap(a,"p43.bookmark")
        XCTAssertTrue(reveal(a,"p43.bookmark.receipt").label.contains("已保存"));tap(a,"p43.recap.back")
        let returned=reveal(a,"p42f.word.word-book.play");XCTAssertTrue(returned.isHittable)
        XCTAssertFalse(el(a,"p43.task.free").exists)
        a.terminate();a.launch();hub(a,free:true);tap(a,"p43.savedTopic")
        XCTAssertTrue(see(a,"p43.task.free").label.contains("小故事"));tap(a,"p43.end");tap(a,"p43.newLanding")
        tap(a,"p43.clearBookmark");XCTAssertTrue(reveal(a,"p43.bookmark.receipt").label.contains("已移除"))
        XCTAssertFalse(el(a,"p43.savedTopic").exists)
    }
    @MainActor func testRecapEntryReturnsToOriginalListeningSummary() {
        let a=launch(),tab=a.tabBars.buttons["探索"]
        XCTAssertTrue(tab.waitForExistence(timeout:12));tab.tap();tap(a,"p42f.explore.entry")
        tap(a,"p42h.mode.listening");tap(a,"p42h.menu.core")
        for id in ["S04a","S04b","S04c","S05"] {
            see(a,"p42f.step."+id);tap(a,"p42f.skip")
            let alert=a.alerts.firstMatch;XCTAssertTrue(alert.waitForExistence(timeout:5))
            let yes=alert.buttons["跳过"];XCTAssertTrue(yes.isHittable);yes.tap()
        }
        see(a,"p42f.summary");let first=reveal(a,"p42f.result.S04a").label
        tap(a,"p43.entry.recap")
        if el(a,"p43.acceptLayout").waitForExistence(timeout:1){tap(a,"p43.acceptLayout")}
        see(a,"p43.landing");snap(a,"P43-RecapEntry");tap(a,"p43.startPosition");see(a,"p43.task.s07d")
        tap(a,"p43.back");see(a,"p42f.summary");XCTAssertEqual(reveal(a,"p42f.result.S04a").label,first)
    }
    @MainActor func testLargeHelpAndListenOnlyReturnsWithoutMic() {
        let a=launch(large:true);tap(a,"p43.entry.today");tap(a,"p43.act.2");let originalTitle=see(a,"p43.task.s07a").label
        let helpButton=see(a,"p43.help"),moreButton=see(a,"p43.more")
        for b in [helpButton,moreButton] {XCTAssertTrue(b.isHittable);XCTAssertGreaterThanOrEqual(b.frame.height,44);XCTAssertGreaterThanOrEqual(b.frame.width,44);XCTAssertTrue(a.frame.contains(CGPoint(x:b.frame.midX,y:b.frame.midY)))}
        tap(a,"p43.more");tap(a,"p43.more.listen")
        let mode=see(a,"p43.performance")
        XCTAssertEqual(mode.label,"只听演出")
        XCTAssertEqual(see(a,"p43.mediaStatus").label,"示范角色 · 麦克风关闭")
        XCTAssertFalse(el(a,"p43.pause").exists);noKey(a)
        // No reveal/swipe here: the entry itself must surface both primary controls.
        let play=see(a,"p43.performance.play"),back=see(a,"p43.performance.return")
        let mainScroll=a.scrollViews.firstMatch,nav=a.navigationBars.firstMatch
        XCTAssertTrue(mainScroll.exists && nav.exists)
        let sf=mainScroll.frame.intersection(a.frame),top=max(sf.minY,nav.frame.maxY)
        let visible=CGRect(x:sf.minX,y:top,width:sf.width,height:max(0,sf.maxY-top))
        for e in [mode,play,back] {
            let frame=e.frame,part=visible.intersection(frame)
            XCTAssertGreaterThan(frame.height,0);XCTAssertGreaterThan(frame.width,0)
            XCTAssertFalse(part.isNull);XCTAssertGreaterThanOrEqual(part.height,frame.height*0.95)
            XCTAssertGreaterThanOrEqual(part.width,frame.width*0.95)
        }
        for b in [play,back] {
            XCTAssertTrue(b.isEnabled && b.isHittable)
            XCTAssertGreaterThanOrEqual(b.frame.height,44);XCTAssertGreaterThanOrEqual(b.frame.width,44)
        }
        let fixed=see(a,"p43.primary")
        XCTAssertEqual(fixed.label,"回到练习");XCTAssertTrue(fixed.isHittable)
        XCTAssertGreaterThan(fixed.frame.width,fixed.frame.height,"Primary action must not wrap into a vertical column")
        let spokenLine=a.staticTexts.matching(NSPredicate(format:"identifier BEGINSWITH %@","p43.line.")).firstMatch
        XCTAssertFalse(spokenLine.exists,"Entering listen-only must not start any demonstration line")
        snap(a,"P43-ListenOnly");tap(a,"p43.performance.play")
        // Captions in performance mode are issued only by the actual playback-start
        // callback. Accept any current cue instead of racing one short audio file.
        XCTAssertTrue(spokenLine.waitForExistence(timeout:8),"No playback-start caption for the manual demonstration")
        tap(a,"p43.performance.return");XCTAssertEqual(see(a,"p43.task.s07a").label,originalTitle)
        XCTAssertFalse(el(a,"p43.performance").exists)
        XCTAssertEqual(see(a,"p43.mediaStatus").label,"轮到你了 · 麦克风关闭");noKey(a)
        tap(a,"p43.help");tap(a,"p43.help.say");tap(a,"p43.help.example")
        _=reveal(a,"p43.line.Q14")
        let close=see(a,"p43.sheet.close")
        XCTAssertTrue(close.isHittable);XCTAssertTrue(a.frame.contains(CGPoint(x:close.frame.midX,y:close.frame.midY)))
        snap(a,"P43-LargeHelp");tap(a,"p43.sheet.close");see(a,"p43.task.s07a")
        tap(a,"p43.end");see(a,"p43.recap")
        XCTAssertFalse(a.staticTexts.containing(NSPredicate(format:"label CONTAINS %@","找到了杯子")).firstMatch.exists)
    }
}
