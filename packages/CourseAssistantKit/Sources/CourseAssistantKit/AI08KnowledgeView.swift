#if canImport(SwiftUI)
import SwiftUI

/// Displays the injected local repository. AI availability never gates offline browsing.
@MainActor public struct AI08KnowledgeView: View {
    @ObservedObject private var repository: AI08KnowledgeRepository
    let offlineAudio: (any AI08OfflineAudioPort)?
    let aiEnabled: Bool
    let canOpen: (KnowledgeSourceV1) -> Bool
    let open: (KnowledgeSourceV1) -> Bool
    let ask: (AI08KnowledgeCard) -> Void
    let resolveCourseSource: ((AI08KnowledgeCard) -> KnowledgeSourceV1?)?
    let detailSurface: ((AI08KnowledgeCard?, AnyView) -> AnyView)?
    let onDetailDismiss: () -> Void
    @State private var cards: [AI08KnowledgeCard] = []
    @State private var query = ""
    @State private var notice = ""
    @State private var scene: AI08KnowledgeSceneSelection = .all
    @State private var selection: AI08KnowledgeCard?
    @State private var loadFailed = false

    public init(repository: AI08KnowledgeRepository, audio: (any AI08OfflineAudioPort)? = nil,
                aiEnabled: Bool = false, canOpen: @escaping (KnowledgeSourceV1) -> Bool = { _ in false },
                open: @escaping (KnowledgeSourceV1) -> Bool = { _ in false },
                ask: @escaping (AI08KnowledgeCard) -> Void = { _ in }, onDetailDismiss: @escaping () -> Void = {},
                resolveCourseSource: ((AI08KnowledgeCard) -> KnowledgeSourceV1?)? = nil,
                detailSurface: ((AI08KnowledgeCard?, AnyView) -> AnyView)? = nil) {
        _repository = ObservedObject(wrappedValue: repository); self.offlineAudio = audio; self.aiEnabled = aiEnabled
        self.canOpen = canOpen; self.open = open; self.ask = ask; self.onDetailDismiss = onDetailDismiss
        self.resolveCourseSource = resolveCourseSource; self.detailSurface = detailSurface
    }
    public var body: some View {
        VStack(alignment: .leading) {
            Text("我的知识库").font(.title2.bold())
            Text(verbatim: repository.storageScope.explanation).font(.footnote)
            TextField("搜索标题、解释或例句", text: $query).textFieldStyle(.roundedBorder)
            // Keep an existing selection even when another route removes its last card.
            let scenes = Array(Set(cards.map { AI08KnowledgeSceneSelection(source: $0.source) } + [scene]))
                .filter { $0 != .all }.sorted { $0.label < $1.label }
            Picker("场景", selection: $scene) {
                Text("所有场景").tag(AI08KnowledgeSceneSelection.all)
                ForEach(scenes, id: \.self) { Text(verbatim: $0.label).tag($0) }
            }
            Button { reload() } label: { Label("刷新知识卡", systemImage: "arrow.clockwise") }
                .accessibilityIdentifier("ai08.knowledge.refresh")
                .accessibilityHint("重新读取本地知识卡，保留搜索和筛选")
            if loadFailed {
                Text("知识库暂不可用，已有内容未被删除。")
                Button("重试读取") { reload() }
            } else {
                let matches = AI08KnowledgeBrowser.newestFirst(cards, query: query, scope: scene)
                if matches.isEmpty {
                    Text(cards.isEmpty ? "暂无知识卡" : "没有匹配的知识卡")
                    if !cards.isEmpty && (scene != .all || !query.isEmpty) {
                        Button("清除筛选") { query = ""; scene = .all }
                            .accessibilityIdentifier("ai08.knowledge.clear-filter")
                    }
                }
                List(matches) { card in
                    Button { selection = card } label: {
                        VStack(alignment: .leading) {
                            Text(verbatim: card.content.title).font(.headline)
                            Text(verbatim: card.content.explanation).font(.subheadline)
                            Text(card.createdAt, style: .date).font(.caption)
                        }
                    }
                    .accessibilityIdentifier("ai08.knowledge.card")
                }
                .refreshable { await MainActor.run { reload() } }
            }
            if !notice.isEmpty { Text(verbatim: notice).font(.footnote) }
        }
        .padding()
        .onAppear { reload() }
        .onChange(of: repository.publicationRevision) { _ in reload() }
        .sheet(item: $selection, onDismiss: { reload(); onDetailDismiss() }) { card in
            AI08KnowledgeDetail(card: card, repository: repository, audio: offlineAudio, aiEnabled: aiEnabled,
                                canOpen: canOpen, open: open, ask: ask, resolveCourseSource: resolveCourseSource, detailSurface: detailSurface, finished: { selection = nil; reload() })
        }
    }
    private func reload() {
        do { cards = try repository.list(); loadFailed = false; notice = "" }
        catch { loadFailed = true } // never overwrite the DB or imply an empty library
    }
}

@MainActor private struct AI08KnowledgeDetail: View {
    let card: AI08KnowledgeCard
    let repository: AI08KnowledgeRepository
    let audio: (any AI08OfflineAudioPort)?
    let aiEnabled: Bool
    let canOpen: (KnowledgeSourceV1) -> Bool
    let open: (KnowledgeSourceV1) -> Bool
    let ask: (AI08KnowledgeCard) -> Void
    let resolveCourseSource: ((AI08KnowledgeCard) -> KnowledgeSourceV1?)?
    let detailSurface: ((AI08KnowledgeCard?, AnyView) -> AnyView)?
    let finished: () -> Void
    @State private var editing = false
    @State private var confirmDelete = false
    @State private var title = ""
    @State private var explanation = ""
    @State private var word = ""
    @State private var phrase = ""
    @State private var example = ""
    @State private var caveat = ""
    @State private var message = ""
    @ViewBuilder var body: some View {
        if let detailSurface { detailSurface(editing || confirmDelete ? nil : card, AnyView(form)) }
        else { form }
    }
    private var form: some View {
        NavigationStack {
            Form {
                if editing {
                    Section("编辑知识卡") {
                        TextField("标题", text: $title); TextField("解释", text: $explanation)
                        TextField("单词", text: $word); TextField("短语", text: $phrase)
                        TextField("例句", text: $example); TextField("使用条件或例外", text: $caveat)
                        Button("保存修改") { save() }; Button("放弃修改") { editing = false }
                    }
                } else {
                    if let excerpt = card.courseExcerpt {
                        Section("所引用的课程原文") { Text(verbatim: excerpt) }
                    }
                    Section(card.revision == 0 ? "AI 拓展" : "AI 拓展 · 已编辑") {
                        Text(verbatim: card.content.title).font(.headline)
                        Text(verbatim: card.content.explanation)
                        ForEach(AI08ClipPart.allCases, id: \.rawValue) { part in
                            let value = part == .word ? card.content.word : (part == .phrase ? card.content.phrase : card.content.example)
                            if let value {
                                Button { play(part) } label: { Label { Text(verbatim: value) } icon: { Image(systemName: "speaker.wave.2") } }
                                .accessibilityHint("仅播放本地可用的示范或已安装离线声音")
                            }
                        }
                        if let text = card.content.caveat { Text(verbatim: text) }
                    }
                    Section("来源与操作") {
                        if let source = card.source {
                            Text(verbatim: AI08KnowledgeSceneSelection(source: source).label).font(.footnote)
                            if let target = AI08KnowledgeBrowser.courseSource(for: card, resolve: resolveCourseSource), canOpen(target) {
                                Button("返回课程来源") {
                                    // The library or catalog can change after the button was rendered.
                                    if let current = try? repository.cardForPreview(id: card.id, expectedRevision: card.revision),
                                       let latest = AI08KnowledgeBrowser.courseSource(for: current, resolve: resolveCourseSource),
                                       target == latest, canOpen(latest), open(latest) { finished() } else { message = "当前无法打开这个来源，知识卡仍可离线查看。" }
                                }
                            } else { Text("当前无法打开这个来源，知识卡仍可离线查看。") }
                        } else { Text("独立知识卡，无课程来源。") }
                        if aiEnabled { Button("再次提问") {
                            do {
                                let current = try repository.cardForPreview(id: card.id, expectedRevision: card.revision)
                                ask(current); finished()
                            } catch { message = "知识卡已变化或暂时无法读取。请关闭、刷新并重新选择。" }
                        }.accessibilityHint("先预览当前卡片，确认后才发送") }
                        Button("编辑") {
                            title = card.content.title; explanation = card.content.explanation
                            word = card.content.word ?? ""; phrase = card.content.phrase ?? ""
                            example = card.content.example ?? ""; caveat = card.content.caveat ?? ""; editing = true
                        }
                        Button("删除知识卡", role: .destructive) { confirmDelete = true }
                    }
                }
                if !message.isEmpty { Text(verbatim: message) }
                Button("关闭") { finished() }
            }
            .navigationTitle("知识卡")
            .confirmationDialog("删除这张知识卡？", isPresented: $confirmDelete) {
                Button("仅删除这张卡", role: .destructive) {
                    do { try repository.delete(id: card.id, expectedRevision: card.revision); finished() }
                    catch { message = "删除未完成，请关闭后重开检查。原课程没有改变。" }
                }
                Button("取消", role: .cancel) {}
            }
        }
    }
    private func save() {
        do {
            let content = try AI08CardContent(title: title, explanation: explanation,
                word: word.isEmpty ? nil : word, phrase: phrase.isEmpty ? nil : phrase,
                example: example.isEmpty ? nil : example, caveat: caveat.isEmpty ? nil : caveat)
            try repository.edit(id: card.id, expectedRevision: card.revision, content: content, date: Date())
            finished()
        } catch { message = "未保存。请检查长度和纯文本格式；若卡片已更新，请重开后编辑。" }
    }
    private func play(_ part: AI08ClipPart) {
        guard let audio else { message = "没有可用的离线声音，请阅读文字。"; return }
        switch AI08KnowledgePlayback.play(part, of: card.content, using: audio) {
        case .recordingBusy: message = "录音使用中，稍后再听。"
        case .textOnly: message = "没有可用的离线声音，请阅读文字。"
        case .playedAsset: message = "播放本地示范。"
        case .spokeOffline: message = "使用设备离线声音。"
        }
    }
}
#endif
