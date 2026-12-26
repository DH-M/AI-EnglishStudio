#if canImport(SwiftUI) && canImport(Security)
import SwiftUI

/// An injected settings screen: entering, selecting and editing are local-only actions.
@MainActor public struct AI08ConfigurationView: View {
    @ObservedObject private var store: AI08ConfigStore
    private let provider: AI08DeepSeekProvider
    @Environment(\.scenePhase) private var phase
    @State private var screen: AI08ConfigPresentation
    @State private var notice = ""
    @State private var models: [String] = []
    @State private var checked: AI08ProviderBinding?
    @State private var fallback: AI08ProviderBinding?
    @State private var reply = ""
    @State private var task: Task<Void, Never>?
    @State private var confirmation: Intent?
    private enum Intent: Identifiable {
        case enable(Bool), activate(AI08ProviderBinding, Bool), delete(AI08ProviderBinding)
        case setDefault(AI08ProviderBinding), query(AI08ProviderBinding), list(AI08ProviderBinding)
        var id: String {
            switch self {
            case .enable(let on): return "enable.\(on)"
            case .activate(let b, let on): return "activate.\(b.configID).\(b.revision).\(on)"
            case .delete(let b): return "delete.\(b.configID).\(b.revision)"
            case .setDefault(let b): return "default.\(b.configID).\(b.revision)"
            case .query(let b): return "query.\(b.configID).\(b.revision)"
            case .list(let b): return "list.\(b.configID).\(b.revision)"
            }
        }
        var note: String {
            switch self {
            case .enable(true): return "只在你主动发送时联网。学习会话正常结束或连续 30 分钟无互动时，可能额外调用同一模型提炼一次。设置页的验证不会提炼。"
            case .enable(false): return "关闭 AI 会停止正在处理的请求并清空未保存的对话，不再调用提炼。已保存的知识卡和离线课程不受影响。"
            case .activate(_, true): return "将允许此配置再次用于后续操作，不会自动发送、设为默认或恢复旧对话。"
            case .activate(_, false), .delete: return "这会停止使用此配置的会话。未保存的对话会清空且不会提炼；其他配置、课程和已保存卡片不受影响。"
            case .setDefault: return "默认项用于新会话。已有会话仍锁定原模型和凭据；要换到新配置，请先明确结束或放弃旧会话。这一步不会发送消息或启动提炼。"
            case .list(let b): return "目标：DeepSeek 官方 API。仅发送凭据获取模型目录，不发送课程或聊天。当前模型：\(b.modelID)。列出模型不代表问答成功。"
            case .query(let b): return "目标：DeepSeek · \(b.modelID)。仅发送下方固定短问题，不发送课程或个人资料，可能按 token 计费。服务商接收并处理发送的文字。"
            }
        }
    }
    public init(store: AI08ConfigStore, provider: AI08DeepSeekProvider) {
        _store = ObservedObject(wrappedValue: store); self.provider = provider
        _screen = State(initialValue: AI08ConfigPresentation(defaultID: store.defaultID))
    }
    private var current: AI08Config? { store.configs.first { $0.id == screen.selectedID } }
    private func show(_ e: Error) { notice = (e as? AI08ProviderError ?? .localStorage).localizedDescription }
    private func stop(_ message: String) {
        let running = screen.active != nil
        screen.stop(); task?.cancel(); task = nil
        if running { notice = message }
    }
    private func select(_ id: UUID?) {
        stop("已停止旧配置的测试。"); screen.select(id); checked = nil; fallback = nil
        reply = ""; models = []; notice = ""
    }
    private func beginEditor(_ route: AI08ConfigPresentation.Editor) {
        // Never leave test data visible behind a credential editor.
        stop("已停止当前验证。"); reply = ""
        switch route { case .add: screen.editor = .add; case .edit(let b): screen.edit(b) }
    }
    private func matches(_ b: AI08ProviderBinding) -> Bool { current?.binding == b }
    private func perform(_ intent: Intent) {
        do {
            switch intent {
            case .enable(let flag):
                stop("已停止。"); try store.setEnabled(flag); reply = ""
                notice = flag ? "AI 已开启，尚未发送请求。" : "AI 已关闭。"
            case .activate(let b, let flag):
                guard matches(b) else { throw AI08ProviderError.stale }
                stop("已停止。"); try store.setActive(b.configID, flag); reply = ""; checked = nil; fallback = nil
                notice = flag ? "配置已启用，尚未发送请求。" : "配置已停用。"
            case .delete(let b):
                guard matches(b) else { throw AI08ProviderError.stale }
                let id = b.configID
                stop("已停止。"); try store.delete(id); select(nil)
                notice = store.cleanupPending ? "配置已删除并停止使用。仍有旧凭据待清理，请解锁后完成清理。" : "已删除配置及设备凭据。"
            case .setDefault(let b):
                guard matches(b) else { throw AI08ProviderError.stale }
                try store.setDefault(b.configID); notice = "默认配置已更新。已有会话不会自动切换。"
            case .list(let b): start(b, kind: .catalog)
            case .query(let b): guard checked == b else { throw AI08ProviderError.configuration }; start(b, kind: .question)
            }
        } catch { show(error) }
    }
    private func request(_ intent: Intent) {
        if screen.active != nil { notice = "当前验证尚未结束。可先停止，再手动操作。"; return }
        confirmation = intent
    }
    private func start(_ b: AI08ProviderBinding, kind: AI08ConfigPresentation.Operation) {
        guard matches(b), store.current(b), let ticket = screen.begin(kind, for: b) else {
            notice = "配置不可用或已有操作进行中。"; return
        }
        let catalog = kind == .catalog
        // Starting a recheck alone does not change the eligibility of a sibling control.
        // Keep the last explicitly confirmed model choice until the new result actually changes it.
        reply = ""; notice = ""
        task = Task { @MainActor in
            defer { if screen.active == ticket { screen.finish(ticket); task = nil } }
            do {
                if catalog {
                    let ids = try await provider.listModels(binding: b)
                    guard screen.active == ticket, store.current(b) else { return }
                    models = ids
                    if ids.contains(b.modelID) { checked = b; fallback = nil } else { checked = nil; fallback = b }
                    notice = "目录返回 \(ids.count) 个模型；此步骤不会新增问答验证记录。"
                } else {
                    try await provider.testMinimalQuestion(binding: b) { delta in
                        guard screen.active == ticket, store.current(b) else { return }; reply += delta
                    }
                    guard screen.active == ticket, store.current(b) else { return }
                    notice = "已收到完整回复，配置验证成功。"
                }
            } catch {
                if screen.active == ticket {
                    if (error as? AI08ProviderError) == .authentication { checked = nil; fallback = nil }
                    if catalog, store.current(b), let cause = error as? AI08ProviderError,
                       ![AI08ProviderError.authentication, .busy, .stale, .cancelled].contains(cause) { fallback = b }
                    show(error)
                }
            }
        }
    }
    public var body: some View {
        Form {
            Section("AI 助手") {
                Toggle("允许 AI 问答", isOn: Binding(get: { store.enabled }, set: { confirmation = .enable($0) }))
                Text(store.enabled ? "已开启；只在你明确操作后发送。" : "当前关闭。可以在本机管理配置，离线课程不受影响。")
            }
            Section("服务配置") {
                if store.configs.isEmpty { Text("还没有服务配置。点“添加新配置”开始，密钥只在此设备输入。") }
                ForEach(store.configs) { c in
                    AI08ConfigRow(config: c, selected: screen.selectedID == c.id, isDefault: store.defaultID == c.id) {
                        if screen.selectedID != c.id { select(c.id) }
                    }
                }
                Button("添加新配置") { beginEditor(.add) }
                    .accessibilityIdentifier("ai11.config.add")
                if !store.configs.isEmpty, store.defaultID == nil {
                    Text("尚未设置默认服务。请选择一项已验证的配置后设为默认，不会自动换用其他密钥。").font(.footnote)
                }
            }
            if let c = current {
                Section("当前查看：\(c.alias)") {
                    Text("DeepSeek · \(c.modelID) · \(AI08ConfigPresentation.status(c))")
                    Button("编辑此配置") { beginEditor(.edit(c.binding)) }
                        .accessibilityIdentifier("ai11.config.edit")
                    if store.defaultID == c.id { Label("新会话默认使用此配置", systemImage: "checkmark.circle") }
                    else {
                        Button("设为默认") { confirmation = .setDefault(c.binding) }
                            .disabled(!c.enabled || c.verification != .verified)
                        if c.verification != .verified || !c.enabled { Text("须启用并验证成功后才能设为默认。").font(.footnote) }
                    }
                    Button(c.enabled ? "停用此配置" : "启用此配置") { confirmation = .activate(c.binding, !c.enabled) }
                    Button("删除配置及密钥", role: .destructive) { confirmation = .delete(c.binding) }
                }
                Section("最小连接验证（与课程分开）") {
                    Text("目标：DeepSeek · \(c.modelID)。问答可能计费，服务商依其政策处理请求。测试不写入聊天记录或知识卡。")
                    Link("查看 DeepSeek 模型与计费", destination: URL(string: "https://api-docs.deepseek.com/quick_start/pricing/")!)
                    Link("查看服务商隐私说明", destination: URL(string: "https://cdn.deepseek.com/policies/en-US/deepseek-privacy-policy.html")!)
                    Text(AI08DeepSeekProvider.testQuestion)
                    Button { request(.list(c.binding)) } label: {
                        operationLabel("检查配置：获取模型目录", busy: screen.busy(.catalog, for: c.binding))
                    }
                    .disabled(!store.enabled || !c.enabled)
                    if fallback == c.binding, checked != c.binding {
                        Button("已核实此模型 ID，改用手动验证") { checked = c.binding; notice = "已选手动模型 ID，此操作不是问答验证。" }
                    }
                    Button { request(.query(c.binding)) } label: {
                        operationLabel("发送一条最小测试问题", busy: screen.busy(.question, for: c.binding))
                    }
                    .disabled(!store.enabled || !c.enabled || checked != c.binding)
                    if screen.active?.binding == c.binding {
                        Button("停止本次请求") { stop("已停止；片段不构成验证成功。") }
                    }
                    if !reply.isEmpty { Text(verbatim: reply).privacySensitive() }
                }
            }
            if store.cleanupPending {
                Section("本机凭据") {
                    Button("完成未清理的旧凭据") { do { try store.finishCleanup(); notice = "旧凭据已清理。" } catch { show(error) } }
                }
            }
            if !notice.isEmpty { Text(notice).accessibilityIdentifier("ai08.config.status") }
        }
        .navigationTitle("AI 助手")
        .sheet(item: $screen.editor) { route in
            AI08ConfigEditor(store: store, route: route, models: route == .add ? [] : models) { id, message in
                select(id); notice = message
            }
        }
        .alert(item: $confirmation) { intent in
            Alert(title: Text("确认此操作？"), message: Text(intent.note),
                  primaryButton: .default(Text("确认")) { perform(intent) }, secondaryButton: .cancel(Text("取消")))
        }
        .onDisappear { stop("已停止。"); reply = ""; confirmation = nil }
        .onChange(of: phase) { next in
            if next != .active { reply = ""; confirmation = nil; stop("应用已离开前台，验证已停止。") }
        }
    }
    @ViewBuilder private func operationLabel(_ title: String, busy: Bool) -> some View {
        HStack { Text(title); if busy { ProgressView().accessibilityLabel("正在处理") } }
    }
}

@MainActor private struct AI08ConfigRow: View {
    let config: AI08Config, selected: Bool, isDefault: Bool
    let select: () -> Void
    @Environment(\.locale) private var locale
    @Environment(\.calendar) private var calendar
    @Environment(\.timeZone) private var timeZone
    var body: some View {
        Button(action: select) {
            VStack(alignment: .leading, spacing: 4) {
                Text(config.alias).font(.headline)
                Text("DeepSeek · \(config.modelID) · \(AI08ConfigPresentation.status(config))").font(.footnote)
                if isDefault || selected {
                    Text([isDefault ? "默认配置" : nil, selected ? "当前查看" : nil].compactMap { $0 }.joined(separator: " · "))
                        .font(.caption)
                }
                if let d = config.lastVerified {
                    Text("上次验证成功：\(AI08ConfigPresentation.verificationTime(d, locale: locale, calendar: calendar, timeZone: timeZone))")
                        .font(.caption)
                }
            }.frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("ai11.config.row.\(config.id.uuidString)")
    }
}

/// Edit drafts exist only while this sheet is open. Never initialize a draft from a stored key.
@MainActor private struct AI08ConfigEditor: View {
    @ObservedObject private var store: AI08ConfigStore
    let route: AI08ConfigPresentation.Editor
    let models: [String]
    let didSave: (UUID, String) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var alias: String
    @State private var model: String
    @State private var secret = ""
    @State private var confirming = false
    @State private var notice = ""
    init(store: AI08ConfigStore, route: AI08ConfigPresentation.Editor, models: [String], didSave: @escaping (UUID,String) -> Void) {
        _store = ObservedObject(wrappedValue: store); self.route = route; self.models = models; self.didSave = didSave
        let origin: AI08Config?
        if case .edit(let b) = route { origin = store.configs.first { $0.binding == b } } else { origin = nil }
        _alias = State(initialValue: origin?.alias ?? ""); _model = State(initialValue: origin?.modelID ?? "deepseek-flash")
    }
    private var isNew: Bool { route == .add }
    private var safeToSave: Bool {
        AI08ConfigStore.aliasOK(alias.trimmingCharacters(in: .whitespacesAndNewlines)) &&
            AI08ConfigStore.modelOK(model) && (!isNew || !secret.isEmpty)
    }
    private func save() {
        let value = secret; secret = ""
        do {
            let id: UUID?
            switch route {
            case .add: id = nil
            case .edit(let b):
                guard store.configs.contains(where: { $0.binding == b }) else { throw AI08ProviderError.stale }
                id = b.configID
            }
            let actual = try store.save(id: id, alias: alias, modelID: model, newKey: value.isEmpty ? nil : value)
            let verified = store.configs.first { $0.id == actual }?.verification == .verified
            let msg = store.cleanupPending ? "配置已保存。仍有旧凭据待清理，请解锁后完成清理。" :
                (verified ? "本地信息已保存。原有验证记录保留；没有重新联网验证。" : "已保存，等待验证；尚未发送请求。")
            didSave(actual, msg) // Parent closes exactly this sheet by clearing the editor route.
        } catch { notice = (error as? AI08ProviderError ?? .localStorage).localizedDescription }
    }
    var body: some View {
        NavigationStack {
            Form {
                Section(isNew ? "新增 DeepSeek 配置" : "编辑 DeepSeek 配置") {
                    Text("服务商：DeepSeek 官方 API")
                    TextField("密钥别名（不要填密钥）", text: $alias)
                    SecureField(isNew ? "在此设备输入 API Key" : "替换密钥（不改请留空）", text: $secret)
                        .autocorrectionDisabled().privacySensitive()
                    TextField("模型 ID", text: $model).autocorrectionDisabled()
                    if !models.isEmpty {
                        Menu("从已获取的目录选择") { ForEach(models, id: \.self) { id in Button(id) { model = id } } }
                    }
                    Button("保存到此设备") { confirming = true }.disabled(!safeToSave)
                    Text("只保存本机配置。保存成功不等于模型验证成功。").font(.footnote)
                }
                if !notice.isEmpty { Text(notice) }
            }
            .navigationTitle(isNew ? "添加新配置" : "编辑配置")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { secret = ""; dismiss() } } }
            .alert("确认保存到此设备？", isPresented: $confirming) {
                Button("取消", role: .cancel) {}
                Button("保存") { save() }
            } message: {
                Text(isNew ? "不会自动发送或设为默认。" : "只改别名将保留已有验证；替换密钥或模型会使原验证失效，停止对应会话并清空未保存的对话，不调用提炼。")
            }
            .onDisappear { secret = ""; confirming = false }
            .onChange(of: phase) { if $0 != .active { secret = ""; confirming = false } }
        }
    }
}
#endif
