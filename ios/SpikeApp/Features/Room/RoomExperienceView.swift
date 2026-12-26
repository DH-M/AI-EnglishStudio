import SwiftUI

/// The first native slice deliberately ends at guided observation and exploration.
/// The control panel can change task state without moving, recording, grading, or
/// pre-emptively adding any of the later dialogue/speech capabilities.
@MainActor
struct RoomExperienceView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var textSize
    @StateObject private var session: RoomSession
    @State private var showWords = false
    @State private var hasEntered = false

    init(mode: RoomMode) {
        _session = StateObject(wrappedValue: RoomSession(mode: mode))
    }

    private var stepTitle: String {
        switch session.step {
        case .welcome: return "朋友请你帮个忙"
        case .observe: return "跟着声音看"
        case .explore: return session.mode == .free ? "四处看看" : "换你探索"
        case .finished: return "这次先到这里"
        }
    }
    private var instruction: String {
        switch session.step {
        case .welcome: return "听听 Sam 的邀请。准备好了，再决定怎么走。"
        case .observe: return "听 Sam 介绍房间，留意随声音亮起的物品。"
        case .explore: return "点一下房间里的物品，听听 Sam 怎么说。"
        case .finished: return "想再听一次时，可以重新跟 Sam 逛一逛。"
        }
    }
    private var audioLabel: String {
        switch session.audioState {
        case .playing: return "Sam 正在示范"
        case .finished: return "这段示范已播完"
        case .paused: return "播放已停止"
        case .unavailable: return "这段声音暂不可用"
        case .idle: return session.step == .explore ? "等你点选" : "Sam 在这里"
        }
    }
    private var visiblePhrase: String? {
        if session.step == .explore, let object = session.selection { return "A "+object.rawValue+"." }
        return session.spokenText
    }
    private var canReplay: Bool {
        switch session.step {
        case .finished: return false
        case .explore: return session.selection != nil
        default: return true
        }
    }
    private func exitRoom() {
        session.pause()
        dismiss()
    }

    var body: some View {
        GeometryReader { proxy in
            let compact = textSize.isAccessibilitySize || proxy.size.height < 550
            if compact {
                // At very large sizes keep back reachable and let all other controls
                // scroll instead of truncating a prompt or covering the next action.
                VStack(spacing: 0) {
                    header
                    ScrollViewReader { scroll in
                        ScrollView {
                            VStack(spacing: 0) {
                                room.frame(height: min(305, max(185, proxy.size.width * 0.67)))
                                    .id("p41.compact.scene")
                                tray
                            }
                        }
                        .onChange(of: session.step) { _, step in
                            // At accessibility sizes the learner may have scrolled down to
                            // the invitation. Bring the interactive scene back for finding
                            // objects, without animation or forcing accessibility focus.
                            if step == .explore {
                                scroll.scrollTo("p41.compact.scene", anchor: .top)
                            }
                        }
                    }
                }
            } else {
                VStack(spacing: 0) {
                    header
                    room.frame(height: min(proxy.size.height * 0.62, max(185, proxy.size.height - 298)))
                    ScrollView { tray }
                }
            }
        }
        .courseAssistantSurface(point:{
            guard hasEntered,scenePhase == .active else{return nil}
            return .init(course:"p41-room",version:"1",scene:"p41-room."+session.step.rawValue,
                         mode:.exploration,phase:.exploration,title:"My Room",
                         knowledgeID:session.selection?.rawValue)
        },requiresResume:true,pause:{session.pause()})
        .background(P41Ink.paper.ignoresSafeArea())
        .foregroundStyle(P41Ink.ink)
        .toolbar(.hidden, for: .navigationBar)
        .toolbar(.hidden, for: .tabBar)
        .onAppear {
            if !hasEntered { hasEntered = true; session.enter() }
        }
        .onDisappear { session.pause() }
        .onChange(of: scenePhase) { _, value in
            if value != .active { session.pause() }
        }
        .onChange(of: session.step) { _, _ in showWords = false }
        .onChange(of: session.selection) { _, _ in showWords = false }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Button(action: exitRoom) {
                Image(systemName: "chevron.left").font(.body.weight(.medium))
                    .frame(width: 44, height: 44).background(Circle().strokeBorder(P41Ink.line))
            }
            .buttonStyle(.plain).accessibilityLabel("返回上一级")
            .accessibilityIdentifier("p41.room.exit")
            Spacer(minLength: 0)
            VStack(spacing: 2) {
                Text("My Room").font(.system(.title3, design: .serif).weight(.semibold))
                    .accessibilityAddTraits(.isHeader).accessibilityIdentifier("p41.room.heading")
                Text(session.mode == .free ? "自由探索" : "第一课 · 与 Sam 一起")
                    .font(.caption).foregroundStyle(P41Ink.brass)
            }
            Spacer(minLength: 0)
            NavigationLink(value: StudioRoute.roomModes) {
                Label("My Room 首页",systemImage:"house").labelStyle(.iconOnly).frame(width:44,height:44)
            }.accessibilityIdentifier("p42f.room.entry")
            Image(systemName: "mic.slash").font(.callout)
                .foregroundStyle(P41Ink.green).frame(width: 44)
                .accessibilityLabel("本环节不收音")
        }
        .padding(.horizontal, 12).padding(.vertical, 4)
        .background(P41Ink.paper)
    }

    private var room: some View {
        P41RoomStage(interactive: session.step == .explore || session.step == .observe,
                     highlighted: session.highlighted,
                     select: { session.select($0) })
    }

    private var tray: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                P41SamPortrait().frame(width: 36, height: 36)
                VStack(alignment: .leading, spacing: 1) {
                    Text(session.mode == .free ? "YOUR ROOM" : "WITH SAM")
                        .font(.caption2.weight(.bold)).tracking(1.4).foregroundStyle(P41Ink.brass)
                    Text(stepTitle).font(.headline)
                        .accessibilityLabel(stepTitle)
                        .accessibilityValue(session.step.rawValue)
                        .accessibilityIdentifier("p41.room.step")
                }
                Spacer(minLength: 0)
            }
            if session.mode == .free {
                NavigationLink(value:StudioRoute.roomExploreSix) {
                    Label("自由探索 · 六个物品与词卡",systemImage:"hand.tap").frame(minHeight:44)
                }.accessibilityIdentifier("p42f.free.sixObjects")
            }
            Text(instruction).font(.subheadline).fixedSize(horizontal: false, vertical: true)
            if session.step != .finished {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) { audioStatus; selectionStatus }
                    VStack(alignment: .leading, spacing: 4) { audioStatus; selectionStatus }
                }
            }
            if session.usingDeviceVoice {
                Text("设备离线示范音").font(.caption).foregroundStyle(P41Ink.brass)
            }
            if session.audioState == .unavailable {
                Text("可查看英文、重新播放，或直接继续。").font(.caption).foregroundStyle(P41Ink.ink)
            }
            if showWords, let line = visiblePhrase, !line.isEmpty {
                Text(line).font(.system(.title3, design: .serif))
                    .accessibilityIdentifier("p41.room.word-text")
                StudioAskLine(visibleText:line,identifier:"p41.room.word-text")
            }
            if let issue = session.checkpointMessage {
                Text(issue).font(.caption).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("p41.room.save-notice")
            }
            majorControls
            if session.step != .finished {
                Divider().overlay(P41Ink.line)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) { audioControls }
                    VStack(alignment: .leading, spacing: 2) { audioControls }
                }
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var audioStatus: some View {
        Label(audioLabel, systemImage: session.audioState == .playing ? "waveform" : "speaker.wave.1")
            .font(.caption).foregroundStyle(P41Ink.green)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(audioLabel).accessibilityValue(session.audioState.rawValue)
            .accessibilityIdentifier("p41.room.audio-state")
    }
    @ViewBuilder private var selectionStatus: some View {
        if session.step == .explore {
            Text(session.selection == nil ? "尚未点选" : "已点选一件物品")
                .font(.caption).foregroundStyle(P41Ink.brass)
                .accessibilityValue(session.selection?.rawValue ?? "none")
                .accessibilityIdentifier("p41.room.selection")
        }
    }

    @ViewBuilder private var majorControls: some View {
        switch session.step {
        case .welcome:
            choicePair("好呀", "p41.room.continue", { session.continueGuide() },
                       "先自己看看", "p41.room.explore-first", { session.enterDiscovery() })
        case .observe:
            primary("自己探索", id: "p41.room.continue") { session.continueGuide() }
        case .explore:
            if session.mode == .free {
                secondary("返回探索", id: "p41.room.return-explore") { exitRoom() }
            } else {
                primary(session.firstLook ? "跟 Sam 学" : "结束本次引导", id: "p41.room.continue") { session.continueGuide() }
            }
        case .finished:
            NavigationLink(value:StudioRoute.roomModes) {
                Label("进入 My Room 模式选择",systemImage:"square.grid.2x2").frame(maxWidth:.infinity,minHeight:44)
            }.accessibilityIdentifier("p42f.guideContinue")
            choicePair("返回上一页", "p41.room.continue", { exitRoom() },
                       "再跟 Sam 逛逛", "p41.room.restart", { session.restartGuide() })
        }
    }

    @ViewBuilder private var audioControls: some View {
        if canReplay {
            small("重听", "speaker.wave.2", "p41.room.replay") { session.replay() }
        }
        if session.audioState == .playing {
            small("暂停", "pause", "p41.room.pause") { session.pause() }
        }
        if session.step != .explore || session.selection != nil {
            small(showWords ? "收起文字" : (session.step == .explore ? "看单词" : "看英文"), "textformat", "p41.room.word") {
                showWords.toggle()
            }
        }
    }

    private func choicePair(_ a: String, _ ai: String, _ aa: @escaping () -> Void,
                            _ b: String, _ bi: String, _ ba: @escaping () -> Void) -> some View {
        Group {
            if textSize.isAccessibilitySize {
                VStack(spacing: 8) { primary(a, id: ai, aa); secondary(b, id: bi, ba) }
            } else {
                HStack(spacing: 8) { primary(a, id: ai, aa); secondary(b, id: bi, ba) }
            }
        }
    }
    private func primary(_ title: String, id: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.subheadline.weight(.semibold)).multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, minHeight: 44).padding(.horizontal, 6)
                .foregroundStyle(.white).background(P41Ink.green, in: RoundedRectangle(cornerRadius: 13))
        }.buttonStyle(.plain).accessibilityIdentifier(id)
    }
    private func secondary(_ title: String, id: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.subheadline.weight(.medium)).multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, minHeight: 44).padding(.horizontal, 6)
                .background(P41Ink.color(0xeeeede), in: RoundedRectangle(cornerRadius: 13))
        }.buttonStyle(.plain).accessibilityIdentifier(id)
    }
    private func small(_ title: String, _ icon: String, _ id: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon).font(.subheadline)
                .frame(minHeight: 44).padding(.horizontal, 3)
        }.buttonStyle(.plain).accessibilityIdentifier(id)
    }
}
