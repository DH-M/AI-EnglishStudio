import Foundation

/// Bound noun phrases to their roles before resolving ellipsis. In “Is my book on
/// the chair?” chair is a landmark, not a second candidate for "it".
struct P43Utterance {
    let raw: String
    let words: [String]
    let subjects: [String]
    let place: String?
    let ambiguousLocation: Bool
    var normal: String { words.joined(separator: " ") }
    var quoted: Bool { raw.contains(where: { "“”‘「」\"".contains($0) }) || raw.hasPrefix("'") }
    var pronoun: Bool { any(["it","that one","this one","its"]) }
    var closesWithThanks: Bool {
        guard !question, !negated else { return false }
        let endings = ["thanks","thank you","thanks sam","thank you sam","thanks a lot","thank you very much","谢谢"]
        let prefaces = ["","there it is ","here it is ","i found it ","oh there it is ","got it "]
        return prefaces.contains { intro in endings.contains { normal == intro + $0 } }
    }

    /// Speech often has no punctuation. Require two complete noun/landmark
    /// clauses in order, not a zip of independent subject and place lists.
    var placePair: [(String,String)]? {
        guard !question, !quoted else { return nil }
        var rest = words[...]
        var pair: [(String,String)] = []
        for i in 0..<2 {
            if i == 1, rest.first == "and" { rest = rest.dropFirst() }
            if let det = rest.first, ["a","my","the","this"].contains(det) { rest = rest.dropFirst() }
            guard let item = rest.popFirst(), P43Content.names[item] != nil else { return nil }
            if rest.first == "is" || rest.first == "s" { rest = rest.dropFirst() }
            guard let prep = rest.popFirst(), ["on","under"].contains(prep) else { return nil }
            if let det = rest.first, ["a","my","the","this"].contains(det) { rest = rest.dropFirst() }
            guard let landmark = rest.popFirst(), ["desk","chair","wall"].contains(landmark) else { return nil }
            pair.append((item,prep + "-" + landmark))
        }
        return rest.isEmpty && pair[0].0 != pair[1].0 ? pair : nil
    }
    var requestsAction: Bool {
        let verbs = ["move","moved","put","drag","remove","delete","change","score","grade","open","close","pick","turn"]
        for (i,word) in words.enumerated() where verbs.contains(word) {
            if i > 0 && ["i","we"].contains(words[i-1]) { continue }
            if word == "turn" && !any(["turn on","turn off"]) { continue }
            if word == "pick" && !any(["pick up"]) { continue }
            return true
        }
        return false
    }
    var question: Bool {
        raw.contains("?") || raw.contains("？") ||
        ["is","isn","isnt","where","wherever","could","can","do","was"].contains(words.first ?? "")
    }
    var negated: Bool { any(["not","isn t","isnt","wasn t","never"]) }
    var correcting: Bool { any(["i meant","i mean","rather","instead"]) || (normal.hasPrefix("not ") && subjects.count == 1) }
    var search: Bool {
        if any(["where","wheres","whereabouts","looking for","lost","missing","misplaced",
                "looking everywhere for","which place","searching for"]) { return true }
        guard any(["find","seen","spot","locate"]) else { return false }
        return question || any(["have you","has anyone","has anybody","help","please","can t","cant","cannot","couldn t",
                                "could not","can not","need to","trying to"]) ||
               ["find","seen","locate"].contains(words.first ?? "")
    }
    var bare: Bool {
        subjects.count == 1 && words.allSatisfy {
            ["a","an","the","my","your","this","that","please","sam"].contains($0) || P43Content.names[$0] != nil
        }
    }
    var describing: Bool {
        !negated && (bare || any(["i see","i can see","i have","look at","there is","there s","this is","it s","it is","i found"]))
    }
    var requestsLanguage: Bool {
        any(["how do i say","how can i say","can i say","how to say","in english","is it correct","is that correct",
             "how do you say","can you explain","what does","teacher","translate"]) ||
        ["老师","怎么说","怎么讲","怎么读","怎么用","这样说可以吗","这样说对吗","用英语"].contains(where: { raw.contains($0) })
    }

    func any(_ phrases: [String]) -> Bool {
        let padded = " " + normal + " "
        return phrases.contains { padded.contains(" " + $0 + " ") }
    }

    init(_ raw: String) {
        self.raw = raw
        let aliases = ["schoolbag":"bag","backpack":"bag","mug":"cup","table":"desk","seat":"chair",
                       "photo":"picture","painting":"picture","notepad":"notebook",
                       "below":"under","beneath":"under","underneath":"under","atop":"on"]
        let joined = raw.lowercased().replacingOccurrences(of:"note book",with:"notebook")
            .replacingOccurrences(of:"on top of",with:"on")
            .replacingOccurrences(of:"school bag",with:"bag")
        let tokens = joined.split { !$0.isLetter && !$0.isNumber }.map { aliases[String($0)] ?? String($0) }
        words = tokens
        var seen: [String] = []
        var locations: [String] = []
        var relation: String?
        var rejectNext = false
        for (index, token) in tokens.enumerated() {
            if token == "on" || token == "under" {
                relation = token
                continue
            }
            if token == "meant" || token == "mean" {
                seen.removeAll()
                continue
            }
            if token == "not", index == 0 || tokens[index - 1] == "no" {
                rejectNext = true
                continue
            }
            if let prep = relation, ["desk","chair","wall"].contains(token) {
                locations.append(prep + "-" + token)
                relation = nil
                continue
            }
            guard P43Content.names[token] != nil else { continue }
            if rejectNext { rejectNext = false; continue }
            if !seen.contains(token) { seen.append(token) }
        }
        subjects = seen
        ambiguousLocation = locations.count > 1 || relation != nil && !locations.isEmpty
        place = locations.first
    }
}

extension P43Semantics {
    private var translatedItem: String? {
        let chinese = ["书桌":"desk","桌子":"desk","桌":"desk","椅子":"chair","书包":"bag","书本":"book",
                       "书":"book","杯子":"cup","杯":"cup","图画":"picture","画":"picture",
                       "窗户":"window","钢笔":"pen","圆珠笔":"pen","笔记本":"notebook",
                       "铅笔":"pencil","台灯":"lamp","挂钟":"clock","钟":"clock"]
        let matches = chinese.keys.sorted { $0.count > $1.count }.filter { input.raw.contains($0) }
        if let key = matches.first { return chinese[key] }
        return input.subjects.count == 1 ? input.subjects.first : nil
    }

    func explain(teacher: Bool) -> P43Reply {
        let command: P43Command = teacher ? .reply : .teacher
        let raw = input.raw
        if raw.contains("退下") || input.any(["dismiss","go away"]) {
            return P43Reply("You can say “That’s all for now.”", command:command, event:.hint(.usage,nil,nil))
        }
        if raw.contains("杯") && raw.contains("水") || input.any(["water in the cup"]) {
            return P43Reply("For that idea, say “There’s water in the cup.”", command:command, event:.hint(.usage,nil,nil))
        }
        if input.any(["at the chair","at chair"]) {
            return P43Reply("For something resting on the seat, say “on the chair.”", object:"chair",
                            command:command, event:.hint(.phrase,"chair","P06"))
        }
        if input.any(["full sentence","whole sentence","example sentence"]) || raw.contains("整句") || raw.contains("完整示范") {
            if let line = lesson.exampleID, lesson.demoIDs.contains(line) {
                return clips([line], object:lesson.objectID, event:.hint(.example,lesson.objectID,line), command:command)
            }
            return P43Reply("Which word should we use?", command:command)
        }
        if raw.contains("短语") || input.any(["phrase","just the phrase"]) {
            if let line = lesson.phraseID, lesson.demoIDs.contains(line) {
                return clips([line], object:lesson.objectID, event:.hint(.phrase,lesson.objectID,line), command:command)
            }
            return P43Reply("Which words do you want to put together?", command:command)
        }
        if input.any(["grammar","can i say","is that correct","is it correct","on or under","under or on","why on"]) ||
            ["语法","这样说","为什么","怎么用","区别","详细"].contains(where:{raw.contains($0)}) {
            return grammar(object:translatedItem ?? (teacher ? last : nil), command:command)
        }
        if let o = translatedItem, let word = P43Content.words[o], lesson.availableObjects.contains(o),
           input.requestsLanguage || input.bare || raw.contains("词") || raw.contains(P43Content.name(o)) {
            return clips([word], object:o, event:.hint(.word,o,word), command:command)
        }
        // A request directed to the teacher must never travel under Sam's sending consent.
        if !teacher { return P43Reply(command:.teacher) }
        return P43Reply("Which word or phrase do you need?", needsAI:true)
    }

    func grammar(object: String?, command: P43Command = .reply) -> P43Reply {
        let text: String
        if object == "desk" || object == "chair" || input.place != nil || input.any(["on","under"]) {
            text = "Use “on” for the top surface and “under” for a lower position."
        } else if let object {
            text = "Use “a \(object)” the first time, then “the \(object)” when we know which one."
        } else {
            text = "Try “it is” before the place. In conversation, “it’s” sounds natural."
        }
        return P43Reply(text, object:object, command:command, event:.hint(.usage,object,nil))
    }
}
