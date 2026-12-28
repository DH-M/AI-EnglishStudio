import Foundation
#if canImport(Combine)
import Combine
#endif
#if canImport(Network)
import Network
#endif

/// One long-lived composition for the actual course. The application supplies its own
/// course/recording host and profile-bound storage; neither is fabricated here.
@MainActor public final class AI08CourseRuntime: AI08SessionObservable {
    #if canImport(Combine)
    public let objectWillChange = ObservableObjectPublisher()
    private var subscriptions = Set<AnyCancellable>()
    #endif
    #if canImport(Network)
    private var monitor: NWPathMonitor?
    #endif
    public let store: AI08ConfigStore
    public let provider: AI08DeepSeekProvider
    public let repository: AI08KnowledgeRepository
    public let engine: AI08SessionEngine
    public private(set) var panelBinding: AI08ProviderBinding?
    private let state: State
    private var invalidation: UUID?
    private(set) var networkEpoch = UUID()

    @MainActor private final class State {
        var online: Bool
        var pathConfirmed = true
        var closed = false
        let captureBusy: () -> Bool
        let store: AI08ConfigStore
        weak var engine: AI08SessionEngine?
        init(store: AI08ConfigStore, online: Bool, captureBusy: @escaping () -> Bool) {
            self.store = store; self.online = online; self.captureBusy = captureBusy
        }
        var selection: AI08ProviderBinding? {
            guard !closed else { return nil }
            if let locked = engine?.binding { return store.isVerifiedLearningBinding(locked) ? locked : nil }
            return try? store.snapshotForDefault()
        }
        var availability: AssistantAvailability {
            guard !closed, store.enabled else { return .disabled }
            guard !captureBusy() else { return .recordingBusy }
            guard selection != nil else { return .unconfigured }
            return online ? .ready : .offline
        }
    }

    // The course shell needs presentation and permission changes, not every streamed token.
    // The panel and config form observe the engine/store directly for those fine-grained updates.
    private struct Presentation: Equatable {
        let enabled, online, presented, ending: Bool
        let selected: AI08ProviderBinding?
        let notice: AI08SessionNotice
    }
    private var last: Presentation?
    private func publishPresentation() {
        if !engine.isPresented { panelBinding = nil }
        let value = Presentation(enabled:store.enabled,online:state.online,presented:engine.isPresented,
                                 ending:engine.isEnding,selected:panelBinding ?? selection(),notice:engine.notice)
        guard value != last else { return }; last = value
        #if canImport(Combine)
        objectWillChange.send()
        #endif
    }

    public init(store: AI08ConfigStore, provider: AI08DeepSeekProvider, repository: AI08KnowledgeRepository,
                captureBusy: @escaping () -> Bool = { false }, online: Bool = true) {
        let state = State(store:store, online:online, captureBusy:captureBusy)
        self.state = state; self.store = store; self.provider = provider; self.repository = repository
        self.engine = AI08SessionEngine(provider:provider, availability:{ state.availability },
            valid:{ !state.closed && store.isVerifiedLearningBinding($0) },
            sink:repository.storageScope == .personalDatabase ? repository : nil)
        state.engine = engine
        self.invalidation = store.observeInvalidations { [weak self] id in
            guard let self else { return }
            let bound = self.engine.binding ?? self.panelBinding
            if id == nil || id == bound?.configID { self.engine.configurationInvalidated(); self.panelBinding = nil }
            self.publishPresentation()
        }
        #if canImport(Combine)
        engine.objectWillChange.sink { [weak self] _ in Task { @MainActor in self?.publishPresentation() } }.store(in:&subscriptions)
        store.objectWillChange.sink { [weak self] _ in Task { @MainActor in self?.publishPresentation() } }.store(in:&subscriptions)
        #endif
        publishPresentation()
    }
    #if canImport(Darwin) && canImport(Security)
    /// Metadata is local to this app. Construction never reads the credential vault or
    /// performs an HTTP request. NWPathMonitor observes OS status without probing the provider.
    public convenience init(supportDirectory: URL, repository: AI08KnowledgeRepository,
                            captureBusy: @escaping () -> Bool = { false }, online: Bool = true) throws {
        let store = try AI08ConfigStore(persistence: AI08ConfigFile(supportDirectory:supportDirectory), vault: AI08DeviceVault())
        self.init(store:store, provider:AI08DeepSeekProvider(store:store), repository:repository, captureBusy:captureBusy,online:online)
        #if canImport(Network)
        beginReachabilityObservation()
        let path = NWPathMonitor()
        path.pathUpdateHandler = { [weak self] newPath in
            let connected = newPath.status == .satisfied
            Task { @MainActor in self?.updateReachability(connected) }
        }
        path.start(queue:DispatchQueue(label:"studio.course.assistant.reachability")); monitor = path
        #endif
    }
    #endif
    /// A test/composition initializer starts with its explicitly supplied value. On an actual
    /// device wait for the first OS path update; a missing report is neither online nor offline.
    func beginReachabilityObservation() { state.pathConfirmed = false; state.online = false }
    public var confirmedReachability: Bool? { !state.closed && state.pathConfirmed ? state.online : nil }
    public func waitForInitialReachability() async -> Bool? { await waitForInitialReachability(timeout: .seconds(1)) }
    func waitForInitialReachability(timeout: Duration) async -> Bool? {
        let clock = ContinuousClock(), deadline = clock.now.advanced(by: timeout)
        while confirmedReachability == nil && !state.closed && !Task.isCancelled && clock.now < deadline {
            do { try await clock.sleep(until: min(deadline, clock.now.advanced(by: .milliseconds(40)))) }
            catch { return nil }
        }
        return Task.isCancelled ? nil : confirmedReachability
    }
    public var isOnline: Bool { state.online }
    public var availability: AssistantAvailability { state.availability }
    public func selection() -> AI08ProviderBinding? { state.selection }
    /// Only use outside an active course. Missing a reference on a course page is NOT
    /// permission to use this entry; openCourse keeps the host's current answer policy.
    @discardableResult public func openStandalone() -> Bool {
        guard let selected = selection(), availability == .ready, engine.openStandalone() else { return false }
        panelBinding = engine.binding ?? panelBinding ?? selected; publishPresentation(); return true
    }
    @discardableResult public func openCourse(host: any AssistantCourseHostV1, entry: AssistantEntrySourceV1,
        token: HostContextToken, reference: CourseReferenceV1?, currentToken: @escaping () -> HostContextToken?,
        referenceIsCurrent: (() -> Bool)? = nil) -> Bool {
        guard availability == .ready, let selected = selection(), currentToken() == token else { return false }
        // A new explicit item selection cannot keep showing an older item's reference.
        if engine.isPresented, engine.reference != reference { engine.collapse() }
        guard engine.openCourse(host, from:entry, token:token, reference:reference, currentToken:currentToken, referenceIsCurrent:referenceIsCurrent) else { return false }
        panelBinding = engine.binding ?? selected; publishPresentation(); return true
    }
    /// Use only from an explicit selection of this card's displayed details. Validate the
    /// same revision on opening, before the wire request, and on late completion.
    @discardableResult public func openCard(_ card: AI08KnowledgeCard, host: any AssistantCourseHostV1,
        token: HostContextToken, displayedReference: CourseReferenceV1,
        currentToken: @escaping () -> HostContextToken?) -> Bool {
        guard availability == .ready, displayedReference.token == token,
              displayedReference.mode == .knowledge, displayedReference.phase == .knowledgeCard,
              displayedReference.helpPolicy == .visibleOnly, displayedReference.knowledgeID == card.id.uuidString,
              displayedReference.panelVisibleText == card.content.explanation,
              let current = try? repository.cardForPreview(id:card.id, expectedRevision:card.revision),
              current == card else { return false }
        let repo = repository, revision = repository.publicationRevision
        let storedCardIsCurrent: () -> Bool = {
            guard let latest = try? repo.cardForPreview(id:card.id, expectedRevision:card.revision) else { return false }
            return latest == card
        }
        // On-screen rendering and stream chunks check a cheap generation, never fetch the
        // whole library. Recheck the actual stored card right before sending and saving.
        return openCourse(host:host,entry:.selection,token:token,reference:displayedReference,currentToken:{
            guard repo.publicationRevision == revision else { return nil }
            return currentToken()
        },referenceIsCurrent:storedCardIsCurrent)
    }
    public func hostStateChanged() {
        engine.hostStateChanged()
        if engine.isPresented && (!engine.hasLivePresentation || state.captureBusy()) { engine.collapse() }
        publishPresentation()
    }
    public func pageChanged() { engine.pageChanged(); publishPresentation() }
    public func background() { engine.background(); publishPresentation() }
    public func foreground() { engine.foreground(); publishPresentation() }
    public func updateReachability(_ online: Bool) {
        guard !state.closed, !state.pathConfirmed || state.online != online else { return }
        networkEpoch = UUID()
        state.pathConfirmed = true; state.online = online
        if online { engine.connectionRestored() } else { engine.connectionLost() }
        publishPresentation()
    }
    /// Only on owner/profile teardown. Never extracts, submits, resumes audio or navigates.
    public func shutdown() {
        guard !state.closed else { return }; state.closed = true
        if let invalidation { store.unobserve(invalidation); self.invalidation = nil }
        #if canImport(Network)
        monitor?.cancel(); monitor = nil
        #endif
        #if canImport(Combine)
        subscriptions.removeAll()
        #endif
        engine.configurationInvalidated(); panelBinding = nil; publishPresentation()
    }
}
