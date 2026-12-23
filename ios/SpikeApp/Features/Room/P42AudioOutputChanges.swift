import AVFoundation
import Combine
import SwiftUI

/// Output IDs are ephemeral comparisons only. Never persist them in learning facts, logs,
/// screenshots or archives; a route change is not a learner action or a listening receipt.
struct P42OutputPort:Hashable {
    let type:String, uid:String
    init(_ type:String,_ uid:String){self.type=type;self.uid=uid}
}
typealias P42OutputSet = Set<P42OutputPort>

struct P42OutputChange:Equatable {
    let previous:P42OutputSet?
    let current:P42OutputSet
    static func outputs(_ route:AVAudioSessionRouteDescription)->P42OutputSet {
        Set(route.outputs.map { P42OutputPort($0.portType.rawValue,$0.uid) })
    }
    // Pass a non-actor-isolated function directly to Combine: capture on the posting
    // thread. Only the subsequent view state mutation / stop runs on the main queue.
    nonisolated static func captureTimed(_ note:Notification)->(TimeInterval,Self) {
        (ProcessInfo.processInfo.systemUptime, capture(note))
    }
    static func capture(_ note:Notification)->Self {
        let old=note.userInfo?[AVAudioSessionRouteChangePreviousRouteKey] as? AVAudioSessionRouteDescription
        let session=(note.object as? AVAudioSession) ?? AVAudioSession.sharedInstance()
        return Self(previous:old.map(outputs),current:outputs(session.currentRoute))
    }
}

struct P42OutputTracker {
    private var last:P42OutputSet?
    private var lastTransition:P42OutputChange?
    init(baseline:P42OutputSet?=nil){last=baseline}
    mutating func receive(_ report:P42OutputChange, stop:()->Void) {
        if changed(report) { stop() }
    }
    /// Ignore category, input and ordering changes. Compare identities for same-kind
    /// Bluetooth outputs as well. A supplied previous route can reveal a fast round trip
    /// even when the final snapshot equals our baseline. A duplicate edge isn't a new user action.
    mutating func changed(_ report:P42OutputChange)->Bool {
        let prior=last
        last=report.current
        let actual = prior.map{$0 != report.current} ?? false
        if actual {
            lastTransition=P42OutputChange(previous:report.previous ?? prior,current:report.current)
            return true
        }
        guard let old=report.previous,old != report.current,report != lastTransition else {return false}
        lastTransition=report
        return true
    }
}

@MainActor private struct P42OutputChangeObserver:ViewModifier {
    let stop:()->Void
    @State private var tracker=P42OutputTracker()
    @State private var armedAt:TimeInterval?
    func body(content:Content)->some View {
        content.onAppear {
            armedAt=ProcessInfo.processInfo.systemUptime
            tracker=P42OutputTracker(baseline:P42OutputChange.outputs(AVAudioSession.sharedInstance().currentRoute))
        }.onDisappear {armedAt=nil}
        .onReceive(NotificationCenter.default.publisher(for:AVAudioSession.routeChangeNotification)
            // Capture currentRoute at notification delivery, not after a main-queue hop.
            .map(P42OutputChange.captureTimed)
            .receive(on:DispatchQueue.main)) { event in
                guard let armedAt,event.0>=armedAt else{return}
                tracker.receive(event.1,stop:stop)
            }
    }
}
extension View {
    @MainActor func onP42OutputChange(_ stop:@escaping ()->Void)->some View {
        modifier(P42OutputChangeObserver(stop:stop))
    }
}
