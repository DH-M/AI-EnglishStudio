import GRDB

/// The first released production schema has two independently transactional migrations.
/// No P0/P1 probe file is ever treated as an older version of this database.
enum StudioSchema {
    static let names = ["studio-v1-core", "studio-v2-learning", "studio-v3-offline-courses", "studio-v4-course-evidence", "studio-v5-room-listening", "studio-v6-personal-knowledge", "studio-v7-offline-speaking"]
    static let applicationID = 1163088964
    static func migrator() -> DatabaseMigrator {
        var migrator = DatabaseMigrator()
        migrator.registerMigration(names[0]) { db in
            try db.execute(sql: """
                PRAGMA application_id = 1163088964;
                CREATE TABLE profiles (
                    id TEXT NOT NULL PRIMARY KEY CHECK(length(trim(id))>0),
                    displayName TEXT NOT NULL,
                    goal TEXT NOT NULL,
                    locale TEXT NOT NULL,
                    createdAt INTEGER NOT NULL CHECK(typeof(createdAt)='integer' AND createdAt>=0),
                    updatedAt INTEGER NOT NULL CHECK(typeof(updatedAt)='integer' AND updatedAt>=0),
                    CHECK(updatedAt>=createdAt),
                    CHECK(length(trim(locale))>0)
                );
                CREATE TABLE captures (
                    id TEXT NOT NULL PRIMARY KEY CHECK(length(trim(id))>0),
                    profileID TEXT NOT NULL REFERENCES profiles(id) ON DELETE RESTRICT,
                    inputMode TEXT NOT NULL CHECK(inputMode IN ('text','audio','mixed')),
                    rawText TEXT,
                    createdAt INTEGER NOT NULL CHECK(typeof(createdAt)='integer' AND createdAt>=0),
                    updatedAt INTEGER NOT NULL CHECK(typeof(updatedAt)='integer' AND updatedAt>=0),
                    CHECK(updatedAt>=createdAt),
                    CHECK((inputMode='audio' AND rawText IS NULL) OR (inputMode IN ('text','mixed') AND length(trim(coalesce(rawText,'')))>0))
                );
                PRAGMA user_version = 1;
                """)
            try StudioDatabase.validateStructure(db,version:1)
        }
        migrator.registerMigration(names[1]) { db in
            try db.execute(sql: """
                CREATE TABLE courses (
                    id TEXT NOT NULL PRIMARY KEY CHECK(length(trim(id))>0),
                    title TEXT NOT NULL,
                    summary TEXT NOT NULL,
                    level TEXT NOT NULL,
                    locale TEXT NOT NULL,
                    version INTEGER NOT NULL CHECK(typeof(version)='integer' AND version>=0),
                    createdAt INTEGER NOT NULL CHECK(typeof(createdAt)='integer' AND createdAt>=0),
                    updatedAt INTEGER NOT NULL CHECK(typeof(updatedAt)='integer' AND updatedAt>=0),
                    CHECK(updatedAt>=createdAt),
                    CHECK(version>=1 AND length(trim(title))>0)
                );
                CREATE TABLE scenes (
                    id TEXT NOT NULL PRIMARY KEY CHECK(length(trim(id))>0),
                    courseID TEXT NOT NULL REFERENCES courses(id) ON DELETE RESTRICT,
                    title TEXT NOT NULL,
                    createdAt INTEGER NOT NULL CHECK(typeof(createdAt)='integer' AND createdAt>=0),
                    updatedAt INTEGER NOT NULL CHECK(typeof(updatedAt)='integer' AND updatedAt>=0),
                    CHECK(updatedAt>=createdAt),
                    UNIQUE(id,courseID)
                );
                CREATE TABLE courseUnits (
                    id TEXT NOT NULL PRIMARY KEY CHECK(length(trim(id))>0),
                    courseID TEXT NOT NULL REFERENCES courses(id) ON DELETE RESTRICT,
                    title TEXT NOT NULL,
                    position INTEGER NOT NULL CHECK(typeof(position)='integer' AND position>=0),
                    createdAt INTEGER NOT NULL CHECK(typeof(createdAt)='integer' AND createdAt>=0),
                    updatedAt INTEGER NOT NULL CHECK(typeof(updatedAt)='integer' AND updatedAt>=0),
                    CHECK(updatedAt>=createdAt),
                    UNIQUE(courseID,position)
                );
                CREATE TABLE lessons (
                    id TEXT NOT NULL PRIMARY KEY CHECK(length(trim(id))>0),
                    unitID TEXT NOT NULL REFERENCES courseUnits(id) ON DELETE RESTRICT,
                    sceneID TEXT REFERENCES scenes(id) ON DELETE RESTRICT,
                    title TEXT NOT NULL,
                    goal TEXT NOT NULL,
                    estimatedMinutes INTEGER NOT NULL CHECK(typeof(estimatedMinutes)='integer' AND estimatedMinutes>=0),
                    position INTEGER NOT NULL CHECK(typeof(position)='integer' AND position>=0),
                    createdAt INTEGER NOT NULL CHECK(typeof(createdAt)='integer' AND createdAt>=0),
                    updatedAt INTEGER NOT NULL CHECK(typeof(updatedAt)='integer' AND updatedAt>=0),
                    CHECK(updatedAt>=createdAt),
                    UNIQUE(unitID,position),
                    CHECK(estimatedMinutes>=0)
                );
                CREATE TABLE contentBlocks (
                    id TEXT NOT NULL PRIMARY KEY CHECK(length(trim(id))>0),
                    lessonID TEXT NOT NULL REFERENCES lessons(id) ON DELETE RESTRICT,
                    kind TEXT NOT NULL,
                    payload TEXT NOT NULL,
                    position INTEGER NOT NULL CHECK(typeof(position)='integer' AND position>=0),
                    createdAt INTEGER NOT NULL CHECK(typeof(createdAt)='integer' AND createdAt>=0),
                    updatedAt INTEGER NOT NULL CHECK(typeof(updatedAt)='integer' AND updatedAt>=0),
                    CHECK(updatedAt>=createdAt),
                    UNIQUE(lessonID,position)
                );
                CREATE TABLE exercises (
                    id TEXT NOT NULL PRIMARY KEY CHECK(length(trim(id))>0),
                    lessonID TEXT NOT NULL REFERENCES lessons(id) ON DELETE RESTRICT,
                    kind TEXT NOT NULL,
                    prompt TEXT NOT NULL,
                    answerSpec TEXT NOT NULL,
                    feedback TEXT NOT NULL,
                    createdAt INTEGER NOT NULL CHECK(typeof(createdAt)='integer' AND createdAt>=0),
                    updatedAt INTEGER NOT NULL CHECK(typeof(updatedAt)='integer' AND updatedAt>=0),
                    CHECK(updatedAt>=createdAt)
                );
                CREATE TABLE resources (
                    id TEXT NOT NULL PRIMARY KEY CHECK(length(trim(id))>0),
                    lessonID TEXT REFERENCES lessons(id) ON DELETE RESTRICT,
                    relativePath TEXT NOT NULL,
                    mediaType TEXT NOT NULL,
                    checksum TEXT NOT NULL,
                    source TEXT NOT NULL,
                    license TEXT NOT NULL,
                    createdAt INTEGER NOT NULL CHECK(typeof(createdAt)='integer' AND createdAt>=0),
                    updatedAt INTEGER NOT NULL CHECK(typeof(updatedAt)='integer' AND updatedAt>=0),
                    CHECK(updatedAt>=createdAt),
                    CHECK(length(checksum)=64 AND checksum NOT GLOB '*[^a-f0-9]*'),
                    CHECK(length(relativePath)>0 AND relativePath NOT LIKE '/%' AND instr(relativePath,':')=0 AND instr(relativePath,char(92))=0 AND instr('/'||relativePath||'/','/../')=0 AND instr('/'||relativePath||'/','/./')=0 AND instr('/'||relativePath||'/','//')=0)
                );
                CREATE TABLE knowledge (
                    id TEXT NOT NULL PRIMARY KEY CHECK(length(trim(id))>0),
                    kind TEXT NOT NULL CHECK(kind IN ('word','phrase','sentencePattern','pronunciation','grammar','sceneExpression')),
                    content TEXT NOT NULL,
                    meaning TEXT NOT NULL,
                    difficulty INTEGER NOT NULL CHECK(typeof(difficulty)='integer' AND difficulty>=0),
                    createdAt INTEGER NOT NULL CHECK(typeof(createdAt)='integer' AND createdAt>=0),
                    updatedAt INTEGER NOT NULL CHECK(typeof(updatedAt)='integer' AND updatedAt>=0),
                    CHECK(updatedAt>=createdAt),
                    CHECK(length(trim(content))>0 AND difficulty>=0)
                );
                CREATE TABLE pronunciations (
                    id TEXT NOT NULL PRIMARY KEY CHECK(length(trim(id))>0),
                    knowledgeID TEXT NOT NULL REFERENCES knowledge(id) ON DELETE RESTRICT,
                    ipa TEXT NOT NULL,
                    accent TEXT NOT NULL,
                    syllables TEXT NOT NULL,
                    stress TEXT NOT NULL,
                    resourceID TEXT REFERENCES resources(id) ON DELETE RESTRICT,
                    createdAt INTEGER NOT NULL CHECK(typeof(createdAt)='integer' AND createdAt>=0),
                    updatedAt INTEGER NOT NULL CHECK(typeof(updatedAt)='integer' AND updatedAt>=0),
                    CHECK(updatedAt>=createdAt)
                );
                CREATE TABLE knowledgeRelations (
                    id TEXT NOT NULL PRIMARY KEY CHECK(length(trim(id))>0),
                    sourceID TEXT NOT NULL REFERENCES knowledge(id) ON DELETE RESTRICT,
                    targetID TEXT NOT NULL REFERENCES knowledge(id) ON DELETE RESTRICT,
                    kind TEXT NOT NULL,
                    createdAt INTEGER NOT NULL CHECK(typeof(createdAt)='integer' AND createdAt>=0),
                    updatedAt INTEGER NOT NULL CHECK(typeof(updatedAt)='integer' AND updatedAt>=0),
                    CHECK(updatedAt>=createdAt),
                    CHECK(sourceID<>targetID),
                    UNIQUE(sourceID,targetID,kind)
                );
                CREATE TABLE examples (
                    id TEXT NOT NULL PRIMARY KEY CHECK(length(trim(id))>0),
                    knowledgeID TEXT NOT NULL REFERENCES knowledge(id) ON DELETE RESTRICT,
                    text TEXT NOT NULL,
                    context TEXT NOT NULL,
                    source TEXT NOT NULL,
                    createdAt INTEGER NOT NULL CHECK(typeof(createdAt)='integer' AND createdAt>=0),
                    updatedAt INTEGER NOT NULL CHECK(typeof(updatedAt)='integer' AND updatedAt>=0),
                    CHECK(updatedAt>=createdAt)
                );
                CREATE TABLE revisions (
                    id TEXT NOT NULL PRIMARY KEY CHECK(length(trim(id))>0),
                    captureID TEXT NOT NULL REFERENCES captures(id) ON DELETE CASCADE,
                    kind TEXT NOT NULL CHECK(kind IN ('transcript','correction','expression','manual')),
                    text TEXT NOT NULL,
                    source TEXT NOT NULL,
                    ordinal INTEGER NOT NULL CHECK(typeof(ordinal)='integer' AND ordinal>=0),
                    createdAt INTEGER NOT NULL CHECK(typeof(createdAt)='integer' AND createdAt>=0),
                    updatedAt INTEGER NOT NULL CHECK(typeof(updatedAt)='integer' AND updatedAt>=0),
                    CHECK(updatedAt>=createdAt),
                    UNIQUE(captureID,ordinal),
                    CHECK(ordinal>=1 AND length(trim(text))>0)
                );
                CREATE TABLE extractions (
                    id TEXT NOT NULL PRIMARY KEY CHECK(length(trim(id))>0),
                    captureID TEXT NOT NULL REFERENCES captures(id) ON DELETE CASCADE,
                    phrase TEXT NOT NULL,
                    meaning TEXT NOT NULL,
                    example TEXT NOT NULL,
                    createdAt INTEGER NOT NULL CHECK(typeof(createdAt)='integer' AND createdAt>=0),
                    updatedAt INTEGER NOT NULL CHECK(typeof(updatedAt)='integer' AND updatedAt>=0),
                    CHECK(updatedAt>=createdAt)
                );
                CREATE TABLE events (
                    id TEXT NOT NULL PRIMARY KEY CHECK(length(trim(id))>0),
                    profileID TEXT NOT NULL REFERENCES profiles(id) ON DELETE RESTRICT,
                    knowledgeID TEXT REFERENCES knowledge(id) ON DELETE RESTRICT,
                    lessonID TEXT REFERENCES lessons(id) ON DELETE RESTRICT,
                    kind TEXT NOT NULL,
                    result TEXT NOT NULL,
                    createdAt INTEGER NOT NULL CHECK(typeof(createdAt)='integer' AND createdAt>=0),
                    updatedAt INTEGER NOT NULL CHECK(typeof(updatedAt)='integer' AND updatedAt>=0),
                    CHECK(updatedAt>=createdAt),
                    UNIQUE(id,profileID,knowledgeID)
                );
                CREATE TABLE assessments (
                    id TEXT NOT NULL PRIMARY KEY CHECK(length(trim(id))>0),
                    profileID TEXT NOT NULL REFERENCES profiles(id) ON DELETE RESTRICT,
                    knowledgeID TEXT NOT NULL REFERENCES knowledge(id) ON DELETE RESTRICT,
                    dimension TEXT NOT NULL CHECK(dimension IN ('visualComprehension','readingComprehension','listeningComprehension','speaking','spelling','sceneUse','soundDiscrimination','pronunciationClarity','phonics','ipaRecognition','chunkComprehension','explanationInEnglish')),
                    eventID TEXT NOT NULL REFERENCES events(id) ON DELETE RESTRICT,
                    level INTEGER NOT NULL CHECK(typeof(level)='integer' AND level>=0),
                    evidence TEXT NOT NULL,
                    createdAt INTEGER NOT NULL CHECK(typeof(createdAt)='integer' AND createdAt>=0),
                    updatedAt INTEGER NOT NULL CHECK(typeof(updatedAt)='integer' AND updatedAt>=0),
                    CHECK(updatedAt>=createdAt),
                    FOREIGN KEY(eventID,profileID,knowledgeID) REFERENCES events(id,profileID,knowledgeID) ON DELETE RESTRICT,
                    CHECK(level BETWEEN 0 AND 6 AND length(trim(evidence))>0)
                );
                CREATE TABLE reviews (
                    id TEXT NOT NULL PRIMARY KEY CHECK(length(trim(id))>0),
                    profileID TEXT NOT NULL REFERENCES profiles(id) ON DELETE RESTRICT,
                    knowledgeID TEXT NOT NULL REFERENCES knowledge(id) ON DELETE RESTRICT,
                    dimension TEXT NOT NULL CHECK(dimension IN ('visualComprehension','readingComprehension','listeningComprehension','speaking','spelling','sceneUse','soundDiscrimination','pronunciationClarity','phonics','ipaRecognition','chunkComprehension','explanationInEnglish')),
                    state TEXT NOT NULL CHECK(state IN ('due','reviewed','suspended')),
                    dueAt INTEGER NOT NULL CHECK(typeof(dueAt)='integer' AND dueAt>=0),
                    intervalDays INTEGER NOT NULL CHECK(typeof(intervalDays)='integer' AND intervalDays>=0),
                    createdAt INTEGER NOT NULL CHECK(typeof(createdAt)='integer' AND createdAt>=0),
                    updatedAt INTEGER NOT NULL CHECK(typeof(updatedAt)='integer' AND updatedAt>=0),
                    CHECK(updatedAt>=createdAt),
                    CHECK(intervalDays>=0 AND dueAt>=0)
                );
                CREATE TABLE reviewAttempts (
                    id TEXT NOT NULL PRIMARY KEY CHECK(length(trim(id))>0),
                    reviewID TEXT NOT NULL REFERENCES reviews(id) ON DELETE RESTRICT,
                    occurredAt INTEGER NOT NULL CHECK(typeof(occurredAt)='integer' AND occurredAt>=0),
                    outcome TEXT NOT NULL CHECK(outcome IN ('recalled','prompted','notRecalled'))
                );
                CREATE INDEX reviewAttempts_by_time ON reviewAttempts(reviewID,occurredAt,id);
                CREATE TRIGGER review_attempt_append_only BEFORE UPDATE ON reviewAttempts
                BEGIN SELECT RAISE(ABORT,'immutable observation'); END;
                CREATE TABLE jobs (
                    id TEXT NOT NULL PRIMARY KEY CHECK(length(trim(id))>0),
                    captureID TEXT NOT NULL REFERENCES captures(id) ON DELETE CASCADE,
                    kind TEXT NOT NULL,
                    state TEXT NOT NULL CHECK(state IN ('pending','completed','failed')),
                    providerID TEXT,
                    retryCount INTEGER NOT NULL CHECK(typeof(retryCount)='integer' AND retryCount>=0),
                    createdAt INTEGER NOT NULL CHECK(typeof(createdAt)='integer' AND createdAt>=0),
                    updatedAt INTEGER NOT NULL CHECK(typeof(updatedAt)='integer' AND updatedAt>=0),
                    CHECK(updatedAt>=createdAt),
                    CHECK(retryCount>=0)
                );
                CREATE INDEX events_profile_time ON events(profileID,createdAt,id);
                CREATE INDEX assessments_scope_time ON assessments(profileID,knowledgeID,dimension,createdAt,id);
                CREATE INDEX reviews_due ON reviews(profileID,state,dueAt,id);
                CREATE INDEX captures_profile_time ON captures(profileID,createdAt,id);
                CREATE INDEX knowledge_kind ON knowledge(kind,content,id);
                CREATE INDEX pronunciations_item ON pronunciations(knowledgeID);
                CREATE INDEX jobs_state ON jobs(state,createdAt,id);
                CREATE TRIGGER capture_preserve_original BEFORE UPDATE OF profileID,inputMode,rawText,createdAt ON captures
                BEGIN SELECT RAISE(ABORT,'immutable capture'); END;
                CREATE TRIGGER correction_append_only BEFORE UPDATE ON revisions BEGIN SELECT RAISE(ABORT,'immutable revision'); END;
                CREATE TRIGGER lesson_scene_insert BEFORE INSERT ON lessons WHEN NEW.sceneID IS NOT NULL AND NOT EXISTS
                (SELECT 1 FROM courseUnits u JOIN scenes s ON u.courseID=s.courseID WHERE u.id=NEW.unitID AND s.id=NEW.sceneID)
                BEGIN SELECT RAISE(ABORT,'unrelated scene'); END;
                CREATE TRIGGER lesson_scene_update BEFORE UPDATE OF sceneID,unitID ON lessons WHEN NEW.sceneID IS NOT NULL AND NOT EXISTS
                (SELECT 1 FROM courseUnits u JOIN scenes s ON u.courseID=s.courseID WHERE u.id=NEW.unitID AND s.id=NEW.sceneID)
                BEGIN SELECT RAISE(ABORT,'unrelated scene'); END;
                CREATE TRIGGER used_scene_course_update BEFORE UPDATE OF courseID ON scenes WHEN EXISTS
                (SELECT 1 FROM lessons l JOIN courseUnits u ON l.unitID=u.id WHERE l.sceneID=OLD.id AND u.courseID<>NEW.courseID)
                BEGIN SELECT RAISE(ABORT,'unrelated scene'); END;
                CREATE TRIGGER used_unit_course_update BEFORE UPDATE OF courseID ON courseUnits WHEN EXISTS
                (SELECT 1 FROM lessons l JOIN scenes s ON l.sceneID=s.id WHERE l.unitID=OLD.id AND s.courseID<>NEW.courseID)
                BEGIN SELECT RAISE(ABORT,'unrelated scene'); END;
                PRAGMA user_version = 2;
                """)
            try AudioSchema.install(db)
            try StudioDatabase.validateStructure(db,version:2)
        }
        migrator.registerMigration(names[2]) { db in
            try OfflineCourseSchema.install(db)
            try StudioDatabase.validateStructure(db,version:3)
        }
        migrator.registerMigration(names[3]) { db in
            try CourseEvidenceSchema.install(db)
            try StudioDatabase.validateStructure(db,version:4)
        }
        migrator.registerMigration(names[4]) { db in
            try ListeningSchema.install(db)
            try StudioDatabase.validateStructure(db,version:5)
        }
        migrator.registerMigration(names[5]) { db in
            try PersonalKnowledgeSchema.install(db)
            try StudioDatabase.validateStructure(db,version:6)
        }
        migrator.registerMigration(names[6]) { db in
            try SpeakingSchema.install(db)
            try StudioDatabase.validateStructure(db,version:7)
        }
        return migrator
    }
}
