@testable import CourseAssistantKit
import Foundation
#if canImport(Combine)
import Combine
#endif

/// Independent experience composition: the configuration UI, chat and extraction share one
/// store, transport adapter and card repository. No credential read, request or automatic probe on init.
@MainActor public final class AI08SessionRuntime: AI08SessionObservable {
    #if canImport(Combine)
    public let objectWillChange = ObservableObjectPublisher()
    #endif
    public let store: AI08ConfigStore
    public let provider: AI08DeepSeekProvider
    public let repository: AI08KnowledgeRepository
    public let room: AI08HostFixture
    public let library: AI08HostLibraryBridge
    public let engine: AI08SessionEngine
    private let reachability: Reachability
    private var observer: UUID?
    public private(set) var panelBinding: AI08ProviderBinding?
    public var isOnline: Bool { reachability.online }
    private final class Reachability { var online: Bool; init(_ online: Bool) { self.online = online } }

    public init(store: AI08ConfigStore, provider: AI08DeepSeekProvider, repository: AI08KnowledgeRepository,
                online: Bool = true, clock: (() -> TimeInterval)? = nil) {
        self.store = store; self.provider = provider; self.repository = repository
        let state = Reachability(online), room = AI08HostFixture(.explore)
        self.reachability = state; self.room = room
        library = AI08HostLibraryBridge(room: room, repository: repository)
        let engine = AI08SessionEngine(provider: provider, availability: {
            if room.capture != .idle { return .recordingBusy }
            guard store.enabled else { return .disabled }
            guard state.online else { return .offline }
            // The engine separately checks its exact locked binding on every send and delivery.
            return store.configs.contains { $0.enabled && $0.verification == .verified } ? .ready : .unconfigured
        }, valid: { store.isVerifiedLearningBinding($0) }, sink: repository, clock: clock)
        self.engine = engine
        room.presentationInvalidated = { [weak engine] in engine?.hostStateChanged() }
        observer = store.observeInvalidations { [weak self] changed in
            guard let self else { return }
            let bound = self.engine.binding ?? self.panelBinding
            if changed == nil || bound?.configID == changed {
                self.engine.configurationInvalidated(); self.panelBinding = nil
            }
            self.refresh()
        }
        refresh()
    }

    /// The initial binding is the user's verified default only. A valid current conversation
    /// may stay on its original provider after a different config becomes the default.
    public func selection() -> AI08ProviderBinding? {
        if let existing = engine.binding {
            return store.isVerifiedLearningBinding(existing) ? existing : nil
        }
        return try? store.snapshotForDefault()
    }
    public func refresh() {
        #if canImport(Combine)
        objectWillChange.send()
        #endif
        room.enabled = store.enabled; room.hasConfiguration = selection() != nil; room.online = isOnline
    }
    public func updateReachability(_ online: Bool) {
        guard reachability.online != online else { return }
        reachability.online = online; refresh()
        if !online { engine.connectionLost() } else { engine.connectionRestored() }
    }
    /// Opening/reopening a panel creates no send. Never reinterpret a restricted course as standalone.
    public func openIndependent() -> Bool {
        refresh()
        guard let selected = selection(), room.capture == .idle, isOnline,
              engine.openStandalone() else { return false }
        panelBinding = selected; return true
    }
    public func openCourse(_ entry: AssistantEntrySourceV1) -> Bool {
        refresh()
        guard let selected = selection(), engine.openCourse(room, from: entry, token: room.token,
            reference: room.reference, currentToken: { [room] in room.token }) else { return false }
        panelBinding = selected; return true
    }
    public func previewCard(_ card: AI08KnowledgeCard) -> Bool {
        refresh()
        guard let selected = selection(), library.preview(card, in: engine) else { return false }
        panelBinding = selected; return true
    }
    /// A separate verified config may become default without changing a locked exchange. To adopt
    /// it, end the old conversation explicitly; it never receives the old messages.
    public var defaultChangedDuringSession: Bool {
        guard let locked = engine.binding else { return false }
        return (try? store.snapshotForDefault()) != locked
    }
    public func shutdown() {
        if let observer { store.unobserve(observer); self.observer = nil }
        engine.configurationInvalidated(); panelBinding = nil
    }
}
