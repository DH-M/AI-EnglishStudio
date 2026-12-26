-- Frozen v5 listening table shapes at b95a536, paired with listening-v4-state.sql.
-- Only synthetic historical data; independent of all personal-library migration code.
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
INSERT INTO grdb_migrations VALUES('studio-v5-room-listening');
INSERT INTO profiles VALUES('second-fixture','Fixture 2','keep','en-US',111,111);
INSERT INTO listeningCheckpoints VALUES('local-owner',1,'10000000-0000-4000-A000-000000000001',3,X'503432');
INSERT INTO listeningFacts(eventID,profileID,revision,sessionID,courseVersion,attemptID,taskID,kind,detail,occurredMs,localDay,zoneID,creditRule)
VALUES('10000000-0000-4000-A000-000000000002','local-owner',1,'10000000-0000-4000-A000-000000000001',3,'10000000-0000-4000-A000-000000000003','S04a','completed','independentFirst',126,'2025-06-15','UTC',1);
-- Unmanaged/forward-compatible metadata: intentionally NOT a shipping P4.3 migration.
CREATE TABLE userSyntheticRecordingLink(marker TEXT PRIMARY KEY, captureID TEXT NOT NULL REFERENCES captures(id));
INSERT INTO userSyntheticRecordingLink VALUES('07F-fixture-only','copied-source');
