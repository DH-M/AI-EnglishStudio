-- Isolated design candidate. No GRDB migration number or shipping registration.
-- Every primary identity, lookup and replay boundary is profile scoped.
CREATE TABLE labKnowledgeReceipt (
    profileID TEXT NOT NULL REFERENCES profiles(id) ON DELETE RESTRICT,
    extractionID TEXT NOT NULL,
    PRIMARY KEY(profileID, extractionID)
) WITHOUT ROWID;
CREATE TABLE labKnowledgeCard (
    profileID TEXT NOT NULL REFERENCES profiles(id) ON DELETE RESTRICT,
    cardID TEXT NOT NULL, title TEXT NOT NULL, explanation TEXT NOT NULL,
    word TEXT, phrase TEXT, example TEXT, caveat TEXT,
    courseID TEXT, courseVersion TEXT, sceneID TEXT, knowledgeID TEXT, courseExcerpt TEXT,
    createdMs INTEGER NOT NULL CHECK(typeof(createdMs)='integer' AND createdMs>=0),
    modifiedMs INTEGER NOT NULL CHECK(typeof(modifiedMs)='integer' AND modifiedMs>=createdMs),
    revision INTEGER NOT NULL CHECK(typeof(revision)='integer' AND revision>=0),
    PRIMARY KEY(profileID, cardID),
    CHECK ((courseID IS NULL AND courseVersion IS NULL AND sceneID IS NULL AND knowledgeID IS NULL AND courseExcerpt IS NULL)
       OR (courseID IS NOT NULL AND courseVersion IS NOT NULL AND sceneID IS NOT NULL))
) WITHOUT ROWID;
CREATE INDEX labKnowledgeByProfileDate ON labKnowledgeCard(profileID,createdMs DESC,cardID);
CREATE INDEX labKnowledgeByProfileScene ON labKnowledgeCard(profileID,courseID,courseVersion,sceneID,createdMs DESC);
