import SwiftUI

/// These IDs are a routing contract, not display numbering.
enum P42RoomMode:String,CaseIterable,Identifiable {
    case listening, guidedSpeech, freeSpeech, explore
    var id:String {rawValue}
    var title:String { switch self {
    case .listening:return "听力互动";case .guidedSpeech:return "情景口语";case .freeSpeech:return "自由口语";case .explore:return "自由探索"} }
    var detail:String { switch self {
    case .listening:return "听单词点物品，听句子做动作"
    case .guidedSpeech:return "帮 Sam 找杯子，也可以只听故事"
    case .freeSpeech:return "看图自己说，可按需听示范"
    case .explore:return "点物品，查词、听发音和例句"} }
    static let released:[Self]=[.listening,.guidedSpeech,.freeSpeech,.explore]
    var destination:StudioRoute { switch self {
    case .listening: return .listeningMenu
    case .guidedSpeech: return .speaking(.init(mode:.guided,source:.hub))
    case .freeSpeech: return .speaking(.init(mode:.free,source:.hub))
    case .explore: return .roomExploreSix
    } }
}

@MainActor struct P42ModeHub:View {
    let workspace:StudioWorkspace
    @State private var resume:P42RoomRead.Recovery?
    @State private var warning:String?
    var body:some View {
        P42ModeLayout(resume:resume,warning:warning)
            .task {
                do {
                    let c=try P42FormalCourse.load()
                    if let raw=try await workspace.listeningLoad() {
                        let s=try P42RoomRead.snapshot(raw.payload,session:raw.sessionID,version:raw.courseVersion,course:c)
                        resume=P42RoomRead.recovery(s,c)
                    } else {resume=nil}
                    warning=nil
                } catch {resume=nil;warning="暂时无法读取上次的位置。原有记录未修改。"}
            }
    }
}
enum P42RoomRead {
    static func snapshot(_ bytes:Data,session:UUID,version:Int,course:P42FormalCourse)throws->P42FormalState {
        let stored=try JSONDecoder().decode(P42FormalState.self,from:bytes)
        guard stored.session==session,stored.courseVersion==version else {throw P42FormalCourse.Issue.unsupported}
        let s=try stored.upgraded(to:course)
        guard s.valid(for:course) else {throw P42FormalCourse.Issue.unsupported}
        return s
    }
    static func group(_ id:String)->String {
        ["words":"听词","core":"听句","extension":"拓展练习","random":"随机挑战","card":"词卡练习","review":"待练项目"][id] ?? "听力"
    }
    struct Recovery:Equatable { let title:String,route:StudioRoute }
    static func parked(_ group:String, in s:P42FormalState, course c:P42FormalCourse)->P42FormalState? {
        guard let d=s.bookmarks?[group],let decoded=try? JSONDecoder().decode(P42FormalState.self,from:d),
              let old=try? decoded.upgraded(to:c),old.group==group,old.bookmarks==nil,old.valid(for:c) else{return nil}
        return old
    }
    static func parkedRecovery(_ group:String,in s:P42FormalState,course c:P42FormalCourse)->Recovery? {
        guard let old=parked(group,in:s,course:c),let caption=resume(old,c) else{return nil}
        let a=old.attempt
        // The initial core checkpoint can be parked just by explicitly starting the word
        // deck. Such an untouched synthetic parent must not appear as prior progress.
        guard old.index>0 || old.feedback != nil || (old.engagedSeconds ?? 0)>0 || a.receiptCount>0 ||
              a.errors>0 || a.active != nil || !a.help.isEmpty || !a.permits.isEmpty || a.pendingWrong != nil else {return nil}
        let entry:P42PracticeEntry
        switch group {
        case "core":entry = .core
        case "words":entry = .words
        case "extension":entry = .extensions
        case "random":entry = .random
        case "review":entry = .review(old.order ?? [])
        default:return nil
        }
        return Recovery(title:caption,route:.roomPractice(entry))
    }
    static func recovery(_ s:P42FormalState,_ c:P42FormalCourse)->Recovery? {
        if let caption=resume(s,c){return Recovery(title:caption,route:.roomListening)}
        let order=[s.parentMode].compactMap{$0} + ["core","words","extension","random","review"]
        for id in order {if let match=parkedRecovery(id,in:s,course:c){return match}}
        return nil
    }
    static func resume(_ s:P42FormalState,_ c:P42FormalCourse)->String? {
        let count=s.plan(c).count
        guard count>0,s.node(c) != nil || s.feedback != nil else {return nil}
        let ordinal=s.feedback == nil ? s.index+1 : max(1,s.index)
        return "继续"+group(s.group)+" · 第 \(min(count,ordinal)) / \(count) 题"+(s.feedback == nil ? "" : "反馈")
    }
}

/// The four-mode composition is used only for a synthetic, noninteractive design preview.
/// Production navigation only exists for capabilities actually implemented.
@MainActor struct P42ModeLayout:View {
    var resume:P42RoomRead.Recovery?, warning:String?
    var previewOnly=false
    @Environment(\.dynamicTypeSize) private var type
    var body:some View {
        ScrollView {
            VStack(alignment:.leading,spacing:10) {
                ViewThatFits(in:.horizontal) {
                    HStack { brand;Spacer();offline }
                    VStack(alignment:.leading){brand;offline}
                }
                ZStack(alignment:.bottom) {
                    GeometryReader { geo in
                        P41RoomArtwork(cover:true)
                            .frame(width:geo.size.width,height:geo.size.height)
                    }
                    .padding(.bottom,27)
                    HStack {Text("01   MY ROOM");Spacer();Text("晨光里的书房")}
                        .font(.caption.weight(.semibold)).padding(.horizontal,12).padding(.vertical,6)
                        .foregroundStyle(.white).background(P41LandingColors.forest)
                }.frame(height:type.isAccessibilitySize ? 180 : 192).clipShape(RoundedRectangle(cornerRadius:17))
                    .accessibilityHidden(true)
                Text("今日学习   /   LESSON 01").font(.caption.bold()).tracking(1.1).foregroundStyle(P41LandingColors.brass)
                Text(verbatim:"My Room").font(.custom("Georgia",size:38,relativeTo:.largeTitle))
                    .accessibilityAddTraits(.isHeader).accessibilityIdentifier("p42h.modes")
                Text("晨光里的书房 · 今天想怎么练？")
                if let warning {Text(warning).font(.footnote)}
                if let resume,!previewOnly {
                    NavigationLink(value:resume.route) { Label(resume.title,systemImage:"play.circle").frame(minHeight:44) }
                        .accessibilityIdentifier("p42h.resume")
                }
                let rows=previewOnly ? P42RoomMode.allCases : P42RoomMode.released
                ForEach(Array(rows.enumerated()),id:\.element.id) { index,mode in
                    if previewOnly {row(mode,index:index)}
                    else {
                        NavigationLink(value:mode.destination) {row(mode,index:index)}
                            .buttonStyle(.plain).accessibilityIdentifier("p42h.mode."+mode.id)
                    }
                }
                if !previewOnly {
                    ViewThatFits(in:.horizontal) {HStack{shortcuts};VStack(alignment:.leading){shortcuts}}
                }
                Text("Kristin 示范单词　·　Sam 示范短语和句子").font(.footnote).foregroundStyle(P41LandingColors.quiet)
            }.padding(.horizontal,16).padding(.vertical,6).frame(maxWidth:540).frame(maxWidth:.infinity)
        }.background(P41LandingColors.paper).foregroundStyle(P41LandingColors.ink)
            .navigationTitle("").navigationBarTitleDisplayMode(.inline)
    }
    private var brand:some View {
        HStack {Text(verbatim:"e").font(.system(.title3,design:.serif).italic()).foregroundStyle(.white)
                .padding(7).background(Circle().fill(P41LandingColors.forest))
            Text(verbatim:"AI English Studio").font(.system(.headline,design:.serif)) }
    }
    private var offline:some View {Label("离线可用",systemImage:"checkmark.circle").font(.caption).foregroundStyle(P41LandingColors.forest)}
    private func row(_ m:P42RoomMode,index:Int)->some View {
        HStack(spacing:12) {
            Text(String(format:"%02d",index+1)).font(.system(.headline,design:.serif).italic()).foregroundStyle(P41LandingColors.brass)
                .accessibilityHidden(true)
            VStack(alignment:.leading,spacing:4){Text(m.title).font(.headline);Text(m.detail).font(.subheadline).foregroundStyle(P41LandingColors.quiet)}
                .fixedSize(horizontal:false,vertical:true)
            Spacer(minLength:2);Image(systemName:"chevron.right").font(.caption).accessibilityHidden(true)
        }.padding(12).frame(maxWidth:.infinity,minHeight:52,alignment:.leading)
            .background(.background,in:RoundedRectangle(cornerRadius:14))
            .overlay{RoundedRectangle(cornerRadius:14).strokeBorder(P41LandingColors.line)}.contentShape(Rectangle())
            .accessibilityElement(children:.combine)
    }
    @ViewBuilder private var shortcuts:some View {
        NavigationLink(value:StudioRoute.roomPractice(.words)) {Text("听单词，点物品").frame(minWidth:44,minHeight:44).contentShape(Rectangle())}.accessibilityIdentifier("p42h.quick.words")
        NavigationLink(value:StudioRoute.listeningRecords) {Text("听力记录").frame(minWidth:44,minHeight:44).contentShape(Rectangle())}.accessibilityIdentifier("p42h.quick.records")
    }
}
#if DEBUG
struct P42AllModes_Previews:PreviewProvider {
    static var previews:some View {
        NavigationStack{P42ModeLayout(resume:nil,warning:nil,previewOnly:true)}
            .previewDisplayName("合成设计预览 · 四卡非正式入口")
    }
}
#endif
