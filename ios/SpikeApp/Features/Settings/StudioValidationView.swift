import SwiftUI

struct StudioValidationView: View {
    let service: StudioWorkspace
    @State private var report: StudioWorkspace.Report?
    @State private var status = "尚未读取"
    @State private var busy = false

    var body: some View {
        List {
            Section {
                Text("独立合成测试库，不是学习进度。只有点按写入才建立样例；不访问你的录音或学习档案。")
                StudioGatedButton("写入并验证合成样例") { run(write: true) }
                    .accessibilityIdentifier("p2.write")
                StudioGatedButton("仅读取已有样例") { run(write: false) }
                    .accessibilityIdentifier("p2.read")
                Text(status).accessibilityIdentifier("p2.status")
            } header: { Text("离线数据库与音频关联") }
            .studioControlWriteGate(busy: busy, locked: { busy })
            if let r = report {
                Section("已从数据库读回") {
                    Text("档案 \(r.profiles) · 课程 \(r.courses) · 知识项 \(r.knowledge)")
                    Text("语料 \(r.captures) · 行为 \(r.events) · 评估 \(r.assessments) · 复习 \(r.reviews)")
                    Text("独立维度：\(r.dimensions.joined(separator: "、"))")
                    Text("合成音频：已逐字节核验 \(r.checkedAudioBytes) 字节")
                }
            }
        }
        .navigationTitle("P2 本地数据验证")
    }

    private func run(write: Bool) {
        guard !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                if write { report = try await service.seedFixture() }
                else { report = try await service.readFixture() }
                if let r = report {
                    status = r.complete ? (write ? "合成样例已写入并核验" : "已读回已有样例及音频") : "已有样例不完整，未重置"
                } else { status = "尚无样例，未创建数据库" }
            } catch {
                report = nil
                status = StudioWorkspace.publicMessage(error)
            }
        }
    }
}
