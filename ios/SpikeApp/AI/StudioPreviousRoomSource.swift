import SwiftUI

/// Offline read-only source for a specific legacy room selection. Never starts
/// or replaces the learner's guided checkpoint just to replay an old card.
@MainActor struct StudioPreviousRoomSource: View {
    let id:String
    @StateObject private var voice=CourseVoice(availableVoices:{[]})
    @Environment(\.scenePhase) private var phase
    var body:some View {
        VStack(alignment:.leading,spacing:12){
            if let line=RoomLine(rawValue:id){
                Text(verbatim:line.text).font(.title2)
                Button("播放原课程示范") {
                    guard phase == .active,let local=line.bytes() else{return}
                    _=voice.playLine(line.text,accent:"en-US",clip:local,onFinished:nil,onFailure:nil)
                }
                StudioAskLine(visibleText:line.text,identifier:"p41.room.word-text")
            }else if id.isEmpty {
                Text("My Room · 原书房场景").font(.title2)
                Text("这条知识卡没有保存可唯一定位的原句。这里只说明来源，不会改变引导进度。")
            }else{Text("这个旧课程来源暂不可用。")}
        }.padding()
        .courseAssistantSurface(point:{
            guard let line=RoomLine(rawValue:id) else{return nil}
            return .init(course:"p41-room",version:"1",scene:"p41-room.explore",mode:.exploration,phase:.exploration,
                         title:"My Room",knowledgeID:line.rawValue)
        },pause:{voice.stop()})
        .navigationTitle("原课程词条").onDisappear {voice.stop()}
        .onChange(of:phase){_,p in if p != .active {voice.stop()} }
        .onP42OutputChange {voice.stop()}
    }
}
