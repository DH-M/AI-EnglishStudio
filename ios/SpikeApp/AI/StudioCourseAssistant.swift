import Combine
import SwiftUI
import CourseAssistantKit

/// A capability, not a microphone controller. Owners publish prior to awaiting
/// permission, through recorder preparation, and until the final file is settled.
@MainActor final class StudioCaptureUse: ObservableObject {
    private var owners = Set<UUID>()
    @Published private(set) var isBusy = false
    private var busyObservers:[UUID:()->Void] = [:]
    var becameBusy: (() -> Void)?
    var changed: ((Bool) -> Void)?
    func onBusy(_ id:UUID,_ stop:@escaping ()->Void){busyObservers[id]=stop}
    func forget(_ id:UUID){busyObservers[id]=nil}
    func set(_ owner: UUID, _ busy: Bool) {
        let old = isBusy
        if busy { owners.insert(owner) } else { owners.remove(owner) }
        let next = !owners.isEmpty
        if old != next { isBusy = next; changed?(next) }
        if !old && isBusy { becameBusy?(); for stop in Array(busyObservers.values) {stop()} }
    }
}

@MainActor private final class StudioKnowledgeSlot: AI08KnowledgeBacking {
    var storageScope: AI08KnowledgeStorageScope { .personalDatabase }
    var database: CourseAIKnowledgeBacking?
    var canPersistExtraction: Bool { database != nil }
    var unavailable:(()->Void)?
    private func markUnavailable(_ error:Error) {
        guard let issue=error as? AI08KnowledgeError else{return}
        switch issue {
        case .damaged,.unavailable: database=nil; unavailable?()
        default: break // an optimistic conflict does not disable the profile or destroy the card
        }
    }
    func read() throws -> AI08KnowledgeState {
        guard let database else { throw StudioWorkspace.Issue.missing }
        do { return try database.read() } catch {markUnavailable(error);throw error}
    }
    func mutate(_ change: (inout AI08KnowledgeState) throws -> Void) throws {
        guard let database else { throw StudioWorkspace.Issue.missing }
        do { try database.mutate(change) } catch {markUnavailable(error);throw error}
    }
}

/// One instance per real app container. Cold launch constructs no database, vault
/// read, provider request, reachability observer or synthetic learning state.
@MainActor final class StudioCourseAssistant: ObservableObject {
    private let workspace: StudioWorkspace
    let capture = StudioCaptureUse()
    lazy var dock = StudioDock12(center:self)
    private let slot = StudioKnowledgeSlot()
    lazy var library = AI08KnowledgeRepository(backing:slot)
    @Published private(set) var runtime: AI08CourseRuntime?
    @Published private(set) var libraryReady = false
    @Published private(set) var libraryUnavailable = false
    private var runtimeObservation: AnyCancellable?
    private var runtimeLoad: Task<AI08CourseRuntime, Error>?
    private var storageLoad: Task<Void, Error>?
    private weak var activePage: StudioCourseHost?
    init(workspace: StudioWorkspace) {
        self.workspace = workspace
        capture.changed = { [weak self] busy in
            guard let self else { return }
            self.dock.recordingChanged(busy)
        }
        slot.unavailable = { [weak self] in Task { @MainActor in
            guard let self,self.slot.database==nil else{return}
            self.libraryReady=false; self.libraryUnavailable=true; self.runtime?.engine.extractionAvailabilityChanged()
        } }
    }
    #if DEBUG && targetEnvironment(simulator)
    var configuredFixture14 = false
    /// Use an explicitly isolated temporary workspace and mock transport, never the device vault.
    func installTestRuntime12(_ supplied:AI08CourseRuntime) { precondition(runtime==nil);runtime=supplied }
    #endif
    func prepareRuntime() async throws -> AI08CourseRuntime {
        if let runtime { return runtime }
        if let runtimeLoad { return try await runtimeLoad.value }
        let task = Task { @MainActor () throws -> AI08CourseRuntime in
            let directory = try await workspace.assistantConfigurationDirectory()
            #if DEBUG && targetEnvironment(simulator)
            if configuredFixture14 {
                try await prepareLibrary()
                let pair=try await AI08CourseRuntime.configuredDock14(directory:directory,repository:library)
                installTestRuntime12(pair.0)
                dock.installTestVoice12(pair.1)
                return pair.0
            }
            #endif
            let runtime = try AI08CourseRuntime(supportDirectory: directory, repository:library,
                captureBusy: { [weak capture = self.capture] in capture?.isBusy ?? true }, online:false)
            self.runtimeObservation = runtime.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
            self.runtime = runtime
            return runtime
        }
        runtimeLoad = task
        defer { runtimeLoad = nil }
        return try await task.value
    }
    func prepareLibrary() async throws {
        if libraryReady,slot.canPersistExtraction { return }
        if let storageLoad { return try await storageLoad.value }
        let task = Task { @MainActor () throws -> Void in
            let db = try await workspace.personalKnowledgeDatabase()
            let adapter=CourseAIKnowledgeBacking(database:db)
            _ = try adapter.read() // only on explicit use; reject damaged personal rows before authorizing extraction
            slot.database = adapter
            libraryUnavailable=false; libraryReady = true
            runtime?.engine.extractionAvailabilityChanged()
        }
        storageLoad = task
        defer { storageLoad = nil }
        do { try await task.value } catch {
            libraryUnavailable=true;runtime?.engine.extractionAvailabilityChanged();throw error
        }
    }
    func claim(_ page: StudioCourseHost) {
        if activePage !== page { revokeCurrentPage(); activePage = page }
    }
    func release(_ page: StudioCourseHost) {
        page.invalidate()
        if activePage === page { runtime?.pageChanged(); activePage = nil }
    }
    func revokeCurrentPage() {
        activePage?.invalidate()
        runtime?.pageChanged(); activePage = nil
    }
    private var permissionSheet = false
    func sceneChanged(_ phase: ScenePhase) {
        // Keep only a pending authorization. Never resume capture from a scene callback.
        if phase == .inactive, dock.voice?.phase == .authorizing {
            permissionSheet=true
            dock.voice?.permissionSheetInactive()
            return
        }
        if phase == .active && permissionSheet { permissionSheet=false; return }
        permissionSheet=false
        if phase == .active { runtime?.foreground(); dock.foreground(true) }
        else { dock.foreground(false); revokeCurrentPage(); runtime?.background() }
    }
}
private struct StudioCourseAssistantKey: EnvironmentKey {
    static let defaultValue: StudioCourseAssistant? = nil
}
extension EnvironmentValues {
    var studioCourseAssistant: StudioCourseAssistant? {
        get { self[StudioCourseAssistantKey.self] }
        set { self[StudioCourseAssistantKey.self] = newValue }
    }
}

/// Deliberately no target, answer, score, grade, recording ID, file paths or transcript.
struct StudioCoursePoint: Equatable {
    var course = "my-room-listening"
    var version = "3"
    var scene: String
    var mode: CourseModeV1
    var phase: CoursePhaseV1
    var session: UUID? = nil
    var attempt: UUID? = nil
    var presentation: UUID? = nil
    var title: String = "My Room"
    var knowledgeID: String? = nil
    var contentRevision: Int? = nil
    /// Only set by the host showing this exact word; never infer it from a target ID.
    var displayedObject: String? = nil
    var mayReference: Bool {
        switch (mode, phase) {
        case (.listening,.answerShown),(.exploration,.exploration),(.knowledge,.knowledgeCard): return true
        default: return false
        }
    }
}

@MainActor final class StudioCourseHost: ObservableObject, AssistantCourseHostV1 {
    let pageID = UUID()
    private let fallbackSession = UUID()
    private var generation = 0
    private var actual: () -> StudioCoursePoint? = { nil }
    private var anchor: StudioCoursePoint?
    private var available: () -> AssistantAvailability = { .disabled }
    private var pause: () -> Void = {}
    private var showHint: (() -> Bool)?
    private var authorizedKind: CourseHelpKindV1?
    private var pendingHelp: UUID?
    private var confirmedHelp: UUID?
    private(set) var receipt: AssistantPauseReceiptV1?
    @Published private(set) var awaitingUser = false
    private var requiresResume = false

    func begin(at point: StudioCoursePoint, actual: @escaping () -> StudioCoursePoint?,
               available: @escaping () -> AssistantAvailability, requiresResume: Bool,
               pause: @escaping () -> Void, shownHint: (() -> Bool)?, pauseOnBegin:Bool = true) -> HostContextToken? {
        guard actual() == point, available() != .recordingBusy else { return nil }
        self.actual = actual; self.available = available; self.pause = pause
        self.showHint = shownHint; self.requiresResume = requiresResume
        if anchor != point { generation &+= 1; receipt = nil; pendingHelp = nil; confirmedHelp = nil }
        anchor = point
        // Cancel transport/automatic continuation before even a metadata/database await.
        if pauseOnBegin { pause() }; awaitingUser = requiresResume && pauseOnBegin
        return currentToken
    }
    var availability: AssistantAvailability { available() }
    var currentToken: HostContextToken? {
        guard let anchor, actual() == anchor, available() != .recordingBusy else { return nil }
        return .init(pageID:pageID, sessionID:anchor.session ?? fallbackSession,
                     attemptID:anchor.attempt, revision:anchor.contentRevision ?? 0, presentation:generation)
    }
    func prepareAssistant(source: AssistantEntrySourceV1, token: HostContextToken) -> AssistantPrepareResultV1 {
        guard availability == .ready else { return .unavailable(availability) }
        guard currentToken == token else { return .stale }
        if let receipt { return .prepared(receipt) }
        let r = AssistantPauseReceiptV1(id:UUID(),token:token)
        receipt = r; awaitingUser = requiresResume; return .prepared(r)
    }
    func ownsAssistantPause(_ r: AssistantPauseReceiptV1) -> Bool { receipt == r && currentToken == r.token }
    func authorizeCourseHelp(_ kind:CourseHelpKindV1, receipt r:AssistantPauseReceiptV1, eventID:UUID) -> CourseHelpAuthorizationV1 {
        guard ownsAssistantPause(r), availability == .ready else { return .stale }
        guard showHint != nil, anchor?.phase == .unanswered else { return .denied }
        authorizedKind = kind; pendingHelp = eventID
        return .authorized
    }
    func requestCourseHelp(_ kind:CourseHelpKindV1, receipt r:AssistantPauseReceiptV1, eventID:UUID) -> CourseHelpResultV1 {
        guard ownsAssistantPause(r), availability == .ready else { return .stale }
        guard authorizedKind == kind else { return .denied }
        if confirmedHelp == eventID { return .shown }
        guard pendingHelp == eventID, let showHint else { return .denied }
        pendingHelp = nil
        guard showHint() else { return .cancelled }
        confirmedHelp = eventID; return .shown
    }
    func dismissAssistant(_ r: AssistantPauseReceiptV1) -> AssistantDismissResultV1 {
        guard ownsAssistantPause(r) else { return .ignored }
        receipt = nil; pendingHelp = nil; confirmedHelp = nil
        return .awaitUser
    }
    func resume(_ token:HostContextToken) -> Bool {
        guard awaitingUser, receipt == nil, currentToken == token else { return false }
        awaitingUser = false
        return true // never play, open the microphone, award, or advance
    }
    /// A live continuous session is not a global lock on course input.
    func permitCourseInteraction() { awaitingUser = false }
    func invalidate() {
        generation &+= 1; anchor = nil; receipt = nil; pendingHelp = nil; confirmedHelp = nil
        actual = { nil }; available = { .disabled }; pause = {}; showHint = nil
        awaitingUser = false
    }
    func openKnowledgeSource(_ source:KnowledgeSourceV1) -> KnowledgeDestinationV1 {
        // Navigation from a card belongs to the trusted Library router, never the provider.
        .unavailable
    }
}
