import Foundation
#if canImport(Combine)
import Combine
public protocol AI08SessionObservable: ObservableObject {}
#else
public protocol AI08SessionObservable: AnyObject {}
#endif

/// Ephemeral local exchange. No Codable, transcript persistence, analytics or microphone.
public struct AI08SessionExchange: Identifiable {
    public let id: UUID
    public let question: String
    public let answer: String
    fileprivate let token: HostContextToken?
    fileprivate let reference: String?
    fileprivate let source: CourseReferenceV1?
    fileprivate let genericStrategy: Bool
    fileprivate let plainCourse: String?
    fileprivate let referenceIsCurrent: (() -> Bool)?
}

public enum AI08SessionNotice: Equatable {
    case ready, receiving, interrupted, stopped, offline, disabled, unconfigured
    case recordingBusy, stalePage, needsHostHelp, invalidInput, configChanged, confirmConsent
    case mustEndBeforeSwitch, limit, extracting, saved(Int), noNewCards, notSaved
    case providerFailure(AI08ProviderError)
}

@MainActor
public final class AI08SessionEngine: AI08SessionObservable {
    #if canImport(Combine)
    public let objectWillChange = ObservableObjectPublisher()
    #endif
    public private(set) var notice: AI08SessionNotice = .ready
    public private(set) var sessionID: UUID?
    public private(set) var binding: AI08ProviderBinding?
    private var buffer = ""
    private var promptInFlight: String?
    /// Do not render an earlier request while waiting for a route-change notification.
    public var partial: String { hasLivePresentation ? buffer : "" }
    public var pendingQuestion: String? { hasLivePresentation ? promptInFlight : nil }
    public private(set) var sendingConsent = false
    private var extractionGrant = false
    public private(set) var extractionConsent: Bool {
        get { extractionGrant && canRequestExtraction }
        set { extractionGrant = newValue }
    }
    public func extractionAvailabilityChanged() {
        changed()
        if !canRequestExtraction { setExtractionConsent(false) }
    }
    private var authorizedHelp: (receipt: AssistantPauseReceiptV1, eventID: UUID)?
    public private(set) var isPresented = false
    public private(set) var isForeground = true
    public private(set) var includesReference = false
    public private(set) var reference: CourseReferenceV1?
    // The voice coordinator follows one exact request/host lease; it never infers
    // completion from text or sends over a second transport.
    var currentRequestID12: UUID? { activeRequest }
    var leaseToken12: HostContextToken? { token }
    public var isReceiving: Bool { activeRequest != nil }
    public var isEnding: Bool { extractionID != nil }
    public var canRequestExtraction: Bool { sink?.canPersistExtraction == true }
    public var hasUnsavedContent: Bool { sessionID != nil || isEnding }
    public var previewReference: String? {
        guard hasLivePresentation, includesReference, let ref = reference, isOpenReference(ref) else { return nil }
        return ref.panelVisibleText
    }
    // Optional scope v12. Preview is produced from closed local enums, never from a
    // user-authored card title, object ID, hidden label, file path or learner record.
    private var grantedContext12: CourseReferenceV1?
    public var previewContext12: String? {
        guard previewReference != nil, let r=reference else { return nil }
        if r.mode == .knowledge && r.phase == .knowledgeCard { return "知识卡 · 已展示内容" }
        guard r.courseID == "my-room-listening" else { return nil }
        switch (r.mode,r.phase) {
        case (.exploration,.exploration): return "My Room · 自由探索"
        case (.listening,.answerShown),(.listening,.demonstrationShown): return "My Room · 已展示内容"
        default: return nil
        }
    }
    public var contextConsent12: Bool {
        sendingConsent && grantedContext12 != nil && grantedContext12 == reference && previewContext12 != nil
    }
    public func setContextConsent12(_ allowed:Bool) {
        if !allowed {
            guard let old=grantedContext12 else { return }
            changed(); grantedContext12=nil
            // A completed answer may echo its scene label. Keep local display, not
            // retransmission/extraction of this scope or its dependent follow-ups.
            locallyRetainedOnly.formUnion(exchanges.filter { $0.token == old.token }.map(\.id))
            if isReceiving { cancelStream(status:.stopped) }
        } else if sendingConsent && previewContext12 != nil && !checkExpiry() {
            changed(); grantedContext12=reference
        }
    }
    public var allowsFreeText: Bool {
        guard hasLivePresentation else { return false }
        switch CourseOutboundPolicyV1.plan(question: .freeText("…"), reference: reference,
                                            token: token, currentToken: currentToken?(), includeReference: false) {
        case .send: return true
        default: return false
        }
    }
    public var visibleExchanges: [AI08SessionExchange] {
        guard hasLivePresentation else { return [] }
        let open = allowsFreeText
        return exchanges.filter {
            if $0.token == token { return open || $0.genericStrategy }
            return open && canContinue($0)
        }
    }
    // Only plain open questions can follow the learner across My Room pages.
    // A card, quoted line or answer derived from one stays in its original scope.
    private var plainCourse: String? {
        guard let ref = reference, ref.courseID == "my-room-listening",
              ref.mode != .knowledge, ref.visibleText == nil, allowsFreeText else { return nil }
        return ref.courseID
    }
    private func canContinue(_ exchange: AI08SessionExchange) -> Bool {
        guard let course = exchange.plainCourse else { return false }
        return course == plainCourse
    }
    public let turnLimit = 12
    private let clock: () -> TimeInterval
    private let provider: AI08TextProvider
    private let valid: (AI08ProviderBinding) -> Bool
    private let availability: () -> AssistantAvailability
    private let sink: AI08ExtractionSink?
    private let cardContext: (CourseReferenceV1?) -> AI08KnowledgeContext
    private var exchanges: [AI08SessionExchange] = []
    private struct Attempt {
        let question: CourseQuestionV1
        let binding: AI08ProviderBinding
        let token: HostContextToken?
    }
    private var activeAttempt: Attempt?, retryAttempt: Attempt?
    private var activeRequest: UUID?
    private var extractionID: UUID?
    private var extractionSourcesAreCurrent: (() -> Bool)?
    private var referenceIsCurrent: (() -> Bool)?
    private var liveTask: Task<Void, Never>?
    private var timerTask: Task<Void, Never>?
    private var lastInteraction: TimeInterval?
    private var offlinePracticeFence:(owner:UUID,began:TimeInterval,lease:UUID)?
    var roomLease: UUID? {
        guard isForeground, !isPresented, !isReceiving, !isEnding else { return nil }
        return offlinePracticeFence?.lease
    }
    /// Suspend this conversation in place, including its inactivity extraction.
    /// The practice cannot race a previously-authorized extraction already under way.
    public func enterOfflinePractice(_ owner:UUID)->Bool {
        if let f=offlinePracticeFence {return f.owner==owner}
        guard !isEnding else{return false}
        offlinePracticeFence=(owner,clock(),UUID());timerTask?.cancel();timerTask=nil
        collapse()
        return !isReceiving && !isEnding
    }
    public func leaveOfflinePractice(_ owner:UUID) {
        guard let f=offlinePracticeFence,f.owner==owner else{return}
        offlinePracticeFence=nil
        if let last=lastInteraction {lastInteraction=last+max(0,clock()-f.began)}
        resumeTimer()
    }
    private var host: AssistantCourseHostV1?
    private var receipt: AssistantPauseReceiptV1?
    private var currentToken: (() -> HostContextToken?)?
    private var token: HostContextToken? { receipt?.token }
    /// Token equality is necessary but insufficient: the host must still own this exact pause lease.
    public var hasLivePresentation: Bool {
        guard isPresented, isForeground else { return false }
        if let host {
            guard let lease = receipt, currentToken?() == lease.token else { return false }
            return host.ownsAssistantPause(lease)
        }
        return receipt == nil && currentToken == nil
    }
    /// Local preference identity is not a capability. A fresh lease/presentation must never
    /// silently restore a removed citation on the same question and the same selected item.
    private struct RemovedReference: Equatable {
        let pageID, hostSession: UUID
        let attemptID: UUID?
        let courseID, courseVersion, sceneID: String
        let mode: CourseModeV1
        let objectID, knowledgeID, visibleSelection: String?
        init(_ ref: CourseReferenceV1) {
            pageID = ref.token.pageID; hostSession = ref.token.sessionID; attemptID = ref.token.attemptID
            courseID = ref.courseID; courseVersion = ref.courseVersion; sceneID = ref.sceneID; mode = ref.mode
            objectID = ref.objectID; knowledgeID = ref.knowledgeID
            // Two explicit sentence rows can share all course IDs; only the approved,
            // display-safe sentence identifies the selected item, never any hidden source.
            visibleSelection = ref.panelVisibleText
        }
    }
    private var removedReferences: [RemovedReference] = []
    // These turns can still be read locally, but their questions *or answers* may repeat an
    // explicitly withdrawn reference. Never rebuild a provider request from them.
    private var locallyRetainedOnly = Set<UUID>()

    public init(provider: AI08TextProvider,
                availability: @escaping () -> AssistantAvailability,
                valid: @escaping (AI08ProviderBinding) -> Bool,
                sink: AI08ExtractionSink? = nil,
                cardContext: @escaping (CourseReferenceV1?) -> AI08KnowledgeContext = { ref in
                    guard let ref, ref.mode != .knowledge else { return .none }
                    return AI08KnowledgeContext(source: KnowledgeSourceV1(courseID: ref.courseID,
                        courseVersion: ref.courseVersion, sceneID: ref.sceneID), visibleExcerpt: ref.visibleText)
                },
                clock: (() -> TimeInterval)? = nil) {
        self.provider = provider; self.availability = availability; self.valid = valid
        self.sink = sink; self.cardContext = cardContext
        if let clock { self.clock = clock } else {
            // ContinuousClock includes sleep/suspend, unlike a countdown tied to screen wake time.
            let continuous = ContinuousClock(), start = ContinuousClock().now
            self.clock = {
                let value = start.duration(to: continuous.now).components
                return Double(value.seconds) + Double(value.attoseconds) / 1e18
            }
        }
    }

    private func changed() {
        #if canImport(Combine)
        objectWillChange.send()
        #endif
    }
    private func show(_ status: AI08SessionNotice) { changed(); notice = status }
    private func isOpenReference(_ ref: CourseReferenceV1) -> Bool {
        // Use the same fail-closed policy for visible captions as for the request.
        if case let .send(turn) = CourseOutboundPolicyV1.plan(
            question: .freeText("…"), reference: ref, token: token,
            currentToken: currentToken?(), includeReference: true) { return turn.visibleText != nil }
        return false
    }
    private func ensureAvailable(_ state: AssistantAvailability) -> Bool {
        switch state {
        case .ready: return true
        case .recordingBusy: show(.recordingBusy)
        case .disabled: show(.disabled)
        case .offline: show(.offline)
        case .unconfigured: show(.unconfigured)
        }
        return false
    }
    private func touch() {
        guard offlinePracticeFence == nil else{return}
        lastInteraction = clock(); timerTask?.cancel()
        guard sessionID != nil, isForeground else { return }
        timerTask = Task { @MainActor [weak self] in
            do { try await Task.sleep(nanoseconds: 1_800_000_000_000) } catch { return }
            self?.checkExpiry()
        }
    }
    /// Called on foreground before any new send; course activity never calls touch.
    @discardableResult public func checkExpiry() -> Bool {
        guard offlinePracticeFence == nil, isForeground, sessionID != nil, let last = lastInteraction,
              clock() - last >= 1800 else { return false }
        end(); return true
    }
    /// Explicit assistant input only. Ordinary course gestures and route changes do not extend TTL.
    public func userInteracted() {
        guard isPresented, isForeground, sessionID != nil, !checkExpiry() else { return }
        touch()
    }
    private func resumeTimer() {
        timerTask?.cancel()
        guard offlinePracticeFence == nil, isForeground, sessionID != nil, let last = lastInteraction else { return }
        let remaining = min(1800, max(0, 1800 - (clock() - last)))
        timerTask = Task { @MainActor [weak self] in
            do { try await Task.sleep(nanoseconds: UInt64(remaining * 1_000_000_000)) } catch { return }
            self?.checkExpiry()
        }
    }

    @discardableResult public func openStandalone() -> Bool {
        guard offlinePracticeFence == nil, isForeground, !checkExpiry(), !isEnding, ensureAvailable(availability()) else { return false }
        // A course-scoped panel cannot be converted to unscoped by clearing its reference.
        if isPresented { return host == nil && hasLivePresentation }
        changed(); isPresented = true; reference = nil; includesReference = false
        userInteracted(); return true
    }
    @discardableResult public func openCourse(_ host: AssistantCourseHostV1, from source: AssistantEntrySourceV1,
        token proposed: HostContextToken, reference: CourseReferenceV1?,
        currentToken: @escaping () -> HostContextToken?, referenceIsCurrent: (() -> Bool)? = nil) -> Bool {
        guard offlinePracticeFence == nil, isForeground, !checkExpiry(), !isEnding, ensureAvailable(host.availability),
              ensureAvailable(availability()) else { return false }
        guard currentToken() == proposed, reference == nil || reference?.token == proposed else {
            show(.stalePage); return false
        }
        if isPresented {
            if hasLivePresentation, let receipt { return token == proposed && host.ownsAssistantPause(receipt) }
            collapse() // only an explicit user open can acquire a fresh lease
        }
        switch host.prepareAssistant(source: source, token: proposed) {
        case .stale: show(.stalePage); return false
        case let .unavailable(state): _ = ensureAvailable(state); return false
        case let .prepared(lease):
            guard lease.token == proposed, currentToken() == proposed, host.ownsAssistantPause(lease) else {
                _ = host.dismissAssistant(lease); show(.stalePage); return false
            }
            changed(); self.host = host; self.receipt = lease; self.currentToken = currentToken; self.referenceIsCurrent = referenceIsCurrent
            self.reference = reference; includesReference = reference.map { !removedReferences.contains(RemovedReference($0)) } ?? false
            if sessionID == nil { notice = .ready; endDetail="" }
            // A new host lease may just be navigation, capture release or foregrounding.
            // The dock records explicit interaction separately.
            isPresented = true; return true
        }
    }
    public func removeReference() {
        guard hasLivePresentation else { return }; setContextConsent12(false); changed(); includesReference = false
        if let reference {
            let key = RemovedReference(reference)
            // A prior presentation of the same item may have another token. Exclude its
            // dependent follow-ups too, not just the literal visible-reference field.
            var scopes = Set(exchanges.compactMap { x -> HostContextToken? in
                guard let source = x.source, RemovedReference(source) == key else { return nil }
                return x.token
            })
            scopes.insert(reference.token)
            locallyRetainedOnly.formUnion(exchanges.compactMap { x in
                x.token.map { scopes.contains($0) } == true ? x.id : nil
            })
            if isReceiving { cancelStream(status: .stopped) }
            if !removedReferences.contains(key) { removedReferences.append(key) }
        }
        // Revoke first even on the exact expiry boundary: ending cannot extract a withdrawn reference.
        if !checkExpiry() { userInteracted() }
    }
    public var canOfferHostHelp: Bool { hasLivePresentation && host?.availability == .ready }
    /// Phase one: ask the owner before the view is allowed to construct or show any lesson help.
    public func authorizeHostHelp(eventID: UUID) -> CourseHelpAuthorizationV1 {
        guard canOfferHostHelp, !checkExpiry(), let host, let receipt else { return .stale }
        changed(); authorizedHelp = nil
        let result = host.authorizeCourseHelp(.helpMeSay, receipt: receipt, eventID: eventID)
        guard canOfferHostHelp, self.receipt == receipt else { return .stale }
        if result == .authorized { authorizedHelp = (receipt,eventID); userInteracted() }
        return result
    }
    public func mayRenderHostHelp(eventID: UUID) -> Bool {
        guard canOfferHostHelp, let grant = authorizedHelp else { return false }
        return grant.eventID == eventID && grant.receipt == receipt
    }
    /// Phase two: invoked by the actual mounted host-provided view, never on a tap or grant alone.
    public func requestHostHelp(eventID: UUID) -> CourseHelpResultV1 {
        guard mayRenderHostHelp(eventID: eventID), !checkExpiry(), let host, let receipt else { return .stale }
        let result = host.requestCourseHelp(.helpMeSay, receipt: receipt, eventID: eventID)
        if result != .shown { changed(); authorizedHelp = nil }
        return result
    }

    /// Consent lives here, not in the transient sheet. Revocation is applied before checking expiry.
    public func setSendingConsent(_ allowed: Bool) {
        if !allowed {
            setContextConsent12(false); changed(); sendingConsent = false; setExtractionConsent(false)
            if isReceiving { cancelStream(status: .stopped) }
        } else if hasLivePresentation, !checkExpiry() { changed(); sendingConsent = true }
    }
    public func setExtractionConsent(_ allowed: Bool) {
        if !allowed {
            changed(); extractionConsent = false
            if isEnding { discard(status: .notSaved) }
        } else if canRequestExtraction, sendingConsent, hasLivePresentation, !checkExpiry() {
            changed(); extractionConsent = true
        }
    }
    private func releasePanel() {
        let oldHost = host, oldReceipt = receipt
        setContextConsent12(false)
        isPresented = false; receipt = nil; host = nil; currentToken = nil; referenceIsCurrent = nil
        reference = nil; includesReference = false; authorizedHelp = nil
        if sessionID == nil && !isEnding { sendingConsent = false; extractionConsent = false }
        // Revoke our presentation before the host synchronously publishes its state change.
        if let oldReceipt { _ = oldHost?.dismissAssistant(oldReceipt) }
    }
    public func collapse() {
        guard isPresented else { return }; changed()
        // No hidden token use after leaving. Completed turns survive this close.
        if activeRequest != nil { cancelStream(status: .stopped) }
        releasePanel()
    }
    /// Invalidate visible state even without a route transition. All action/callback guards also recheck
    /// the live lease independently, so late/missed notifications cannot authorize a send or a help display.
    public func hostStateChanged() {
        guard isPresented else { return }
        if !hasLivePresentation {
            changed(); authorizedHelp = nil
            if isReceiving { cancelStream(status: .stalePage) } else { show(.stalePage) }
        } else { changed() }
    }
    public func pageChanged() { collapse() }
    public func background() {
        changed(); isForeground = false; timerTask?.cancel(); collapse()
        if isEnding { discard(status: .notSaved) }
    }
    public func foreground() { changed(); isForeground = true; if !checkExpiry() { resumeTimer() } }
    public func connectionLost() {
        if isEnding { discard(status: .notSaved) }
        else if activeRequest != nil { cancelStream(status: .offline) }
        else if sessionID != nil || isPresented { show(.offline) }
        else { changed() } // retain a completed saved/not-saved receipt while offline
    }
    /// Re-evaluate visible retry eligibility without sending, replaying or switching a provider.
    public func connectionRestored() { changed() }
    /// Invoke only after the settings UI confirms disabling/deleting/replacing an in-use key.
    public func configurationInvalidated() { discard(status: .configChanged) }
    private func discard(status: AI08SessionNotice, retainExtractionGrant: Bool = false) {
        changed(); activeRequest = nil; extractionID = nil; extractionSourcesAreCurrent = nil; liveTask?.cancel(); liveTask = nil
        timerTask?.cancel(); timerTask = nil; releasePanel(); binding = nil; sessionID = nil
        exchanges.removeAll(); buffer = ""; promptInFlight = nil; removedReferences.removeAll(); locallyRetainedOnly.removeAll()
        activeAttempt = nil; retryAttempt = nil
        lastInteraction = nil; sendingConsent = false; extractionConsent = retainExtractionGrant; notice = status
    }

    public func send(_ question: CourseQuestionV1, using selected: AI08ProviderBinding) {
        guard isForeground, !checkExpiry(), isPresented, !isEnding, !isReceiving else { return }
        guard hasLivePresentation else { show(.stalePage); return }
        guard ensureAvailable(availability()) else { return }
        if let host { guard ensureAvailable(host.availability) else { return } }
        guard sendingConsent else { show(.confirmConsent); return }
        guard valid(selected) else { show(.configChanged); return }
        if let binding, binding != selected { show(.mustEndBeforeSwitch); return }
        guard exchanges.count < turnLimit else { show(.limit); return }
        let outbound: CourseOutboundTurnV1
        switch CourseOutboundPolicyV1.plan(question: question, reference: reference, token: token,
                currentToken: currentToken?(), includeReference: includesReference) {
        case let .send(turn): outbound = turn
        case .hostHelp: show(.needsHostHelp); return
        case .stale: show(.stalePage); return
        case .invalid: show(.invalidInput); return
        }
        let scope = token, session = sessionID ?? UUID(), request = UUID()
        let referenceCheck = referenceIsCurrent
        guard referenceCheck?() != false else { show(.stalePage); return }
        let prior = outbound.mayIncludeHistory ? exchanges.filter {
            ($0.token == scope || canContinue($0)) && !locallyRetainedOnly.contains($0.id) && $0.referenceIsCurrent?() != false
        }.suffix(5) : []
        var messages: [AI08ProviderMessage] = []
        for pair in prior {
            messages.append(.init(role: .user, content: Self.content(pair.question, pair.reference)))
            messages.append(.init(role: .assistant, content: pair.answer))
        }
        let contextLabel = outbound.mayIncludeHistory && outbound.visibleText != nil && contextConsent12 ? previewContext12 : nil
        let prompt = contextLabel.map { outbound.question + "\n\n已同意发送的场景：" + $0 } ?? outbound.question
        messages.append(.init(role: .user, content: Self.content(prompt, outbound.visibleText)))
        // Preserve the new question unmodified; retire the oldest complete pair until the established
        // adapter limits are met. No authority to silently truncate the learner's current input.
        while messages.count > 1 && !Self.fitsAdapter(messages) { messages.removeFirst(2) }
        guard Self.fitsAdapter(messages) else { show(.limit); return }
        changed(); sessionID = session; binding = selected; activeRequest = request
        activeAttempt = .init(question:question,binding:selected,token:scope); retryAttempt = nil
        promptInFlight = outbound.question; buffer = ""; notice = .receiving; touch()
        let source = outbound.visibleText == nil ? nil : reference
        let continuationCourse = outbound.mayIncludeHistory && prior.allSatisfy({ $0.plainCourse != nil }) ? plainCourse : nil
        liveTask = Task { @MainActor [weak self, provider] in
            guard !Task.isCancelled, self?.accepts(request, session: session, scope: scope, selected: selected) == true else { return }
            do {
                guard referenceCheck?() != false else { self?.cancelStream(status: .stalePage); return }
                try await provider.stream(binding: selected, messages: messages, whileAuthorized: { [weak self] in
                    guard let self, self.accepts(request,session:session,scope:scope,selected:selected),
                          referenceCheck?() != false else { return false }
                    return contextLabel == nil || (self.contextConsent12 && self.previewContext12 == contextLabel)
                }) { [weak self] chunk in
                    guard let self, self.accepts(request, session: session, scope: scope, selected: selected) else { return }
                    guard self.buffer.utf8.count + chunk.utf8.count <= 16_384 else {
                        self.cancelStream(status: .limit); return
                    }
                    self.changed(); self.buffer += chunk
                }
                guard let self, self.accepts(request, session: session, scope: scope, selected: selected) else { return }
                // A second storage handle may revoke a card without publishing to this view.
                guard referenceCheck?() != false else { self.cancelStream(status: .stalePage); return }
                guard !self.buffer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    self.cancelStream(status: .interrupted); return
                }
                self.changed(); self.exchanges.append(.init(id: request, question: outbound.question,
                    answer: self.buffer, token: scope, reference: outbound.visibleText, source: source,
                    genericStrategy: question == .studyStrategy, plainCourse: continuationCourse, referenceIsCurrent: referenceCheck))
                self.buffer = ""; self.promptInFlight = nil; self.activeRequest = nil
                self.liveTask = nil; self.activeAttempt = nil; self.retryAttempt = nil; self.notice = .ready; self.touch()
            } catch {
                guard let self, self.activeRequest == request else { return }
                self.cancelStream(status: .providerFailure(AI08ProviderError.sanitize(error)))
            }
        }
    }
    private func accepts(_ request: UUID, session: UUID, scope: HostContextToken?,
                         selected: AI08ProviderBinding) -> Bool {
        guard activeRequest == request, sessionID == session, !Task.isCancelled else { return false }
        guard sendingConsent, hasLivePresentation, isCurrent(scope), valid(selected), availability() == .ready,
              host == nil || host?.availability == .ready else {
            cancelStream(status: .interrupted); return false
        }
        return true
    }
    private func isCurrent(_ scope: HostContextToken?) -> Bool { scope == token && scope == currentToken?() }
    private static func fitsAdapter(_ messages: [AI08ProviderMessage]) -> Bool {
        (1...16).contains(messages.count) && messages.last?.role == .user &&
            messages.allSatisfy { !$0.content.isEmpty && $0.content.utf8.count <= 4096 } &&
            messages.reduce(0, { $0 + $1.content.utf8.count }) <= 12_288
    }
    public func offersRetry(for selected: AI08ProviderBinding) -> Bool {
        guard let attempt = retryAttempt, sessionID != nil, !isReceiving, !isEnding, hasLivePresentation,
              sendingConsent, availability() == .ready, attempt.binding == selected, valid(selected),
              binding == selected, attempt.token == token, referenceIsCurrent?() != false else { return false }
        if case .send = CourseOutboundPolicyV1.plan(question:attempt.question,reference:reference,token:token,
            currentToken:currentToken?(),includeReference:includesReference) { return true }
        return false
    }
    public func retryPreview(for selected: AI08ProviderBinding) -> String? {
        guard offersRetry(for:selected), let attempt = retryAttempt else { return nil }
        switch attempt.question {
        case .studyStrategy: return CourseOutboundPolicyV1.strategyQuestion
        case .freeText(let text): return text
        }
    }
    /// Requires a new explicit tap. Rebuild the plan from current visible/reference selection and
    /// valid ownership. An old transport object, old bytes or another model is never replayed.
    public func retryLast(using selected: AI08ProviderBinding) {
        guard offersRetry(for:selected), let attempt = retryAttempt else { return }
        send(attempt.question,using:selected)
    }
    private static func content(_ question: String, _ ref: String?) -> String {
        guard let ref else { return question }
        return question + "\n\n已选择的可见引用：\n" + ref
    }
    public func stop() { if isReceiving { cancelStream(status: .stopped); touch() } }
    private func cancelStream(status: AI08SessionNotice) {
        changed(); retryAttempt = activeAttempt; activeAttempt = nil
        activeRequest = nil; liveTask?.cancel(); liveTask = nil
        buffer = ""; promptInFlight = nil; notice = status
    }

    /// Closes in-memory chat immediately. One locked binding, one extraction, no retry queue.
    public private(set) var endDetail = ""
    public func end() {
        guard offlinePracticeFence == nil else{return}
        guard !isEnding else { return }
        guard let id = sessionID, let locked = binding else {
            if isPresented { changed(); releasePanel() }
            return // repeated termination must not replace a saved/not-saved terminal receipt
        }
        let completed = exchanges.filter { !locallyRetainedOnly.contains($0.id) && $0.referenceIsCurrent?() != false }, canExtract = isForeground && extractionConsent &&
            (!isPresented || hasLivePresentation) && valid(locked) && availability() == .ready && canRequestExtraction
        endDetail = !extractionConsent ? "对话已结束，未开启提炼。" :
            completed.isEmpty ? "没有可提炼的完整问答。" : "提炼未完成，不会自动补发。"
        discard(status: completed.isEmpty ? .noNewCards : .notSaved,
                retainExtractionGrant: !completed.isEmpty && canExtract)
        guard !completed.isEmpty, canExtract, let sink else { return }
        var messages: [AI08ProviderMessage] = [.init(role: .system, content:
            "请只返回 JSON：{\"cards\":[]}。从已有问答提炼零至三条英文知识。每条含 title、explanation，可选 word、phrase、example、caveat；无可保留的知识时返回空数组。不要添加标识、链接、工具操作或额外字段。")]
        // The real DeepSeek adapter requires a final user message, at most 16 messages/12 KiB,
        // <=4 KiB per message. Keep only whole eligible completed exchanges, never partial answers.
        let instruction = AI08ProviderMessage(role:.user,content:"按上述格式提炼以上已完成的问答。没有值得保存的知识时返回空 cards 数组。")
        var included: [AI08SessionExchange] = []
        for pair in completed.reversed() {
            let candidate = [AI08ProviderMessage(role:.user,content:Self.content(pair.question,pair.reference)),
                             AI08ProviderMessage(role:.assistant,content:pair.answer)]
            guard candidate.allSatisfy({ $0.content.utf8.count <= 4096 }) else { continue }
            var trial = messages; trial.insert(contentsOf:candidate, at:1); trial.append(instruction)
            guard Self.fitsAdapter(trial) else { break }
            messages.insert(contentsOf:candidate, at:1); included.append(pair)
        }
        guard !included.isEmpty else { discard(status:.notSaved); return }
        messages.append(instruction)
        // Do not infer shared identity from spelling or let an LLM choose a database key.
        let first = included.first?.source
        let common = included.allSatisfy { $0.source == first } ? first : nil
        let context = cardContext(common)
        let sourceChecks = included.compactMap { $0.referenceIsCurrent }
        changed(); extractionID = id; binding = locked; notice = .extracting
        extractionSourcesAreCurrent = { sourceChecks.allSatisfy { $0() } }
        liveTask = Task { @MainActor [weak self, provider] in
            var result = ""
            guard let self, self.canFinish(id, locked) else { return }
            guard self.extractionSourcesAreCurrent?() != false else { self.discard(status:.notSaved); return }
            do {
                try await provider.stream(binding: locked, messages: messages, whileAuthorized: { [weak self] in
                    guard let self, self.canFinish(id, locked) else { return false }
                    return self.extractionSourcesAreCurrent?() != false
                }) { [weak self] part in
                    guard let self, self.canFinish(id, locked) else { return }
                    guard result.utf8.count + part.utf8.count <= 24_576 else {
                        self.discard(status: .notSaved); return
                    }
                    result += part
                }
                guard self.canFinish(id, locked) else { return }
                guard self.extractionSourcesAreCurrent?() != false else { self.discard(status:.notSaved); return }
                _ = try AI08ExtractionValidator.cards(from:Data(result.utf8))
                self.endDetail = "知识点保存失败，请检查本机存储。"
                let outcome = try sink.acceptExtraction(sessionID: id, response: Data(result.utf8),
                                                        context: context, createdAt: Date())
                switch outcome {
                case .saved(let n) where (1...3).contains(n): self.discard(status: .saved(n))
                case .saved: self.discard(status: .notSaved)
                case .noNewCards, .alreadyHandled: self.endDetail="没有新增知识点。"; self.discard(status: .noNewCards)
                }
            } catch { if self.extractionID == id { self.discard(status: .notSaved) } }
        }
    }
    private func canFinish(_ id: UUID, _ locked: AI08ProviderBinding) -> Bool {
        guard extractionID == id else { return false }
        guard extractionConsent, isForeground, !Task.isCancelled, valid(locked), availability() == .ready else {
            discard(status: .notSaved); return false
        }
        return true
    }
}
