#if canImport(SwiftUI) && os(iOS)
import SwiftUI

private struct AI08Obstacles: PreferenceKey {
    static var defaultValue: [Anchor<CGRect>] { [] }
    static func reduce(value: inout [Anchor<CGRect>], nextValue: () -> [Anchor<CGRect>]) {
        value += nextValue()
    }
}
private struct AI08ToolbarNeeded: PreferenceKey {
    static var defaultValue: Bool { true }
    static func reduce(value: inout Bool, nextValue: () -> Bool) { value = nextValue() }
}
public extension View {
    /// Mark all buttons, room hotspots, transport, record, submit and navigation surfaces.
    func ai08ProtectFromFloatingButton() -> some View {
        anchorPreference(key: AI08Obstacles.self, value: .bounds) { [$0] }
    }
}

@MainActor public struct AI08FloatingPortal<Content: View>: View {
    private let content: Content
    private let enabled: Bool
    private let open: (AssistantEntrySourceV1) -> Void
    @State private var preferred: CGPoint?
    @State private var toolbar = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(enabled: Bool = true, onOpen: @escaping (AssistantEntrySourceV1) -> Void, @ViewBuilder content: () -> Content) {
        self.enabled = enabled; self.open = onOpen; self.content = content()
    }
    public var body: some View {
        content.overlayPreferenceValue(AI08Obstacles.self) { anchors in
            GeometryReader { proxy in
                let insets = proxy.safeAreaInsets
                let bounds = CGRect(x: insets.leading, y: insets.top,
                    width: max(0, proxy.size.width - insets.leading - insets.trailing),
                    height: max(0, proxy.size.height - insets.top - insets.bottom))
                let obstacles = anchors.map { proxy[$0] }
                // Unmeasured host = toolbar, never guess whether a point covers an action.
                let origin = anchors.isEmpty ? nil : AI08OverlayGeometry.origin(in: bounds, avoiding: obstacles, near: preferred)
                ZStack(alignment: .topLeading) {
                    Color.clear.allowsHitTesting(false)
                    if enabled, let origin, !toolbar {
                        Button { open(.floating) } label: {
                            Image(systemName: "text.bubble").font(.title2)
                                .frame(width: 52, height: 52).background(.green, in: Circle()).foregroundStyle(.white)
                        }
                        .buttonStyle(.plain).accessibilityIdentifier("courseAI.open").accessibilityLabel("向 AI 助手提问")
                        .accessibilityHint("双击展开。可用辅助操作移动位置。")
                        .accessibilityAction(named: Text("靠左")) { preferred = CGPoint(x: bounds.minX, y: origin.y) }
                        .accessibilityAction(named: Text("靠右")) { preferred = CGPoint(x: bounds.maxX, y: origin.y) }
                        .highPriorityGesture(DragGesture(minimumDistance: 10, coordinateSpace: .named("ai08.portal"))
                            .onChanged { value in
                                preferred = CGPoint(x: value.location.x - 26, y: value.location.y - 26)
                            }
                            .onEnded { value in
                                let point = CGPoint(x: value.location.x - 26, y: value.location.y - 26)
                                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) { preferred = point }
                            })
                        .position(x: origin.x + 26, y: origin.y + 26)
                    }
                }
                .preference(key: AI08ToolbarNeeded.self, value: origin == nil)
            }
        }
        .coordinateSpace(name: "ai08.portal")
        .onPreferenceChange(AI08ToolbarNeeded.self) { toolbar = $0 }
        .toolbar {
            if enabled && toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { open(.toolbar) } label: {
                        Label("向 AI 助手提问", systemImage: "text.bubble")
                            .frame(minWidth: 44, minHeight: 44)
                    }
                    .accessibilityIdentifier("courseAI.open")
                }
            }
        }
    }
}

/// Limited emphasis only. Neither links, HTML nor image/attachment syntax is interpreted.
private func ai08InlineText(_ source: String) -> Text {
    var result = Text(verbatim: "")
    let emphasis = source.components(separatedBy: "**")
    for (index, piece) in emphasis.enumerated() {
        let bold = !index.isMultiple(of: 2) && index < emphasis.count - 1
        for (j, fragment) in piece.components(separatedBy: "\u{0060}").enumerated() {
            var text = Text(verbatim: fragment)
            if bold { text = text.bold() }
            if !j.isMultiple(of: 2) { text = text.monospaced() }
            result = result + text
        }
    }
    return result
}

extension AI08SessionEngine {
    public var terminalCaption:String {
        switch notice {
        case .noNewCards,.notSaved: return endDetail.isEmpty ? notice.caption : endDetail
        default: return notice.caption
        }
    }
}

extension AI08SessionNotice {
    public var caption: String {
        switch self {
        case .ready: return "可以提问"
        case .receiving: return "正在接收，可随时停止"
        case .interrupted: return "回复中断，未保存，不会自动重试"
        case .stopped: return "已停止，不完整的回复未加入对话"
        case .offline: return "离线，仍可继续课程"
        case .disabled: return "AI 已关闭，请先在设置中启用"
        case .unconfigured: return "请先添加并选择已验证配置"
        case .recordingBusy: return "结束本段录音后再问"
        case .stalePage: return "练习位置已改变，请重新打开"
        case .needsHostHelp: return "请使用当前练习的原有提示，或完成后再问"
        case .invalidInput: return "请检查问题或引用的长度和内容"
        case .configChanged: return "配置已变更，旧对话已停止"
        case .confirmConsent: return "请先确认本次发送范围。提炼许可可单独选择。"
        case .mustEndBeforeSwitch: return "切换服务前请先结束当前对话"
        case .limit: return "已达本地限制，可缩短内容或结束本次对话"
        case .extracting: return "正在提炼已完成的问答"
        case .saved(let n): return "已保存 \(n) 条知识卡"
        case .noNewCards: return "没有新增知识点"
        case .notSaved: return "本次未保存，不会自动补发"
        case .providerFailure(let error): return error.errorDescription ?? "本次请求未完成"
        }
    }
}

@MainActor public struct AI08AssistantPanel: View {
    @ObservedObject private var engine: AI08SessionEngine
    private let selected: AI08ProviderBinding
    private let hostHelpTitle: String
    private let storageNote: String?
    /// Content supplied by the current course host, not by an AI answer.
    private let helpContent: (() -> AnyView)?
    @State private var shownHelp: UUID?
    @State private var draft = ""
    @FocusState private var focused: Bool
    public init(engine: AI08SessionEngine, selected: AI08ProviderBinding,
                storageNote: String? = nil, hostHelpTitle: String = "帮我说", hostHelp: (() -> AnyView)? = nil) {
        self.engine = engine; self.selected = selected; self.hostHelpTitle = hostHelpTitle; self.storageNote = storageNote; helpContent = hostHelp
    }
    public var body: some View {
        NavigationStack {
            ScrollViewReader { reader in
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        Text(verbatim: "\((engine.binding ?? selected).providerID) · \((engine.binding ?? selected).modelID)").font(.headline)
                        Text("真实 DeepSeek API：点击发送后会把下方问题和允许的必要上下文送给服务商，可能收费。").font(.caption)
                        if let safe = engine.previewReference {
                            Text("将引用：\(engine.reference?.panelTitle ?? "当前内容")").bold()
                            Text(verbatim: safe)
                            Button("移除本次引用") { engine.removeReference() }.frame(minHeight: 44)
                        } else {
                            Text("本次不附带课程原文").font(.subheadline)
                        }
                        Text("移除后，这个引用及此前相关问答不会再随追问或提炼发送。已发送的请求无法撤回；旧问答仍可在本机会话中查看。")
                            .font(.caption).foregroundStyle(.secondary)
                        ForEach(engine.visibleExchanges) { item in
                            Text(verbatim: item.question).bold()
                            ai08InlineText(item.answer).accessibilityLabel(Text(verbatim: item.answer))
                        }
                        if let pending = engine.pendingQuestion { Text(verbatim: pending).bold() }
                        if !engine.partial.isEmpty { ai08InlineText(engine.partial) }
                        Text(engine.notice.caption).font(.footnote)
                        if let retry = engine.retryPreview(for:selected) {
                            Text(verbatim: "上次问题：" + retry).font(.footnote)
                            Button("按当前引用重试上次问题") { engine.retryLast(using:selected) }.frame(minHeight:44)
                                .accessibilityIdentifier("ai11.retry")
                        }
                        if engine.isReceiving {
                            Button("停止生成") { engine.stop() }.frame(minWidth: 44, minHeight: 44)
                        }
                        Toggle("允许发送所示问题、引用及本会话必要上下文", isOn: Binding(
                            get: { engine.sendingConsent }, set: { engine.setSendingConsent($0) })).font(.footnote)
                        Toggle("同意结束或闲置 30 分钟时向同一模型提炼一次，可能另行收费", isOn: Binding(
                            get: { engine.extractionConsent }, set: { engine.setExtractionConsent($0) }))
                            .disabled(!engine.sendingConsent || !engine.canRequestExtraction).font(.footnote)
                        if !engine.canRequestExtraction { Text("知识库暂时无法保存。本次仍可提问，不会发起提炼请求。").font(.caption) }
                        if let storageNote { Text(verbatim:storageNote).font(.caption) }
                        if engine.allowsFreeText {
                            ViewThatFits(in: .horizontal) {
                                HStack { shortcuts }.fixedSize(horizontal: true, vertical: false)
                                VStack(alignment: .leading) { shortcuts }
                            }.buttonStyle(.bordered)
                            TextField("输入你的问题", text: $draft, axis: .vertical)
                                .textFieldStyle(.roundedBorder).focused($focused).lineLimit(1...5)
                                .accessibilityLabel("学习问题").onChange(of: draft) { _ in engine.userInteracted() }
                            Button("发送问题") {
                                engine.send(.freeText(draft), using: selected)
                                if engine.isReceiving { draft = ""; focused = false }
                            }.disabled(!engine.sendingConsent || engine.isReceiving || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                            .frame(minWidth: 44, minHeight: 44)
                        } else {
                            Text("这一步先自己试。可以问通用练习方法，或打开课程已有帮助。")
                            Button("问通用练习方法") { engine.send(.studyStrategy, using: selected) }
                                .disabled(!engine.sendingConsent || engine.isReceiving).frame(minHeight: 44)
                            if let helpContent, engine.canOfferHostHelp {
                                Button(hostHelpTitle) {
                                    let event = UUID()
                                    shownHelp = engine.authorizeHostHelp(eventID: event) == .authorized ? event : nil
                                }.frame(minHeight: 44)
                                if let actual = shownHelp, engine.mayRenderHostHelp(eventID: actual) {
                                    // Only an authorized host view is constructed, then confirm its real appearance.
                                    helpContent().id(actual).onAppear {
                                        if engine.requestHostHelp(eventID: actual) != .shown { shownHelp = nil }
                                    }
                                }
                            }
                        }
                        Color.clear.frame(height: 1).id("ai08.input.end")
                    }.padding()
                }.scrollDismissesKeyboard(.interactively)
                    .onChange(of: focused) { value in
                        if value { reader.scrollTo("ai08.input.end", anchor: .bottom) }
                    }
            }
            .privacySensitive()
            .accessibilityIdentifier("ai11.chat.panel")
            .navigationTitle("AI 学习助手").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("收起") { engine.collapse() }.frame(minHeight: 44) }
                ToolbarItem(placement: .confirmationAction) { Button("结束") { engine.end() }.frame(minHeight: 44) }
            }
        }
    }
    @ViewBuilder private var shortcuts: some View {
        ForEach(["解释这句话", "换个例子", "帮我区分"], id: \.self) { title in
            Button(title) { draft = title; focused = true }.frame(minHeight: 44)
        }
    }
}
#endif
