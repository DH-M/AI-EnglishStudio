import XCTest
@testable import EnglishStudioSpike

final class P43SemanticTests: XCTestCase {
    private func start(_ action: P43Action = .startFree(topic:nil,start:0),
                       _ layout: P43LayoutID = .morning) -> P43Lesson {
        let mode: P43Mode
        if case .startFree = action { mode = .free } else { mode = .guided }
        var lesson = P43Lesson(mode:mode,layout:layout,source:"hub",available:Set(P43Content.clips.keys))
        lesson.send(action)
        lesson.send(.enterVoice)
        return lesson
    }

    private func hear(_ s: String, _ l: P43Lesson, _ item: String? = nil,
                      teacher: Bool = false, plan: String? = nil) -> P43Reply {
        P43Semantics.resolve(s, lesson:l, referent:item, teacher:teacher, plan:plan)
    }

    func testBlindOrderCorrectionNegationAndEllipsis() {
        let l = start()
        let first = hear("Where’s my book?",l)
        XCTAssertEqual(first.lineIDs,["Q10"])
        let second = hear("And my cup?",l,first.referent)
        XCTAssertEqual(second.lineIDs,["Q11"])
        XCTAssertEqual(hear("Is it on the desk?",l,first.referent).lineIDs,["Q17","Q10"])
        XCTAssertEqual(hear("Is it on the desk?",l,second.referent).lineIDs,["Q16","Q11"])
        XCTAssertEqual(hear("Isn’t it under the desk?",l,"cup").lineIDs,["Q17","Q11"])
        XCTAssertEqual(hear("Not the cup, the book.",l,"cup").lineIDs,["Q10"])
        XCTAssertEqual(hear("No, I meant the book.",l,"cup").lineIDs,["Q10"])
        XCTAssertEqual(hear("I can’t find my book.",l).lineIDs,["Q10"])
        XCTAssertEqual(hear("Has anybody seen my mug lately?",l).lineIDs,["Q11"])
        XCTAssertEqual(hear("Book?",l,"cup").lineIDs,["Q10"])
        XCTAssertTrue(hear("Book?",l).lineIDs.isEmpty)
        XCTAssertEqual(hear("It on chair",l,"book").lineIDs,["E12"])
        XCTAssertTrue(hear("It’s there.",l,"book").lineIDs.isEmpty)
        XCTAssertTrue(hear("The book is under the desk.",l).text.hasPrefix("Let’s look again"))
        XCTAssertTrue(hear("Move the chair.",l).text.contains("can’t"))
        XCTAssertNil(hear("How about the cup or the book?",l).referent)
        let cup = hear("I drink from this cup.",l)
        for drink in ["Water","Tea"] {
            let follow = P43Semantics.resolve(drink,lesson:l,referent:cup.referent,teacher:false,prior:cup.text)
            XCTAssertTrue(follow.text.contains(drink.lowercased()))
            XCTAssertTrue(follow.lineIDs.isEmpty)
        }
        XCTAssertTrue(P43Semantics.resolve("Yes",lesson:l,referent:"cup",teacher:false,prior:cup.text).lineIDs.isEmpty)
        XCTAssertEqual(P43Semantics.resolve("Yes",lesson:l,referent:"book",teacher:false,prior:hear("Book?",l).text).lineIDs,["Q10"])
        XCTAssertNil(hear("这样说可以吗",l,"book").referent)
    }

    func testSixLayoutsAndMissingObjects() {
        var l = start()
        let cases: [(P43LayoutID, String, String)] = [
            (.morning,"picture","E06"),(.afternoon,"book","Q12"),(.afternoon,"cup","Q10"),
            (.underDesk,"cup","Q12"),(.underDesk,"book","Q10"),(.writing,"pen","Q11"),
            (.writing,"notebook","Q10"),(.school,"bag","Q10"),(.school,"pencil","Q11"),
            (.evening,"lamp","Q11"),(.evening,"clock","D16")
        ]
        for (layout,object,line) in cases {
            l.send(.changeLayout(layout))
            XCTAssertEqual(hear("Where is my \(object)?",l).lineIDs,[line])
            XCTAssertNil(hear("Where is it?",l).referent)
        }
        XCTAssertTrue(hear("Where is the picture?",l).lineIDs.isEmpty)
        XCTAssertNil(hear("Where is it?",l,"cup").referent)
    }

    func testHelpBoundariesAndCommands() throws {
        var l = start(.startStory(.s07d))
        let scope = l.scope
        XCTAssertEqual(hear("It’s on the …",l).command,.review)
        XCTAssertEqual(hear("等一下，让我想想",l).command,.wait)
        XCTAssertEqual(hear("明白了，你先退下",l,teacher:true).command,.dismiss)
        XCTAssertEqual(hear("怎么说‘你先退下’？",l,teacher:true).command,.reply)
        XCTAssertEqual(hear("How do I say 书桌 in English?",l).command,.teacher)
        XCTAssertEqual(hear("Can I say ‘at the chair’?",l).command,.teacher)
        XCTAssertEqual(hear("Can you help me find my book?",start()).lineIDs,["Q10"])
        let word = hear("老师，书桌怎么说？",l,teacher:true)
        XCTAssertEqual(word.lineIDs,["W03"])
        XCTAssertEqual(word.text,"Desk.")
        let shown = try XCTUnwrap(word.event)
        l.send(.voice(shown,scope))
        XCTAssertEqual(l.facts.last?.helpKind,"word")
        XCTAssertFalse(l.alreadyRevealed)
        XCTAssertEqual(l.scope,scope)
        XCTAssertEqual(l.objectID,"cup")
        let example = try XCTUnwrap(hear("想听整句",l,teacher:true).event)
        l.send(.voice(example,scope))
        l.send(.retry)
        XCTAssertTrue(l.alreadyRevealed)
        XCTAssertNotEqual(l.scope,scope)
    }

    func testGuidedSpeechRequiresFactsAndFreshScope() throws {
        var l = start(.startStory(.s06a))
        for (text,node) in [("A cup.",P43Node.s06b),("I see a cup.",.s06Transfer),("A book.",.s07a)] {
            XCTAssertNil(hear("...",l).event)
            let reply = hear(text,l)
            l.send(.voice(try XCTUnwrap(reply.event),l.scope))
            XCTAssertEqual(l.node,node)
            if node == .s06b {
                XCTAssertTrue(l.alreadyRevealed)
                XCTAssertEqual(l.facts.last?.scope,l.scope)
                XCTAssertEqual(l.facts.last?.lineID,"E01")
            }
        }
        XCTAssertNil(hear("I found it!",l).event)
        XCTAssertNil(hear("I found it!",l).referent)
        XCTAssertNil(hear("Here.",l).referent)
        l.send(.find("book"))
        XCTAssertFalse(l.found)
        l.send(.find("cup"))
        l.send(.enterVoice)
        XCTAssertTrue(l.found)
        XCTAssertNil(hear("Desk.",l).event)
        for prompt in ["Where is my cup?", "Not under the desk.", "It's not under the desk.", "Is it on the desk?", "A dog is on the desk."] {
            let reply = hear(prompt,l)
            XCTAssertNil(reply.event)
            XCTAssertTrue(reply.lineIDs.isEmpty)
            XCTAssertFalse(reply.text.contains("on the desk"))
        }
        XCTAssertNil(hear("It’s under the desk.",l).event)
        let scope = l.scope
        let reply = hear("On the desk.",l)
        XCTAssertEqual(reply.lineIDs,["Q04","Q06"])
        let action = P43Action.voice(try XCTUnwrap(reply.event),scope)
        l.send(action)
        XCTAssertEqual(l.node,.s07f)
        XCTAssertTrue(l.send(action).isEmpty)
        XCTAssertNil(l.active)
        let welcome = try XCTUnwrap(hear("You’re welcome.",l).event)
        l.send(.voice(welcome,l.scope))
        XCTAssertEqual(l.node,.s08a)
        XCTAssertFalse(l.facts.contains(where:{$0.kind == "selfReport"}))
        let skipped = start(.startStory(.s07d))
        XCTAssertEqual(hear("It on desk",skipped).lineIDs,["Q08"])
    }

    func testTaughtQuestionAndOfflineIntentRemainDistinct() throws {
        var l = start(.startStory(.s08a),.afternoon)
        XCTAssertNil(hear("Where’s my cup?",l).event)
        XCTAssertNil(hear("I see my book.",l).event)
        for statement in ["My book is on the chair.", "The book is under the desk.", "It is under the desk.",
                          "I have seen my book.", "I can find my book."] {
            let reply = hear(statement,l)
            XCTAssertNil(reply.event)
            XCTAssertTrue(reply.lineIDs.isEmpty)
        }
        let asked = hear("My book?",l)
        XCTAssertEqual(asked.lineIDs,["Q12"])
        l.send(.voice(try XCTUnwrap(asked.event),l.scope))
        XCTAssertEqual(l.node,.s08b)
        XCTAssertEqual(l.confirmedLocationReply,"Q12")
        XCTAssertFalse(l.facts.contains(where:{$0.kind == "intentConfirmed"}))
        let snapshot = try XCTUnwrap(l.snapshot)
        XCTAssertTrue(P43Content.canRestore(snapshot))
        var restored = start(.startStory(.s08a))
        restored.send(.restoreStory(snapshot))
        XCTAssertEqual(restored.node,.s08b)
        XCTAssertNil(restored.active)
        XCTAssertEqual(hear("Thanks, Sam.",restored).lineIDs,["Q07"])
        var free = start(.startFree(topic:"F04",start:0))
        free.send(.setStyle(.rehearsal))
        free.send(.propose(.location("cup")))
        XCTAssertNotNil(free.pendingIntent)
        free.send(.enterVoice)
        free.send(.confirm)
        XCTAssertNil(free.active)
        XCTAssertNil(free.pendingIntent)
    }

    func testAllExercisesAndTopics() {
        let exercises = [
            "A cup.", "A book.", "I see a desk.", "I sit on the chair.", "Light comes through the window.",
            "On the wall.", "A book and a cup.", "I write with a pen.", "Here!", "On the desk.",
            "On the chair.", "Under the desk.", "Here it is.", "Under the desk.", "On the desk.",
            "You’re welcome.", "Where’s my book?", "My cup?", "Help, please.", "On the chair?",
            "On the desk?", "Again, please.", "Where’s my notebook?", "Thanks."
        ]
        XCTAssertEqual(exercises.count,P43Content.exercises.count)
        for (g,s) in zip(P43Content.exercises,exercises) {
            let l = start(.startExercise(g.id))
            let reply = hear(s,l)
            XCTAssertFalse(reply.needsAI,g.id)
            XCTAssertEqual(reply.command,g.id == "G22" ? .repeatLast : .reply,g.id)
            XCTAssertNil(reply.event,g.id)
            XCTAssertFalse(l.found)
        }
        let topics = ["Welcome to my room.","I drink from this cup.","The book is on the chair.",
                      "Where is the cup?","Can you help me find my book?","I lost my book. Can you see it?"]
        for (topic,s) in zip(P43Content.topics,topics) {
            let l = start(.startFree(topic:topic.id,start:0))
            let reply = hear(s,l)
            XCTAssertFalse(reply.needsAI,topic.id)
            XCTAssertFalse(reply.text.isEmpty)
        }
        let story = start(.startFree(topic:"F06",start:0))
        let read = hear("I put my book on the chair. Then I read it.",story)
        XCTAssertTrue(read.text.contains("read"))
        XCTAssertEqual(read.referent,"book")
        let pair = hear("I had a cup. Then I went to get a book.",story)
        XCTAssertTrue(pair.text.contains("cup"))
        XCTAssertFalse(pair.needsAI)
        XCTAssertNil(pair.event)
        XCTAssertTrue(hear("Please put the cup on the chair.",story).text.contains("can’t"))
        let comparison = start(.startFree(topic:"F03",start:2))
        let places = hear("The cup is on the desk. The book is on the chair.",comparison)
        XCTAssertEqual(places.lineIDs,["E10","E12"])
        XCTAssertEqual(places.referent,"book")
        XCTAssertEqual(hear("My book on chair and my cup on desk",comparison).lineIDs,["E12","E10"])
        let mismatch = hear("The cup is on the desk and the book is under the desk.",comparison)
        XCTAssertEqual(mismatch.text,"Let’s look again. The book is on the chair.")
        XCTAssertTrue(hear("The cup and the book are on the desk.",comparison).lineIDs.isEmpty)
        for (layout, line) in [(P43LayoutID.morning, "Q10"), (.afternoon, "Q12")] {
            let help = start(.startFree(topic:"F05",start:2),layout)
            let ask = hear("Can you help me?",help)
            XCTAssertEqual(ask.lineIDs,["Q15"])
            let answer = P43Semantics.resolve("My book.",lesson:help,referent:nil,teacher:false,prior:ask.text)
            XCTAssertEqual(answer.lineIDs,[line])
            XCTAssertTrue(hear("My book.",help).lineIDs.isEmpty)
        }
        let thanks = start(.startFree(topic:"F05",start:2))
        XCTAssertEqual(hear("There it is. Thanks, Sam.",thanks).lineIDs,["Q07"])
        XCTAssertTrue(hear("There it is.",thanks).lineIDs.isEmpty)
        XCTAssertTrue(hear("How do I say thanks?",thanks).lineIDs.isEmpty)
        var find = start(.startExercise("G13"))
        for phrase in ["Here it is.", "There it is!"] {
            let request = hear(phrase, find)
            XCTAssertEqual(request.command, .reply)
            XCTAssertEqual(request.text, "Can you point to it for me?")
            XCTAssertNil(request.event)
        }
        XCTAssertEqual(hear("The book is", find).command, .review)
        find.send(.find("cup"))
        XCTAssertTrue(hear("On the chair.",find).lineIDs.isEmpty)
        find.send(.find("book"))
        XCTAssertEqual(hear("On the chair.",find).lineIDs,["E12"])
        XCTAssertTrue(hear("It is under the desk.",find).text.contains("look again"))
        find.send(.retry)
        XCTAssertTrue(hear("On the chair.",find).lineIDs.isEmpty)
        let light = start(.startExercise("G05"))
        XCTAssertTrue(hear("The window.",light).text.contains("light comes through the window"))
        XCTAssertTrue(hear("Light comes through the window.",light).text.contains("light comes through the window"))
    }

    func testRejectsForeignPlansAndModelSideEffects() {
        let l = start()
        let text = "My book has vanished."
        let valid = #"{"intent":"locate","object":"book","place":"none"}"#
        XCTAssertTrue(hear(text,l).needsAI)
        XCTAssertEqual(hear(text,l,plan:valid).lineIDs,["Q10"])
        for bad in [
            #"{"intent":"locate","object":"cup","place":"none"}"#,
            #"{"intent":"check","object":"book","place":"under-desk"}"#,
            #"{"intent":"locate","object":"book","place":"none","score":2}"#,
            #"{"intent":"move","object":"book","place":"none"}"#,
            #"{"intent":"word","object":"book","place":"none"}"#,
            #"{"intent":"locate","object":"book","place":"none","object":"book"}"#,
            String(valid.dropLast()), valid + "book"
        ] {
            let result = hear(text,l,plan:bad)
            XCTAssertTrue(result.lineIDs.isEmpty)
            XCTAssertNil(result.referent)
            XCTAssertNil(result.event)
        }
        let recall = start(.startStory(.s07d))
        XCTAssertTrue(hear(text,recall,plan:valid).lineIDs.isEmpty)
        XCTAssertNil(hear(text,start(.startStory(.s08a)),plan:valid).event)
    }

    func testObjectPreviewPairAndFind() {
        var l = start(.startExercise("G07"))
        let scope = l.scope
        l.send(.selectPair(["cup","cup"],scope))
        XCTAssertTrue(l.pairObjects.isEmpty)
        l.send(.selectPair(["book","cup"],scope))
        XCTAssertEqual(l.pairObjects,["book","cup"])
        XCTAssertTrue(l.send(.selectPair(["book","cup"],scope)).isEmpty)
        for id in ["G09","G13"] {
            l.send(.startExercise(id))
            l.send(.enterVoice)
            let item = id == "G09" ? "cup" : "book"
            l.send(.find(item))
            l.send(.find(item))
            XCTAssertEqual(l.facts.filter{$0.kind == "foundObject"}.count,1)
        }
        l = start(.startStory(.s07a))
        l.send(.find("cup"))
        l.send(.continueStep)
        while let play = l.active {
            l.send(.playbackStarted(play.id))
            l.send(.playbackCompleted(play.id))
        }
        let frozen = l.scope
        let caption = l.display
        XCTAssertEqual(caption?.lineID,"Q06")
        for item in ["desk","cup","cup"] {
            l.send(.previewWord(item,frozen))
            XCTAssertEqual(l.visibleLineID,P43Content.words[item])
            XCTAssertEqual(l.scope,frozen)
        }
        l.send(.closeHelp)
        XCTAssertEqual(l.display,caption)
        XCTAssertEqual(l.node,.s07f)
        XCTAssertEqual(l.scope,frozen)
    }
}
