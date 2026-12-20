import GRDB
import StudioDomain

// Bound SQL and a single typed row projection per entity; never infer schema from user input.
extension StudioDatabase {
    static func add(_ v: LearningProfile, to db: Database) throws {
        try db.execute(sql: "INSERT INTO profiles (id, displayName, goal, locale, createdAt, updatedAt) VALUES (?, ?, ?, ?, ?, ?)", arguments: [v.id, v.displayName, v.goal, v.locale, v.createdAt, v.updatedAt])
    }
    static func readLearningProfile(_ row: Row) throws -> LearningProfile {
        LearningProfile(id: try text(row, "id"),
            displayName: try text(row, "displayName"),
            goal: try text(row, "goal"),
            locale: try text(row, "locale"),
            createdAt: try integer(row, "createdAt"),
            updatedAt: try integer(row, "updatedAt"))
    }
    static func add(_ v: Course, to db: Database) throws {
        try db.execute(sql: "INSERT INTO courses (id, title, summary, level, locale, version, createdAt, updatedAt) VALUES (?, ?, ?, ?, ?, ?, ?, ?)", arguments: [v.id, v.title, v.summary, v.level, v.locale, v.version, v.createdAt, v.updatedAt])
    }
    static func readCourse(_ row: Row) throws -> Course {
        Course(id: try text(row, "id"),
            title: try text(row, "title"),
            summary: try text(row, "summary"),
            level: try text(row, "level"),
            locale: try text(row, "locale"),
            version: try integer(row, "version"),
            createdAt: try integer(row, "createdAt"),
            updatedAt: try integer(row, "updatedAt"))
    }
    static func add(_ v: Scene, to db: Database) throws {
        try db.execute(sql: "INSERT INTO scenes (id, courseID, title, createdAt, updatedAt) VALUES (?, ?, ?, ?, ?)", arguments: [v.id, v.courseID, v.title, v.createdAt, v.updatedAt])
    }
    static func readScene(_ row: Row) throws -> Scene {
        Scene(id: try text(row, "id"),
            courseID: try text(row, "courseID"),
            title: try text(row, "title"),
            createdAt: try integer(row, "createdAt"),
            updatedAt: try integer(row, "updatedAt"))
    }
    static func add(_ v: CourseUnit, to db: Database) throws {
        try db.execute(sql: "INSERT INTO courseUnits (id, courseID, title, position, createdAt, updatedAt) VALUES (?, ?, ?, ?, ?, ?)", arguments: [v.id, v.courseID, v.title, v.position, v.createdAt, v.updatedAt])
    }
    static func readCourseUnit(_ row: Row) throws -> CourseUnit {
        CourseUnit(id: try text(row, "id"),
            courseID: try text(row, "courseID"),
            title: try text(row, "title"),
            position: try integer(row, "position"),
            createdAt: try integer(row, "createdAt"),
            updatedAt: try integer(row, "updatedAt"))
    }
    static func add(_ v: Lesson, to db: Database) throws {
        try db.execute(sql: "INSERT INTO lessons (id, unitID, sceneID, title, goal, estimatedMinutes, position, createdAt, updatedAt) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)", arguments: [v.id, v.unitID, v.sceneID, v.title, v.goal, v.estimatedMinutes, v.position, v.createdAt, v.updatedAt])
    }
    static func readLesson(_ row: Row) throws -> Lesson {
        Lesson(id: try text(row, "id"),
            unitID: try text(row, "unitID"),
            sceneID: try optionalText(row, "sceneID"),
            title: try text(row, "title"),
            goal: try text(row, "goal"),
            estimatedMinutes: try integer(row, "estimatedMinutes"),
            position: try integer(row, "position"),
            createdAt: try integer(row, "createdAt"),
            updatedAt: try integer(row, "updatedAt"))
    }
    static func add(_ v: ContentBlock, to db: Database) throws {
        try db.execute(sql: "INSERT INTO contentBlocks (id, lessonID, kind, payload, position, createdAt, updatedAt) VALUES (?, ?, ?, ?, ?, ?, ?)", arguments: [v.id, v.lessonID, v.kind, v.payload, v.position, v.createdAt, v.updatedAt])
    }
    static func readContentBlock(_ row: Row) throws -> ContentBlock {
        ContentBlock(id: try text(row, "id"),
            lessonID: try text(row, "lessonID"),
            kind: try text(row, "kind"),
            payload: try text(row, "payload"),
            position: try integer(row, "position"),
            createdAt: try integer(row, "createdAt"),
            updatedAt: try integer(row, "updatedAt"))
    }
    static func add(_ v: Exercise, to db: Database) throws {
        try db.execute(sql: "INSERT INTO exercises (id, lessonID, kind, prompt, answerSpec, feedback, createdAt, updatedAt) VALUES (?, ?, ?, ?, ?, ?, ?, ?)", arguments: [v.id, v.lessonID, v.kind, v.prompt, v.answerSpec, v.feedback, v.createdAt, v.updatedAt])
    }
    static func readExercise(_ row: Row) throws -> Exercise {
        Exercise(id: try text(row, "id"),
            lessonID: try text(row, "lessonID"),
            kind: try text(row, "kind"),
            prompt: try text(row, "prompt"),
            answerSpec: try text(row, "answerSpec"),
            feedback: try text(row, "feedback"),
            createdAt: try integer(row, "createdAt"),
            updatedAt: try integer(row, "updatedAt"))
    }
    static func add(_ v: ResourceAsset, to db: Database) throws {
        guard validRelative(v.relativePath), v.checksum.utf8.count == 64,
              v.checksum.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else { throw StoreError.invalidInput }
        try db.execute(sql: "INSERT INTO resources (id, lessonID, relativePath, mediaType, checksum, source, license, createdAt, updatedAt) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)", arguments: [v.id, v.lessonID, v.relativePath, v.mediaType, v.checksum, v.source, v.license, v.createdAt, v.updatedAt])
    }
    static func readResourceAsset(_ row: Row) throws -> ResourceAsset {
        ResourceAsset(id: try text(row, "id"),
            lessonID: try optionalText(row, "lessonID"),
            relativePath: try text(row, "relativePath"),
            mediaType: try text(row, "mediaType"),
            checksum: try text(row, "checksum"),
            source: try text(row, "source"),
            license: try text(row, "license"),
            createdAt: try integer(row, "createdAt"),
            updatedAt: try integer(row, "updatedAt"))
    }
    static func add(_ v: KnowledgeItem, to db: Database) throws {
        try db.execute(sql: "INSERT INTO knowledge (id, kind, content, meaning, difficulty, createdAt, updatedAt) VALUES (?, ?, ?, ?, ?, ?, ?)", arguments: [v.id, v.kind.rawValue, v.content, v.meaning, v.difficulty, v.createdAt, v.updatedAt])
    }
    static func readKnowledgeItem(_ row: Row) throws -> KnowledgeItem {
        KnowledgeItem(id: try text(row, "id"),
            kind: try enumValue(row, "kind", KnowledgeKind.self),
            content: try text(row, "content"),
            meaning: try text(row, "meaning"),
            difficulty: try integer(row, "difficulty"),
            createdAt: try integer(row, "createdAt"),
            updatedAt: try integer(row, "updatedAt"))
    }
    static func add(_ v: PronunciationEntry, to db: Database) throws {
        try db.execute(sql: "INSERT INTO pronunciations (id, knowledgeID, ipa, accent, syllables, stress, resourceID, createdAt, updatedAt) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)", arguments: [v.id, v.knowledgeID, v.ipa, v.accent, v.syllables, v.stress, v.resourceID, v.createdAt, v.updatedAt])
    }
    static func readPronunciationEntry(_ row: Row) throws -> PronunciationEntry {
        PronunciationEntry(id: try text(row, "id"),
            knowledgeID: try text(row, "knowledgeID"),
            ipa: try text(row, "ipa"),
            accent: try text(row, "accent"),
            syllables: try text(row, "syllables"),
            stress: try text(row, "stress"),
            resourceID: try optionalText(row, "resourceID"),
            createdAt: try integer(row, "createdAt"),
            updatedAt: try integer(row, "updatedAt"))
    }
    static func add(_ v: KnowledgeRelation, to db: Database) throws {
        try db.execute(sql: "INSERT INTO knowledgeRelations (id, sourceID, targetID, kind, createdAt, updatedAt) VALUES (?, ?, ?, ?, ?, ?)", arguments: [v.id, v.sourceID, v.targetID, v.kind, v.createdAt, v.updatedAt])
    }
    static func readKnowledgeRelation(_ row: Row) throws -> KnowledgeRelation {
        KnowledgeRelation(id: try text(row, "id"),
            sourceID: try text(row, "sourceID"),
            targetID: try text(row, "targetID"),
            kind: try text(row, "kind"),
            createdAt: try integer(row, "createdAt"),
            updatedAt: try integer(row, "updatedAt"))
    }
    static func add(_ v: ExampleUsage, to db: Database) throws {
        try db.execute(sql: "INSERT INTO examples (id, knowledgeID, text, context, source, createdAt, updatedAt) VALUES (?, ?, ?, ?, ?, ?, ?)", arguments: [v.id, v.knowledgeID, v.text, v.context, v.source, v.createdAt, v.updatedAt])
    }
    static func readExampleUsage(_ row: Row) throws -> ExampleUsage {
        ExampleUsage(id: try text(row, "id"),
            knowledgeID: try text(row, "knowledgeID"),
            text: try text(row, "text"),
            context: try text(row, "context"),
            source: try text(row, "source"),
            createdAt: try integer(row, "createdAt"),
            updatedAt: try integer(row, "updatedAt"))
    }
    static func add(_ v: CaptureRecord, to db: Database) throws {
        try db.execute(sql: "INSERT INTO captures (id, profileID, inputMode, rawText, createdAt, updatedAt) VALUES (?, ?, ?, ?, ?, ?)", arguments: [v.id, v.profileID, v.inputMode.rawValue, v.rawText, v.createdAt, v.updatedAt])
    }
    static func readCaptureRecord(_ row: Row) throws -> CaptureRecord {
        CaptureRecord(id: try text(row, "id"),
            profileID: try text(row, "profileID"),
            inputMode: try enumValue(row, "inputMode", InputMode.self),
            rawText: try optionalText(row, "rawText"),
            createdAt: try integer(row, "createdAt"),
            updatedAt: try integer(row, "updatedAt"))
    }
    static func add(_ v: CorpusRevision, to db: Database) throws {
        try db.execute(sql: "INSERT INTO revisions (id, captureID, kind, text, source, ordinal, createdAt, updatedAt) VALUES (?, ?, ?, ?, ?, ?, ?, ?)", arguments: [v.id, v.captureID, v.kind.rawValue, v.text, v.source, v.ordinal, v.createdAt, v.updatedAt])
    }
    static func readCorpusRevision(_ row: Row) throws -> CorpusRevision {
        CorpusRevision(id: try text(row, "id"),
            captureID: try text(row, "captureID"),
            kind: try enumValue(row, "kind", RevisionKind.self),
            text: try text(row, "text"),
            source: try text(row, "source"),
            ordinal: try integer(row, "ordinal"),
            createdAt: try integer(row, "createdAt"),
            updatedAt: try integer(row, "updatedAt"))
    }
    static func add(_ v: PhraseExtraction, to db: Database) throws {
        try db.execute(sql: "INSERT INTO extractions (id, captureID, phrase, meaning, example, createdAt, updatedAt) VALUES (?, ?, ?, ?, ?, ?, ?)", arguments: [v.id, v.captureID, v.phrase, v.meaning, v.example, v.createdAt, v.updatedAt])
    }
    static func readPhraseExtraction(_ row: Row) throws -> PhraseExtraction {
        PhraseExtraction(id: try text(row, "id"),
            captureID: try text(row, "captureID"),
            phrase: try text(row, "phrase"),
            meaning: try text(row, "meaning"),
            example: try text(row, "example"),
            createdAt: try integer(row, "createdAt"),
            updatedAt: try integer(row, "updatedAt"))
    }
    static func add(_ v: LearningEvent, to db: Database) throws {
        try db.execute(sql: "INSERT INTO events (id, profileID, knowledgeID, lessonID, kind, result, createdAt, updatedAt) VALUES (?, ?, ?, ?, ?, ?, ?, ?)", arguments: [v.id, v.profileID, v.knowledgeID, v.lessonID, v.kind, v.result, v.createdAt, v.updatedAt])
    }
    static func readLearningEvent(_ row: Row) throws -> LearningEvent {
        LearningEvent(id: try text(row, "id"),
            profileID: try text(row, "profileID"),
            knowledgeID: try optionalText(row, "knowledgeID"),
            lessonID: try optionalText(row, "lessonID"),
            kind: try text(row, "kind"),
            result: try text(row, "result"),
            createdAt: try integer(row, "createdAt"),
            updatedAt: try integer(row, "updatedAt"))
    }
    static func add(_ v: SkillAssessment, to db: Database) throws {
        try db.execute(sql: "INSERT INTO assessments (id, profileID, knowledgeID, dimension, eventID, level, evidence, createdAt, updatedAt) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)", arguments: [v.id, v.profileID, v.knowledgeID, v.dimension.rawValue, v.eventID, v.level, v.evidence, v.createdAt, v.updatedAt])
    }
    static func readSkillAssessment(_ row: Row) throws -> SkillAssessment {
        SkillAssessment(id: try text(row, "id"),
            profileID: try text(row, "profileID"),
            knowledgeID: try text(row, "knowledgeID"),
            dimension: try enumValue(row, "dimension", AbilityDimension.self),
            eventID: try text(row, "eventID"),
            level: try integer(row, "level"),
            evidence: try text(row, "evidence"),
            createdAt: try integer(row, "createdAt"),
            updatedAt: try integer(row, "updatedAt"))
    }
    static func add(_ v: ReviewItem, to db: Database) throws {
        try db.execute(sql: "INSERT INTO reviews (id, profileID, knowledgeID, dimension, state, dueAt, intervalDays, createdAt, updatedAt) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)", arguments: [v.id, v.profileID, v.knowledgeID, v.dimension.rawValue, v.state.rawValue, v.dueAt, v.intervalDays, v.createdAt, v.updatedAt])
    }
    static func readReviewItem(_ row: Row) throws -> ReviewItem {
        ReviewItem(id: try text(row, "id"),
            profileID: try text(row, "profileID"),
            knowledgeID: try text(row, "knowledgeID"),
            dimension: try enumValue(row, "dimension", AbilityDimension.self),
            state: try enumValue(row, "state", ReviewState.self),
            dueAt: try integer(row, "dueAt"),
            intervalDays: try integer(row, "intervalDays"),
            createdAt: try integer(row, "createdAt"),
            updatedAt: try integer(row, "updatedAt"))
    }
    static func readReviewAttempt(_ row: Row) throws -> ReviewAttempt {
        try ReviewAttempt(id:text(row,"id"), reviewID:text(row,"reviewID"), occurredAt:integer(row,"occurredAt"),
                          outcome:enumValue(row,"outcome",ReviewOutcome.self))
    }
    static func add(_ v: ProcessingJob, to db: Database) throws {
        try db.execute(sql: "INSERT INTO jobs (id, captureID, kind, state, providerID, retryCount, createdAt, updatedAt) VALUES (?, ?, ?, ?, ?, ?, ?, ?)", arguments: [v.id, v.captureID, v.kind, v.state.rawValue, v.providerID, v.retryCount, v.createdAt, v.updatedAt])
    }
    static func readProcessingJob(_ row: Row) throws -> ProcessingJob {
        ProcessingJob(id: try text(row, "id"),
            captureID: try text(row, "captureID"),
            kind: try text(row, "kind"),
            state: try enumValue(row, "state", ProcessingState.self),
            providerID: try optionalText(row, "providerID"),
            retryCount: try integer(row, "retryCount"),
            createdAt: try integer(row, "createdAt"),
            updatedAt: try integer(row, "updatedAt"))
    }
}

private func text(_ row: Row, _ key: String) throws -> String {
    let raw: DatabaseValue = row[key]
    guard case let .string(value) = raw.storage else { throw StoreError.damaged }; return value
}
private func optionalText(_ row: Row, _ key: String) throws -> String? {
    let raw: DatabaseValue = row[key]; if raw.isNull { return nil }; return try text(row, key)
}
private func integer(_ row: Row, _ key: String) throws -> Int64 {
    let raw: DatabaseValue = row[key]
    guard case let .int64(value) = raw.storage else { throw StoreError.damaged }; return value
}
private func enumValue<T: RawRepresentable>(_ row: Row, _ key: String, _ type: T.Type) throws -> T where T.RawValue == String {
    guard let value = T(rawValue: try text(row, key)) else { throw StoreError.damaged }; return value
}
private func validRelative(_ path: String) -> Bool {
    !path.isEmpty && !path.contains("\\") && !path.contains(":") && path.utf8.allSatisfy { $0 >= 32 && $0 != 127 }
        && path.split(separator: "/", omittingEmptySubsequences: false).allSatisfy { !$0.isEmpty && $0 != "." && $0 != ".." }
}
