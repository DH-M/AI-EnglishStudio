import Foundation
import GRDB
import StudioDomain

/// The manifest is authoring input. P2 knowledge is the sole production knowledge table.
enum CourseLearningMap {
    static func validate(_ m: PackManifest) throws {
        if m.schemaVersion == 1 {
            guard m.knowledge == nil && m.lessons.allSatisfy({ l in l.items.allSatisfy {
                $0.mode == nil && $0.knowledgeIds == nil && $0.dimensions == nil && $0.requiresPlayback == nil
            } }) else { throw CoursePackIssue("teaching bindings require schema 2", m.id) }
            return
        }
        guard m.schemaVersion == 2, let knowledge = m.knowledge, (1...4096).contains(knowledge.count) else {
            throw CoursePackIssue("missing or invalid knowledge index", m.id)
        }
        var ids = Set<String>()
        for k in knowledge {
            guard CheckedPack.idOK(k.id), ids.insert(k.id).inserted, CheckedPack.words(k.content),
                  CheckedPack.words(k.meaning) else { throw CoursePackIssue("invalid knowledge definition", m.id) }
        }
        for lesson in m.lessons {
            for i in lesson.items {
                if (i.mode == .understand || i.mode == .recognize) && i.options == nil ||
                    (i.options != nil && i.mode.map({ [.recall,.apply,.transfer,.imitate,.review].contains($0) }) == true) {
                    throw CoursePackIssue("teaching mode disagrees with response type", "\(m.id)/\(lesson.id)/\(i.id)")
                }
                if (i.requiresPlayback == true && i.mode != .understand && i.mode != .recognize) ||
                    (i.kind == "listening" && i.mode != .understand && i.mode != .recognize) ||
                    (i.mode == .understand && i.dimensions?.contains(.listeningComprehension) != true) {
                    throw CoursePackIssue("incompatible listening requirement", "\(m.id)/\(lesson.id)/\(i.id)")
                }
                guard i.mode != nil, let keys = i.knowledgeIds, (1...32).contains(keys.count),
                      Set(keys).count == keys.count, Set(keys).isSubset(of:ids),
                      let dims = i.dimensions, !dims.isEmpty, dims.count <= AbilityDimension.allCases.count,
                      Set(dims.map(\.rawValue)).count == dims.count else {
                    throw CoursePackIssue("invalid activity knowledge or dimensions", "\(m.id)/\(lesson.id)/\(i.id)")
                }
            }
        }
    }

    private struct Binding: Equatable {
        let mode, dimensions: String
        let choices, listen: Bool
        let count: Int
        let answer: Int?
        let knowledge: [String]
        init?(_ item: OfflineCourseItem) {
            guard let mode = item.mode, let dims = item.dimensions, let knowledge = item.knowledgeIds,
                  !dims.isEmpty, !knowledge.isEmpty else { return nil }
            self.mode = mode.rawValue; dimensions = dims.map(\.rawValue).joined(separator:",")
            choices = item.options != nil; count = item.options?.count ?? 0
            answer = item.answer.flatMap { item.options?.firstIndex(of:$0) }
            listen = item.needsCompletedPlayback
            self.knowledge = knowledge
        }
    }

    static func publish(_ m: PackManifest, in db: Database) throws {
        try validate(m)
        if m.schemaVersion == 1 {
            // A newer revision may not quietly withdraw all stable learning links.
            guard try Int.fetchOne(db, sql:"SELECT 1 FROM courseActivityMap WHERE packID=? LIMIT 1", arguments:[m.id]) == nil
            else { throw CoursePackIssue("teaching schema downgrade",m.id) }
            return
        }
        let stamp = Int64(Date().timeIntervalSince1970 * 1000)
        for k in m.knowledge ?? [] {
            if let old = try Row.fetchOne(db,sql:"SELECT kind,content,meaning FROM knowledge WHERE id=?",arguments:[k.id]) {
                let kind:String=old["kind"], content:String=old["content"], meaning:String=old["meaning"]
                guard kind == k.kind.rawValue && content == k.content && meaning == k.meaning else {
                    throw CoursePackIssue("knowledge ID has a different definition",k.id)
                }
            } else {
                guard try Int.fetchOne(db,sql:"SELECT 1 FROM knowledge WHERE kind=? AND content=? AND meaning=? LIMIT 1",
                                      arguments:[k.kind.rawValue,k.content,k.meaning]) == nil else {
                    throw CoursePackIssue("reuse the existing knowledge ID",k.id)
                }
                try StudioDatabase.add(KnowledgeItem(id:k.id,kind:k.kind,content:k.content,meaning:k.meaning,
                                                       difficulty:0,createdAt:stamp,updatedAt:stamp),to:db)
            }
        }
        // Replace current bindings only. Event snapshots, user knowledge and prior identities remain.
        try db.execute(sql:"DELETE FROM courseActivityMap WHERE packID=?",arguments:[m.id])
        for l in m.lessons {
            for i in l.items {
                guard let b = Binding(i), let token = try String.fetchOne(db,sql:"SELECT token FROM offlineItemKeys WHERE packID=? AND lessonID=? AND itemID=? AND active=1",arguments:[m.id,l.id,i.id]) else { throw StoreError.damaged }
                try db.execute(sql:"INSERT INTO courseActivityMap VALUES(?,?,?,?,?,?,?,?)",arguments:[m.id,token,b.mode,b.dimensions,b.choices,b.listen,b.count,b.answer])
                for (n,k) in b.knowledge.enumerated() {
                    try db.execute(sql:"INSERT INTO courseActivityKnowledge VALUES(?,?,?,?)",arguments:[m.id,token,n,k])
                }
            }
        }
    }

    /// Verify normalized bindings against the pinned manifest, independently for each course.
    static func verify(_ m: PackManifest, in db: Database) throws {
        try validate(m)
        guard m.schemaVersion == 2 else { return }
        let rows = try Row.fetchAll(db,sql:"""
            SELECT k.lessonID,k.itemID,a.mode,a.dimensions,a.hasChoice,a.needsListening,a.choiceCount,a.answerIndex,h.position,h.knowledgeID,
              d.kind,d.content,d.meaning
            FROM offlineItemKeys k JOIN courseActivityMap a USING(packID,token)
            JOIN courseActivityKnowledge h USING(packID,token) JOIN knowledge d ON d.id=h.knowledgeID
            WHERE k.packID=? AND k.active=1 ORDER BY k.lessonID,k.itemID,h.position
            """,arguments:[m.id])
        var byKey:[CourseItemKey:[Row]] = [:]
        for r in rows { byKey[CourseItemKey(r["lessonID"],r["itemID"]),default:[]].append(r) }
        let defs = Dictionary(uniqueKeysWithValues:(m.knowledge ?? []).map { ($0.id,$0) })
        for l in m.lessons {
            for i in l.items {
                guard let b = Binding(i), let matches = byKey.removeValue(forKey:CourseItemKey(l.id,i.id)), matches.count == b.knowledge.count else { throw StoreError.damaged }
                for (n,r) in matches.enumerated() {
                    let id:String=r["knowledgeID"], position:Int=r["position"], mode:String=r["mode"], dims:String=r["dimensions"]
                    let choices:Bool=r["hasChoice"], listen:Bool=r["needsListening"], kind:String=r["kind"], value:String=r["content"], meaning:String=r["meaning"]
                    let count:Int=r["choiceCount"], answer:Int?=r["answerIndex"]
                    guard count == b.count, answer == b.answer, id == b.knowledge[n], position == n, let k=defs[id], mode == b.mode, dims == b.dimensions,
                          choices == b.choices, listen == b.listen, kind == k.kind.rawValue, value == k.content, meaning == k.meaning else { throw StoreError.damaged }
                }
            }
        }
        guard byKey.isEmpty else { throw StoreError.damaged }
    }
}
