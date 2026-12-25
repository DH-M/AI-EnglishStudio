#if canImport(SwiftUI) && canImport(Security)
import SwiftUI

/// Standalone SwiftUI entry point. No configuration panel is mounted in the shipping P4.2 app.
@MainActor public struct AI08ConfigurationView: View {
    private let store: AI08ConfigStore
    private let provider: AI08DeepSeekProvider
    @Environment(\.scenePhase) private var phase
    @State private var selected: UUID?
    @State private var alias = ""
    @State private var model = "deepseek-flash"
    @State private var secret = ""
    @State private var notice = ""
    @State private var models: [String] = []
    @State private var checked: AI08ProviderBinding?
    @State private var fallback: AI08ProviderBinding?
    @State private var reply = ""
    @State private var operation: Task<Void, Never>?
    @State private var generation = UUID()
    @State private var update = 0
    @State private var confirmation: Intent?
    private enum Intent: Identifiable {
        case enable(Bool), save, activate(UUID, Bool), delete(UUID), query(AI08ProviderBinding), list(AI08ProviderBinding)
        var id: String { String(describing: self.kind) }
        var kind: Int {
            switch self { case .enable: return 0; case .save: return 1; case .activate: return 2
            case .delete: return 3; case .query: return 4; case .list: return 5 }
        }
        var note: String {
            switch self {
            case .enable(true): return "只有主动发送才联网。学习会话正常结束或连续 30 分钟无互动时可能额外调用同一模型提炼一次；这个测试面板不会提炼。"
            case .enable(false), .activate, .delete, .save: return "更改配置可能中止对应会话并丢弃未保存的对话。本地学习和已保存的知识卡不受影响。"
            case .list(let b): return "目标：DeepSeek 官方 API。仅发送凭据获取模型目录，不发送课程或聊天。当前模型：\(b.modelID)。列出模型不代表问答成功。"
            case .query(let b): return "目标：DeepSeek · \(b.modelID)。仅发送下方固定短问题，不发送课程或个人资料；可能按 token 计费。服务商接收并处理发送的文字。"
            }
        }
    }
    public init(store: AI08ConfigStore, provider: AI08DeepSeekProvider) { self.store = store; self.provider = provider }
    private var current: AI08Config? { store.configs.first { $0.id == selected } }
    private func show(_ e: Error) { notice = (e as? AI08ProviderError ?? .localStorage).localizedDescription }
    private func stop(_ message: String) {
        let wasBusy = operation != nil
        generation = UUID(); operation?.cancel(); operation = nil
        if wasBusy { notice = message }
    }
    private func select(_ c: AI08Config?) {
        stop("已停止旧配置的测试。"); secret = ""; reply = ""; models = []; checked = nil; fallback = nil; notice = ""
        selected = c?.id; alias = c?.alias ?? ""; model = c?.modelID ?? "deepseek-flash"
    }
    private func perform(_ intent: Intent) {
        do {
            switch intent {
            case .enable(let flag):
                stop("已停止。"); try store.setEnabled(flag); reply = ""; notice = flag ? "已启用，尚未发送请求。" : "已关闭。"
            case .activate(let id, let flag):
                stop("已停止。"); try store.setActive(id, flag); reply = ""; notice = flag ? "已启用配置。" : "配置已停用。"
            case .delete(let id):
                stop("已停止。"); try store.delete(id); select(nil)
                notice = store.cleanupPending ? "配置已删除并停止使用。仍有旧凭据待清理，请解锁后完成清理。" : "已删除配置及设备凭据。"
            case .save:
                stop("已停止。")
                let value = secret; secret = ""
                let id = try store.save(id: selected, alias: alias, modelID: model, newKey: value.isEmpty ? nil : value)
                select(store.configs.first { $0.id == id })
                notice = store.cleanupPending ? "新配置已保存，等待验证。仍有旧凭据待清理，请解锁后完成清理。" : "已保存，等待验证。"
            case .list(let b): start(b, catalog: true)
            case .query(let b): guard checked == b else { throw AI08ProviderError.configuration }; start(b, catalog: false)
            }
        } catch { show(error) }
        update &+= 1
    }
    private func start(_ b: AI08ProviderBinding, catalog: Bool) {
        guard operation == nil, current?.binding == b, store.current(b) else { notice = "请重新选择已启用的配置。"; return }
        if catalog { checked = nil; fallback = nil }; reply = ""; notice = catalog ? "正在获取模型目录…" : "等待首段回复…"
        let id = UUID(); generation = id
        operation = Task { @MainActor in
            defer { if generation == id { operation = nil; update &+= 1 } }
            do {
                if catalog {
                    let ids = try await provider.listModels(binding: b)
                    guard generation == id, store.current(b) else { return }
                    models = ids; if ids.contains(b.modelID) { checked = b } else { fallback = b }
                    notice = "目录返回 \(ids.count) 个模型。仍需完成最小问答验证。"
                } else {
                    try await provider.testMinimalQuestion(binding: b) { delta in
                        guard generation == id, store.current(b) else { return }
                        reply += delta; notice = "正在接收回复…"
                    }
                    guard generation == id, store.current(b) else { return }
                    notice = "已收到完整回复，配置验证成功。"
                }
            } catch {
                if generation == id {
                    if catalog, store.current(b), let cause = error as? AI08ProviderError,
                       ![AI08ProviderError.authentication, .busy, .stale, .cancelled].contains(cause) { fallback = b }
                    show(error)
                }
            }
        }
    }
    private func status(_ c: AI08Config) -> String {
        if !c.enabled { return "已停用" }
        switch c.verification { case .verified: return "验证成功"; case .invalid: return "失效"; case .unverified: return "已保存，未验证" }
    }
    public var body: some View {
        let _ = update
        Form {
            Section("AI 助手") {
                Toggle("允许 AI 问答", isOn: Binding(get: { store.enabled }, set: { confirmation = .enable($0) }))
                Text("默认关闭。离线课程不依赖此设置。网络请求仅由明确的用户操作触发。")
            }
            Section("服务配置") {
                if store.configs.isEmpty { Text("还没有服务配置。请在下面添加 DeepSeek 别名、密钥及模型。") }
                ForEach(store.configs) { c in
                    Button {
                        select(c)
                    } label: {
                        VStack(alignment: .leading) {
                            Text(c.alias + (store.defaultID == c.id ? " · 默认" : ""))
                            Text("DeepSeek · \(c.modelID) · \(status(c))").font(.footnote)
                            if let d = c.lastVerified { Text("上次成功：\(d.formatted())").font(.caption) }
                        }
                    }
                }
                Button("添加新配置") { select(nil) }
            }
            Section(current == nil ? "新增 DeepSeek 配置" : "编辑 DeepSeek 配置") {
                Text("服务商：DeepSeek 官方 API")
                TextField("密钥别名（不要填密钥）", text: $alias)
                SecureField(current == nil ? "在此设备输入 API Key" : "替换密钥（不改请留空）", text: $secret)
                    .autocorrectionDisabled().privacySensitive()
                TextField("模型 ID", text: $model).autocorrectionDisabled()
                if !models.isEmpty {
                    Menu("从已获取的目录选择") {
                        ForEach(models, id: \.self) { id in Button(id) { model = id } }
                    }
                }
                Button("保存到此设备") { confirmation = .save }
                if let c = current {
                    Button(c.enabled ? "停用此配置" : "启用此配置") { confirmation = .activate(c.id, !c.enabled) }
                    Button("设为默认") {
                        do { try store.setDefault(c.id); notice = "已设为默认。现有会话不会改用其他模型。"; update &+= 1 }
                        catch { show(error) }
                    }.disabled(!c.enabled || c.verification != .verified)
                    Button("删除配置及密钥", role: .destructive) { confirmation = .delete(c.id) }
                }
                if store.cleanupPending {
                    Button("完成未清理的旧凭据") { do { try store.finishCleanup(); notice = "旧凭据已清理。"; update &+= 1 } catch { show(error) } }
                }
            }
            if let c = current {
                Section("最小连接验证（与课程分开）") {
                    Text("已保存的目标：DeepSeek · \(c.modelID)。问答可能计费，服务商依其政策处理请求。测试不写入聊天记录或知识卡。")
                    Link("查看 DeepSeek 模型与计费", destination: URL(string: "https://api-docs.deepseek.com/quick_start/pricing/")!)
                    Link("查看服务商隐私说明", destination: URL(string: "https://cdn.deepseek.com/policies/en-US/deepseek-privacy-policy.html")!)
                    Text(AI08DeepSeekProvider.testQuestion)
                    Button("检查配置：获取模型目录") { confirmation = .list(c.binding) }
                        .disabled(!store.enabled || !c.enabled || operation != nil)
                    if fallback == c.binding, checked != c.binding {
                        Button("已核实此模型 ID，改用手动验证") { checked = c.binding; notice = "已选手动模型 ID，尚未验证成功。" }
                    }
                    Button("发送一条最小测试问题") { confirmation = .query(c.binding) }
                        .disabled(!store.enabled || !c.enabled || checked != c.binding || operation != nil)
                    if operation != nil { Button("停止本次请求") { stop("已停止；已收到的片段不算验证通过。") } }
                    if !reply.isEmpty { Text(verbatim: reply).privacySensitive() }
                }
            }
            if !notice.isEmpty { Text(notice).accessibilityIdentifier("ai08.config.status") }
        }
        .navigationTitle("AI 助手")
        .alert(item: $confirmation) { intent in
            Alert(title: Text("确认此操作？"), message: Text(intent.note),
                  primaryButton: .default(Text("确认")) { perform(intent) }, secondaryButton: .cancel(Text("取消")))
        }
        .onDisappear { stop("已停止。"); secret = ""; reply = "" }
        .onChange(of: phase) { next in
            if next != .active { secret = ""; reply = ""; confirmation = nil; stop("应用已离开前台，测试已停止。") }
        }
    }
}
#endif
