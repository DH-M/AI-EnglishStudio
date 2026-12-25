#if canImport(SwiftUI) && os(iOS)
import SwiftUI

/// Deliberately cannot be switched to a real provider. Not attached to StudioNavigation.
@MainActor private final class AI08FixtureProvider: AI08TextProvider {
    func stream(binding: AI08ProviderBinding, messages: [AI08ProviderMessage],
                onText: @escaping @MainActor (String) -> Void) async throws {
        let chunks: [String]
        if messages.first?.role == .system {
            let hasSeenSentence = messages.dropFirst().contains { $0.role == .user && $0.content.contains("On the desk.") }
            chunks = hasSeenSentence
                ? ["{\"cards\":[", "{\"title\":\"on the desk\",\"explanation\":\"表示在书桌表面。\",\"phrase\":\"on the desk\"}]}"]
                : ["{\"cards\":", "[]}"]
        } else if messages.last?.content.contains("On the desk.") == true {
            chunks = ["模拟回答：", "on the desk 指在书桌表面上。"]
        } else { chunks = ["模拟回答：", "先慢慢听一遍。", "需要时再看一句例子。"] }
        for chunk in chunks {
            try await Task.sleep(nanoseconds: 220_000_000)
            try Task.checkCancellation(); onText(chunk)
        }
    }
}
@MainActor private final class AI08DemoOwner: ObservableObject {
    @Published private(set) var hostEpoch = 0
    let host: AI08HostFixture
    private let fixtureBinding: AI08ProviderBinding?
    let runtime: AI08SessionRuntime?
    let independent: Bool
    var selected: AI08ProviderBinding? { runtime?.panelBinding ?? fixtureBinding }
    let engine: AI08SessionEngine
    let repository: AI08KnowledgeRepository
    let library: AI08HostLibraryBridge
    func notifyHostChange() { objectWillChange.send() }
    init(repository: AI08KnowledgeRepository?) {
        let host = AI08HostFixture(), item = AI08ProviderBinding(configID: UUID(), providerID: "本地模拟",
            modelID: "合成响应（不联网）", credentialRef: UUID(), revision: 1)
        self.host = host; fixtureBinding = item; self.runtime = nil; independent = false
        let repository = repository ?? AI08KnowledgeRepository(backing: AI08MemoryKnowledgeBacking())
        self.repository = repository
        self.library = AI08HostLibraryBridge(room: host, repository: repository)
        let engine = AI08SessionEngine(provider: AI08FixtureProvider(), availability: { host.availability },
            valid: { $0 == item && host.enabled && host.hasConfiguration }, sink: repository)
        self.engine = engine
        host.presentationInvalidated = { [weak self] in
            self?.hostEpoch += 1; self?.engine.hostStateChanged()
        }
    }
    init(runtime: AI08SessionRuntime, independent: Bool) {
        self.runtime = runtime; self.independent = independent; fixtureBinding = nil
        host = runtime.room; repository = runtime.repository; library = runtime.library; engine = runtime.engine
        runtime.refresh()
        host.presentationInvalidated = { [weak self, weak engine = runtime.engine] in
            self?.hostEpoch += 1; engine?.hostStateChanged()
        }
    }

}

/// Mount only in a separately authorized preview/test host. No keys, HTTP, audio or stored course state.
@MainActor public struct AI08OverlayPrototype: View {
    @StateObject private var owner: AI08DemoOwner
    public init(repository: AI08KnowledgeRepository? = nil) {
        _owner = StateObject(wrappedValue: AI08DemoOwner(repository: repository))
    }
    /// Explicitly live. Only the independent host may provide a verified config/runtime.
    public init(runtime: AI08SessionRuntime, independent: Bool) {
        _owner = StateObject(wrappedValue: AI08DemoOwner(runtime: runtime, independent: independent))
    }
    public var body: some View { AI08DemoRoom(owner: owner, engine: owner.engine) }
}

@MainActor private struct AI08DemoRoom: View {
    @ObservedObject var owner: AI08DemoOwner
    @ObservedObject var engine: AI08SessionEngine
    @Environment(\.scenePhase) private var scenePhase
    @State private var enabled = false
    @State private var online = true
    @State private var recordingPhase = false
    @State private var disableConfirmation = false
    @State private var lesson = AI08HostFixture.Exercise.explore
    @State private var showLibrary = false
    @State private var selectedForQuestion: AI08KnowledgeCard?
    @State private var sourceToPreview: AI08SourcePreviewTicket?
    @State private var sourcePreview: AI08SourcePreviewTicket?
    @State private var libraryNotice = ""
    @State private var helpVisible = false
    var body: some View {
        NavigationStack {
            AI08FloatingPortal(enabled: owner.runtime?.store.enabled ?? enabled, onOpen: open) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        if let runtime = owner.runtime {
                            Text(owner.independent ? "独立文字问答：不附带课程或学习记录。" :
                                 "真实 DeepSeek + 合成课程：只有你选中、可见且允许的片段才随问题发送。")
                            if let selected = runtime.selection() {
                                Text(verbatim: "当前：DeepSeek · \(selected.modelID)")
                            } else { Text("还没有可用的默认配置。请返回设置选择已验证配置，无需重复验证已通过的配置。") }
                            if runtime.defaultChangedDuringSession { Text("默认项已改变。本对话仍锁定原配置，结束后才能用新项。") }
                            Text("点击悬浮按钮或工具栏的“向 AI 助手提问”。仅打开面板不联网。").font(.footnote)
                        } else {
                        Text("合成课件体验，不读取现有课程或录音。")
                        Toggle("启用本地模拟助手", isOn: Binding(get: { enabled }, set: { value in
                            if !value && engine.hasUnsavedContent { disableConfirmation = true }
                            else { enable(value) }
                        })).ai08ProtectFromFloatingButton()
                        Toggle("模拟设备在线", isOn: $online).ai08ProtectFromFloatingButton()
                        }
                        if !owner.independent {
                        Picker("练习情景", selection: $lesson) {
                            ForEach(AI08HostFixture.Exercise.allCases, id: \.rawValue) { e in
                                Text(verbatim: e.rawValue).tag(e)
                            }
                        }.ai08ProtectFromFloatingButton()
                        VStack(alignment: .leading) {
                            Text("My Room · 模拟练习").font(.headline)
                            if let visible = owner.host.reference.visibleText { Text(verbatim: visible) }
                            if helpVisible { Text("合成课程帮助：先听问题，再用一个词回应。") }
                            if owner.host.awaitingUser {
                                let target = owner.host.token
                                Button("继续原题（不自动播放）") {
                                    if owner.host.resumeQuestion(target) { owner.notifyHostChange() }
                                }.frame(minHeight: 44)
                            }
                            if !owner.host.awaitingUser, owner.host.lastManualResume == owner.host.token { Text("仍在同一练习") }
                        }.ai08ProtectFromFloatingButton()
                        Button(recordingPhase ? "结束模拟录音" : "模拟录音中") {
                            recordingPhase.toggle()
                            engine.pageChanged(); owner.host.setCapture(recordingPhase ? .recording : .idle)
                        }.frame(minHeight: 44).ai08ProtectFromFloatingButton()
                        }
                        Button(owner.runtime == nil ? "我的知识库（模拟数据）" : "我的知识库（仅本次运行）") { owner.host.beginLibraryVisit(); showLibrary = true }
                            .frame(minHeight: 44).ai08ProtectFromFloatingButton()
                        if !libraryNotice.isEmpty { Text(verbatim: libraryNotice) }
                        if engine.extractionConsent && engine.hasUnsavedContent {
                            Button(engine.isEnding ? "停止提炼，不保存" : "撤回自动提炼许可") {
                                engine.setExtractionConsent(false)
                            }.frame(minHeight: 44).ai08ProtectFromFloatingButton()
                            if engine.isEnding { Text("已发送的请求可能已计费。").font(.caption) }
                        }
                        Text(engine.notice.caption).font(.footnote)
                        if case .saved = engine.notice, owner.runtime != nil {
                            Text("这些卡片仅本次运行可见。").font(.footnote)
                        }
                    }
                    .padding().frame(maxWidth: .infinity, alignment: .leading)
                    .frame(minHeight: 510, alignment: .top)
                }
            }
            .navigationTitle(owner.runtime == nil ? "独立模拟宿主" : (owner.independent ? "DeepSeek 文字问答" : "合成课程问答"))
            .onAppear {
                lesson = owner.host.exercise; recordingPhase = owner.host.capture != .idle
                owner.host.presentExistingHelp = { _ in helpVisible = true; return true }
            }
            .onChange(of: owner.hostEpoch) { _ in clearSourcePreview() }
            .onChange(of: lesson) { value in
                guard owner.host.exercise != value else { return }
                clearSourcePreview(); engine.pageChanged(); owner.host.move(to: value)
                helpVisible = false
            }
            .onChange(of: online) { value in
                owner.host.online = value
                if !value { engine.connectionLost() }
            }
            .sheet(isPresented: Binding(get: { engine.isPresented }, set: { if !$0 { engine.collapse() } })) {
                if let selected = owner.selected {
                    AI08AssistantPanel(engine: engine, selected: selected, synthetic: owner.runtime == nil,
                        storageNote: "此体验使用隔离仓储；内存知识卡仅本次运行可见，不写入正式学习库。",
                        hostHelp: owner.independent ? nil : { AnyView(Text("课程帮助：先听 Sam 的问题，再尝试一个词。")) })
                        .presentationDetents([.medium, .large])
                }
            }
            .sheet(isPresented: $showLibrary, onDismiss: libraryDidClose) {
                NavigationStack {
                    AI08KnowledgeView(repository: owner.repository, aiEnabled: (owner.runtime?.selection() != nil || (owner.runtime == nil && enabled)) &&
                            (owner.runtime?.isOnline ?? online) && !recordingPhase,
                        canOpen: { owner.library.canOpen($0) }, open: { source in
                            guard let exact = owner.library.resolve(source) else { return false }
                            sourceToPreview = exact; showLibrary = false; return true
                        }, ask: { card in
                            // The knowledge detail owns its own sheet. Open the assistant only after dismissal.
                            selectedForQuestion = card; showLibrary = false
                        })
                        .navigationTitle("隔离知识库")
                        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("返回原题") { showLibrary = false } } }
                }
            }
            .sheet(item: $sourcePreview) { ticket in
                AI08ReadOnlySourceSheet(owner: owner, ticket: ticket)
            }
            .alert("关闭会清空未保存的对话，不会再提炼。", isPresented: $disableConfirmation) {
                Button("关闭并清空", role: .destructive) { enable(false) }
                Button("保留", role: .cancel) {}
            }
            .onChange(of: scenePhase) { phase in
                guard owner.runtime == nil else { return } // live runtime is app-scoped by its launcher
                switch phase {
                case .active: owner.host.setBackground(false); engine.foreground()
                case .background, .inactive: clearSourcePreview(); engine.background(); owner.host.setBackground(true)
                @unknown default: clearSourcePreview(); engine.background(); owner.host.setBackground(true)
                }
            }
            .onDisappear { clearSourcePreview(); engine.pageChanged() }
        }
    }
    func clearSourcePreview() { sourceToPreview = nil; sourcePreview = nil }
    func libraryDidClose() {
        if let ticket = sourceToPreview {
            sourceToPreview = nil
            if owner.library.sourcePresentation(ticket) != nil { sourcePreview = ticket; libraryNotice = "" }
            else { libraryNotice = "已离开原来的页面，来源预览已关闭。" }
        }
        guard let card = selectedForQuestion else { return }
        selectedForQuestion = nil
        let opened = owner.runtime.map { $0.previewCard(card) } ?? owner.library.preview(card, in: engine)
        if opened { libraryNotice = "" }
        else { libraryNotice = "未发送。请先完成独立作答，或重新检查当前卡片与助手配置。" }
    }
    func open(_ entry: AssistantEntrySourceV1) {
        if let runtime = owner.runtime {
            let ok = owner.independent ? runtime.openIndependent() : runtime.openCourse(entry)
            libraryNotice = ok ? "" : (runtime.room.capture != .idle ? "结束本段录音后再问。" :
                (!runtime.isOnline ? "设备离线，未发送。可以继续本地学习。" : "未打开助手，请核对 AI 开关、默认配置及当前状态。"))
            return
        }
        let host = owner.host
        _ = engine.openCourse(host, from: entry, token: host.token,
                              reference: host.reference, currentToken: { host.token })
    }
    func enable(_ value: Bool) {
        enabled = value; owner.host.enabled = value; owner.host.hasConfiguration = value
        if !value { engine.configurationInvalidated() }
    }
}

@MainActor private struct AI08ReadOnlySourceSheet: View {
    @ObservedObject var owner: AI08DemoOwner
    let ticket: AI08SourcePreviewTicket
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if let shown = owner.library.sourcePresentation(ticket) {
                        Text(verbatim: "My Room · \(ticket.destination.sceneID) · v\(ticket.destination.courseVersion)")
                        Text(verbatim: shown.0).font(.headline)
                        Text(verbatim: shown.1)
                    } else { Text("来源预览已过期。") }
                    Text("原题位置未改变，不会自动朗读。")
                }.padding()
            }
            .navigationTitle("课程来源 · 只读预览")
            .toolbar { ToolbarItem(placement: .cancellationAction) {
                Button("返回刚才的题目") { dismiss() }.frame(minHeight: 44)
            } }
        }
    }
}
#endif
