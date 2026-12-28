import Foundation

extension P43Content {
    static func canRestore(_ s:P43Snapshot)->Bool {
        guard s.edition==edition,s.layoutRevision>=0,!([.landing,.recap,.free] as [P43Node]).contains(s.node),
              ["today","hub","recap","card"].contains(s.source),
              s.objectID.map({objects(in:s.layout).contains($0)}) ?? true,
              Set(s.facts.map(\.id)).count==s.facts.count,
              !s.facts.contains(where:{$0.kind=="sessionEnded"}),
              s.facts.allSatisfy({$0.scope.sessionID==s.sessionID && $0.activityID=="my-room.speaking.guided" && $0.scope.layoutRevision>=0 && !$0.scope.taskID.isEmpty}) else{return false}
        if s.node == .exercise {
            guard let id=s.exerciseID,let ex=exercise(id) else{return false}
            if ["G10","G13","G17","G18","G20","G21"].contains(id) {return [.morning,.afternoon,.underDesk].contains(s.layout)}
            return ex.initialLayout==s.layout
        }
        guard s.exerciseID==nil,[.morning,.afternoon,.underDesk].contains(s.layout) else{return false}
        if s.found && !s.facts.contains(where:{$0.kind=="foundObject" && $0.objectID=="cup" && $0.scope.layout==s.layout}) {return false}
        switch s.node {
        case .s07c,.s07f:return s.found && s.objectID=="cup"
        case .s06a,.s06b,.s07a,.s07d:return s.objectID=="cup"
        case .s08b,.s08Thanks:
            return s.objectID=="book" && s.facts.contains{ f in
                f.kind=="intentConfirmed" && f.phase=="location" && f.objectID=="book" && f.scope.layout==s.layout && f.scope.layoutRevision==s.layoutRevision && f.scope.taskID=="my-room.speaking.story.s08a."+s.layout.rawValue+".book"
            }
        case .s06Transfer,.s08a:return s.objectID=="book"
        default:return false
        }
    }
    static func canRestore(_ b:P43Bookmark)->Bool {
        b.edition==edition && topic(b.topicID) != nil && (0..<3).contains(b.startIndex) && (-1..<directions(topic:b.topicID,object:b.objectID,layout:b.layout).count).contains(b.direction) && (b.objectID.map{objects(in:b.layout).contains($0)} ?? true)
    }
}
