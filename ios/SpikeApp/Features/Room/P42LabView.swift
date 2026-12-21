import AVFoundation
import SwiftUI
import UIKit

enum P42Sheet: String, Identifiable { case help, panel, words, card, ledger; var id: String { rawValue } }
extension P42Node {
    var code: String { switch self { case .findBook: "S04a"; case .placeBook: "S05"; case .finished: "finished" } }
    var request: String { switch self { case .findBook: "Find the book."; case .placeBook: "Put the book on the desk."; case .finished: "" } }
}

@MainActor
struct P42LabView: View {
    @StateObject var session = P42Session()
    @StateObject var sound = P42LabVoice()
    @Environment(\.scenePhase) var phase
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    @AccessibilityFocusState var focus: String?
    @State var sheet: P42Sheet?
    @State var returnFocus = ""
    @State var chosen: RoomObject = .cup
    var visibleHint: Int { taskOpen ? model.visibleHintLevel : 0 }
    @State var marked: RoomObject?
    struct Scope: Equatable {
        let practice: UUID
        let node: P42Node
    }
    var scope: Scope { Scope(practice: model.session, node: model.node) }
    @State var cardScope: Scope?
    @State var cardPresented = false
    @State var requestedHint: (scope: Scope, level: Int)?
    @State var requestedDemo: (scope: Scope, token: UUID)?
    @State var activeDemo: UUID?
    @State var demo = false
    @State var demoOffset: CGFloat = 0
    @State var sampler: Task<Void, Never>?
    @State var actionEpoch = UUID()
    @State var paused = false
    @State var showingRewards = true
    @State var goal = P42Goal.two
    @State var part = 0
    @State var confirmingSkip = false
    var model: P42Snapshot { session.snapshot }
    // Corrected taps are not shown as language errors. The reducer still keeps
    // the original attempts so a correction never awards first-try credit.
    var displayedMistakes: Int {
        let events = model.events.filter { $0.session == model.session && $0.node == model.node }
        let corrected = Set(events.compactMap { event -> UUID? in
            if case .correction(let id) = event.operation { return id }
            return nil
        })
        return events.filter {
            ($0.outcome == "wrongObject" || $0.outcome == "wrongPosition") && !corrected.contains($0.id)
        }.count
    }
    var taskOpen: Bool { model.node != .finished && !model.exploring }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 15) {
                Text("FIELD LESSON  01     /     LISTENING LAB")
                    .font(.caption2.bold()).tracking(1.4).foregroundStyle(P41Ink.brass)
                HStack(alignment: .firstTextBaseline) {
                    Text("My Room").font(.custom("Georgia", size: 37, relativeTo: .largeTitle))
                    Spacer()
                    Text(model.exploring ? "自由探索" : (model.node == .finished ? "本轮小结" : model.node == .findBook ? "01 / 02" : "02 / 02"))
                        .font(.subheadline.weight(.medium))
                        .accessibilityValue(model.node.code).accessibilityIdentifier("p42.lesson")
                }
                P42RoomScene(focus: $focus, finding: model.node == .findBook, placed: model.bookOnDesk, demoOffset: demoOffset,
                    selected: marked ?? model.selection, broad: visibleHint == 3 && taskOpen,
                    draggable: model.node == .placeBook && !model.exploring && !paused && !demo && session.failure == nil,
                    tap: interact, drop: place, background: {
                        if taskOpen && !demo && !paused && session.failure == nil { session.backgroundTap() }
                    })
                if let failure = session.failure {
                    Text(failure).foregroundStyle(.red).font(.callout)
                    button("重试保存或读取", "arrow.clockwise", "p42.retrySave") { retryCheckpoint() }
                    button("恢复已保存的位置", "arrow.uturn.backward", "p42.restoreSaved") {
                        quiet(); session.reloadSaved(); clearVisuals()
                    }
                }
                if model.exploring {
                    sam("自由探索", "点房间里的物品，查看词卡并听发音。返回后仍是原题。")
                    button("回到听音练习", "arrow.uturn.left", "p42.explore") { toggleExplore() }
                } else if model.node == .finished {
                    resultsView
                } else {
                    challenge
                }
                Divider()
                button("查看本轮操作记录", "list.bullet.rectangle", "p42.ledger") { open(.ledger, from: "p42.ledger") }
                Text("独立体验原型 · 不改变正式课程、录音或学习进度。")
                    .font(.footnote).foregroundStyle(P41LandingColors.quiet)
            }
            .padding(18).frame(maxWidth: 520, alignment: .leading).frame(maxWidth: .infinity)
        }
        .foregroundStyle(P41Ink.ink).background(P41LandingColors.paper).tint(P41Ink.green)
        .navigationTitle("听音工作室").navigationBarTitleDisplayMode(.inline)
        .sheet(item: $sheet, onDismiss: {
            sound.silence(session); part = 0
            focus = returnFocus
            if let hint = requestedHint {
                requestedHint = nil
                if hint.scope == scope && taskOpen && phase == .active && session.failure == nil {
                    _ = session.recordHintPresented(hint.level)
                }
            }
            guard let request = requestedDemo else { return }
            requestedDemo = nil
            if request.scope == scope && taskOpen && phase == .active && session.failure == nil {
                startDemo(request.token)
            } else {
                session.cancelDemonstration()
            }
        }) { item in
            NavigationStack { sheetContents(item) }
                .presentationDetents([.medium, .large]).presentationDragIndicator(.visible)
                .tint(P41Ink.green)
        }
        .alert("跳过这一步？", isPresented: $confirmingSkip) {
            Button("跳过") { quiet(); session.skip(); clearVisuals() }
            Button("继续练习", role: .cancel) {}
        } message: { Text("保留已发生的操作，不发完成奖励。") }
        .onDisappear { quiet() }
        .onChange(of: phase) { _, next in
            if next != .active { quiet(reason: .sceneInactive) }
        }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)) { note in
            if (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? NSNumber)?.uintValue == AVAudioSession.InterruptionType.began.rawValue {
                quiet(reason: .systemInterruption)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification)) { note in
            guard let reason = (note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? NSNumber)?.uintValue else { return }
            if reason == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue ||
                reason == AVAudioSession.RouteChangeReason.newDeviceAvailable.rawValue { quiet(reason: .routeChange) }
        }
    }

    @ViewBuilder var challenge: some View {
        sam("Sam", demo ? (model.node == .findBook ? "示范：Sam 指向椅子上的书。接下来请你自己试。" : "示范：Sam 把书从椅子移到桌上，再放回原处。接下来请你自己试。") : paused ? "练习已暂停。准备好后继续。" :
            (model.node == .findBook ? "先听一听，再点房间里的物品。" : "听 Sam 说。可以拖动物品，也可以先点物品、再点位置。"))
        if visibleHint >= 3 && visibleHint <= 6 {
            Text(hintText(visibleHint)).font(.body.weight(.medium)).padding(12)
                .frame(maxWidth: .infinity, alignment: .leading).background(P41LandingColors.mist, in: RoundedRectangle(cornerRadius: 10))
                .accessibilityIdentifier("p42.caption")
            button("收起本题提示", "eye.slash", "p42.hideHint") {
                session.hideHint()
            }
        }
        if paused {
            button("继续练习", "play", "p42.resume") { paused = false }
        } else {
            button("听 Sam 说", "speaker.wave.2.fill", "p42.listen", prominent: true) { playPrompt() }
            ViewThatFits(in: .horizontal) {
                HStack { replay; slow }
                VStack { replay; slow }
            }
            Text(audioLabel).font(.footnote).accessibilityValue(sound.status).accessibilityIdentifier("p42.audioState")
            Text(model.events.last?.node == model.node ? session.message : "").font(.callout).accessibilityIdentifier("p42.status")
            Text("本题有效错答：\(displayedMistakes)").font(.footnote)
                .accessibilityValue(String(displayedMistakes)).accessibilityIdentifier("p42.attempts")
            if displayedMistakes >= 2 {
                Text("想换一种听法？可以放慢语速，或打开「没听懂」看看提示。").font(.callout)
            }
            button("没听懂 · 帮助与字幕", "captions.bubble", "p42.help") { open(.help, from: "p42.help") }
            if model.mistakes > 0 {
                button("刚才是误触", "hand.raised", "p42.correct") { session.correctMistap() }
            }
            button("去自由探索", "safari", "p42.explore") { toggleExplore() }
            button("精听面板", "waveform", "p42.panel") { open(.panel, from: "p42.panel") }
            button("单词学习卡", "text.book.closed", "p42.word") { open(.words, from: "p42.word") }
            HStack {
                button("暂停", "pause", "p42.pause") { quiet(); paused = true }
                button("跳过", "forward.end", "p42.skip") { quiet(); confirmingSkip = true }
            }
        }
    }
    var replay: some View { button("再听一次", "arrow.clockwise", "p42.replay") { playPrompt(trigger: .userReplay) } }
    var slow: some View { button("慢一点", "tortoise", "p42.slow") { playPrompt(slow: true, trigger: .slowControl) } }
    var audioLabel: String {
        switch sound.status {
        case "playing": "正在播放"
        case "finished": "已听完，可以操作。"
        case "failed": "声音不可用。可重试，或在「没听懂」中主动查看字幕。"
        default: "按自己的节奏，准备好再听。"
        }
    }
    func sam(_ who: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            P41SamPortrait().frame(width: 44, height: 44)
            VStack(alignment: .leading, spacing: 4) {
                Text(who).font(.caption.bold()).foregroundStyle(P41Ink.brass)
                Text(text).font(.body)
            }
        }.padding(14).frame(maxWidth: .infinity, alignment: .leading)
            .background(P41LandingColors.mist, in: RoundedRectangle(cornerRadius: 14))
    }
    func button(_ title: String, _ symbol: String, _ id: String, prominent: Bool = false, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol).font(.body.weight(.medium))
                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 13).padding(.vertical, 9)
                .frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain).foregroundStyle(prominent ? P41Ink.paper : P41Ink.green)
        .background(prominent ? P41Ink.green : P41LandingColors.mist.opacity(0.7), in: RoundedRectangle(cornerRadius: 11))
        .accessibilityIdentifier(id).accessibilityFocused($focus, equals: id)
    }

    func clearVisuals() {
        marked = nil; paused = false; demo = false; demoOffset = 0; part = 0; cardScope = nil; cardPresented = false
    }
    func retryCheckpoint() {
        let previous = scope
        quiet()
        session.retrySave()
        // A retried write can advance the question. Presentation is always
        // derived from the saved scope, never reused from the failed view.
        if previous != scope { clearVisuals() }
    }
    func quiet(reason: P42InterruptionReason = .userAction) {
        actionEpoch = UUID()
        if requestedDemo != nil || activeDemo != nil { session.cancelDemonstration() }
        requestedDemo = nil; activeDemo = nil; requestedHint = nil
        sampler?.cancel(); sampler = nil; demo = false; demoOffset = 0; marked = nil
        sound.silence(session, reason: reason)
    }
    func playPrompt(slow: Bool = false, trigger: P42PlaybackTrigger = .primary) {
        guard taskOpen, !paused, session.failure == nil else { return }
        quiet(reason: .replacement)
        guard session.failure == nil else { return }
        sound.prompt(model.node.request, in: session, slow: slow, trigger: trigger)
    }
    func toggleExplore() {
        guard session.failure == nil else { return }
        quiet(); session.setExploring(!model.exploring); clearVisuals()
    }
    func open(_ item: P42Sheet, from: String) { quiet(); returnFocus = from; sheet = item }
    func showWord(_ o: RoomObject) {
        guard session.failure == nil else { return }
        quiet(); session.inspect(o)
        guard session.failure == nil else { return }
        chosen = o; cardScope = scope; cardPresented = false; sheet = .card
    }
    func interact(_ o: RoomObject) {
        guard session.failure == nil, !demo, !paused else { return }
        if model.exploring { returnFocus = "p42.object." + o.rawValue; showWord(o); return }
        guard taskOpen else { return }
        let prior = model
        session.tap(o)
        feedback(prior, object: o)
    }
    func place(_ target: RoomObject?) {
        guard taskOpen, session.failure == nil, !demo, !paused else { return }
        let prior = model
        session.drop(.book, on: target)
        feedback(prior, object: target)
    }
    func feedback(_ prior: P42Snapshot, object: RoomObject?) {
        guard session.failure == nil else { quiet(); return }
        if model.node != prior.node {
            quiet(); clearVisuals()
            let confirmation = prior.node == .findBook ? "Yes! That's the book." : "The book is on the desk."
            sound.preview(confirmation, in: session)
        } else if model.mistakes > prior.mistakes, let object {
            quiet()
            let spatial = prior.node == .placeBook && (prior.selection == .book || model.events.last.map { if case .dropped = $0.operation { return true }; return false } == true)
            marked = spatial ? nil : object
            let line = spatial ? "On the desk." : "That's a " + object.rawValue + "."
            let epoch = actionEpoch, context = scope
            sound.preview(line, in: session, onStart: {
                !spatial || self.session.recordPositionFeedbackPresented()
            }, then: {
                guard self.actionEpoch == epoch, self.scope == context, self.taskOpen, self.phase == .active else { return }
                self.playPrompt(trigger: .systemFeedback)
            })
        }
    }
    func showHint(_ level: Int) {
        quiet()
        if level == 7 {
            guard let token = session.requestDemonstration() else { return }
            requestedDemo = (scope, token)
        } else {
            session.requestHint(level)
            guard session.failure == nil else { return }
            requestedHint = (scope, level)
        }
        sheet = nil
    }
    func startDemo(_ token: UUID) {
        guard session.demonstrationPresented(token) else { return }
        activeDemo = token
        let context = scope
        demo = true
        let place = model.node == .placeBook
        marked = .book
        // An explicit demonstration can speak the target, but it is never a scored prompt.
        sound.preview(place ? "The book is on the desk." : "A book.", in: session, then: {
            if self.activeDemo == token, self.scope == context, UIAccessibility.isVoiceOverRunning {
                UIAccessibility.post(notification: .announcement, argument: place
                    ? "示范：书从椅子移到桌面，然后归位。请你自己试。" : "示范：椅子上的蓝书。现在请你自己试。")
            }
        })
        sampler = Task { @MainActor in
            if place {
                let frames = reduceMotion ? 1 : 15
                for i in 1...frames {
                    guard !Task.isCancelled else { return }
                    demoOffset = CGFloat(i) / CGFloat(frames)
                    try? await Task.sleep(nanoseconds: 35_000_000)
                }
            }
            try? await Task.sleep(nanoseconds: 1_400_000_000)
            guard !Task.isCancelled, self.activeDemo == token, self.scope == context, self.phase == .active else { return }
            session.demonstrationCompleted(token)
            activeDemo = nil
            demoOffset = 0; marked = nil; demo = false
        }
    }
    func hintText(_ n: Int) -> String {
        let finding = model.node == .findBook
        switch n {
        case 3: return "留意两个虚线区域。听完，再试着操作。"
        case 4: return finding ? "关键词 · book" : "关键词 · on"
        case 5: return model.node.request
        case 6: return finding ? "找到书。" : "把书放到书桌上。"
        default: return ""
        }
    }
}
