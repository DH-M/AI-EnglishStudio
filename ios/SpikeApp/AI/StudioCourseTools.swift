import AVFoundation
import SwiftUI
import CourseAssistantKit

struct StudioBuildIdentity: View {
    let bundle:Bundle
    init(bundle:Bundle = .main) {self.bundle=bundle}
    private var values:[String] {
        let info=bundle.infoDictionary ?? [:]
        let revision=(info["StudioSourceRevision"] as? String ?? "").lowercased()
        let valid=revision.utf8.count==40 && revision.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
        return [bundle.bundleIdentifier ?? "未核验",info["CFBundleShortVersionString"] as? String ?? "未核验",
                info["CFBundleVersion"] as? String ?? "未核验",info["StudioHostKind"] as? String ?? "未核验",
                valid ? String(revision.prefix(12)):"未核验"]
    }
    var body:some View {
        let v=values
        VStack(alignment:.leading,spacing:4){
            Text("版本 "+v[1]+" · build "+v[2]).bold()
            Text("宿主 "+v[3]+" · 源码 "+v[4]).font(.footnote.monospaced())
        }.accessibilityElement(children:.ignore).accessibilityLabel("版本与构建身份")
            .accessibilityValue(v.joined(separator:"|")).accessibilityIdentifier("courseAI.buildIdentity")
    }
}
@MainActor struct StudioCourseSettings:View {
    @ObservedObject var center:StudioCourseAssistant
    @State private var failed=false
    @State private var retry=0
    var body:some View {
        Group {
            if let r=center.runtime { AI08ConfigurationView(store:r.store,provider:r.provider) }
            else if failed { VStack {Text("无法读取本 App 配置。没有清除或迁移其他 App 的密钥。");Button("重试"){failed=false;retry+=1} } }
            else { ProgressView("打开本机配置…") }
        }.navigationTitle("AI 设置").task(id:retry) {
            do {_ = try await center.prepareRuntime()} catch {failed=true}
        }
    }
}

/// Match *only* exact locally authored type/text/voice. The model can never nominate
/// an audio ID/path. For unmatched text choose text-only; do not enumerate remote voices.
@MainActor final class StudioKnowledgeAudio: ObservableObject, AI08OfflineAudioPort {
    weak var lock:StudioCaptureUse?
    var course:P42FormalCourse?
    private let voice=CourseVoice(availableVoices:{[]}) // exact bundled lookup never falls through
    private let localSpeech:CourseVoice
    init(availableOfflineVoices:@escaping ()->[AVSpeechSynthesisVoice] = {
        // Apple's on-device synthesizer only. Restrict to first-party English voices
        // reported by BOTH available-voice enumeration and the exact-ID resolver.
        // No language fallback, downloadable catalog, personal voice or extension.
        AVSpeechSynthesisVoice.speechVoices().compactMap { candidate in
            let id=candidate.identifier
            guard candidate.language.caseInsensitiveCompare("en-US") == .orderedSame,
                  id.hasPrefix("com.apple.voice.") || id.hasPrefix("com.apple.ttsbundle.") || id==AVSpeechSynthesisVoiceIdentifierAlex,
                  let installed=AVSpeechSynthesisVoice(identifier:id), installed.identifier==id,
                  !installed.voiceTraits.contains(.isPersonalVoice),!installed.voiceTraits.contains(.isNoveltyVoice)
            else {return nil}
            return installed
        }
    }) {localSpeech=CourseVoice(availableVoices:availableOfflineVoices)}
    var recordingPhase:AI08KnowledgeRecordingPhase { lock?.isBusy == false ? .idle:.recording }
    func playAuthorizedExact(text:String,part:AI08ClipPart,requiredVoice:AI08VoiceRole)->Bool {
        guard recordingPhase == .idle,let c=course else{return false}
        let ids:[String]
        switch part {
        case .word: ids=c.cards.filter { $0.word==text || c.clip($0.wordAudioID)?.text==text }.map(\.wordAudioID)
        case .phrase: ids=c.chunks.map(\.audioID)
        case .example: ids=c.cards.map(\.exampleAudioID)
        }
        guard let clip=ids.compactMap({c.clip($0)}).first(where:{ (part == .word || $0.text==text) && $0.voice==(requiredVoice == .kristin ? "Kristin":"Sam") }),
              let bytes=c.bytes(for:clip),recordingPhase == .idle else{return false}
        localSpeech.stop()
        return voice.playLine(text,accent:"en-US",clip:bytes,onFinished:nil,onFailure:nil) == .bundled
    }
    func speakWithInstalledVoiceOnly(text:String)->Bool {
        guard recordingPhase == .idle,!text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else{return false}
        voice.stop()
        return localSpeech.playLine(text,accent:"en-US",clip:nil,onFinished:nil,onFailure:nil) == .installedVoice
    }
    func stop(){voice.stop();localSpeech.stop()}
}

@MainActor struct StudioCourseLibrary:View {
    @ObservedObject var center:StudioCourseAssistant
    @StateObject private var audio=StudioKnowledgeAudio()
    @Environment(\.scenePhase) private var phase
    @Environment(\.p42Navigate) private var push
    @State private var mounted=false
    @State private var failed=false
    @State private var retry=0
    @State private var audioOwner=UUID()
    @State private var page=UUID()
    @State private var pendingCard:AI08KnowledgeCard?
    @State private var pendingSource:KnowledgeSourceV1?
    @State private var selection:AI08KnowledgeCard?
    @State private var message:String?
    var body:some View {
        VStack {
            if center.libraryReady {
                AI08KnowledgeView(repository:center.library,audio:audio,aiEnabled:center.runtime?.availability == .ready,
                    canOpen:canOpen,open:{ s in guard canOpen(s) else{return false};pendingSource=s;return true },
                    ask:{pendingCard=$0},onDetailDismiss:detailDismissed,
                    resolveCourseSource:{StudioCourseSourceResolver.resolve($0,course:audio.course)},
                    detailSurface:{card,content in
                        AnyView(content.courseAssistantSurface(point:{card.map(knowledgePoint)},pause:{audio.stop()},card:{card}))
                    })
            } else if failed || center.libraryUnavailable {
                Text("知识库暂时不可用，课程和旧记录没有被清除。")
                Button("重试读取"){failed=false;retry+=1}
            } else {ProgressView("打开本地知识库…")}
            if let card=selection {
                VStack(alignment:.leading) {
                    Text(verbatim:card.content.title).bold()
                    Text(verbatim:card.content.explanation)
                    StudioAskLine(visibleText:card.content.explanation,identifier:"knowledge.current")
                    Button("收起卡片引用预览"){selection=nil}
                }.padding(8)
            }
            if let message {Text(message).font(.footnote)}
            if let runtime=center.runtime {StudioExtractionNotice(runtime:runtime)}
        }.courseAssistantSurface(point:{
            guard mounted,phase == .active else{return nil}
            return selection.map(knowledgePoint) ?? StudioCoursePoint(course:"personal-knowledge",version:"1",scene:"library",mode:.knowledge,phase:.knowledgeCard,presentation:page,title:"我的知识库")
        },pause:{audio.stop()},card:{selection}).navigationTitle("我的知识库")
        .task(id:retry) {
            // Optional config failure must never hide an existing offline library.
            do {try await center.prepareLibrary()} catch {failed=true}
            guard !Task.isCancelled else{return}
            audio.lock=center.capture;audio.course=try? P42FormalCourse.load()
            _ = try? await center.prepareRuntime()
        }
        .onAppear {mounted=true;center.capture.onBusy(audioOwner){[weak audio] in audio?.stop()} }
        .onDisappear {mounted=false;center.capture.forget(audioOwner);reset()}
        .onChange(of:phase){_,p in if p != .active {reset()} }
        .onP42OutputChange {audio.stop()}
    }
    private func knowledgePoint(_ card:AI08KnowledgeCard)->StudioCoursePoint {
        .init(course:"personal-knowledge",version:"1",scene:"selected-card",mode:.knowledge,
              phase:.knowledgeCard,presentation:page,title:card.content.title,knowledgeID:card.id.uuidString,contentRevision:card.revision)
    }
    private func reset(){audio.stop();pendingCard=nil;pendingSource=nil;selection=nil;page=UUID()}
    private func canOpen(_ s:KnowledgeSourceV1)->Bool {
        if s.courseID=="p41-room" {
            return s.courseVersion=="1" && ["welcome","observe","explore","finished"].contains(where:{s.sceneID=="p41-room."+$0})
                && (s.knowledgeID==nil || RoomLine.allCases.contains{$0.rawValue==s.knowledgeID})
        }
        guard let c=audio.course,s.courseID==c.courseID,s.courseVersion==String(c.version),s.sceneID=="my-room" else{return false}
        if let id=s.knowledgeID,id.hasPrefix("clip:") {return c.clip(String(id.dropFirst(5))) != nil}
        return s.knowledgeID == nil || c.cards.contains{$0.knowledgeID==s.knowledgeID}
    }
    private func detailDismissed() {
        audio.stop()
        defer { pendingCard=nil;pendingSource=nil }
        guard mounted,phase == .active,!center.capture.isBusy else{return}
        if let source=pendingSource,canOpen(source) {
            if source.courseID=="p41-room" { push(.previousRoomSource(source.knowledgeID ?? "")) }
            else if let id=source.knowledgeID {push(.knowledgeSource(id))} else {push(.roomModes)}
            return
        }
        guard let card=pendingCard,(try? center.library.cardForPreview(id:card.id,expectedRevision:card.revision))==card else{return}
        selection=card
        // Safely bind to the newly visible inline preview, never to the dismissed detail.
        let expected=knowledgePoint(card)
        Task { @MainActor in
            for _ in 0..<10 {
                if center.dock.position==expected,let id=center.dock.visible,
                   mounted && selection==card && phase == .active {
                    center.dock.open(id,line:card.content.explanation);return
                }
                try? await Task.sleep(for:.milliseconds(30))
            }
            // The explicit "问这句" remains available; no request or fallback on a stale page.
        }

    }
}

@MainActor struct StudioKnowledgeSource:View {
    let id:String
    @State private var course:P42FormalCourse?
    @StateObject private var voice=CourseVoice()
    @Environment(\.scenePhase) private var phase
    var body:some View {
        ScrollView {
            if let c=course,let card=c.cards.first(where:{$0.knowledgeID==id}){
                P42WordMaterial(course:c,card:card,play:{id,slow in
                    guard phase == .active,let clip=c.clip(id) else{return}
                    _=voice.playLine(clip.text,accent:"en-US",clip:c.bytes(for:clip),rate:slow ? 0.8:1,onFinished:nil,onFailure:nil)
                },stop:{voice.stop()},reveal:{_ in}).padding()
            } else if let c=course,id.hasPrefix("clip:"),let clip=c.clip(String(id.dropFirst(5))){
                VStack(alignment:.leading,spacing:12){
                    Text(verbatim:clip.text).font(.title2)
                    Button("播放原课程示范"){
                        guard phase == .active,let bytes=c.bytes(for:clip) else{return}
                        _=voice.playLine(clip.text,accent:"en-US",clip:bytes,onFinished:nil,onFailure:nil)
                    }
                    StudioAskLine(visibleText:clip.text,identifier:"courseAI.sourceLine")
                }.padding()
            } else {Text("课程来源暂不可用，知识卡仍可离线阅读。")}
        }.courseAssistantSurface(point:{
            guard let c=course else{return nil}
            if id.hasPrefix("clip:"),c.clip(String(id.dropFirst(5))) != nil {
                return .init(course:c.courseID,version:String(c.version),scene:"my-room",mode:.exploration,phase:.exploration,title:"课程原文")
            }
            guard let card=c.cards.first(where:{$0.knowledgeID==id}) else{return nil}
            return .init(course:c.courseID,version:String(c.version),scene:"my-room",mode:.exploration,phase:.exploration,title:card.word,knowledgeID:id,displayedObject:card.word)
        },pause:{voice.stop()})
        .navigationTitle("课程原文").task {course=try? P42FormalCourse.load()}
        .onDisappear {voice.stop()}.onChange(of:phase){_,value in if value != .active {voice.stop()} }
        .onP42OutputChange {voice.stop()}
    }
}
