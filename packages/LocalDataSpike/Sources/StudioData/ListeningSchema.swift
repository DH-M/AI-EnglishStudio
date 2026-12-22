import GRDB

/// No P0-P4.1 tables, media, checkpoints or R2 sandbox are copied, renamed, or deleted.
enum ListeningSchema {
    static let columns = [
        "listeningCheckpoints": "profileID revision sessionID courseVersion payload",
        "listeningFacts": "seq eventID profileID revision sessionID courseVersion attemptID taskID kind detail occurredMs localDay zoneID creditRule"
    ]
    static func install(_ db: Database) throws {
        try db.execute(sql: """
            CREATE TABLE listeningCheckpoints(
              profileID TEXT PRIMARY KEY NOT NULL REFERENCES profiles(id),
              revision INTEGER NOT NULL CHECK(revision>0),
              sessionID TEXT NOT NULL, courseVersion INTEGER NOT NULL CHECK(courseVersion>0),
              payload BLOB NOT NULL CHECK(typeof(payload)='blob' AND length(payload) BETWEEN 1 AND 524288));
            CREATE TABLE listeningFacts(
              seq INTEGER PRIMARY KEY, eventID TEXT NOT NULL UNIQUE,
              profileID TEXT NOT NULL REFERENCES profiles(id),
              revision INTEGER NOT NULL CHECK(revision>0), sessionID TEXT NOT NULL,
              courseVersion INTEGER NOT NULL CHECK(courseVersion>0), attemptID TEXT NOT NULL, taskID TEXT NOT NULL,
              kind TEXT NOT NULL, detail TEXT NOT NULL, occurredMs INTEGER NOT NULL CHECK(occurredMs>=0),
              localDay TEXT NOT NULL CHECK(length(localDay)=10), zoneID TEXT NOT NULL,
              creditRule INTEGER NOT NULL CHECK(creditRule IN (0,1)),
              CHECK((kind='completed') = (creditRule=1)),
              CHECK(creditRule=0 OR taskID IN ('S04a','S04b','S04c','S05')),
              CHECK(kind NOT IN ('completed','extensionCompleted') OR detail IN
                ('independentFirst','afterRetry','assisted','afterDemo','visualOnly','afterReplay','slow','corrected')),
              CHECK(kind!='extensionCompleted' OR taskID NOT IN ('S04a','S04b','S04c','S05')));
            CREATE INDEX listeningRevision ON listeningFacts(profileID,revision,seq);
            CREATE INDEX listeningCredits ON listeningFacts(profileID,localDay,taskID,seq) WHERE creditRule=1;
            CREATE INDEX listeningExtension ON listeningFacts(profileID,sessionID) WHERE kind='extensionCompleted';
            CREATE TRIGGER listeningFactImmutable BEFORE UPDATE ON listeningFacts
            BEGIN SELECT RAISE(ABORT,'immutable listening event'); END;
            CREATE TRIGGER listeningFactNoDeletion BEFORE DELETE ON listeningFacts
            BEGIN SELECT RAISE(ABORT,'immutable listening event'); END;
            PRAGMA user_version=5;
            """)
    }
}
