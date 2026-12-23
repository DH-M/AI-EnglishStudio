import Foundation

/// A bounded deck of installed, authored instructions. No synthesized combinations and no
/// inference of mastery from exposure. The chosen order and physical layout are checkpointed.
extension P42FormalState {
    static let modes: Set<String> = ["core","extension","words","random","review","card"]

    func upgraded(to c:P42FormalCourse) throws -> Self {
        if courseVersion == c.version {
            guard valid(for:c) else { throw P42FormalCourse.Issue.unsupported }
            return self
        }
        guard schema == 1, [1,2].contains(courseVersion), [2,3].contains(c.version), courseVersion < c.version
        else { throw P42FormalCourse.Issue.unsupported }
        let old:P42FormalCourse
        if c.version == 2 { old=c } else { old=try P42FormalCourse.archivedV2() }
        var base = self
        if courseVersion == 1 {
            // v1 only had the two authored decks. Never reinterpret another shape/version.
            guard ["core","extension"].contains(group), order == nil, bookmarks == nil else {
                throw P42FormalCourse.Issue.unsupported
            }
            base.courseVersion=2
            base.attempt.active?.originCourseVersion=1
        }
        guard base.valid(for:old) else { throw P42FormalCourse.Issue.unsupported }
        if c.version == 2 { return base }

        // Verify that node identity, operation, feedback and historical clip identity
        // survived the upgrade. Only the six standalone prompt assets can differ.
        guard old.allNodes.map(\.id) == c.allNodes.map(\.id),
              zip(old.allNodes,c.allNodes).allSatisfy({ pair in
                  let (lhs,rhs)=pair
                  return lhs.action == rhs.action && lhs.group == rhs.group && lhs.target == rhs.target &&
                    lhs.destination == rhs.destination && lhs.relation == rhs.relation &&
                    lhs.instruction == rhs.instruction && lhs.correctFeedbackAudioID == rhs.correctFeedbackAudioID &&
                    (lhs.audioID == rhs.audioID || lhs.group == "word")
              }), old.audio.allSatisfy({ clip in
                  guard let now=c.clip(clip.id) else { return false }
                  return now.path == clip.path && now.sha256 == clip.sha256 && now.voice == clip.voice && now.text == clip.text
              }) else { throw P42FormalCourse.Issue.unsupported }

        func convert(_ input:Self) throws -> Self {
            guard input.courseVersion == 2, input.bookmarks == nil, input.valid(for:old)
            else { throw P42FormalCourse.Issue.unsupported }
            var copy=input
            // These are receipts for the stable word task, not proof the new Kristin
            // media played. Actual old output/source remains in immutable v2 facts.
            func annotate(_ a:Attempt,_ id:String?) -> Attempt {
                var x=a
                if let id, old.wordTasks.contains(where:{$0.id==id}), x.receiptCount>0 {
                    x.v2WordReceiptCount=x.receiptCount
                }
                return x
            }
            copy.attempt=annotate(input.attempt,input.node(old)?.id)
            if var h=copy.attempt.active {
                h.originCourseVersion = h.originCourseVersion ?? input.courseVersion
                copy.attempt.active=h
            }
            copy.results=input.results.map {
                Result(taskID:$0.taskID,outcome:$0.outcome,attempt:annotate($0.attempt,$0.taskID))
            }
            copy.courseVersion=3
            guard copy.valid(for:c) else { throw P42FormalCourse.Issue.unsupported }
            return copy
        }
        let parked=base.bookmarks
        base.bookmarks=nil
        var result=try convert(base)
        if let parked {
            var converted:[String:Data]=[:]
            for (key,bytes) in parked {
                let archived=try JSONDecoder().decode(Self.self,from:bytes)
                guard archived.group==key, archived.bookmarks==nil, archived.attempt.active==nil
                else { throw P42FormalCourse.Issue.unsupported }
                let upgradedBytes=try JSONEncoder().encode(convert(archived))
                guard upgradedBytes.count<=64*1024 else { throw P42FormalCourse.Issue.unsupported }
                converted[key]=upgradedBytes
            }
            result.bookmarks=converted
        }
        guard result.valid(for:c), try JSONEncoder().encode(result).count <= 524288 else { throw P42FormalCourse.Issue.unsupported }
        return result // Reads never write; only a deliberate action can persist this copy via CAS.
    }

    func orderIsLegal(_ course: P42FormalCourse) -> Bool {
        if group == "core" || group == "extension" { return order == nil }
        guard let ids = order, !ids.isEmpty, ids.count <= course.allNodes.count,
              Set(ids).count == ids.count, ids.allSatisfy({ id in course.allNodes.contains { $0.id == id } })
        else { return false }
        if group == "words" { return Set(ids) == Set(course.wordTasks.map(\.id)) }
        if group == "card" { return ids.count == 1 }
        return true
    }

    func position(of id: String, in course: P42FormalCourse) -> String? {
        positions[id] ?? course.layoutPresets.first(where: { $0.id == "morning" })?.placements[id]
    }

    func taskIsPossible(_ t: P42FormalCourse.Node, in c: P42FormalCourse) -> Bool {
        guard c.clip(t.audioID) != nil, c.clip(t.correctFeedbackAudioID) != nil,
              let obj = c.item(t.target) else { return false }
        if t.action == "find" { return true }
        guard obj.movable else { return false }
        if t.action == "pickup" { return position(of:t.target,in:c) != "held" }
        guard t.action == "place", let zone = c.zones.first(where:{
            $0.destination == t.destination && $0.relation == t.relation
        }) else { return false }
        return position(of:t.target,in:c) != zone.id
    }

    /// A legal explicit practice reset, never a learner action or a source of XP.
    @discardableResult mutating func prepareNext(in course:P42FormalCourse) -> Bool {
        layoutPresetNotice = nil
        guard group != "core", let t = node(course), !taskIsPossible(t,in:course) else { return false }
        for preset in course.layoutPresets {
            var proposed = self
            proposed.positions = preset.placements
            if proposed.taskIsPossible(t,in:course) {
                positions = proposed.positions; layoutPresetNotice = preset.id; return true
            }
        }
        return false
    }

    func projectedLocationAudio(for object:String, candidates:[String:String], in course:P42FormalCourse) -> String? {
        guard let location = position(of:object,in:course), let clipID = candidates[location],
              course.placementFeedback[object]?[location] == clipID,
              let zone = course.zones.first(where:{$0.id == location}),
              let clip = course.clip(clipID),
              clip.text.lowercased() == "the \(object) is \(zone.relation) the \(zone.destination)." else { return nil }
        return clipID
    }

    func challenge<R:RandomNumberGenerator>(known:Set<String>, course:P42FormalCourse,
                                              limit:Int = 6, using rng:inout R) -> [String] {
        var remaining = course.allNodes.filter { known.contains($0.id) }.shuffled(using:&rng)
        var projected = self, result:[String] = []
        while result.count < max(0,limit), let index = remaining.firstIndex(where:{projected.taskIsPossible($0,in:course)}) {
            let t = remaining.remove(at:index); result.append(t.id)
            if t.action == "pickup" { projected.positions[t.target] = "held" }
            if t.action == "place", let z = course.zones.first(where:{$0.destination == t.destination && $0.relation == t.relation}) {
                projected.positions[t.target] = z.id
            }
        }
        return result
    }

    /// Switching between modes parks a single immutable snapshot per unfinished deck,
    /// not a recursive stack. Entering a card challenge never overwrites the parent attempt.
    @discardableResult mutating func switchMode(_ destination:String, course c:P42FormalCourse,
                                                ids:[String] = [], restart:Bool = false) -> Bool {
        guard Self.modes.contains(destination), !(group == "card" && destination == "card") else { return false }
        if destination == group && !restart && node(c) != nil { return false }
        let from = group, previousPositions = positions
        var parked = bookmarks ?? [:], allLearned = learned ?? []
        allLearned.formUnion(results.filter { !["skipped","alreadyThere","earlyAction"].contains($0.outcome) }.map(\.taskID))
        if destination != group && group != "card" {
            var snapshot = self; snapshot.bookmarks = nil; snapshot.learned = nil; snapshot.parentMode = nil
            snapshot.attempt.active = nil
            guard let bytes = try? JSONEncoder().encode(snapshot), bytes.count <= 64 * 1024 else { return false }
            parked[group] = bytes
        }
        if !restart, let data = parked[destination] {
            guard var saved = try? JSONDecoder().decode(Self.self,from:data), saved.group == destination,
                  saved.bookmarks == nil, saved.valid(for:c) else { return false }
            parked.removeValue(forKey:destination); saved.bookmarks = parked; saved.learned = allLearned
            self = saved
            return true
        }
        var next = Self(version:c.version)
        next.group = destination; next.learned = allLearned; parked.removeValue(forKey:destination); next.bookmarks = parked
        if destination != "core" { next.positions = previousPositions }
        switch destination {
        case "words": next.order = c.wordTasks.shuffled().map(\.id)
        case "random","review","card": next.order = ids
        default: break
        }
        if destination == "card" { next.parentMode = from }
        if ["card","review"].contains(destination) { next.attempt.previewContext = destination }
        guard next.orderIsLegal(c) else { return false }
        next.prepareNext(in:c)
        self = next
        return true
    }
}
