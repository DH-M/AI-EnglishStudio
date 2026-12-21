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
            Section("本地验证") {
                LabeledContent("运行环境", value: context.title)
                NavigationLink("P2 本地数据验证", value: StudioRoute.dataValidation)
                    .accessibilityIdentifier("route.p2Data")
                NavigationLink("录音关联与副本验证", value: StudioRoute.recordingDiagnostics)
                    .accessibilityIdentifier("route.recordingDiagnostics")
                NavigationLink("本地交互验证", value: StudioRoute.interactionProbe)
                    .accessibilityIdentifier("route.interactionProbe")
                NavigationLink("随包资源验证", value: StudioRoute.resources)
                    .accessibilityIdentifier("route.resources")
            }
            Section {
                Button("写入测试标记") { Task { await model.run(.prepare) } }
                    .disabled(model.state == .checking)
                Button("读取已有标记") { Task { await model.run(.read) } }
                    .disabled(model.state == .checking)
                Text(model.status)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("deviceCheck.status")
            } header: {
                Text("跨重启数据库验证")
            } footer: {
                Text("仅使用独立的合成标记，不读写录音或学习记录。")
            }
        }
        .navigationTitle(StudioFeature.settings.title)
    }
}
