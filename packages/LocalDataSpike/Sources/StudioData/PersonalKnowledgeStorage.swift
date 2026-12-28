import Foundation
import GRDB
import StudioDomain

/// This DTO contains only card fields. It intentionally has no prompt, chat,
/// credential, network request or raw model response to persist.
public struct PersonalKnowledgeRecord: Equatable, Sendable {
    public let id: UUID
    public let title, explanation: String
    public let word, phrase, example, caveat: String?
    public let courseID, courseVersion, sceneID, knowledgeID, courseExcerpt: String?
    public let createdSeconds, modifiedSeconds: Double
    public let revision: Int
    public init(id: UUID, title: String, explanation: String, word: String? = nil,
                phrase: String? = nil, example: String? = nil, caveat: String? = nil,
                courseID: String? = nil, courseVersion: String? = nil, sceneID: String? = nil,
                knowledgeID: String? = nil, courseExcerpt: String? = nil,
                createdSeconds: Double, modifiedSeconds: Double, revision: Int) {
        self.id=id; self.title=title; self.explanation=explanation; self.word=word; self.phrase=phrase
        self.example=example; self.caveat=caveat; self.courseID=courseID; self.courseVersion=courseVersion
        self.sceneID=sceneID; self.knowledgeID=knowledgeID; self.courseExcerpt=courseExcerpt
        self.createdSeconds=createdSeconds; self.modifiedSeconds=modifiedSeconds; self.revision=revision
    }

    fileprivate func sameProvenance(as old: Self) -> Bool {
        id == old.id && courseID == old.courseID && courseVersion == old.courseVersion && sceneID == old.sceneID
          && knowledgeID == old.knowledgeID && courseExcerpt == old.courseExcerpt && createdSeconds == old.createdSeconds
    }

    fileprivate var isValid: Bool {
        func bounded(_ value: String?, _ bytes: Int) -> Bool {
            guard let value else { return true }
            return !value.isEmpty && value.utf8.count <= bytes && !value.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) }
        }
        let complete = courseID != nil && courseVersion != nil && sceneID != nil
        let independent = courseID == nil && courseVersion == nil && sceneID == nil && knowledgeID == nil && courseExcerpt == nil
        return revision >= 0 && (0..<253402300800.0).contains(createdSeconds)
            && (0..<253402300800.0).contains(modifiedSeconds) && modifiedSeconds >= createdSeconds
            && bounded(title,400) && bounded(explanation,2400) && bounded(word,320)
            && bounded(phrase,720) && bounded(example,1280) && bounded(caveat,1200)
            && (complete || independent) && bounded(courseID,512) && bounded(courseVersion,512)
            && bounded(sceneID,512) && bounded(knowledgeID,512) && bounded(courseExcerpt,2400)
    }
}

public struct PersonalKnowledgeSnapshot: Sendable {
    // An ARC weak reference is zeroed permanently when the issuer dies. Unlike an address,
    // it cannot authenticate a later writer (or prolong the old database connection).
    fileprivate let issuingHandle: @Sendable () -> StudioDatabase?
    fileprivate let owner: String
    public let generation: Int64
    public let cards: [UUID:PersonalKnowledgeRecord]
    public let receipts: Set<UUID>
}

/// Scoped views of the existing serial writer. Only StudioData's package-internal
/// tests can choose arbitrary trusted profiles. App code always gets "local-owner".
extension StudioDatabase {
    public func personalKnowledgeSnapshot() throws -> PersonalKnowledgeSnapshot {
        try personalKnowledgeSnapshot(owner: "local-owner")
    }

    /// One zero-to-three-card extraction + receipt, or one CAS edit/delete.
    /// The caller's pure mutation may run on its actor; the actual disk write
    /// independently claims the snapshot generation inside ONE GRDB transaction.
    public func commitPersonalKnowledge(from before: PersonalKnowledgeSnapshot,
                                        cards: [UUID:PersonalKnowledgeRecord], receipts: Set<UUID>) throws {
        try commitPersonalKnowledge(owner: "local-owner", from: before, cards: cards, receipts: receipts)
    }

    private static func ensureKnowledgeVersion(_ db: Database) throws {
        guard let v=try Int.fetchOne(db, sql: "PRAGMA user_version"), v==6 || v==7,
              try Int.fetchOne(db, sql: "PRAGMA application_id") == StudioSchema.applicationID else {
            throw StoreError.unsupportedSchema
        }
    }

    internal func personalKnowledgeSnapshot(owner: String) throws -> PersonalKnowledgeSnapshot {
        try translated { try queue.read { db in
            try Self.ensureKnowledgeVersion(db)
            let row = try Row.fetchOne(db, sql:"SELECT revision FROM personalAIHeads WHERE profileID=?", arguments:[owner])
            let gen = try row.map { try Self.integerField($0,"revision") } ?? 0
            var cards: [UUID:PersonalKnowledgeRecord] = [:], receipts = Set<UUID>()
            for row in try Row.fetchAll(db, sql: """
                SELECT cardID,title,explanation,word,phrase,example,caveat,courseID,courseVersion,sceneID,
                       knowledgeID,courseExcerpt,createdSeconds,modifiedSeconds,revision
                FROM personalAICards WHERE profileID=?
                """, arguments:[owner]) {
                let c = try Self.knowledgeRecord(row)
                guard cards.updateValue(c,forKey:c.id) == nil else { throw StoreError.damaged }
            }
            for row in try Row.fetchAll(db,sql:"SELECT sessionID FROM personalAIReceipts WHERE profileID=?",arguments:[owner]) {
                let id = try Self.uuidField(row,"sessionID")
                guard receipts.insert(id).inserted else { throw StoreError.damaged }
            }
            return PersonalKnowledgeSnapshot(issuingHandle: { [weak self] in self }, owner: owner, generation: gen, cards: cards, receipts: receipts)
        } }
    }

    private static func uuidField(_ row: Row, _ key: String) throws -> UUID {
        let raw = try stringField(row,key)
        guard let id=UUID(uuidString:raw), id.uuidString == raw else { throw StoreError.damaged }
        return id
    }
    private static func stringField(_ row: Row, _ key: String) throws -> String {
        let v: DatabaseValue = row[key]
        guard case let .string(s) = v.storage else { throw StoreError.damaged }
        return s
    }
    private static func optionalField(_ row: Row, _ key: String) throws -> String? {
        let v: DatabaseValue = row[key]
        return v.isNull ? nil : try stringField(row,key)
    }
    private static func secondsField(_ row: Row, _ key: String) throws -> Double {
        let v: DatabaseValue = row[key]
        guard case let .double(x) = v.storage, x.isFinite else { throw StoreError.damaged }
        return x
    }
    private static func integerField(_ row: Row, _ key: String) throws -> Int64 {
        let v: DatabaseValue = row[key]
        guard case let .int64(x) = v.storage, x >= 0 else { throw StoreError.damaged }
        return x
    }
    private static func knowledgeRecord(_ row: Row) throws -> PersonalKnowledgeRecord {
        guard let rev = try Int(exactly: integerField(row,"revision")) else { throw StoreError.damaged }
        let card = try PersonalKnowledgeRecord(id:uuidField(row,"cardID"), title:stringField(row,"title"),
            explanation:stringField(row,"explanation"), word:optionalField(row,"word"), phrase:optionalField(row,"phrase"),
            example:optionalField(row,"example"), caveat:optionalField(row,"caveat"),
            courseID:optionalField(row,"courseID"), courseVersion:optionalField(row,"courseVersion"),
            sceneID:optionalField(row,"sceneID"), knowledgeID:optionalField(row,"knowledgeID"), courseExcerpt:optionalField(row,"courseExcerpt"),
            createdSeconds:secondsField(row,"createdSeconds"), modifiedSeconds:secondsField(row,"modifiedSeconds"), revision:rev)
        guard card.isValid else { throw StoreError.damaged }
        return card
    }

    internal func commitPersonalKnowledge(owner: String, from before: PersonalKnowledgeSnapshot,
                                         cards: [UUID:PersonalKnowledgeRecord], receipts: Set<UUID>) throws {
        guard before.issuingHandle() === self, owner == before.owner, before.receipts.isSubset(of:receipts) else { throw StoreError.invalidInput }
        let addedReceipts = receipts.subtracting(before.receipts)
        let inserted = cards.filter { before.cards[$0.key] == nil }
        let edited = cards.filter { entry in before.cards[entry.key].map { $0 != entry.value } ?? false }
        let removed = before.cards.filter { cards[$0.key] == nil }
        if inserted.isEmpty && edited.isEmpty && removed.isEmpty && addedReceipts.isEmpty { return }
        guard (addedReceipts.count == 1 && inserted.count <= 3 && edited.isEmpty && removed.isEmpty)
                || (addedReceipts.isEmpty && inserted.isEmpty && edited.count + removed.count == 1),
              inserted.allSatisfy({ $0.key == $0.value.id && $0.value.isValid && $0.value.revision == 0 }),
              edited.allSatisfy({ entry in
                  guard let old=before.cards[entry.key] else { return false }
                  return entry.value.isValid && entry.value.sameProvenance(as:old) &&
                      old.revision < Int.max && entry.value.revision == old.revision+1
              }), before.generation < Int64.max else { throw StoreError.invalidInput }
        try translated { try queue.write { db in
            try Self.ensureKnowledgeVersion(db)
            if owner == "local-owner" {
                // Match the existing offline course owner, preserving every preexisting profile field.
                let now = Int64(Date().timeIntervalSince1970 * 1000)
                try db.execute(sql: """
                    INSERT INTO profiles(id,displayName,goal,locale,createdAt,updatedAt) VALUES(?,?,'','en-US',?,?)
                    ON CONFLICT(id) DO NOTHING
                    """, arguments:[owner,"本地学习者",now,now])
            }
            try db.execute(sql:"INSERT INTO personalAIHeads(profileID,revision) VALUES(?,0) ON CONFLICT(profileID) DO NOTHING",arguments:[owner])
            try db.execute(sql:"UPDATE personalAIHeads SET revision=revision+1 WHERE profileID=? AND revision=?",arguments:[owner,before.generation])
            guard db.changesCount==1 else { throw StoreError.conflict }
            for id in addedReceipts {
                try db.execute(sql:"INSERT INTO personalAIReceipts(profileID,sessionID) VALUES(?,?)",arguments:[owner,id.uuidString])
            }
            for (id,c) in inserted {
                try db.execute(sql:"""
                    INSERT INTO personalAICards(profileID,cardID,title,explanation,word,phrase,example,caveat,
                                                courseID,courseVersion,sceneID,knowledgeID,courseExcerpt,createdSeconds,modifiedSeconds,revision)
                    VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)
                    """,arguments:[owner,id.uuidString,c.title,c.explanation,c.word,c.phrase,c.example,c.caveat,c.courseID,c.courseVersion,c.sceneID,c.knowledgeID,c.courseExcerpt,c.createdSeconds,c.modifiedSeconds,c.revision])
            }
            for (id,c) in edited {
                try db.execute(sql:"""
                    UPDATE personalAICards SET title=?,explanation=?,word=?,phrase=?,example=?,caveat=?,modifiedSeconds=?,revision=?
                    WHERE profileID=? AND cardID=? AND revision=?
                    """,arguments:[c.title,c.explanation,c.word,c.phrase,c.example,c.caveat,c.modifiedSeconds,c.revision,owner,id.uuidString,c.revision-1])
                guard db.changesCount==1 else { throw StoreError.conflict }
            }
            for (id,c) in removed {
                try db.execute(sql:"DELETE FROM personalAICards WHERE profileID=? AND cardID=? AND revision=?",arguments:[owner,id.uuidString,c.revision])
                guard db.changesCount==1 else { throw StoreError.conflict }
            }
        } }
    }
}
