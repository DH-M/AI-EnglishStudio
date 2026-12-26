import Foundation
import CourseAssistantKit
import StudioData
import StudioDomain

/// The AI module sees only the card port. This composition bridge alone can
/// access card operations on the already-open local owner's course database.
@MainActor final class CourseAIKnowledgeBacking: AI08KnowledgeBacking {
    let storageScope = AI08KnowledgeStorageScope.personalDatabase
    private let database: StudioDatabase

    init(database: StudioDatabase) { self.database = database }

    func read() throws -> AI08KnowledgeState {
        try mapped { try decode(database.personalKnowledgeSnapshot()) }
    }

    func mutate(_ change: (inout AI08KnowledgeState) throws -> Void) throws {
        try mapped {
            let before = try database.personalKnowledgeSnapshot()
            var state = try decode(before)
            // Validate and resolve provenance in the same repository used in
            // session tests. Never call a network provider from a transaction.
            try change(&state)
            let records = state.cards.mapValues { card in
                let c = card.content
                return PersonalKnowledgeRecord(id: card.id, title: c.title, explanation: c.explanation,
                    word:c.word, phrase:c.phrase, example:c.example, caveat:c.caveat,
                    courseID:card.source?.courseID, courseVersion:card.source?.courseVersion,
                    sceneID:card.source?.sceneID, knowledgeID:card.source?.knowledgeID, courseExcerpt:card.courseExcerpt,
                    createdSeconds:card.createdAt.timeIntervalSince1970,
                    modifiedSeconds:max(card.createdAt.timeIntervalSince1970,card.modifiedAt.timeIntervalSince1970),
                    revision:card.revision)
            }
            try database.commitPersonalKnowledge(from:before,cards:records,receipts:state.handled)
        }
    }

    private func decode(_ snapshot: PersonalKnowledgeSnapshot) throws -> AI08KnowledgeState {
        var result = AI08KnowledgeState()
        result.handled = snapshot.receipts
        result.cards = try snapshot.cards.mapValues { c in
            let content: AI08CardContent
            do {
                content = try AI08CardContent(title:c.title, explanation:c.explanation, word:c.word,
                                              phrase:c.phrase, example:c.example, caveat:c.caveat)
            } catch { throw AI08KnowledgeError.damaged }
            let source: KnowledgeSourceV1?
            if let course=c.courseID, let version=c.courseVersion, let scene=c.sceneID {
                source = .init(courseID:course,courseVersion:version,sceneID:scene,knowledgeID:c.knowledgeID)
            } else { source = nil }  // StudioData rejected any partially present source.
            return AI08KnowledgeCard(id:c.id,content:content,
                createdAt:Date(timeIntervalSince1970:c.createdSeconds), modifiedAt:Date(timeIntervalSince1970:c.modifiedSeconds),
                revision:c.revision,source:source,courseExcerpt:c.courseExcerpt)
        }
        return result
    }

    private func mapped<T>(_ operation: () throws -> T) throws -> T {
        do { return try operation() }
        catch let error as AI08KnowledgeError { throw error }
        catch let error as StudioDomain.StoreError {
            switch error {
            case .conflict: throw AI08KnowledgeError.staleEdit
            case .damaged: throw AI08KnowledgeError.damaged
            default: throw AI08KnowledgeError.unavailable
            }
        }
        catch { throw AI08KnowledgeError.unavailable }
    }
}
