import GRDB

/// Additive migration. P2 audio, user data, P3 item identities and completions are not rewritten.
enum CourseEvidenceSchema {
    static let columns = [
        "courseActivityMap": "packID token mode dimensions hasChoice needsListening choiceCount answerIndex",
        "courseActivityKnowledge": "packID token position knowledgeID",
        "courseFactContext": "eventID attemptID packID version lessonID itemID token mode dimensions assisted heardModel choiceIndex",
        "courseFactKnowledge": "eventID position knowledgeID"
    ]
    static func install(_ db: Database) throws {
        try db.execute(sql: """
            CREATE TABLE courseActivityMap(
              packID TEXT NOT NULL, token TEXT NOT NULL, mode TEXT NOT NULL, dimensions TEXT NOT NULL,
              hasChoice INTEGER NOT NULL CHECK(hasChoice IN(0,1)), needsListening INTEGER NOT NULL CHECK(needsListening IN(0,1)),
              choiceCount INTEGER NOT NULL CHECK(choiceCount>=0), answerIndex INTEGER,
              CHECK((choiceCount=0 AND answerIndex IS NULL) OR (choiceCount>=2 AND answerIndex IS NOT NULL AND answerIndex>=0 AND answerIndex<choiceCount)),
              PRIMARY KEY(packID,token), FOREIGN KEY(packID,token) REFERENCES offlineIdentities(packID,token));
            CREATE TABLE courseActivityKnowledge(
              packID TEXT NOT NULL, token TEXT NOT NULL, position INTEGER NOT NULL CHECK(position>=0),
              knowledgeID TEXT NOT NULL REFERENCES knowledge(id), PRIMARY KEY(packID,token,knowledgeID),
              UNIQUE(packID,token,position), FOREIGN KEY(packID,token) REFERENCES courseActivityMap(packID,token) ON DELETE CASCADE);
            CREATE TABLE courseFactContext(
              eventID TEXT PRIMARY KEY NOT NULL REFERENCES events(id), attemptID TEXT NOT NULL, packID TEXT NOT NULL,
              version INTEGER NOT NULL CHECK(version>0), lessonID TEXT NOT NULL, itemID TEXT NOT NULL, token TEXT NOT NULL,
              mode TEXT NOT NULL, dimensions TEXT NOT NULL, assisted INTEGER NOT NULL CHECK(assisted IN(0,1)),
              heardModel INTEGER NOT NULL CHECK(heardModel IN(0,1)), choiceIndex INTEGER, FOREIGN KEY(packID,token) REFERENCES offlineIdentities(packID,token));
            CREATE INDEX courseFactContext_attempt ON courseFactContext(attemptID);
            CREATE TABLE courseFactKnowledge(
              eventID TEXT NOT NULL REFERENCES courseFactContext(eventID), position INTEGER NOT NULL CHECK(position>=0),
              knowledgeID TEXT NOT NULL REFERENCES knowledge(id), PRIMARY KEY(eventID,knowledgeID), UNIQUE(eventID,position));
            PRAGMA user_version=4;
            """)
    }
}
