#if canImport(SwiftUI) && canImport(Security) && os(iOS)
import SwiftUI
import Network

/// Cold launch is local. The three live destinations share the same metadata/vault/provider and
/// one in-memory conversation. The separate simulated destination cannot silently replace a failed service.
@MainActor public struct AI08PrototypeLauncher: View {
    private enum Destination: String, Identifiable {
        case configuration, independent, course, syntheticLesson
        var id: String { rawValue }
    }
    @State private var selection: Destination?
    @State private var runtime: AI08SessionRuntime?
    @State private var monitor: NWPathMonitor?
    @State private var errorText = ""
    @State private var syntheticKnowledge: AI08KnowledgeRepository?
    @Environment(\.scenePhase) private var phase
    public init() {}
    public var body: some View {
        NavigationStack {
            List {
                Section("本机 DeepSeek") {
                    Button { enter(.configuration) } label: { Label("AI 配置", systemImage: "gearshape") }
                        .accessibilityIdentifier("ai11.settings")
                    Button { enter(.independent) } label: { Label("无引用文字问答", systemImage: "text.bubble") }
                        .accessibilityIdentifier("ai11.independent")
                    Button { enter(.course) } label: { Label("已展示内容提问 · 合成课程", systemImage: "text.quote") }
                        .accessibilityIdentifier("ai11.course")
                    Text("复用本机已验证的默认配置。打开不会发请求，发送或提炼可能产生 API 费用。尚未接入正式课程。")
                        .font(.footnote)
                }
                Section("离线对照") {
                    Button {
                        if syntheticKnowledge == nil { syntheticKnowledge = AI08KnowledgeRepository(backing:AI08MemoryKnowledgeBacking()) }
                        selection = .syntheticLesson
                    } label: { Label("纯模拟课程与问答", systemImage: "rectangle.dashed") }
                    Text("只返回本地合成内容，不与真实服务共享聊天、配置或知识卡。")
                        .font(.footnote)
                }
                if !errorText.isEmpty { Text(verbatim:errorText) }
            }.navigationTitle("AI 助手 · 独立体验")
        }
        .sheet(item: $selection, onDismiss: { runtime?.refresh() }) { destination in
            Group {
                if destination == .syntheticLesson { AI08OverlayPrototype(repository: syntheticKnowledge) }
                else if let runtime {
                    switch destination {
                    case .configuration:
                        NavigationStack { AI08ConfigurationView(store: runtime.store, provider:runtime.provider) }
                    case .independent, .course:
                        AI08OverlayPrototype(runtime:runtime, independent:destination == .independent)
                    case .syntheticLesson: EmptyView()
                    }
                }
            }
            .safeAreaInset(edge:.bottom) {
                Button("返回独立体验入口") { runtime?.engine.collapse(); selection = nil }
                    .frame(maxWidth:.infinity,minHeight:44).background(.bar)
            }
            .presentationDetents([.large])
        }
        .onChange(of: phase) { next in
            guard let runtime else { return }
            if next == .active { runtime.room.setBackground(false); runtime.engine.foreground() }
            else { runtime.engine.background(); runtime.room.setBackground(true) }
        }
    }
    private func enter(_ destination: Destination) {
        do {
            if runtime == nil {
                let folder = try FileManager.default.url(for:.applicationSupportDirectory, in:.userDomainMask,
                                                          appropriateFor:nil, create:true)
                let store = try AI08ConfigStore(persistence:AI08ConfigFile(supportDirectory:folder),vault:AI08DeviceVault())
                let adapter = AI08DeepSeekProvider(store:store)
                let live = AI08SessionRuntime(store:store, provider:adapter,
                    repository:AI08KnowledgeRepository(backing:AI08MemoryKnowledgeBacking()))
                runtime = live
                // System reachability only: never ping a service, list models or try another key automatically.
                let path = NWPathMonitor()
                path.pathUpdateHandler = { [weak live] pathState in
                    let available = pathState.status != .unsatisfied
                    Task { @MainActor in live?.updateReachability(available) }
                }
                path.start(queue:DispatchQueue(label:"studio.ai11.reachability")); monitor = path
            }
            errorText = ""; runtime?.refresh(); selection = destination
        } catch { errorText = "无法读取本机配置。未清除已有配置、密钥或课程，请解锁设备再试。" }
    }
}
#endif
