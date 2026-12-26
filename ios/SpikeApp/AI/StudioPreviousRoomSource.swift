import SwiftUI

/// Offline read-only source for a specific legacy room selection. Never starts
/// or replaces the learner's guided checkpoint just to replay an old card.
@MainActor struct StudioPreviousRoomSource: View {
    let id:String
    @StateObject private var voice=CourseVoice(availableVoices:{[]})
    @Environment(\.scenePhase) private var phase
    var body:some View {
        VStack(alignment:.leading,spacing:12){
            if let object=RoomObject(rawValue:id),let line=RoomLine(rawValue:object.rawValue){
                Text(verbatim:line.text).font(.title2)
                Button("播放原课程示范") {
                    guard phase == .active,let local=line.bytes() else{return}
                    _=voice.playLine(line.text,accent:"en-US",clip:local,onFinished:nil,onFailure:nil)
                }
                StudioAskLine(visibleText:line.text,identifier:"p41.room.word-text")
            }else{Text("这个旧课程来源暂不可用。")}
        }.padding()
        .courseAssistantSurface(point:{
            guard let object=RoomObject(rawValue:id) else{return nil}
            return .init(course:"p41-room",version:"1",scene:"p41-room.explore",mode:.exploration,phase:.exploration,
                         title:"My Room",knowledgeID:object.rawValue)
        },pause:{voice.stop()})
        .navigationTitle("原课程词条").onDisappear {voice.stop()}
        .onChange(of:phase){_,p in if p != .active {voice.stop()} }
        .onP42OutputChange {voice.stop()}
    }
}
