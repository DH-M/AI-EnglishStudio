import Foundation
import GRDB
import StudioDomain

extension StudioDatabase: CourseRepository, KnowledgeRepository, LearningProgressRepository, CaptureRepository, ReviewRepository, SettingsRepository, ResourceRepository {
    public func insert(_ value: LearningProfile) throws {
        try translated { try queue.write { try Self.add(value, to: $0) } }
    }
    public func learningProfile(id: String) throws -> LearningProfile? {
        try translated { try queue.read { db in
            try Row.fetchOne(db, sql: "SELECT * FROM profiles WHERE id = ?", arguments: [id]).map(Self.readLearningProfile)
        } }
    }
    public func insert(_ value: Course) throws {
        try translated { try queue.write { try Self.add(value, to: $0) } }
    }
    public func course(id: String) throws -> Course? {
        try translated { try queue.read { db in
            try Row.fetchOne(db, sql: "SELECT * FROM courses WHERE id = ?", arguments: [id]).map(Self.readCourse)
        } }
    }
    public func insert(_ value: Scene) throws {
        try translated { try queue.write { try Self.add(value, to: $0) } }
    }
    public func scene(id: String) throws -> Scene? {
        try translated { try queue.read { db in
            try Row.fetchOne(db, sql: "SELECT * FROM scenes WHERE id = ?", arguments: [id]).map(Self.readScene)
        } }
    }
    public func insert(_ value: CourseUnit) throws {
        try translated { try queue.write { try Self.add(value, to: $0) } }
    }
    public func courseUnit(id: String) throws -> CourseUnit? {
        try translated { try queue.read { db in
            try Row.fetchOne(db, sql: "SELECT * FROM courseUnits WHERE id = ?", arguments: [id]).map(Self.readCourseUnit)
        } }
    }
    public func insert(_ value: Lesson) throws {
        try translated { try queue.write { try Self.add(value, to: $0) } }
    }
    public func lesson(id: String) throws -> Lesson? {
        try translated { try queue.read { db in
            try Row.fetchOne(db, sql: "SELECT * FROM lessons WHERE id = ?", arguments: [id]).map(Self.readLesson)
        } }
    }
    public func insert(_ value: ContentBlock) throws {
        try translated { try queue.write { try Self.add(value, to: $0) } }
    }
    public func contentBlock(id: String) throws -> ContentBlock? {
        try translated { try queue.read { db in
            try Row.fetchOne(db, sql: "SELECT * FROM contentBlocks WHERE id = ?", arguments: [id]).map(Self.readContentBlock)
        } }
    }
    public func insert(_ value: Exercise) throws {
        try translated { try queue.write { try Self.add(value, to: $0) } }
    }
    public func exercise(id: String) throws -> Exercise? {
        try translated { try queue.read { db in
            try Row.fetchOne(db, sql: "SELECT * FROM exercises WHERE id = ?", arguments: [id]).map(Self.readExercise)
        } }
    }
    public func insert(_ value: ResourceAsset) throws {
        try translated { try queue.write { try Self.add(value, to: $0) } }
    }
    public func resourceAsset(id: String) throws -> ResourceAsset? {
        try translated { try queue.read { db in
            try Row.fetchOne(db, sql: "SELECT * FROM resources WHERE id = ?", arguments: [id]).map(Self.readResourceAsset)
        } }
    }
    public func insert(_ value: KnowledgeItem) throws {
        try translated { try queue.write { try Self.add(value, to: $0) } }
    }
    public func knowledgeItem(id: String) throws -> KnowledgeItem? {
        try translated { try queue.read { db in
            try Row.fetchOne(db, sql: "SELECT * FROM knowledge WHERE id = ?", arguments: [id]).map(Self.readKnowledgeItem)
        } }
    }
    public func insert(_ value: PronunciationEntry) throws {
        try translated { try queue.write { try Self.add(value, to: $0) } }
    }
    public func pronunciationEntry(id: String) throws -> PronunciationEntry? {
        try translated { try queue.read { db in
            try Row.fetchOne(db, sql: "SELECT * FROM pronunciations WHERE id = ?", arguments: [id]).map(Self.readPronunciationEntry)
        } }
    }
    public func insert(_ value: KnowledgeRelation) throws {
        try translated { try queue.write { try Self.add(value, to: $0) } }
    }
    public func knowledgeRelation(id: String) throws -> KnowledgeRelation? {
        try translated { try queue.read { db in
            try Row.fetchOne(db, sql: "SELECT * FROM knowledgeRelations WHERE id = ?", arguments: [id]).map(Self.readKnowledgeRelation)
        } }
    }
    public func insert(_ value: ExampleUsage) throws {
        try translated { try queue.write { try Self.add(value, to: $0) } }
    }
    public func exampleUsage(id: String) throws -> ExampleUsage? {
        try translated { try queue.read { db in
            try Row.fetchOne(db, sql: "SELECT * FROM examples WHERE id = ?", arguments: [id]).map(Self.readExampleUsage)
        } }
    }
    public func insert(_ value: CaptureRecord) throws {
        try translated { try queue.write { try Self.add(value, to: $0) } }
    }
    public func captureRecord(id: String) throws -> CaptureRecord? {
        try translated { try queue.read { db in
            try Row.fetchOne(db, sql: "SELECT * FROM captures WHERE id = ?", arguments: [id]).map(Self.readCaptureRecord)
        } }
    }
    public func insert(_ value: CorpusRevision) throws {
        try translated { try queue.write { try Self.add(value, to: $0) } }
    }
    public func corpusRevision(id: String) throws -> CorpusRevision? {
        try translated { try queue.read { db in
            try Row.fetchOne(db, sql: "SELECT * FROM revisions WHERE id = ?", arguments: [id]).map(Self.readCorpusRevision)
        } }
    }
    public func insert(_ value: PhraseExtraction) throws {
        try translated { try queue.write { try Self.add(value, to: $0) } }
    }
    public func phraseExtraction(id: String) throws -> PhraseExtraction? {
        try translated { try queue.read { db in
            try Row.fetchOne(db, sql: "SELECT * FROM extractions WHERE id = ?", arguments: [id]).map(Self.readPhraseExtraction)
        } }
    }
    public func insert(_ value: LearningEvent) throws {
        try translated { try queue.write { try Self.add(value, to: $0) } }
    }
    public func learningEvent(id: String) throws -> LearningEvent? {
        try translated { try queue.read { db in
            try Row.fetchOne(db, sql: "SELECT * FROM events WHERE id = ?", arguments: [id]).map(Self.readLearningEvent)
        } }
    }
    public func insert(_ value: SkillAssessment) throws {
        try translated { try queue.write { try Self.add(value, to: $0) } }
    }
    public func skillAssessment(id: String) throws -> SkillAssessment? {
        try translated { try queue.read { db in
            try Row.fetchOne(db, sql: "SELECT * FROM assessments WHERE id = ?", arguments: [id]).map(Self.readSkillAssessment)
        } }
    }
    public func insert(_ value: ReviewItem) throws {
        try translated { try queue.write { try Self.add(value, to: $0) } }
    }
    public func reviewItem(id: String) throws -> ReviewItem? {
        try translated { try queue.read { db in
            try Row.fetchOne(db, sql: "SELECT * FROM reviews WHERE id = ?", arguments: [id]).map(Self.readReviewItem)
        } }
    }
    public func insert(_ value: ProcessingJob) throws {
        try translated { try queue.write { try Self.add(value, to: $0) } }
    }
    public func processingJob(id: String) throws -> ProcessingJob? {
        try translated { try queue.read { db in
            try Row.fetchOne(db, sql: "SELECT * FROM jobs WHERE id = ?", arguments: [id]).map(Self.readProcessingJob)
        } }
    }
}
