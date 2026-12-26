import Foundation
#if canImport(Combine)
import Combine
#endif

public struct AI08KnowledgeCard: Identifiable, Equatable, Sendable {
    public let id: UUID
    public var content: AI08CardContent
    public let createdAt: Date
    public var modifiedAt: Date
    public var revision: Int
    public let source: KnowledgeSourceV1?
    /// Only an explicitly shown excerpt provided by the local host, never generated text.
    public let courseExcerpt: String?
    public init(id: UUID, content: AI08CardContent, createdAt: Date, modifiedAt: Date,
                revision: Int, source: KnowledgeSourceV1?, courseExcerpt: String?) {
        self.id = id; self.content = content; self.createdAt = createdAt; self.modifiedAt = modifiedAt
        self.revision = revision; self.source = source; self.courseExcerpt = courseExcerpt
    }
}

/// Scene IDs are local to a course and version; do not quietly mix two editions.
public enum AI08KnowledgeSceneSelection: Hashable, Sendable {
    case all, independent
    case scene(course: String, version: String, scene: String)

    public init(source: KnowledgeSourceV1?) {
        guard let source else { self = .independent; return }
        self = .scene(course: source.courseID, version: source.courseVersion, scene: source.sceneID)
    }
    public var label: String {
        switch self {
        case .all: return "所有场景"
        case .independent: return "无课程来源"
        case .scene(let course, let version, let scene): return "\(scene) · \(course)（\(version)）"
        }
    }
}

public enum AI08KnowledgeBrowser {
    /// Never turn an explicit resolver rejection into a fallback to a stale route.
    public static func courseSource(for card: AI08KnowledgeCard,
                                    resolve: ((AI08KnowledgeCard) -> KnowledgeSourceV1?)?) -> KnowledgeSourceV1? {
        guard card.source != nil else { return nil }
        if let resolve { return resolve(card) }
        return card.source
    }
    /// The same local projection feeds the repository and the SwiftUI list. A filter
    /// only changes what is shown; it does not alter the cards or fetch a course.
    public static func newestFirst(_ cards: [AI08KnowledgeCard], query: String,
                                   scope: AI08KnowledgeSceneSelection) -> [AI08KnowledgeCard] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return cards.filter { card in
            guard scope == .all || AI08KnowledgeSceneSelection(source: card.source) == scope else { return false }
            let c = card.content
            let fields: [String?] = [c.title, c.explanation, c.word, c.phrase, c.example, c.caveat, card.courseExcerpt]
            return q.isEmpty || fields.compactMap { $0 }.contains { $0.localizedCaseInsensitiveContains(q) }
        }.sorted { $0.createdAt != $1.createdAt ? $0.createdAt > $1.createdAt : $0.id.uuidString < $1.id.uuidString }
    }
}

public enum AI08KnowledgeStorageScope: Equatable, Sendable {
    case sessionMemory, syntheticDatabase, personalDatabase, unavailable
    public var explanation: String {
        switch self {
        case .personalDatabase: return "知识卡保存在此设备的个人学习档案中，离线也可查看和编辑。"
        case .unavailable: return "知识库暂不可用，已有学习数据不会被删除。"
        case .sessionMemory: return "本次知识卡暂存在内存，退出 App 后不保留。"
        case .syntheticDatabase: return "使用独立实验库，不写入正式学习记录。"
        }
    }
}

public struct AI08KnowledgeState {
    public var cards: [UUID: AI08KnowledgeCard] = [:]
    /// An opaque UUID alone prevents replay after edits, deletion and restart.
    /// No transcript, credential, prompt, original response or billing data.
    public var handled: Set<UUID> = []
    public init() {}
}

@MainActor public protocol AI08KnowledgeBacking: AnyObject {
    var storageScope: AI08KnowledgeStorageScope { get }
    /// Cheap current readiness (no probe, read or write). Deferred backing must override.
    var canPersistExtraction: Bool { get }
    func read() throws -> AI08KnowledgeState
    /// On throw, no part of the mutation or its receipt is persisted.
    func mutate(_ change: (inout AI08KnowledgeState) throws -> Void) throws
}

public extension AI08KnowledgeBacking {
    var canPersistExtraction: Bool { storageScope != .unavailable }
}

/// A storage failure is never turned into a successful in-memory save.
@MainActor public final class AI08UnavailableKnowledgeBacking: AI08KnowledgeBacking {
    public init() {}
    public let storageScope: AI08KnowledgeStorageScope = .unavailable
    public func read() throws -> AI08KnowledgeState { throw AI08KnowledgeError.unavailable }
    public func mutate(_ change: (inout AI08KnowledgeState) throws -> Void) throws { throw AI08KnowledgeError.unavailable }
}

@MainActor public final class AI08KnowledgeRepository: AI08ExtractionSink, AI08SessionObservable {
    #if canImport(Combine)
    public let objectWillChange = ObservableObjectPublisher()
    #endif
    public private(set) var publicationRevision: UInt64 = 0
    private func didCommit() {
        #if canImport(Combine)
        objectWillChange.send()
        #endif
        publicationRevision &+= 1
    }
    private let backing: any AI08KnowledgeBacking
    public var storageScope: AI08KnowledgeStorageScope { backing.storageScope }
    public var canPersistExtraction: Bool { backing.canPersistExtraction && storageScope != .unavailable }
    public init(backing: any AI08KnowledgeBacking) { self.backing = backing }

    public func acceptExtraction(sessionID: UUID, response: Data, context: AI08KnowledgeContext,
                                 createdAt: Date) throws -> AI08SaveOutcome {
        guard canPersistExtraction else { throw AI08KnowledgeError.unavailable }
        guard createdAt.timeIntervalSince1970.isFinite else { throw AI08KnowledgeError.invalidContent }
        if try backing.read().handled.contains(sessionID) { return .alreadyHandled }
        let candidates = try AI08ExtractionValidator.cards(from: response) // validate all before mutation
        var result = AI08SaveOutcome.alreadyHandled
        do {
            try backing.mutate { state in
                guard state.handled.insert(sessionID).inserted else { return }
                var inserted = 0, withinResponse = Set<AI08CardContent>()
                for content in candidates where withinResponse.insert(content).inserted {
                    let (source, excerpt) = context.provenance(for: content)
                    // Across sessions: merge only identical content with a confirmed stable meaning.
                    // Unmatched cards remain independent, including homographs in the same scene.
                    // V1 has no global identity registry: a local knowledge ID can repeat in
                    // other course versions and scenes, even when a rendered card is identical.
                    if let source, source.knowledgeID != nil, state.cards.values.contains(where: {
                        $0.source == source && $0.content == content
                    }) { continue }
                    let card = AI08KnowledgeCard(id: UUID(), content: content, createdAt: createdAt,
                                                 modifiedAt: createdAt, revision: 0, source: source,
                                                 courseExcerpt: excerpt)
                    state.cards[card.id] = card
                    inserted += 1
                }
                result = inserted > 0 ? .saved(inserted) : .noNewCards
            }
        } catch AI08KnowledgeError.staleEdit {
            // Another process may have committed this exact session between the optimistic
            // snapshot and its CAS. Only a durable matching receipt confirms an old event.
            guard try backing.read().handled.contains(sessionID) else { throw AI08KnowledgeError.staleEdit }
            return .alreadyHandled
        }
        if case .saved = result { didCommit() }
        return result
    }

    /// Historical helper accepts a bare scene ID. New screen callers should use the
    /// exact course/version/scene selection so matching names never mix contexts.
    public func list(query: String = "", sceneID: String? = nil) throws -> [AI08KnowledgeCard] {
        let cards = try backing.read().cards.values.filter { sceneID == nil || $0.source?.sceneID == sceneID }
        return AI08KnowledgeBrowser.newestFirst(cards, query: query, scope: .all)
    }

    public func list(query: String, scope: AI08KnowledgeSceneSelection) throws -> [AI08KnowledgeCard] {
        AI08KnowledgeBrowser.newestFirst(Array(try backing.read().cards.values), query:query, scope:scope)
    }

    /// Revalidate a displayed card before handing its contents to an AI question preview.
    /// A stale detail must never silently send the prior version, or auto-send the replacement.
    public func cardForPreview(id: UUID, expectedRevision: Int) throws -> AI08KnowledgeCard {
        guard let card = try backing.read().cards[id] else { throw AI08KnowledgeError.missingCard }
        guard card.revision == expectedRevision else { throw AI08KnowledgeError.staleEdit }
        return card
    }

    public func edit(id: UUID, expectedRevision: Int, content: AI08CardContent, date: Date) throws {
        try backing.mutate { state in
            guard var card = state.cards[id] else { throw AI08KnowledgeError.missingCard }
            guard card.revision == expectedRevision, card.revision < Int.max else { throw AI08KnowledgeError.staleEdit }
            guard date.timeIntervalSince1970.isFinite else { throw AI08KnowledgeError.invalidContent }
            card.content = content; card.revision += 1; card.modifiedAt = date
            state.cards[id] = card
        }
        didCommit()
    }
    public func delete(id: UUID, expectedRevision: Int) throws {
        try backing.mutate { state in
            guard let card = state.cards[id] else { throw AI08KnowledgeError.missingCard }
            guard card.revision == expectedRevision else { throw AI08KnowledgeError.staleEdit }
            state.cards[id] = nil // preserve handled receipt, so a late callback cannot resurrect the card
        }
        didCommit()
    }
}

/// Read-only host validates exact course ID/version/scene. No auto-navigation.
public enum AI08SourceStatus: Equatable { case available, missingOrNewVersion, independent }
public enum AI08ClipPart: String, CaseIterable, Sendable { case word, phrase, example }
public enum AI08VoiceRole: Equatable, Sendable { case kristin, sam }
public enum AI08LocalPlaybackResult: Equatable { case playedAsset, spokeOffline, textOnly, recordingBusy }
public enum AI08KnowledgeRecordingPhase: Equatable, Sendable {
    case idle, preparing, recording, finishing
}
@MainActor public protocol AI08OfflineAudioPort: AnyObject {
    /// Exclusive microphone/recording ownership spans preparation through finalization.
    var recordingPhase: AI08KnowledgeRecordingPhase { get }
    /// Atomically refuse playback if recording became active. Local allowlisted exact match only;
    /// never accept a filename, ID, URL or voice hint from the model.
    func playAuthorizedExact(text: String, part: AI08ClipPart, requiredVoice: AI08VoiceRole) -> Bool
    /// May only use a known installed offline voice and must check recording atomically again.
    /// An enumerated/unknown or downloadable voice is not a confirmed offline voice.
    func speakWithInstalledVoiceOnly(text: String) -> Bool
}
@MainActor public enum AI08KnowledgePlayback {
    public static func play(_ part: AI08ClipPart, of content: AI08CardContent,
                            using port: any AI08OfflineAudioPort) -> AI08LocalPlaybackResult {
        guard port.recordingPhase == .idle else { return .recordingBusy }
        let text = part == .word ? content.word : (part == .phrase ? content.phrase : content.example)
        guard let text else { return .textOnly }
        if port.playAuthorizedExact(text: text, part: part, requiredVoice: part == .word ? .kristin : .sam) {
            return .playedAsset
        }
        guard port.recordingPhase == .idle else { return .recordingBusy }
        return port.speakWithInstalledVoiceOnly(text: text) ? .spokeOffline :
            (port.recordingPhase != .idle ? .recordingBusy : .textOnly)
    }
}
