import GRDB
import StudioDomain

/// Append-only migration. The previous six stages and their user-created data are
/// not copied, reconciled, or sampled during this migration.
enum SpeakingSchema {
    static let migration = "studio-v7-offline-speaking"
    static let definitions: [(String,String,String)] = [
        ("table","speakingSessions","""
        CREATE TABLE speakingSessions(
          owner TEXT NOT NULL REFERENCES profiles(id) ON DELETE RESTRICT,
          session TEXT NOT NULL CHECK(length(session)=36),
          ended INTEGER NOT NULL CHECK(ended IN (0,1)),
          generation INTEGER NOT NULL CHECK(generation>0), UNIQUE(owner,generation),
          PRIMARY KEY(owner,session)) WITHOUT ROWID
        """),
        ("table","speakingEvents","""
        CREATE TABLE speakingEvents(
          owner TEXT NOT NULL, session TEXT NOT NULL, event TEXT NOT NULL CHECK(length(event)=36),
          attempt TEXT NOT NULL CHECK(length(attempt)=36), occurredMs INTEGER NOT NULL CHECK(occurredMs>=0),
          learningDay TEXT NOT NULL CHECK(length(learningDay)=10),
          mediaKind TEXT CHECK(mediaKind IS NULL OR mediaKind IN ('clipSaved','clipHeard')),
          payload BLOB NOT NULL CHECK(typeof(payload)='blob' AND length(payload) BETWEEN 1 AND 16384),
          PRIMARY KEY(owner,event),
          FOREIGN KEY(owner,session) REFERENCES speakingSessions(owner,session)) WITHOUT ROWID
        """),
        ("table","speakingStory","""
        CREATE TABLE speakingStory(
          owner TEXT PRIMARY KEY NOT NULL REFERENCES profiles(id), session TEXT NOT NULL,
          payload BLOB NOT NULL CHECK(typeof(payload)='blob' AND length(payload) BETWEEN 1 AND 524288),
          FOREIGN KEY(owner,session) REFERENCES speakingSessions(owner,session)) WITHOUT ROWID
        """),
        ("table","speakingBookmark","""
        CREATE TABLE speakingBookmark(
          owner TEXT PRIMARY KEY NOT NULL REFERENCES profiles(id),
          session TEXT NOT NULL, payload BLOB CHECK(payload IS NULL OR (typeof(payload)='blob' AND length(payload) BETWEEN 1 AND 2048)),
          FOREIGN KEY(owner,session) REFERENCES speakingSessions(owner,session)) WITHOUT ROWID
        """),
        ("table","speakingClips","""
        CREATE TABLE speakingClips(
          clip TEXT PRIMARY KEY NOT NULL CHECK(length(clip)=36), owner TEXT NOT NULL, session TEXT NOT NULL,
          attempt TEXT NOT NULL CHECK(length(attempt)=36), size INTEGER NOT NULL CHECK(size BETWEEN 1 AND 8388608),
          duration INTEGER NOT NULL CHECK(duration BETWEEN 1 AND 61000),
          checksum TEXT NOT NULL CHECK(length(checksum)=64), exampleLine TEXT CHECK(exampleLine IS NULL OR length(exampleLine)=3), createdMs INTEGER NOT NULL CHECK(createdMs>=0),
          state TEXT NOT NULL CHECK(state IN ('staging','available','pending','deleted')),
          stagingOrigin BLOB CHECK(stagingOrigin IS NULL OR (typeof(stagingOrigin)='blob' AND length(stagingOrigin) BETWEEN 1 AND 16384)),
          deletion TEXT UNIQUE CHECK(deletion IS NULL OR length(deletion)=36),
          removedDevice INTEGER, removedInode INTEGER,
          CHECK((state='staging')=(stagingOrigin IS NOT NULL)), CHECK((removedDevice IS NULL)=(removedInode IS NULL)),
          CHECK(removedDevice IS NULL OR deletion IS NOT NULL),
          CHECK((deletion IS NOT NULL)=(state IN ('pending','deleted'))),
          FOREIGN KEY(owner,session) REFERENCES speakingSessions(owner,session)) WITHOUT ROWID
        """),
        ("table","speakingClipLinks","""
        CREATE TABLE speakingClipLinks(
          owner TEXT NOT NULL, event TEXT NOT NULL, clip TEXT NOT NULL REFERENCES speakingClips(clip),
          PRIMARY KEY(owner,event), FOREIGN KEY(owner,event) REFERENCES speakingEvents(owner,event)) WITHOUT ROWID
        """),
        ("index","speakingClipSession","CREATE INDEX speakingClipSession ON speakingClips(owner,session,createdMs,clip)"),
        ("trigger","speakingEventNoUpdate","CREATE TRIGGER speakingEventNoUpdate BEFORE UPDATE ON speakingEvents BEGIN SELECT RAISE(ABORT,'immutable speaking fact'); END"),
        ("trigger","speakingEventNoDelete","CREATE TRIGGER speakingEventNoDelete BEFORE DELETE ON speakingEvents BEGIN SELECT RAISE(ABORT,'immutable speaking fact'); END"),
        ("trigger","speakingClipTransitions","""
        CREATE TRIGGER speakingClipTransitions BEFORE UPDATE ON speakingClips
        WHEN NEW.owner<>OLD.owner OR NEW.session<>OLD.session OR NEW.attempt<>OLD.attempt OR NEW.clip<>OLD.clip OR
             NEW.exampleLine IS NOT OLD.exampleLine OR NEW.size<>OLD.size OR NEW.duration<>OLD.duration OR NEW.checksum<>OLD.checksum OR NEW.createdMs<>OLD.createdMs OR
             NOT ((OLD.state='staging' AND NEW.state='available') OR (OLD.state='available' AND NEW.state='pending') OR
                  (OLD.state='pending' AND NEW.state='deleted' AND NEW.deletion=OLD.deletion AND NEW.removedInode IS OLD.removedInode AND NEW.removedDevice IS OLD.removedDevice))
        BEGIN SELECT RAISE(ABORT,'invalid clip transition'); END
        """),
        ("trigger","speakingClipPreserveHistory","CREATE TRIGGER speakingClipPreserveHistory BEFORE DELETE ON speakingClips WHEN OLD.state<>'staging' BEGIN SELECT RAISE(ABORT,'preserve saved clip history'); END"),
        ("trigger","speakingSessionNoRevive","CREATE TRIGGER speakingSessionNoRevive BEFORE UPDATE ON speakingSessions WHEN OLD.ended=1 OR NEW.ended<>1 OR NEW.owner<>OLD.owner OR NEW.session<>OLD.session OR NEW.generation<>OLD.generation BEGIN SELECT RAISE(ABORT,'closed speaking session'); END")
    ]
    static func install(_ db:Database) throws {
        guard try Int.fetchOne(db,sql:"PRAGMA user_version")==6,
              try Int.fetchOne(db,sql:"PRAGMA application_id")==StudioSchema.applicationID else {throw StoreError.unsupportedSchema}
        for d in definitions {try db.execute(sql:d.2)}
        try validate(db)
        try db.execute(sql:"PRAGMA user_version=7")
    }
    static func validate(_ db:Database) throws {
        for (kind,name,sql) in definitions {
            let actual=try String.fetchOne(db,sql:"SELECT sql FROM sqlite_schema WHERE type=? AND name=?",arguments:[kind,name])
            guard actual?.split(whereSeparator:{$0.isWhitespace})==sql.split(whereSeparator:{$0.isWhitespace}) else {throw StoreError.damaged}
        }
        let triggers=try String.fetchAll(db,sql:"SELECT name FROM sqlite_schema WHERE type='trigger' AND tbl_name IN ('speakingSessions','speakingEvents','speakingStory','speakingBookmark','speakingClips','speakingClipLinks')")
        guard Set(triggers)==Set(definitions.filter{$0.0=="trigger"}.map{$0.1}) else {throw StoreError.damaged}
    }
}
