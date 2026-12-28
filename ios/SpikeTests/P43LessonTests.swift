import Foundation
import XCTest
@testable import EnglishStudioSpike

final class P43LessonTests:XCTestCase {
    private let all = Set(P43Content.clips.keys)
    private func lesson(_ mode:P43Mode = .guided,layout:P43LayoutID = .morning)->P43Lesson {
        P43Lesson(mode:mode,layout:layout,source:"hub",available:all)
    }
    @discardableResult private func finishSound(_ l:inout P43Lesson,file:StaticString=#filePath,line:UInt=#line)->String? {
        guard let p=l.active else{XCTFail("No issued sound",file:file,line:line);return nil}
        l.send(.playbackStarted(p.id));l.send(.playbackCompleted(p.id));return p.lineID
    }
    private func noReply(_ l:P43Lesson)->Bool {l.active?.role != "Sam" || l.facts.filter{$0.kind=="intentConfirmed"}.isEmpty}
    func testStoryFindSkipAndFeedbackRequireNaturalCompletion() {
        var l=lesson();l.send(.startStory(.s06a));XCTAssertEqual(finishSound(&l),"P01")
        l.send(.continueStep);XCTAssertEqual(finishSound(&l),"E01")
        l.send(.continueStep);XCTAssertEqual(finishSound(&l),"Q01");XCTAssertFalse(l.alreadyRevealed)
        l.send(.continueStep);XCTAssertEqual(l.node,.s07a);l.send(.find("desk"));XCTAssertFalse(l.found);XCTAssertEqual(l.node,.s07a)
        l.send(.find("cup"));XCTAssertEqual(l.node,.s07d);XCTAssertTrue(l.found);XCTAssertEqual(finishSound(&l),"Q05")
        XCTAssertEqual(l.node,.s07d);l.send(.selfReport);XCTAssertEqual(l.active?.lineID,"Q04")
        let receipt=l.active!.id;l.send(.playbackCompleted(receipt));XCTAssertEqual(l.node,.s07c) // never started
        l.send(.playbackStarted(receipt));l.send(.playbackCompleted(receipt));XCTAssertEqual(l.node,.s07f)
        l.send(.playbackCompleted(receipt));XCTAssertEqual(finishSound(&l),"Q06");l.send(.continueStep);XCTAssertEqual(l.node,.s08a)
        var skip=lesson();skip.send(.startStory(.s07a));skip.send(.skippedLine);XCTAssertFalse(skip.found);skip.send(.selfReport)
        XCTAssertEqual(skip.node,.s08a);XCTAssertEqual(skip.active?.lineID,"Q08");XCTAssertFalse(skip.facts.contains{$0.kind=="foundObject"})
        var act=lesson();act.send(.startStory(.s07a));act.send(.skippedAct);XCTAssertEqual(act.node,.s08a)
        act.send(.skippedAct);XCTAssertEqual(act.node,.recap);XCTAssertFalse(act.facts.contains{$0.kind=="selfReport"})
    }
    func testWordHelpKeepsAttemptAndRevealsOnlyPresentedScope() {
        var l=lesson();l.send(.startStory(.s07d));XCTAssertEqual(finishSound(&l),"Q05")
        let saved=l.scope;l.send(.openHelp);XCTAssertNil(l.active);l.send(.selectObject("desk"))
        XCTAssertEqual(l.active?.lineID,"W03");XCTAssertFalse(l.display?.reveals ?? true);XCTAssertEqual(l.objectID,"cup");XCTAssertEqual(l.scope,saved)
        let wordID=l.active!.id;l.send(.closeHelp);l.send(.playbackCompleted(wordID));XCTAssertNil(l.active)
        XCTAssertFalse(l.facts.contains{$0.kind=="helpPresented"})
        l.send(.openHelp);l.send(.help(.translation,object:nil));XCTAssertNil(l.active);l.send(.presented(l.display!.id))
        XCTAssertFalse(l.alreadyRevealed);l.send(.help(.word,object:"desk"));XCTAssertEqual(finishSound(&l),"W03")
        XCTAssertTrue(l.facts.contains{$0.helpKind=="word" && $0.objectID=="desk" && $0.kind=="helpPresented"})
        l.send(.closeHelp);XCTAssertEqual(l.scope,saved);XCTAssertNil(l.display)
        l.send(.openHelp);l.send(.help(.example,object:nil));XCTAssertEqual(l.active?.lineID,"Q11");let id=l.display!.id
        l.send(.presented(id));l.send(.presented(id));XCTAssertEqual(l.facts.filter{$0.phase=="shown" && $0.helpKind=="example"}.count,1)
        l.send(.closeHelp);l.send(.hideExample);XCTAssertTrue(l.alreadyRevealed)
        l.send(.setStrength(.independent));XCTAssertEqual(l.attemptID,saved.attemptID)
        l.send(.retry);XCTAssertNotEqual(l.attemptID,saved.attemptID);XCTAssertTrue(l.alreadyRevealed);XCTAssertNil(l.active)
        l.send(.selfReport);XCTAssertEqual(l.node,.s08a);XCTAssertFalse(l.alreadyRevealed)
    }
    func testRoleRequiresFreshExplicitIntentAndActualLayout() {
        var l=lesson(layout:.afternoon);l.send(.startStory(.s08a));_ = finishSound(&l)
        l.send(.playDemo("Q09"));_ = finishSound(&l)
        let clip=UUID();l.send(.clipSaved(clip,l.scope));l.send(.clipHeard(clip,l.scope))
        let audition=UUID();l.send(.linkedExample("Q09",l.scope,"started",audition));l.send(.linkedExample("Q09",l.scope,"completed",audition))
        l.send(.linkedExample("Q09",l.scope,"completed",audition));XCTAssertEqual(l.facts.filter{$0.kind=="linkedExample" && $0.phase=="completed"}.count,1)
        l.send(.selfReport)
        XCTAssertEqual(l.node,.s08a);XCTAssertFalse(l.facts.contains{$0.kind=="intentConfirmed"})
        l.send(.propose(.location("book")));XCTAssertNil(l.active);l.send(.confirm);XCTAssertEqual(l.active?.lineID,"Q12")
        let first=l.active!.id;l.send(.confirm);XCTAssertEqual(l.active?.id,first);XCTAssertEqual(l.facts.filter{$0.kind=="intentConfirmed"}.count,1)
        let point=l.snapshot!;var restored=lesson();restored.send(.restoreStory(point))
        XCTAssertEqual(restored.node,.s08b);XCTAssertNil(restored.active);XCTAssertTrue(restored.canReplay)
        restored.send(.repeatLast);XCTAssertEqual(finishSound(&restored),"Q12");XCTAssertEqual(restored.facts.filter{$0.kind=="intentConfirmed"}.count,1)
        let forged=P43Snapshot(edition:point.edition,sessionID:point.sessionID,attemptID:point.attemptID,node:.s08b,exerciseID:nil,layout:point.layout,layoutRevision:point.layoutRevision,objectID:"book",found:point.found,strength:point.strength,source:point.source,facts:point.facts.filter{$0.kind != "intentConfirmed"})
        var unconfirmed=lesson();unconfirmed.send(.restoreStory(forged));unconfirmed.send(.repeatLast);XCTAssertEqual(unconfirmed.node,.landing);XCTAssertNil(unconfirmed.active)
        l.send(.interrupt);XCTAssertNil(l.active);l.send(.repeatLast);XCTAssertEqual(l.active?.lineID,"Q12")
        _=finishSound(&l);l.send(.find("book"));XCTAssertEqual(l.node,.s08Thanks);XCTAssertNil(l.active)
        l.send(.propose(.thank));l.send(.confirm);XCTAssertEqual(finishSound(&l),"Q07")
        var f=lesson(.free);f.send(.startFree(topic:"F04",start:1));f.send(.setStyle(.rehearsal))
        f.send(.propose(.location("book")));f.send(.confirm);XCTAssertEqual(finishSound(&f),"Q10")
        f.send(.propose(.location("cup")));f.send(.confirm);XCTAssertEqual(finishSound(&f),"Q11")
        f.send(.propose(.location("book")));f.send(.changeLayout(.afternoon));f.send(.confirm);f.send(.repeatLast)
        XCTAssertNil(f.active);f.send(.propose(.confirmLocation("cup","on-desk")));f.send(.confirm)
        XCTAssertEqual(finishSound(&f),"Q17");XCTAssertEqual(finishSound(&f),"Q10")
    }
    func testFreeChoiceInspirationAndNoImplicitReply() {
        // Only a matching, actually exposed book-card line can transfer to its first free attempt.
        var card=P43Lesson(mode:.free,layout:.morning,source:"card",available:all)
        card.send(.startFree(topic:"F02",start:0));card.send(.selectObject("book"))
        let bookScope=card.scope
        XCTAssertTrue(card.send(.carryRevealedLine("E01")).isEmpty)
        XCTAssertFalse(card.facts.contains{$0.kind=="entryExposure"})
        card.send(.carryRevealedLine("E02"));card.send(.carryRevealedLine("E02"))
        let exposures=card.facts.filter{$0.kind=="entryExposure"}
        XCTAssertEqual(exposures.count,1);XCTAssertEqual(exposures.first?.scope,bookScope)
        XCTAssertEqual(exposures.first?.lineID,"E02");XCTAssertEqual(exposures.first?.objectID,"book")
        XCTAssertEqual(exposures.first?.phase,"shown");XCTAssertEqual(exposures.first?.revealed,true)
        XCTAssertNil(card.active)
        card.send(.selectObject("cup"));XCTAssertNotEqual(card.scope.attemptID,bookScope.attemptID)
        XCTAssertTrue(card.send(.carryRevealedLine("E02")).isEmpty)
        XCTAssertTrue(card.send(.carryRevealedLine("E01")).isEmpty)
        XCTAssertEqual(card.facts.filter{$0.kind=="entryExposure"}.count,1)
        var other=lesson(.free);other.send(.startFree(topic:"F02",start:0));other.send(.selectObject("book"))
        XCTAssertTrue(other.send(.carryRevealedLine("E02")).isEmpty)
        XCTAssertFalse(other.facts.contains{$0.kind=="entryExposure"})
        var f=lesson(.free);f.send(.startFree(topic:nil,start:0));XCTAssertNil(f.objectID)
        f.send(.finish);XCTAssertEqual(f.recap,["本次自练已结束。"])
        for t in P43Content.topics {
            for i in 0..<3 {
                f.send(.startFree(topic:t.id,start:i));XCTAssertEqual(f.topicID,t.id);XCTAssertNil(f.active)
                f.send(.setLength(.sequence));f.send(.setStyle(.inspiration));let first=f.directionText
                f.send(.inspire);XCTAssertNotEqual(f.directionText,first)
                f.send(.setStyle(.rehearsal));XCTAssertEqual(f.style == .rehearsal,t.canRehearse)
                f.send(.finish);XCTAssertEqual(f.node,.recap)
            }
        }
        f.send(.startFree(topic:"F05",start:0));f.send(.setStyle(.rehearsal));f.send(.selfReport)
        XCTAssertNil(f.active);f.send(.propose(.requestHelp));f.send(.confirm);XCTAssertEqual(finishSound(&f),"Q15");f.send(.openHelp);f.send(.help(.translation,object:nil));XCTAssertEqual(f.display?.lineID,"Q15");XCTAssertNil(f.active);f.send(.help(.question,object:nil));XCTAssertEqual(finishSound(&f),"Q15");f.send(.closeHelp)
        f.send(.propose(.location("notebook")));f.send(.confirm);XCTAssertNil(f.active)
        f.send(.changeLayout(.writing));f.send(.propose(.location("notebook")));f.send(.confirm);XCTAssertEqual(finishSound(&f),"Q10")
        let session=f.sessionID;f.send(.startFree(topic:"F01",start:2));XCTAssertEqual(f.sessionID,session)
        f.send(.repeatLast);XCTAssertNil(f.active);XCTAssertEqual(f.style,.solo)
    }
    func testListenOnlyFreezesAndMergesOnlyPlayedDemonstration() {
        var l=lesson();l.send(.startStory(.s07a));let start=l.scope;l.send(.beginListenOnly)
        XCTAssertNil(l.active);XCTAssertTrue(l.listenOnly);l.send(.playPerformance);XCTAssertEqual(finishSound(&l),"Q03")
        let second=l.active!;l.send(.endListenOnly);XCTAssertEqual(l.scope,start);l.send(.playbackCompleted(second.id))
        XCTAssertNil(l.active);XCTAssertEqual(l.facts.filter{$0.kind=="performance" && $0.phase=="completed"}.count,1)
        XCTAssertFalse(l.facts.contains{$0.kind=="selfReport" || $0.kind=="intentConfirmed" || $0.kind=="foundObject" || $0.revealed})
        l.send(.beginListenOnly);l.send(.nextPerformance);l.send(.playPerformance);XCTAssertEqual(finishSound(&l),"Q08")
        XCTAssertEqual(finishSound(&l),"Q09");XCTAssertEqual(finishSound(&l),"Q10")
        l.send(.endListenOnly);XCTAssertEqual(l.scope,start);XCTAssertFalse(l.found);XCTAssertFalse(l.alreadyRevealed)
        l.send(.skippedAct);XCTAssertTrue(l.alreadyRevealed);XCTAssertEqual(l.node,.s08a)
        XCTAssertFalse(l.facts.contains{$0.kind=="foundObject" || $0.kind=="intentConfirmed"})
    }
    func testStalePlaybackCannotAdvanceOrReviveInterruptedPage() {
        var l=lesson();l.send(.startStory(.s07a));l.send(.find("cup"));l.send(.continueStep)
        let issued=l.active!;l.send(.playbackStarted(issued.id));l.send(.interrupt);l.send(.playbackCompleted(issued.id))
        XCTAssertEqual(l.node,.s07c);XCTAssertNil(l.active);XCTAssertFalse(l.facts.contains{$0.lineID=="Q04" && $0.phase=="completed"})
        l.send(.continueStep);XCTAssertEqual(finishSound(&l),"Q04");XCTAssertEqual(l.active?.lineID,"Q06");let old=l.scope;l.send(.leave)
        l.send(.clipSaved(UUID(),old));l.send(.playbackStarted(issued.id));XCTAssertNil(l.active);XCTAssertFalse(l.facts.contains{$0.kind=="clipSaved"})
    }
    func testSnapshotsBookmarksAndFactualRecapDoNotInferSpeech() throws {
        var l=lesson();l.send(.startStory(.s07d));let initial=l.scope;let clipA=UUID(),clipB=UUID()
        l.send(.clipSaved(clipA,initial));l.send(.clipSaved(clipA,initial));l.send(.clipSaved(clipB,initial));l.send(.clipHeard(clipB,initial))
        XCTAssertEqual(l.facts.filter{$0.kind=="clipSaved"}.count,2);XCTAssertFalse(l.facts.contains{$0.kind=="selfReport"})
        let point=try XCTUnwrap(l.snapshot)
        let recovered=try JSONDecoder().decode(P43Snapshot.self,from:JSONEncoder().encode(point))
        XCTAssertTrue(P43Content.canRestore(recovered));var r=lesson();r.send(.restoreStory(recovered))
        XCTAssertEqual(r.sessionID,initial.sessionID);XCTAssertEqual(r.attemptID,initial.attemptID);XCTAssertNotEqual(r.pageID,initial.pageID)
        XCTAssertNil(r.pendingIntent);XCTAssertNil(r.active)
        let verified=r.facts.filter{["clipHeard","clipSaved"].contains($0.kind)}
        XCTAssertTrue(r.reconcileMediaFacts(verified));XCTAssertTrue(r.reconcileMediaFacts(verified))
        XCTAssertEqual(r.facts.filter{$0.kind=="clipSaved"}.count,2)
        r.send(.retry);r.send(.clipHeard(clipB,r.scope))
        XCTAssertEqual(r.facts.last?.scope.attemptID,initial.attemptID)
        let stale=r.scope;r.send(.finish);let terminalScope=r.scope
        XCTAssertTrue(r.send(.clipHeard(clipB,stale)).isEmpty)
        r.send(.clipHeard(clipB,terminalScope));XCTAssertEqual(r.facts.last?.scope.attemptID,initial.attemptID)
        // Read-back from the authoritative completed delete has no playable reference;
        // attempts to play or add a stale clip-based fact must fail closed.
        let stripped=verified.map{ f in P43Fact(id:f.id,scope:f.scope,activityID:f.activityID,source:f.source,kind:f.kind,phase:f.phase,objectID:f.objectID,lineID:f.lineID,helpKind:f.helpKind,clipRef:nil,revealed:f.revealed,knowledgeIDs:f.knowledgeIDs,dimensions:f.dimensions,occurredAtUTC:f.occurredAtUTC,learningDay:f.learningDay) }
        XCTAssertTrue(r.reconcileMediaFacts(stripped));XCTAssertTrue(r.send(.clipHeard(clipB,terminalScope)).isEmpty)
        r.send(.finish)
        XCTAssertEqual(r.facts.filter{$0.kind=="sessionEnded"}.count,1);XCTAssertTrue(r.recap.joined().contains("2 段"))
        var f=lesson(.free);f.send(.startFree(topic:"F04",start:2));f.send(.selectObject("cup"));let terminal=f.send(.finish);XCTAssertFalse(terminal.contains{if case .checkpoint=$0{return true};return false})
        guard let firstBookmark=f.send(.saveBookmark).first,case let .bookmark(b) = firstBookmark,let bookmark=b else{return XCTFail("explicit bookmark was not persisted")}
        XCTAssertTrue(P43Content.canRestore(bookmark));var new=lesson(.free);new.send(.restoreBookmark(bookmark))
        XCTAssertEqual(new.objectID,"cup");XCTAssertEqual(new.startIndex,2);XCTAssertNil(new.active);XCTAssertNil(new.pendingIntent)
        XCTAssertTrue(new.facts.isEmpty);XCTAssertNil(new.snapshot);
        new.send(.setStyle(.inspiration));for _ in 0..<4 {new.send(.inspire)}
        let savedDirection=new.directionText
        guard let anotherBookmark=new.send(.saveBookmark).first,case let .bookmark(saved) = anotherBookmark,let savedBook=saved else{return XCTFail("No topic bookmark")}
        XCTAssertGreaterThan(savedBook.direction,2);var again=lesson(.free);again.send(.restoreBookmark(savedBook));XCTAssertEqual(again.directionText,savedDirection)
        again.send(.setStyle(.solo));again.send(.nextSentence);XCTAssertFalse((again.directionText ?? "").isEmpty);XCTAssertNotEqual(new.sessionID,initial.sessionID)
    }
    func testContentAndUnavailableVariantsAreBoundToScene() {
        XCTAssertEqual(Set(P43Content.exercises.map(\.key)).count,24)
        XCTAssertEqual(P43Content.topics.flatMap(\.starts).count,18)
        XCTAssertEqual(P43Content.expressions.count,12);XCTAssertEqual(P43Content.patterns.count,16)
        let cards=["pen","notebook","bag","pencil","lamp","clock"].compactMap(P43Content.wordCard)
        XCTAssertEqual(cards.count,6)
        for c in cards {XCTAssertEqual(c.phrases.count,2);XCTAssertEqual(P43Content.clips[c.exampleID ?? ""]?.english,c.englishExample)}
        var g=lesson();g.send(.startExercise("G10"));g.send(.selectObject("book"));XCTAssertTrue(g.publicPrompt.contains("书"));XCTAssertFalse(g.publicPrompt.contains("杯子"));XCTAssertEqual(g.exampleID,"Q10")
        g.send(.startExercise("G13"));g.send(.selectObject("cup"));XCTAssertEqual(g.questionID,"Q03");XCTAssertFalse(g.publicTitle.contains("找书"))
        g.send(.startExercise("G07"));g.send(.selectObject("desk"));g.send(.selectObject("chair"));XCTAssertEqual(g.pairObjects,["desk","chair"]);XCTAssertFalse(g.demoIDs.contains("E07"));g.send(.selectObject("desk"));XCTAssertEqual(g.pairObjects,["chair"])
        var solo=lesson(.free);solo.send(.startFree(topic:"F02",start:0));solo.send(.selectObject("book"));XCTAssertEqual(solo.demoIDs,["E02"]);solo.send(.selectObject("window"));XCTAssertEqual(solo.demoIDs,["W05"])
        solo.send(.startFree(topic:"F02",start:1));solo.send(.selectObject("book"));XCTAssertTrue(solo.demoIDs.isEmpty)
        solo.send(.startFree(topic:"F06",start:0));XCTAssertNil(solo.starterID);XCTAssertNil(solo.phraseID);solo.send(.openHelp);solo.send(.help(.starter,object:nil));XCTAssertNil(solo.active);XCTAssertNil(solo.display)
        solo.send(.help(.phrase,object:nil));XCTAssertNil(solo.active);XCTAssertNil(solo.display)
        var tagged=lesson();tagged.send(.startStory(.s07d));_=finishSound(&tagged)
        tagged.send(.repeatLast);_=finishSound(&tagged);tagged.send(.repeatLast);_=finishSound(&tagged)
        tagged.send(.openHelp);tagged.send(.help(.word,object:"desk"));_=finishSound(&tagged);tagged.send(.closeHelp)
        XCTAssertTrue(tagged.facts.contains{ $0.lineID=="W03" && $0.phase=="completed" && $0.knowledgeIDs==["word-desk"] && $0.dimensions==["listeningComprehension"] })
        tagged.send(.openHelp);tagged.send(.help(.phrase,object:nil));_=finishSound(&tagged);tagged.send(.closeHelp);tagged.send(.finish)
        XCTAssertTrue(tagged.recap.joined().contains("2 次问题"));XCTAssertTrue(tagged.recap.joined().contains("1 次表达示范"));XCTAssertFalse(tagged.recap.joined().contains("独立完成"))
        var untargeted=lesson(.free);untargeted.send(.startFree(topic:nil,start:0));untargeted.send(.selfReport)
        XCTAssertTrue(untargeted.facts.allSatisfy{$0.knowledgeIDs.isEmpty && $0.dimensions.isEmpty})
        XCTAssertEqual(P43Content.clips.count,88);XCTAssertEqual(P43Content.clips["Q04"]?.english,"Oh, there it is!")
        XCTAssertEqual(P43Content.clips["Q18"]?.english,"There it is!")
        XCTAssertEqual(P43Content.short("cup",in:.underDesk),"P07");XCTAssertEqual(P43Content.answer("book",in:.underDesk),"Q10")
        XCTAssertNil(P43Content.answer("notebook",in:.morning));XCTAssertEqual(P43Content.answer("notebook",in:.writing),"Q10")
        XCTAssertEqual(P43Content.subject("clock",in:.evening),"D16");XCTAssertNil(P43Content.place(of:"bag",in:.evening))
        var l=P43Lesson(mode:.guided,source:"hub",available:all.subtracting(["Q10"]))
        l.send(.startExercise("G17"));XCTAssertEqual(l.node,.landing);XCTAssertNil(l.active)
        var f=P43Lesson(mode:.free,source:"hub",available:all.subtracting(["Q11"]))
        f.send(.startFree(topic:"F04",start:0));f.send(.setStyle(.rehearsal));f.send(.propose(.location("cup")));f.send(.confirm)
        XCTAssertNil(f.active);XCTAssertFalse(f.facts.contains{$0.kind=="intentConfirmed"})
    }
}
