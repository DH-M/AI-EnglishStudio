import Combine
import SwiftUI

@MainActor
final class DeviceCheckModel: ObservableObject {
    enum State: Equatable { case idle, checking, result(DeviceCheckResult), failed }
    @Published private(set) var state: State = .idle
    private let check: DeviceCheck

    init(check: DeviceCheck) { self.check = check }

    func run(_ action: DeviceCheckAction) async {
        guard state != .checking else { return }
        state = .checking
        do { state = .result(try await check.perform(action)) }
        catch { state = .failed }
    }

    var status: String {
        switch state {
        case .idle: "未检查。首次请写入测试标记，重启后只点「读取已有标记」。"
        case .checking: "检查中…"
        case .result(.absent): "没有找到标记，未创建文件。"
        case .result(.created): "已写入。可退出并重启，再读取已有标记。"
        case .result(.present): "读到此前保存的标记。"
        case .failed: "无法验证测试标记，未重置数据库。"
        }
    }
}

@MainActor
struct SettingsFeature: View {
    let context: RuntimeContext
    @StateObject private var model: DeviceCheckModel

    init(context: RuntimeContext, check: DeviceCheck) {
        self.context = context
        _model = StateObject(wrappedValue: DeviceCheckModel(check: check))
    }

    var body: some View {
        List {
            Section("课程与 AI") {
                StudioBuildIdentity()
                NavigationLink("AI 设置",value:StudioRoute.feature(.aiTutor)).accessibilityIdentifier("courseAI.settings")
                NavigationLink("我的知识库",value:StudioRoute.feature(.library)).accessibilityIdentifier("courseAI.library")
            }
            Section("本地验证") {
                LabeledContent("运行环境", value: context.title)
                NavigationLink("P2 本地数据验证", value: StudioRoute.dataValidation)
                    .accessibilityIdentifier("route.p2Data")
                NavigationLink("录音关联与副本验证", value: StudioRoute.recordingDiagnostics)
                    .accessibilityIdentifier("route.recordingDiagnostics")
                NavigationLink("听音原型操作记录", value: StudioRoute.listeningDiagnostics)
                    .accessibilityIdentifier("route.listeningDiagnostics")
                NavigationLink("本地交互验证", value: StudioRoute.interactionProbe)
                    .accessibilityIdentifier("route.interactionProbe")
                NavigationLink("随包资源验证", value: StudioRoute.resources)
                    .accessibilityIdentifier("route.resources")
            }
            Section {
                StudioGatedButton("写入测试标记") { Task { await model.run(.prepare) } }
                StudioGatedButton("读取已有标记") { Task { await model.run(.read) } }
                Text(model.status)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("deviceCheck.status")
            } header: {
                Text("跨重启数据库验证")
            } footer: {
                Text("仅使用独立的合成标记，不读写录音或学习记录。")
            }.studioControlWriteGate(busy: model.state == .checking, locked: { model.state == .checking })
        }
        .navigationTitle(StudioFeature.settings.title)
    }
}


/// Developer-only, read-only view of the current isolated prototype checkpoint.
/// It does not instantiate P42Session, so even an interrupted checkpoint is not rewritten.
@MainActor
struct P42DiagnosticsView: View {
    @State private var items: [P42Receipt] = []
    @State private var available = true

    var body: some View {
        List {
            Section {
                if !available {
                    Text("读取失败，未修改原记录。")
                } else if items.isEmpty {
                    Text("本轮暂无操作。")
                } else {
                    ForEach(Array(items.suffix(30).reversed())) { event in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(event.node.code + " · " + event.outcome).font(.subheadline.weight(.semibold))
                            if let detail = detail(event.operation) { Text(detail).font(.caption) }
                            Text(event.occurredAt, style: .time).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            } header: {
                Text("最近 30 条 · 本轮共 \(items.count) 条")
            } footer: {
                Text("仅显示本地隔离听音原型记录，不读取正式课程、语音或学习档案。")
            }
        }
        .navigationTitle("听音原型操作记录")
        .onAppear {
            do {
                if let snapshot = try P42Sandbox().load() {
                    items = snapshot.events.filter { $0.session == snapshot.session }
                } else { items = [] }
                available = true
            } catch { available = false; items = [] }
        }
    }

    private func detail(_ operation: P42Operation) -> String? {
        switch operation {
        case let .play(_, slow, replay):
            return "旧版请求：标记 \(slow ? "慢速" : "原速")，旧重播标记 \(replay)；实际触发未知"
        case let .playRequested(_, slow, trigger):
            return "播放请求：\(trigger.rawValue) · \(slow ? "慢速" : "原速")"
        case let .audioStarted(_, source, rate):
            return "实际开始：\(source) · \(rate.formatted(.number.precision(.fractionLength(2))))×"
        case let .finishedAudio(_, source): return "完整播放：\(source)"
        case let .audioInterrupted(_, reason): return "中断原因：\(reason.rawValue)"
        case let .hintRequested(level): return "请求提示 H\(level)"
        case let .hintPresented(level): return "实际显示提示 H\(level)"
        case let .wordRequested(object): return "请求单词卡：\(object.rawValue)"
        case let .wordPresented(object): return "实际显示单词卡：\(object.rawValue)"
        case .demoRequested: return "请求示范"
        case .demoPresented: return "已展示示范"
        case .demoCompleted: return "完整示范结束"
        default: return nil
        }
    }
}
