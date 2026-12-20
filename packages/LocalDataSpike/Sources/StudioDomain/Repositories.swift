import Foundation

/// Storage-neutral ports; no database, files, SDK, or global object leaks into the domain.
public enum StoreError: Error, Equatable, Sendable {
    case invalidInput, conflict, notFound, unsupportedSchema, damaged, unavailable, insufficientSpace, busy
}

public protocol CourseRepository: Sendable {
    func insert(_ value: Course) throws
    func course(id: String) throws -> Course?
    func insert(_ value: Scene) throws
    func scene(id: String) throws -> Scene?
    func insert(_ value: CourseUnit) throws
    func courseUnit(id: String) throws -> CourseUnit?
    func insert(_ value: Lesson) throws
    func lesson(id: String) throws -> Lesson?
    func insert(_ value: ContentBlock) throws
    func contentBlock(id: String) throws -> ContentBlock?
    func insert(_ value: Exercise) throws
    func exercise(id: String) throws -> Exercise?
    func lessons(inUnit id: String) throws -> [Lesson]
}

public protocol KnowledgeRepository: Sendable {
    func insert(_ value: KnowledgeItem) throws
    func knowledgeItem(id: String) throws -> KnowledgeItem?
    func insert(_ value: PronunciationEntry) throws
    func pronunciationEntry(id: String) throws -> PronunciationEntry?
    func insert(_ value: KnowledgeRelation) throws
    func knowledgeRelation(id: String) throws -> KnowledgeRelation?
    func insert(_ value: ExampleUsage) throws
    func exampleUsage(id: String) throws -> ExampleUsage?
    func items(of kind: KnowledgeKind) throws -> [KnowledgeItem]
}

public protocol LearningProgressRepository: Sendable {
    func insert(_ value: LearningEvent) throws
    func learningEvent(id: String) throws -> LearningEvent?
    func insert(_ value: SkillAssessment) throws
    func skillAssessment(id: String) throws -> SkillAssessment?
    func record(_ event: LearningEvent, assessment: SkillAssessment) throws
    func masteryRecord(profileID: String, knowledgeID: String, dimension: AbilityDimension) throws -> MasteryRecord?
    func assessmentHistory(profileID: String, knowledgeID: String, dimension: AbilityDimension) throws -> [SkillAssessment]
}

public protocol CaptureRepository: Sendable {
    func insert(_ value: CaptureRecord) throws
    func captureRecord(id: String) throws -> CaptureRecord?
    func insert(_ value: CorpusRevision) throws
    func corpusRevision(id: String) throws -> CorpusRevision?
    func insert(_ value: PhraseExtraction) throws
    func phraseExtraction(id: String) throws -> PhraseExtraction?
    func insert(_ value: ProcessingJob) throws
    func processingJob(id: String) throws -> ProcessingJob?
    func revisions(forCapture id: String) throws -> [CorpusRevision]
    func deleteCapture(id: String) throws
    func ensureRecordingCapture(id: UUID, originalCreatedAt: Int64) throws -> String
}

public protocol ReviewRepository: Sendable {
    func insert(_ value: ReviewItem) throws
    func reviewItem(id: String) throws -> ReviewItem?
    func dueReviews(profileID: String, through utcMilliseconds: Int64) throws -> [ReviewItem]
    func completeReview(_ attempt: ReviewAttempt, nextDueAt: Int64, intervalDays: Int64) throws
    func reviewHistory(id: String) throws -> [ReviewAttempt]
    func rescheduleReview(id: String, state: ReviewState, dueAt: Int64, intervalDays: Int64, updatedAt: Int64) throws
}

public protocol SettingsRepository: Sendable {
    func insert(_ value: LearningProfile) throws
    func learningProfile(id: String) throws -> LearningProfile?
    func updateProfile(_ profile: LearningProfile) throws
}

public protocol ResourceRepository: Sendable {
    func insert(_ value: ResourceAsset) throws
    func resourceAsset(id: String) throws -> ResourceAsset?

}

public struct ValidationSnapshot: Equatable, Sendable {
    public let profiles, courses, knowledge, captures, events, assessments, reviews: Int
    public let dimensions: Set<String>
    public init(profiles: Int, courses: Int, knowledge: Int, captures: Int, events: Int, assessments: Int, reviews: Int, dimensions: Set<String>) {
        self.profiles = profiles; self.courses = courses; self.knowledge = knowledge; self.captures = captures
        self.events = events; self.assessments = assessments; self.reviews = reviews; self.dimensions = dimensions
    }
}
