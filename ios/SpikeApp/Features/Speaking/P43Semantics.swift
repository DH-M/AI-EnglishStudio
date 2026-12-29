import Foundation

enum P43Command: Equatable {
    case reply, wait, pause, stop, repeatLast, teacher, dismiss, review, clarifyRole
}

/// No transcript, recognition confidence, or generated text is a lesson event.
enum P43VoiceEvent: Equatable {
    case named(String), located(String, String), acknowledged, asked
    case hint(P43Help, String?, String?)
}

struct P43Reply: Equatable {
    let text: String
    let lineIDs: [String]
    let referent: String?
    let command: P43Command
    let needsAI: Bool
    let event: P43VoiceEvent?

    init(_ text: String = "", lines: [String] = [], object: String? = nil,
         command: P43Command = .reply, needsAI: Bool = false, event: P43VoiceEvent? = nil) {
        self.text = text
        lineIDs = lines
        referent = object
        self.command = command
        self.needsAI = needsAI
        self.event = event
    }
}

struct P43Semantics {
    let lesson: P43Lesson
    let last: String?
    let prior: String?
    let input: P43Utterance

    static func resolve(_ text: String, lesson: P43Lesson, referent: String?,
                        teacher: Bool, plan: String? = nil, prior: String? = nil) -> P43Reply {
        guard lesson.performable, !lesson.listenOnly, !lesson.helpOpen,
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              text.utf8.count <= 4096 else { return P43Reply(command: .review) }
        let room = Self(lesson: lesson, last: referent.flatMap { lesson.availableObjects.contains($0) ? $0 : nil },
                        prior:prior, input: P43Utterance(text))
        let reply = room.interpret(teacher: teacher)
        guard reply.needsAI, let plan else { return reply }
        return room.validatedPlan(plan, teacher: teacher)
    }

    func clips(_ ids: [String], object: String? = nil, event: P43VoiceEvent? = nil,
               command: P43Command = .reply) -> P43Reply {
        let lines = ids.compactMap { P43Content.clips[$0]?.english }
        guard lines.count == ids.count, !lines.isEmpty else { return P43Reply("Could you say that again?") }
        return P43Reply(lines.joined(separator: " "), lines: ids.allSatisfy(lesson.available.contains) ? ids : [],
                        object: object, command: command, event: event)
    }

    var askTask: Bool {
        lesson.node == .s08a || ["G17","G18","G20","G21","G23"].contains(lesson.exerciseID ?? "")
    }
    var sayTask: Bool {
        lesson.node == .s07d || pointed || ["G06","G10","G11","G12","G14","G15"].contains(lesson.exerciseID ?? "")
    }
    private var pointed: Bool {
        guard ["G09","G13"].contains(lesson.exerciseID ?? "") else { return false }
        return lesson.facts.contains { $0.kind == "foundObject" && $0.scope == lesson.scope && $0.objectID == lesson.objectID }
    }
    var pointTask: Bool {
        lesson.node == .s07a || (["G09","G13"].contains(lesson.exerciseID ?? "") && !pointed)
    }
    var clarify: P43Reply { P43Reply("Which thing do you mean?") }

    private func interpret(teacher: Bool) -> P43Reply {
        let s = input.normal
        // Commands are whole utterances. Quoted examples never trigger a handoff.
        if !input.quoted {
            switch s {
            case "wait","hold on","wait a minute","one moment","give me a moment","let me think",
                 "wait let me think","等一下","让我想想","等一下 让我想想","等一下让我想想":
                return P43Reply(command: .wait)
            case "stop","stop everything","全部停止","全部结束","结束练习","先聊到这里":
                return P43Reply(command: .stop)
            case "pause","pause please","暂停","暂停一下":
                return P43Reply(command: .pause)
            case "again","again please","say that again","repeat","repeat please","can you say that again","再说一遍":
                return P43Reply(command: .repeatLast)
            case "退下","你先退下","明白了 你先退下","老师退下","老师 退下","结束求助","back to sam","dismiss teacher":
                if teacher { return P43Reply(command: .dismiss) }
            case "teacher","ask my teacher","ask the teacher","ask teacher","问老师","老师","老师帮我":
                if !teacher { return P43Reply(command: .teacher) }
            default: break
            }
        }
        if teacher || input.requestsLanguage { return explain(teacher: teacher) }
        if last == "cup", prior == "What do you drink from your cup?",
           let drink = ["water","tea","coffee","milk","juice","cocoa","soda"].first(where:{ input.any([$0]) }),
           !input.question, !input.negated, !input.requestsAction, !input.search {
            return P43Reply("When do you usually drink \(drink)?", object:"cup")
        }
        if input.requestsAction {
            return P43Reply("I can’t change anything here. We can talk about the room.")
        }
        if input.any(["if","imagine","suppose","pretend","would","could be","might be"]) {
            return P43Reply("Do you mean the picture, or an idea for a story?")
        }
        // These are complete pointing utterances. Only an actual hit can complete the task.
        if pointTask, ["here it is","there it is"].contains(s) {
            return P43Reply("Can you point to it for me?")
        }
        if ["the","a","is","on","under","my","and","to","i see","it s","it is","where s","where is"].contains(where: {
            s == $0 || s.hasSuffix(" " + $0)
        }) { return P43Reply(command: .review) }
        if lesson.topicID == "F06", input.any(["i","we"]), !input.search, !input.question,
           let subject = input.subjects.first, input.subjects.allSatisfy(lesson.availableObjects.contains) {
            // A first-person story is not a request to mutate the scene.
            if subject == "book", input.any(["read","reading"]) {
                return P43Reply("What did you read about in your book?", object:subject)
            }
            if input.subjects.count > 1 || input.any(["then","next","put","moved","later","after"]) {
                return P43Reply("Tell me more about the \(subject). What happened next?", object:subject)
            }
        }
        if !input.quoted, input.closesWithThanks {
            return clips(["Q07"], object: last)
        }
        if ["you re welcome","you are welcome","you re welcome sam","no problem","my pleasure","youre welcome"].contains(s) {
            if lesson.node == .s07f, lesson.found { return clips(["Q08"], event: .acknowledged) }
            return P43Reply("That’s kind of you.")
        }
        if ["one more question","can i ask another question"].contains(s) { return P43Reply("Of course. Go ahead!", object: last) }
        if ["help","help me","help please","can you help me","帮帮我"].contains(s) {
            if lesson.exerciseID == "G19" || lesson.topicID == "F05" { return clips(["Q15"]) }
            return P43Reply(command: .clarifyRole)
        }
        if input.any(["welcome","this is my room","come in","hello","hi"]), !input.search, input.place == nil {
            return P43Reply("Thanks for showing me your room! What can you see?")
        }
        if input.any(["there","over here","over there"]), input.subjects.isEmpty, !pointTask, input.place == nil {
            return P43Reply("Which place do you mean?", object: last)
        }

        let items = input.subjects
        if let missing = items.first(where: { !lesson.availableObjects.contains($0) }) {
            return P43Reply("I can’t see a \(missing) in this picture.")
        }
        if pointTask, items.count <= 1 {
            if let o = items.first, o != lesson.objectID {
                return P43Reply("I see the \(o). Can you show me what I asked for?")
            }
            if input.place != nil || !items.isEmpty || input.any(["here","found","there","it"]) {
                return P43Reply("Can you point to it for me?")
            }
        }
        if items.count > 1 {
            if lesson.node == .free, items.count == 2, let response = comparePlaces() {
                return response
            }
            if items.count == 2, input.any(["and"]), input.place == nil, !input.search {
                let pair = items.joined(separator: " and the ")
                return P43Reply("The \(pair)! Which one do you use more?")
            }
            return clarify
        }
        if input.ambiguousLocation { return P43Reply("Which place do you mean?", object: last) }
        let explicit = items.first
        let taskObject = sayTask || askTask ? lesson.objectID : nil
        let target = explicit ?? (input.place != nil || input.pronoun ? (last ?? taskObject) : nil)
        let node = lesson.node
        // In a recall exercise the learner supplies the location. Asking Sam,
        // guessing a landmark, or ruling out one place cannot reveal it.
        if sayTask, input.question || input.search || input.negated || input.correcting || input.place == nil && !input.bare {
            return P43Reply("Try describing the place, or ask your teacher for a hint.")
        }
        if let item = explicit, let expected = lesson.objectID, item != expected, sayTask,
           input.place == nil, ["chair","desk"].contains(item), input.words.count <= 3 {
            return P43Reply("On or under the \(item)?", object: expected)
        }
        if node == .s06a || node == .s06b || node == .s06Transfer {
            guard let o = explicit else { return P43Reply("What can you see?") }
            guard o == lesson.objectID else { return P43Reply("I see the \(o) too. Can you name the other one?", object: o) }
            guard input.describing, input.place == nil else { return P43Reply("What can you see?", object: o) }
            let next = node == .s06a ? "E01" : node == .s06b ? "Q01" : "Q03"
            return clips([next], event: .named(o))
        }
        if lesson.exerciseID == "G04", input.place == "on-chair" {
            return P43Reply("A chair is a good place to sit. What do you do there?", object: "chair")
        }
        if lesson.exerciseID == "G05", explicit == "window", !input.negated, !input.question, input.place == nil,
           input.bare || input.any(["through the window","from the window","light","sunlight"]) {
            return P43Reply("The light comes through the window. Do you like the light?", object:"window")
        }
        if let place = input.place {
            guard let object = target else { return clarify }
            if explicit == nil, !input.pronoun, !["on","under","is","isn","isnt"].contains(input.words.first ?? "") {
                return clarify
            }
            if sayTask, object != lesson.objectID {
                return P43Reply("Do you want to talk about the \(object) instead?")
            }
            let verify = ["G20","G21"].contains(lesson.exerciseID ?? "") && explicit == nil && !input.pronoun
            if askTask && !input.question && !verify {
                return P43Reply("Is that your guess? Ask me where it is.",object:explicit)
            }
            return location(object, comparison: place, question: input.question || verify, negative: input.negated)
        }
        if let object = target {
            if input.search || input.correcting || input.any(["and my","and the","what about","how about"]) {
                return location(object, question: true)
            }
            if input.bare {
                let answeringSearch = lesson.topicID == "F05" && prior != nil && prior == P43Content.clips["Q15"]?.english
                if !sayTask && (askTask || answeringSearch || last != nil || lesson.topicID == "F04" || lesson.exerciseID == "G19") {
                    return location(object, question: true)
                }
                if node == .free, lesson.topicID == nil {
                    return P43Reply("Are you looking for your \(object)?", object: object)
                }
            }
            if input.any(["drink","write","sit","draw","read","use","study","light comes","turn the pages","work"]) {
                return respondToUse(object)
            }
            if input.any(["love","like","favourite","favorite"]) {
                return P43Reply("What do you like about the \(object)?", object: object)
            }
            if input.describing || input.bare {
                return P43Reply("I see the \(object) too. What do you use it for?", object: object)
            }
        }
        if input.search || input.pronoun && last == nil { return clarify }
        if ["yes","yes please","yes i am"].contains(s) {
            if let last, prior == "Are you looking for your \(last)?" { return location(last, question:true) }
            return P43Reply("What would you like to know?", object:last)
        }
        if ["no","no thanks"].contains(s) { return P43Reply("What would you like to talk about?") }
        return P43Reply("Let’s talk about My Room. What can you see?", needsAI: true)
    }

    private func comparePlaces() -> P43Reply? {
        guard let pair = input.placePair else { return nil }
        var ids: [String] = [], sentences: [String] = []
        for (item,position) in pair {
            guard let actual = P43Content.place(of:item,in:lesson.layout),
                  let short = P43Content.short(item,in:lesson.layout),
                  let phrase = P43Content.clips[short]?.english.lowercased() else { return nil }
            let sentence = "The " + item + " is " + phrase
            guard actual == position else {
                return P43Reply("Let’s look again. " + sentence, object:item)
            }
            sentences.append(sentence)
            if let id = P43Content.subject(item,in:lesson.layout) { ids.append(id) }
        }
        if ids.count == pair.count { return clips(ids,object:pair.last?.0) }
        return P43Reply(sentences.joined(separator:" "),object:pair.last?.0)
    }

    func respondToUse(_ object: String) -> P43Reply {
        let questions = [
            "cup":"What do you drink from your cup?", "book":"What do you like to read?",
            "pen":"What do you write with your pen?", "pencil":"What do you draw?",
            "notebook":"What do you write in your notebook?", "chair":"What do you do when you sit there?",
            "window":"Do you like the light?", "desk":"What else do you do at your desk?"
        ]
        return P43Reply(questions[object] ?? "What else can you do with the \(object)?", object: object)
    }

    func location(_ item: String, comparison: String? = nil, question: Bool, negative: Bool = false,
                  model: Bool = false) -> P43Reply {
        guard lesson.availableObjects.contains(item), let fact = P43Content.place(of:item,in:lesson.layout) else {
            return P43Reply("I can’t tell exactly where the \(item) is in this picture.")
        }
        let answer = P43Content.answer(item,in:lesson.layout) ?? P43Content.subject(item,in:lesson.layout)
        guard let answer else { return clarify }
        let asked = input.question || input.search || input.bare || input.normal.hasPrefix("and my ") ||
            input.normal.hasPrefix("what about ") || input.normal.hasPrefix("how about ") ||
            (last != nil && input.correcting)
        let event: P43VoiceEvent? = !model && lesson.node == .s08a && item == "book" && question && asked ? .asked : nil
        guard let comparison else { return clips([answer], object: item, event: event) }
        let same = comparison == fact
        if !question {
            guard same != negative else {
                if sayTask { return P43Reply("Let’s look again. Where is the \(item)?", object: item) }
                let actual = P43Content.clips[answer]?.english ?? ""
                return P43Reply("Let’s look again. " + actual, object: item)
            }
            if !model, same, lesson.node == .s07d, item == lesson.objectID {
                return clips(lesson.found ? ["Q04","Q06"] : ["Q08"], event: .located(item, fact))
            }
            return clips([P43Content.subject(item,in:lesson.layout) ?? answer], object: item)
        }
        // English negative questions answer the positive proposition, not the polarity of the wording.
        return clips([same ? "Q16" : "Q17",answer], object: item, event: event)
    }
}
