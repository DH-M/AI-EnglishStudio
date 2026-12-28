import SwiftUI
import Foundation

enum P43Mode:String,Codable,Hashable { case guided, free }
enum P43Source:String,Codable,Hashable { case today, hub, recap, card }
struct P43Entry:Hashable,Codable {
    var mode:P43Mode, source:P43Source, layoutID:String?, objectID:String?
    var carryLineIDs:[String]
    init(mode:P43Mode, source:P43Source, layoutID:String?=nil, objectID:String?=nil, carryLineIDs:[String]=[]) {
        self.mode=mode;self.source=source;self.layoutID=layoutID;self.objectID=objectID
        self.carryLineIDs=source == .card ? Array(Set(carryLineIDs)).sorted() : []
    }
    static func matchingLayout(course:P42FormalCourse,state:P42FormalState) -> String? {
        guard let cup=state.position(of:"cup",in:course), let book=state.position(of:"book",in:course) else {return nil}
        if cup=="under-desk" && book=="on-chair" {return "under-desk-drill"}
        return course.layoutPresets.first {$0.placements["cup"]==cup && $0.placements["book"]==book}?.id
    }
}

@MainActor enum P43AudioOwnership {
    private(set) static var page:UUID?
    private static var owner:UUID?,stopOwner:(()->Void)?
    static var practiceIsAdmitted:Bool {page != nil}
    static var hasMediaOwner:Bool {owner != nil}
    static func enter(_ id:UUID)->Bool {
        guard (page==nil || page==id),owner==nil else{return false}
        page=id;return true
    }
    /// No interruption or substitution of another course's recording/playback.
    static func acquire(_ id:UUID,stop:@escaping ()->Void)->Bool {
        guard page != nil, owner==nil, !StudioCourseOutput12.busy else{return false}
        owner=id;stopOwner=stop;StudioCourseOutput12.begin(id,stop:stop);return true
    }
    static func release(_ id:UUID) {
        guard owner==id else{return};owner=nil;stopOwner=nil;StudioCourseOutput12.end(id)
    }
    static func leave(_ id:UUID) {
        guard page==id else{return};page=nil
        stopOwner?()
        // The owner's actual completion, including asynchronous save, releases it.
    }
}

@MainActor struct P43AdmissionGate:View {
    let entry:P43Entry, workspace:StudioWorkspace, dock:StudioDock12
    @Environment(\.dismiss) private var dismiss
    @State private var lease=UUID()
    @State private var admitted=false
    @State private var attempted=false
    @State private var fallback=false
    var body:some View {
        Group {
            if admitted {
                if (entry.source == .recap || entry.source == .card) && entry.layoutID==nil && !fallback {
                    VStack(spacing:16) {
                        Text("这组位置还没有配套示范，改用练习房间吗？")
                        Button("改用练习房间") {fallback=true}.frame(minHeight:44).accessibilityIdentifier("p43.acceptLayout")
                        Button("返回") {dismiss()}.frame(minHeight:44)
                    }.padding()
                } else {
                    P43PracticeScreen(entry:.init(mode:entry.mode,source:entry.source,
                        layoutID:fallback ? "morning":entry.layoutID,objectID:entry.objectID,carryLineIDs:fallback ? [] : entry.carryLineIDs),workspace:workspace,dock:dock)
                        .safeAreaInset(edge:.top,spacing:0) {
                            if dock.voice?.conversationID != nil {
                                Text("老师收音已暂停 · 回原页后可主动继续")
                                    .font(.caption).frame(maxWidth:.infinity).padding(.vertical,3)
                                    .background(.thinMaterial).accessibilityIdentifier("p43.teacherPaused")
                            }
                        }
                }
            } else {
                VStack(spacing:15) {
                    Text(attempted ? "还不能确认老师和其他声音已停。请先停止正在使用的声音，再重试。" : "正在确认麦克风和声音已停止。")
                    if attempted {Button("重新检查") {admit()}.frame(minHeight:44)}
                    Button("返回") {dismiss()}.frame(minHeight:44)
                }.padding().accessibilityIdentifier("p43.admission")
            }
        }.onAppear {admit()}.onDisappear {
            // Release only the lease this page acquired. No automatic microphone.
            P43AudioOwnership.leave(lease);dock.leaveOfflinePractice(lease);admitted=false
        }
    }
    private func admit() {
        guard !admitted else{return}
        attempted=true
        guard dock.admitOfflinePractice(lease), P43AudioOwnership.enter(lease) else{return}
        admitted=true
    }
}
