import Foundation
@testable import CourseAssistantKit

@MainActor public final class AI08MemoryKnowledgeBacking: AI08KnowledgeBacking {
    public let storageScope = AI08KnowledgeStorageScope.sessionMemory
    private var state = AI08KnowledgeState()
    public init() {}
    public func read() throws -> AI08KnowledgeState { state }
    public func mutate(_ change: (inout AI08KnowledgeState) throws -> Void) throws {
        var copy = state
        try change(&copy)
        state = copy
    }
}
