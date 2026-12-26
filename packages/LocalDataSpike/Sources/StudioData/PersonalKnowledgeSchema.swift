import Foundation
import GRDB
import StudioDomain

/// V6 adds a personal library, not a course/assessment table. Old schemas and
/// user-authored metadata are never rewritten. All names are package constants.
enum PersonalKnowledgeSchema {
    static let migration = "studio-v6-personal-knowledge"

    // One object per definition, so recognition checks PK/FK constraints and
    // trigger/index semantics, not just object names. No "IF NOT EXISTS":
    // an unrelated user table with a colliding name must roll the upgrade back.
    static let definitions: [(type: String, name: String, sql: String)] = [
        ("table","personalAIHeads","""
            CREATE TABLE personalAIHeads(
                profileID TEXT NOT NULL PRIMARY KEY REFERENCES profiles(id) ON DELETE RESTRICT,
                revision INTEGER NOT NULL CHECK(typeof(revision)='integer' AND revision>=0)
            ) WITHOUT ROWID
            """),
        ("table","personalAIReceipts","""
            CREATE TABLE personalAIReceipts(
                profileID TEXT NOT NULL REFERENCES personalAIHeads(profileID) ON DELETE RESTRICT,
                sessionID TEXT NOT NULL CHECK(typeof(sessionID)='text' AND length(sessionID)=36),
                PRIMARY KEY(profileID,sessionID)
            ) WITHOUT ROWID
            """),
        ("table","personalAICards","""
            CREATE TABLE personalAICards(
                profileID TEXT NOT NULL REFERENCES personalAIHeads(profileID) ON DELETE RESTRICT,
                cardID TEXT NOT NULL CHECK(typeof(cardID)='text' AND length(cardID)=36),
                title TEXT NOT NULL CHECK(typeof(title)='text' AND length(CAST(title AS BLOB)) BETWEEN 1 AND 400),
                explanation TEXT NOT NULL CHECK(typeof(explanation)='text' AND length(CAST(explanation AS BLOB)) BETWEEN 1 AND 2400),
                word TEXT, phrase TEXT, example TEXT, caveat TEXT,
                courseID TEXT, courseVersion TEXT, sceneID TEXT, knowledgeID TEXT, courseExcerpt TEXT,
                createdSeconds REAL NOT NULL CHECK(typeof(createdSeconds)='real' AND createdSeconds>=0 AND createdSeconds<253402300800),
                modifiedSeconds REAL NOT NULL CHECK(typeof(modifiedSeconds)='real' AND modifiedSeconds>=createdSeconds AND modifiedSeconds<253402300800),
                revision INTEGER NOT NULL CHECK(typeof(revision)='integer' AND revision>=0),
                PRIMARY KEY(profileID,cardID),
                CHECK((courseID IS NULL AND courseVersion IS NULL AND sceneID IS NULL AND knowledgeID IS NULL AND courseExcerpt IS NULL)
                    OR (courseID IS NOT NULL AND courseVersion IS NOT NULL AND sceneID IS NOT NULL))
            ) WITHOUT ROWID
            """),
        ("index","personalAINewest","""
            CREATE INDEX personalAINewest ON personalAICards(profileID,createdSeconds DESC,cardID)
            """),
        ("index","personalAIScenes","""
            CREATE INDEX personalAIScenes ON personalAICards(profileID,courseID,courseVersion,sceneID,createdSeconds DESC,cardID)
            """),
        ("trigger","personalAIReceiptNoEdit","""
            CREATE TRIGGER personalAIReceiptNoEdit BEFORE UPDATE ON personalAIReceipts
            BEGIN SELECT RAISE(ABORT,'immutable receipt'); END
            """),
        ("trigger","personalAIReceiptNoDelete","""
            CREATE TRIGGER personalAIReceiptNoDelete BEFORE DELETE ON personalAIReceipts
            BEGIN SELECT RAISE(ABORT,'immutable receipt'); END
            """)
    ]

    static func install(_ db: Database) throws {
        // The caller registers this as migration #6 within GRDB's transaction.
        guard try Int.fetchOne(db, sql: "PRAGMA user_version") == 5,
              try Int.fetchOne(db, sql: "PRAGMA application_id") == StudioSchema.applicationID else {
            throw StoreError.unsupportedSchema
        }
        for d in definitions { try db.execute(sql: d.sql) }
        try validate(db)
        try db.execute(sql: "PRAGMA user_version=6")
    }

    static func validate(_ db: Database) throws {
        func sqlTokens(_ sql: String) -> [Substring] { sql.split(whereSeparator: { $0.isWhitespace }) }
        for d in definitions {
            guard let actual = try String.fetchOne(db, sql: "SELECT sql FROM sqlite_schema WHERE type=? AND name=?",
                                                  arguments: [d.type,d.name]), sqlTokens(actual) == sqlTokens(d.sql)
            else { throw StoreError.damaged }
        }
        // Reject unexpected side effects on new personal tables, without
        // rejecting unrelated existing course/user metadata.
        let triggers = try Set(String.fetchAll(db, sql: """
            SELECT name FROM sqlite_schema WHERE type='trigger'
            AND tbl_name IN ('personalAIHeads','personalAIReceipts','personalAICards')
            """))
        guard triggers == Set(["personalAIReceiptNoEdit", "personalAIReceiptNoDelete"]) else { throw StoreError.damaged }
    }
}
