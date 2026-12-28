-- Frozen schema text from the released v6 contract at a56664cbb119d00ab17462bfcdcc0392cef16039.
-- Applied to the independent v4 and v5 fixtures; never executes a shipping migration.
CREATE TABLE personalAIHeads(
profileID TEXT NOT NULL PRIMARY KEY REFERENCES profiles(id) ON DELETE RESTRICT,
revision INTEGER NOT NULL CHECK(typeof(revision)='integer' AND revision>=0)
) WITHOUT ROWID;
CREATE TABLE personalAIReceipts(
profileID TEXT NOT NULL REFERENCES personalAIHeads(profileID) ON DELETE RESTRICT,
sessionID TEXT NOT NULL CHECK(typeof(sessionID)='text' AND length(sessionID)=36),
PRIMARY KEY(profileID,sessionID)
) WITHOUT ROWID;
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
) WITHOUT ROWID;
CREATE INDEX personalAINewest ON personalAICards(profileID,createdSeconds DESC,cardID);
CREATE INDEX personalAIScenes ON personalAICards(profileID,courseID,courseVersion,sceneID,createdSeconds DESC,cardID);
CREATE TRIGGER personalAIReceiptNoEdit BEFORE UPDATE ON personalAIReceipts
BEGIN SELECT RAISE(ABORT,'immutable receipt'); END;
CREATE TRIGGER personalAIReceiptNoDelete BEFORE DELETE ON personalAIReceipts
BEGIN SELECT RAISE(ABORT,'immutable receipt'); END;

PRAGMA user_version=6;
INSERT INTO grdb_migrations VALUES('studio-v6-personal-knowledge');
INSERT INTO personalAIHeads VALUES('local-owner',2);
INSERT INTO personalAIReceipts VALUES('local-owner','A0000000-0000-4000-8000-000000000001');
INSERT INTO personalAICards(profileID,cardID,title,explanation,createdSeconds,modifiedSeconds,revision)
VALUES('local-owner','B0000000-0000-4000-8000-000000000001','fixture','independent old knowledge',2.0,2.0,1);
CREATE TABLE userSpeakingExtension(id TEXT PRIMARY KEY, text TEXT NOT NULL);
INSERT INTO userSpeakingExtension VALUES('preserve','independent user extension');
