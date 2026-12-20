import GRDB

enum OfflineCourseSchema {
    static let columns = [
        "offlinePacks": "id version digest manifest",
        "offlineMedia": "packID id kind digest payload",
        "offlineIdentities": "packID token kind",
        "offlineItemKeys": "packID lessonID itemID token active",
        "offlineCompletions": "profileID packID token completedAt"
    ]
    static func install(_ db: Database) throws {
        try db.execute(sql: """
            CREATE TABLE offlinePacks (
                id TEXT PRIMARY KEY NOT NULL, version INTEGER NOT NULL CHECK(version>0),
                digest TEXT NOT NULL CHECK(length(digest)=64), manifest BLOB NOT NULL);
            CREATE TABLE offlineMedia (
                packID TEXT NOT NULL REFERENCES offlinePacks(id), id TEXT NOT NULL,
                kind TEXT NOT NULL CHECK(kind IN ('image','audio')), digest TEXT NOT NULL CHECK(length(digest)=64),
                payload BLOB NOT NULL CHECK(length(payload)>0), PRIMARY KEY(packID,id));
            CREATE TABLE offlineIdentities (
                packID TEXT NOT NULL REFERENCES offlinePacks(id), token TEXT NOT NULL,
                kind TEXT NOT NULL, PRIMARY KEY(packID,token));
            CREATE TABLE offlineItemKeys (
                packID TEXT NOT NULL, lessonID TEXT NOT NULL, itemID TEXT NOT NULL, token TEXT NOT NULL,
                active INTEGER NOT NULL CHECK(active IN (0,1)), PRIMARY KEY(packID,lessonID,itemID),
                FOREIGN KEY(packID,token) REFERENCES offlineIdentities(packID,token));
            CREATE UNIQUE INDEX offline_one_active_identity ON offlineItemKeys(packID,token) WHERE active=1;
            CREATE TABLE offlineCompletions (
                profileID TEXT NOT NULL REFERENCES profiles(id), packID TEXT NOT NULL, token TEXT NOT NULL,
                completedAt INTEGER NOT NULL CHECK(completedAt>=0), PRIMARY KEY(profileID,packID,token),
                FOREIGN KEY(packID,token) REFERENCES offlineIdentities(packID,token));
            PRAGMA user_version=3;
            """)
    }
}
