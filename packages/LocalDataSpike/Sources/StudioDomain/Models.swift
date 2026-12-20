import Foundation

/// All timestamps are UTC milliseconds since Unix epoch. Identifiers are stable opaque strings.
public enum KnowledgeKind: String, CaseIterable, Codable, Sendable {
    case word, phrase, sentencePattern, pronunciation, grammar, sceneExpression
}

public enum InputMode: String, CaseIterable, Codable, Sendable {
    case text, audio, mixed
}

public enum RevisionKind: String, CaseIterable, Codable, Sendable {
    case transcript, correction, expression, manual
}

public enum AbilityDimension: String, CaseIterable, Codable, Sendable {
    case visualComprehension, readingComprehension, listeningComprehension, speaking, spelling, sceneUse, soundDiscrimination, pronunciationClarity, phonics, ipaRecognition, chunkComprehension, explanationInEnglish
}

public enum ReviewState: String, CaseIterable, Codable, Sendable {
    case due, reviewed, suspended
}

public enum ProcessingState: String, CaseIterable, Codable, Sendable {
    case pending, completed, failed
}

public struct LearningProfile: Equatable, Sendable {
    public let id: String
    public let displayName: String
    public let goal: String
    public let locale: String
    public let createdAt: Int64
    public let updatedAt: Int64

    public init(id: String, displayName: String, goal: String, locale: String, createdAt: Int64, updatedAt: Int64) {
        self.id = id
        self.displayName = displayName
        self.goal = goal
        self.locale = locale
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

public struct Course: Equatable, Sendable {
    public let id: String
    public let title: String
    public let summary: String
    public let level: String
    public let locale: String
    public let version: Int64
    public let createdAt: Int64
    public let updatedAt: Int64

    public init(id: String, title: String, summary: String, level: String, locale: String, version: Int64, createdAt: Int64, updatedAt: Int64) {
        self.id = id
        self.title = title
        self.summary = summary
        self.level = level
        self.locale = locale
        self.version = version
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

public struct Scene: Equatable, Sendable {
    public let id: String
    public let courseID: String
    public let title: String
    public let createdAt: Int64
    public let updatedAt: Int64

    public init(id: String, courseID: String, title: String, createdAt: Int64, updatedAt: Int64) {
        self.id = id
        self.courseID = courseID
        self.title = title
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

public struct CourseUnit: Equatable, Sendable {
    public let id: String
    public let courseID: String
    public let title: String
    public let position: Int64
    public let createdAt: Int64
    public let updatedAt: Int64

    public init(id: String, courseID: String, title: String, position: Int64, createdAt: Int64, updatedAt: Int64) {
        self.id = id
        self.courseID = courseID
        self.title = title
        self.position = position
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

public struct Lesson: Equatable, Sendable {
    public let id: String
    public let unitID: String
    public let sceneID: String?
    public let title: String
    public let goal: String
    public let estimatedMinutes: Int64
    public let position: Int64
    public let createdAt: Int64
    public let updatedAt: Int64

    public init(id: String, unitID: String, sceneID: String?, title: String, goal: String, estimatedMinutes: Int64, position: Int64, createdAt: Int64, updatedAt: Int64) {
        self.id = id
        self.unitID = unitID
        self.sceneID = sceneID
        self.title = title
        self.goal = goal
        self.estimatedMinutes = estimatedMinutes
        self.position = position
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

public struct ContentBlock: Equatable, Sendable {
    public let id: String
    public let lessonID: String
    public let kind: String
    public let payload: String
    public let position: Int64
    public let createdAt: Int64
    public let updatedAt: Int64

    public init(id: String, lessonID: String, kind: String, payload: String, position: Int64, createdAt: Int64, updatedAt: Int64) {
        self.id = id
        self.lessonID = lessonID
        self.kind = kind
        self.payload = payload
        self.position = position
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

public struct Exercise: Equatable, Sendable {
    public let id: String
    public let lessonID: String
    public let kind: String
    public let prompt: String
    public let answerSpec: String
    public let feedback: String
    public let createdAt: Int64
    public let updatedAt: Int64

    public init(id: String, lessonID: String, kind: String, prompt: String, answerSpec: String, feedback: String, createdAt: Int64, updatedAt: Int64) {
        self.id = id
        self.lessonID = lessonID
        self.kind = kind
        self.prompt = prompt
        self.answerSpec = answerSpec
        self.feedback = feedback
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

public struct ResourceAsset: Equatable, Sendable {
    public let id: String
    public let lessonID: String?
    public let relativePath: String
    public let mediaType: String
    public let checksum: String
    public let source: String
    public let license: String
    public let createdAt: Int64
    public let updatedAt: Int64

    public init(id: String, lessonID: String?, relativePath: String, mediaType: String, checksum: String, source: String, license: String, createdAt: Int64, updatedAt: Int64) {
        self.id = id
        self.lessonID = lessonID
        self.relativePath = relativePath
        self.mediaType = mediaType
        self.checksum = checksum
        self.source = source
        self.license = license
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

public struct KnowledgeItem: Equatable, Sendable {
    public let id: String
    public let kind: KnowledgeKind
    public let content: String
    public let meaning: String
    public let difficulty: Int64
    public let createdAt: Int64
    public let updatedAt: Int64

    public init(id: String, kind: KnowledgeKind, content: String, meaning: String, difficulty: Int64, createdAt: Int64, updatedAt: Int64) {
        self.id = id
        self.kind = kind
        self.content = content
        self.meaning = meaning
        self.difficulty = difficulty
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

public struct PronunciationEntry: Equatable, Sendable {
    public let id: String
    public let knowledgeID: String
    public let ipa: String
    public let accent: String
    public let syllables: String
    public let stress: String
    public let resourceID: String?
    public let createdAt: Int64
    public let updatedAt: Int64

    public init(id: String, knowledgeID: String, ipa: String, accent: String, syllables: String, stress: String, resourceID: String?, createdAt: Int64, updatedAt: Int64) {
        self.id = id
        self.knowledgeID = knowledgeID
        self.ipa = ipa
        self.accent = accent
        self.syllables = syllables
        self.stress = stress
        self.resourceID = resourceID
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

public struct KnowledgeRelation: Equatable, Sendable {
    public let id: String
    public let sourceID: String
    public let targetID: String
    public let kind: String
    public let createdAt: Int64
    public let updatedAt: Int64

    public init(id: String, sourceID: String, targetID: String, kind: String, createdAt: Int64, updatedAt: Int64) {
        self.id = id
        self.sourceID = sourceID
        self.targetID = targetID
        self.kind = kind
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

public struct ExampleUsage: Equatable, Sendable {
    public let id: String
    public let knowledgeID: String
    public let text: String
    public let context: String
    public let source: String
    public let createdAt: Int64
    public let updatedAt: Int64

    public init(id: String, knowledgeID: String, text: String, context: String, source: String, createdAt: Int64, updatedAt: Int64) {
        self.id = id
        self.knowledgeID = knowledgeID
        self.text = text
        self.context = context
        self.source = source
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

public struct CaptureRecord: Equatable, Sendable {
    public let id: String
    public let profileID: String
    public let inputMode: InputMode
    public let rawText: String?
    public let createdAt: Int64
    public let updatedAt: Int64

    public init(id: String, profileID: String, inputMode: InputMode, rawText: String?, createdAt: Int64, updatedAt: Int64) {
        self.id = id
        self.profileID = profileID
        self.inputMode = inputMode
        self.rawText = rawText
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

public struct CorpusRevision: Equatable, Sendable {
    public let id: String
    public let captureID: String
    public let kind: RevisionKind
    public let text: String
    public let source: String
    public let ordinal: Int64
    public let createdAt: Int64
    public let updatedAt: Int64

    public init(id: String, captureID: String, kind: RevisionKind, text: String, source: String, ordinal: Int64, createdAt: Int64, updatedAt: Int64) {
        self.id = id
        self.captureID = captureID
        self.kind = kind
        self.text = text
        self.source = source
        self.ordinal = ordinal
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

public struct PhraseExtraction: Equatable, Sendable {
    public let id: String
    public let captureID: String
    public let phrase: String
    public let meaning: String
    public let example: String
    public let createdAt: Int64
    public let updatedAt: Int64

    public init(id: String, captureID: String, phrase: String, meaning: String, example: String, createdAt: Int64, updatedAt: Int64) {
        self.id = id
        self.captureID = captureID
        self.phrase = phrase
        self.meaning = meaning
        self.example = example
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

public struct LearningEvent: Equatable, Sendable {
    public let id: String
    public let profileID: String
    public let knowledgeID: String?
    public let lessonID: String?
    public let kind: String
    public let result: String
    public let createdAt: Int64
    public let updatedAt: Int64

    public init(id: String, profileID: String, knowledgeID: String?, lessonID: String?, kind: String, result: String, createdAt: Int64, updatedAt: Int64) {
        self.id = id
        self.profileID = profileID
        self.knowledgeID = knowledgeID
        self.lessonID = lessonID
        self.kind = kind
        self.result = result
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

public struct SkillAssessment: Equatable, Sendable {
    public let id: String
    public let profileID: String
    public let knowledgeID: String
    public let dimension: AbilityDimension
    public let eventID: String
    public let level: Int64
    public let evidence: String
    public let createdAt: Int64
    public let updatedAt: Int64

    public init(id: String, profileID: String, knowledgeID: String, dimension: AbilityDimension, eventID: String, level: Int64, evidence: String, createdAt: Int64, updatedAt: Int64) {
        self.id = id
        self.profileID = profileID
        self.knowledgeID = knowledgeID
        self.dimension = dimension
        self.eventID = eventID
        self.level = level
        self.evidence = evidence
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

public struct ReviewItem: Equatable, Sendable {
    public let id: String
    public let profileID: String
    public let knowledgeID: String
    public let dimension: AbilityDimension
    public let state: ReviewState
    public let dueAt: Int64
    public let intervalDays: Int64
    public let createdAt: Int64
    public let updatedAt: Int64

    public init(id: String, profileID: String, knowledgeID: String, dimension: AbilityDimension, state: ReviewState, dueAt: Int64, intervalDays: Int64, createdAt: Int64, updatedAt: Int64) {
        self.id = id
        self.profileID = profileID
        self.knowledgeID = knowledgeID
        self.dimension = dimension
        self.state = state
        self.dueAt = dueAt
        self.intervalDays = intervalDays
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

public struct ProcessingJob: Equatable, Sendable {
    public let id: String
    public let captureID: String
    public let kind: String
    public let state: ProcessingState
    public let providerID: String?
    public let retryCount: Int64
    public let createdAt: Int64
    public let updatedAt: Int64

    public init(id: String, captureID: String, kind: String, state: ProcessingState, providerID: String?, retryCount: Int64, createdAt: Int64, updatedAt: Int64) {
        self.id = id
        self.captureID = captureID
        self.kind = kind
        self.state = state
        self.providerID = providerID
        self.retryCount = retryCount
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}


public enum ReviewOutcome: String, Sendable { case recalled, prompted, notRecalled }

/// An immutable observation. It deliberately contains no scheduler state or prediction.
public struct ReviewAttempt: Equatable, Sendable {
    public let id: String
    public let reviewID: String
    public let occurredAt: Int64
    public let outcome: ReviewOutcome
    public init(id: String, reviewID: String, occurredAt: Int64, outcome: ReviewOutcome) {
        self.id = id; self.reviewID = reviewID; self.occurredAt = occurredAt; self.outcome = outcome
    }
}

public struct MasteryRecord: Equatable, Sendable {
    public let profileID: String
    public let knowledgeID: String
    public let dimension: AbilityDimension
    /// Last observed evidence, not a computed or default score. No evidence means unknown.
    public let lastAssessment: SkillAssessment?
    public let lastReviewedAt: Int64?
    public let nextDueAt: Int64?
    public init(profileID: String, knowledgeID: String, dimension: AbilityDimension,
                lastAssessment: SkillAssessment?, lastReviewedAt: Int64?, nextDueAt: Int64?) {
        self.profileID=profileID; self.knowledgeID=knowledgeID; self.dimension=dimension
        self.lastAssessment=lastAssessment; self.lastReviewedAt=lastReviewedAt; self.nextDueAt=nextDueAt
    }
}
