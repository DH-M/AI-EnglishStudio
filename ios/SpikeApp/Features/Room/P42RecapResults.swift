import SwiftUI

/// Only the saved attempt describes the practice. Replaying a line or opening
/// its translation here is a separate review action.
enum P42ResultRecord {
    static func description(_ result: P42FormalState.Result) -> String {
        let attempt = result.attempt
        var facts: [String] = []
        if attempt.receiptCount > 0, attempt.normalHeard { facts.append("原速听完") }
        if attempt.receiptCount > 0, attempt.slowHeard { facts.append("慢速听完") }
        if attempt.voluntaryReplay { facts.append("主动重听过") }
        if attempt.correctionReplay { facts.append("系统重播过") }
        if attempt.corrected && result.outcome != "corrected" { facts.append("改正了误触") }
        if attempt.previewContext == "card" { facts.append("从词卡进入") }
        if attempt.previewContext == "review" { facts.append("从待练清单进入") }

        let aids = ["english": "英文字幕", "chinese": "中文帮助", "range": "范围提示",
                    "keyword": "关键词", "demo": "动作示范", "card": "相关词卡",
                    "chunk": "分段示范", "reading": "文字提示", "explore": "相关物品"]
        let shown = attempt.help.sorted().compactMap { aids[$0] }
        if !shown.isEmpty { facts.append("看过" + shown.joined(separator: "、")) }

        switch result.outcome {
        case "earlyAction": facts.append("听完前已操作")
        case "alreadyThere": facts.append("位置未变")
        case "skipped": facts.append("已跳过")
        case "visualOnly": facts.append(shown.isEmpty ? "已完成" : "参考提示完成")
        case "assisted":
            // A permission or preview alone prevents first-independent credit,
            // but cannot establish that an aid actually appeared.
            facts.append(shown.isEmpty ? "已完成" : "提示后完成")
        case "afterDemo": facts.append(attempt.demoFinished ? "示范后完成" : "已完成")
        case "afterRetry": facts.append("再试后完成")
        case "afterReplay": facts.append("已完成")
        case "corrected": facts.append(attempt.corrected ? "改正误触后完成" : "已完成")
        case "slow": facts.append(attempt.receiptCount > 0 && attempt.slowHeard ? "慢听后完成" : "已完成")
        case "independentFirst": facts.append("首次独立完成")
        default: break
        }
        return facts.joined(separator: " · ")
    }
}

/// Both the current round and its saved recap resolve the row's own authored
/// audio. Their owners retain their existing playback and interruption paths.
struct P42RecapResults: View {
    let course: P42FormalCourse
    let state: P42FormalState
    let stopReplay: () -> Void
    let play: (P42FormalCourse.Node, Bool) -> Void
    var onReveal: (P42FormalCourse.Node, UUID) -> Void = { _, _ in }
    @Environment(\.p42Navigate) private var navigate
    @State private var slow = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            StudioGatedToggle("慢听 0.8 倍", isOn: $slow)
                .frame(minHeight: 44)
                .accessibilityIdentifier("p42f.recapSlow")
                .onChange(of: slow) { _, _ in stopReplay() }
            P42SummaryFacts(state: state)
            roundOverview
            StudioGatedButton("和 Sam 说一说") {
                stopReplay()
                navigate(.speaking(.init(mode:.guided,source:.recap,
                    layoutID:P43Entry.matchingLayout(course:course,state:state))))
            }.frame(minHeight:44).accessibilityIdentifier("p43.entry.recap").assistantAvoid12()
            ForEach(state.results, id: \.attempt.id) { result in
                if let node = course.allNodes.first(where: { $0.id == result.taskID }) {
                    let identifier = "p42f.recap." + node.id
                    VStack(alignment: .leading, spacing: 2) {
                        Text(actionLine(result, node)).font(.headline)
                        P42EnglishPlaybackRow(
                            english: node.instruction, chinese: course.translations[node.audioID],
                            identifier: identifier, playIdentifier: identifier,
                            play: { play(node, slow) },
                            onReveal: { onReveal(node, result.attempt.id) }
                        )
                        Text(P42ResultRecord.description(result))
                            .font(.footnote).accessibilityIdentifier("p42f.result." + node.id)
                    }
                }
            }
        }
    }

    @ViewBuilder private var roundOverview: some View {
        let skipped = state.results.filter { $0.outcome == "skipped" }.count
        let unchanged = state.results.filter { $0.outcome == "alreadyThere" }.count
        let acted = state.results.count - skipped - unchanged
        if state.results.isEmpty {
            Text("本轮还没有已记录的操作。")
        } else if acted == state.results.count {
            Text("本轮全部亲自做完了。")
        } else {
            Text("亲自完成 \(acted) 项，跳过 \(skipped) 项。")
        }
        if unchanged > 0 {
            Text("有 \(unchanged) 项的物品已在指定位置。").font(.footnote)
        }
    }

    private func actionLine(_ result: P42FormalState.Result, _ node: P42FormalCourse.Node) -> String {
        if result.outcome == "skipped" { return "跳过了这条指令" }
        if result.outcome == "alreadyThere" { return "物品已经在指定位置" }
        let name = course.item(node.target)?.label ?? "物品"
        if node.action == "place" {
            let destination = node.destination.flatMap { course.item($0)?.label } ?? "指定位置"
            return "你把" + name + "放到了" + destination + (node.relation == "under" ? "下面" : "上")
        }
        return (node.action == "pickup" ? "你拿起了" : "你找到了") + name
    }
}
