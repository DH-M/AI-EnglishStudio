import SwiftUI
import AI08Core

// Standalone fixture executable. No learner store, network transport, credential vault or audio devices.
@MainActor final class LabProvider: AI08TextProvider {
    var requests = 0
    func stream(binding: AI08ProviderBinding, messages: [AI08ProviderMessage],
                onText: @escaping @MainActor (String) -> Void) async throws {
        requests += 1
        try Task.checkCancellation()
        if messages.first?.role == .system {
            onText(#"{"cards":[{"title":"desk","explanation":"A place to work."}]}"#)
        } else {
            onText("Local fixture answer")
        }
    }
}
@MainActor final class LabState: ObservableObject {
    @Published var busy = false
    @Published var longWrite = false
    @Published var toggle = false
    @Published var plays = 0
    @Published var shows = 0
    @Published var ready = false
    @Published var status = "Local only"
    let host = AI08HostFixture(.explore)
    let provider = LabProvider()
    let library = AI08KnowledgeRepository(backing: AI08MemoryKnowledgeBacking())
    let binding = AI08ProviderBinding(configID: UUID(), providerID: "fixture", modelID: "offline",
                                      credentialRef: UUID(), revision: 1)
    let engine: AI08SessionEngine
    init() {
        let h = host, b = binding
        engine = AI08SessionEngine(provider: provider, availability: { h.availability },
                                   valid: { $0 == b && h.availability == .ready }, sink: library)
    }
    func setReady() {
        ready.toggle(); if !ready { engine.configurationInvalidated() }
        host.enabled = ready; host.hasConfiguration = ready
        status = ready ? "Synthetic service" : "Disabled"
    }
    func open() {
        let token = host.token
        let authority: any AssistantCourseHostV1 = ready ? (host as any AssistantCourseHostV1) : (DisabledAssistantHostV1() as any AssistantCourseHostV1)
        let opened = engine.openCourse(authority, from: .toolbar, token: token, reference: host.reference,
                                       currentToken: { [host] in host.token })
        status = opened ? "Presented" : (host.capture != .idle ? "Capture owns audio" : "Not opened")
    }
}
@main struct CombinationLabApp: App {
    var body: some Scene { WindowGroup { LabScreen() } }
}
@MainActor struct LabScreen: View {
    @StateObject private var lab = LabState()
    var body: some View { LabControls(lab: lab, engine: lab.engine) }
}
@MainActor struct LabControls: View {
    @ObservedObject var lab: LabState
    @ObservedObject var engine: AI08SessionEngine
    var body: some View {
        ScrollView {
            VStack(alignment: .leading) {
                Text("Synthetic combination • no network or microphone")
                VStack {
                    StudioGatedButton("Play fixture") { lab.plays += 1 }.accessibilityIdentifier("lab.play")
                    StudioGatedButton("Translation") { lab.shows += 1 }.accessibilityIdentifier("lab.translate")
                    StudioGatedToggle("Slow", isOn: $lab.toggle).accessibilityIdentifier("lab.slow")
                }
                .modifier(StudioControlWriteGate(busy: lab.busy, admission: .init(locked: { lab.busy }),
                    waitForLongWrite: { while !lab.longWrite { try await Task.sleep(for: .milliseconds(20)) } }))
                Text("play:\(lab.plays) translate:\(lab.shows) slow:\(lab.toggle ? 1 : 0)").accessibilityIdentifier("lab.facts")
                Button("Change simulated write") { lab.longWrite = false; lab.busy.toggle() }.accessibilityValue(Text(lab.busy ? (lab.longWrite ? "busy-long" : "busy-short") : "idle")).accessibilityIdentifier("lab.lock")
                Button("Signal sustained write") { lab.longWrite = true }.accessibilityIdentifier("lab.long")
                Button("Toggle local mock") { lab.setReady() }.accessibilityIdentifier("lab.mock")
                HStack {
                    Button("Prepare") { lab.host.setCapture(.preparing) }.accessibilityIdentifier("lab.prepare")
                    Button("Record") { lab.host.setCapture(.recording) }.accessibilityIdentifier("lab.record")
                    Button("Finish") { lab.host.setCapture(.finishing) }.accessibilityIdentifier("lab.finish")
                    Button("Idle") { lab.host.setCapture(.idle) }.accessibilityIdentifier("lab.idle")
                }
                Button("Open fixture assistant") { lab.open() }.accessibilityIdentifier("lab.open")
                Text(lab.status).accessibilityIdentifier("lab.status")
                if engine.hasLivePresentation {
                    Button("Agree and send local example") {
                        engine.setSendingConsent(true)
                        engine.send(.freeText("Give an example"), using: lab.binding)
                    }.accessibilityIdentifier("lab.send")
                    Button("End with local extraction") { engine.setExtractionConsent(true); engine.end() }.accessibilityIdentifier("lab.end")
                    Button("Collapse only") { engine.collapse(); lab.status = "Await user" }.accessibilityIdentifier("lab.close")
                }
                Text("requests:\(lab.provider.requests) cards:\((try? lab.library.list().count) ?? -1)").accessibilityIdentifier("lab.count")
            }.padding()
        }
    }
}
