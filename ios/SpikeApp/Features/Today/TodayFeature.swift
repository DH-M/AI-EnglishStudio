import SwiftUI

enum P41LandingPage: Equatable { case today, explore }

/// The same field-guide art and typography as the accepted P4.0 prototype.
enum P41LandingColors {
    static let paper = Color(red: 250/255, green: 248/255, blue: 241/255)
    static let ink = Color(red: 38/255, green: 55/255, blue: 47/255)
    static let forest = Color(red: 41/255, green: 77/255, blue: 62/255)
    static let quiet = Color(red: 81/255, green: 95/255, blue: 82/255)
    static let brass = Color(red: 120/255, green: 84/255, blue: 54/255)
    static let line = Color(red: 218/255, green: 219/255, blue: 205/255)
    static let mist = Color(red: 233/255, green: 237/255, blue: 225/255)
}

@MainActor
struct TodayFeature: View {
    var page: P41LandingPage = .today
    var speakingWorkspace:StudioWorkspace?=nil
    @State private var hasSpeakingBookmark=false
    @Environment(\.scenePhase) private var scenePhase
    @State private var step: RoomStep?
    @State private var explaining = false
    @State private var confirmingReplay = false
    @State private var replayFrom: RoomCheckpoint?
    @State private var replayFailed = false
    @Environment(\.p42Navigate) private var push

    private var isToday: Bool { page == .today }
    private var actionTitle: String {
        switch step {
        case nil: return isToday ? "开始学习" : "跟 Sam 学"
        case .finished?: return "再和 Sam 走一遍"
        default: return "继续学习"
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 15) {
                masthead
                VStack(alignment: .leading, spacing: 5) {
                    eyebrow(isToday ? "THE EVERYDAY SERIES   /   第一课" : "THE SCENE INDEX   /   场景")
                    Text(verbatim: isToday ? "Today" : "Explore")
                        .font(.custom("Georgia", size: 43, relativeTo: .largeTitle))
                        .tracking(-1.6)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier(isToday ? "p41.today.title" : "p41.explore.title")
                }
                artwork
                if isToday { todayIntroduction.assistantAvoid12() } else { exploreIntroduction.assistantAvoid12() }
                formalEntry(primary:true)
                guidedControl
                if isToday, let speakingWorkspace {
                    NavigationLink(value:StudioRoute.speaking(.init(mode:.guided,source:.today))) {
                        actionLabel(hasSpeakingBookmark ? "今天试着说一说 · 继续上次" : "今天试着说一说 · 和 Sam 找杯子",icon:"bubble.left.and.bubble.right",primary:false)
                    }.buttonStyle(.plain).accessibilityIdentifier("p43.entry.today").assistantAvoid12()
                        .task { hasSpeakingBookmark=(try? await speakingWorkspace.speakingHasValidStoryCheckpoint()) == true }

                }
                if !isToday {
                    NavigationLink(value:StudioRoute.roomExploreSix) {
                        actionLabel("自由探索 · 点物品查词",icon:"hand.tap",primary:false)
                    }.buttonStyle(.plain).accessibilityIdentifier("p42h.explore.direct").assistantAvoid12()
                    NavigationLink(value: StudioRoute.roomFree) {
                        actionLabel("原书房导览 · 自由看看", icon: "hand.tap", primary: false)
                    }.buttonStyle(.plain)
                        .accessibilityIdentifier("p41.explore.free").assistantAvoid12()
                    Divider().padding(.vertical, 1)
                    NavigationLink(value: StudioRoute.listeningLab) {
                        actionLabel("听音工作室 · 原型体验", icon: "headphones", primary: false)
                    }.buttonStyle(.plain).accessibilityIdentifier("p42.entry").assistantAvoid12()
                    legacyDestinations
                } else {
                    legacyDestinations
                    if step == nil {
                    Text("先听再看，不必急着开口。")
                        .font(.footnote).foregroundStyle(P41LandingColors.quiet)
                    }
                }
            }
            .frame(maxWidth: 540, alignment: .leading)
            .padding(.horizontal, 22).padding(.top, 6).padding(.bottom, 24)
            .frame(maxWidth: .infinity)
        }
        .foregroundStyle(P41LandingColors.ink)
        .background(P41LandingColors.paper)
        .tint(P41LandingColors.forest)
        .toolbar(.hidden, for: .navigationBar)
        .toolbarBackground(P41LandingColors.paper, for: .tabBar)
        .toolbarBackground(.visible, for: .tabBar)
        .toolbarColorScheme(.light, for: .tabBar)
        .onAppear { refresh() }
        .onChange(of: scenePhase) { _, phase in if phase == .active { refresh() } }
        .sheet(isPresented: $explaining) {
            NavigationStack {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        eyebrow("FIELD NOTES")
                        Text("My Room 的四种练习").font(.title2.bold())
                        Text("自由探索可以点物品听英文。听力练习可以听 Sam 说，再找一找、动一动。")
                        Text("情景口语里和 Sam 找杯子、问书的位置。自由口语可以直接聊，也可以挑话题。")
                        Text("点开始说后，手机在本机识别你的话。也可以不开麦，自己练或只听。录音回听只保存在本机。")
                        Text("原书房导览仍可从上次的位置继续。")
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(24)
                }
                .courseAssistantLanding("学习说明").navigationTitle("学习说明").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { explaining = false } } }
            }.presentationDetents([.medium, .large])
        }
        .alert("重新进入引导？", isPresented: $confirmingReplay) {
            Button("从头开始") {
                do {
                    defer { replayFrom = nil }
                    guard let replayFrom else { throw RoomCheckpointStore.Failure.changed }
                    try RoomCheckpointStore().startOver(replacing: replayFrom)
                    refresh()
                    push(.roomGuided)
                } catch { replayFailed = true }
            }
            Button("取消", role: .cancel) { replayFrom = nil }
        } message: { Text("会开始新一轮，保留上一轮记录。原有课程、学习记录和录音不会改变。") }
        .alert("暂时无法开始新的引导", isPresented: $replayFailed) {
            Button("好", role: .cancel) {}
        } message: { Text("没有替换已有进度。你仍可在「探索」自由看看。") }
    }

    private func refresh() { step = RoomCheckpointStore().guidedStep }

    private var masthead: some View {
        HStack(alignment: .center) {
            Text(verbatim: "English Studio.")
                .font(.custom("Georgia-BoldItalic", size: 24, relativeTo: .title2))
                .tracking(-1.4)
            Spacer(minLength: 8)
            Button { explaining = true } label: {
                Image(systemName: "info.circle")
                    .font(.title3)
                    .frame(width: 44, height: 44)
            }.buttonStyle(.plain).accessibilityLabel("学习说明")
        }
    }

    private var artwork: some View {
        Color.clear
            .aspectRatio(isToday ? 1.52 : 1.78, contentMode: .fit)
            .overlay {
                GeometryReader { proxy in
                    P41RoomArtwork()
                        .aspectRatio(390.0/420.0, contentMode: .fill)
                        .frame(width: proxy.size.width, height: proxy.size.height, alignment: .center)
                        .clipped()
                }
            }
            .overlay(alignment: .bottomLeading) {
                Text(verbatim: "FIELD LESSON   01")
                    .font(.caption2.weight(.bold)).tracking(0.8)
                    .foregroundStyle(P41LandingColors.forest)
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(P41LandingColors.paper.opacity(0.95), in: Capsule())
                    .padding(12)
            }
            .clipShape(RoundedRectangle(cornerRadius: 19, style: .continuous))
            .accessibilityHidden(true)
    }

    private var todayIntroduction: some View {
        VStack(alignment: .leading, spacing: 6) {
            eyebrow("WITH SAM   /   生活场景")
            Text("跟 Sam 走进书房。").font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
            Text("听听 Sam 的招呼，看看身边的物品，再按自己的节奏探索。")
                .font(.subheadline).foregroundStyle(P41LandingColors.quiet)
            if let step {
                Text(checkpointLabel(step)).font(.footnote.weight(.medium))
                    .foregroundStyle(P41LandingColors.quiet)
                    .accessibilityIdentifier("p41.today.checkpoint")
            }
        }
    }

    private func checkpointLabel(_ step: RoomStep) -> String {
        switch step {
        case .welcome: return "上次停在 · Sam 的招呼"
        case .observe: return "上次停在 · 一起观察"
        case .explore: return "上次停在 · 自己探索"
        case .finished: return "已走完本节引导"
        }
    }

    private var exploreIntroduction: some View {
        VStack(alignment: .leading, spacing: 5) {
            eyebrow("MY ROOM   /   第一课")
            Text("今天想怎么练？").font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
            Text("可以自由探索、练听力，也可以选情景口语或自由口语。")
                .font(.subheadline).foregroundStyle(P41LandingColors.quiet)
        }
    }

    @ViewBuilder private var guidedControl: some View {
        Group {
            if step == .finished {
                Button {
                    if let checkpoint = try? RoomCheckpointStore().read(), checkpoint.step == .finished {
                        replayFrom = checkpoint
                        confirmingReplay = true
                    } else {
                        refresh()
                        replayFailed = true
                    }
                } label: {
                    actionLabel(actionTitle, icon: "arrow.clockwise", primary: true)
                }
            } else {
                NavigationLink(value: StudioRoute.roomGuided) {
                    actionLabel(actionTitle, icon: "arrow.right", primary: true)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(isToday ? "p41.today.guided" : "p41.explore.guided").assistantAvoid12()
    }

    private func formalEntry(primary: Bool) -> some View {
        NavigationLink(value:StudioRoute.roomModes) {
            actionLabel("进入 My Room · 晨光里的书房",icon:"ear",primary:primary)
        }.buttonStyle(.plain).accessibilityIdentifier(isToday ? "p42f.entry" : "p42f.explore.entry")
    }

    private func actionLabel(_ title: String, icon: String, primary: Bool) -> some View {
        Label(title, systemImage: icon)
            .font(.body.weight(.semibold))
            .frame(maxWidth: .infinity, minHeight: 46)
            .padding(.horizontal, 8).padding(.vertical, 2)
            .foregroundStyle(primary ? Color.white : P41LandingColors.forest)
            .background(primary ? P41LandingColors.forest : P41LandingColors.mist,
                        in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .contentShape(Rectangle()).assistantAvoid12()
    }

    private func eyebrow(_ value: String) -> some View {
        Text(verbatim: value).font(.caption2.weight(.bold)).tracking(1.4)
            .foregroundStyle(P41LandingColors.brass)
    }

    private var legacyDestinations: some View {
        VStack(alignment: .leading, spacing: 0) {
            eyebrow("更多本地内容").padding(.bottom, 4)
            routeRow("原有离线课程", symbol: "books.vertical", route: .feature(.learning), id: "route.learning")
            Divider()
            routeRow("录音与回听", symbol: "waveform", route: .feature(.speechCapture), id: "route.speechCapture")
            Divider()
            routeRow("我的知识库", symbol: "books.vertical", route: .feature(.library), id: "courseAI.library")
            routeRow("AI 设置", symbol: "slider.horizontal.3", route: .feature(.aiTutor), id: "courseAI.settings")
            routeRow("开发验证", symbol: "wrench.and.screwdriver", route: .feature(.settings), id: "route.settings")
        }
    }

    private func routeRow(_ title: String, symbol: String, route: StudioRoute, id: String) -> some View {
        NavigationLink(value: route) {
            HStack(spacing: 10) {
                Image(systemName: symbol).frame(width: 23)
                Text(title).font(.subheadline.weight(.medium))
                Spacer(minLength: 5)
                Image(systemName: "chevron.right").font(.caption.weight(.semibold))
            }
            .frame(minHeight: 48).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityIdentifier(id).assistantAvoid12()
    }
}
